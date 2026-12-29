import AppKit
import ImageIO
import SigmaCore
import SwiftUI

@MainActor
enum ResultGraphExport {
    private struct ImageBudget {
        private var remainingPixels = 32_000_000
        private var remainingBytes = 32 * 1024 * 1024

        mutating func claim(_ image: Data) throws {
            guard image.count <= remainingBytes,
                  let source = CGImageSourceCreateWithData(image as CFData, nil),
                  let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
                  let width = properties[kCGImagePropertyPixelWidth] as? Int,
                  let height = properties[kCGImagePropertyPixelHeight] as? Int,
                  width > 0, height > 0, width <= remainingPixels / height else {
                throw SigmaError.invalid("Общий размер графиков слишком велик для экспорта.")
            }
            remainingBytes -= image.count
            remainingPixels -= width * height
        }
    }
    static func png(_ graph: MinitabProjectGraph, showsTitle: Bool = true, panelRange: Range<Int>? = nil,
                    highlightedRows: IndexSet = []) throws -> Data {
        try render(MinitabImportedGraphView(graph: graph, showTitle: showsTitle, panelRange: panelRange, highlightedRows: highlightedRows))
    }

    static func histogram(_ bins: [HistogramBin]) throws -> Data {
        try render(HistogramPlotView(bins: bins, accent: .workspaceAccent))
    }

    static func twoVarianceSummary(_ summary: TwoVarianceSummary) throws -> Data {
        try render(TwoVarianceSummaryView(summary: summary))
    }

    static func importedHistogram(_ graph: MinitabProjectGraph, showsTitle: Bool) throws -> [Data] {
        guard let histogram = graph.histograms?.first, !histogram.panels.isEmpty else {
            throw SigmaError.invalid("Не удалось подготовить гистограмму.")
        }
        return try stride(from: 0, to: histogram.panels.count, by: 2).flatMap { start in
            try pages(png(graph, showsTitle: showsTitle, panelRange: start..<min(start + 2, histogram.panels.count)))
        }
    }

    static func fittedHistogram(_ plot: FittedHistogram, showsBars: Bool) throws -> [Data] {
        let pageCount = (plot.groups.count + 9) / 10
        guard pageCount > 0, pageCount <= 32_000_000 / (720 * 270) else {
            throw SigmaError.invalid("Слишком много групп для экспорта гистограммы.")
        }
        return try stride(from: 0, to: plot.groups.count, by: 10).flatMap { start in
            let range = start..<min(start + 10, plot.groups.count)
            return try pages(render(FittedHistogramView(plot: plot, bars: .constant(showsBars), legendRange: range)))
        }
    }

    static func ecdf(_ tables: [MinitabProjectTable], inputs: [String]) throws -> [Data] {
        guard EmpiricalCDF.safeForExport(tables) else { throw SigmaError.invalid("Не удалось подготовить график ECDF.") }
        if tables.contains(where: EmpiricalCDF.isPanelTable) {
            let panels = EmpiricalCDF.panels(in: tables)
            guard !panels.isEmpty else {
                throw SigmaError.invalid("Не удалось подготовить панели ECDF.")
            }
            var output: [Data] = [], budget = ImageBudget()
            if panels.contains(where: { $0.plot.series.count > 10 }) {
                for panel in panels {
                    for start in stride(from: 0, to: panel.plot.series.count, by: 10) {
                        let range = start..<min(start + 10, panel.plot.series.count)
                        let view = VStack(alignment: .leading, spacing: 5) {
                            ECDFPanelHeader(plot: panel.plot)
                            if !panel.name.isEmpty { Text(panel.name).font(.subheadline) }
                            EmpiricalCDFView(plot: panel.plot, inputs: inputs, brushing: nil, legendRange: range, showAnnotations: false)
                            ECDFPanelFootnotes(plot: panel.plot)
                        }
                        for image in try pages(render(view)) { try budget.claim(image); output.append(image) }
                    }
                }
            } else {
                for start in stride(from: 0, to: panels.count, by: 4) {
                    let end = min(start + 4, panels.count)
                    let view = VStack(alignment: .leading, spacing: 10) {
                        ECDFPanelHeader(plot: panels[start].plot)
                        panelGrid(count: end - start, layout: panels[start].layout, columnLimit: 2) { index in
                            let panel = panels[start + index]
                            if !panel.name.isEmpty { Text(panel.name).font(.subheadline) }
                            EmpiricalCDFView(plot: panel.plot, inputs: inputs, brushing: nil, showAnnotations: false)
                        }
                        ECDFPanelFootnotes(plot: panels[start].plot)
                    }
                    for image in try pages(render(view)) { try budget.claim(image); output.append(image) }
                }
            }
            return output
        }
        guard let plot = EmpiricalCDF(tables: tables), !plot.series.isEmpty else {
            throw SigmaError.invalid("Не удалось подготовить график ECDF.")
        }
        return try stride(from: 0, to: plot.series.count, by: 10).flatMap { start in
            let range = start..<min(start + 10, plot.series.count)
            return try pages(render(EmpiricalCDFView(plot: plot, inputs: inputs, brushing: nil, legendRange: range)))
        }
    }

