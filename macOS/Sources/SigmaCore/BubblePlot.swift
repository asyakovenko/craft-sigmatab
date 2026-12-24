import Foundation

public struct BubblePlot {
    public static let title = "Пузырьковая диаграмма"
    private static let pointsSection = "BUBBLEPLOT · Размеры"
    private static let settingsSection = "BUBBLEPLOT · Настройки"
    private static let colorsSection = "BUBBLEPLOT · Цвета групп"
    private static let settingsHeaders = ["Размер", "Максимум данных", "Без масштабирования", "Легенда",
                                          "Ряды", "Столбцы", "Отступ", "X от", "X до", "Основание X",
                                          "Y от", "Y до", "Основание Y", "Подзаголовок", "Сноска"]
    private static let colorsHeaders = ["Индекс", "Цвет"]

    public struct Point {
        public let row: Int
        public let value: Double
        public let label: String?
    }

    public struct Axis {
        public let domain: ClosedRange<Double>
        public let logBase: Double?

        public func position(_ value: Double) -> Double {
            let coordinate = logBase.map { log(value) / log($0) } ?? value
            return (coordinate - domain.lowerBound) / (domain.upperBound - domain.lowerBound)
        }

        public func value(at position: Double) -> Double {
            let coordinate = domain.lowerBound * (1 - position) + domain.upperBound * position
            return logBase.map { pow($0, coordinate) } ?? coordinate
        }

        private init(domain: ClosedRange<Double>, logBase: Double?) {
            self.domain = domain
            self.logBase = logBase
        }

        fileprivate init?(row: ArraySlice<Cell>) {
            guard row.count == 3,
                  let low = row[row.startIndex].number, let high = row[row.startIndex + 1].number,
                  low.isFinite, high.isFinite, low < high, (high - low).isFinite else { return nil }
            let base = row[row.startIndex + 2]
            guard base == .missing || base.number.map(Self.validBase) == true else { return nil }
            self.init(domain: low...high, logBase: base.number)
        }

        fileprivate init(values: [Double], settings: Scale) throws {
            guard let low = values.min(), let high = values.max(),
                  settings.logBase.map({ Self.validBase($0) && low > 0 }) != false else {
                throw SigmaError.invalid("Для логарифмической шкалы BUBBLEPLOT нужны положительные значения.")
            }
            let transform: (Double) -> Double = settings.logBase.map { base in { log($0) / log(base) } } ?? { $0 }
            guard let automatic = MarginalPlot.paddedDomain(minimum: transform(low), maximum: transform(high)) else {
                throw Statistics.rangeError
            }
            let minimum = settings.minimum.map(transform) ?? automatic.lowerBound
            let maximum = settings.maximum.map(transform) ?? automatic.upperBound
            guard minimum.isFinite, maximum.isFinite, maximum > minimum, (maximum - minimum).isFinite else {
                throw SigmaError.invalid("Проверьте границы шкалы BUBBLEPLOT.")
            }
            self.init(domain: minimum...maximum, logBase: settings.logBase)
        }

        fileprivate var cells: [Cell] {
            [.number(domain.lowerBound), .number(domain.upperBound), logBase.map(Cell.number) ?? .missing]
        }

        private static func validBase(_ base: Double) -> Bool { base == exp(1) || (2...10).contains(base) }
    }

    public struct GroupColor {
        public let index: Int
        public let code: Int?
    }

    public let scatter: MarginalPlot
    public let panel: String?
    public let points: [Point]
    public let sizeLabel: String
    public let maximumValue: Double
    public let maximumSize: Double
    public let usesSymbolSizes: Bool
    public let showsLegend: Bool
    public let layout: MinitabProjectGraph.IndividualValuePlot.PanelLayout?
    public let groupColors: [GroupColor]
    public let x: Axis
    public let y: Axis
    public let subtitle: String?
    public let footnote: String?

    public func diameterFraction(_ point: Point) -> Double {
        if usesSymbolSizes { return min(100, point.value) / 100 }
        return maximumSize / 100 * sqrt(min(1, point.value / maximumValue))
    }

    private var diameterLimits = (width: 1.0, height: Double.infinity)

    public func diameterScale(width: Double, height: Double) -> Double {
        if usesSymbolSizes { return width }
        return min(width * diameterLimits.width, height * diameterLimits.height)
    }

