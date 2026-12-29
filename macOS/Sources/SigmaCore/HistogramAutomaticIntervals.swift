import Foundation

enum HistogramAutomaticIntervals {
    static func cutpoints(for values: [Double], dotIntervalLimit: Int? = nil) -> [Double]? {
        guard let minimum = values.min(), let maximum = values.max(), (maximum - minimum).isFinite else {
            return nil
        }
        // A dense panel layout can leave space for just one bin, with no midpoint spacing.
        if dotIntervalLimit == 1, minimum < maximum { return [minimum, maximum] }
        guard let precision = measurementPrecision(values, magnitude: max(abs(minimum), abs(maximum)), span: maximum - minimum) else {
            return nil
        }
        let range = minimum...maximum
        let span = maximum - minimum
        let seedCount = (span / precision.scale + 1).rounded()
        // Short decimal grids keep one midpoint at each observed measurement increment.
        if seedCount <= Double(dotIntervalLimit ?? 10) {
            return boundaries(count: Int(seedCount), first: (minimum / precision.scale).rounded(), width: 1,
                              exponent: precision.exponent, covering: range)
        }

        let minBins: Int
        let maxBins: Int
        if let dotIntervalLimit {
            maxBins = dotIntervalLimit
            minBins = Int((0.5 * Double(maxBins) + 0.5).rounded())
        } else {
            let target = Int((pow(16 * Double(values.count), 1.0 / 3) + 0.5).rounded())
            maxBins = Int(min(seedCount, Double(target + Int((0.5 * Double(target)).rounded()))))
            minBins = min(target, maxBins)
        }
        return scaledCutpoints(covering: range, counts: minBins...maxBins, cutpointTicks: false, requested: false)
    }

    static func scaledCutpoints(covering range: ClosedRange<Double>, counts: ClosedRange<Int>,
                                cutpointTicks: Bool, requested: Bool = true) -> [Double]? {
        let center = range.lowerBound
        let radius = requested && center == range.upperBound
            ? (center == 0 ? 0.5 : 0.5 * pow(10, floor(log10(abs(center))))) : 0
        let minimum = range.lowerBound - radius, maximum = range.upperBound + radius
        let span = maximum - minimum
        let extra = cutpointTicks ? 1 : 0
        let minBins = counts.lowerBound + extra, maxBins = counts.upperBound + extra
        guard let (exponent, scale) = GraphTickSelection.decimalScale(minimumWidth: span / Double(counts.upperBound)) else {
            return nil
        }
        let mirrored = abs(minimum) > abs(maximum)
        let lower = (mirrored ? -maximum : minimum) / scale
        let upper = (mirrored ? -minimum : maximum) / scale
        guard lower.isFinite, upper.isFinite, abs(lower) <= 1e13, abs(upper) <= 1e13, upper > lower else { return nil }

        guard let axis = GraphTickSelection.select(lower: lower, upper: upper, minTicks: minBins, maxTicks: maxBins,
                                                  inset: cutpointTicks ? 0 : 0.5, paddingFraction: 0.15) else {
            return nil
        }
        var count = axis.count - extra
        var first = mirrored ? -(axis.first + Double(axis.count - 1) * axis.width) : axis.first
        if cutpointTicks { first += 0.5 * axis.width }
        if requested {
            guard let edges = boundaries(count: count, first: first, width: axis.width,
                                         exponent: exponent, covering: range) else { return nil }
            var left = 0, right = edges.count - 1
            while left + 1 < right, range.lowerBound >= edges[left + 1] ||
                    Statistics.boundedHistogramBoundary(range.lowerBound, edges[left + 1],
                                                        width: edges[left + 2] - edges[left + 1], matching: matchesBoundary) {
                left += 1
            }
            while right > left + 1, range.upperBound < edges[right - 1],
                  !Statistics.boundedHistogramBoundary(range.upperBound, edges[right - 1],
                                                       width: edges[right - 1] - edges[right - 2], matching: matchesBoundary) {
                right -= 1
            }
            return Array(edges[left...right])
        }
        // The scale routine restores observation units before testing the extreme midpoints.
        let magnitude = max(abs(minimum), abs(maximum))
        let nearer = min(abs(minimum), abs(maximum))
        let origin = nearer <= magnitude / 1e30 ? magnitude : nearer
        let normalization = origin > 1e-30 ? Int(floor(log10(origin))) : 0
        let normalizedScale = pow(10.0, Double(exponent - normalization))
        let restore = pow(10.0, Double(normalization))
        let normalizedFirst = axis.first * normalizedScale
        let normalizedWidth = axis.width * normalizedScale
        let normalizedLast = normalizedFirst + Double(axis.count - 1) * normalizedWidth
        let width = simplifiedTick(normalizedWidth * restore)
        var lowerCenter = simplifiedTick((mirrored ? -normalizedLast : normalizedFirst) * restore)
        var upperCenter = simplifiedTick((mirrored ? -normalizedFirst : normalizedLast) * restore)
        while count > 1, minimum >= lowerCenter + 0.5 * width {
            lowerCenter += width
            first += axis.width
            count -= 1
        }
        while count > 1, maximum < upperCenter - 0.5 * width {
            upperCenter -= width
            count -= 1
        }
        return boundaries(count: count, first: first, width: axis.width, exponent: exponent, covering: range)
    }

