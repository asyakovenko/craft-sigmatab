import Foundation

public struct MarginalPlot {
    public static let title = "Диаграмма рассеяния с распределениями"

    public enum Style: Int, CaseIterable, Codable {
        case histogram = 1, box, dots
        public var title: String {
            switch self {
            case .histogram: "Гистограммы"
            case .box: "Диаграммы размаха"
            case .dots: "Точечные диаграммы"
            }
        }
    }

    public enum Margins: Int, CaseIterable, Codable {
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
        public let group: Int
    }

    public struct RegressionLine {
        public let group: Int?
        public let xStart: Double
        public let yStart: Double
        public let xEnd: Double
        public let yEnd: Double
    }

    public struct SymbolStyle: Hashable {
        public let type: Int?
        public let color: Int?
        public let size: Double?
    }

    public struct AxisDisplay: Codable, Equatable, Sendable {
        public let line: Bool
        public let majorTicks: Bool
        public let majorLabels: Bool
        public let minorTicks: Bool
        public init(line: Bool, majorTicks: Bool, majorLabels: Bool, minorTicks: Bool) {
            self.line = line; self.majorTicks = majorTicks; self.majorLabels = majorLabels; self.minorTicks = minorTicks
        }
        static let lowDefault = AxisDisplay(line: true, majorTicks: true, majorLabels: true, minorTicks: false)
        static let highDefault = AxisDisplay(line: true, majorTicks: false, majorLabels: false, minorTicks: false)
        var cells: [Cell] { [line, majorTicks, majorLabels, minorTicks].map { .number($0 ? 1 : 0) } }
        init(_ cells: ArraySlice<Cell>) {
            let values = cells.map { $0.number == 1 }
            self.init(line: values[0], majorTicks: values[1], majorLabels: values[2], minorTicks: values[3])
        }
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
        public let ticks: [Double]?
        public let majorTickCount: Int?
        public let minorTickCount: Int?
        public let lowDisplay: AxisDisplay
        public let highDisplay: AxisDisplay
    }

    private enum Section: String, CaseIterable {
        case scatter = "MARGPLOT · Наблюдения"
        case observationRows = "PLOT · Строки листа"
        case groups = "PLOT · Группы", regression = "PLOT · Линии регрессии"
        case x = "MARGPLOT · Распределение X", y = "MARGPLOT · Распределение Y"
        case xReferences = "MARGPLOT · Опорные линии X", yReferences = "MARGPLOT · Опорные линии Y"
        case decoration = "MARGPLOT · Подписи"
        case scale = "MARGPLOT · Границы шкал"
        case xTicks = "MARGPLOT · Деления X", yTicks = "MARGPLOT · Деления Y"
        case majorTicks = "MARGPLOT · Число основных делений"
        case minorTicks = "MARGPLOT · Дополнительные деления"
        case lowDisplay = "MARGPLOT · Нижняя и левая шкалы"
        case highDisplay = "MARGPLOT · Верхняя и правая шкалы"
        case symbol = "MARGPLOT · Символ"
        case pointSymbols = "PLOT · Символы точек"
    }

    private static let binsHeader = ["Нижняя граница", "Верхняя граница", "Частота"]
    private static let boxHeader = ["Нижний ус", "Q1", "Медиана", "Q3", "Верхний ус", "Выброс"]
    private static let referenceHeader = ["Значение"]
    private static let regressionHeaders = ["Группа", "X начала", "Y начала", "X конца", "Y конца"]
    private static let lowDisplayHeaders = ["X линия", "X отметки", "X подписи", "X мелкие", "Y линия", "Y отметки", "Y подписи", "Y мелкие"]
    private static func minorGridFits(_ count: Int?, majorCount: Int, enabled: Bool) -> Bool {
        // shortcut: максимум 32 000 дополнительных линий на ось; расширять после проверки производительности.
        guard enabled, let count else { return true }
        return count <= 32_000 / max(1, majorCount - 1)
    }
    public let points: [Point]
    public let observationRows: [Int]?
    public let groupLabels: [String]
    public let groupTitle: String?
    public let regressionLines: [RegressionLine]
    public let showsSymbols: Bool
    public let showsHistogramLabels: Bool
    public let symbolStyle: SymbolStyle?
    public let pointSymbols: [SymbolStyle]?
    public let subtitles: [String]
    public let footnotes: [String]
    public let style: Style
    public let margins: Margins
    public let x: Axis
    public let y: Axis

