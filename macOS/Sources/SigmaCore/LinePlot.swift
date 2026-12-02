import Foundation

enum LinePlot {
    static let title = "Линейный график"

    enum Summary {
        case statistic(ColumnStatistic)
        case percentile(Double)
        case between(ClosedRange<Double>)
        case equal(Set<Cell>)

        var title: String {
            switch self {
            case .statistic(let statistic): statistic.title
            case .percentile(let p): "Процентиль " + p.formatted()
            case .between: "Процент в диапазоне"
            case .equal: "Процент выбранных значений"
            }
        }

        var acceptsText: Bool {
            switch self {
            case .statistic(.total), .statistic(.present), .statistic(.missing), .equal: true
            default: false
            }
        }

        var retainsDateUnits: Bool {
            switch self {
            case .statistic(.minimum), .statistic(.maximum), .statistic(.mean), .statistic(.median), .percentile: true
            default: false
            }
        }

        func calculate(_ cells: [Cell]) throws -> Double? {
            if case .statistic(.total) = self { return Double(cells.count) }
            let present = cells.filter { $0 != .missing }
            switch self {
            case .statistic(.present): return Double(present.count)
            case .statistic(.missing): return Double(cells.count - present.count)
            case .equal(let levels):
                return present.isEmpty ? nil : 100 * Double(present.count(where: levels.contains)) / Double(present.count)
            default: break
            }
            let values = try Statistics.observations(present.map(\.number))
            guard !values.isEmpty else { return nil }
            switch self {
            case .statistic(.sum): return values.reduce(0, +)
            case .statistic(.mean): return try Statistics.center(values)
            case .statistic(.median): return RankTests.median(values.sorted())
            case .statistic(.minimum): return values.min()
            case .statistic(.maximum): return values.max()
            case .statistic(.deviation):
                return values.count < 2 ? nil : sqrt(try Statistics.sampleVariance(values, center: Statistics.center(values)))
            case .statistic(.squares): return values.reduce(0) { $0 + $1 * $1 }
            case .statistic(.range): return values.max()! - values.min()!
            case .percentile(let p):
                let sorted = values.sorted()
                let rank = max(1, min(Double(sorted.count), p / 100 * Double(sorted.count + 1))) - 1
                let lo = Int(rank)
                let fraction = rank - Double(lo)
                if fraction == 0 { return sorted[lo] }
                return (1 - fraction) * sorted[lo] + fraction * sorted[lo + 1]
            case .between(let bounds):
                return 100 * Double(values.count(where: bounds.contains)) / Double(values.count)
            case .statistic(.total), .statistic(.present), .statistic(.missing), .equal: return nil
            }
        }
    }

    struct Options {
        var graph = TimeSeriesPlot.Options()
        var overlay = false
        var rowSeries = false
        var percent = false
        var percentWithinX = false
        var omitEmpty = false
        var omitMissing = false
        var subset: TimeSeriesPlot.Subset?
        var group: Column?
        var panel: Column?
        var frequency: Column?

        init() { graph.title = LinePlot.title }
    }

