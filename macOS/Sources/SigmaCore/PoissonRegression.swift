import Foundation

public enum PoissonRegression {
    public static let title = "Регрессия Пуассона"

    public enum Link: String, CaseIterable, Codable, Sendable {
        case log = "Log"
        case sqrt = "Sqrt"
        case identity = "Identity"

        func transform(_ mean: Double) -> Double {
            switch self {
            case .log: Foundation.log(mean)
            case .sqrt: Foundation.sqrt(mean)
            case .identity: mean
            }
        }

        func inverse(_ eta: Double) -> Double {
            switch self {
            case .log: return inverseCount(exp(eta), eta)
            case .sqrt: return inverseCount(eta * eta, eta)
            case .identity: return eta
            }
        }

        // A count on its own link scale must give zero deviance and
        // Pearson residual, even after multiplication by a large weight.
        private func inverseCount(_ mean: Double, _ eta: Double) -> Double {
            let count = mean.rounded()
            if count > 0, count <= Double(Int32.max), count != mean, transform(count) == eta { return count }
            return mean
        }

        func slope(_ eta: Double) -> Double {
            switch self {
            case .log: inverse(eta)
            case .sqrt: 2 * eta
            case .identity: 1
            }
        }
    }

    public struct Coefficient: Codable, Equatable, Sendable {
        public let term: String
        public let estimate: Double
        public let standardError: Double
        public let z: Double
        public let p: Double
        public let lower: Double
        public let upper: Double
    }

    public struct Observation: Codable, Equatable, Identifiable, Sendable {
        public let row: Int
        public let observed: Double
        public let fitted: Double
        public let residual: Double
        public let standardizedResidual: Double?
        public let leverage: Double
        public var id: Int { row }
    }

    public struct Prediction: Codable, Equatable, Sendable {
        public let count: Double
        public let standardError: Double
        public let lower: Double
        public let upper: Double
    }

    public struct Model: Codable, Equatable, Sendable {
        public let response: String
        public let predictors: [RegressionPredictor]
        public let confidence: Double
        public let link: Link
        let terms: [RegressionTerm]
        let explicitTerms: [RegressionTerm]?
        let centers: [Double]
        let scales: [Double]
        let estimates: [Double]
        let covariance: Data
        let responseColumnID: String?
        let savedIntervalKind: PredictionIntervalKind?
        var hasUnweightedRows: Bool? = nil
        public var intervalKind: PredictionIntervalKind { savedIntervalKind ?? .twoSided }

        public func predict(_ values: [Cell]) throws -> Prediction {
            guard values.count == predictors.count else { throw SigmaError.invalid("Укажите значение каждого предиктора.") }
            return try predictionEvaluator()(values)
        }

        func predictionEvaluator(confidence level: Double? = nil, interval: PredictionIntervalKind = .twoSided) throws
            -> ([Cell]) throws -> Prediction {
            let confidence = level ?? self.confidence
            let damaged = SigmaError.invalid("Параметры сохранённой модели Пуассона повреждены.")
            let width = estimates.count
            guard (2...LikelihoodRegression.maxParameters).contains(width), centers.count == width, scales.count == width,
                  scales.allSatisfy({ $0.isFinite && $0 > 0 }), confidence > 0, confidence < 1,
                  let covariance = MixedMatrix(rows: width, columns: width, packed: covariance) else { throw damaged }
            let design = try RegressionDesign(predictors: predictors, terms: terms, limit: width, limitError: damaged,
                                              explicitTerms: explicitTerms)
            guard design.names.count == width else { throw damaged }
            let critical = interval.criticalValue(confidence)
            return { values in
                let raw = try design.row(design.encode(values))
                let row = raw.indices.map { (raw[$0] - centers[$0]) / scales[$0] }
                let eta = LinearRegression.dot(row, estimates)
                let variance = covariance.quadratic(row)
                let fit = link.inverse(eta)
                guard eta.isFinite, fit.isFinite, variance.isFinite, variance >= 0 else { throw Statistics.rangeError }
                guard fit >= 0 else { throw SigmaError.invalid("При тождественной связи ожидаемое число событий отрицательно.") }
                let se = sqrt(variance)
                let halfWidth = critical * se
                let left = link.inverse(eta - halfWidth), right = link.inverse(eta + halfWidth)
                let lower: Double, upper: Double
                if interval == .twoSided {
                    lower = link == .sqrt && abs(eta) <= halfWidth ? 0 : max(0, min(left, right))
                    upper = max(left, right)
                } else {
                    // For these two inverse links Minitab bounds both endpoints before ordering them.
                    let floor = link == .log ? 0 : 1e-12
                    lower = max(floor, min(left, right))
                    upper = max(floor, max(left, right))
                }
                let standardError = abs(link.slope(eta)) * se
                guard (!interval.includesLower || lower.isFinite), (!interval.includesUpper || upper.isFinite),
                      standardError.isFinite else { throw Statistics.rangeError }
                return Prediction(count: fit, standardError: standardError, lower: lower, upper: upper)
            }
        }
    }

