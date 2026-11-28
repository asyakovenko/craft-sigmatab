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

    static func gammaTails(_ x: Double, shape: Double) throws -> (lower: Double, upper: Double) {
        if x == 0 { return (0, 1) }
        if x == .infinity { return (1, 0) }
        let scale = exp(shape * log(x) - x - lgamma(shape))
        let tolerance = 3e-15

        // The lower gamma series converges rapidly below the mean.
        if x < shape + 1 {
            var term = 1 / shape
            var sum = term
            for i in 1...10_000 {
                term *= x / (shape + Double(i))
                sum += term
                if term <= tolerance * sum {
                    let lower = min(1, scale * sum)
                    return (lower, 1 - lower)
                }
            }
        } else {
            // Use the upper gamma continued fraction to preserve small tails.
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
