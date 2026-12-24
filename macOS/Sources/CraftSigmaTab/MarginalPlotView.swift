import AppKit
import Charts
import SigmaCore
import SwiftUI

extension MarginalPlot {
    var histogramAxes: [(label: String, axis: Axis)] {
        guard style == .histogram else { return [] }
        return [("X · " + x.name, x), ("Y · " + y.name, y)].filter { !$0.1.bins.isEmpty }
    }

    var denseHistogramAxes: [(label: String, axis: Axis)] {
        guard showsHistogramLabels else { return [] }
        return histogramAxes.filter { $0.axis.bins.count > 8 }
    }

    static func histogramRows(_ axis: Axis) -> [[String]] {
        func boundary(_ value: Double) -> String {
            guard let display = axis.dateDisplay else { return String(value) }
            let column = Column(id: "", name: "", kind: .dateSerial, values: [], dateDisplay: display)
            return column.displayText(for: .number(value)) + " (" + String(value) + ")"
        }
        return axis.bins.map { [boundary($0.lower), boundary($0.upper), String($0.count)] }
    }
}

struct MarginalPlotView: View {
    let plot: MarginalPlot
    let accent: Color
    var bubbles: BubblePlot? = nil
    var brushing: GraphBrushing? = nil
    var legendRange: Range<Int>? = nil
    var isDocumentImage = false
    var histogramFills: [Color?] = []
    var symbolColor: Color? = nil
    var xGridColor: Color? = nil
    var yGridColor: Color? = nil
    var xAxisColor: Color? = nil
    var yAxisColor: Color? = nil
    var xReferenceColors: [Color?] = []
    var yReferenceColors: [Color?] = []
    var importedXReferenceLabels: [MinitabProjectGraph.XY.ReferenceLabel?]? = nil
    var importedYReferenceLabels: [MinitabProjectGraph.XY.ReferenceLabel?]? = nil
    var importedXLabelColors: [Color?] = []
    var importedYLabelColors: [Color?] = []
    var showReferenceList = true
    @Environment(\.workspacePrintLayout) private var printLayout
    @Environment(\.colorScheme) private var colorScheme
    @State private var brushingEnabled = false

    private var sourceRows: [Int]? { bubbles?.points.map(\.row) ?? plot.observationRows }

    private func referenceLabels(_ axis: MarginalPlot.Axis, scale: BubblePlot.Axis?, imported: [MinitabProjectGraph.XY.ReferenceLabel?]?, colors: [Color?]) -> [(position: Double, value: Double, text: String, color: Color)] {
        if let imported {
            return axis.references.indices.compactMap { index in
                guard index < imported.count, let label = imported[index] else { return nil }
                let position = scale?.position(axis.references[index]) ?? marginalCoordinate(axis.references[index], in: axis.domain)
                guard (0...1).contains(position) else { return nil }
                return (position, axis.references[index], label.text, index < colors.count ? (colors[index] ?? .secondary) : .secondary)
            }
        }
        guard plot.margins == .none else { return [] }
        return axis.references.compactMap { value in
            let position = scale?.position(value) ?? marginalCoordinate(value, in: axis.domain)
            guard (0...1).contains(position) else { return nil }
            let text = axis.dateDisplay.map {
                Column(id: "", name: "", kind: .dateSerial, values: [], dateDisplay: $0).displayText(for: .number(value))
            } ?? Cell.number(value).text
            return (position, value, text, .red)
        }
    }
    private var xReferenceLabels: [(position: Double, value: Double, text: String, color: Color)] { referenceLabels(plot.x, scale: bubbles?.x, imported: importedXReferenceLabels, colors: importedXLabelColors) }
    private var yReferenceLabels: [(position: Double, value: Double, text: String, color: Color)] { referenceLabels(plot.y, scale: bubbles?.y, imported: importedYReferenceLabels, colors: importedYLabelColors) }
    private func needsReferenceList(_ text: String, horizontal: Bool) -> Bool {
        let font = NSFont.systemFont(ofSize: NSFont.smallSystemFontSize)
        let available = minimumChartWidth - 120
        let factor: CGFloat = plot.y.box != nil || !plot.y.bins.isEmpty ? 1.30 : 1
        let limit = horizontal ? available : max(0, available - factor * 240 - rightLabelWidth - 14)
        return (text as NSString).size(withAttributes: [.font: font]).width > limit
    }
    private func referenceListIndices(_ labels: [(position: Double, value: Double, text: String, color: Color)], horizontal: Bool) -> Set<Int> {
        var listed = Set(labels.indices.filter { needsReferenceList(labels[$0].text, horizontal: horizontal) })
        let ordered = labels.indices.sorted { labels[$0].position < labels[$1].position }
        let font = NSFont.systemFont(ofSize: NSFont.smallSystemFontSize)
        let span: CGFloat
        if horizontal {
            let margin = right
            let extent = margin.visible ? margin.end + (plot.style == .histogram && plot.showsHistogramLabels ? 0.08 : 0) : 1 + rightGap
            span = (minimumChartWidth - 120) / max(1, extent)
        } else {
            // shortcut: conservative vertical size; use measured chart geometry when available.
            span = 120
        }
        for (a, b) in zip(ordered, ordered.dropFirst()) {
            let spacing = abs(labels[a].position - labels[b].position) * span
            let needed = horizontal ? ([(labels[a].text as NSString), (labels[b].text as NSString)]
                .map { $0.size(withAttributes: [.font: font]).width }.reduce(0, +) / 2 + 4) : 16
            if spacing < needed { listed.insert(a); listed.insert(b) }
        }
        return listed
    }
    private var xReferenceListIndices: Set<Int> { referenceListIndices(xReferenceLabels, horizontal: true) }
    private var yReferenceListIndices: Set<Int> { referenceListIndices(yReferenceLabels, horizontal: false) }
    var referenceListRows: [(text: String, color: Color)] {
        let xList = xReferenceListIndices, yList = yReferenceListIndices
        let x = xReferenceLabels.enumerated().filter { xList.contains($0.offset) }.map { _, item in
            (text: "X · \(Cell.number(item.value).text): \(item.text)", color: item.color)
        }
        let y = yReferenceLabels.enumerated().filter { yList.contains($0.offset) }.map { _, item in
            (text: "Y · \(Cell.number(item.value).text): \(item.text)", color: item.color)
        }
        return x + y
    }
    private var inlineXReferenceLabels: [(position: Double, value: Double, text: String, color: Color)] {
        let listed = xReferenceListIndices
        return xReferenceLabels.enumerated().filter { !listed.contains($0.offset) }.map(\.element)
    }
    private var inlineYReferenceLabels: [(position: Double, value: Double, text: String, color: Color)] {
        let listed = yReferenceListIndices
        return yReferenceLabels.enumerated().filter { !listed.contains($0.offset) }.map(\.element)
    }
    private var topGap: Double {
        let axis = plot.x.highDisplay.majorLabels ? 0.10 : (plot.x.highDisplay.majorTicks || plot.x.highDisplay.minorTicks ? 0.08 : 0)
        return axis + (inlineXReferenceLabels.isEmpty ? 0 : 0.10)
    }
    private var rightLabelWidth: CGFloat {
        guard plot.y.highDisplay.majorLabels else { return 0 }
        let values = tickValues(plot.y, scale: bubbles?.y)
        let precision = labelPrecision(plot.y, scale: bubbles?.y, manualValues: values)
        let font = NSFont.systemFont(ofSize: NSFont.smallSystemFontSize)
        return ticks(plot.y, scale: bubbles?.y).map { value in
            (label(plot.y, position: value, scale: bubbles?.y, precision: precision, manualValues: values) as NSString)
                .size(withAttributes: [.font: font]).width
        }.max() ?? 0
    }
    private var minimumChartWidth: CGFloat { max(600, rightLabelWidth * 2 + 200) }
    private var rightGap: Double {
        let font = NSFont.systemFont(ofSize: NSFont.smallSystemFontSize)
        let referenceWidth = inlineYReferenceLabels.map { ($0.text as NSString).size(withAttributes: [.font: font]).width }.max() ?? 0
        guard plot.y.highDisplay.majorLabels || referenceWidth > 0 else { return plot.y.highDisplay.majorTicks || plot.y.highDisplay.minorTicks ? 0.08 : 0 }
        let width = rightLabelWidth + referenceWidth + 14
        let available = minimumChartWidth - 120
        let base = plot.y.box != nil || !plot.y.bins.isEmpty ? 1.30 : 1.0
        return max(0.08, base * Double(width / max(1, available - width)))
    }
    private var top: Margin { Margin(axis: plot.x, style: plot.style, horizontal: true, accent: accent, fill: histogramFills.first ?? nil, showsLabels: plot.showsHistogramLabels, offset: topGap) }
    private var right: Margin { Margin(axis: plot.y, style: plot.style, horizontal: false, accent: accent, fill: histogramFills.count > 1 ? histogramFills[1] : nil, showsLabels: plot.showsHistogramLabels, offset: rightGap) }
    private static let ticks = [0.0, 0.25, 0.5, 0.75, 1.0]

