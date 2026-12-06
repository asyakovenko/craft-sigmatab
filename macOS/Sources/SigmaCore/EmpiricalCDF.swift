import Foundation

public struct EmpiricalCDF {
    public enum Scale: String { case percent = "PERCENT", probability = "PROBABILITY" }

    public struct Point {
        public let x: Double
        public let probability: Double
        public let sourceRows: [Int]

        public init(x: Double, probability: Double, sourceRows: [Int] = []) {
            self.x = x
            self.probability = probability
            self.sourceRows = sourceRows
        }
    }

    public enum ReferenceLabels: Int { case hidden, both, value, probability }

    public struct Reference {
        public let point: Point
        public let labels: ReferenceLabels
    }

    struct ReferenceRequest {
        let values: [Double]
        var dataValues = false
        var labels = ReferenceLabels.both
    }

    public struct Series {
        public let name: String
        public let points: [Point]
        public let fit: [Point]
        public let references: [Reference]
    }

    enum Fit {
        case normal, other(CapabilityDistribution)
    }

    private struct Observation {
        var weight = 0
        var rows: [Int] = []
    }

    public let scale: Scale
    public let series: [Series]
    private static let pointColumns = ["Значение", "Накопленная вероятность"]
    private static let linkedPointColumns = pointColumns + ["Строки листа"]
    private static let prefix = "Эмпирическая функция распределения"
    private static let fitSection = "Теоретическая функция распределения"
    private static let referenceSection = "Процентильные линии ECDF"
    private static let referenceHeaders = pointColumns + ["Подписи"]

    public static func isPlotTable(_ table: MinitabProjectTable) -> Bool {
        table.section == fitSection || table.section == referenceSection || Scale.allSections.contains(table.section ?? "")
    }

    public init?(tables: [MinitabProjectTable]) {
        let empirical = tables.filter { Scale.allSections.contains($0.section ?? "") }
        guard let first = empirical.first, let section = first.section,
              let scale = Scale(rawValue: String(section.split(separator: " ").last ?? "")),
              empirical.allSatisfy({ $0.section == section }), empirical.count <= 64 else { return nil }
        let fitted = tables.filter { $0.section == Self.fitSection }
        let referenceTables = tables.filter { $0.section == Self.referenceSection }
        var result: [Series] = []
        for (index, table) in empirical.enumerated() {
            guard let name = table.title, let points = Self.points(table, allowsSourceRows: true), points.last?.probability == 1,
                  zip(points, points.dropFirst()).allSatisfy({ $0.x < $1.x && $0.probability < $1.probability }) else { return nil }
            let fitTable = fitted.first { $0.title == String(index) }
            let fit = fitTable.flatMap { Self.points($0) }
            guard fitTable == nil || fit != nil else { return nil }
            var references: [Reference] = []
            if let table = referenceTables.first(where: { $0.title == String(index) }) {
                guard fitTable != nil, table.headers == Self.referenceHeaders, table.rows.count <= 50 else { return nil }
                references = table.rows.compactMap { row in
                    guard row.count == 3, let x = row[0].number, x.isFinite,
                          let probability = row[1].number, (0...1).contains(probability),
                          let raw = row[2].number, let mode = Int(exactly: raw),
                          let labels = ReferenceLabels(rawValue: mode) else { return nil }
                    return .init(point: .init(x: x, probability: probability), labels: labels)
                }
                guard references.count == table.rows.count else { return nil }
            }
            result.append(.init(name: name, points: points, fit: fit ?? [], references: references))
        }
        self.scale = scale
        series = result
    }

    private static func points(_ table: MinitabProjectTable, allowsSourceRows: Bool = false) -> [Point]? {
        let linked = allowsSourceRows && table.headers == linkedPointColumns
        guard (linked || table.headers == pointColumns), !table.rows.isEmpty else { return nil }
        var remaining = WorkbookReading.maxCells
        let values = table.rows.compactMap { row -> Point? in
            guard row.count == table.headers.count, let x = row[0].number, x.isFinite,
                  let p = row[1].number, (0...1).contains(p) else { return nil }
            var sourceRows: [Int] = []
            if linked, case .text(let text) = row[2], text.utf8.count <= remaining * 12 {
                let parts = text.split(separator: " ", maxSplits: remaining)
                let numbers = parts.compactMap { Int($0) }
                if numbers.count == parts.count, numbers.count <= remaining,
                   numbers.allSatisfy({ (1...WorkbookReading.maxCells).contains($0) }),
                   zip(numbers, numbers.dropFirst()).allSatisfy(<) {
                    sourceRows = numbers
                    remaining -= numbers.count
                }
            }
            return .init(x: x, probability: p, sourceRows: sourceRows)
        }
        return values.count == table.rows.count ? values : nil
    }

