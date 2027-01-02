import Foundation

public struct DotPlot {
    public struct Bin {
        public let center: Double
        public let count: Int
        public let observationRows: [Int]?
    }

    public struct Group {
        public let label: String
        public let bins: [Bin]
    }

    private struct Annotations: Codable {
        let subtitles: [String]
        let footnotes: [String]
    }

    private struct Axis: Codable {
        let lower: Double
        let upper: Double
        let ticks: [Double]
    }

    public let displayedDomain: ClosedRange<Double>
    public let axisTicks: [Double]?
    public let title: String
    public let axis: String
    public let showsTitle: Bool
    public let subtitles: [String]
    public let footnotes: [String]
    public let category: String
    public let domain: ClosedRange<Double>
    public let dateDisplay: Column.DateDisplay?
    public let groups: [Group]
    public let stacked: Bool
    public let hidesFootnote: Bool

    public let panelIndex: Int
    public let panelLayout: MinitabProjectGraph.IndividualValuePlot.PanelLayout?

    private static let section = "DOTPLOT · Интервалы"
    private static let observationHeader = "Строки листа"
    private static let explicitTitleHeader = "Явный заголовок"
    private static let annotationsHeader = "Подписи графика"
    static let markerLimit = 5000

    public var observationsPerDot: Int {
        let bins = groups.flatMap(\.bins)
        let peak: Int
        if stacked {
            var totals: [Double: Int] = [:]
            for bin in bins { totals[bin.center, default: 0] += bin.count }
            peak = totals.values.max() ?? 1
        } else {
            peak = bins.map(\.count).max() ?? 1
        }
        return max(1, (peak + 7) / 8, (bins.map(\.count).reduce(0, +) + Self.markerLimit - 1) / Self.markerLimit)
    }

    public var brushable: Bool {
        observationsPerDot == 1 && groups.allSatisfy { $0.bins.allSatisfy { $0.observationRows != nil } }
    }

    public static func isDotTable(_ table: MinitabProjectTable) -> Bool { table.section == section }

