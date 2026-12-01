import Foundation

public struct DotPlot {
    public struct Bin {
        public let center: Double
        public let count: Int
    }

    public struct Group {
        public let label: String
        public let bins: [Bin]
    }

    public let title: String
    public let axis: String
    public let category: String
    public let domain: ClosedRange<Double>
    public let dateDisplay: Column.DateDisplay?
    public let groups: [Group]
    public let stacked: Bool
    public let hidesFootnote: Bool

    public let panelIndex: Int
    public let panelLayout: MinitabProjectGraph.IndividualValuePlot.PanelLayout?

    private static let section = "DOTPLOT · Интервалы"

    public static func isDotTable(_ table: MinitabProjectTable) -> Bool { table.section == section }

    public init?(table: MinitabProjectTable) {
        guard Self.isDotTable(table), [10, 14].contains(table.headers.count), let first = table.rows.first,
              first.count == table.headers.count, let low = first[4].number, let high = first[5].number,
              low.isFinite, high.isFinite, high > low, (high - low).isFinite,
              let mode = first[7].number, [0, 1, 2].contains(mode),
              let footnote = first[8].number, [0, 1].contains(footnote),
              (1...WorkbookReading.maxCells / first.count).contains(table.rows.count) else { return nil }
        if first.count == 14 {
            guard let index = first[10].number.flatMap(Int.init(exactly:)),
                  let rows = first[11].number.flatMap(Int.init(exactly:)),
                  let columns = first[12].number.flatMap(Int.init(exactly:)),
                  (1...32).contains(rows), (1...32).contains(columns), (0..<rows * columns).contains(index),
                  first[13] == .missing || first[13].number.map({ (0...0.25).contains($0) }) == true else { return nil }
            panelIndex = index
            panelLayout = .init(rows: rows, columns: columns, margin: first[13].number)
        } else {
            panelIndex = 0
            panelLayout = nil
        }
        let code = first[6].text
        let date = Column.DateDisplay(rawValue: code)
        guard code == "numeric" || date != nil else { return nil }
        var bins: [[Bin]] = [], labels: [String] = []
        var total = 0
        for row in table.rows {
            guard row.count == first.count, let n = row[0].number, let index = Int(exactly: n), (0..<512).contains(index),
                  index <= bins.count, index >= bins.count - 1, case .text(let label) = row[1],
                  let x = row[2].number, (low...high).contains(x), let c = row[3].number,
                  let count = Int(exactly: c), count > 0, count <= WorkbookReading.maxCells - total,
                  row.dropFirst(4).elementsEqual(first.dropFirst(4)) else { return nil }
            total += count
            if index == bins.count {
                bins.append([])
                labels.append(label)
            }
            guard labels[index] == label, bins[index].last.map({ $0.center < x }) ?? true else { return nil }
            bins[index].append(.init(center: x, count: count))
        }
        let ordered = zip(labels, bins).map { Group(label: $0, bins: $1) }
        self.title = table.title ?? ""
        self.axis = table.headers[2]
        self.category = first[9].text
        self.domain = low...high
        self.dateDisplay = date
        self.groups = mode == 2 ? Array(ordered.reversed()) : ordered
        self.stacked = mode != 0
        self.hidesFootnote = footnote == 1
    }

    enum Binning {
        case automatic, cutpoints([Double]), midpoints([Double]), intervals(ClosedRange<Int>, cutpointTicks: Bool)
    }

    struct Options {
        var bins = Binning.automatic
        var stack = 0
        var hideFootnote = false
    }