    static func marginal(_ tables: [MinitabProjectTable]) throws -> [Data] {
        guard let plot = MarginalPlot(tables: tables) else {
            throw SigmaError.invalid("Не удалось подготовить диаграмму рассеяния.")
        }
        if plot.groupLabels.isEmpty {
            return try pages(render(MarginalPlotView(plot: plot, accent: .accentColor, isDocumentImage: true)))
        }
        // Each page contains at least the 720 × 275 scatterplot; both encoders cap total pixels.
        let pageCount = (plot.groupLabels.count + 9) / 10
        guard pageCount <= 32_000_000 / (720 * 275) else {
            throw SigmaError.invalid("Слишком много групп для экспорта графика.")
        }
        return try stride(from: 0, to: plot.groupLabels.count, by: 10).flatMap { start in
            let range = start..<min(start + 10, plot.groupLabels.count)
            return try pages(render(MarginalPlotView(plot: plot, accent: .accentColor, legendRange: range, isDocumentImage: true)))
        }
    }

    static func bubble(_ tables: [MinitabProjectTable]) throws -> [Data] {
        guard BubblePlot.safeForExport(tables) else { throw SigmaError.invalid("Не удалось подготовить пузырьковую диаграмму.") }
        let panels = BubblePlot.panels(in: tables).map(\.plot)
        let pageCount = panels.reduce(0) { total, panel in
            total + (panel.showsLegend ? max(1, (panel.scatter.groupLabels.count + 9) / 10) : 1)
        }
        guard pageCount <= 32_000_000 / (720 * 275) else {
            throw SigmaError.invalid("Слишком много панелей или групп для экспорта графика.")
        }
        var output: [Data] = []
        for panel in panels {
            let count = panel.showsLegend ? panel.scatter.groupLabels.count : 0
            for start in stride(from: 0, to: max(1, count), by: 10) {
                let range = count == 0 ? nil : start..<min(start + 10, count)
                let view = VStack(alignment: .leading, spacing: 5) {
                    if let name = panel.panel { Text(name).font(.subheadline) }
                    MarginalPlotView(plot: panel.scatter, accent: .accentColor, bubbles: panel,
                                     legendRange: range, isDocumentImage: true)
                }
                output.append(contentsOf: try pages(render(view)))
            }
        }
        return output
    }

    static func binnedScatter(_ tables: [MinitabProjectTable]) throws -> [Data] {
        guard BinnedScatterPlot.safeForExport(tables) else { throw SigmaError.invalid("Не удалось подготовить диаграмму по интервалам.") }
        let panels = BinnedScatterPlot.plots(in: tables)
        guard panels.count <= 32_000_000 / (720 * 270) else { throw SigmaError.invalid("Слишком много панелей для экспорта графика.") }
        return try panels.flatMap { try pages(render(BinnedScatterPlotView(plot: $0.plot))) }
    }

