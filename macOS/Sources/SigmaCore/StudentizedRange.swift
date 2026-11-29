import Foundation

/// Integrates the range of independent normals over the common chi-square scale.
struct StudentizedRange {
    let count: Int
    private let normalWeights: [Double]

    init(count: Int) {
        self.count = count
        normalWeights = Self.normalNodes.map { node in
            let probability = erfc(node.x / sqrt(2)) / 2
            return Double(count) * node.weight * exp(-node.x * node.x / 2) / sqrt(2 * .pi)
                * pow(probability, Double(count - 1))
        }
    }

    func survival(_ q: Double, df: Double) throws -> Double {
        if q <= 0 { return 1 }
        if !q.isFinite { return 0 }
        if df == .infinity { return min(1, max(0, conditionalSurvival(q))) }
        if count == 2 { return try 2 * StudentT.survival(q / sqrt(2), df: df) }
        return try Self.integrateScale(df: df, upperBound: 24 / q) { conditionalSurvival(q * $0) }
    }

    private static func integrateScale(df: Double, upperBound: Double, conditional: (Double) -> Double) throws -> Double {
        let shape = df / 2
        let logDensityAtOne: Double
        if shape >= 20 {
            let inverse = 1 / shape
            let correction = inverse / 12 - pow(inverse, 3) / 360 + pow(inverse, 5) / 1260
            logDensityAtOne = 0.5 * log(df / .pi) - correction
        } else {
            logDensityAtOne = log(2) + shape * log(shape) - lgamma(shape) - shape
        }
        let dispersion = sqrt(2 * df)
        var low = max(0, 1 - 12 / dispersion)
        let high = min(1 + 16 / dispersion, upperBound)
        guard high > low else { return 0 }
        var area = 0.0
        if low == 0 {
            let split = min(0.25, high)
            // A square substitution smooths the density near zero for small or fractional df.
            let normalization = logDensityAtOne + shape + df * log(split) + log(2)
            for node in Self.scaleNodes {
                let t = (node.x + 1) / 2
                let r = split * t * t
                let logDensity = normalization + (2 * df - 1) * log(t) - shape * r * r
                area += node.weight / 2 * exp(logDensity) * conditional(r)
            }
            low = split
        }
        let half = (high - low) / 2
        if half > 0 {
            let midpoint = low + half
            for node in Self.scaleNodes {
                let r = midpoint + half * node.x
                let delta = r - 1
                let logDensity = logDensityAtOne + df * (log1p(delta) - delta - delta * delta / 2) - log(r)
                area += node.weight * half * exp(logDensity) * conditional(r)
            }
        }
        guard area.isFinite else { throw Statistics.rangeError }
        return min(1, max(0, area))
    }

    func dunnettSurvival(_ statistic: Double, df: Double, twoSided: Bool, normal: CorrelatedNormal? = nil) throws -> Double {
        if (normal.map { $0.count + 1 } ?? count) == 2 {
            return twoSided ? try 2 * StudentT.survival(abs(statistic), df: df) : try StudentT.survival(statistic, df: df)
        }
        if twoSided, statistic <= 0 { return 1 }
        if !statistic.isFinite { return statistic < 0 ? 1 : 0 }
        if let normal {
            return try Self.integrateScale(df: df, upperBound: statistic > 0 ? 24 / statistic : .infinity) { scale in
                normal.survival(statistic * scale, twoSided: twoSided)
            }
        }
        // The Dunnett contrasts share a control, giving a common normal component with correlation 1/2.
        return try Self.integrateScale(df: df, upperBound: statistic > 0 ? 24 / statistic : .infinity) { scale in
            let distance = statistic * scale
            return Self.normalNodes.reduce(0.0) { area, node in
                let right = erfc(distance - node.x / sqrt(2)) / 2
                let left = twoSided ? erfc(distance + node.x / sqrt(2)) / 2 : 0
                let outside = min(1, right + left)
                let tail = -expm1(Double(count - 1) * log1p(-outside))
                return area + node.weight * exp(-node.x * node.x / 2) / sqrt(2 * .pi) * tail
            }
        }
    }

