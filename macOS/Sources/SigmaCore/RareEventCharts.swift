import Foundation

public struct RareEventDisplaySettings: Sendable {
    public let percentiles: [Double]
    public let lower: Double?
    public let upper: Double?

    public init(percentiles: [Double] = [], lower: Double? = nil, upper: Double? = nil) {
        self.percentiles = percentiles
        self.lower = lower
        self.upper = upper
    }

    fileprivate func lines(count: Int, limits: ControlLimits, quantile: (Double) -> Double) throws -> [RareEventDisplayLine]? {
        guard percentiles.allSatisfy({ $0.isFinite && $0 > 0 && $0 < 100 }) else {
            throw SigmaError.invalid("Задайте процентили строго между 0 и 100.")
        }
        guard [lower, upper].compactMap({ $0 }).allSatisfy({ $0.isFinite && $0 > 0 }),
              (lower ?? 0) <= (upper ?? .infinity) else {
            throw SigmaError.invalid("Ограничители должны быть положительными. Нижний не может превышать верхний.")
        }
        var lines: [RareEventDisplayLine] = []
        if let lower, lower > limits.lower {
            lines.append(.init(kind: .lower, start: 1, end: count, value: lower))
        }
        if let upper, upper < limits.upper {
            lines.append(.init(kind: .upper, start: 1, end: count, value: upper))
        }
        for percentile in Set(percentiles).sorted() {
            let value = quantile(log1p(-percentile / 100))
            guard value.isFinite else { throw Statistics.rangeError }
            guard value != limits.center else { continue }
            let clipped = value < limits.center ? max(value, lower ?? value) : min(value, upper ?? value)
            lines.append(.init(kind: .percentile, start: 1, end: count, value: clipped, percentile: percentile))
        }
        return lines.isEmpty ? nil : lines
    }
}

public struct RareEventDisplayLine: Codable, Equatable, Sendable {
    public enum Kind: String, Codable, Sendable {
        case lower = "LB"
        case upper = "UB"
        case percentile = "PL"
    }

    public let kind: Kind
    public let start: Int
    public let end: Int
    public let value: Double
    public internal(set) var percentile: Double? = nil
}

public struct GeometricChartResult: Sendable {
    public let series: ControlChartSeries
    public let intervals: Int
    public let missing: Int
    public let probability: Double
    public let benneyanLength: Double?

    public var stageStatistics: RareEventStageStatistics {
        .init(chart: series, metrics: metrics, estimates: [.probability: probability])
    }

    public var metrics: [AnalysisMetric] {
        var values = [AnalysisMetric("Интервалы", Double(intervals)), AnalysisMetric("Пропущено интервалов", Double(missing)),
                      AnalysisMetric("Вероятность события", probability)]
        if let benneyanLength { values.append(.init("Длина серии нулей для Benneyan", benneyanLength)) }
        return values
    }
}

public struct EventTimeChartResult: Sendable {
    public let series: ControlChartSeries
    public let intervals: Int
    public let missing: Int
    public let shape: Double
    public let scale: Double

    public var stageStatistics: RareEventStageStatistics {
        .init(chart: series, metrics: metrics, estimates: [.shape: shape, .scale: scale])
    }

    public var metrics: [AnalysisMetric] {
        [.init("Интервалы", Double(intervals)), .init("Пропущено интервалов", Double(missing)),
         .init("Форма", shape), .init("Масштаб", scale)]
    }
}

public enum RareEventStorage: String, CaseIterable, Sendable {
    case probability = "LOCATION"
    case shape = "SSHAPE"
    case scale = "SSCALE"
    case points = "PPOINTS"
    case center = "CENLINE"
    case limits = "CONLIMITS"
    case stages = "STAGES"
    case tests = "TRESULTS"

    public static func options(geometric: Bool) -> [Self] {
        (geometric ? [.probability] : [.shape, .scale]) + [.points, .center, .limits, .stages, .tests]
    }

    private var columnName: String {
        switch self {
        case .probability: "PROP"
        case .shape, .scale: rawValue
        case .points: "PPOI"
        case .center: "CENL"
        case .limits: "CONL"
        case .stages: "STAG"
        case .tests: "TRES"
        }
    }

    func output(_ values: [Cell], kind: Column.Kind = .numeric, rowCount: Int? = nil) -> Column {
        .init(id: "", name: columnName, kind: kind, values: values, storedRowCount: rowCount)
    }
}

public struct RareEventStageStatistics: Sendable {
    let chart: ControlChartSeries
    let metrics: [AnalysisMetric]
    let estimates: [RareEventStorage: Double]
}

public struct RareEventStageFit: Sendable {
    public let charts: [ControlChartSeries]
    public let metrics: [AnalysisMetric]
    public let stageTable: MinitabProjectTable?

    let estimates: [RareEventStorage: [Double]]

