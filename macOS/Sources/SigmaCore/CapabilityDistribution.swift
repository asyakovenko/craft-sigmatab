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
    var base: Self {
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
        // log(fitted scale / stored scale). A high shape can magnify the last
        // bit of the scale into a different probability after reopening.
        private let weibullScaleResidual: Double?

        // For a tight cluster, log(x) and the fitted location can round to
        // the same number. Store the location relative to a sample value.
        struct LogCenter: Codable, Equatable, Sendable {
            let origin: Double
            let offset: Double
            var location: Double { log(origin) + offset }
        }
        let logCenter: LogCenter?
        let locationResidual: Double?

        init(_ distribution: CapabilityDistribution, _ parameters: [Double], logCenter: LogCenter? = nil,
             locationResidual: Double? = nil, weibullScaleResidual: Double? = nil) {
            self.locationResidual = locationResidual
            self.logCenter = logCenter
            self.weibullScaleResidual = weibullScaleResidual
            self.distribution = distribution
            self.parameters = parameters
        }

        public subscript(_ parameter: Parameter) -> Double? {
            distribution.parameters.firstIndex(of: parameter).flatMap { parameters.indices.contains($0) ? parameters[$0] : nil }
        }

        var valid: Bool {
            parameters.count == distribution.parameters.count
                && (logCenter.map { center in
                    guard [.lognormal, .loglogistic].contains(distribution.base), let location = self[.location],
                          center.origin.isFinite, center.origin > 0, (0...0.125).contains(center.offset) else { return false }
                    return abs(center.location - location) <= 2 * max(location.ulp, log(center.origin).ulp)
                } ?? true)
                && (locationResidual.map { low in
                    guard [.logistic, .smallestExtreme, .largestExtreme].contains(distribution),
                          let location = self[.location] else { return false }
                    return low.isFinite && abs(low) <= location.ulp
                } ?? true)
                && (weibullScaleResidual.map { correction in
                    guard distribution.base == .weibull, let scale = self[.scale], scale > 0 else { return false }
                    return correction.isFinite && abs(correction) <= max(64 * Double.ulpOfOne, scale.ulp / scale)
                } ?? true)
                && parameters.allSatisfy(\.isFinite)
                && self[.scale].map { $0 > 0 } == true && (self[.shape].map { $0 > 0 } ?? true)
                && (distribution != .foldedNormal || (self[.location] ?? -.infinity) >= 0)
        }

        func weibullValue(_ offset: Double, scale: Double) -> Double {
            let z = offset + (weibullScaleResidual ?? 0)
            if abs(z) < 0.5 { return scale.addingProduct(scale, expm1(z)) }
            let factor = exp(z)
            return factor.isNormal ? scale * factor : exp(log(scale) + z)
        }

        func weibullLogRatio(_ x: Double, scale: Double) -> Double {
            TwoSampleEquivalence.Sample.logRatio(x, scale) - (weibullScaleResidual ?? 0)
        }

        private func logDistance(_ x: Double, location: Double) -> Double {
            guard let logCenter, x.isFinite else { return log(x) - location }
            return TwoSampleEquivalence.Sample.logRatio(x, logCenter.origin) - logCenter.offset
        }

        private func standardized(_ x: Double, location: Double, scale: Double) -> Double {
            if distribution.base == .loglogistic { return logDistance(x, location: location) / scale }
            if let locationResidual, (x - location).isFinite { return ((x - location) - locationResidual) / scale }
            return ContinuousDistribution.standardize(x, location: location, scale: scale)
        }

        func locationScore(_ p: Double) -> Double {
            switch distribution.base {
            case .largestExtreme: return NonnormalProbabilityPlot.largestExtremeScore(p)
            case .smallestExtreme: return NonnormalProbabilityPlot.smallestExtremeScore(p)
            default: return NonnormalProbabilityPlot.logisticScore(p)
            }
        }

        public func tails(_ value: Double) throws -> (lower: Double, upper: Double) {
            guard let scale = self[.scale], scale > 0, scale.isFinite, !value.isNaN else { throw Statistics.rangeError }
            let x = value - (self[.threshold] ?? 0)
            let location = self[.location] ?? 0, shape = self[.shape] ?? 1
            switch distribution.base {
            case .weibull, .exponential, .smallestExtreme:
                if x == .infinity { return (1, 0) }
                let power = distribution.base == .smallestExtreme ? exp(standardized(x, location: location, scale: scale))
                    : x <= 0 ? 0 : exp(shape * weibullLogRatio(x, scale: scale))
                return (-expm1(-power), exp(-power))
            case .largestExtreme:
                let power = exp(-standardized(x, location: location, scale: scale))
                return (exp(-power), -expm1(-power))
            case .gamma:
                if x <= 0 { return (0, 1) }
                return try ChiSquare.gammaTails(x / scale, shape: shape)
            case .lognormal:
                if x <= 0 { return (0, 1) }
                let z = logDistance(x, location: location) / scale / sqrt(2)
                return (erfc(-z) / 2, erfc(z) / 2)
            case .foldedNormal:
                if x <= 0 { return (0, 1) }
                let left = (x - location) / scale / sqrt(2), right = (x + location) / scale / sqrt(2)
                let lower = left >= 0 ? (erf(left) + erf(right)) / 2 : (erfc(-left) - erfc(right)) / 2
                return (max(0, lower), min(1, (erfc(left) + erfc(right)) / 2))
            default:
                if distribution.base == .loglogistic, x <= 0 { return (0, 1) }
                let z = standardized(x, location: location, scale: scale)
                return (1 / (1 + exp(-z)), 1 / (1 + exp(z)))
            }
        }

        // Recover an underflowed tail before converting the probability to Z.
        // A true zero outside the support has no finite normal equivalent.
        func logTail(_ value: Double, lower: Bool) -> Double? {
            guard let pair = try? tails(value), let scale = self[.scale] else { return nil }
            let p = lower ? pair.lower : pair.upper
            if p >= Double.leastNormalMagnitude { return log(p) }
            let x = value - (self[.threshold] ?? 0)
            let location = self[.location] ?? 0
            if distribution.strictlyPositive && x <= 0 { return -.infinity }
            let logPower: Double
            switch distribution.base {
            case .lognormal:
                let z = logDistance(x, location: location) / scale
                return Statistics.logNormalCDF(lower ? z : -z)
            case .logistic, .loglogistic:
                let z = standardized(x, location: location, scale: scale)
                return lower ? z : -z
            case .largestExtreme, .smallestExtreme:
                let z = standardized(x, location: location, scale: scale)
                logPower = distribution.base == .largestExtreme ? -z : z
            case .exponential, .weibull:
                guard x > 0 else { return -.infinity }
                logPower = (self[.shape] ?? 1) * weibullLogRatio(x, scale: scale)
            default:
                return p > 0 ? log(p) : nil
            }
            // At this scale log(1 - exp(-power)) and log(power) agree.
            return lower == (distribution.base == .largestExtreme) ? -exp(logPower) : logPower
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
                if weibullScaleResidual != nil {
                    return threshold + weibullValue(log(-log1p(-p)) / shape, scale: scale)
                }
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
            case .lognormal, .loglogistic:
                let shift = scale * (distribution.base == .lognormal ? Statistics.normalQuantile(p) : locationScore(p))
                if let logCenter, abs(logCenter.offset + shift) < 0.5 {
                    let x = logCenter.origin
                    return threshold + x.addingProduct(x, expm1(logCenter.offset + shift))
                }
                return threshold + exp(location + shift)
            case .largestExtreme, .smallestExtreme, .logistic:
                let score = locationScore(p)
                if let locationResidual { return location + locationResidual.addingProduct(scale, score) }
                return location.addingProduct(scale, score)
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
            guard let scale = self[.scale], scale > 0, scale.isFinite, value.isFinite else { return -.infinity }
            let x = value - (self[.threshold] ?? 0)
            let location = self[.location] ?? 0, shape = self[.shape] ?? 1
            if distribution.strictlyPositive && x <= 0 { return -.infinity }
            let logScale = log(scale)
            switch distribution.base {
            case .weibull:
                guard x.isFinite else { return -.infinity }
                let z = weibullLogRatio(x, scale: scale)
                return log(shape) - logScale - (weibullScaleResidual ?? 0) + (shape - 1) * z - exp(shape * z)
            case .exponential: return x < 0 ? -.infinity : -logScale - x / scale
            case .gamma: return (shape - 1) * (log(x) - logScale) - x / scale - lgamma(shape) - logScale
            case .lognormal:
                let z = logDistance(x, location: location) / scale
                return -0.5 * (log(2 * Double.pi) + z * z) - logScale - log(x)
            case .largestExtreme, .smallestExtreme:
                let z = standardized(x, location: location, scale: scale) * (distribution.base == .largestExtreme ? -1 : 1)
                guard z.isFinite else { return -.infinity }
                return z - exp(z) - logScale
            case .foldedNormal:
                if x < 0 { return -.infinity }
                let z = (x - location) / scale
                return -0.5 * (log(2 * Double.pi) + z * z) - logScale + log1p(exp(-2 * (x / scale) * (location / scale)))
            default:
                let z = abs(standardized(x, location: location, scale: scale))
                return -z - 2 * log1p(exp(-z)) - logScale - (distribution.base == .loglogistic ? log(x) : 0)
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
            var residual: Double?
            var logCenter: Fit.LogCenter?
            var locationResidual: Double?
            func shiftedLocation(_ origin: Double, _ offset: Double) -> Double {
                let (location, low) = Statistics.sumParts([origin, offset])
                if low != 0 { locationResidual = low }
                return location
            }
            switch base {
            case .weibull:
                let result = try ControlCharts.fitEventTime(data, shape: fixed, scale: nil)
                k = [result.shape, result.scale]
                if result.shape > 1, let peak = data.max() {
                    let powers = data.map { exp(result.shape * TwoSampleEquivalence.Sample.logRatio($0, peak)) }
                    let offset = log(try Statistics.center(powers)) / result.shape
                    let correction = offset - TwoSampleEquivalence.Sample.logRatio(result.scale, peak)
                    if correction != 0 { residual = correction }
                }
            case .gamma:
                let mean = try Statistics.center(data)
                let gap = log(mean) - (try Statistics.center(data.map(log)))
                guard fixed != nil || gap > 0 else { throw error }
                let shape = try fixed ?? Self.positiveRoot { log($0) - Self.digamma($0) - gap }
                k = [shape, mean / shape]
            case .exponential:
                k = [try fixed ?? Statistics.center(data)]
            case .lognormal, .loglogistic:
                let origin = minimum - offset
                if maximum - minimum <= origin / 8 {
                    let logs = data.map { TwoSampleEquivalence.Sample.logRatio($0, origin) }
                    let mean: Double, scale: Double
                    if base == .loglogistic {
                        let fit = try Self.logistic(logs, fixed: fixed, cancellation: cancellation)
                        (mean, scale) = (fit[0], fit[1])
                    } else {
                        let sample = try Statistics.sampleCenter(logs)
                        mean = sample.mean
                        scale = try fixed ?? (Statistics.sampleDeviation(logs, center: mean, residual: sample.residual)
                                              * sqrt(1 - 1 / Double(logs.count)))
                    }
                    let center = Fit.LogCenter(origin: origin, offset: mean)
                    logCenter = center
                    k = [center.location, scale]
                } else if base == .loglogistic {
                    k = try Self.logistic(data.map(log), fixed: fixed, cancellation: cancellation)
                } else {
                    let logs = data.map(log)
                    let location = try Statistics.center(logs)
                    let scale = try fixed ?? sqrt(Statistics.sampleVariance(logs, center: location) * (1 - 1 / Double(logs.count)))
                    k = [location, scale]
                }
            case .largestExtreme, .smallestExtreme:
                let sign = base == .largestExtreme ? -1.0 : 1.0
                let width = maximum - minimum
                let anchor = sign > 0 ? maximum : -minimum
                let unit = width > 0 ? width : 1
                guard (width > 0 || fixed != nil), unit.isFinite else { throw error }
                let transformed = data.map { exp((sign * $0 - anchor) / unit) }
                let result = try ControlCharts.fitEventTime(transformed, shape: fixed.map { unit / $0 }, scale: nil)
                k = [shiftedLocation(sign * anchor, sign * unit * log(result.scale)), unit / result.shape]
            case .foldedNormal:
                k = try Self.foldedNormal(data, fixed: fixed, cancellation: cancellation)
            default:
                let origin = Statistics.origin(minimum: minimum, maximum: maximum)
                let input = origin == 0 ? data : data.map { $0 - origin }
                let fit = try Self.logistic(input, fixed: fixed, cancellation: cancellation)
                k = [shiftedLocation(origin, fit[0]), fit[1]]
            }
            let fit = Fit(self, shifted ? k + [offset] : k, logCenter: logCenter,
                          locationResidual: locationResidual, weibullScaleResidual: residual)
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
        // Solve the scale score directly. Adjacent log likelihoods can
        // round to the same value long before the fitted scale is accurate.
        var low = 0.0, high = maximum - minimum
        guard high > 0, high.isFinite else { throw Statistics.rangeError }
        for _ in 0..<90 where low.nextUp < high {
            try cancellation()
            let scale = low + (high - low) / 2
            let center = location(scale)
            let score = data.reduce(0.0) { sum, x in
                let z = (x - center) / scale
                return sum + z * tanh(z / 2)
            }
            if score > Double(data.count) { low = scale } else { high = scale }
        }
        return [location(high), high]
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
