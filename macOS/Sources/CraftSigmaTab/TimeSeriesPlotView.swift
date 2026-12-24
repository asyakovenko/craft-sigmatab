import AppKit
import SigmaCore
import SwiftUI
import UniformTypeIdentifiers

struct TimeSeriesPlotView: View {
    @Environment(\.workspacePrintLayout) private var isPrinting
    let result: TimeSeriesPlot.Result
    var store: (([Column]) -> Void)? = nil
    var allowExport = true
    var brushing: GraphBrushing? = nil
    var cursor: ((Int, [Int]) -> Binding<Int?>)? = nil
    @State private var brushingEnabled = false
    @State private var facetIndex = 0
    @State private var seriesPage = 0
    @State private var exportIssue: String?
    private let pageSize = 6
    private let facetsPerPage = 9
    static func cursorKey(facet: Int, indices: [Int]) -> String {
        "\(facet):" + indices.map(String.init).joined(separator: ",")
    }

    static func inspection(result: TimeSeriesPlot.Result, facet: TimeSeriesPlot.Facet, indices: [Int], selected: Int?) -> String {
        let categorical = result.options.categoricalLinePlot == true
        guard let selected else { return categorical ? "Позиций: \(facet.rows.count)" : "\(facet.rows.count) периодов" }
        let row = result.usesOriginalIndex ? selected : facet.rows[selected]
        guard !result.usesOriginalIndex || facet.rows.binaryContains(row) else { return "Строка \(row + 1) вне выборки" }
        let labels = result.options.timeAxis.scale?.labels(for: row + 1).compactMap { $0 }.joined(separator: " · ")
        let group = result.groupIDs.map { result.grouping.joined(separator: " / ") + " " + result.groupNames[$0[row]] }
        let values = indices.map { index in
            let series = result.series[index]
            let cell = series.values.indices.contains(row) ? series.values[row] : .missing
            let raw = series.name + " " + series.displayText(for: cell)
            guard let estimate = result.smoothers?.first?.values[index][row] else { return raw }
            return raw + " · LOWESS " + series.displayText(for: .number(estimate))
        }
        return ([categorical ? nil : "Строка \(row + 1)", labels, group].compactMap { $0 } + values).joined(separator: " · ")
    }

    private var facet: TimeSeriesPlot.Facet { result.facets[facetIndex] }
    private var comparesFacets: Bool {
        guard result.facets.count > 1 else { return false }
        return result.options.area.map { !$0.separatePanels } ?? (result.series.count == 1)
    }
    private var visibleFacets: ArraySlice<TimeSeriesPlot.Facet> {
        result.facets.dropFirst(facetIndex).prefix(facetsPerPage)
    }

    private var charts: [[Int]] {
        if result.options.layout == .overlay { return [Array(result.series.indices)] }
        return result.series.indices.dropFirst(seriesPage * pageSize).prefix(pageSize).map { [$0] }
    }

