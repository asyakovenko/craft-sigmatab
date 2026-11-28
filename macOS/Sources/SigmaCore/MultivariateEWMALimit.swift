import Foundation

enum MultivariateEWMALimit {
    static func value(order: Int, weight: Double, averageRunLength: Double,
                      cancellation: () throws -> Void) throws -> Double {
        if averageRunLength == 1 { return 0 }
        let innovationVariance = weight * (2 - weight)
        let persistence = (1 - weight) * (1 - weight)
        let resolution = Int(min(192, max(48, ceil(8 / sqrt(innovationVariance)))))
        let quadrature = unitGaussLegendre(order: resolution)
        let shape = Double(order) / 2

        // The squared radius of the standardized EWMA is a Markov process.
        // Scaling the next radius by the innovation variance gives a noncentral chi-squared law.
        func runLength(_ limit: Double) throws -> Double {
            try cancellation()
            let nodes = quadrature.map { limit * $0.position * $0.position / innovationVariance }
            let weights = quadrature.map { 2 * limit * $0.position * $0.weight / innovationVariance }
            var system = MixedMatrix.identity(resolution)
            for row in nodes.indices {
                try cancellation()
                for col in nodes.indices {
                    system[row, col] -= weights[col] * (try density(nodes[col], shape: shape, noncentrality: persistence * nodes[row]))
                }
            }
            guard let remaining = system.solve(Array(repeating: 1, count: resolution)),
                  remaining.allSatisfy({ $0.isFinite && $0 >= 1 - 1e-10 }) else { return .infinity }
            let fromZero = try nodes.indices.reduce(1.0) { sum, index in
                sum + weights[index] * (try density(nodes[index], shape: shape, noncentrality: 0)) * remaining[index]
            }
            return fromZero
        }

        var lower = 0.0
        var upper = Double(order)
        while try runLength(upper) < averageRunLength {
            lower = upper
            upper *= 2
            guard upper.isFinite else { throw Statistics.rangeError }
        }
        for _ in 0..<38 {
            let test = (lower + upper) / 2
            if try runLength(test) < averageRunLength { lower = test }
            else { upper = test }
        }
        let limit = (lower + upper) / 2
        let estimated = try runLength(limit)
        guard estimated.isFinite, abs(estimated - averageRunLength) <= max(1e-7, averageRunLength * 1e-6) else {
            throw SigmaError.invalid("Численный расчёт границы MEWMA не сошёлся при заданных ARL и весе.")
        }
        return limit
    }

    private static func density(_ x: Double, shape: Double, noncentrality: Double) throws -> Double {
        let halfX = x / 2
        let halfNC = noncentrality / 2
        let product = halfX * halfNC
        let offset = shape - 1
        let root = sqrt(offset * offset + 4 * product)
        let estimate = product == 0 ? 0 : floor(2 * product / (root + offset))
        guard let mode = Int(exactly: estimate), mode < Int.max - 1, halfX > 0 else {
            throw Statistics.rangeError
        }
        let k = Double(mode)
        let logDensity = -halfX - halfNC + (shape + k - 1) * log(halfX) - log(2)
            + (mode == 0 ? 0 : k * log(halfNC)) - lgamma(k + 1) - lgamma(shape + k)
        let peak = exp(logDensity)
        guard peak.isFinite else { throw Statistics.rangeError }
        if peak == 0 || product == 0 { return peak }

        var sum = 1.0
        var component = 1.0
        var index = mode
        while component > sum * 1e-14 {
            component *= product / ((Double(index) + 1) * (shape + Double(index)))
            sum += component
            index += 1
        }
        component = 1
        index = mode
        while index > 0 && component > sum * 1e-14 {
            component *= (Double(index) * (shape + Double(index) - 1)) / product
            sum += component
            index -= 1
        }
        return peak * sum
    }

    private static func unitGaussLegendre(order: Int) -> [(position: Double, weight: Double)] {
        (0..<order).map { index in
            var node = cos(Double.pi * (Double(index) + 0.75) / (Double(order) + 0.5))
            var slope = 0.0
            for _ in 0..<10 {
                var previous = 0.0
                var value = 1.0
                for degree in 1...order {
                    let next = ((2 * Double(degree) - 1) * node * value - Double(degree - 1) * previous) / Double(degree)
                    previous = value
                    value = next
                }
                slope = Double(order) * (node * value - previous) / (node * node - 1)
                let correction = value / slope
                node -= correction
                if abs(correction) < 1e-15 { break }
            }
            return ((node + 1) / 2, 1 / ((1 - node * node) * slope * slope))
        }
    }
}
