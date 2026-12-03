import SigmaCore
import SwiftUI

extension SessionGraphFile {
    @MainActor static func saveANOVA(_ run: AnalysisRun, path: String, beside project: URL?,
                                     format: SessionCommands.GraphExport.FileFormat, dpi: Double?) throws -> Int {
        let tables = run.minitabTables ?? []
        let cubes = tables.compactMap(FactorialCubePlot.init(table:))
        let destination = url(for: path, beside: project, fileExtension: format.fileExtension)
        if !cubes.isEmpty {
            let base = String(destination.deletingPathExtension().lastPathComponent.prefix(5))
            let paths = cubes.count == 1 ? [destination] : cubes.indices.map { index in
                destination.deletingLastPathComponent().appendingPathComponent(base + String(format: "%03d", index + 1))
                    .appendingPathExtension(format.fileExtension)
            }
            try write(to: paths) { index in
                let plot = cubes[index]
                let panels = plot.vertices.count / (1 << min(3, plot.factors.count))
                let width = panels == 1 ? 560.0 : 840.0
                let height = panels == 1 ? 400.0 : 280 * Double(panels / 2) + 95
                let scale = (dpi ?? 144) / 72
                guard width * height * scale * scale <= 64_000_000 else {
                    throw SigmaError.invalid("График слишком велик для выбранного разрешения. Уменьшите RESOLUTION или число факторов.")
                }
                let figure = FactorialCubePlotView(plot: plot).padding(24).frame(width: width, height: height, alignment: .topLeading)
                    .background(Color.white).environment(\.colorScheme, .light)
                switch format {
                case .raster(let type): return raster(figure, format: type, dpi: dpi)
                case .emf: return try emf(figure, dpi: dpi)
                }
            }
            return cubes.count
        }
        let means = tables.filter(AnalysisOfMeans.isPlotTable)
        let options = tables.first { $0.section == RawEffectsPlot.optionsSection }
        let panels = tables.filter { $0.section == RawEffectsPlot.panelSection }
        guard !means.isEmpty || (options != nil && !panels.isEmpty) else { throw SigmaError.invalid("Нет графика для GSAVE.") }
        let factorCount = options?.rows.count ?? 0
        let matrix = factorCount > 2 && options?.rows.first?[1].text == "INTERACT"
        let width = options == nil || (factorCount == 2 && panels.count == 1) ? 960 : max(960, Double(factorCount) * 265 + 60)
        let height = matrix ? Double(factorCount) * 310 + 100 : (means.count == 3 ? 660 : 400)
        let scale = (dpi ?? 144) / 72
        guard width * height * scale * scale <= 64_000_000 else {
            throw SigmaError.invalid("График слишком велик для выбранного разрешения. Уменьшите RESOLUTION или число факторов.")
        }
        let figure = Group {
            if !means.isEmpty { AnalysisOfMeansReportView(tables: means, title: run.title) }
            else { FactorialEffectsPlotView(tables: panels, settings: options) }
        }.padding(24).frame(width: width, height: height)
            .background(Color.white).environment(\.colorScheme, .light)
        try write(to: [destination]) { _ in
            switch format {
            case .raster(let type): return raster(figure, format: type, dpi: dpi)
            case .emf: return try emf(figure, dpi: dpi)
            }
        }
        return 1
    }
}
