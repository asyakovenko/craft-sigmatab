import Charts
import SigmaCore
import SwiftUI

struct MinitabImportedGraphView: View {
    let graph: MinitabProjectGraph
    var showTitle = true
    var brushing: GraphBrushing? = nil
    var panelRange: Range<Int>? = nil
    var highlightedRows: IndexSet = []
    var showMarginalReferenceList = true
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.workspacePrintLayout) private var printLayout
    @State private var individualBrushing = Set<Int>()

    var body: some View {
        if showTitle, !graph.title.isEmpty, graph.ecdfTables == nil {
            Text(graph.title).font(printLayout ? .custom("Helvetica", size: 13).weight(.semibold) : .headline).textSelection(.enabled)
        }
        if let effects = graph.effectPareto { effectParetoChart(effects) }
        if let panels = graph.tables?.compactMap(DotPlot.init(table:)), !panels.isEmpty,
           panels.count == graph.tables?.count {
            panelGrid(count: panels.count, layout: panels.first?.panelLayout) { index in
                DotPlotView(plot: panels[index], accent: .workspaceAccent, brushing: brushing)
            }
        } else if let tables = graph.tables, let contour = ContourPlot.plots(in: tables).first,
                  contour.index == 0, contour.plot.tableCount == tables.count {
            ContourPlotView(plot: contour.plot, allowSave: !printLayout)
        } else if let tables = graph.tables, let spatial = ScatterPlot3D.plots(in: tables).first,
                  spatial.index == 0, spatial.plot.tableCount == tables.count {
            ScatterPlot3DView(plot: spatial.plot, allowSave: !printLayout)
        } else if let tables = graph.tables, !tables.isEmpty,
                  tables.allSatisfy({ $0.section == TaguchiAnalysis.signalPlotSection }) {
            TaguchiSignalPlots(tables: tables, showTitle: graph.title.isEmpty)
        } else if let tables = graph.tables, let settings = tables.first,
                  tables.count > 1,
                  (settings.section == RawEffectsPlot.optionsSection && settings.rows.first?.count == 6
                      && settings.rows.first?[1].text == "MAIN")
                  || (settings.section == TaguchiAnalysis.interactionMatrixSection && !settings.rows.isEmpty
                      && settings.rows.allSatisfy { $0.count == 2 }),
                  tables.dropFirst().allSatisfy({ $0.section == RawEffectsPlot.panelSection && $0.headers.count == 3
                      && !$0.rows.isEmpty && $0.rows.allSatisfy { $0.count == 3 } }) {
            FactorialEffectsPlotView(tables: Array(tables.dropFirst()), settings: settings)
        } else if let tables = graph.tables, tables.count == 1, let plot = ParallelCoordinates(table: tables[0]) {
            if printLayout {
                ForEach(Array(ParallelCoordinatesView.pages(plot).enumerated()), id: \.offset) { _, page in
                    page
                }
            } else {
                ParallelCoordinatesView(plot: plot)
            }
        } else if let tables = graph.tables, tables.count == 1,
                  let area = tables[0].stackedAreaPlot, let facet = area.facets.first {
            TimeSeriesFigure(result: area, facet: facet, charts: [Array(area.series.indices)],
                             brushing: brushing, highlightedRows: highlightedRows)
        } else if let tables = graph.tables, tables.count == 1, let pie = PieChart(table: tables[0]) {
            PieChartView(chart: pie, accent: .workspaceAccent)
        } else if let tables = graph.tables, let matrix = CorrelationMatrixPlot(tables: tables) {
            ScatterPlotMatrix(correlation: matrix)
        } else if let tables = graph.tables, let bubble = BubblePlot.panels(in: tables).first?.plot {
            MarginalPlotView(plot: bubble.scatter, accent: .workspaceAccent, bubbles: bubble, brushing: brushing)
        } else if let tables = graph.tables, let scatter = MarginalPlot(tables: tables) {
            MarginalPlotView(plot: scatter, accent: .workspaceAccent, brushing: brushing)
        } else if let tables = graph.tables {
            ForEach(tables.indices, id: \.self) { index in
                let table = tables[index]
                if let title = table.title {
                    Text(title).font(printLayout ? .custom("Helvetica", size: 13).weight(.semibold) : .headline)
                }
                if table.rows.isEmpty {
                    Text(table.headers.joined(separator: " ")).font(printLayout ? .custom("Helvetica", size: 13).weight(.semibold) : .headline)
                } else {
                    DisplayedDataTable(table: table)
                }
            }
        }
        if let card = graph.reportCard { AssistantReportCardView(card: card) }
        if let scale = graph.detectionScale { DetectionScaleView(scale: scale) }
        if let paired = graph.pairedDependence {
            TreeNetPairedDependenceView(plot: paired)
        } else if let tables = graph.ecdfTables, let ecdf = EmpiricalCDF(tables: tables) {
            EmpiricalCDFView(plot: ecdf, inputs: ecdf.xAxisLabel.map { [$0] } ?? [], brushing: nil,
                             chartHeight: printLayout ? 220 : 280)
        } else if let distribution = graph.distributionPlot {
            ForEach(distribution.subtitles.indices, id: \.self) { Text(distribution.subtitles[$0]).font(.subheadline) }
            ProbabilityDistributionPlotView(plot: .init(imported: distribution), shadeLabels: distribution.shadeLabels)
            ForEach(distribution.footnotes.indices, id: \.self) { Text(distribution.footnotes[$0]).font(.caption) }
        } else if let marginal = MarginalPlot(importedGraph: graph) {
            MarginalPlotView(plot: marginal, accent: .accentColor, brushing: brushing,
                             histogramFills: (graph.histograms ?? []).map { Self.importedColor($0.fillRGBA) },
                             symbolColor: importedMarkerColor,
                             xGridColor: colorScheme == .light ? Self.importedColor(graph.xy?.xGridRGBA) : nil,
                             yGridColor: colorScheme == .light ? Self.importedColor(graph.xy?.yGridRGBA) : nil,
                             xAxisColor: colorScheme == .light ? Self.importedColor(graph.xy?.xAxisRGBA) : nil,
                             yAxisColor: colorScheme == .light ? Self.importedColor(graph.xy?.yAxisRGBA) : nil,
                             xReferenceColors: (graph.xy?.xReferenceColors ?? []).map(Self.importedColor),
                             yReferenceColors: (graph.xy?.yReferenceColors ?? []).map(Self.importedColor),
                             importedXReferenceLabels: graph.xy?.xReferenceLabels,
                             importedYReferenceLabels: graph.xy?.yReferenceLabels,
                             importedXLabelColors: (graph.xy?.xReferenceLabels ?? []).map { Self.importedColor($0?.color) },
                             importedYLabelColors: (graph.xy?.yReferenceLabels ?? []).map { Self.importedColor($0?.color) },
                             showReferenceList: showMarginalReferenceList)
        } else if graph.marginalHistogram == true {
            if graph.xy?.marginalReferencesIncomplete == true {
                Text("Не удалось отобразить график: неполные опорные линии или подписи.")
            } else {
                Text("Не удалось отобразить составной график: сохранённые данные несовместимы.")
            }
        } else if let xy = graph.xy {
            if xy.separatePanels == true, xy.series.count > 1 {
                diagnosticPanels(xy)
            } else if xy.connected && (xy.equalityLine == true || xy.referenceY == 1) {
                diagnosticsChart(xy, samples: xy.series)
                    .chartXScale(range: .plotDimension(padding: 14))
                    .chartXAxis {
                        AxisMarks(values: .automatic(desiredCount: 5)) {
                            AxisGridLine()
                            AxisTick()
                            AxisValueLabel(anchor: .top)
                        }
                    }
            } else {
                diagnosticsChart(xy, samples: xy.series)
            }
        } else if let series = graph.timeSeries {
            ImportedTimeSeriesChart(series: series, brushing: brushing, highlightedRows: highlightedRows)
        } else if let bars = graph.bars, bars.horizontal == true {
            Chart {
                ForEach(bars.categories.indices, id: \.self) { category in
                    ForEach(bars.labels.indices, id: \.self) { series in
                        if let value = bars.values[series][category] {
                            BarMark(x: .value(bars.valueAxis, value), y: .value(bars.categoryAxis, bars.categories[category]))
                                .foregroundStyle(by: .value(bars.seriesAxis ?? "Ряд", bars.labels[series]))
                        }
                    }
                }
            }
            .chartXScale(domain: 0...100)
            .chartYScale(domain: bars.categories)
            .chartXAxisLabel(bars.valueAxis)
            .chartYAxisLabel(bars.categoryAxis)
            .chartLegend(bars.labels.count > 1 ? .visible : .hidden)
            .frame(height: min(640, max(220, 58 + CGFloat(bars.categories.count) * 22)))
        } else if let bars = graph.bars {
            Chart {
                ForEach(bars.categories.indices, id: \.self) { category in
                    ForEach(bars.labels.indices, id: \.self) { series in
                        if let value = bars.values[series][category] {
                            let mark = BarMark(x: .value("Категория", bars.categories[category]), y: .value("Значение", value))
                                .foregroundStyle(by: .value(bars.seriesAxis ?? "Ряд", bars.labels[series]))
                            if bars.stacked {
                                mark
                            } else {
                                mark.position(by: .value("Ряд", bars.labels[series]))
                            }
                        }
                    }
                }
            }
            .chartXScale(domain: bars.categories)
            .chartXAxisLabel(bars.categoryAxis)
            .chartYAxisLabel(bars.valueAxis)
            .chartLegend(bars.labels.count > 1 ? .visible : .hidden)
            .frame(minHeight: 240)
        } else if let heatmap = graph.heatmap {
            heatmapChart(heatmap)
        } else if let scatters = graph.residualScatters, scatters.count == 2, let histogram = graph.histograms?.first {
            Grid(alignment: .topLeading, horizontalSpacing: 20, verticalSpacing: 16) {
                if let probability = graph.probabilityPlots?.first {
                    GridRow {
                        probabilityChart(probability, height: 195)
                        residualScatter(scatters[0], title: "Остатки и прогнозы")
                    }
                    GridRow {
                        residualHistogram(histogram)
                        residualScatter(scatters[1], title: "Остатки по порядку")
                    }
                } else {
                    GridRow {
                        residualScatter(scatters[0], title: "Остатки и прогнозы")
                        residualHistogram(histogram)
                    }
                    GridRow {
                        residualScatter(scatters[1], title: "Остатки по порядку")
                        Color.clear.gridCellUnsizedAxes([.horizontal, .vertical])
                    }
                }
            }
        } else if let scatters = graph.residualScatters, scatters.count == 1, let scatter = scatters.first {
            residualScatter(scatter, title: scatter.connected ? "Остатки по порядку" : "Остатки по переменной")
        } else if graph.histograms != nil || graph.boxplots != nil || graph.individualValuePlots != nil || graph.probabilityPlots != nil {
            if let histograms = graph.histograms {
                ForEach(histograms.indices, id: \.self) { index in histogramCharts(histograms[index]) }
            }
            if let boxplots = graph.boxplots {
                ForEach(boxplots.indices, id: \.self) { index in boxplotCharts(boxplots[index]) }
            }
            if let plots = graph.individualValuePlots {
                ForEach(plots.indices, id: \.self) { index in individualCharts(plots[index], index: index) }
            }
            if let plots = graph.probabilityPlots {
                ForEach(plots.indices, id: \.self) { index in probabilityChart(plots[index]) }
            }
        } else if graph.tables == nil && graph.effectPareto == nil && graph.detectionScale == nil && graph.reportCard == nil {
            Label("Исходный график сохранён для экспорта MPX", systemImage: "chart.xyaxis.line")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    static func importedColor(_ rgba: String?) -> Color? {
        guard let rgba, rgba.utf8.count == 8, let value = UInt32(rgba, radix: 16) else { return nil }
        return Color(.sRGB, red: Double((value >> 24) & 255) / 255,
                     green: Double((value >> 16) & 255) / 255, blue: Double((value >> 8) & 255) / 255,
                     opacity: Double(value & 255) / 255)
    }

    static func needsPagination(_ graph: MinitabProjectGraph) -> Bool {
        graph.ecdfTables != nil || !(marginalReferenceRows(graph) ?? []).isEmpty
    }

    static func marginalReferenceRows(_ graph: MinitabProjectGraph) -> [(text: String, color: Color)]? {
        guard let plot = MarginalPlot(importedGraph: graph) else { return nil }
        let view = MarginalPlotView(plot: plot, accent: .accentColor,
            importedXReferenceLabels: graph.xy?.xReferenceLabels, importedYReferenceLabels: graph.xy?.yReferenceLabels,
            importedXLabelColors: (graph.xy?.xReferenceLabels ?? []).map { importedColor($0?.color) },
            importedYLabelColors: (graph.xy?.yReferenceLabels ?? []).map { importedColor($0?.color) })
        return view.referenceListRows
    }

    private var importedMarkerColor: Color? {
        let rgba = graph.xy?.markerRGBA
        if colorScheme == .dark, let rgba, let value = UInt32(rgba, radix: 16) {
            func linear(_ component: UInt32) -> Double {
                let c = Double(component & 255) / 255
                return c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
            }
            let luminance = 0.2126 * linear(value >> 24) + 0.7152 * linear(value >> 16) + 0.0722 * linear(value >> 8)
            if luminance < 0.1 { return nil }
        }
        return Self.importedColor(rgba)
    }

    private func diagnosticPanels(_ plot: MinitabProjectGraph.XY) -> some View {
        let points = plot.series.flatMap(\.points)
        let xs = points.map(\.x), ys = points.map(\.y)
        let xDomain = (xs.min() ?? 0)...(xs.max() ?? 1)
        let yDomain = (ys.min() ?? 0)...(ys.max() ?? 1)
        func panel(_ sample: MinitabProjectGraph.XY.Series) -> some View {
            VStack(alignment: .leading) {
                Text(sample.label).font(.subheadline)
                if plot.connected, xDomain.lowerBound < xDomain.upperBound, yDomain.lowerBound < yDomain.upperBound {
                    diagnosticsChart(plot, samples: [sample])
                        .chartXScale(domain: xDomain, range: .plotDimension(padding: 12))
                        .chartYScale(domain: yDomain, range: .plotDimension(padding: 6))
                        .chartXAxis {
                            AxisMarks(values: .automatic(desiredCount: 3)) {
                                AxisGridLine()
                                AxisTick()
                                AxisValueLabel(anchor: .top, collisionResolution: .greedy)
                            }
                        }
                } else if xDomain.lowerBound < xDomain.upperBound, yDomain.lowerBound < yDomain.upperBound {
                    diagnosticsChart(plot, samples: [sample])
                        .chartXScale(domain: xDomain)
                        .chartYScale(domain: yDomain)
                } else {
                    diagnosticsChart(plot, samples: [sample])
                }
            }
            .frame(minWidth: 220, maxWidth: .infinity)
        }
        return Group {
            if plot.connected {
                Grid(horizontalSpacing: 16, verticalSpacing: 12) {
                    ForEach(Array(stride(from: 0, to: plot.series.count, by: 2)), id: \.self) { index in
                        GridRow {
                            panel(plot.series[index])
                            if index + 1 < plot.series.count { panel(plot.series[index + 1]) }
                        }
                    }
                }
                ForEach(plot.footnotes ?? [], id: \.self) { Text(verbatim: $0).font(.caption) }
            } else {
                let panels = HStack(alignment: .top, spacing: 16) {
                    ForEach(plot.series, id: \.label) { panel($0) }
                }
                ViewThatFits(in: .horizontal) {
                    panels
                    ScrollView(.horizontal) { panels }
                }
            }
        }
    }

    private func diagnosticsChart(_ plot: MinitabProjectGraph.XY, samples: [MinitabProjectGraph.XY.Series]) -> some View {
        let points = plot.series.flatMap(\.points)
        let xMin = points.lazy.map(\.x).min() ?? 0, xMax = points.lazy.map(\.x).max() ?? 0
        let yMin = points.lazy.map(\.y).min() ?? 0, yMax = points.lazy.map(\.y).max() ?? 0
        let minimum = plot.separatePanels == true ? max(xMin, yMin) : min(xMin, yMin)
        let maximum = plot.separatePanels == true ? min(xMax, yMax) : max(xMax, yMax)
        return Chart {
            if let value = plot.referenceX {
                RuleMark(x: .value(plot.xAxis, value)).foregroundStyle(.secondary).lineStyle(.init(dash: [4]))
            }
            if let value = plot.referenceY {
                RuleMark(y: .value(plot.yAxis, value)).foregroundStyle(.secondary).lineStyle(.init(dash: [4]))
            }
            if plot.equalityLine == true, minimum < maximum {
                ForEach([minimum, maximum], id: \.self) { value in
                    LineMark(x: .value(plot.xAxis, value), y: .value(plot.yAxis, value),
                             series: .value("Линия", "Точное совпадение"))
                        .foregroundStyle(.secondary).lineStyle(.init(dash: [4]))
                }
            }
            ForEach(samples, id: \.label) { series in
                ForEach(series.points.indices, id: \.self) { index in
                    let point = series.points[index]
                    if plot.connected && series.points.count > 1 {
                        LineMark(x: .value(plot.xAxis, point.x), y: .value(plot.yAxis, point.y),
                                 series: .value("Выборка", series.label))
                            .foregroundStyle(by: .value("Выборка", series.label))
                    }
                    if !plot.connected || series.points.count == 1 || plot.separatePanels == true {
                        PointMark(x: .value(plot.xAxis, point.x), y: .value(plot.yAxis, point.y))
                            .foregroundStyle(by: .value("Выборка", series.label))
                            .symbolSize(12)
                    }
                }
            }
        }
        .chartXAxisLabel(plot.xAxis)
        .chartYAxisLabel(plot.yAxis)
        .chartLegend(samples.count > 1 ? .visible : .hidden)
        .frame(minHeight: plot.connected && plot.separatePanels == true && plot.series.count > 2 ? 210 : 260)
    }

    private func effectParetoChart(_ plot: MinitabProjectGraph.EffectPareto) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if let subtitle = plot.subtitle { Text(verbatim: subtitle).font(.subheadline) }
            Chart {
                ForEach(plot.terms, id: \.name) { term in
                    BarMark(x: .value(plot.effectAxis, term.value), y: .value(plot.termAxis, term.name), height: .fixed(13))
                        .foregroundStyle(term.value > plot.threshold ? Color.accentColor : Color.accentColor.opacity(0.45))
                        .accessibilityLabel(term.name)
                        .accessibilityValue(term.value.formatted())
                }
                RuleMark(x: .value("Порог значимости", plot.threshold))
                    .foregroundStyle(.secondary)
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))
                    .annotation(position: .top) {
                        Text(plot.threshold.formatted(.number.precision(.significantDigits(1...6))))
                            .font(.caption.monospacedDigit())
                    }
            }
            .chartYScale(domain: plot.terms.map(\.name))
            .chartXAxisLabel(plot.effectAxis)
            .chartYAxisLabel(plot.termAxis, position: .leading)
            .chartYAxis {
                AxisMarks(preset: .aligned, position: .leading, values: plot.terms.map(\.name)) { value in
                    AxisTick()
                    AxisValueLabel(centered: true, anchor: .trailing, collisionResolution: .disabled) {
                        if let name = value.as(String.self) { Text(name) }
                    }
                }
            }
            .frame(height: max(230, CGFloat(plot.terms.count) * 24))
        }
    }

    private func probabilityChart(_ plot: MinitabProjectGraph.ProbabilityPlot, height: CGFloat = 240) -> some View {
        let levels = [0.01, 0.05, 0.10, 0.25, 0.50, 0.75, 0.90, 0.95, 0.99]
        let distribution = GroupedProbabilityPlot.Distribution.normal
        let ticks = plot.yScale?.ticks ?? levels.map { distribution.score($0) }
        return VStack(alignment: .leading, spacing: 8) {
            Text("Нормальный вероятностный график").font(.subheadline)
            let chart = Chart {
                if let limits = plot.limits, limits.lower.count == plot.fit.count, limits.upper.count == plot.fit.count {
                    ForEach(plot.fit.indices, id: \.self) { index in
                        let low = limits.lower[index], high = limits.upper[index]
                        LineMark(x: .value(plot.xAxis, low.x), y: .value("Процент", low.score),
                                 series: .value("Граница", "Нижняя"))
                            .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 3]))
                            .foregroundStyle(.secondary)
                        LineMark(x: .value(plot.xAxis, high.x), y: .value("Процент", high.score),
                                 series: .value("Граница", "Верхняя"))
                            .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 3]))
                            .foregroundStyle(.secondary)
                    }
                }
                ForEach(plot.fit.indices, id: \.self) { index in
                    let point = plot.fit[index]
                    LineMark(x: .value(plot.xAxis, point.x), y: .value("Процент", point.score))
                        .foregroundStyle(.secondary)
                }
                ForEach(plot.points.indices, id: \.self) { index in
                    let point = plot.points[index]
                    PointMark(x: .value(plot.xAxis, point.x), y: .value("Процент", point.score))
                        .accessibilityValue(distribution.probability(point.score).formatted(.percent))
                }
            }
            Group {
                if let x = plot.xScale, let y = plot.yScale {
                    chart.chartXScale(domain: x.lower...x.upper)
                        .chartYScale(domain: y.lower...y.upper)
                        .chartXAxis {
                            AxisMarks(values: x.ticks) { tick in
                                if x.grid { AxisGridLine() }
                                AxisTick()
                                AxisValueLabel(anchor: tick.index == x.ticks.count - 1 ? .topTrailing : .top)
                            }
                        }
                        .chartPlotStyle { $0.clipped() }
                } else {
                    chart.chartXScale(domain: .automatic(includesZero: false))
                }
            }
            .chartXAxisLabel(plot.xAxis)
            .chartYAxisLabel("Процент")
            .chartYAxis {
                AxisMarks(position: .leading, values: ticks) { tick in
                    if plot.yScale?.grid != false { AxisGridLine() }
                    AxisTick()
                    AxisValueLabel {
                        if let score = tick.as(Double.self) {
                            Text(distribution.probability(score).formatted(.percent.precision(.fractionLength(0...4))))
                        }
                    }
                }
            }
            .frame(height: max(height, CGFloat(ticks.count) * 19 + 40))
        }
    }

    private func residualScatter(_ plot: MinitabProjectGraph.ResidualScatter, title: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.subheadline)
            Chart {
                ForEach(plot.points.indices, id: \.self) { index in
                    let point = plot.points[index]
                    if plot.connected {
                        LineMark(x: .value(plot.xAxis, point.x), y: .value(plot.yAxis, point.y))
                            .foregroundStyle(Color.accentColor.opacity(0.65))
                    }
                    PointMark(x: .value(plot.xAxis, point.x), y: .value(plot.yAxis, point.y))
                }
            }
            .chartXScale(domain: .automatic(includesZero: false))
            .chartXAxisLabel(plot.xAxis)
            .chartYAxisLabel(plot.yAxis)
            .frame(height: 195)
            .accessibilityLabel(title)
        }
    }

    private func residualHistogram(_ histogram: MinitabProjectGraph.Histogram) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Гистограмма остатков").font(.subheadline)
            histogramCharts(histogram).frame(height: 195)
        }
    }

    @ViewBuilder
    private func individualCharts(_ plot: MinitabProjectGraph.IndividualValuePlot, index: Int) -> some View {
        let seriesNames = Set(plot.panels.flatMap(\.groups).compactMap(\.series)).sorted()
        let sourceRows = plot.panels.reduce(into: IndexSet()) { rows, panel in
            for group in panel.groups {
                if let linked = group.sourceRows { rows.formUnion(IndexSet(linked)) }
            }
        }
        let activeBrush = plot.showsIndividualSymbols == false || sourceRows.isEmpty ? nil : brushing
        if let activeBrush {
            GraphBrushControls(brushing: activeBrush, sourceRows: sourceRows, active: Binding(
                get: { individualBrushing.contains(index) },
                set: { enabled in
                    if enabled { individualBrushing.insert(index) }
                    else { individualBrushing.remove(index) }
                }
            ))
        }
        let range = panelRange ?? 0..<plot.panels.count
        panelGrid(count: range.count, layout: plot.panelLayout, columnLimit: panelRange == nil ? nil : 2) { panel in
            individualChart(plot.panels[range.lowerBound + panel], plot: plot, seriesNames: seriesNames,
                            brushing: activeBrush, brushingEnabled: individualBrushing.contains(index))
        }
    }

    private func individualChart(_ panel: MinitabProjectGraph.IndividualValuePlot.Panel,
                                 plot: MinitabProjectGraph.IndividualValuePlot, seriesNames: [String],
                                 brushing: GraphBrushing?, brushingEnabled: Bool) -> some View {
        let showsObservations = plot.showsIndividualSymbols != false
        return Group {
            if !panel.label.isEmpty { Text(panel.label).font(.subheadline).fontWeight(.semibold) }
            if let multiplier = plot.errorBarMultiplier {
                Text("Стандартная ошибка × \(multiplier.formatted())").font(.caption).foregroundStyle(.secondary)
            }
            let dateColumn = plot.valueDateDisplay.map {
                Column(id: "", name: "", kind: .dateSerial, values: [], dateDisplay: $0)
            }
            let bounds = panel.groups.flatMap { [$0.confidenceInterval?.lower, $0.confidenceInterval?.upper].compactMap { $0 } }
                + [plot.reference].compactMap { $0 }
            let minimum = plot.valueRange?.lowerBound ?? (panel.groups.compactMap { $0.values.min() } + bounds).min() ?? 0
            let maximum = plot.valueRange?.upperBound ?? (panel.groups.compactMap { $0.values.max() } + bounds).max() ?? 1
            let padding = max((maximum - minimum) * 0.04, max(minimum.ulp, maximum.ulp) * 4)
            let low = minimum - padding
            let high = maximum + padding
            let scale = (high - low).isFinite ? low...high : minimum...maximum
            Chart {
                if let reference = plot.reference {
                    RuleMark(y: .value("Опорная линия", reference))
                        .foregroundStyle(.secondary)
                        .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 3]))
                        .accessibilityLabel("Опорная линия")
                        .accessibilityValue(dateColumn?.displayText(for: .number(reference)) ?? reference.formatted())
                }
                ForEach(panel.groups.indices, id: \.self) { index in
                    let group = panel.groups[index]
                    if showsObservations {
                        PointMark(x: .value("Выборка", Double(index)), y: .value("Значение", minimum))
                            .opacity(0)
                            .accessibilityLabel(group.label)
                            .accessibilityValue("\(group.values.count) наблюдений")
                        groupMean(group.mean, previous: index > 0 ? panel.groups[index - 1].mean : nil,
                                  index: index, showsSymbol: plot.showsMeanSymbols == true, connects: plot.connectsMeans == true)
                    } else if let estimate = group.mean {
                        let point = PointMark(x: .value("Выборка", Double(index)), y: .value("Оценка", estimate))
                            .accessibilityLabel(group.label)
                            .accessibilityValue(dateColumn?.displayText(for: .number(estimate)) ?? estimate.formatted())
                        if let series = group.series { point.foregroundStyle(by: .value("Ряд", series)) }
                        else { point.foregroundStyle(Color.accentColor) }
                    }
                    if let interval = group.confidenceInterval {
                        confidenceInterval(interval, label: group.label, at: index, in: scale,
                                           description: showsObservations ? "доверительный интервал" : "интервал",
                                           errorBarMultiplier: plot.errorBarMultiplier, series: group.series)
                    }
                }
            }
            .chartXScale(domain: -0.5...(Double(panel.groups.count) - 0.5))
            .chartYScale(domain: scale)
            .chartForegroundStyleScale(domain: seriesNames)
            .chartXAxis {
                AxisMarks(values: panel.groups.indices.map(Double.init)) { value in
                    if let position = value.as(Double.self), let index = Int(exactly: position), panel.groups.indices.contains(index) {
                        let label = panel.groups[index].label
                        AxisValueLabel(anchor: .top) {
                            Text(showsObservations ? label : label.replacingOccurrences(of: " · ", with: "\n"))
                                .multilineTextAlignment(showsObservations ? .leading : .center)
                        }
                    }
                }
            }
            .chartXAxisLabel(plot.categoryAxis)
            .chartYAxisLabel(plot.valueAxis)
            .chartYAxis {
                if let dateColumn {
                    AxisMarks { tick in
                        AxisGridLine()
                        AxisTick()
                        if let value = tick.as(Double.self) {
                            AxisValueLabel { Text(dateColumn.displayText(for: .number(value))) }
                        }
                    }
                } else {
                    AxisMarks()
                }
            }
            .chartOverlay {
                if showsObservations {
                    ComparisonPlotPoints(groups: panel.groups.map(\.values), scale: scale, accent: .accentColor,
                                         spread: true, jitter: plot.jitter, proxy: $0, sourceRows: panel.groups.map(\.sourceRows),
                                         brushing: brushing, brushingEnabled: brushingEnabled)
                }
            }
            .frame(minHeight: 240)
        }
    }

    private func boxplotCharts(_ boxplot: MinitabProjectGraph.Boxplot) -> some View {
        let range = panelRange ?? 0..<boxplot.panels.count
        return panelGrid(count: range.count, layout: boxplot.panelLayout, columnLimit: panelRange == nil ? nil : 2) { panelIndex in
            let panel = boxplot.panels[range.lowerBound + panelIndex]
            let range = boxplot.valueRange ?? panel.dataRange
            let dateColumn = boxplot.valueDateDisplay.map {
                Column(id: "", name: "", kind: .dateSerial, values: [], dateDisplay: $0)
            }
            if !panel.label.isEmpty { Text(panel.label).font(.subheadline).fontWeight(.semibold) }
            let chart = Chart {
                ForEach(panel.groups.indices, id: \.self) { index in
                    let group = panel.groups[index]
                    if let box = group.summary {
                        BoxPlotMarks(summary: box, x: Double(index), accent: .accentColor)
                            .accessibilityLabel(group.label)
                            .accessibilityValue("Медиана \(box.median.formatted()), N \(group.count)")
                        ForEach(box.outliers.indices, id: \.self) { outlier in
                            PointMark(x: .value("Выборка", Double(index)), y: .value("Выброс", box.outliers[outlier]))
                                .foregroundStyle(Color.accentColor)
                                .accessibilityLabel("\(group.label), выброс")
                                .accessibilityValue(box.outliers[outlier].formatted())
                        }
                    }
                    if let interval = group.confidenceInterval, let range {
                        confidenceInterval(interval, label: group.label, at: index, in: range)
                    }
                    groupMean(group.mean, previous: index > 0 ? panel.groups[index - 1].mean : nil,
                              index: index, showsSymbol: boxplot.showsMeanSymbols == true, connects: boxplot.connectsMeans == true)
                }
            }
            .chartXScale(domain: -0.5...(Double(panel.groups.count) - 0.5))
            .chartXAxis {
                AxisMarks(values: panel.groups.indices.map(Double.init)) { value in
                    if let position = value.as(Double.self), let index = Int(exactly: position), panel.groups.indices.contains(index) {
                        AxisValueLabel(anchor: .top) { Text(panel.groups[index].label) }
                    }
                }
            }
            .chartYAxis {
                if let dateColumn {
                    AxisMarks { tick in
                        AxisGridLine()
                        AxisTick()
                        if let value = tick.as(Double.self) {
                            AxisValueLabel { Text(dateColumn.displayText(for: .number(value))) }
                        }
                    }
                } else {
                    AxisMarks()
                }
            }
            .chartXAxisLabel(boxplot.categoryAxis)
            .chartYAxisLabel(boxplot.valueAxis)
            .frame(minHeight: 240)
            if let domain = boxplot.valueRange {
                let padding = max((domain.upperBound - domain.lowerBound) * 0.04,
                                  max(domain.lowerBound.ulp, domain.upperBound.ulp) * 4)
                let low = domain.lowerBound - padding, high = domain.upperBound + padding
                chart.chartYScale(domain: (high - low).isFinite ? low...high : domain)
            } else {
                chart.chartYScale(domain: .automatic(includesZero: false))
            }
        }
    }

    @ChartContentBuilder
    private func confidenceInterval(_ interval: MinitabProjectGraph.ConfidenceInterval, label: String,
                                    at index: Int, in range: ClosedRange<Double>,
                                    description: String = "доверительный интервал",
                                    errorBarMultiplier: Double? = nil, series: String? = nil) -> some ChartContent {
        let kind = errorBarMultiplier.map { "стандартная ошибка × \($0.formatted())" }
            ?? "\(description) \(interval.level.formatted(.percent))"
        let mark = RuleMark(x: .value("Выборка", Double(index)),
                        yStart: .value("Граница ДИ", interval.lower ?? range.lowerBound),
                        yEnd: .value("Граница ДИ", interval.upper ?? range.upperBound))
            .lineStyle(StrokeStyle(lineWidth: 2))
            .accessibilityLabel("\(label), \(kind)")
        if let series { mark.foregroundStyle(by: .value("Ряд", series)) }
        else { mark.foregroundStyle(Color.orange) }
    }

    @ChartContentBuilder
    private func groupMean(_ mean: Double?, previous: Double?, index: Int, showsSymbol: Bool, connects: Bool) -> some ChartContent {
        if let mean {
            if connects, let previous {
                LineMark(x: .value("Выборка", Double(index - 1)), y: .value("Среднее", previous), series: .value("Отрезок", index))
                    .foregroundStyle(Color.orange)
                LineMark(x: .value("Выборка", Double(index)), y: .value("Среднее", mean), series: .value("Отрезок", index))
                    .foregroundStyle(Color.orange)
            }
            if showsSymbol {
                PointMark(x: .value("Выборка", Double(index)), y: .value("Среднее", mean))
                    .symbol(.diamond)
                    .foregroundStyle(Color.orange)
                    .accessibilityLabel("Среднее")
                    .accessibilityValue(mean.formatted())
            }
        }
    }

    private func histogramCharts(_ histogram: MinitabProjectGraph.Histogram) -> some View {
        let sharedMaximum = histogram.panels.map(histogramMaximum).max()
        return ForEach(panelRange ?? histogram.panels.indices, id: \.self) { index in
            let panel = histogram.panels[index]
            let yMax = histogram.sharedY ? sharedMaximum ?? 1 : histogramMaximum(panel)
            if let first = panel.bins.first, let last = panel.bins.last {
                if !panel.label.isEmpty { Text(panel.label).font(.subheadline).fontWeight(.semibold) }
                Chart {
                    ForEach(panel.bins) { bin in
                        RectangleMark(xStart: .value("Начало", bin.lower), xEnd: .value("Конец", bin.upper),
                                      yStart: .value("Частота", 0), yEnd: .value("Частота", bin.count))
                            .foregroundStyle(Color.accentColor.opacity(0.55))
                    }
                    ForEach(panel.fit.indices, id: \.self) { sample in
                        let point = panel.fit[sample]
                        if (first.lower...last.upper).contains(point.x) {
                            LineMark(x: .value("Значение", point.x), y: .value("Подгонка", point.y))
                                .foregroundStyle(Color.orange)
                        }
                    }
                }
                .chartXScale(domain: first.lower...last.upper)
                .chartYScale(domain: 0...max(1, (yMax + min(yMax * 0.08, Double.greatestFiniteMagnitude - yMax)).rounded(.up)))
                .chartXAxisLabel(histogram.xAxis)
                .chartYAxisLabel(histogram.yAxis)
                .frame(minHeight: 195)
            }
        }
    }

    private func histogramMaximum(_ panel: MinitabProjectGraph.Histogram.Panel) -> Double {
        max(Double(panel.bins.map(\.count).max() ?? 0), panel.fit.map(\.y).max() ?? 0)
    }

    private func heatmapChart(_ heatmap: MinitabProjectGraph.Heatmap) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Chart {
                ForEach(heatmap.tiles.indices, id: \.self) { index in
                    let tile = heatmap.tiles[index]
                    let column = heatmap.columns[tile.x]
                    let row = heatmap.rows[tile.y]
                    RectangleMark(x: .value("Столбец", column), y: .value("Строка", row))
                        .foregroundStyle(tileColor(tile.value, in: heatmap))
                        .accessibilityLabel("\(column), \(row)")
                        .accessibilityValue(tile.value.formatted())
                        .annotation(position: .overlay) {
                            if heatmap.columns.count <= 8 && heatmap.rows.count <= 8 {
                                Text(tile.value.formatted(.number.precision(.fractionLength(0...3))))
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(tileIntensity(tile.value, in: heatmap) > 0.6 ? Color.white : Color.primary)
                            }
                        }
                }
            }
            .chartXScale(domain: heatmap.columns)
            .chartYScale(domain: Array(heatmap.rows.reversed()))
            .chartXAxis { AxisMarks(position: heatmap.upperXAxis ? .top : .bottom) }
            .chartXAxisLabel(heatmap.columnAxis)
            .chartYAxisLabel(heatmap.rowAxis)
            .frame(minHeight: max(230, Double(heatmap.rows.count) * 26))

            VStack(alignment: .leading, spacing: 4) {
                if !heatmap.statistic.isEmpty { Text(heatmap.statistic).font(.caption) }
                let center = heatmapCenter(heatmap)
                let stops = [heatmap.low] + [center].compactMap { $0 } + [heatmap.high]
                LinearGradient(colors: stops.map { tileColor($0, in: heatmap) }, startPoint: .leading, endPoint: .trailing)
                    .frame(height: 9)
                HStack {
                    Text(heatmap.low.formatted())
                    Spacer()
                    if let center {
                        Text(center.formatted())
                        Spacer()
                    }
                    Text(heatmap.high.formatted())
                }
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
            }
            .frame(maxWidth: 250)
        }
    }

    private func tileIntensity(_ value: Double, in map: MinitabProjectGraph.Heatmap) -> Double {
        let value = min(map.high, max(map.low, value))
        if let center = heatmapCenter(map) {
            return value < center ? (center - value) / (center - map.low) : (value - center) / (map.high - center)
        }
        return map.high > map.low ? (value - map.low) / (map.high - map.low) : 0.5
    }

    private func tileColor(_ value: Double, in map: MinitabProjectGraph.Heatmap) -> Color {
        let color: Color
        if let center = heatmapCenter(map) {
            color = value < center ? Color(red: 0.07, green: 0.31, blue: 0.65) : Color(red: 0.69, green: 0.17, blue: 0.13)
        } else {
            color = Color(red: 0.05, green: 0.35, blue: 0.39)
        }
        return color.opacity(0.13 + 0.87 * tileIntensity(value, in: map))
    }

    private func heatmapCenter(_ map: MinitabProjectGraph.Heatmap) -> Double? {
        if let center = map.center { return center }
        let midpoint = map.low * 0.5 + map.high * 0.5
        return map.diverging == true && map.low < midpoint && midpoint < map.high ? midpoint : nil
    }
}

