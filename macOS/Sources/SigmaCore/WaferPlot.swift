import Foundation

public struct WaferPlot {
    public static let title = "Карта полупроводниковой пластины"

    public enum Statistic: String, CaseIterable, Codable, Sendable {
        case mean = "FMEAN", sum = "SUM", median = "FMEDIAN", percentile = "PERCENTILE", deviation = "STDEV"
        case minimum = "FMINIMUM", maximum = "FMAXIMUM", between = "PBETWEEN", equal = "PEQUAL", count = "N", missing = "NMISSING"

        var summary: HeatmapAnalysis.Statistic? {
            switch self {
            case .mean: .mean
            case .sum: .sum
            case .median: .median
            case .deviation: .deviation
            case .minimum: .minimum
            case .maximum: .maximum
            case .count: .count
            case .missing: .missing
            case .percentile, .between, .equal: nil
            }
        }

        public var isProportion: Bool { self == .between || self == .equal }
        public var label: String {
            if let summary { return summary.label }
            return switch self {
            case .percentile: "Процентиль"
            case .between: "Доля в интервале"
            case .equal: "Доля заданных значений"
            default: rawValue
            }
        }
    }

    public enum Gradient: String, CaseIterable, Codable, Sendable {
        case diverging = "DIVERGING", ascending = "ASCENDING", descending = "DESCENDING"
        case turbo = "TURBO", inferno = "INFERNO", plasma = "PLASMA", magma = "MAGMA", viridis = "VIRIDIS"

        public var label: String {
            switch self {
            case .diverging: "Расходящийся"
            case .ascending: "От светлого к тёмному"
            case .descending: "От тёмного к светлому"
            default: rawValue.capitalized
            }
        }
    }

    public enum AxisSide: Int, Codable, Sendable {
        case hidden, low, high
    }

    public struct Options: Codable, Hashable, Sendable {
        public var statistic = Statistic.mean
        public var percentile = 50.0
        public var first = 0.0
        public var second = 1.0
        public var equality: [Double] = [0]
        public var gradient = Gradient.diverging
        public var center: Double?
        public var minimum: Double?
        public var maximum: Double?
        public var panels = true
        var border: Int?
        var xLabel: String?
        var yLabel: String?
        var xSide = AxisSide.low
        var ySide = AxisSide.low
        var defaultTitle = true
        var panelSubtitle = true

        public init() {}

        public func commandLines(response: String, x: String, y: String, group: String?) -> [String]? {
            guard isValid else { return nil }
            var lines = ["WAFER \(response) * \(y) * \(x)"]
            let arguments: [Double] = switch statistic {
            case .percentile: [percentile]
            case .between: [first, second]
            case .equal: equality
            default: []
            }
            lines.append(([statistic.rawValue] + arguments.map { String($0) }).joined(separator: " "))
            lines.append("GRADIENT")
            switch gradient {
            case .diverging: lines.append("DIVERGING" + (center.map { " \($0)" } ?? ""))
            case .ascending: lines.append("SEQUENTIAL 1")
            case .descending: lines.append("SEQUENTIAL -1")
            default: lines.append(gradient.rawValue)
            }
            if let minimum { lines.append("GMINIMUM \(minimum)") }
            if let maximum { lines.append("GMAXIMUM \(maximum)") }
            if let group { lines.append((panels ? "PANEL " : "SEPARATE ") + group) }
            lines += ["NODTITLE", "SYMBOL", "NOBORDER"]
            return lines
        }

        var isValid: Bool {
            switch statistic {
            case .percentile: guard (0...100).contains(percentile) else { return false }
            case .between: guard first.isFinite, second.isFinite, first <= second else { return false }
            case .equal: guard !equality.isEmpty, equality.allSatisfy(\.isFinite) else { return false }
            default: break
            }
            let range = [minimum, maximum].compactMap { $0 }
            guard range.allSatisfy({ $0.isFinite && (!statistic.isProportion || (0...1).contains($0)) }),
                  center?.isFinite != false, center == nil || gradient == .diverging else { return false }
            return minimum.map { low in maximum.map { $0 > low } ?? true } ?? true
        }