    static func matchesBoundary(_ value: Double, _ boundary: Double) -> Bool {
        abs(value - boundary) <= max(abs(value), abs(boundary)) * 1e-12 + 1e-30
    }

    private static func simplifiedTick(_ tick: Double) -> Double {
        let length = String(tick).count
        guard length >= 15 else { return tick }
        for adjacent in [tick.nextUp, tick.nextDown] where String(adjacent).count + 10 < length {
            return adjacent
        }
        return tick
    }

    private static func measurementPrecision(_ values: [Double], magnitude: Double, span: Double) -> (exponent: Int, scale: Double)? {
        guard magnitude > 0 else { return (0, 1) }
        var exponent = min(290, Int(log10(magnitude)) + 1)
        var scale = pow(10.0, Double(exponent))
        let absoluteTolerance = magnitude * 5e-14
        for value in values {
            let tolerance = min(max(absoluteTolerance, abs(value) * 1e-12), span > 0 ? span / 4 : .infinity)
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
        guard (1...1_000).contains(count), abs(first) <= 1e13 else { return nil }
        // Integer units of 1/20 keep decimal cutpoints on the same grid as the midpoints.
        let step = Int((width * 20).rounded())
        let start = Int((first * 20).rounded()) - step / 2
        let decimal = pow(10.0, Double(abs(exponent - 2)))
        let boundaries = (0...count).map { index in
            let units = Double(start + index * step) * 5
            // Round the two outside decimal ticks once. Dividing by a rounded
            // power of ten can move an edge inside the sample (CAPA 9039).
            if (index == 0 || index == count), let exact = Int(exactly: units),
               let edge = Double("\(exact)e\(exponent - 2)") { return edge }
            return exponent >= 2 ? units * decimal : units / decimal
        }
        guard boundaries.allSatisfy(\.isFinite),
              boundaries[0] <= range.lowerBound || Statistics.boundedHistogramBoundary(
                range.lowerBound, boundaries[0], width: boundaries[1] - boundaries[0], matching: matchesBoundary),
              boundaries[count] >= range.upperBound || Statistics.boundedHistogramBoundary(
                range.upperBound, boundaries[count], width: boundaries[count] - boundaries[count - 1], matching: matchesBoundary),
              zip(boundaries, boundaries.dropFirst()).allSatisfy({ $0 < $1 }) else { return nil }
        return boundaries
    }
}

enum GraphTickSelection {
    private static let steps: [(width: Double, cost: Double)] = [
        (1, 1), (1.2, 7), (1.5, 6), (2, 3), (2.5, 4),
        (3, 6), (4, 5), (5, 2), (6, 5), (8, 5)
    ]
    private static let digitCosts: [Double] = [1, 7, 5, 7, 5, 2, 5, 7, 5, 7]

    static func contourLevels(in range: ClosedRange<Double>) -> [Double]? {
        let constant = range.lowerBound
        let radius = constant == range.upperBound
            ? (constant == 0 ? 0.5 : 0.5 * pow(10, floor(log10(abs(constant))))) : 0
        let minimum = range.lowerBound - radius
        let maximum = range.upperBound + radius
        let inset = 0.99
        guard let (_, scale) = decimalScale(minimumWidth: (maximum - minimum) / (6 + 2 * inset)) else { return nil }
        let mirrored = abs(minimum) > abs(maximum)
        let lower = (mirrored ? -maximum : minimum) / scale
        let upper = (mirrored ? -minimum : maximum) / scale
        guard abs(lower) <= 1e13, abs(upper) <= 1e13, upper > lower,
              let axis = select(lower: lower, upper: upper, minTicks: 4, maxTicks: 7,
                                inset: inset, paddingFraction: 0) else { return nil }
        let first = mirrored ? -(axis.first + Double(axis.count - 1) * axis.width) : axis.first
        let tolerance = max(abs(minimum), abs(maximum)) * 1e-12
        return (0..<axis.count).map { index in
            let level = (first + Double(index) * axis.width) * scale
            return abs(level) < tolerance ? 0 : level
        }
    }

