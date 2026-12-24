import Foundation
import SigmaCore

enum ResultDocumentFormat: String, Sendable {
    case html, rtf

    func encode(_ blocks: [ResultRTF.Block]) throws -> Data {
        switch self {
        case .html: try ResultHTML.encode(blocks)
        case .rtf: try ResultRTF.encode(blocks)
        }
    }
}

@MainActor
enum ResultDocumentExport {
    static func blocks(for run: AnalysisRun, source: ResultOutputExport.Source, fittedHistogramBars: Bool? = nil,
                       parallelHighlights: [Int: Int] = [:], brushedRows: IndexSet = [],
                       timeSeriesCursors: [String: Int] = [:]) throws -> [ResultRTF.Block] {
        let parts = try ResultOutputExport.prepare(run, source: source)
        var blocks: [ResultRTF.Block] = []
        for part in parts {
            switch part {
            case .text(let value): blocks.append(.text(value))
            case .preformatted(let value): blocks.append(.preformatted(value))
            case .graph(let graph):
                let png = try ResultGraphExport.png(graph, showsTitle: graph.title != run.title, highlightedRows: brushedRows)
                blocks.append(contentsOf: try ResultGraphExport.pages(png).map(ResultRTF.Block.image))
            case .histogram(let bins): blocks.append(.image(try ResultGraphExport.histogram(bins)))
            case .fittedHistogram(let table):
                guard let plot = FittedHistogram(table: table) else { throw SigmaError.invalid("Не удалось подготовить гистограмму.") }
                blocks.append(contentsOf: try ResultGraphExport.fittedHistogram(plot, showsBars: fittedHistogramBars ?? plot.showsBars).map(ResultRTF.Block.image))
                let rows = plot.groups.map { group in
                    [group.label, String(group.count), group.mean.formatted(.number.precision(.significantDigits(1...7))),
                     group.deviation?.formatted(.number.precision(.significantDigits(1...7))) ?? "—"]
                }
                blocks.append(.headedTable(headers: ["Группа", "N", "Среднее", "Ст. откл."], rows: rows))
                if plot.groups.contains(where: { ($0.deviation ?? 0) <= 0 }) {
                    blocks.append(.text("Для нормальной кривой нужно положительное стандартное отклонение."))
                }
            case .histogramGraph(let graph):
                blocks.append(contentsOf: try ResultGraphExport.importedHistogram(graph, showsTitle: graph.title != run.title).map(ResultRTF.Block.image))
            case .ecdf(let tables):
                blocks.append(contentsOf: try ResultGraphExport.ecdf(tables, inputs: run.inputs).map(ResultRTF.Block.image))
            case .marginalPlot(let tables):
                blocks.append(contentsOf: try ResultGraphExport.marginal(tables).map(ResultRTF.Block.image))
                if let plot = MarginalPlot(tables: tables) {
                    for item in plot.denseHistogramAxes {
                        blocks.append(.text("Частоты гистограммы · " + item.label))
                        blocks.append(.headedTable(headers: ["Нижняя граница", "Верхняя граница", "Частота"],
                                                   rows: MarginalPlot.histogramRows(item.axis)))
                    }
                }
            case .bubblePlot(let tables):
                blocks.append(contentsOf: try ResultGraphExport.bubble(tables).map(ResultRTF.Block.image))
            case .binnedScatter(let tables):
                blocks.append(contentsOf: try ResultGraphExport.binnedScatter(tables).map(ResultRTF.Block.image))
            case .correlogram(let tables):
                blocks.append(contentsOf: try ResultGraphExport.correlogram(tables).map(ResultRTF.Block.image))
            case .parallelCoordinates(let tables):
                blocks.append(contentsOf: try ResultGraphExport.parallelCoordinates(tables, highlights: parallelHighlights))
            case .symmetryPlot(let points, let histogram):
                blocks.append(contentsOf: try ResultGraphExport.symmetry(points, histogram: histogram, brushedRows: brushedRows).map(ResultRTF.Block.image))
            case .variability(let tables):
                blocks.append(contentsOf: try ResultGraphExport.variability(tables, brushedRows: brushedRows).map(ResultRTF.Block.image))
                blocks.append(contentsOf: try ResultTableExport.blocks(for: tables[1]).dropFirst())
            case .twoVarianceSummary(let summary):
                blocks.append(contentsOf: try ResultGraphExport.pages(ResultGraphExport.twoVarianceSummary(summary)).map(ResultRTF.Block.image))
                func rows(_ intervals: [TwoVarianceSummary.Interval]) -> [[String]] {
                    intervals.map { item in
                        [item.label, Cell.number(item.estimate).text, item.lower.map { Cell.number($0).text } ?? "—",
                         item.upper.map { Cell.number($0).text } ?? "—", item.p.map { Cell.number($0).text } ?? "—"]
                    }
                }
                blocks.append(.text("Интервалы отношения"))
                blocks.append(.headedTable(headers: ["Метод", "Оценка", "Нижняя граница", "Верхняя граница", "p-value"], rows: rows(summary.ratios)))
                blocks.append(.text("Интервалы выборок"))
                blocks.append(.headedTable(headers: ["Выборка", "Оценка", "Нижняя граница", "Верхняя граница", "p-value"], rows: rows(summary.samples)))
            case .timeSeriesGraph(let plot):
                if plot.options.title != run.title { blocks.append(.text(plot.options.title)) }
                if run.inputs != plot.series.map(\.name) { blocks.append(.text("Ряды: " + plot.series.map(\.name).joined(separator: " · "))) }
                if plot.options.showLegend, let ids = plot.groupIDs {
                    let used = Set(plot.facets.flatMap(\.rows).map { ids[$0] }).sorted()
                    if !used.isEmpty { blocks.append(.text("Группы: " + used.map { plot.groupNames[$0] }.joined(separator: " · "))) }
                }
                blocks.append(contentsOf: try ResultGraphExport.timeSeries(plot, cursors: timeSeriesCursors, brushedRows: brushedRows).map(ResultRTF.Block.image))
                let charts = plot.options.layout == .overlay ? [Array(plot.series.indices)] : plot.series.indices.map { [$0] }
                for facet in plot.facets {
                    for indices in charts {
                        let key = TimeSeriesPlotView.cursorKey(facet: facet.id, indices: indices)
                        guard let selection = timeSeriesCursors[key] else { continue }
                        let prefix = facet.title.isEmpty ? "" : facet.title + " · "
                        blocks.append(.text(prefix + TimeSeriesPlotView.inspection(result: plot, facet: facet, indices: indices, selected: selection)))
                    }
                }
            case .areaGraph(let plot):
                if plot.options.title != run.title { blocks.append(.text(plot.options.title)) }
                if plot.options.showLegend && run.inputs != plot.series.map(\.name) {
                    blocks.append(.text("Ряды: " + plot.series.map(\.name).joined(separator: " · ")))
                }
                blocks.append(contentsOf: try ResultGraphExport.area(plot, cursors: timeSeriesCursors).map(ResultRTF.Block.image))
                let indices = Array(plot.series.indices)
                for facet in plot.facets {
                    let key = TimeSeriesPlotView.cursorKey(facet: facet.id, indices: indices)
                    guard let selection = timeSeriesCursors[key] else { continue }
                    let row = plot.usesOriginalIndex ? selection : facet.rows[selection]
                    let prefix = facet.title.isEmpty ? "" : facet.title + " · "
                    guard !plot.usesOriginalIndex || facet.rows.contains(row) else {
                        blocks.append(.text(prefix + "Строка \(row + 1) вне выборки"))
                        continue
                    }
                    let labels = plot.options.timeAxis.scale?.labels(for: row + 1).compactMap { $0 }.joined(separator: " · ") ?? ""
                    let values = plot.series.map { column in
                        let cell = column.values.indices.contains(row) ? column.values[row] : .missing
                        return column.name + ": " + column.displayText(for: cell)
                    }
                    blocks.append(.text(prefix + "Строка \(row + 1)" + (labels.isEmpty ? "" : " · " + labels) + " · " + values.joined(separator: " · ")))
                }
            case .fishbone(let tables):
                guard let chart = Fishbone(tables: tables) else { throw SigmaError.invalid("Не удалось подготовить диаграмму Исикавы.") }
                blocks.append(contentsOf: try ResultGraphExport.fishbone(chart).map(ResultRTF.Block.image))
                if !chart.effect.isEmpty { blocks.append(.text("Следствие: " + chart.effect)) }
                for branch in chart.branches {
                    blocks.append(.text("Ветвь \(branch.number): " + branch.label))
                    for cause in branch.causes {
                        blocks.append(.text("Причина: " + cause.label))
                        blocks.append(contentsOf: cause.subcauses.map { .text("Подпричина: " + $0) })
                    }
                }
            case .dotFigure(let tables):
                blocks.append(contentsOf: try ResultGraphExport.dotFigure(tables).map(ResultRTF.Block.image))
            case .categoryGraph(let graph):
                blocks.append(contentsOf: try ResultGraphExport.category(graph, showsTitle: graph.title != run.title).map(ResultRTF.Block.image))
            case .correlationPlot(let tables):
                guard let plot = CorrelationMatrixPlot(tables: tables) else {
                    throw SigmaError.invalid("Не удалось подготовить матрицу диаграмм для экспорта.")
                }
                let count = plot.names.count - (plot.boundaryLabels && plot.layout != .FULL ? 1 : 0)
                let pages = (count + 2) / 3
                for y in 0..<pages {
                    for x in 0..<pages {
                        blocks.append(.image(try ResultGraphExport.correlation(plot, xPage: x, yPage: y)))
                    }
                }
            case .controlChart(let series): blocks.append(.image(try ResultGraphExport.controlChart(series, lines: run.minitabCommandLines ?? [])))
            case .normalityPlot(let result): blocks.append(.image(try ResultGraphExport.normality(result)))
            case .tTestPlots(let plots): blocks.append(.image(try ResultGraphExport.tTest(plots)))
            case .metrics(let metrics):
                blocks.append(.table(metrics.map { metric in
                    let value = metric.value != 0 && abs(metric.value) < 0.001
                        ? metric.value.formatted(.number.notation(.scientific).precision(.significantDigits(1...8)))
                        : metric.value.formatted(.number.precision(.significantDigits(1...10)))
                    return [metric.name, value]
                }))
            case .stemTable(let table): blocks.append(contentsOf: try ResultTableExport.blocks(for: table, wrapsStemLeaves: true))
            case .table(let table): blocks.append(contentsOf: try ResultTableExport.blocks(for: table))
            case .displayedTable(let table): blocks.append(contentsOf: try ResultTableExport.blocks(for: table, missing: "*"))
            case .triangularTable(let table): blocks.append(contentsOf: try ResultTableExport.blocks(for: table, hidesUpperTriangle: true))
            }
        }
        return blocks
    }
}
