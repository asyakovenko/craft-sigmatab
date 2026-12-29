import Foundation

public struct BoxPlotSummary: Codable, Equatable, Sendable {
    public let low: Double
    public let lowerQuartile: Double
    public let median: Double
    public let upperQuartile: Double
    public let high: Double
    public let outliers: [Double]

    var isValid: Bool {
        [low, lowerQuartile, median, upperQuartile, high].allSatisfy(\.isFinite)
            && lowerQuartile <= median && median <= upperQuartile && low <= median && median <= high
            && outliers.allSatisfy { $0.isFinite && ($0 < low || $0 > high) }
    }

    public static func fit(_ values: [Double], whiskersAtObservations: Bool = false) -> Self? {
        guard !values.isEmpty else { return nil }
        let sorted = values.sorted()
        // Decide which rows are outliers before rounding quartiles back to worksheet units.
        let origin = Statistics.origin(minimum: sorted[0], maximum: sorted[sorted.count - 1])
        func quartile(_ probability: Double) -> Double {
            let index = max(0, min(Double(sorted.count - 1), Double(sorted.count + 1) * probability - 1))
            let lower = Int(index), fraction = index - Double(lower)
            let a = sorted[lower] - origin, b = sorted[min(lower + 1, sorted.count - 1)] - origin
            return a * (1 - fraction) + b * fraction
        }
        let q1 = quartile(0.25), q3 = quartile(0.75)
        let step = 1.5 * (q3 - q1)
        let start = sorted.firstIndex { $0 - origin >= q1 - step } ?? 0
        let end = sorted.lastIndex { $0 - origin <= q3 + step } ?? sorted.count - 1
        let lower = origin + q1, upper = origin + q3
        // Existing analysis summaries may extend the whiskers to interpolated quartiles.
        let low = whiskersAtObservations ? sorted[start] : min(sorted[start], lower)
        let high = whiskersAtObservations ? sorted[end] : max(sorted[end], upper)
        return Self(low: low, lowerQuartile: lower, median: RankTests.median(sorted),
                    upperQuartile: upper, high: high,
                    outliers: Array(sorted[..<start]) + Array(sorted[(end + 1)...]))
    }
}

public enum Alternative: String, CaseIterable, Codable, Identifiable, Sendable {
    case twoSided, less, greater

    public var id: Self { self }
    public var symbol: String {
        switch self {
        case .twoSided: "≠"
        case .less: "<"
        case .greater: ">"
        }
    }
}

public struct Summary: Sendable {
    public let count: Int
    public let missing: Int
    public let mean: Double
    public let stdev: Double?
    public let lowerQuartile: Double
    public let median: Double
    public let upperQuartile: Double
    public let min: Double
    public let max: Double
    public var se: Double? { stdev.map { $0 / sqrt(Double(count)) } }

    public var metrics: [AnalysisMetric] {
        var values = [
            AnalysisMetric("Наблюдения (N)", Double(count)), AnalysisMetric("Пропуски", Double(missing)),
            AnalysisMetric("Среднее", mean), AnalysisMetric("Первый квартиль (Q1)", lowerQuartile),
            AnalysisMetric("Медиана", median), AnalysisMetric("Третий квартиль (Q3)", upperQuartile),
            AnalysisMetric("Минимум", min), AnalysisMetric("Максимум", max)
        ]
        if let stdev { values.append(AnalysisMetric("Стандартное отклонение", stdev)) }
        if let se { values.append(AnalysisMetric("Стандартная ошибка среднего", se)) }
        return values
    }
}

public struct TTestResult: Sendable {
    var sampleDeviation: Double?
    typealias Sample = (count: Int, mean: Double, stdev: Double)
    var sampleSummaries: [Sample] = []
    public let estimate: Double
    public let standardError: Double
    public let statistic: Double
    public let df: Double
    public let p: Double
    public let lower: Double?
    public let upper: Double?
    public let estimationCount: Int
    public let missing: Int

