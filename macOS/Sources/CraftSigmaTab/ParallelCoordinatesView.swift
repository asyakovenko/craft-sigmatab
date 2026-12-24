import SigmaCore
import SwiftUI

struct ParallelCoordinatesView: View {
    let plot: ParallelCoordinates
    var highlightedGroup: Binding<Int?>? = nil
    var axisRange: Range<Int>? = nil
    var legendRange: Range<Int>? = nil
    @State private var localGroup: Int?
    @State private var hovered: Int?

    static func legendEntries(_ plot: ParallelCoordinates) -> [(style: Int, label: String)] {
        let entries = plot.profiles.compactMap { profile -> (Int, String)? in
            guard let style = profile.style, let key = profile.key else { return nil }
            return (style, key)
        }
        let labels = Dictionary(entries, uniquingKeysWith: { first, _ in first })
        return labels.keys.sorted().map { ($0, labels[$0]!) }
    }

    static func pages(_ plot: ParallelCoordinates, highlightedGroup: Binding<Int?>? = nil) -> [Self] {
        let count = legendEntries(plot).count
        return ResultGraphExport.parallelAxisRanges(count: plot.axes.count).flatMap { axes in
            stride(from: 0, to: max(1, count), by: 10).map { start in
                Self(plot: plot, highlightedGroup: highlightedGroup, axisRange: axes,
                     legendRange: start..<min(start + 10, count))
            }
        }
    }

    private var keys: [(style: Int, label: String)] { Self.legendEntries(plot) }
    private var group: Int? { highlightedGroup == nil ? localGroup : highlightedGroup?.wrappedValue }
    private var axesRange: Range<Int> { axisRange ?? plot.axes.indices }

