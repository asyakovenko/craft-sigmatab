import Foundation

public struct NonnormalProbabilityPlot: Codable, Equatable, Sendable {
    public enum Bound: String, Codable, Sendable { case lower = ">", upper = "<" }

    public struct Point: Codable, Equatable, Identifiable, Sendable {
        public let id: Int
        public let value: Double
        public let score: Double
    }

    public struct Quantile: Codable, Equatable, Identifiable, Sendable {
        public let score: Double
        public let value: Double
        public let lower: Double?
        public let upper: Double?
        public var id: Double { score }
    }

    public let statistic: Double?
    public let pValue: Double?
    public let pBound: Bound?
    public let logOrigin: Double?
    public let points: [Point]
    public let quantiles: [Quantile]
    public let percentiles: [DistributionIdentification.Percentile]?
    public let thresholdFixedForIntervals: Bool?

    func valid(count: Int, pointLimit: Int = 600) -> Bool {
        (statistic.map { $0.isFinite && $0 >= 0 } ?? true)
            && (pValue.map { (0...1).contains($0) && statistic != nil } ?? (pBound == nil))
            && (logOrigin?.isFinite ?? true)
            && (percentiles?.allSatisfy(\.valid) ?? true)
            && (2...pointLimit).contains(points.count) && Set(points.map(\.id)).count == points.count
            && points.allSatisfy { (0..<count).contains($0.id) && $0.value.isFinite && $0.score.isFinite }
            && quantiles.count == 41 && Set(quantiles.map(\.score)).count == quantiles.count
            && quantiles.allSatisfy { point in
                guard point.value.isFinite, point.score.isFinite else { return false }
                if let lower = point.lower, let upper = point.upper {
                    return lower.isFinite && upper.isFinite && lower <= point.value && point.value <= upper
                }
                return point.lower == nil && point.upper == nil
            }
    }

    public static func score(_ p: Double, model: CapabilityDistribution.Fit) throws -> Double {
        guard p > 0, p < 1 else { throw Statistics.rangeError }
        switch model.distribution {
        case .weibull, .shiftedWeibull, .exponential, .shiftedExponential, .smallestExtreme: return smallestExtremeScore(p)
        case .largestExtreme: return largestExtremeScore(p)
        case .lognormal, .shiftedLognormal: return Statistics.normalQuantile(p)
        case .logistic, .loglogistic, .shiftedLoglogistic: return logisticScore(p)
        case .gamma, .shiftedGamma, .foldedNormal:
            return try (model.quantile(p) - (model[.threshold] ?? 0)) / (model[.scale] ?? 1)
        }
    }

    static func smallestExtremeScore(_ probability: Double) -> Double {
        log(-log1p(-probability))
    }

    static func largestExtremeScore(_ probability: Double) -> Double {
        -log(-log(probability))
    }

    static func logisticScore(_ probability: Double) -> Double {
        log(probability) - log1p(-probability)
    }

    static func gammaLogScore(_ probability: Double, shape: Double) throws -> Double {
        log(try CapabilityDistribution.Fit(.gamma, [shape, 1]).quantile(probability))
    }