    public func metrics(paired: Bool = false, hypothesisTest: Bool = true) -> [AnalysisMetric] {
        var values = [
            AnalysisMetric(paired ? "Пары (N)" : "Наблюдения (N)", Double(estimationCount)),
            AnalysisMetric("Пропуски", Double(missing)), AnalysisMetric("Оценка", estimate),
            AnalysisMetric("Стандартная ошибка", standardError)
        ]
        if hypothesisTest {
            values += [AnalysisMetric("Статистика t", statistic), AnalysisMetric("Степени свободы", df),
                       AnalysisMetric("p-value", p)]
        }
        if let lower { values.append(AnalysisMetric("Нижняя граница ДИ", lower)) }
        if let upper { values.append(AnalysisMetric("Верхняя граница ДИ", upper)) }
        return values
    }
}

public struct CapabilityResult: Sendable {
    public let count: Int
    public let missing: Int
    public let mean: Double
    public let sigmaWithin: Double
    public let sigmaOverall: Double
    public let cp: Double
    public let cpk: Double
    public let pp: Double
    public let ppk: Double
}

public enum Statistics {
    static func empiricalPercentile(_ p: Double, in sorted: [Double]) -> Double {
        let position = max(1, min(Double(sorted.count), p * Double(sorted.count + 1))) - 1
        let left = Int(position), weight = position - Double(left)
        guard weight > 0 else { return sorted[left] }
        return (1 - weight) * sorted[left] + weight * sorted[left + 1]
    }

    public static func describe(_ data: [Double?]) throws -> Summary {
        let valid = try observations(data)
        let sorted = valid.sorted()
        let n = sorted.count
        guard let first = sorted.first, let last = sorted.last else {
            throw SigmaError.invalid("В столбце нет числовых наблюдений.")
        }
        let (average, deviation) = try meanAndDeviation(valid)
        let midpoint = sorted[(n - 1) / 2] / 2 + sorted[n / 2] / 2
        return Summary(count: n, missing: data.count - n, mean: average, stdev: deviation,
                       lowerQuartile: empiricalPercentile(0.25, in: sorted), median: midpoint,
                       upperQuartile: empiricalPercentile(0.75, in: sorted), min: first, max: last)
    }

    public static func oneSample(_ data: [Double?], null: Double, confidence: Double = 0.95,
                                 alternative: Alternative = .twoSided) throws -> TTestResult {
        let valid = try observations(data)
        let (average, residual) = try sampleCenter(valid)
        let sd = try sampleDeviation(valid, center: average, residual: residual)
        return try inference(average, se: sd / sqrt(Double(valid.count)), deviation: sd,
                             df: Double(valid.count - 1), count: valid.count, missing: data.count - valid.count,
                             null: null, confidence: confidence, alternative: alternative, residual: residual)
    }

    static func oneSample(_ summary: (count: Int, mean: Double, stdev: Double), null: Double,
                          confidence: Double, alternative: Alternative) throws -> TTestResult {
        guard summary.count >= 2, summary.stdev > 0 else { throw variationError }
        return try inference(summary.mean, se: summary.stdev / sqrt(Double(summary.count)), deviation: summary.stdev,
                             df: Double(summary.count - 1), count: summary.count, missing: 0,
                             null: null, confidence: confidence, alternative: alternative)
    }

    public static func paired(_ first: [Double?], _ second: [Double?], null: Double = 0,
                              confidence: Double = 0.95, alternative: Alternative = .twoSided) throws -> TTestResult {
        try oneSample(pairedDifferences(first, second), null: null, confidence: confidence, alternative: alternative)
    }

    public static func pairedAnalysis(_ first: [Double?], _ second: [Double?], null: Double,
                                      confidence: Double, alternative: Alternative) throws
        -> (result: TTestResult, differences: [Double?]) {
        let differences = try pairedDifferences(first, second)
        var result = try oneSample(differences, null: null, confidence: confidence, alternative: alternative)
        result.sampleSummaries = try [first, second].map { column in
            let values = zip(column, differences).compactMap { value, difference in difference == nil ? nil : value }
            return try sampleWithDeviation(values).summary
        }
        return (result, differences)
    }