    public func columns(for storage: [RareEventStorage], rules: [Int], benneyan: Bool) -> [Column] {
        guard let chart = charts.first else { return [] }

        return storage.flatMap { kind -> [Column] in
            func numbers(_ value: (ControlChartPoint) -> Double?) -> Column {
                kind.output(chart.points.map { value($0).map(Cell.number) ?? .missing })
            }
            switch kind {
            case .probability, .shape, .scale:
                guard let values = estimates[kind] else { return [] }
                let padding = Array(repeating: Cell.missing, count: chart.points.count - values.count)
                return [kind.output(values.map(Cell.number) + padding, rowCount: values.count)]
            case .points:
                return [numbers { $0.value }]
            case .center:
                return [numbers { $0.limits?.center }]
            case .limits:
                return [numbers { $0.value == nil ? nil : $0.limits?.lower },
                        numbers { $0.value == nil ? nil : $0.limits?.upper }]
            case .stages:
                guard stageTable != nil else { return [] }
                return [kind.output(chart.points.map { $0.stage.map(Cell.text) ?? .missing }, kind: .text)]
            case .tests:
                var columns = rules.map { rule in
                    numbers { $0.value == nil ? nil : ($0.tests.contains(rule) ? 1 : 0) }
                }
                if benneyan, chart.kind == .g {
                    columns.append(numbers { $0.value == nil ? nil : ($0.benneyan == true ? 1 : 0) })
                }
                return columns
            }
        }
    }

    public func report(in sheet: Worksheet, source: Column, title: String, parameters: [String] = [],
                       stage: Column?, sourceIDs: [String], labelsInside: Bool = false, displayCount: Int? = nil,
                       split: RareEventSplit? = nil, showTestResults: Bool = true) -> AnalysisRun {
        let stageDescription = stage.map { ["Стадии по \($0.name)"] } ?? []
        var reportCharts = charts
        for index in reportCharts.indices where reportCharts[index].kind == .t {
            if labelsInside { reportCharts[index].rareEventLabelsInside = true }
            reportCharts[index].rareEventDisplayCount = displayCount
            reportCharts[index].rareEventSplit = split
        }
        var run = AnalysisRun(title: title, worksheet: sheet.name, worksheetID: sheet.id, worksheetRevision: sheet.dataRevision,
                              inputs: [source.name], parameters: parameters + stageDescription, metrics: metrics, controlCharts: reportCharts)
        var tables = stageTable.map { [$0] } ?? []
        if showTestResults, let table = timeChartTestResults() { tables.append(table) }
        run.minitabTables = tables.isEmpty ? nil : tables
        var seen = Set<String>()
        run.minitabSourceColumns = sourceIDs.filter { seen.insert($0).inserted }
        return run
    }

    private func timeChartTestResults() -> MinitabProjectTable? {
        var pointsByTest: [Int: [String]] = [:]
        for chart in charts where chart.kind == .t {
            for point in chart.points where !point.tests.isEmpty {
                let label = String(point.index)
                for test in point.tests { pointsByTest[test, default: []].append(label) }
            }
        }
        guard !pointsByTest.isEmpty else { return nil }
        let rows: [[Cell]] = pointsByTest.sorted { $0.key < $1.key }.map { test, points in
            [.number(Double(test)), .text(points.joined(separator: ", "))]
        }
        return .init(section: nil, title: "Результаты тестов карты T", headers: ["Тест", "Сигнальные точки"], rows: rows)
    }
}

extension ControlCharts {
    public static func fitRareEventStages(_ data: [Double?], stage: Column?, starts: Set<Cell>? = nil,
                                          chronological: Bool, cancellation: () throws -> Void = {},
                                          validateCount: (Int) throws -> Void = { _ in },
                                          calculate: ([Double?], Int) throws -> RareEventStageStatistics) throws -> RareEventStageFit {
        if stage != nil, chronological { try validateEventDates(data) }
        let ranges = try stageRanges(data, column: stage, starts: starts, cancellation: cancellation)
        try validateCount(ranges.count)
        var fits: [(label: String?, statistics: RareEventStageStatistics)] = []
        var estimates: [RareEventStorage: [Double]] = [:]
        for (index, stage) in ranges.enumerated() {
            try cancellation()
            do {
                let statistics = try calculate(Array(data[stage.range]), index)
                fits.append((stage.label, statistics))
                for (kind, value) in statistics.estimates { estimates[kind, default: []].append(value) }
            } catch {
                guard let label = stage.label else { throw error }
                throw SigmaError.invalid("Стадия «\(label)», строка \(stage.range.lowerBound + 1). \(error.localizedDescription)")
            }
        }
        guard stage != nil, let first = fits.first else {
            return .init(charts: fits.map { $0.statistics.chart }, metrics: fits.flatMap { $0.statistics.metrics }, stageTable: nil, estimates: estimates)
        }
        let charts = joinStages(fits.compactMap { fit in fit.label.map { ($0, [fit.statistics.chart]) } })
        let table = MinitabProjectTable(section: nil, title: "Стадии процесса",
            headers: ["Стадия"] + first.statistics.metrics.map(\.name),
            rows: fits.map { fit in [.text(fit.label ?? "")] + fit.statistics.metrics.map { .number($0.value) } })
        return .init(charts: charts, metrics: [], stageTable: table, estimates: estimates)
    }

