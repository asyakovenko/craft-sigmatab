import Foundation

public struct BinnedScatterPlot {
    public static let title = "Диаграмма рассеяния по интервалам"
    private static let axesSection = "NPLOT · Шкалы"
    private static let binsSection = "NPLOT · Интервалы"
    private static let axisHeaders = ["Название", "Минимум", "Шаг", "Интервалы", "Основание"]
    private static let binHeaders = ["Интервал X", "Интервал Y", "Частота", "Цвет"]
    static let minimumPanelCells = axisHeaders.count * 3 + binHeaders.count

    public typealias Gradient = GraphColorGradient

    public struct Axis {
        public let label: String
        public let lower: Double
        public let step: Double
        public let count: Int
        public let logBase: Double?
        public var upper: Double { lower + step * Double(count) }

        public func value(at fraction: Double) -> Double {
            let value = lower + (upper - lower) * fraction
            return logBase.map { pow($0, value) } ?? value
        }

        fileprivate init(label: String, lower: Double, step: Double, count: Int, logBase: Double?) throws {
            // A decimal step can be half the target width, which allows about 400 bins at one million rows.
            guard lower.isFinite, step.isFinite, step > 0, (1...402).contains(count),
                  (step * Double(count)).isFinite,
                  (lower + step * Double(count)).isFinite, lower + step > lower else { throw Statistics.rangeError }
            self.label = label
            self.lower = lower
            self.step = step
            self.count = count
            self.logBase = logBase
        }

        fileprivate init(label: String, extent: ClosedRange<Double>, observations: Int, logBase: Double?) throws {
            let span = extent.upperBound - extent.lowerBound
            let range = span > 0 ? span : abs(extent.lowerBound)
            let target = range > 0 ? range / (2 * pow(Double(observations), 1.0 / 3.0)) : 1
            let decade = pow(10, floor(log10(target)))
            let multiplier: Double = switch target / decade {
            case ..<2: 1
            case ..<3: 2
            case ..<4: 2.5
            case ..<5: 4
            case ..<8.5: 5
            default: 10
            }
            let step = multiplier * decade
            guard step.isFinite, step > 0 else { throw Statistics.rangeError }
            let index = extent.lowerBound / step
            let lower = floor(Self.roundNearInteger(index)) * step
            let intervals = ceil(Self.roundNearInteger((extent.upperBound - lower) / step))
            guard let count = Int(exactly: intervals), count >= 0 else { throw Statistics.rangeError }
            try self.init(label: label, lower: lower, step: step, count: max(1, count), logBase: logBase)
        }

        fileprivate func index(_ value: Double) -> Int {
            let offset = Self.roundNearInteger((value - lower) / step)
            return Int(max(0, min(Double(count - 1), floor(offset))))
        }

        private static func roundNearInteger(_ value: Double) -> Double {
            let nearest = value.rounded()
            return abs(value - nearest) <= max(value.ulp, 1.ulp) * 32 ? nearest : value
        }
    }

    public struct Bin {
        public let x: Int
        public let y: Int
        public let count: Int
        public let value: Double?
    }

    public let panel: String?
    public let x: Axis
    public let y: Axis
    public let colorLabel: String
    public let gradient: Gradient
    public fileprivate(set) var colorRange: ClosedRange<Double>
    public let bins: [Bin]
    public var observations: Int { bins.reduce(0) { $0 + $1.count } }

    func tables() -> [MinitabProjectTable] {
        let axes = [x, y].map { axis in
            [Cell.text(axis.label), .number(axis.lower), .number(axis.step), .number(Double(axis.count)),
             axis.logBase.map(Cell.number) ?? .missing]
        } + [[.text(colorLabel), .number(colorRange.lowerBound), .number(colorRange.upperBound),
              .number(Double(gradient.rawValue)), .missing]]
        let rows = bins.map { bin in
            [Cell.number(Double(bin.x)), .number(Double(bin.y)), .number(Double(bin.count)),
             bin.value.map(Cell.number) ?? .missing]
        }
        return [.init(section: Self.axesSection, title: panel, headers: Self.axisHeaders, rows: axes),
                .init(section: Self.binsSection, title: panel, headers: Self.binHeaders, rows: rows)]
    }