    var body: some View {
        if isPrinting {
            if comparesFacets {
                TimeSeriesFacetGrid(result: result, facets: result.facets[...])
            } else {
                let indices = Array(result.series.indices)
                let panels = result.options.layout == .overlay ? [indices] : indices.map { [$0] }
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(result.facets) { facet in
                        TimeSeriesFigure(result: result, facet: facet, charts: panels)
                    }
                }
            }
        } else {
            interactivePlot
        }
    }

    private var interactivePlot: some View {
        let brushing = result.supportsBrushing ? self.brushing : nil
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                if comparesFacets, result.facets.count > facetsPerPage {
                    Button("Назад") { facetIndex -= facetsPerPage }.disabled(facetIndex == 0)
                    Text("Панели \(facetIndex + 1)…\(facetIndex + visibleFacets.count) из \(result.facets.count)")
                        .font(.callout).monospacedDigit()
                    Button("Далее") { facetIndex += facetsPerPage }
                        .disabled(facetIndex + facetsPerPage >= result.facets.count)
                } else if !comparesFacets, result.facets.count > 1 {
                    Picker("Группа панелей", selection: $facetIndex) {
                        ForEach(result.facets) { facet in Text(facet.title).tag(facet.id) }
                    }.fixedSize()
                }
                if result.options.layout != .overlay, result.series.count > pageSize {
                    Button("Назад") { seriesPage -= 1 }.disabled(seriesPage == 0)
                    Text("Ряды \(seriesPage * pageSize + 1)…\(min(result.series.count, (seriesPage + 1) * pageSize))")
                        .font(.callout).monospacedDigit()
                    Button("Далее") { seriesPage += 1 }.disabled((seriesPage + 1) * pageSize >= result.series.count)
                }
                Spacer()
                if let store, let smoothers = result.smoothers {
                    Menu("Записать на лист") {
                        ForEach(smoothers.indices, id: \.self) { index in
                            if smoothers.count == 1 {
                                storageButtons(index, store: store)
                            } else {
                                Menu("LOWESS \(index + 1)") { storageButtons(index, store: store) }
                            }
                        }
                    }.fixedSize()
                }
                if allowExport { Button("Сохранить PNG", action: save) }
            }
            if let exportIssue { Text(exportIssue).foregroundStyle(.red).font(.callout) }
            if let brushing {
                let panels = comparesFacets ? Array(visibleFacets) : [facet]
                let rows = result.observedRows(in: panels, series: comparesFacets ? [0] : charts.flatMap { $0 })
                GraphBrushControls(brushing: brushing, sourceRows: rows, active: $brushingEnabled)
            }
            if comparesFacets {
                TimeSeriesFacetGrid(result: result, facets: visibleFacets, brushing: brushing, brushingEnabled: brushingEnabled, cursor: cursor)
            } else {
                TimeSeriesFigure(result: result, facet: facet, charts: charts, brushing: brushing, brushingEnabled: brushingEnabled, cursor: cursor)
                    .id(facetIndex * result.series.count + seriesPage)
            }
        }
    }

    @ViewBuilder private func storageButtons(_ index: Int, store: @escaping ([Column]) -> Void) -> some View {
        Button("Сглаженные значения") { write(index, statistic: .fits, store: store) }
        Button("Остатки LOWESS") { write(index, statistic: .residuals, store: store) }
    }

    private func write(_ index: Int, statistic: TimeSeriesPlot.SmoothOutput, store: ([Column]) -> Void) {
        do {
            store(try result.output(for: index, statistic: statistic))
            exportIssue = nil
        } catch { exportIssue = error.localizedDescription }
    }

    @MainActor private func save() {
        let data = comparesFacets
            ? TimeSeriesFacetGrid(result: result, facets: visibleFacets, cursor: cursor).pngData()
            : TimeSeriesFigure(result: result, facet: facet, charts: charts, cursor: cursor).pngData()
        guard let data else {
            exportIssue = "Не удалось сформировать изображение."
            return
        }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        panel.nameFieldStringValue = result.options.area != nil ? "Area Graph.png"
            : result.options.categoricalLinePlot == true ? "Line Plot.png" : "Time Series.png"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try data.write(to: url, options: .atomic)
            exportIssue = nil
        } catch { exportIssue = error.localizedDescription }
    }

    @MainActor static func save(_ export: SessionCommands.GraphExport, beside project: URL?) throws -> Int {
        guard case .timeSeries(let result) = export.plot else {
            throw SigmaError.invalid("GSAVE не получил график временного ряда.")
        }
        let figuresPerFacet = result.options.layout == .separate ? result.series.count : 1
        guard result.facets.count <= 300 / figuresPerFacet else {
            throw SigmaError.invalid("GSAVE сохраняет до 300 графиков за одну команду.")
        }
        let url = SessionGraphFile.url(for: export.path, beside: project)
        if let area = result.options.area, !area.separatePanels, result.facets.count > 1 {
            try SessionGraphFile.write(to: [url]) { _ in
                TimeSeriesFacetGrid(result: result, facets: result.facets[...]).pngData()
            }
            return 1
        }
        let count = result.facets.count * figuresPerFacet
        let destinations = (0..<count).map { index in
            if count == 1 { return url }
            let base = url.deletingPathExtension().lastPathComponent.prefix(5)
            return url.deletingLastPathComponent().appendingPathComponent(String(base) + String(format: "%03d", index + 1) + ".png")
        }
        try SessionGraphFile.write(to: destinations) { index in
            let facet = result.facets[index / figuresPerFacet]
            let charts: [[Int]]
            switch result.options.layout {
            case .separate: charts = [[index % figuresPerFacet]]
            case .overlay: charts = [Array(result.series.indices)]
            case .panels: charts = result.series.indices.map { [$0] }
            }
            return TimeSeriesFigure(result: result, facet: facet, charts: charts).pngData()
        }
        return count
    }
}