    static func fit(_ values: [Double], model: CapabilityDistribution.Fit, options: NonnormalCapability.Options,
                    confidence: Double = 0.95, plotIntervals: Bool = true, requestedPercentiles: [Double] = [],
                    gammaLogScale: Bool = false, unadjustedPoints: Bool = false,
                    position: ReliabilityDistributionID.Position = .medianRank, pointLimit: Int = 600,
                    cancellation: () throws -> Void) throws -> Self {
        guard values.count >= 2, pointLimit >= 2 else { throw SigmaError.invalid("Для вероятностного графика нужны два наблюдения.") }
        try cancellation()
        let sorted = values.sorted(), count = sorted.count, n = Double(count)
        let logarithmic: [CapabilityDistribution] = [.weibull, .shiftedWeibull, .exponential, .shiftedExponential,
            .lognormal, .shiftedLognormal, .loglogistic, .shiftedLoglogistic, .shiftedGamma]
        let origin = model[.threshold] ?? 0
        let logOrigin = (gammaLogScale || logarithmic.contains(model.distribution)) && sorted[0] > origin ? origin : nil
        func axisValue(_ x: Double) -> Double {
            if let logOrigin { return log(x - logOrigin) }
            return x
        }
        func probability(_ index: Int) -> Double { position.probability(forIndex: index, count: count) }
        func plotScore(_ probability: Double) throws -> Double {
            if gammaLogScale, let shape = model[.shape] {
                return try gammaLogScore(probability, shape: shape)
            }
            return try score(probability, model: model)
        }
        let plotted = min(pointLimit, count)
        let points = try (0..<plotted).map { i in
            if i.isMultiple(of: 8192) { try cancellation() }
            let row = i * (count - 1) / (plotted - 1)
            let value = unadjustedPoints ? sorted[row] : axisValue(sorted[row])
            return Point(id: row, value: value, score: try plotScore(probability(row)))
        }
        let multiplier = Statistics.normalQuantile((1 + confidence) / 2)
        var information: LikelihoodCovariance?
        var thresholdIsFixed = false
        if plotIntervals || !requestedPercentiles.isEmpty {
            information = try likelihoodCovariance(sorted, model: model, options: options, cancellation: cancellation)
            if information == nil, options.threshold == nil, let threshold = model[.threshold] {
                var conditional = options
                conditional.threshold = threshold
                information = try likelihoodCovariance(sorted, model: model, options: conditional, cancellation: cancellation)
                thresholdIsFixed = information != nil
            }
        }
        func standardError(at p: Double) -> Double? {
            guard let information else { return nil }
            let gradient = information.variations.map { pair -> Double in
                guard let plus = try? pair.plus.quantile(p), let minus = try? pair.minus.quantile(p) else { return .nan }
                return (axisValue(plus) - axisValue(minus)) / (2 * differenceStep)
            }
            guard gradient.allSatisfy(\.isFinite) else { return nil }
            let vector = MixedMatrix(column: gradient)
            let variance = vector.multiply(information.covariance.multiply(vector), transpose: true)[0, 0]
            let error = sqrt(variance)
            return error.isFinite ? error : nil
        }
        let low = min(0.01, probability(0)), high = max(0.99, probability(count - 1))
        let quantiles = try (0...40).map { i in
            let fraction = Double(i) / 40
            let logit = log(low / (1 - low)) * (1 - fraction) + log(high / (1 - high)) * fraction
            let p = 1 / (1 + exp(-logit))
            let y = try plotScore(p)
            let x = try axisValue(model.quantile(p))
            if plotIntervals, let error = standardError(at: p) {
                let margin = error * multiplier, lower = x - margin, upper = x + margin
                if lower.isFinite, upper.isFinite { return Quantile(score: y, value: x, lower: lower, upper: upper) }
            }
            return Quantile(score: y, value: x, lower: nil, upper: nil)
        }
        let percentiles = try requestedPercentiles.map { percent in
            let p = percent / 100
            let value = try model.quantile(p)
            guard value.isFinite else { return DistributionIdentification.Percentile(percent: percent, value: nil) }
            guard let error = standardError(at: p) else { return .init(percent: percent, value: value) }
            let distance = logOrigin.map { value - $0 }
            let margin = multiplier * error
            let lower = distance.map { (logOrigin ?? 0) + $0 * exp(-margin) } ?? value - margin
            let upper = distance.map { (logOrigin ?? 0) + $0 * exp(margin) } ?? value + margin
            let rawError = (distance ?? 1) * error
            return DistributionIdentification.Percentile(percent: percent, value: value,
                standardError: rawError.isFinite ? rawError : nil,
                lower: lower.isFinite && upper.isFinite ? lower : nil,
                upper: lower.isFinite && upper.isFinite ? upper : nil)
        }
        let statistic = try andersonDarling(sorted, model: model, cancellation: cancellation)
        let significance = statistic.flatMap { pValue($0, n: n, model: model, options: options, calibratedAs: model.distribution) }
        let result = Self(statistic: statistic, pValue: significance?.value, pBound: significance?.bound,
                          logOrigin: logOrigin, points: points, quantiles: quantiles,
                          percentiles: percentiles.isEmpty ? nil : percentiles, thresholdFixedForIntervals: thresholdIsFixed ? true : nil)
        guard result.valid(count: count, pointLimit: pointLimit) else { throw Statistics.rangeError }
        return result
    }

    private static func andersonDarling(_ sorted: [Double], model: CapabilityDistribution.Fit,
                                       cancellation: () throws -> Void) throws -> Double? {
        let n = Double(sorted.count)
        var sum = 0.0
        for i in sorted.indices {
            if i.isMultiple(of: 8192) { try cancellation() }
            let tails = try model.tails(sorted[i])
            guard tails.lower > 0, tails.upper > 0 else { return nil }
            let rank = Double(i) + 0.5
            sum += 2 / n * (rank * log(tails.lower) + (n - rank) * log(tails.upper))
        }
        let statistic = max(0, -n - sum)
        return statistic.isFinite ? statistic : nil
    }

