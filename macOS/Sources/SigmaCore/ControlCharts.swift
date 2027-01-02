import Foundation

public enum ControlChartKind: String, Codable, Identifiable, Sendable {
    case individuals, movingRange, mean, range, standardDeviation
    case p, np, c, u, laneyP, laneyU
    case g, t
    case cusumUpper, cusumLower, vMask, ewma, movingAverage, zone, generalizedVariance, hotelling, mewma

    public var id: Self { self }
}

public enum RareEventUnit: String, Codable, Sendable {
    case opportunities, days, hours
}

public struct ControlLimits: Codable, Equatable, Sendable {
    public let lower: Double
    public let center: Double
    public let upper: Double

    func adding(_ origin: Double) -> Self {
        Self(lower: lower + origin, center: center + origin, upper: upper + origin)
    }
}

public struct ControlChartPoint: Codable, Equatable, Identifiable, Sendable {
    public let index: Int
    public let label: String?
    public let size: Int
    public let exposure: Double?
    public let value: Double?
    public let limits: ControlLimits?
    public let tests: [Int]
    public let benneyan: Bool?
    public internal(set) var zoneScore: Double? = nil
    public internal(set) var stage: String? = nil
    public internal(set) var startsStage: Bool? = nil
    public var id: Int { index }
    public var isSignal: Bool { !tests.isEmpty || benneyan == true }
}

public enum RareEventSplit: Codable, Equatable, Sendable {
    case stages
    case size(Int)
}

public struct ControlLineStyles {
    public struct Line {
        public private(set) var color: Int?
        public private(set) var type: Int?
        public private(set) var size: Double?
        public private(set) var showLabel: Bool?

        fileprivate mutating func set(_ key: String, _ values: [Double]) throws {
            let invalid = SigmaError.invalid("Проверьте значение \(key) для линии контрольной карты.")
            guard !values.isEmpty, values.allSatisfy(\.isFinite) else { throw invalid }
            // Both limits use the first style on a single chart.
            switch key {
            case "LSHOW":
                guard showLabel == nil, values == [0] || values == [1] else { throw invalid }
                showLabel = values[0] == 1
            case "COLOR":
                guard color == nil, values.allSatisfy({ value in
                    guard let code = Int(exactly: value) else { return false }
                    return (2...4).contains(code) || BubblePlot.validColor(code)
                }) else { throw invalid }
                color = Int(values[0])
            case "TYPE":
                guard type == nil, values.allSatisfy({ (0...7).contains($0) && $0.rounded() == $0 }) else { throw invalid }
                type = Int(values[0])
            default:
                guard size == nil, values.allSatisfy({ $0 > 0 }) else { throw invalid }
                size = values[0]
            }
        }
    }

    public private(set) var limits: Line?
    public private(set) var center: Line?
    private var active: String?

    mutating func consume(_ line: SessionSyntax.Line) throws -> Bool {
        let key = line.verb
        if key == "CLIMITS" || key == "CLINE" {
            guard line.tokens.first?.quoted == false, line.tokens.count == 1,
                  (key == "CLINE" ? center : limits) == nil else {
                throw SigmaError.invalid("Укажите \(key) один раз без аргументов.")
            }
            active = key
            if key == "CLINE" { center = Line() } else { limits = Line() }
            return true
        }
        guard let target = active, ["COLOR", "TYPE", "SIZE", "LSHOW"].contains(key) else { active = nil; return false }
        let values = line.tokens.dropFirst().compactMap(\.number)
        guard line.tokens.first?.quoted == false, values.count == line.tokens.count - 1 else {
            throw SigmaError.invalid("Для \(key) укажите числовые значения.")
        }
        if target == "CLINE" { try center?.set(key, values) } else { try limits?.set(key, values) }
        return true
    }

    public init() {}

    public init(lines: [String]) throws {
        for (offset, text) in lines.dropFirst().enumerated() {
            _ = try consume(SessionSyntax.read(text.trimmingCharacters(in: .newlines)[...], number: offset + 2))
        }
    }
}

