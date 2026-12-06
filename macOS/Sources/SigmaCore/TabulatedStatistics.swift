import Foundation

enum TabulatedStatistics {
    struct Measure {
        let label: String
        let column: Column?
        let statistic: HeatmapAnalysis.Statistic?
        var percent: String? = nil
        var special: WaferPlot.Options? = nil
    }

    static func report(in sheet: Worksheet, axes: [Column], rowCount: Int, columnCount: Int,
                       measures: [Measure], frequency: Column?, margins: Bool, displayedMissing: Set<String>, countedMissing: Set<String>, command: String,
                       cancellation: () throws -> Void) throws -> AnalysisRun {
        let sources = axes + measures.compactMap(\.column) + [frequency].compactMap { $0 }
        guard let length = axes.first?.values.count, length > 0,
              sources.allSatisfy({ $0.values.count == length }),
              Set(axes.map(\.id)).count == axes.count, rowCount >= 0, columnCount >= 0,
              rowCount + columnCount <= axes.count, columnCount <= 2,
              !measures.isEmpty else { throw SigmaError.invalid("Проверьте категории, длину столбцов и раскладку TABLE.") }
        let weights = try frequency.map { column in
            guard column.kind == .numeric else { throw SigmaError.invalid("Частоты должны быть числами.") }
            var total = 0
            return try column.values.map { cell -> Int in
                guard let number = cell.number, number >= 1 else { return 0 }
                // The report stores counts as Double. Keep all totals exactly representable.
                guard let weight = Int(exactly: number), weight <= (1 << 53) - 1 - total else {
                    throw SigmaError.invalid("Укажите целые частоты в пределах точного числового диапазона.")
                }
                total += weight
                return weight
            }
        }
        typealias Key = [Cell]
        struct Position: Hashable {
            let row: Key
            let column: Key
        }
        var panels: [Key: [Position: [Int]]] = [:]
        for i in 0..<length {
            if i.isMultiple(of: 1024) { try cancellation() }
            if let weights, weights[i] == 0 { continue }
            let levels = axes.map { $0.values[i] }
            let missing = zip(axes, levels).filter { $1 == .missing }.map { $0.0.id }
            guard missing.allSatisfy(displayedMissing.contains) else { continue }
            let row = Array(levels.prefix(rowCount))
            let column = Array(levels.dropFirst(rowCount).prefix(columnCount))
            let panel = Array(levels.dropFirst(rowCount + columnCount))
            for r in !row.isEmpty ? [row, []] : [row] {
                for c in !column.isEmpty ? [column, []] : [column] {
                    if r.isEmpty && zip(axes.prefix(rowCount), row).contains(where: { $1 == .missing && !countedMissing.contains($0.id) }) { continue }
                    if c.isEmpty && zip(axes.dropFirst(rowCount), column).contains(where: { $1 == .missing && !countedMissing.contains($0.id) }) { continue }
                    panels[panel, default: [:]][Position(row: r, column: c), default: []].append(i)
                }
            }
        }
        guard !panels.isEmpty else { throw SigmaError.invalid("Нет строк с заполненными категориями.") }
        func before(_ a: Key, _ b: Key) -> Bool {
            if a.isEmpty || b.isEmpty { return !a.isEmpty && b.isEmpty }
            return a.lexicographicallyPrecedes(b, by: Cell.levelPrecedes)
        }
        let axesTitle = axes.prefix(rowCount).map(\.name).joined(separator: " / ")
        var tables: [MinitabProjectTable] = []
        var remaining = WorkbookReading.maxCells
        for panel in panels.keys.sorted(by: before) {
            guard let groups = panels[panel] else { continue }
            let counts = groups.mapValues { indices in
                weights.map { weights in indices.reduce(0) { $0 + weights[$1] } } ?? indices.count
            }
            let rows = Set(groups.keys.map(\.row)).filter { margins || rowCount == 0 || !$0.isEmpty }.sorted(by: before)
            let cols = Set(groups.keys.map(\.column)).filter { margins || columnCount == 0 || !$0.isEmpty }.sorted(by: before)
            let headers = [axesTitle.isEmpty ? "Группа" : axesTitle] + cols.map { col in
                col.isEmpty ? (columnCount == 0 ? "Значение" : "Всего") : col.map(\.text).joined(separator: " / ")
            }
            guard headers.count <= 2048, rows.count <= remaining / headers.count / measures.count else {
                throw SigmaError.invalid("Сводная таблица превышает допустимый размер.")
            }
            remaining -= rows.count * headers.count * measures.count
            for measure in measures {
                let cells = try rows.map { row -> [Cell] in
                    try cancellation()
                    let label = row.isEmpty ? "Всего" : row.map(\.text).joined(separator: " / ")
                    return [.text(label)] + (try cols.map { col -> Cell in
                        let position = Position(row: row, column: col)
                        let count = counts[position] ?? 0
                        let indices = groups[position] ?? []
                        if let percent = measure.percent {
                            let excluded = zip(axes.prefix(rowCount), row).contains { $1 == .missing && !countedMissing.contains($0.id) }
                                || zip(axes.dropFirst(rowCount), col).contains { $1 == .missing && !countedMissing.contains($0.id) }
                            let denominator = counts[Position(row: percent == "ROWPERCENTS" ? row : [],
                                                              column: percent == "COLPERCENTS" ? col : [])] ?? 0
                            return excluded || denominator == 0 ? .missing : .number(100 * Double(count) / Double(denominator))
                        }
                        guard let source = measure.column else { return .number(Double(count)) }
                        let value: Double?
                        if let weights {
                            value = try weightedValue(measure, column: source, indices: indices, weights: weights)
                        } else if let options = measure.special {
                            value = try options.value(of: indices.map { source.values[$0] })
                        } else if let statistic = measure.statistic {
                            value = try HeatmapAnalysis.summarize(indices.map { source.values[$0] }, by: statistic)
                        } else {
                            return .number(Double(count))
                        }
                        let scale = measure.special?.statistic.isProportion == true ? 100.0 : 1.0
                        return value.map { .number($0 * scale) } ?? .missing
                    })
                }
                let section = zip(axes.dropFirst(rowCount + columnCount), panel)
                    .map { "\($0.name) = \($1.text)" }.joined(separator: ", ")
                tables.append(.init(section: section.isEmpty ? nil : section, title: measure.label, headers: headers, rows: cells))
            }
        }
        var seen = Set<String>()
        let unique = sources.filter { seen.insert($0.id).inserted }
        var run = AnalysisRun(title: "Сводная статистика · " + axes.map(\.name).joined(separator: " × "),
                              worksheet: sheet.name, worksheetID: sheet.id, worksheetRevision: sheet.dataRevision,
                              inputs: unique.map(\.name), metrics: [])
        run.minitabSourceColumns = unique.map(\.id)
        run.minitabCommandLines = command.components(separatedBy: .newlines)
        run.minitabTables = tables
        return run
    }