    // Three-parameter Weibull critical values by reciprocal shape, from 0 to
    // 0.50 in steps of 0.05. Columns are the increasing AD thresholds.
    private static let shiftedWeibullCriticalValues: [[Double]] = [
        [0.292, 0.395, 0.467, 0.522, 0.617, 0.711, 0.836, 0.931],
        [0.295, 0.399, 0.471, 0.527, 0.623, 0.719, 0.845, 0.941],
        [0.298, 0.403, 0.476, 0.534, 0.631, 0.728, 0.856, 0.954],
        [0.301, 0.408, 0.483, 0.541, 0.640, 0.738, 0.869, 0.969],
        [0.305, 0.414, 0.490, 0.549, 0.650, 0.751, 0.885, 0.986],
        [0.309, 0.421, 0.498, 0.559, 0.662, 0.765, 0.902, 1.007],
        [0.314, 0.429, 0.508, 0.570, 0.676, 0.782, 0.923, 1.030],
        [0.320, 0.438, 0.519, 0.583, 0.692, 0.802, 0.947, 1.057],
        [0.327, 0.448, 0.532, 0.598, 0.711, 0.824, 0.974, 1.089],
        [0.334, 0.469, 0.547, 0.615, 0.732, 0.850, 1.006, 1.125],
        [0.342, 0.472, 0.563, 0.636, 0.757, 0.879, 1.043, 1.167]
    ]

    private static func pValue(_ statistic: Double, n: Double, model: CapabilityDistribution.Fit,
                               options: NonnormalCapability.Options,
                               calibratedAs distribution: CapabilityDistribution) -> (value: Double, bound: Bound?)? {
        guard options.historical == nil, options.fixed == nil else { return nil }
        let table: [Double], adjusted: Double, probabilities: [Double]
        switch distribution {
        case .weibull, .largestExtreme, .smallestExtreme:
            table = [0.474, 0.637, 0.757, 0.877, 1.038]
            probabilities = [0.25, 0.10, 0.05, 0.025, 0.01]
            adjusted = statistic * (1 + 0.2 / sqrt(n))
        case .shiftedWeibull:
            guard options.threshold == nil, let shape = model[.shape], shape > 0 else { return nil }
            let last = shiftedWeibullCriticalValues.count - 1
            let position = min(Double(last), (1 / shape) / 0.05)
            let lower = Int(position)
            let upper = min(last, lower + 1)
            let fraction = position - Double(lower)
            table = zip(shiftedWeibullCriticalValues[lower], shiftedWeibullCriticalValues[upper]).map { a, b in
                a + fraction * (b - a)
            }
            probabilities = [0.50, 0.25, 0.15, 0.10, 0.05, 0.025, 0.01, 0.005]
            adjusted = statistic
        case .gamma:
            guard let shape = model[.shape] else { return nil }
            return gammaSignificance(statistic, count: n, shape: shape, fixed: false)
        case .lognormal:
            let p = NormalProbabilityPlot.andersonDarlingPValue(statistic, count: n)
            return p < 0.005 ? (0.005, .upper) : (p, nil)
        case .logistic, .loglogistic:
            table = [0.426, 0.563, 0.660, 0.769, 0.906, 1.010]
            probabilities = [0.25, 0.10, 0.05, 0.025, 0.01, 0.005]
            adjusted = statistic * (1 + 0.25 / n)
        case .exponential:
            return exponentialSignificance(statistic, count: n)
        case .shiftedExponential:
            guard options.threshold == nil else { return nil }
            return shiftedExponentialSignificance(statistic, count: n)
        default:
            // shortcut: AD is available for every family, add significance where the family-specific calibration is verified.
            return nil
        }
        return significance(adjusted, criticalValues: table, probabilities: probabilities)
    }

    static func historicalSignificance(_ statistic: Double, allKnown: Bool) -> (value: Double, bound: Bound?) {
        if allKnown {
            return significance(statistic, criticalValues: [1.248, 1.610, 1.933, 2.492, 3.070, 3.880, 4.500, 6.000],
                                probabilities: [0.25, 0.15, 0.10, 0.05, 0.025, 0.01, 0.005, 0.001])
        }
        return significance(statistic, criticalValues: [0.644, 0.782, 0.894, 1.087, 1.285, 1.551, 1.756, 1.964],
                            probabilities: [0.25, 0.15, 0.10, 0.05, 0.025, 0.01, 0.005, 0.0025])
    }