public struct ControlChartSeries: Codable, Equatable, Identifiable, Sendable {
    public let kind: ControlChartKind
    public let points: [ControlChartPoint]
    public let unit: RareEventUnit?
    public internal(set) var axisLabel: String? = nil
    public internal(set) var rareEventDisplayLines: [RareEventDisplayLine]? = nil
    public internal(set) var rareEventLabelsInside: Bool? = nil
    public internal(set) var rareEventDisplayCount: Int? = nil
    public internal(set) var rareEventSplit: RareEventSplit? = nil
    public var id: ControlChartKind { kind }
    public var signals: [ControlChartPoint] { points.filter(\.isSignal) }
    public var visiblePoints: ArraySlice<ControlChartPoint> {
        guard kind == .t, let count = rareEventDisplayCount, count > 0 else { return points[...] }
        return points.suffix(count)
    }

    public var visibleSegments: [Range<Int>] {
        let visible = visiblePoints
        guard !visible.isEmpty else { return [] }
        guard kind == .t, let split = rareEventSplit else { return [visible.indices] }
        switch split {
        case .stages:
            let boundaries = visible.indices.dropFirst().filter { visible[$0].startsStage == true }
            let starts = [visible.startIndex] + boundaries
            return zip(starts, boundaries + [visible.endIndex]).map { $0..<$1 }
        case .size(let size):
            guard size > 0, size < visible.count else { return [visible.indices] }
            return stride(from: visible.startIndex, to: visible.endIndex, by: size).map {
                $0..<($0 + min(size, visible.endIndex - $0))
            }
        }
    }
}

public struct ControlChartResult: Sendable {
    public let series: [ControlChartSeries]
    public let observations: Int
    public let missing: Int
    public let sigma: Double
}

public struct ControlChartOptions: Sendable {
    public var tests: Set<Int> { Set(orderedTests) }
    let orderedTests: [Int]
    var estimationData: [Double?]?
    var movingEstimator = NormalCapability.Estimator.averageMovingRange
    var correctMovingSigma = true
    var testLengths: [Int: Int] = [:]
    public let limitWidth: Double
    public let historicalMean: Double?
    public let historicalSigma: Double?

    public init(tests: Set<Int> = [1], limitWidth: Double = 3, historicalMean: Double? = nil,
                historicalSigma: Double? = nil) {
        self.init(orderedTests: tests.sorted(), limitWidth: limitWidth, historicalMean: historicalMean, historicalSigma: historicalSigma)
    }

    init(orderedTests: [Int], limitWidth: Double, historicalMean: Double?, historicalSigma: Double?) {
        self.orderedTests = orderedTests
        self.limitWidth = limitWidth
        self.historicalMean = historicalMean
        self.historicalSigma = historicalSigma
    }

    func validate() throws {
        guard tests.allSatisfy({ (1...8).contains($0) }), limitWidth.isFinite, limitWidth > 0,
              historicalMean?.isFinite ?? true,
              historicalSigma.map({ $0.isFinite && $0 > 0 }) ?? true else {
            throw SigmaError.invalid("Проверьте правила, ширину границ и исторические параметры.")
        }
    }
}

public enum ControlCharts {
    public enum Grouping: Sendable {
        case size(Int)
        case identifiers([Cell])
    }

    public enum Dispersion: Sendable {
        case range, standardDeviation
    }

    typealias MeanResidual = Statistics.MeanResidual

    // Test the unrounded distance to each limit before putting readings back on their original scale.
    static func location(_ values: [Double], baseline: [Double]?, historicalMean: Double?) throws
        -> (origin: Double, center: Double, residual: MeanResidual) {
        var minimum = historicalMean ?? .infinity
        var maximum = historicalMean ?? -.infinity
        for value in values {
            minimum = min(minimum, value)
            maximum = max(maximum, value)
        }
        let origin = Statistics.origin(minimum: minimum, maximum: maximum)
        if let historicalMean { return (origin, historicalMean - origin, .init()) }
        let sample = baseline ?? values
        let readings = origin == 0 ? sample : sample.map { $0 - origin }
        let mean = try Statistics.center(readings)
        return (origin, mean, MeanResidual(readings, mean: mean))
    }

