import Foundation

public enum ContinuousDistribution: String, CaseIterable, Sendable {
    case normal = "NORMAL", uniform = "UNIFORM", exponential = "EXPONENTIAL"

    public var title: String {
        switch self {
        case .normal: "Нормальное"
        case .uniform: "Равномерное"
        case .exponential: "Экспоненциальное"
        }
    }

    public var labels: (first: String, second: String) {
        switch self {
        case .normal: ("Среднее", "Стандартное отклонение")
        case .uniform: ("Нижняя граница", "Верхняя граница")
        case .exponential: ("Масштаб", "Порог")
        }
    }

    public var defaults: (first: Double, second: Double) { self == .exponential ? (1, 0) : (0, 1) }

    func validate(first: Double, second: Double) throws {
        switch self {
        case .normal where second <= 0: throw SigmaError.invalid("Стандартное отклонение должно быть больше нуля.")
        case .uniform where first >= second: throw SigmaError.invalid("Нижняя граница должна быть меньше верхней.")
        case .exponential where first <= 0: throw SigmaError.invalid("Масштаб должен быть больше нуля.")
        default: break
        }
    }

    func calculate(_ verb: String, x: Double, first: Double, second: Double) -> Double {
        let result: Double
        switch self {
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
        case .normal:
            if verb == "PDF" || verb == "CDF" {
                let difference = x - first
                let z = difference.isFinite ? difference / second : x / second - first / second
                result = verb == "PDF" ? exp(-z * z / 2 - log(second) - log(2 * Double.pi) / 2) : erfc(-z / sqrt(2)) / 2
            } else {
                guard x > 0, x < 1 else { return .nan }
                result = first.addingProduct(second, Statistics.normalQuantile(x))
            }
        case .exponential:
            let scale = first, threshold = second
            if verb == "PDF" || verb == "CDF" {
                guard x >= threshold else { return 0 }
                let difference = x - threshold
                let z = difference.isFinite ? difference / scale : x / scale - threshold / scale
                result = verb == "PDF" ? exp(-z - log(scale)) : -expm1(-z)
            } else {
                guard x >= 0, x < 1 else { return .nan }
                result = threshold.addingProduct(-scale, log1p(-x))
            }
        }
        return result
    }
}
