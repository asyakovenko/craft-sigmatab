import Foundation

public enum Lowess {
    public struct Point: Equatable, Sendable {
        public let x: Double
        public let y: Double
    }

    public static func fit(x: [Double], y: [Double], cancellation: () throws -> Void = {}) throws -> [Point] {
        guard x.count == y.count, x.count >= 2, x.allSatisfy(\.isFinite), y.allSatisfy(\.isFinite) else { return [] }
        let order = x.indices.sorted { x[$0] < x[$1] }
        let xScale = max(x.map(abs).max() ?? 0, Double.leastNormalMagnitude)
        let yScale = max(y.map(abs).max() ?? 0, Double.leastNormalMagnitude)
        let positions = order.map { x[$0] / xScale }
        let responses = order.map { y[$0] / yScale }
        let distinct = positions.indices.filter { $0 == 0 || positions[$0] != positions[$0 - 1] }
        let anchors = distinct.count <= 256 ? distinct : (0..<256).map { distinct[$0 * (distinct.count - 1) / 255] }
        let neighbors = max(2, x.count / 2)
        var robustness = Array(repeating: 1.0, count: positions.count)
        var fitted = Array(repeating: 0.0, count: anchors.count)

        for step in 0...2 {
            var left = 0
            for (index, anchor) in anchors.enumerated() {
                try cancellation()
                let center = positions[anchor]
                while left + neighbors < positions.count, center > positions[left],
                      abs(positions[left] - center) >= abs(positions[left + neighbors] - center) {
                    left += 1
                }
                let right = left + neighbors - 1
                let radius = max(abs(positions[left] - center), abs(positions[right] - center))
                var weight = 0.0, sumX = 0.0, sumY = 0.0, sumXX = 0.0, sumXY = 0.0
                if radius == 0 {
                    let last = index + 1 < anchors.count ? anchors[index + 1] : positions.count
                    for row in anchor..<last where positions[row] == center {
                        weight += robustness[row]
                        sumY += robustness[row] * responses[row]
                    }
                } else {
                    for row in left...right {
                        let distance = (positions[row] - center) / radius
                        let cube = 1 - pow(abs(distance), 3)
                        let w = robustness[row] * cube * cube * cube
                        weight += w
                        let weightedX = w * distance
                        sumX += weightedX
                        sumY += w * responses[row]
                        sumXX += weightedX * distance
                        sumXY += weightedX * responses[row]
                    }
                }
                if weight > 0 {
                    let meanX = sumX / weight
                    let meanY = sumY / weight
                    let variance = sumXX / weight - meanX * meanX
                    fitted[index] = variance > Double.ulpOfOne
                        ? meanY - meanX * (sumXY / weight - meanX * meanY) / variance
                        : meanY
                } else if step == 0 {
                    fitted[index] = responses[anchor]
                }
            }
            if step == 2 { break }
            var segment = 0
            let residuals = positions.indices.map { row in
                while segment + 1 < anchors.count, positions[anchors[segment + 1]] <= positions[row] {
                    segment += 1
                }
                guard segment + 1 < anchors.count else { return abs(responses[row] - fitted[segment]) }
                let next = segment + 1
                let fraction = (positions[row] - positions[anchors[segment]]) / (positions[anchors[next]] - positions[anchors[segment]])
                return abs(responses[row] - (fitted[segment] + fraction * (fitted[next] - fitted[segment])))
            }
            let ordered = residuals.sorted()
            let limit = 3 * (ordered[(ordered.count - 1) / 2] + ordered[ordered.count / 2])
            if limit <= 8 * Double.ulpOfOne { break }
            robustness = residuals.map {
                let scaled = $0 / limit
                guard scaled < 1 else { return 0 }
                let remainder = 1 - scaled * scaled
                return remainder * remainder
            }
        }
        return anchors.enumerated().compactMap { index, anchor in
            let response = fitted[index] * yScale
            return response.isFinite ? Point(x: x[order[anchor]], y: response) : nil
        }
    }