    public init?(table: MinitabProjectTable) {
        let hasRows = table.headers.last == Self.observationHeader
        let dataFields = table.headers.count - (hasRows ? 1 : 0)
        let hasAnnotations = dataFields > 0 && table.headers[dataFields - 1] == Self.annotationsHeader
        let titleFields = dataFields - (hasAnnotations ? 1 : 0)
        let hasExplicitTitle = titleFields > 0 && table.headers[titleFields - 1] == Self.explicitTitleHeader
        let fields = titleFields - (hasExplicitTitle ? 1 : 0)
        guard Self.isDotTable(table), [10, 11, 14, 15].contains(fields), let first = table.rows.first,
              first.count == table.headers.count, (!hasExplicitTitle || first[fields] == .number(1)),
              let low = first[4].number, let high = first[5].number,
              low.isFinite, high.isFinite, high > low, (high - low).isFinite,
              let mode = first[7].number, [0, 1, 2].contains(mode),
              let footnote = first[8].number, [0, 1].contains(footnote),
              (1...WorkbookReading.maxCells / first.count).contains(table.rows.count) else { return nil }
        let annotations: Annotations
        if hasAnnotations {
            guard case .text(let json) = first[titleFields], json.utf8.count <= WorkbookReading.maxFile,
                  let decoded = try? JSONDecoder().decode(Annotations.self, from: Data(json.utf8)),
                  decoded.subtitles.count <= WorkbookReading.maxCells,
                  decoded.footnotes.count <= WorkbookReading.maxCells else { return nil }
            annotations = decoded
        } else { annotations = .init(subtitles: [], footnotes: []) }
        let hasAxis = fields == 11 || fields == 15
        let commonFields = fields - (hasAxis ? 1 : 0)
        if hasAxis {
            guard case .text(let json) = first[commonFields], json.utf8.count < 1024,
                  let axis = try? JSONDecoder().decode(Axis.self, from: Data(json.utf8)),
                  axis.lower <= low, axis.upper >= high, (axis.upper - axis.lower).isFinite,
                  (1...8).contains(axis.ticks.count), zip(axis.ticks, axis.ticks.dropFirst()).allSatisfy(<),
                  axis.ticks.allSatisfy({ (axis.lower...axis.upper).contains($0) }) else { return nil }
            displayedDomain = axis.lower...axis.upper
            axisTicks = axis.ticks
        } else {
            displayedDomain = low...high
            axisTicks = nil
        }
        if commonFields == 14 {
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
        for (position, row) in table.rows.enumerated() {
            guard row.count == first.count, let n = row[0].number, let index = Int(exactly: n), (0..<512).contains(index),
                  index <= bins.count, index >= bins.count - 1, case .text(let label) = row[1],
                  let x = row[2].number, (low...high).contains(x), let c = row[3].number,
                  let count = Int(exactly: c), count > 0, count <= WorkbookReading.maxCells - total,
                  row[4..<commonFields].elementsEqual(first[4..<commonFields]),
                  (!hasAxis || position == 0 || row[commonFields] == .missing),
                  (!hasExplicitTitle || position == 0 || row[fields] == .missing),
                  (!hasAnnotations || position == 0 || row[titleFields] == .missing) else { return nil }
            total += count
            if index == bins.count {
                bins.append([])
                labels.append(label)
            }
            guard labels[index] == label, bins[index].last.map({ $0.center < x }) ?? true else { return nil }
            var observationRows: [Int]?
            if hasRows, count <= Self.markerLimit, case .text(let text) = row[dataFields], text.utf8.count <= count * 12 {
                let parts = text.split(separator: " ")
                let values = parts.compactMap { Int($0) }
                if parts.count == count, values.count == count, values.allSatisfy({ (1...WorkbookReading.maxCells).contains($0) }),
                   zip(values, values.dropFirst()).allSatisfy(<=) {
                    observationRows = values
                }
            }
            bins[index].append(.init(center: x, count: count, observationRows: observationRows))
        }
        let ordered = zip(labels, bins).map { Group(label: $0, bins: $1) }
        self.title = table.title ?? ""
        self.axis = table.headers[2]
        self.showsTitle = !(table.title ?? "").isEmpty && (hasExplicitTitle || table.title != table.headers[2])
        self.subtitles = annotations.subtitles
        self.footnotes = annotations.footnotes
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
        var cutpointLabels = false
        var explicitTitle = false
        var subtitles: [String] = []
        var footnotes: [String] = []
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

    private static func axis(for edges: [Double], cutpoints: Bool) -> Axis? {
        let first = edges[0], last = edges[edges.count - 1]
        let leftStep = edges[1] - first, rightStep = last - edges[edges.count - 2]
        func threeDigits(_ x: Double) -> Double {
            guard x > 0 else { return 0 }
            let scale = pow(10, floor(log10(x)) - 2)
            return scale > 0 ? (x / scale).rounded() * scale : x
        }
        let pad = threeDigits((last - first) / 50)
        let lower = first - max(pad, threeDigits(leftStep / 3))
        let upper = last + max(pad, threeDigits(rightStep / 3))
        guard (upper - lower).isFinite else { return nil }
        let ticks = cutpoints ? edges : zip(edges, edges.dropFirst()).map { $0 + ($1 - $0) / 2 }
        let leftCount = Int(min(1000, (ticks[0] - lower) / leftStep))
        let rightCount = Int(min(1000, (upper - ticks[ticks.count - 1]) / rightStep))
        let before = (0..<leftCount).reversed().map { ticks[0] - Double($0 + 1) * leftStep }
        let after = (0..<rightCount).map { ticks[ticks.count - 1] + Double($0 + 1) * rightStep }
        let candidates = (before + ticks + after).filter { (lower...upper).contains($0) }
        guard !candidates.isEmpty, zip(candidates, candidates.dropFirst()).allSatisfy(<) else { return nil }
        if candidates.count <= 8 { return Axis(lower: lower, upper: upper, ticks: candidates) }
        let step = (candidates.count + 7) / 8
        let increment = Double(step) * (candidates[1] - candidates[0])
        let magnitude = max(abs(candidates[0]), abs(candidates[candidates.count - 1]))
        let tolerance = magnitude == 0 ? 1e-30 : magnitude * 1e-14
        let start: Int
        if candidates[0] <= 0, candidates[candidates.count - 1] >= 0,
           let zero = candidates.firstIndex(where: { abs($0) <= abs($0) * 1e-12 + tolerance }) {
            start = zero % step
        } else {
            start = (0..<step).first { index in
                let ratio = candidates[index] / increment
                return abs(ratio - ratio.rounded()) <= max(abs(ratio), abs(ratio.rounded())) * 1e-12 + tolerance
            } ?? 0
        }
        return Axis(lower: lower, upper: upper,
                    ticks: stride(from: start, to: candidates.count, by: step).map { candidates[$0] })
    }

    private static let panelHeaders = ["Номер панели", "Строк панели", "Столбцов панели", "Отступ"]

    private static func headers(axis: String) -> [String] {
        ["Номер группы", "Группа", axis, "Частота", "Нижняя граница", "Верхняя граница",
         "Тип оси", "Расположение", "Скрыть пояснение", "Категории"]
    }

    static func table(title: String, axis: String, category: String, date: Column.DateDisplay?,
                      groups: [(label: String, values: [Double])], edges: [Double], options: Options,
                      panelIndex: Int = 0, panelLayout: MinitabProjectGraph.IndividualValuePlot.PanelLayout? = nil,
                      observationRows: [[Int]] = [],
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
        let hasRows = observationRows.count == groups.count
            && groups.reduce(0, { $0 + $1.values.count }) <= Self.markerLimit
            && zip(groups, observationRows).allSatisfy { $0.values.count == $1.count }
        var rowCells: [Cell] = []
        let matchesBoundary: (Double, Double) -> Bool = { value, edge in
            if date == .time || date == .dateTime { return abs(value - edge) <= 2 * max(value.ulp, edge.ulp) }
            switch options.bins {
            case .cutpoints, .midpoints: return Statistics.matchesCutpoint(value, edge)
            case .automatic, .intervals: return HistogramAutomaticIntervals.matchesBoundary(value, edge)
            }
        }
        for (index, group) in groups.enumerated() {
            try cancellation()
            let bins = try Statistics.histogram(group.values.map(Optional.some), cutpoints: edges, matchingBoundary: matchesBoundary)
            var source: [Int: [Int]] = [:]
            if hasRows {
                for (value, row) in zip(group.values, observationRows[index]) {
                    let bin = Statistics.histogramBinIndex(for: value, edges: edges, matchingBoundary: matchesBoundary)
                    source[bin, default: []].append(row)
                }
            }
            for (offset, bin) in bins.enumerated() where bin.count > 0 {
                let center = bin.lower + (bin.upper - bin.lower) / 2
                rows.append([.number(Double(index)), .text(group.label), .number(center), .number(Double(bin.count))] + suffix)
                if hasRows { rowCells.append(.text((source[offset] ?? []).map(String.init).joined(separator: " "))) }
            }
        }
        var headers = Self.headers(axis: axis)
        if suffix.count == 10 { headers += DotPlot.panelHeaders }
        if let axis = Self.axis(for: edges, cutpoints: options.cutpointLabels), !rows.isEmpty {
            let json = String(decoding: try JSONEncoder().encode(axis), as: UTF8.self)
            headers.append("Шкала оси")
            for index in rows.indices { rows[index].append(index == 0 ? .text(json) : .missing) }
        }
        if options.explicitTitle && !title.isEmpty && title == axis {
            headers.append(Self.explicitTitleHeader)
            for index in rows.indices { rows[index].append(index == 0 ? .number(1) : .missing) }
        }
        if !options.subtitles.isEmpty || !options.footnotes.isEmpty {
            let json = String(decoding: try JSONEncoder().encode(Annotations(subtitles: options.subtitles, footnotes: options.footnotes)), as: UTF8.self)
            headers.append(Self.annotationsHeader)
            for index in rows.indices { rows[index].append(index == 0 ? .text(json) : .missing) }
        }
        if hasRows {
            headers.append(Self.observationHeader)
            for index in rows.indices { rows[index].append(rowCells[index]) }
        }
        let result = MinitabProjectTable(section: Self.section, title: title, headers: headers, rows: rows)
        guard Self(table: result) != nil else { throw Statistics.rangeError }
        return result
    }
}

extension DotPlot {
    struct NativeDocument: Decodable {
        typealias Storage = MinitabHistogramDocument.FigureData
        struct Model: Decodable {
            let ClassId, NumBins, RealGroupCt, DotWeight: Int
            let MidPointCol: Storage.Column
            let XDataMin, XDataMax: Double
            let BinCount: [[Int]]
            let BinPosCoord, GroupPosCoord, RowPosCoord: [Int]
        }
        struct FigureData: Decodable {
            struct State: Decodable { let Stack, NoDotFootnote: Bool }
            struct Labels: Decodable {
                let AxisLabel: Storage.AxisLabelState.Label?
                let AxisLabels: [Storage.AxisLabelState.Label]?
                var text: String? {
                    if let value = AxisLabel?.LabelText?.WorksheetVar?.values.TextData?.first,
                       !value.isEmpty, value != "Default Axis Label" { return value }
                    guard AxisLabels?.count == 1,
                          let value = AxisLabels?.first?.LabelText?.WorksheetVar?.values.TextData?.first,
                          !value.isEmpty, value != "Default Axis Label" else { return nil }
                    return value
                }
            }
            let ClassId: Int
            let GraphModels: [Model]
            struct Panel: Decodable {
                let GraphModels: [Int]
                let PanelLabel: Storage.Panel.Label?
            }
            let Panels: [Panel]
            let ShowPanelLabels: Bool?
            let FigureState: State
            let AxisLabelStates: [Labels]
            let YTickLabels: [[[String]]]
        }
        let Figure: FigureData

        func tables() -> [MinitabProjectTable]? {
            let count = Figure.Panels.count
            guard Figure.ClassId == 223, (1...32).contains(count), !Figure.FigureState.Stack,
                  Figure.GraphModels.count == count, Figure.YTickLabels.count == count,
                  Figure.AxisLabelStates.count == 2, let axis = Figure.AxisLabelStates[0].text else { return nil }
            var tables: [MinitabProjectTable] = []
            var used = Set<Int>()
            for (index, panel) in Figure.Panels.enumerated() {
                guard panel.GraphModels.count == 1, let key = panel.GraphModels.first,
                      Figure.GraphModels.indices.contains(key), used.insert(key).inserted,
                      let table = table(model: Figure.GraphModels[key], axis: axis, index: index) else { return nil }
                tables.append(table)
            }
            return tables
        }

        private func table(model: Model, axis: String, index: Int) -> MinitabProjectTable? {
            let ticks = Figure.YTickLabels[index]
            let labels: [String]
            let category: String
            if ticks.count == 1, model.RealGroupCt == 1 {
                labels = [""]
                category = ""
            } else {
                guard ticks.count == 2, ticks[1].count == model.RealGroupCt,
                      let name = Figure.AxisLabelStates[1].text else { return nil }
                // Minitab stores vertical tick labels from bottom to top, opposite the model order.
                labels = Array(ticks[1].reversed())
                category = name
            }
            guard model.ClassId == 224, model.DotWeight == 1, (1...512).contains(model.RealGroupCt),
                  let centers = model.MidPointCol.values.NumericData, centers.count == model.NumBins,
                  !centers.isEmpty, zip(centers, centers.dropFirst()).allSatisfy(<),
                  model.BinCount.count == model.RealGroupCt,
                  model.BinCount.allSatisfy({ $0.count == centers.count }),
                  (1...DotPlot.markerLimit).contains(model.RowPosCoord.count),
                  model.RowPosCoord.count == model.GroupPosCoord.count,
                  model.RowPosCoord.count == model.BinPosCoord.count,
                  Set(model.RowPosCoord).count == model.RowPosCoord.count else { return nil }

            var sources: [Int: [Int]] = [:]
            for i in model.RowPosCoord.indices {
                let group = model.GroupPosCoord[i], bin = model.BinPosCoord[i], row = model.RowPosCoord[i]
                guard model.BinCount.indices.contains(group), centers.indices.contains(bin),
                      (1...WorkbookReading.maxCells).contains(row) else { return nil }
                sources[group * centers.count + bin, default: []].append(row)
            }
            let count = Figure.Panels.count
            var headers = DotPlot.headers(axis: axis)
            var layout: [Cell] = []
            if count > 1 {
                let columns = Int(ceil(sqrt(Double(count))))
                headers += DotPlot.panelHeaders
                layout = [.number(Double(index)), .number(Double((count + columns - 1) / columns)),
                          .number(Double(columns)), .missing]
            }
            var rows: [[Cell]] = []
            for (group, counts) in model.BinCount.enumerated() {
                for (bin, count) in counts.enumerated() {
                    let ids = sources[group * centers.count + bin] ?? []
                    guard ids.count == count else { return nil }
                    if count == 0 { continue }
                    rows.append([.number(Double(group)), .text(labels[group]), .number(centers[bin]),
                                 .number(Double(count)), .number(model.XDataMin), .number(model.XDataMax),
                                 .text("numeric"), .number(0), .number(Figure.FigureState.NoDotFootnote ? 1 : 0),
                                 .text(category)] + layout + [.text(ids.sorted().map(String.init).joined(separator: " "))])
                }
            }
            let title = Figure.ShowPanelLabels == false ? nil : Figure.Panels[index].PanelLabel?.PanelLabel
            let table = MinitabProjectTable(section: DotPlot.section, title: title == "" ? nil : title,
                                            headers: headers + [DotPlot.observationHeader], rows: rows)
            return DotPlot(table: table)?.groups.count == model.RealGroupCt ? table : nil
        }
    }
}
