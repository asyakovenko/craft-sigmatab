import Foundation

public enum CapabilityDistribution: String, CaseIterable, Codable, Sendable {
    case weibull = "WEIBULL", shiftedWeibull = "TWEIBULL"
    case lognormal = "LNORMAL", shiftedLognormal = "TLNORMAL", foldedNormal = "FNORMAL"
    case exponential = "EXPONENTIAL", shiftedExponential = "TEXPONENTIAL"
    case gamma = "GAMMA", shiftedGamma = "TGAMMA"
    case largestExtreme = "LEXTREMEVALUE", smallestExtreme = "SEXTREMEVALUE"
    case logistic = "LOGISTIC", loglogistic = "LLOGISTIC", shiftedLoglogistic = "TLLOGISTIC"

    public var title: String {
        switch base {
        case .weibull: shifted ? "Вейбулл, 3 параметра" : "Вейбулл"
        case .lognormal: shifted ? "Логнормальное, 3 параметра" : "Логнормальное"
        case .exponential: shifted ? "Экспоненциальное, 2 параметра" : "Экспоненциальное"
        case .gamma: shifted ? "Гамма, 3 параметра" : "Гамма"
        case .foldedNormal: "Свёрнутое нормальное"
        case .largestExtreme: "Максимальное экстремальное"
        case .smallestExtreme: "Минимальное экстремальное"
        case .logistic: "Логистическое"
        default: shifted ? "Логлогистическое, 3 параметра" : "Логлогистическое"
        }
    }

    public enum Parameter: String, Codable, Sendable {
        case location = "Положение", shape = "Форма", scale = "Масштаб", threshold = "Порог"
    }

    public var parameters: [Parameter] {
        let first: [Parameter] = switch base {
        case .weibull, .gamma: [.shape, .scale]
        case .exponential: [.scale]
        default: [.location, .scale]
        }
        return shifted ? first + [.threshold] : first
    }

    public var adjustedParameter: Parameter { parameters.contains(.shape) ? .shape : .scale }
    public var shifted: Bool { base != self }
    private var base: Self {
        switch self {
        case .shiftedWeibull: .weibull
        case .shiftedLognormal: .lognormal
        case .shiftedExponential: .exponential
        case .shiftedGamma: .gamma
        case .shiftedLoglogistic: .loglogistic
        default: self
        }
    }

    private var strictlyPositive: Bool { [.weibull, .lognormal, .gamma, .loglogistic].contains(base) }

    public struct Fit: Codable, Equatable, Sendable {
        public let distribution: CapabilityDistribution
        private let parameters: [Double]

        init(_ distribution: CapabilityDistribution, _ parameters: [Double]) {
            self.distribution = distribution
            self.parameters = parameters
        }

        public subscript(_ parameter: Parameter) -> Double? {
            distribution.parameters.firstIndex(of: parameter).flatMap { parameters.indices.contains($0) ? parameters[$0] : nil }
        }

        var valid: Bool {
            parameters.count == distribution.parameters.count
                && parameters.allSatisfy(\.isFinite)
                && self[.scale].map { $0 > 0 } == true && (self[.shape].map { $0 > 0 } ?? true)
                && (distribution != .foldedNormal || (self[.location] ?? -.infinity) >= 0)
        }

        public func tails(_ value: Double) throws -> (lower: Double, upper: Double) {
            guard let scale = self[.scale], scale > 0 else { throw Statistics.rangeError }
            let x = value - (self[.threshold] ?? 0)
            let location = self[.location] ?? 0, shape = self[.shape] ?? 1
            switch distribution.base {
            case .weibull, .exponential, .smallestExtreme:
                let power = distribution.base == .smallestExtreme ? exp(ContinuousDistribution.standardize(x, location: location, scale: scale))
                    : x <= 0 ? 0 : exp(shape * (log(x) - log(scale)))
                return (-expm1(-power), exp(-power))
            case .largestExtreme:
                let power = exp(-ContinuousDistribution.standardize(x, location: location, scale: scale))
                return (exp(-power), -expm1(-power))
            case .gamma:
                if x <= 0 { return (0, 1) }
                return try ChiSquare.gammaTails(x / scale, shape: shape)
            case .lognormal:
                if x <= 0 { return (0, 1) }
                let z = (log(x) - location) / scale / sqrt(2)
                return (erfc(-z) / 2, erfc(z) / 2)
            case .foldedNormal:
                if x <= 0 { return (0, 1) }
                let left = (x - location) / scale / sqrt(2), right = (x + location) / scale / sqrt(2)
                let lower = left >= 0 ? (erf(left) + erf(right)) / 2 : (erfc(-left) - erfc(right)) / 2
                return (max(0, lower), min(1, (erfc(left) + erfc(right)) / 2))
            default:
                if distribution.base == .loglogistic, x <= 0 { return (0, 1) }
                let y = distribution.base == .loglogistic ? log(x) : x
                let z = (y - location) / scale
                return (1 / (1 + exp(-z)), 1 / (1 + exp(z)))
            }
        }

