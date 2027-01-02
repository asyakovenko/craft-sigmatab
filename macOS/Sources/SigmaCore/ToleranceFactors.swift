import Foundation

enum ToleranceFactors {
    // Nodes and weights on [-1, 1]. The normal two-sided method uses 36 nodes.
    private static let quadrature: [(node: Double, weight: Double)] = (1...36).map { index in
        let degree = 36
        var x = cos(.pi * (Double(index) - 0.25) / (Double(degree) + 0.5))
        var derivative = 0.0
        for _ in 0..<12 {
            var previous = 1.0, current = x
            for order in 2...degree {
                let n = Double(order)
                (previous, current) = (current, ((2 * n - 1) * x * current - (n - 1) * previous) / n)
            }
            derivative = Double(degree) * (previous - x * current) / (1 - x * x)
            let correction = current / derivative
            x -= correction
            if abs(correction) < 2e-16 { break }
        }
        return (x, 2 / ((1 - x * x) * derivative * derivative))
    }

    static func nodes(_ lower: Double, _ upper: Double) -> [(Double, Double)] {
        let radius = (upper - lower) / 2, midpoint = lower + radius
        return quadrature.map { (midpoint + radius * $0.node, radius * $0.weight) }
    }

    private static func logOnePlusMinus(_ x: Double) -> Double {
        abs(x) < 0.001 ? x * x * (-0.5 + x * (1 / 3.0 + x * (-0.25 + x / 5))) : log1p(x) - x
    }

    private static func integral(_ lower: Double, _ upper: Double, _ f: (Double) -> Double) -> Double {
        nodes(lower, upper).reduce(0) { $0 + $1.1 * f($1.0) }
    }

    static func betaProbability(_ x: Double, a: Int, b: Int) throws -> Double {
        try betaProbability(x, a: Double(a), b: Double(b))
    }

    static func betaProbability(_ x: Double, a: Double, b: Double) throws -> Double {
        if x <= 0 { return 0 }
        if x >= 1 { return 1 }
        if a == 1 { return -expm1(b * log1p(-x)) }
        if b == 1 { return exp(a * log(x)) }
        return try StudentT.regularizedBeta(x, a: a, b: b)
    }

    static func centeredBetaProbability(_ x: Double, a: Double, b: Double) -> Double? {
        guard a + b >= 100_000, min(a, b) >= 2048 else { return nil }
        // Integrate the density relative to its mode to avoid subtracting large log-gammas.
        let left = a - 1, right = b - 1, total = left + right
        let mode = left / total, complement = right / total
        let scale = sqrt(mode * complement / total)
        let z = (x - mode) / scale
        // Outside the central region the continued fraction converges and preserves small tails.
        guard abs(z) <= 8 else { return nil }
        func density(_ t: Double) -> Double {
            exp(left * logOnePlusMinus(t * scale / mode) + right * logOnePlusMinus(-t * scale / complement))
        }
        let normalizer = integral(-12, 0, density) + integral(0, 12, density)
        return z < 0 ? integral(-12, z, density) / normalizer : 1 - integral(z, 12, density) / normalizer
    }

    // Survival of a large-shape unit-scale gamma at shape + z * sqrt(shape).
    static func centeredGammaTail(shape: Double) -> (Double) -> Double {
        let scale = sqrt(shape)
        func density(_ x: Double) -> Double {
            let u = x / scale
            return exp(shape * logOnePlusMinus(u) - log1p(u))
        }
        let total = integral(-12, 0, density) + integral(0, 12, density)
        return { z in
            if z >= 12 { return 0 }
            if z <= -12 { return 1 }
            return z < 0 ? 1 - integral(-12, z, density) / total : integral(z, 12, density) / total
        }
    }

    // The predicate changes from false to true within the bracket.
    private static func bisect(_ lower: Double, _ upper: Double,
                               _ upperSide: (Double) throws -> Bool) rethrows -> Double {
        var low = lower, high = upper
        for _ in 0..<56 {
            let mid = low + (high - low) / 2
            if try upperSide(mid) { high = mid } else { low = mid }
        }
        return low + (high - low) / 2
    }

    static func normal(count: Int, coverage: Double, confidence: Double, both: Bool) throws -> Double {
        let probability = normalCoverageProbability(count: count, coverage: coverage, both: both)
        var low = both ? 0 : -1.0, high = 1.0
        while !both, try probability(low) > confidence {
            low *= 2
            guard low.isFinite else { throw Statistics.rangeError }
        }
        while try probability(high) < confidence {
            high *= 2
            guard high.isFinite else { throw Statistics.rangeError }
        }
        return try bisect(low, high) { try probability($0) >= confidence }
    }

