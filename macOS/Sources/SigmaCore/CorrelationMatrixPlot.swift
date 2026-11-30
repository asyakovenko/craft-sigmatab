import Foundation

public struct CorrelationMatrixPlot {
    public enum Layout: String { case LL, UR, FULL }
    public enum Annotation: String { case R, RPVALUES, RCIS, NOSTATS }

    public let layout: Layout
    public let annotation: Annotation
    public let names: [String]
    public let columns: [[Double?]]
    public let boundaryLabels: Bool
    public let rowVariables: Int?
    public var isStandalone: Bool { statistics.isEmpty }
    /// Entries are ordered by row of the lower triangle, with the diagonal excluded.
    private let statistics: [[Cell]]

    private static let section = "Матрица диаграмм рассеяния"
    private static let header = ["Корреляция", "Нижняя граница", "Верхняя граница", "p-value"]

    static func tables(columns: [Column], layout: Layout, annotation: Annotation, statistics: [[Cell]] = [],
                       rowVariables: Int? = nil, boundaryLabels: Bool = true) -> [MinitabProjectTable] {
        let lengths = columns.map(\.dataRowCount)
        let rows = max(1, lengths.max() ?? 0)
        let points = (0..<rows).map { row in columns.indices.map { row < lengths[$0] ? columns[$0].values[row] : .missing } }
        var title = layout.rawValue + " " + annotation.rawValue
        if let rowVariables { title += " Y" + String(rowVariables) }
        if !boundaryLabels { title += " DIAGONAL" }
        let source = MinitabProjectTable(section: section, title: title, headers: columns.map(\.name), rows: points)
        if statistics.isEmpty { return [source] }
        return [source, .init(section: section, title: "Статистики", headers: header, rows: statistics)]
    }

    public static func isPlotTable(_ table: MinitabProjectTable) -> Bool { table.section == section }

    public init?(tables: [MinitabProjectTable]) {
        let matching = tables.filter(Self.isPlotTable)
        guard (1...2).contains(matching.count), let source = matching.first,
              let settings = source.title?.split(separator: " "), (2...3).contains(settings.count),
              let layout = Layout(rawValue: String(settings[0])),
              let annotation = Annotation(rawValue: String(settings[1])) else { return nil }
        let count = source.headers.count
        var split: Int?
        var boundary = true
        if settings.count == 3 {
            guard annotation == .NOSTATS, matching.count == 1 else { return nil }
            let option = settings[2]
            if option == "DIAGONAL" {
                boundary = false
            } else {
                guard option.first == "Y", let y = Int(option.dropFirst()), (1...20).contains(y),
                      (1...20).contains(count - y), layout == .FULL else { return nil }
                split = y
            }
        }
        guard (2...(split == nil ? 20 : 40)).contains(count), source.rows.count <= WorkbookReading.maxCells / count,
              source.rows.allSatisfy({ $0.count == count && Self.isNumeric($0) }) else { return nil }
        if matching.count == 2 {
            let stats = matching[1]
            guard stats.title == "Статистики", stats.headers == Self.header,
                  stats.rows.count == count * (count - 1) / 2,
                  stats.rows.allSatisfy({ $0.count == Self.header.count && Self.isNumeric($0) }) else { return nil }
            statistics = stats.rows
        } else {
            guard annotation == .NOSTATS else { return nil }
            statistics = []
        }
        self.layout = layout
        self.annotation = annotation
        names = source.headers
        columns = names.indices.map { column in source.rows.map { $0[column].number } }
        rowVariables = split
        boundaryLabels = boundary
    }

    private static func isNumeric(_ row: [Cell]) -> Bool {
        row.allSatisfy { $0 == .missing || $0.number?.isFinite == true }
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