    static func boundaries(_ input: [Double], binning: Binning, intervalLimit: Int, dateAxis: Column.DateDisplay?, clockUnit: Int = 13) throws -> [Double] {
        guard let low = input.min(), let high = input.max(), low.isFinite, high.isFinite,
              (high - low).isFinite else { throw Statistics.rangeError }
        switch binning {
        case .automatic where dateAxis == .time || dateAxis == .dateTime:
            if let edges = clockEdges(input, low: low, high: high, limit: intervalLimit, formatUnit: clockUnit) { return edges }
        case .automatic where dateAxis == .date:
            if let edges = calendarEdges(input, low: low, high: high, limit: intervalLimit) { return edges }
        case .automatic where dateAxis == nil && high > low:
            if let edges = HistogramAutomaticIntervals.cutpoints(for: input, dotIntervalLimit: intervalLimit) { return edges }
        case .cutpoints(let values):
            return values
        case .midpoints(let values):
            guard let first = values.first, values.count >= 2 else { throw Statistics.rangeError }
            let width = values[1] - first
            guard width > 0, width.isFinite, zip(values, values.dropFirst()).allSatisfy({
                HistogramAutomaticIntervals.matchesBoundary($1 - $0, width)
            }) else { throw SigmaError.invalid("MIDPOINT требует равноотстоящие центры интервалов.") }
            return [first - width / 2] + values.map { $0 + width / 2 }
        case .intervals(let counts, let cutpointTicks):
            if dateAxis == .time || dateAxis == .dateTime,
               let edges = clockEdges(input, low: low, high: high, limit: counts.upperBound, formatUnit: clockUnit) {
                return edges
            }
            if dateAxis == .date, let edges = calendarEdges(input, low: low, high: high, limit: counts.upperBound) {
                return edges
            }
            if dateAxis == nil, let edges = HistogramAutomaticIntervals.scaledCutpoints(covering: low...high, counts: counts,
                                                                       cutpointTicks: cutpointTicks) {
                return edges
            }
            if high == low { break }
            // Other calendar units retain the existing split until their scaling is reconstructed.
            let count = dateAxis != nil ? counts.lowerBound + (counts.upperBound - counts.lowerBound) / 2 : counts.lowerBound
            let span = high - low
            let edges = [low] + (1..<count).map { low + span * (Double($0) / Double(count)) } + [high]
            return edges.reduce(into: []) { if $0.last != $1 { $0.append($1) } }
        default:
            break
        }
        if low == high {
            let radius = max(0.5, low.ulp * 2)
            return [low - radius, low + radius]
        }
        // shortcut: use a decimal grid for unsupported axis formats or ranges.
        let target = (high - low) / 32
        let decade = pow(10, floor(log10(target)))
        if decade.isFinite, decade > 0,
           let width = [1.0, 2, 2.5, 5, 10].map({ $0 * decade }).first(where: { $0 >= target }),
           (low / width).isFinite, (high / width).isFinite {
            let first = floor(low / width + 0.5) - 0.5
            let last = floor(high / width + 0.5) + 0.5
            if let intervals = Int(exactly: last - first), (1...64).contains(intervals) {
                var edges = (0...intervals).map { (first + Double($0)) * width }
                edges[0] = min(edges[0], low)
                edges[intervals] = max(edges[intervals], high)
                if edges.allSatisfy(\.isFinite), zip(edges, edges.dropFirst()).allSatisfy(<) { return edges }
            }
        }
        return [low, high]
    }

    private static func clockEdges(_ input: [Double], low: Double, high: Double, limit: Int, formatUnit: Int) -> [Double]? {
        guard let first = input.first, WorksheetDates.contains(low), WorksheetDates.contains(high) else { return nil }
        let day = WorksheetDates.dayMilliseconds
        func ticks(_ value: Double) -> Int { Int((value * Double(day)).rounded()) }
        let origin = ticks(first)
        // FindUnitOfTime compares clock components, then limits precision to the worksheet mask.
        let units = [(17, 1, [1, 2, 4, 5, 8, 10, 20, 25, 40, 50, 100, 125, 200, 250, 500]),
                     (15, 10, [1, 2, 4, 5, 10, 20, 25, 50]),
                     (14, 1_000, [1, 2, 3, 4, 5, 6, 10, 12, 15, 20, 30]),
                     (13, 60_000, [1, 2, 3, 4, 5, 6, 10, 12, 15, 20, 30]),
                     (12, 3_600_000, [1, 2, 3, 4, 6, 8, 12])]
        let clock = input.map { ((ticks($0) % day) + day) % day }
        let reference = ((origin % day) + day) % day
        let component = [(17, 1, 1000), (14, 1000, 60), (13, 60_000, 60), (12, 3_600_000, 24)]
        let varied = component.first { _, scale, period in
            clock.contains { $0 / scale % period != reference / scale % period }
        }?.0
        if varied == nil && low != high {
            let dates = input.map { floor($0) }
            return calendarEdges(dates, low: floor(low), high: floor(high), limit: limit)
        }
        let finest = min(varied ?? formatUnit, formatUnit)
        let lower = ticks(low), upper = ticks(high)
        for (unit, scale, steps) in units where unit <= finest {
            for step in steps {
                let width = step * scale
                guard (upper - lower) / width + 1 <= limit else { continue }
                let start = lower - ((lower % scale + scale) % scale)
                let count = (upper - start) / width + 1
                guard count <= 1000 else { return nil }
                return (0...count).map { Double(start + $0 * width) / Double(day) }
            }
        }
        return calendarEdges(input, low: low, high: high, limit: limit, fromClock: true)
    }