    // With known σ the table and polynomials have integer coefficients
    // after multiplication by 10⁸. Keep both edges until after rule 1.
    struct HistoricalRange {
        let limits: ControlLimits
        private let lower, upper: Statistics.Expansion
        private let factor: Double

        init?(size: Int, sigma: Double?, width: Double = 3) throws {
            guard let sigma else { return nil }
            let constants = NormalCapabilityDispersion.rangeConstants(size)
            let d2 = (constants.d2 * 1e8).rounded(), d3 = (constants.d3 * 1e8).rounded()
            let peak = max(sigma, width * sigma)
            let scale = peak < 0x1p-768 ? 0x1p256 : peak > 0x1p768 ? 0x1p-256 : 1.0
            let unit = sigma * scale
            var center = Statistics.Expansion(), radius = Statistics.Expansion()
            center.addProduct(unit, d2)
            radius.addProduct(unit, width)
            var lo = center, hi = center
            for part in radius.parts {
                lo.addProduct(-part, d3)
                hi.addProduct(part, d3)
            }
            guard hi.leading.isFinite else { throw Statistics.rangeError }
            func coordinate(_ edge: Statistics.Expansion) -> Double {
                guard edge.leading > 0 else { return 0 }
                let rounded = edge.leading / 1e8
                var residual = edge
                residual.addProduct(-rounded, 1e8)
                return (rounded + residual.parts.reduce(0, +) / 1e8) / scale
            }
            limits = ControlLimits(lower: coordinate(lo), center: coordinate(center), upper: coordinate(hi))
            guard limits.upper.isFinite else { throw Statistics.rangeError }
            lower = lo
            upper = hi
            factor = scale * 1e8
        }

        func ruleOne(_ value: Double?, readings: @autoclosure () -> [Double]) -> Bool? {
            guard let value, value == limits.lower || value == limits.upper else { return nil }
            let data = readings()
            guard let high = data.max(), let low = data.min() else { return nil }
            let tail = abs(high) >= abs(low) ? (high - value) - low : (-low - value) + high
            func gap(_ edge: Statistics.Expansion) -> Double {
                var difference = edge
                difference.addProduct(-value, factor)
                // Scaling the smallest subnormal down can erase its sign.
                if difference.leading == 0 { return -tail }
                difference.addProduct(-tail, factor)
                return difference.leading
            }
            return gap(lower) > 0 || gap(upper) < 0
        }
    }

    public static func individuals(_ data: [Double?], span: Int = 2,
                                   options: ControlChartOptions = .init()) throws -> ControlChartResult {
        try options.validate()
        guard (2...99).contains(span) else {
            throw SigmaError.invalid("Длина скользящего размаха должна быть целым числом от 2 до 99.")
        }
        let values = try Statistics.observations(data)
        guard !values.isEmpty else { throw SigmaError.invalid("В столбце нет числовых наблюдений.") }
        let baseline = try options.estimationData.map(Statistics.observations)
        let (origin, center, centerResidual) = try location(values, baseline: baseline, historicalMean: options.historicalMean)
        let constants = NormalCapabilityDispersion.rangeConstants(span)
        let ranges = try NormalCapabilityDispersion.movingRanges(data, span: span, cancellation: {})
        let estimationRanges = try options.estimationData.map { try NormalCapabilityDispersion.movingRanges($0, span: span, cancellation: {}) } ?? ranges
        let sigma = try options.historicalSigma ?? NormalCapabilityDispersion.movingEstimate(
            ranges: Statistics.observations(estimationRanges), method: options.movingEstimator, span: span,
            correction: options.correctMovingSigma).sigma
        let individualLimits = try limits(center, sigma, options.limitWidth, origin: origin)
        let rangeCenter = constants.d2 * sigma
        let rangeSD = constants.d3 * sigma
        let band = try HistoricalRange(size: span, sigma: options.historicalSigma, width: options.limitWidth)
        let movingLimits = try band?.limits ?? limits(rangeCenter, rangeSD, options.limitWidth, nonnegative: true)
        let individuals = data.map { Sample(value: $0.map { $0 - origin }, size: $0 == nil ? 0 : 1, limits: individualLimits, sd: sigma) }
        let movingRanges = ranges.indices.map { index in
            let value = ranges[index]
            let rule = band?.ruleOne(value, readings: data[(index + 1 - span)...index].compactMap { $0 })
            return Sample(value: value, size: value == nil ? 0 : span, limits: movingLimits, sd: rangeSD, ruleOne: rule)
        }
        return ControlChartResult(series: [series(.individuals, individuals, tests: options.orderedTests,
                                                  testLengths: options.testLengths, origin: origin,
                                                  locationWidth: options.limitWidth, centerResidual: centerResidual),
                                           series(.movingRange, movingRanges, tests: options.orderedTests, testLengths: options.testLengths)],
                                  observations: values.count, missing: data.count - values.count, sigma: sigma)
    }

