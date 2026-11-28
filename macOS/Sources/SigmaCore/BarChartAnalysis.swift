import Foundation

public enum BarChartAnalysis {
    public static func report(in sheet: Worksheet, categories: Column, series: Column?, response: Column?,
                              statistic: HeatmapAnalysis.Statistic, stacked: Bool = false,
                              cancellation: () throws -> Void = {}) throws -> AnalysisRun {
        let grouped = try HeatmapAnalysis.categoricalSummary(categories, series: series, response: response,
                                                              statistic: statistic, cancellation: cancellation)
        let count = statistic == .count || statistic == .missing
        let values: [[Double?]] = count ? grouped.values.map { $0.map { $0 ?? 0 } } : grouped.values
        let title = "Столбчатая диаграмма · " + (response?.name ?? categories.name)
        let label = response.map { "\(statistic.label) (\($0.name))" } ?? statistic.label
        let bars = MinitabProjectGraph.Bars(categories: grouped.categories, labels: grouped.series, values: values,
            categoryAxis: categories.name, valueAxis: label, stacked: stacked && series != nil, seriesAxis: series?.name)
        guard bars.isValid else { throw SigmaError.invalid("Проверьте подписи категорий и диапазон диаграммы.") }
        let sources = [categories, series, response].compactMap { $0 }
        var run = AnalysisRun(title: title, worksheet: sheet.name, worksheetID: sheet.id,
                              worksheetRevision: sheet.dataRevision, inputs: sources.map(\.name), metrics: [])
        run.minitabGraphs = [.init(title: title, bars: bars)]
        run.minitabSourceColumns = sources.map(\.id)
        var lines = ["NCHART " + ([categories, series].compactMap { $0 }.map(\.id).joined(separator: " "))]
        if let response { lines += ["FUNCTION " + response.id, statistic.rawValue] }
        if let series { lines += ["OVERLAY", (stacked ? "STACK " : "CLUSTER ") + series.id] }
        lines.append("CATONLY")
        run.minitabCommandLines = lines.dropLast().map { $0 + ";\n" } + ["CATONLY.\n"]
        return run
    }
}