        public func quantile(_ p: Double) throws -> Double {
            guard let scale = self[.scale], scale > 0, (0...1).contains(p) else { throw Statistics.rangeError }
            let location = self[.location] ?? 0, shape = self[.shape] ?? 1
            let threshold = self[.threshold] ?? 0
            if p == 0 {
                return [.largestExtreme, .smallestExtreme, .logistic].contains(distribution) ? -.infinity : threshold
            }
            if p == 1 { return .infinity }
            switch distribution.base {
            case .weibull, .exponential:
                return threshold + scale * pow(-log1p(-p), 1 / shape)
            case .gamma:
                if shape == 1 { return threshold.addingProduct(-scale, log1p(-p)) }
                func belowQuantile(_ x: Double) throws -> Bool {
                    let tails = try ChiSquare.gammaTails(x, shape: shape)
                    return p <= 0.5 ? tails.lower < p : tails.upper > 1 - p
                }
                var bound = max(1, shape)
                while try belowQuantile(bound) { bound *= 2 }
                // Positive IEEE 754 values sort by their bits, including subnormals.
                // Bisecting that order also resolves quantiles many exponents below the mean.
                var low: UInt64 = 0, high = bound.bitPattern
                while high - low > 1 {
                    let middle = low + (high - low) / 2
                    if try belowQuantile(Double(bitPattern: middle)) { low = middle } else { high = middle }
                }
                return threshold.addingProduct(scale, Double(bitPattern: high))
            case .lognormal: return threshold + exp(location + scale * Statistics.normalQuantile(p))
            case .largestExtreme: return location.addingProduct(-scale, log(-log(p)))
            case .smallestExtreme: return location.addingProduct(scale, log(-log1p(-p)))
            case .logistic: return location + scale * (log(p) - log1p(-p))
            case .loglogistic: return threshold + exp(location + scale * (log(p) - log1p(-p)))
            default:
                var low = 0.0, high = max(scale, location + scale, shape * scale)
                while high.isFinite, try tails(threshold + high).lower < p { high *= 2 }
                guard high.isFinite else { return .infinity }
                for _ in 0..<70 {
                    let middle = low + (high - low) / 2
                    if try tails(threshold + middle).lower < p { low = middle } else { high = middle }
                }
                return threshold + low + (high - low) / 2
            }
        }

        func logDensity(_ value: Double) -> Double {
            guard let scale = self[.scale], scale > 0, value.isFinite else { return -.infinity }
            let x = value - (self[.threshold] ?? 0)
            let location = self[.location] ?? 0, shape = self[.shape] ?? 1
            if distribution.strictlyPositive && x <= 0 { return -.infinity }
            let logScale = log(scale)
            switch distribution.base {
            case .weibull:
                let z = log(x) - logScale
                return log(shape) - logScale + (shape - 1) * z - exp(shape * z)
            case .exponential: return x < 0 ? -.infinity : -logScale - x / scale
            case .gamma: return (shape - 1) * (log(x) - logScale) - x / scale - lgamma(shape) - logScale
            case .lognormal:
                let z = (log(x) - location) / scale
                return -0.5 * (log(2 * Double.pi) + z * z) - logScale - log(x)
            case .largestExtreme, .smallestExtreme:
                let z = ContinuousDistribution.standardize(x, location: location, scale: scale) * (distribution.base == .largestExtreme ? -1 : 1)
                guard z.isFinite else { return -.infinity }
                return z - exp(z) - logScale
            case .foldedNormal:
                if x < 0 { return -.infinity }
                let z = (x - location) / scale
                return -0.5 * (log(2 * Double.pi) + z * z) - logScale + log1p(exp(-2 * (x / scale) * (location / scale)))
            default:
                let y = distribution.base == .loglogistic ? log(x) : x
                let z = abs((y - location) / scale)
                return -z - 2 * log1p(exp(-z)) - logScale - (distribution.base == .loglogistic ? y : 0)
            }
        }

        public func density(_ value: Double) -> Double { exp(logDensity(value)) }
    }

