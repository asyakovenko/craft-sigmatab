import Foundation

public enum ContinuousDistribution: String, CaseIterable, Codable, Sendable {
    case normal = "NORMAL", uniform = "UNIFORM", exponential = "EXPONENTIAL"
    case logistic = "LOGISTIC", laplace = "LAPLACE", cauchy = "CAUCHY"
    case lognormal = "LNORMAL", loglogistic = "LLOGISTIC"
    case weibull = "WEIBULL", gamma = "GAMMA", beta = "BETA"
    case triangular = "TRIANGULAR", binomial = "BINOMIAL", poisson = "POISSON"
    case geometric = "GEOMETRIC", negativeBinomial = "NEGBINOMIAL"
    case chiSquare = "CHISQUARE", fisher = "F", student = "T"
    case discrete = "DISCRETE"
    case integer = "INTEGER", hypergeometric = "HYPERGEOMETRIC"
    case largestExtreme = "LEXTREME", smallestExtreme = "SEXTREME"

    public var title: String {
        switch self {
        case .largestExtreme: CapabilityDistribution.largestExtreme.title
        case .smallestExtreme: CapabilityDistribution.smallestExtreme.title
        case .lognormal: CapabilityDistribution.lognormal.title
        case .loglogistic: CapabilityDistribution.loglogistic.title
        case .weibull: "Распределение Вейбулла"
        case .gamma: "Гамма-распределение"
        case .beta: "Бета-распределение"
        case .student: "Распределение Стьюдента"
        case .chiSquare: "Распределение χ²"
        case .fisher: "Распределение Фишера"
        case .discrete: "Дискретное по таблице"
        case .integer: "Дискретное равномерное"
        case .hypergeometric: "Гипергеометрическое"
        case .geometric: "Геометрическое"
        case .negativeBinomial: "Отрицательное биномиальное"
        case .binomial: "Биномиальное"
        case .poisson: "Распределение Пуассона"
        case .triangular: "Треугольное"
        case .normal: "Нормальное"
        case .uniform: "Равномерное"
        case .exponential: "Экспоненциальное"
        case .logistic: "Логистическое"
        case .laplace: "Распределение Лапласа"
        case .cauchy: "Распределение Коши"
        }
    }

    public var fullTitle: String { [.laplace, .cauchy, .weibull, .gamma, .beta, .poisson, .chiSquare, .fisher, .student].contains(self) ? title : title + " распределение" }

    public var hasTrialCountMode: Bool { self == .geometric || self == .negativeBinomial }

    public var isDiscrete: Bool { [.discrete, .geometric, .negativeBinomial, .integer, .hypergeometric, .binomial, .poisson].contains(self) }

    public var labels: (first: String, second: String?) {
        switch self {
        case .geometric: ("Вероятность события", nil)
        case .negativeBinomial: ("Вероятность события", "Требуемое число событий")
        case .fisher: ("Степени свободы числителя", "Степени свободы знаменателя")
        case .student, .chiSquare: ("Степени свободы", "Параметр нецентральности")
        case .discrete: ("Столбец значений", "Столбец вероятностей")
        case .poisson: ("Среднее", nil)
        case .binomial: ("Число испытаний", "Вероятность события")
        case .beta: ("Первый параметр формы", "Второй параметр формы")
        case .weibull, .gamma: ("Форма", "Масштаб")
        case .normal: ("Среднее", "Стандартное отклонение")
        case .triangular: ("Нижняя граница", "Мода")
        case .hypergeometric: ("Размер совокупности", "Число событий в совокупности")
        case .integer, .uniform: ("Нижняя граница", "Верхняя граница")
        case .exponential: ("Масштаб", "Порог")
        case .logistic, .laplace, .cauchy, .largestExtreme, .smallestExtreme, .lognormal, .loglogistic: ("Положение", "Масштаб")
        }
    }

    public var hasOptionalThreshold: Bool { [.lognormal, .loglogistic, .weibull, .gamma].contains(self) }

    public var thirdLabel: String? {
        switch self {
        case .fisher: "Параметр нецентральности"
        case .hypergeometric: "Размер выборки"
        case .triangular: "Верхняя граница"
        default: hasOptionalThreshold ? "Порог" : nil
        }
    }