    private var xTicks: [Double] {
        guard plot.x.dateDisplay != nil, plot.x.ticks == nil, plot.x.majorTickCount == nil else { return ticks(plot.x, scale: bubbles?.x) }
        let font = NSFont.systemFont(ofSize: NSFont.smallSystemFontSize)
        let width = Self.ticks.map { position in
            (label(plot.x, position: position, scale: bubbles?.x, precision: 6, manualValues: [:]) as NSString)
                .size(withAttributes: [.font: font]).width
        }.max() ?? 0
        let extent = right.visible ? right.end + (plot.style == .histogram && plot.showsHistogramLabels ? 0.08 : 0) : 1 + rightGap
        let available = (minimumChartWidth - 120) / extent
        // shortcut: conservative fixed minimum width; adapt to measured plot frame after layout is available.
        if available / 4 >= width * 1.5 + 4 { return Self.ticks }
        if available / 2 >= width * 1.5 + 4 { return [0, 0.5, 1] }
        return [0, 1]
    }

    private func labelPositions(_ positions: [Double], axis: MarginalPlot.Axis, scale: BubblePlot.Axis?) -> [Double] {
        guard axis.dateDisplay != nil, axis.ticks == nil, axis.majorTickCount == nil else { return positions }
        var seen = Set<String>()
        return positions.filter { seen.insert(label(axis, position: $0, scale: scale, precision: 6, manualValues: [:])).inserted }
    }

    private var xLabelPositions: [Double] { labelPositions(xTicks, axis: plot.x, scale: bubbles?.x) }
    private var yLabelPositions: [Double] { labelPositions(ticks(plot.y, scale: bubbles?.y), axis: plot.y, scale: bubbles?.y) }

    private var xMinorTicks: [Double] {
        guard plot.x.dateDisplay != nil, plot.x.ticks == nil, plot.x.majorTickCount == nil else { return minorTicks(plot.x, scale: bubbles?.x) }
        return Self.minorPositions(between: xTicks, count: plot.x.minorTickCount ?? 1)
    }

    static func automaticTicks(in domain: ClosedRange<Double>) -> [Double] {
        let fallback = Array(Set(ticks.map { domain.lowerBound * (1 - $0) + domain.upperBound * $0 })).sorted()
        let guess = (domain.upperBound - domain.lowerBound) / 4
        guard guess.isFinite, guess > 0 else { return fallback }
        let magnitude = pow(10, floor(log10(guess)))
        guard magnitude.isFinite, magnitude > 0 else { return fallback }
        let unit = guess / magnitude
        let step = ([1.0, 2, 2.5, 5, 10].min { abs($0 - unit) < abs($1 - unit) } ?? 1) * magnitude
        let start = ceil(domain.lowerBound / step)
        guard step.isFinite, step > 0, start.isFinite, abs(start) < 9_007_199_254_740_992 else { return fallback }
        let values = (0..<16).map { (start + Double($0)) * step }.filter { $0.isFinite && domain.contains($0) }
        return values.isEmpty ? fallback : Array(Set(values)).sorted()
    }

