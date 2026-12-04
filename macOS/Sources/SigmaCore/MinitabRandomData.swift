import Foundation

/// The three-component stream used by the Calc commands in Minitab 22.6.
public struct MinitabRandomState: Equatable, Sendable {
    private var x: Int
    private var y: Int
    private var z: Int

    init(base: Double) {
        let value = abs(base).truncatingRemainder(dividingBy: 32_362 * 31_726 * 31_656)
        x = Int(value / (31_726 * 31_656)) + 1
        y = Int((value / 31_656).truncatingRemainder(dividingBy: 31_726)) + 1
        z = Int(value.truncatingRemainder(dividingBy: 31_656)) + 1
    }

    static func starting() -> Self {
        Self(base: Double(Int.random(in: 0..<(32_362 * 31_726 * 31_656))))
    }

    mutating func uniform() -> Double {
        x = x * 157 % 32_363
        y = y * 146 % 31_727
        z = z * 142 % 31_657
        let sum = Double(x) / 32_363 + Double(y) / 31_727 + Double(z) / 31_657
        return sum - sum.rounded(.down)
    }

    mutating func sampledRows(count: Int, population: Int, replacement: Bool, cancellation: () throws -> Void) rethrows -> [Int] {
        var remaining = replacement ? [] : Array(0..<population)
        var rows: [Int] = []
        rows.reserveCapacity(count)
        for offset in 0..<count {
            if offset.isMultiple(of: 1024) { try cancellation() }
            let available = replacement ? population : remaining.count
            let index = min(available - 1, Int(uniform() * Double(available)))
            if replacement {
                rows.append(index)
            } else {
                rows.append(remaining[index])
                remaining[index] = remaining[remaining.count - 1]
                remaining.removeLast()
            }
        }
        return rows
    }

    mutating func normal(spare: inout Double?, cancellation: () throws -> Void) rethrows -> Double {
        if let saved = spare {
            spare = nil
            return saved
        }
        while true {
            let a = 2 * uniform() - 1
            let b = 2 * uniform() - 1
            let square = a * a + b * b
            if square > 0, square <= 1 {
                let scale = sqrt(-2 * log(square) / square)
                spare = b * scale
                return a * scale
            }
            try cancellation()
        }
    }
}

public enum RandomDataDistribution: String, CaseIterable, Codable, Sendable {
    case normal = "NORMAL", uniform = "UNIFORM", integer = "INTEGER"
    case bernoulli = "BERNOULLI", binomial = "BINOMIAL", hypergeometric = "HYPERGEOMETRIC", poisson = "POISSON"
    case exponential = "EXPONENTIAL", cauchy = "CAUCHY", laplace = "LAPLACE"
    case largestExtreme = "LEXTREME", logistic = "LOGISTIC", loglogistic = "LLOGISTIC", smallestExtreme = "SEXTREME"
    case triangular = "TRIANGULAR", weibull = "WEIBULL"
    case lognormal = "LNORMAL", discrete = "DISCRETE", multivariateNormal = "MNORMAL"
    case beta = "BETA", gamma = "GAMMA", chiSquare = "CHISQUARE", fisher = "F", student = "T"
    case geometric = "GEOMETRIC", negativeBinomial = "NEGBINOMIAL"

    private var distribution: ContinuousDistribution? { ContinuousDistribution(rawValue: rawValue) }

    public var title: String {
        if self == .multivariateNormal { return "Многомерное нормальное распределение" }
        return distribution?.fullTitle ?? "Распределение Бернулли"
    }

    public var usesWorksheetParameters: Bool { self == .discrete || self == .multivariateNormal }

    public var hasTrialCountMode: Bool { self == .geometric || self == .negativeBinomial }

    public var parameterLabels: [String] {
        if self == .multivariateNormal { return ["Столбец средних", "Матрица ковариаций"] }
        guard let distribution else { return ["Вероятность события"] }
        if self == .student || self == .chiSquare { return [distribution.labels.first] }
        let thirdLabel = self == .fisher ? nil : distribution.thirdLabel
        return [distribution.labels.first, distribution.labels.second, thirdLabel].compactMap { $0 }
    }

    public var defaults: [Double] {
        if usesWorksheetParameters { return [] }
        guard let distribution else { return [0.5] }
        let values = distribution.defaults
        return Array([values.first, values.second, self == .triangular ? 1 : self == .hypergeometric ? 5 : 0]
            .prefix(parameterLabels.count))
    }

    func parameters(from arguments: [Double]) throws -> [Double] {
        let count = arguments.count
        let defaults = defaults
        let range: ClosedRange<Int>
        switch self {
        case .normal, .uniform, .exponential, .cauchy, .laplace, .largestExtreme, .logistic, .smallestExtreme:
            range = 0...2
        case .loglogistic, .lognormal: range = 0...3
        case .integer, .binomial, .beta, .fisher, .negativeBinomial: range = 2...2
        case .bernoulli, .poisson, .chiSquare, .student, .geometric: range = 1...1
        case .hypergeometric, .triangular: range = 3...3
        case .weibull, .gamma: range = 2...3
        case .discrete, .multivariateNormal:
            throw SigmaError.invalid("Для распределения \(title) укажите данные листа.")
        }
        guard range.contains(count), self != .uniform || count != 1, arguments.allSatisfy(\.isFinite) else {
            throw SigmaError.invalid("Проверьте параметры распределения \(title).")
        }
        var values = arguments + Array(defaults.dropFirst(count)) + Array(repeating: 0.0, count: 3 - defaults.count)
        if self == .geometric { values[1] = 1 }
        if let distribution {
            try distribution.validate(first: values[0], second: values[1], third: values[2])
        }
        switch self {
        case .bernoulli:
            guard (0...1).contains(values[0]) else { throw SigmaError.invalid("Вероятность события должна быть от 0 до 1.") }
        case .integer:
            guard Int32(exactly: values[0]) != nil, Int32(exactly: values[1]) != nil,
                  values[1] - values[0] < Double(Int32.max) else {
                throw SigmaError.invalid("Границы или ширина целочисленного диапазона превышают допустимый размер.")
            }
        case .binomial, .hypergeometric:
            guard values[0] <= Double(Int32.max) else { throw SigmaError.invalid("Слишком большое число испытаний или размер совокупности.") }
        default: break
        }
        return values
    }