    public static func isPlotTable(_ table: MinitabProjectTable) -> Bool {
        table.section.flatMap(Section.init(rawValue:)) != nil
    }

    public static func assistantPanels(in tables: [MinitabProjectTable]) -> [(range: Range<Int>, name: String, plot: Self)] {
        tables.indices.compactMap { index in
            guard tables[index].section == AssistantGraphicalAnalysis.scatterPanelSection,
                  let title = tables[index].title else { return nil }
            let parts = tables.indices.dropFirst(index + 1).prefix { isPlotTable(tables[$0]) }
            guard let last = parts.last, let plot = Self(tables: parts.map { tables[$0] }) else { return nil }
            return (index..<(last + 1), title, plot)
        }
    }

    public init?(importedGraph graph: MinitabProjectGraph) {
        guard graph.marginalHistogram == true, let xy = graph.xy, xy.series.count == 1,
              !xy.connected, xy.referenceX == nil, xy.referenceY == nil, xy.marginalReferencesIncomplete != true,
              xy.equalityLine != true, xy.separatePanels != true,
              xy.xBounds?.isValid != false, xy.yBounds?.isValid != false,
              (xy.xBounds == nil) == (xy.yBounds == nil),
              let histograms = graph.histograms, histograms.count == 2,
              histograms[0].xAxis == xy.xAxis, histograms[1].xAxis == xy.yAxis,
              histograms.allSatisfy({ $0.panels.count == 1 && $0.panels[0].fit.isEmpty }) else { return nil }
        let scatter = MinitabProjectTable(section: Section.scatter.rawValue,
            title: "1 0 - - \(xy.xGrid == true ? 1 : 0) \(xy.yGrid == true ? 1 : 0)",
            headers: [xy.xAxis, xy.yAxis, "Частота"],
            rows: xy.series[0].points.map { [.number($0.x), .number($0.y), .number(1)] })
        func panel(_ section: Section, _ histogram: MinitabProjectGraph.Histogram) -> MinitabProjectTable {
            MinitabProjectTable(section: section.rawValue, title: nil, headers: Self.binsHeader,
                rows: histogram.panels[0].bins.map { [.number($0.lower), .number($0.upper), .number(Double($0.count))] })
        }
        var tables = [scatter, panel(.x, histograms[0]), panel(.y, histograms[1])]
        for (section, references) in [(Section.xReferences, xy.xReferenceValues), (.yReferences, xy.yReferenceValues)] {
            if let references, !references.isEmpty {
                tables.append(.init(section: section.rawValue, title: nil, headers: Self.referenceHeader,
                                    rows: references.map { [.number($0)] }))
            }
        }
        let captions = (xy.subtitles ?? []).map { [Cell.text("SUBTITLE"), .text($0)] }
            + (xy.footnotes ?? []).map { [Cell.text("FOOTNOTE"), .text($0)] }
        if !captions.isEmpty {
            tables.append(.init(section: Section.decoration.rawValue, title: nil, headers: ["Тип", "Текст"], rows: captions))
        }
        for (section, x, y, fallback) in [
            (Section.lowDisplay, xy.xLowDisplay, xy.yLowDisplay, AxisDisplay.lowDefault),
            (.highDisplay, xy.xHighDisplay, xy.yHighDisplay, AxisDisplay.highDefault)
        ] where x != nil || y != nil {
            tables.append(.init(section: section.rawValue, title: nil, headers: Self.lowDisplayHeaders,
                                rows: [(x ?? fallback).cells + (y ?? fallback).cells]))
        }
        if xy.markerType != nil || xy.markerSize != nil {
            tables.append(.init(section: Section.symbol.rawValue, title: nil, headers: ["Тип", "Цвет", "Размер"],
                                rows: [[xy.markerType.map { .number(Double($0)) } ?? .missing, .missing,
                                        xy.markerSize.map(Cell.number) ?? .missing]]))
        }
        if let x = xy.xBounds, let y = xy.yBounds, x.isValid, y.isValid {
            tables.append(.init(section: Section.scale.rawValue, title: nil,
                headers: ["X от", "X до", "Y от", "Y до"],
                rows: [[.number(x.lower), .number(x.upper), .number(y.lower), .number(y.upper)]]))
        }
        for (section, ticks) in [(Section.xTicks, xy.xTicks), (.yTicks, xy.yTicks)] {
            if let ticks { tables.append(.init(section: section.rawValue, title: nil, headers: Self.referenceHeader,
                                              rows: ticks.map { [.number($0)] })) }
        }
        self.init(tables: tables)
    }

