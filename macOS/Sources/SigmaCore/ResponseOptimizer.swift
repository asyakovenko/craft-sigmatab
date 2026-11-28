import Foundation

public enum ResponseOptimizer {
    public static let title = "Оптимизация отклика"

    public enum Goal: String, Codable, CaseIterable, Sendable {
        case minimize = "Минимум"
        case target = "Цель"
        case maximize = "Максимум"
    }

    public struct Target: Codable, Equatable, Sendable {
        public let model: LinearRegressionModel
        public let goal: Goal
        public let lower: Double?
        public let target: Double
        public let upper: Double?
        public let weight: Double
        public let importance: Double

        public init(model: LinearRegressionModel, goal: Goal, lower: Double? = nil, target: Double,
                    upper: Double? = nil, weight: Double = 1, importance: Double = 1) {
            self.model = model
            self.goal = goal
            self.lower = lower
            self.target = target
            self.upper = upper
            self.weight = weight
            self.importance = importance
        }

        fileprivate var valid: Bool {
            guard target.isFinite, (0.1...10).contains(weight), (0.1...10).contains(importance) else { return false }
            return (goal == .minimize || lower.map { $0 < target && (target - $0).isFinite } == true)
                && (goal == .maximize || upper.map { target < $0 && ($0 - target).isFinite } == true)
                && (lower?.isFinite ?? true) && (upper?.isFinite ?? true)
        }

        fileprivate func satisfaction(_ value: Double) -> Double {
            if goal != .minimize, value < target, let lower {
                return (value - lower) / (target - lower)
            }
            if goal != .maximize, value > target, let upper {
                return (upper - value) / (upper - target)
            }
            return 1
        }
    }

    public struct Factor: Codable, Equatable, Sendable, Identifiable {
        public enum Domain: Codable, Equatable, Sendable {
            case range(Double, Double)
            case levels([Cell])
        }

        public let id: String
        public let name: String
        public let domain: Domain

        public init(id: String, name: String, domain: Domain) {
            self.id = id
            self.name = name
            self.domain = domain
        }

        fileprivate func value(at proportion: Double) -> Cell {
            switch domain {
            case .range(let lower, let upper):
                return .number(lower * (1 - proportion) + upper * proportion)
            case .levels(let levels):
                guard !levels.isEmpty else { return .missing }
                return levels[min(levels.count - 1, Int(proportion * Double(levels.count)))]
            }
        }

        fileprivate var varies: Bool {
            switch domain {
            case .range(let lower, let upper): lower < upper
            case .levels(let levels): levels.count > 1
            }
        }

        fileprivate func contains(_ value: Cell) -> Bool {
            switch domain {
            case .range(let lower, let upper):
                return value.number.map { $0 >= lower && $0 <= upper } ?? false
            case .levels(let levels): return levels.contains(value)
            }
        }
    }

    public struct Response: Codable, Equatable, Sendable {
        public let name: String
        public let value: Double
        public let desirability: Double
        public let interval: RegressionPrediction?
    }

    public struct Solution: Codable, Equatable, Sendable {
        public let settings: [Cell]
        public let responses: [Response]
        public let desirability: Double
    }

    public struct Result: Codable, Equatable, Sendable {
        public let targets: [Target]
        public let factors: [Factor]
        public let optimum: Solution

        public func evaluate(_ settings: [Cell], includeIntervals: Bool = true) throws -> Solution {
            let plan = try Plan(targets: targets, factors: factors)
            guard settings.count == factors.count,
                  zip(factors, settings).allSatisfy({ $0.contains($1) }),
                  let evaluated = plan.evaluate(settings) else {
                throw SigmaError.invalid("Для этих настроек невозможно вычислить все отклики.")
            }
            return plan.solution(evaluated, includeIntervals: includeIntervals)
        }

        public func profile(for index: Int, at settings: [Cell]) -> [(Cell, Double?)] {
            guard factors.indices.contains(index), settings.count == factors.count,
                  let plan = try? Plan(targets: targets, factors: factors) else { return [] }
            let values: [Cell]
            switch factors[index].domain {
            case .range:
                values = (0...40).map { factors[index].value(at: Double($0) / 40) }
            case .levels(let levels):
                values = levels
            }
            var varied = settings
            return values.map {
                varied[index] = $0
                let evaluation = plan.evaluate(varied)
                return ($0, evaluation.map { exp($0.logDesirability) })
            }
        }

