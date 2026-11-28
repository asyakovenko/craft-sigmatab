import Foundation

public enum SeriesTransforms {
    public static func lag(_ source: Column, by count: Int) throws -> Column {
        let rows = try length(source, lag: count)
        let values = Array(repeating: Cell.missing, count: count)
            + source.values.prefix(rows - count)
            + Array(repeating: Cell.missing, count: source.values.count - rows)
        return Column(id: source.id, name: "\(source.name)_Lag\(count)", kind: source.kind,
                      values: values, storedRowCount: rows, dateDisplay: source.dateDisplay)
    }

    public static func differences(_ source: Column, by count: Int, cancellation: () throws -> Void = {}) throws -> Column {
        guard source.kind == .numeric else { throw SigmaError.invalid("Для разностей выберите числовой ряд.") }
        let rows = try length(source, lag: count)
        var values = Array(repeating: Cell.missing, count: source.values.count)
        for row in count..<rows {
            if row.isMultiple(of: 1024) { try cancellation() }
            guard let current = source.values[row].number, let previous = source.values[row - count].number else { continue }
            let difference = current - previous
            guard difference.isFinite else { throw Statistics.rangeError }
            values[row] = .number(difference)
        }
        return Column(id: source.id, name: "\(source.name)_Diff\(count)", kind: .numeric,
                      values: values, storedRowCount: rows)
    }

    public static func lagCounts(_ specifications: [String], for source: Column,
                                 resolve: (String) throws -> Int? = { Int($0) }) throws -> [Int] {
        let error = SigmaError.invalid("Для «\(source.name)» укажите уникальные положительные лаги меньше длины ряда.")
        let rows = source.dataRowCount
        var counts: [Int] = []
        var seen = Set<Int>()
        for specification in specifications {
            let ends = specification.split(separator: ":", omittingEmptySubsequences: false).map(String.init)
            guard (1...2).contains(ends.count), let first = try resolve(ends[0]), let last = try resolve(ends[ends.count - 1]),
                  first > 0, last < rows, first <= last, last - first < 2_048 else { throw error }
            for value in first...last {
                guard counts.count < 2_048, seen.insert(value).inserted else { throw error }
                counts.append(value)
            }
        }
        guard !counts.isEmpty else { throw error }
        return counts
    }

    public static func lagColumns(_ groups: [(Column, [Int])], includeSource: Bool = false,
                                  existingColumns: Int = 0, cancellation: () throws -> Void = {}) throws -> [Column] {
        let count = groups.reduce(existingColumns) { $0 + $1.1.count + (includeSource ? 1 : 0) }
        let rows = groups.first?.0.values.count ?? 0
        guard rows > 0, count > existingColumns, count <= 2_048, rows <= WorkbookReading.maxCells / count,
              groups.allSatisfy({ $0.0.values.count == rows }) else {
            throw SigmaError.invalid("Выберите ряды одинаковой длины. Проверьте лимит размера листа.")
        }
        var result: [Column] = []
        for (source, counts) in groups {
            if includeSource { result.append(source) }
            for count in counts {
                try cancellation()
                result.append(try lag(source, by: count))
            }
        }
        for index in result.indices { result[index].id = "C\(index + 1)" }
        return result
    }

    private static func length(_ source: Column, lag: Int) throws -> Int {
        let rows = source.dataRowCount
        guard lag > 0, lag < rows, rows <= source.values.count else {
            throw SigmaError.invalid("Лаг должен быть положительным и меньше длины ряда.")
        }
        return rows
    }
}
