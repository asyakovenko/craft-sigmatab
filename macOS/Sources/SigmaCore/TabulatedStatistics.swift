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
                       measures: [Measure], margins: Bool, displayedMissing: Set<String>, countedMissing: Set<String>, command: String,
                       cancellation: () throws -> Void) throws -> AnalysisRun {
        let sources = axes + measures.compactMap(\.column)
        guard let length = axes.first?.values.count, length > 0,
              sources.allSatisfy({ $0.values.count == length }),
              Set(axes.map(\.id)).count == axes.count, rowCount >= 0, columnCount >= 0,
              rowCount + columnCount <= axes.count, columnCount <= 2,
              !measures.isEmpty else { throw SigmaError.invalid("Проверьте категории, длину столбцов и раскладку TABLE.") }
        typealias Key = [Cell]
        struct Position: Hashable {
            let row: Key
            let column: Key
        }
        var panels: [Key: [Position: [Int]]] = [:]
        for i in 0..<length {
            if i.isMultiple(of: 1024) { try cancellation() }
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
                        let indices = groups[Position(row: row, column: col)] ?? []
                        if let percent = measure.percent {
                            let excluded = zip(axes.prefix(rowCount), row).contains { $1 == .missing && !countedMissing.contains($0.id) }
                                || zip(axes.dropFirst(rowCount), col).contains { $1 == .missing && !countedMissing.contains($0.id) }
                            let denominator = groups[Position(row: percent == "ROWPERCENTS" ? row : [],
                                                              column: percent == "COLPERCENTS" ? col : [])]?.count ?? 0
                            return excluded || denominator == 0 ? .missing : .number(100 * Double(indices.count) / Double(denominator))
                        }
                        if let options = measure.special, let source = measure.column {
                            return try options.value(of: indices.map { source.values[$0] }).map(Cell.number) ?? .missing
                        }
                        guard let source = measure.column, let statistic = measure.statistic else {
                            return .number(Double(indices.count))
                        }
                        return try HeatmapAnalysis.summarize(indices.map { source.values[$0] }, by: statistic)
                            .map(Cell.number) ?? .missing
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
}