    public init?(tables: [MinitabProjectTable]) {
        var parts: [Section: MinitabProjectTable] = [:]
        for table in tables {
            guard let key = table.section.flatMap(Section.init(rawValue:)) else { continue }
            guard parts.updateValue(table, forKey: key) == nil else { return nil }
        }
        if let symbol = parts[.symbol] {
            guard symbol.title == nil, symbol.headers == ["Тип", "Цвет", "Размер"],
                  symbol.rows.count == 1, let row = symbol.rows.first, row.count == 3,
                  row.contains(where: { $0 != .missing }) else { return nil }
            let type = row[0].number.flatMap(Int.init(exactly:))
            let color = row[1].number.flatMap(Int.init(exactly:))
            let size = row[2].number
            guard (row[0] == .missing || type.map({ (1...30).contains($0) }) == true),
                  (row[1] == .missing || color.map(BubblePlot.validColor) == true),
                  (row[2] == .missing || size.map({ $0.isFinite && (0.01...100).contains($0) }) == true) else { return nil }
            symbolStyle = .init(type: type, color: color, size: size)
        } else {
            symbolStyle = nil
        }
        let decoration = parts[.decoration]
        var subtitles: [String] = [], footnotes: [String] = []
        if let decoration {
            guard decoration.title == nil, decoration.headers == ["Тип", "Текст"], !decoration.rows.isEmpty else { return nil }
            for row in decoration.rows {
                guard row.count == 2, case .text(let kind) = row[0], case .text(let value) = row[1] else { return nil }
                switch kind {
                case "SUBTITLE": subtitles.append(value)
                case "FOOTNOTE": footnotes.append(value)
                default: return nil
                }
            }
        }
        self.subtitles = subtitles
        self.footnotes = footnotes
        let scale = parts[.scale]
        if let scale {
            guard scale.title == nil, scale.headers == ["X от", "X до", "Y от", "Y до"],
                  scale.rows.count == 1, scale.rows[0].count == 4,
                  scale.rows[0].contains(where: { $0 != .missing }),
                  scale.rows[0].allSatisfy({ $0 == .missing || $0.number?.isFinite == true }) else { return nil }
        }
        let majorTicks = parts[.majorTicks]
        if let majorTicks {
            guard majorTicks.title == nil, majorTicks.headers == ["X", "Y"], majorTicks.rows.count == 1,
                  majorTicks.rows[0].count == 2, majorTicks.rows[0].contains(where: { $0 != .missing }),
                  majorTicks.rows[0].allSatisfy({ cell in
                      cell == .missing || cell.number.flatMap(Int.init(exactly:)).map { (2...2048).contains($0) } == true
                  }) else { return nil }
        }
        let minorTicks = parts[.minorTicks]
        if let minorTicks {
            guard minorTicks.title == nil, minorTicks.headers == ["X", "Y"], minorTicks.rows.count == 1,
                  minorTicks.rows[0].count == 2, minorTicks.rows[0].contains(where: { $0 != .missing }),
                  minorTicks.rows[0].allSatisfy({ cell in
                      cell == .missing || cell.number.flatMap(Int.init(exactly:)).map { (0...WorkbookReading.maxCells).contains($0) } == true
                  }) else { return nil }
        }
        let lowDisplay = parts[.lowDisplay]
        let highDisplay = parts[.highDisplay]
        for display in [lowDisplay, highDisplay].compactMap({ $0 }) {
            guard display.title == nil, display.headers == Self.lowDisplayHeaders,
                  display.rows.count == 1, display.rows[0].count == 8,
                  display.rows[0].allSatisfy({ $0.number == 0 || $0.number == 1 }) else { return nil }
        }
        let grouping = parts[.groups]
        let labels = grouping?.rows.compactMap { row -> String? in
            guard row.count == 1, case .text(let label) = row[0], !label.isEmpty else { return nil }
            return label
        } ?? []
        guard grouping == nil || (grouping?.headers == ["Группа"] && labels.count == grouping?.rows.count && !labels.isEmpty) else { return nil }
        let width = grouping == nil ? 3 : 4
        guard let scatter = parts[.scatter], scatter.headers.count == width,
              (1...WorkbookReading.maxCells / width).contains(scatter.rows.count),
              let settings = scatter.title?.split(separator: " "), (6...8).contains(settings.count),
              let styleCode = Int(settings[0]), let style = Style(rawValue: styleCode),
              let sideCode = Int(settings[1]), let margins = Margins(rawValue: sideCode) else { return nil }
        let symbols = settings.count == 6 || settings[6] == "1"
        let histogramLabels = settings.count == 8
        guard (settings.count == 6 || settings[6] == "0" || settings[6] == "1"),
              (!histogramLabels || (settings[7] == "1" && symbols && margins != .none)),
              margins == .none || (grouping == nil && parts[.regression] == nil && (settings.count == 6 || histogramLabels)) else { return nil }
        let points = scatter.rows.compactMap { row -> Point? in
            guard row.count == width, let x = row[0].number, x.isFinite, let y = row[1].number, y.isFinite,
                  let raw = row[2].number, let count = Int(exactly: raw), (1...WorkbookReading.maxCells).contains(count) else { return nil }
            if grouping == nil { return .init(x: x, y: y, count: count, group: 0) }
            guard let rawGroup = row[3].number, let group = Int(exactly: rawGroup), labels.indices.contains(group) else { return nil }
            return .init(x: x, y: y, count: count, group: group)
        }
        guard points.count == scatter.rows.count else { return nil }
        if let symbols = parts[.pointSymbols] {
            guard margins == .none, symbols.title == nil, symbols.headers == ["Тип", "Цвет", "Размер"],
                  symbols.rows.count == points.count else { return nil }
            var styles: [SymbolStyle] = []
            for row in symbols.rows {
                guard row.count == 3 else { return nil }
                let type = row[0].number.flatMap(Int.init(exactly:))
                let color = row[1].number.flatMap(Int.init(exactly:))
                let size = row[2].number
                guard (row[0] == .missing || type.map({ (1...30).contains($0) }) == true),
                      (row[1] == .missing || color.map(BubblePlot.validColor) == true),
                      (row[2] == .missing || size.map({ $0.isFinite && (0.01...100).contains($0) }) == true) else { return nil }
                styles.append(.init(type: type, color: color, size: size))
            }
            pointSymbols = styles
        } else { pointSymbols = nil }
        let sourceRows = parts[.observationRows]?.rows.compactMap { row -> Int? in
            guard row.count == 1, let number = row.first?.number, let index = Int(exactly: number),
                  (1...WorkbookReading.maxCells).contains(index) else { return nil }
            return index
        }
        observationRows = sourceRows.flatMap { rows in
            guard parts[.observationRows]?.headers == ["Строка"], parts[.observationRows]?.rows.count == points.count,
                  rows.count == points.count, zip(rows, rows.dropFirst()).allSatisfy(<) else { return nil }
            return rows
        }
        var total = 0
        for point in points {
            guard point.count <= WorkbookReading.maxCells - total else { return nil }
            total += point.count
        }
        let fits = parts[.regression]
        let lines = fits?.rows.compactMap { row -> RegressionLine? in
            guard row.count == 5, let firstX = row[1].number, let firstY = row[2].number,
                  let lastX = row[3].number, let lastY = row[4].number,
                  firstX.isFinite, firstY.isFinite, lastX.isFinite, lastY.isFinite, lastX > firstX else { return nil }
            var group: Int?
            if row[0] != .missing {
                guard let raw = row[0].number, let index = Int(exactly: raw), labels.indices.contains(index) else { return nil }
                group = index
            }
            return .init(group: group, xStart: firstX, yStart: firstY, xEnd: lastX, yEnd: lastY)
        } ?? []
        guard fits == nil || (fits?.headers == Self.regressionHeaders && fits?.rows.count == lines.count
                             && Set(lines.map(\.group)).count == lines.count), symbols || !lines.isEmpty else { return nil }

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
            let tickTable = parts[horizontal ? .xTicks : .yTicks]
            let ticks = tickTable?.rows.compactMap { $0.count == 1 ? $0[0].number : nil }.filter(\.isFinite)
            guard tickTable == nil || (tickTable?.title == nil && tickTable?.headers == Self.referenceHeader &&
                  ticks?.count == tickTable?.rows.count && (1...2048).contains(ticks?.count ?? 0)) else { return nil }
            let majorCount = majorTicks?.rows[0][horizontal ? 0 : 1].number.flatMap(Int.init(exactly:))
            guard majorCount == nil || ticks == nil else { return nil }
            let minorCount = minorTicks?.rows[0][horizontal ? 0 : 1].number.flatMap(Int.init(exactly:))
            let display = lowDisplay.map { AxisDisplay($0.rows[0][horizontal ? 0..<4 : 4..<8]) } ?? .lowDefault
            let high = highDisplay.map { AxisDisplay($0.rows[0][horizontal ? 0..<4 : 4..<8]) } ?? .highDefault
            guard Self.minorGridFits(minorCount, majorCount: ticks?.count ?? majorCount ?? 16, enabled: grid & 2 != 0 || display.minorTicks || high.minorTicks) else { return nil }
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
            minimum = min(minimum, ticks?.min() ?? minimum)
            maximum = max(maximum, ticks?.max() ?? maximum)
            guard let automatic = Self.paddedDomain(minimum: minimum, maximum: maximum) else { return nil }
            let start = horizontal ? 0 : 2
            let lower = scale?.rows[0][start].number ?? automatic.lowerBound
            let upper = scale?.rows[0][start + 1].number ?? automatic.upperBound
            guard lower.isFinite, upper.isFinite, upper > lower, (upper - lower).isFinite else { return nil }
            let domain = lower...upper
            return .init(name: scatter.headers[horizontal ? 0 : 1], dateDisplay: date, domain: domain,
                         bins: bins, box: box, grid: grid & 1 != 0, minorGrid: grid & 2 != 0, references: references, ticks: ticks, majorTickCount: majorCount, minorTickCount: minorCount, lowDisplay: display, highDisplay: high)
        }

