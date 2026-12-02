import SwiftUI
import SigmaCore

struct WaferPlotView: View {
    let plot: WaferPlot

    private var stops: [SIMD3<Double>] {
        switch plot.gradient {
        case .diverging: return GraphColorGradient.diverging.stops
        case .ascending: return GraphColorGradient.ascending.stops
        case .descending: return GraphColorGradient.descending.stops
        case .turbo: return rgb([0x30123b, 0x4665d8, 0x35abf8, 0x21edab, 0xa4fc3c, 0xf7c53a, 0xf05c12, 0x7a0403])
        case .inferno: return rgb([0x000004, 0x1f0c48, 0x550f6d, 0x88226a, 0xbc3754, 0xe75e2f, 0xfca50a, 0xfcffa4])
        case .plasma: return rgb([0x0d0887, 0x5302a3, 0x8405a7, 0xaa2395, 0xcc4778, 0xe76f5a, 0xfca636, 0xf0f921])
        case .magma: return rgb([0x000004, 0x1b0c41, 0x4f127b, 0x832681, 0xb73779, 0xe75b68, 0xfeb078, 0xfcfdbf])
        case .viridis: return rgb([0x440154, 0x46327e, 0x365c8d, 0x277f8e, 0x1fa187, 0x4ac16d, 0xa0da39, 0xfde725])
        }
    }

    var body: some View {
        let swatches = stops
        let columns = Int(ceil(sqrt(Double(plot.panels.count))))
        let height: CGFloat = plot.panels.count == 1 ? 235 : 134

        HStack(alignment: .center, spacing: 20) {
            VStack(alignment: .leading, spacing: 5) {
                if let group = plot.group {
                    Text(group).font(.subheadline.weight(.medium))
                }
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(minimum: 92), spacing: 8), count: columns), spacing: 8) {
                    ForEach(plot.panels.indices, id: \.self) { index in
                        WaferPanelView(panel: plot.panels[index], plot: plot, stops: swatches, height: height)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .layoutPriority(1)
            legend(swatches)
        }
        .frame(maxWidth: 760, alignment: .leading)
    }

    private func legend(_ swatches: [SIMD3<Double>]) -> some View {
        let low = plot.colors.lowerBound, high = plot.colors.upperBound
        let shades = (0...32).map { index in
            let fraction = Double(index) / 32
            let value = high * (1 - fraction) + low * fraction
            return GraphColorGradient.color(at: plot.colorPosition(value), stops: swatches)
        }
        let divisions = low == high ? [low] : (0...3).map {
            let fraction = Double($0) / 3
            return high * (1 - fraction) + low * fraction
        }
        return VStack(alignment: .leading, spacing: 5) {
            Text(plot.legend).font(.caption.weight(.medium))
            HStack(spacing: 6) {
                RoundedRectangle(cornerRadius: 3)
                    .fill(LinearGradient(colors: shades, startPoint: .top, endPoint: .bottom))
                    .frame(width: 11)
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(divisions, id: \.self) { tick in
                        if tick != divisions.first { Spacer(minLength: 0) }
                        Text(valueLabel(tick, proportion: plot.isProportion)).font(.caption2.monospacedDigit())
                    }
                }
            }
            .frame(height: 100)
        }
        .fixedSize(horizontal: true, vertical: false)
        .accessibilityElement(children: .combine)
    }

    private func rgb(_ values: [UInt32]) -> [SIMD3<Double>] {
        values.map { value in
            SIMD3(Double((value >> 16) & 255), Double((value >> 8) & 255), Double(value & 255)) / 255
        }
    }
}

private struct WaferPanelView: View {
    let panel: WaferPlot.Panel
    let plot: WaferPlot
    let stops: [SIMD3<Double>]
    let height: CGFloat
    @State private var inspected: WaferPlot.Tile?