    static func meanAndDeviation(_ values: [Double]) throws -> (mean: Double, deviation: Double?) {
        if values.count == 1 { return (try center(values), nil) }
        let sample = try sampleWithDeviation(values).summary
        return (sample.mean, sample.stdev)
    }

    private static func sampleWithDeviation(_ values: [Double]) throws -> (summary: TTestResult.Sample, residual: Double) {
        let (mean, residual) = try sampleCenter(values)
        let sd = try sampleDeviation(values, center: mean, residual: residual)
        return ((values.count, mean, sd), residual)
    }

    // Parallel coordinates and area graphs must rank a series the same way after
    // a change of units, a large translation or a permutation of its rows.
    struct PlotStandardization {
        private let scale: Double
        private let origin: Double
        private let mean: Double
        private let residual: Double
        private let deviation: Double

        init?(_ values: [Double], minimum: Double, maximum: Double) throws {
            guard values.count > 1, minimum < maximum else { return nil }
            let magnitude = max(abs(minimum), abs(maximum))
            let scale = Double(sign: .plus, exponent: magnitude.exponent, significand: 1)
            let origin = Statistics.origin(minimum: minimum, maximum: maximum) / scale
            var scaled = values.map { $0 / scale - origin }
            let (mean, residual) = try Statistics.sampleCenter(scaled)
            for i in scaled.indices {
                let delta = (scaled[i] - mean) - residual
                scaled[i] = delta * delta
            }
            self.scale = scale
            self.origin = origin
            self.mean = mean
            self.residual = residual
            deviation = sqrt(Statistics.compensatedSum(scaled) / Double(values.count - 1))
        }

        var standardDeviation: Double { deviation * scale }
        var deviationParts: (Double, Double) { (scale, deviation) }

        func z(_ value: Double) -> Double {
            ((value / scale - origin - mean) - residual) / deviation
        }

        func value(at z: Double) -> Double {
            (origin + (mean + (residual + z * deviation))) * scale
        }
    }

    static func sampleMoments(_ values: [Double]) throws
        -> (summary: (count: Int, mean: Double, variance: Double), residual: Double) {
        let (mean, residual) = try sampleCenter(values)
        let variance = try sampleVariance(values, center: mean, residual: residual)
        return ((values.count, mean, variance), residual)
    }

    public static func pairedDifferences(_ first: [Double?], _ second: [Double?]) throws -> [Double?] {
        guard first.count == second.count else { throw SigmaError.invalid("Для парного теста нужны строки одинаковой длины.") }
        return zip(first, second).map { a, b in
            guard let a, let b else { return nil }
            return a - b
        }
    }

    public static func twoSample(_ first: [Double?], _ second: [Double?], null: Double = 0,
                                 equalVariance: Bool = false, confidence: Double = 0.95,
                                 alternative: Alternative = .twoSided) throws -> TTestResult {
        let a = try observations(first)
        let b = try observations(second)
        let x = try sampleWithDeviation(a), y = try sampleWithDeviation(b)
        return try twoSample(x.summary, y.summary, correction: x.residual - y.residual,
                             missing: first.count + second.count - a.count - b.count,
                             null: null, equalVariance: equalVariance, confidence: confidence, alternative: alternative)
    }

    static func twoSample(_ first: TTestResult.Sample, _ second: TTestResult.Sample,
                          correction: Double = 0, missing: Int = 0,
                          null: Double, equalVariance: Bool, confidence: Double,
                          alternative: Alternative) throws -> TTestResult {
        let (count, overflow) = first.count.addingReportingOverflow(second.count)
        guard !overflow, first.count >= 2, second.count >= 2,
              first.stdev.isFinite, second.stdev.isFinite, first.stdev >= 0, second.stdev >= 0 else { throw rangeError }
        let nA = Double(first.count), nB = Double(second.count)
        let df: Double
        let se: Double
        if equalVariance {
            df = nA + nB - 2
            var pooled = PooledDeviation()
            pooled.add(first.stdev, df: nA - 1)
            pooled.add(second.stdev, df: nB - 1)
            se = pooled.deviation * sqrt(1 / nA + 1 / nB)
        } else {
            let a = first.stdev / sqrt(nA), b = second.stdev / sqrt(nB)
            se = hypot(a, b)
            guard se.isFinite, se > 0 else { throw variationError }
            // Welch weights are dimensionless. Take powers only after normalization.
            df = 1 / (pow(a / se, 4) / (nA - 1) + pow(b / se, 4) / (nB - 1))
        }
        let difference = first.mean - second.mean
        let estimate = difference + correction
        var result = try inference(estimate, se: se, df: df, count: count, missing: missing,
                                   null: null, confidence: confidence, alternative: alternative,
                                   residual: (difference - estimate) + correction)
        result.sampleSummaries = [first, second]
        return result
    }

