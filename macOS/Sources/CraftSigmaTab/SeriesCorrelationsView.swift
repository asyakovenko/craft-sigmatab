import AppKit
import Darwin
import SigmaCore
import SwiftUI
import UniformTypeIdentifiers

struct SeriesCorrelationsView: View {
    let result: SeriesCorrelations.Result
    let store: (([Column]) -> Void)?
    @State private var page = 0
    @State private var exportError: String?
    private let pageSize = 60

    private var visible: ArraySlice<SeriesCorrelations.Lag> {
        result.values.dropFirst(page * pageSize).prefix(pageSize)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                Text("Наблюдения · \(result.sampleCount.formatted())").monospacedDigit()
                if result.method != .cross { Text("Границы значимости 5%") }
                Spacer()
                if let store {
                    Menu("Записать на лист") {
                        ForEach(result.availableStatistics) { statistic in
                            Button(statistic.rawValue) { store([result.output(statistic)]) }
                        }
                    }.fixedSize()
                }
                Button("Сохранить PNG", action: save)
            }.font(.callout)
            if result.firstRow > 1 {
                Text("Расчёт с исходной строки \(result.firstRow)").font(.caption).foregroundStyle(.secondary)
            }
            SeriesCorrelationPlot(method: result.method, points: visible).frame(height: 315)
            if result.values.count > pageSize {
                HStack {
                    Button("Назад") { page -= 1 }.disabled(page == 0)
                    Text("Лаги \(visible.first?.lag ?? 0)…\(visible.last?.lag ?? 0)").monospacedDigit()
                    Button("Далее") { page += 1 }.disabled((page + 1) * pageSize >= result.values.count)
                }.font(.callout)
            }
            DisclosureGroup("Таблица лагов") {
                SeriesLagTable(method: result.method, points: visible)
            }
            if let exportError { Text(exportError).foregroundStyle(.red).font(.callout) }
        }
    }

    @MainActor private func save() {
        let chart = SeriesCorrelationPlot(method: result.method, points: visible)
        guard let data = chart.pngData(title: result.title, subtitle: result.series.joined(separator: " · ")) else {
            exportError = "Не удалось сформировать изображение."
            return
        }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        panel.nameFieldStringValue = "\(result.method.rawValue).png"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try data.write(to: url, options: .atomic)
            exportError = nil
        } catch {
            exportError = error.localizedDescription
        }
    }
}

struct SeriesLagTable: View {
    let method: SeriesCorrelations.Method
    let points: ArraySlice<SeriesCorrelations.Lag>

    var body: some View {
        let columns = ["Лаг", method.rawValue] + (method == .cross ? [] : ["t", "Граница ±"]) +
            (method == .autocorrelation ? ["Льюнг — Бокс Q"] : [])
        AnalysisResultsTable(header: columns, rows: points.map { point in
            var values = [String(point.lag), format(point.coefficient)]
            if method != .cross { values += [format(point.t), format(point.limit)] }
            if method == .autocorrelation { values.append(format(point.ljungBox)) }
            return values
        })
    }

    private func format(_ value: Double?) -> String {
        value?.formatted(.number.grouping(.never).precision(.fractionLength(4))) ?? "—"
    }
}

struct SeriesCorrelationPlot: View {
    let method: SeriesCorrelations.Method
    let points: ArraySlice<SeriesCorrelations.Lag>