    static func normalCoverageProbability(count: Int, coverage: Double, both: Bool) -> (Double) throws -> Double {
        let n = Double(count), df = n - 1
        let rootTwo = sqrt(2.0)
        if both {
            let zeroShift = Statistics.normalQuantile((1 + coverage) / 2)
            let evaluation = nodes(0, 9).map { z, weight in
                let shift = z / sqrt(n)
                let width = bisect(zeroShift, zeroShift + shift) { width in
                    (erf((width - shift) / rootTwo) + erf((width + shift) / rootTwo)) / 2 >= coverage
                }
                return (width * width, weight * exp(-z * z / 2) * sqrt(2 / .pi))
            }
            // At high degrees of freedom integrate in centered gamma coordinates.
            // This keeps the quadrature on the scale of the distribution's width.
            if count >= 1_000_000 {
                let shape = df / 2, scale = sqrt(shape)
                let tail = centeredGammaTail(shape: shape)
                return { k in
                    guard k > 0 else { return 0 }
                    return evaluation.reduce(0) { sum, point in
                        let x = scale * (point.0 / (k * k) - 1)
                        return sum + point.1 * tail(x)
                    }
                }
            }
            return { k in
                guard k > 0 else { return 0 }
                return try evaluation.reduce(0) { sum, point in
                    sum + point.1 * (try ChiSquare.survival(df * point.0 / (k * k), df: count - 1))
                }
            }
        }

        return normalChiMixtureCDF(count: count, delta: Statistics.normalQuantile(coverage) * sqrt(n))
    }

    // CDF by conditioning on the sample standard deviation in a normal sample.
    static func normalChiMixtureCDF(count: Int, delta: Double) -> (Double) -> Double {
        let n = Double(count), df = n - 1
        let rootTwo = sqrt(2.0)
        let center = sqrt(max(0, df - 1))
        let lower = max(0, center - 10), upper = center + 10
        let slopeScale = sqrt(n / df)
        return { k in
            if k == 0 { return erfc(delta / rootTwo) / 2 }
            let slope = k * slopeScale
            // Split where the normal CDF changes rapidly, including when the factor is large.
            let cuts = ([lower, center, upper] + [(delta - 8) / slope, (delta + 8) / slope]
                .filter { lower < $0 && $0 < upper }).sorted()
            var probability = 0.0, total = 0.0
            for (lo, hi) in zip(cuts, cuts.dropFirst()) where lo < hi {
                for (q, w) in nodes(lo, hi) {
                    let offset = q - center
                    let logWeight = center == 0 ? -q * q / 2 :
                        (df - 1) * logOnePlusMinus(offset / center) - offset * offset / 2
                    let weight = w * exp(logWeight)
                    total += weight
                    probability += weight * erfc((delta - slope * q) / rootTwo) / 2
                }
            }
            return probability / total
        }
    }

    static func exponential(count: Int, coverage: Double, confidence: Double,
                            side: ToleranceIntervals.Side) throws -> (Double?, Double?) {
        let n = Double(count)
        if side == .lower {
            return (try -2 * n * log(coverage) / ChiSquare.quantile(confidence, df: 2 * n), nil)
        }
        if side == .upper {
            return (nil, try -2 * n * log1p(-coverage) / ChiSquare.quantile(1 - confidence, df: 2 * n))
        }
        func upper(_ lower: Double) -> Double { -log(-expm1(-lower)) }
        let lower = try bisect(0, log(2)) { lower in
            let upper = upper(lower)
            let peak = log(upper / lower) / (upper - lower)
            func content(_ scale: Double) -> Double { exp(-lower * scale) - exp(-upper * scale) }
            if content(peak) <= coverage { return true }
            let left = bisect(0, peak) { content($0) >= coverage }
            let limit = max(peak, -log(coverage) / lower)
            let right = bisect(peak, limit) { content($0) <= coverage }
            let below = try ChiSquare.gammaTails(n * left, shape: n)
            let above = try ChiSquare.gammaTails(n * right, shape: n)
            return below.lower + above.upper >= 1 - confidence
        }
        return (lower, upper(lower))
    }

