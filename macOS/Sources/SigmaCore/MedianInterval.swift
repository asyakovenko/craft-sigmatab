import Foundation

public struct MedianInterval: Codable, Equatable, Sendable {
    public let lower: Double
    public let upper: Double
    public let confidence: Double

    static func interpolated(_ sorted: [Double], confidence: Double) throws -> Self {
        try signIntervals(sorted, confidence: confidence).interpolated
    }

    // Grouped reports reuse only normal areas for this report, never observations.
    static func grouped(confidence: Double) -> ([Double]) throws -> Self {
        var areas: [Int: [Int: Statistics.Expansion]] = [:]
        return { sorted in
            try signIntervals(sorted, confidence: confidence) { distance, n in
                if let area = areas[n]?[distance] { return area }
                let area = try normalArea(distance, n: n)
                areas[n, default: [:]][distance] = area
                return area
            }.interpolated
        }
    }

    static func signIntervals(_ sorted: [Double], confidence: Double,
                              area: (Int, Int) throws -> Statistics.Expansion = normalArea) throws
    -> (narrower: Self?, interpolated: Self, wider: Self?, outerRank: Int) {
        let n = sorted.count
        let widestTail = exp2(-Double(n))
        // Preserve the side of a dyadic threshold even if (1 - confidence)/2
        // rounds to the binomial tail. The same gap determines the weights.
        func gap(_ tail: Double) -> Statistics.Expansion {
            var result = Statistics.Expansion()
            result.add(1)
            result.add(-confidence)
            result.add(-2 * tail)
            return result
        }
        if gap(widestTail).leading <= 0 || n < 2 {
            return (nil, Self(lower: sorted[0], upper: sorted[n - 1], confidence: max(0, 1 - 2 * widestTail)), nil, 1)
        }
        func tail(_ cutoff: Int) -> Double {
            if cutoff == 0 { return widestTail }
            if n > 50 {
                let z = (Double(cutoff) + 0.5 - Double(n) / 2) / (sqrt(Double(n)) / 2)
                return erfc(-z / sqrt(2)) / 2
            }
            // For n ≤ 50 every partial count fits in 51 bits.
            var mass = 1, total = 1
            for i in 1...cutoff {
                mass = mass * (n - i + 1) / i
                total += mass
            }
            return Double(total) * widestTail
        }
        var low = 1, high = n / 2
        while low < high {
            let mid = (low + high + 1) / 2
            if gap(tail(mid - 1)).leading >= 0 { low = mid } else { high = mid - 1 }
        }
        // Refine only the two bracketing normal areas. At large n the
        // subtraction of nearly equal probabilities can lose the entire weight.
        func boundary(_ cutoff: Int) throws -> (coverage: Double, gap: Statistics.Expansion) {
            let p = tail(cutoff)
            let z = n - 2 * cutoff - 1
            if n <= 50 || cutoff == 0 || z <= 0 { return (1 - 2 * p, gap(p)) }
            var result = try area(z, n)
            let high = result.parts.reduce(0, +)
            result.add(-confidence)
            return (high, result)
        }
        var rank = low
        var outer = try boundary(rank - 1), inner = try boundary(rank)
        if outer.gap.leading < 0, rank > 1 {
            rank -= 1
            inner = outer
            outer = try boundary(rank - 1)
        } else if inner.gap.leading >= 0, rank < n / 2 {
            rank += 1
            outer = inner
            inner = try boundary(rank)
        }
        // Hettmansperger–Sheather weights before division. Rounding the
        // fraction first can change the sign of a near-zero endpoint.
        var left = Statistics.Expansion(), right = Statistics.Expansion()
        for part in inner.gap.parts { left.addProduct(-part, Double(rank)) }
        for part in outer.gap.parts { right.addProduct(part, Double(n - rank)) }
        var denominator = left
        for part in right.parts { denominator.add(part) }
        guard denominator.leading > 0 else { throw Statistics.rangeError }
        func blend(_ x: Double, _ y: Double) -> Double {
            if x == y || right.leading == 0 { return x }
            if left.leading == 0 { return y }
            // Scale each product by its combined exponent. A very small weight
            // can still contribute when its observation is large.
            let scale = max(x == 0 ? Int.min : x.exponent + left.leading.exponent,
                            y == 0 ? Int.min : y.exponent + right.leading.exponent)
            var sum = Statistics.Expansion()
            func add(_ value: Double, _ weight: Statistics.Expansion) {
                guard value != 0 else { return }
                let unit = copysign(value.significand, value)
                for part in weight.parts {
                    sum.addProduct(unit, scalbn(part, Int32(value.exponent - scale)))
                }
            }
            add(x, left)
            add(y, right)
            let q = sum.leading / denominator.leading
            for part in denominator.parts { sum.addProduct(-q, part) }
            var quotient = q + sum.leading / denominator.leading
            // At a subnormal midpoint, use the exact remainder to avoid
            // rounding twice (e.g. just beyond half the smallest subnormal).
            if quotient != 0, scale + quotient.exponent < -1022 {
                let units = scalbn(quotient, Int32(scale + 1074))
                if abs(units - units.rounded()) == 0.5 {
                    for part in denominator.parts { sum.addProduct(q - quotient, part) }
                    if sum.leading < 0 { quotient = quotient.nextDown }
                    if sum.leading > 0 { quotient = quotient.nextUp }
                }
            }
            let value = scalbn(quotient, Int32(scale))
            if value.isNaN { return value }
            return min(max(x, y), max(min(x, y), value))
        }
        let narrowLower = min(n - rank - 1, rank)
        let narrowUpper = max(n - rank - 1, rank)
        let lower = blend(sorted[rank - 1], sorted[narrowLower])
        let upper = blend(sorted[n - rank], sorted[narrowUpper])
        guard lower.isFinite, upper.isFinite else { throw Statistics.rangeError }
        let narrower = rank <= n - rank - 1
            ? Self(lower: sorted[narrowLower], upper: sorted[narrowUpper], confidence: max(0, inner.coverage)) : nil
        let wider = Self(lower: sorted[rank - 1], upper: sorted[n - rank], confidence: outer.coverage)
        return (narrower, Self(lower: lower, upper: upper, confidence: confidence), wider, rank)
    }

