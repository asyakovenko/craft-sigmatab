import SwiftUI
import SigmaCore

struct VariabilityChartView: View {
    let plot: VariabilityChart
    let accent: Color
    let brushing: GraphBrushing?
    var groupRange: Range<Int>? = nil
    var highlightedRows: IndexSet = []
    @State private var brushingEnabled = false

    private struct Layout {
        let domain: ClosedRange<Double>
        let logarithmic: Bool
        let low: Double
        let high: Double
        let unit: Double
        let span: Double
        let padding: Double
        let left: CGFloat = 94
        let top: CGFloat = 9
        let bottom: CGFloat
        let step: CGFloat
        let groupCount: Int
        let firstGroup: Int

        init(plot: VariabilityChart, size: CGSize, deviations: Bool, groupRange: Range<Int>?) {
            domain = deviations ? (plot.deviationBounds ?? 0...1) : plot.bounds
            logarithmic = plot.settings.logarithmic && !deviations
            low = logarithmic ? log10(domain.lowerBound) : domain.lowerBound
            high = logarithmic ? log10(domain.upperBound) : domain.upperBound
            unit = max(1, abs(low), abs(high))
            span = high / unit - low / unit
            padding = span > 0 ? span * 0.06 : 0.05
            bottom = size.height - CGFloat(plot.factors.count) * 22 - 4
            groupCount = groupRange?.count ?? plot.groups.count
            firstGroup = groupRange?.lowerBound ?? 0
            step = (size.width - left - 12) / CGFloat(groupCount)
        }

        var frame: CGRect { CGRect(x: left, y: top, width: CGFloat(groupCount) * step, height: bottom - top) }

        func x(_ boundary: Int) -> CGFloat { left + CGFloat(boundary - firstGroup) * step }

        func y(_ value: Double) -> CGFloat {
            let transformed = logarithmic ? log10(value) : value
            let fraction = (transformed / unit - low / unit + padding) / (span + 2 * padding)
            return bottom - CGFloat(fraction) * (bottom - top)
        }
    }

    var body: some View {
        let sourceRows = plot.brushableRows
        let activeBrush = sourceRows.isEmpty ? nil : brushing
        VStack(alignment: .leading, spacing: 12) {
            if let activeBrush {
                GraphBrushControls(brushing: activeBrush, sourceRows: sourceRows, active: $brushingEnabled)
            }
            chart(deviations: false, brushing: activeBrush, selected: activeBrush?.rows ?? highlightedRows)
            if plot.settings.deviations {
                if plot.deviationBounds == nil {
                    Text("Для стандартного отклонения нужны повторные наблюдения.").foregroundStyle(.secondary)
                } else {
                    chart(deviations: true, brushing: nil, selected: [])
                }
            }
        }
    }

    private func chart(deviations: Bool, brushing: GraphBrushing?, selected: IndexSet) -> some View {
        let heading = plot.settings.multiVari ? "Средние по уровням факторов · " + plot.response : deviations ? "Стандартное отклонение · \(plot.response)" : "Средние и разброс · \(plot.response)"
        return VStack(alignment: .leading, spacing: 6) {
            Text(heading).font(.subheadline.weight(.medium)).accessibilityAddTraits(.isHeader)
            GeometryReader { geometry in
                let width = groupRange == nil ? max(geometry.size.width, CGFloat(plot.groups.count) * 26 + 100) : geometry.size.width
                let layout = Layout(plot: plot, size: CGSize(width: width, height: geometry.size.height), deviations: deviations, groupRange: groupRange)
                let canvas = Canvas { context, _ in
                    draw(context, layout: layout, deviations: deviations, selected: selected)
                }
                .frame(width: width)
                .overlay {
                    if brushingEnabled, let brushing {
                        GraphBrushOverlay(frame: layout.frame, points: {
                            plot.groups.enumerated().flatMap { index, group in
                                group.observations.map { ($0.row, position(of: $0, group: index, layout: layout)) }
                            }
                        }, update: brushing.update)
                    }
                }
                .accessibilityLabel(heading)
                if groupRange == nil { ScrollView(.horizontal) { canvas } } else { canvas }
            }
            .frame(height: 215 + CGFloat(plot.factors.count) * 22)
            if !deviations && (plot.settings.multiVari || !plot.settings.factorMeans.isEmpty) {
                HStack(spacing: 10) {
                    ForEach(plot.settings.multiVari ? Array(plot.factors.indices) : plot.settings.factorMeans.sorted(), id: \.self) { index in
                        if plot.factors.indices.contains(index) {
                            Label(plot.factors[index], systemImage: plot.settings.multiVari ? ["circle.fill","square.fill","diamond.fill","triangle.fill"][min(3,plot.factors.count - 1 - index)] : "line.diagonal")
                                .font(.caption).foregroundStyle(factorColor(index))
                        }
                    }
                }
            }
        }
    }