        public func report(in sheet: Worksheet) -> AnalysisRun {
            var run = AnalysisRun(title: ResponseOptimizer.title, worksheet: sheet.name, worksheetID: sheet.id,
                                  worksheetRevision: sheet.dataRevision, inputs: targets.map { $0.model.response }, metrics: [])
            run.responseOptimization = self
            return run
        }

        func validate() throws {
            guard optimum.settings.count == factors.count,
                  zip(factors, optimum.settings).allSatisfy({ $0.contains($1) }),
                  optimum.responses.map(\.name) == targets.map({ $0.model.response }),
                  optimum.responses.allSatisfy({ $0.value.isFinite && (0...1).contains($0.desirability) }),
                  (0...1).contains(optimum.desirability) else {
                throw SigmaError.invalid("Повреждён результат оптимизации отклика.")
            }
            _ = try Plan(targets: targets, factors: factors)
        }
    }

    private struct Evaluation {
        let settings: [Cell]
        let values: [Double]
        let desirabilities: [Double]
        let logDesirability: Double
        let violation: Double

        func beats(_ other: Evaluation?) -> Bool {
            guard let other else { return true }
            if logDesirability != other.logDesirability { return logDesirability > other.logDesirability }
            return violation > other.violation
        }
    }

    private struct Plan {
        let targets: [Target]
        let factors: [Factor]
        let indices: [[Int]]
        let evaluators: [([Cell]) throws -> Double]
        let weights: [Double]

        init(targets: [Target], factors: [Factor]) throws {
            guard (1...64).contains(targets.count), (1...128).contains(factors.count),
                  Set(factors.map(\.id)).count == factors.count,
                  targets.allSatisfy(\.valid) else {
                throw SigmaError.invalid("Проверьте пределы, целевые значения, веса и важность откликов.")
            }
            let byID = Dictionary(uniqueKeysWithValues: factors.enumerated().map { ($0.element.id, $0.offset) })
            let error = SigmaError.invalid("Проверьте диапазоны и уровни всех факторов.")
            self.indices = try targets.map { target in
                try target.model.predictors.map { predictor in
                    guard let index = byID[predictor.id], predictor.nested == nil else { throw error }
                    switch factors[index].domain {
                    case .range(let low, let high):
                        guard !predictor.isCategorical, low.isFinite, high.isFinite, low <= high,
                              (high - low).isFinite else { throw error }
                    case .levels(let levels):
                        guard predictor.isCategorical, !levels.isEmpty, Set(levels).count == levels.count,
                              Set(levels).isSubset(of: Set(predictor.levels)) else { throw error }
                    }
                    return index
                }
            }
            guard Set(indices.flatMap { $0 }).count == factors.count else { throw error }
            evaluators = try targets.map { try $0.model.responseEvaluator() }
            let total = targets.reduce(0) { $0 + $1.importance }
            weights = targets.map { $0.importance / total }
            self.targets = targets
            self.factors = factors
        }

        func evaluate(_ settings: [Cell]) -> Evaluation? {
            var values: [Double] = []
            var desirabilities: [Double] = []
            var logDesirability = 0.0
            var violation = 0.0
            for index in targets.indices {
                guard let value = try? evaluators[index](indices[index].map { settings[$0] }) else { return nil }
                let target = targets[index]
                let fraction = target.satisfaction(value)
                let logIndividual = fraction > 0 ? target.weight * log(fraction) : -Double.infinity
                values.append(value)
                desirabilities.append(exp(logIndividual))
                logDesirability += weights[index] * logIndividual
                violation += weights[index] * min(fraction, 0)
            }
            return Evaluation(settings: settings, values: values, desirabilities: desirabilities,
                              logDesirability: logDesirability, violation: violation)
        }