    var body: some View {
        VStack(alignment: .center, spacing: 3) {
            if let label = panel.label {
                Text(label).font(.caption.weight(.medium)).lineLimit(1)
            }
            GeometryReader { geometry in
                let frame = plotFrame(in: geometry.size)
                Canvas { context, _ in
                    draw(context, in: frame)
                }
                .onContinuousHover { phase in
                    switch phase {
                    case .active(let point):
                        inspected = tile(at: point, in: frame)
                    case .ended:
                        inspected = nil
                    }
                }
            }
            .frame(height: height)
            .overlay(alignment: .bottomTrailing) {
                if let tile = inspected {
                    Text("\(plot.xLabel) \(valueLabel(tile.x))   \(plot.yLabel) \(valueLabel(tile.y))   \(tile.value.map { valueLabel($0, proportion: plot.isProportion) } ?? "—")")
                        .font(.caption2.monospacedDigit()).padding(5)
                        .background(.regularMaterial, in: .rect(cornerRadius: 4))
                        .allowsHitTesting(false)
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(accessibilityTitle)
        }
    }

    private var accessibilityTitle: String {
        let name = panel.label.map { "\(plot.group ?? "") \($0)" } ?? WaferPlot.title
        return "\(name), \(panel.tiles.count) координат"
    }

    private func plotFrame(in size: CGSize) -> CGRect {
        let left = plot.ySide == .high ? 8.0 : 29.0
        let right = plot.ySide == .high ? 29.0 : 8.0
        let top = plot.xSide == .high ? 24.0 : 4.0
        let bottom = plot.xSide == .high ? 4.0 : 26.0
        let availableWidth = max(1, size.width - left - right), availableHeight = max(1, size.height - top - bottom)
        let xSpan = plot.xBounds.upperBound - plot.xBounds.lowerBound
        let ySpan = plot.yBounds.upperBound - plot.yBounds.lowerBound
        let ratio = xSpan / ySpan
        let width = min(availableWidth, availableHeight * ratio)
        let height = min(availableHeight, availableWidth / ratio)
        return CGRect(x: left + (availableWidth - width) / 2, y: top + (availableHeight - height) / 2,
                      width: width, height: height)
    }

    private func tile(at point: CGPoint, in frame: CGRect) -> WaferPlot.Tile? {
        guard frame.contains(point), frame.width > 0, frame.height > 0 else { return nil }
        let x = plot.xBounds.lowerBound + (point.x - frame.minX) / frame.width * (plot.xBounds.upperBound - plot.xBounds.lowerBound)
        let y = plot.yBounds.lowerBound + (frame.maxY - point.y) / frame.height * (plot.yBounds.upperBound - plot.yBounds.lowerBound)
        return panel.tiles.first { abs($0.x - x) <= plot.tileWidth / 2 && abs($0.y - y) <= plot.tileHeight / 2 }
    }

    private func draw(_ context: GraphicsContext, in frame: CGRect) {
        let xSpan = plot.xBounds.upperBound - plot.xBounds.lowerBound
        let ySpan = plot.yBounds.upperBound - plot.yBounds.lowerBound
        func x(_ value: Double) -> CGFloat { frame.minX + (value - plot.xBounds.lowerBound) / xSpan * frame.width }
        func y(_ value: Double) -> CGFloat { frame.maxY - (value - plot.yBounds.lowerBound) / ySpan * frame.height }
        let width = plot.tileWidth / xSpan * frame.width
        let height = plot.tileHeight / ySpan * frame.height
        let border = plot.border.flatMap(GraphSessionColor.color)
        context.fill(Path(frame), with: .color(Color(nsColor: .controlBackgroundColor)))
        for tile in panel.tiles {
            guard let value = tile.value else { continue }
            let box = CGRect(x: x(tile.x) - width / 2, y: y(tile.y) - height / 2, width: width, height: height)
            let shape = Path(border == nil ? box.insetBy(dx: -0.12, dy: -0.12).intersection(frame) : box)
            context.fill(shape, with: .color(GraphColorGradient.color(at: plot.colorPosition(value), stops: stops)))
            if let border { context.stroke(shape, with: .color(border), lineWidth: 0.6) }
        }
        context.stroke(Path(frame), with: .color(.secondary.opacity(0.5)), lineWidth: 0.7)
        let xHigh = plot.xSide == .high, yHigh = plot.ySide == .high
        let xTickY = xHigh ? frame.minY - 7 : frame.maxY + 9
        let yTickX = yHigh ? frame.maxX + 4 : frame.minX - 4
        for tick in ticks(plot.xBounds) {
            context.draw(Text(valueLabel(tick)).font(.caption2), at: CGPoint(x: x(tick), y: xTickY))
        }
        for tick in ticks(plot.yBounds) {
            context.draw(Text(valueLabel(tick)).font(.caption2), at: CGPoint(x: yTickX, y: y(tick)),
                         anchor: yHigh ? .leading : .trailing)
        }
        if plot.xSide != .hidden {
            let labelY = xHigh ? frame.minY - 18 : frame.maxY + 23
            context.draw(Text(plot.xLabel).font(.caption2).foregroundStyle(.secondary), at: CGPoint(x: frame.midX, y: labelY))
        }
        if plot.ySide != .hidden {
            let labelX = yHigh ? frame.maxX + 23 : frame.minX - 24
            var rotated = context
            rotated.translateBy(x: labelX, y: frame.midY)
            rotated.rotate(by: .degrees(-90))
            rotated.draw(Text(plot.yLabel).font(.caption2).foregroundStyle(.secondary), at: .zero)
        }
    }

    private func ticks(_ range: ClosedRange<Double>) -> [Double] {
        let target = (range.upperBound - range.lowerBound) / 3
        guard target > 0, target.isFinite else { return [] }
        let magnitude = pow(10, floor(log10(target)))
        guard magnitude > 0 else { return [] }
        let multiple = [1.0, 2, 2.5, 5, 10].first { $0 * magnitude >= target } ?? 10
        let increment = multiple * magnitude
        let first = ceil(range.lowerBound / increment) * increment
        return (0..<4).map { first + Double($0) * increment }.filter(range.contains)
    }
}

private func valueLabel(_ value: Double, proportion: Bool = false) -> String {
    let precision = NumberFormatStyleConfiguration.Precision.significantDigits(1...5)
    if proportion { return value.formatted(.percent.precision(precision)) }
    return value.formatted(.number.grouping(.never).precision(precision))
}