    static func symmetry(_ points: MinitabProjectTable, histogram: MinitabProjectTable, brushedRows: IndexSet) throws -> [Data] {
        try pages(render(SymmetryPlotView(distances: points, histogram: histogram, brushing: nil, highlightedRows: brushedRows)))
    }

    static func timeSeries(_ plot: TimeSeriesPlot.Result, cursors: [String: Int], brushedRows: IndexSet) throws -> [Data] {
        let charts = plot.options.layout == .overlay ? [Array(plot.series.indices)] : plot.series.indices.map { [$0] }
        let highlightedRows = plot.supportsBrushing ? brushedRows : []
        for (key, value) in cursors {
            guard let separator = key.firstIndex(of: ":"),
                  let facetID = Int(key[..<separator]),
                  let facet = plot.facets.first(where: { $0.id == facetID }),
                  charts.contains(where: { TimeSeriesPlotView.cursorKey(facet: facetID, indices: $0) == key }),
                  (0..<(plot.usesOriginalIndex ? plot.rowCount : facet.rows.count)).contains(value) else {
                throw SigmaError.invalid("Выбранный период отсутствует в графике.")
            }
        }
        func ranges(_ count: Int) -> [Range<Int>?] {
            guard plot.options.showLegend && count > 16 else { return [nil] }
            return stride(from: 0, to: count, by: 16).map { $0..<min($0 + 16, count) }
        }
        let cursor: (Int, [Int]) -> Binding<Int?> = { facet, indices in
            .constant(cursors[TimeSeriesPlotView.cursorKey(facet: facet, indices: indices)])
        }
        let grouped = plot.facets.count > 1 && plot.series.count == 1
        let perPage = grouped ? 3 : 1
        var output: [Data] = [], budget = ImageBudget()
        for facetStart in stride(from: 0, to: plot.facets.count, by: perPage) {
            let facets = plot.facets[facetStart..<min(facetStart + perPage, plot.facets.count)]
            let groupCount = plot.groupIDs.map { ids in Set(facets.flatMap(\.rows).map { ids[$0] }).count } ?? 0
            for groupRange in ranges(groupCount) {
                for chartStart in stride(from: 0, to: charts.count, by: 2) {
                    let selectedCharts = Array(charts[chartStart..<min(chartStart + 2, charts.count)])
                    let seriesCount = selectedCharts.first?.count ?? 0
                    for seriesRange in ranges(seriesCount) {
                        let image: Data
                        if grouped {
                            image = try render(TimeSeriesFacetGrid(result: plot, facets: facets, groupLegendRange: groupRange,
                                                                   cursor: cursor, highlightedRows: highlightedRows))
                        } else {
                            image = try render(TimeSeriesFigure(result: plot, facet: facets.first!, charts: selectedCharts,
                                                                legendRange: seriesRange, groupLegendRange: groupRange,
                                                                cursor: cursor, highlightedRows: highlightedRows,
                                                                isFinalSeriesPage: chartStart + selectedCharts.count == charts.count))
                        }
                        for part in try pages(image) { try budget.claim(part); output.append(part) }
                    }
                }
            }
        }
        return output
    }

    static func area(_ plot: TimeSeriesPlot.Result, cursors: [String: Int]) throws -> [Data] {
        guard let options = plot.options.area else { throw SigmaError.invalid("Не удалось подготовить диаграмму с областями.") }
        let legends: [Range<Int>?] = plot.options.showLegend && plot.series.count > 16
            ? stride(from: 0, to: plot.series.count, by: 16).map { $0..<min($0 + 16, plot.series.count) }
            : [nil]
        let grouped = plot.facets.count > 1 && !options.separatePanels
        let perPage = grouped ? 3 : 1
        let indices = Array(plot.series.indices)
        for (key, value) in cursors {
            guard let facet = plot.facets.first(where: { TimeSeriesPlotView.cursorKey(facet: $0.id, indices: indices) == key }),
                  (0..<(plot.usesOriginalIndex ? plot.rowCount : facet.rows.count)).contains(value) else {
                throw SigmaError.invalid("Выбранный период отсутствует в графике.")
            }
        }
        var result: [Data] = [], budget = ImageBudget()
        let cursor: (Int, [Int]) -> Binding<Int?> = { facet, indices in
            .constant(cursors[TimeSeriesPlotView.cursorKey(facet: facet, indices: indices)])
        }
        for start in stride(from: 0, to: plot.facets.count, by: perPage) {
            let facets = plot.facets[start..<min(start + perPage, plot.facets.count)]
            for legend in legends {
                let png: Data
                if grouped {
                    png = try render(TimeSeriesFacetGrid(result: plot, facets: facets, legendRange: legend, cursor: cursor))
                } else {
                    png = try render(TimeSeriesFigure(result: plot, facet: facets.first!, charts: [Array(plot.series.indices)], legendRange: legend, cursor: cursor))
                }
                for image in try pages(png) {
                    try budget.claim(image)
                    result.append(image)
                }
            }
        }
        return result
    }