    public static func capability(_ data: [Double?], subgroup: Int, lower: Double, upper: Double) throws -> CapabilityResult {
        guard subgroup >= 2, !data.isEmpty, data.count.isMultiple(of: subgroup) else {
            throw SigmaError.invalid("Задайте размер подгруппы от двух строк, который делит число строк без остатка.")
        }
        guard lower.isFinite, upper.isFinite, upper > lower else {
            throw specificationOrderError
        }
        let valid = try observations(data)
        let (average, residual) = try sampleCenter(valid)
        let overall = try sampleDeviation(valid, center: average, residual: residual)
        var pooled = PooledDeviation()
        for start in stride(from: 0, to: data.count, by: subgroup) {
            let values = data[start..<start + subgroup].compactMap { $0 }
            guard values.count > 1 else { continue }
            let (mean, low) = try sampleCenter(values)
            let sd = try sampleDeviation(values, center: mean, residual: low)
            pooled.add(sd, df: Double(values.count - 1))
        }
        guard pooled.df > 0 else { throw subgroupError }
        let within = pooled.deviation / c4(degreesOfFreedom: pooled.df)
        guard overall > 0, within > 0, within.isFinite else { throw variationError }
        let spread = NormalCapability.distance(upper, lower)
        let left = NormalCapability.distance(average, lower, residual)
        let right = NormalCapability.distance(upper, average, -residual)
        let edge = left < right ? left : right
        let cp = try NormalCapability.index(spread, sigma: within, divisor: 6)
        let cpk = try NormalCapability.index(edge, sigma: within, divisor: 3)
        let pp = try NormalCapability.index(spread, sigma: overall, divisor: 6)
        let ppk = try NormalCapability.index(edge, sigma: overall, divisor: 3)
        return CapabilityResult(count: valid.count, missing: data.count - valid.count, mean: average,
                                sigmaWithin: within, sigmaOverall: overall, cp: cp, cpk: cpk, pp: pp, ppk: ppk)
    }

    public static func histogram(_ data: [Double?]) throws -> [HistogramBin] {
        let values = try observations(data)
        guard let lo = values.min(), let hi = values.max() else {
            throw SigmaError.invalid("В столбце нет числовых наблюдений.")
        }
        if lo == hi {
            let radius = max(0.5, lo.ulp * 2)
            guard (lo + radius).isFinite, (lo - radius).isFinite else { throw rangeError }
            return [HistogramBin(lower: lo - radius, upper: lo + radius, count: values.count)]
        }
        let n = min(30, max(1, Int(ceil(log2(Double(values.count)))) + 1))
        let width = (hi - lo) / Double(n)
        guard width.isFinite, width > 0 else { throw rangeError }
        let edges = [lo] + (1..<n).map { lo + Double($0) * width } + [hi]
        let limits = edges.reduce(into: [Double]()) { result, edge in
            if result.last != edge { result.append(edge) }
        }
        return histogramBins(values, edges: limits)
    }

