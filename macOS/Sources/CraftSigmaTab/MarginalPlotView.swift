import Charts
import SigmaCore
import SwiftUI

struct MarginalPlotView: View {
    let plot: MarginalPlot
    let accent: Color
    var bubbles: BubblePlot? = nil
    var brushing: GraphBrushing? = nil
    @State private var brushingEnabled = false

    private var sourceRows: [Int]? { bubbles?.points.map(\.row) ?? plot.observationRows }

    private var top: Margin { Margin(axis: plot.x, style: plot.style, horizontal: true, accent: accent) }
    private var right: Margin { Margin(axis: plot.y, style: plot.style, horizontal: false, accent: accent) }
    private static let ticks = [0.0, 0.25, 0.5, 0.75, 1.0]
    private static let minorTicks = [0.125, 0.375, 0.625, 0.875]

    var body: some View {
        let top = top, right = right
        VStack(alignment: .leading, spacing: 6) {
            if let subtitle = bubbles?.subtitle { Text(subtitle).font(.subheadline) }
            if let bubbles { Text("Размер · \(bubbles.sizeLabel)").font(.caption).foregroundStyle(.secondary) }
            if let brushing, let sourceRows, plot.showsSymbols || bubbles != nil {
                GraphBrushControls(brushing: brushing, sourceRows: IndexSet(sourceRows), active: $brushingEnabled)
            }
            Chart {
                grid
                if top.visible { top }
                if right.visible { right }
                RuleMark(xStart: .value("Начало", 0), xEnd: .value("Конец", 1), y: .value("Y", 1))
                    .foregroundStyle(.secondary.opacity(0.3))
                RuleMark(x: .value("X", 1), yStart: .value("Начало", 0), yEnd: .value("Конец", 1))
                    .foregroundStyle(.secondary.opacity(0.3))
            }
            .chartXScale(domain: 0...(right.visible ? Margin.end : 1))
            .chartYScale(domain: 0...(top.visible ? Margin.end : 1))
            .chartXAxis {
                AxisMarks(values: Self.ticks) { value in
                    AxisTick()
                    if let t = value.as(Double.self) {
                        AxisValueLabel(anchor: t == 0 ? .topLeading : t == 1 ? .topTrailing : .top) {
                            Text(label(plot.x, position: t, scale: bubbles?.x))
                        }
                    }
                }
            }
            .chartYAxis {
                AxisMarks(position: .leading, values: Self.ticks) { value in
                    AxisTick()
                    AxisValueLabel {
                        if let t = value.as(Double.self) { Text(label(plot.y, position: t, scale: bubbles?.y)) }
                    }
                }
            }
            .chartXAxisLabel(plot.x.name, alignment: .center)
            .chartYAxisLabel(plot.y.name, position: .leading, alignment: .center)
            .chartOverlay { proxy in
                GeometryReader { geometry in
                    if let anchor = proxy.plotFrame,
                       let left = proxy.position(forX: 0.0), let right = proxy.position(forX: 1.0),
                       let top = proxy.position(forY: 1.0), let bottom = proxy.position(forY: 0.0) {
                        let frame = geometry[anchor]
                        let chart = CGRect(x: frame.minX + left, y: frame.minY + top,
                                           width: right - left, height: bottom - top)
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
            if !plot.groupLabels.isEmpty, bubbles?.showsLegend != false {
                HStack(alignment: .top, spacing: 10) {
                    if let title = plot.groupTitle { Text(title).foregroundStyle(.secondary) }
                    ViewThatFits(in: .horizontal) {
                        groupLegend.fixedSize(horizontal: true, vertical: false)
                        ScrollView(.horizontal) { groupLegend }
                    }
                }.font(.caption)
            }
            Text("\(plot.points.reduce(0) { $0 + $1.count }) наблюдений")
                .font(.caption)
                .foregroundStyle(.secondary)
            if let footnote = bubbles?.footnote { Text(footnote).font(.caption).foregroundStyle(.secondary) }
            if top.dotsPerMarker > 1 || right.dotsPerMarker > 1 {
                Text("Наблюдений на точку").font(.caption).foregroundStyle(.secondary)
                if top.dotsPerMarker > 1 { Text("По оси X до \(top.dotsPerMarker)").font(.caption) }
                if right.dotsPerMarker > 1 { Text("По оси Y до \(right.dotsPerMarker)").font(.caption) }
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
        if plot.x.grid {
            ForEach(Self.ticks, id: \.self) { value in vertical(value).foregroundStyle(.secondary.opacity(0.17)) }
        }
        if plot.y.grid {
            ForEach(Self.ticks, id: \.self) { value in horizontal(value).foregroundStyle(.secondary.opacity(0.17)) }
        }
        if plot.x.minorGrid {
            ForEach(Self.minorTicks, id: \.self) { value in vertical(value).foregroundStyle(.secondary.opacity(0.1)) }
        }
        if plot.y.minorGrid {
            ForEach(Self.minorTicks, id: \.self) { value in horizontal(value).foregroundStyle(.secondary.opacity(0.1)) }
        }
        ForEach(plot.x.references.indices, id: \.self) { index in
            vertical(bubbles?.x.position(plot.x.references[index]) ?? marginalCoordinate(plot.x.references[index], in: plot.x.domain))
                .foregroundStyle(.secondary).lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 3]))
        }
        ForEach(plot.y.references.indices, id: \.self) { index in
            horizontal(bubbles?.y.position(plot.y.references[index]) ?? marginalCoordinate(plot.y.references[index], in: plot.y.domain))
                .foregroundStyle(.secondary).lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 3]))
        }
    }

    private func vertical(_ t: Double) -> RuleMark {
        RuleMark(x: .value("X", t), yStart: .value("Начало", 0), yEnd: .value("Конец", 1))
    }

    private func horizontal(_ t: Double) -> RuleMark {
        RuleMark(xStart: .value("Начало", 0), xEnd: .value("Конец", 1), y: .value("Y", t))
    }

    private var groupLegend: some View {
        HStack(spacing: 12) {
            ForEach(plot.groupLabels.indices, id: \.self) { index in
                Label(plot.groupLabels[index], systemImage: "circle.fill")
                    .foregroundStyle(seriesColor(index))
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
                for index in plot.points.indices {
                    let point = plot.points[index]
                    let center = position(point.x, point.y)
                    let diameter = bubbles.diameterFraction(bubbles.points[index]) * frame.width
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
                    context.draw(Text(label).font(.caption2), at: center)
                }
                drawBrush(context)
                return
            }
            for line in plot.regressionLines {
                var path = Path()
                path.move(to: position(line.xStart, line.yStart))
                path.addLine(to: position(line.xEnd, line.yEnd))
                context.stroke(path, with: .color(line.group.map(seriesColor) ?? (plot.groupLabels.isEmpty ? accent : .primary)), lineWidth: 1.5)
            }
            guard plot.showsSymbols else { return }
            var marks = Array(repeating: Path(), count: max(1, plot.groupLabels.count))
            for point in plot.points {
                let p = position(point.x, point.y)
                marks[point.group].addEllipse(in: CGRect(x: p.x - 2.6, y: p.y - 2.6, width: 5.2, height: 5.2))
            }
            for (group, path) in marks.enumerated() {
                context.fill(path, with: .color(seriesColor(group).opacity(0.88)))
            }
            drawBrush(context)
        }
        .accessibilityHidden(true)
    }

    private func label(_ axis: MarginalPlot.Axis, position: Double, scale: BubblePlot.Axis?) -> String {
        let value = scale?.value(at: position) ?? (axis.domain.lowerBound * (1 - position) + axis.domain.upperBound * position)
        if let display = axis.dateDisplay {
            let date = Column(id: "", name: "", kind: .dateSerial, values: [], dateDisplay: display)
            return date.displayText(for: .number(value))
        }
        return value.formatted(.number.precision(.significantDigits(1...6)))
    }
}

