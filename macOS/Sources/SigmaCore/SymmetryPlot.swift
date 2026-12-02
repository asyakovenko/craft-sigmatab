import Foundation

public enum SymmetryPlot {
    public static let title = "График симметрии"
    public static let pointsSection = "SYMPLOT DISTANCES"
    public static let histogramSection = "SYMPLOT HISTOGRAM"

    static func report(column: Column, in sheet: Worksheet, title: String?, command: String,
                       cancellation: () throws -> Void) throws -> AnalysisRun {
        guard column.kind == .numeric else { throw SigmaError.invalid("Для графика симметрии выберите числовой столбец.") }
        let sample = column.sampleNumbers
        let sorted = try Statistics.observations(sample).sorted()
        guard sorted.count >= 2 else { throw SigmaError.invalid("Для графика симметрии нужны минимум два наблюдения.") }
        let half = sorted.count / 2
        let median = sorted.count.isMultiple(of: 2) ? sorted[half-1] / 2 + sorted[half] / 2 : sorted[half]
        var points: [[Cell]] = []
        for i in 0..<half {
            if i.isMultiple(of: 1024) { try cancellation() }
            let upper = sorted[sorted.count-half+i] - median, lower = median - sorted[half-1-i]
            guard upper.isFinite, lower.isFinite else { throw Statistics.rangeError }
            points.append([.number(upper), .number(lower)])
        }
        let bins = try HistogramAnalysis.automaticHistogram(sample)
        var run = AnalysisRun(title: title ?? (Self.title + " · " + column.name), worksheet: sheet.name,
                              worksheetID: sheet.id, worksheetRevision: sheet.dataRevision, inputs: [column.name], metrics: [])
        run.minitabTables = [
            .init(section: pointsSection, title: column.name, headers: ["Выше медианы","Ниже медианы"], rows: points),
            .init(section: histogramSection, title: column.name, headers: ["От","До","Частота"],
                  rows: bins.map { [.number($0.lower),.number($0.upper),.number(Double($0.count))] })
        ]
        run.minitabSourceColumns = [column.id]
        run.minitabCommandLines = command.components(separatedBy: .newlines)
        return run
    }
}
