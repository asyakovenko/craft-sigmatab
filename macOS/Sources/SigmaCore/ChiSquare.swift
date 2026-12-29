import Foundation

enum ChiSquare {
    static func quantile(_ p: Double, df: Double, upperTail: Bool = false) throws -> Double {
        guard p > 0, p < 1, df > 0, df.isFinite else { throw Statistics.rangeError }
        // Compare the smaller tail directly, even when p is the last Double below 1.
        if p > 0.5 { return try quantile(1 - p, df: df, upperTail: !upperTail) }
        let shape = df / 2
        if df >= 2_000_000 {
            // Avoid repeated inversion at large degrees of freedom.
            // Inverse expansion, Nemes & Olde Daalhuis, arXiv:1803.07841, Thm 1.3, Table 2.
            let z = upperTail ? -Statistics.normalQuantile(p) : Statistics.normalQuantile(p)
            let t = z * z, root = sqrt(shape)
            let d0 = (t - 1) / 3
            let d1 = z * (t - 7) / 36
            let d2 = (16 - t * (7 + 3 * t)) / 810
            let d3 = z * (t * (9 * t + 256) - 433) / 38880
            return df + 2 * (root * z + d0 + (d1 + (d2 + d3 / root) / root) / root)
        }
        var lower = 0.0, upper = shape + 10 * sqrt(shape) + 20
        func belowQuantile(_ value: Double) throws -> Bool {
            let tails = try rawGammaTails(value, shape: shape)
            return upperTail ? tails.upper > p : tails.lower < p
        }
        while try belowQuantile(upper) { upper *= 2 }
        // A fixed number of halvings loses small positive lower quantiles.
        while lower.nextUp < upper {
            let mid = lower + (upper - lower) / 2
            if try belowQuantile(mid) { lower = mid }
            else { upper = mid }
        }
        return lower + upper
    }

    static func noncentralProbability(_ x: Double, df: Double, lambda: Double, upperTail: Bool = false) throws -> Double {
        if x <= 0 { return upperTail ? 1 : 0 }
        return try poissonMixture(mean: lambda / 2) { k in
            let tails = try gammaTails(x / 2, shape: df / 2 + Double(k))
            return upperTail ? tails.upper : tails.lower
        }
    }

    static func poissonMixture(mean: Double, component: (Int) throws -> Double) throws -> Double {
        guard let mode = Int(exactly: floor(mean)) else { throw Statistics.rangeError }
        if mean == 0 { return try component(0) }
        // Relative Poisson weights avoid underflow at the origin for large noncentrality.
        var probability = try component(mode), weightSum = 1.0
        for direction in [-1, 1] {
            var k = mode, weight = 1.0
            var converged = false
            for _ in 0..<100_000 {
                if direction < 0 && k == 0 { converged = true; break }
                let ratio = direction < 0 ? Double(k) / mean : mean / (Double(k) + 1)
                // Ratios decrease away from the mode, so this bounds all remaining weight.
                if ratio < 1, weight * ratio <= 2e-16 * probability * (1 - ratio) { converged = true; break }
                k += direction
                weight *= ratio
                probability += weight * (try component(k))
                weightSum += weight
            }
            guard converged else { throw Statistics.rangeError }
        }
        return min(1, probability / weightSum)
    }

    static func noncentralQuantile(_ p: Double, df: Double, lambda: Double) throws -> Double {
        try positiveQuantile(p, initialBound: df + lambda) { x, upper in
            try noncentralProbability(x, df: df, lambda: lambda, upperTail: upper)
        }
    }

    static func positiveQuantile(_ p: Double, initialBound: Double, tail: (Double, Bool) throws -> Double) throws -> Double {
        guard (0...1).contains(p) else { return .nan }
        if p == 0 { return 0 }
        if p == 1 { return .infinity }
        func below(_ x: Double) throws -> Bool {
            if p <= 0.5 { return try tail(x, false) < p }
            return try tail(x, true) > 1 - p
        }
        var bound = max(1, initialBound)
        while try below(bound) { bound *= 2 }
        var low: UInt64 = 0, high = bound.bitPattern
        while high - low > 1 {
            let middle = low + (high - low) / 2
            if try below(Double(bitPattern: middle)) { low = middle } else { high = middle }
        }
        return Double(bitPattern: high)
    }

    static func survival(_ statistic: Double, df: Int) throws -> Double {
        try gammaTails(statistic / 2, shape: Double(df) / 2).upper
    }

