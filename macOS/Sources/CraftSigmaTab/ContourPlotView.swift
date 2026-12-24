import AppKit
import SigmaCore
import SwiftUI
import UniformTypeIdentifiers

func plotScaleLabels(_ values: [Double]) -> [String] {
    let format = FloatingPointFormatStyle<Double>.number.grouping(.never).precision(.significantDigits(1...10))
    let labels = values.map { $0.formatted(format) }
    guard labels.allSatisfy({ $0.count <= 11 }), Set(labels).count == Set(values).count else {
        return distinctPlotLabels(values)
    }
    return labels
}

func distinctPlotLabels(_ values: [Double]) -> [String] {
    let count = Set(values).count
    for digits in 5...17 {
        let format = FloatingPointFormatStyle<Double>.number.grouping(.never).precision(.significantDigits(1...digits))
        let labels = values.map { value in
            let label = value.formatted(format)
            return label.count > 20 ? value.formatted(format.notation(.scientific)) : label
        }
        if Set(labels).count == count { return labels }
    }
    return values.map { String($0) }
}

struct ContourPlotView: View {
    let plot: ContourPlot
    var allowSave = true
    @State private var selected: CGPoint?
    @State private var issue: String?

    private var levels: [Double] { plot.levels }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let title = plot.settings.title { Text(title).font(.subheadline.bold()) }
            if let subtitle = plot.settings.subtitle { Text(subtitle).font(.callout).foregroundStyle(.secondary) }
            if allowSave {
                HStack {
                    Spacer()
                    Button("Сохранить PNG", action: save)
                }
            }
            if plot.settings.modelPanel == false, plot.settings.showsLegend {
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .top, spacing: 12) {
                        canvas.frame(minWidth: 300)
                        VStack(alignment: .leading, spacing: 5) {
                            legend
                            if let footnote = plot.settings.footnote {
                                Text(footnote).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        .frame(width: 130, alignment: .leading)
                        .padding(.top, 14)
                    }
                    stackedPlot
                }
            } else {
                stackedPlot
            }
            if let issue { Text(issue).font(.caption).foregroundStyle(.red) }
        }
        .frame(maxWidth: 780, alignment: .leading)
    }

    private var canvas: some View {
        Canvas { context, size in draw(context, size: size) }
            .frame(height: 262)
            .accessibilityElement(children: .ignore)
            .accessibilityAddTraits(.isImage)
            .accessibilityLabel("Контурные уровни · " + plot.response)
            .accessibilityValue(distinctPlotLabels(levels).joined(separator: "; "))
            .gesture(SpatialTapGesture().onEnded { selected = $0.location })
    }

    private var stackedPlot: some View {
        VStack(alignment: .leading, spacing: 8) {
            canvas
            if plot.settings.showsLegend {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 10) { legend }
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 92), alignment: .leading)], alignment: .leading) {
                        legend
                    }
                }
            }
            if let footnote = plot.settings.footnote { Text(footnote).font(.caption).foregroundStyle(.secondary) }
        }
    }

    @ViewBuilder private var legend: some View {
        let labels = distinctPlotLabels(levels)
        Text(plot.response).font(.caption.bold())
        ForEach(0...levels.count, id: \.self) { index in
            HStack(spacing: 4) {
                RoundedRectangle(cornerRadius: 2).fill(color(index)).frame(width: 12, height: 9)
                    .accessibilityHidden(true)
                Text(bandLabel(index, labels: labels)).font(.caption.monospacedDigit())
            }
        }
    }

    private func bandLabel(_ index: Int, labels: [String]) -> String {
        if index == 0 { return (plot.settings.modelPanel == nil ? "≤ " : "< ") + labels[0] }
        if index == labels.count { return (plot.settings.modelPanel == nil ? "> " : "≥ ") + labels[index - 1] }
        return labels[index - 1] + " – " + labels[index]
    }

    // Minitab 22.6 uses discrete palettes indexed by band count, including both tails.
    private static let bandRGB: [Int: [UInt32]] = [
        5: [0xa7e5bc, 0x80cd8f, 0x51b15a, 0x00841f, 0x006a00],
        6: [0xa7e5bc, 0x80cd8f, 0x51b15a, 0x00841f, 0x006a00, 0x034e13],
        7: [0x0a0873, 0x1212e4, 0x7da7d9, 0x80cd8f, 0x51b15a, 0x00841f, 0x006a00],
        8: [0x0e0dab, 0x1212e4, 0x245ee3, 0x7da7d9, 0x80cd8f, 0x51b15a, 0x00841f, 0x006a00]
    ]

    private func color(_ band: Int) -> Color {
        let codes = plot.settings.colors
        if codes.isEmpty, plot.settings.modelPanel == nil, let palette = Self.bandRGB[levels.count + 1] {
            let rgb = palette[band]
            return Color(red: Double(rgb >> 16) / 255, green: Double((rgb >> 8) & 255) / 255,
                         blue: Double(rgb & 255) / 255)
        }
        let fraction = Double(band) / Double(levels.count)
        if let first = codes.first, let tint = GraphSessionColor.color(first) {
            if codes.count == 1 { return tint.opacity(0.17 + fraction * 0.83) }
            let position = fraction * Double(codes.count - 1)
            let index = min(Int(position), codes.count - 2)
            if let a = GraphSessionColor.color(codes[index]), let b = GraphSessionColor.color(codes[index + 1]),
               let lhs = NSColor(a).usingColorSpace(.deviceRGB), let rhs = NSColor(b).usingColorSpace(.deviceRGB),
               let mixed = lhs.blended(withFraction: position - Double(index), of: rhs) {
                return Color(nsColor: mixed)
            }
        }
        return GraphColorGradient.ascending.color(at: fraction)
    }

    private func format(_ value: Double) -> String {
        value.formatted(.number.grouping(.never).precision(.significantDigits(1...5)))
    }

    private func mesh(width: Int, height: Int) -> [[ContourMeshVertex?]] {
        let xs = (0...width).map { column -> Double in
            let fraction = Double(column) / Double(width)
            return plot.xs[0] * (1 - fraction) + plot.xs.last! * fraction
        }
        return (0...height).map { row in
            let fraction = Double(row) / Double(height)
            let y = plot.ys[0] * (1 - fraction) + plot.ys.last! * fraction
            return xs.map { x in
                plot.value(x: x, y: y).map { .init(x: x, y: y, z: $0) }
            }
        }
    }

    private func draw(_ context: GraphicsContext, size: CGSize) {
        let settings = plot.settings
        let margin = settings.showsFrame ? 67.0 : 12.0
        let rect = CGRect(x: margin, y: 12, width: max(1, size.width - margin - 21),
                          height: max(1, size.height - (settings.showsFrame ? 65 : 23)))
        func screen(_ x: Double, _ y: Double) -> CGPoint {
            CGPoint(x: rect.minX + settings.x.position(x) * rect.width,
                    y: rect.maxY - settings.y.position(y) * rect.height)
        }
        var clipped = context
        clipped.clip(to: Path(rect))
        if settings.showsArea || settings.showsLines {
            let width = min(160, max(96, (plot.xs.count - 1) * 12))
            let height = min(128, max(72, (plot.ys.count - 1) * 12))
            let grid = mesh(width: width, height: height)
            var fills = Array(repeating: Path(), count: levels.count + 1)
            var lines = Path()
            func triangle(_ corners: [ContourMeshVertex?]) {
                let points = corners.compactMap { $0 }
                guard points.count == 3 else { return }
                let values = points.map(\.z)
                let minimum = values.min()!, maximum = values.max()!
                // A plateau exactly on a level belongs to the lower band in standalone plots.
                let plateau = settings.modelPanel == nil && minimum == maximum
                let lower = levels.count { plateau ? $0 < minimum : $0 <= minimum }
                let upper = minimum == maximum ? lower : levels.count { $0 <= maximum }
                if settings.showsArea {
                    for band in lower...upper {
                        var vertices = points
                        if band > 0 { vertices = ContourMeshVertex.clip(vertices, at: levels[band - 1], keepingAbove: true) }
                        if band < levels.count { vertices = ContourMeshVertex.clip(vertices, at: levels[band], keepingAbove: false) }
                        if let start = vertices.first {
                            fills[band].move(to: screen(start.x, start.y))
                            for vertex in vertices.dropFirst() { fills[band].addLine(to: screen(vertex.x, vertex.y)) }
                            fills[band].closeSubpath()
                        }
                    }
                }
                if settings.showsLines && lower < upper {
                    for level in levels[lower..<upper] {
                        let crossings = points.indices.compactMap { index -> ContourMeshVertex? in
                            let first = points[index], last = points[(index + 1) % 3]
                            return (first.z < level) == (last.z < level) ? nil : first.crossing(last, at: level)
                        }
                        if crossings.count == 2 {
                            lines.move(to: screen(crossings[0].x, crossings[0].y))
                            lines.addLine(to: screen(crossings[1].x, crossings[1].y))
                        }
                    }
                }
            }
            for row in 0..<height {
                for column in 0..<width {
                    let a = grid[row][column], b = grid[row][column + 1]
                    let c = grid[row + 1][column], d = grid[row + 1][column + 1]
                    triangle([a, b, d])
                    triangle([a, d, c])
                }
            }
            if settings.showsArea {
                let style = FillStyle(antialiased: settings.modelPanel == nil)
                for index in fills.indices { clipped.fill(fills[index], with: .color(color(index)), style: style) }
            }
            if settings.showsLines { clipped.stroke(lines, with: .color(.primary.opacity(0.75)), lineWidth: 0.85) }
        }
        if settings.showsSymbols {
            var samples = Path()
            for point in plot.samples {
                let center = screen(point.x, point.y)
                if rect.insetBy(dx: -3, dy: -3).contains(center) {
                    samples.addEllipse(in: CGRect(x: center.x - 2.4, y: center.y - 2.4, width: 4.8, height: 4.8))
                }
            }
            clipped.fill(samples, with: .color(.primary.opacity(0.83)))
        }
        if settings.showsFrame {
            drawAxes(context, in: rect)
        }
        if let selected, rect.contains(selected) {
            let x = settings.x.value(at: (selected.x - rect.minX) / rect.width)
            let y = settings.y.value(at: (rect.maxY - selected.y) / rect.height)
            if let z = plot.value(x: x, y: y) {
                let dot = Path(ellipseIn: CGRect(x: selected.x - 3, y: selected.y - 3, width: 6, height: 6))
                clipped.fill(dot, with: .color(.primary))
                let number = "X \(format(x)) · Y \(format(y)) · Z \(format(z))"
                context.draw(Text(number).font(.caption.monospacedDigit()), at: CGPoint(x: rect.midX, y: size.height - 6))
            }
        }
    }

    private func drawAxes(_ context: GraphicsContext, in rect: CGRect) {
        let settings = plot.settings
        context.stroke(Path(rect), with: .color(.secondary.opacity(0.45)), lineWidth: 1)
        for tick in 0...4 {
            let fraction = Double(tick) / 4
            let x = rect.minX + rect.width * fraction
            let y = rect.maxY - rect.height * fraction
            if settings.x.grid { gridLine(context, from: CGPoint(x: x, y: rect.minY), to: CGPoint(x: x, y: rect.maxY)) }
            if settings.y.grid { gridLine(context, from: CGPoint(x: rect.minX, y: y), to: CGPoint(x: rect.maxX, y: y)) }
            context.draw(Text(format(settings.x.value(at: fraction))).font(.caption2),
                         at: CGPoint(x: x, y: rect.maxY + 10))
            context.draw(Text(format(settings.y.value(at: fraction))).font(.caption2),
                         at: CGPoint(x: rect.minX - 7, y: y), anchor: .trailing)
        }
        for value in settings.x.references {
            let position = settings.x.position(value)
            guard (0...1).contains(position) else { continue }
            let x = rect.minX + position * rect.width
            gridLine(context, from: CGPoint(x: x, y: rect.minY), to: CGPoint(x: x, y: rect.maxY), reference: true)
        }
        for value in settings.y.references {
            let position = settings.y.position(value)
            guard (0...1).contains(position) else { continue }
            let y = rect.maxY - position * rect.height
            gridLine(context, from: CGPoint(x: rect.minX, y: y), to: CGPoint(x: rect.maxX, y: y), reference: true)
        }
        context.draw(Text(settings.x.label ?? "X").font(.caption), at: CGPoint(x: rect.midX, y: rect.maxY + 30))
        var yTitle = context
        yTitle.translateBy(x: 12, y: rect.midY)
        yTitle.rotate(by: .degrees(-90))
        yTitle.draw(Text(settings.y.label ?? "Y").font(.caption), at: .zero)
    }

    private func gridLine(_ context: GraphicsContext, from: CGPoint, to: CGPoint, reference: Bool = false) {
        let line = Path { path in
            path.move(to: from)
            path.addLine(to: to)
        }
        context.stroke(line, with: .color(reference ? .orange : .primary.opacity(0.14)),
                       style: StrokeStyle(lineWidth: 0.8, dash: reference ? [4, 3] : []))
    }

    @MainActor private func save() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        panel.nameFieldStringValue = "Contour Plot.png"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            guard let png = Self.png(plot) else { throw SigmaError.invalid("Не удалось сформировать контурный график.") }
            try png.write(to: url, options: .atomic)
            issue = nil
        } catch { issue = error.localizedDescription }
    }

    @MainActor private static func png(_ plot: ContourPlot) -> Data? {
        TimeSeriesFigure.pngData(title: ContourPlot.title,
                                 content: ContourPlotView(plot: plot, allowSave: false))
    }

    @MainActor static func save(_ plots: [ContourPlot], path: String, beside project: URL?) throws -> Int {
        let url = SessionGraphFile.url(for: path, beside: project)
        let destinations = plots.indices.map { index in
            plots.count == 1 ? url : url.deletingLastPathComponent().appendingPathComponent(
                String(url.deletingPathExtension().lastPathComponent.prefix(5)) + String(format: "%03d.png", index + 1))
        }
        try SessionGraphFile.write(to: destinations) { index in png(plots[index]) }
        return destinations.count
    }
}