    static func fishbone(_ chart: Fishbone) throws -> [Data] {
        let png = try render(FishboneView(chart: chart).annotatedDiagram, naturalWidth: true)
        guard let bitmap = NSBitmapImageRep(data: png), let image = bitmap.cgImage else {
            throw SigmaError.invalid("Не удалось подготовить диаграмму Исикавы.")
        }
        let width = image.width, tileWidth = 720, step = 656
        let starts = width <= tileWidth ? [0] : Array(stride(from: 0, to: width - 64, by: step))
        var result: [Data] = [], budget = ImageBudget()
        for start in starts {
            guard let tile = image.cropping(to: CGRect(x: start, y: 0, width: min(tileWidth, width - start), height: image.height)),
                  let data = NSBitmapImageRep(cgImage: tile).representation(using: .png, properties: [:]) else {
                throw SigmaError.invalid("Не удалось разделить диаграмму Исикавы.")
            }
            for part in try pages(data) {
                try budget.claim(part)
                result.append(part)
            }
        }
        return result
    }

    static func variabilityRanges(count: Int) -> [Range<Int>] {
        guard count > 0 else { return [] }
        if count <= 8 { return [0..<count] }
        return stride(from: 0, to: count - 1, by: 7).map { $0..<min($0 + 8, count) }
    }

    static func variability(_ tables: [MinitabProjectTable], brushedRows: IndexSet) throws -> [Data] {
        guard VariabilityChart.safeForExport(tables), let plot = VariabilityChart(tables: tables) else {
            throw SigmaError.invalid("Не удалось подготовить диаграмму вариабельности.")
        }
        var output: [Data] = [], budget = ImageBudget()
        for range in variabilityRanges(count: plot.groups.count) {
            let view = VStack(alignment: .leading, spacing: 6) {
                if plot.groups.count > 8 { Text("Сочетания \(range.lowerBound + 1)–\(range.upperBound)").font(.caption) }
                VariabilityChartView(plot: plot, accent: .accentColor, brushing: nil, groupRange: range,
                                     highlightedRows: plot.brushableRows.intersection(brushedRows))
            }
            for image in try pages(render(view)) {
                try budget.claim(image)
                output.append(image)
            }
        }
        return output
    }

    static func correlogramRanges(count: Int) -> [(rows: Range<Int>, columns: Range<Int>)] {
        guard count > 0 else { return [] }
        return stride(from: 0, to: count, by: 12).flatMap { row in
            let rows = row..<min(row + 12, count)
            return stride(from: 0, to: rows.upperBound, by: 6).map { column in
                (rows: max(rows.lowerBound, column)..<rows.upperBound, columns: column..<min(column + 6, count))
            }
        }
    }

    static func correlogram(_ tables: [MinitabProjectTable]) throws -> [Data] {
        var output: [Data] = []
        var budget = ImageBudget()
        for table in tables {
            guard let plot = Correlogram(table: table) else { throw SigmaError.invalid("Не удалось подготовить коррелограмму.") }
            for page in correlogramRanges(count: plot.coefficients.count) {
                let image = try render(CorrelogramView(plot: plot, rowRange: page.rows, columnRange: page.columns))
                for part in try pages(image) {
                    try budget.claim(part)
                    output.append(part)
                }
            }
        }
        guard !output.isEmpty else { throw SigmaError.invalid("Коррелограмма пуста.") }
        return output
    }

