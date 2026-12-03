import SigmaCore
import SwiftUI

struct FactorialCubePlotView: View {
    let plot: FactorialCubePlot

    private var visibleCount: Int { min(3, plot.factors.count) }
    private var cornersPerPanel: Int { 1 << visibleCount }
    private var panels: Int { plot.vertices.count / cornersPerPanel }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(plot.title).font(.headline)
            if let response = plot.response, !plot.title.contains(response) {
                Text(response).font(.subheadline).foregroundStyle(.secondary)
            }
            if plot.fitted {
                Text("Расчётные средние").font(.caption).foregroundStyle(.secondary)
            }
            if panels == 1 {
                panel(0).frame(maxWidth: 480)
            } else {
                Grid(alignment: .topLeading, horizontalSpacing: 8, verticalSpacing: 10) {
                    ForEach(Array(stride(from: 0, to: panels, by: 2)), id: \.self) { first in
                        GridRow {
                            panel(first)
                            panel(first + 1)
                        }
                    }
                }
            }
            if let center = plot.center, center.isPlotted, panels > 1 {
                Label("Центральные точки: " + annotation(center), systemImage: "diamond.fill")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(plot.title)
    }

    private func panel(_ index: Int) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            if panels > 1 {
                Text(plot.factors.indices.dropFirst(visibleCount).map { bit in
                    let level = plot.levels[bit][((index * cornersPerPanel) >> bit) & 1]
                    return plot.factors[bit] + " = " + level.text
                }.joined(separator: " · ")).font(.subheadline.weight(.medium))
            }
            GeometryReader { proxy in
                let size = proxy.size
                ZStack(alignment: .topLeading) {
                    Canvas { context, size in
                        var edges = Path()
                        for corner in 0..<cornersPerPanel {
                            for bit in 0..<visibleCount where corner & (1 << bit) == 0 {
                                edges.move(to: position(corner, size: size))
                                edges.addLine(to: position(corner | (1 << bit), size: size))
                            }
                        }
                        context.stroke(edges, with: .color(.secondary.opacity(0.62)), lineWidth: 1)
                    }.accessibilityHidden(true)
                    ForEach(0..<cornersPerPanel, id: \.self) { corner in
                        let vertex = plot.vertices[index * cornersPerPanel + corner]
                        let point = position(corner, size: size)
                        Circle().fill(vertex.isPlotted ? Color.teal : Color.secondary.opacity(0.18))
                            .frame(width: 7, height: 7)
                            .position(point)
                            .accessibilityHidden(true)
                        if vertex.isPlotted {
                            Text(annotation(vertex)).font(.caption.monospacedDigit().weight(.semibold))
                                .position(x: point.x, y: point.y + (corner & 2 == 0 ? 17 : -17))
                                .accessibilityLabel(vertexLabel(vertex))
                        }
                    }
                    if let vertex = plot.center, vertex.isPlotted, panels == 1 {
                        let a = position(0, size: size)
                        let b = position(cornersPerPanel - 1, size: size)
                        let middle = CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2)
                        Image(systemName: "diamond.fill").font(.system(size: 8))
                            .foregroundStyle(.orange).position(middle).accessibilityHidden(true)
                        Text(annotation(vertex)).font(.caption.monospacedDigit().weight(.medium))
                            .position(x: middle.x, y: middle.y - 16)
                            .accessibilityLabel("Центральная точка: " + annotation(vertex))
                    }
                }
            }.frame(height: panels == 1 ? 220 : 160)
            ForEach(0..<visibleCount, id: \.self) { bit in
                Text(plot.factors[bit] + "  " + plot.levels[bit][0].text + " → " + plot.levels[bit][1].text)
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(12)
        .frame(minWidth: panels == 1 ? 220 : 175, maxWidth: .infinity, alignment: .leading)
        .background(.quaternary.opacity(0.28), in: RoundedRectangle(cornerRadius: 9))
    }

    private func position(_ corner: Int, size: CGSize) -> CGPoint {
        let x = CGFloat(corner & 1), y = CGFloat((corner >> 1) & 1), z = CGFloat((corner >> 2) & 1)
        let xOffset: CGFloat = visibleCount == 3 ? 0.18 : 0.23
        let xSpan: CGFloat = visibleCount == 3 ? 0.48 : 0.54
        return CGPoint(x: size.width * (xOffset + x * xSpan + z * 0.16),
                       y: size.height * (0.78 - y * 0.48 - z * 0.14))
    }

    private func annotation(_ vertex: FactorialCubePlot.Vertex) -> String {
        if let mean = vertex.mean {
            return mean.formatted(.number.precision(.fractionLength(0...6)))
        }
        return "n = " + String(vertex.count)
    }

    private func vertexLabel(_ vertex: FactorialCubePlot.Vertex) -> String {
        let levels = zip(plot.factors, vertex.levels).map { $0 + " " + $1.text }.joined(separator: ", ")
        return levels + ", " + annotation(vertex)
    }
}