    public enum GeometricInput: Sendable {
        case dates, between, until
    }

    public enum EventTimeInput: Sendable {
        case dates, elapsedTime, days, hours
    }

    public enum EventTimeDistribution: String, CaseIterable, Identifiable, Sendable {
        case weibull, exponential
        public var id: Self { self }
    }

    // For integer observations compare powers with the target probability.
    // Logarithms locate the knot, but can round to the wrong side of it.
    private struct GeometricLimits {
        private typealias Sum = Statistics.Expansion
        private let rate: Double
        private let tail: Double
        private var target = Sum()

        private let until: Bool

        init(rate: Double, width: Double, until: Bool) {
            self.rate = rate
            self.until = until
            // A rounded zero is valid for the lower bound. The upper bound
            // and the run length use logNormalCDF for very wide limits.
            tail = erfc(width / sqrt(2)) / 2
            if width == 3 {
                // Three components of Phi(-3) from the normal density integral.
                for part in [0x1.61de1f985b5d7p-10, -0x1.dd537b698460ep-65, 0x1.41bfdc4cedc01p-119] {
                    target.add(part)
                }
            } else {
                target.add(tail)
            }
        }

        // Find k with base^k >= target > base^(k+1). The difference from
        // the first power also gives the numerator of the interpolation.
        private func crossing(_ position: Double, survival: Sum, zeros: Bool = false) throws -> EventLimit {
            func multiply(_ a: Sum, _ b: Sum) -> Sum {
                var product = Sum(), result = Sum()
                for x in a.parts {
                    for y in b.parts { product.addProduct(x, y) }
                }
                for _ in 0..<4 {
                    let part = product.parts.reduce(0, +)
                    if part == 0 { break }
                    result.add(part)
                    product.add(-part)
                }
                return result
            }
            func evaluate(_ k: Double, includeNext: Bool = false) -> (Double, Double) {
                var power = Sum(), factor = Sum(), n = k
                power.add(1)
                if !zeros { factor.add(1) }
                factor.add(zeros ? rate : -rate)
                while n > 0 {
                    if n.truncatingRemainder(dividingBy: 2) == 1 { power = multiply(power, factor) }
                    n = (n / 2).rounded(.down)
                    if n > 0 { factor = multiply(factor, factor) }
                }
                if includeNext { for part in power.parts { power.addProduct(-part, rate) } }
                let value = power.parts.reduce(0, +)
                for part in survival.parts { power.add(-part) }
                return (value, power.parts.reduce(0, +))
            }
            guard position.isFinite else { throw Statistics.rangeError }
            if position >= (zeros ? 0x1p53 : 0x1p52) {
                // Refine a large count locally. Adjacent integer exponents
                // need not be representable, so evaluate x+1 by one extra product.
                let (power, gap) = evaluate(position)
                let delta = (gap / power) / (zeros ? 1 - rate : rate)
                let estimate = position + (zeros ? delta : delta - 1)
                guard estimate.isFinite else { throw Statistics.rangeError }
                if zeros { return .init(value: ceil(estimate), remainder: 0) }
                let edge = until ? (position + delta).rounded() : estimate.rounded()
                let (_, remainder) = evaluate(edge, includeNext: !until)
                return .init(value: estimate.rounded(), remainder: remainder, comparison: edge)
            }
            var k = position.rounded(.down)
            var current = evaluate(k)
            // Subnormal custom tails may not distinguish adjacent powers.
            // Abort if the proposal is too far from the discrete crossing.
            let initial = k
            while k > 0 && current.1 < 0 {
                guard initial - k < 16 else { throw Statistics.rangeError }
                k -= 1
                current = evaluate(k)
            }
            while k - initial <= 16 {
                let next = evaluate(k + 1)
                if next.1 < 0 {
                    let (power, difference) = current
                    if zeros { return .init(value: difference > 0 ? k + 1 : k, remainder: 0) }
                    guard k > 0 else { return .init(value: 0, remainder: 0, comparison: until ? 1 : 0) }
                    let fraction = min(1, (difference / power) / rate)
                    let base = until ? k : k - 1
                    let edge = base + fraction
                    let direction = edge == base + 1 ? -1.0 : edge == base ? difference : 0
                    return .init(value: k - 1 + fraction, remainder: direction, comparison: edge)
                }
                k += 1
                current = next
            }
            throw Statistics.rangeError
        }