    static func lowerIncompleteGamma(_ x: Double, shape: Double) throws -> Double {
        guard x >= 0, shape > 0 else { return .nan }
        if x == 0 { return 0 }
        // Already overflows on [0,2]: integral ≥ exp(-2) * 2^shape / shape.
        if shape >= 2_000, x >= 2 { return .infinity }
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

    // DLMF 8.12.1–2: u²/2 = d - log(1+d), d = x/a - 1, sign(u) = sign(d).
    // With t = u√a the gamma density is proportional to exp(-t²/2) g(u),
    // where g = u/d. Its Taylor coefficients follow from u g' = g - g³ - u g².
    private static let gammaJacobian: [Double] = [
        1, -1.0 / 3, 1.0 / 12, -2.0 / 135, 1.0 / 864, 1.0 / 2835,
        -139.0 / 777600, 1.0 / 25515, -571.0 / 261273600, -281.0 / 151559100,
        163879.0 / 197522841600, -5221.0 / 29554024500, 5246819.0 / 782190452736000
    ]

    private static func largeGammaTails(_ x: Double, shape: Double) -> (lower: Double, upper: Double) {
        let root = sqrt(shape), k = (x - shape) / root
        // At shape ≥ 10⁴ these tails are below the smallest positive Double.
        if k > 50 { return (1, 0) }
        if k < -40 { return (0, 1) }
        let d = (x - shape) / shape
        let z: Double
        if abs(d) < 0.15 {
            var factor = 0.0
            for j in stride(from: 22, through: 2, by: -1) {
                factor = (2 / Double(j)).addingProduct(-d, factor)
            }
            z = abs(k) * sqrt(factor)
        } else {
            z = sqrt(2 * shape * (d - log1p(d)))
        }

        // Integrate the nearer tail directly by the normal moment recurrence.
        // Divide by the same expansion integrated over the whole real line.
        let unit = (k < 0 ? -1.0 : 1.0) / root
        // Round into the subnormal range only after combining the terms.
        let shift = z >= 35 ? 512 * log(2.0) : 0
        var even = shift == 0 ? erfc(z / sqrt(2)) / 2 : exp(Statistics.logNormalCDF(-z) + shift)
        var odd = exp(-z * z / 2 + shift) / sqrt(2 * Double.pi)
        var boundary = odd, whole = 1.0, scale = unit, norm = 1.0
        var tail = even + odd * scale * gammaJacobian[1]
        for j in 2..<gammaJacobian.count {
            boundary *= z
            scale *= unit
            let factor = Double(j - 1)
            let term = gammaJacobian[j] * scale
            if j.isMultiple(of: 2) {
                even = factor * even + boundary
                whole *= factor
                tail += term * even
                norm += term * whole
            } else {
                odd = factor * odd + boundary
                tail += term * odd
            }
        }
        let p = tail / norm * (shift == 0 ? 1 : 0x1p-512)
        return k < 0 ? (p, 1 - p) : (1 - p, p)
    }

    // The erfc result and the transformed distance can each lose the
    // deciding bit at 5%. Re-evaluate the same near-tail integral in Decimal.
    private static func largeGammaDecision(_ x: Decimal, shape: Double, alpha: Decimal) throws -> Double {
        func root(_ v: Decimal) -> Decimal {
            let start = EqualVariances.decimal(sqrt(NSDecimalNumber(decimal: v).doubleValue))
            return (start + v / start) / 2
        }
        let a = EqualVariances.decimal(shape), d = (x - a) / a
        var factor = Decimal(0)
        for j in stride(from: 22, through: 2, by: -1) { factor = 2 / Decimal(j) - d * factor }
        let square = a * d * d * factor
        let z = root(square), unit = (d < 0 ? -1 : 1) / root(a)
        let density = EqualVariances.exponential(-square / 2) / root(2 * EqualVariances.pi)
        // Divide the central normal integral by its endpoint density.
        var series = Decimal(1)
        for j in stride(from: 75, through: 3, by: -2) { series = 1 + series * square / Decimal(j) }
        var even = Decimal(0), odd = Decimal(1), power = Decimal(1), whole = Decimal(1)
        var scale = unit, correction = -unit / 3, norm = Decimal(1)
        for j in 2..<gammaJacobian.count {
            power *= z
            scale *= unit
            if abs(scale) < Decimal(sign: .plus, exponent: -26, significand: 1) { break }
            let term = EqualVariances.decimal(gammaJacobian[j]) * scale
            if j.isMultiple(of: 2) {
                even = Decimal(j - 1) * even + power
                whole *= Decimal(j - 1)
                norm += term * whole
                correction += term * even
            } else {
                odd = Decimal(j - 1) * odd + power
                correction += term * odd
            }
        }
        let tail = Decimal(1) / 2 - density * (z * series - correction / norm)
        return try EqualVariances.probability(tail, alpha: alpha)
    }

    static func gammaTails(_ x: Double, shape: Double, statistic: Decimal? = nil) throws -> (lower: Double, upper: Double) {
        // Resolve strict one- and two-sided decisions at 5%.
        // Reuse the decimal recurrence also used for unrounded Bartlett tests.
        let pair = try rawGammaTails(x, shape: shape)
        let tail = min(pair.lower, pair.upper)
        let level = tail < 0.0375 ? 0.025 : 0.05
        guard abs(tail - level) <= (shape >= 10_000 && statistic == nil ? 1e-13 : 5e-10) else { return pair }
        let alpha = Decimal(1) / (level == 0.05 ? 20 : 40)
        if shape >= 10_000 {
            let p = try largeGammaDecision(statistic.map { $0 / 2 } ?? EqualVariances.decimal(x), shape: shape, alpha: alpha)
            return x < shape ? (p, 1 - p) : (1 - p, p)
        }
        if let df = Int(exactly: 2 * shape), df > 0 {
            let lower = pair.lower < pair.upper
            let p = try EqualVariances.chiSquareBoundary(statistic ?? EqualVariances.decimal(2 * x), degrees: df,
                alpha: alpha, lowerTail: lower, cancellation: {})
            return lower ? (p, 1 - p) : (1 - p, p)
        }
        return pair
    }

    private static func rawGammaTails(_ x: Double, shape: Double) throws -> (lower: Double, upper: Double) {
        if shape >= 10_000, shape.isFinite, x.isFinite, x > 0 {
            return largeGammaTails(x, shape: shape)
        }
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