    private func draw(_ context: GraphicsContext, layout: Layout, deviations: Bool, selected: IndexSet) {
        let domain = layout.domain
        let low = layout.low, high = layout.high
        let bottom = layout.bottom, left = layout.left, step = layout.step
        let x = layout.x, y = layout.y
        let ink = Color.primary, muted = Color.secondary

        func line(_ first: CGPoint, _ second: CGPoint, _ color: Color, _ width: CGFloat = 1) {
            var path = Path()
            path.move(to: first)
            path.addLine(to: second)
            context.stroke(path, with: .color(color), lineWidth: width)
        }
        func horizontal(_ value: Double, from first: CGFloat, to second: CGFloat, color: Color, width: CGFloat = 1) {
            let height = y(value)
            line(CGPoint(x: first, y: height), CGPoint(x: second, y: height), color, width)
        }
        func text(_ label: String, at point: CGPoint, anchor: UnitPoint = .center, width: CGFloat = 84) {
            var resolved = context.resolve(Text(label).font(.caption2).foregroundStyle(muted))
            resolved.shading = .color(muted)
            let size = resolved.measure(in: CGSize(width: width, height: 17))
            let rectangle = CGRect(x: point.x - size.width * anchor.x, y: point.y - size.height * anchor.y,
                                   width: size.width, height: size.height)
            context.draw(resolved, in: rectangle)
        }
        func symbol(_ at: CGPoint, _ radius: CGFloat, _ color: Color) {
            let rect = CGRect(x: at.x - radius, y: at.y - radius, width: radius * 2, height: radius * 2)
            context.fill(Path(ellipseIn: rect), with: .color(color))
        }
        let visible = groupRange ?? plot.groups.indices
        let end = x(visible.upperBound)
        for tick in 0...(layout.span > 0 ? 4 : 0) {
            let fraction = Double(tick) / 4
            let value = tick == 0 ? domain.lowerBound : tick == 4 ? domain.upperBound
                : layout.logarithmic ? pow(10, low * (1 - fraction) + high * fraction)
                : low * (1 - fraction) + high * fraction
            horizontal(value, from: left, to: end, color: muted.opacity(0.2))
            text(value.formatted(.number.precision(.significantDigits(1...5))), at: CGPoint(x: left - 7, y: y(value)), anchor: .trailing)
        }
        line(CGPoint(x: left, y: layout.top), CGPoint(x: left, y: bottom), muted)
        line(CGPoint(x: left, y: bottom), CGPoint(x: end, y: bottom), muted)
        let levelBands = plot.factors.indices.map { plot.bands(at: $0) }
        for (factor, bands) in levelBands.enumerated() {
            let rowY = bottom + 11 + CGFloat(plot.factors.count - 1 - factor) * 22
            text(plot.factors[factor], at: CGPoint(x: left - 7, y: rowY), anchor: .trailing)
            for band in bands {
                let lower = max(band.range.lowerBound, visible.lowerBound), upper = min(band.range.upperBound, visible.upperBound)
                guard lower < upper else { continue }
                let start = x(lower), finish = x(upper)
                let label = plot.label(band.level, at: factor)
                text(label, at: CGPoint(x: (start + finish) / 2, y: rowY), width: max(1, finish - start - 5))
                let drawsDivider = factor == 0 && !deviations
                line(CGPoint(x: start, y: drawsDivider ? layout.top : rowY - 10),
                     CGPoint(x: start, y: rowY + 10), muted.opacity(0.22))
                if !plot.settings.multiVari && !deviations && plot.settings.factorMeans.contains(factor) {
                    horizontal(band.mean, from: start, to: finish, color: factorColor(factor), width: 1.7)
                }
            }
        }
        if let reference = deviations ? (plot.settings.deviationMean ? plot.meanDeviation : nil)
            : (plot.settings.overall ? plot.overallMean : nil) {
            horizontal(reference, from: left, to: end, color: muted.opacity(0.75))
        }

        var previous: CGPoint?
        var highlighted = Path()
        for index in visible {
            let group = plot.groups[index]
            let center = x(index) + step / 2
            guard let measure = deviations ? group.deviation : group.mean else {
                previous = nil
                continue
            }
            if !deviations {
                if plot.settings.spread == .range && group.observations.count > 1 {
                    line(CGPoint(x: center, y: y(group.minimum)), CGPoint(x: center, y: y(group.maximum)), accent.opacity(0.6))
                } else if plot.settings.spread == .box, let box = group.box {
                    line(CGPoint(x: center, y: y(box.low)), CGPoint(x: center, y: y(box.high)), accent.opacity(0.7))
                    let half = min(step * 0.28, 14)
                    let rect = CGRect(x: center - half, y: y(box.upperQuartile), width: half * 2,
                                      height: max(1, y(box.lowerQuartile) - y(box.upperQuartile)))
                    context.fill(Path(rect), with: .color(accent.opacity(0.2)))
                    context.stroke(Path(rect), with: .color(accent.opacity(0.7)))
                    horizontal(box.median, from: center - half, to: center + half, color: accent)
                    for value in box.outliers { symbol(CGPoint(x: center, y: y(value)), 2, muted) }
                }
                if plot.settings.points {
                    for observation in group.observations {
                        let point = position(of: observation, group: index, layout: layout)
                        symbol(point, 2.1, muted.opacity(0.7))
                        if selected.contains(observation.row) {
                            highlighted.addEllipse(in: CGRect(x: point.x - 4, y: point.y - 4, width: 8, height: 8))
                        }
                    }
                }
            }
            if plot.settings.multiVari { continue }
            let point = CGPoint(x: center, y: y(measure))
            if let previous {
                let priorLevels = plot.groups[index - 1].levels.dropLast()
                if deviations || (plot.settings.connect && priorLevels.elementsEqual(group.levels.dropLast())) {
                    line(previous, point, accent, 1.3)
                }
            }
            symbol(point, 3, ink)
            previous = point
        }
        if plot.settings.multiVari {
            for (index, bands) in levelBands.enumerated() {
                let factor = plot.factors.count - 1 - index
                let color = factorColor(index)
                var previousPoint: CGPoint?, previousParent: [Cell]?
                for band in bands {
                    let parent = Array(plot.groups[band.range.lowerBound].levels.prefix(index))
                    let center = (x(band.range.lowerBound) + x(band.range.upperBound)) / 2
                    let point = CGPoint(x: center, y: y(band.mean))
                    if let previousPoint, parent == previousParent, plot.settings.factorMeans.contains(factor) {
                        var path = Path()
                        path.move(to: previousPoint)
                        path.addLine(to: point)
                        var clipped = context
                        clipped.clip(to: Path(layout.frame))
                        clipped.stroke(path, with: .color(color), style: StrokeStyle(lineWidth: 1.5, dash: factor == 1 ? [5, 3] : []))
                    }
                    let rect = CGRect(x: center - 3.5, y: point.y - 3.5, width: 7, height: 7)
                    if layout.frame.contains(point) {
                        switch factor {
                        case 0: symbol(point, 3.5, color)
                        case 1: context.fill(Path(rect), with: .color(color))
                        default:
                            var marker = Path()
                            marker.move(to: CGPoint(x: center, y: rect.minY))
                            marker.addLine(to: CGPoint(x: rect.maxX, y: factor == 2 ? point.y : rect.maxY))
                            if factor == 2 { marker.addLine(to: CGPoint(x: center, y: rect.maxY)) }
                            marker.addLine(to: CGPoint(x: rect.minX, y: factor == 2 ? point.y : rect.maxY))
                            marker.closeSubpath()
                            context.fill(marker, with: .color(color))
                        }
                    }
                    previousPoint = point
                    previousParent = parent
                }
            }
        }
        context.fill(highlighted, with: .color(.orange))
    }

    private func position(of observation: VariabilityChart.Observation, group: Int, layout: Layout) -> CGPoint {
        let center = layout.x(group) + layout.step / 2
        let offset = plot.settings.jitter ? jitter(row: observation.row, seed: plot.jitterSeed) : 0
        return CGPoint(x: center + offset * min(20, layout.step * 0.7), y: layout.y(observation.value))
    }

    private func factorColor(_ index: Int) -> Color {
        if plot.settings.multiVari { return [Color.blue, .red, .green, .purple][min(3, plot.factors.count - 1 - index)] }
        return [.indigo, .orange, .green, .pink, .blue, .purple, .brown][index % 7]
    }

    private func jitter(row: Int, seed: Int) -> CGFloat {
        let hash = (UInt64(row) &* 0x9e37_79b9_7f4a_7c15) ^ (UInt64(seed) &* 0xbf58_476d_1ce4_e5b9)
        return CGFloat((hash ^ (hash >> 32)) & 0xffff) / 65_535 - 0.5
    }
}
