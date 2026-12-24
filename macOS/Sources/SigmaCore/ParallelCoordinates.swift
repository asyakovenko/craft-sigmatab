import Foundation

public struct ParallelCoordinates {
    public static let title = "Параллельные координаты"

    public enum Scale: String, CaseIterable, Codable {
        case minmax = "MINMAX", standard = "STANDARD", shared = "SHARED"

        public var label: String {
            switch self {
            case .minmax: "Доля диапазона"
            case .standard: "Стандартные единицы"
            case .shared: "Исходные значения"
            }
        }
    }

    public struct Axis {
        public let label: String
        public let bounds: ClosedRange<Double>

        public func position(_ value: Double) -> Double {
            guard bounds.lowerBound < bounds.upperBound else { return 0.5 }
            let span = bounds.upperBound - bounds.lowerBound
            if span.isFinite { return min(1, max(0, (value - bounds.lowerBound) / span)) }
            let magnitude = max(abs(bounds.lowerBound), abs(bounds.upperBound))
            let lower = bounds.lowerBound / magnitude
            return min(1, max(0, (value / magnitude - lower) / (bounds.upperBound / magnitude - lower)))
        }
    }

    public struct Profile {
        public let label: String
        public let key: String?
        public let style: Int?
        public let row: Int?
        public let values: [Double?]
    }

    public let panel: String?
    public let axes: [Axis]
    public let profiles: [Profile]
    public let scale: Scale
    public let legend: String?

    private static let fixedHeaders = ["Профиль", "Легенда", "Стиль", "Строка"]

    public init?(table: MinitabProjectTable) {
        let metadata = table.section?.split(separator: " ", maxSplits: 2) ?? []
        let offset = Self.fixedHeaders.count
        guard (2...3).contains(metadata.count), metadata[0] == "PARPLOT",
              let scale = Scale(rawValue: String(metadata[1])),
              (offset + 2...2048).contains(table.headers.count),
              Array(table.headers.prefix(offset)) == Self.fixedHeaders,
              (3...WorkbookReading.maxCells / table.headers.count).contains(table.rows.count),
              table.rows.allSatisfy({ $0.count == table.headers.count }) else { return nil }
        var axes: [Axis] = []
        for index in offset..<table.headers.count {
            guard let lower = table.rows[0][index].number, let upper = table.rows[1][index].number,
                  lower.isFinite, upper.isFinite, lower <= upper else { return nil }
            axes.append(Axis(label: table.headers[index], bounds: lower...upper))
        }
        var profiles: [Profile] = []
        func index(_ cell: Cell, min: Int) -> Int? {
            guard let value = cell.number, let index = Int(exactly: value),
                  (min...WorkbookReading.maxCells).contains(index) else { return nil }
            return index
        }
        for row in table.rows.dropFirst(2) {
            guard case .text(let label) = row[0], row[1].number == nil,
                  row.dropFirst(offset).allSatisfy({ $0 == .missing || $0.number?.isFinite == true }) else { return nil }
            let style = index(row[2], min: 0)
            let sourceRow = index(row[3], min: 1)
            guard (row[1] == .missing) == (style == nil),
                  row[2] == .missing || style != nil,
                  row[3] == .missing || sourceRow != nil else { return nil }
            profiles.append(Profile(label: label, key: row[1] == .missing ? nil : row[1].text,
                                    style: style, row: sourceRow, values: row.dropFirst(offset).map(\.number)))
        }
        self.panel = table.title
        self.axes = axes
        self.profiles = profiles
        self.scale = scale
        legend = metadata.count == 3 ? String(metadata[2]) : nil
    }

    private struct Variable {
        let name: String
        let values: [Double?]
        let min: Double
        let max: Double
        let magnitude: Double
        let center: Double
        let deviation: Double
        let kurtosis: Double

        init(_ column: Column, scale: Scale, sort: Bool) throws {
            name = column.name
            let cells = column.values.prefix(column.dataRowCount)
            guard cells.allSatisfy({ $0 == .missing || $0.number?.isFinite == true }) else { throw Statistics.rangeError }
            values = cells.map(\.number)
            let present = values.compactMap { $0 }
            guard let low = present.min(), let high = present.max() else {
                throw SigmaError.invalid("В столбце «\(column.name)» нет чисел для PARPLOT.")
            }
            min = low
            max = high
            let magnitude = Swift.max(abs(low), abs(high), Double.leastNormalMagnitude)
            self.magnitude = magnitude
            if scale == .standard || sort, present.count > 1, low < high {
                let scaled = present.map { $0 / magnitude }
                let center = try Statistics.center(scaled)
                let deviation = sqrt(try Statistics.sampleVariance(scaled, center: center))
                self.center = center
                self.deviation = deviation
                let n = Double(present.count)
                if scale == .shared && sort && n > 3 && deviation > 0 {
                    let fourth = scaled.reduce(0.0) { $0 + pow(($1 - center) / deviation, 4) }
                    kurtosis = (n * (n + 1) * fourth / (n - 1) - 3 * pow(n - 1, 2)) / ((n - 2) * (n - 3))
                } else {
                    kurtosis = -.infinity
                }
            } else {
                center = low / magnitude
                deviation = 0
                kurtosis = -.infinity
            }
        }