    public static func subgroups(_ data: [Double?], grouping: Grouping, dispersion: Dispersion,
                                 options: ControlChartOptions = .init()) throws -> ControlChartResult {
        try subgroups(groups(data, by: grouping), cells: data.count, dispersion: dispersion, options: options)
    }

    static func subgroups(_ groups: [Group], cells: Int, dispersion: Dispersion, options: ControlChartOptions,
                          pooled: Bool = false, unbiasSigma: Bool = true, estimation: EstimationSelection? = nil,
                          fixedMeanLimits: ControlLimits? = nil) throws -> ControlChartResult {
        try options.validate()
        let values = groups.flatMap(\.values)
        guard !values.isEmpty else { throw SigmaError.invalid("В столбце нет числовых наблюдений.") }
        guard values.allSatisfy(\.isFinite) else { throw Statistics.rangeError }
        let selected = groups.indices.filter { estimation?.uses($0 + 1) ?? true }
        let baseline = estimation == nil ? nil : selected.flatMap { groups[$0].values }
        let (shift, center, centerResidual) = try location(values, baseline: baseline, historicalMean: options.historicalMean)
        let origin = fixedMeanLimits == nil ? shift : 0
        func readings(_ group: Group) -> [Double] {
            origin == 0 ? group.values : group.values.map { $0 - origin }
        }
        let summary = try groups.map { group -> GroupSummary in
            let size = group.values.count
            guard size != 0 else { return GroupSummary(size: 0, label: group.label) }
            let data = readings(group)
            let (mean, residual) = try Statistics.sampleCenter(data)
            guard size > 1 else { return GroupSummary(size: size, label: group.label, mean: mean) }
            let remainder = MeanResidual(data, mean: mean)
            switch dispersion {
            case .range:
                guard size < 100 else { throw SigmaError.invalid("Для карты размахов допустимо до 99 наблюдений в подгруппе.") }
                guard let minimum = group.values.min(), let maximum = group.values.max() else {
                    throw SigmaError.invalid("В подгруппе нет наблюдений.")
                }
                let constants = NormalCapabilityDispersion.rangeConstants(size)
                return GroupSummary(size: size, label: group.label, mean: mean, residual: remainder,
                                    spread: maximum - minimum,
                                    correction: constants.d2, spreadSD: constants.d3)
            case .standardDeviation:
                let c4 = Statistics.c4(degreesOfFreedom: Double(size - 1))
                let stdev = try Statistics.sampleDeviation(data, center: mean, residual: residual)
                return GroupSummary(size: size, label: group.label, mean: mean, residual: remainder, spread: stdev,
                                    correction: unbiasSigma ? c4 : 1,
                                    spreadSD: Statistics.sDeviationFactor(size - 1) / (unbiasSigma ? 1 : c4))
            }
        }
        let spreads = selected.map { summary[$0] }.filter { $0.spread != nil }
        let sigma: Double
        if let historical = options.historicalSigma {
            sigma = historical
        } else if pooled {
            var estimate = Statistics.PooledDeviation()
            for index in selected where groups[index].values.count > 1 {
                let sd: Double
                if dispersion == .standardDeviation, let spread = summary[index].spread {
                    sd = spread
                } else {
                    let data = readings(groups[index])
                    let (mean, residual) = try Statistics.sampleCenter(data)
                    sd = try Statistics.sampleDeviation(data, center: mean, residual: residual)
                }
                estimate.add(sd, df: Double(groups[index].values.count - 1))
            }
            guard estimate.df > 0 else {
                throw SigmaError.invalid("Для оценки σ нужна подгруппа хотя бы с двумя наблюдениями.")
            }
            sigma = estimate.deviation / (unbiasSigma ? Statistics.c4(degreesOfFreedom: estimate.df) : 1)
        } else if dispersion == .standardDeviation && !unbiasSigma {
            sigma = try Statistics.center(spreads.compactMap(\.spread))
        } else {
            sigma = try estimateSigma(spreads)
        }
        let means = try summary.map { group -> Sample in
            guard group.size > 0 else { return Sample(label: group.label, size: 0) }
            let sd = sigma / sqrt(Double(group.size))
            return Sample(value: group.mean, residual: group.residual, label: group.label, size: group.size,
                          limits: try fixedMeanLimits ?? limits(center, sd, options.limitWidth, origin: origin), sd: sigma)
        }
        var bands = [Int: HistoricalRange]()
        let dispersionPoints = try summary.indices.map { index -> Sample in
            let group = summary[index]
            guard let spread = group.spread else { return Sample(label: group.label, size: group.size) }
            let sd = group.spreadSD * sigma
            guard spread.isFinite else { throw Statistics.rangeError }
            if dispersion == .range, let sigma = options.historicalSigma, bands[group.size] == nil {
                bands[group.size] = try HistoricalRange(size: group.size, sigma: sigma, width: options.limitWidth)
            }
            let band = bands[group.size]
            let bounds = try band?.limits ?? limits(group.correction * sigma, sd, options.limitWidth, nonnegative: true)
            let rule = band?.ruleOne(spread, readings: groups[index].values)
            return Sample(value: spread, label: group.label, size: group.size, limits: bounds, sd: sd, ruleOne: rule)
        }
        let kind: ControlChartKind = dispersion == .range ? .range : .standardDeviation
        return ControlChartResult(series: [series(.mean, means, tests: options.orderedTests,
                                                  testLengths: options.testLengths, origin: origin,
                                                  locationWidth: fixedMeanLimits == nil ? options.limitWidth : nil,
                                                  centerResidual: centerResidual),
                                           series(kind, dispersionPoints, tests: options.orderedTests, testLengths: options.testLengths)],
                                  observations: values.count, missing: cells - values.count, sigma: sigma)
    }