    private var chartWidth: CGFloat { max(560, CGFloat(axesRange.count) * 111) }
    private let chartHeight: CGFloat = 218

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            if let panel = plot.panel { Text(panel).font(.subheadline) }
            if axisRange != nil {
                if axesRange.count < plot.axes.count {
                    Text("Оси \(axesRange.lowerBound + 1)–\(axesRange.upperBound)").font(.caption).foregroundStyle(.secondary)
                }
                chart
            } else {
                ScrollView(.horizontal) { chart }
            }
            if !keys.isEmpty {
                if let legend = plot.legend { Text(legend).font(.caption).foregroundStyle(.secondary) }
                if let legendRange {
                    if let group, let label = keys.first(where: { $0.style == group })?.label {
                        Text("Выделена группа: \(label)").font(.caption).foregroundStyle(.secondary)
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(Array(keys[legendRange]), id: \.style) { key in legendItem(key) }
                    }
                } else {
                    ScrollView(.horizontal) {
                        LazyHStack(spacing: 11) {
                            ForEach(keys, id: \.style) { key in legendItem(key) }
                        }
                    }
                }
            }
            Text(hovered.map { tooltip(plot.profiles[$0]) } ?? "Профилей: \(plot.profiles.count)")
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(2)
        }
    }

    private var chart: some View {
        Canvas { context, size in render(context, size: size) }
            .frame(width: chartWidth, height: chartHeight)
            .contentShape(Rectangle())
            .onContinuousHover { phase in
                if case .active(let point) = phase { hovered = hit(point) }
                else { hovered = nil }
            }
            .accessibilityLabel(ParallelCoordinates.title)
            .accessibilityValue(plot.axes.map(\.label).joined(separator: ", "))
    }

    private func legendItem(_ key: (style: Int, label: String)) -> some View {
        Button {
            let next = group == key.style ? nil : key.style
            if let highlightedGroup { highlightedGroup.wrappedValue = next } else { localGroup = next }
            hovered = nil
        } label: {
            HStack(spacing: 4) {
                Path { path in
                    path.move(to: CGPoint(x: 0, y: 4))
                    path.addLine(to: CGPoint(x: 15, y: 4))
                }
                .stroke(color(key.style), style: StrokeStyle(lineWidth: 1.6, dash: dash(key.style)))
                .frame(width: 15, height: 8)
                Text(key.label).font(.caption)
            }
            .opacity(group == nil || group == key.style ? 1 : 0.4)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(group == key.style ? .isSelected : [])
    }

    private func tooltip(_ profile: ParallelCoordinates.Profile) -> String {
        let values = zip(plot.axes, profile.values).map { axis, value in
            axis.label + " = " + (value.map { Cell.number($0).text } ?? "—")
        }
        let row = profile.row.map { "Строка \($0)" }
        let name = [profile.label, profile.key, row].compactMap { $0 }.reduce(into: [String]()) {
            if !$0.contains($1) { $0.append($1) }
        }
        return (name + values).joined(separator: " · ")
    }

    private func frame(_ size: CGSize) -> CGRect {
        CGRect(x: 55, y: 31, width: size.width - 110, height: size.height - 55)
    }

    private func color(_ style: Int?) -> Color { style.map(TimeSeriesFigure.color) ?? .teal }

    private func dash(_ style: Int?) -> [CGFloat] {
        let cycle = (style ?? 0) / 8
        return cycle == 0 ? [] : [CGFloat(min(cycle, 12) * 2 + 2), 3]
    }

    private func render(_ context: GraphicsContext, size: CGSize) {
        let plotFrame = frame(size)
        let step = plotFrame.width / CGFloat(axesRange.count - 1)
        let font = Font.caption2.monospacedDigit()
        context.fill(Path(roundedRect: plotFrame.insetBy(dx: -17, dy: -9), cornerRadius: 7),
                     with: .color(Color.primary.opacity(0.035)))
        for (offset, index) in axesRange.enumerated() {
            let axis = plot.axes[index]
            let x = plotFrame.minX + CGFloat(offset) * step
            let line = Path {
                $0.move(to: CGPoint(x: x, y: plotFrame.minY))
                $0.addLine(to: CGPoint(x: x, y: plotFrame.maxY))
            }
            context.stroke(line, with: .color(.secondary.opacity(0.35)), lineWidth: 1)
            let label = axis.label.count > 18 ? String(axis.label.prefix(17)) + "…" : axis.label
            context.draw(Text(label).font(.caption), at: CGPoint(x: x, y: 11))
            let ticks: [Double] = axis.bounds.lowerBound == axis.bounds.upperBound ? [0.5] : [0, 0.25, 0.5, 0.75, 1]
            for tick in ticks {
                let value = (1 - tick) * axis.bounds.lowerBound + tick * axis.bounds.upperBound
                let y = plotFrame.maxY - tick * plotFrame.height
                let title = value.formatted(.number.precision(.significantDigits(1...4)))
                context.draw(Text(title).font(font).foregroundStyle(.secondary),
                             at: CGPoint(x: x - 5, y: y), anchor: .trailing)
            }
        }
        var paths: [Int: Path] = [:], dots: [Int: Path] = [:]
        for (id, profile) in plot.profiles.enumerated() where id != hovered {
            let style = profile.style ?? -1
            add(profile, in: plotFrame, step: step, to: &paths[style, default: Path()], dots: &dots[style, default: Path()])
        }
        for style in paths.keys.sorted() {
            let current = style < 0 ? nil : style
            let active = hovered == nil && (group == nil || group == current)
            let ink = color(current).opacity(active ? 0.83 : 0.13)
            if let path = paths[style] {
                context.stroke(path, with: .color(ink), style: StrokeStyle(lineWidth: 1.35, dash: dash(current)))
            }
            if let dot = dots[style] { context.fill(dot, with: .color(ink)) }
        }
        if let hovered, plot.profiles.indices.contains(hovered) {
            let profile = plot.profiles[hovered]
            var line = Path(), points = Path()
            add(profile, in: plotFrame, step: step, to: &line, dots: &points)
            let ink = color(profile.style)
            context.stroke(line, with: .color(ink), style: StrokeStyle(lineWidth: 2.8, dash: dash(profile.style)))
            context.fill(points, with: .color(ink))
        }
    }

    private func add(_ profile: ParallelCoordinates.Profile, in frame: CGRect, step: CGFloat,
                     to line: inout Path, dots: inout Path) {
        var connected = false
        for index in axesRange {
            guard let value = profile.values[index] else { connected = false; continue }
            let point = CGPoint(x: frame.minX + CGFloat(index - axesRange.lowerBound) * step,
                                y: frame.maxY - plot.axes[index].position(value) * frame.height)
            if connected { line.addLine(to: point) }
            else {
                line.move(to: point)
                if (index == 0 || profile.values[index - 1] == nil)
                    && (index + 1 == profile.values.count || profile.values[index + 1] == nil) {
                    dots.addEllipse(in: CGRect(x: point.x - 2, y: point.y - 2, width: 4, height: 4))
                }
            }
            connected = true
        }
    }

    private func hit(_ point: CGPoint) -> Int? {
        let rectangle = frame(CGSize(width: chartWidth, height: chartHeight))
        guard rectangle.insetBy(dx: -4, dy: -4).contains(point) else { return nil }
        let last = plot.axes.count - 1
        let horizontal = max(0, min(CGFloat(last), (point.x - rectangle.minX) / rectangle.width * CGFloat(last)))
        let index = min(Int(horizontal), last - 1)
        let ratio = horizontal - CGFloat(index)
        let vertical = (rectangle.maxY - point.y) / rectangle.height
        var best: (index: Int, distance: CGFloat)?
        for (id, profile) in plot.profiles.enumerated() {
            if let group, profile.style != group { continue }
            let a = profile.values[index].map(plot.axes[index].position)
            let b = profile.values[index + 1].map(plot.axes[index + 1].position)
            let position: Double
            if let a, let b { position = a + ratio * (b - a) }
            else if ratio < 0.03, let a { position = a }
            else if ratio > 0.97, let b { position = b }
            else { continue }
            let distance = abs(position - vertical) * rectangle.height
            if distance <= 7, distance < (best?.distance ?? .infinity) { best = (id, distance) }
        }
        return best?.index
    }
}