    static func parallelAxisRanges(count: Int) -> [Range<Int>] {
        guard count >= 2 else { return [] }
        return stride(from: 0, to: count - 1, by: 4).map { $0..<min($0 + 5, count) }
    }

    static func parallelCoordinates(_ tables: [MinitabProjectTable], highlights: [Int: Int]) throws -> [ResultRTF.Block] {
        var output: [ResultRTF.Block] = []
        var budget = ImageBudget()
        for (index, table) in tables.enumerated() {
            guard let plot = ParallelCoordinates(table: table) else { throw SigmaError.invalid("Не удалось подготовить параллельные координаты.") }
            let keys = ParallelCoordinatesView.legendEntries(plot)
            let selected = highlights[index]
            guard selected == nil || keys.contains(where: { $0.style == selected }) else {
                throw SigmaError.invalid("Выбранная группа отсутствует в графике.")
            }
            output.append(.text("Оси: " + plot.axes.map(\.label).joined(separator: " · ")))
            for view in ParallelCoordinatesView.pages(plot, highlightedGroup: .constant(selected)) {
                for image in try pages(render(view)) {
                    try budget.claim(image)
                    output.append(.image(image))
                }
            }
        }
        guard !output.isEmpty else { throw SigmaError.invalid("График параллельных координат пуст.") }
        return output
    }

    static func dotFigure(_ tables: [MinitabProjectTable]) throws -> [Data] {
        let plots = tables.compactMap(DotPlot.init(table:))
        guard plots.count == tables.count, !plots.isEmpty else {
            throw SigmaError.invalid("Не удалось подготовить точечную диаграмму.")
        }
        var output: [Data] = []
        if plots.contains(where: { $0.groups.count > 3 }) {
            for plot in plots {
                let pageSize = plot.stacked ? 20 : 10
                for start in stride(from: 0, to: plot.groups.count, by: pageSize) {
                    let range = start..<min(start + pageSize, plot.groups.count)
                    let view = DotPlotView(plot: plot, accent: .accentColor,
                                           groupRange: plot.stacked ? nil : range,
                                           legendRange: plot.stacked ? range : nil)
                    output.append(contentsOf: try pages(render(view)))
                }
            }
        } else {
            let layout = plots.first?.panelLayout
            let columns = min(layout?.columns ?? 1, 2)
            let pageSize = layout == nil ? 1 : columns * 2
            for start in stride(from: 0, to: plots.count, by: pageSize) {
                let end = min(start + pageSize, plots.count)
                let view = panelGrid(count: end - start, layout: layout, columnLimit: 2) { index in
                    DotPlotView(plot: plots[start + index], accent: .accentColor)
                }
                output.append(contentsOf: try pages(render(view)))
            }
        }
        return output
    }

    static func category(_ graph: MinitabProjectGraph, showsTitle: Bool) throws -> [Data] {
        let box = graph.boxplots?.first
        let individual = graph.individualValuePlots?.first
        let count = box?.panels.count ?? individual?.panels.count ?? 0
        let layout = box?.panelLayout ?? individual?.panelLayout
        guard count > 0 else { throw SigmaError.invalid("Не удалось подготовить панели графика.") }
        let columns = min(layout?.columns ?? Int(ceil(sqrt(Double(count)))), 2)
        let perPage = layout == nil ? 2 : columns * 2
        return try stride(from: 0, to: count, by: perPage).flatMap { start in
            try pages(png(graph, showsTitle: showsTitle, panelRange: start..<min(start + perPage, count)))
        }
    }