    func fit(_ values: [Double], fixed: Double?, threshold: Double?, historical: [Double]?,
             cancellation: () throws -> Void) throws -> Fit {
        let error = SigmaError.invalid("Проверьте данные и параметры для распределения «\(title)».")
        guard let minimum = values.min(), let maximum = values.max(), fixed.map({ $0.isFinite && $0 > 0 }) ?? true,
              threshold.map({ shifted && $0.isFinite }) ?? true else { throw error }
        if let historical {
            let fit = Fit(self, historical)
            guard fixed == nil, threshold == nil, fit.valid, supports(minimum - (fit[.threshold] ?? 0)) else { throw error }
            return fit
        }
        func estimate(_ offset: Double) throws -> Fit {
            try cancellation()
            guard supports(minimum - offset) else { throw error }
            let data = offset == 0 ? values : values.map { $0 - offset }
            let k: [Double]
            switch base {
            case .weibull:
                let result = try ControlCharts.fitEventTime(data, shape: fixed, scale: nil)
                k = [result.shape, result.scale]
            case .gamma:
                let mean = try Statistics.center(data)
                let gap = log(mean) - (try Statistics.center(data.map(log)))
                guard fixed != nil || gap > 0 else { throw error }
                let shape = try fixed ?? Self.positiveRoot { log($0) - Self.digamma($0) - gap }
                k = [shape, mean / shape]
            case .exponential:
                k = [try fixed ?? Statistics.center(data)]
            case .lognormal:
                let logs = data.map(log)
                let location = try Statistics.center(logs)
                let scale = try fixed ?? sqrt(Statistics.sampleVariance(logs, center: location) * (1 - 1 / Double(logs.count)))
                k = [location, scale]
            case .largestExtreme, .smallestExtreme:
                let sign = base == .largestExtreme ? -1.0 : 1.0
                let width = maximum - minimum
                let anchor = sign > 0 ? maximum : -minimum
                let unit = width > 0 ? width : 1
                guard (width > 0 || fixed != nil), unit.isFinite else { throw error }
                let transformed = data.map { exp((sign * $0 - anchor) / unit) }
                let result = try ControlCharts.fitEventTime(transformed, shape: fixed.map { unit / $0 }, scale: nil)
                k = [sign * (anchor + unit * log(result.scale)), unit / result.shape]
            case .foldedNormal:
                k = try Self.foldedNormal(data, fixed: fixed, cancellation: cancellation)
            default:
                let input = base == .loglogistic ? data.map(log) : data
                k = try Self.logistic(input, fixed: fixed, cancellation: cancellation)
            }
            let fit = Fit(self, shifted ? k + [offset] : k)
            guard fit.valid else { throw error }
            return fit
        }
        if let threshold { return try estimate(threshold) }
        if !shifted { return try estimate(0) }
        if base == .exponential {
            let mean = try Statistics.center(values)
            let correction = (mean - minimum) / Double(max(1, values.count - 1))
            return try estimate(minimum - correction)
        }
        let width = maximum - minimum
        guard width.isFinite, width > 0 else { throw error }
        let thresholdError = SigmaError.invalid("Порог распределения не удалось оценить. Задайте его или укажите исторические параметры.")
        if self == .shiftedGamma {
            // The threshold is determined by the first order statistic, at probability 1/(N+1).
            let probability = 1 / (Double(values.count) + 1)
            var offset = min(minimum.nextDown, minimum - 0.001 * width)
            var previousShape = 0.0, previousScale = 0.0
            for _ in 0..<200 {
                let fit = try estimate(offset)
                guard let shape = fit[.shape], let scale = fit[.scale] else { throw thresholdError }
                let distance = try Fit(.gamma, [shape, scale]).quantile(probability)
                let next = min(minimum.nextDown, minimum - distance)
                guard next.isFinite else { throw thresholdError }
                if next == offset || (abs(1 - previousShape / shape) < 0.0001
                                      && abs(1 - previousScale / scale) < 0.0001) {
                    return Fit(self, [shape, scale, next])
                }
                previousShape = shape
                previousScale = scale
                offset = next
            }
            throw thresholdError
        }
        func loss(_ point: Double) throws -> Double {
            let offset = minimum - width * exp(point)
            guard offset < minimum, offset.isFinite else { return .infinity }
            let fit = try estimate(offset)
            return -values.reduce(0) { $0 + fit.logDensity($1) } / Double(values.count)
        }
        let grid = (0...48).map { -17 + Double($0) * 0.5 }
        let losses = try grid.map(loss)
        let minima = (1..<grid.count - 1).filter { losses[$0] < losses[$0 - 1] && losses[$0] <= losses[$0 + 1] }
        guard let best = minima.min(by: { losses[$0] < losses[$1] }) else {
            throw thresholdError
        }
        let location = try Self.minimize(grid[best - 1], grid[best + 1], loss)
        return try estimate(minimum - width * exp(location))
    }

