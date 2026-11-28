import Foundation

enum HistogramAutomaticIntervals {
    private static let steps: [(width: Double, cost: Double)] = [
        (1, 1), (1.2, 7), (1.5, 6), (2, 3), (2.5, 4),
        (3, 6), (4, 5), (5, 2), (6, 5), (8, 5)
    ]
    private static let digitCosts: [Double] = [1, 7, 5, 7, 5, 2, 5, 7, 5, 7]

    static func cutpoints(for values: [Double]) -> [Double]? {
        guard let minimum = values.min(), let maximum = values.max(), (maximum - minimum).isFinite,
              let precision = measurementPrecision(values, magnitude: max(abs(minimum), abs(maximum))) else {
            return nil
        }
        let range = minimum...maximum
        let span = maximum - minimum
        let seedCount = (span / precision.scale + 1).rounded()
        // Short decimal grids keep one midpoint at each observed measurement increment.
        if seedCount <= 10 {
            return boundaries(count: Int(seedCount), first: (minimum / precision.scale).rounded(), width: 1,
                              exponent: precision.exponent, covering: range)
        }

        let target = Int((pow(16 * Double(values.count), 1.0 / 3) + 0.5).rounded())
        let maxBins = Int(min(seedCount, Double(target + Int((0.5 * Double(target)).rounded()))))
        let minBins = min(target, maxBins)
        guard let (exponent, scale) = decimalScale(minimumWidth: span / Double(maxBins)) else {
            return nil
        }
        let mirrored = abs(minimum) > abs(maximum)
        let lower = (mirrored ? -maximum : minimum) / scale
        let upper = (mirrored ? -minimum : maximum) / scale
        guard lower.isFinite, upper.isFinite, abs(lower) <= 1e13, abs(upper) <= 1e13, upper > lower else { return nil }

        guard let axis = midpointAxis(lower: lower, upper: upper, minBins: minBins, maxBins: maxBins) else {
            return nil
        }
        var count = axis.count
        var first = mirrored ? -(axis.first + Double(count - 1) * axis.width) : axis.first
        let lowerObservation = minimum / scale
        let upperObservation = maximum / scale
        while count > 1, lowerObservation >= first + 0.5 * axis.width {
            first += axis.width
            count -= 1
        }
        while count > 1, upperObservation < first + (Double(count) - 1.5) * axis.width { count -= 1 }
        return boundaries(count: count, first: first, width: axis.width, exponent: exponent, covering: range)
    }

    private static func measurementPrecision(_ values: [Double], magnitude: Double) -> (exponent: Int, scale: Double)? {
        guard magnitude > 0 else { return (0, 1) }
        var exponent = min(290, Int(log10(magnitude)) + 1)
        var scale = pow(10.0, Double(exponent))
        let absoluteTolerance = magnitude * 5e-14
        for value in values {
            let tolerance = max(absoluteTolerance, abs(value) * 1e-12)
            while abs(value - (value / scale).rounded() * scale) > tolerance {
                guard exponent > -298 else { return nil }
                exponent -= 1
                scale = pow(10.0, Double(exponent))
            }
        }
        return (exponent, scale)
    }

    private static func boundaries(count: Int, first: Double, width: Double, exponent: Int,
                                   covering range: ClosedRange<Double>) -> [Double]? {
        guard count <= 1_000, abs(first) <= 1e13 else { return nil }
        // Integer units of 1/20 keep decimal cutpoints on the same grid as the midpoints.
        let step = Int((width * 20).rounded())
        let start = Int((first * 20).rounded()) - step / 2
        let decimal = pow(10.0, Double(abs(exponent - 2)))
        let boundaries = (0...count).map { index in
            let units = Double(start + index * step) * 5
            return exponent >= 2 ? units * decimal : units / decimal
        }
        guard boundaries.allSatisfy(\.isFinite), boundaries[0] <= range.lowerBound, boundaries[count] >= range.upperBound,
              zip(boundaries, boundaries.dropFirst()).allSatisfy({ $0 < $1 }) else { return nil }
        return boundaries
    }

    private static func decimalScale(minimumWidth: Double) -> (Int, Double)? {
        guard minimumWidth.isFinite, minimumWidth > 0 else { return nil }
        let magnitude = Int(floor(log10(minimumWidth)))
        guard (-298...290).contains(magnitude) else { return nil }
        let power = pow(10.0, Double(magnitude))
        return minimumWidth > power * 8 * (1 + 1e-12) ? (magnitude + 1, power * 10) : (magnitude, power)
    }

    private static func midpointAxis(lower: Double, upper: Double, minBins: Int, maxBins: Int)
        -> (count: Int, first: Double, width: Double)? {
        let span = upper - lower
        let padding = 0.15 * span
        let minWidth = span / Double(maxBins)
        let maxWidth = (span + 2 * padding) / Double(minBins - 1)
        let firstAllowed = Int(ceil(lower - padding - 1e-10))
        var bestScore = Double.infinity
        var axis: (Int, Double, Double)?
        for decade in [1.0, 10.0] {
            for choice in steps {
                let width = choice.width * decade
                guard width >= minWidth * (1 - 1e-12), width <= maxWidth * (1 + 1e-12) else { continue }
                let lastAllowed = Int(floor(lower + 0.5 * width + 1e-10))
                guard lastAllowed >= firstAllowed else { continue }
                for tick in firstAllowed...lastAllowed {
                    let first = Double(tick)
                    let bottom = max(minBins, Int(ceil((upper - first) / width + 0.5 - 1e-9)))
                    let top = min(maxBins, Int(floor((upper + padding - first) / width + 1 + 1e-9)))
                    guard bottom <= top else { continue }
                    let digitCost = tick == 0 ? 0 : digitCosts[abs(tick) % 10]
                    let multiple = first / width
                    let aligned = abs(multiple - multiple.rounded()) <= 1e-10
                    for count in stride(from: top, through: bottom, by: -1) {
                        let last = first + Double(count - 1) * width
                        let excess = (max(lower - first, 0) + max(last - upper, 0)) / padding
                        let uncovered = (max(first - lower, 0) + max(upper - last, 0)) / (0.5 * width)
                        let countCost = count > 11 ? 1.0 : count == 11 ? 0.5 : 0
                        let noZero = !(aligned && first <= 0 && last >= 0 && lower <= 0 && upper >= 0)
                        let score = 0.25 * (excess + uncovered) + (10_000.0 / 3) * ((choice.cost + digitCost) / 7 + countCost)
                            + (aligned ? 0 : 1e6) + (noZero ? 1e8 : 0)
                        if score < bestScore {
                            bestScore = score
                            axis = (count, first, width)
                        }
                    }
                }
            }
        }
        return axis
    }
}