    static func histogram(_ data: [Double?], cutpoints: [Double],
                          matchingBoundary matchesBoundary: @escaping (Double, Double) -> Bool = HistogramAutomaticIntervals.matchesBoundary) throws -> [HistogramBin] {
        let values = try observations(data)
        guard let low = cutpoints.first, let high = cutpoints.last, (2...1_001).contains(cutpoints.count),
              (high - low).isFinite, zip(cutpoints, cutpoints.dropFirst()).allSatisfy({ $0 < $1 }) else {
            throw SigmaError.invalid("Укажите от 2 до 1001 конечной границы интервалов в возрастающем порядке.")
        }
        guard !values.isEmpty, values.allSatisfy({
            ($0 >= low || boundedHistogramBoundary($0, low, width: cutpoints[1] - low, matching: matchesBoundary)) &&
                ($0 <= high || boundedHistogramBoundary($0, high, width: high - cutpoints[cutpoints.count - 2], matching: matchesBoundary))
        }) else {
            throw SigmaError.invalid("Границы интервалов должны охватывать все числовые наблюдения.")
        }
        return histogramBins(values, edges: cutpoints, matchingBoundary: matchesBoundary)
    }

    private static func histogramBins(_ values: [Double], edges: [Double],
                                      matchingBoundary: ((Double, Double) -> Bool)? = nil) -> [HistogramBin] {
        var counts = Array(repeating: 0, count: edges.count - 1)
        for value in values {
            counts[histogramBinIndex(for: value, edges: edges, matchingBoundary: matchingBoundary)] += 1
        }
        return counts.indices.map { HistogramBin(lower: edges[$0], upper: edges[$0 + 1], count: counts[$0]) }
    }

    static func histogramBinIndex(for value: Double, edges: [Double], matchingBoundary: ((Double, Double) -> Bool)?) -> Int {
        var left = 0
        var right = edges.count - 1
        // A value on the final cutpoint belongs to the last bin.
        while right - left > 1 {
            let middle = left + (right - left) / 2
            if value < edges[middle] { right = middle } else { left = middle }
        }
        let next = left + 1
        if next < edges.count - 1, let matchingBoundary {
            let width = min(edges[next] - edges[left], edges[next + 1] - edges[next])
            if boundedHistogramBoundary(value, edges[next], width: width, matching: matchingBoundary) { return next }
        }
        return left
    }

    static func boundedHistogramBoundary(_ value: Double, _ boundary: Double, width: Double,
                                                 matching: (Double, Double) -> Bool) -> Bool {
        abs(value - boundary) <= width * 1e-6 && matching(value, boundary)
    }

    static let subgroupError = SigmaError.invalid("Для оценки σ нужна хотя бы одна подгруппа с двумя или более измерениями.")
    static let specificationOrderError = SigmaError.invalid("Нижняя граница спецификации должна быть меньше верхней.")
    private static let variationError = SigmaError.invalid("Для расчёта требуется ненулевая выборочная вариация.")
    static func fSurvival(_ statistic: Double, numeratorDF: Double, denominatorDF: Double) throws -> Double {
        try ContinuousDistribution.fisher.calculate("SF", x: statistic, first: numeratorDF, second: denominatorDF, third: 0)
    }

    static func logNormalCDF(_ z: Double) -> Double {
        if z > -35 { return log(erfc(-z / sqrt(2)) / 2) }
        // Mills ratio, through z^-10. The next term is below 4e-15 at |z| >= 35.
        let u = 1 / (z * z)
        let correction = u * (-1 + u * (3 + u * (-15 + u * (105 - 945 * u))))
        return (-0.5 * z) * z - log(-z) - log(2 * Double.pi) / 2 + log1p(correction)
    }

    static func normalTestProbability(_ z: Double, alternative: Alternative) -> Double {
        let distance: Double = switch alternative {
        case .twoSided: abs(z)
        case .greater: z
        case .less: -z
        }
        // Darwin erfc can lose the last representable tail. Combine the two
        // tails before rounding, or compute one directly without halving erfc.
        if distance >= 37.5 {
            return exp(logNormalCDF(-distance) + (alternative == .twoSided ? log(2.0) : 0))
        }
        let p = erfc(distance / sqrt(2))
        return alternative == .twoSided ? p : p / 2
    }