    var body: some View {
        Canvas { context, size in
            guard let first = points.first?.lag, let last = points.last?.lag else { return }
            let plot = CGRect(x: 49, y: 14, width: max(1, size.width - 67), height: max(1, size.height - 56))
            let count = last - first + 1
            let spacing = plot.width / Double(count)
            func x(_ lag: Int) -> Double { plot.minX + (Double(lag - first) + 0.5) * spacing }
            func y(_ coefficient: Double) -> Double { plot.midY - coefficient * plot.height / 2.12 }

            var grid = Path()
            for level in [-1.0, -0.5, 0, 0.5, 1] {
                grid.move(to: CGPoint(x: plot.minX, y: y(level)))
                grid.addLine(to: CGPoint(x: plot.maxX, y: y(level)))
                let label = level.formatted(.number.precision(.fractionLength(0...1)))
                context.draw(Text(label).font(.caption2).foregroundStyle(.secondary),
                             at: CGPoint(x: plot.minX - 9, y: y(level)), anchor: .trailing)
            }
            context.stroke(grid, with: .color(.secondary.opacity(0.2)), lineWidth: 1)
            let axis = Path { path in
                path.move(to: CGPoint(x: plot.minX, y: y(0)))
                path.addLine(to: CGPoint(x: plot.maxX, y: y(0)))
            }
            context.stroke(axis, with: .color(.secondary), lineWidth: 1)

            let stride = max(1, (count + 7) / 8)
            let ticks = Set(points.map(\.lag).filter { $0.isMultiple(of: stride) }).union([first, last])
            for tick in ticks.sorted() {
                context.draw(Text(String(tick)).font(.caption2).foregroundStyle(.secondary),
                             at: CGPoint(x: x(tick), y: plot.maxY + 13))
            }
            context.draw(Text("Лаг").font(.caption), at: CGPoint(x: plot.midX, y: plot.maxY + 31))
            context.draw(Text(method.rawValue).font(.caption2.bold()), at: CGPoint(x: plot.minX, y: 5), anchor: .leading)

            var bars = Path(), significant = Path()
            for point in points {
                let start = CGPoint(x: x(point.lag), y: y(0))
                let end = CGPoint(x: start.x, y: y(point.coefficient))
                if let limit = point.limit, abs(point.coefficient) > limit {
                    significant.move(to: start)
                    significant.addLine(to: end)
                } else {
                    bars.move(to: start)
                    bars.addLine(to: end)
                }
            }
            let width = max(1.4, min(3, spacing * 0.55))
            context.stroke(bars, with: .color(.teal), lineWidth: width)
            context.stroke(significant, with: .color(.indigo), lineWidth: width + 0.8)

            if points.first?.limit != nil {
                var clipped = context
                clipped.clip(to: Path(plot))
                for sign in [-1.0, 1.0] {
                    var limits = Path()
                    for (index, point) in points.enumerated() {
                        if let limit = point.limit {
                            let position = CGPoint(x: x(point.lag), y: y(sign * limit))
                            if index == 0 { limits.move(to: position) }
                            else { limits.addLine(to: position) }
                        }
                    }
                    clipped.stroke(limits, with: .color(.orange), style: StrokeStyle(lineWidth: 1.5, dash: [5, 3]))
                }
            }
        }
        .accessibilityLabel("График \(method.rawValue)")
        .accessibilityValue("Лаги от \(points.first?.lag ?? 0) до \(points.last?.lag ?? 0).")
    }

    @MainActor static func save(_ export: SessionCommands.GraphExport, beside project: URL?) throws {
        guard let result = export.correlations else {
            throw SigmaError.invalid("GSAVE не получил график корреляций.")
        }
        let plot = SeriesCorrelationPlot(method: result.method, points: result.values[...])
        let destination = SessionGraphFile.url(for: export.path, beside: project)
        try SessionGraphFile.write(to: [destination]) { _ in
            plot.pngData(title: result.title, subtitle: result.series.joined(separator: " · "))
        }
    }

    @MainActor func pngData(title: String, subtitle: String) -> Data? {
        let content = VStack(alignment: .leading, spacing: 9) {
            Text(title).font(.title2.weight(.semibold))
            Text(subtitle).font(.callout).foregroundStyle(.secondary)
            self
        }
        .padding(18).frame(width: 1000, height: 470)
        .background(Color.white).environment(\.colorScheme, .light)
        let renderer = ImageRenderer(content: content)
        renderer.scale = 2
        return renderer.cgImage.flatMap { NSBitmapImageRep(cgImage: $0).representation(using: .png, properties: [:]) }
    }
}


enum SessionGraphFile {
    @MainActor static func raster(
        _ figure: some View, format: SessionCommands.GraphExport.RasterFormat, dpi: Double?
    ) -> Data? {
        let renderer = ImageRenderer(content: figure)
        renderer.scale = dpi.map { $0 / 72 } ?? 2
        guard var image = renderer.cgImage else { return nil }
        if [.grayPNG, .grayTIFF, .grayBMP].contains(format) {
            guard let context = CGContext(data: nil, width: image.width, height: image.height,
                                          bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceGray(),
                                          bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return nil }
            context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
            guard let grayscale = context.makeImage() else { return nil }
            image = grayscale
        }
        let bitmap = NSBitmapImageRep(cgImage: image)
        bitmap.size = NSSize(width: CGFloat(image.width) / renderer.scale, height: CGFloat(image.height) / renderer.scale)
        let type: NSBitmapImageRep.FileType
        switch format {
        case .png, .grayPNG: type = .png
        case .jpeg: type = .jpeg
        case .tiff, .grayTIFF: type = .tiff
        case .bmp, .grayBMP: type = .bmp
        case .gif: type = .gif
        }
        return bitmap.representation(using: type, properties: [:])
    }