    struct Group {
        var label: String?
        var values: [Double] = []
        var firstRow = 0
    }

    private struct GroupSummary {
        let size: Int
        let label: String?
        var mean: Double?
        var residual = MeanResidual()
        var spread: Double?
        var correction: Double = 0
        var spreadSD: Double = 0
    }

    struct Sample {
        var value: Double?
        var residual = MeanResidual()
        var label: String?
        let size: Int
        var exposure: Double?
        var limits: ControlLimits?
        // For subgroup means pass the process σ. The residual carries n.
        var sd: Double = 0
        // Z-MR may distinguish readings that share a plotted coordinate.
        var sideOfCenter: Int8?
        var directionFromPrevious: Int8?
        // The source may have a stricter comparison than the plotted coordinates allow.
        var ruleOne: Bool?
    }

    static func groups(_ data: [Double?], by grouping: Grouping) throws -> [Group] {
        switch grouping {
        case .size(let size):
            guard size >= 2, size <= data.count else {
                throw SigmaError.invalid("Укажите размер подгруппы от 2 до числа строк.")
            }
            return stride(from: 0, to: data.count, by: size).map { start in
                Group(values: data[start..<min(start + size, data.count)].compactMap { $0 }, firstRow: start)
            }
        case .identifiers(let identifiers):
            guard identifiers.count == data.count else {
                throw SigmaError.invalid("Столбец подгрупп должен содержать столько же строк, сколько столбец данных.")
            }
            var result: [Group] = []
            var previous: Cell?
            for (row, pair) in zip(data, identifiers).enumerated() {
                let (value, identifier) = pair
                if identifier == .missing {
                    guard value == nil else { throw SigmaError.invalid("Для каждого наблюдения укажите подгруппу.") }
                    previous = nil
                    continue
                }
                if identifier != previous {
                    result.append(Group(label: identifier.text, firstRow: row))
                    previous = identifier
                }
                if let value { result[result.count - 1].values.append(value) }
            }
            return result
        }
    }