    static func pages(_ png: Data) throws -> [Data] {
        guard let bitmap = NSBitmapImageRep(data: png), let image = bitmap.cgImage else {
            throw SigmaError.invalid("Не удалось подготовить график для экспорта.")
        }
        let pageHeight = 700
        guard image.height > pageHeight else { return [png] }
        var pages: [Data] = []
        var top = 0
        while top < image.height {
            let limit = min(top + pageHeight, image.height)
            var bottom = limit
            if limit < image.height {
                // Prefer a quiet horizontal gap, so a row label stays with its marks.
                let remainingPages = (image.height - top + pageHeight - 1) / pageHeight
                let first = max(top + 1, limit - 100, image.height - (remainingPages - 1) * pageHeight)
                let scanStart = max(top, first - 3)
                let scanEnd = min(image.height - 1, limit + 2)
                let ink = (scanStart...scanEnd).map { y in
                    stride(from: 0, to: image.width, by: 3).reduce(0.0) { sum, x in
                        guard let color = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB) else { return sum }
                        let edgeWeight = x < image.width / 4 || x > image.width * 3 / 4 ? 20.0 : 1.0
                        return sum + edgeWeight * (1 - Double(min(color.redComponent, color.greenComponent, color.blueComponent)))
                    }
                }
                var leastInk = Double.infinity
                for y in stride(from: limit, through: first, by: -1) {
                    let low = max(scanStart, y - 3) - scanStart
                    let high = min(scanEnd, y + 2) - scanStart
                    // The cut lies between y - 1 and y. Penalize ink touching both sides.
                    let crossing = min(ink[y - 1 - scanStart], ink[y - scanStart])
                    let score = ink[low...high].reduce(0, +) + crossing
                    if score < leastInk { leastInk = score; bottom = y }
                }
            }
            guard let part = image.cropping(to: CGRect(x: 0, y: top, width: image.width, height: bottom - top)),
                  let data = NSBitmapImageRep(cgImage: part).representation(using: .png, properties: [:]) else {
                throw SigmaError.invalid("Не удалось разделить график для экспорта.")
            }
            pages.append(data)
            top = bottom
        }
        return pages
    }

    static func correlation(_ plot: CorrelationMatrixPlot, xPage: Int, yPage: Int) throws -> Data {
        try render(ScatterPlotMatrix(correlation: plot, xPage: xPage, yPage: yPage))
    }

    static func normality(_ result: NormalityTest) throws -> Data {
        try render(NormalProbabilityPlotView(plot: result.plot, count: result.count, title: result.graphTitle,
                                             accent: .accentColor, confidence: nil, normality: result))
    }

    static func controlChart(_ series: ControlChartSeries, lines: [String]) throws -> Data {
        try render(ControlChartView(series: series, accent: .accentColor, interactive: false,
                                    standardized: ControlChartTables.isShortRun(lines),
                                    lineStyles: ControlLineStyles(lines: lines)))
    }

    static func tTest(_ plots: TTestPlots) throws -> Data {
        try render(TTestPlotsView(plots: plots, accent: .accentColor))
    }

    private static func render<Content: View>(_ view: Content, naturalWidth: Bool = false) throws -> Data {
        let content = VStack(alignment: .leading, spacing: 12) {
            view
        }
        .padding(12)
        .frame(width: naturalWidth ? nil : 720)
        .fixedSize(horizontal: naturalWidth, vertical: true)
        .environment(\.workspacePrintLayout, true)
        .environment(\.colorScheme, .light)
        let renderer = ImageRenderer(content: content)
        var data: Data?
        renderer.render { size, draw in
            guard size.width.isFinite, size.height.isFinite,
                  size.width > 0, size.height > 0,
                  size.width <= 16_000, size.height <= 16_000 else { return }
            let width = Int(size.width.rounded(.up)), height = Int(size.height.rounded(.up))
            guard width <= 16_000_000 / height,
                  let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                          bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
            context.setFillColor(NSColor.white.cgColor)
            context.fill(CGRect(x: 0, y: 0, width: width, height: height))
            draw(context)
            guard let image = context.makeImage() else { return }
            data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
        }
        guard let data, data.count <= 16 * 1024 * 1024 else {
            throw SigmaError.invalid("Не удалось подготовить график для экспорта.")
        }
        return data
    }
}