    public var defaults: (first: Double, second: Double) {
        switch self {
        case .integer: (1, 6)
        case .hypergeometric: (50, 10)
        case .geometric: (0.5, 1)
        case .negativeBinomial: (0.5, 5)
        case .student, .chiSquare, .poisson: (1, 0)
        case .binomial: (10, 0.5)
        case .triangular: (0, 0.5)
        case .exponential: (1, 0)
        case .weibull, .gamma, .beta, .fisher: (1, 1)
        default: (0, 1)
        }
    }

    func validate(first: Double, second: Double, third: Double) throws {
        if [.weibull, .gamma].contains(self), first <= 0 { throw SigmaError.invalid("Форма должна быть больше нуля.") }
        switch self {
        case .geometric, .negativeBinomial:
            guard first > 0, first <= 1 else { throw SigmaError.invalid("Вероятность события должна быть больше 0 и не больше 1.") }
            guard second >= 1, Int(exactly: second) != nil else { throw SigmaError.invalid("Требуемое число событий должно быть целым положительным числом.") }
        case .integer:
            guard Int(exactly: first) != nil, Int(exactly: second) != nil, first <= second else {
                throw SigmaError.invalid("Укажите целые границы в порядке возрастания.")
            }
        case .hypergeometric:
            guard Int(exactly: first) != nil, Int(exactly: second) != nil, Int(exactly: third) != nil,
                  first >= 1, second >= 0, second <= first, third >= 1, third <= first else {
                throw SigmaError.invalid("Укажите целые значения. Число событий и размер выборки должны укладываться в размер совокупности.")
            }
        case .fisher:
            guard first > 0, second > 0, third >= 0 else {
                throw SigmaError.invalid("Степени свободы должны быть положительными, параметр нецентральности — неотрицательным.")
            }
        case .student:
            guard first > 0 else { throw SigmaError.invalid("Степени свободы должны быть положительными.") }
        case .chiSquare:
            guard first > 0, second >= 0 else { throw SigmaError.invalid("Степени свободы должны быть положительными, параметр нецентральности — неотрицательным.") }
        case .poisson:
            guard first > 0 else { throw SigmaError.invalid("Среднее должно быть больше нуля.") }
        case .binomial:
            guard let n = Int(exactly: first), n > 0, (0...1).contains(second) else {
                throw SigmaError.invalid("Укажите целое положительное число испытаний и вероятность события от 0 до 1.")
            }
        case .triangular:
            guard first < third, first <= second, second <= third else {
                throw SigmaError.invalid("Нижняя граница должна быть меньше верхней, а мода должна лежать между границами.")
            }
        case .beta:
            guard first > 0, second > 0 else { throw SigmaError.invalid("Оба параметра формы должны быть больше нуля.") }
        case .normal:
            guard second > 0 else { throw SigmaError.invalid("Стандартное отклонение должно быть больше нуля.") }
        case .uniform:
            guard first < second else { throw SigmaError.invalid("Нижняя граница должна быть меньше верхней.") }
        default:
            let scale = self == .exponential ? first : second
            guard scale > 0 else { throw SigmaError.invalid("Масштаб должен быть больше нуля.") }
        }
    }

