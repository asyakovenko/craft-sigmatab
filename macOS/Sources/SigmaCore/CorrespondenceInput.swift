import Foundation

extension CorrespondenceAnalysis {
    public struct Table: Codable, Equatable, Sendable {
        public let rowNames: [String]
        public let columnNames: [String]
        public let frequencies: [[Double]]

        public init(rowNames: [String], columnNames: [String], frequencies: [[Double]]) {
            self.rowNames = rowNames
            self.columnNames = columnNames
            self.frequencies = frequencies
        }

        public static func contingency(_ columns: [Column], rowNames: Column? = nil, columnNames: Column? = nil) throws -> Self {
            let count = columns.first?.dataRowCount ?? 0
            guard columns.count >= 2, count >= 2, count <= WorkbookReading.maxCells / columns.count,
                  Set(columns.map(\.id)).count == columns.count else { throw CorrespondenceAnalysis.invalidTable }
            let vectors = try columns.map { try CorrespondenceAnalysis.frequencyVector($0, count: count) }
            return Table(rowNames: try CorrespondenceAnalysis.labels(rowNames, default: (1...count).map { "Строка \($0)" }),
                         columnNames: try CorrespondenceAnalysis.labels(columnNames, default: columns.map(\.name)),
                         frequencies: (0..<count).map { index in vectors.map { $0[index] } })
        }

        public static func categories(rows: [Column], columns: [Column], rowNames: Column? = nil,
                                      columnNames: Column? = nil, cancellation: () throws -> Void = {}) throws -> Self {
            let inputs = rows + columns
            guard (1...2).contains(rows.count), (1...2).contains(columns.count),
                  Set(inputs.map(\.id)).count == inputs.count else {
                throw SigmaError.invalid("Укажите отдельные столбцы для категорий строк и столбцов.")
            }
            let count = inputs[0].dataRowCount
            guard count > 0, count <= WorkbookReading.maxCells / inputs.count,
                  inputs.allSatisfy({ $0.dataRowCount == count && $0.values.count >= count }) else {
                throw SigmaError.invalid("Категориальные столбцы должны содержать одинаковое число наблюдений.")
            }
            var observed: [([Cell], [Cell])] = []
            var rowLevels = Set<[Cell]>()
            var columnLevels = Set<[Cell]>()
            for index in 0..<count {
                if index.isMultiple(of: 1024) { try cancellation() }
                let row = rows.map { $0.values[index] }, column = columns.map { $0.values[index] }
                guard (row + column).allSatisfy({ $0 != .missing && $0.number?.isFinite != false }) else {
                    throw SigmaError.invalid("Удалите строки с пропущенными значениями перед анализом соответствий.")
                }
                rowLevels.insert(row)
                columnLevels.insert(column)
                observed.append((row, column))
            }
            guard rowLevels.count >= 2, columnLevels.count >= 2,
                  rowLevels.count <= WorkbookReading.maxCells / columnLevels.count else {
                throw CorrespondenceAnalysis.invalidTable
            }
            func ordered(_ values: Set<[Cell]>) -> [[Cell]] {
                values.sorted { $0.lexicographicallyPrecedes($1, by: Cell.levelPrecedes) }
            }
            func names(_ values: [[Cell]], input: [Column]) -> [String] {
                values.map { level in zip(input, level).map { $0.displayText(for: $1) }.joined(separator: " / ") }
            }
            let rowOrder = ordered(rowLevels), columnOrder = ordered(columnLevels)
            let rowIndex = Dictionary(uniqueKeysWithValues: rowOrder.enumerated().map { ($1, $0) })
            let columnIndex = Dictionary(uniqueKeysWithValues: columnOrder.enumerated().map { ($1, $0) })
            var counts = Array(repeating: Array(repeating: 0.0, count: columnOrder.count), count: rowOrder.count)
            for (row, column) in observed {
                if let i = rowIndex[row], let j = columnIndex[column] { counts[i][j] += 1 }
            }
            return Table(rowNames: try CorrespondenceAnalysis.labels(rowNames, default: names(rowOrder, input: rows)),
                         columnNames: try CorrespondenceAnalysis.labels(columnNames, default: names(columnOrder, input: columns)),
                         frequencies: counts)
        }
    }

    public struct Supplement: Sendable {
        let name: String
        let frequencies: [Double]

        public static func read(_ columns: [Column], names: Column? = nil, count: Int) throws -> [Self] {
            guard count > 0, columns.count <= WorkbookReading.maxCells / count else { throw invalidTable }
            let labels = try CorrespondenceAnalysis.labels(names, default: columns.map(\.name))
            return try zip(columns, labels).map { column, name in
                Supplement(name: name, frequencies: try CorrespondenceAnalysis.frequencyVector(column, count: count))
            }
        }
    }

    static func labels(_ column: Column?, default fallback: [String]) throws -> [String] {
        guard let column else { return fallback }
        guard column.kind == .text, column.dataRowCount == fallback.count, column.values.count >= fallback.count,
              column.values.prefix(fallback.count).allSatisfy({ if case .text = $0 { true } else { false } }) else {
            throw SigmaError.invalid("Число непустых текстовых меток должно совпадать с числом профилей.")
        }
        return column.values.prefix(fallback.count).map(\.text)
    }

    private static func frequencyVector(_ column: Column, count: Int) throws -> [Double] {
        let values = column.sampleNumbers.compactMap { $0 }
        guard column.kind == .numeric, values.count == count, column.dataRowCount == count,
              values.allSatisfy(validFrequency) else {
            throw SigmaError.invalid("Столбец «\(column.name)» должен содержать \(count) целых неотрицательных частот.")
        }
        return values
    }
}
