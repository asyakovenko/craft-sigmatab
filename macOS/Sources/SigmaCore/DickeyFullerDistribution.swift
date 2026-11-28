import Foundation

enum DickeyFullerDistribution {
    typealias Terms = AugmentedDickeyFuller.Terms

    private struct ResponseSurface: Sendable {
        let minimum: Double
        let breakpoint: Double
        let maximum: Double
        let lower: [Double]
        let upper: [Double]
    }

    // MacKinnon (1994), unit-root response surfaces, N = 1.
    private static let surfaces = [
        ResponseSurface(minimum: -19.04, breakpoint: -1.04, maximum: .infinity,
                        lower: [0.6344, 1.2378, 0.032496], upper: [0.4797, 0.93557, -0.06999, 0.033066]),
        ResponseSurface(minimum: -18.83, breakpoint: -1.61, maximum: 2.74,
                        lower: [2.1659, 1.4412, 0.038269], upper: [1.7339, 0.93202, -0.12745, -0.010368]),
        ResponseSurface(minimum: -16.18, breakpoint: -2.89, maximum: 0.70,
                        lower: [3.2512, 1.6047, 0.049588], upper: [2.5261, 0.61654, -0.37956, -0.060285]),
        ResponseSurface(minimum: -17.17, breakpoint: -3.21, maximum: 0.54,
                        lower: [4.0003, 1.658, 0.048288], upper: [3.0778, 0.49529, -0.41477, -0.059359]),
    ]

    // MacKinnon (2010), Appendix Tables 2–4, and the earlier estimates for the no-constant case.
    private static let criticalPolynomials = [
        [[-2.56574, -2.2358, -3.627, 0], [-1.941, -0.2686, -3.365, 31.223], [-1.61682, 0.2656, -2.714, 25.364]],
        [[-3.43035, -6.5393, -16.786, -79.433], [-2.86154, -2.8903, -4.234, -40.04], [-2.56677, -1.5384, -2.809, 0]],
        [[-3.95877, -9.0531, -28.428, -134.155], [-3.41049, -4.3904, -9.036, -45.374], [-3.12705, -2.5856, -3.925, -22.38]],
        [[-4.37113, -11.5882, -35.819, -334.047], [-3.83239, -5.9057, -12.49, -118.284], [-3.55326, -3.6596, -5.293, -63.559]],
    ]

    static func pValue(_ statistic: Double, terms: Terms) -> Double {
        let surface = surfaces[terms.rawValue]
        if statistic < surface.minimum { return 0 }
        if statistic > surface.maximum { return 1 }
        let coefficients = statistic < surface.breakpoint ? surface.lower : surface.upper
        let probit = evaluate(coefficients, at: statistic)
        return 0.5 * erfc(-probit / sqrt(2))
    }

    static func critical(_ significance: Double, terms: Terms, rows: Int) -> Double? {
        guard let percentile = [0.01, 0.05, 0.10].firstIndex(of: significance) else { return nil }
        return evaluate(criticalPolynomials[terms.rawValue][percentile], at: 1 / Double(rows))
    }

    private static func evaluate(_ coefficients: [Double], at coordinate: Double) -> Double {
        coefficients.reversed().reduce(0) { $0 * coordinate + $1 }
    }
}
