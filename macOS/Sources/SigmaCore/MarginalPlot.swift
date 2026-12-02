import Foundation

public struct MarginalPlot {
    public static let title = "Диаграмма рассеяния с распределениями"

    public enum Style: Int, CaseIterable {
        case histogram = 1, box, dots
        public var title: String {
            switch self {
            case .histogram: "Гистограммы"
            case .box: "Диаграммы размаха"
            case .dots: "Точечные диаграммы"
            }
        }
    }

    public enum Margins: Int, CaseIterable {
        case both, x, y, none
        public var title: String {
            switch self {
            case .both: "Оси X и Y"
            case .x: "Только X"
            case .y: "Только Y"
            case .none: "Без распределений"
            }
        }
        public var showsX: Bool { self == .both || self == .x }
        public var showsY: Bool { self == .both || self == .y }
    }

    public struct Point {
        public let x: Double
        public let y: Double
        public let count: Int
    }

    public struct Axis {
        public let name: String
        public let dateDisplay: Column.DateDisplay?
        public let domain: ClosedRange<Double>
        public let bins: [HistogramBin]
        public let box: BoxPlotSummary?
        public let grid: Bool
        public let minorGrid: Bool
        public let references: [Double]
    }

    private enum Section: String, CaseIterable {
        case scatter = "MARGPLOT · Наблюдения"
        case x = "MARGPLOT · Распределение X", y = "MARGPLOT · Распределение Y"
        case xReferences = "MARGPLOT · Опорные линии X", yReferences = "MARGPLOT · Опорные линии Y"
    }

    private static let binsHeader = ["Нижняя граница", "Верхняя граница", "Частота"]
    private static let boxHeader = ["Нижний ус", "Q1", "Медиана", "Q3", "Верхний ус", "Выброс"]
    private static let referenceHeader = ["Значение"]
    public let points: [Point]
    public let style: Style
    public let margins: Margins
    public let x: Axis
    public let y: Axis

    public static func isPlotTable(_ table: MinitabProjectTable) -> Bool {
        table.section.flatMap(Section.init(rawValue:)) != nil
    }