    private static func weightedValue(_ measure: Measure, column: Column, indices: [Int], weights: [Int]) throws -> Double? {
        let present = indices.filter { column.values[$0] != .missing }
        let n = present.reduce(0) { $0 + weights[$1] }
        if measure.statistic == .count { return Double(n) }
        if measure.statistic == .missing { return Double(indices.reduce(0) { $0 + weights[$1] } - n) }
        guard n > 0 else { return nil }
        let values = try present.map { i -> (value: Double, weight: Int) in
            guard let value = column.values[i].number, value.isFinite else { throw Statistics.rangeError }
            return (value, weights[i])
        }
        func percentile(_ percent: Double) -> Double {
            let sorted = values.sorted { $0.value < $1.value }
            let rank = min(Double(n - 1), max(0, Double(n + 1) * (percent / 100) - 1))
            let lower = Int(rank), upper = min(n - 1, lower + 1)
            var end = 0, lowValue = sorted[0].value
            for item in sorted {
                let start = end
                end += item.weight
                if start <= lower && lower < end { lowValue = item.value }
                if upper < end {
                    let part = rank - Double(lower)
                    return lowValue * (1 - part) + item.value * part
                }
            }
            return sorted[sorted.count - 1].value
        }
        let result: Double
        if let special = measure.special {
            switch special.statistic {
            case .percentile: result = percentile(special.percentile)
            case .between:
                let hits = values.filter { (special.first...special.second).contains($0.value) }
                result = Double(hits.reduce(0) { $0 + $1.weight }) / Double(n)
            case .equal:
                let accepted = Set(special.equality)
                let hits = values.filter { accepted.contains($0.value) }
                result = Double(hits.reduce(0) { $0 + $1.weight }) / Double(n)
            default: throw Statistics.rangeError
            }
        } else {
            switch measure.statistic {
            case .median: result = percentile(50)
            case .minimum: result = values.map(\.value).min()!
            case .maximum: result = values.map(\.value).max()!
            case .sum: result = values.reduce(0) { $0 + $1.value * Double($1.weight) }
            case .mean, .deviation:
                let anchor = values[0].value
                let mean = anchor + values.reduce(0) { $0 + ($1.value - anchor) * (Double($1.weight) / Double(n)) }
                if measure.statistic == .mean { result = mean }
                else {
                    guard n > 1 else { return nil }
                    let variance = values.reduce(0.0) { sum, item in
                        let difference = item.value - mean
                        return sum + difference * difference * (Double(item.weight) / Double(n - 1))
                    }
                    result = sqrt(variance)
                }
            default: throw Statistics.rangeError
            }
        }
        guard result.isFinite else { throw Statistics.rangeError }
        return result
    }
}
