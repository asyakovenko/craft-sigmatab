import AppKit
import SigmaCore
import SwiftUI

struct ClusterDendrogram: View {
    let result: HierarchicalClustering.Result
    let axis: HierarchicalClustering.Axis
    let page: Int
    let pageSize: Int

    private struct Position {
        let rank: Double
        let height: Double
        let group: Int
    }

    private static let palette: [Color] = [.teal, .indigo, .orange, .pink, .blue, .green, .purple, .brown]

    private var leafOrder: [Int] {
        let n = result.labels.count
        var pending = [2 * n - 2]
        var order: [Int] = []
        while let node = pending.popLast() {
            if node < n { order.append(node) }
            else {
                let merge = result.merges[node - n]
                pending.append(merge.rightNode)
                pending.append(merge.leftNode)
            }
        }
        return order
    }

    private func positions(_ order: [Int]) -> [Position] {
        let n = order.count
        var data = Array(repeating: Position(rank: 0, height: 0, group: 0), count: n)
        for (rank, leaf) in order.enumerated() {
            data[leaf] = Position(rank: Double(rank) + 0.5, height: 0, group: result.membership[leaf])
        }
        for merge in result.merges {
            let left = data[merge.leftNode], right = data[merge.rightNode]
            data.append(Position(rank: (left.rank + right.rank) / 2, height: merge.distance,
                                 group: left.group == right.group ? left.group : 0))
        }
        return data
    }

    @MainActor
    func pngData() -> Data? {
        let content = self.padding(18)
            .frame(width: 1000, height: 500)
            .background(Color.white)
            .environment(\.colorScheme, .light)
        let renderer = ImageRenderer(content: content)
        renderer.scale = 2
        return renderer.cgImage.flatMap { NSBitmapImageRep(cgImage: $0).representation(using: .png, properties: [:]) }
    }

    var body: some View {
        let palette = Self.palette
        let order = leafOrder
        let layout = positions(order)
        let first = page * pageSize
        let last = min(first + pageSize, order.count)
        let peak = result.merges.map(\.distance).max() ?? 0
        let scale = peak > 0 ? peak : 1
        return VStack(alignment: .leading, spacing: 8) {
            Text(result.display.title ?? "Дендрограмма").font(.headline)
            Canvas { context, size in
                let chart = CGRect(x: 63, y: 13, width: max(1, size.width - 77), height: max(1, size.height - 57))
                func x(_ rank: Double) -> Double {
                    chart.minX + (rank - Double(first)) * chart.width / Double(max(1, last - first))
                }
                func y(_ height: Double) -> Double { chart.maxY - (height / scale) * chart.height }
                func line(_ a: CGPoint, _ b: CGPoint) -> Path {
                    Path { path in path.move(to: a); path.addLine(to: b) }
                }
                func color(_ group: Int) -> Color {
                    group == 0 ? .secondary : palette[(group - 1) % palette.count]
                }
                let ticks = peak == 0 ? [0.0] : (0...5).map { peak * (Double($0) / 5) }
                let style = FloatingPointFormatStyle<Double>.number.precision(.significantDigits(1...4))
                for tick in ticks {
                    let level = y(tick)
                    context.stroke(line(CGPoint(x: chart.minX, y: level), CGPoint(x: chart.maxX, y: level)),
                                   with: .color(.secondary.opacity(0.19)), lineWidth: 1)
                    let value = axis == .distance ? tick : result.similarity(at: tick)
                    context.draw(Text(value.formatted(style)).font(.caption2).foregroundStyle(.secondary),
                                 at: CGPoint(x: chart.minX - 8, y: level), anchor: .trailing)
                }
                var plot = context
                plot.clip(to: Path(chart.insetBy(dx: 0, dy: -1)))
                let cut = result.cutDistance.flatMap { $0 <= peak ? $0 : nil }
                for merge in result.merges {
                    let left = layout[merge.leftNode], right = layout[merge.rightNode]
                    let level = y(merge.distance), a = x(left.rank), b = x(right.rank)
                    for (child, position) in [(left, a), (right, b)] {
                        let lower = min(child.height, merge.distance)
                        let upper = max(child.height, merge.distance)
                        let split = cut.map { min(upper, max(lower, $0)) } ?? upper
                        plot.stroke(line(CGPoint(x: position, y: y(lower)), CGPoint(x: position, y: y(split))),
                                    with: .color(color(child.group)), lineWidth: 1.5)
                        if split < upper {
                            plot.stroke(line(CGPoint(x: position, y: y(split)), CGPoint(x: position, y: y(upper))),
                                        with: .color(.secondary), lineWidth: 1.5)
                        }
                    }
                    let group = merge.distance <= (cut ?? .infinity) ? layout[merge.id].group : 0
                    plot.stroke(line(CGPoint(x: a, y: level), CGPoint(x: b, y: level)),
                                with: .color(color(group)), lineWidth: 1.5)
                }
                if let cut {
                    let level = y(cut)
                    plot.stroke(line(CGPoint(x: chart.minX, y: level), CGPoint(x: chart.maxX, y: level)),
                                with: .color(.secondary.opacity(0.7)), style: StrokeStyle(lineWidth: 1, dash: [5, 4]))
                    let value = axis == .distance ? cut : result.similarity(at: cut)
                    let suffix = axis == .similarity ? " %" : ""
                    let caption = "Срез \(value.formatted(style))\(suffix)"
                    let labelY = max(chart.minY + 8, level - 10)
                    context.draw(Text(caption).font(.caption2).foregroundStyle(.secondary),
                                 at: CGPoint(x: chart.maxX - 4, y: labelY), anchor: .trailing)
                }
                let spacing = chart.width / Double(max(1, last - first))
                let jump = max(1, Int(ceil(27 / spacing)))
                for rank in stride(from: first, to: last, by: jump) {
                    let label = result.labels[order[rank]]
                    let limit = max(2, min(16, Int(spacing * Double(jump) / 6)))
                    let text = label.count > limit ? String(label.prefix(limit)) + "…" : label
                    context.draw(Text(text).font(.caption2).foregroundStyle(color(result.membership[order[rank]])),
                                 at: CGPoint(x: x(Double(rank) + 0.5), y: chart.maxY + 11))
                }
                let caption = axis == .distance ? "Расстояние" : "Сходство, %"
                context.draw(Text(caption).font(.caption).foregroundStyle(.secondary),
                             at: CGPoint(x: chart.minX, y: size.height - 7), anchor: .leading)
            }
            .accessibilityLabel("Дендрограмма")
            .accessibilityValue("\(result.labels.count) элементов · \(result.clusters.count) кластеров")
        }
    }
}
