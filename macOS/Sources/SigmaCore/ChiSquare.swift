import Foundation

enum ChiSquare {
    static func quantile(_ p: Double, df: Double, upperTail: Bool = false) throws -> Double {
        guard p > 0, p < 1, df > 0, df.isFinite else { throw Statistics.rangeError }
        let shape = df / 2
        var lower = 0.0, upper = shape + 10 * sqrt(shape) + 20
        func belowQuantile(_ value: Double) throws -> Bool {
            let tails = try gammaTails(value, shape: shape)
            return upperTail ? tails.upper > p : tails.lower < p
        }
        while try belowQuantile(upper) { upper *= 2 }
        for _ in 0..<65 {
            let mid = lower + (upper - lower) / 2
            if try belowQuantile(mid) { lower = mid }
            else { upper = mid }
        }
        return lower + upper
    }

    static func survival(_ statistic: Double, df: Int) throws -> Double {
        try gammaTails(statistic / 2, shape: Double(df) / 2).upper
    }

    static func lowerIncompleteGamma(_ x: Double, shape: Double) throws -> Double {
        guard x >= 0, shape > 0 else { return .nan }
        if x == 0 { return 0 }
        if x < shape + 1 {
            let series = try lowerSeries(x, shape: shape)
            return exp(shape * log(x) - x + log(series) - log(shape))
        }
        // Above the mean the lower tail is large enough to take its logarithm.
        if shape >= 173 { return .infinity }
        let probability = try gammaTails(x, shape: shape).lower
        return exp(lgamma(shape) + log(probability))
    }

    private static func lowerSeries(_ x: Double, shape: Double) throws -> Double {
        var term = 1.0, sum = term
        for i in 1...10_000 {
            term *= x / (shape + Double(i))
            sum += term
            if term <= 3e-15 * sum { return sum }
        }
        throw SigmaError.invalid("Ряд неполной гамма-функции не сошёлся.")
    }

    static func gammaTails(_ x: Double, shape: Double) throws -> (lower: Double, upper: Double) {
        if x == 0 { return (0, 1) }
        if x == .infinity { return (1, 0) }
        let tolerance = 3e-15

        // The lower gamma series converges rapidly below the mean.
        if x < shape + 1 {
            let sum = try lowerSeries(x, shape: shape)
            let lower = min(1, exp(shape * log(x) - x - lgamma(shape + 1) + log(sum)))
            return (lower, 1 - lower)
        } else {
            // Use the upper gamma continued fraction to preserve small tails.
            let scale = exp(shape * log(x) - x - lgamma(shape))
            let tiny = 1e-300
            var denominator = x + 1 - shape
            var c = 1 / tiny
            var d = 1 / denominator
            var fraction = d
            for i in 1...10_000 {
                let step = Double(i)
                let weight = step * (shape - step)
                denominator += 2
                d = 1 / max(tiny, weight * d + denominator)
                c = max(tiny, denominator + weight / c)
                let ratio = c * d
                fraction *= ratio
                if abs(ratio - 1) <= tolerance {
                    let upper = min(1, scale * fraction)
                    return (1 - upper, upper)
                }
            }
        }
        throw SigmaError.invalid("Расчёт распределения χ² не сошёлся.")
    }
}
