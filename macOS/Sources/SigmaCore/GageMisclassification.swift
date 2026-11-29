import Foundation

public struct GageMisclassification: Codable, Equatable, Sendable {
    public let jointFalseAccept: Double
    public let jointFalseReject: Double
    public let falseAcceptGivenBad: Double?
    public let falseRejectGivenGood: Double?

    var valid: Bool {
        [jointFalseAccept, jointFalseReject].allSatisfy { (0...1).contains($0) }
            && [falseAcceptGivenBad, falseRejectGivenGood].allSatisfy { $0.map { (0...1).contains($0) } ?? true }
    }

    // Integrate over the true part value X. Conditional on X, the measured
    // value is X plus independent normal measurement error.
    static func estimate(mean: Double, partSigma: Double, gageSigma: Double,
                         lower: Double?, upper: Double?) -> Self {
        let left = (lower ?? -.infinity) - mean
        let right = (upper ?? .infinity) - mean
        func estimate(jointAccept: Double, jointReject: Double, trueBad: Double, trueGood: Double) -> Self {
            let accept = min(trueBad, max(0, jointAccept))
            let reject = min(trueGood, max(0, jointReject))
            return Self(jointFalseAccept: accept, jointFalseReject: reject,
                        falseAcceptGivenBad: trueBad > 0 ? accept / trueBad : nil,
                        falseRejectGivenGood: trueGood > 0 ? reject / trueGood : nil)
        }
        if partSigma == 0 {
            let isGood = left <= 0 && right >= 0
            let accepted = gageSigma > 0 ? interval(left / gageSigma, right / gageSigma) : (isGood ? 1 : 0)
            let rejected = gageSigma > 0 ? cdf(left / gageSigma) + cdf(-right / gageSigma) : (isGood ? 0 : 1)
            return estimate(jointAccept: isGood ? 0 : accepted,
                            jointReject: isGood ? rejected : 0,
                            trueBad: isGood ? 0 : 1, trueGood: isGood ? 1 : 0)
        }
        let a = left / partSigma, b = right / partSigma
        let trueGood = interval(a, b), trueBad = cdf(a) + cdf(-b)
        guard gageSigma > 0 else {
            return estimate(jointAccept: 0, jointReject: 0, trueBad: trueBad, trueGood: trueGood)
        }

        let scale = gageSigma / partSigma
        let bounds = [a, b].filter(\.isFinite)
        let transitions = scale.isFinite ? bounds.flatMap { bound in
            (-8...8).map { bound + Double($0) * scale }
        } : bounds
        func accept(_ z: Double) -> Double {
            interval((left - z * partSigma) / gageSigma, (right - z * partSigma) / gageSigma)
        }
        func reject(_ z: Double) -> Double {
            cdf((left - z * partSigma) / gageSigma) + cdf((z * partSigma - right) / gageSigma)
        }
        let jointAccept = NormalIntegration.integrate(from: -.infinity, to: a, transitions: transitions, probability: accept)
            + NormalIntegration.integrate(from: b, to: .infinity, transitions: transitions, probability: accept)
        let jointReject = NormalIntegration.integrate(from: a, to: b, transitions: transitions, probability: reject)
        return estimate(jointAccept: jointAccept, jointReject: jointReject, trueBad: trueBad, trueGood: trueGood)
    }

    private static func cdf(_ z: Double) -> Double { erfc(-z / sqrt(2)) / 2 }

    private static func interval(_ lower: Double, _ upper: Double) -> Double {
        lower >= 0 ? cdf(-lower) - cdf(-upper) : cdf(upper) - cdf(lower)
    }

}

enum NormalIntegration {
    private static let quadrature = [
        (0.1834346424956498, 0.3626837833783620), (0.5255324099163290, 0.3137066458778873),
        (0.7966664774136267, 0.2223810344533745), (0.9602898564975363, 0.1012285362903763)
    ]

    static func integrate(from a: Double, to b: Double, transitions: [Double],
                                  probability: (Double) throws -> Double) rethrows -> Double {
        // Beyond this range the standard normal tail underflows in Double.
        let lower = max(a, -38.5), upper = min(b, 38.5)
        guard lower < upper else { return 0 }
        let cuts = [lower] + Set(transitions.filter { lower < $0 && $0 < upper }).sorted() + [upper]
        func integrand(_ z: Double) throws -> Double { try exp(-z * z / 2) * probability(z) / sqrt(2 * .pi) }
        var sum = 0.0
        for (left, right) in zip(cuts, cuts.dropFirst()) {
            let sections = max(1, Int(ceil((right - left) / 0.5)))
            let width = (right - left) / Double(sections)
            let half = width / 2
            for index in 0..<sections {
                let center = left + (Double(index) + 0.5) * width
                for (node, weight) in quadrature {
                    sum += try half * weight * (integrand(center - node * half) + integrand(center + node * half))
                }
            }
        }
        return sum
    }
}