struct TimeSeriesFacetGrid: View {
    let result: TimeSeriesPlot.Result
    let facets: ArraySlice<TimeSeriesPlot.Facet>
    var brushing: GraphBrushing? = nil
    var brushingEnabled = false
    var legendRange: Range<Int>? = nil
    var groupLegendRange: Range<Int>? = nil
    var cursor: ((Int, [Int]) -> Binding<Int?>)? = nil
    var highlightedRows: IndexSet = []

    var body: some View {
        let indices = result.options.area == nil ? [0] : Array(result.series.indices)
        VStack(alignment: .leading, spacing: 10) {
            if let subtitle = result.options.subtitle { Text(subtitle).foregroundStyle(.secondary) }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 250), spacing: 12, alignment: .topLeading)], spacing: 12) {
                ForEach(facets) { facet in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(facet.title).font(.headline).accessibilityAddTraits(.isHeader)
                        TimeSeriesPanel(result: result, facet: facet, indices: indices, showTime: true,
                                        brushing: brushing, brushingEnabled: brushingEnabled, cursor: cursor?(facet.id, indices), highlightedRows: highlightedRows)
                            .frame(height: 172)
                    }
                }
            }
            if result.options.showLegend, let area = result.options.area {
                TimeSeriesLegend(ids: indices, names: result.series.map(\.name), band: true, area: area, range: legendRange)
            } else if result.options.showLegend, let ids = result.groupIDs {
                let visible = Set(facets.lazy.flatMap(\.rows).map { ids[$0] }).sorted()
                TimeSeriesLegend(ids: visible, names: result.groupNames, band: false,
                                 heading: result.grouping.joined(separator: " / "), range: groupLegendRange)
            }
            if let footnote = result.options.footnote { Text(footnote).font(.caption).foregroundStyle(.secondary) }
        }
    }

    @MainActor func pngData() -> Data? {
        TimeSeriesFigure.pngData(title: result.options.title, content: self, scale: facets.count > 9 ? 1 : 2)
    }
}

struct TimeSeriesFigure: View {
    @Environment(\.workspacePrintLayout) private var isPrinting
    let result: TimeSeriesPlot.Result
    let facet: TimeSeriesPlot.Facet
    let charts: [[Int]]
    var brushing: GraphBrushing? = nil
    var brushingEnabled = false
    var legendRange: Range<Int>? = nil
    var groupLegendRange: Range<Int>? = nil
    var cursor: ((Int, [Int]) -> Binding<Int?>)? = nil
    var highlightedRows: IndexSet = []
    var isFinalSeriesPage = true

    private static let colors: [Color] = [.blue, .purple, .teal, .pink, .indigo, .orange, .brown, .green]