    public static func normalQuantile(_ probability: Double) -> Double {
        let tail = min(probability, 1 - probability)
        if probability == 0.5 { return 0 }
        var lower = 0.0, upper = tail < 1e-32 ? 40.0 : 12.0
        let logTail = tail > 0 && tail < Double.leastNormalMagnitude ? log(tail) : nil
        // A fixed absolute error can move a confidence limit across Double.max.
        // Near the median compare the central area without subtracting it from 1.
        while lower.nextUp < upper {
            let mid = (lower + upper) / 2
            let below: Bool
            if let logTail {
                below = logNormalCDF(-mid) > logTail
            } else if tail > 0.25 {
                below = erf(mid / sqrt(2)) < 1 - 2 * tail
            } else {
                below = erfc(mid / sqrt(2)) > 2 * tail
            }
            if below { lower = mid } else { upper = mid }
        }
        let magnitude = (lower + upper) / 2
        return probability < 0.5 ? -magnitude : magnitude
    }

    static let rangeError = SigmaError.invalid("Значения выходят за числовой диапазон расчёта.")

    static func observations(_ values: [Double?]) throws -> [Double] {
        let actual = values.compactMap { $0 }
        guard actual.allSatisfy(\.isFinite) else { throw rangeError }
        return actual
    }

    // Keep an exact common origin only when all observations are within a factor of two.
    static func origin(minimum: Double, maximum: Double) -> Double {
        if minimum > 0, maximum / 2 <= minimum { return minimum }
        if maximum < 0, minimum / 2 >= maximum { return maximum }
        return 0
    }

    static func center(_ values: [Double]) throws -> Double {
        try sampleCenter(values).mean
    }

    // Compensate before dividing. Centering first can erase a small observation
    // between large readings of opposite signs.
    static func sumParts(_ values: some Sequence<Double>) -> (Double, Double) {
        var sum = 0.0, correction = 0.0
        var remainder = Expansion()
        for value in values {
            let next = sum + value
            guard next.isFinite else { return (next, .nan) }
            let error = abs(sum) >= abs(value) ? (sum - next) + value : (value - next) + sum
            sum = next
            if error == 0 { continue }
            // Even the correction can cancel. Save only the bits it loses.
            let adjusted = correction + error
            let low = abs(correction) >= abs(error)
                ? (correction - adjusted) + error : (error - adjusted) + correction
            if low != 0 { remainder.add(low) }
            correction = adjusted
        }
        if remainder.parts.isEmpty { return (sum, correction) }
        remainder.add(correction)
        remainder.add(sum)
        let high = remainder.parts.reduce(0, +)
        guard high.isFinite else { return (high, .nan) }
        remainder.add(-high)
        return (high, remainder.parts.reduce(0, +))
    }

    // Non-overlapping components in increasing magnitude. The leading
    // component gives the sign even when the rounded totals coincide.
    struct Expansion {
        private(set) var parts: [Double] = []
        var leading: Double { parts.last ?? 0 }

        mutating func add(_ term: Double) {
            var value = term, used = 0
            for i in parts.indices {
                let part = parts[i]
                let high = value + part
                let low = abs(value) >= abs(part) ? (value - high) + part : (part - high) + value
                if low != 0 {
                    parts[used] = low
                    used += 1
                }
                value = high
            }
            parts.removeLast(parts.count - used)
            if value != 0 { parts.append(value) }
        }

        mutating func addProduct(_ x: Double, _ y: Double) {
            let product = x * y
            add((-product).addingProduct(x, y))
            add(product)
        }
    }

    // Keep Σ(x − rounded mean) over its original divisor. Dividing two
    // residuals independently can turn an exact tie into a trend or alarm.
    struct MeanResidual {
        private var sum = Expansion()
        private var large = Expansion()
        private(set) var divisor = 1.0

        init() {}

        init(_ readings: [Double], mean: Double) {
            for x in readings where x != mean {
                add(x)
                add(-mean)
            }
            divisor = Double(readings.count)
        }

        // Reserve headroom for two sample counts without scaling tiny terms.
        mutating func add(_ x: Double, times factor: Double = 1) {
            if abs(x) > 0x1p768 {
                large.addProduct(x * 0x1p-256, factor)
            } else {
                sum.addProduct(x, factor)
            }
        }

        mutating func add(_ other: MeanResidual, times factor: Double) {
            for part in other.sum.parts { sum.addProduct(part, factor) }
            for part in other.large.parts { large.addProduct(part, factor) }
        }