    func dunnettQuantile(_ tail: Double, df: Double, twoSided: Bool, normal: CorrelatedNormal? = nil,
                         cancellation: () throws -> Void) throws -> Double {
        if (normal.map { $0.count + 1 } ?? count) == 2 { return try StudentT.inverseSurvival(twoSided ? tail / 2 : tail, df: df) }
        var low = twoSided ? 0.0 : -4, high = 4.0
        while try dunnettSurvival(high, df: df, twoSided: twoSided, normal: normal) > tail {
            try cancellation()
            high *= 2
            guard high.isFinite else { throw Statistics.rangeError }
        }
        while try dunnettSurvival(low, df: df, twoSided: twoSided, normal: normal) < tail {
            try cancellation()
            low *= 2
            guard low.isFinite else { throw Statistics.rangeError }
        }
        for step in 0..<42 {
            if step.isMultiple(of: 4) { try cancellation() }
            let midpoint = low + (high - low) / 2
            if try dunnettSurvival(midpoint, df: df, twoSided: twoSided, normal: normal) > tail { low = midpoint } else { high = midpoint }
        }
        return low + (high - low) / 2
    }

    struct CorrelatedNormal {
        let count: Int
        private let lower: [[Double]]
        private let uniforms: [(values: [Double], weight: Double)]

        init?(_ correlations: [[Double]], cancellation: () throws -> Void) throws {
            let count = correlations.count
            self.count = count
            guard count > 0, correlations.allSatisfy({ $0.count == count && $0.allSatisfy(\.isFinite) }) else { throw Statistics.rangeError }
            if correlations.indices.allSatisfy({ i in (0..<i).allSatisfy { abs(correlations[i][$0] - 0.5) < 1e-10 } }) { return nil }
            var factor = Array(repeating: Array(repeating: 0.0, count: count), count: count)
            for i in 0..<count {
                try cancellation()
                for j in 0...i {
                    let covariance = i == j ? 1.0 : correlations[i][j]
                    let value = covariance - (0..<j).reduce(0.0) { $0 + factor[i][$1] * factor[j][$1] }
                    if i == j {
                        guard value >= -1e-8 else { throw Statistics.rangeError }
                        factor[i][j] = sqrt(max(0, value))
                    } else if factor[j][j] > 1e-10 { factor[i][j] = value / factor[j][j] }
                    else if abs(value) > 1e-8 { throw Statistics.rangeError }
                }
            }
            lower = factor
            if count <= 2 { uniforms = []; return }
            if count <= 4 {
                let rule = StudentizedRange.gaussLegendre(count == 3 ? 28 : 14)
                var points: [(values: [Double], weight: Double)] = [([], 1)]
                for _ in 1..<count {
                    points = points.flatMap { point in
                        rule.map { (point.values + [($0.x + 1) / 2], point.weight * $0.weight / 2) }
                    }
                }
                uniforms = points
                return
            }
            var primes: [Int] = []
            var candidate = 2
            while primes.count < count - 1 {
                if !primes.prefix(while: { $0 <= candidate / $0 }).contains(where: { candidate.isMultiple(of: $0) }) {
                    primes.append(candidate)
                }
                candidate += 1
            }
            func halton(_ index: Int, base: Int) -> Double {
                var index = index, weight = 1.0 / Double(base), coordinate = 0.0
                while index > 0 {
                    coordinate += Double(index % base) * weight
                    index /= base
                    weight /= Double(base)
                }
                return coordinate
            }
            let samples = count <= 8 ? 1024 : 256
            let weight = 1 / Double(2 * samples)
            uniforms = (1...samples).flatMap { i -> [(values: [Double], weight: Double)] in
                let values = primes.map { halton(i, base: $0) }
                return [(values, weight), (values.map { 1 - $0 }, weight)]
            }
        }

        private static let normalQuantiles = (0...2304).map { index in
            -Statistics.normalQuantile(1 / (1 + exp(Double(index) / 64)))
        }

        private static func normalQuantile(_ probability: Double) -> Double {
            let tail = min(probability, 1 - probability)
            let position = min(2304, 64 * (log1p(-tail) - log(tail)))
            let index = min(2303, Int(position))
            let offset = position - Double(index)
            let low = normalQuantiles[index], high = normalQuantiles[index + 1]
            let magnitude = low + offset * (high - low)
            return probability < 0.5 ? -magnitude : magnitude
        }