        func boundary(_ side: Int) throws -> EventLimit {
            var survival = Sum()
            if side < 0 {
                survival.add(1)
                for part in target.parts { survival.add(-part) }
            } else if side == 0 {
                survival.add(0.5)
            } else {
                survival = target
            }
            let logSurvival = side < 0 ? log1p(-tail) : side == 0 ? -log(2.0) : log(tail)
            let position = logSurvival / log1p(-rate)
            return try crossing(position, survival: survival)
        }

        func runLength() throws -> Double {
            let position = log(tail) / log(rate)
            return try crossing(position, survival: target, zeros: true).value
        }
    }

    public static func geometric(_ data: [Double?], input: GeometricInput, probability: Double? = nil,
                                 benneyan: Bool = true, options: ControlChartOptions = .init(tests: [1, 2]),
                                 display: RareEventDisplaySettings = .init()) throws -> GeometricChartResult {
        try options.validate()
        let values: [Double?]
        switch input {
        case .dates:
            values = try dateIntervals(data, wholeDays: true)
        case .between, .until:
            let offset = input == .until ? 1.0 : 0
            values = try data.enumerated().map { index, count in
                guard let count else { return nil }
                guard count.isFinite, count >= offset, count.rounded(.towardZero) == count else {
                    throw SigmaError.invalid("Строка \(index + 1): число возможностей должно быть целым и не меньше \(Int(offset)).")
                }
                return count - offset
            }
        }
        let actual = try Statistics.observations(values)
        guard !actual.isEmpty else { throw SigmaError.invalid("Нет заполненных интервалов между событиями.") }
        let rate: Double
        if let probability {
            rate = probability
        } else {
            guard actual.count >= 2 else { throw SigmaError.invalid("Для оценки вероятности нужны хотя бы два интервала.") }
            // Divide once. For example, ten zeros followed by nine give
            // exactly 10/20, so the median must stay on the zero knot.
            let n = Double(actual.count)
            let shrink = Double(sign: .plus, exponent: -n.exponent - 1, significand: 1)
            let counts = input == .until ? data.compactMap { $0 } : actual
            let (sum, error) = Statistics.sumParts(counts.lazy.map { $0 * shrink })
            let (total, residual) = Statistics.sumParts([input == .until ? 0 : n * shrink, sum, error])
            let numerator = (n - 1) * shrink
            let estimate = numerator / total
            rate = estimate + (numerator.addingProduct(-estimate, total) - estimate * residual) / total
        }
        guard rate > 0, rate < 1 else { throw SigmaError.invalid("Вероятность события должна быть строго между 0 и 1.") }
        let distribution = GeometricLimits(rate: rate, width: options.limitWidth, until: input == .until)
        let center = try distribution.boundary(0)
        let logFailure = log1p(-rate)
        func quantile(logSurvival: Double) -> Double {
            if logSurvival == -log(2.0) { return center.value }
            let position = logSurvival / logFailure
            let upper = ceil(position)
            guard upper > 1 else { return 0 }
            if upper >= 0x1p53 { return position }
            let fraction = -expm1(logSurvival - (upper - 1) * logFailure) / rate
            return upper - 2 + min(1, max(0, fraction))
        }
        let lower = try distribution.boundary(-1)
        let upper: EventLimit
        let length: Double?
        if options.limitWidth >= 35 {
            // Powers near an underflowing normal tail can have identical
            // binary64 values at successive counts. Stay in log space.
            let logTail = Statistics.logNormalCDF(-options.limitWidth)
            let bound = quantile(logSurvival: logTail)
            upper = .init(value: bound, remainder: 0, comparison: input == .until ? bound + 1 : bound)
            length = benneyan ? ceil(logTail / log(rate)) : nil
        } else {
            upper = try distribution.boundary(1)
            length = benneyan ? try distribution.runLength() : nil
        }
        let limits = ControlLimits(lower: lower.value, center: center.value, upper: upper.value)
        guard limits.upper.isFinite, length?.isFinite != false else { throw Statistics.rangeError }
        let samples = values.map { Sample(value: $0, size: $0 == nil ? 0 : 1, limits: limits) }
        let zones = EventZones(outer: .init(lower: lower, upper: upper), center: center,
                               untilCounts: input == .until ? data : nil)
        var chart = series(.g, samples, tests: options.orderedTests, unit: input == .dates ? .days : .opportunities,
                           zoneLimits: zones, benneyanLength: length.flatMap(Int.init(exactly:)))
        chart.rareEventDisplayLines = try display.lines(count: samples.count, limits: limits, quantile: quantile)
        return GeometricChartResult(series: chart, intervals: actual.count,
                                    missing: values.count - actual.count - (input == .dates ? 1 : 0),
                                    probability: rate, benneyanLength: length)
    }

    // The sign of the discarded part decides a signal when a reading and
    // a control limit round to the same binary64 number.
    struct EventLimit {
        let value: Double
        let remainder: Double
        var comparison: Double?

        func gap(_ x: Double) -> Double {
            let value = comparison ?? self.value
            return x == value ? -remainder : x - value
        }

