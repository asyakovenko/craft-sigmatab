import Foundation

extension BinaryLogistic {
    public enum Link: String, CaseIterable, Codable, Sendable {
        case logit = "Logit"
        case normit = "Normit"
        case gompit = "Gompit"

        func intercept(events: Double, others: Double) -> Double {
            switch self {
            case .logit: return log(events / others)
            case .normit:
                let tail = min(events, others) / (events + others)
                let value = Statistics.normalQuantile(tail)
                return events > others ? -value : value
            case .gompit: return log(log1p(events / others))
            }
        }

        func evaluate(_ eta: Double) -> Evaluation {
            switch self {
            case .logit:
                let tail = log1p(exp(-abs(eta)))
                let eventLoss = tail + max(-eta, 0)
                let otherLoss = tail + max(eta, 0)
                let p = exp(-eventLoss), q = exp(-otherLoss)
                return Evaluation(eventLoss: eventLoss, otherLoss: otherLoss, slope: p * q,
                                  eventScore: q, otherScore: p, eventWeight: p * q, otherWeight: p * q)
            case .normit:
                return Self.normit(eta)
            case .gompit:
                let rate = exp(eta)
                if !rate.isFinite {
                    return Evaluation(eventLoss: 0, otherLoss: .infinity, slope: 0,
                                      eventScore: 0, otherScore: .infinity, eventWeight: 0, otherWeight: .infinity)
                }
                let loss: Double
                if rate == 0 { loss = -eta }
                else if rate < log(2) { loss = -log(-expm1(-rate)) }
                else { loss = -log1p(-exp(-rate)) }
                let ratio = rate == 0 ? 1 : rate / expm1(rate)
                let curvature = rate < 1e-4 ? rate / 2 + rate * rate / 12 : rate + ratio - 1
                return Evaluation(eventLoss: loss, otherLoss: rate, slope: exp(eta - rate),
                                  eventScore: ratio, otherScore: rate, eventWeight: ratio * curvature, otherWeight: rate)
            }
        }

        private static func normit(_ eta: Double) -> Evaluation {
            let x = abs(eta)
            let logDensity = -0.5 * x * x - 0.5 * log(2 * Double.pi)
            let logTail: Double, farScore: Double, farWeight: Double
            if x >= 32 {
                // The normal tail is φ(x) / x times this asymptotic series.
                let t = 1 / (x * x)
                let correction = 1 - t * (1 - t * (3 - t * (15 - 105 * t)))
                logTail = logDensity - log(x) + log(correction)
                farScore = x / correction
                farWeight = (1 - t * (3 - t * (15 - 105 * t))) / (correction * correction)
            } else {
                logTail = log(erfc(x / sqrt(2)) / 2)
                farScore = exp(logDensity - logTail)
                farWeight = farScore * (farScore - x)
            }
            let logNear = log1p(-exp(logTail))
            let nearScore = exp(logDensity - logNear)
            let nearWeight = nearScore == 0 ? 0 : nearScore * (nearScore + x)
            let slope = exp(logDensity)
            if eta >= 0 {
                return Evaluation(eventLoss: -logNear, otherLoss: -logTail, slope: slope,
                                  eventScore: nearScore, otherScore: farScore, eventWeight: nearWeight, otherWeight: farWeight)
            }
            return Evaluation(eventLoss: -logTail, otherLoss: -logNear, slope: slope,
                              eventScore: farScore, otherScore: nearScore, eventWeight: farWeight, otherWeight: nearWeight)
        }
    }

    struct Evaluation {
        let eventLoss: Double
        let otherLoss: Double
        let slope: Double
        let eventScore: Double
        let otherScore: Double
        let eventWeight: Double
        let otherWeight: Double

        var probability: Double { exp(-eventLoss) }
        var complement: Double { exp(-otherLoss) }
    }
}