private struct Margin: ChartContent {
    let axis: MarginalPlot.Axis
    let style: MarginalPlot.Style
    let horizontal: Bool
    let accent: Color
    static let start = 1.06
    static let end = 1.30

    var visible: Bool { axis.box != nil || !axis.bins.isEmpty }
    private var largest: Int { axis.bins.map(\.count).max() ?? 0 }
    var dotsPerMarker: Int { max(1, (largest + 11) / 12) }
    private var maxDots: Int { (largest + dotsPerMarker - 1) / dotsPerMarker }

    var body: some ChartContent {
        if let box = axis.box {
            let low = marginalCoordinate(box.low, in: axis.domain), high = marginalCoordinate(box.high, in: axis.domain)
            let q1 = marginalCoordinate(box.lowerQuartile, in: axis.domain), q3 = marginalCoordinate(box.upperQuartile, in: axis.domain)
            let median = marginalCoordinate(box.median, in: axis.domain), center = (Self.start + Self.end) / 2
            segment(low, q1, center).foregroundStyle(accent)
            segment(q3, high, center).foregroundStyle(accent)
            band(q1, q3, center - 0.045, center + 0.045).foregroundStyle(accent.opacity(0.35))
            tick(low, center - 0.025, center + 0.025).foregroundStyle(accent)
            tick(high, center - 0.025, center + 0.025).foregroundStyle(accent)
            tick(median, center - 0.045, center + 0.045).foregroundStyle(accent)
            ForEach(box.outliers.indices, id: \.self) { index in
                point(marginalCoordinate(box.outliers[index], in: axis.domain), center)
                    .foregroundStyle(accent).symbolSize(17)
            }
        } else if style == .histogram, largest > 0 {
            ForEach(axis.bins.indices, id: \.self) { index in
                let bin = axis.bins[index]
                band(marginalCoordinate(bin.lower, in: axis.domain), marginalCoordinate(bin.upper, in: axis.domain),
                     Self.start, elevation(Double(bin.count) / Double(largest)))
                    .foregroundStyle(accent.opacity(0.5))
                    .accessibilityLabel("Частота \(bin.count)")
            }
        } else if maxDots > 0 {
            ForEach(axis.bins.indices, id: \.self) { index in
                let bin = axis.bins[index]
                let center = marginalCoordinate(bin.lower + (bin.upper - bin.lower) / 2, in: axis.domain)
                let count = (bin.count + dotsPerMarker - 1) / dotsPerMarker
                ForEach(0..<count, id: \.self) { level in
                    point(center, elevation((Double(level) + 0.5) / Double(maxDots)))
                        .foregroundStyle(accent).symbolSize(12)
                }
            }
        }
    }

    private func elevation(_ fraction: Double) -> Double { Self.start + (Self.end - Self.start - 0.012) * fraction }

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
