import Foundation

extension MinitabRandomState {
    // Cheng's BB and BC samplers. Each proposal uses two uniform draws.
    mutating func beta(_ first: Double, _ second: Double, cancellation: () throws -> Void) throws -> Double {
        let small = min(first, second), large = max(first, second)
        let sum = small + large
        guard sum.isFinite else { throw Statistics.rangeError }
        let logFour = log(4.0)
        if small > 1 {
            let spread = sqrt((sum - 2) / (2 * small * large - sum))
            let slope = small + 1 / spread
            guard spread.isFinite, spread > 0, slope.isFinite else { throw Statistics.rangeError }
            while true {
                try cancellation()
                let u = uniform(), v = uniform()
                let logOdds = spread * log(u / (1 - u))
                let weight = exp(log(small) + logOdds)
                let product = u * u * v
                let bound = slope * logOdds - logFour
                let shortcut = small + bound - weight
                if shortcut + 1 + log(5.0) >= 5 * product
                    || shortcut >= log(product)
                    || bound + sum * log(sum / (large + weight)) >= log(product) {
                    return (first == small ? weight : large) / (large + weight)
                }
            }
        }

        let gap = 1 + large - small
        let cutoff = gap * (0.0138889 + 0.0416667 * small) / (large / small - 0.777778)
        let upper = 0.25 + (0.5 + 0.25 / gap) * small
        while true {
            try cancellation()
            let u = uniform(), v = uniform()
            let product = u * u * v
            if u < 0.5 {
                if 0.25 * v + product - u * v >= cutoff { continue }
            } else if product > 0.25 && product >= upper {
                continue
            }
            let logOdds = log(u / (1 - u)) / small
            let weight = exp(log(large) + logOdds)
            if (u >= 0.5 && product <= 0.25)
                || sum * (log(sum / (small + weight)) + logOdds) - logFour >= log(product) {
                if weight.isInfinite { return first == large ? 1 : 0 }
                return (first == large ? weight : small) / (small + weight)
            }
        }
    }

    mutating func gamma(_ shape: Double, spare: inout Double?, cancellation: () throws -> Void) throws -> Double {
        if abs(shape - 1) <= 1e-12 { return -log1p(-uniform()) }
        if shape < 1 {
            let e = exp(1.0)
            let extent = (shape + e) / e
            while true {
                try cancellation()
                let proposal = extent * uniform()
                if proposal <= 1 {
                    let x = pow(proposal, 1 / shape)
                    if exp(-x) >= uniform() { return x }
                } else {
                    let x = -log((extent - proposal) / shape)
                    if pow(x, shape - 1) >= uniform() { return x }
                }
            }
        }

        let mode = shape - 1
        if shape <= 4 {
            let rate = (sqrt(1 + 4 * mode) - 1) / (2 * mode)
            let leftHeight = pow(1 - rate, mode)
            let area = mode * leftHeight + exp(-rate * mode) / rate
            let split = mode * leftHeight / area
            while true {
                try cancellation()
                let exponential = -log(uniform()), u = uniform()
                if u <= split {
                    let x = (area * u) / leftHeight
                    if exponential >= log(2.0) * mode - x,
                       exponential >= mode * (log(mode) - 1 - log(x)) + x { return x }
                } else {
                    let x = -log((1 - u) * rate * area) / rate
                    let displaced = x * (1 - rate)
                    if exponential >= mode * log(mode / displaced) + displaced - mode { return x }
                }
            }
        }

        let rootShape = sqrt(shape)
        let normalVariance = shape + sqrt(8.0 / 3.0) * rootShape
        let normalScale = sqrt(normalVariance)
        let normalToMode = normalVariance / mode
        let tailScale = sqrt(6.0) * normalScale
        let join = mode + tailScale
        let tailProbability = 0.009572265238289
        let tailCorrection = -log(sqrt(2 * .pi) * tailProbability / (1 - tailProbability))

        while true {
            try cancellation()
            if uniform() < tailProbability {
                let x = (1 - log(uniform()) / tailScale) * join
                let logUniform = log(uniform())
                let logBound = mode * (log(x / mode) + 2 - x / join) + tailCorrection - join
                    - log(tailScale * normalScale / join)
                if logBound >= logUniform { return x }
            } else {
                let z = try normal(spare: &spare, cancellation: cancellation)
                let x = mode + normalScale * z
                guard x > 0, x <= join else { continue }
                let u = uniform()
                let normalLoss = z * z / 2
                let slope = z < 0 ? normalToMode * (1 - 2 * z / rootShape) : normalToMode
                if 1 - (slope - 1) * normalLoss >= u
                    || mode * (1 + log(x / mode)) - x + normalLoss >= log(u) { return x }
            }
        }
    }

    mutating func fisher(_ numerator: Double, _ denominator: Double, cancellation: () throws -> Void) throws -> Double {
        let fraction = min(try beta(numerator / 2, denominator / 2, cancellation: cancellation), 1 - 1e-12)
        return (denominator / numerator) * fraction / (1 - fraction)
    }
}