    func calculate(_ verb: String, x: Double, first: Double, second: Double, third: Double) throws -> Double {
        let result: Double
        switch self {
        case .largestExtreme, .smallestExtreme, .lognormal, .loglogistic, .weibull, .gamma:
            let model: CapabilityDistribution.Fit
            switch self {
            case .weibull, .gamma:
                if verb == "PDF", x == third {
                    if first == 1 { return 1 / second }
                    return first < 1 ? .infinity : 0
                }
                model = .init(self == .gamma ? .shiftedGamma : .shiftedWeibull, [first, second, third])
            case .lognormal: model = .init(.shiftedLognormal, [first, second, third])
            case .loglogistic: model = .init(.shiftedLoglogistic, [first, second, third])
            default: model = .init(self == .largestExtreme ? .largestExtreme : .smallestExtreme, [first, second])
            }
            switch verb {
            case "PDF": return model.density(x)
            case "CDF": return try model.tails(x).lower
            default:
                guard (0...1).contains(x) else { return .nan }
                return try model.quantile(x)
            }
        case .geometric, .negativeBinomial:
            // x counts failures here. The command handler converts total trials at the boundary.
            let p = first, events = second
            if verb == "PDF" {
                guard x >= 0, x == floor(x) else { return 0 }
                if p == 1 { return x == 0 ? 1 : 0 }
                if events == 1 { return p * exp(x * log1p(-p)) }
                if x == 0 { return pow(p, events) }
                return exp(lgamma(x + events) - lgamma(events) - lgamma(x + 1) + events * log(p) + x * log1p(-p))
            }
            func tails(_ k: Double) throws -> (lower: Double, upper: Double) {
                if events == 1 {
                    let logTail = (k + 1) * log1p(-p)
                    return (-expm1(logTail), exp(logTail))
                }
                if p == 0.5, k + 1 == events { return (0.5, 0.5) }
                let lower = try StudentT.regularizedBeta(p, a: events, b: k + 1)
                if lower < 0.5 || 1 - p == 1 { return (lower, 1 - lower) }
                return (lower, try StudentT.regularizedBeta(1 - p, a: k + 1, b: events))
            }
            if verb == "CDF" {
                if x < 0 { return 0 }
                if p == 1 { return 1 }
                return try tails(floor(x)).lower
            }
            guard (0...1).contains(x) else { return .nan }
            if x == 0 || p == 1 { return 0 }
            if x == 1 { return .nan }
            if events == 1 {
                let candidate = max(0, ceil(log1p(-x) / log1p(-p)) - 1)
                if candidate > 0, try tails(candidate - 1).lower >= x { return candidate - 1 }
                return try tails(candidate).lower < x ? candidate + 1 : candidate
            }
            func belowQuantile(_ k: Int) throws -> Bool {
                let t = try tails(Double(k))
                return x <= 0.5 ? t.lower < x : t.upper > 1 - x && t.lower != x
            }
            var low = 0, high = 1
            while try belowQuantile(high) {
                guard high <= Int.max / 2 else { throw Statistics.rangeError }
                high *= 2
            }
            while low < high {
                let middle = low + (high - low) / 2
                if try belowQuantile(middle) { low = middle + 1 } else { high = middle }
            }
            return Double(low)
        case .fisher:
            let a = first / 2, b = second / 2
            if verb == "PDF" {
                if x < 0 { return 0 }
                if x == 0 { return a == 1 ? 1 : (a < 1 ? .infinity : 0) }
                let logRatio = log(x) + log(first) - log(second)
                let normalizer = StudentT.logBetaNormalizer(a, b)
                let logShape = logRatio <= 0 ? a * logRatio : -b * logRatio
                return exp(normalizer + logShape - (a + b) * log1p(exp(-abs(logRatio))) - log(x))
            }
            func tail(_ value: Double, upper: Bool) throws -> Double {
                if value <= 0 { return upper ? 1 : 0 }
                let logRatio = log(value) + log(first) - log(second)
                let small = exp(-abs(logRatio))
                let z = small / (1 + small)
                return try ChiSquare.poissonMixture(mean: third / 2) { k in
                    let shape = a + Double(k)
                    // Complement the probability when that loses fewer digits than forming 1 - z.
                    if logRatio <= 0 {
                        let lower = try StudentT.regularizedBeta(z, a: shape, b: b)
                        if !upper || 1 - lower >= z || 1 - z == 1 { return upper ? 1 - lower : lower }
                        return try StudentT.regularizedBeta(1 - z, a: b, b: shape)
                    }
                    let right = try StudentT.regularizedBeta(z, a: b, b: shape)
                    if upper || 1 - right >= z || 1 - z == 1 { return upper ? right : 1 - right }
                    return try StudentT.regularizedBeta(1 - z, a: shape, b: b)
                }
            }
            if verb == "CDF" || verb == "SF" { return try tail(x, upper: verb == "SF") }
            return try ChiSquare.positiveQuantile(x, initialBound: 1 + third / first, tail: tail)
        case .student:
            if verb == "PDF" {
                let r = abs(x) / sqrt(first)
                let logTerm = r > 1 ? 2 * log(r) + log1p(1 / r / r) : log1p(r * r)
                return exp(StudentT.logBetaNormalizer(first / 2, 0.5) - log(first) / 2 - (first + 1) / 2 * logTerm)
            }
            if verb == "CDF" {
                return second == 0 ? try StudentT.survival(-x, df: first) : try StudentT.noncentralTail(x, df: first, delta: second, upper: false)
            }
            guard x > 0, x < 1 else { return .nan }
            return second == 0 ? try -StudentT.inverseSurvival(x, df: first) : try StudentT.noncentralQuantile(x, df: first, delta: second)
        case .chiSquare:
            if second == 0 {
                return try Self.gamma.calculate(verb, x: x, first: first / 2, second: 2, third: 0)
            }
            if verb == "CDF" { return try ChiSquare.noncentralProbability(x, df: first, lambda: second) }
            return try ChiSquare.noncentralQuantile(x, df: first, lambda: second)
        case .discrete:
            throw SigmaError.invalid("Укажите столбцы значений и вероятностей.")
        case .integer:
            let count = second - first + 1
            if verb == "PDF" { return x == floor(x) && (first...second).contains(x) ? 1 / count : 0 }
            if verb == "CDF" {
                if x < first { return 0 }
                if x >= second { return 1 }
                return (floor(x) - first + 1) / count
            }
            guard (0...1).contains(x) else { return .nan }
            if x == 0 { return first }
            if x == 1 { return second }
            let offset = floor(x * count)
            return min(second, first + (offset / count >= x ? offset - 1 : offset))
        case .hypergeometric:
            let population = Int(first), events = Int(second), sample = Int(third)
            var low = max(0, sample - (population - events)), high = min(sample, events)
            func probability(_ k: Int, exact: Bool = false) -> Double {
                AcceptanceSampling.hypergeometricProbability(n: sample, c: k, population: population, defects: events, exact: exact)
            }
            if verb == "PDF" {
                guard let k = Int(exactly: x) else { return 0 }
                return probability(k, exact: true)
            }
            if verb == "CDF" {
                if x < Double(low) { return 0 }
                if x >= Double(high) { return 1 }
                return probability(Int(x))
            }
            guard (0...1).contains(x) else { return .nan }
            if x == 1 { return Double(high) }
            while low < high {
                let mid = low + (high - low) / 2
                if probability(mid) < x { low = mid + 1 } else { high = mid }
            }
            return Double(low)
        case .poisson:
            let mean = first
            if verb == "PDF" {
                guard x >= 0, x.rounded(.down) == x else { return 0 }
                return exp(x * log(mean) - mean - lgamma(x + 1))
            }
            if verb == "CDF" {
                guard x >= 0 else { return 0 }
                return try ChiSquare.gammaTails(mean, shape: floor(x) + 1).upper
            }
            guard x >= 0, x < 1 else { return .nan }
            if x == 0 { return 0 }
            func belowQuantile(_ k: Int) throws -> Bool {
                let tails = try ChiSquare.gammaTails(mean, shape: Double(k) + 1)
                return x <= 0.5 ? tails.upper < x : tails.lower > 1 - x && tails.upper != x
            }
            guard var high = Int(exactly: ceil(mean)) else { throw Statistics.rangeError }
            while try belowQuantile(high) {
                guard high <= Int.max / 2 else { throw Statistics.rangeError }
                high *= 2
            }
            var low = 0
            while low < high {
                let middle = low + (high - low) / 2
                if try belowQuantile(middle) { low = middle + 1 } else { high = middle }
            }
            return Double(low)
        case .binomial:
            let n = Int(first), p = second
            if verb == "PDF" {
                guard let k = Int(exactly: x), (0...n).contains(k) else { return 0 }
                if p == 0 { return k == 0 ? 1 : 0 }
                if p == 1 { return k == n ? 1 : 0 }
                if k == 0 { return exp(first * log1p(-p)) }
                if k == n { return pow(p, first) }
                let logChoose = lgamma(first + 1) - lgamma(x + 1) - lgamma(Double(n - k) + 1)
                return exp(logChoose + x * log(p) + Double(n - k) * log1p(-p))
            }
            if verb == "CDF" {
                if x < 0 { return 0 }
                if x >= first { return 1 }
                return try Self.binomialTails(Int(x), n: n, p: p).lower
            }
            guard (0...1).contains(x) else { return .nan }
            if p == 0 || x == 0 { return 0 }
            if p == 1 || x == 1 { return first }
            var low = 0, high = n
            while low < high {
                let mid = low + (high - low) / 2
                let tails = try Self.binomialTails(mid, n: n, p: p)
                let below = x <= 0.5 ? tails.lower < x : tails.upper > 1 - x
                if below && tails.lower != x { low = mid + 1 } else { high = mid }
            }
            return Double(low)
        case .triangular:
            let lower = first, mode = second, upper = third
            let width = upper - lower
            // Rescale distances only when subtracting the two endpoints overflows.
            func fraction(_ a: Double, _ b: Double, over c: Double, _ d: Double) -> Double {
                let span = c - d
                return span.isFinite ? (a - b) / span : (a / 2 - b / 2) / (c / 2 - d / 2)
            }
            if verb == "PDF" {
                guard (lower...upper).contains(x) else { return 0 }
                let height = width.isFinite ? 2 / width : 1 / (upper / 2 - lower / 2)
                if x == mode { return height }
                let slope = x < mode ? fraction(x, lower, over: mode, lower) : fraction(upper, x, over: upper, mode)
                return slope == 0 ? 0 : height * slope
            }
            if verb == "CDF" {
                if x <= lower { return 0 }
                if x >= upper { return 1 }
                let t = fraction(x, lower, over: upper, lower)
                if x <= mode { return t * fraction(x, lower, over: mode, lower) }
                return t + fraction(upper, x, over: upper, lower) * fraction(x, mode, over: upper, mode)
            }
            guard (0...1).contains(x) else { return .nan }
            if x == 0 { return lower }
            if x == 1 { return upper }
            let peak = fraction(mode, lower, over: upper, lower)
            let t: Double
            if x <= peak { t = sqrt(x) * sqrt(peak) }
            else {
                let remainder = sqrt(1 - x) * sqrt(fraction(upper, mode, over: upper, lower))
                t = (x + (1 - x) * peak) / (1 + remainder)
            }
            return width.isFinite ? lower.addingProduct(t, width) : lower * (1 - t) + upper * t
        case .beta:
            if verb == "CDF" { return try StudentT.regularizedBeta(x, a: first, b: second) }
            if verb == "PDF" {
                guard (0...1).contains(x) else { return 0 }
                if x == 0 || x == 1 {
                    let shape = x == 0 ? first : second
                    if shape == 1 { return x == 0 ? second : first }
                    return shape < 1 ? .infinity : 0
                }
                let logNormalizer = StudentT.logBetaNormalizer(first, second)
                return exp(logNormalizer + (first - 1) * log(x) + (second - 1) * log1p(-x))
            }
            guard (0...1).contains(x) else { return .nan }
            if x == 0 || x == 1 { return x }
            if first == 1 { return -expm1(log1p(-x) / second) }
            if second == 1 { return pow(x, 1 / first) }
            // Bisect the ordered floating-point values to also resolve tiny lower quantiles.
            var low: UInt64 = 0, high = Double(1).bitPattern
            while high - low > 1 {
                let middle = low + (high - low) / 2
                let value = Double(bitPattern: middle)
                let below: Bool
                if x > 0.5 && value > 0.5 {
                    below = try StudentT.regularizedBeta(1 - value, a: second, b: first) > 1 - x
                } else {
                    below = try StudentT.regularizedBeta(value, a: first, b: second) < x
                }
                if below { low = middle } else { high = middle }
            }
            return Double(bitPattern: high)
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

    static func binomialTails(_ k: Int, n: Int, p: Double) throws -> (lower: Double, upper: Double) {
        if k >= n || p == 0 { return (1, 0) }
        if p == 1 { return (0, 1) }
        if k == 0 {
            let logMass = Double(n) * log1p(-p)
            return (exp(logMass), -expm1(logMass))
        }
        if p == 0.5 && n - k == k + 1 { return (0.5, 0.5) }
        if Double(k + 1) >= Double(n) * p {
            let upper = try ToleranceFactors.betaProbability(p, a: k + 1, b: n - k)
            return (1 - upper, upper)
        }
        let lower = try ToleranceFactors.betaProbability(1 - p, a: n - k, b: k + 1)
        return (lower, 1 - lower)
    }

    static func standardize(_ value: Double, location: Double, scale: Double) -> Double {
        let difference = value - location
        return difference.isFinite ? difference / scale : value / scale - location / scale
    }
}
