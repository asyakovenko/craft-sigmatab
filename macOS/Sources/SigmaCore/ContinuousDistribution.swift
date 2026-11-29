import Foundation

public enum ContinuousDistribution: String, CaseIterable, Sendable {
    case normal = "NORMAL", uniform = "UNIFORM", exponential = "EXPONENTIAL"
    case logistic = "LOGISTIC", laplace = "LAPLACE", cauchy = "CAUCHY"
    case lognormal = "LNORMAL", loglogistic = "LLOGISTIC"
    case weibull = "WEIBULL", gamma = "GAMMA"
    case largestExtreme = "LEXTREME", smallestExtreme = "SEXTREME"

    public var title: String {
        switch self {
        case .largestExtreme: CapabilityDistribution.largestExtreme.title
        case .smallestExtreme: CapabilityDistribution.smallestExtreme.title
        case .lognormal: CapabilityDistribution.lognormal.title
        case .loglogistic: CapabilityDistribution.loglogistic.title
        case .weibull: "Распределение Вейбулла"
        case .gamma: "Гамма-распределение"
        case .normal: "Нормальное"
        case .uniform: "Равномерное"
        case .exponential: "Экспоненциальное"
        case .logistic: "Логистическое"
        case .laplace: "Распределение Лапласа"
        case .cauchy: "Распределение Коши"
        }
    }

    public var fullTitle: String { [.laplace, .cauchy, .weibull, .gamma].contains(self) ? title : title + " распределение" }

    public var labels: (first: String, second: String) {
        switch self {
        case .weibull, .gamma: ("Форма", "Масштаб")
        case .normal: ("Среднее", "Стандартное отклонение")
        case .uniform: ("Нижняя граница", "Верхняя граница")
        case .exponential: ("Масштаб", "Порог")
        case .logistic, .laplace, .cauchy, .largestExtreme, .smallestExtreme, .lognormal, .loglogistic: ("Положение", "Масштаб")
        }
    }

    public var hasOptionalThreshold: Bool { [.lognormal, .loglogistic, .weibull, .gamma].contains(self) }

    public var defaults: (first: Double, second: Double) {
        switch self {
        case .exponential: (1, 0)
        case .weibull, .gamma: (1, 1)
        default: (0, 1)
        }
    }

    func validate(first: Double, second: Double) throws {
        if [.weibull, .gamma].contains(self), first <= 0 { throw SigmaError.invalid("Форма должна быть больше нуля.") }
        switch self {
        case .normal:
            guard second > 0 else { throw SigmaError.invalid("Стандартное отклонение должно быть больше нуля.") }
        case .uniform:
            guard first < second else { throw SigmaError.invalid("Нижняя граница должна быть меньше верхней.") }
        default:
            let scale = self == .exponential ? first : second
            guard scale > 0 else { throw SigmaError.invalid("Масштаб должен быть больше нуля.") }
        }
    }

    func calculate(_ verb: String, x: Double, first: Double, second: Double, threshold: Double) throws -> Double {
        let result: Double
        switch self {
        case .largestExtreme, .smallestExtreme, .lognormal, .loglogistic, .weibull, .gamma:
            let model: CapabilityDistribution.Fit
            switch self {
            case .weibull, .gamma:
                if verb == "PDF", x == threshold {
                    if first == 1 { return 1 / second }
                    return first < 1 ? .infinity : 0
                }
                model = .init(self == .gamma ? .shiftedGamma : .shiftedWeibull, [first, second, threshold])
            case .lognormal: model = .init(.shiftedLognormal, [first, second, threshold])
            case .loglogistic: model = .init(.shiftedLoglogistic, [first, second, threshold])
            default: model = .init(self == .largestExtreme ? .largestExtreme : .smallestExtreme, [first, second])
            }
            switch verb {
            case "PDF": return model.density(x)
            case "CDF": return try model.tails(x).lower
            default:
                guard (0...1).contains(x) else { return .nan }
                return try model.quantile(x)
            }
        case .cauchy:
            if verb == "PDF" || verb == "CDF" {
                let delta = x - first
                // Rescale both atan2 arguments if the subtraction overflowed.
                let distance = delta.isFinite ? abs(delta) : abs(x / 2 - first / 2)
                let scale = delta.isFinite ? second : second / 2
                if verb == "CDF" {
                    let tail = atan2(scale, distance) / Double.pi
                    return x < first ? tail : 1 - tail
                }
                let largest = max(distance, scale)
                let ratio = min(distance, scale) / largest
                let logRadius = log(largest) + (delta.isFinite ? 0 : log(2.0))
                return exp(log(second) - log(Double.pi) - 2 * logRadius - log1p(ratio * ratio))
            }
            guard x > 0, x < 1 else { return .nan }
            if (0.25...0.75).contains(x) {
                return first.addingProduct(second, tan(Double.pi * (x - 0.5)))
            }
            let offset = second / tan(Double.pi * min(x, 1 - x))
            return x < 0.5 ? first - offset : first + offset
        case .uniform:
            let lower = first, upper = second
            let width = upper - lower
            switch verb {
            case "PDF":
                let density = width.isFinite ? 1 / width : 0.5 / (upper / 2 - lower / 2)
                result = (lower...upper).contains(x) ? density : 0
            case "CDF":
                if x <= lower { result = 0 }
                else if x >= upper { result = 1 }
                else { result = width.isFinite ? (x - lower) / width : (x / 2 - lower / 2) / (upper / 2 - lower / 2) }
            default:
                guard (0...1).contains(x) else { return .nan }
                if x == 0 { result = lower }
                else if x == 1 { result = upper }
                else { result = width.isFinite ? lower.addingProduct(x, width) : lower * (1 - x) + upper * x }
            }
        case .logistic, .laplace:
            if verb == "PDF" || verb == "CDF" {
                let z = Self.standardize(x, location: first, scale: second)
                let tail = exp(-abs(z))
                if self == .logistic {
                    result = verb == "PDF" ? exp(-abs(z) - 2 * log1p(tail) - log(second))
                        : (z < 0 ? tail : 1) / (1 + tail)
                } else {
                    result = verb == "PDF" ? exp(-abs(z) - log(2.0) - log(second))
                        : (z < 0 ? tail / 2 : 1 - tail / 2)
                }
            } else {
                guard x > 0, x < 1 else { return .nan }
                let quantile = self == .logistic ? log(x) - log1p(-x)
                    : (x <= 0.5 ? log(2 * x) : -log(2 * (1 - x)))
                result = first.addingProduct(second, quantile)
            }
        case .normal:
            if verb == "PDF" || verb == "CDF" {
                let z = Self.standardize(x, location: first, scale: second)
                result = verb == "PDF" ? exp(-z * z / 2 - log(second) - log(2 * Double.pi) / 2) : erfc(-z / sqrt(2)) / 2
            } else {
                guard x > 0, x < 1 else { return .nan }
                result = first.addingProduct(second, Statistics.normalQuantile(x))
            }
        case .exponential:
            let scale = first, threshold = second
            if verb == "PDF" || verb == "CDF" {
                guard x >= threshold else { return 0 }
                let z = Self.standardize(x, location: threshold, scale: scale)
                result = verb == "PDF" ? exp(-z - log(scale)) : -expm1(-z)
            } else {
                guard x >= 0, x < 1 else { return .nan }
                result = threshold.addingProduct(-scale, log1p(-x))
            }
        }
        return result
    }

    static func standardize(_ value: Double, location: Double, scale: Double) -> Double {
        let difference = value - location
        return difference.isFinite ? difference / scale : value / scale - location / scale
    }
}