    static func url(for path: String, beside project: URL?, fileExtension: String = "png") -> URL {
        let folder = project?.deletingLastPathComponent()
            ?? FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
        var result = URL(fileURLWithPath: (path as NSString).expandingTildeInPath, relativeTo: folder).standardizedFileURL
        if result.pathExtension.isEmpty { result.appendPathExtension(fileExtension) }
        return result
    }

    @MainActor static func write(to destinations: [URL], render: (Int) throws -> Data?) throws {
        let manager = FileManager.default
        if let existing = destinations.first(where: { manager.fileExists(atPath: $0.path) }) {
            throw SigmaError.invalid("GSAVE не заменяет существующий файл «\(existing.path)».")
        }
        var temporary: [URL] = []
        var written: [(destination: URL, fileNumber: NSNumber)] = []
        defer { for url in temporary { try? manager.removeItem(at: url) } }
        do {
            for (index, destination) in destinations.enumerated() {
                try Task.checkCancellation()
                guard let data = try render(index) else { throw SigmaError.invalid("Не удалось сформировать график для GSAVE.") }
                let location = destination.deletingLastPathComponent().appendingPathComponent(".sigmatab-\(UUID().uuidString).png")
                temporary.append(location)
                try data.write(to: location, options: .atomic)
            }
            for (source, destination) in zip(temporary, destinations) {
                try Task.checkCancellation()
                guard let fileNumber = try manager.attributesOfItem(atPath: source.path)[.systemFileNumber] as? NSNumber else {
                    throw SigmaError.invalid("Не удалось определить номер подготовленного файла GSAVE.")
                }
                try source.withUnsafeFileSystemRepresentation { sourcePath in
                    try destination.withUnsafeFileSystemRepresentation { destinationPath in
                        guard let sourcePath, let destinationPath else {
                            throw SigmaError.invalid("Недопустимый путь файла GSAVE.")
                        }
                        guard renamex_np(sourcePath, destinationPath, UInt32(RENAME_EXCL)) == 0 else {
                            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
                        }
                    }
                }
                written.append((destination, fileNumber))
            }
        } catch {
            for (destination, fileNumber) in written {
                let current = (try? manager.attributesOfItem(atPath: destination.path))?[.systemFileNumber] as? NSNumber
                if fileNumber == current { try? manager.removeItem(at: destination) }
            }
            if error is CancellationError { throw error }
            throw SigmaError.invalid("Ошибка GSAVE. \(error.localizedDescription)")
        }
    }
}

extension SessionGraphFile {
    @MainActor static func emf(_ figure: some View, dpi: Double?) throws -> Data {
        let manager = FileManager.default
        guard let bundle = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "org.inkscape.Inkscape"),
              let executable = Bundle(url: bundle)?.executableURL else {
            throw SigmaError.invalid("Для сохранения EMF установите Inkscape для macOS.")
        }
        let folder = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try manager.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? manager.removeItem(at: folder) }
        let pdf = folder.appendingPathComponent("figure.pdf")
        let emf = folder.appendingPathComponent("figure.emf")
        ImageRenderer(content: figure).render(rasterizationScale: (dpi ?? 144) / 72) { size, draw in
            var page = CGRect(origin: .zero, size: size)
            guard let context = CGContext(pdf as CFURL, mediaBox: &page, nil) else { return }
            context.beginPDFPage(nil)
            draw(context)
            context.endPDFPage()
            context.closePDF()
        }
        let converter = Process()
        converter.executableURL = executable
        converter.arguments = ["--pdf-poppler", pdf.path, "--export-filename=" + emf.path]
        try converter.run()
        converter.waitUntilExit()
        guard converter.terminationStatus == 0, manager.fileExists(atPath: emf.path) else {
            throw SigmaError.invalid("Inkscape не смог сохранить график в EMF.")
        }
        return try Data(contentsOf: emf)
    }
}
