import Foundation

public struct Correlogram {
    public static let title = "Коррелограмма"

    public let panel: String?
    public let xLabels: [String]
    public let yLabels: [String]
    public let coefficients: [[Double?]]
    public let gradient: GraphColorGradient
    public let showsValues: Bool

    public var colorRange: ClosedRange<Double> {
        guard gradient != .diverging else { return -1...1 }
        let signs = Self.signs(coefficients)
        if signs.negative && signs.positive { return -1...1 }
        return signs.negative || (!signs.positive && gradient == .descending) ? -1...0 : 0...1
    }

    public init?(table: MinitabProjectTable) {
        guard let metadata = table.section?.split(separator: " "), metadata.count == 3,
              metadata[0] == "GCORRELATION", let number = Int(metadata[1]),
              let gradient = GraphColorGradient(rawValue: number),
              metadata[2] == "R" || metadata[2] == "NOSTATS",
              (2...2048).contains(table.headers.count), table.headers.first == "Переменная",
              table.rows.count == table.headers.count - 1,
              table.rows.count <= WorkbookReading.maxCells / table.headers.count else { return nil }
        var labels: [String] = [], values: [[Double?]] = []
        for (index, row) in table.rows.enumerated() {
            guard row.count == table.headers.count, case .text(let label) = row[0],
                  row.dropFirst().prefix(index + 1).allSatisfy({
                      $0 == .missing || $0.number.map { (-1...1).contains($0) } == true
                  }), row.dropFirst(index + 2).allSatisfy({ $0 == .missing }) else { return nil }
            labels.append(label)
            values.append(row.dropFirst().prefix(index + 1).map(\.number))
        }
        panel = table.title
        xLabels = Array(table.headers.dropFirst())
        yLabels = labels
        coefficients = values
        self.gradient = gradient
        showsValues = metadata[2] == "R"
    }

    static func tables(inputs: [Column], groups: [Column], independent: Bool, gradient: GraphColorGradient?,
                       showsValues: Bool, cancellation: () throws -> Void) throws -> [MinitabProjectTable] {
        let number = inputs.count
        guard (2...2048).contains(number), Set(inputs.map(\.id)).count == number,
              inputs.allSatisfy({ $0.kind == .numeric }) else {
            throw SigmaError.invalid("Для GCORRELATION выберите как минимум два разных числовых столбца.")
        }
        func length(_ column: Column) -> Int { max(column.dataRowCount, column.values.count) }
        let lengthByColumn = (inputs + groups).map(length)
        let rows = lengthByColumn[0]
        guard rows > 0, lengthByColumn.allSatisfy({ $0 == rows }), groups.allSatisfy({ $0.kind != .dateSerial }) else {
            throw SigmaError.invalid("Для GCORRELATION нужны столбцы одинаковой длины. Для группировки используйте числа или текст.")
        }
        let names = inputs.map(\.name)
        let headers = ["Переменная"] + names.dropLast()
        let cellsPerPanel = number * (number - 1)
        let groupingSets = independent ? groups.map { [$0] } : [groups]
        var remaining = WorkbookReading.maxCells
        var result: [MinitabProjectTable] = []
        for grouping in groupingSets {
            let selections: [([Cell], [Int]?)]
            if grouping.isEmpty {
                selections = [([], nil)]
            } else {
                var byKey: [[Cell]: [Int]] = [:]
                for row in 0..<rows {
                    if row.isMultiple(of: 1024) { try cancellation() }
                    let key = grouping.map { $0.values.indices.contains(row) ? $0.values[row] : .missing }
                    if byKey[key] == nil {
                        guard byKey.count < remaining / cellsPerPanel else { throw Statistics.rangeError }
                    }
                    byKey[key, default: []].append(row)
                }
                let order = byKey.keys.sorted { $0.lexicographicallyPrecedes($1, by: Cell.levelPrecedes) }
                selections = order.map { ($0, byKey[$0]) }
            }
            for (key, selection) in selections {
                guard remaining >= cellsPerPanel else { throw Statistics.rangeError }
                remaining -= cellsPerPanel
                let values = try (1..<number).map { row in
                    try (0..<row).map { column in
                        try cancellation()
                        return try CorrelationAnalysis.calculate(inputs[row], inputs[column], spearman: false, quantile: nil,
                                                                 rows: selection, cancellation: cancellation).coefficient
                    }
                }
                let signs = Self.signs(values)
                let kind = gradient ?? (signs.negative ? (signs.positive ? .diverging : .descending) : .ascending)
                let panel = grouping.isEmpty ? nil : zip(grouping, key).map { column, value in
                    "\(column.name) = \(column.displayText(for: value))"
                }.joined(separator: " · ")
                let table = values.enumerated().map { index, row in
                    [Cell.text(names[index + 1])] + row.map { $0.map(Cell.number) ?? .missing }
                        + [Cell](repeating: .missing, count: number - 2 - index)
                }
                result.append(.init(section: "GCORRELATION \(kind.rawValue) \(showsValues ? "R" : "NOSTATS")",
                                    title: panel, headers: headers, rows: table))
            }
        }
        return result
    }

    private static func signs(_ values: [[Double?]]) -> (negative: Bool, positive: Bool) {
        let entries = values.lazy.joined()
        return (entries.contains { ($0 ?? 0) < 0 }, entries.contains { ($0 ?? 0) > 0 })
    }
}