    private func ticks(_ axis: MarginalPlot.Axis, scale: BubblePlot.Axis? = nil) -> [Double] {
        if scale != nil, let count = axis.majorTickCount {
            return (0..<count).map { Double($0) / Double(count - 1) }
        }
        if scale != nil && axis.ticks == nil && axis.majorTickCount == nil { return Self.ticks }
        if axis.ticks == nil && axis.majorTickCount == nil && axis.dateDisplay != nil { return Self.ticks }
        let values = axisTicks(axis, scale: scale)
        return Array(Set(values.map { scale?.position($0) ?? marginalCoordinate($0, in: axis.domain) }.filter { $0.isFinite && (0...1).contains($0) })).sorted()
    }

    private func axisTicks(_ axis: MarginalPlot.Axis, scale: BubblePlot.Axis? = nil) -> [Double] {
        if let ticks = axis.ticks { return ticks }
        if let count = axis.majorTickCount {
            // shortcut: равномерное размещение; заменить после сверки алгоритма Minitab.
            return (0..<count).map { index in
                let fraction = Double(index) / Double(count - 1)
                return scale?.value(at: fraction) ?? (axis.domain.lowerBound * (1 - fraction) + axis.domain.upperBound * fraction)
            }
        }
        return Self.automaticTicks(in: axis.domain)
    }

    private func minorTicks(_ axis: MarginalPlot.Axis, scale: BubblePlot.Axis? = nil) -> [Double] {
        let positions = axis.ticks != nil || axis.majorTickCount != nil || (scale == nil && axis.dateDisplay == nil) ? ticks(axis, scale: scale) : Self.ticks
        return Self.minorPositions(between: positions, count: axis.minorTickCount ?? 1)
    }

    static func minorPositions(between positions: [Double], count: Int) -> [Double] {
        guard count > 0 else { return [] }
        return zip(positions, positions.dropFirst()).flatMap { low, high in
            (1...count).map { low + (high - low) * Double($0) / Double(count + 1) }
        }
    }