    public static func panels(in tables: [MinitabProjectTable]) -> [(range: Range<Int>, plot: BubblePlot)] {
        let starts = tables.indices.filter { tables[$0].section == pointsSection }
        var panels: [(range: Range<Int>, plot: BubblePlot)] = zip(starts, Array(starts.dropFirst()) + [tables.count]).compactMap { start, end in
            let range = start..<end
            return Self(tables: tables[range]).map { (range, $0) }
        }
        // A single scale keeps areas comparable across panels, including on export.
        var limits = (width: 1.0, height: Double.infinity)
        for (_, plot) in panels where !plot.usesSymbolSizes {
            for (point, size) in zip(plot.scatter.points, plot.points) {
                let x = plot.x.position(point.x), y = plot.y.position(point.y)
                let fraction = plot.diameterFraction(size)
                // Manual limits can intentionally cut through or exclude a point.
                guard x > 0, x < 1, y > 0, y < 1, fraction > 0 else { continue }
                limits.width = min(limits.width, 2 * min(x, 1 - x) / fraction)
                limits.height = min(limits.height, 2 * min(y, 1 - y) / fraction)
            }
        }
        for index in panels.indices { panels[index].plot.diameterLimits = limits }
        return panels
    }

    public static func safeForExport(_ tables: [MinitabProjectTable]) -> Bool {
        let panels = panels(in: tables)
        guard let first = panels.first, let last = panels.last, first.range.lowerBound == 0,
              last.range.upperBound == tables.count,
              zip(panels, panels.dropFirst()).allSatisfy({ $0.range.upperBound == $1.range.lowerBound }) else { return false }
        let scatterSections: Set<String> = ["MARGPLOT · Наблюдения", "PLOT · Строки листа", "PLOT · Группы",
                                            "MARGPLOT · Опорные линии X", "MARGPLOT · Опорные линии Y",
                                            "MARGPLOT · Деления X", "MARGPLOT · Деления Y", "MARGPLOT · Границы шкал",
                                            "MARGPLOT · Число основных делений", "MARGPLOT · Дополнительные деления",
                                            "MARGPLOT · Нижняя и левая шкалы", "MARGPLOT · Верхняя и правая шкалы"]
        func optionalText(_ value: Cell) -> Bool {
            if value == .missing { return true }
            if case .text = value { return true }
            return false
        }
        return panels.allSatisfy { panel in
            let parts = Array(tables[panel.range])
            guard parts.count >= 4, parts[0].section == pointsSection, parts[1].section == settingsSection,
                  parts[1].title == nil, parts.filter({ $0.section == colorsSection }).count == 1,
                  parts.allSatisfy({ (try? $0.validate()) != nil }),
                  parts.allSatisfy({ table in
                      guard let section = table.section else { return false }
                      return section == pointsSection || section == settingsSection || section == colorsSection || scatterSections.contains(section)
                  }),
                  parts.dropFirst(2).filter({ $0.section == pointsSection || $0.section == settingsSection }).isEmpty,
                  parts.filter({ $0.section == colorsSection }).allSatisfy({ $0.title == nil }),
                  parts.filter({ scatterSections.contains($0.section ?? "") }).allSatisfy({ table in
                      ["MARGPLOT · Наблюдения", "PLOT · Группы"].contains(table.section ?? "") ? table.title != nil : table.title == nil
                  }),
                  (!parts.contains { $0.section == "PLOT · Строки листа" } || panel.plot.scatter.observationRows != nil),
                  parts[0].rows.allSatisfy({ optionalText($0[2]) }),
                  let settings = parts[1].rows.first, settings.count == settingsHeaders.count,
                  settings[4...5].allSatisfy({ $0 == .missing || $0.number.flatMap(Int.init(exactly:)) != nil }),
                  settings[6] == .missing || settings[6].number?.isFinite == true,
                  settings[13...14].allSatisfy(optionalText) else { return false }
            return true
        }
    }