    static func frequencyTables(title: String?, axes: [[Cell]], bins: [[Cell]],
                                budget: inout Int) -> [MinitabProjectTable]? {
        let cost = axisHeaders.count * 3 + binHeaders.count * bins.count
        guard cost <= budget else { return nil }
        let tables = [MinitabProjectTable(section: axesSection, title: title, headers: axisHeaders, rows: axes),
                      MinitabProjectTable(section: binsSection, title: title, headers: binHeaders, rows: bins)]
        guard safeForExport(tables) else { return nil }
        budget -= cost
        return tables
    }

    public static func plots(in tables: [MinitabProjectTable]) -> [(index: Int, plot: BinnedScatterPlot)] {
        zip(tables.indices, zip(tables, tables.dropFirst())).compactMap { index, pair in
            guard let plot = Self(axes: pair.0, bins: pair.1) else { return nil }
            return (index, plot)
        }
    }

    public static func safeForExport(_ tables: [MinitabProjectTable]) -> Bool {
        let panels = plots(in: tables)
        guard !panels.isEmpty, panels.count * 2 == tables.count,
              panels.enumerated().allSatisfy({ $0.element.index == $0.offset * 2 }),
              tables.allSatisfy({ (try? $0.validate()) != nil }) else { return false }
        return panels.allSatisfy { tables[$0.index].rows[2][4] == .missing }
    }

    private init?(axes: MinitabProjectTable, bins table: MinitabProjectTable) {
        guard axes.section == Self.axesSection, table.section == Self.binsSection, axes.title == table.title,
              axes.headers == Self.axisHeaders, table.headers == Self.binHeaders,
              axes.rows.count == 3, axes.rows.allSatisfy({ $0.count == Self.axisHeaders.count }) else { return nil }
        func decodeAxis(_ row: [Cell]) -> Axis? {
            guard case .text(let label) = row[0], let lower = row[1].number, let step = row[2].number,
                  let count = row[3].number.flatMap(Int.init(exactly:)),
                  row[4] == .missing || row[4].number.map({ (2...10).contains($0) }) == true else { return nil }
            return try? Axis(label: label, lower: lower, step: step, count: count, logBase: row[4].number)
        }
        let color = axes.rows[2]
        guard let x = decodeAxis(axes.rows[0]), let y = decodeAxis(axes.rows[1]),
              case .text(let label) = color[0], let low = color[1].number, let high = color[2].number,
              low.isFinite, high.isFinite, low <= high,
              let kind = color[3].number.flatMap(Int.init(exactly:)).flatMap(Gradient.init(rawValue:)),
              (1...x.count * y.count).contains(table.rows.count) else { return nil }
        var bins: [Bin] = [], used = Set<Int>(), total = 0
        for row in table.rows {
            guard row.count == Self.binHeaders.count,
                  let ix = row[0].number.flatMap(Int.init(exactly:)), (0..<x.count).contains(ix),
                  let iy = row[1].number.flatMap(Int.init(exactly:)), (0..<y.count).contains(iy),
                  let count = row[2].number.flatMap(Int.init(exactly:)),
                  count > 0, count <= WorkbookReading.maxCells - total,
                  row[3] == .missing || row[3].number?.isFinite == true,
                  used.insert(iy * x.count + ix).inserted else { return nil }
            total += count
            bins.append(.init(x: ix, y: iy, count: count, value: row[3].number))
        }
        self.init(panel: axes.title, x: x, y: y, colorLabel: label, gradient: kind, colorRange: low...high, bins: bins)
    }

