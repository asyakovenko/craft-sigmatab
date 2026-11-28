import Foundation

public struct MedianInterval: Codable, Equatable, Sendable {
    public let lower: Double
    public let upper: Double
    public let confidence: Double

    static func interpolated(_ sorted: [Double], confidence: Double) throws -> Self {
        try signIntervals(sorted, confidence: confidence).interpolated
    }

    static func signIntervals(_ sorted: [Double], confidence: Double) throws
    -> (narrower: Self?, interpolated: Self, wider: Self?, outerRank: Int) {
        let n = sorted.count
        let target = (1 - confidence) / 2
        let widestTail = exp2(-Double(n))
        if target <= widestTail || n < 2 {
            return (nil, Self(lower: sorted[0], upper: sorted[n - 1], confidence: max(0, 1 - 2 * widestTail)), nil, 1)
        }
        func tail(_ cutoff: Int) throws -> Double {
            if cutoff == 0 { return widestTail }
            if n > 50 {
                let z = (Double(cutoff) + 0.5 - Double(n) / 2) / (sqrt(Double(n)) / 2)
                return erfc(-z / sqrt(2)) / 2
            }
            return try StudentT.regularizedBeta(0.5, a: Double(n - cutoff), b: Double(cutoff + 1))
        }
        var low = 1, high = n / 2
        while low < high {
            let mid = (low + high + 1) / 2
            if try tail(mid - 1) <= target { low = mid } else { high = mid - 1 }
        }
        let rank = low
        let outer = try tail(rank - 1), inner = try tail(rank)
        // Hettmansperger–Sheather interpolates the adjacent order statistics.
        let distance = max(0, target - outer)
        let ratio = Double(rank) / Double(n - rank)
        let fraction = distance / (distance + ratio * max(0, inner - target))
        let narrowLower = min(n - rank - 1, rank)
        let narrowUpper = max(n - rank - 1, rank)
        let lower = (1 - fraction) * sorted[rank - 1] + fraction * sorted[narrowLower]
        let upper = (1 - fraction) * sorted[n - rank] + fraction * sorted[narrowUpper]
        guard lower.isFinite, upper.isFinite else { throw Statistics.rangeError }
        let narrower = rank <= n - rank - 1
            ? Self(lower: sorted[narrowLower], upper: sorted[narrowUpper], confidence: max(0, 1 - 2 * inner)) : nil
        let wider = Self(lower: sorted[rank - 1], upper: sorted[n - rank], confidence: 1 - 2 * outer)
        return (narrower, Self(lower: lower, upper: upper, confidence: confidence), wider, rank)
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
