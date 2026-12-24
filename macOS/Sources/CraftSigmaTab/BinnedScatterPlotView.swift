import Charts
import SigmaCore
import SwiftUI

struct BinnedScatterPlotView: View {
    let plot: BinnedScatterPlot
    @State private var cursor: Int?
    // The bins occupy 0...1 even when the visible scale extends beyond them.
    struct DisplayScale {
        let domain: ClosedRange<Double>
        let ticks: [Double]
        let labels: [String]

        init(_ axis: BinnedScatterPlot.Axis, vertical: Bool) {
            let span = axis.upper - axis.lower
            let target = span / 8.5
            let unit = pow(10, floor(log10(target)))
            let step = [1.0, 2, 2.5, 5, 10].map { $0 * unit }.first { $0 >= target * (1 - 1e-12) }
            // Use compact ticks for log axes and ranges needing long, closely spaced labels.
            if axis.logBase == nil, let step, step.isFinite, step > 0,
               abs(axis.lower / step) < 1e4 {
                let major = 2 * step
                let end = ceil(axis.upper / major - 1e-10) * major
                // Native linear examples leave 6% at each edge and 2% beyond an extended tick.
                let upper = max(1.06, (end - axis.lower) / span + 0.02)
                let spacing = vertical ? major : step
                let first = ceil(axis.lower / spacing - 1e-10)
                var positions: [Double] = [], values: [Double] = []
                for index in 0...10 {
                    let value = (first + Double(index)) * spacing
                    let position = (value - axis.lower) / span
                    guard position.isFinite, position <= upper - 0.01 else { break }
                    positions.append(position)
                    values.append(value == 0 ? 0 : value)
                }
                if upper.isFinite, positions.count >= 2 {
                    domain = -0.06...upper
                    ticks = positions
                    labels = plotScaleLabels(values)
                    return
                }
            }
            if let base = axis.logBase {
                // The reference rounds padded limits in data units before taking the logarithm.
                func padded(_ position: Double) -> Double {
                    let value = axis.value(at: position)
                    guard value.isFinite, value > 0 else { return position }
                    let unit = pow(10, floor(log10(value)) - 3)
                    let rounded = (value / unit).rounded() * unit
                    let fraction = (log(rounded) / log(base) - axis.lower) / span
                    return abs(fraction - position) < 0.01 ? fraction : position
                }
                domain = padded(-0.06)...padded(1.06)
            } else {
                domain = 0...1
            }
            ticks = [0, 0.25, 0.5, 0.75, 1]
            labels = plotScaleLabels(ticks.map { axis.value(at: $0) })
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let panel = plot.panel { Text(panel).font(.subheadline) }
            HStack(alignment: .center, spacing: 14) {
                chart
                legend
            }
            Text(detail)
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
        }
    }

    private var chart: some View {
        let x = DisplayScale(plot.x, vertical: false)
        let y = DisplayScale(plot.y, vertical: true)
        return Chart {
            RuleMark(y: .value("Y", 0.0)).foregroundStyle(.clear)
        }
        .chartXScale(domain: x.domain)
        .chartYScale(domain: y.domain)
        .chartXAxisLabel(plot.x.label)
        .chartYAxisLabel(plot.y.label)
        .chartXAxis {
            AxisMarks(values: x.ticks) { tick in
                AxisTick()
                if let fraction = tick.as(Double.self), let index = x.ticks.firstIndex(of: fraction) {
                    AxisValueLabel(anchor: fraction == x.domain.lowerBound ? .topLeading : fraction == x.domain.upperBound ? .topTrailing : .top,
                                   collisionResolution: .disabled) {
                        Text(x.labels[index])
                    }
                }
            }
        }
        .chartYAxis {
            AxisMarks(position: .leading, values: y.ticks) { tick in
                AxisTick()
                AxisValueLabel {
                    if let fraction = tick.as(Double.self), let index = y.ticks.firstIndex(of: fraction) {
                        Text(y.labels[index])
                    }
                }
            }
        }
        .chartOverlay { proxy in
            GeometryReader { geometry in
                if let frame = proxy.plotFrame,
                   let left = proxy.position(forX: 0.0), let right = proxy.position(forX: 1.0),
                   let top = proxy.position(forY: 1.0), let bottom = proxy.position(forY: 0.0) {
                    let rect = geometry[frame]
                    cells.frame(width: max(0, right - left), height: max(0, bottom - top))
                        .position(x: rect.minX + (left + right) / 2, y: rect.minY + (top + bottom) / 2)
                }
            }
        }
        .frame(height: 270)
        .accessibilityLabel("Интервалы · \(plot.y.label) по оси Y, \(plot.x.label) по оси X")
        .accessibilityValue(summary)
    }