    private func supports(_ minimum: Double) -> Bool {
        if strictlyPositive { return minimum > 0 }
        return ![.exponential, .foldedNormal].contains(base) || minimum >= 0
    }

    private static func digamma(_ x: Double) -> Double {
        var a = x, adjustment = 0.0
        while a < 10 { adjustment -= 1 / a; a += 1 }
        let z = 1 / (a * a)
        return adjustment + log(a) - 0.5 / a - z * (1.0 / 12 - z * (1.0 / 120 - z * (1.0 / 252 - z / 240)))
    }

    private static func positiveRoot(_ score: (Double) -> Double) throws -> Double {
        var low = 0.0, high = 1.0
        while score(high) > 0, high < 1e12 { high *= 2 }
        guard score(high) <= 0 else { throw Statistics.rangeError }
        for _ in 0..<76 {
            let next = low + (high - low) / 2
            if score(next) > 0 { low = next } else { high = next }
        }
        return low + (high - low) / 2
    }

    private static func logistic(_ data: [Double], fixed: Double?, cancellation: () throws -> Void) throws -> [Double] {
        let average = try Statistics.center(data)
        let minimum = data.min()!, maximum = data.max()!
        func location(_ scale: Double) -> Double {
            var low = minimum, high = maximum, center = average
            for _ in 0..<50 where low < high {
                var score = 0.0, information = 0.0
                for x in data {
                    let term = tanh((x - center) / scale / 2)
                    score += term
                    information += 1 - term * term
                }
                if abs(score) <= 1e-13 * Double(data.count) { break }
                if score > 0 { low = center } else { high = center }
                let next = center + 2 * scale * score / information
                center = next > low && next < high ? next : low + (high - low) / 2
            }
            return center
        }
        if let fixed { return [location(fixed), fixed] }
        let initial = sqrt(try Statistics.sampleVariance(data, center: average)) * sqrt(3) / .pi
        guard initial > 0 else { throw Statistics.rangeError }
        let logScale = try minimize(log(initial) - 5, log(initial) + 5) { candidate in
            try cancellation()
            let scale = exp(candidate), center = location(scale)
            return candidate + data.reduce(0) { sum, x in
                let z = abs((x - center) / scale)
                return sum + z + 2 * log1p(exp(-z))
            } / Double(data.count)
        }
        return [location(exp(logScale)), exp(logScale)]
    }

    private static func foldedNormal(_ data: [Double], fixed: Double?, cancellation: () throws -> Void) throws -> [Double] {
        let peak = data.max()!
        if peak == 0, let fixed { return [0, fixed] }
        guard peak > 0 else { throw Statistics.rangeError }
        let rms = peak * sqrt(data.reduce(0) { $0 + pow($1 / peak, 2) } / Double(data.count))
        let factor = fixed == nil ? rms : (try Statistics.center(data))
        func parameters(_ q: Double) -> [Double] { [q * factor, fixed ?? (rms * sqrt(1 - q * q))] }
        func loss(_ q: Double) throws -> Double {
            try cancellation()
            let fit = Fit(.foldedNormal, parameters(q))
            return -data.reduce(0) { $0 + fit.logDensity($1) } / Double(data.count)
        }
        let grid = (0...16).map { Double($0) / 16 * (fixed == nil ? 1 - 1e-10 : 1) }
        let losses = try grid.map(loss)
        let best = losses.indices.min(by: { losses[$0] < losses[$1] })!
        let middle = try minimize(grid[max(0, best - 1)], grid[min(best + 1, grid.count - 1)], loss)
        return parameters(try loss(middle) < losses[best] ? middle : grid[best])
    }

    // Fixed-dimensional profile searches keep the fitted parameters inside their support.
    static func minimize(_ low: Double, _ high: Double, _ loss: (Double) throws -> Double) throws -> Double {
        let ratio = (sqrt(5.0) - 1) / 2
        var lower = low, upper = high
        var a = upper - ratio * (upper - lower), b = lower + ratio * (upper - lower)
        var x = try loss(a), y = try loss(b)
        for _ in 0..<58 {
            if x < y {
                upper = b; b = a; y = x
                a = upper - ratio * (upper - lower); x = try loss(a)
            } else {
                lower = a; a = b; x = y
                b = lower + ratio * (upper - lower); y = try loss(b)
            }
        }
        return lower + (upper - lower) / 2
    }
}
