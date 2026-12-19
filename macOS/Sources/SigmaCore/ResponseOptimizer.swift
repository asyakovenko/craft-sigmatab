import Foundation

public enum ResponseOptimizer {
    public static let title = "Оптимизация отклика"

    public enum Goal: String, Codable, CaseIterable, Sendable {
        case minimize = "Минимум"
        case target = "Цель"
        case maximize = "Максимум"
    }

    public struct Target: Codable, Equatable, Sendable {
        public let model: PredictionFit
        public let goal: Goal
        public let lower: Double?
        public let target: Double
        public let upper: Double?
        public let weight: Double
        public let importance: Double

        public init(model: LinearRegressionModel, goal: Goal, lower: Double? = nil, target: Double,
                    upper: Double? = nil, weight: Double = 1, importance: Double = 1) {
            self.init(model: .linear(model, errorDF: nil), goal: goal, lower: lower, target: target,
                      upper: upper, weight: weight, importance: importance)
        }

        public init(model: PredictionFit, goal: Goal, lower: Double? = nil, target: Double,
                    upper: Double? = nil, weight: Double = 1, importance: Double = 1) {
            self.model = model
            self.goal = goal
            self.lower = lower
            self.target = target
            self.upper = upper
            self.weight = weight
            self.importance = importance
        }

        private enum CodingKeys: String, CodingKey { case model, goal, lower, target, upper, weight, importance }

        public init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            let model: PredictionFit
            if let current = try? container.decode(PredictionFit.self, forKey: .model) {
                model = current
            } else {
                model = .linear(try container.decode(LinearRegressionModel.self, forKey: .model), errorDF: nil)
            }
            try self.init(model: model, goal: container.decode(Goal.self, forKey: .goal),
                          lower: container.decodeIfPresent(Double.self, forKey: .lower),
                          target: container.decode(Double.self, forKey: .target),
                          upper: container.decodeIfPresent(Double.self, forKey: .upper),
                          weight: container.decode(Double.self, forKey: .weight),
                          importance: container.decode(Double.self, forKey: .importance))
        }

        public var response: String { model.responseIdentity.name }