        // log(-log(1-Phi(z))) at half-sigma steps from -3 to 3, then log(2).
        // Each component is the rounded residual after the preceding ones.
        // Generated from the Gaussian integral in verify.py.
        fileprivate static let logHazard = [
            [-0x1.a6d9ebfca2739p+2, -0x1.a0949d3a6124ep-53, 0x1.05957bc1d6ecap-108],
            [-0x1.4506b9437e841p+2, -0x1.c71e0add7970dp-52, -0x1.275aafc6912aep-106],
            [-0x1.e2c71055c5e0fp+1, -0x1.efa38e1fc2ebep-53, -0x1.8aa1fac4b2639p-109],
            [-0x1.55f611204859dp+1, -0x1.58c06f32c7bc9p-53, 0x1.5e40023bd80cap-109],
            [-0x1.c181df4195eb8p+0, 0x1.b2257f5e3e917p-54, 0x1.9ea15bbf321ecp-112],
            [-0x1.fe8465b7c53a0p-1, -0x1.3851d3467f1d2p-56, -0x1.35b1291a65328p-110],
            [-0x1.774f29bdd6b9fp-2, 0x1.7c1fc8982991dp-56, -0x1.96de04efd540ep-111],
            [0x1.4bdda08d4a801p-3, 0x1.1513012ddc2c1p-59, -0x1.9c2c1eec73863p-113],
            [0x1.387bf3104151ap-1, -0x1.8921dd78985f2p-57, 0x1.a0cf9445c09e3p-111],
            [0x1.fdabc050bb825p-1, -0x1.275d0e65e00a4p-57, -0x1.ed849b0fcaa45p-111],
            [0x1.549ffa617831cp+0, -0x1.5e1251fa4af2ap-54, 0x1.a9f24c83ba8aep-108],
            [0x1.a029a8d2b8fafp+0, -0x1.723977074aadap-56, -0x1.62ed562f5d43dp-110],
            [0x1.e363abb2271ddp+0, 0x1.dbe39b5cfd8bdp-57, -0x1.b40dc9fd87e0ap-111],
        ]
        private static let ln2 = [0x1.62e42fefa39efp-1, 0x1.abc9e3b39803fp-56, 0x1.7b57a079a1934p-111]

        static func weibull(halfSteps: Int?, shape: Double, scale: Double, logMean: [Double], shapeResidual: Double) -> Self {
            let hazard = halfSteps.map { logHazard[$0 + 6] } ?? [0]
            var logValue = Statistics.Expansion()
            for part in hazard + logMean { logValue.add(part) }
            let x = logValue.parts.reduce(0, +) / shape
            if x < -1500 { return .init(value: 0, remainder: 1) }
            if x > 1500 { return .init(value: .infinity, remainder: 0) }
            if abs(x) < 0x1p-56 { return .init(value: scale, remainder: x) }

            // Keep the exponent separate so that the scale can offset overflow
            // or underflow in exp(x). Evaluate exp(x - k log(2)) for |r| < 0.347.
            let k = (x / ln2[0]).rounded()
            let exponent = Int(k) + scale.exponent
            if exponent < -1076 { return .init(value: 0, remainder: 1) }
            typealias Sum = Statistics.Expansion
            func divide(_ numerator: Sum, by divisor: Double, residual: Double = 0) -> Sum {
                var rest = numerator, quotient = Sum()
                for _ in 0..<4 {
                    let part = rest.parts.reduce(0, +) / divisor
                    quotient.add(part)
                    rest.addProduct(-part, divisor)
                    if residual != 0 { rest.addProduct(-part, residual) }
                }
                return quotient
            }
            var r = divide(logValue, by: shape, residual: shapeResidual)
            for part in ln2 { r.addProduct(-k, part) }
            var sum = Sum()
            sum.add(1)
            for i in (1...30).reversed() {
                var term = Sum()
                for a in r.parts {
                    for b in sum.parts { term.addProduct(a, b) }
                }
                sum = divide(term, by: Double(i))
                sum.add(1)
            }
            var product = Sum()
            for part in sum.parts { product.addProduct(part, scale.significand) }
            // Round once at the destination precision, retaining the sign of
            // the discarded part even for a limit rounded all the way to zero.
            let unscaled = product.parts.reduce(0, +)
            let step = Double(sign: .plus, exponent: -1074 - exponent, significand: 1)
            var rounded = step > unscaled.ulp ? (unscaled / step).rounded() * step : unscaled
            product.add(-rounded)
            let up = product.leading > 0
            let adjacent = up ? rounded.nextUp : rounded.nextDown
            let delta = up ? max(adjacent - rounded, step) : min(adjacent - rounded, -step)
            var beyond = product
            beyond.add(-delta / 2)
            if up ? beyond.leading > 0 : beyond.leading < 0 {
                rounded += delta
                product.add(-delta)
            }
            return .init(value: Double(sign: .plus, exponent: exponent, significand: rounded),
                         remainder: product.leading)
        }
    }