    public struct Result: Codable, Equatable, Sendable {
        public let model: Model
        public let coefficients: [Coefficient]
        public let tests: [RegressionChiSquareTest]
        public let goodnessOfFit: [RegressionChiSquareTest]
        public let observations: [Observation]
        public let missing: Int
        public let devianceRSquared: Double?
        public let adjustedDevianceRSquared: Double?
        public let aic: Double
        public let aicc: Double?
        public let bic: Double

        public func report(in sheet: Worksheet, frequency: Column? = nil, weights: Column? = nil) -> AnalysisRun {
            let names = Dictionary(model.predictors.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
            let terms = model.explicitTerms ?? (model.predictors.map { RegressionTerm([$0.id]) } + model.terms)
            let labels = terms.map { $0.predictorIDs.compactMap { names[$0] }.joined(separator: " × ") }
            var parameters = [model.link.rawValue, "Доверие \(model.confidence.formatted(.percent))"]
            if let frequency { parameters.append("Частоты \(frequency.name)") }
            if let weights { parameters.append("Веса \(weights.name)") }
            return AnalysisRun(title: PoissonRegression.title, worksheet: sheet.name, worksheetID: sheet.id,
                worksheetRevision: sheet.dataRevision, inputs: ["\(model.response) ~ \(labels.joined(separator: " + "))"],
                parameters: parameters, metrics: [AnalysisMetric("Использовано строк", Double(observations.count)),
                AnalysisMetric("Исключено строк", Double(missing))], poissonRegression: self)
        }
    }