    var body: some View {
        let top = top, right = right
        let legendStyles: [Int: MarginalPlot.SymbolStyle] = {
            guard let styles = plot.pointSymbols else { return [:] }
            var result: [Int: MarginalPlot.SymbolStyle] = [:]
            for (point, style) in zip(plot.points, styles) where result[point.group] == nil { result[point.group] = style }
            return result
        }()
        let xValues = tickValues(plot.x, scale: bubbles?.x), yValues = tickValues(plot.y, scale: bubbles?.y)
        let xPrecision = labelPrecision(plot.x, scale: bubbles?.x, manualValues: xValues)
        let yPrecision = labelPrecision(plot.y, scale: bubbles?.y, manualValues: yValues)
        let xExtent = right.visible ? right.end + (plot.style == .histogram && plot.showsHistogramLabels ? 0.08 : 0) : 1 + rightGap
        VStack(alignment: .leading, spacing: 6) {
            if let subtitle = bubbles?.subtitle { Text(subtitle).font(printLayout ? .custom("Helvetica", size: 13) : .subheadline) }
            if bubbles == nil {
                ForEach(Array(plot.subtitles.enumerated()), id: \.offset) { _, subtitle in Text(subtitle).font(printLayout ? .custom("Helvetica", size: 13) : .subheadline) }
            }
            if let bubbles { Text("Размер · \(bubbles.sizeLabel)").font(printLayout ? .custom("Helvetica", size: 11) : .caption).foregroundStyle(.secondary) }
            if let brushing, let sourceRows, plot.showsSymbols || bubbles != nil {
                GraphBrushControls(brushing: brushing, sourceRows: IndexSet(sourceRows), active: $brushingEnabled)
            }
            let chart = Chart {
                grid
                if top.visible { top }
                if right.visible { right }
                if plot.x.highDisplay.line {
                    if let xAxisColor {
                        RuleMark(xStart: .value("Начало", 0), xEnd: .value("Конец", 1), y: .value("Y", 1)).foregroundStyle(xAxisColor)
                    } else {
                        RuleMark(xStart: .value("Начало", 0), xEnd: .value("Конец", 1), y: .value("Y", 1)).foregroundStyle(.secondary.opacity(0.3))
                    }
                }
                if plot.y.highDisplay.line {
                    if let yAxisColor {
                        RuleMark(x: .value("X", 1), yStart: .value("Начало", 0), yEnd: .value("Конец", 1)).foregroundStyle(yAxisColor)
                    } else {
                        RuleMark(x: .value("X", 1), yStart: .value("Начало", 0), yEnd: .value("Конец", 1)).foregroundStyle(.secondary.opacity(0.3))
                    }
                }
            }
            .chartXScale(domain: 0...xExtent)
            .chartYScale(domain: 0...(top.visible ? top.end + (plot.style == .histogram && plot.showsHistogramLabels ? 0.08 : 0) : 1 + topGap))
            .chartXAxis {
                AxisMarks(values: xTicks) { value in
                    if plot.x.lowDisplay.majorTicks { AxisTick(length: 5) }
                    if plot.x.lowDisplay.majorLabels, let t = value.as(Double.self), xLabelPositions.contains(t) {
                        AxisValueLabel(anchor: t < 0.15 ? .topLeading : t > 0.85 ? .topTrailing : .top) {
                            Text(label(plot.x, position: t, scale: bubbles?.x, precision: xPrecision, manualValues: xValues)).fixedSize()
                        }
                    }
                }
                if plot.x.lowDisplay.minorTicks {
                    AxisMarks(values: xMinorTicks) { _ in AxisTick(length: 3) }
                }
            }
            .chartYAxis {
                AxisMarks(position: .leading, values: ticks(plot.y, scale: bubbles?.y)) { value in
                    if plot.y.lowDisplay.majorTicks { AxisTick(length: 5) }
                    if plot.y.lowDisplay.majorLabels, let t = value.as(Double.self), yLabelPositions.contains(t) {
                        AxisValueLabel {
                            Text(label(plot.y, position: t, scale: bubbles?.y, precision: yPrecision, manualValues: yValues)).fixedSize()
                        }
                    }
                }
                if plot.y.lowDisplay.minorTicks {
                    AxisMarks(position: .leading, values: minorTicks(plot.y, scale: bubbles?.y)) { _ in AxisTick(length: 3) }
                }
            }
            .chartXAxisLabel { Text(plot.x.name).hidden() }
            .chartYAxisLabel(position: .leading) { Text(plot.y.name).hidden() }
            .chartOverlay { proxy in
                GeometryReader { geometry in
                    if let anchor = proxy.plotFrame,
                       let left = proxy.position(forX: 0.0), let right = proxy.position(forX: 1.0),
                       let top = proxy.position(forY: 1.0), let bottom = proxy.position(forY: 0.0) {
                        let frame = geometry[anchor]
                        let chart = CGRect(x: frame.minX + left, y: frame.minY + top,
                                           width: right - left, height: bottom - top)
                        if plot.style == .histogram {
                            histogramOutlines(proxy: proxy, frame: frame)
                        }
                        Text(plot.x.name)
                            .font(printLayout ? .custom("Helvetica", size: 11) : .caption).foregroundStyle(.secondary)
                            .lineLimit(1).minimumScaleFactor(0.5).frame(width: chart.width)
                            .position(x: chart.midX, y: geometry.size.height - 8)
                            .allowsHitTesting(false)
                        Text(plot.y.name)
                            .font(printLayout ? .custom("Helvetica", size: 11) : .caption).foregroundStyle(.secondary)
                            .lineLimit(1).minimumScaleFactor(0.5).frame(width: chart.height)
                            .rotationEffect(.degrees(90))
                            .position(x: 8, y: chart.midY)
                            .allowsHitTesting(false)
                        highAxes(in: chart, xPrecision: xPrecision, yPrecision: yPrecision,
                                 xValues: xValues, yValues: yValues)
                        scatter(in: chart)
                            .allowsHitTesting(false)
                        if brushingEnabled, let brushing, let sourceRows {
                            GraphBrushOverlay(frame: chart, points: {
                                zip(sourceRows, plot.points).map { row, point in
                                    (row, Self.position(x: point.x, y: point.y, in: chart, plot: plot, bubbles: bubbles))
                                }
                            }, update: brushing.update)
                        }
                    }
                }
                .allowsHitTesting(brushingEnabled)
            }
            .frame(height: top.visible ? 325 : 275)
            .accessibilityLabel("\(plot.y.name) по оси Y, \(plot.x.name) по оси X")
            ViewThatFits(in: .horizontal) {
                chart.frame(minWidth: minimumChartWidth)
                VStack(alignment: .leading, spacing: 4) {
                    ScrollView(.horizontal) { chart.frame(width: minimumChartWidth) }
                    Text("Прокрутите график по горизонтали.")
                        .font(printLayout ? .custom("Helvetica", size: 11) : .caption).foregroundStyle(.secondary)
                }
            }
            if showReferenceList {
                let rows = referenceListRows
                ForEach(rows.indices, id: \.self) { index in
                    Text(verbatim: rows[index].text)
                        .font(printLayout ? .custom("Helvetica", size: 10) : .caption2).foregroundStyle(rows[index].color).textSelection(.enabled)
                }
            }
            if !plot.groupLabels.isEmpty, bubbles?.showsLegend != false {
                HStack(alignment: .top, spacing: 10) {
                    if let title = plot.groupTitle { Text(title).foregroundStyle(.secondary) }
                    if let legendRange {
                        VStack(alignment: .leading, spacing: 4) {
                            if legendRange.count < plot.groupLabels.count {
                                Text("Легенда: \(legendRange.lowerBound + 1)–\(legendRange.upperBound) из \(plot.groupLabels.count)")
                                    .foregroundStyle(.secondary)
                            }
                            ForEach(legendRange, id: \.self) { index in
                                groupLegendItem(index, style: legendStyles[index])
                            }
                        }
                    } else {
                        ViewThatFits(in: .horizontal) {
                            groupLegend(legendStyles).fixedSize(horizontal: true, vertical: false)
                            ScrollView(.horizontal) { groupLegend(legendStyles) }
                        }
                    }
                }.font(printLayout ? .custom("Helvetica", size: 11) : .caption)
            }
            Text("Число наблюдений — \(plot.points.reduce(0) { $0 + $1.count })")
                .font(printLayout ? .custom("Helvetica", size: 11) : .caption)
                .foregroundStyle(.secondary)
            if let footnote = bubbles?.footnote { Text(footnote).font(printLayout ? .custom("Helvetica", size: 11) : .caption).foregroundStyle(.secondary) }
            if bubbles == nil {
                ForEach(Array(plot.footnotes.enumerated()), id: \.offset) { _, footnote in Text(footnote).font(printLayout ? .custom("Helvetica", size: 11) : .caption).foregroundStyle(.secondary) }
            }
            if !plot.denseHistogramAxes.isEmpty {
                Text("На графике показана часть подписей. Полные частоты приведены в таблице.")
                    .font(printLayout ? .custom("Helvetica", size: 11) : .caption).foregroundStyle(.secondary)
            }
            if !isDocumentImage {
                if printLayout && !plot.denseHistogramAxes.isEmpty {
                    frequencyTables(plot.denseHistogramAxes)
                } else if !printLayout && !plot.histogramAxes.isEmpty {
                    DisclosureGroup("Границы и частоты гистограмм") { frequencyTables(plot.histogramAxes) }
                }
            }
            if plot.style == .dots && (top.dotsPerMarker > 1 || right.dotsPerMarker > 1) {
                Text("Наблюдений на точку").font(printLayout ? .custom("Helvetica", size: 11) : .caption).foregroundStyle(.secondary)
                if top.dotsPerMarker > 1 { Text("По оси X до \(top.dotsPerMarker)").font(printLayout ? .custom("Helvetica", size: 11) : .caption) }
                if right.dotsPerMarker > 1 { Text("По оси Y до \(right.dotsPerMarker)").font(printLayout ? .custom("Helvetica", size: 11) : .caption) }
            }
        }
    }

