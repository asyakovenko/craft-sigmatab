import Charts
import SigmaCore
import SwiftUI

struct BinnedScatterPlotView: View {
    let plot: BinnedScatterPlot
    @State private var cursor: Int?
    private let ticks = [0.0, 0.25, 0.5, 0.75, 1.0]

    private var palette: [SIMD3<Double>] {
        let blue = SIMD3(0.07, 0.33, 0.57)
        let light = SIMD3(0.89, 0.91, 0.93)
        return switch plot.gradient {
        case .diverging: [blue, light, SIMD3(0.71, 0.22, 0.32)]
        case .ascending: [light, blue]
        case .descending: [blue, light]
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
        Chart {
            RuleMark(y: .value("Y", 0.0)).foregroundStyle(.clear)
        }
        .chartXScale(domain: 0.0...1.0)
        .chartYScale(domain: 0.0...1.0)
        .chartXAxisLabel(plot.x.label)
        .chartYAxisLabel(plot.y.label)
        .chartXAxis {
            AxisMarks(values: ticks) { tick in
                AxisTick()
                if let fraction = tick.as(Double.self) {
                    AxisValueLabel(anchor: fraction == 0 ? .topLeading : fraction == 1 ? .topTrailing : .top,
                                   collisionResolution: .disabled) {
                        Text(format(plot.x.value(at: fraction)))
                    }
                }
            }
        }
        .chartYAxis {
            AxisMarks(position: .leading, values: ticks) { tick in
                AxisTick()
                AxisValueLabel {
                    if let fraction = tick.as(Double.self) { Text(format(plot.y.value(at: fraction))) }
                }
            }
        }
        .chartOverlay { proxy in
            GeometryReader { geometry in
                if let frame = proxy.plotFrame {
                    let rect = geometry[frame]
                    cells.frame(width: rect.width, height: rect.height)
                        .position(x: rect.midX, y: rect.midY)
                }
            }
        }
        .frame(height: 270)
        .accessibilityLabel("Интервалы · \(plot.y.label) по оси Y, \(plot.x.label) по оси X")
        .accessibilityValue("\(plot.observations) наблюдений, \(plot.bins.count) заполненных ячеек")
    }

    private var cells: some View {
        let palette = palette
        return Canvas { context, size in
            let width = size.width / Double(plot.x.count), height = size.height / Double(plot.y.count)
            let colors = (0...100).map { index in
                let position = Double(index * (palette.count - 1)) / 100
                let left = min(Int(position), palette.count - 2)
                let offset = position - Double(left)
                return color(palette[left] * (1 - offset) + palette[left + 1] * offset)
            }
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
                            guard geometry.size.width > 0, geometry.size.height > 0,
                                  (0..<geometry.size.width).contains(point.x),
                                  (0..<geometry.size.height).contains(point.y) else { cursor = nil; return }
                            let x = Int(point.x / geometry.size.width * Double(plot.x.count))
                            let y = plot.y.count - 1 - Int(point.y / geometry.size.height * Double(plot.y.count))
                            cursor = y * plot.x.count + x
                        case .ended: cursor = nil
                        }
                    }
            }
        }
        .clipped()
        .accessibilityHidden(true)
    }

    private var detail: String {
        guard let cursor, let bin = plot.bins.first(where: { $0.y * plot.x.count + $0.x == cursor }) else {
            return "\(plot.observations) наблюдений · \(plot.bins.count) заполненных ячеек"
        }
        func interval(_ index: Int, axis: BinnedScatterPlot.Axis) -> String {
            let lower = axis.value(at: Double(index) / Double(axis.count))
            let upper = axis.value(at: Double(index + 1) / Double(axis.count))
            return "\(axis.label) \(format(lower))–\(format(upper))"
        }
        let value = bin.value.map(format) ?? "—"
        return "\(interval(bin.x, axis: plot.x)) · \(interval(bin.y, axis: plot.y)) · \(bin.count) набл. · \(plot.colorLabel) \(value)"
    }

    private var legend: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(plot.colorLabel).font(.caption).lineLimit(2)
            HStack(spacing: 5) {
                RoundedRectangle(cornerRadius: 2)
                    .fill(LinearGradient(colors: palette.map(color), startPoint: .bottom, endPoint: .top))
                    .frame(width: 12, height: 116)
                    .accessibilityHidden(true)
                VStack(alignment: .leading) {
                    Text(format(plot.colorRange.upperBound))
                    Spacer()
                    let midpoint = plot.colorRange.lowerBound / 2 + plot.colorRange.upperBound / 2
                    if plot.colorRange.lowerBound != plot.colorRange.upperBound { Text(format(midpoint)) }
                    Spacer()
                    Text(format(plot.colorRange.lowerBound))
                }
                .frame(height: 116)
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

    private func format(_ value: Double) -> String {
        value.formatted(.number.precision(.significantDigits(1...5)))
    }

    private func color(_ components: SIMD3<Double>) -> Color {
        Color(red: components.x, green: components.y, blue: components.z)
    }
}
