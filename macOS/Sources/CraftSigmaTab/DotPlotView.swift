import Charts
import SigmaCore
import SwiftUI

struct DotPlotView: View {
    let plot: DotPlot
    let accent: Color
    var opaqueLines = false
    var brushing: GraphBrushing? = nil
    var groupRange: Range<Int>? = nil
    var legendRange: Range<Int>? = nil
    @Environment(\.workspacePrintLayout) private var printLayout
    @State private var brushingEnabled = false

    private var visibleGroups: [DotPlot.Group] { Array(plot.groups[groupRange ?? plot.groups.indices]) }
    private var colors: [Color] { [accent, .orange, .indigo, .green, .pink, .blue] }
    private let axisHeight: CGFloat = 38

    var body: some View {
        let lanes = plot.stacked ? 1 : visibleGroups.count
        let laneHeight: CGFloat = plot.stacked ? 134 : 57
        let weight = plot.observationsPerDot
        let activeBrush = plot.brushable ? brushing : nil
        VStack(alignment: .leading, spacing: 9) {
            if plot.showsTitle { Text(plot.title).font(.headline) }
            ForEach(Array(plot.subtitles.enumerated()), id: \.offset) { _, subtitle in
                Text(subtitle).font(.subheadline).fixedSize(horizontal: false, vertical: true)
            }
            if plot.groups.count > 1, !plot.category.isEmpty { Text(plot.category).font(.caption).foregroundStyle(.secondary) }
            if let activeBrush {
                let sourceRows = IndexSet(plot.groups.flatMap(\.bins).flatMap { $0.observationRows ?? [] })
                GraphBrushControls(brushing: activeBrush, sourceRows: sourceRows, active: $brushingEnabled)
            }
            HStack(alignment: .top, spacing: 10) {
                if !plot.stacked, plot.groups.count > 1 {
                    VStack(alignment: .trailing, spacing: 0) {
                        ForEach(visibleGroups.indices, id: \.self) { index in
                            Text(visibleGroups[index].label).font(.caption)
                                .lineLimit(1).help(visibleGroups[index].label)
                                .frame(width: 96, height: laneHeight, alignment: .trailing)
                        }
                    }
                }
                Chart {
                    RuleMark(x: .value("Ось X", plot.displayedDomain.lowerBound)).foregroundStyle(opaqueLines ? Color.white : .clear)
                }
                .chartXScale(domain: plot.displayedDomain)
                .chartYScale(domain: 0...1)
                .chartYAxis(.hidden)
                .chartXAxis {
                    if let ticks = plot.axisTicks {
                        AxisMarks(values: ticks) { value in axisMark(value) }
                    } else {
                        AxisMarks(values: .automatic(desiredCount: 6)) { value in axisMark(value) }
                    }
                }
                .chartXAxisLabel(plot.axis, alignment: .center)
                .chartOverlay { proxy in
                    GeometryReader { geometry in
                        if let anchor = proxy.plotFrame {
                            let frame = geometry[anchor]
                            let marks = markerLayout(frame: frame, lanes: lanes, weight: weight, brushing: activeBrush)
                            Canvas { context, _ in
                                context.stroke(marks.separators, with: .color(opaqueLines ? Color(white: 0.90) : .secondary.opacity(0.22)), lineWidth: 1)
                                for (index, path) in marks.groups.enumerated() {
                                    context.fill(path, with: .color(plot.stacked ? colors[index % colors.count] : accent))
                                }
                                context.stroke(marks.highlight, with: .color(.orange), lineWidth: 2)
                            }
                            .accessibilityHidden(true)
                            .allowsHitTesting(false)
                            if brushingEnabled, let activeBrush {
                                GraphBrushOverlay(frame: frame, points: { marks.points }, update: activeBrush.update)
                            }
                        }
                    }
                    .allowsHitTesting(brushingEnabled && activeBrush != nil)
                }
                .frame(height: laneHeight * CGFloat(lanes) + axisHeight)
                .accessibilityLabel("Точечная диаграмма · " + plot.axis)
                .accessibilityValue(visibleGroups.map { group in
                    "\(group.label) · \(group.bins.map(\.count).reduce(0, +))"
                }.joined(separator: ", "))
            }
            if plot.stacked {
                if let legendRange, legendRange.count < plot.groups.count {
                    Text("Легенда: \(legendRange.lowerBound + 1)–\(legendRange.upperBound) из \(plot.groups.count)")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Group {
                    if printLayout { VStack(alignment: .leading) { legend } }
                    else {
                        ViewThatFits(in: .horizontal) {
                            HStack { legend }
                            VStack(alignment: .leading) { legend }
                        }
                    }
                }.font(.caption)
            }
            if weight > 1, !plot.hidesFootnote {
                Text("До \(weight) наблюдений на точку").font(.caption).foregroundStyle(.secondary)
            }
            ForEach(Array(plot.footnotes.enumerated()), id: \.offset) { _, footnote in
                Text(footnote).font(.caption).fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.vertical, 4)
    }

    @ViewBuilder private var legend: some View {
        ForEach(legendRange ?? plot.groups.indices, id: \.self) { index in
            HStack(spacing: 4) {
                Circle().fill(colors[index % colors.count]).frame(width: 7, height: 7).accessibilityHidden(true)
                Text(plot.groups[index].label)
            }
        }
    }

    private func markerLayout(frame: CGRect, lanes: Int, weight: Int, brushing: GraphBrushing?)
        -> (separators: Path, groups: [Path], highlight: Path, points: [(row: Int, position: CGPoint)]) {
        let laneHeight = frame.height / CGFloat(lanes)
        var stackHeights: [Double: Int] = [:]
        var maximum = 1
        if plot.stacked {
            for bin in plot.groups.flatMap(\.bins) { stackHeights[bin.center, default: 0] += markerCount(bin, weight) }
            maximum = stackHeights.values.max() ?? 1
            stackHeights.removeAll(keepingCapacity: true)
        }
        let spacing = min(7, (laneHeight - 2) / CGFloat(max(plot.stacked ? 1 : 8, maximum) + 1))
        let radius = min(2.8, spacing * 0.43)
        var separators = Path()
        for index in 1...lanes {
            let y = frame.minY + CGFloat(index) * laneHeight
            separators.move(to: CGPoint(x: frame.minX, y: y))
            separators.addLine(to: CGPoint(x: frame.maxX, y: y))
        }
        var groups: [Path] = [], points: [(row: Int, position: CGPoint)] = []
        var highlight = Path()
        for (index, group) in visibleGroups.enumerated() {
            let baseline = frame.minY + CGFloat(plot.stacked ? 1 : index + 1) * laneHeight
            var path = Path()
            for bin in group.bins {
                let location = (bin.center - plot.displayedDomain.lowerBound) / (plot.displayedDomain.upperBound - plot.displayedDomain.lowerBound)
                let x = frame.minX + frame.width * CGFloat(location)
                let start = plot.stacked ? stackHeights[bin.center, default: 0] : 0
                let end = start + markerCount(bin, weight)
                if plot.stacked { stackHeights[bin.center] = end }
                for level in start..<end {
                    let y = baseline - CGFloat(level + 1) * spacing
                    let dot = CGRect(x: x - radius, y: y - radius, width: 2 * radius, height: 2 * radius)
                    path.addEllipse(in: dot)
                    if let brushing, let rows = bin.observationRows {
                        let row = rows[level - start]
                        points.append((row, CGPoint(x: x, y: y)))
                        if brushing.rows.contains(row) { highlight.addEllipse(in: dot.insetBy(dx: -1, dy: -1)) }
                    }
                }
            }
            groups.append(path)
        }
        return (separators, groups, highlight, points)
    }

    private func markerCount(_ bin: DotPlot.Bin, _ weight: Int) -> Int {
        (bin.count + weight - 1) / weight
    }

    @AxisMarkBuilder private func axisMark(_ value: AxisValue) -> some AxisMark {
        AxisGridLine().foregroundStyle(opaqueLines ? Color(white: 0.94) : .secondary.opacity(0.17))
        if opaqueLines { AxisTick().foregroundStyle(Color(white: 0.78)) } else { AxisTick() }
        if let tick = value.as(Double.self) {
            let relative = (tick - plot.displayedDomain.lowerBound) / (plot.displayedDomain.upperBound - plot.displayedDomain.lowerBound)
            AxisValueLabel(centered: false, anchor: relative < 0.03 ? .topLeading : relative > 0.97 ? .topTrailing : .top) {
                let label = axisLabel(tick)
                Text(label).font(plot.dateDisplay == nil && label.count >= 9 ? .caption2 : nil).fixedSize()
            }
        }
    }

    private func axisLabel(_ value: Double) -> String {
        if let display = plot.dateDisplay {
            let column = Column(id: "", name: "", kind: .dateSerial, values: [], dateDisplay: display)
            // A one-millisecond bin is centred halfway between two worksheet timestamps.
            if display == .time || display == .dateTime,
               let ticks = Int(exactly: ((value - floor(value)) * 864_000_000).rounded()),
               !ticks.isMultiple(of: 10) {
                let whole = floor(value) + Double(ticks / 10_000) / 86_400
                let clock = column.displayText(for: .number(whole))
                if clock.contains(":") {
                    return clock.replacingOccurrences(of: " ", with: "\n") + String(format: ".%04d", ticks % 10_000)
                }
            }
            return column.displayText(for: .number(value))
        }
        if let ticks = plot.axisTicks, let index = ticks.firstIndex(of: value) {
            return plotScaleLabels(ticks)[index]
        }
        // Older projects leave the tick positions to Charts.
        let format = FloatingPointFormatStyle<Double>.number.grouping(.never).precision(.significantDigits(1...15))
        let label = value.formatted(format)
        return label.count > 20 ? value.formatted(format.notation(.scientific)) : label
    }
}

extension DotPlotView {
    @MainActor static func save(_ export: SessionCommands.GraphExport, beside project: URL?) throws -> Int {
        guard case .dotPlot(let report, let format, let dpi) = export.plot else {
            throw SigmaError.invalid("GSAVE не получил точечную диаграмму.")
        }
        let plots = (report.minitabTables ?? []).compactMap(DotPlot.init(table:))
        var figures: [[DotPlot]] = []
        for plot in plots {
            if plot.panelIndex == 0 { figures.append([]) }
            guard let last = figures.indices.last, figures[last].count == plot.panelIndex else {
                throw SigmaError.invalid("Нарушен порядок панелей точечной диаграммы.")
            }
            figures[last].append(plot)
        }
        guard (1...300).contains(figures.count) else {
            throw SigmaError.invalid("GSAVE сохраняет от 1 до 300 графиков.")
        }
        let path = SessionGraphFile.url(for: export.path, beside: project, fileExtension: format.fileExtension)
        let base = path.deletingPathExtension().lastPathComponent.prefix(5)
        let paths = figures.count == 1 ? [path] : figures.indices.map {
            path.deletingLastPathComponent()
                .appendingPathComponent(base + String(format: "%03d", $0 + 1)).appendingPathExtension(format.fileExtension)
        }
        try SessionGraphFile.write(to: paths) { index in
            let panels = figures[index]
            let layout = panels.first?.panelLayout
            let columns = layout?.columns ?? 1
            let spacing = layout?.margin.map { $0 * 480 } ?? 14
            let width = max(820, 240 * Double(columns) + spacing * Double(columns - 1) + 32)
            let view = panelGrid(count: panels.count, layout: layout) { i in
                Self(plot: panels[i], accent: .workspaceAccent, opaqueLines: format == .emf)
            }
            .padding(16).frame(width: width).fixedSize(horizontal: false, vertical: true)
            .background(.white).environment(\.colorScheme, .light)
            switch format {
            case .raster(let raster): return SessionGraphFile.raster(view, format: raster, dpi: dpi)
            case .emf: return try SessionGraphFile.emf(view, dpi: dpi)
            }
        }
        return figures.count
    }
}