    private func frequencyTables(_ axes: [(label: String, axis: MarginalPlot.Axis)]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(Array(axes.enumerated()), id: \.offset) { _, item in
                Text("Частоты гистограммы · " + item.label).font(printLayout ? .custom("Helvetica", size: 13) : .subheadline)
                AnalysisResultsTable(header: ["Нижняя граница", "Верхняя граница", "Частота"],
                                     rows: MarginalPlot.histogramRows(item.axis))
            }
        }
    }

    nonisolated private static func position(x: Double, y: Double, in frame: CGRect,
                                             plot: MarginalPlot, bubbles: BubblePlot?) -> CGPoint {
        CGPoint(x: frame.minX + frame.width * (bubbles?.x.position(x) ?? marginalCoordinate(x, in: plot.x.domain)),
                y: frame.maxY - frame.height * (bubbles?.y.position(y) ?? marginalCoordinate(y, in: plot.y.domain)))
    }

    @ChartContentBuilder
    private var grid: some ChartContent {
        if plot.x.lowDisplay.line {
            if let xAxisColor {
                RuleMark(xStart: .value("Начало", 0), xEnd: .value("Конец", 1), y: .value("Y", 0)).foregroundStyle(xAxisColor)
            } else {
                RuleMark(xStart: .value("Начало", 0), xEnd: .value("Конец", 1), y: .value("Y", 0)).foregroundStyle(.secondary)
            }
        }
        if plot.y.lowDisplay.line {
            if let yAxisColor {
                RuleMark(x: .value("X", 0), yStart: .value("Начало", 0), yEnd: .value("Конец", 1)).foregroundStyle(yAxisColor)
            } else {
                RuleMark(x: .value("X", 0), yStart: .value("Начало", 0), yEnd: .value("Конец", 1)).foregroundStyle(.secondary)
            }
        }
        if plot.x.grid {
            if let xGridColor {
                ForEach(xTicks, id: \.self) { value in vertical(value).foregroundStyle(xGridColor) }
            } else if colorScheme == .dark {
                ForEach(xTicks, id: \.self) { value in vertical(value).foregroundStyle(.white.opacity(0.4)) }
            } else {
                ForEach(xTicks, id: \.self) { value in vertical(value).foregroundStyle(.secondary.opacity(0.17)) }
            }
        }
        if plot.y.grid {
            if let yGridColor {
                ForEach(ticks(plot.y, scale: bubbles?.y), id: \.self) { value in horizontal(value).foregroundStyle(yGridColor) }
            } else if colorScheme == .dark {
                ForEach(ticks(plot.y, scale: bubbles?.y), id: \.self) { value in horizontal(value).foregroundStyle(.white.opacity(0.4)) }
            } else {
                ForEach(ticks(plot.y, scale: bubbles?.y), id: \.self) { value in horizontal(value).foregroundStyle(.secondary.opacity(0.17)) }
            }
        }
        if plot.x.minorGrid {
            ForEach(xMinorTicks, id: \.self) { value in vertical(value).foregroundStyle(.secondary.opacity(0.1)) }
        }
        if plot.y.minorGrid {
            ForEach(minorTicks(plot.y, scale: bubbles?.y), id: \.self) { value in horizontal(value).foregroundStyle(.secondary.opacity(0.1)) }
        }
        ForEach(plot.x.references.indices, id: \.self) { index in
            let value = bubbles?.x.position(plot.x.references[index]) ?? marginalCoordinate(plot.x.references[index], in: plot.x.domain)
            if (0...1).contains(value) {
                vertical(value).foregroundStyle(index < xReferenceColors.count ? (xReferenceColors[index] ?? .red) : .red)
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 3]))
            }
        }
        ForEach(plot.y.references.indices, id: \.self) { index in
            let value = bubbles?.y.position(plot.y.references[index]) ?? marginalCoordinate(plot.y.references[index], in: plot.y.domain)
            if (0...1).contains(value) {
                horizontal(value).foregroundStyle(index < yReferenceColors.count ? (yReferenceColors[index] ?? .red) : .red)
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 3]))
            }
        }
    }

    private func vertical(_ t: Double) -> RuleMark {
        RuleMark(x: .value("X", t), yStart: .value("Начало", 0), yEnd: .value("Конец", 1))
    }

    private func horizontal(_ t: Double) -> RuleMark {
        RuleMark(xStart: .value("Начало", 0), xEnd: .value("Конец", 1), y: .value("Y", t))
    }

    private func histogramOutlines(proxy: ChartProxy, frame: CGRect) -> some View {
        Canvas { context, _ in
            var path = Path()
            for (axis, margin, horizontal) in [(plot.x, top, true), (plot.y, right, false)] {
                let largest = axis.bins.map(\.count).max() ?? 0
                guard largest > 0 else { continue }
                for bin in axis.bins where bin.count > 0 {
                    let low = marginalCoordinate(bin.lower, in: axis.domain)
                    let high = marginalCoordinate(bin.upper, in: axis.domain)
                    guard high > 0, low < 1 else { continue }
                    let lower = max(0, low), upper = min(1, high)
                    let height = margin.start + (margin.end - margin.start - 0.012) * Double(bin.count) / Double(largest)
                    let x1 = proxy.position(forX: horizontal ? lower : margin.start)
                    let x2 = proxy.position(forX: horizontal ? upper : height)
                    let y1 = proxy.position(forY: horizontal ? margin.start : lower)
                    let y2 = proxy.position(forY: horizontal ? height : upper)
                    guard let x1, let x2, let y1, let y2 else { continue }
                    path.addRect(CGRect(x: frame.minX + min(x1, x2), y: frame.minY + min(y1, y2),
                                        width: abs(x2 - x1), height: abs(y2 - y1)))
                }
            }
            context.stroke(path, with: .color(.primary.opacity(0.45)), lineWidth: 0.5)
        }
        .accessibilityHidden(true)
        .allowsHitTesting(false)
    }

    private func highAxes(in frame: CGRect, xPrecision: Int, yPrecision: Int,
                          xValues: [Double: Double], yValues: [Double: Double]) -> some View {
        let xLabels = plot.x.highDisplay.majorLabels ? xLabelPositions.map { label(plot.x, position: $0, scale: bubbles?.x, precision: xPrecision, manualValues: xValues) } : []
        let yLabels = plot.y.highDisplay.majorLabels ? yLabelPositions.map { label(plot.y, position: $0, scale: bubbles?.y, precision: yPrecision, manualValues: yValues) } : []
        var descriptions: [String] = []
        if !xLabels.isEmpty { descriptions.append("Верхняя шкала X: " + xLabels.joined(separator: ", ")) }
        if !yLabels.isEmpty { descriptions.append("Правая шкала Y: " + yLabels.joined(separator: ", ")) }
        if !xReferenceLabels.isEmpty { descriptions.append("Опорные линии X: " + xReferenceLabels.map(\.text).joined(separator: ", ")) }
        if !yReferenceLabels.isEmpty { descriptions.append("Опорные линии Y: " + yReferenceLabels.map(\.text).joined(separator: ", ")) }
        let description = descriptions.joined(separator: "; ")
        return Canvas { context, size in
            var marks = Path()
            func xMarks(_ positions: [Double], length: CGFloat) {
                for value in positions {
                    let x = frame.minX + frame.width * value
                    marks.move(to: CGPoint(x: x, y: frame.minY))
                    marks.addLine(to: CGPoint(x: x, y: frame.minY - length))
                }
            }
            func yMarks(_ positions: [Double], length: CGFloat) {
                for value in positions {
                    let y = frame.maxY - frame.height * value
                    marks.move(to: CGPoint(x: frame.maxX, y: y))
                    marks.addLine(to: CGPoint(x: frame.maxX + length, y: y))
                }
            }
            if plot.x.highDisplay.majorTicks { xMarks(xTicks, length: 5) }
            if plot.x.highDisplay.minorTicks { xMarks(xMinorTicks, length: 3) }
            if plot.y.highDisplay.majorTicks { yMarks(ticks(plot.y, scale: bubbles?.y), length: 5) }
            if plot.y.highDisplay.minorTicks { yMarks(minorTicks(plot.y, scale: bubbles?.y), length: 3) }
            context.stroke(marks, with: .color(.secondary), lineWidth: 1)
            if plot.x.highDisplay.majorLabels {
                for value in xLabelPositions {
                    let text = Text(label(plot.x, position: value, scale: bubbles?.x, precision: xPrecision, manualValues: xValues)).font(printLayout ? .custom("Helvetica", size: 10) : .caption2).foregroundStyle(.secondary)
                    let resolved = context.resolve(text)
                    let width = resolved.measure(in: CGSize(width: size.width, height: size.height)).width
                    let x = min(max(frame.minX + frame.width * value, width / 2), size.width - width / 2)
                    context.draw(resolved, at: CGPoint(x: x, y: frame.minY - 7), anchor: .bottom)
                }
            }
            if plot.y.highDisplay.majorLabels {
                for value in yLabelPositions {
                    let text = Text(label(plot.y, position: value, scale: bubbles?.y, precision: yPrecision, manualValues: yValues)).font(printLayout ? .custom("Helvetica", size: 10) : .caption2).foregroundStyle(.secondary)
                    context.draw(text, at: CGPoint(x: frame.maxX + 7, y: frame.maxY - frame.height * value), anchor: .leading)
                }
            }
            for item in inlineXReferenceLabels {
                let text = context.resolve(Text(verbatim: item.text).font(printLayout ? .custom("Helvetica", size: 10) : .caption2).foregroundStyle(item.color))
                let width = text.measure(in: size).width
                let x = min(max(frame.minX + frame.width * item.position, width / 2), size.width - width / 2)
                let y = frame.minY - (plot.x.highDisplay.majorLabels ? 24 : 7)
                context.draw(text, at: CGPoint(x: x, y: y), anchor: .bottom)
            }
            for item in inlineYReferenceLabels {
                let text = context.resolve(Text(verbatim: item.text).font(printLayout ? .custom("Helvetica", size: 10) : .caption2).foregroundStyle(item.color))
                let height = text.measure(in: size).height
                let y = min(max(frame.maxY - frame.height * item.position, height / 2), size.height - height / 2)
                let x = frame.maxX + 7 + (plot.y.highDisplay.majorLabels ? rightLabelWidth + 4 : 0)
                context.draw(text, at: CGPoint(x: x, y: y), anchor: .leading)
            }
        }.accessibilityLabel(description).accessibilityHidden(description.isEmpty).allowsHitTesting(false)
    }

    private func groupLegend(_ styles: [Int: MarginalPlot.SymbolStyle]) -> some View {
        HStack(spacing: 12) {
            ForEach(plot.groupLabels.indices, id: \.self) { index in
                groupLegendItem(index, style: styles[index])
            }
        }
    }

    @ViewBuilder private func groupLegendItem(_ index: Int, style pointStyle: MarginalPlot.SymbolStyle?) -> some View {
        if bubbles != nil || (pointStyle == nil && plot.symbolStyle == nil) {
            Label(plot.groupLabels[index], systemImage: "circle.fill").foregroundStyle(seriesColor(index))
        } else {
            let style = pointStyle ?? plot.symbolStyle
            let color = style?.color.flatMap(GraphSessionColor.color) ?? seriesColor(index)
            HStack(spacing: 4) {
                Canvas { context, _ in
                    var outline = Path(), fill = Path()
                    GraphSessionSymbol.append(style?.type ?? 6, center: CGPoint(x: 6, y: 6), radius: 4, outline: &outline, fill: &fill)
                    context.fill(fill, with: .color(color))
                    context.stroke(outline, with: .color(color), lineWidth: 1.2)
                }.frame(width: 12, height: 12).accessibilityHidden(true)
                Text(plot.groupLabels[index]).foregroundStyle(color)
            }
        }
    }

    private func seriesColor(_ group: Int) -> Color {
        let colors: [Color] = [accent, .orange, .indigo, .pink, .green, .purple, .blue, .brown]
        if let bubbles, bubbles.groupColors.indices.contains(group) {
            let style = bubbles.groupColors[group]
            return style.code.flatMap(GraphSessionColor.color) ?? colors[style.index % colors.count]
        }
        return colors[group % colors.count]
    }

    private func scatter(in frame: CGRect) -> some View {
        let plot = self.plot
        let bubbles = self.bubbles
        let sourceRows = self.sourceRows
        let brushedRows = brushing?.rows ?? []
        return Canvas { context, _ in
            func position(_ x: Double, _ y: Double) -> CGPoint {
                Self.position(x: x, y: y, in: frame, plot: plot, bubbles: bubbles)
            }
            func drawBrush(_ context: GraphicsContext) {
                guard !brushedRows.isEmpty, let sourceRows, sourceRows.count == plot.points.count else { return }
                var outline = Path()
                for (row, point) in zip(sourceRows, plot.points) where brushedRows.contains(row) {
                    let center = position(point.x, point.y)
                    guard center.x.isFinite, center.y.isFinite else { continue }
                    outline.addEllipse(in: CGRect(x: center.x - 5, y: center.y - 5, width: 10, height: 10))
                }
                context.stroke(outline, with: .color(.orange), lineWidth: 2)
            }
            if let bubbles {
                var context = context
                context.clip(to: Path(frame))
                let scale = bubbles.diameterScale(width: frame.width, height: frame.height)
                for index in plot.points.indices {
                    let point = plot.points[index]
                    let center = position(point.x, point.y)
                    let diameter = bubbles.diameterFraction(bubbles.points[index]) * scale
                    guard center.x.isFinite, center.y.isFinite, diameter > 0 else { continue }
                    let circle = CGRect(x: center.x - diameter / 2, y: center.y - diameter / 2,
                                        width: diameter, height: diameter)
                    context.fill(Path(ellipseIn: circle), with: .color(seriesColor(point.group).opacity(0.46)))
                }
                for index in plot.points.indices {
                    guard let label = bubbles.points[index].label else { continue }
                    let point = plot.points[index]
                    let center = position(point.x, point.y)
                    guard center.x.isFinite, center.y.isFinite else { continue }
                    context.draw(Text(label).font(printLayout ? .custom("Helvetica", size: 10) : .caption2), at: center)
                }
                drawBrush(context)
                return
            }
            var context = context
            context.clip(to: Path(frame))
            for line in plot.regressionLines {
                var path = Path()
                let first = position(line.xStart, line.yStart), last = position(line.xEnd, line.yEnd)
                guard first.x.isFinite, first.y.isFinite, last.x.isFinite, last.y.isFinite else { continue }
                path.move(to: first)
                path.addLine(to: last)
                context.stroke(path, with: .color(line.group.map(seriesColor) ?? (plot.groupLabels.isEmpty ? accent : .primary)), lineWidth: 1.5)
            }
            guard plot.showsSymbols else { return }
            var keys: [MarkerKey] = [], buckets: [MarkerKey: Int] = [:]
            var marks: [Path] = [], outlines: [Path] = []
            if plot.pointSymbols == nil {
                for group in 0..<max(1, plot.groupLabels.count) {
                    let key = MarkerKey(group: group, style: plot.symbolStyle)
                    buckets[key] = keys.count; keys.append(key); marks.append(Path()); outlines.append(Path())
                }
            }
            for (index, point) in plot.points.enumerated() {
                let p = position(point.x, point.y)
                guard p.x.isFinite, p.y.isFinite else { continue }
                let style = plot.pointSymbols?[index] ?? plot.symbolStyle
                let key = MarkerKey(group: point.group, style: style)
                let bucket: Int
                if let existing = buckets[key] { bucket = existing }
                else { bucket = keys.count; buckets[key] = bucket; keys.append(key); marks.append(Path()); outlines.append(Path()) }
                GraphSessionSymbol.append(style?.type ?? 6, center: p, radius: CGFloat(style?.size ?? 1) * 2.6,
                                          outline: &outlines[bucket], fill: &marks[bucket])
            }
            for (index, path) in marks.enumerated() {
                let key = keys[index]
                let savedColor = key.style?.color == nil ? symbolColor : nil
                let color = key.style?.color.flatMap(GraphSessionColor.color) ?? savedColor ?? seriesColor(key.group)
                let opacity = savedColor == nil ? 0.88 : 1.0
                context.fill(path, with: .color(color.opacity(opacity)))
                context.stroke(outlines[index], with: .color(color.opacity(opacity)), lineWidth: 1.2)
            }
            drawBrush(context)
        }
        .accessibilityHidden(true)
    }

    private struct MarkerKey: Hashable {
        let group: Int
        let style: MarginalPlot.SymbolStyle?
    }

    private func tickValues(_ axis: MarginalPlot.Axis, scale: BubblePlot.Axis? = nil) -> [Double: Double] {
        if let scale, let count = axis.majorTickCount {
            return Dictionary(uniqueKeysWithValues: (0..<count).map { index in
                let position = Double(index) / Double(count - 1)
                return (position, scale.value(at: position))
            })
        }
        guard axis.ticks != nil || axis.majorTickCount != nil || axis.dateDisplay == nil else { return [:] }
        guard scale == nil || axis.ticks != nil || axis.majorTickCount != nil else { return [:] }
        let values = axisTicks(axis, scale: scale)
        let pairs = values.map { (scale?.position($0) ?? marginalCoordinate($0, in: axis.domain), $0) }.filter { $0.0.isFinite }
        return Dictionary(pairs, uniquingKeysWith: { first, _ in first })
    }

    private func axisValue(_ axis: MarginalPlot.Axis, position: Double, scale: BubblePlot.Axis?, manualValues: [Double: Double]) -> Double {
        manualValues[position] ?? scale?.value(at: position) ?? axis.domain.lowerBound.addingProduct(axis.domain.upperBound - axis.domain.lowerBound, position)
    }

    private func labelPrecision(_ axis: MarginalPlot.Axis, scale: BubblePlot.Axis?, manualValues: [Double: Double]) -> Int {
        guard axis.dateDisplay == nil else { return 6 }
        let values = Set(ticks(axis, scale: scale).map { axisValue(axis, position: $0, scale: scale, manualValues: manualValues) })
        for digits in 6...17 {
            let format = FloatingPointFormatStyle<Double>.number.precision(.significantDigits(1...digits))
            let labels = values.map { $0.formatted(format) }
            if Set(labels).count == values.count && (axis.ticks == nil || manualValues.isEmpty || zip(values, labels).allSatisfy({ (try? format.parseStrategy.parse($0.1)) == $0.0 })) { return digits }
        }
        return 17
    }

    private func label(_ axis: MarginalPlot.Axis, position: Double, scale: BubblePlot.Axis?, precision: Int, manualValues: [Double: Double]) -> String {
        let value = axisValue(axis, position: position, scale: scale, manualValues: manualValues)
        if let display = axis.dateDisplay {
            let date = Column(id: "", name: "", kind: .dateSerial, values: [], dateDisplay: display)
            return date.displayText(for: .number(value))
        }
        return value.formatted(.number.precision(.significantDigits(1...precision)))
    }
}