        var leading: Double {
            if large.leading == 0 { return sum.leading }
            // Even two Int-sized counts cannot raise the small part to 2^956.
            if abs(large.leading) > 0x1p700 { return large.leading * 0x1p256 }
            return combined.leading
        }

        // Keep the exponent for sums whose quotient fits but whose total overflows.
        var distance: NormalCapability.Distance {
            if abs(large.leading) > 0x1p700 {
                let (high, low) = Statistics.sumParts(large.parts)
                return (256, high, low + sum.parts.reduce(0, +) * 0x1p-256)
            }
            let (high, low) = Statistics.sumParts(combined.parts)
            return (0, high, low)
        }

        var total: Double {
            if abs(large.leading) > 0x1p700 { return large.parts.reduce(0, +) * 0x1p256 }
            return combined.parts.reduce(0, +)
        }

        // Use only when the unscaled sum is known to fit in Double.
        fileprivate var combined: Expansion {
            var result = sum
            for part in large.parts { result.add(part * 0x1p256) }
            return result
        }
    }

    static func compensatedSum(_ values: [Double]) -> Double {
        let (sum, correction) = sumParts(values)
        let total = sum + correction
        guard !total.isFinite, values.allSatisfy(\.isFinite) else { return total }
        // An intermediate overflow need not imply an unrepresentable result.
        return MeanResidual(values, mean: 0).total
    }

    // At a large offset the mean can round to a sample value. Keep its low part
    // separate until after subtracting the observation or the null hypothesis.
    static func sampleCenter(_ values: [Double]) throws -> (mean: Double, residual: Double) {
        guard !values.isEmpty else { throw SigmaError.invalid("Нет числовых наблюдений.") }
        var (sum, correction) = sumParts(values)
        var scale = 1.0
        if !(sum + correction).isFinite {
            // Reserve enough exponent bits for the entire sum, even when
            // opposite extremes cancel only after a partial sum overflows.
            let bits = Int.bitWidth - values.count.leadingZeroBitCount
            scale = Double(sign: .plus, exponent: bits, significand: 1)
            (sum, correction) = sumParts(values.map { $0 / scale })
            // After large terms cancel the scaled sum can lose subnormals.
            if abs(sum + correction) < Double.leastNormalMagnitude * Double(values.count) {
                (sum, correction) = sumParts(MeanResidual(values, mean: 0).combined.parts)
                scale = 1
            }
        }
        let n = Double(values.count)
        // A correction larger than the running sum can move a tie by an ulp
        // if the two parts are divided before combining them.
        let total = sum + correction
        let low = abs(sum) >= abs(correction) ? (sum - total) + correction : (correction - total) + sum
        let initial = total / n
        let delta = (total.addingProduct(-initial, n) + low) / n
        let mean = initial + delta
        let restored = mean * scale
        guard restored.isFinite else { throw rangeError }
        return (restored, ((initial - mean) + delta) * scale)
    }

    // A representable standard deviation can have a subnormal or infinite square.
    static func sampleDeviation(_ values: [Double], center mean: Double, residual: Double) throws -> Double {
        guard values.count >= 2 else { throw SigmaError.invalid("Нужно не менее двух наблюдений в выборке.") }
        if let variance = try? sampleVariance(values, center: mean, residual: residual), variance.isNormal {
            return sqrt(variance)
        }
        guard let low = values.min(), let high = values.max(), low.isFinite, high.isFinite else { throw rangeError }
        if low == high { return 0 }
        guard let scaled = try PlotStandardization(values, minimum: low, maximum: high),
              scaled.standardDeviation.isFinite, scaled.standardDeviation > 0 else { throw rangeError }
        return scaled.standardDeviation
    }

    // Round the variance to worksheet units only once, after division by df.
    static func reportedVariance(_ values: [Double]) throws -> Double {
        let variance = try sampleMoments(values).summary.variance
        if variance.isNormal || values.allSatisfy({ $0 == values[0] }) { return variance }
        let scaled = try sampleMoments(values.map { $0 * 0x1p511 }).summary.variance
        let result = scaled * Double.leastNormalMagnitude
        guard result > 0 else { throw rangeError }
        return result
    }