    private init?(tables: ArraySlice<MinitabProjectTable>) {
        guard let bubbles = tables.first, bubbles.headers.count == 3, bubbles.headers.first == "Строка",
              bubbles.headers.last == "Подпись",
              let settings = tables.dropFirst().first, settings.section == Self.settingsSection,
              settings.headers == Self.settingsHeaders, settings.rows.count == 1, let row = settings.rows.first,
              row.count == Self.settingsHeaders.count,
              let maximumSize = row[0].number, maximumSize > 0, maximumSize <= 100,
              let maximumValue = row[1].number, maximumValue.isFinite, maximumValue > 0,
              let relative = row[2].number, relative == 0 || relative == 1,
              let legend = row[3].number, legend == 0 || legend == 1,
              let x = Axis(row: row[7...9]), let y = Axis(row: row[10...12]),
              let scatter = MarginalPlot(tables: Array(tables.dropFirst(2))), scatter.margins == .none,
              bubbles.rows.count == scatter.points.count else { return nil }
        let points = bubbles.rows.compactMap { cells -> Point? in
            guard cells.count == 3, let index = cells[0].number.flatMap(Int.init(exactly:)), index > 0,
                  index <= WorkbookReading.maxCells,
                  let size = cells[1].number, size.isFinite, size > 0, size <= maximumValue else { return nil }
            return .init(row: index, value: size, label: Self.text(cells[2]))
        }
        guard points.count == bubbles.rows.count else { return nil }
        let colorsTable = tables.first { $0.section == Self.colorsSection }
        let colors = colorsTable?.rows.compactMap { cells -> GroupColor? in
            guard cells.count == 2, let index = cells[0].number.flatMap(Int.init(exactly:)),
                  (0..<WorkbookReading.maxCells).contains(index) else { return nil }
            let code = cells[1].number.flatMap(Int.init(exactly:))
            guard cells[1] == .missing || code.map(Self.validColor) == true else { return nil }
            return .init(index: index, code: code)
        } ?? []
        guard colorsTable == nil || (colorsTable?.headers == Self.colorsHeaders && colorsTable?.rows.count == colors.count
                                     && colors.count == max(1, scatter.groupLabels.count)) else { return nil }
        var layout = MinitabProjectGraph.IndividualValuePlot.PanelLayout()
        layout.rows = row[4].number.flatMap(Int.init(exactly:))
        layout.columns = row[5].number.flatMap(Int.init(exactly:))
        layout.margin = row[6].number
        guard layout.isValid(for: 1) else { return nil }
        self.scatter = scatter
        self.points = points
        self.x = x
        self.y = y
        self.layout = layout
        self.groupColors = colors
        panel = bubbles.title
        sizeLabel = bubbles.headers[1]
        subtitle = Self.text(row[13])
        footnote = Self.text(row[14])
        self.maximumSize = maximumSize
        self.maximumValue = maximumValue
        self.usesSymbolSizes = relative == 1
        self.showsLegend = legend == 1
    }

    struct Scale {
        var minimum: Double?
        var maximum: Double?
        var logBase: Double?
    }

    struct Options {
        var maximumSize = 20.0
        var usesSymbolSizes = false
        var showsLegend = true
        var panels: [Column] = []
        var colorCodes: [Int] = []
        var layout = MinitabProjectGraph.IndividualValuePlot.PanelLayout()
        var x = Scale()
        var y = Scale()
        var label: Column?
        var labelsY = false
        var labelsRow = false
        var omitMissing = false
        var subtitle: String?
        var footnote: String?
    }

    static func validColor(_ code: Int) -> Bool { (16...87).contains(code) || (112...129).contains(code) }