    private var stageIDs: [Int] {
        guard let ids = result.groupIDs else { return [] }
        return Set(facet.rows.map { ids[$0] }).sorted()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let subtitle = result.options.subtitle { Text(subtitle).foregroundStyle(.secondary) }
            if !facet.title.isEmpty { Text(facet.title).font(.headline) }
            ForEach(charts.indices, id: \.self) { index in
                let columns = charts[index]
                let height: CGFloat = result.options.area != nil ? 235 : charts.count > 1 ? 238 : isPrinting ? 270 : brushing == nil ? 320 : 264
                if columns.count == 1 { Text(result.series[columns[0]].name).font(.headline) }
                TimeSeriesPanel(result: result, facet: facet, indices: columns,
                                showTime: result.options.layout != .panels || (isFinalSeriesPage && index == charts.count - 1),
                                brushing: brushing, brushingEnabled: brushingEnabled, cursor: cursor?(facet.id, columns), highlightedRows: highlightedRows)
                    .frame(height: height)
            }
            if result.options.showLegend, let overlaid = charts.first, overlaid.count > 1 {
                let names = result.series.enumerated().map { index, column in
                    result.usesSecondaryScale(index) ? column.name + " · правая ось" : column.name
                }
                TimeSeriesLegend(ids: overlaid, names: names, band: result.options.area != nil,
                                 heading: result.options.seriesLegendTitle ?? (legendRange == nil ? "" : "Ряды"), area: result.options.area, range: legendRange)
            }
            if result.options.showLegend, let smoothers = result.smoothers {
                ForEach(smoothers.indices, id: \.self) { index in
                    let options = smoothers[index].options
                    let description = "LOWESS · \(options.fraction.formatted(.percent)) · шагов \(options.steps)"
                    HStack(spacing: 6) {
                        Path { path in
                            path.move(to: CGPoint(x: 0, y: 3))
                            path.addLine(to: CGPoint(x: 18, y: 3))
                        }.stroke(.primary.opacity(0.75), style: StrokeStyle(lineWidth: 2, dash: Self.smootherDash(index)))
                            .frame(width: 18, height: 6)
                        Text(description).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            if result.options.showLegend, !stageIDs.isEmpty {
                TimeSeriesLegend(ids: stageIDs, names: result.groupNames, band: charts.contains { $0.count > 1 },
                                 heading: result.grouping.joined(separator: " / "), range: groupLegendRange)
            }
            if let footnote = result.options.footnote { Text(footnote).font(.caption).foregroundStyle(.secondary) }
        }
    }

    static func color(_ index: Int) -> Color { colors[index % colors.count] }

    static func areaColor(_ index: Int, options: TimeSeriesPlot.AreaOptions) -> Color {
        let colors = options.fillColors
        return colors.indices.contains(index) ? GraphSessionColor.color(colors[index]) ?? color(index) : color(index)
    }

    static func seriesDash(_ index: Int) -> [CGFloat] { index.isMultiple(of: 2) ? [] : [5, 3] }

    static func smootherDash(_ index: Int) -> [CGFloat] {
        index == 0 ? [] : [CGFloat(4 + (index - 1) % 5 * 2), 3]
    }

    @MainActor func pngData() -> Data? {
        let height = 135 + (charts.count == 1 ? 365 : charts.count * 292)
        guard height <= 12_000 else { return nil }
        return Self.pngData(title: result.options.title, content: self, scale: height > 4_000 ? 1 : 2)
    }

    @MainActor static func pngData(title: String, content: some View, scale: CGFloat = 2) -> Data? {
        let document = VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.title2.weight(.semibold))
            content
        }
        .padding(20)
        .frame(width: 980, alignment: .topLeading)
        .fixedSize(horizontal: false, vertical: true)
        .background(.white).environment(\.colorScheme, .light)
        let renderer = ImageRenderer(content: document)
        renderer.scale = scale
        return renderer.cgImage.flatMap { NSBitmapImageRep(cgImage: $0).representation(using: .png, properties: [:]) }
    }
}

private struct TimeSeriesLegend: View {
    let ids: [Int]
    let names: [String]
    let band: Bool
    var heading = ""
    var area: TimeSeriesPlot.AreaOptions?
    var range: Range<Int>? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            if !heading.isEmpty { Text(heading).font(.caption).foregroundStyle(.secondary) }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 14) { keys }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 138), alignment: .leading)], alignment: .leading, spacing: 3) {
                    keys
                }
            }
        }
    }

    @ViewBuilder private var keys: some View {
        let visible = range.map { Array(ids[$0]) } ?? Array(ids.prefix(16))
        ForEach(visible, id: \.self) { id in
            HStack(spacing: 5) {
                let color = TimeSeriesFigure.color(id)
                if let area {
                    RoundedRectangle(cornerRadius: 2)
                        .fill(TimeSeriesFigure.areaColor(id, options: area).opacity(0.62))
                        .frame(width: 17, height: 9).accessibilityHidden(true)
                } else if band {
                    Capsule().fill(color.opacity(0.38)).frame(width: 19, height: 8).accessibilityHidden(true)
                } else {
                    Path { path in
                        path.move(to: CGPoint(x: 0, y: 4))
                        path.addLine(to: CGPoint(x: 19, y: 4))
                    }
                    .stroke(color, style: StrokeStyle(lineWidth: 2, dash: TimeSeriesFigure.seriesDash(id)))
                    .frame(width: 19, height: 8)
                    .accessibilityHidden(true)
                }
                Text(names[id]).font(.caption)
            }
        }
        if let range, ids.count > range.count {
            Text("Легенда \(range.lowerBound + 1)–\(range.upperBound) из \(ids.count)").font(.caption)
        } else if range == nil && ids.count > 16 { Text("+\(ids.count - 16)").font(.caption) }
    }
}