        fileprivate var criterion: Criterion { .init(goal: goal, lower: lower, target: target, upper: upper,
                                                      weight: weight, importance: importance) }
        fileprivate var valid: Bool { criterion.valid }
    }

    struct Criterion: Codable, Equatable, Sendable {
        let goal: Goal
        let lower: Double?
        let target: Double
        let upper: Double?
        let weight: Double
        let importance: Double

        var valid: Bool {
            guard target.isFinite, (0.1...10).contains(weight), (0.1...10).contains(importance) else { return false }
            return (goal == .minimize || lower.map { $0 < target && (target - $0).isFinite } == true)
                && (goal == .maximize || upper.map { target < $0 && ($0 - target).isFinite } == true)
                && (lower?.isFinite ?? true) && (upper?.isFinite ?? true)
        }

        func satisfaction(_ value: Double) -> Double {
            if goal != .minimize, value < target, let lower {
                return (value - lower) / (target - lower)
            }
            if goal != .maximize, value > target, let upper {
                return (upper - value) / (upper - target)
            }
            return 1
        }

        func logDesirability(_ fraction: Double) -> Double {
            fraction > 0 ? weight * log(fraction) : -Double.infinity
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
        private let searchMissing: Bool?
        public var allowsMissing: Bool { searchMissing == true }

        public init(id: String, name: String, domain: Domain) {
            self.init(id: id, name: name, domain: domain, allowsMissing: false)
        }

        init(id: String, name: String, domain: Domain, allowsMissing: Bool) {
            self.id = id
            self.name = name
            self.domain = domain
            searchMissing = allowsMissing ? true : nil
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

        func contains(_ value: Cell) -> Bool {
            if value == .missing && allowsMissing { return true }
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
        public var estimate: GeneralizedPredictionBatch.Estimate? = nil
    }

    public struct Solution: Codable, Equatable, Sendable {
        public let settings: [Cell]
        public let responses: [Response]
        public let desirability: Double
    }

    enum Output: String, Codable, Sendable {
        case plot = "OPTIPLOT", parameters = "TPARAMETER", solution = "TSOLUTION", hold = "THOLD",
             start = "TSTART", prediction = "TPREDICTION"
    }

    public enum ProfileMeasure: Hashable, Sendable {
        case composite, fitted(Int), individual(Int)
    }

    public struct Result: Codable, Equatable, Sendable {
        public let targets: [Target]
        public let factors: [Factor]
        public let optimum: Solution
        var confidence: Double?
        var intervalKind: PredictionIntervalKind?
        var start: [Cell]?
        var output: Set<Output>?
        var mixture: MixtureOptimization? = nil

        public var showsPlot: Bool { output?.contains(.plot) ?? true }

        public func evaluate(_ settings: [Cell], includeIntervals: Bool = true) throws -> Solution {
            let plan = try Plan(targets: targets, factors: factors, mixture: mixture)
            guard plan.accepts(settings), let evaluated = plan.evaluate(settings) else {
                throw SigmaError.invalid("Для этих настроек невозможно вычислить все отклики.")
            }
            return plan.solution(evaluated, includeIntervals: includeIntervals, confidence: confidence, interval: intervalKind)
        }

        public func adjustedSettings(_ index: Int, to value: Cell, from settings: [Cell]) -> [Cell]? {
            guard factors.indices.contains(index), settings.count == factors.count, factors[index].contains(value) else { return nil }
            if let mixture, index < mixture.count { return mixture.adjusted(settings, component: index, value: value) }
            var adjusted = settings
            let levels = ResponseOptimizer.curvatureLevels(targets: targets, factors: factors)
            if let selected = levels[index] {
                guard let side = selected.firstIndex(of: value) else { return nil }
                if side == 1 || settings[index] == selected[1] {
                    for (factor, choices) in levels {
                        guard factors[factor].contains(choices[side]) else { return nil }
                        adjusted[factor] = choices[side]
                    }
                    return adjusted
                }
            }
            adjusted[index] = value
            return adjusted
        }

        public func discreteFactorLevels(_ index: Int) -> [Cell]? {
            guard factors.indices.contains(index) else { return nil }
            let curvature = ResponseOptimizer.curvatureLevels(targets: targets, factors: factors)
            guard let levels = curvature[index] else { return nil }
            let canUseCenter = curvature.allSatisfy { factors[$0.key].contains($0.value[1]) }
            return levels.filter { factors[index].contains($0) && (canUseCenter || $0 != levels[1]) }
        }

        public func profile(for index: Int, at settings: [Cell], measure: ProfileMeasure = .composite) -> [(Cell, Double?)] {
            guard factors.indices.contains(index), settings.count == factors.count,
                  let plan = try? Plan(targets: targets, factors: factors, mixture: mixture) else { return [] }
            let values: [Cell]
            if let discrete = discreteFactorLevels(index) {
                values = discrete
            } else {
                switch factors[index].domain {
                case .range(let low, let high) where low < high:
                    values = (0...40).map { factors[index].value(at: Double($0) / 40) }
                case .range(let low, _): values = [.number(low)]
                case .levels(let levels): values = levels
                }
            }
            return values.map {
                guard let varied = adjustedSettings(index, to: $0, from: settings),
                      let evaluation = plan.evaluate(varied) else { return ($0, nil) }
                switch measure {
                case .composite: return ($0, exp(evaluation.logDesirability))
                case .fitted(let response):
                    return ($0, evaluation.values.indices.contains(response) ? evaluation.values[response] : nil)
                case .individual(let response):
                    return ($0, evaluation.desirabilities.indices.contains(response) ? evaluation.desirabilities[response] : nil)
                }
            }
        }

        public func report(in sheet: Worksheet) -> AnalysisRun {
            var run = AnalysisRun(title: mixture == nil ? ResponseOptimizer.title : MixtureOptimization.title, worksheet: sheet.name, worksheetID: sheet.id,
                                  worksheetRevision: sheet.dataRevision, inputs: targets.map(\.response), metrics: [])
            run.responseOptimization = self
            run.minitabTables = exportTables
            run.minitabSourceColumns = targets.compactMap { $0.model.responseIdentity.id } + factors.map(\.id)
                + [mixture?.designs.first?.blocks].compactMap { $0 }
            return run
        }

        var exportTables: [MinitabProjectTable] {
            let selected = output ?? [.parameters, .solution, .prediction]
            var tables: [MinitabProjectTable] = []
            func numeric(_ value: Double?) -> Cell { value.map(Cell.number) ?? .missing }
            if selected.contains(.parameters) {
                tables.append(.init(section: "Оптимизация отклика", title: "Параметры", headers: ["Отклик", "Задача", "Нижняя", "Цель", "Верхняя", "Вес", "Важность"],
                                    rows: targets.map { [.text($0.response), .text($0.goal.rawValue), numeric($0.lower),
                                                          .number($0.target), numeric($0.upper), .number($0.weight), .number($0.importance)] }))
            }
            if selected.contains(.solution) {
                tables.append(.init(section: "Оптимизация отклика", title: "Решение", headers: factors.map(\.name) + optimum.responses.map(\.name) + ["Совокупная желательность"],
                                    rows: [optimum.settings + optimum.responses.map { .number($0.value) } + [.number(optimum.desirability)]]))
            }
            if selected.contains(.prediction) {
                tables.append(.init(section: "Оптимизация отклика", title: "Прогноз", headers: ["Отклик", "Прогноз", "Желательность", "SE", "ДИ нижняя", "ДИ верхняя"],
                                    rows: optimum.responses.map { response in
                                        [.text(response.name), .number(response.value), .number(response.desirability),
                                         numeric(response.estimate?.standardError ?? response.interval?.standardError),
                                         numeric(response.estimate?.lower ?? response.interval?.meanLower),
                                         numeric(response.estimate?.upper ?? response.interval?.meanUpper)]
                                    }))
            }
            if selected.contains(.hold) {
                let rows: [[Cell]] = factors.map { factor in
                    switch factor.domain {
                    case .range(let low, let high): return [.text(factor.name), .number(low), .number(high), .missing]
                    case .levels(let values): return [.text(factor.name), .missing, .missing, .text(values.map(\.text).joined(separator: ", "))]
                    }
                }
                tables.append(.init(section: "Оптимизация отклика", title: "Ограничения факторов",
                                    headers: ["Фактор", "От", "До", "Уровни"], rows: rows))
            }
            if selected.contains(.start), let start {
                tables.append(.init(section: "Оптимизация отклика", title: "Начальная точка", headers: factors.map(\.name), rows: [start]))
            }
            return tables
        }

        func desirabilities(_ scenarios: [[Cell]], worksheetValues: Bool = false, blocks: [Cell]? = nil,
                            cancellation: () throws -> Void) throws -> [Cell] {
            let plan = try Plan(targets: targets, factors: factors, mixture: mixture)
            return try scenarios.enumerated().map { row, values in
                try cancellation()
                guard values.count == factors.count, !values.contains(.missing),
                      let evaluated = plan.evaluate(values, worksheetValues: worksheetValues,
                                                    block: blocks.flatMap({ $0.indices.contains(row) ? $0[row] : .missing }))
                else { return .missing }
                return .number(exp(evaluated.logDesirability))
            }
        }

        func validate() throws {
            let plan = try Plan(targets: targets, factors: factors, mixture: mixture)
            guard plan.accepts(optimum.settings),
                  optimum.responses.map(\.name) == targets.map(\.response),
                  confidence.map({ $0 > 0 && $0 < 1 }) ?? true,
                  start.map(plan.accepts) ?? true,
                  optimum.responses.allSatisfy({ $0.value.isFinite && (0...1).contains($0.desirability) }),
                  (0...1).contains(optimum.desirability) else {
                throw SigmaError.invalid("Повреждён результат оптимизации отклика.")
            }
        }
    }

    struct Evaluation {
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
        let centerEvaluators: [([Cell]) throws -> Double]
        let curvature: [Int: [Cell]]
        let weights: [Double]
        let criteria: [Criterion]
        let mixture: MixtureOptimization?

        init(targets: [Target], factors: [Factor], mixture: MixtureOptimization?) throws {
            guard (1...64).contains(targets.count), (1...128).contains(factors.count),
                  Set(factors.map(\.id)).count == factors.count,
                  targets.allSatisfy(\.valid) else {
                throw SigmaError.invalid("Проверьте пределы, целевые значения, веса и важность откликов.")
            }
            let byID = Dictionary(uniqueKeysWithValues: factors.enumerated().map { ($0.element.id, $0.offset) })
            let error = SigmaError.invalid("Проверьте диапазоны и уровни всех факторов.")
            self.mixture = mixture
            if let mixture {
                try mixture.validate(targetCount: targets.count, factors: factors)
                guard factors.allSatisfy({ factor in
                    switch factor.domain {
                    case .range(let low, let high): low.isFinite && high.isFinite && low <= high
                    case .levels(let levels): !levels.isEmpty && Set(levels).count == levels.count && !levels.contains(.missing)
                    }
                }), targets.allSatisfy({ target in
                    if case .linear = target.model { return true }
                    return false
                }) else { throw error }
                indices = []
            } else {
                indices = try targets.map { target in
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
            }
            func makeEvaluators(center: Bool) throws -> [([Cell]) throws -> Double] {
                try targets.map { target in
                    switch target.model {
                    case .linear(let model, _): return try model.responseEvaluator(center: center)
                    case .generalized(let model):
                        let evaluator = try model.estimateEvaluator(confidence: nil, interval: .twoSided, center: center)
                        return { try evaluator($0).fit }
                    }
                }
            }
            curvature = ResponseOptimizer.curvatureLevels(targets: targets, factors: factors)
            evaluators = try makeEvaluators(center: false)
            centerEvaluators = curvature.isEmpty ? [] : try makeEvaluators(center: true)
            let total = targets.reduce(0) { $0 + $1.importance }
            weights = targets.map { $0.importance / total }
            criteria = targets.map(\.criterion)
            self.targets = targets
            self.factors = factors
        }

        func accepts(_ settings: [Cell]) -> Bool {
            guard settings.count == factors.count, isCenter(settings) || isCorner(settings) else { return false }
            if let mixture {
                return mixture.proportions(settings) != nil
                    && zip(factors.dropFirst(mixture.count), settings.dropFirst(mixture.count)).allSatisfy { $0.contains($1) }
            }
            return zip(factors, settings).allSatisfy { $0.contains($1) }
        }

        private func isCenter(_ settings: [Cell]) -> Bool {
            !curvature.isEmpty && curvature.allSatisfy { settings[$0.key] == $0.value[1] }
        }

        private func isCorner(_ settings: [Cell]) -> Bool {
            curvature.allSatisfy { settings[$0.key] == $0.value[0] || settings[$0.key] == $0.value[2] }
        }

        func inputs(_ index: Int, from settings: [Cell], worksheetValues: Bool = false, block: Cell? = nil) throws -> [Cell] {
            if let mixture, case .linear(let fit, _) = targets[index].model {
                return try mixture.codedInputs(in: settings, target: index, model: fit, worksheetValues: worksheetValues, block: block)
            }
            return indices[index].map { settings[$0] }
        }

        func evaluate(_ settings: [Cell], worksheetValues: Bool = false, block: Cell? = nil) -> Evaluation? {
            let center = isCenter(settings)
            guard center || isCorner(settings) else { return nil }
            let evaluators = center ? centerEvaluators : self.evaluators
            var values: [Double] = []
            for index in targets.indices {
                guard let value = try? evaluators[index](inputs(index, from: settings, worksheetValues: worksheetValues, block: block)),
                      value.isFinite else { return nil }
                values.append(value)
            }
            return ResponseOptimizer.evaluate(settings, values: values, criteria: criteria, weights: weights)
        }

        func solution(_ value: Evaluation, includeIntervals: Bool, confidence: Double?, interval: PredictionIntervalKind?) -> Solution {
            let center = isCenter(value.settings)
            let responses = targets.indices.map { index in
                let model = targets[index].model
                var row = Response(name: targets[index].response, value: value.values[index],
                                   desirability: value.desirabilities[index], interval: nil)
                if includeIntervals, let inputs = try? inputs(index, from: value.settings) {
                    switch model {
                    case .linear(let fit, let errorDF):
                        if !center, confidence == nil && interval == nil, let legacy = try? fit.predict(inputs) {
                            row = Response(name: row.name, value: row.value, desirability: row.desirability, interval: legacy)
                        } else if let evaluate = try? fit.batchPredictionEvaluator(confidence: confidence ?? 0.95,
                                interval: interval ?? .twoSided, errorDF: errorDF, center: center) {
                            row.estimate = try? evaluate(inputs, 1)
                        }
                    case .generalized(let fit):
                        if let evaluate = try? fit.estimateEvaluator(confidence: confidence ?? 0.95,
                                interval: interval ?? .twoSided, center: center) {
                            row.estimate = try? evaluate(inputs)
                        }
                    }
                }
                return row
            }
            return Solution(settings: value.settings, responses: responses, desirability: exp(value.logDesirability))
        }
    }

    private static func curvatureLevels(targets: [Target], factors: [Factor]) -> [Int: [Cell]] {
        let models = targets.map(\.model)
        guard models.contains(where: { model in
            switch model {
            case .linear(let fit, _): fit.factorialProjection?.curvatureIndex != nil
            case .generalized(.binary(let fit)): fit.factorialProjection?.curvatureIndex != nil
            case .generalized(.poisson): false
            }
        }) else { return [:] }
        let coding = models.reduce(into: [String: LinearRegressionModel.InputCoding]()) {
            $0.merge(OverlaidContour.factorialCoding(for: $1)) { first, _ in first }
        }
        return Dictionary(uniqueKeysWithValues: factors.enumerated().compactMap { index, factor in
            guard let transform = coding[factor.id] else { return nil }
            let delta = abs(transform.halfSpan)
            return (index, [transform.midpoint - delta, transform.midpoint, transform.midpoint + delta].map(Cell.number))
        })
    }

    private static func responseSurfaceDesign(in sheet: Worksheet) -> FactorialAnalysis.Layout? {
        guard sheet.factorialLayout == nil else { return nil }
        return ResponseSurfaceAnalysis.designColumns(for: sheet, screening: false)
    }

    public static func responseSurfaceModels(in runs: [AnalysisRun], sheet: Worksheet) -> [PredictionFit] {
        guard responseSurfaceDesign(in: sheet) != nil else { return [] }
        var seen = Set<String>()
        return runs.reversed().compactMap { run in
            guard run.worksheetID == sheet.id, run.worksheetRevision == sheet.dataRevision,
                  let fit = OverlaidContour.responseDesignModel(in: run, sheet: sheet, family: .responseSurface),
                  fit.predictors.allSatisfy({ $0.nested == nil }),
                  seen.insert(fit.responseIdentity.id ?? fit.responseIdentity.name).inserted else { return nil }
            return fit
        }
    }

    public static func factorialSettings(models: [PredictionFit], in sheet: Worksheet, screening: Bool = false) throws
        -> (factors: [Factor], covariates: Set<String>) {
        try factorialSettings(models: models, in: sheet, family: screening ? .definitiveScreening : .factorial)
    }

    public static func factorialSettings(models: [PredictionFit], in sheet: Worksheet,
                                         family: OverlaidContour.Family) throws
        -> (factors: [Factor], covariates: Set<String>) {
        guard family.hasDesignUnits else {
            throw SigmaError.invalid("Выберите факторный план, план отсеивающего эксперимента или план поверхности отклика.")
        }
        let surface = family == .responseSurface ? responseSurfaceDesign(in: sheet) : nil
        if family == .responseSurface, surface == nil {
            throw SigmaError.invalid("Для оптимизации выберите план поверхности отклика, а не отсеивающий или факторный план.")
        }
        guard Set(models.map { model in
            if case .generalized(.binary) = model { return true }
            return false
        }).count <= 1 else {
            throw SigmaError.invalid("Для совместной оптимизации выберите отклики одного типа.")
        }
        let modelPredictors = models.flatMap(\.predictors)
        var seen = Set<String>()
        var factors: [Factor] = []
        var covariates = Set<String>()
        for predictor in modelPredictors where seen.insert(predictor.id).inserted {
            let peers = models.filter { $0.predictors.contains(where: { $0.id == predictor.id }) }
            let conflict = SigmaError.invalid("В выбранных моделях различаются роль или уровни переменной «\(predictor.name)».")
            guard modelPredictors.filter({ $0.id == predictor.id }).allSatisfy({
                $0.isCategorical == predictor.isCategorical && $0.nested == nil
            }) else { throw conflict }
            let domain: Factor.Domain
            if predictor.isCategorical {
                let levels = OverlaidContour.commonLevels(for: predictor, in: peers)
                guard !levels.isEmpty else { throw conflict }
                domain = .levels(levels)
            } else {
                let designs = peers.compactMap { OverlaidContour.factorialCoding(for: $0)[predictor.id] }
                guard designs.allSatisfy({ $0 == designs.first }) else { throw conflict }
                let roles = peers.map { model in
                    if let surface { return surface.factors.contains(predictor.id) }
                    let axes = family == .definitiveScreening ? OverlaidContour.screeningAxes(for: model, in: sheet)
                        : OverlaidContour.factorialAxes(for: model, in: sheet)
                    return axes.contains { $0.id == predictor.id }
                }
                guard roles.allSatisfy({ $0 == roles.first }) else { throw conflict }
                if roles.first == true {
                    if surface?.coded == true, designs.count != peers.count {
                        throw SigmaError.invalid("Для фактора «\(predictor.name)» не заданы границы в натуральных единицах.")
                    }
                    if let coding = designs.first {
                        let span = abs(coding.halfSpan)
                        domain = .range(coding.midpoint - span, coding.midpoint + span)
                    } else {
                        guard let column = sheet.columns.first(where: { $0.id == predictor.id }) else { throw conflict }
                        let values = column.values.prefix(column.dataRowCount).compactMap(\.number)
                        guard let low = values.min(), let high = values.max() else {
                            throw Statistics.rangeError
                        }
                        domain = .range(low, high)
                    }
                } else {
                    guard let model = peers.first,
                          let mean = OverlaidContour.defaultHoldingValues(for: model, in: sheet, family: family)[predictor.id]?.number else {
                        throw conflict
                    }
                    covariates.insert(predictor.id)
                    domain = .range(mean, mean)
                }
            }
            factors.append(Factor(id: predictor.id, name: predictor.name, domain: domain))
        }
        return (factors, covariates)
    }

    public static func optimize(targets: [Target], factors: [Factor], start: [Cell]? = nil,
                                confidence: Double? = nil, interval: PredictionIntervalKind? = nil,
                                factorial: Bool = false,
                                cancellation: () throws -> Void = {}) throws -> Result {
        try optimize(targets: targets, factors: factors, start: start, confidence: confidence, interval: interval,
                     mixture: nil, factorial: factorial, cancellation: cancellation)
    }

    static func optimize(targets: [Target], factors: [Factor], start: [Cell]? = nil,
                         confidence: Double? = nil, interval: PredictionIntervalKind? = nil,
                         mixture: MixtureOptimization?, factorial: Bool = false, project: ([Cell]) -> [Cell] = { $0 },
                         cancellation: () throws -> Void) throws -> Result {
        let invalidProbability = targets.contains { objective in
            guard case .generalized(.binary) = objective.model else { return false }
            return [objective.lower, objective.target, objective.upper].compactMap { $0 }
                .contains { !(0...1).contains($0) }
        }
        guard !invalidProbability else {
            throw SigmaError.invalid("Для бинарного отклика задайте цель и границы от 0 до 1.")
        }
        let plan = try Plan(targets: targets, factors: factors, mixture: mixture)
        let free = factors.indices.filter { factors[$0].varies }
        let error = SigmaError.invalid("Не удалось вычислить отклики в заданных диапазонах.")
        guard confidence.map({ $0 > 0 && $0 < 1 }) ?? true,
              start.map(plan.accepts) ?? true else {
            throw SigmaError.invalid("Проверьте уровень доверия и начальные значения факторов.")
        }
        func result(_ best: Evaluation) -> Result {
            Result(targets: targets, factors: factors, optimum: plan.solution(best, includeIntervals: true, confidence: confidence, interval: interval),
                   confidence: confidence, intervalKind: interval, start: start, mixture: mixture)
        }
        let feasibleCorners = plan.curvature.map { index, levels in
            (index, [levels[0], levels[2]].filter(factors[index].contains))
        }
        func evaluate(_ position: [Double]) -> Evaluation? {
            var settings = factors.map { $0.value(at: 0) }
            for (index, factor) in free.enumerated() {
                var proportion = position[index]
                if factorial, plan.curvature[factor] == nil, case .range = factors[factor].domain {
                    // The factorial search samples 100 evenly spaced values including both ends.
                    proportion = (proportion * 99).rounded() / 99
                }
                settings[factor] = factors[factor].value(at: proportion)
            }
            if !plan.curvature.isEmpty {
                var center = settings
                var corner = settings
                for (index, legal) in feasibleCorners {
                    guard let midpoint = plan.curvature[index]?[1], let number = midpoint.number else { continue }
                    center[index] = midpoint
                    if let low = legal.first, let high = legal.last {
                        corner[index] = (settings[index].number ?? number) <= number ? low : high
                    }
                }
                let optimalCorner = plan.accepts(corner) ? plan.evaluate(corner) : nil
                if plan.accepts(center), let middle = plan.evaluate(center), middle.beats(optimalCorner) { return middle }
                return optimalCorner
            }
            return plan.evaluate(project(settings))
        }
        if free.isEmpty {
            guard let fixed = evaluate([]) else { throw error }
            return result(fixed)
        }

        func normalized(_ settings: [Cell]) -> [Double] {
            free.map { index in
                switch factors[index].domain {
                case .range(let low, let high):
                    return min(1, max(0, ((settings[index].number ?? low) - low) / (high - low)))
                case .levels(let values):
                    return (Double(values.firstIndex(of: settings[index]) ?? 0) + 0.5) / Double(values.count)
                }
            }
        }
        guard let (initialPosition, initialBest) = try population(dimensions: free.count, start: start.map(normalized),
                                                                 seed: 0x69ab_92fe_3731_390f, generations: 240,
                                                                 stopScore: -1e-10, evaluate: evaluate,
                                                                 cancellation: cancellation) else { throw error }
        var position = initialPosition
        var best = initialBest
        if let mixture, let blend = mixture.proportions(best.settings) {
            // At a constrained optimum, evaluate nearby exact vertices before refining the process settings.
            let endpoints = Set(mixture.minimumBlends + mixture.maximumBlends).sorted { $0.lexicographicallyPrecedes($1) }
            for endpoint in endpoints where zip(endpoint, blend).allSatisfy({ abs($0 - $1) < 1e-4 }) {
                let settings = endpoint.map { Cell.number($0 * mixture.scale) } + best.settings.dropFirst(mixture.count)
                if let value = plan.evaluate(settings), value.beats(best) {
                    best = value
                    position = normalized(settings)
                }
            }
        }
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
        if factorial, let start, let initial = plan.evaluate(start), initial.beats(best) { best = initial }
        return result(best)
    }

    static func evaluate(_ settings: [Cell], values: [Double], criteria: [Criterion], weights: [Double]) -> Evaluation {
        var desirabilities: [Double] = []
        var logDesirability = 0.0
        var violation = 0.0
        for index in criteria.indices {
            let criterion = criteria[index]
            let fraction = criterion.satisfaction(values[index])
            let logIndividual = criterion.logDesirability(fraction)
            desirabilities.append(exp(logIndividual))
            logDesirability += weights[index] * logIndividual
            violation += weights[index] * min(fraction, 0)
        }
        return Evaluation(settings: settings, values: values, desirabilities: desirabilities,
                          logDesirability: logDesirability, violation: violation)
    }

    public enum MissingStrategy: Int, Sendable {
        case dynamic = 1
        case heuristic = 2
    }

    static func optimizePredictive(criteria: [Criterion], factors: [Factor], limit: Int, seed: UInt64, generations: Int,
                                  seconds: Double?, stopScore: Double, missingStrategy: MissingStrategy?,
                                  predict: ([Cell]) throws -> [Double],
                                  cancellation: () throws -> Void) throws -> [Evaluation] {
        let total = criteria.reduce(0) { $0 + $1.importance }
        let weights = criteria.map { $0.importance / total }
        let free = factors.indices.filter { factors[$0].varies }
        let missing = factors.indices.filter { factors[$0].allowsMissing }
        let strategy = missing.isEmpty ? nil : missingStrategy
        let dimensions = free.count + missing.count
        let initial: [[Double]]
        if !missing.isEmpty {
            // Start with the fully observed, fully missing, and individual missing cases.
            let masks = [0, missing.count + 1] + Array(1...min(missing.count, 6))
            initial = masks.flatMap { mask in
                let encoded: [Double] = (1...missing.count).map { mask == missing.count + 1 || $0 == mask ? 1 : 0 }
                return [0.0, 1.0].map { anchor in Array(repeating: anchor, count: free.count) + encoded }
            }
        } else {
            initial = []
        }
        var candidates: [Evaluation] = []
        var distinct = Set<[Cell]>()
        func retain(_ candidate: Evaluation) {
            guard limit > 1, distinct.insert(candidate.settings).inserted else { return }
            candidates.append(candidate)
            if candidates.count == 2 * limit {
                candidates = Array(candidates.sorted { $0.beats($1) }.prefix(limit))
                distinct = Set(candidates.map(\.settings))
            }
        }
        func evaluate(_ position: [Double]) -> Evaluation? {
            var settings = factors.map { $0.value(at: 0) }
            for (coordinate, factor) in free.enumerated() {
                settings[factor] = factors[factor].value(at: position[coordinate])
            }
            for (coordinate, factor) in missing.enumerated() where position[free.count + coordinate] >= 0.5 {
                settings[factor] = .missing
            }
            guard let values = try? predict(settings), values.count == criteria.count, values.allSatisfy(\.isFinite) else { return nil }
            let candidate = Self.evaluate(settings, values: values, criteria: criteria, weights: weights)
            retain(candidate)
            return candidate
        }
        try cancellation()
        let best = dimensions == 0 ? evaluate([]) : try population(dimensions: dimensions, start: nil, seed: seed,
            generations: generations, stopScore: stopScore, seconds: seconds, initial: initial,
            fixedMask: strategy == .heuristic ? free.count..<dimensions : nil, evaluate: evaluate, cancellation: cancellation)?.1
        try cancellation()
        guard let best else { throw SigmaError.invalid("Не удалось вычислить отклики в заданных диапазонах.") }
        let alternatives = candidates.sorted { $0.beats($1) }.lazy.filter { $0.settings != best.settings }.prefix(limit - 1)
        return [best] + alternatives
    }

    private static func population(dimensions: Int, start: [Double]?, seed: UInt64, generations: Int, stopScore: Double, seconds: Double? = nil,
                                   initial: [[Double]] = [], fixedMask: Range<Int>? = nil,
                                   evaluate: ([Double]) -> Evaluation?, cancellation: () throws -> Void) throws -> ([Double], Evaluation)? {
        // Differential evolution in normalized coordinates keeps differently scaled factors comparable.
        var random = seed
        func draw() -> Double {
            random = random &* 6364136223846793005 &+ 1442695040888963407
            return Double(random >> 11) / 0x1p53
        }
        let size = min(48, max(16, 8 * dimensions))
        let corners = dimensions <= 4 ? 1 << dimensions : 0
        var points = (0..<size).map { index in
            (0..<dimensions).map { coordinate in
                if index == 0 { return 0.5 }
                if index <= corners { return Double(((index - 1) >> coordinate) & 1) }
                return draw()
            }
        }
        for (index, point) in initial.prefix(size).enumerated() { points[index] = point }
        if let start { points[0] = start }
        let started = ProcessInfo.processInfo.systemUptime
        var scores = points.map(evaluate)
        func bestIndex() -> Int {
            scores.indices.reduce(0) { scores[$1]?.beats(scores[$0]) == true ? $1 : $0 }
        }
        for generation in 0..<generations {
            try cancellation()
            if let seconds, ProcessInfo.processInfo.systemUptime - started >= seconds { break }
            if let best = scores[bestIndex()], best.logDesirability >= stopScore { break }
            if generation > 0, generation.isMultiple(of: 48) {
                // Keep the best candidates and replenish diversity after a population converges.
                let weakest = points.indices.sorted { scores[$1]?.beats(scores[$0]) == true }
                for i in weakest.prefix(size / 3) {
                    points[i] = (0..<dimensions).map { _ in draw() }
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
                let replaced = Int(draw() * Double(fixedMask?.lowerBound ?? dimensions))
                let flipped = fixedMask.map { $0.lowerBound + Int(draw() * Double($0.count)) }
                let trial = (0..<dimensions).map { j in
                    if fixedMask?.contains(j) == true {
                        // The heuristic proposes one mask change at a time.
                        return j == flipped ? 1 - previous[i][j] : previous[i][j]
                    }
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
        return scores[index].map { (points[index], $0) }
    }

}
