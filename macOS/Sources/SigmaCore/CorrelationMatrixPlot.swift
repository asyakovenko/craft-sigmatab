import Foundation

public struct CorrelationMatrixPlot {
    public enum Layout: String { case LL, UR, FULL }
    public enum Annotation: String { case R, RPVALUES, RCIS, NOSTATS }

    public let layout: Layout
    public let annotation: Annotation
    public let names: [String]
    public let columns: [[Double?]]
    /// Entries are ordered by row of the lower triangle, with the diagonal excluded.
    private let statistics: [[Cell]]

    private static let section = "Матрица диаграмм рассеяния"
    private static let header = ["Корреляция", "Нижняя граница", "Верхняя граница", "p-value"]

    static func tables(columns: [Column], layout: Layout, annotation: Annotation, statistics: [[Cell]]) -> [MinitabProjectTable] {
        let lengths = columns.map(\.dataRowCount)
        let rows = max(1, lengths.max() ?? 0)
        let points = (0..<rows).map { row in columns.indices.map { row < lengths[$0] ? columns[$0].values[row] : .missing } }
        return [
            .init(section: section, title: layout.rawValue + " " + annotation.rawValue, headers: columns.map(\.name), rows: points),
            .init(section: section, title: "Статистики", headers: header, rows: statistics)
        ]
    }

    public static func isPlotTable(_ table: MinitabProjectTable) -> Bool { table.section == section }

    public init?(tables: [MinitabProjectTable]) {
        let matching = tables.filter(Self.isPlotTable)
        guard matching.count == 2,
              let settings = matching.first?.title?.split(separator: " "), settings.count == 2,
              let layout = Layout(rawValue: String(settings[0])), let annotation = Annotation(rawValue: String(settings[1])) else { return nil }
        let source = matching[0], stats = matching[1]
        let count = source.headers.count
        guard (2...20).contains(count), source.rows.count <= WorkbookReading.maxCells / count,
              source.rows.allSatisfy({ $0.count == count }),
              stats.title == "Статистики", stats.headers == Self.header,
              stats.rows.count == count * (count - 1) / 2,
              stats.rows.allSatisfy({ $0.count == Self.header.count }),
              (source.rows + stats.rows).allSatisfy({ $0.allSatisfy { $0 == .missing || $0.number?.isFinite == true } }) else { return nil }
        self.layout = layout
        self.annotation = annotation
        names = source.headers
        columns = names.indices.map { column in source.rows.map { $0[column].number } }
        statistics = stats.rows
    }

    public func summary(row: Int, column: Int) -> String? {
        guard annotation != .NOSTATS, names.indices.contains(row), names.indices.contains(column), row != column else { return nil }
        let high = max(row, column), low = min(row, column)
        let values = statistics[high * (high - 1) / 2 + low]
        guard let coefficient = values[0].number else { return "r = —" }
        let format = FloatingPointFormatStyle<Double>.number.precision(.fractionLength(3))
        let title = "r = " + coefficient.formatted(format)
        if annotation == .RPVALUES, let probability = values[3].number {
            return title + " · p = " + probability.formatted(format)
        }
        if annotation == .RCIS, let lower = values[1].number, let upper = values[2].number {
            return title + " · [" + lower.formatted(format) + "; " + upper.formatted(format) + "]"
        }
        return title
    }
}
