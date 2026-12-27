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
                    historical: (mean: Double?, sigma: Double)? = nil, pointLimit: Int = 600,
                    cancellation: () throws -> Void = {}) throws -> Self {
        guard sorted.count >= 2, pointLimit >= 2 else { throw Statistics.rangeError }
        try cancellation()
        let (mean, residual) = try historical?.mean.map { ($0, 0.0) } ?? Statistics.sampleCenter(sorted)
        let sigma: Double, testSigma: Double
        if let historical {
            sigma = historical.sigma
            testSigma = sigma
        } else {
            let variance = try Statistics.sampleVariance(sorted, center: mean, residual: residual)
            testSigma = sqrt(variance)
            sigma = adjustedScale ? testSigma : sqrt(variance * (1 - 1 / Double(sorted.count)))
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
            return Point(id: row, quantile: Statistics.normalQuantile(probability), value: sorted[row])
        }
        let result = Self(test: test, mean: mean, sigma: sigma, points: points)
        guard result.valid(pointLimit: pointLimit) else { throw Statistics.rangeError }
        return result
    }

    static func evaluate(sorted: [Double], cancellation: () throws -> Void) throws -> Test {
        let (sample, residual) = try Statistics.sampleMoments(sorted)
        return try evaluate(sorted: sorted, mean: sample.mean, residual: residual, sigma: sqrt(sample.variance),
                            cancellation: cancellation)
    }

    private static func evaluate(sorted: [Double], mean: Double, residual: Double, sigma: Double,
                                 cancellation: () throws -> Void) throws -> Test {
        guard sigma > 0 else { throw Statistics.rangeError }
        let n = Double(sorted.count)
        var sum = 0.0
        for i in sorted.indices {
            if i.isMultiple(of: 8192) { try cancellation() }
            let low = ((sorted[i] - mean) - residual) / sigma
            let high = ((mean - sorted[sorted.count - 1 - i]) + residual) / sigma
            sum += ((2 * Double(i) + 1) / n) * (logNormalCDF(low) + logNormalCDF(high))
        }
        let statistic = max(0, -n - sum)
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

    private static func logNormalCDF(_ z: Double) -> Double {
        if z > -35 { return log(erfc(-z / sqrt(2)) / 2) }
        let inverseSquare = 1 / (z * z)
        let factor = 1 - inverseSquare + 3 * inverseSquare * inverseSquare
        return -z * z / 2 - log(-z) - log(2 * Double.pi) / 2 + log(factor)
    }
}
