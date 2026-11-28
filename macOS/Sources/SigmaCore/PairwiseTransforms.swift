import Foundation

public enum PairwiseTransforms {
    public enum Method: Sendable {
        case averages, differences, slopes

        var outputName: String {
            switch self {
            case .averages: "Среднее"
            case .differences: "Разность"
            case .slopes: "Наклон"
            }
        }
    }

    public static func calculate(_ method: Method, first: Column, second: Column? = nil,
                                 includeRows: Bool, cancellation: () throws -> Void = {}) throws -> [Column] {
        let left = try numericValues(first)
        let right: [Double?]
        if method == .averages {
            right = []
        } else {
            guard let second else { throw SigmaError.invalid("Выберите второй числовой столбец.") }
            right = try numericValues(second)
        }
        let n = left.count
        let width = includeRows ? 3 : 1
        let count: Int
        switch method {
        case .averages: count = n * (n + 1) / 2
        case .differences: count = n * right.count
        case .slopes:
            guard n >= 2 else { throw SigmaError.invalid("Для попарных наклонов нужны две строки отклика.") }
            count = n * (n - 1) / 2
        }
        guard count <= WorkbookReading.maxCells / width else {
            throw SigmaError.invalid("Попарные результаты превышают лимит ячеек проекта.")
        }
        var results: [Cell] = [], firstRows: [Cell] = [], secondRows: [Cell] = []
        results.reserveCapacity(count)
        if includeRows {
            firstRows.reserveCapacity(count)
            secondRows.reserveCapacity(count)
        }
        func append(_ i: Int, _ j: Int, _ value: Double?) throws {
            if results.count.isMultiple(of: 256) { try cancellation() }
            if let value, !value.isFinite { throw Statistics.rangeError }
            results.append(value.map(Cell.number) ?? .missing)
            if includeRows {
                firstRows.append(.number(Double(i + 1)))
                secondRows.append(.number(Double(j + 1)))
            }
        }
        switch method {
        case .averages:
            for j in left.indices {
                for i in 0...j {
                    let average = combine(left[i], left[j]) { a, b in
                        let sum = a + b
                        return sum.isFinite ? sum / 2 : RankTests.midpoint(a, b)
                    }
                    try append(i, j, average)
                }
            }
        case .differences:
            for i in left.indices {
                for j in right.indices { try append(i, j, combine(left[i], right[j], -)) }
            }
        case .slopes:
            let x = right.prefix(n) + Array(repeating: nil, count: max(0, n - right.count))
            for i in 1..<n {
                for j in 0..<i { try append(i, j, slope(y1: left[j], y2: left[i], x1: x[j], x2: x[i])) }
            }
        }
        var columns = [Column(id: "C1", name: method.outputName, kind: .numeric, values: results, storedRowCount: count)]
        if includeRows {
            columns.append(Column(id: "C2", name: "Строка i", kind: .numeric, values: firstRows, storedRowCount: count))
            columns.append(Column(id: "C3", name: "Строка j", kind: .numeric, values: secondRows, storedRowCount: count))
        }
        return columns
    }

    private static func numericValues(_ column: Column) throws -> [Double?] {
        let count = column.dataRowCount
        guard column.kind == .numeric, count <= column.values.count, count <= WorkbookReading.maxCells else {
            throw SigmaError.invalid("Выберите числовой столбец допустимой длины.")
        }
        return try column.values.prefix(count).map { cell in
            if cell == .missing { return nil }
            guard let number = cell.number, number.isFinite else { throw Statistics.rangeError }
            return number
        }
    }

    private static func combine(_ first: Double?, _ second: Double?, _ operation: (Double, Double) -> Double) -> Double? {
        guard let first, let second else { return nil }
        return operation(first, second)
    }

    private static func slope(y1: Double?, y2: Double?, x1: Double?, x2: Double?) -> Double? {
        guard let y1, let y2, let x1, let x2, x1 != x2 else { return nil }
        let dx = x2 - x1, dy = y2 - y1
        if dx.isFinite && dy.isFinite { return dy / dx }
        return (y2 / 2 - y1 / 2) / (x2 / 2 - x1 / 2)
    }
}