private struct Margin: ChartContent {
    let axis: MarginalPlot.Axis
    let style: MarginalPlot.Style
    let horizontal: Bool
    let accent: Color
    let fill: Color?
    let showsLabels: Bool
    let offset: Double
    var start: Double { (style == .histogram ? 1 : 1.06) + offset }
    var end: Double { 1.30 + offset }

    var visible: Bool { axis.box != nil || !axis.bins.isEmpty }
    private var largest: Int { axis.bins.map(\.count).max() ?? 0 }
    var dotsPerMarker: Int { max(1, (largest + 11) / 12) }
    private var maxDots: Int { (largest + dotsPerMarker - 1) / dotsPerMarker }

    var body: some ChartContent {
        if let box = axis.box {
            let low = marginalCoordinate(box.low, in: axis.domain), high = marginalCoordinate(box.high, in: axis.domain)
            let q1 = marginalCoordinate(box.lowerQuartile, in: axis.domain), q3 = marginalCoordinate(box.upperQuartile, in: axis.domain)
            let median = marginalCoordinate(box.median, in: axis.domain), center = (start + end) / 2
            if q1 >= 0 && low <= 1 { segment(max(0, low), min(1, q1), center).foregroundStyle(accent) }
            if high >= 0 && q3 <= 1 { segment(max(0, q3), min(1, high), center).foregroundStyle(accent) }
            if q3 >= 0 && q1 <= 1 { band(max(0, q1), min(1, q3), center - 0.045, center + 0.045).foregroundStyle(accent.opacity(0.35)) }
            if (0...1).contains(low) { tick(low, center - 0.025, center + 0.025).foregroundStyle(accent) }
            if (0...1).contains(high) { tick(high, center - 0.025, center + 0.025).foregroundStyle(accent) }
            if (0...1).contains(median) { tick(median, center - 0.045, center + 0.045).foregroundStyle(accent) }
            ForEach(box.outliers.indices, id: \.self) { index in
                let value = marginalCoordinate(box.outliers[index], in: axis.domain)
                if (0...1).contains(value) { point(value, center).foregroundStyle(accent).symbolSize(17) }
            }
        } else if style == .histogram, largest > 0 {
            ForEach(axis.bins.indices, id: \.self) { index in
                let bin = axis.bins[index]
                let low = marginalCoordinate(bin.lower, in: axis.domain), high = marginalCoordinate(bin.upper, in: axis.domain)
                if high > 0 && low < 1 {
                    band(max(0, low), min(1, high),
                         start, elevation(Double(bin.count) / Double(largest)))
                        .foregroundStyle(fill ?? accent.opacity(0.5))
                        .accessibilityLabel("Частота \(bin.count)")
                        .annotation(position: horizontal ? .top : .trailing, spacing: 1) {
                            if showsLabels && index.isMultiple(of: max(1, (axis.bins.count + 7) / 8)) {
                                Text(String(bin.count)).font(.caption2)
                            }
                        }
                }
            }
        } else if maxDots > 0 {
            ForEach(axis.bins.indices, id: \.self) { index in
                let bin = axis.bins[index]
                let center = marginalCoordinate(bin.lower + (bin.upper - bin.lower) / 2, in: axis.domain)
                let count = (bin.count + dotsPerMarker - 1) / dotsPerMarker
                if (0...1).contains(center) {
                    ForEach(0..<count, id: \.self) { level in
                        point(center, elevation((Double(level) + 0.5) / Double(maxDots)))
                            .foregroundStyle(accent).symbolSize(12)
                    }
                }
            }
        }
    }

