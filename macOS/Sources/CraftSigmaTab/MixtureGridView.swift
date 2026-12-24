import SigmaCore
import SwiftUI

struct MixtureGridView: View {
    let plot: MixtureGrid.Plot
    var overlayLayers: [MixtureGrid.Plot] = []
    @State private var selected: Int?
    @State private var rotation = SIMD3<Double>.zero
    @State private var dragStart: SIMD3<Double>?

    private var settings: MixtureGrid.Settings { plot.settings }
    private var levels: [Double] { settings.levels }
    private var isSurface: Bool { settings.kind == .surface }
    private var isOverlay: Bool { !overlayLayers.isEmpty }
    private var isSimplex: Bool { settings.kind == .simplex }
    private let overlayColors: [Color] = [.blue, .orange, .purple, .teal, .pink, .indigo, .brown, .mint, .red, .green]

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            if (!isOverlay && !isSimplex) || settings.title != nil {
                HStack {
                    Text(settings.title ?? settings.response).font(.headline)
                    Spacer()
                    if isSurface, rotation != .zero {
                        Button("Восстановить ракурс") { rotation = .zero }
                    }
                }
            }
            if !settings.fixed.isEmpty {
                Text(settings.fixed.joined(separator: " · ")).font(.caption).foregroundStyle(.secondary)
            }
            if isSurface { surfaceCanvas } else { contourCanvas }
            if !isSurface {
                if isOverlay { overlayLegend }
                else if isSimplex { simplexLegend }
                else { legend }
                if let selected, plot.points.indices.contains(selected) {
                    Text(details(selected)).font(.caption.monospacedDigit())
                }
            }
        }
        .frame(maxWidth: 800, alignment: .leading)
    }

    private var contourCanvas: some View {
        GeometryReader { geometry in
            Canvas { ctx, size in drawContour(ctx, size: size) }
                .accessibilityLabel(isOverlay || isSimplex ? settings.kind.title : "Изолинии · " + settings.response)
                .accessibilityValue(settings.names.joined(separator: ", "))
                .gesture(SpatialTapGesture().onEnded { event in
                    let frame = plotFrame(geometry.size)
                    let point = event.location
                    guard frame.contains(point) else { selected = nil; return }
                    let x = (point.x - frame.minX) / frame.width
                    let y = (frame.maxY - point.y) / frame.height
                    if settings.ternary, x < y / 2 || x > 1 - y / 2 { selected = nil; return }
                    selected = plot.points.indices.min {
                        squaredDistance(plot.points[$0], x, y) < squaredDistance(plot.points[$1], x, y)
                    }
                })
        }.frame(height: 255)
    }

    private var surfaceCanvas: some View {
        Canvas { ctx, size in drawSurface(ctx, size: size) }
            .frame(height: 295)
            .accessibilityLabel("Поверхность 3D · " + settings.response)
            .accessibilityValue(settings.names.joined(separator: ", "))
            .gesture(DragGesture(minimumDistance: 2).onChanged { drag in
                let start = dragStart ?? rotation
                dragStart = start
                rotation.z = start.z - drag.translation.width * 0.012
                rotation.y = start.y + drag.translation.height * 0.012
            }.onEnded { _ in dragStart = nil })
    }

    private var legend: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 85), alignment: .leading)], alignment: .leading, spacing: 4) {
            ForEach(0...levels.count, id: \.self) { band in
                HStack(spacing: 4) {
                    RoundedRectangle(cornerRadius: 2).fill(color(band)).frame(width: 11, height: 8)
                    Text(bandLabel(band)).font(.caption2.monospacedDigit())
                }
            }
        }
    }

    private var simplexLegend: some View {
        let legend = Set(plot.points.map { marker($0.sample?.type) }).sorted()
        return HStack(spacing: 15) {
            ForEach(legend, id: \.self) { item in
                Label(item.label, systemImage: item.symbol)
                    .foregroundStyle(item.color)
            }
            if legend.isEmpty { Text("В этом срезе нет опытов").foregroundStyle(.secondary) }
        }.font(.caption2)
    }

    private enum DesignMarker: Int, Comparable, Hashable {
        case vertex, center, axial, test

        static func < (a: Self, b: Self) -> Bool { a.rawValue < b.rawValue }

        var label: String {
            switch self {
            case .vertex: "Вершина"
            case .center: "Центр"
            case .axial: "Осевая точка"
            case .test: "Опыт"
            }
        }

        var symbol: String {
            switch self {
            case .vertex: "square.fill"
            case .center: "diamond.fill"
            case .axial: "triangle.fill"
            case .test: "circle.fill"
            }
        }

        var color: Color {
            switch self {
            case .vertex: .teal
            case .center: .purple
            case .axial: .orange
            case .test: .blue
            }
        }
    }

    private func marker(_ type: Int?) -> DesignMarker {
        switch type {
        case 1: .vertex
        case 0: .center
        case -1: .axial
        default: .test
        }
    }

    private var overlayLegend: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Светлая область соответствует всем пределам").font(.caption)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 140), alignment: .leading)], alignment: .leading) {
                ForEach(overlayLayers.indices, id: \.self) { i in
                    let layer = overlayLayers[i].settings
                    HStack(spacing: 5) {
                        Circle().fill(overlayColors[i]).frame(width: 8, height: 8)
                        Text(layer.response + " " + format(layer.levels[0]) + " – " + format(layer.levels[1]))
                    }.font(.caption.monospacedDigit())
                }
            }
        }
    }

    private func color(_ band: Int) -> Color {
        GraphColorGradient.ascending.color(at: Double(band) / Double(levels.count))
    }

    private func format(_ value: Double) -> String {
        value.formatted(.number.grouping(.never).precision(.significantDigits(1...5)))
    }

    private func bandLabel(_ band: Int) -> String {
        if band == 0 { return "< " + format(levels[0]) }
        if band == levels.count { return "≥ " + format(levels[band - 1]) }
        return format(levels[band - 1]) + " – " + format(levels[band])
    }

    private func details(_ index: Int) -> String {
        let point = plot.points[index]
        let fractions = settings.ternary ? [point.x, point.y, max(0, 1 - point.x - point.y)] : [point.x, point.y]
        let values = settings.names.indices.map { i in
            let value = settings.minima[i] + fractions[i] * (settings.maxima[i] - settings.minima[i])
            return settings.names[i] + " = " + format(value)
        }
        let region = point.inside ? "" : " · Вне области эксперимента"
        if let sample = point.sample {
            let rows = sample.rows.prefix(12).map(String.init).joined(separator: ", ")
            let continuation = sample.rows.count > 12 ? "… (\(sample.rows.count))" : ""
            return (values + [marker(sample.type).label, (sample.rows.count == 1 ? "Строка " : "Строки ") + rows + continuation])
                .joined(separator: " · ") + region
        }
        let responses = (isOverlay ? overlayLayers : [plot]).map { layer in
            layer.settings.response + " = " + format(layer.points[index].z)
        }
        return (values + responses).joined(separator: " · ") + region
    }

    private func squaredDistance(_ point: MixtureGrid.Point, _ x: Double, _ y: Double) -> Double {
        let mapped = plot.project(x: point.x, y: point.y)
        return (mapped.x - x) * (mapped.x - x) + (mapped.y - y) * (mapped.y - y)
    }

    private func plotFrame(_ size: CGSize) -> CGRect {
        if settings.ternary {
            let width = max(1, min(size.width - 85, (size.height - 65) * 2 / sqrt(3)))
            let height = width * sqrt(3) / 2
            return CGRect(x: (size.width - width) / 2, y: 25, width: width, height: height)
        }
        return CGRect(x: 72, y: 12, width: max(1, size.width - 97), height: max(1, size.height - 62))
    }

    private func drawContour(_ ctx: GraphicsContext, size: CGSize) {
        let rect = plotFrame(size)
        func screen(_ x: Double, _ y: Double) -> CGPoint {
            let coordinate = plot.project(x: x, y: y)
            return CGPoint(x: rect.minX + coordinate.x * rect.width, y: rect.maxY - coordinate.y * rect.height)
        }
        let outline = settings.ternary ? [SIMD2(1.0, 0.0), SIMD2(0, 1), .zero] : [.zero, SIMD2(1, 0), SIMD2(1, 1), SIMD2(0, 1)]
        if isOverlay {
            let shell = outline.map { screen($0.x, $0.y) }
            drawOverlay(ctx, shell: polygonPath(shell), screen: screen)
        } else if !isSimplex {
            let vertices = plot.points.map { ContourMeshVertex(x: $0.x, y: $0.y, z: $0.z) }
            var bands = Array(repeating: Path(), count: levels.count + 1)
            for face in plot.triangles {
                let polygon = [vertices[face.x], vertices[face.y], vertices[face.z]]
                let range = [polygon[0].z, polygon[1].z, polygon[2].z]
                let lower = levels.count { $0 <= (range.min() ?? 0) }
                let upper = levels.count { $0 <= (range.max() ?? 0) }
                for band in lower...upper {
                    var section = polygon
                    if band > 0 { section = ContourMeshVertex.clip(section, at: levels[band-1], keepingAbove: true) }
                    if band < levels.count { section = ContourMeshVertex.clip(section, at: levels[band], keepingAbove: false) }
                    guard section.count >= 3 else { continue }
                    bands[band].addPath(polygonPath(section.map { screen($0.x, $0.y) }))
                }
            }
            for i in bands.indices { ctx.fill(bands[i], with: .color(color(i)), style: FillStyle(antialiased: false)) }
        }
        ctx.stroke(polygonPath(outline.map { screen($0.x, $0.y) }), with: .color(.secondary), lineWidth: 1)
        if settings.ternary {
            drawTernaryAxes(ctx, screen: screen)
        } else {
            drawProcessAxes(ctx, frame: rect)
        }
        if settings.ternary, plot.boundary.count >= 3 {
            let border = polygonPath(plot.boundary.map { screen($0.x, $0.y) })
            ctx.stroke(border, with: .color(.white.opacity(0.87)), lineWidth: 3)
            ctx.stroke(border, with: .color(.primary.opacity(0.82)), lineWidth: 1.25)
        }
        if isSimplex || !plot.samples.isEmpty {
            for point in (isSimplex ? plot.points : plot.samples) {
                let center = screen(point.x, point.y)
                let style = marker(point.sample?.type)
                let box = CGRect(x: center.x - 4, y: center.y - 4, width: 8, height: 8)
                let shape: Path
                switch style {
                case .vertex: shape = Path(box)
                case .center: shape = polygonPath([CGPoint(x: center.x, y: box.minY), CGPoint(x: box.maxX, y: center.y),
                                                   CGPoint(x: center.x, y: box.maxY), CGPoint(x: box.minX, y: center.y)])
                case .axial: shape = polygonPath([CGPoint(x: center.x, y: box.minY), CGPoint(x: box.maxX, y: box.maxY),
                                                  CGPoint(x: box.minX, y: box.maxY)])
                case .test: shape = Path(ellipseIn: box)
                }
                if !isSimplex { ctx.stroke(shape, with: .color(.white), lineWidth: 3) }
                ctx.fill(shape, with: .color(style.color))
                if let label = point.sample?.label {
                    ctx.draw(Text(label).font(.caption2.monospacedDigit()),
                             at: CGPoint(x: center.x + 6, y: center.y - 7), anchor: .bottomLeading)
                }
            }
        }
        if let selected, plot.points.indices.contains(selected) {
            let sample = plot.points[selected]
            let point = screen(sample.x, sample.y)
            let dot = Path(ellipseIn: CGRect(x: point.x-3.5, y: point.y-3.5, width: 7, height: 7))
            ctx.fill(dot, with: .color(.white))
            ctx.stroke(dot, with: .color(.black), lineWidth: 1.4)
        }
    }

    private func drawOverlay(_ ctx: GraphicsContext, shell: Path, screen: (Double, Double) -> CGPoint) {
        ctx.fill(shell, with: .color(.white))
        let faces = plot.triangles
        var excluded = Path()
        var contours: [(Path, Color, Bool)] = []
        for (i, layer) in overlayLayers.enumerated() {
            let bounds = layer.settings.levels
            let vertices = layer.points.map { ContourMeshVertex(x: $0.x, y: $0.y, z: $0.z) }
            var lines = [Path(), Path()]
            for face in faces {
                let triangle = [vertices[face.x], vertices[face.y], vertices[face.z]]
                for (j, bound) in bounds.enumerated() {
                    let upper = j == 1
                    if triangle.contains(where: { upper ? $0.z > bound : $0.z < bound }) {
                        let clipped = ContourMeshVertex.clip(triangle, at: bound, keepingAbove: upper)
                        if clipped.count >= 3 { excluded.addPath(polygonPath(clipped.map { screen($0.x, $0.y) })) }
                    }
                    let hits = triangle.indices.compactMap { index -> CGPoint? in
                        let a = triangle[index], b = triangle[(index + 1) % 3]
                        guard (a.z < bound) != (b.z < bound) else { return nil }
                        let vertex = a.crossing(b, at: bound)
                        return screen(vertex.x, vertex.y)
                    }
                    if hits.count == 2 { lines[j].addLines(hits) }
                }
            }
            for j in lines.indices { contours.append((lines[j], overlayColors[i], j == 1)) }
        }
        ctx.fill(excluded, with: .color(Color(white: 0.82)), style: FillStyle(antialiased: false))
        for (path, color, upper) in contours {
            ctx.stroke(path, with: .color(color), style: StrokeStyle(lineWidth: 1.5, dash: upper ? [5, 3] : []))
        }
    }

    private func drawProcessAxes(_ ctx: GraphicsContext, frame: CGRect) {
        for i in 0...4 {
            let frac = Double(i) / 4
            let x = settings.minima[0] + frac * (settings.maxima[0] - settings.minima[0])
            let y = settings.minima[1] + frac * (settings.maxima[1] - settings.minima[1])
            ctx.draw(Text(format(x)).font(.caption2), at: CGPoint(x: frame.minX + frac * frame.width, y: frame.maxY + 10))
            ctx.draw(Text(format(y)).font(.caption2), at: CGPoint(x: frame.minX - 8, y: frame.maxY - frac * frame.height), anchor: .trailing)
        }
        ctx.draw(Text(settings.names[0]).font(.caption.bold()), at: CGPoint(x: frame.midX, y: frame.maxY + 29))
        ctx.draw(Text(settings.names[1]).font(.caption.bold()), at: CGPoint(x: frame.minX - 9, y: frame.minY - 6), anchor: .trailing)
    }

    private func drawTernaryAxes(_ ctx: GraphicsContext, screen: (Double, Double) -> CGPoint) {
        let labels = [screen(1, 0), screen(0, 1), screen(0, 0)]
        for (i, point) in labels.enumerated() {
            let text = settings.names[i] + " " + format(settings.maxima[i])
            ctx.draw(Text(text).font(.caption.bold()), at: CGPoint(x: point.x, y: point.y + (i == 2 ? -13 : 28)))
        }
        let spacing = max(settings.gridLines ?? 0.2, 0.05)
        let ticks = Int(1 / spacing)
        let labelEvery = Int(ceil(0.18 / spacing))
        for tick in 1...ticks {
            let s = spacing * Double(tick)
            guard s < 0.999999 else { break }
            let paths = [[screen(s, 0), screen(s, 1 - s)],
                         [screen(0, s), screen(1 - s, s)],
                         [screen(0, 1 - s), screen(1 - s, 0)]]
            if settings.gridLines != nil {
                for points in paths {
                    ctx.stroke(Path { $0.addLines(points) }, with: .color(isOverlay || isSimplex ? .gray.opacity(0.35) : .white.opacity(0.48)),
                               style: StrokeStyle(lineWidth: 0.7, dash: [3, 2]))
                }
            }
            if tick.isMultiple(of: labelEvery) {
                let marks = [paths[0][1], paths[1][0], paths[2][1]]
                for i in 0..<3 {
                    let number = settings.minima[i] + s * (settings.maxima[i] - settings.minima[i])
                    let offset = [CGPoint(x: 0, y: 11), CGPoint(x: 10, y: 0), CGPoint(x: -10, y: 0)][i]
                    let point = marks[i]
                    ctx.draw(Text(format(number)).font(.caption2),
                             at: CGPoint(x: point.x + offset.x, y: point.y + offset.y))
                }
            }
        }
    }

    private func drawSurface(_ ctx: GraphicsContext, size: CGSize) {
        let camera = plot.camera(rotatedBy: rotation)
        let range = plot.surfaceRange
        let height = range.upperBound - range.lowerBound
        func coordinates(_ x: Double, _ y: Double, _ z: Double) -> SIMD3<Double> {
            let point = plot.project(x: x, y: y)
            return camera.project(SIMD3(point.x, point.y, z))
        }
        let vertices = plot.points.map { p in coordinates(p.x, p.y, height > 0 ? (p.z - range.lowerBound) / height : 0.5) }
        let shell = settings.ternary ? [SIMD2(1.0, 0.0), SIMD2(0, 1), .zero] : [.zero, SIMD2(1, 0), SIMD2(1, 1), SIMD2(0, 1)]
        let floor = shell.map { coordinates($0.x, $0.y, 0) }
        let origin = shell[0]
        let top = coordinates(origin.x, origin.y, 1)
        let projected = vertices + floor + [top]
        guard let left = projected.map(\.x).min(), let right = projected.map(\.x).max(),
              let bottom = projected.map(\.y).min(), let upper = projected.map(\.y).max() else { return }
        let rect = CGRect(x: 52, y: 22, width: max(1, size.width - 83), height: max(1, size.height - 61))
        let scale = min(rect.width / max(0.01, right - left), rect.height / max(0.01, upper - bottom))
        func screen(_ p: SIMD3<Double>) -> CGPoint {
            CGPoint(x: rect.midX + (p.x - (left + right) / 2) * scale,
                    y: rect.midY - (p.y - (bottom + upper) / 2) * scale)
        }
        let faces = plot.triangles.map { f -> (depth: Double, indices: SIMD3<Int>) in
            let sum = vertices[f.x].z + vertices[f.y].z + vertices[f.z].z
            return (sum / 3, f)
        }.sorted { $0.depth < $1.depth }
        ctx.stroke(polygonPath(floor.map(screen)), with: .color(.secondary.opacity(0.7)), lineWidth: 1)
        for face in faces {
            let f = face.indices
            let path = polygonPath([screen(vertices[f.x]), screen(vertices[f.y]), screen(vertices[f.z])])
            if settings.wireframe {
                ctx.stroke(path, with: .color(Color.workspaceAccent.opacity(0.58)), lineWidth: 0.45)
            } else {
                let mean = (plot.points[f.x].z + plot.points[f.y].z + plot.points[f.z].z) / 3
                let fraction = height > 0 ? min(1, max(0, (mean - range.lowerBound) / height)) : 0.5
                ctx.fill(path, with: .color(GraphColorGradient.ascending.color(at: fraction)), style: FillStyle(antialiased: false))
            }
        }
        let endpoints = settings.ternary ? Array(floor.prefix(3)) : [floor[1], floor[3]]
        for (i, value) in endpoints.enumerated() {
            let point = screen(value)
            ctx.draw(Text(settings.names[i]).font(.caption.bold()), at: CGPoint(x: point.x, y: point.y + 13))
        }
        let start = screen(floor[0]), end = screen(top)
        ctx.stroke(Path { $0.addLines([start, end]) }, with: .color(.secondary), lineWidth: 1)
        ctx.draw(Text(settings.response).font(.caption.bold()), at: CGPoint(x: end.x, y: end.y - 11))
        for i in 0...4 {
            let fraction = Double(i) / 4
            let point = screen(coordinates(origin.x, origin.y, fraction))
            ctx.draw(Text(format(range.lowerBound + height * fraction)).font(.caption2),
                     at: CGPoint(x: point.x - 6, y: point.y), anchor: .trailing)
        }
    }

    private func polygonPath(_ points: [CGPoint]) -> Path {
        Path { path in path.addLines(points); path.closeSubpath() }
    }
}