    private var cells: some View {
        let colors = (0...100).map { plot.gradient.color(at: Double($0) / 100) }
        return Canvas { context, size in
            let width = size.width / Double(plot.x.count), height = size.height / Double(plot.y.count)
            var paths = [Path](repeating: Path(), count: colors.count + 1)
            var highlight: CGRect?
            for bin in plot.bins {
                let x = Double(bin.x) * width
                let y = Double(plot.y.count - 1 - bin.y) * height
                let rect = CGRect(x: x, y: y, width: width, height: height)
                let index = bin.value.map { Int((fraction($0) * 100).rounded()) } ?? colors.count
                paths[index].addRect(rect)
                if cursor == bin.y * plot.x.count + bin.x { highlight = rect }
            }
            for index in colors.indices { context.fill(paths[index], with: .color(colors[index])) }
            context.fill(paths[colors.count], with: .color(.secondary.opacity(0.35)))
            if let highlight { context.stroke(Path(highlight), with: .foreground, lineWidth: 1.5) }
        }
        .overlay {
            GeometryReader { geometry in
                Color.clear.contentShape(Rectangle())
                    .onContinuousHover { phase in
                        switch phase {
                        case .active(let point):
                            cursor = cellIndex(at: point, in: geometry.size)
                        case .ended: cursor = nil
                        }
                    }
            }
        }
        .clipped()
        .accessibilityHidden(true)
    }

    func cellIndex(at point: CGPoint, in size: CGSize) -> Int? {
        guard size.width > 0, size.height > 0,
              (0..<size.width).contains(point.x),
              (0..<size.height).contains(point.y) else { return nil }
        // Both axes include the lower data boundary. Invert Y before choosing its bin.
        func index(_ fraction: Double, count: Int) -> Int {
            let position = fraction * Double(count)
            let nearest = position.rounded()
            let snapped = abs(position - nearest) <= 32 * Double(count).ulp ? nearest : position
            return min(count - 1, Int(snapped))
        }
        let x = index(point.x / size.width, count: plot.x.count)
        let y = index(1 - point.y / size.height, count: plot.y.count)
        return y * plot.x.count + x
    }

    private var summary: String {
        "Число наблюдений — \(plot.observations) · Заполнено ячеек — \(plot.bins.count)"
    }

    private var detail: String {
        guard let cursor, let bin = plot.bins.first(where: { $0.y * plot.x.count + $0.x == cursor }) else {
            return summary
        }
        func interval(_ index: Int, axis: BinnedScatterPlot.Axis) -> String {
            let lower = axis.value(at: Double(index) / Double(axis.count))
            let upper = axis.value(at: Double(index + 1) / Double(axis.count))
            let labels = plotScaleLabels([lower, upper])
            return "\(axis.label) \(labels[0])–\(labels[1])"
        }
        let value = bin.value.map { plotScaleLabels([plot.colorRange.lowerBound, $0, plot.colorRange.upperBound])[1] } ?? "—"
        return "\(interval(bin.x, axis: plot.x)) · \(interval(bin.y, axis: plot.y)) · \(bin.count) набл. · \(plot.colorLabel) \(value)"
    }

    var legendValues: [Double] {
        let range = plot.colorRange
        let low = range.lowerBound, high = range.upperBound
        guard low < high else { return [low] }
        if plot.colorLabel == "Частота", low >= 1, high <= 1_000_000,
           low.rounded() == low, high.rounded() == high {
            let step = ceil((high - low) / 3)
            return Array(stride(from: ceil(low / step) * step, through: high, by: step))
        }
        let midpoint = low / 2 + high / 2
        return midpoint > low && midpoint < high ? [low, midpoint, high] : [low, high]
    }

    private var legend: some View {
        let values = legendValues
        let labels = plotScaleLabels(values)
        return VStack(alignment: .leading, spacing: 6) {
            Text(plot.colorLabel).font(.caption).lineLimit(2)
            HStack(spacing: 5) {
                let colors = values.count == 1 ? [plot.gradient.color(at: 0.5)] : plot.gradient.colors
                RoundedRectangle(cornerRadius: 2)
                    .fill(LinearGradient(colors: colors, startPoint: .bottom, endPoint: .top))
                    .frame(width: 12, height: values.count == 1 ? 12 : 116)
                    .accessibilityHidden(true)
                ZStack(alignment: .leading) {
                    ForEach(values.indices, id: \.self) { index in
                        Text(labels[index])
                            .offset(y: (0.5 - fraction(values[index])) * 116)
                    }
                }
                .font(.caption.monospacedDigit())
            }
        }
        .frame(maxWidth: 94, alignment: .leading)
    }

    private func fraction(_ value: Double) -> Double {
        let lower = plot.colorRange.lowerBound, upper = plot.colorRange.upperBound
        guard lower < upper else { return 0.5 }
        let span = upper - lower
        let ratio = span.isFinite ? (value - lower) / span
            : (value / 2 - lower / 2) / (upper / 2 - lower / 2)
        return max(0, min(1, ratio))
    }
}