    private func elevation(_ fraction: Double) -> Double { start + (end - start - 0.012) * fraction }

    private func point(_ t: Double, _ height: Double) -> PointMark {
        PointMark(x: .value("X", horizontal ? t : height), y: .value("Y", horizontal ? height : t))
    }

    private func band(_ low: Double, _ high: Double, _ bottom: Double, _ top: Double) -> RectangleMark {
        RectangleMark(xStart: .value("Начало X", horizontal ? low : bottom), xEnd: .value("Конец X", horizontal ? high : top),
                      yStart: .value("Начало Y", horizontal ? bottom : low), yEnd: .value("Конец Y", horizontal ? top : high))
    }

    private func segment(_ low: Double, _ high: Double, _ height: Double) -> RuleMark {
        if horizontal { return RuleMark(xStart: .value("Начало", low), xEnd: .value("Конец", high), y: .value("Y", height)) }
        return RuleMark(x: .value("X", height), yStart: .value("Начало", low), yEnd: .value("Конец", high))
    }

    private func tick(_ t: Double, _ low: Double, _ high: Double) -> RuleMark {
        if horizontal { return RuleMark(x: .value("X", t), yStart: .value("Начало", low), yEnd: .value("Конец", high)) }
        return RuleMark(xStart: .value("Начало", low), xEnd: .value("Конец", high), y: .value("Y", t))
    }
}

private func marginalCoordinate(_ value: Double, in range: ClosedRange<Double>) -> Double {
    (value - range.lowerBound) / (range.upperBound - range.lowerBound)
}
