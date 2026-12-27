import Foundation

public enum RepairableGrowth {
    public static let title = "Непараметрическая кривая роста"
    public typealias Estimate = ReliabilityDistributionID.Estimate

    public struct Input: Sendable {
        public let start: Column
        public let end: Column?
        public let system: Column?
        public let systemsAtRisk: Column?
        public let retirement: Column?
        public let cost: Column?

        public init(start: Column, end: Column? = nil, system: Column? = nil,
                    systemsAtRisk: Column? = nil, retirement: Column? = nil, cost: Column? = nil) {
            self.start = start
            self.end = end
            self.system = system
            self.systemsAtRisk = systemsAtRisk
            self.retirement = retirement
            self.cost = cost
        }
    }

    public enum Layout: String, CaseIterable, Codable, Sendable {
        case overlay = "На одном графике"
        case panels = "В отдельных панелях"
        case separate = "Отдельные графики"
    }

    public struct Options: Codable, Equatable, Sendable {
        public var confidence = 0.95
        public var side = ReliabilityDistributionID.ConfidenceSide.twoSided
        public var timeTruncated = false
        public var retirementValue: Cell?
        public var curvePlot = true
        public var differencePlot = true
        public var eventPlot = true
        public var eventCosts = false
        public var plotConfidence = true
        public var layout = Layout.overlay
        public var xMinimum: Double?
        public var xMaximum: Double?
        public var xLabel: String?

        public init() {}

        var valid: Bool {
            confidence > 0 && (1 + confidence) / 2 < 1
            && (xMinimum?.isFinite ?? true) && (xMaximum?.isFinite ?? true)
            && (xMinimum ?? -.infinity) < (xMaximum ?? .infinity)
            && (retirementValue.map { $0 != .missing && ($0.number?.isFinite ?? true) } ?? true)
        }
    }

    public struct Point: Codable, Equatable, Sendable {
        public let time: Double
        public let system: String?
        public let atRisk: Double?
        public let estimate: Estimate
    }

    public struct Event: Codable, Equatable, Sendable {
        public let system: String
        public let start: Double
        public let time: Double
        public let cost: Double
        public let retired: Bool
    }

    public struct Curve: Codable, Equatable, Sendable {
        public let name: String
        public let systems: Int
        public let grouped: Bool
        public let intervals: Bool
        public let usesCost: Bool
        public let omittedRows: Int
        public let events: [Event]
        public let points: [Point]
    }

    public struct Comparison: Codable, Equatable, Sendable {
        public let first: Int
        public let second: Int
        public let points: [Point]
    }

    public struct Result: Codable, Equatable, Sendable {
        public let options: Options
        public let inputs: [String]
        public let curves: [Curve]
        public let comparisons: [Comparison]

        public func report(in sheet: Worksheet) -> AnalysisRun {
            AnalysisRun(title: title, worksheet: sheet.name, worksheetID: sheet.id, worksheetRevision: sheet.dataRevision,
                        inputs: inputs, metrics: [], repairableGrowth: self)
        }

        var exportTables: [MinitabProjectTable] {
            var tables = [MinitabProjectTable(section: title, title: "Системы",
                                               headers: ["Выборка", "Систем", "Исключено строк"],
                                               rows: curves.map { [.text($0.name), .number(Double($0.systems)), .number(Double($0.omittedRows))] })]
            for curve in curves where !curve.points.isEmpty {
                let name = curve.usesCost ? "Накопленные средние затраты" : "Среднее накопленное число отказов"
                tables.append(.init(section: curve.name, title: name,
                                    headers: ["Время", "Под риском", "Среднее", "SE", "Нижняя граница", "Верхняя граница"],
                                    rows: curve.points.map { [.number($0.time), $0.atRisk.map(Cell.number) ?? .missing] + $0.estimate.estimateCells }))
            }
            for comparison in comparisons {
                let label = curves[comparison.first].name + " − " + curves[comparison.second].name
                tables.append(.init(section: label, title: "Разность накопленных средних",
                                    headers: ["Время", "Разность", "SE", "Нижняя граница", "Верхняя граница"],
                                    rows: comparison.points.map { [.number($0.time)] + $0.estimate.estimateCells }))
            }
            return tables
        }