    static func reports(in sheet: Worksheet, responses: [Column], x: Column?, summary: Summary?, options: Options,
                        command: String, cancellation: () throws -> Void) throws -> [AnalysisRun] {
        let sources = responses + [x, options.group, options.panel, options.frequency].compactMap { $0 }
        let sourceIDs = sources.map(\.id)
        let length = responses.map(\.dataRowCount).max() ?? 0
        guard length > 0, Set(sourceIDs).count == sourceIDs.count,
              sources.allSatisfy({ $0.dataRowCount <= length && $0.values.count >= $0.dataRowCount }),
              options.subset?.rows.allSatisfy({ (1...length).contains($0) }) ?? true,
              !options.percentWithinX || options.percent else {
            throw SigmaError.invalid("Проверьте диапазоны, отбор строк и шкалу процентов LPLOT.")
        }
        func cell(_ column: Column, at row: Int) -> Cell {
            column.values.indices.contains(row) ? column.values[row] : .missing
        }
        var rows: [Int] = []
        var frequencies: [Int: Int] = [:]
        var total = 0
        for row in 0..<length {
            if row.isMultiple(of: 256) { try cancellation() }
            if let subset = options.subset, subset.rows.contains(row + 1) != subset.include { continue }
            if options.omitMissing, [x, options.group, options.panel].compactMap({ $0 }).contains(where: { cell($0, at: row) == .missing }) {
                continue
            }
            if let frequency = options.frequency {
                let value = cell(frequency, at: row)
                if value == .missing { continue }
                guard let number = value.number, let count = Int(exactly: number),
                      count >= 0, count <= WorkbookReading.maxCells - total else {
                    throw SigmaError.invalid("Частоты LPLOT должны быть целыми неотрицательными числами, сумма до миллиона.")
                }
                if count == 0 { continue }
                frequencies[row] = count
                total += count
            }
            rows.append(row)
        }
        guard !rows.isEmpty else { throw SigmaError.invalid("После отбора не осталось наблюдений LPLOT.") }
        let panels: [(String?, [Int])]
        if let panel = options.panel {
            let groups = Dictionary(grouping: rows) { cell(panel, at: $0) }
            panels = HeatmapAnalysis.orderedLevels(Set(groups.keys), in: panel).map {
                (panel.name + " = " + panel.displayText(for: $0), groups[$0]!)
            }
        } else {
            panels = [(nil, rows)]
        }
        let responseSets = options.overlay || summary == nil ? [responses] : responses.map { [$0] }
        guard panels.count <= 300 / responseSets.count else {
            throw SigmaError.invalid("Одна команда LPLOT строит до 300 графиков.")
        }
        var reports: [AnalysisRun] = []
        for (panel, selected) in panels {
            for responses in responseSets {
                try cancellation()
                var settings = options.graph
                settings.layout = .overlay
                settings.categoricalLinePlot = true
                if let panel { settings.subtitle = [settings.subtitle, panel].compactMap { $0 }.joined(separator: " · ") }
                let labels: [String]
                let series: [Column]
                if let summary, let x {
                    let result = try summarized(responses, x: x, rows: selected, frequencies: frequencies,
                                                summary: summary, options: options, cancellation: cancellation)
                    labels = result.labels
                    series = result.series
                    settings.xTitle = settings.xTitle ?? x.name
                    settings.yTitle = settings.yTitle ?? (options.percent ? "Процент" : summary.title
                        + (responses.count == 1 ? " (\(responses[0].name))" : ""))
                    settings.seriesLegendTitle = options.group?.name
                    if responseSets.count > 1, settings.title == title { settings.title += " · " + responses[0].name }
                } else {
                    guard summary == nil, responses.allSatisfy({ $0.kind != .text && $0.kind == responses[0].kind }) else {
                        throw SigmaError.invalid("Для рядов LPLOT выберите однотипные числовые столбцы или даты.")
                    }
                    if options.rowSeries {
                        guard selected.count <= 2_048 else { throw SigmaError.invalid("LPLOT строит до 2048 рядов.") }
                        labels = responses.map(\.name)
                        settings.seriesLegendTitle = x?.name
                        series = selected.enumerated().map { index, row in
                            Column(id: "L\(index + 1)", name: x.map { $0.displayText(for: cell($0, at: row)) } ?? "\(row + 1)",
                                   kind: responses[0].kind, values: responses.map { cell($0, at: row) },
                                   storedRowCount: responses.count, dateDisplay: responses[0].dateDisplay)
                        }
                    } else {
                        labels = selected.map { row in x.map { $0.displayText(for: cell($0, at: row)) } ?? "\(row + 1)" }
                        settings.xTitle = settings.xTitle ?? x?.name
                        series = responses.map { response in
                            Column(id: response.id, name: response.name, kind: response.kind,
                                   values: selected.map { cell(response, at: $0) },
                                   storedRowCount: selected.count, dateDisplay: response.dateDisplay)
                        }
                    }
                    settings.yTitle = settings.yTitle ?? "Значение"
                }
                settings.timeAxis.scale = .stamps([Column(id: "X", name: "", kind: .text, values: labels.map(Cell.text))])
                let present = series.filter { $0.values.contains(where: { $0.number != nil }) }
                let plot = try TimeSeriesPlot.build(present, options: settings, cancellation: cancellation)
                var report = AnalysisRun(title: settings.windowTitle ?? settings.title, worksheet: sheet.name,
                                         worksheetID: sheet.id, worksheetRevision: sheet.dataRevision,
                                         inputs: sources.map(\.name), metrics: [], timeSeriesPlot: plot)
                report.minitabSourceColumns = sourceIDs
                report.minitabCommandLines = [command]
                reports.append(report)
            }
        }
        return reports
    }

