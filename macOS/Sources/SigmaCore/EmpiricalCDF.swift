import Foundation

public struct EmpiricalCDF {
    public enum Scale: String { case percent = "PERCENT", probability = "PROBABILITY" }

    public struct Point {
        public let x: Double
        public let probability: Double

        public init(x: Double, probability: Double) {
            self.x = x
            self.probability = probability
        }
    }

    public struct Series {
        public let name: String
        public let points: [Point]
        public let fit: [Point]
    }

    enum Fit {
        case normal, other(CapabilityDistribution)
    }

    public let scale: Scale
    public let series: [Series]
    private static let pointColumns = ["Значение", "Накопленная вероятность"]
    private static let prefix = "Эмпирическая функция распределения"
    private static let fitSection = "Теоретическая функция распределения"

    public static func isPlotTable(_ table: MinitabProjectTable) -> Bool {
        table.section == fitSection || Scale.allSections.contains(table.section ?? "")
    }

    public init?(tables: [MinitabProjectTable]) {
        let empirical = tables.filter { Scale.allSections.contains($0.section ?? "") }
        guard let first = empirical.first, let section = first.section,
              let scale = Scale(rawValue: String(section.split(separator: " ").last ?? "")),
              empirical.allSatisfy({ $0.section == section }), empirical.count <= 64 else { return nil }
        let fitted = tables.filter { $0.section == Self.fitSection }
        var result: [Series] = []
        for (index, table) in empirical.enumerated() {
            guard let name = table.title, let points = Self.points(table), points.last?.probability == 1,
                  zip(points, points.dropFirst()).allSatisfy({ $0.x < $1.x && $0.probability < $1.probability }) else { return nil }
            let fitTable = fitted.first { $0.title == String(index) }
            guard fitTable == nil || fitTable.flatMap(Self.points) != nil else { return nil }
            result.append(.init(name: name, points: points, fit: fitTable.flatMap(Self.points) ?? []))
        }
        self.scale = scale
        series = result
    }

    private static func points(_ table: MinitabProjectTable) -> [Point]? {
        guard table.headers == pointColumns, !table.rows.isEmpty else { return nil }
        let values = table.rows.compactMap { row -> Point? in
            guard row.count == 2, let x = row[0].number, x.isFinite,
                  let p = row[1].number, (0...1).contains(p) else { return nil }
            return .init(x: x, probability: p)
        }
        return values.count == table.rows.count ? values : nil
    }

    static func section(for scale: Scale) -> String { prefix + " " + scale.rawValue }

    static func tables(columns: [Column], groups: [Column], frequency: Column?, scale: Scale, fit: Fit?,
                       parameters: [Double]?, omitMissing: Bool, cancellation: () throws -> Void) throws -> [MinitabProjectTable] {
        var samples: [(String, [Double: Int])] = []
        for column in columns {
            var grouped: [[Cell]: [Double: Int]] = [:]
            for (row, cell) in column.values.prefix(column.dataRowCount).enumerated() {
                if row.isMultiple(of: 1024) { try cancellation() }
                guard let x = cell.number else { continue }
                let keys = groups.map { $0.values[row] }
                if omitMissing, keys.contains(.missing) { continue }
                let weight: Int
                if let frequency {
                    guard let value = frequency.values[row].number else { continue }
                    guard let integer = Int(exactly: value), (0...9_007_199_254_740_991).contains(integer) else {
                        throw SigmaError.invalid("Частоты ECDF должны быть целыми неотрицательными числами.")
                    }
                    if integer == 0 { continue }
                    weight = integer
                } else {
                    weight = 1
                }
                let updated = grouped[keys, default: [:]][x, default: 0].addingReportingOverflow(weight)
                guard !updated.overflow else { throw Statistics.rangeError }
                grouped[keys, default: [:]][x] = updated.partialValue
                guard samples.count + grouped.count <= 64 else { throw SigmaError.invalid("На графике ECDF допускается до 64 рядов.") }
            }
            let order = grouped.keys.sorted { a, b in
                guard let slot = a.indices.first(where: { a[$0] != b[$0] }) else { return false }
                if a[slot] == .missing { return false }
                if b[slot] == .missing { return true }
                let levels = groups[slot].levelOrder ?? []
                let first = levels.firstIndex(of: a[slot]) ?? levels.count
                let second = levels.firstIndex(of: b[slot]) ?? levels.count
                return first == second ? Cell.levelPrecedes(a[slot], b[slot]) : first < second
            }
            for key in order {
                let label = zip(groups, key).map { $0.name + " = " + $1.text }.joined(separator: ", ")
                let name = columns.count == 1 && !label.isEmpty ? label : ([column.name] + (label.isEmpty ? [] : [label])).joined(separator: " · ")
                samples.append((name, grouped[key] ?? [:]))
            }
        }
        guard !samples.isEmpty else { throw SigmaError.invalid("Для ECDF нет наблюдений.") }

        let series = try samples.enumerated().flatMap { index, sample -> [MinitabProjectTable] in
            try cancellation()
            let xs = sample.1.keys.sorted()
            var cumulative = 0
            var counts: [Int] = []
            for x in xs {
                let updated = cumulative.addingReportingOverflow(sample.1[x, default: 0])
                guard !updated.overflow, updated.partialValue <= 9_007_199_254_740_991 else { throw Statistics.rangeError }
                cumulative = updated.partialValue
                counts.append(cumulative)
            }
            let total = Double(cumulative)
            let rows = zip(xs, counts).map { [Cell.number($0), .number(Double($1) / total)] }
            let empirical = MinitabProjectTable(section: section(for: scale), title: sample.0, headers: pointColumns, rows: rows)
            guard let fit, let first = xs.first, let last = xs.last, first != last else { return [empirical] }
            let model: (Double) throws -> Double
            switch fit {
            case .normal:
                let center = parameters?[0] ?? (first + xs.reduce(0) { $0 + ($1 - first) * (Double(sample.1[$1, default: 0]) / total) })
                let s = parameters?[1] ?? sqrt(xs.reduce(0) { sum, x in
                    sum + pow((x - center) * sqrt(Double(sample.1[x, default: 0]) / (total - 1)), 2)
                })
                guard center.isFinite, s.isFinite, s > 0 else { throw Statistics.rangeError }
                model = { erfc(-ContinuousDistribution.standardize($0, location: center, scale: s) / sqrt(2)) / 2 }
            case .other(let family):
                guard parameters != nil || cumulative <= WorkbookReading.maxCells else { throw Statistics.rangeError }
                let values = parameters == nil ? xs.flatMap { Array(repeating: $0, count: sample.1[$0, default: 0]) } : xs
                let estimated = try family.fit(values, fixed: nil, threshold: nil, historical: parameters, cancellation: cancellation)
                model = { try estimated.tails($0).lower }
            }
            let fitted = try (0...120).map { offset -> [Cell] in
                let part = Double(offset) / 120
                let x = first * (1 - part) + last * part
                return [.number(x), .number(try model(x))]
            }
            return [empirical, .init(section: fitSection, title: String(index), headers: pointColumns, rows: fitted)]
        }
        guard series.reduce(0, { $0 + $1.rows.count * $1.headers.count }) <= WorkbookReading.maxCells else {
            throw Statistics.rangeError
        }
        return series
    }
}

private extension EmpiricalCDF.Scale {
    static let allSections = [Self.percent, .probability].map(EmpiricalCDF.section)
}