        func validate() throws {
            guard options.valid, !inputs.isEmpty, (1...50).contains(curves.count) else { throw invalidReport }
            func valid(_ points: [Point]) -> Bool {
                points.allSatisfy { $0.time.isFinite && $0.time >= 0 && $0.estimate.valid }
                    && zip(points, points.dropFirst()).allSatisfy { $0.time <= $1.time }
            }
            for curve in curves {
                guard (1...WorkbookReading.maxCells).contains(curve.systems),
                      (0...WorkbookReading.maxCells).contains(curve.omittedRows),
                      valid(curve.points),
                      curve.points.allSatisfy({ point in
                          point.estimate.value >= 0 && (point.atRisk.map { (0.5...Double(curve.systems)).contains($0) } ?? false)
                      }), zip(curve.points, curve.points.dropFirst()).allSatisfy({ $0.estimate.value <= $1.estimate.value }),
                      curve.events.allSatisfy({ $0.start.isFinite && $0.start >= 0 && $0.time.isFinite
                          && $0.time >= $0.start && $0.cost >= 0 && $0.cost.isFinite && (!$0.retired || $0.cost == 0) }),
                      curve.grouped ? curve.intervals && curve.events.isEmpty && !curve.points.isEmpty : !curve.events.isEmpty else {
                    throw invalidReport
                }
            }
            var compared = Set<Int>()
            for comparison in comparisons {
                guard comparison.first == 0, comparison.second > 0, curves.indices.contains(comparison.second),
                      compared.insert(comparison.second).inserted,
                      !comparison.points.isEmpty, valid(comparison.points),
                      comparison.points.allSatisfy({ $0.system == nil && $0.atRisk == nil }) else { throw invalidReport }
            }
        }
    }

    struct Row {
        let system: Cell
        let start: Double
        let time: Double
        let cost: Double
        let population: Int?
        let rowIndex: Int
        var retired: Bool
    }

    struct Sample {
        let name: String
        let rows: [Row]
        let omitted: Int
        let sourceIndex: Int
        let intervals: Bool
        let usesCost: Bool
        let grouped: Bool
        let marked: Bool
    }

    private struct Increment {
        let time: Double
        let system: String?
        let weights: [(Cell, Double)]
    }

    public static func run(_ inputs: [Input], by group: Column? = nil, options: Options = .init(),
                           cancellation: () throws -> Void = {}) throws -> Result {
        let (names, samples) = try prepare(inputs, by: group, options: options, cancellation: cancellation)
        let critical = -Statistics.normalQuantile((1 - options.confidence) / (options.side == .twoSided ? 2 : 1))
        let curves = try samples.map { sample in
            try cancellation()
            if sample.grouped { return try groupedCurve(sample.rows, name: sample.name, missing: sample.omitted) }
            return try curve(sample, options: options, critical: critical, cancellation: cancellation)
        }
        let comparisons = try compare(curves, critical: critical, side: options.side, cancellation: cancellation)
        let result = Result(options: options, inputs: names, curves: curves, comparisons: comparisons)
        try result.validate()
        return result
    }

