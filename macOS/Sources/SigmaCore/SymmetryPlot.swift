import Foundation

public enum SymmetryPlot {
    public static let title = "График симметрии"
    public static let pointsSection = "SYMPLOT DISTANCES"
    public static let histogramSection = "SYMPLOT HISTOGRAM"
    private static let distanceHeaders = ["Выше медианы", "Ниже медианы"]
    private static let linkedHeaders = distanceHeaders + ["Строка выше медианы", "Строка ниже медианы"]

    public struct Point {
        public let upper: Double
        public let lower: Double
        public let sourceRows: [Int]
    }

    public static func points(in table: MinitabProjectTable) -> [Point] {
        let linked = table.headers == linkedHeaders
        guard table.section == pointsSection, linked || table.headers == distanceHeaders else { return [] }
        return table.rows.compactMap { row in
            guard row.count == table.headers.count, let upper = row[0].number, let lower = row[1].number,
                  upper.isFinite, lower.isFinite, upper >= 0, lower >= 0 else { return nil }
            if linked, let above = row[2].number.flatMap(Int.init(exactly:)),
               let below = row[3].number.flatMap(Int.init(exactly:)), above != below,
               (1...WorkbookReading.maxCells).contains(above), (1...WorkbookReading.maxCells).contains(below) {
                return Point(upper: upper, lower: lower, sourceRows: [above, below])
            }
            return Point(upper: upper, lower: lower, sourceRows: [])
        }
    }

    static func report(column: Column, in sheet: Worksheet, title: String?, command: String,
                       cancellation: () throws -> Void) throws -> AnalysisRun {
        guard column.kind == .numeric else { throw SigmaError.invalid("Для графика симметрии выберите числовой столбец.") }
        let sample = column.sampleNumbers
        let observations = sample.enumerated().compactMap { row, value in value.map { (row: row + 1, value: $0) } }
        guard observations.allSatisfy({ $0.value.isFinite }) else { throw Statistics.rangeError }
        let sorted = observations.sorted { $0.value == $1.value ? $0.row < $1.row : $0.value < $1.value }
        guard sorted.count >= 2 else { throw SigmaError.invalid("Для графика симметрии нужны минимум два наблюдения.") }
        let half = sorted.count / 2
        let median = sorted.count.isMultiple(of: 2) ? sorted[half - 1].value / 2 + sorted[half].value / 2 : sorted[half].value
        var points: [[Cell]] = []
        for i in 0..<half {
            if i.isMultiple(of: 1024) { try cancellation() }
            let above = sorted[sorted.count - half + i], below = sorted[half - 1 - i]
            let upper = above.value - median, lower = median - below.value
            guard upper.isFinite, lower.isFinite else { throw Statistics.rangeError }
            points.append([.number(upper), .number(lower), .number(Double(above.row)), .number(Double(below.row))])
        }
        let bins = try HistogramAnalysis.automaticHistogram(sample)
        var run = AnalysisRun(title: title ?? (Self.title + " · " + column.name), worksheet: sheet.name,
                              worksheetID: sheet.id, worksheetRevision: sheet.dataRevision, inputs: [column.name], metrics: [])
        run.minitabTables = [
            .init(section: pointsSection, title: column.name, headers: linkedHeaders, rows: points),
            .init(section: histogramSection, title: column.name, headers: ["От","До","Частота"],
                  rows: bins.map { [.number($0.lower),.number($0.upper),.number(Double($0.count))] })
        ]
        run.minitabSourceColumns = [column.id]
        run.minitabCommandLines = command.components(separatedBy: .newlines)
        return run
    }
}
