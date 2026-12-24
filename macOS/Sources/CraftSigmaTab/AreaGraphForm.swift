import SigmaCore

struct AreaGraphForm: Codable, Equatable {
    var series: [String] = []
    var axis = TimeSeriesAxisFields.Form()
    var options = TimeSeriesPlot.AreaOptions()
    var panels = Set<String>()
    var legend = true
    var lower = ""
    var upper = ""

    mutating func sanitize(for sheet: Worksheet) {
        let columns = sheet.columns
        let values = Set(columns.filter { $0.kind != .text }.map(\.id))
        var seen = Set<String>()
        series = series.filter { values.contains($0) && seen.insert($0).inserted }
        panels.formIntersection(columns.map(\.id))
        axis.sanitize(for: sheet)
    }

    func run(in sheet: Worksheet, lowerY: Double? = nil, upperY: Double? = nil,
             cancellation: () throws -> Void = {}) throws -> AnalysisRun {
        let series = self.series.compactMap { id in sheet.columns.first { $0.id == id && $0.kind != .text } }
        guard !series.isEmpty else { throw SigmaError.invalid("Выберите хотя бы один ряд для графика.") }
        let panels = sheet.columns.filter { self.panels.contains($0.id) }
        guard series.count == self.series.count, Set(self.series).count == series.count,
              panels.count == self.panels.count else {
            throw SigmaError.invalid("Проверьте выбранные ряды и столбцы группировки.")
        }
        var area = options
        area.lowerY = lowerY
        area.upperY = upperY
        var settings = TimeSeriesPlot.Options()
        settings.area = area
        settings.timeAxis = try axis.axis(in: sheet)
        settings.title = TimeSeriesPlot.areaTitle
        settings.layout = .overlay
        settings.connect = false
        settings.symbols = false
        settings.showLegend = legend
        let timeColumns: [Column]
        if case .stamps(let columns) = settings.timeAxis.scale { timeColumns = columns } else { timeColumns = [] }
        let sources = (series + timeColumns + panels).map(\.id).reduce(into: [String]()) { ids, id in
            if !ids.contains(id) { ids.append(id) }
        }
        return try TimeSeriesPlot.build(series, options: settings, panels: panels, cancellation: cancellation)
            .report(in: sheet, sourceColumns: sources)
    }
}
