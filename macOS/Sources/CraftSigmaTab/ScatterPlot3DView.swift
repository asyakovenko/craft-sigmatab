import AppKit
import SigmaCore
import SwiftUI
import UniformTypeIdentifiers

struct ScatterPlot3DView: View {
    let plot: ScatterPlot3D
    var allowSave = true
    var exportRotation = SIMD3<Double>.zero
    @State private var rotation = SIMD3<Double>.zero
    @State private var dragStart: SIMD3<Double>?
    @State private var issue: String?

    private var activeRotation: SIMD3<Double> { allowSave ? rotation : exportRotation }

    var body: some View {
        let groups = Array(Set(plot.points.map(\.group))).sorted(by: groupPrecedes)
        VStack(alignment: .leading, spacing: 8) {
            if let title = plot.settings.title, !title.isEmpty { Text(title).font(.subheadline.bold()) }
            if let subtitle = plot.settings.subtitle { Text(subtitle).font(.callout).foregroundStyle(.secondary) }
            if allowSave {
                HStack {
                    Menu("Поворот") {
                        ForEach(0..<3, id: \.self) { axis in
                            let name = ["X", "Y", "Z"][axis]
                            Button("Вокруг \(name) на 15°") { rotation[axis] += .pi / 12 }
                            Button("Вокруг \(name) на −15°") { rotation[axis] -= .pi / 12 }
                        }
                        Divider()
                        Button("Исходный вид") { rotation = .zero }
                    }
                    .fixedSize()
                    Spacer()
                    Button("Сохранить PNG", action: save)
                }
            }
            Canvas { context, size in draw(context, size: size, groups: groups) }
                .frame(height: 316)
                .accessibilityLabel("Точки 3D · " + plot.heading)
                .accessibilityValue("\(plot.points.count) точек, \(groups.count) групп")
                .gesture(DragGesture(minimumDistance: 2).onChanged { drag in
                    guard allowSave else { return }
                    let start = dragStart ?? rotation
                    dragStart = start
                    rotation.z = start.z - drag.translation.width * 0.012
                    rotation.y = start.y + drag.translation.height * 0.012
                }.onEnded { _ in dragStart = nil })
            if plot.settings.legend, !plot.groups.isEmpty {
                Text(plot.groups.joined(separator: " · ")).font(.caption.bold())
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 100), alignment: .leading)], alignment: .leading) {
                    ForEach(Array(groups.enumerated()), id: \.offset) { index, group in
                        HStack(spacing: 4) {
                            Canvas { context, _ in
                                let center = CGPoint(x: 6, y: 6)
                                if plot.settings.symbols {
                                    drawMarker(context, at: center, color: symbolColor(index), style: markerStyle(index), radius: 4)
                                } else {
                                    context.stroke(line(from: CGPoint(x: 2, y: 6), to: CGPoint(x: 10, y: 6)),
                                                   with: .color(projectionColor(index)), style: projectionStroke)
                                }
                            }
                            .frame(width: 12, height: 12)
                            .accessibilityHidden(true)
                            Text(group.map(\.text).joined(separator: " · ")).font(.caption)
                        }
                    }
                }
            }
            if let footnote = plot.settings.footnote { Text(footnote).font(.caption).foregroundStyle(.secondary) }
            if let issue { Text(issue).font(.caption).foregroundStyle(.red) }
        }
        .frame(maxWidth: 780, alignment: .leading)
    }

    private func groupPrecedes(_ lhs: [Cell], _ rhs: [Cell]) -> Bool {
        for (a, b) in zip(lhs, rhs) where a != b {
            if let x = a.number, let y = b.number { return x < y }
            if a == .missing { return false }
            if b == .missing { return true }
            return a.text.localizedStandardCompare(b.text) == .orderedAscending
        }
        return false
    }

    private func symbolColor(_ group: Int) -> Color {
        plot.settings.color.flatMap(GraphSessionColor.color) ?? TimeSeriesFigure.color(group)
    }

    private func projectionColor(_ group: Int) -> Color {
        plot.settings.projectionColor.flatMap(GraphSessionColor.color) ?? symbolColor(group).opacity(0.74)
    }

    private var projectionStroke: StrokeStyle {
        let type = plot.settings.projectionType ?? 1
        let dash: [CGFloat] = type < 2 ? [] : (type.isMultiple(of: 2) ? [5, 3] : [1, 2])
        return StrokeStyle(lineWidth: plot.settings.projectionWidth ?? 1, dash: dash)
    }

    private func markerStyle(_ group: Int) -> Int {
        plot.settings.symbol ?? ([1, 6, 4, 3, 5, 2][group % 6])
    }

    private func line(from a: CGPoint, to b: CGPoint) -> Path {
        Path { path in path.move(to: a); path.addLine(to: b) }
    }

    private func drawMarker(_ context: GraphicsContext, at center: CGPoint, color: Color, style: Int, radius: Double) {
        let circle = CGRect(x: center.x - radius, y: center.y - radius, width: 2 * radius, height: 2 * radius)
        let fill = GraphicsContext.Shading.color(color)
        switch style {
        case 0: break
        case 2, 7: context.stroke(Path(ellipseIn: circle), with: fill, lineWidth: 1.3)
        case 3, 8: context.fill(Path(circle), with: fill)
        case 4, 5, 6:
            let count = style == 4 ? 4 : 3
            let offset = style == 5 ? Double.pi / 2 : -.pi / 2
            let vertices = (0..<count).map { index -> CGPoint in
                let angle = offset + 2 * .pi * Double(index) / Double(count)
                return CGPoint(x: center.x + radius * cos(angle), y: center.y + radius * sin(angle))
            }
            var path = Path()
            path.addLines(vertices)
            path.closeSubpath()
            context.fill(path, with: fill)
        default: context.fill(Path(ellipseIn: circle), with: fill)
        }
    }

    private struct PlottedPoint {
        let unit: SIMD3<Double>
        let depth: Double
        let group: Int
        let base: Double?
    }

    private func draw(_ context: GraphicsContext, size: CGSize, groups: [[Cell]]) {
        let settings = plot.settings
        let camera = ScatterPlot3D.Camera(settings: settings, rotation: activeRotation)
        let region = settings.dataRegion ?? SIMD4(0.07, 0.93, 0.06, 0.97)
        let rect = CGRect(x: size.width * region.x, y: size.height * (1 - region.w),
                          width: size.width * (region.y - region.x), height: size.height * (region.w - region.z))
        let scale = min(rect.width / camera.field.x, rect.height / camera.field.y)
        let center = CGPoint(x: rect.midX, y: rect.midY - 6)
        func screen(_ unit: SIMD3<Double>) -> CGPoint {
            let projected = camera.project(unit)
            return CGPoint(x: center.x + projected.x * scale, y: center.y - projected.y * scale)
        }
        func edge(_ axis: Int, _ fixed: SIMD3<Double>) -> Path {
            var start = fixed, end = fixed
            start[axis] = 0
            end[axis] = 1
            return line(from: screen(start), to: screen(end))
        }

        let back = SIMD3<Double>(camera.view.x > 0 ? 0 : 1, camera.view.y > 0 ? 0 : 1, camera.view.z > 0 ? 0 : 1)
        for face in 0..<3 {
            let a = (face + 1) % 3, b = (face + 2) % 3
            for side in 0...1 {
                let isBack = Double(side) == back[face]
                guard settings.box == 2 || settings.box == 1 && isBack else { continue }
                var corner = SIMD3<Double>.zero
                corner[face] = Double(side)
                let tone = Color.primary.opacity(isBack ? 0.32 : 0.16)
                for axis in [a, b] {
                    let across = axis == a ? b : a
                    corner[across] = 0
                    context.stroke(edge(axis, corner), with: .color(tone), lineWidth: 0.8)
                    corner[across] = 1
                    context.stroke(edge(axis, corner), with: .color(tone), lineWidth: 0.8)
                    if isBack, settings.axes[across].grid {
                        for tick in settings.axes[across].displayedTicks {
                            corner[across] = settings.axes[across].position(tick)
                            context.stroke(edge(axis, corner), with: .color(.primary.opacity(0.09)), lineWidth: 0.7)
                        }
                    }
                    if isBack {
                        for reference in settings.axes[across].references {
                            corner[across] = settings.axes[across].position(reference)
                            guard (0...1).contains(corner[across]) else { continue }
                            context.stroke(edge(axis, corner), with: .color(.orange),
                                           style: StrokeStyle(lineWidth: 0.9, dash: [4, 3]))
                        }
                    }
                }
            }
        }

        let indices = Dictionary(uniqueKeysWithValues: groups.enumerated().map { ($1, $0) })
        let points = plot.points.compactMap { point -> PlottedPoint? in
            var unit = plot.unit(point.values)
            guard (0...1).contains(unit.x), (0...1).contains(unit.y), (0...1).contains(unit.z) else { return nil }
            if settings.jitter != .zero {
                for axis in 0..<3 {
                    var value = UInt64(point.row * 3 + axis) &+ settings.jitterSeed
                    value = (value ^ (value >> 30)) &* 0xbf58476d1ce4e5b9
                    value = (value ^ (value >> 27)) &* 0x94d049bb133111eb
                    let fraction = Double((value ^ (value >> 31)) >> 11) / 9_007_199_254_740_992.0
                    unit[axis] = min(1, max(0, unit[axis] + (2 * fraction - 1) * settings.jitter[axis]))
                }
            }
            return PlottedPoint(unit: unit, depth: camera.project(unit).z,
                                group: indices[point.group] ?? 0, base: point.base)
        }.sorted { $0.depth < $1.depth }
        let direction = settings.direction - 1
        if settings.projects, settings.projectionType != 0 {
            for point in points {
                guard let base = point.base else { continue }
                var target = point.unit
                target[direction] = min(1, max(0, settings.axes[direction].position(base)))
                context.stroke(line(from: screen(point.unit), to: screen(target)),
                               with: .color(projectionColor(point.group)), style: projectionStroke)
            }
        }
        if settings.symbols {
            let radius = (settings.symbolSize ?? 1) * 3.5
            for point in points {
                drawMarker(context, at: screen(point.unit), color: symbolColor(point.group),
                           style: markerStyle(point.group), radius: radius)
            }
        }

        let origins = [SIMD3<Double>(0, 0, 0), SIMD3(1, 0, 0), SIMD3(0, 0, 0)]
        let labelOffsets = [CGPoint(x: 0, y: 15), CGPoint(x: 18, y: 9), CGPoint(x: -22, y: 0)]
        for (index, axis) in settings.axes.enumerated() {
            let origin = origins[index]
            let offset = labelOffsets[index]
            context.stroke(edge(index, origin), with: .color(.primary.opacity(0.63)), lineWidth: 0.85)
            for tick in axis.displayedTicks {
                var coordinate = origin
                coordinate[index] = axis.position(tick)
                let point = screen(coordinate)
                let outward = CGPoint(x: point.x + offset.x * 0.22, y: point.y + offset.y * 0.22)
                context.stroke(line(from: point, to: outward), with: .color(.secondary), lineWidth: 0.7)
                let label = tick.formatted(.number.grouping(.never).precision(.significantDigits(1...5)))
                let labelPoint = CGPoint(x: point.x + offset.x * 0.65, y: point.y + offset.y * 0.65)
                context.draw(Text(label).font(.caption2.monospacedDigit()), at: labelPoint,
                             anchor: index == 2 ? .trailing : .center)
            }
            var middle = origin
            middle[index] = 0.5
            let point = screen(middle)
            context.draw(Text(axis.label).font(.caption.bold()),
                         at: CGPoint(x: point.x + offset.x * 1.6, y: point.y + offset.y * 1.6),
                         anchor: index == 2 ? .trailing : .center)
        }
    }

    @MainActor private func save() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        panel.nameFieldStringValue = "3D Scatterplot.png"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            guard let png = Self.png(plot, rotation: rotation) else {
                throw SigmaError.invalid("Не удалось сформировать трёхмерную диаграмму.")
            }
            try png.write(to: url, options: .atomic)
            issue = nil
        } catch { issue = error.localizedDescription }
    }

    @MainActor private static func png(_ plot: ScatterPlot3D, rotation: SIMD3<Double> = .zero) -> Data? {
        TimeSeriesFigure.pngData(title: ScatterPlot3D.title,
                                 content: ScatterPlot3DView(plot: plot, allowSave: false, exportRotation: rotation))
    }

    @MainActor static func save(_ plots: [ScatterPlot3D], path: String, beside project: URL?) throws -> Int {
        let url = SessionGraphFile.url(for: path, beside: project)
        let destinations = plots.indices.map { index in
            plots.count == 1 ? url : url.deletingLastPathComponent().appendingPathComponent(
                String(url.deletingPathExtension().lastPathComponent.prefix(5)) + String(format: "%03d.png", index + 1))
        }
        try SessionGraphFile.write(to: destinations) { png(plots[$0]) }
        return destinations.count
    }
}
