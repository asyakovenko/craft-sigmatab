import Foundation

enum GScale {
    static let allowedTickCounts = 2...100
    private static let inset = 0.5

    struct Options {
        var nMinimum = 4
        var nMaximum = 11
    }

    struct Result: Equatable, Sendable {
        let nTicks: Int
        let tMinimum: Double
        let tMaximum: Double
        let tIncrement: Double
        let sMinimum: Double
        let sMaximum: Double
    }

    static func compute(minimum: Double, maximum: Double, options: Options = Options()) -> Result? {
        guard minimum.isFinite, maximum.isFinite, minimum <= maximum,
              allowedTickCounts.contains(options.nMinimum),
              allowedTickCounts.contains(options.nMaximum),
              options.nMinimum <= options.nMaximum else { return nil }

        let lower0: Double
        let upper0: Double
        if minimum == maximum {
            let padding = minimum == 0 ? 0.5 : 0.5 * pow(10, floor(log10(abs(minimum))))
            guard padding.isFinite, padding > 0 else { return nil }
            lower0 = minimum - padding
            upper0 = maximum + padding
        } else {
            lower0 = minimum
            upper0 = maximum
        }
        guard lower0.isFinite, upper0.isFinite else { return nil }
        let span = upper0 - lower0
        guard span.isFinite, span > 0 else { return nil }

        let minimumWidth = span / (Double(options.nMaximum - 1) + 2 * inset)
        guard let (_, scale) = GraphTickSelection.decimalScale(minimumWidth: minimumWidth) else {
            return nil
        }
        let mirrored = abs(lower0) > abs(upper0)
        let lower = (mirrored ? -upper0 : lower0) / scale
        let upper = (mirrored ? -lower0 : upper0) / scale
        guard lower.isFinite, upper.isFinite, abs(lower) <= 1e13, abs(upper) <= 1e13,
              upper > lower,
              let axis = GraphTickSelection.select(lower: lower, upper: upper,
                                                   minTicks: options.nMinimum, maxTicks: options.nMaximum,
                                                   inset: inset, paddingFraction: 0.15) else { return nil }

        let first = mirrored ? -(axis.first + Double(axis.count - 1) * axis.width) : axis.first
        let magnitude = max(abs(lower0), abs(upper0))
        let tMinimum = cleanZero(first * scale, magnitude: magnitude)
        let tIncrement = axis.width * scale
        let tMaximum = cleanZero(tMinimum + Double(axis.count - 1) * tIncrement, magnitude: magnitude)
        let sMinimum = min(lower0 - 0.06 * span, tMinimum - 0.02 * span)
        let sMaximum = max(upper0 + 0.06 * span, tMaximum + 0.02 * span)
        let nTicks = axis.count
        guard nTicks >= options.nMinimum, nTicks <= options.nMaximum,
              tIncrement.isFinite, tIncrement > 0,
              tMinimum.isFinite, tMaximum.isFinite, tMaximum > tMinimum,
              sMinimum.isFinite, sMaximum.isFinite, sMaximum > sMinimum else { return nil }
        return Result(nTicks: nTicks, tMinimum: tMinimum, tMaximum: tMaximum,
                      tIncrement: tIncrement, sMinimum: sMinimum, sMaximum: sMaximum)
    }

    private static func cleanZero(_ value: Double, magnitude: Double) -> Double {
        if value == 0 { return 0 }
        return abs(value) < magnitude * 1e-12 ? 0 : value
    }
}