    static func decimalScale(minimumWidth: Double) -> (Int, Double)? {
        guard minimumWidth.isFinite, minimumWidth > 0 else { return nil }
        let magnitude = Int(floor(log10(minimumWidth)))
        guard (-298...290).contains(magnitude) else { return nil }
        let power = pow(10.0, Double(magnitude))
        return minimumWidth > power * 8 * (1 + 1e-12) ? (magnitude + 1, power * 10) : (magnitude, power)
    }

    static func select(lower: Double, upper: Double, minTicks: Int, maxTicks: Int, inset: Double, paddingFraction: Double)
        -> (count: Int, first: Double, width: Double)? {
        guard minTicks >= 2, maxTicks >= minTicks else { return nil }
        let span = upper - lower
        let padding = paddingFraction * span
        let minWidth = span / (Double(maxTicks - 1) + 2 * inset)
        let maxWidth = (span + 2 * padding) / Double(minTicks - 1)
        let firstAllowed = Int(ceil(lower - padding - 1e-10))
        let lastAllowed = Int(floor(lower + inset * maxWidth + 1e-10))
        guard firstAllowed <= lastAllowed else { return nil }
        var starts = (firstAllowed...lastAllowed).map { tick in
            (value: Double(tick), cost: tick == 0 ? 0 : digitCosts[abs(tick) % 10])
        }
        // A contour axis also considers the midpoint when only two decimal starts fit.
        if padding == 0, starts.count == 2 {
            starts.append((0.5 * (starts[0].value + starts[1].value), 5))
        }
        var bestScore = Double.infinity
        var axis: (Int, Double, Double)?
        var choices: [(width: Double, cost: Double)] = []
        var decade = 1.0
        while decade <= maxWidth * (1 + 1e-12) {
            for choice in steps {
                let width = choice.width * decade
                if width >= minWidth * (1 - 1e-12), width <= maxWidth * (1 + 1e-12) {
                    choices.append((width, choice.cost))
                }
            }
            decade *= 10
        }
        if choices.isEmpty {
            // With no preferred width the native scale tries the next decimal tenth.
            let width = ceil(minWidth * 10) / 10
            if width <= maxWidth { choices.append((width, 7)) }
        }
        for choice in choices {
            let width = choice.width
            for start in starts where start.value <= lower + inset * width + 1e-10 {
                let first = start.value
                let bottom = max(minTicks, Int(ceil((upper - first) / width + 1 - inset - 1e-9)))
                let rightLimit = padding > 0 && choices.count == 1 ? max(padding, width) : padding
                let top = min(maxTicks, Int(floor((upper + rightLimit - first) / width + 1 + 1e-9)))
                guard bottom <= top else { continue }
                let multiple = first / width
                let precision = padding == 0 ? max(1e-12, abs(multiple) * 1e-12) : 1e-10
                let aligned = abs(multiple - multiple.rounded()) <= precision
                for count in stride(from: top, through: bottom, by: -1) {
                    let last = first + Double(count - 1) * width
                    let excess = padding == 0 ? 0 : (max(lower - first, 0) + max(last - upper, 0)) / padding
                    let uncovered = inset == 0 ? 0 : (max(first - lower, 0) + max(upper - last, 0)) / (inset * width)
                    let countCost = count < 4 || count > 11 ? 1.0 : count == 4 || count == 11 ? 0.5 : 0
                    let noZero = !(aligned && first <= 0 && last >= 0 && lower <= 0 && upper >= 0)
                    let score = 0.25 * (excess + uncovered) + (10_000.0 / 3) * ((choice.cost + start.cost) / 7 + countCost)
                        + (aligned ? 0 : 1e6) + (noZero ? 1e8 : 0)
                    if score < bestScore {
                        bestScore = score
                        axis = (count, first, width)
                    }
                }
            }
        }
        return axis
    }
}