    struct EventLimits {
        let lower, upper: EventLimit

        func outside(_ x: Double) -> Bool { lower.gap(x) < 0 || upper.gap(x) > 0 }
    }

    struct EventZones {
        let outer: EventLimits
        let center: EventLimit
        var one, two: EventLimits?
        var untilCounts: [Double?]?
    }

    // With a fixed Weibull shape k, scale^k is the mean of x^k.
    // Carry log(mean((x / peak)^k)) into the quantile before rounding.
    private static func fittedPower(_ values: [Double], peak: Double, shape: Double) throws -> [Double] {
        let base = EqualVariances.decimal(peak.significand)
        let k = EqualVariances.decimal(min(shape, 0x1p60))
        let halves = Int(exactly: shape * 2)
        var sum = Decimal(0)
        for value in values {
            if value == peak { sum += 1; continue }
            // Even the closest smaller binary64 number has negligible mass here.
            if shape > 0x1p60 { continue }
            let shift = value.exponent - peak.exponent
            if Double(shift + 1) * shape < -110 { continue }
            let ratio = EqualVariances.decimal(value.significand) / base
            if let halves, halves <= 32 {
                // Integer and half-integer powers need no logarithm per observation.
                let x = EqualVariances.scaled(ratio, by: shift)
                var power = pow(x, halves / 2)
                if !halves.isMultiple(of: 2) {
                    let root = EqualVariances.decimal(sqrt(value / peak))
                    power *= (root + x / root) / 2
                }
                sum += power
            } else {
                let power = try EqualVariances.logarithm(ratio, shift: shift) * k
                if power > -76 { sum += EqualVariances.exponential(power) }
            }
        }
        let logMean = try EqualVariances.logarithm(sum / Decimal(values.count), shift: 0)
        guard let high = Double(logMean.description),
              let low = Double((logMean - EqualVariances.decimal(high)).description) else { throw Statistics.rangeError }
        return [high, low]
    }

    // At a rule boundary, rounding the fitted shape can change the signal.
    // Newton steps use t = k log(x / anchor) so the score remains of order one
    // even for nearly equal readings. Keep the low parts for the quantiles.
    private static func refineShape(_ values: [Double], anchor: Double, fixedScale: Bool,
                                    initial: Double) throws -> (Double, Double, [Double]) {
        let base = EqualVariances.decimal(anchor.significand)
        let logs = try values.map { v -> Decimal in
            if v == anchor { return 0 }
            let ratio = EqualVariances.decimal(v.significand) / base
            return try EqualVariances.logarithm(ratio, shift: v.exponent - anchor.exponent)
        }
        let count = Decimal(logs.count)
        let mean = logs.reduce(0, +) / count
        var k = EqualVariances.decimal(initial)
        var mass = Decimal(0)
        for iteration in 0..<4 {
            mass = 0
            var first = Decimal(0), second = Decimal(0)
            for x in logs {
                let t = k * x
                if t < -90 { continue }
                guard t < 76 else { throw Statistics.rangeError }
                let weight = t > 0 ? 1 / EqualVariances.exponential(-t) : EqualVariances.exponential(t)
                let term = t * weight
                mass += weight
                first += term
                second += t * term
            }
            let denominator = fixedScale ? count : mass
            let weighted = first / denominator
            let curvature = 1 + second / denominator - (fixedScale ? 0 : weighted * weighted)
            let delta = (1 + k * mean - weighted) / curvature
            guard !delta.isNaN else { throw Statistics.rangeError }
            if abs(delta) < 1e-26 { break }
            guard iteration < 3 else { throw Statistics.rangeError }
            k += k * delta
        }
        let meanLogPower = fixedScale ? 0 : try EqualVariances.logarithm(mass / count, shift: 0)
        guard let shape = Double(k.description), shape.isFinite, shape > 0,
              let residual = Double((k - EqualVariances.decimal(shape)).description),
              let high = Double(meanLogPower.description),
              let low = Double((meanLogPower - EqualVariances.decimal(high)).description) else { throw Statistics.rangeError }
        return (shape, residual, [high, low])
    }