    public init?(tables: [MinitabProjectTable]) {
        var parts: [Section: MinitabProjectTable] = [:]
        for table in tables {
            guard let key = table.section.flatMap(Section.init(rawValue:)) else { continue }
            guard parts.updateValue(table, forKey: key) == nil else { return nil }
        }
        guard let scatter = parts[.scatter], scatter.headers.count == 3,
              (1...WorkbookReading.maxCells / 3).contains(scatter.rows.count),
              let settings = scatter.title?.split(separator: " "), settings.count == 6,
              let styleCode = Int(settings[0]), let style = Style(rawValue: styleCode),
              let sideCode = Int(settings[1]), let margins = Margins(rawValue: sideCode) else { return nil }
        let points = scatter.rows.compactMap { row -> Point? in
            guard row.count == 3, let x = row[0].number, x.isFinite, let y = row[1].number, y.isFinite,
                  let raw = row[2].number, let count = Int(exactly: raw), (1...WorkbookReading.maxCells).contains(count) else { return nil }
            return .init(x: x, y: y, count: count)
        }
        guard points.count == scatter.rows.count else { return nil }
        let total = points.reduce(0) { $0 + $1.count }
        guard total <= WorkbookReading.maxCells else { return nil }

        func axis(_ horizontal: Bool, values: [Double], visible: Bool) -> Axis? {
            let panel = parts[horizontal ? .x : .y]
            guard (panel != nil) == visible, var minimum = values.min(), var maximum = values.max() else { return nil }
            let dateCode = String(settings[horizontal ? 2 : 3])
            let date = Column.DateDisplay(rawValue: dateCode)
            guard date != nil || dateCode == "-" else { return nil }
            guard let grid = Int(settings[horizontal ? 4 : 5]), (0...3).contains(grid) else { return nil }
            let lines = parts[horizontal ? .xReferences : .yReferences]
            let references = lines?.rows.compactMap { $0.first?.number }.filter(\.isFinite) ?? []
            guard lines == nil || (lines?.headers == Self.referenceHeader && references.count == lines?.rows.count && references.count <= 2048) else { return nil }
            var bins: [HistogramBin] = []
            var box: BoxPlotSummary?
            if let panel {
                if style == .box {
                    guard panel.headers == Self.boxHeader, let first = panel.rows.first, first.count == 6,
                          let low = first[0].number, let q1 = first[1].number, let median = first[2].number,
                          let q3 = first[3].number, let high = first[4].number else { return nil }
                    let outliers = panel.rows.dropFirst().compactMap { $0.count == 6 ? $0[5].number : nil }
                    guard outliers.count == panel.rows.count - 1, outliers.count <= total else { return nil }
                    let summary = BoxPlotSummary(low: low, lowerQuartile: q1, median: median, upperQuartile: q3, high: high, outliers: outliers)
                    guard summary.isValid else { return nil }
                    box = summary
                } else {
                    guard panel.headers == Self.binsHeader, (1...2_048).contains(panel.rows.count) else { return nil }
                    bins = panel.rows.compactMap { row -> HistogramBin? in
                        guard row.count == 3, let low = row[0].number, low.isFinite, let high = row[1].number,
                              high.isFinite, low < high, let raw = row[2].number, let count = Int(exactly: raw),
                              (0...total).contains(count) else { return nil }
                        return .init(lower: low, upper: high, count: count)
                    }
                    guard bins.count == panel.rows.count, bins.reduce(0, { $0 + $1.count }) == total,
                          zip(bins, bins.dropFirst()).allSatisfy({ $0.upper == $1.lower }),
                          let leading = bins.first, let trailing = bins.last else { return nil }
                    minimum = min(minimum, leading.lower)
                    maximum = max(maximum, trailing.upper)
                }
            }
            // A reference outside the observed range remains visible.
            minimum = min(minimum, references.min() ?? minimum)
            maximum = max(maximum, references.max() ?? maximum)
            let span = maximum - minimum
            let radius = span == 0 ? max(0.5, minimum.ulp * 4) : span / 24
            let low = minimum - radius
            let high = maximum + radius
            guard low.isFinite, high.isFinite, high > low, (high - low).isFinite else { return nil }
            return .init(name: scatter.headers[horizontal ? 0 : 1], dateDisplay: date, domain: low...high,
                         bins: bins, box: box, grid: grid & 1 != 0, minorGrid: grid & 2 != 0, references: references)
        }

        guard let x = axis(true, values: points.map(\.x), visible: margins.showsX),
              let y = axis(false, values: points.map(\.y), visible: margins.showsY) else { return nil }
        self.style = style
        self.margins = margins
        self.x = x
        self.y = y
        self.points = points
    }

    struct Options {
        var style = Style.histogram
        var margins = Margins.both
        var xLabel: String?
        var yLabel: String?
        var xGrid = true
        var yGrid = true
        var xMinorGrid = false
        var yMinorGrid = false
        var xReferences: [Double] = []
        var yReferences: [Double] = []
    }

