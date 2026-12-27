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
        func quartile(_ probability: Double) -> Double {
            let index = max(0, min(Double(sorted.count - 1), Double(sorted.count + 1) * probability - 1))
            let lower = Int(index), fraction = index - Double(lower)
            return sorted[lower] * (1 - fraction) + sorted[min(lower + 1, sorted.count - 1)] * fraction
        }
        let lower = quartile(0.25), upper = quartile(0.75)
        let step = 1.5 * (upper - lower)
        let start = sorted.firstIndex { $0 >= lower - step } ?? 0
        let end = sorted.lastIndex { $0 <= upper + step } ?? sorted.count - 1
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
    var sampleSummaries: [(count: Int, mean: Double, variance: Double)] = []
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
        let (average, residual) = try sampleCenter(valid)
        let deviation = n > 1 ? sqrt(try sampleVariance(valid, center: average, residual: residual)) : nil
        let midpoint = sorted[(n - 1) / 2] / 2 + sorted[n / 2] / 2
        return Summary(count: n, missing: data.count - n, mean: average, stdev: deviation,
                       lowerQuartile: empiricalPercentile(0.25, in: sorted), median: midpoint,
                       upperQuartile: empiricalPercentile(0.75, in: sorted), min: first, max: last)
    }

    public static func oneSample(_ data: [Double?], null: Double, confidence: Double = 0.95,
                                 alternative: Alternative = .twoSided) throws -> TTestResult {
        let valid = try observations(data)
        let (average, residual) = try sampleCenter(valid)
        let varEstimate = try sampleVariance(valid, center: average, residual: residual)
        return try inference(average, se: sqrt(varEstimate / Double(valid.count)), deviation: sqrt(varEstimate),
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
            return try sampleMoments(values).summary
        }
        return (result, differences)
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
        let x = try sampleMoments(a), y = try sampleMoments(b)
        return try twoSample(x.summary, y.summary, correction: x.residual - y.residual,
                             missing: first.count + second.count - a.count - b.count,
                             null: null, equalVariance: equalVariance, confidence: confidence, alternative: alternative)
    }

    static func twoSample(_ first: (count: Int, mean: Double, stdev: Double),
                          _ second: (count: Int, mean: Double, stdev: Double), null: Double,
                          equalVariance: Bool, confidence: Double, alternative: Alternative) throws -> TTestResult {
        try twoSample((first.count, first.mean, pow(first.stdev, 2)),
                      (second.count, second.mean, pow(second.stdev, 2)), missing: 0,
                      null: null, equalVariance: equalVariance, confidence: confidence, alternative: alternative)
    }

    private static func twoSample(_ first: (count: Int, mean: Double, variance: Double),
                                  _ second: (count: Int, mean: Double, variance: Double),
                                  correction: Double = 0, missing: Int,
                                  null: Double, equalVariance: Bool, confidence: Double,
                                  alternative: Alternative) throws -> TTestResult {
        let (count, overflow) = first.count.addingReportingOverflow(second.count)
        guard !overflow, first.variance.isFinite, second.variance.isFinite else { throw rangeError }
        let nA = Double(first.count), nB = Double(second.count)
        let varA = first.variance, varB = second.variance
        let df: Double
        let se: Double
        if equalVariance {
            df = nA + nB - 2
            let pooled = ((nA - 1) / df) * varA + ((nB - 1) / df) * varB
            se = sqrt(pooled * (1 / nA + 1 / nB))
        } else {
            let wA = varA / nA, wB = varB / nB
            let total = wA + wB
            guard total.isFinite, total > 0 else { throw variationError }
            se = sqrt(total)
            df = 1 / (pow(wA / total, 2) / (nA - 1) + pow(wB / total, 2) / (nB - 1))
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
        guard lower.isFinite, upper.isFinite, (upper - lower).isFinite, upper > lower else {
            throw SigmaError.invalid("Нижняя граница спецификации должна быть меньше верхней.")
        }
        let valid = try observations(data)
        let (sample, residual) = try sampleMoments(valid)
        let average = sample.mean
        let overall = sqrt(sample.variance)
        var sumSquares = 0.0
        var df = 0.0
        for start in stride(from: 0, to: data.count, by: subgroup) {
            let values = data[start..<start + subgroup].compactMap { $0 }
            guard values.count > 1 else { continue }
            let groupDF = Double(values.count - 1)
            sumSquares += try sampleMoments(values).summary.variance * groupDF
            df += groupDF
        }
        guard df > 0 else { throw variationError }
        let within = sqrt(sumSquares / df) / c4(degreesOfFreedom: df)
        guard overall > 0, within > 0, within.isFinite else { throw variationError }
        let spread = (upper - lower) / 6
        let edge = min((average - lower) + residual, (upper - average) - residual) / 3
        let cp = spread / within, cpk = edge / within, pp = spread / overall, ppk = edge / overall
        guard [cp, cpk, pp, ppk].allSatisfy(\.isFinite) else { throw rangeError }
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

    private static func boundedHistogramBoundary(_ value: Double, _ boundary: Double, width: Double,
                                                 matching: (Double, Double) -> Bool) -> Bool {
        abs(value - boundary) <= width * 1e-6 && matching(value, boundary)
    }

    private static let variationError = SigmaError.invalid("Для расчёта требуется ненулевая выборочная вариация.")
    static func fSurvival(_ statistic: Double, numeratorDF: Double, denominatorDF: Double) throws -> Double {
        try ContinuousDistribution.fisher.calculate("SF", x: statistic, first: numeratorDF, second: denominatorDF, third: 0)
    }

    public static func normalQuantile(_ probability: Double) -> Double {
        let tail = min(probability, 1 - probability)
        if probability == 0.5 { return 0 }
        var lower = 0.0, upper = tail < 1e-32 ? 40.0 : 12.0
        for _ in 0..<48 {
            let mid = (lower + upper) / 2
            if erfc(mid / sqrt(2)) / 2 > tail { lower = mid } else { upper = mid }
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
        guard let anchor = values.first else { throw SigmaError.invalid("Нет числовых наблюдений.") }
        let n = Double(values.count)
        let average = anchor + values.reduce(0) { $0 + ($1 - anchor) / n }
        guard average.isFinite else { throw rangeError }
        return average
    }

    // Compensate before dividing. Centering first can erase a small observation
    // between large readings of opposite signs.
    private static func sumParts(_ values: [Double]) -> (Double, Double) {
        var sum = 0.0, correction = 0.0
        for value in values {
            let next = sum + value
            correction += abs(sum) >= abs(value) ? (sum - next) + value : (value - next) + sum
            sum = next
        }
        return (sum, correction)
    }

    static func compensatedSum(_ values: [Double]) -> Double {
        let (sum, correction) = sumParts(values)
        return sum + correction
    }

    // At a large offset the mean can round to a sample value. Keep its low part
    // separate until after subtracting the observation or the null hypothesis.
    static func sampleCenter(_ values: [Double]) throws -> (mean: Double, residual: Double) {
        guard !values.isEmpty else { throw SigmaError.invalid("Нет числовых наблюдений.") }
        let (sum, correction) = sumParts(values)
        guard (sum + correction).isFinite else { return (try center(values), 0) }
        let n = Double(values.count)
        let initial = sum / n
        let delta = (sum.addingProduct(-initial, n) + correction) / n
        let mean = initial + delta
        guard mean.isFinite else { throw rangeError }
        return (mean, (initial - mean) + delta)
    }

    static func sampleVariance(_ values: [Double], center average: Double, residual: Double = 0) throws -> Double {
        guard values.count >= 2 else { throw SigmaError.invalid("Нужно не менее двух наблюдений в выборке.") }
        let scale = sqrt(Double(values.count - 1))
        let result = values.reduce(0) { $0 + pow((($1 - average) - residual) / scale, 2) }
        guard result.isFinite else { throw rangeError }
        return result
    }

    static func c4(degreesOfFreedom df: Double) -> Double {
        df > 100_000 ? 1 - 1 / (4 * df) + 1 / (32 * df * df)
            : sqrt(2 / df) * exp(lgamma((df + 1) / 2) - lgamma(df / 2))
    }

    private static func inference(_ estimate: Double, se: Double, deviation: Double? = nil, df: Double, count: Int, missing: Int,
                                  null: Double, confidence: Double, alternative: Alternative, residual: Double = 0) throws -> TTestResult {
        guard confidence > 0, confidence < 1 else { throw SigmaError.invalid("Уровень доверия должен быть между 0 и 100%.") }
        guard se.isFinite, se > 0 else { throw variationError }
        let statistic = ((estimate - null) + residual) / se
        guard statistic.isFinite, df.isFinite else { throw rangeError }
        let alpha = 1 - confidence
        let p: Double
        let lower: Double?
        let upper: Double?
        switch alternative {
        case .twoSided:
            let margin = try StudentT.inverseSurvival(alpha / 2, df: df) * se
            lower = estimate + (residual - margin)
            upper = estimate + (residual + margin)
            p = 2 * (try StudentT.survival(abs(statistic), df: df))
        case .less:
            lower = nil
            upper = estimate + (residual + (try StudentT.inverseSurvival(alpha, df: df)) * se)
            p = try StudentT.survival(-statistic, df: df)
        case .greater:
            lower = estimate + (residual - (try StudentT.inverseSurvival(alpha, df: df)) * se)
            upper = nil
            p = try StudentT.survival(statistic, df: df)
        }
        guard (lower?.isFinite ?? true), (upper?.isFinite ?? true), p.isFinite else { throw rangeError }
        return TTestResult(sampleDeviation: deviation, estimate: estimate, standardError: se, statistic: statistic, df: df, p: p,
                           lower: lower, upper: upper, estimationCount: count, missing: missing)
    }
}
