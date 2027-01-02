import Foundation

public struct NormalProbabilityPlot: Codable, Equatable, Sendable {
    public struct Test: Codable, Equatable, Sendable {
        public let statistic: Double
        public let pValue: Double

        var valid: Bool { statistic.isFinite && statistic >= 0 && (0...1).contains(pValue) }
    }

    public struct Point: Codable, Equatable, Identifiable, Sendable {
        public let id: Int
        public let quantile: Double
        public let value: Double
    }

    public let test: Test
    public let mean: Double
    public let sigma: Double
    public let points: [Point]

    public static func residuals(_ values: [Double]) -> Self? {
        guard values.count >= 2 else { return nil }
        return try? fit(sorted: values.sorted(), adjustedScale: true, medianRank: true)
    }

    var valid: Bool { valid(pointLimit: 600) }

    private func valid(pointLimit: Int) -> Bool {
        test.valid && mean.isFinite && sigma.isFinite && sigma > 0 && (2...pointLimit).contains(points.count)
            && Set(points.map(\.id)).count == points.count
            && points.allSatisfy { $0.id >= 0 && $0.quantile.isFinite && $0.value.isFinite }
    }

    static func fit(sorted: [Double], test: Test? = nil, adjustedScale: Bool = false, medianRank: Bool = false,
                    position: ReliabilityDistributionID.Position? = nil,
                    historical: (mean: Double?, sigma: Double)? = nil, pointLimit: Int = 600, displayOrigin: Double = 0,
                    cancellation: () throws -> Void = {}) throws -> Self {
        guard sorted.count >= 2, pointLimit >= 2 else { throw Statistics.rangeError }
        try cancellation()
        let (mean, residual) = try historical?.mean.map { ($0, 0.0) } ?? Statistics.sampleCenter(sorted)
        let sigma: Double, testSigma: Double
        if let historical {
            sigma = historical.sigma
            testSigma = sigma
        } else {
            testSigma = try Statistics.sampleDeviation(sorted, center: mean, residual: residual)
            sigma = adjustedScale ? testSigma : testSigma * sqrt(1 - 1 / Double(sorted.count))
        }
        let test = try test ?? evaluate(sorted: sorted, mean: mean, residual: residual, sigma: testSigma,
                                       cancellation: cancellation)
        let n = min(pointLimit, sorted.count), span = sorted.count - 1
        let pointMethod = position ?? (medianRank ? .medianRank : nil)
        let points = try (0..<n).map { index in
            if index.isMultiple(of: 8192) { try cancellation() }
            let row = index * span / (n - 1)
            let probability = pointMethod?.probability(forIndex: row, count: sorted.count)
                ?? (Double(row) + 0.625) / (Double(sorted.count) + 0.25)
            return Point(id: row, quantile: Statistics.normalQuantile(probability), value: sorted[row] + displayOrigin)
        }
        let result = Self(test: test, mean: mean + displayOrigin, sigma: sigma, points: points)
        guard result.valid(pointLimit: pointLimit) else { throw Statistics.rangeError }
        return result
    }

    static func evaluate(sorted: [Double], cancellation: () throws -> Void) throws -> Test {
        let (mean, residual) = try Statistics.sampleCenter(sorted)
        let sigma = try Statistics.sampleDeviation(sorted, center: mean, residual: residual)
        return try evaluate(sorted: sorted, mean: mean, residual: residual, sigma: sigma,
                            cancellation: cancellation)
    }

    private static func evaluate(sorted: [Double], mean: Double, residual: Double, sigma: Double,
                                 cancellation: () throws -> Void) throws -> Test {
        guard sigma > 0 else { throw Statistics.rangeError }
        let n = Double(sorted.count)
        let statistic: Double
        if sorted.count > 1000 {
            // Decompose A² into its value at F_i=(i+1/2)/n plus twice the sum of
            // Bernoulli relative entropies. No subtraction of two terms of order n.
            // Midpoint sum via Barnes G (DLMF 5.17.5), remainder O(n^-5).
            let logGlaisher = 0.24875447703378426
            var sum = (log(n / 2) / 6 + 2 * logGlaisher + 7 / (1440 * n * n)) / n
            for i in sorted.indices {
                if i.isMultiple(of: 8192) { try cancellation() }
                let z = ((sorted[i] - mean) - residual) / sigma
                let u = (Double(z > 0 ? sorted.count - 1 - i : i) + 0.5) / n
                let f = erfc(abs(z) / sqrt(2)) / 2
                let delta = u - f
                let logRatio = f < u / 2 ? log(u) - Statistics.logNormalCDF(-abs(z)) : -log1p(-delta / u)
                sum += 2 * (u * logRatio - (1 - u) * log1p(delta / (1 - u)))
            }
            statistic = sum
        } else {
            var sum = 0.0
            for i in sorted.indices {
                if i.isMultiple(of: 8192) { try cancellation() }
                let low = ((sorted[i] - mean) - residual) / sigma
                let high = ((mean - sorted[sorted.count - 1 - i]) + residual) / sigma
                sum += ((2 * Double(i) + 1) / n) * (Statistics.logNormalCDF(low) + Statistics.logNormalCDF(high))
            }
            statistic = max(0, -n - sum)
        }
        return Test(statistic: statistic, pValue: andersonDarlingPValue(statistic, count: n))
    }

    static func andersonDarlingPValue(_ statistic: Double, count n: Double) -> Double {
        let a = statistic * (1 + 0.75 / n + 2.25 / (n * n))
        let p: Double
        switch a {
        case ..<0.2: p = -expm1(-13.436 + 101.14 * a - 223.73 * a * a)
        case ..<0.34: p = -expm1(-8.318 + 42.796 * a - 59.938 * a * a)
        case ..<0.6: p = exp(0.9177 - 4.279 * a - 1.38 * a * a)
        case ..<13: p = exp(1.2937 - 5.709 * a + 0.0186 * a * a)
        default: p = 0
        }
        return min(1, max(0, p))
    }
}