    static func conditionalSignificance(_ statistic: Double, model: CapabilityDistribution.Fit,
                                        count: Double, options: NonnormalCapability.Options) -> (value: Double, bound: Bound?)? {
        let distribution = options.threshold == nil ? model.distribution : model.distribution.base
        if options.fixed == nil {
            guard distribution != model.distribution else { return nil }
            return pValue(statistic, n: count, model: model, options: options, calibratedAs: distribution)
        }
        switch distribution {
        case .logistic, .loglogistic:
            return significance(statistic + 0.15 / count, criticalValues: [0.615, 0.857, 1.046, 1.241, 1.505, 1.710],
                                probabilities: [0.25, 0.10, 0.05, 0.025, 0.01, 0.005])
        case .weibull, .largestExtreme, .smallestExtreme:
            return exponentialSignificance(statistic, count: count)
        case .shiftedWeibull:
            return shiftedExponentialSignificance(statistic, count: count)
        case .gamma:
            guard let shape = model[.shape] else { return nil }
            return gammaSignificance(statistic, count: count, shape: shape, fixed: true)
        case .lognormal:
            return historicalSignificance(statistic, allKnown: false)
        default:
            return nil
        }
    }

    private static func shiftedExponentialSignificance(_ statistic: Double, count: Double) -> (value: Double, bound: Bound?) {
        significance(statistic * (1 + 5.4 / count - 11 / (count * count)),
                     criticalValues: [0.736, 0.916, 1.062, 1.321, 1.591, 1.959],
                     probabilities: [0.25, 0.15, 0.10, 0.05, 0.025, 0.01])
    }

    // The last row in each table is used for shapes above 20.
    private static let gammaShapes: [Double] = [1, 2, 3, 4, 5, 6, 8, 10, 12, 15, 20]
    private static let gammaEstimatedShapeCriticalValues: [[Double]] = [
        [0.486, 0.657, 0.786, 0.917, 1.092, 1.227],
        [0.477, 0.643, 0.768, 0.894, 1.062, 1.190],
        [0.475, 0.639, 0.762, 0.886, 1.052, 1.178],
        [0.473, 0.637, 0.759, 0.883, 1.048, 1.173],
        [0.472, 0.635, 0.758, 0.881, 1.045, 1.170],
        [0.472, 0.635, 0.757, 0.880, 1.043, 1.168],
        [0.471, 0.634, 0.755, 0.878, 1.041, 1.165],
        [0.471, 0.633, 0.754, 0.877, 1.040, 1.164],
        [0.471, 0.633, 0.754, 0.876, 1.039, 1.163],
        [0.470, 0.632, 0.754, 0.876, 1.038, 1.162],
        [0.470, 0.632, 0.753, 0.875, 1.037, 1.161],
        [0.470, 0.631, 0.752, 0.873, 1.035, 1.159]
    ]
    private static let gammaFixedShapeCriticalValues: [[Double]] = [
        [1.062, 1.321, 1.591, 1.959],
        [0.989, 1.213, 1.441, 1.751],
        [0.959, 1.172, 1.389, 1.683],
        [0.944, 1.151, 1.362, 1.648],
        [0.935, 1.139, 1.346, 1.627],
        [0.928, 1.130, 1.335, 1.612],
        [0.919, 1.120, 1.322, 1.595],
        [0.915, 1.113, 1.314, 1.583],
        [0.911, 1.110, 1.310, 1.578],
        [0.908, 1.106, 1.304, 1.570],
        [0.905, 1.101, 1.298, 1.562],
        [0.893, 1.087, 1.281, 1.551]
    ]

    private static func gammaSignificance(_ statistic: Double, count: Double, shape: Double,
                                          fixed: Bool) -> (value: Double, bound: Bound?) {
        let table = fixed ? gammaFixedShapeCriticalValues : gammaEstimatedShapeCriticalValues
        let probabilities = fixed ? [0.10, 0.05, 0.025, 0.01] : [0.25, 0.10, 0.05, 0.025, 0.01, 0.005]
        var adjusted = statistic
        if fixed {
            adjusted = shape < 2 ? statistic * (1 + 0.6 / count) : statistic + (0.2 + 0.3 / shape) / count
        }
        let upper = gammaShapes.firstIndex(where: { shape <= $0 }) ?? gammaShapes.count
        if upper == 0 || upper == gammaShapes.count {
            return significance(adjusted, criticalValues: table[upper], probabilities: probabilities)
        }
        let lower = upper - 1
        let fraction = (shape - gammaShapes[lower]) / (gammaShapes[upper] - gammaShapes[lower])
        let cutoffs = zip(table[lower], table[upper]).map { a, b in a + fraction * (b - a) }
        return significance(adjusted, criticalValues: cutoffs, probabilities: probabilities)
    }

