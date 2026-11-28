import Foundation

enum StudentT {
    static func survival(_ x: Double, df: Double) throws -> Double {
        if x == 0 { return 0.5 }
        let ratio = abs(x) / sqrt(df)
        let probability = try regularizedBeta(1 / (1 + ratio * ratio), a: df / 2, b: 0.5) / 2
        return x < 0 ? 1 - probability : probability
    }

    static func inverseSurvival(_ probability: Double, df: Double) throws -> Double {
        if probability == 0.5 { return 0 }
        let tail = min(probability, 1 - probability)
        var lo = 0.0, hi = 1.0
        while try survival(hi, df: df) > tail {
            lo = hi
            hi *= 2
            guard hi.isFinite else { throw convergenceError }
        }
        for _ in 0..<72 {
            let middle = lo + (hi - lo) / 2
            if try survival(middle, df: df) > tail { lo = middle }
            else { hi = middle }
        }
        let magnitude = lo + (hi - lo) / 2
        return probability < 0.5 ? magnitude : -magnitude
    }

    private static let convergenceError = SigmaError.invalid("Расчёт распределения Стьюдента не сошёлся.")

    static func regularizedBeta(_ x: Double, a: Double, b: Double) throws -> Double {
        if x <= 0 { return 0 }
        if x >= 1 { return 1 }
        // Evaluate the continued fraction on the numerically favorable side.
        let logScale = lgamma(a + b) - lgamma(a) - lgamma(b) + a * log(x) + b * log1p(-x)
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
