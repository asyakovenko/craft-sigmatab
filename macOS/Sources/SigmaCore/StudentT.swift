import Foundation

enum StudentT {
    private static func centralArea(_ x: Double, df: Double) throws -> Double {
        try regularizedBeta(x * x / (df + x * x), a: 0.5, b: df / 2)
    }

    static func survival(_ x: Double, df: Double) throws -> Double {
        if x == 0 { return 0.5 }
        if df == 1 { return try ContinuousDistribution.cauchy.calculate("CDF", x: -x, first: 0, second: 1, third: 0) }
        // Near zero, df / (df + x²) can round to one before the beta integral.
        if abs(x) <= 1, x * x <= df {
            let area = try centralArea(x, df: df)
            return (1 - copysign(area, x)) / 2
        }
        let ratio = abs(x) / sqrt(df)
        let probability = try regularizedBeta(1 / (1 + ratio * ratio), a: df / 2, b: 0.5) / 2
        return x < 0 ? 1 - probability : probability
    }

    static func inverseSurvival(_ probability: Double, df: Double) throws -> Double {
        if probability == 0.5 { return 0 }
        if df == 1 { return try -ContinuousDistribution.cauchy.calculate("INVCDF", x: probability, first: 0, second: 1, third: 0) }
        let tail = min(probability, 1 - probability)
        var lo = 0.0, hi = 1.0
        while try survival(hi, df: df) > tail {
            lo = hi
            hi *= 2
            guard hi.isFinite else { throw convergenceError }
        }
        for _ in 0..<72 {
            let middle = lo + (hi - lo) / 2
            // Compare the offset from 0.5 directly for probabilities adjacent to the median.
            let below = try tail >= 0.25 && df >= 1
                ? centralArea(middle, df: df) < 1 - 2 * tail
                : survival(middle, df: df) > tail
            if below { lo = middle } else { hi = middle }
        }
        let magnitude = lo + (hi - lo) / 2
        return probability < 0.5 ? magnitude : -magnitude
    }

    static func noncentralTail(_ x: Double, df: Double, delta: Double, upper: Bool) throws -> Double {
        if x == 0 { return erfc((upper ? -delta : delta) / sqrt(2)) / 2 }
        if x < 0 { return try noncentralTail(-x, df: df, delta: -delta, upper: !upper) }
        // Condition on the normal numerator Z + delta. For a positive numerator,
        // T > x exactly when the independent chi-square denominator is below its cutoff.
        let shape = df / 2
        var cuts = (-8...8).map { x * (1 + Double($0) / sqrt(2 * df)) - delta }
        for exponent in -48...5 { cuts.append(x * pow(2.0, Double(exponent)) - delta) }
        let area = try NormalIntegration.integrate(from: -delta, to: .infinity, transitions: cuts) { z in
            let ratio = (z + delta) / x
            let tails = try ChiSquare.gammaTails(shape * ratio * ratio, shape: shape)
            return upper ? tails.lower : tails.upper
        }
        return min(1, area + (upper ? 0 : erfc(delta / sqrt(2)) / 2))
    }

    static func noncentralQuantile(_ p: Double, df: Double, delta: Double) throws -> Double {
        guard p > 0, p < 1 else { return .nan }
        if p == erfc(delta / sqrt(2)) / 2 { return 0 }
        func below(_ x: Double) throws -> Bool {
            if p <= 0.5 { return try noncentralTail(x, df: df, delta: delta, upper: false) < p }
            return try noncentralTail(x, df: df, delta: delta, upper: true) > 1 - p
        }
        var low = -max(1, abs(delta)), high = -low
        while try below(high) {
            low = high
            high *= 2
            guard high.isFinite else { throw convergenceError }
        }
        while try !below(low) {
            high = low
            low *= 2
            guard low.isFinite else { throw convergenceError }
        }
        for _ in 0..<80 {
            let mid = low / 2 + high / 2
            if mid == low || mid == high { break }
            if try below(mid) { low = mid } else { high = mid }
        }
        return low / 2 + high / 2
    }

    private static let convergenceError = SigmaError.invalid("Расчёт распределения Стьюдента не сошёлся.")

    static func logBetaNormalizer(_ a: Double, _ b: Double) -> Double {
        let z = max(a, b), step = min(a, b)
        guard z >= 1_000 else { return lgamma(a + b) - lgamma(a) - lgamma(b) }
        // Subtract Stirling expansions analytically. The next term is at most 1/(1260 z^5).
        func correction(_ x: Double) -> Double { (1.0 / 12 - 1 / (360 * x * x)) / x }
        return step * log(z) + (z + step - 0.5) * log1p(step / z) - step
            + (correction(z + step) - correction(z)) - lgamma(step)
    }

    static func regularizedBeta(_ x: Double, a: Double, b: Double) throws -> Double {
        if x <= 0 { return 0 }
        if x >= 1 { return 1 }
        if let centered = ToleranceFactors.centeredBetaProbability(x, a: a, b: b) { return centered }
        // Evaluate the continued fraction on the numerically favorable side.
        let logScale = logBetaNormalizer(a, b) + a * log(x) + b * log1p(-x)
        let scale = exp(logScale)
        let result: Double
        if x < (a + 1) / (a + b + 2) {
            result = scale * (try fraction(x, a: a, b: b)) / a
        } else {
            result = 1 - scale * (try fraction(1 - x, a: b, b: a)) / b
        }
        guard result.isFinite else { throw convergenceError }
        return min(1, max(0, result))
    }

    private static func fraction(_ x: Double, a: Double, b: Double) throws -> Double {
        let tiny = 1e-300
        func nonzero(_ value: Double) -> Double {
            abs(value) > tiny ? value : (value < 0 ? -tiny : tiny)
        }
        let total = a + b
        var c = 1.0
        var d = 1 / nonzero(1 - total * x / (a + 1))
        var result = d
        for iteration in 1...500 {
            let m = Double(iteration)
            let twice = 2 * m
            let even = m * (b - m) * x / ((a + twice - 1) * (a + twice))
            d = 1 / nonzero(1 + even * d)
            c = nonzero(1 + even / c)
            result *= d * c
            let odd = -(a + m) * (total + m) * x / ((a + twice) * (a + twice + 1))
            d = 1 / nonzero(1 + odd * d)
            c = nonzero(1 + odd / c)
            let ratio = d * c
            result *= ratio
            if abs(ratio - 1) <= 3e-15 { return result }
        }
        throw convergenceError
    }
}