    public static func eventTime(_ data: [Double?], input: EventTimeInput, distribution: EventTimeDistribution = .weibull,
                                 shape: Double? = nil, scale: Double? = nil,
                                 options: ControlChartOptions = .init(tests: [1, 2]),
                                 display: RareEventDisplaySettings = .init()) throws -> EventTimeChartResult {
        try options.validate()
        let values = try input == .dates ? dateIntervals(data, wholeDays: false) : data
        let actual = try Statistics.observations(values)
        guard !actual.isEmpty, actual.allSatisfy({ $0 >= 0 }) else {
            throw SigmaError.invalid("Нужны заполненные неотрицательные интервалы между событиями.")
        }
        guard shape.map({ $0.isFinite && $0 > 0 }) ?? true,
              scale.map({ $0.isFinite && $0 > 0 }) ?? true,
              distribution == .weibull || shape == nil || shape == 1 else {
            throw SigmaError.invalid("Параметры распределения должны быть положительными. Для экспоненциального закона форма равна 1.")
        }
        let knownShape = distribution == .exponential ? 1 : shape
        var fitted = try fitEventTime(actual, shape: knownShape, scale: scale)
        var anchor = fitted.scale
        var logMean = [Double]()
        var shapeResidual = 0.0
        func standard(_ z: Int?) -> EventLimit {
            EventLimit.weibull(halfSteps: z, shape: fitted.shape, scale: anchor, logMean: logMean, shapeResidual: shapeResidual)
        }
        if (scale == nil || knownShape == nil), !actual.contains(0), let peak = actual.max() {
            // Proximity triggers recomputation, never a comparison tolerance.
            var steps = [-4, -2, 0, 2, 4]
            if let z = Int(exactly: 2 * options.limitWidth), (1...6).contains(z) {
                steps += [-z, z]
            }
            if knownShape == nil {
                // In nearly constant samples, distinct quantiles round to the same
                // reading. Check proximity on the log-hazard scale instead.
                anchor = scale ?? peak
                let t = actual.map { fitted.shape * TwoSampleEquivalence.Sample.logRatio($0, anchor) }
                let offset = scale == nil ? log(try Statistics.center(t.map { exp($0) })) : 0
                logMean = [offset]
                let levels = steps.map { EventLimit.logHazard[$0 + 6][0] + offset }
                if t.contains(where: { x in levels.contains { abs(x - $0) < 1e-8 } }) {
                    (fitted.shape, shapeResidual, logMean) = try refineShape(actual, anchor: anchor,
                                                                           fixedScale: scale != nil, initial: fitted.shape)
                }
                if scale == nil { fitted.scale = standard(nil).value }
            } else {
                let levels = steps.map { standard($0).value }
                if actual.contains(where: { x in levels.contains { abs(x - $0) <= 1e-8 * x } }) {
                    if fitted.shape == 1, fitted.scale.isNormal {
                        let mean = try Statistics.sampleCenter(actual)
                        logMean = [log1p(mean.residual / mean.mean)]
                    } else {
                        anchor = peak
                        logMean = try fittedPower(actual, peak: peak, shape: fitted.shape)
                        fitted.scale = standard(nil).value
                    }
                }
            }
        }
        let center = standard(0)
        func quantile(logSurvival: Double) -> Double {
            if logSurvival == -log(2.0) { return center.value }
            // Keep the unit multiplier outside the logarithm near control limits.
            let factor = pow(-logSurvival, 1 / fitted.shape)
            if factor.isNormal { return fitted.scale * factor }
            // The product can be representable even when the factor alone is not.
            return exp(log(fitted.scale) + log(-logSurvival) / fitted.shape)
        }
        func percentiles(_ width: Double) throws -> EventLimits {
            let result: EventLimits
            if let z = Int(exactly: width * 2), (1...6).contains(z) {
                result = .init(lower: standard(-z), upper: standard(z))
            } else {
                let tail = try normalTail(width)
                // Non-tabulated custom widths use the system normal tail.
                func custom(_ logSurvival: Double) -> EventLimit {
                    let value = quantile(logSurvival: logSurvival)
                    return .init(value: value, remainder: value == 0 ? 1 : 0)
                }
                result = .init(lower: custom(log1p(-tail)), upper: custom(log(tail)))
            }
            guard result.upper.value.isFinite else { throw Statistics.rangeError }
            return result
        }
        let outer = try percentiles(options.limitWidth)
        let limits = ControlLimits(lower: outer.lower.value, center: center.value, upper: outer.upper.value)
        let zones = try EventZones(outer: outer, center: center, one: percentiles(1), two: percentiles(2))
        let samples = values.map { Sample(value: $0, size: $0 == nil ? 0 : 1, limits: limits) }
        var chart = series(.t, samples, tests: options.orderedTests, unit: input == .hours ? .hours : .days, zoneLimits: zones)
        chart.rareEventDisplayLines = try display.lines(count: samples.count, limits: limits, quantile: quantile)
        return EventTimeChartResult(series: chart, intervals: actual.count,
                                    missing: values.count - actual.count - (input == .dates ? 1 : 0),
                                    shape: fitted.shape, scale: fitted.scale)
    }

    private static func normalTail(_ width: Double) throws -> Double {
        let tail = erfc(width / sqrt(2)) / 2
        guard tail > 0 else { throw Statistics.rangeError }
        return tail
    }

    private static func validateEventDates(_ data: [Double?]) throws {
        let valid = try Statistics.observations(data)
        guard zip(valid, valid.dropFirst()).allSatisfy({ $0 <= $1 }) else {
            throw SigmaError.invalid("Даты и время событий должны идти в хронологическом порядке.")
        }
    }