    public struct Options: Codable, Equatable, Sendable {
        public var fraction: Double
        public var steps: Int

        public init(fraction: Double = 0.5, steps: Int = 2) {
            self.fraction = fraction
            self.steps = steps
        }

        var valid: Bool { (0...1).contains(fraction) && (0...10).contains(steps) }
    }

    struct Fit {
        let values: [Double]
        let interpolated: Bool
    }

    static func fit(_ values: [Double], positions: [Int], options: Options, cancellation: () throws -> Void) throws -> Fit {
        let count = values.count
        guard options.valid, positions.count == count, values.allSatisfy(\.isFinite) else {
            throw SigmaError.invalid("Для LOWESS укажите долю от 0 до 1 и число шагов от 0 до 10.")
        }
        guard count > 2 else { return Fit(values: values, interpolated: false) }
        let neighbors = min(count, max(2, Int((options.fraction * Double(count) + 1e-10).rounded(.down))))
        let scale = values.lazy.map(abs).max() ?? 0
        guard neighbors > 2, scale > 0 else { return Fit(values: values, interpolated: false) }
        let x = positions.map(Double.init)
        let normalized = values.map { $0 / scale }
        var robustWeights = Array(repeating: 1.0, count: count)
        var fitted = normalized

        // Cleveland's delta optimization interpolates between local fits on long series.
        let estimatedWork = Double(count) * Double(neighbors) * Double(options.steps + 1)
        let spacing = max(1, Int(ceil(estimatedWork / 50_000_000)))
        let anchors = Array(stride(from: 0, to: count - 1, by: spacing)) + [count - 1]
        for step in 0...options.steps {
            var left = 0, right = neighbors - 1
            var previous: Int?
            for index in anchors {
                try cancellation()
                let center = x[index]
                while right + 1 < count, center - x[left] > x[right + 1] - center {
                    left += 1
                    right += 1
                }
                let radius = max(center - x[left], x[right] - center)
                var sum = 0.0, meanX = 0.0, meanY = 0.0
                var covariance = 0.0, variance = 0.0
                var nonzero = 0
                for row in left...right {
                    if row.isMultiple(of: 4096) { try cancellation() }
                    let distance = (x[row] - center) / radius
                    let absolute = abs(distance)
                    let kernel = max(0, 1 - absolute * absolute * absolute)
                    let weight = kernel * kernel * kernel * robustWeights[row]
                    guard weight > 1e-12 else { continue }
                    nonzero += 1
                    let dx = distance - meanX, dy = normalized[row] - meanY
                    let updated = sum + weight
                    meanX += dx * (weight / updated)
                    meanY += dy * (weight / updated)
                    covariance += weight * dx * (normalized[row] - meanY)
                    variance += weight * dx * (distance - meanX)
                    sum = updated
                }
                if nonzero < 2 {
                    fitted[index] = normalized[index]
                } else {
                    fitted[index] = meanY - meanX * covariance / max(variance, sum * 1e-12)
                }
                if let previous, previous + 1 < index {
                    for row in (previous + 1)..<index {
                        let ratio = (x[row] - x[previous]) / (x[index] - x[previous])
                        fitted[row] = fitted[previous] + ratio * (fitted[index] - fitted[previous])
                    }
                }
                previous = index
            }
            if step < options.steps {
                let residuals = zip(normalized, fitted).map { abs($0 - $1) }
                let threshold = 6 * RankTests.median(residuals.sorted())
                for index in residuals.indices {
                    let residual = residuals[index]
                    let relative = threshold > 0 ? min(1, residual / threshold) : (residual == 0 ? 0 : 1)
                    let basis = 1 - relative * relative
                    robustWeights[index] = basis * basis
                }
            }
        }
        let estimates = fitted.map { $0 * scale }
        guard estimates.allSatisfy(\.isFinite) else { throw Statistics.rangeError }
        return Fit(values: estimates, interpolated: spacing > 1)
    }
}