    private static func estimateSigma(_ groups: [GroupSummary]) throws -> Double {
        guard !groups.isEmpty else {
            throw SigmaError.invalid("Для оценки σ нужна подгруппа хотя бы с двумя наблюдениями.")
        }
        var average = NormalCapabilityDispersion.WeightedSpread()
        for group in groups {
            guard let spread = group.spread else { throw Statistics.subgroupError }
            average.add(spread / group.correction, weight: pow(group.correction / group.spreadSD, 2))
        }
        return try average.value()
    }

    static func limits(_ center: Double, _ sd: Double, _ width: Double,
                       nonnegative: Bool = false, maximum: Double? = nil, origin: Double = 0) throws -> ControlLimits {
        let distance = width * sd
        let lower = center - distance
        let upper = center + distance
        guard (lower + origin).isFinite, (upper + origin).isFinite else { throw Statistics.rangeError }
        return ControlLimits(lower: nonnegative ? max(0, lower) : lower, center: center,
                             upper: maximum.map { min($0, upper) } ?? upper)
    }

    // A subgroup mean and a limit can round to the same coordinate on either
    // side of the true boundary. Compare the distance before restoring the origin.
    static func outside(_ value: Double, _ limits: ControlLimits, sd: Double, width: Double?,
                        residual: MeanResidual = .init(), centerResidual: MeanResidual = .init()) -> Bool {
        guard let width else {
            return value < limits.lower || value > limits.upper ||
                (value == limits.lower && residual.leading < 0) || (value == limits.upper && residual.leading > 0)
        }
        let gaps = zoneGaps(value, residual, limits.center, centerResidual, sd, multiple: width)
        return gaps.upper > 0 || gaps.lower < 0
    }

    // Return signed distances for comparisons only. Near a tie, clear the
    // denominators before comparing. No tolerance is applied to chart rules.
    private static func zoneGaps(_ value: Double, _ residual: MeanResidual, _ center: Double,
                                 _ centerResidual: MeanResidual, _ radius: Double,
                                 multiple: Double = 1) -> (lower: Double, upper: Double) {
        let delta = value - center
        let error = abs(value) >= abs(center)
            ? (value - delta) - center : (-center - delta) + value
        let a = residual.leading, b = centerResidual.leading
        let root = sqrt(residual.divisor)
        func gap(_ edge: Double) -> Double {
            let threshold = multiple * (edge / root)
            let distance = delta.addingProduct(-multiple, edge / root)
            if delta.isFinite && distance.isFinite {
                if root == 1 && a == 0 && b == 0 && error == 0 && (edge == 0 || distance != 0 || abs(threshold) >= 0x1p-960) {
                    return distance
                }
                let bound = abs(error) + abs(a / residual.divisor) + abs(b / centerResidual.divisor)
                if distance.isNormal && abs(distance) > 2 * bound + 4 * threshold.ulp { return distance }
            }
            // Compare n*(mean − center) with width*σ*√n. Rounding σ/√n
            // first breaks even the cancellation of 3/√9. Reserve exponent
            // range for the low part of a subnormal product.
            let scale = edge != 0 && abs(threshold) < 0x1p-960 ? 0x1p128 : 1.0
            let factor = residual.divisor * scale
            var left = MeanResidual()
            left.add(residual, times: scale)
            left.add(value, times: factor)
            left.add(-center, times: factor)
            let shrink = (edge * multiple).isFinite ? 1.0 : 0x1p-128
            let unit = edge * scale * shrink
            let product = unit * multiple
            let low = product.addingProduct(-multiple, unit)
            let rootLow = residual.divisor.addingProduct(-root, root) / (2 * root)
            left.add(-product, times: root / shrink)
            left.add(low, times: root / shrink)
            if rootLow != 0 {
                left.add(-product, times: rootLow / shrink)
                left.add(low, times: rootLow / shrink)
            }
            var difference = MeanResidual()
            difference.add(left, times: centerResidual.divisor)
            difference.add(centerResidual, times: -factor)
            let sign = difference.leading
            return sign == 0 && product == 0 ? -edge : sign
        }
        let upper = gap(radius)
        return (radius == 0 ? upper : gap(-radius), upper)
    }