    private static func calendarEdges(_ input: [Double], low: Double, high: Double, limit: Int, fromClock: Bool = false) -> [Double]? {
        guard let first = input.first, WorksheetDates.contains(low), WorksheetDates.contains(high),
              fromClock || input.allSatisfy({ $0 == floor($0) }) else { return nil }
        let monthStart = WorksheetDates.firstDay(ofMonthIndex:)
        func parts(_ value: Double) -> (month: Int, day: Int, fromEnd: Int) {
            let date = WorksheetDates.dateParts(Int(floor(value)))
            let month = date.year * 12 + date.month - 1
            return (month, date.day, monthStart(month + 1) - 1 - Int(floor(value)))
        }
        let firstDate = parts(first)
        let nearEnd = input.dropFirst().first.map { parts($0).fromEnd <= 2 } ?? false
        var monthly = false
        var daily = fromClock || low == high
        for value in input.dropFirst() where !daily {
            let date = parts(value)
            daily = date.day != firstDate.day && !(nearEnd && date.fromEnd == firstDate.fromEnd)
            monthly = monthly || date.month % 12 != firstDate.month % 12
        }
        if daily {
            for step in [1.0, 2, 3, 5, 6, 10, 15] {
                let count = floor((high - low) / step) + 1
                if count <= Double(limit) {
                    let start = floor(low)
                    let intervals = Int(floor((high - start) / step)) + 1
                    return (0...intervals).map { start + Double($0) * step }
                }
            }
        }

        let start = parts(low), end = parts(high)
        // Count ticks from the observed date when choosing the step. Anchor the resulting bins
        // at the first of the selected month or year, as mCalcDateTimeBins does.
        func tickCount(monthStep: Int, yearly: Bool) -> Int {
            let span = yearly ? (end.month / 12 - start.month / 12) * 12 : end.month - start.month
            let intervals = span / monthStep
            let lastTick = monthStart(start.month + intervals * monthStep) + start.day - 1
            return intervals + (Double(lastTick) + (low - floor(low)) <= high ? 1 : 0)
        }
        let yearly = !(daily || monthly) || tickCount(monthStep: 6, yearly: false) > limit
        let steps = yearly ? [12, 24, 60, 120, 300, 600, 1200] : [1, 2, 3, 4, 6]
        let step = steps.first { tickCount(monthStep: $0, yearly: yearly) <= limit }
            ?? (12 * (100 * tickCount(monthStep: 1200, yearly: true) / limit))
        let anchor = yearly ? start.month / 12 * 12 : start.month
        let count = (end.month - anchor) / step + 1
        guard count <= 1000 else { return nil }
        return (0...count).map { Double(monthStart(anchor + $0 * step)) }
    }

    static func table(title: String, axis: String, category: String, date: Column.DateDisplay?,
                      groups: [(label: String, values: [Double])], edges: [Double], options: Options,
                      panelIndex: Int = 0, panelLayout: MinitabProjectGraph.IndividualValuePlot.PanelLayout? = nil,
                      cancellation: () throws -> Void) throws -> MinitabProjectTable {
        guard let low = edges.first, let high = edges.last, (high - low).isFinite,
              (1...512).contains(groups.count), (2...1001).contains(edges.count),
              zip(edges, edges.dropFirst()).allSatisfy(<) else {
            throw SigmaError.invalid("Проверьте число групп и границы интервалов точечной диаграммы.")
        }
        var suffix: [Cell] = [.number(low), .number(high), .text(date?.rawValue ?? "numeric"),
                              .number(Double(options.stack)), .number(options.hideFootnote ? 1 : 0), .text(category)]
        if let panelLayout, let rows = panelLayout.rows, let columns = panelLayout.columns {
            suffix += [.number(Double(panelIndex)), .number(Double(rows)), .number(Double(columns)), panelLayout.margin.map(Cell.number) ?? .missing]
        }
        var rows: [[Cell]] = []
        for (index, group) in groups.enumerated() {
            try cancellation()
            let bins = try Statistics.histogram(group.values.map(Optional.some), cutpoints: edges, matchingBoundary: { value, edge in
                if date == .time || date == .dateTime {
                    return abs(value - edge) <= 2 * max(value.ulp, edge.ulp)
                }
                return HistogramAutomaticIntervals.matchesBoundary(value, edge)
            })
            for bin in bins where bin.count > 0 {
                let center = bin.lower + (bin.upper - bin.lower) / 2
                rows.append([.number(Double(index)), .text(group.label), .number(center), .number(Double(bin.count))] + suffix)
            }
        }
        var headers = ["Номер группы", "Группа", axis, "Частота", "Нижняя граница", "Верхняя граница",
                       "Тип оси", "Расположение", "Скрыть пояснение", "Категории"]
        if suffix.count == 10 { headers += ["Номер панели", "Строк панели", "Столбцов панели", "Отступ"] }
        let result = MinitabProjectTable(section: Self.section, title: title, headers: headers, rows: rows)
        guard Self(table: result) != nil else { throw Statistics.rangeError }
        return result
    }
}