    // Lawless conditional bounds for a location-scale smallest extreme value sample.
    static func extreme(standardized z: [Double], coverage: Double, confidence: Double,
                        side: ToleranceIntervals.Side, cancellation: () throws -> Void) throws -> (Double?, Double?) {
        let n = Double(z.count), middle = try Statistics.center(z)
        let centered = z.map { $0 - middle }
        guard let maximum = centered.max(), maximum > 0 else { throw Statistics.rangeError }
        func logWeight(_ t: Double) throws -> (weight: Double, slope: Double, logSum: Double) {
            try cancellation()
            var sum = 0.0, weighted = 0.0
            for value in centered {
                let weight = exp((value - maximum) * t)
                sum += weight
                weighted += weight * value
            }
            let logMean = log(sum / n) + maximum * t
            let logWeight = (n == 2 ? 0 : (n - 2) * log(t)) - n * logMean
            let slope = (n == 2 ? 0 : (n - 2) / t) - n * weighted / sum
            return (logWeight, slope, logMean + middle * t + log(n))
        }
        var high = 1.0
        while try logWeight(high).slope > 0 { high *= 2 }
        let mode = try n == 2 ? 0 : bisect(0, high) { try logWeight($0).slope <= 0 }
        let peak = try logWeight(mode).weight
        let limit = peak - 45
        while try logWeight(high).weight > limit { high *= 2 }
        let left = try mode == 0 ? 0 : bisect(0, mode) { try logWeight($0).weight >= limit }
        let right = try bisect(mode, high) { try logWeight($0).weight <= limit }
        // The gamma transition can be much narrower than the weight near
        // either tail. For very small samples it approaches t = 0.
        func panels(_ a: Double, _ b: Double) -> [(Double, Double)] {
            guard b > a else { return [] }
            if n > 6 {
                let step = (b - a) / 4
                return (0..<4).flatMap { i in nodes(a + Double(i) * step, a + Double(i + 1) * step) }
            }
            var points = [(Double, Double)](), end = b
            while end > a {
                let start = end <= (1 - confidence) / 8 ? a : max(a, end / 2)
                points += nodes(start, end)
                end = start
            }
            return points
        }
        let grid = try (panels(left, mode) + panels(mode, right)).filter { $0.1 > 0 }.map { t, w in
            let observed = try logWeight(t)
            return (t: t, weight: w * exp(observed.weight - peak), logSum: observed.logSum)
        }
        let normalization = grid.reduce(0) { $0 + $1.weight }
        guard normalization.isFinite, normalization > 0 else { throw Statistics.rangeError }
        func bound(_ logProbability: Double, _ alpha: Double, upper: Bool) throws -> Double {
            // Sum the relevant gamma tail directly, avoiding 1 - alpha near one.
            let target = upper ? alpha : -alpha
            let lambda = log(-logProbability)
            func tail(_ x: Double) throws -> Double {
                try cancellation()
                return try grid.reduce(0) { sum, point in
                    let value = exp(lambda - x * point.t + point.logSum)
                    let pair = try ChiSquare.gammaTails(value, shape: n)
                    return sum + point.weight * (upper ? pair.lower : -pair.upper)
                } / normalization
            }
            var low = -1.0, high = 1.0
            while try tail(low) < target { low *= 2 }
            while try tail(high) > target { high *= 2 }
            return try bisect(low, high) { try tail($0) <= target }
        }
        let tail = (1 - coverage) / 2
        let alpha = (1 - confidence) / (side == .both ? 2 : 1)
        guard alpha < 1 else { throw Statistics.rangeError }
        return (side == .upper ? nil : try bound(side == .both ? log1p(-tail) : log(coverage), alpha, upper: false),
                side == .lower ? nil : try bound(side == .both ? log(tail) : log1p(-coverage), alpha, upper: true))
    }

    static func logistic(standardized z: [Double], coverage: Double, confidence: Double,
                         side: ToleranceIntervals.Side, cancellation: () throws -> Void) throws -> (Double?, Double?) {
        var location = 0.0, scale = 0.0, cross = 0.0
        for (index, value) in z.enumerated() {
            if index.isMultiple(of: 8192) { try cancellation() }
            let score = tanh(value / 2)
            let information = (1 - score * score) / 2
            location += information
            cross += score + value * information
            scale += -1 + 2 * value * score + value * value * information
        }
        let determinant = location * scale - cross * cross
        guard determinant > 0 else { throw Statistics.rangeError }
        let p = side == .both ? (1 + coverage) / 2 : coverage
        let confidence = side == .both ? (1 + confidence) / 2 : confidence
        let q = log(p) - log1p(-p), critical = Statistics.normalQuantile(confidence)
        let variance = scale + q * q * location
        let low = -q - critical * sqrt((variance + 2 * q * cross) / determinant)
        let high = q + critical * sqrt((variance - 2 * q * cross) / determinant)
        return (side == .upper ? nil : low, side == .lower ? nil : high)
    }
}