    private static func summarized(_ responses: [Column], x: Column, rows: [Int], frequencies: [Int: Int],
                                   summary: Summary, options: Options, cancellation: () throws -> Void)
        throws -> (labels: [String], series: [Column]) {
        guard summary.acceptsText || responses.allSatisfy({ $0.kind != .text }) else {
            throw SigmaError.invalid("Для выбранного показателя LPLOT нужны числа или даты.")
        }
        let cell: (Column, Int) -> Cell = { $0.values.indices.contains($1) ? $0.values[$1] : .missing }
        let group = options.group
        let xLevels = HeatmapAnalysis.orderedLevels(Set(rows.map { cell(x, $0) }), in: x)
        let levels = group.map { column in HeatmapAnalysis.orderedLevels(Set(rows.map { cell(column, $0) }), in: column) }
            ?? [.text("")]
        guard levels.count <= 2_048 / responses.count, xLevels.count <= WorkbookReading.maxCells / levels.count / responses.count else {
            throw SigmaError.invalid("Слишком много сочетаний категорий и рядов LPLOT.")
        }
        let xIndex = Dictionary(uniqueKeysWithValues: xLevels.enumerated().map { ($1, $0) })
        let groupIndex = Dictionary(uniqueKeysWithValues: levels.enumerated().map { ($1, $0) })
        var buckets: [Int: [Int]] = [:]
        for row in rows {
            let xPosition = xIndex[cell(x, row)]!
            let g = group.map { groupIndex[cell($0, row)]! } ?? 0
            buckets[g * xLevels.count + xPosition, default: []].append(row)
        }
        var series: [Column] = []
        for response in responses {
            let date = response.kind == .dateSerial && summary.retainsDateUnits && !options.percent
            for (i, level) in levels.enumerated() {
                try cancellation()
                let values = try xLevels.indices.map { index -> Cell in
                    guard let selected = buckets[i * xLevels.count + index] else { return .missing }
                    let sample = selected.flatMap { Array(repeating: cell(response, $0), count: frequencies[$0] ?? 1) }
                    guard let value = try summary.calculate(sample) else { return .missing }
                    guard value.isFinite, value != WorkbookReading.minitabMissingNumber else { throw Statistics.rangeError }
                    return .number(value)
                }
                let label = group.map { $0.displayText(for: level) }
                let name = responses.count == 1 ? label ?? response.name
                    : [response.name, label].compactMap { $0 }.joined(separator: " · ")
                series.append(Column(id: "L\(series.count + 1)", name: name, kind: date ? .dateSerial : .numeric,
                                     values: values, storedRowCount: xLevels.count, dateDisplay: date ? response.dateDisplay : nil))
            }
        }
        if options.percent {
            var totals = Array(repeating: 0.0, count: options.percentWithinX ? xLevels.count : 1)
            for column in series {
                for (index, cell) in column.values.enumerated() {
                    guard let value = cell.number else { continue }
                    guard value >= 0 else { throw SigmaError.invalid("Шкала процентов LPLOT требует неотрицательных значений.") }
                    totals[options.percentWithinX ? index : 0] += value
                }
            }
            guard totals.allSatisfy(\.isFinite) else { throw Statistics.rangeError }
            for index in series.indices {
                series[index].values = series[index].values.enumerated().map { position, cell in
                    let sum = totals[options.percentWithinX ? position : 0]
                    return cell.number.map { .number(sum > 0 ? 100 * ($0 / sum) : 0) } ?? .missing
                }
            }
        }
        let positions = xLevels.indices.filter { index in
            !options.omitEmpty || series.contains { $0.values[index] != .missing }
        }
        if positions.count != xLevels.count {
            for index in series.indices {
                series[index].values = positions.map { series[index].values[$0] }
                series[index].storedRowCount = positions.count
            }
        }
        return (positions.map { x.displayText(for: xLevels[$0]) }, series)
    }
}