        func z(_ value: Double) -> Double { deviation > 0 ? (value / magnitude - center) / deviation : 0 }

        func bounds(scale: Scale, common: ClosedRange<Double>) throws -> ClosedRange<Double> {
            switch scale {
            case .minmax: return min...max
            case .shared: return common
            case .standard:
                let low = (center + common.lowerBound * deviation) * magnitude
                let high = (center + common.upperBound * deviation) * magnitude
                guard low.isFinite, high.isFinite else { throw Statistics.rangeError }
                return Swift.min(low, min)...Swift.max(high, max)
            }
        }
    }

    static func tables(inputs: [Column], labels: Column?, group: Column?, mean: Bool, panels: [Column],
                       independent: Bool, scale: Scale, sort: Bool, cancellation: () throws -> Void) throws -> [MinitabProjectTable] {
        let length = inputs.first?.dataRowCount ?? 0
        let optional = [labels, group].compactMap { $0 } + panels
        let width = inputs.count + fixedHeaders.count
        guard (2...(2048 - fixedHeaders.count)).contains(inputs.count), (1...WorkbookReading.maxCells / width).contains(length),
              Set(inputs.map(\.id)).count == inputs.count, Set(panels.map(\.id)).count == panels.count,
              inputs.allSatisfy({ $0.kind == .numeric && $0.dataRowCount == length && $0.values.count >= length }),
              optional.allSatisfy({ $0.kind != .dateSerial && $0.dataRowCount == length && $0.values.count >= length }) else {
            throw SigmaError.invalid("Для PARPLOT выберите разные числовые столбцы и столбцы групп одинаковой длины.")
        }
        guard !sort || scale != .minmax, !mean || group != nil && labels == nil else {
            throw SigmaError.invalid("Проверьте сочетание параметров MEAN, SORT и шкалы PARPLOT.")
        }
        var variables = try inputs.map { column in
            try cancellation()
            return try Variable(column, scale: scale, sort: sort)
        }
        if sort {
            let scores = variables.map { scale == .standard ? $0.deviation * $0.magnitude : $0.kurtosis }
            variables = scores.indices.sorted { scores[$0] == scores[$1] ? $0 < $1 : scores[$0] > scores[$1] }
                .map { variables[$0] }
        }
        let common = scale == .standard
            ? variables.map { $0.z($0.min) }.min()!...variables.map { $0.z($0.max) }.max()!
            : variables.map(\.min).min()!...variables.map(\.max).max()!
        let bounds = try variables.map { try $0.bounds(scale: scale, common: common) }
        let empty = [Cell](repeating: .missing, count: fixedHeaders.count)
        let limits = [empty + bounds.map { .number($0.lowerBound) }, empty + bounds.map { .number($0.upperBound) }]
        let legend = group ?? labels
        let levels = legend.map { HeatmapAnalysis.orderedLevels(Set($0.values.prefix(length)), in: $0) } ?? []
        let styles = Dictionary(uniqueKeysWithValues: levels.enumerated().map { ($1, $0) })
        let selections = independent ? panels.map { [$0] } : [panels]
        var budget = WorkbookReading.maxCells / width
        var tables: [MinitabProjectTable] = []
        for by in selections {
            var strata: [[Cell]: [Int]] = [:]
            for row in 0..<length {
                if row.isMultiple(of: 256) { try cancellation() }
                let key = by.map { $0.values[row] }
                strata[key, default: []].append(row)
                guard strata.count <= 300 - tables.count else {
                    throw SigmaError.invalid("Одна команда PARPLOT строит до 300 графиков.")
                }
            }
            let ranks = by.map {
                Dictionary(uniqueKeysWithValues: HeatmapAnalysis.orderedLevels(Set($0.values.prefix(length)), in: $0)
                    .enumerated().map { ($1, $0) })
            }
            let ordered = strata.keys.sorted { first, second in
                guard let index = by.indices.first(where: { first[$0] != second[$0] }) else { return false }
                return ranks[index][first[index]]! < ranks[index][second[index]]!
            }
            for key in ordered {
                try cancellation()
                let rows = strata[key]!
                let assignments: [(key: Cell?, rows: [Int])]
                if mean, let group {
                    let buckets = Dictionary(grouping: rows) { group.values[$0] }
                    assignments = levels.compactMap { value in buckets[value].map { (value, $0) } }
                } else {
                    assignments = rows.map { (legend?.values[$0], [$0]) }
                }
                guard assignments.count + 2 <= budget else { throw Statistics.rangeError }
                budget -= assignments.count + 2
                var profiles: [[Cell]] = []
                for (index, assignment) in assignments.enumerated() {
                    if index.isMultiple(of: 128) { try cancellation() }
                    let row = assignment.rows[0]
                    let legendText = assignment.key.flatMap { value in legend?.displayText(for: value) }
                    let label = mean ? legendText ?? "—" : labels.map { $0.displayText(for: $0.values[row]) } ?? "Строка \(row + 1)"
                    let style = assignment.key.flatMap { styles[$0] }
                    let values: [Cell] = try variables.map { variable in
                        if !mean { return variable.values[row].map(Cell.number) ?? .missing }
                        let sample = assignment.rows.compactMap { variable.values[$0] }
                        return sample.isEmpty ? .missing : .number(try Statistics.center(sample))
                    }
                    if values.allSatisfy({ $0 == .missing }) { continue }
                    profiles.append([.text(label), legendText.map(Cell.text) ?? .missing,
                                     style.map { .number(Double($0)) } ?? .missing,
                                     mean ? .missing : .number(Double(row + 1))] + values)
                }
                if profiles.isEmpty { continue }
                let panel = by.isEmpty ? nil : zip(by, key).map { column, value in
                    "\(column.name) = \(column.displayText(for: value))"
                }.joined(separator: " · ")
                let metadata = "PARPLOT " + scale.rawValue + (legend.map { " " + $0.name } ?? "")
                tables.append(.init(section: metadata, title: panel, headers: fixedHeaders + variables.map(\.name),
                                    rows: limits + profiles))
            }
        }
        return tables
    }
}