    // Accumulate df-weighted squares in units of the largest group deviation.
    struct PooledDeviation {
        private var scale = 0.0
        private var squares = 0.0
        private(set) var df = 0.0

        mutating func add(_ sd: Double, df weight: Double) {
            df += weight
            guard sd > 0 else { return }
            if sd > scale {
                let ratio = scale / sd
                squares = squares * ratio * ratio + weight
                scale = sd
            } else {
                let ratio = sd / scale
                squares += weight * ratio * ratio
            }
        }

        var deviation: Double { scale * sqrt(squares / df) }
    }

    static func sampleVariance(_ values: [Double], center average: Double, residual: Double = 0) throws -> Double {
        guard values.count >= 2 else { throw SigmaError.invalid("Нужно не менее двух наблюдений в выборке.") }
        let df = Double(values.count - 1)
        let sum = values.reduce(0.0) { total, value in
            let delta = (value - average) - residual
            return total.addingProduct(delta, delta)
        }
        if sum.isFinite { return sum / df }
        // The sum of squares can overflow even when its average is representable.
        let scale = sqrt(df)
        let result = values.reduce(0) { $0 + pow((($1 - average) - residual) / scale, 2) }
        guard result.isFinite else { throw rangeError }
        return result
    }

    static func c4(degreesOfFreedom df: Double) -> Double {
        df > 100_000 ? 1 - 1 / (4 * df) + 1 / (32 * df * df)
            : sqrt(2 / df) * exp(lgamma((df + 1) / 2) - lgamma(df / 2))
    }

    // A finite effect in standard errors can span more than Double.max in raw units.
    static func testStatistic(_ estimate: Double, null: Double, residual: Double, se: Double) throws -> Double {
        let statistic = ((estimate - null) + residual) / se
        if statistic.isFinite { return statistic }
        return try NormalCapability.index(NormalCapability.distance(estimate, null, residual), sigma: se, divisor: 1)
    }

    static func confidenceLimit(_ estimate: Double, residual: Double, multiple: Double, se: Double) -> Double {
        let offset = residual + multiple * se
        if offset.isFinite { return estimate + offset }
        // Fuse before rounding when a one-sided margin overflows but its endpoint fits.
        return estimate.addingProduct(multiple, se) + residual
    }

    private static func inference(_ estimate: Double, se: Double, deviation: Double? = nil, df: Double, count: Int, missing: Int,
                                  null: Double, confidence: Double, alternative: Alternative, residual: Double = 0) throws -> TTestResult {
        guard confidence > 0, confidence < 1 else { throw SigmaError.invalid("Уровень доверия должен быть между 0 и 100%.") }
        guard se.isFinite, se > 0 else { throw variationError }
        let statistic = try testStatistic(estimate, null: null, residual: residual, se: se)
        guard df.isFinite else { throw rangeError }
        let alpha = 1 - confidence
        let p: Double
        let lower: Double?
        let upper: Double?
        switch alternative {
        case .twoSided:
            let critical = try StudentT.inverseSurvival(alpha / 2, df: df)
            lower = confidenceLimit(estimate, residual: residual, multiple: -critical, se: se)
            upper = confidenceLimit(estimate, residual: residual, multiple: critical, se: se)
            p = 2 * (try StudentT.survival(abs(statistic), df: df))
        case .less:
            lower = nil
            upper = try confidenceLimit(estimate, residual: residual, multiple: StudentT.inverseSurvival(alpha, df: df), se: se)
            p = try StudentT.survival(-statistic, df: df)
        case .greater:
            lower = try confidenceLimit(estimate, residual: residual, multiple: -StudentT.inverseSurvival(alpha, df: df), se: se)
            upper = nil
            p = try StudentT.survival(statistic, df: df)
        }
        guard (lower?.isFinite ?? true), (upper?.isFinite ?? true), p.isFinite else { throw rangeError }
        return TTestResult(sampleDeviation: deviation, estimate: estimate, standardError: se, statistic: statistic, df: df, p: p,
                           lower: lower, upper: upper, estimationCount: count, missing: missing)
    }
}