        func value(of cells: [Cell]) throws -> Double? {
            if let summary = statistic.summary { return try HeatmapAnalysis.summarize(cells, by: summary) }
            let values = try Statistics.observations(cells.map(\.number))
            guard !values.isEmpty else { return nil }
            switch statistic {
            case .percentile:
                let sorted = values.sorted()
                let rank = min(Double(sorted.count - 1), max(0, Double(sorted.count + 1) * percentile / 100 - 1))
                let low = Int(rank), high = min(low + 1, sorted.count - 1)
                let share = rank - Double(low)
                return sorted[low] * (1 - share) + sorted[high] * share
            case .between:
                return Double(values.count { (first...second).contains($0) }) / Double(values.count)
            case .equal:
                let selected = Set(equality)
                return Double(values.count(where: selected.contains)) / Double(values.count)
            default:
                return nil
            }
        }
    }

    public struct Tile {
        public let x: Double
        public let y: Double
        public let value: Double?
    }

    public struct Panel {
        public let label: String?
        public let tiles: [Tile]
    }

    public let panels: [Panel]
    public let group: String?
    public let xLabel: String
    public let yLabel: String
    public let xSide: AxisSide
    public let ySide: AxisSide
    public let legend: String
    public let isProportion: Bool
    public let gradient: Gradient
    public let colors: ClosedRange<Double>
    public let center: Double?
    public let border: Int?
    public let xBounds: ClosedRange<Double>
    public let yBounds: ClosedRange<Double>
    public let tileWidth: Double
    public let tileHeight: Double

    private static let styleSection = "WAFERPLOT DISPLAY"
    private static let tileSection = "WAFERPLOT CELLS"
    private static let headers = ["X", "Y", "Показатель"]
    private static let styleHeaders = ["Ось X", "Ось Y", "Положение X", "Положение Y", "Показатель", "Шкала", "Минимум",
                                       "Максимум", "Центр", "Обводка", "Доля", "Группировка"]

    public static func isPlotTable(_ table: MinitabProjectTable) -> Bool {
        table.section == styleSection || table.section == tileSection
    }

    public init?(tables: [MinitabProjectTable]) {
        guard let style = tables.first(where: { $0.section == Self.styleSection }), style.headers == Self.styleHeaders,
              style.rows.count == 1, let data = style.rows.first, data.count == Self.styleHeaders.count,
              case .text(let xLabel) = data[0], case .text(let yLabel) = data[1],
              let xSide = data[2].number.flatMap(Int.init(exactly:)).flatMap(AxisSide.init(rawValue:)),
              let ySide = data[3].number.flatMap(Int.init(exactly:)).flatMap(AxisSide.init(rawValue:)),
              case .text(let legend) = data[4], case .text(let palette) = data[5],
              let gradient = Gradient(rawValue: palette), let low = data[6].number, let high = data[7].number,
              low.isFinite, high.isFinite, low <= high, (high - low).isFinite else { return nil }
        let center = data[8].number
        let border = data[9].number.flatMap(Int.init(exactly:))
        guard data[8] == .missing || (gradient == .diverging && center.map { (low...high).contains($0) } == true),
              data[9] == .missing || border.map({ (0...129).contains($0) }) == true,
              data[10] == .number(0) || data[10] == .number(1), data[11].number == nil else { return nil }

        var panels: [Panel] = []
        var xs = Set<Double>(), ys = Set<Double>()
        var remaining = WorkbookReading.maxCells / 3
        for table in tables where table.section == Self.tileSection {
            guard table.headers == Self.headers, !table.rows.isEmpty, table.rows.count <= remaining,
                  panels.count < 25 else { return nil }
            remaining -= table.rows.count
            var tiles: [Tile] = []
            for row in table.rows {
                guard row.count == 3, let x = row[0].number, let y = row[1].number, x.isFinite, y.isFinite,
                      row[2] == .missing || row[2].number?.isFinite == true else { return nil }
                xs.insert(x)
                ys.insert(y)
                tiles.append(Tile(x: x, y: y, value: row[2].number))
            }
            panels.append(Panel(label: table.title, tiles: tiles))
        }
        guard !panels.isEmpty, let xAxis = Self.axis(xs), let yAxis = Self.axis(ys) else { return nil }
        self.panels = panels
        self.group = data[11] == .missing ? nil : data[11].text
        self.xLabel = xLabel
        self.yLabel = yLabel
        self.xSide = xSide
        self.ySide = ySide
        self.legend = legend
        self.isProportion = data[10] == .number(1)
        self.gradient = gradient
        self.colors = low...high
        self.center = center
        self.border = border
        self.xBounds = xAxis.bounds
        self.yBounds = yAxis.bounds
        self.tileWidth = xAxis.width
        self.tileHeight = yAxis.width
    }

