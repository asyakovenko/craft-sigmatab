import Foundation

public enum ContinuousDistribution: String, CaseIterable, Sendable {
    case normal = "NORMAL", uniform = "UNIFORM", exponential = "EXPONENTIAL"
    case logistic = "LOGISTIC", laplace = "LAPLACE"
    case largestExtreme = "LEXTREME", smallestExtreme = "SEXTREME"

    public var title: String {
        switch self {
        case .largestExtreme: CapabilityDistribution.largestExtreme.title
        case .smallestExtreme: CapabilityDistribution.smallestExtreme.title
        case .normal: "Нормальное"
        case .uniform: "Равномерное"
        case .exponential: "Экспоненциальное"
        case .logistic: "Логистическое"
        case .laplace: "Распределение Лапласа"
        }
    }

    public var fullTitle: String { self == .laplace ? title : title + " распределение" }

    public var labels: (first: String, second: String) {
        switch self {
        case .normal: ("Среднее", "Стандартное отклонение")
        case .uniform: ("Нижняя граница", "Верхняя граница")
        case .exponential: ("Масштаб", "Порог")
        case .logistic, .laplace, .largestExtreme, .smallestExtreme: ("Положение", "Масштаб")
        }
    }

    public var defaults: (first: Double, second: Double) { self == .exponential ? (1, 0) : (0, 1) }

    func validate(first: Double, second: Double) throws {
        switch self {
        case .normal where second <= 0: throw SigmaError.invalid("Стандартное отклонение должно быть больше нуля.")
        case .uniform where first >= second: throw SigmaError.invalid("Нижняя граница должна быть меньше верхней.")
        case .largestExtreme where second <= 0, .smallestExtreme where second <= 0, .laplace where second <= 0, .logistic where second <= 0, .exponential where first <= 0: throw SigmaError.invalid("Масштаб должен быть больше нуля.")
        default: break
        }
    }

    func calculate(_ verb: String, x: Double, first: Double, second: Double) throws -> Double {
        let result: Double
        switch self {
        case .largestExtreme, .smallestExtreme:
            let family: CapabilityDistribution = self == .largestExtreme ? .largestExtreme : .smallestExtreme
            let model = CapabilityDistribution.Fit(family, [first, second])
            switch verb {
            case "PDF": return model.density(x)
            case "CDF": return try model.tails(x).lower
            default:
                guard x > 0, x < 1 else { return .nan }
                return try model.quantile(x)
            }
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