    public static func fit(response: Column, predictors: [Column], categorical: Set<String> = [],
                           additionalTerms: [RegressionTerm] = [], explicitTerms: [RegressionTerm]? = nil,
                           factorCoding: RegressionFactorCoding = .reference, frequency: Column? = nil, weights: Column? = nil,
                           confidence: Double = 0.95, link: Link = .log, cancellation: () throws -> Void = {}) throws -> Result {
        let inputs = [response] + predictors + [frequency, weights].compactMap { $0 }
        guard response.kind == .numeric, !predictors.isEmpty, confidence > 0, confidence < 1,
              Set(inputs.map(\.id)).count == inputs.count, inputs.allSatisfy({ $0.values.count == response.values.count }),
              frequency == nil || frequency?.kind == .numeric, weights == nil || weights?.kind == .numeric else {
            throw SigmaError.invalid("Укажите числовые счётчики, разные предикторы и столбцы частот или весов той же длины.")
        }
        var data: [Count] = []
        for row in response.values.indices {
            if row.isMultiple(of: 256) { try cancellation() }
            let values = inputs.map { $0.values[row] }
            guard values.allSatisfy({ $0 != .missing && $0 != .text("") }) else { continue }
            let count = Count.integer(response.values[row])
            let repetitions = frequency.map { Count.integer($0.values[row]) } ?? 1
            let weight = weights.map { $0.values[row].number } ?? 1
            guard let count, let repetitions, let weight, weight >= 0, (weight * repetitions).isFinite else {
                throw SigmaError.invalid("Строка \(row + 1). Счётчики и частоты должны быть целыми неотрицательными числами, а веса конечными и неотрицательными.")
            }
            if repetitions > 0, weight > 0 { data.append(Count(row: row, value: count, frequency: repetitions, weight: repetitions * weight)) }
        }
        let n = data.count, total = data.reduce(0.0) { $0 + $1.value * $1.weight }, mass = data.reduce(0.0) { $0 + $1.weight }
        guard n > 1, total.isFinite, mass.isFinite, total > 0, total / mass > 0 else {
            throw SigmaError.invalid("Для оценки нужны заполненные строки и положительная сумма событий.")
        }
        let definitions = try predictors.map { column in
            let factor = column.kind != .numeric || categorical.contains(column.id)
            let levels = factor ? Set(data.map { column.values[$0.row] }).sorted(by: Cell.levelPrecedes) : []
            guard !factor || levels.count >= 2 else {
                throw SigmaError.invalid("У фактора «\(column.name)» нужен как минимум второй уровень.")
            }
            return RegressionPredictor(id: column.id, name: column.name, levels: levels, coding: factor ? factorCoding : nil, nested: nil)
        }
        let design = try RegressionDesign(predictors: definitions, terms: additionalTerms,
            limit: min(n, LikelihoodRegression.maxParameters, WorkbookReading.maxCells / n),
            limitError: .invalid("Слишком мало полных строк или слишком много параметров модели Пуассона."), explicitTerms: explicitTerms)
        let sample = try LikelihoodRegression.designMatrix(design, predictors: predictors, rows: data.map(\.row), cancellation: cancellation)
        // A rounded weighted sum can move even a constant series away
        // from its exact mean. Use the same corrected center for the null fit.
        let center = total / mass
        let (delta, remainder) = Statistics.sumParts(data.lazy.map { ($0.value - center) * $0.weight })
        let average = center + (delta + remainder) / mass
        guard average.isFinite, average > 0 else { throw Statistics.rangeError }
        let initial = link.transform(average)
        let failure = SigmaError.invalid("У модели нет устойчивой оценки с положительными ожиданиями. Проверьте функцию связи и предикторы.")
        let centeredScore: LikelihoodRegression.CenteredScore? = link == .log ? { index, offset in
            let row = data[index]
            return row.weight * (row.value - average).addingProduct(-average, expm1(offset))
        } : nil
        let fit = try LikelihoodRegression.fit(x: sample.matrix, initial: initial, noConvergence: failure,
                                               cancellation: cancellation, centeredScore: centeredScore) {
            data[$0].evaluate($1, link: link)
        }
        var model = Model(response: response.name, predictors: definitions, confidence: confidence, link: link, terms: additionalTerms,
                          explicitTerms: explicitTerms, centers: sample.centers, scales: sample.scales, estimates: fit.estimates,
                          covariance: fit.covariance.packed, responseColumnID: response.id, savedIntervalKind: nil)
        model.hasUnweightedRows = frequency == nil && weights == nil
        return try summarize(model, fit: fit, design: design, x: sample.matrix, data: data, nullMean: average,
                             missing: (inputs.map(\.dataRowCount).max() ?? 0) - n, cancellation: cancellation)
    }

    private struct Count {
        let row: Int
        let value: Double
        let frequency: Double
        let weight: Double

        static func integer(_ cell: Cell) -> Double? {
            guard let number = cell.number, number >= 0, number <= Double(Int32.max), number.rounded(.towardZero) == number else { return nil }
            return number
        }

        func evaluate(_ eta: Double, link: Link) -> LikelihoodRegression.Row {
            let mean = link.inverse(eta)
            guard mean.isFinite, mean > 0, link == .log || eta > 0 else { return .init(loss: .infinity, score: 0, weight: 0) }
            let score: Double, curvature: Double, logMean: Double
            switch link {
            case .log:
                score = value - mean
                curvature = mean
                logMean = eta
            case .sqrt:
                score = 2 * (value / eta - eta)
                curvature = 2 * (1 + value / mean)
                logMean = 2 * log(eta)
            case .identity:
                score = value / mean - 1
                curvature = value / mean / mean
                logMean = log(mean)
            }
            let loss: Double
            if value == 0 {
                loss = mean
            } else {
                // Avoid cancellation of the linear terms in the Poisson deviance.
                let delta = (mean - value) / value
                if abs(delta) < 0.001 {
                    loss = value * delta * delta * (0.5 + delta * (-1.0 / 3 + delta * (0.25 - delta / 5)))
                } else if abs(delta) <= 0.5 {
                    loss = value * (delta - log1p(delta))
                } else {
                    loss = max(0, mean - value + value * (log(value) - logMean))
                }
            }
            return .init(loss: weight * loss, score: weight * score, weight: weight * curvature)
        }
    }