    private init(panel: String?, x: Axis, y: Axis, colorLabel: String, gradient: Gradient,
                 colorRange: ClosedRange<Double>, bins: [Bin]) {
        self.panel = panel
        self.x = x
        self.y = y
        self.colorLabel = colorLabel
        self.gradient = gradient
        self.colorRange = colorRange
        self.bins = bins
    }

    struct Options {
        var mean: Column?
        var groups: [Column] = []
        var independent = false
        var gradient = Gradient.diverging
        var center: Double?
        var same = Set<Int>()
        var log: [Int: Double] = [:]
    }

    private struct Point {
        let row: Int
        let x: Double
        let y: Double
        let color: Double?
    }

    private struct Accumulator {
        var count = 0
        var colored = 0
        var mean = 0.0

        mutating func add(_ value: Double?) {
            count += 1
            guard let value else { return }
            colored += 1
            let size = Double(colored)
            let delta = value - mean
            mean = delta.isFinite ? mean + delta / size : mean * ((size - 1) / size) + value / size
        }
    }

    private struct PairData {
        let x: Column
        let y: Column
        let points: [Point]
        let xExtent: ClosedRange<Double>
        let yExtent: ClosedRange<Double>
    }

    static func make(_ pairs: [(x: Column, y: Column)], options: Options,
                     cancellation: () throws -> Void) throws -> [[BinnedScatterPlot]] {
        let inputs = options.groups + [options.mean].compactMap { $0 }
        var work = WorkbookReading.maxCells
        let data = try pairs.map { pair in
            func length(_ column: Column) -> Int { max(column.dataRowCount, column.values.count) }
            func value(_ column: Column, at row: Int) -> Cell {
                column.values.indices.contains(row) ? column.values[row] : .missing
            }
            let rows = length(pair.x)
            guard pair.x.kind == .numeric, pair.y.kind == .numeric, length(pair.y) == rows,
                  inputs.allSatisfy({ length($0) == rows }) else {
                throw SigmaError.invalid("Для NPLOT нужны числовые оси и столбцы одинаковой длины.")
            }
            work -= rows
            guard work >= 0 else { throw Statistics.rangeError }
            let points = try (0..<rows).compactMap { row -> Point? in
                if row.isMultiple(of: 1024) { try cancellation() }
                guard let x = value(pair.x, at: row).number, let y = value(pair.y, at: row).number else { return nil }
                let color = options.mean.flatMap { value($0, at: row).number }
                guard options.mean == nil || color != nil else { return nil }
                guard x.isFinite, y.isFinite, color?.isFinite != false else { throw Statistics.rangeError }
                let xValue = try coordinate(x, base: options.log[1])
                let yValue = try coordinate(y, base: options.log[2])
                return .init(row: row, x: xValue, y: yValue, color: color)
            }
            guard let first = points.first else {
                throw SigmaError.invalid("Для пары «\(pair.y.name) × \(pair.x.name)» нет полных наблюдений.")
            }
            var xLow = first.x, xHigh = first.x, yLow = first.y, yHigh = first.y
            for point in points {
                xLow = min(xLow, point.x)
                xHigh = max(xHigh, point.x)
                yLow = min(yLow, point.y)
                yHigh = max(yHigh, point.y)
            }
            return PairData(x: pair.x, y: pair.y, points: points, xExtent: xLow...xHigh, yExtent: yLow...yHigh)
        }
        func sharedExtent(_ axis: KeyPath<PairData, ClosedRange<Double>>, enabled: Bool) -> ClosedRange<Double>? {
            guard enabled, let low = data.lazy.map({ $0[keyPath: axis].lowerBound }).min(),
                  let high = data.lazy.map({ $0[keyPath: axis].upperBound }).max() else { return nil }
            return low...high
        }
        let allX = sharedExtent(\.xExtent, enabled: options.same.contains(1))
        let allY = sharedExtent(\.yExtent, enabled: options.same.contains(2))
        let sharedObservations = data.lazy.map { $0.points.count }.max()
        let colors = options.mean.map { "Среднее · " + $0.name } ?? "Частота"
        let panelsBy = options.independent ? options.groups.map { [$0] } : [options.groups]
        var remaining = WorkbookReading.maxCells
        var allColor: ClosedRange<Double>?
        var result = try data.map { pair -> [BinnedScatterPlot] in
            let observations = pair.points.count
            let x = try Axis(label: pair.x.name, extent: allX ?? pair.xExtent,
                             observations: allX == nil ? observations : sharedObservations ?? observations,
                             logBase: options.log[1])
            let y = try Axis(label: pair.y.name, extent: allY ?? pair.yExtent,
                             observations: allY == nil ? observations : sharedObservations ?? observations,
                             logBase: options.log[2])
            var panels: [BinnedScatterPlot] = [], pairColor: ClosedRange<Double>?
            for groups in panelsBy {
                var counts: [[Cell]: [Int: Accumulator]] = [:]
                for (index, point) in pair.points.enumerated() {
                    if index.isMultiple(of: 1024) { try cancellation() }
                    let group = groups.map { $0.values.indices.contains(point.row) ? $0.values[point.row] : .missing }
                    let bin = y.index(point.y) * x.count + x.index(point.x)
                    if counts[group]?[bin] == nil {
                        remaining -= binHeaders.count
                        guard remaining >= 0 else { throw Statistics.rangeError }
                    }
                    counts[group, default: [:]][bin, default: Accumulator()].add(point.color)
                }
                let keys = counts.keys.sorted { $0.lexicographicallyPrecedes($1, by: Cell.levelPrecedes) }
                for key in keys {
                    try cancellation()
                    guard let occupied = counts[key] else { continue }
                    remaining -= axisHeaders.count * 3
                    guard remaining >= 0 else { throw Statistics.rangeError }
                    let bins = occupied.sorted { $0.key < $1.key }.map { index, value in
                        let color = options.mean == nil ? Double(value.count) : (value.colored > 0 ? value.mean : nil)
                        if let color { pairColor = extend(pairColor, with: color) }
                        return Bin(x: index % x.count, y: index / x.count, count: value.count, value: color)
                    }
                    let panel = groups.isEmpty ? nil : zip(groups, key).map { column, value in
                        "\(column.name) = \(column.displayText(for: value))"
                    }.joined(separator: " · ")
                    panels.append(.init(panel: panel, x: x, y: y, colorLabel: colors, gradient: options.gradient,
                                        colorRange: 0...0, bins: bins))
                }
            }
            if let pairColor {
                allColor = extend(extend(allColor, with: pairColor.lowerBound), with: pairColor.upperBound)
            }
            if !options.same.contains(3) {
                let range = try symmetric(pairColor ?? 0...0, center: options.center)
                for index in panels.indices { panels[index].colorRange = range }
            }
            return panels
        }
        if options.same.contains(3) {
            let range = try symmetric(allColor ?? 0...0, center: options.center)
            for pair in result.indices {
                for panel in result[pair].indices { result[pair][panel].colorRange = range }
            }
        }
        return result
    }

    private static func coordinate(_ value: Double, base: Double?) throws -> Double {
        guard let base else { return value }
        guard value > 0 else { throw SigmaError.invalid("Для логарифмической шкалы нужны положительные значения.") }
        return log(value) / log(base)
    }

    private static func extend(_ range: ClosedRange<Double>?, with value: Double) -> ClosedRange<Double> {
        guard let range else { return value...value }
        return min(range.lowerBound, value)...max(range.upperBound, value)
    }

    private static func symmetric(_ range: ClosedRange<Double>, center: Double?) throws -> ClosedRange<Double> {
        guard let center else { return range }
        let radius = max(abs(range.lowerBound - center), abs(range.upperBound - center))
        let low = center - radius, high = center + radius
        guard low.isFinite, high.isFinite else { throw Statistics.rangeError }
        return low...high
    }
}