    static func prepare(_ inputs: [Input], by group: Column?, options: Options,
                        cancellation: () throws -> Void) throws -> ([String], [Sample]) {
        guard options.valid, (1...50).contains(inputs.count), group == nil || inputs.count == 1,
              options.retirementValue == nil || inputs.allSatisfy({ $0.retirement != nil }) else { throw invalidInput }
        var names: [String] = [], samples: [Sample] = []
        for (sourceIndex, input) in inputs.enumerated() {
            let numeric = [input.start] + [input.end, input.systemsAtRisk, input.cost].compactMap { $0 }
            guard numeric.allSatisfy({ $0.kind == .numeric }),
                  input.systemsAtRisk == nil || (input.end != nil && input.system == nil && input.cost != nil),
                  input.end == nil || (input.retirement == nil && !options.timeTruncated),
                  !options.timeTruncated || input.retirement == nil else { throw invalidInput }
            let columns = numeric + [input.system, input.retirement, group].compactMap { $0 }
            for column in columns where !names.contains(column.name) { names.append(column.name) }

            let indicators = Set(input.retirement?.values.filter { $0 != .missing } ?? [])
            let retirementValue = options.retirementValue ?? indicators.min(by: Cell.levelPrecedes)
            if input.retirement != nil {
                guard (1...2).contains(indicators.count), let retirementValue, indicators.contains(retirementValue) else {
                    throw invalidInput
                }
            }
            var grouped: [Cell: [Row]] = [:], omitted: [Cell: Int] = [:]
            let sampleName = Cell.text(input.start.name)
            func cell(_ column: Column, _ index: Int) -> Cell {
                index < column.values.count ? column.values[index] : .missing
            }
            for index in 0..<max(input.start.dataRowCount, input.end?.dataRowCount ?? 0) {
                if index.isMultiple(of: 256) { try cancellation() }
                let key = group.map { cell($0, index) } ?? sampleName
                if key == .missing { continue }
                let system = input.system.map { cell($0, index) } ?? .number(1)
                let status = input.retirement.map { cell($0, index) }
                let end = input.end.map { cell($0, index) }
                let atRisk = input.systemsAtRisk.map { cell($0, index) }
                guard let start = cell(input.start, index).number, system != .missing, status != .missing,
                      atRisk != .missing else {
                    omitted[key, default: 0] += 1
                    continue
                }
                let retired = end == .missing || (status != nil && status == retirementValue)
                let time = end?.number ?? start
                guard time.isFinite, start.isFinite, start >= 0, time >= start else { throw invalidInput }
                let cost: Double
                if let weight = input.cost {
                    guard let value = cell(weight, index).number else {
                        omitted[key, default: 0] += 1
                        continue
                    }
                    cost = value
                } else {
                    cost = retired ? 0 : 1
                }
                guard cost.isFinite, cost >= 0, !retired || cost == 0 else { throw invalidInput }
                var population: Int?
                if let atRisk {
                    guard !retired, let value = atRisk.number, let count = Int(exactly: value),
                          (1...WorkbookReading.maxCells).contains(count) else { throw invalidInput }
                    population = count
                }
                grouped[key, default: []].append(Row(system: system, start: start, time: time, cost: cost,
                                                      population: population, rowIndex: index, retired: retired))
            }
            guard !grouped.isEmpty, samples.count + grouped.count <= 50 else { throw invalidInput }
            for key in grouped.keys.sorted(by: Cell.levelPrecedes) {
                try cancellation()
                let rows = grouped.removeValue(forKey: key)!
                let sorted = rows.sorted {
                    if $0.time != $1.time { return $0.time < $1.time }
                    if $0.system != $1.system { return Cell.levelPrecedes($0.system, $1.system) }
                    return $0.rowIndex < $1.rowIndex
                }
                samples.append(Sample(name: key.text, rows: sorted, omitted: omitted[key, default: 0],
                                      sourceIndex: sourceIndex, intervals: input.end != nil, usesCost: input.cost != nil,
                                      grouped: input.systemsAtRisk != nil, marked: input.retirement != nil))
            }
        }
        return (names, samples)
    }

    private static func groupedCurve(_ rows: [Row], name: String, missing: Int) throws -> Curve {
        guard zip(rows, rows.dropFirst()).allSatisfy({ $0.time <= $1.start && $0.time < $1.time }) else { throw invalidInput }
        var total = 0.0
        let points = rows.map { row in
            let risk = row.population!
            total += row.cost / Double(risk)
            return Point(time: row.time, system: nil, atRisk: Double(risk),
                         estimate: Estimate(value: total, standardError: nil, lower: nil, upper: nil))
        }
        return Curve(name: name, systems: rows.compactMap(\.population).max()!, grouped: true, intervals: true,
                     usesCost: true, omittedRows: missing, events: [], points: points)
    }