    public func colorPosition(_ value: Double) -> Double {
        let start = colors.lowerBound, end = colors.upperBound
        guard start < end else { return 0.5 }
        let clamped = min(end, max(start, value))
        if let pivot = center, start < pivot, pivot < end {
            return clamped <= pivot ? 0.5 * (clamped - start) / (pivot - start)
                : 0.5 + 0.5 * (clamped - pivot) / (end - pivot)
        }
        return (clamped - start) / (end - start)
    }

    private static func axis(_ values: Set<Double>) -> (bounds: ClosedRange<Double>, width: Double)? {
        let ordered = values.sorted()
        guard let first = ordered.first, let last = ordered.last else { return nil }
        let width = zip(ordered.dropFirst(), ordered).map { $0 - $1 }.min() ?? 1
        let lower = first - width / 2, upper = last + width / 2
        guard width.isFinite, width > 0, lower < upper, (upper - lower).isFinite else { return nil }
        return (lower...upper, width)
    }

    private struct Coordinate: Hashable {
        let x: Double
        let y: Double
    }

    static func reports(in sheet: Worksheet, response: Column, x: Column, y: Column, group: Column?, options: Options,
                        command: String, cancellation: () throws -> Void) throws -> [AnalysisRun] {
        let count = response.dataRowCount
        let sources = [response, y, x] + [group].compactMap { $0 }
        guard Set(sources.map(\.id)).count == sources.count, (1...WorkbookReading.maxCells).contains(count),
              [response, x, y].allSatisfy({ $0.kind == .numeric }),
              sources.allSatisfy({ $0.dataRowCount == count && $0.values.count >= count }) else {
            throw SigmaError.invalid("Укажите числовые отклик, Y и X. Все столбцы должны быть одинаковой длины.")
        }
        guard options.isValid else { throw SigmaError.invalid("Проверьте параметры показателя и цветовой шкалы Wafer Plot.") }

        var grouped: [Cell: [Coordinate: [Cell]]] = [:]
        var hasResponse = false
        for index in 0..<count {
            if index.isMultiple(of: 256) { try cancellation() }
            guard let x = x.values[index].number, let y = y.values[index].number, x.isFinite, y.isFinite else { continue }
            let level = group?.values[index] ?? .missing
            if group != nil && level == .missing { continue }
            let observation = response.values[index]
            if observation.number?.isFinite == true { hasResponse = true }
            grouped[level, default: [:]][Coordinate(x: x, y: y), default: []].append(observation)
            guard grouped.count <= 25 else { throw SigmaError.invalid("Wafer Plot поддерживает до 25 групп.") }
        }
        guard hasResponse else { throw SigmaError.invalid("Для Wafer Plot нужна хотя бы одна строка с откликом и обеими координатами.") }

        let levels = group.map { HeatmapAnalysis.orderedLevels(Set(grouped.keys), in: $0) } ?? [.missing]
        var budget = WorkbookReading.maxCells / 3
        let panels: [Panel] = try levels.map { level in
            let cells = grouped[level]!
            guard cells.count <= budget else { throw Statistics.rangeError }
            budget -= cells.count
            let sorted = cells.keys.sorted { ($0.x, $0.y) < ($1.x, $1.y) }
            let tiles = try sorted.enumerated().map { index, coordinate in
                if index.isMultiple(of: 256) { try cancellation() }
                let value = try options.value(of: cells[coordinate]!)
                guard value?.isFinite != false else { throw Statistics.rangeError }
                return Tile(x: coordinate.x, y: coordinate.y, value: value)
            }
            let date = group.flatMap { column in
                column.kind == .dateSerial ? level.number.flatMap { WorksheetDates.format($0, as: column.dateDisplay ?? .dateTime) } : nil
            }
            return Panel(label: group.map { _ in date ?? level.text }, tiles: tiles)
        }
        let combinedRange = try Self.colorRange(panels, options: options)
        let graphs = options.panels ? [panels] : panels.map { [$0] }
        let legend = "\(options.statistic.label) · \(response.name)"
        return try graphs.map { panels in
            try cancellation()
            let hasValues = panels.contains { $0.tiles.contains { $0.value != nil } }
            let colors = !options.panels && hasValues ? try Self.colorRange(panels, options: options) : combinedRange
            let suffix = group != nil && panels.count == 1 && options.panelSubtitle ? panels[0].label : nil
            let heading = [WaferPlot.title, options.defaultTitle ? response.name : nil, suffix]
                .compactMap { $0 }.joined(separator: " · ")
            let style = MinitabProjectTable(section: Self.styleSection, title: nil, headers: Self.styleHeaders, rows: [
                [.text(options.xLabel ?? x.name), .text(options.yLabel ?? y.name), .number(Double(options.xSide.rawValue)),
                 .number(Double(options.ySide.rawValue)), .text(legend), .text(options.gradient.rawValue),
                 .number(colors.lowerBound), .number(colors.upperBound), options.center.map(Cell.number) ?? .missing,
                 options.border.map { .number(Double($0)) } ?? .missing, .number(options.statistic.isProportion ? 1 : 0),
                 group.map { .text($0.name) } ?? .missing]
            ])
            let tables = panels.map { panel in
                MinitabProjectTable(section: Self.tileSection, title: panel.label, headers: Self.headers,
                                    rows: panel.tiles.map { [.number($0.x), .number($0.y), $0.value.map(Cell.number) ?? .missing] })
            }
            guard Self(tables: [style] + tables) != nil else {
                throw SigmaError.invalid("Проверьте диапазоны координат и цветовой шкалы Wafer Plot.")
            }
            var run = AnalysisRun(title: heading, worksheet: sheet.name, worksheetID: sheet.id, worksheetRevision: sheet.dataRevision,
                                  inputs: sources.map(\.name), metrics: [])
            run.minitabSourceColumns = sources.map(\.id)
            run.minitabCommandLines = command.components(separatedBy: .newlines)
            run.minitabTables = [style] + tables
            return run
        }
    }