    static func tables(x: Column, y: Column, frequency: Column?, selectedRows: Set<Int>?, exclude: Bool,
                       options: Options, cancellation: () throws -> Void) throws -> [MinitabProjectTable] {
        let length = x.dataRowCount
        guard x.kind != .text, y.kind != .text, length == y.dataRowCount,
              frequency == nil || (frequency?.kind == .numeric && frequency?.dataRowCount == length) else {
            throw SigmaError.invalid("Столбцы X, Y и частот должны содержать одинаковое число строк. Для осей выберите числовые столбцы или даты.")
        }
        let xs = x.sampleNumbers, ys = y.sampleNumbers, counts = frequency?.sampleNumbers
        var total = 0
        var points: [Point] = []
        for row in 0..<length {
            if row.isMultiple(of: 1024) { try cancellation() }
            if let selectedRows, selectedRows.contains(row + 1) == exclude { continue }
            guard xs.indices.contains(row), ys.indices.contains(row), let x = xs[row], let y = ys[row] else { continue }
            guard x.isFinite, y.isFinite else { throw Statistics.rangeError }
            let count: Int
            if let counts {
                guard counts.indices.contains(row), let value = counts[row] else { continue }
                guard let weight = Int(exactly: value), weight >= 0 else {
                    throw SigmaError.invalid("Частота в строке \(row + 1) должна быть целым неотрицательным числом.")
                }
                count = weight
            } else {
                count = 1
            }
            if count == 0 { continue }
            guard count <= WorkbookReading.maxCells - total, points.count < WorkbookReading.maxCells / 3 else {
                throw Statistics.rangeError
            }
            total += count
            points.append(.init(x: x, y: y, count: count))
        }
        guard !points.isEmpty else { throw SigmaError.invalid("Для графика нужна хотя бы одна полная пара X и Y.") }
        func dateCode(_ column: Column) -> String {
            column.kind == .dateSerial ? (column.dateDisplay ?? .date).rawValue : "-"
        }
        let xGrid = (options.xGrid ? 1 : 0) + (options.xMinorGrid ? 2 : 0)
        let yGrid = (options.yGrid ? 1 : 0) + (options.yMinorGrid ? 2 : 0)
        let settings = [String(options.style.rawValue), String(options.margins.rawValue), dateCode(x), dateCode(y),
                        String(xGrid), String(yGrid)].joined(separator: " ")
        var tables = [MinitabProjectTable(section: Section.scatter.rawValue, title: settings,
                                         headers: [options.xLabel ?? x.name, options.yLabel ?? y.name, "Частота"],
                                         rows: points.map { [.number($0.x), .number($0.y), .number(Double($0.count))] })]
        func panel(_ section: Section, coordinate: KeyPath<Point, Double>) throws -> MinitabProjectTable {
            try cancellation()
            let values = points.flatMap { Array(repeating: $0[keyPath: coordinate], count: $0.count) }
            if options.style == .box, let box = BoxPlotSummary.fit(values, whiskersAtObservations: true) {
                let summary: [Cell] = [box.low, box.lowerQuartile, box.median, box.upperQuartile, box.high].map(Cell.number) + [.missing]
                let outliers = box.outliers.map { Array(repeating: Cell.missing, count: 5) + [.number($0)] }
                return .init(section: section.rawValue, title: nil, headers: Self.boxHeader, rows: [summary] + outliers)
            }
            let sample = values.map(Optional.some)
            let bins: [HistogramBin]
            if options.style == .dots, let lower = values.min(), let upper = values.max(), upper > lower {
                let cells = min(48, max(12, Int(sqrt(Double(values.count)) * 4)))
                let edges = (0...cells).map { index in
                    let fraction = Double(index) / Double(cells)
                    return lower * (1 - fraction) + upper * fraction
                }
                let unique = Set(edges).sorted()
                bins = try Statistics.histogram(sample, cutpoints: unique)
            } else {
                bins = try HistogramAnalysis.automaticHistogram(sample)
            }
            return .init(section: section.rawValue, title: nil, headers: Self.binsHeader,
                         rows: bins.map { [.number($0.lower), .number($0.upper), .number(Double($0.count))] })
        }
        if options.margins.showsX { tables.append(try panel(.x, coordinate: \.x)) }
        if options.margins.showsY { tables.append(try panel(.y, coordinate: \.y)) }
        for (section, values) in [(Section.xReferences, options.xReferences), (.yReferences, options.yReferences)] where !values.isEmpty {
            tables.append(.init(section: section.rawValue, title: nil, headers: Self.referenceHeader,
                                rows: values.map { [.number($0)] }))
        }
        guard tables.reduce(0, { $0 + $1.rows.count * $1.headers.count }) <= WorkbookReading.maxCells,
              MarginalPlot(tables: tables) != nil else { throw Statistics.rangeError }
        return tables
    }
}