    private static func dateIntervals(_ data: [Double?], wholeDays: Bool) throws -> [Double?] {
        try validateEventDates(data)
        guard !data.isEmpty else { return [] }
        return [nil] + zip(data, data.dropFirst()).map { earlier, later in
            guard let earlier, let later else { return nil }
            let elapsed = later - earlier
            return wholeDays ? elapsed.rounded(.towardZero) : elapsed
        }
    }

    static func fitEventTime(_ values: [Double], shape: Double?, scale: Double?) throws -> (shape: Double, scale: Double) {
        if let shape, let scale { return (shape, scale) }
        let result: (shape: Double, scale: Double)
        if values.contains(0) {
            result = try fitWithZeroIntervals(values, shape: shape, scale: scale)
        } else {
            // Keep even adjacent readings distinct when units change by a large factor.
            guard let anchor = scale ?? values.max() else { throw constantIntervalError }
            let ratios = values.map { TwoSampleEquivalence.Sample.logRatio($0, anchor) }
            let fittedShape: Double
            if let shape {
                fittedShape = shape
            } else if scale != nil {
                let average = try Statistics.center(ratios)
                guard ratios.contains(where: { $0 != 0 }) else { throw constantIntervalError }
                fittedShape = try solveShape { k in
                    1 / k + average - ratios.reduce(0) { $0 + $1 * exp(k * $1) } / Double(ratios.count)
                }
            } else {
                guard ratios.contains(where: { $0 != 0 }) else { throw constantIntervalError }
                let average = try Statistics.center(ratios)
                fittedShape = try solveShape { k in
                    var numerator = 0.0, denominator = 0.0
                    for x in ratios {
                        let weight = exp(x * k)
                        numerator += x * weight
                        denominator += weight
                    }
                    return 1 / k + average - numerator / denominator
                }
            }
            if let scale {
                result = (fittedShape, scale)
            } else if fittedShape == 1 {
                result = (1, try Statistics.center(values))
            } else {
                let meanPower = ratios.reduce(0) { $0 + exp(fittedShape * $1) } / Double(ratios.count)
                let offset = log(meanPower) / fittedShape
                let factor = exp(offset)
                result = (fittedShape, factor.isNormal ? anchor * factor : exp(log(anchor) + offset))
            }
        }
        guard result.shape > 0, result.shape.isFinite, result.scale > 0, result.scale.isFinite else {
            throw constantIntervalError
        }
        return result
    }

    private static func solveShape(_ score: (Double) -> Double) throws -> Double {
        var upper = 1.0
        while score(upper) > 0, upper < 0x1p120 { upper *= 2 }
        guard score(upper) <= 0 else { throw constantIntervalError }
        var lower = 0.0
        for _ in 0..<100 {
            let midpoint = lower + (upper - lower) / 2
            if midpoint == lower || midpoint == upper { return midpoint }
            if score(midpoint) > 0 { lower = midpoint } else { upper = midpoint }
        }
        return lower + (upper - lower) / 2
    }

    private static func fitWithZeroIntervals(_ values: [Double], shape: Double?, scale: Double?) throws -> (Double, Double) {
        let sorted = values.sorted()
        var pairs: [(x: Double, y: Double)] = []
        var start = 0
        while start < sorted.count {
            var end = start + 1
            while end < sorted.count, sorted[end] == sorted[start] { end += 1 }
            if sorted[start] > 0 {
                let rank = (Double(start + 1) + Double(end)) / 2
                let x = -log1p(-(rank - 0.3) / (Double(sorted.count) + 0.4))
                pairs += Array(repeating: (x, sorted[start]), count: end - start)
            }
            start = end
        }
        guard !pairs.isEmpty else { throw constantIntervalError }
        if shape == 1, scale == nil {
            let fitScale = pairs.reduce(0) { $0 + $1.x * $1.y } / pairs.reduce(0) { $0 + pow($1.x, 2) }
            return (1, fitScale)
        }
        let logs = pairs.map { (x: log($0.x), y: log($0.y)) }
        let xMean = try Statistics.center(logs.map(\.x)), yMean = try Statistics.center(logs.map(\.y))
        if let shape { return (shape, exp(yMean - xMean / shape)) }
        let intercept = scale.map(log)
        let slope: Double
        if let intercept {
            slope = logs.reduce(0) { $0 + $1.x * ($1.y - intercept) } / logs.reduce(0) { $0 + pow($1.x, 2) }
        } else {
            slope = logs.reduce(0) { $0 + ($1.x - xMean) * ($1.y - yMean) } /
                logs.reduce(0) { $0 + pow($1.x - xMean, 2) }
        }
        return (1 / slope, scale ?? exp(yMean - slope * xMean))
    }

    private static let constantIntervalError = SigmaError.invalid("По этим интервалам нельзя оценить параметры. Проверьте данные или задайте исторические параметры.")
}