private struct ImportedTimeSeriesChart: View {
    let series: MinitabProjectGraph.TimeSeries
    let brushing: GraphBrushing?
    var highlightedRows: IndexSet = []
    @State private var brushingEnabled = false

    private func x(_ index: Int) -> Double { series.axes?.positions[index] ?? series.positions?[index] ?? Double(index) }

    var body: some View {
        let rows = series.sourceRows
        if let subtitle = series.subtitle { Text(verbatim: subtitle).font(.subheadline) }
        if let brushing, let rows {
            GraphBrushControls(brushing: brushing, sourceRows: IndexSet(rows), active: $brushingEnabled)
        }
        let chart = Chart(series.values.indices, id: \.self) { index in
            let time = PlottableValue.value(series.timeAxis, x(index))
            let value = PlottableValue.value(series.valueAxis, series.values[index])
            if series.connected { LineMark(x: time, y: value, series: .value("Segment", series.segments?[index] ?? 0)) }
            if series.symbols || brushingEnabled { PointMark(x: time, y: value) }
            if let rows, (brushing?.rows ?? highlightedRows).contains(rows[index]) {
                PointMark(x: time, y: value).foregroundStyle(.orange).symbolSize(52)
            }
        }
        .chartXAxisLabel(series.timeAxis)
        .chartYAxisLabel(series.valueAxis)
        .frame(minHeight: 240)
        .chartOverlay { proxy in
            if brushingEnabled, let brushing, let rows {
                GeometryReader { geometry in
                    if let anchor = proxy.plotFrame {
                        let frame = geometry[anchor]
                        GraphBrushOverlay(frame: frame, points: {
                            series.values.indices.compactMap { index in
                                guard let x = proxy.position(forX: self.x(index)),
                                      let y = proxy.position(forY: series.values[index]) else { return nil }
                                return (rows[index], CGPoint(x: frame.minX + x, y: frame.minY + y))
                            }
                        }, update: brushing.update)
                    }
                }
            }
        }
        if let axes = series.axes {
            chart.chartXScale(domain: axes.xMin...axes.xMax)
                .chartYScale(domain: axes.yMin...axes.yMax)
                .chartYAxis {
                    if let ticks = axes.yTicks {
                        AxisMarks(position: .leading, values: ticks) { _ in
                            if axes.yGrid == true { AxisGridLine() }
                            AxisTick()
                            AxisValueLabel()
                        }
                    } else {
                        AxisMarks(position: .leading)
                    }
                }
                .chartXAxis {
                    AxisMarks(values: axes.ticks) { tick in
                        if axes.xGrid == true { AxisGridLine() }
                        AxisTick()
                        if let value = tick.as(Double.self), let index = axes.ticks.firstIndex(of: value) {
                            AxisValueLabel(anchor: series.positions == nil ? nil : (index == 0 ? .topLeading : (index == axes.ticks.count - 1 ? .topTrailing : .top)),
                                           orientation: series.positions == nil ? .vertical : .horizontal) {
                                Text(verbatim: axes.labels[index]).fixedSize()
                            }
                        }
                    }
                }
        } else if series.positions != nil {
            chart
        } else {
            chart.chartXScale(domain: -0.5...(Double(series.values.count) - 0.5)).chartXAxis {
                AxisMarks(values: Array(stride(from: 0, to: series.values.count, by: max(1, (series.values.count + 5) / 6)))) { tick in
                    AxisTick()
                    if let index = tick.as(Int.self), series.stamps.indices.contains(index) {
                        AxisValueLabel { Text(verbatim: series.stamps[index]) }
                    }
                }
            }
        }
        if let footnote = series.footnote { Text(verbatim: footnote).font(.caption) }
    }
}