extension ParallelCoordinates {
    struct NativePlot: Decodable {
        private struct SeriesData: Decodable {
            let ClassId: Int
            let data: [[Double?]]
            let Labels: [String]
            let GroupIndices, RowIndices: [Int]
        }
        private struct Categories: Decodable {
            let ClassId: Int
            let CategoricalLevels: [[String]]
            let Opposite: Bool
        }
        private struct ScaleData: Decodable {
            struct Bounds: Decodable { let Min, Max: Double }
            let ClassId: Int
            let Ranges: [Bounds]
        }
        private let Series: SeriesData
        private let XAxis: Categories
        private let YAxis: ScaleData
        private let DisplayLegend: Bool

        var table: MinitabProjectTable? {
            let count = Series.Labels.count, width = Series.data.count
            guard Series.ClassId == 1385, XAxis.ClassId == 1389, YAxis.ClassId == 1388,
                  !DisplayLegend, !XAxis.Opposite, Series.GroupIndices.isEmpty, Series.RowIndices.isEmpty,
                  XAxis.CategoricalLevels.count == 1, let names = XAxis.CategoricalLevels.first,
                  (2...(2048 - fixedHeaders.count)).contains(width), names.count == width,
                  YAxis.Ranges.count == width, count > 0,
                  count <= WorkbookReading.maxCells / (width + fixedHeaders.count) - 2 else { return nil }
            for (values, range) in zip(Series.data, YAxis.Ranges) {
                guard values.count == count, range.Min.isFinite, range.Max.isFinite, range.Min <= range.Max,
                      values.allSatisfy({ value in
                          guard let value else { return true }
                          return value != WorkbookReading.minitabMissingNumber && (range.Min...range.Max).contains(value)
                      }) else { return nil }
            }
            // Preserve the axis padding stored in the graph, including after worksheet edits.
            let empty = [Cell](repeating: .missing, count: fixedHeaders.count)
            var rows = [empty + YAxis.Ranges.map { Cell.number($0.Min) },
                        empty + YAxis.Ranges.map { Cell.number($0.Max) }]
            for (i, label) in Series.Labels.enumerated() {
                let values = Series.data.map { $0[i].map(Cell.number) ?? .missing }
                rows.append([.text(label), .missing, .missing, .number(Double(i + 1))] + values)
            }
            return MinitabProjectTable(section: "PARPLOT MINMAX", title: nil,
                                       headers: fixedHeaders + names, rows: rows)
        }
    }
}