    private static func exponentialSignificance(_ statistic: Double, count: Double) -> (value: Double, bound: Bound?) {
        let a = statistic * (1 + 0.6 / count)
        let p: Double
        switch a {
        case ...0.260: p = -expm1(-12.2204 + 67.459 * a - 110.3 * a * a)
        case ...0.510: p = -expm1(-6.1327 + 20.218 * a - 18.663 * a * a)
        case ...0.950: p = exp(0.9209 - 3.353 * a + 0.3 * a * a)
        case ...10.03: p = exp(0.731 - 3.009 * a + 0.15 * a * a)
        default: p = 0
        }
        return p < 0.0025 ? (0.0025, .upper) : (min(1, p), nil)
    }

    private static func significance(_ adjusted: Double, criticalValues table: [Double],
                                     probabilities: [Double]) -> (value: Double, bound: Bound?) {
        guard let upper = table.firstIndex(where: { adjusted <= $0 }) else { return (probabilities[table.count - 1], .upper) }
        if adjusted == table[upper] { return (probabilities[upper], nil) }
        guard upper > 0 else { return (probabilities[0], .lower) }
        let fraction = (adjusted - table[upper - 1]) / (table[upper] - table[upper - 1])
        return (probabilities[upper - 1] + fraction * (probabilities[upper] - probabilities[upper - 1]), nil)
    }

    private static let differenceStep = 0.0001
    private struct LikelihoodCovariance {
        struct Variation {
            let plus: CapabilityDistribution.Fit
            let minus: CapabilityDistribution.Fit
        }
        let covariance: MixedMatrix
        let variations: [Variation]
    }

    private static func likelihoodCovariance(_ values: [Double], model: CapabilityDistribution.Fit,
                                             options: NonnormalCapability.Options,
                                             cancellation: () throws -> Void) throws -> LikelihoodCovariance? {
        let parameters = model.distribution.parameters
        let free = parameters.indices.filter { index in
            let parameter = parameters[index]
            return options.historical == nil && !(options.fixed != nil && parameter == model.distribution.adjustedParameter)
                && !(options.threshold != nil && parameter == .threshold)
        }
        guard !free.isEmpty, let scale = model[.scale] else { return nil }
        let base = parameters.compactMap { model[$0] }
        func modelAt(_ first: Int, _ a: Double, _ second: Int? = nil, _ b: Double = 0) -> CapabilityDistribution.Fit {
            var values = base
            func change(_ index: Int, _ direction: Double) {
                let parameter = parameters[index], shift = direction * differenceStep
                if parameter == .scale || parameter == .shape { values[index] *= exp(shift) }
                else { values[index] += scale * shift }
            }
            change(first, a)
            if let second { change(second, b) }
            return CapabilityDistribution.Fit(model.distribution, values)
        }
        func loss(_ candidate: CapabilityDistribution.Fit) throws -> Double {
            guard candidate.valid else { return .infinity }
            var sum = 0.0
            for (index, value) in values.enumerated() {
                if index.isMultiple(of: 8192) { try cancellation() }
                sum -= candidate.logDensity(value)
            }
            return sum
        }
        let minimum = try loss(model), stepSquared = differenceStep * differenceStep
        let variations = free.map { LikelihoodCovariance.Variation(plus: modelAt($0, 1), minus: modelAt($0, -1)) }
        var information = MixedMatrix(rows: free.count, columns: free.count)
        for (i, row) in free.enumerated() {
            information[i, i] = try (loss(variations[i].plus) + loss(variations[i].minus) - 2 * minimum) / stepSquared
            for j in 0..<i {
                let column = free[j]
                let same = try loss(modelAt(row, 1, column, 1)) + loss(modelAt(row, -1, column, -1))
                let opposite = try loss(modelAt(row, 1, column, -1)) + loss(modelAt(row, -1, column, 1))
                information[i, j] = (same - opposite) / (4 * stepSquared)
                information[j, i] = information[i, j]
            }
        }
        guard information.values.allSatisfy(\.isFinite), let inverse = information.inversePositiveDefinite() else { return nil }
        return LikelihoodCovariance(covariance: inverse.matrix, variations: variations)
    }
}