    static func tables(x: Column, y: Column, size: Column, selection: (exclude: Bool, rows: Set<Int>)?,
                       scatter: MarginalPlot.Options, options: Options,
                       cancellation: () throws -> Void) throws -> [MinitabProjectTable] {
        let columns = [x, y, size] + scatter.groupColumns + options.panels
        func length(_ column: Column) -> Int { max(column.values.count, column.dataRowCount) }
        let count = length(x)
        guard [x, y, size].allSatisfy({ $0.kind != .text }), columns.allSatisfy({ length($0) == count }) else {
            throw SigmaError.invalid("Для BUBBLEPLOT укажите числовые столбцы или даты одинаковой длины.")
        }
        func value(_ column: Column, _ index: Int) -> Cell {
            column.values.indices.contains(index) ? column.values[index] : .missing
        }
        var points: [Point] = [], xs: [Double] = [], ys: [Double] = [], byPanel: [[Cell]: [Int]] = [:]
        for index in 0..<count {
            if index.isMultiple(of: 1024) { try cancellation() }
            if let selection, selection.rows.contains(index + 1) == selection.exclude { continue }
            guard let vx = value(x, index).number, let vy = value(y, index).number,
                  let amount = value(size, index).number, amount > 0 else { continue }
            guard vx.isFinite, vy.isFinite, amount.isFinite else { throw Statistics.rangeError }
            if options.omitMissing, (scatter.groupColumns + options.panels).contains(where: {
                let level = value($0, index)
                return level == .missing || level == .text("")
            }) { continue }
            let panel = options.panels.map { value($0, index) == .text("") ? .missing : value($0, index) }
            let label: String?
            if options.labelsRow { label = String(index + 1) }
            else if options.labelsY { label = y.displayText(for: .number(vy)) }
            else if let column = options.label {
                let cell = value(column, index)
                label = cell == .missing ? nil : column.displayText(for: cell)
            } else { label = nil }
            guard points.count < WorkbookReading.maxCells / 7 else { throw Statistics.rangeError }
            byPanel[panel, default: []].append(index)
            points.append(.init(row: index + 1, value: amount, label: label))
            xs.append(vx)
            ys.append(vy)
        }
        guard let maximum = points.lazy.map(\.value).max() else {
            throw SigmaError.invalid("Для графика нужна полная пара X и Y с положительным размером пузырька.")
        }
        guard options.layout.isValid(for: byPanel.count) else {
            throw SigmaError.invalid("Заданная сетка не вмещает все панели BUBBLEPLOT.")
        }
        let xAxis = try Axis(values: xs + scatter.xReferences, settings: options.x)
        let yAxis = try Axis(values: ys + scatter.yReferences, settings: options.y)
        func subset(_ column: Column, rows: [Int]) -> Column {
            var selected = column
            selected.values = rows.map { value(column, $0) }
            selected.storedRowCount = rows.count
            return selected
        }
        func baseTables(_ rows: [Int]) throws -> [MinitabProjectTable] {
            var settings = scatter
            settings.groupColumns = scatter.groupColumns.map { subset($0, rows: rows) }
            return try MarginalPlot.tables(x: subset(x, rows: rows), y: subset(y, rows: rows), frequency: nil,
                                           selectedRows: nil, exclude: false, options: settings,
                                           sourceRowIndices: rows, cancellation: cancellation)
        }
        let fullRows = points.map { $0.row - 1 }
        let keyOrder = byPanel.keys.sorted { $0.lexicographicallyPrecedes($1, by: Cell.levelPrecedes) }
        let fullTables = keyOrder.count == 1 || !scatter.groupColumns.isEmpty ? try baseTables(fullRows) : nil
        let labels = fullTables.flatMap(MarginalPlot.init(tables:))?.groupLabels ?? []
        let colorIndex = Dictionary(labels.enumerated().map { ($0.element, $0.offset) }, uniquingKeysWith: min)
        let colorCount = max(1, labels.count)
        guard options.colorCodes.isEmpty || options.colorCodes.count >= colorCount else {
            throw SigmaError.invalid("Укажите по одному цвету на группу BUBBLEPLOT.")
        }
        let lookup = Dictionary(uniqueKeysWithValues: points.map { ($0.row - 1, $0) })
        let settings: [Cell] = [
            .number(options.maximumSize), .number(maximum), .number(options.usesSymbolSizes ? 1 : 0),
            .number(options.showsLegend ? 1 : 0), options.layout.rows.map { .number(Double($0)) } ?? .missing,
            options.layout.columns.map { .number(Double($0)) } ?? .missing, options.layout.margin.map(Cell.number) ?? .missing
        ]
        let decorations = [options.subtitle, options.footnote].map { $0.map(Cell.text) ?? .missing }
        let controls = MinitabProjectTable(section: settingsSection, title: nil, headers: settingsHeaders,
                                           rows: [settings + xAxis.cells + yAxis.cells + decorations])
        var remaining = WorkbookReading.maxCells
        return try keyOrder.flatMap { key -> [MinitabProjectTable] in
            try cancellation()
            guard let rows = byPanel[key] else { return [] }
            let base: [MinitabProjectTable]
            if keyOrder.count == 1, let fullTables { base = fullTables } else { base = try baseTables(rows) }
            guard let decoded = MarginalPlot(tables: base) else { throw Statistics.rangeError }
            let panel = key.isEmpty ? nil : zip(options.panels, key).map { column, cell in
                "\(column.name) = \(column.displayText(for: cell))"
            }.joined(separator: " · ")
            let sizes = MinitabProjectTable(section: pointsSection, title: panel, headers: ["Строка", size.name, "Подпись"],
                                            rows: rows.compactMap { lookup[$0] }.map {
                [.number(Double($0.row)), .number($0.value), $0.label.map(Cell.text) ?? .missing]
            })
            let indexes = decoded.groupLabels.isEmpty ? [0] : decoded.groupLabels.map { colorIndex[$0] ?? 0 }
            let colors = MinitabProjectTable(section: colorsSection, title: nil, headers: colorsHeaders, rows: indexes.map { index in
                [.number(Double(index)), options.colorCodes.isEmpty ? .missing : .number(Double(options.colorCodes[index]))]
            })
            let result = [sizes, controls, colors] + base
            remaining -= result.reduce(0) { $0 + $1.headers.count * $1.rows.count }
            guard remaining >= 0 else { throw Statistics.rangeError }
            return result
        }
    }

    private static func text(_ cell: Cell) -> String? {
        if case .text(let value) = cell { return value }
        return nil
    }
}