    private static func criticalValue(_ confidence: Double) -> Double {
        -Statistics.normalQuantile((1 - confidence) / 2)
    }

    private static func summarize(_ model: Model, fit: LikelihoodRegression.Fit, design: RegressionDesign,
                                  x: MixedMatrix, data: [Count], nullMean: Double, missing: Int,
                                  cancellation: () throws -> Void) throws -> Result {
        let p = x.columns, n = data.count
        let critical = criticalValue(model.confidence)
        let (estimates, errors) = LikelihoodRegression.uncoded(fit, centers: model.centers, scales: model.scales)
        let coefficients = try estimates.indices.map { index in
            let estimate = estimates[index], se = errors[index], z = estimate / se
            let lower = estimate - critical * se, upper = estimate + critical * se
            guard [z, se, lower, upper].allSatisfy(\.isFinite), se > 0 else { throw Statistics.rangeError }
            return Coefficient(term: design.names[index], estimate: estimate, standardError: se,
                               z: z, p: erfc(abs(z) / sqrt(2)), lower: lower, upper: upper)
        }
        let tests = [try RegressionChiSquareTest.wald("Регрессия", 1..<p, fit: fit)] +
            (try design.groups.map { try RegressionChiSquareTest.wald($0.name, $0.range, fit: fit) })
        let projected = x.multiply(fit.covariance)
        var observations: [Observation] = []
        var pearson = 0.0, saturatedLoss = 0.0
        for index in data.indices {
            if index.isMultiple(of: 256) { try cancellation() }
            let row = data[index], eta = fit.eta[index], mean = model.link.inverse(eta)
            let contribution = row.evaluate(eta, link: model.link)
            let delta = row.value - mean
            pearson += row.weight * (delta / sqrt(mean)) * (delta / sqrt(mean))
            if row.value > 0 { saturatedLoss += row.weight * (row.value - row.value * log(row.value) + lgamma(row.value + 1)) }
            let weight = contribution.weight
            let leverage = min(1, max(0, weight * (0..<p).reduce(0.0) { $0 + x[index, $1] * projected[index, $1] }))
            let residual = (delta < 0 ? -1.0 : 1.0) * sqrt(2 * contribution.loss)
            observations.append(Observation(row: row.row + 1, observed: row.value, fitted: mean, residual: residual,
                                           standardizedResidual: leverage < 1 ? residual / sqrt(1 - leverage) : nil, leverage: leverage))
        }
        let deviance = 2 * fit.loss
        let nullDeviance = 2 * data.reduce(0.0) { $0 + $1.evaluate(model.link.transform(nullMean), link: model.link).loss }
        let negLogLikelihood = fit.loss + saturatedLoss
        let aic = 2 * (negLogLikelihood + Double(p))
        let aicc = n > p + 1 ? aic + 2 * Double(p * (p + 1)) / Double(n - p - 1) : nil
        let bic = 2 * negLogLikelihood + Double(p) * log(Double(n))
        let df = Int(data.reduce(0.0) { $0 + $1.frequency }) - p
        guard [deviance, nullDeviance, aic, bic].allSatisfy(\.isFinite) else { throw Statistics.rangeError }
        var goodness: [RegressionChiSquareTest] = []
        if df > 0 {
            goodness.append(try RegressionChiSquareTest("Девианс", df, deviance))
            if pearson.isFinite { goodness.append(try RegressionChiSquareTest("Пирсон", df, pearson)) }
        }
        return Result(model: model, coefficients: coefficients, tests: tests, goodnessOfFit: goodness, observations: observations,
                      missing: missing, devianceRSquared: nullDeviance > 0 ? max(0, 1 - deviance / nullDeviance) : nil,
                      adjustedDevianceRSquared: nullDeviance > 0 ? max(0, 1 - (deviance + Double(p - 1)) / nullDeviance) : nil,
                      aic: aic, aicc: aicc, bic: bic)
    }
}
