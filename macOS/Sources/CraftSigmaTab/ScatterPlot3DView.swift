import AppKit
import SigmaCore
import simd
import SwiftUI
import UniformTypeIdentifiers

struct ScatterPlot3DView: View {
    @Environment(\.workspacePrintLayout) private var isPrinting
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
                    if plot.settings.modelPanel != nil, let footnote = plot.settings.footnote {
                        Text(footnote).font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Сохранить PNG", action: save)
                }
            }
            Canvas { context, size in draw(context, size: size, groups: groups) }
                .frame(height: (allowSave || isPrinting) ? 270 : 316)
                .accessibilityLabel(accessiblePlotName + " · " + plot.heading)
                .accessibilityValue(accessiblePlotValue(groups: groups.count))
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
            if (!allowSave || plot.settings.modelPanel == nil), let footnote = plot.settings.footnote {
                Text(footnote).font(.caption).foregroundStyle(.secondary)
            }
            if let issue { Text(issue).font(.caption).foregroundStyle(.red) }
        }
        .frame(maxWidth: 780, alignment: .leading)
    }

    private var accessiblePlotName: String {
        if let style = plot.settings.surfaceStyle { return style.wireframe ? "Каркас 3D" : "Поверхность 3D" }
        return "Точки 3D"
    }

    private func accessiblePlotValue(groups: Int) -> String {
        if let mesh = plot.mesh {
            let grid = "Сетка \(mesh.xs.count) на \(mesh.ys.count)"
            return plot.settings.modelPanel != nil ? grid : grid + ", \(plot.points.count) наблюдений"
        }
        return "\(plot.points.count) точек, \(groups) групп"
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
        if let colors = plot.settings.groupColors { return GraphSessionColor.color(colors[group]) ?? TimeSeriesFigure.color(group) }
        return plot.settings.color.flatMap(GraphSessionColor.color) ?? TimeSeriesFigure.color(group)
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
        if let symbols = plot.settings.groupSymbols { return symbols[group] }
        return plot.settings.symbol ?? ([1, 6, 4, 3, 5, 2][group % 6])
    }

    private func line(from a: CGPoint, to b: CGPoint) -> Path {
        Path { path in path.move(to: a); path.addLine(to: b) }
    }

    private func drawMarker(_ context: GraphicsContext, at center: CGPoint, color: Color, style: Int, radius: Double) {
        var outline = Path(), fill = Path()
        GraphSessionSymbol.append(style, center: center, radius: radius, outline: &outline, fill: &fill)
        context.fill(fill, with: .color(color))
        context.stroke(outline, with: .color(color), lineWidth: 1.3)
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

        if let mesh = plot.mesh, let style = settings.surfaceStyle {
            drawSurface(context, mesh: mesh, style: style, camera: camera, screen: screen)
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
        let fittedTitleOffsets = [CGPoint(x: 0, y: 26), CGPoint(x: 28, y: 31), CGPoint(x: -39, y: 0)]
        for (index, axis) in settings.axes.enumerated() {
            let origin = origins[index]
            let offset = labelOffsets[index]
            context.stroke(edge(index, origin), with: .color(.primary.opacity(0.63)), lineWidth: 0.85)
            let ticks = axis.displayedTicks
            for (tick, label) in zip(ticks, distinctPlotLabels(ticks)) {
                var coordinate = origin
                coordinate[index] = axis.position(tick)
                let point = screen(coordinate)
                let outward = CGPoint(x: point.x + offset.x * 0.22, y: point.y + offset.y * 0.22)
                context.stroke(line(from: point, to: outward), with: .color(.secondary), lineWidth: 0.7)
                let labelPoint = CGPoint(x: point.x + offset.x * 0.65, y: point.y + offset.y * 0.65)
                context.draw(Text(label).font(.caption2.monospacedDigit()), at: labelPoint,
                             anchor: index == 2 ? .trailing : .center)
            }
            var middle = origin
            middle[index] = 0.5
            let point = screen(middle)
            let titleOffset = settings.modelPanel == nil
                ? CGPoint(x: offset.x * 1.6, y: offset.y * 1.6) : fittedTitleOffsets[index]
            context.draw(Text(axis.label).font(.caption.bold()),
                         at: CGPoint(x: point.x + titleOffset.x, y: point.y + titleOffset.y),
                         anchor: index == 2 ? .trailing : .center)
        }
    }

    private struct SurfaceFace {
        let corners: [SIMD3<Double>]
        let depth: Double
        let normal: SIMD3<Double>
        let center: SIMD3<Double>
    }

    private func renderingAxis(_ nodes: [Double], wireframe: Bool) -> [Double] {
        // shortcut: downsample dense display meshes until the renderer supports level-of-detail wireframes.
        if nodes.count > 128 {
            let step = Int(ceil(Double(nodes.count - 1) / 127))
            return stride(from: 0, to: nodes.count - 1, by: step).map { nodes[$0] } + [nodes.last!]
        }
        if wireframe { return nodes }
        let subdivisions = max(1, 60 / (nodes.count - 1))
        return zip(nodes, nodes.dropFirst()).flatMap { low, high in
            (0..<subdivisions).map { low + (high - low) * Double($0) / Double(subdivisions) }
        } + [nodes.last!]
    }

    private func drawSurface(_ context: GraphicsContext, mesh: FittedGraphMesh, style: ScatterPlot3D.SurfaceStyle,
                             camera: ScatterPlot3D.Camera, screen: (SIMD3<Double>) -> CGPoint) {
        let xs = renderingAxis(mesh.xs, wireframe: style.wireframe)
        let ys = renderingAxis(mesh.ys, wireframe: style.wireframe)
        let points = ys.map { y in
            xs.map { x -> SIMD3<Double>? in
                guard let value = mesh.value(x: x, y: y) else { return nil }
                let p = plot.unit(SIMD3(x, y, value))
                return p.x.isFinite && p.y.isFinite && p.z.isFinite ? p : nil
            }
        }
        var faces: [SurfaceFace] = []
        for row in 0..<(ys.count - 1) {
            for col in 0..<(xs.count - 1) {
                guard let a = points[row][col], let b = points[row][col + 1],
                      let c = points[row + 1][col], let d = points[row + 1][col + 1],
                      (0...1).contains((a.x + d.x) / 2), (0...1).contains((a.y + d.y) / 2),
                      (0...1).contains((a.z + b.z + c.z + d.z) / 4) else { continue }
                let corners = [a, b, d, c].map { simd_clamp($0, .zero, SIMD3(repeating: 1)) }
                let center = camera.world((a + b + c + d) / 4)
                let normal = SurfaceLighting.normal(a: camera.world(a), b: camera.world(b),
                                                    c: camera.world(c), d: camera.world(d))
                faces.append(SurfaceFace(corners: corners, depth: simd_dot(center, camera.view),
                                         normal: normal, center: center))
            }
        }
        let surfaceColor = style.color.flatMap(GraphSessionColor.color)
        let fillColor = surfaceColor ?? Color(red: 0.26, green: 0.58, blue: 0.29)
        let material = NSColor(fillColor).usingColorSpace(.deviceRGB) ?? NSColor.systemGreen
        let base = SIMD3(Double(material.redComponent), Double(material.greenComponent), Double(material.blueComponent))
        let wire = style.edgeColor.flatMap(GraphSessionColor.color) ?? Color.workspaceAccent
        let wireFill = surfaceColor ?? Color(nsColor: .controlBackgroundColor)
        let custom = style.lights.sorted { $0.key < $1.key }.compactMap { _, light -> SurfaceLighting.Light? in
            guard light.visible,
                  [light.position.x, light.position.y, light.position.z].allSatisfy(\.isFinite) else { return nil }
            // Minitab 22.6 stores light 18 as neutral #515151 in SURFACEPLOT LightStates.
            if light.color == 18 {
                return SurfaceLighting.Light(position: light.position, color: SIMD3(repeating: 81.0 / 255))
            }
            let tint = light.color.flatMap(GraphSessionColor.color) ?? .white
            let color = NSColor(tint).usingColorSpace(.deviceRGB) ?? .white
            let rgb = SIMD3(Double(color.redComponent), Double(color.greenComponent), Double(color.blueComponent))
            return SurfaceLighting.Light(position: light.position, color: rgb)
        }
        let lights = style.lights.isEmpty
            ? [SurfaceLighting.Light(position: simd_normalize(SIMD3<Double>(-0.65, -0.7, 1)) * 4,
                                     color: SIMD3(repeating: 1))]
            : custom
        for face in faces.sorted(by: { $0.depth < $1.depth }) {
            var path = Path()
            path.addLines(face.corners.map(screen))
            path.closeSubpath()
            if style.wireframe {
                context.fill(path, with: .color(wireFill))
                context.stroke(path, with: .color(wire), lineWidth: min(style.edgeWidth, 100))
            } else {
                let rgb = SurfaceLighting.shade(center: face.center, normal: face.normal, eye: camera.eye,
                                                base: base, brightness: style.brightness, lights: lights)
                let tint = Color(red: rgb.x, green: rgb.y, blue: rgb.z)
                context.fill(path, with: .color(tint))
                context.stroke(path, with: .color(tint), lineWidth: 0.55)
            }
        }
    }

    @MainActor private func save() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        panel.nameFieldStringValue = plot.plotTitle + ".png"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            guard let png = Self.png(plot, rotation: rotation) else {
                throw SigmaError.invalid("Не удалось сохранить трёхмерный график.")
            }
            try png.write(to: url, options: .atomic)
            issue = nil
        } catch { issue = error.localizedDescription }
    }

    @MainActor private static func png(_ plot: ScatterPlot3D, rotation: SIMD3<Double> = .zero) -> Data? {
        TimeSeriesFigure.pngData(title: plot.plotTitle,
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

struct SurfaceLighting {
    struct Light {
        let position: SIMD3<Double>
        let color: SIMD3<Double>
    }

    static func normal(a: SIMD3<Double>, b: SIMD3<Double>, c: SIMD3<Double>, d: SIMD3<Double>) -> SIMD3<Double> {
        let perpendicular = simd_cross(b - c, d - a)
        let length = simd_length(perpendicular)
        guard length > 0, length.isFinite else { return SIMD3(0, 0, 1) }
        return perpendicular / length
    }

    static func shade(center: SIMD3<Double>, normal: SIMD3<Double>, eye: SIMD3<Double>,
                      base: SIMD3<Double>, brightness: Int, lights: [Light]) -> SIMD3<Double> {
        let normalLength = simd_length(normal)
        var facing: SIMD3<Double> = normalLength > 0 && normalLength.isFinite
            ? normal / normalLength : SIMD3(0, 0, 1)
        let toEye = eye - center
        let eyeLength = simd_length(toEye)
        let view: SIMD3<Double>? = eyeLength > 0 && eyeLength.isFinite ? toEye / eyeLength : nil
        if let view, simd_dot(facing, view) < 0 { facing = -facing }
        var diffuse = SIMD3<Double>.zero
        var specular = SIMD3<Double>.zero
        for light in lights {
            let toLight = light.position - center
            let distance = simd_length(toLight)
            guard distance > 0, distance.isFinite else { continue }
            let direction = toLight / distance
            let lambert = max(0, simd_dot(facing, direction))
            guard lambert > 0 else { continue }
            diffuse += light.color * lambert
            if let view {
                let halfVector = direction + view
                let halfLength = simd_length(halfVector)
                if halfLength > 0, halfLength.isFinite {
                    let highlight = pow(max(0, simd_dot(facing, halfVector / halfLength)), 10)
                    specular += light.color * highlight
                }
            }
        }
        let level = min(1, max(0, Double(brightness) / 100))
        let illumination = diffuse * level
        let diffuseColor = base * (SIMD3<Double>(repeating: 0.34) + illumination * 1.2)
        let reflection = illumination * 0.17 + specular * (level * 1.2)
        let rgb = diffuseColor + reflection
        return simd_clamp(rgb, .zero, SIMD3<Double>(repeating: 1))
    }
}