    public static let defaultTestLengths = [1, 9, 6, 14, 3, 5, 15, 8]
    public static let attributeTestLengthRanges = [2: 7...11, 3: 5...8, 4: 12...14]
    public static let measurementSensitivityRanges = attributeTestLengthRanges.merging(
        [5: 2...4, 6: 3...6, 7: 12...15, 8: 6...10], uniquingKeysWith: { _, new in new })


    static func series(_ kind: ControlChartKind, _ samples: [Sample], tests: [Int], unit: RareEventUnit? = nil,
                       zoneLimits: EventZones? = nil,
                       benneyanLength: Int? = nil, testLengths: [Int: Int] = [:], origin: Double = 0,
                       locationWidth: Double? = nil, centerResidual: MeanResidual = .init()) -> ControlChartSeries {
        let allTests = kind == .individuals || kind == .mean || kind == .t
        let selected = allTests ? tests : tests.filter { $0 <= 4 }
        let lengths = defaultTestLengths.enumerated().map { testLengths[$0.offset + 1] ?? $0.element }
        let maxLength = selected.map { lengths[$0 - 1] }.max() ?? 0
        var recent: [Sample] = []
        var zeroRun = 0
        let points = samples.enumerated().map { index, sample in
            zeroRun = sample.value == 0 ? zeroRun + 1 : 0
            let benneyan = benneyanLength.flatMap { zeroRun >= $0 ? true : nil }
            var failures: [Int] = []
            if let value = sample.value, let limits = sample.limits, maxLength > 0 {
                // The G chart reports counts between events. Test the original
                // inclusive count when subtracting one would lose an integer.
                var tested = sample
                let reading = zoneLimits?.untilCounts?[index] ?? value
                tested.value = reading
                recent.append(tested)
                if recent.count > maxLength { recent.removeFirst() }
                for test in selected where recent.count >= lengths[test - 1] {
                    let triggered: Bool
                    if test == 1 {
                        triggered = zoneLimits?.outer.outside(reading) ?? sample.ruleOne
                            ?? outside(value, limits, sd: sample.sd, width: locationWidth,
                                       residual: sample.residual, centerResidual: centerResidual)
                    } else {
                        triggered = fails(test, recent.suffix(lengths[test - 1]), zoneLimits: zoneLimits,
                                          centerResidual: centerResidual)
                    }
                    if triggered { failures.append(test) }
                }
            } else {
                recent.removeAll(keepingCapacity: true)
            }
            return ControlChartPoint(index: index + 1, label: sample.label, size: sample.size,
                                     exposure: sample.exposure, value: origin == 0 ? sample.value : sample.value.map { $0 + origin },
                                     limits: origin == 0 ? sample.limits : sample.limits?.adding(origin),
                                     tests: failures, benneyan: benneyan)
        }
        return ControlChartSeries(kind: kind, points: points, unit: unit)
    }