    // Divide the two positive series for the central normal area. Computing
    // the tail gap and then interpolating opposite-signed endpoints can cost
    // over 45 decimal digits, even when both observations are ordinary doubles.
    private static func normalArea(_ distance: Int, n: Int) throws -> Statistics.Expansion {
        try centralNormalArea(distance: Double(distance), n: n)
    }

    // Central probability for z = distance / √n. Fractional tolerances
    // require the residual of z² as well as that of the final division.
    static func centralNormalArea(distance: Double, n: Int) throws -> Statistics.Expansion {
        typealias Sum = Statistics.Expansion
        func ratio(_ value: Sum, _ factor: Double, _ divisor: Double, residual: Double = 0) -> Sum {
            var remainder = Sum(), result = Sum()
            for part in value.parts {
                remainder.addProduct(part, factor)
                if residual != 0 { remainder.addProduct(part, residual) }
            }
            for _ in 0..<5 {
                let part = remainder.parts.reduce(0, +) / divisor
                if part == 0 { break }
                result.add(part)
                remainder.addProduct(-part, divisor)
            }
            return result
        }
        // Successive binary64 components of 2/π.
        var constant = Sum()
        for part in [0x1.45f306dc9c883p-1, -0x1.6b01ec5417056p-55, -0x1.6447e493ad4cep-109,
                     0x1.e21c820ff28b2p-163, -0x1.508510ea79237p-218] { constant.add(part) }
        let square = distance * distance
        let error = (-square).addingProduct(distance, distance)
        var remainder = n == 1 ? constant : ratio(constant, square, Double(n), residual: error)
        var root = Sum()
        for _ in 0..<5 {
            let part = root.leading == 0 ? sqrt(remainder.leading) : remainder.parts.reduce(0, +) / (2 * root.leading)
            for x in root.parts { remainder.addProduct(-2 * x, part) }
            remainder.addProduct(-part, part)
            root.add(part)
        }
        if n == 1 { root = ratio(root, distance, 1) }
        // (2Φ(z)−1) exp(z²/2) = √(2/π) z (1 + z²/3 + z⁴/15 + …).
        var term = root, sum = root
        var power = Sum()
        power.add(1)
        var exponential = power
        for i in 1...400 {
            term = ratio(term, square, Double(n * (2 * i + 1)), residual: error)
            power = ratio(power, square, Double(n * 2 * i), residual: error)
            for part in term.parts { sum.add(part) }
            for part in power.parts { exponential.add(part) }
            if power.leading < 1e-70 {
                var area = Sum()
                for _ in 0..<5 {
                    let part = sum.parts.reduce(0, +) / exponential.parts.reduce(0, +)
                    area.add(part)
                    for x in exponential.parts { sum.addProduct(-part, x) }
                }
                return area
            }
        }
        throw Statistics.rangeError
    }

    static func difference(_ first: [Double], _ second: [Double]) throws -> Self {
        let n = Double(first.count), m = Double(second.count)
        let a = sqrt(m / (m + n)), b = sqrt(n / (m + n))
        let z = Statistics.normalQuantile(0.975)
        let capA = (n - 1) / sqrt(n), capB = (m - 1) / sqrt(m)
        var cutA = min(capA, z * a)
        let cutB = min(capB, (z - cutA * a) / b)
        cutA = min(capA, (z - cutB * b) / a)
        let firstCI = try comparisonBounds(first, z: cutA)
        let secondCI = try comparisonBounds(second, z: cutB)
        let lower = firstCI.lower - secondCI.upper, upper = firstCI.upper - secondCI.lower
        guard lower.isFinite, upper.isFinite else { throw Statistics.rangeError }
        return Self(lower: lower, upper: upper, confidence: erf((cutA * a + cutB * b) / sqrt(2)))
    }

    private static func comparisonBounds(_ sorted: [Double], z: Double) throws -> (lower: Double, upper: Double) {
        let n = sorted.count
        let cutoff = (Double(n + 1) - z * sqrt(Double(n))) / 2
        let rank = min(n / 2, max(1, Int(floor(cutoff))))
        let interval = try interpolated(sorted, confidence: erf(z / sqrt(2)))
        return (min(interval.lower, sorted[rank - 1]), max(interval.upper, sorted[n - rank]))
    }
}