        func solution(_ value: Evaluation, includeIntervals: Bool) -> Solution {
            let responses = targets.indices.map { index in
                let model = targets[index].model
                let interval = includeIntervals ? try? model.predict(indices[index].map { value.settings[$0] }) : nil
                return Response(name: model.response, value: value.values[index], desirability: value.desirabilities[index],
                                interval: interval)
            }
            return Solution(settings: value.settings, responses: responses, desirability: exp(value.logDesirability))
        }
    }

    public static func optimize(targets: [Target], factors: [Factor]) throws -> Result {
        let plan = try Plan(targets: targets, factors: factors)
        let free = factors.indices.filter { factors[$0].varies }
        let error = SigmaError.invalid("Не удалось вычислить отклики в заданных диапазонах.")
        func evaluate(_ position: [Double]) -> Evaluation? {
            var settings = factors.map { $0.value(at: 0) }
            for (index, factor) in free.enumerated() { settings[factor] = factors[factor].value(at: position[index]) }
            return plan.evaluate(settings)
        }
        if free.isEmpty {
            guard let fixed = evaluate([]) else { throw error }
            return Result(targets: targets, factors: factors, optimum: plan.solution(fixed, includeIntervals: true))
        }

        // Differential evolution in normalized coordinates keeps differently scaled factors comparable.
        var random: UInt64 = 0x69ab_92fe_3731_390f
        func draw() -> Double {
            random = random &* 6364136223846793005 &+ 1442695040888963407
            return Double(random >> 11) / 0x1p53
        }
        let size = min(48, max(16, 8 * free.count))
        let corners = free.count <= 4 ? 1 << free.count : 0
        var points = (0..<size).map { index in
            free.indices.map { coordinate in
                if index == 0 { return 0.5 }
                if index <= corners { return Double(((index - 1) >> coordinate) & 1) }
                return draw()
            }
        }
        var scores = points.map(evaluate)
        func bestIndex() -> Int {
            scores.indices.reduce(0) { scores[$1]?.beats(scores[$0]) == true ? $1 : $0 }
        }
        for generation in 0..<240 {
            if let best = scores[bestIndex()], best.logDesirability >= -1e-10 { break }
            if generation > 0, generation.isMultiple(of: 48) {
                // Keep the best candidates and replenish diversity after a population converges.
                let weakest = points.indices.sorted { scores[$1]?.beats(scores[$0]) == true }
                for i in weakest.prefix(size / 3) {
                    points[i] = free.map { _ in draw() }
                    scores[i] = evaluate(points[i])
                }
            }
            let previous = points
            let mutation = 0.55 + 0.45 * draw()
            for i in points.indices {
                var donors: [Int] = []
                while donors.count < 3 {
                    let candidate = Int(draw() * Double(size))
                    if candidate != i && !donors.contains(candidate) { donors.append(candidate) }
                }
                let replaced = Int(draw() * Double(free.count))
                let trial = free.indices.map { j in
                    guard draw() < 0.85 || j == replaced else { return previous[i][j] }
                    let mutant = previous[donors[0]][j] + mutation * (previous[donors[1]][j] - previous[donors[2]][j])
                    return (0...1).contains(mutant) ? mutant : draw()
                }
                if let value = evaluate(trial), value.beats(scores[i]) {
                    points[i] = trial
                    scores[i] = value
                }
            }
        }
        let index = bestIndex()
        guard var best = scores[index] else { throw error }
        var position = points[index]
        var step = 0.125
        while step > 1e-10 && best.logDesirability < -1e-10 {
            for (coordinate, factor) in free.enumerated() {
                let candidates: [Double]
                switch factors[factor].domain {
                case .range:
                    candidates = [max(0, position[coordinate] - step), min(1, position[coordinate] + step)]
                case .levels(let levels):
                    candidates = levels.indices.map { (Double($0) + 0.5) / Double(levels.count) }
                }
                for candidate in candidates {
                    var trial = position
                    trial[coordinate] = candidate
                    if let value = evaluate(trial), value.beats(best) {
                        best = value
                        position = trial
                    }
                }
            }
            step /= 2
        }
        return Result(targets: targets, factors: factors, optimum: plan.solution(best, includeIntervals: true))
    }
}