    private static func colorRange(_ panels: [Panel], options: Options) throws -> ClosedRange<Double> {
        let values = panels.flatMap { $0.tiles.compactMap(\.value) }
        guard let low = values.min(), let high = values.max() else {
            throw SigmaError.invalid("Для выбранного показателя нет значений в координатах.")
        }
        var start = low, end = high
        if let center = options.center {
            let span = max(abs(low - center), abs(high - center))
            if span > 0, let step = step(for: span / 2) {
                let rounded = ceil(span / step) * step
                start = center - rounded
                end = center + rounded
            } else {
                start = center - span
                end = center + span
            }
        } else if let step = step(for: (high - low) / 4) {
            start = (low / step).rounded(.down) * step
            end = (high / step).rounded(.up) * step
        }
        start = options.minimum ?? start
        end = options.maximum ?? end
        guard start.isFinite, end.isFinite, start <= end, (end - start).isFinite,
              options.center.map({ start <= $0 && $0 <= end }) ?? true else { throw Statistics.rangeError }
        return start...end
    }

    private static func step(for unit: Double) -> Double? {
        guard unit.isFinite, unit > 0 else { return nil }
        let scale = pow(10, floor(log10(unit)))
        guard scale > 0 else { return nil }
        let multiple = [1.0, 2, 2.5, 5, 10].first { $0 * scale >= unit } ?? 10
        return multiple * scale
    }
}