    static func section(for scale: Scale) -> String { prefix + " " + scale.rawValue }

    static func tables(columns: [Column], groups: [Column], frequency: Column?, scale: Scale, fit: Fit?,
                       parameters: [Double]?, omitMissing: Bool, selectedRows: IndexSet?, referenceRequests: [ReferenceRequest] = [],
                       cancellation: () throws -> Void) throws -> [MinitabProjectTable] {
        var samples: [(String, [Double: Observation])] = []
        for column in columns {
            var grouped: [[Cell]: [Double: Observation]] = [:]
            for (row, cell) in column.values.prefix(column.dataRowCount).enumerated() {
                if row.isMultiple(of: 1024) { try cancellation() }
                guard selectedRows?.contains(row) != false, let x = cell.number else { continue }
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
                let updated = (grouped[keys]?[x]?.weight ?? 0).addingReportingOverflow(weight)
                guard !updated.overflow else { throw Statistics.rangeError }
                grouped[keys, default: [:]][x, default: Observation()].weight = updated.partialValue
                grouped[keys, default: [:]][x, default: Observation()].rows.append(row + 1)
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
                let updated = cumulative.addingReportingOverflow(sample.1[x]?.weight ?? 0)
                guard !updated.overflow, updated.partialValue <= 9_007_199_254_740_991 else { throw Statistics.rangeError }
                cumulative = updated.partialValue
                counts.append(cumulative)
            }
            let total = Double(cumulative)
            let rows = zip(xs, counts).map { x, count in
                let sourceRows = sample.1[x]?.rows.map(String.init).joined(separator: " ") ?? ""
                return [Cell.number(x), .number(Double(count) / total), .text(sourceRows)]
            }
            let empirical = MinitabProjectTable(section: section(for: scale), title: sample.0, headers: linkedPointColumns, rows: rows)
            guard let fit, let first = xs.first, let last = xs.last else { return [empirical] }
            if first == last, parameters == nil {
                guard referenceRequests.isEmpty else {
                    throw SigmaError.invalid("Для процентильных линий нужна подгонка. В ряду «\(sample.0)» все значения равны.")
                }
                return [empirical]
            }
            let model: (Double) throws -> Double
            let quantile: (Double) throws -> Double
            switch fit {
            case .normal:
                let center = parameters?[0] ?? (first + xs.reduce(0) { $0 + ($1 - first) * (Double(sample.1[$1]?.weight ?? 0) / total) })
                let s = parameters?[1] ?? sqrt(xs.reduce(0) { sum, x in
                    sum + pow((x - center) * sqrt(Double(sample.1[x]?.weight ?? 0) / (total - 1)), 2)
                })
                guard center.isFinite, s.isFinite, s > 0 else { throw Statistics.rangeError }
                model = { erfc(-ContinuousDistribution.standardize($0, location: center, scale: s) / sqrt(2)) / 2 }
                quantile = { center.addingProduct(s, Statistics.normalQuantile($0)) }
            case .other(let family):
                guard parameters != nil || cumulative <= WorkbookReading.maxCells else { throw Statistics.rangeError }
                let values = parameters == nil ? xs.flatMap { Array(repeating: $0, count: sample.1[$0]?.weight ?? 0) } : xs
                let estimated = try family.fit(values, fixed: nil, threshold: nil, historical: parameters, cancellation: cancellation)
                model = { try estimated.tails($0).lower }
                quantile = { try estimated.quantile($0) }
            }
            let references = try referenceRequests.flatMap { request in
                try request.values.map { value -> Reference in
                    let x = request.dataValues ? value : try quantile(value / 100)
                    let probability = request.dataValues ? try model(value) : value / 100
                    guard x.isFinite, (0...1).contains(probability) else { throw Statistics.rangeError }
                    return .init(point: .init(x: x, probability: probability), labels: request.labels)
                }
            }
            let minimum = min(first, references.map(\.point.x).min() ?? first)
            let maximum = max(last, references.map(\.point.x).max() ?? last)
            let grid = (0...120).map { offset -> Double in
                let part = Double(offset) / 120
                return minimum * (1 - part) + maximum * part
            }
            let fitted = try Set(grid + references.map(\.point.x)).sorted().map { x in
                [Cell.number(x), .number(try model(x))]
            }
            var tables = [empirical, .init(section: fitSection, title: String(index), headers: pointColumns, rows: fitted)]
            if !references.isEmpty {
                let positions = references.map { [Cell.number($0.point.x), .number($0.point.probability), .number(Double($0.labels.rawValue))] }
                tables.append(.init(section: referenceSection, title: String(index), headers: referenceHeaders, rows: positions))
            }
            return tables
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