        func survival(_ upper: Double, twoSided: Bool) -> Double {
            let start = twoSided ? -upper : -Double.infinity
            let rootTwo = sqrt(2.0)
            if count == 2 {
                let rho = lower[1][0], sd = lower[1][1]
                if sd <= 1e-10 {
                    return min(1, erfc(upper / rootTwo) * (twoSided || rho < 0 ? 1 : 0.5))
                }
                let startTail = erfc(-start / rootTwo) / 2
                let endTail = erfc(upper / rootTwo) / 2
                let lo = max(start, -10), hi = min(upper, 10)
                guard hi > lo else { return startTail + endTail }
                let half = (hi - lo) / 2
                let area = StudentizedRange.scaleNodes.reduce(0.0) { area, node in
                    let x = lo + half * (1 + node.x)
                    let a = erfc((upper - rho * x) / (sd * rootTwo)) / 2
                    let b = erfc((rho * x - start) / (sd * rootTwo)) / 2
                    return area + node.weight * exp(-x * x / 2) / sqrt(2 * .pi) * (a + b)
                }
                return min(1, startTail + endTail + half * area)
            }
            // Integrate after transforming each successive conditional normal to a uniform coordinate.
            var z = Array(repeating: 0.0, count: count - 1)
            var tail = 0.0
            for point in uniforms {
                var logMass = 0.0
                for i in 0..<count {
                    let center = (0..<i).reduce(0.0) { $0 + lower[i][$1] * z[$1] }
                    let sd = lower[i][i]
                    if sd <= 1e-10 {
                        if center < start || center > upper { logMass = -.infinity; break }
                        if i < z.count { z[i] = 0 }
                        continue
                    }
                    let pLow = erfc((center - start) / (sd * rootTwo)) / 2
                    let pHigh = erfc((upper - center) / (sd * rootTwo)) / 2
                    let outside = min(1, pLow + pHigh)
                    logMass += log1p(-outside)
                    if outside == 1 { break }
                    if i < z.count {
                        let probability = pLow + point.values[i] * (1 - outside)
                        z[i] = Self.normalQuantile(min(1 - 1e-15, max(1e-15, probability)))
                    }
                }
                tail -= point.weight * expm1(logMass)
            }
            return tail
        }
    }

    func upperQuantile(_ tail: Double, df: Double, cancellation: () throws -> Void) throws -> Double {
        if count == 2, df == .infinity { return -sqrt(2) * Statistics.normalQuantile(tail / 2) }
        if count == 2 { return try sqrt(2) * StudentT.inverseSurvival(tail / 2, df: df) }
        var low = 0.0, high = 4.0
        while try survival(high, df: df) > tail {
            try cancellation()
            low = high
            high *= 2
            guard high.isFinite else { throw Statistics.rangeError }
        }
        for step in 0..<43 {
            if step.isMultiple(of: 4) { try cancellation() }
            let midpoint = low + (high - low) / 2
            if try survival(midpoint, df: df) > tail { low = midpoint } else { high = midpoint }
        }
        return low + (high - low) / 2
    }

    private func conditionalSurvival(_ distance: Double) -> Double {
        var result = 0.0
        for (index, node) in Self.normalNodes.enumerated() where normalWeights[index] > 0 {
            let ratio = min(1, erfc((node.x + distance) / sqrt(2)) / node.upperTail)
            let probability = -expm1(Double(count - 1) * log1p(-ratio))
            result += normalWeights[index] * probability
        }
        return result
    }

    private struct Node {
        let x: Double
        let weight: Double
    }

    private struct NormalNode {
        let x: Double
        let weight: Double
        let upperTail: Double
    }

    private static let scaleNodes = gaussLegendre(64)
    private static let normalNodes: [NormalNode] = {
        let panel = gaussLegendre(16)
        return (0..<12).flatMap { i in
            panel.map { node in
                let x = -9.75 + 1.5 * Double(i) + 0.75 * node.x
                return NormalNode(x: x, weight: node.weight * 0.75, upperTail: erfc(x / sqrt(2)))
            }
        }
    }()

    private static func gaussLegendre(_ count: Int) -> [Node] {
        func polynomial(_ x: Double) -> (value: Double, derivative: Double) {
            var current = x, previous = 1.0
            for degree in 2...count {
                let n = Double(degree)
                let next = ((2 * n - 1) * x * current - (n - 1) * previous) / n
                previous = current
                current = next
            }
            return (current, Double(count) * (x * current - previous) / (x * x - 1))
        }
        return (0..<count / 2).flatMap { i in
            var x = cos(.pi * (Double(i) + 0.75) / (Double(count) + 0.5))
            for _ in 0..<12 {
                let value = polynomial(x)
                let next = x - value.value / value.derivative
                if abs(next - x) <= 2 * Double.ulpOfOne { x = next; break }
                x = next
            }
            let derivative = polynomial(x).derivative
            let weight = 2 / ((1 - x * x) * derivative * derivative)
            return [Node(x: -x, weight: weight), Node(x: x, weight: weight)]
        }
    }
}