private struct TimeSeriesPanel: View {
    let result: TimeSeriesPlot.Result
    let facet: TimeSeriesPlot.Facet
    let indices: [Int]
    let showTime: Bool
    let brushing: GraphBrushing?
    let brushingEnabled: Bool
    var cursor: Binding<Int?>? = nil
    var highlightedRows: IndexSet = []
    @State private var localSelection: Int?
    private var selected: Int? { cursor == nil ? localSelection : cursor?.wrappedValue }

    private var length: Int { result.usesOriginalIndex ? result.rowCount : facet.rows.count }

    var body: some View {
        GeometryReader { geometry in
            Canvas { context, size in draw(context, size: size) }
                .contentShape(Rectangle())
                .gesture(SpatialTapGesture().onEnded { event in
                    let frame = plotFrame(geometry.size)
                    guard frame.width > 0, length > 0 else { return }
                    let fraction = max(0, min(1, (event.location.x - frame.minX) / frame.width))
                    let value = Int((fraction * Double(length - 1)).rounded())
                    if let cursor { cursor.wrappedValue = value } else { localSelection = value }
                })
                .allowsHitTesting(!brushingEnabled || brushing == nil)
            if brushingEnabled, let brushing {
                let frame = plotFrame(geometry.size)
                GraphBrushOverlay(frame: frame, points: { brushPoints(in: frame) }, update: brushing.update)
            }
        }
        .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 10))
        .accessibilityLabel(indices.map { result.series[$0].name }.joined(separator: ", "))
        .accessibilityValue(inspection)
    }

    private var inspection: String {
        TimeSeriesPlotView.inspection(result: result, facet: facet, indices: indices, selected: selected)
    }

    private func plotFrame(_ size: CGSize) -> CGRect {
        let options = result.options
        let axis = TimeAxisDrawing(settings: options.timeAxis, length: length)
        let horizontalLabel = options.xTitle == nil ? 0.0 : 17.0
        let reserveAxis = options.showFrame && (showTime || options.layout == .panels)
        let bottom = reserveAxis ? axis.margin + horizontalLabel : 8
        let dual = options.secondaryY != nil && options.showFrame
        let top = options.showFrame && (options.yTitle != nil || dual) ? 33.0 : 24
        let left = indices.contains { !result.usesSecondaryScale($0) && result.series[$0].kind == .dateSerial } ? 139.0 : 94
        let right: Double
        if dual {
            right = indices.contains { result.usesSecondaryScale($0) && result.series[$0].kind == .dateSerial } ? 139 : 94
        } else {
            right = 18
        }
        return CGRect(x: left, y: top, width: max(1, size.width - left - right), height: max(1, size.height - top - bottom))
    }

    private func position(_ offset: Int, _ row: Int) -> Int { result.usesOriginalIndex ? row + 1 : offset + 1 }

    private func xCoordinate(_ position: Int, in frame: CGRect) -> CGFloat {
        if length == 1 && (result.options.categoricalLinePlot == true || result.options.area != nil) { return frame.midX }
        return frame.minX + frame.width * CGFloat(position - 1) / CGFloat(max(1, length - 1))
    }

    private func brushPoints(in frame: CGRect) -> [(row: Int, position: CGPoint)] {
        let left = result.yDomain(indices: indices, facet: facet, secondary: false).map(YProjection.init)
        let right = result.yDomain(indices: indices, facet: facet, secondary: true).map(YProjection.init)
        return indices.flatMap { index -> [(Int, CGPoint)] in
            guard let scale = result.usesSecondaryScale(index) ? right : left else { return [] }
            let values = result.series[index].values
            return facet.rows.enumerated().compactMap { offset, row in
                guard row < values.count, let value = values[row].number else { return nil }
                return (row + 1, CGPoint(x: xCoordinate(position(offset, row), in: frame), y: scale.y(value, in: frame)))
            }
        }
    }

    private func draw(_ context: GraphicsContext, size: CGSize) {
        let options = result.options
        let frame = plotFrame(size)
        let left = result.yDomain(indices: indices, facet: facet, secondary: false).map(YProjection.init)
        let right = result.yDomain(indices: indices, facet: facet, secondary: true).map(YProjection.init)
        guard left != nil || right != nil else {
            context.draw(Text("В выбранных строках нет значений").foregroundStyle(.secondary),
                         at: CGPoint(x: size.width / 2, y: size.height / 2))
            return
        }
        func x(_ position: Int) -> CGFloat { xCoordinate(position, in: frame) }
        func vertical(_ coordinate: CGFloat) -> Path {
            Path { path in
                path.move(to: CGPoint(x: coordinate, y: frame.minY))
                path.addLine(to: CGPoint(x: coordinate, y: frame.maxY))
            }
        }
        func horizontal(_ coordinate: CGFloat) -> Path {
            Path { path in
                path.move(to: CGPoint(x: frame.minX, y: coordinate))
                path.addLine(to: CGPoint(x: frame.maxX, y: coordinate))
            }
        }
        if let ids = result.groupIDs, indices.count > 1 {
            var begin = 0
            for index in 1...facet.rows.count {
                let last = facet.rows[index - 1]
                let group = ids[last]
                guard index == facet.rows.count || ids[facet.rows[index]] != group
                        || (options.preserveGaps && facet.rows[index] != last + 1) else { continue }
                let first = facet.rows[begin]
                let left = x(position(begin, first))
                let right = x(position(index - 1, last))
                let spacing = frame.width / CGFloat(max(1, length - 1))
                let lo = max(frame.minX, left - spacing / 2)
                let hi = min(frame.maxX, right + spacing / 2)
                let band = CGRect(x: lo, y: frame.minY, width: max(1, hi - lo), height: frame.height)
                context.fill(Path(band), with: .color(TimeSeriesFigure.color(group).opacity(0.09)))
                begin = index
            }
        }
        if options.showFrame {
            let secondaryIndices = indices.filter(result.usesSecondaryScale)
            let primaryIndices = indices.filter { !result.usesSecondaryScale($0) }
            func axisLabels(_ projection: YProjection?, columns: [Int], secondary: Bool) {
                guard let projection else { return }
                let dates = columns.compactMap { index in
                    let series = result.series[index]
                    return series.kind == .dateSerial ? series : nil
                }
                let formatter = dates.count == columns.count ? dates.first : nil
                let color = secondary ? (columns.first.map(TimeSeriesFigure.color) ?? .secondary) : .secondary
                for value in projection.ticks {
                    let coordinate = projection.y(value, in: frame)
                    if options.yGrid, !secondary || left == nil {
                        context.stroke(horizontal(coordinate), with: .color(.secondary.opacity(0.23)))
                    }
                    let text = formatter?.displayText(for: .number(value))
                        ?? value.formatted(.number.grouping(.never).precision(.significantDigits(1...5)))
                    context.draw(Text(text).font(.caption2).foregroundStyle(color),
                                 at: CGPoint(x: secondary ? frame.maxX + 7 : frame.minX - 7, y: coordinate),
                                 anchor: secondary ? .leading : .trailing)
                }
            }
            axisLabels(left, columns: primaryIndices, secondary: false)
            axisLabels(right, columns: secondaryIndices, secondary: true)
            if options.xGrid {
                let ticks = min(9, length)
                for tick in 0..<ticks {
                    let at = 1 + tick * (length - 1) / max(1, ticks - 1)
                    context.stroke(vertical(x(at)), with: .color(.secondary.opacity(0.18)))
                }
            }
            if showTime {
                let axis = TimeAxisDrawing(settings: options.timeAxis, length: length,
                                          sourcePeriod: { result.usesOriginalIndex ? $0 : facet.rows[$0 - 1] + 1 })
                axis.draw(context, frame: frame, availableWidth: size.width, x: x)
                if let label = options.xTitle {
                    context.draw(Text(label).font(.caption).foregroundStyle(.secondary),
                                 at: CGPoint(x: frame.midX, y: size.height - 10))
                }
            }
            let primaryTitle = options.yTitle ?? (options.secondaryY == nil ? nil : primaryIndices.first.map { result.series[$0].name })
            if let primaryTitle {
                context.draw(Text(primaryTitle).font(.caption).foregroundStyle(.secondary),
                             at: CGPoint(x: frame.minX, y: frame.minY - 13), anchor: .leading)
            }
            if let secondary = options.secondaryY, let right {
                let first = secondaryIndices.first
                let title = secondary.title ?? first.map { result.series[$0].name } ?? ""
                let rightColor = first.map(TimeSeriesFigure.color) ?? .secondary
                context.draw(Text(title).font(.caption).foregroundStyle(rightColor),
                             at: CGPoint(x: frame.maxX, y: frame.minY - 13), anchor: .trailing)
                for value in secondary.references {
                    context.stroke(horizontal(right.y(value, in: frame)), with: .color(rightColor.opacity(0.62)),
                                   style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
                }
            }
            let dash = StrokeStyle(lineWidth: 1, dash: [5, 3])
            if let left {
                for value in options.yReferences where left.domain.contains(value) {
                    context.stroke(horizontal(left.y(value, in: frame)), with: .color(.orange), style: dash)
                }
            }
            let first = Double(options.timeAxis.start)
            let step = Double(options.timeAxis.increment)
            for value in options.xReferences {
                let fraction = (value - first) / step / Double(max(1, length - 1))
                if (0...1).contains(fraction) {
                    context.stroke(vertical(frame.minX + frame.width * fraction), with: .color(.orange), style: dash)
                }
            }
        }

        if let area = options.area, let left {
            drawAreaStack(area, context: context, frame: frame, yScale: left, x: x)
        }
        let groupedRows = Dictionary(grouping: facet.rows.enumerated()) { result.groupIDs?[$0.element] ?? 0 }
        let visibleGroups = groupedRows.keys.sorted()
        let selectedRows = brushing?.rows ?? highlightedRows
        var highlights = Path()
        for index in indices where options.area == nil {
            guard let yScale = result.usesSecondaryScale(index) ? right : left else { continue }
            let data = result.series[index].values
            let color = TimeSeriesFigure.color(index)
            let hasSmoothers = !(result.smoothers?.isEmpty ?? true)
            if options.connect || options.symbols || options.project {
                for group in visibleGroups {
                    let coloredByGroup = result.groupIDs != nil && indices.count == 1
                    let color = coloredByGroup ? TimeSeriesFigure.color(group) : color
                    let dash = TimeSeriesFigure.seriesDash(coloredByGroup ? group : index)
                    var line = Path(), dots = Path(), projections = Path()
                    var priorRow: Int?
                    var onePoint: CGPoint?
                    func finishIsolatedPoint() {
                        if options.connect, !options.symbols, options.categoricalLinePlot != true, let onePoint {
                            dots.addEllipse(in: CGRect(x: onePoint.x - 2, y: onePoint.y - 2, width: 4, height: 4))
                        }
                    }
                    for (offset, row) in groupedRows[group, default: []] {
                        guard row < data.count, let value = data[row].number else {
                            finishIsolatedPoint()
                            priorRow = nil
                            onePoint = nil
                            continue
                        }
                        let point = CGPoint(x: x(position(offset, row)), y: yScale.y(value, in: frame))
                        let connected = priorRow.map { !options.preserveGaps || row == $0 + 1 } ?? false
                        if connected { line.addLine(to: point) }
                        else {
                            finishIsolatedPoint()
                            line.move(to: point)
                        }
                        onePoint = connected ? nil : point
                        priorRow = row
                        if options.symbols || brushingEnabled {
                            dots.addEllipse(in: CGRect(x: point.x - 2.4, y: point.y - 2.4, width: 4.8, height: 4.8))
                        }
                        if selectedRows.contains(row + 1) {
                            highlights.addEllipse(in: CGRect(x: point.x - 5, y: point.y - 5, width: 10, height: 10))
                        }
                        if options.project {
                            projections.move(to: CGPoint(x: point.x, y: frame.maxY))
                            projections.addLine(to: point)
                        }
                    }
                    finishIsolatedPoint()
                    if options.project { context.stroke(projections, with: .color(color.opacity(0.48))) }
                    if options.connect {
                        context.stroke(line, with: .color(color.opacity(hasSmoothers ? 0.42 : 1)),
                                       style: StrokeStyle(lineWidth: 1.6, dash: dash))
                    }
                    context.fill(dots, with: .color(color.opacity(hasSmoothers ? 0.6 : 1)))
                }
            }
            for (layer, smoother) in (result.smoothers ?? []).enumerated() {
                var fitted = Path(), isolated = Path()
                var previous: Int?
                var single: CGPoint?
                func finishSingle() {
                    if let single { isolated.addEllipse(in: CGRect(x: single.x - 2, y: single.y - 2, width: 4, height: 4)) }
                }
                for (offset, row) in facet.rows.enumerated() {
                    guard let estimate = smoother.values[index][row] else {
                        finishSingle()
                        previous = nil
                        single = nil
                        continue
                    }
                    let point = CGPoint(x: x(position(offset, row)), y: yScale.y(estimate, in: frame))
                    if let previous, smoother.groupIDs?[previous] == smoother.groupIDs?[row],
                       !options.preserveGaps || row == previous + 1 {
                        fitted.addLine(to: point)
                        single = nil
                    } else {
                        finishSingle()
                        fitted.move(to: point)
                        single = point
                    }
                    previous = row
                }
                finishSingle()
                context.stroke(fitted, with: .color(color), style: StrokeStyle(lineWidth: 2.4, dash: TimeSeriesFigure.smootherDash(layer)))
                context.fill(isolated, with: .color(color))
            }
        }
        context.stroke(highlights, with: .color(.orange), lineWidth: 2)
        if let selected {
            let location = x(selected + 1)
            context.stroke(vertical(location), with: .color(.secondary.opacity(0.85)), lineWidth: 1)
            let caption = inspection.count > 92 ? String(inspection.prefix(91)) + "…" : inspection
            context.draw(Text(caption).font(.caption2).foregroundStyle(.primary),
                         at: CGPoint(x: frame.midX, y: 10))
        }
    }

    private func drawAreaStack(_ area: TimeSeriesPlot.AreaOptions, context: GraphicsContext, frame: CGRect,
                               yScale: YProjection, x: (Int) -> CGFloat) {
        let rows = facet.rows.map { (row: $0, bands: result.areaBands(at: $0)) }
        var plot = context
        plot.clip(to: Path(frame))
        for index in indices.reversed() {
            let tint = TimeSeriesFigure.areaColor(index, options: area)
            let edge = area.edgeColors.indices.contains(index) ? GraphSessionColor.color(area.edgeColors[index]) ?? tint : tint
            let width = area.edgeWidths.indices.contains(index) ? area.edgeWidths[index] : 1.1
            var upper: [CGPoint] = [], lower: [CGPoint] = []
            var previous: Int?
            func finishBand() {
                guard let start = upper.first, let end = lower.first else { return }
                if upper.count == 1 {
                    let point = CGRect(x: start.x - 1.5, y: min(start.y, end.y), width: 3, height: max(1, abs(start.y - end.y)))
                    plot.fill(Path(point), with: .color(tint.opacity(0.62)))
                } else {
                    var line = Path()
                    line.addLines(upper)
                    var fill = line
                    for point in lower.reversed() { fill.addLine(to: point) }
                    fill.closeSubpath()
                    plot.fill(fill, with: .color(tint.opacity(0.62)), style: FillStyle(eoFill: true))
                    plot.stroke(line, with: .color(edge), lineWidth: width)
                }
                upper.removeAll(keepingCapacity: true)
                lower.removeAll(keepingCapacity: true)
            }
            for (offset, sample) in rows.enumerated() {
                if let previous, result.options.preserveGaps, sample.row != previous + 1 { finishBand() }
                previous = sample.row
                guard let band = sample.bands[index] else { finishBand(); continue }
                let horizontal = x(result.usesOriginalIndex ? sample.row + 1 : offset + 1)
                upper.append(CGPoint(x: horizontal, y: yScale.y(band.total, in: frame)))
                lower.append(CGPoint(x: horizontal, y: yScale.y(band.base, in: frame)))
            }
            finishBand()
        }
    }
}

private struct YProjection {
    let domain: ClosedRange<Double>
    private let scale: Double
    private let bottom: Double
    private let top: Double

    init(_ domain: ClosedRange<Double>) {
        self.domain = domain
        scale = max(abs(domain.lowerBound), abs(domain.upperBound), Double.leastNormalMagnitude)
        bottom = domain.lowerBound / scale
        top = domain.upperBound / scale
    }

    var ticks: [Double] {
        if bottom == top { return [domain.lowerBound] }
        var values = [domain.lowerBound]
        let step = (top - bottom) / 4
        for position in 1...3 { values.append((bottom + step * Double(position)) * scale) }
        values.append(domain.upperBound)
        return values
    }

    func y(_ value: Double, in frame: CGRect) -> CGFloat {
        guard top > bottom else { return frame.midY }
        return frame.maxY - frame.height * (value / scale - bottom) / (top - bottom)
    }
}

private extension Array where Element == Int {
    func binaryContains(_ target: Int) -> Bool {
        var lower = 0, upper = count
        while lower < upper {
            let middle = lower + (upper - lower) / 2
            if self[middle] == target { return true }
            if self[middle] < target { lower = middle + 1 }
            else { upper = middle }
        }
        return false
    }
}