    static func observations(_ sample: Sample, timeTruncated: Bool, requireExplicitRetirements: Bool) throws -> [Row] {
        let sorted = sample.rows
        var last: [Cell: Int] = [:], explicit: [Cell: Int] = [:]
        for (index, row) in sorted.enumerated() {
            last[row.system] = index
            if row.retired, explicit.updateValue(index, forKey: row.system) != nil { throw invalidInput }
        }
        guard explicit.allSatisfy({ last[$0.key].map { sorted[$0].time } == sorted[$0.value].time }),
              !requireExplicitRetirements || !sample.marked || explicit.count == last.count,
              !timeTruncated || !sample.usesCost || last.values.allSatisfy({ sorted[$0].cost == 0 }) else { throw invalidInput }
        return sorted.enumerated().map { index, row in
            var entry = row
            if timeTruncated && last[entry.system] == index { entry.retired = true }
            return entry
        }
    }

    private static func curve(_ sample: Sample, options: Options, critical: Double,
                              cancellation: () throws -> Void) throws -> Curve {
        let observations = try observations(sample, timeTruncated: options.timeTruncated, requireExplicitRetirements: true)
        let retirement = observations.reduce(into: [Cell: Double]()) { $0[$1.system] = $1.time }.sorted {
            $0.value == $1.value ? Cell.levelPrecedes($0.key, $1.key) : $0.value < $1.value
        }
        let events = observations.map {
            event($0)
        }
        let failures = observations.filter { !$0.retired }
        let steps = try sample.intervals ? intervalSteps(failures, cancellation: cancellation)
            : failures.map { Increment(time: $0.time, system: $0.system.text, weights: [($0.system, $0.cost)]) }
        let partial = sample.intervals ? Dictionary(grouping: observations.filter(\.retired), by: \.time) : [:]
        var points: [Point] = []
        var contributions: [Cell: Double] = [:], activeSum = 0.0, offset = 0.0, variance = 0.0, total = 0.0
        var departed = 0
        for (index, step) in steps.enumerated() {
            if index.isMultiple(of: 256) { try cancellation() }
            while departed < retirement.count, retirement[departed].1 < step.time {
                activeSum -= (contributions[retirement[departed].0] ?? 0) - offset
                departed += 1
            }
            let retiring = (partial[step.time] ?? []).map(\.system)
            let half = Set(retiring)
            let active = Double(retirement.count - departed), remaining = active - 0.5 * Double(half.count)
            let increment = step.weights.reduce(0) { $0 + $1.1 } / remaining
            let shift = increment / remaining
            // An explicit interval retirement at this endpoint contributes half an exposure.
            var correction = 0.0
            for unit in retiring {
                correction += (contributions[unit] ?? 0) - offset
            }
            variance += shift * (shift * (active - 0.75 * Double(half.count)) - 2 * (activeSum - correction / 2))
            for (system, cost) in step.weights {
                let share = cost / remaining
                let shifted = (contributions[system] ?? 0) - offset - (half.contains(system) ? shift / 2 : shift)
                variance += share * (2 * shifted + share)
                contributions[system, default: 0] += share
            }
            for unit in retiring { contributions[unit, default: 0] += shift / 2 }
            offset += shift
            total += increment
            let se = retirement.count > 1 ? sqrt(max(0, variance)) : nil
            let estimate = estimate(total, se: se, logarithmic: true, critical: critical, side: options.side)
            points.append(Point(time: step.time, system: step.system, atRisk: remaining, estimate: estimate))
        }
        return Curve(name: sample.name, systems: retirement.count, grouped: false, intervals: sample.intervals,
                     usesCost: sample.usesCost, omittedRows: sample.omitted, events: events, points: points)
    }