    private static func fails(_ test: Int, _ window: ArraySlice<Sample>,
                              zoneLimits: EventZones?, centerResidual: MeanResidual) -> Bool {
        switch test {
        case 2:
            let differences = window.compactMap { sample -> Double? in
                if let side = sample.sideOfCenter { return Double(side) }
                return sample.value.flatMap { v in
                    zoneLimits?.center.gap(v) ?? sample.limits.map { zoneGaps(v, sample.residual, $0.center, centerResidual, 0).upper }
                }
            }
            return differences.allSatisfy { $0 > 0 } || differences.allSatisfy { $0 < 0 }
        case 3, 4:
            let directions = zip(window, window.dropFirst()).map { a, b -> Int in
                guard let first = a.value, let second = b.value else { return 0 }
                if let direction = b.directionFromPrevious { return Int(direction) }
                let change = zoneGaps(second, b.residual, first, a.residual, 0).upper
                return change > 0 ? 1 : (change < 0 ? -1 : 0)
            }
            guard !directions.contains(0) else { return false }
            let pairs = zip(directions, directions.dropFirst())
            return test == 3 ? pairs.allSatisfy { $0 == $1 } : pairs.allSatisfy { $0 != $1 }
        case 5...8:
            let gaps = window.compactMap { sample -> (lower: Double, upper: Double)? in
                guard let value = sample.value else { return nil }
                if let limits = test == 5 ? zoneLimits?.two : zoneLimits?.one {
                    return (limits.lower.gap(value), limits.upper.gap(value))
                }
                guard let limits = sample.limits, sample.sd > 0 else { return nil }
                return zoneGaps(value, sample.residual, limits.center, centerResidual,
                                sample.sd, multiple: test == 5 ? 2 : 1)
            }
            guard gaps.count == window.count else { return false }
            switch test {
            case 5, 6:
                return gaps.count(where: { $0.upper > 0 }) >= window.count - 1 ||
                    gaps.count(where: { $0.lower < 0 }) >= window.count - 1
            case 7: return gaps.allSatisfy { $0.lower > 0 && $0.upper < 0 }
            default: return gaps.allSatisfy { $0.lower < 0 || $0.upper > 0 }
            }
        default: return false
        }
    }

    // Expected range and its standard deviation in standard normal samples, n = 2...25.
    static let rangeConstants: [(d2: Double, d3: Double)] = [
        (1.128, 0.8525), (1.693, 0.8884), (2.059, 0.8798), (2.326, 0.8641),
        (2.534, 0.8480), (2.704, 0.8332), (2.847, 0.8198), (2.970, 0.8078),
        (3.078, 0.7971), (3.173, 0.7873), (3.258, 0.7785), (3.336, 0.7704),
        (3.407, 0.7630), (3.472, 0.7562), (3.532, 0.7499), (3.588, 0.7441),
        (3.640, 0.7386), (3.689, 0.7335), (3.735, 0.7287), (3.778, 0.7242),
        (3.819, 0.7199), (3.858, 0.7159), (3.895, 0.7121), (3.931, 0.7084)
    ]
}

extension ControlCharts {
    static func joinStages(_ charts: [(String, [ControlChartSeries])]) -> [ControlChartSeries] {
        var result: [ControlChartSeries] = []
        for (stage, series) in charts {
            for chart in series {
                let index = result.firstIndex { $0.kind == chart.kind }
                let previous = index.map { result[$0].points } ?? []
                let offset = previous.last?.index ?? 0
                let points = chart.points.enumerated().map { position, point in
                    ControlChartPoint(index: offset + point.index, label: point.label, size: point.size, exposure: point.exposure,
                                      value: point.value, limits: point.limits, tests: point.tests, benneyan: point.benneyan,
                                      zoneScore: point.zoneScore, stage: stage, startsStage: position == 0)
                }
                var joined = ControlChartSeries(kind: chart.kind, points: previous + points, unit: chart.unit, axisLabel: chart.axisLabel)
                let previousLines = index.flatMap { result[$0].rareEventDisplayLines } ?? []
                let lines = previousLines + (chart.rareEventDisplayLines ?? []).map { line in
                    RareEventDisplayLine(kind: line.kind, start: offset + line.start, end: offset + line.end,
                                         value: line.value, percentile: line.percentile)
                }
                joined.rareEventDisplayLines = lines.isEmpty ? nil : lines
                if let index { result[index] = joined }
                else { result.append(joined) }
            }
        }
        return result
    }
}