        guard let x = axis(true, values: points.map(\.x) + lines.flatMap { [$0.xStart, $0.xEnd] }, visible: margins.showsX),
              let y = axis(false, values: points.map(\.y) + lines.flatMap { [$0.yStart, $0.yEnd] }, visible: margins.showsY) else { return nil }
        self.style = style
        self.margins = margins
        self.x = x
        self.y = y
        self.points = points
        self.groupLabels = labels
        self.groupTitle = grouping?.title
        self.regressionLines = lines
        self.showsSymbols = symbols
        self.showsHistogramLabels = histogramLabels
    }

    static func paddedDomain(minimum: Double, maximum: Double) -> ClosedRange<Double>? {
        let span = maximum - minimum
        let radius = span == 0 ? max(0.5, minimum.ulp * 4) : span / 24
        let low = minimum - radius, high = maximum + radius
        guard low.isFinite, high.isFinite, high > low, (high - low).isFinite else { return nil }
        return low...high
    }

    struct Options {
        var style = Style.histogram
        var margins = Margins.both
        var groupColumns: [Column] = []
        var regress = false
        var regressByGroup = false
        var showsSymbols = true
        var showsHistogramLabels = false
        var symbolType: Int?
        var symbolColor: Int?
        var symbolSize: Double?
        var symbolTypes: [Int?]?
        var symbolColors: [Int?]?
        var symbolSizes: [Double?]?
        var symbolGroupMode = false
        var subtitles: [String] = []
        var footnotes: [String] = []
        var xMinimum: Double?
        var xMaximum: Double?
        var yMinimum: Double?
        var yMaximum: Double?
        var xTicks: [Double]?
        var yTicks: [Double]?
        var xMajorTickCount: Int?
        var yMajorTickCount: Int?
        var xMinorTickCount: Int?
        var yMinorTickCount: Int?
        var xLowDisplay: AxisDisplay?
        var yLowDisplay: AxisDisplay?
        var xHighDisplay: AxisDisplay?
        var yHighDisplay: AxisDisplay?
        var xLabel: String?
        var yLabel: String?
        var xGrid = true
        var yGrid = true
        var xMinorGrid = false
        var yMinorGrid = false
        var xReferences: [Double] = []
        var yReferences: [Double] = []
    }

    private static func regression(_ points: [Point], cancellation: () throws -> Void) throws -> RegressionLine? {
        guard let first = points.first else { return nil }
        var low = first.x, high = first.x, yScale = 0.0
        for (index, point) in points.enumerated() {
            if index.isMultiple(of: 1024) { try cancellation() }
            low = min(low, point.x)
            high = max(high, point.x)
            yScale = max(yScale, abs(point.y))
        }
        guard let coding = LinearRegressionModel.InputCoding(low: low, high: high) else { return nil }
        let scale = yScale == 0 ? 1 : yScale
        let origin = first.y / scale
        func x(_ point: Point) -> Double { (point.x - coding.midpoint) / coding.halfSpan }
        func y(_ point: Point) -> Double { point.y / scale - origin }
        let total = Double(points.reduce(0) { $0 + $1.count })
        var meanX = 0.0, meanY = 0.0
        for (index, point) in points.enumerated() {
            if index.isMultiple(of: 1024) { try cancellation() }
            let weight = Double(point.count) / total
            meanX += x(point) * weight
            meanY += y(point) * weight
        }
        var xx = 0.0, xy = 0.0
        for (index, point) in points.enumerated() {
            if index.isMultiple(of: 1024) { try cancellation() }
            let dx = x(point) - meanX
            let weight = Double(point.count) / total
            xx += dx * dx * weight
            xy += dx * (y(point) - meanY) * weight
        }
        guard xx > 0 else { return nil }
        let slope = xy / xx
        let start = (origin + meanY + slope * ((low - coding.midpoint) / coding.halfSpan - meanX)) * scale
        let end = (origin + meanY + slope * ((high - coding.midpoint) / coding.halfSpan - meanX)) * scale
        guard start.isFinite, end.isFinite else { throw Statistics.rangeError }
        return .init(group: nil, xStart: low, yStart: start, xEnd: high, yEnd: end)
    }

    static func tables(x: Column, y: Column, frequency: Column?, selectedRows: Set<Int>?, exclude: Bool,
                       options: Options, sourceRowIndices: [Int]? = nil,
                       cancellation: () throws -> Void) throws -> [MinitabProjectTable] {
        guard minorGridFits(options.xMinorTickCount, majorCount: options.xTicks?.count ?? options.xMajorTickCount ?? 16, enabled: options.xMinorGrid || options.xLowDisplay?.minorTicks == true || options.xHighDisplay?.minorTicks == true),
              minorGridFits(options.yMinorTickCount, majorCount: options.yTicks?.count ?? options.yMajorTickCount ?? 16, enabled: options.yMinorGrid || options.yLowDisplay?.minorTicks == true || options.yHighDisplay?.minorTicks == true) else {
            throw SigmaError.invalid("Слишком много дополнительных отметок или линий сетки. Уменьшите число основных или дополнительных делений.")
        }
        let length = x.dataRowCount
        guard sourceRowIndices == nil || sourceRowIndices?.count == length else { throw Statistics.rangeError }
        guard x.kind != .text, y.kind != .text, length == y.dataRowCount,
              frequency == nil || (frequency?.kind == .numeric && frequency?.dataRowCount == length) else {
            throw SigmaError.invalid("Столбцы X, Y и частот должны содержать одинаковое число строк. Для осей выберите числовые столбцы или даты.")
        }
        let xs = x.sampleNumbers, ys = y.sampleNumbers, counts = frequency?.sampleNumbers
        var total = 0
        var points: [Point] = []
        var sourceRows: [[Cell]] = []
        var groups: [[Cell]: Int] = [:]
        var labels: [String] = []
        let grouping = !options.groupColumns.isEmpty
        let width = grouping ? 5 : 4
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
            guard count <= WorkbookReading.maxCells - total, points.count < WorkbookReading.maxCells / width else {
                throw Statistics.rangeError
            }
            total += count
            var group = 0
            if grouping {
                let levels = options.groupColumns.map { column in
                    let value = row < column.values.count ? column.values[row] : Cell.missing
                    return value == .text("") ? .missing : value
                }
                if let index = groups[levels] { group = index }
                else {
                    group = labels.count
                    groups[levels] = group
                    labels.append(zip(options.groupColumns, levels).map { column, value in
                        let label = value == .missing || value == .text("") ? "*" : column.displayText(for: value)
                        return options.groupColumns.count > 1 ? "\(column.name)=\(label)" : label
                    }.joined(separator: ", "))
                }
            }
            points.append(.init(x: x, y: y, count: count, group: group))
            sourceRows.append([.number(Double((sourceRowIndices?[row] ?? row) + 1))])
        }
        guard !points.isEmpty else { throw SigmaError.invalid("Для графика нужна хотя бы одна полная пара X и Y.") }
        if grouping {
            let orders = options.groupColumns.map {
                Dictionary(($0.levelOrder ?? []).enumerated().map { ($0.element, $0.offset) }, uniquingKeysWith: min)
            }
            let ordered = groups.keys.sorted { a, b in
                guard let index = a.indices.first(where: { a[$0] != b[$0] }) else { return false }
                if a[index] == .missing || b[index] == .missing { return a[index] != .missing }
                let aRank = orders[index][a[index]] ?? Int.max, bRank = orders[index][b[index]] ?? Int.max
                return aRank == bRank ? Cell.levelPrecedes(a[index], b[index]) : aRank < bRank
            }
            let permutation = ordered.compactMap { groups[$0] }
            labels = permutation.map { labels[$0] }
            var newIndex = Array(repeating: 0, count: labels.count)
            for (i, old) in permutation.enumerated() { newIndex[old] = i }
            points = points.map { .init(x: $0.x, y: $0.y, count: $0.count, group: newIndex[$0.group]) }
        }
        func dateCode(_ column: Column) -> String {
            column.kind == .dateSerial ? (column.dateDisplay ?? .date).rawValue : "-"
        }
        let xGrid = (options.xGrid ? 1 : 0) + (options.xMinorGrid ? 2 : 0)
        let yGrid = (options.yGrid ? 1 : 0) + (options.yMinorGrid ? 2 : 0)
        var codes = [String(options.style.rawValue), String(options.margins.rawValue), dateCode(x), dateCode(y), String(xGrid), String(yGrid)]
        if options.showsHistogramLabels { codes += ["1", "1"] }
        else if !options.showsSymbols { codes.append("0") }
        var tables = [MinitabProjectTable(section: Section.scatter.rawValue, title: codes.joined(separator: " "),
                                         headers: [options.xLabel ?? x.name, options.yLabel ?? y.name, "Частота"] + (grouping ? ["Группа"] : []),
                                         rows: points.map { point in
            let row: [Cell] = [.number(point.x), .number(point.y), .number(Double(point.count))]
            return grouping ? row + [.number(Double(point.group))] : row
        })]
        tables.append(.init(section: Section.observationRows.rawValue, title: nil, headers: ["Строка"], rows: sourceRows))
        if grouping {
            tables.append(.init(section: Section.groups.rawValue, title: options.groupColumns.map(\.name).joined(separator: ", "),
                                headers: ["Группа"], rows: labels.map { [.text($0)] }))
        }
        if options.regress {
            let samples = options.regressByGroup ? Dictionary(grouping: points, by: \.group) : [0: points]
            let fits = try samples.keys.sorted().compactMap { index -> [Cell]? in
                guard let sample = samples[index], let line = try regression(sample, cancellation: cancellation) else { return nil }
                return [options.regressByGroup ? .number(Double(index)) : .missing,
                        .number(line.xStart), .number(line.yStart), .number(line.xEnd), .number(line.yEnd)]
            }
            guard !fits.isEmpty else {
                throw SigmaError.invalid("Для линии регрессии нужны как минимум два различных значения X в одной группе.")
            }
            tables.append(.init(section: Section.regression.rawValue, title: nil, headers: regressionHeaders, rows: fits))
        }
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
        let decorations = options.subtitles.map { [Cell.text("SUBTITLE"), .text($0)] }
            + options.footnotes.map { [Cell.text("FOOTNOTE"), .text($0)] }
        if !decorations.isEmpty {
            tables.append(.init(section: Section.decoration.rawValue, title: nil, headers: ["Тип", "Текст"], rows: decorations))
        }
        let scale: [Cell] = [options.xMinimum, options.xMaximum, options.yMinimum, options.yMaximum].map { $0.map(Cell.number) ?? .missing }
        if scale.contains(where: { $0 != .missing }) {
            tables.append(.init(section: Section.scale.rawValue, title: nil, headers: ["X от", "X до", "Y от", "Y до"], rows: [scale]))
        }
        for (section, values) in [(Section.xTicks, options.xTicks), (.yTicks, options.yTicks)] {
            if let values {
                tables.append(.init(section: section.rawValue, title: nil, headers: Self.referenceHeader, rows: values.map { [.number($0)] }))
            }
        }
        let major: [Cell] = [options.xMajorTickCount, options.yMajorTickCount].map { $0.map { .number(Double($0)) } ?? .missing }
        if major.contains(where: { $0 != .missing }) {
            tables.append(.init(section: Section.majorTicks.rawValue, title: nil, headers: ["X", "Y"], rows: [major]))
        }
        let minor: [Cell] = [options.xMinorTickCount, options.yMinorTickCount].map { $0.map { .number(Double($0)) } ?? .missing }
        if minor.contains(where: { $0 != .missing }) {
            tables.append(.init(section: Section.minorTicks.rawValue, title: nil, headers: ["X", "Y"], rows: [minor]))
        }
        if options.xLowDisplay != nil || options.yLowDisplay != nil {
            tables.append(.init(section: Section.lowDisplay.rawValue, title: nil, headers: lowDisplayHeaders,
                                rows: [(options.xLowDisplay ?? .lowDefault).cells + (options.yLowDisplay ?? .lowDefault).cells]))
        }
        if options.xHighDisplay != nil || options.yHighDisplay != nil {
            tables.append(.init(section: Section.highDisplay.rawValue, title: nil, headers: lowDisplayHeaders,
                                rows: [(options.xHighDisplay ?? .highDefault).cells + (options.yHighDisplay ?? .highDefault).cells]))
        }
        let symbol: [Cell] = [options.symbolType.map { .number(Double($0)) } ?? .missing,
                              options.symbolColor.map { .number(Double($0)) } ?? .missing,
                              options.symbolSize.map(Cell.number) ?? .missing]
        if symbol.contains(where: { $0 != .missing }) {
            tables.append(.init(section: Section.symbol.rawValue, title: nil, headers: ["Тип", "Цвет", "Размер"], rows: [symbol]))
        }
        if options.symbolTypes != nil || options.symbolColors != nil || options.symbolSizes != nil {
            func value<T>(_ values: [T?]?, at index: Int) -> T? {
                guard let values, !values.isEmpty else { return nil }
                let slot = values.count == 1 ? 0 : index
                return values.indices.contains(slot) ? values[slot] : nil
            }
            let rows: [[Cell]] = points.enumerated().map { index, point in
                let slot = options.symbolGroupMode ? point.group : Int(sourceRows[index][0].number!) - 1
                return [value(options.symbolTypes, at: slot).map { .number(Double($0)) } ?? .missing,
                        value(options.symbolColors, at: slot).map { .number(Double($0)) } ?? .missing,
                        value(options.symbolSizes, at: slot).map(Cell.number) ?? .missing]
            }
            tables.append(.init(section: Section.pointSymbols.rawValue, title: nil, headers: ["Тип", "Цвет", "Размер"], rows: rows))
        }
        guard tables.reduce(0, { $0 + $1.rows.count * $1.headers.count }) <= WorkbookReading.maxCells,
              MarginalPlot(tables: tables) != nil else { throw Statistics.rangeError }
        return tables
    }
}