    static func event(_ row: Row) -> Event {
        Event(system: row.system.text, start: row.start, time: row.time, cost: row.retired ? 0 : row.cost, retired: row.retired)
    }

    private static func intervalSteps(_ rows: [Row], cancellation: () throws -> Void) throws -> [Increment] {
        let times = Set(rows.map(\.time)).sorted()
        let indices = Dictionary(uniqueKeysWithValues: times.enumerated().map { ($0.element, $0.offset) })
        var costs = Array(repeating: [Cell: Double](), count: times.count)
        var allocations = 0
        for (index, row) in rows.enumerated() {
            if index.isMultiple(of: 256) { try cancellation() }
            let end = indices[row.time]!
            var lower = 0, upper = end
            while lower < upper {
                let mid = (lower + upper) / 2
                if times[mid] <= row.start { lower = mid + 1 }
                else { upper = mid }
            }
            let intervals = end - lower + 1
            guard intervals <= WorkbookReading.maxCells - allocations else { throw invalidInput }
            allocations += intervals
            let share = row.cost / Double(intervals)
            for i in lower...end { costs[i][row.system, default: 0] += share }
        }
        return zip(times, costs).map { time, weights in
            let sorted = weights.sorted { Cell.levelPrecedes($0.key, $1.key) }
            return Increment(time: time, system: nil, weights: sorted.map { ($0.key, $0.value) })
        }
    }

    private static func compare(_ curves: [Curve], critical: Double, side: OptionsSide,
                                cancellation: () throws -> Void) throws -> [Comparison] {
        var comparisons: [Comparison] = [], allPoints = 0
        let first = 0
        for second in 1..<curves.count {
            try cancellation()
            let lhs = curves[first], rhs = curves[second]
            let times = Set(lhs.points.map(\.time) + rhs.points.map(\.time)).sorted()
            guard !times.isEmpty else { continue }
            guard times.count <= WorkbookReading.maxCells - allPoints else { throw invalidInput }
            allPoints += times.count
            var a = 0, b = 0
            let points = try times.enumerated().map { i, time in
                if i.isMultiple(of: 256) { try cancellation() }
                while a < lhs.points.count, lhs.points[a].time <= time { a += 1 }
                while b < rhs.points.count, rhs.points[b].time <= time { b += 1 }
                let left = a == 0 ? nil : lhs.points[a - 1].estimate
                let right = b == 0 ? nil : rhs.points[b - 1].estimate
                let delta = (left?.value ?? 0) - (right?.value ?? 0)
                let lhsSE: Double? = a == 0 && lhs.systems > 1 && !lhs.grouped ? 0 : left?.standardError
                let rhsSE: Double? = b == 0 && rhs.systems > 1 && !rhs.grouped ? 0 : right?.standardError
                let se = lhsSE.flatMap { l in rhsSE.map { hypot(l, $0) } }
                return Point(time: time, system: nil, atRisk: nil,
                             estimate: estimate(delta, se: se, logarithmic: false, critical: critical, side: side))
            }
            comparisons.append(Comparison(first: first, second: second, points: points))
        }
        return comparisons
    }

    private typealias OptionsSide = ReliabilityDistributionID.ConfidenceSide

    private static func estimate(_ value: Double, se: Double?, logarithmic: Bool,
                                 critical: Double, side: OptionsSide) -> Estimate {
        let bounds: (Double?, Double?) = if let se {
            if logarithmic && value > 0 {
                (value * exp(-critical * se / value), value * exp(critical * se / value))
            } else {
                (value - critical * se, value + critical * se)
            }
        } else { (nil, nil) }
        return Estimate(value: value, standardError: se,
                        lower: side == .upper ? nil : bounds.0, upper: side == .lower ? nil : bounds.1)
    }

    private static let invalidInput = SigmaError.invalid("Проверьте времена отказов, выбытия, число систем и столбцы группировки.")
    private static let invalidReport = SigmaError.invalid("Повреждён отчёт о кривой роста.")
}