    func draw(parameters: [Double], state: inout MinitabRandomState, spare: inout Double?,
              countTrials: Bool, cancellation: () throws -> Void) throws -> Double {
        let a = parameters[0], b = parameters[1], c = parameters[2]
        switch self {
        case .normal:
            return try a + b * state.normal(spare: &spare, cancellation: cancellation)
        case .lognormal:
            return try c + exp(a + b * state.normal(spare: &spare, cancellation: cancellation))
        case .beta:
            return try state.beta(a, b, cancellation: cancellation)
        case .gamma:
            return try c + b * state.gamma(a, spare: &spare, cancellation: cancellation)
        case .chiSquare:
            return try 2 * state.gamma(a / 2, spare: &spare, cancellation: cancellation)
        case .fisher:
            return try state.fisher(a, b, cancellation: cancellation)
        case .student:
            let magnitude = sqrt(try state.fisher(1, a, cancellation: cancellation))
            return state.uniform() < 0.5 ? magnitude : -magnitude
        case .geometric, .negativeBinomial:
            let offset = countTrials ? b : 0
            let mean = try state.gamma(b, spare: &spare, cancellation: cancellation) * (1 - a) / a
            let probability = state.uniform()
            return try offset + (mean == 0 ? 0 : ContinuousDistribution.poisson.calculate(
                "INVCDF", x: probability, first: mean, second: 0, third: 0))
        case .bernoulli:
            return state.uniform() <= a ? 1 : 0
        case .binomial:
            var successes = 0
            for trial in 0..<Int(a) {
                if trial.isMultiple(of: 1024) { try cancellation() }
                if state.uniform() <= b { successes += 1 }
            }
            return Double(successes)
        case .hypergeometric:
            var successes = 0
            for i in 0..<Int(c) {
                let remainingEvents = b - Double(successes)
                if remainingEvents == 0 { break }
                if remainingEvents == a - Double(i) { return Double(successes) + c - Double(i) }
                if i.isMultiple(of: 1024) { try cancellation() }
                if state.uniform() <= remainingEvents / (a - Double(i)) { successes += 1 }
            }
            return Double(successes)
        case .uniform:
            return a + (b - a) * state.uniform()
        case .integer:
            let uniform = state.uniform()
            return uniform == 0 ? a : ceil((b - a + 1) * uniform + a - 1)
        default:
            guard let distribution else { throw Statistics.rangeError }
            return try distribution.calculate("INVCDF", x: state.uniform(), first: a, second: b, third: c)
        }
    }
}

struct MinitabDiscreteSampler {
    private let values: [Double]
    private let weights: [Double]
    private let aliases: [Int]

    init(table: DiscreteProbabilityTable, cancellation: () throws -> Void) throws {
        let points = table.supportAndMasses
        values = points.map(\.value)
        let count = points.count
        var weights = points.map { $0.mass * Double(count) }
        var aliases = Array(points.indices)
        var underfull: [Int] = []
        var full: [Int] = []
        for index in weights.indices {
            if weights[index] < 1 - 1e-12 { underfull.append(index) }
            else { full.append(index) }
        }
        var steps = 0
        while let deficit = underfull.popLast(), let donor = full.last {
            if steps.isMultiple(of: 1024) { try cancellation() }
            steps += 1
            aliases[deficit] = donor
            weights[donor] -= 1 - weights[deficit]
            if weights[donor] < 1 - 1e-12 {
                full.removeLast()
                underfull.append(donor)
            }
        }
        self.weights = weights
        self.aliases = aliases
    }

    func draw(state: inout MinitabRandomState) -> Double {
        let bucket = state.uniform() * Double(values.count)
        let index = min(values.count - 1, Int(bucket))
        return values[weights[index] >= Double(index + 1) - bucket ? index : aliases[index]]
    }
}

extension MinitabRandomState {
    mutating func multivariateNormal(means: [Double], covariance: [[Double?]], count: Int,
                                     cancellation: () throws -> Void) throws -> [[Cell]] {
        let width = means.count
        let error = SigmaError.invalid("Матрица ковариаций должна быть симметричной и положительно определённой.")
        guard width > 0, covariance.count == width, covariance.allSatisfy({ $0.count == width }) else { throw error }
        var matrix = MixedMatrix(rows: width, columns: width)
        for i in 0..<width {
            try cancellation()
            for j in 0...i {
                guard let first = covariance[i][j], let mirrored = covariance[j][i],
                      first.isFinite, mirrored.isFinite,
                      abs(first - mirrored) <= 1e-12 * max(1, abs(first), abs(mirrored)) else { throw error }
                matrix[i, j] = first
            }
        }
        guard let factor = matrix.choleskyLower() else { throw error }
        var output = Array(repeating: [Cell](), count: width)
        var spare: Double?
        for row in 0..<count {
            if row.isMultiple(of: 128) { try cancellation() }
            let independent = try (0..<width).map { _ in try normal(spare: &spare, cancellation: cancellation) }
            for j in 0..<width {
                let value = means[j] + (0...j).reduce(0.0) { $0 + factor[j, $1] * independent[$1] }
                guard value.isFinite else { throw Statistics.rangeError }
                output[j].append(.number(value))
            }
        }
        return output
    }
}
