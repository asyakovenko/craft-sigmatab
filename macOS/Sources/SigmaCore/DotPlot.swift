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

    private static let section = "DOTPLOT · Интервалы"

    public static func isDotTable(_ table: MinitabProjectTable) -> Bool { table.section == section }

    public init?(table: MinitabProjectTable) {
        guard Self.isDotTable(table), table.headers.count == 10, let first = table.rows.first,
              first.count == 10, let low = first[4].number, let high = first[5].number,
              low.isFinite, high.isFinite, high > low, (high - low).isFinite,
              let mode = first[7].number, [0, 1, 2].contains(mode),
              let footnote = first[8].number, [0, 1].contains(footnote),
              (1...WorkbookReading.maxCells / 10).contains(table.rows.count) else { return nil }
        let code = first[6].text
        let date = Column.DateDisplay(rawValue: code)
        guard code == "numeric" || date != nil else { return nil }
        var bins: [[Bin]] = [], labels: [String] = []
        var total = 0
        for row in table.rows {
            guard row.count == 10, let n = row[0].number, let index = Int(exactly: n), (0..<512).contains(index),
                  index <= bins.count, index >= bins.count - 1, case .text(let label) = row[1],
                  let x = row[2].number, (low...high).contains(x), let c = row[3].number,
                  let count = Int(exactly: c), count > 0, count <= WorkbookReading.maxCells - total,
                  row.suffix(6).elementsEqual(first.suffix(6)) else { return nil }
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

    static func boundaries(_ input: [Double], binning: Binning, singlePanel: Bool, dateAxis: Column.DateDisplay?) throws -> [Double] {
        guard let low = input.min(), let high = input.max(), low.isFinite, high.isFinite,
              (high - low).isFinite else { throw Statistics.rangeError }
        switch binning {
        case .automatic where singlePanel && dateAxis == .date:
            if let edges = calendarEdges(input, low: low, high: high, limit: 75) { return edges }
        case .automatic where singlePanel && dateAxis == nil && high > low:
            // Full-width landscape figure, one panel column, default marker size 0.5.
            if let edges = HistogramAutomaticIntervals.cutpoints(for: input, dotIntervalLimit: 75) { return edges }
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
        // shortcut: grouped and date layouts use a decimal grid until their native axis settings are reconstructed.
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

    private static func calendarEdges(_ input: [Double], low: Double, high: Double, limit: Int) -> [Double]? {
        guard let first = input.first, WorksheetDates.contains(low), WorksheetDates.contains(high),
              input.allSatisfy({ $0 == floor($0) }) else { return nil }
        let monthStart = WorksheetDates.firstDay(ofMonthIndex:)
        func parts(_ value: Double) -> (month: Int, day: Int, fromEnd: Int) {
            let date = WorksheetDates.dateParts(Int(value))
            let month = date.year * 12 + date.month - 1
            return (month, date.day, monthStart(month + 1) - 1 - Int(value))
        }
        let firstDate = parts(first)
        let nearEnd = input.dropFirst().first.map { parts($0).fromEnd <= 2 } ?? false
        var monthly = false
        var daily = low == high
        for value in input.dropFirst() where !daily {
            let date = parts(value)
            daily = date.day != firstDate.day && !(nearEnd && date.fromEnd == firstDate.fromEnd)
            monthly = monthly || date.month % 12 != firstDate.month % 12
        }
        if daily {
            for step in [1.0, 2, 3, 5, 6, 10, 15] {
                let count = floor((high - low) / step) + 1
                if count <= Double(limit) { return (0...Int(count)).map { low + Double($0) * step } }
            }
        }

        let start = parts(low), end = parts(high)
        // Count ticks from the observed date when choosing the step. Anchor the resulting bins
        // at the first of the selected month or year, as mCalcDateTimeBins does.
        func tickCount(monthStep: Int, yearly: Bool) -> Int {
            let span = yearly ? (end.month / 12 - start.month / 12) * 12 : end.month - start.month
            let intervals = span / monthStep
            let lastTick = monthStart(start.month + intervals * monthStep) + start.day - 1
            return intervals + (lastTick <= Int(high) ? 1 : 0)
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
                      cancellation: () throws -> Void) throws -> MinitabProjectTable {
        guard let low = edges.first, let high = edges.last, (high - low).isFinite,
              (1...512).contains(groups.count), (2...1001).contains(edges.count),
              zip(edges, edges.dropFirst()).allSatisfy(<) else {
            throw SigmaError.invalid("Проверьте число групп и границы интервалов точечной диаграммы.")
        }
        let suffix: [Cell] = [.number(low), .number(high), .text(date?.rawValue ?? "numeric"),
                              .number(Double(options.stack)), .number(options.hideFootnote ? 1 : 0), .text(category)]
        var rows: [[Cell]] = []
        for (index, group) in groups.enumerated() {
            try cancellation()
            let bins = try Statistics.histogram(group.values.map(Optional.some), cutpoints: edges)
            for bin in bins where bin.count > 0 {
                let center = bin.lower + (bin.upper - bin.lower) / 2
                rows.append([.number(Double(index)), .text(group.label), .number(center), .number(Double(bin.count))] + suffix)
            }
        }
        let headers = ["Номер группы", "Группа", axis, "Частота", "Нижняя граница", "Верхняя граница",
                       "Тип оси", "Расположение", "Скрыть пояснение", "Категории"]
        let result = MinitabProjectTable(section: Self.section, title: title, headers: headers, rows: rows)
        guard Self(table: result) != nil else { throw Statistics.rangeError }
        return result
    }
}
