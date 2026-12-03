import Foundation

public enum BinaryLogistic {
    public static let fittedLineTitle = "Линия бинарной регрессии"

    public struct LineOptions: Codable, Equatable, Sendable {
        public let showData: Bool
        public let showConfidence: Bool

        public init(showData: Bool = true, showConfidence: Bool = false) {
            self.showData = showData
            self.showConfidence = showConfidence
        }
    }

    public struct FittedLine: Codable, Equatable, Sendable {
        public struct Point: Codable, Equatable, Identifiable, Sendable {
            public let x: Double
            public let fit: Prediction
            public var id: Double { x }
        }

        public let options: LineOptions
        public let predictorValues: [Double]
        public let curve: [Point]
        public let errorDeviance: Double
        public let totalDeviance: Double
    }

    public struct Interval: Codable, Equatable, Sendable {
        public let lower: Double
        public let upper: Double
    }

    public struct Coefficient: Codable, Equatable, Sendable {
        public let term: String
        public let estimate: Double
        public let standardError: Double
        public let z: Double
        public let p: Double
        public let interval: Interval
        public let oddsRatio: Double?
        public let oddsInterval: Interval?
    }

    public typealias Test = RegressionChiSquareTest

    public struct ROCPoint: Codable, Equatable, Sendable {
        public let falsePositive: Double
        public let truePositive: Double
    }

    public struct Observation: Codable, Equatable, Identifiable, Sendable {
        public let row: Int
        public let observed: Double
        public let probability: Double
        public let devianceResidual: Double
        public let standardizedResidual: Double?
        public let leverage: Double
        public var id: Int { row }
    }

    public struct Prediction: Codable, Equatable, Sendable {
        public let probability: Double
        public let standardError: Double
        public let interval: Interval
    }

    public struct Model: Codable, Equatable, Sendable {
        public let response: String
        public let event: Cell?
        public let predictors: [RegressionPredictor]
        public let confidence: Double
        let terms: [RegressionTerm]
        let explicitTerms: [RegressionTerm]?
        let centers: [Double]
        let scales: [Double]
        let estimates: [Double]
        let covariance: Data
        let savedLink: Link?
        let responseColumnID: String?
        let savedIntervalKind: PredictionIntervalKind?
        var hasUnweightedRows: Bool? = nil
        var factorialInputCoding: [String: LinearRegressionModel.InputCoding]? = nil
        var factorialProjection: FactorialAnalysis.PredictionProjection? = nil
        var factorialCovariateMeans: [String: Double]? = nil
        public var intervalKind: PredictionIntervalKind { savedIntervalKind ?? .twoSided }
        public var link: Link { savedLink ?? .logit }

        func usingFactorialDesign(_ inputs: FactorialAnalysis.PredictionInputs) -> Self {
            Self(response: response, event: event, predictors: inputs.predictors, confidence: confidence,
                 terms: [], explicitTerms: inputs.terms, centers: centers, scales: scales,
                 estimates: estimates, covariance: covariance, savedLink: savedLink,
                 responseColumnID: responseColumnID, savedIntervalKind: savedIntervalKind,
                 factorialInputCoding: inputs.coding, factorialProjection: inputs.projection,
                 factorialCovariateMeans: inputs.covariateMeans.isEmpty ? nil : inputs.covariateMeans)
        }

        public func predict(_ values: [Cell]) throws -> Prediction {
            guard values.count == predictors.count else { throw SigmaError.invalid("Укажите значение каждого предиктора.") }
            return try predictionEvaluator()(values)
        }

        func predictionEvaluator(confidence level: Double? = nil, interval: PredictionIntervalKind = .twoSided, center: Bool = false) throws
            -> ([Cell]) throws -> Prediction {
            let confidence = level ?? self.confidence
            let damaged = SigmaError.invalid("Параметры сохранённой логистической модели повреждены.")
            let width = estimates.count
            guard (2...LikelihoodRegression.maxParameters).contains(width), centers.count == width, scales.count == width,
                  scales.allSatisfy({ $0.isFinite && $0 > 0 }), (0..<1).contains(confidence), confidence > 0,
                  let matrix = MixedMatrix(rows: width, columns: width, packed: covariance) else { throw damaged }
            let limit = factorialProjection?.width ?? width
            guard (1...2_000).contains(limit) else { throw damaged }
            let design = try RegressionDesign(predictors: predictors, terms: terms, limit: limit, limitError: damaged,
                                              explicitTerms: explicitTerms)
            guard factorialProjection?.validate(layoutWidth: design.names.count, fittedWidth: width)
                    ?? (design.names.count == width) else { throw damaged }
            let critical = interval.criticalValue(confidence)
            return { values in
                guard values.count == predictors.count else { throw damaged }
                let inputs = try zip(predictors, values).map { predictor, value in
                    try factorialInputCoding?[predictor.id]?.encode(value) ?? value
                }
                let row = try design.row(design.encode(inputs))
                let raw = factorialProjection?.project(row, center: center) ?? row
                let x = raw.indices.map { (raw[$0] - centers[$0]) / scales[$0] }
                let eta = LinearRegression.dot(x, estimates)
                let variance = matrix.quadratic(x)
                guard eta.isFinite, variance.isFinite, variance >= 0 else { throw Statistics.rangeError }
                let fit = link.evaluate(eta)
                let se = sqrt(variance)
                let halfWidth = critical * se
                return Prediction(probability: fit.probability, standardError: fit.slope * se,
                                  interval: Interval(lower: link.evaluate(eta - halfWidth).probability,
                                                     upper: link.evaluate(eta + halfWidth).probability))
            }
        }
    }

    public struct Result: Codable, Equatable, Sendable {
        public let model: Model
        public let coefficients: [Coefficient]
        public let tests: [Test]
        public let goodnessOfFit: [Test]
        public let observations: [Observation]
        public let roc: [ROCPoint]
        public let auc: Double
        public let events: Double
        public let trials: Double
        public let missing: Int
        public let devianceRSquared: Double?
        public let adjustedDevianceRSquared: Double?
        public let aic: Double
        public let aicc: Double?
        public let bic: Double
        public let line: FittedLine?
        public let factorial: FactorialStatistics?

        public func report(in sheet: Worksheet, trials: Column? = nil, frequency: Column? = nil,
                           eventName: String? = nil) -> AnalysisRun {
            let names = Dictionary(model.predictors.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
            let terms = model.explicitTerms ?? (model.predictors.map { RegressionTerm([$0.id]) } + model.terms)
            let labels = terms.map {
                $0.predictorIDs.compactMap { names[$0] }.joined(separator: " × ")
            }
            var parameters = [model.link.rawValue, "Доверие \(model.confidence.formatted(.percent))"]
            if let event = eventName ?? model.event?.text { parameters.append("Событие \(event)") }
            if let trials { parameters.append("Испытания \(trials.name)") }
            if let frequency { parameters.append("Частоты \(frequency.name)") }
            let metrics = [AnalysisMetric("Использовано строк", Double(observations.count)),
                           AnalysisMetric("Исключено строк", Double(missing)),
                           AnalysisMetric("Число событий", events), AnalysisMetric("Число испытаний", self.trials)]
            return AnalysisRun(title: line == nil ? "Бинарная логистическая регрессия" : BinaryLogistic.fittedLineTitle,
                               worksheet: sheet.name, worksheetID: sheet.id, worksheetRevision: sheet.dataRevision,
                               inputs: ["\(model.response) ~ \(labels.joined(separator: " + "))"], parameters: parameters,
                               metrics: metrics, binaryLogistic: self)
        }
    }

    public static func levels(in response: Column) -> [Cell] {
        var values = Set<Cell>()
        for value in response.values where value != .missing && value != .text("") {
            values.insert(value)
            if values.count > 2 { return [] }
        }
        return values.sorted(by: Cell.levelPrecedes)
    }

    public static func fit(response: Column, event: Cell? = nil, trials: Column? = nil, frequency: Column? = nil,
                           predictors: [Column], categorical: Set<String> = [], additionalTerms: [RegressionTerm] = [],
                           explicitTerms: [RegressionTerm]? = nil, factorCoding: RegressionFactorCoding = .reference,
                           confidence: Double = 0.95, link: Link = .logit, line: LineOptions? = nil,
                           factorial: FactorialControls? = nil,
                           cancellation: () throws -> Void = {}) throws -> Result {
        let inputs = [response] + predictors + [trials, frequency, factorial?.weight].compactMap { $0 }
        let interceptOnly = predictors.isEmpty && explicitTerms == [] && factorial != nil
        guard !predictors.isEmpty || interceptOnly, response.kind != .dateSerial, confidence > 0, confidence < 1,
              Set(inputs.map(\.id)).count == inputs.count, inputs.allSatisfy({ $0.values.count == response.values.count }),
              trials == nil || (response.kind == .numeric && trials?.kind == .numeric && frequency == nil),
              frequency == nil || frequency?.kind == .numeric,
              factorial == nil || (trials != nil && line == nil) else {
            throw SigmaError.invalid("Укажите разные столбцы отклика, предикторов и частот, а также уровень доверия от 0 до 100%.")
        }
        if line != nil {
            guard predictors.count == 1, predictors[0].kind == .numeric, !categorical.contains(predictors[0].id),
                  additionalTerms.isEmpty, explicitTerms == nil else { throw SigmaError.invalid("Для линии нужен один числовой предиктор.") }
        }
        let observedLevels = trials == nil ? levels(in: response) : []
        let event = trials == nil ? (event ?? observedLevels.last) : nil
        guard trials != nil || (observedLevels.count == 2 && event.map(observedLevels.contains) == true) else {
            throw SigmaError.invalid("Двоичный отклик должен иметь ровно два значения. Выберите одно из них как событие.")
        }
        var data: [Counts] = []
        for row in response.values.indices {
            if row.isMultiple(of: 256) { try cancellation() }
            let values = inputs.map { $0.values[row] }
            guard values.allSatisfy({ $0 != .missing && $0 != .text("") }) else { continue }
            if let trials {
                guard let positive = integer(response.values[row]), let total = integer(trials.values[row]),
                      total > 0, positive <= total else { throw countError(row) }
                let caseWeight = factorial?.weight?.values[row].number ?? 1
                guard caseWeight.isFinite, caseWeight >= 0 else { throw countError(row) }
                if caseWeight == 0 { continue }
                data.append(Counts(row: row, positive: positive * caseWeight, negative: (total - positive) * caseWeight,
                                   frequency: 1, caseWeight: caseWeight, rawPositive: positive, rawTotal: total))
            } else {
                var weight = 1.0
                if let frequency {
                    guard let value = integer(frequency.values[row]) else { throw countError(row) }
                    if value == 0 { continue }
                    weight = value
                }
                let positive = response.values[row] == event ? weight : 0
                data.append(Counts(row: row, positive: positive, negative: weight - positive, frequency: weight))
            }
        }
        let positive = data.reduce(0) { $0 + $1.positive }
        let negative = data.reduce(0) { $0 + $1.negative }
        let n = data.count
        guard positive > 0, negative > 0, n > 1 else {
            throw SigmaError.invalid("Среди полных строк нужны и события, и несобытия.")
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
            limitError: .invalid("Слишком мало полных строк или слишком много параметров логистической модели."),
            explicitTerms: explicitTerms)
        let matrix = try LikelihoodRegression.designMatrix(design, predictors: predictors, rows: data.map(\.row), cancellation: cancellation)
        let x = matrix.matrix
        let evaluate: (Int, Double) -> LikelihoodRegression.Row = { index, eta in
            let row = data[index], value = link.evaluate(eta)
            return LikelihoodRegression.Row(loss: weighted(row.positive, value.eventLoss) + weighted(row.negative, value.otherLoss),
                score: weighted(row.positive, value.eventScore) - weighted(row.negative, value.otherScore),
                weight: weighted(row.positive, value.eventWeight) + weighted(row.negative, value.otherWeight))
        }
        let initial = link.intercept(events: positive, others: negative)
        let fitted: LikelihoodRegression.Fit
        if let factorial {
            var start = [initial] + Array(repeating: 0.0, count: x.columns - 1)
            if let coefficients = factorial.start {
                guard coefficients.count == x.columns, coefficients.allSatisfy(\.isFinite) else {
                    throw SigmaError.invalid("Укажите по одному начальному коэффициенту на столбец модели.")
                }
                start = zip(coefficients, matrix.scales).map(*)
                start[0] += LinearRegression.dot(coefficients, matrix.centers)
            }
            fitted = try LikelihoodRegression.fit(x: x, start: start, iterations: factorial.iterations,
                                                  coefficientTolerance: factorial.convergence, noConvergence: noConvergence,
                                                  cancellation: cancellation, evaluate: evaluate)
        } else {
            fitted = try LikelihoodRegression.fit(x: x, initial: initial, noConvergence: noConvergence,
                                                  cancellation: cancellation, evaluate: evaluate)
        }
        var model = Model(response: response.name, event: event, predictors: definitions, confidence: confidence,
                          terms: additionalTerms, explicitTerms: explicitTerms, centers: matrix.centers, scales: matrix.scales,
                          estimates: fitted.estimates,
                          covariance: fitted.covariance.packed, savedLink: link == .logit ? nil : link, responseColumnID: response.id,
                          savedIntervalKind: factorial?.interval)
        model.hasUnweightedRows = trials == nil && frequency == nil
        let lineInput = line.map { options in (options, data.compactMap { predictors[0].values[$0.row].number }) }
        return try summarize(model, design: design, x: x, data: data, positives: positive, negatives: negative,
                             fitted: fitted, missing: response.values.count - n, lineInput: lineInput,
                             factorial: factorial, evaluate: evaluate, cancellation: cancellation)
    }

    struct Counts {
        let row: Int
        let positive: Double
        let negative: Double
        let frequency: Double
        var caseWeight = 1.0
        var rawPositive: Double? = nil
        var rawTotal: Double? = nil
        var total: Double { positive + negative }
    }

    static let noConvergence = SigmaError.invalid("Конечные оценки не найдены. Проверьте разделение событий и несобытий предикторами.")

    private static func integer(_ cell: Cell) -> Double? {
        guard let value = cell.number, value >= 0, value <= Double(Int32.max), value.rounded(.towardZero) == value else { return nil }
        return value
    }

    private static func countError(_ row: Int) -> SigmaError {
        .invalid("Строка \(row + 1). Нужны целые частоты и числа событий от нуля до числа испытаний.")
    }

    private static func criticalValue(_ confidence: Double) -> Double {
        -Statistics.normalQuantile((1 - confidence) / 2)
    }

    private static func weighted(_ count: Double, _ value: Double) -> Double {
        count == 0 ? 0 : count * value
    }

    private static func losses(_ data: [Counts], _ evaluations: [Evaluation]) -> [Double] {
        zip(data, evaluations).map { row, value in
            weighted(row.positive, value.eventLoss) + weighted(row.negative, value.otherLoss)
        }
    }

    private static func summarize(_ model: Model, design: RegressionDesign, x: MixedMatrix, data: [Counts],
                                  positives: Double, negatives: Double, fitted: LikelihoodRegression.Fit, missing: Int,
                                  lineInput: (LineOptions, [Double])?, factorial: FactorialControls?,
                                  evaluate: (Int, Double) -> LikelihoodRegression.Row,
                                  cancellation: () throws -> Void) throws -> Result {
        let n = data.count, p = x.columns
        let covariance = fitted.covariance
        let (estimates, errors) = LikelihoodRegression.uncoded(fitted, centers: model.centers, scales: model.scales)
        let zCritical = factorial?.interval.criticalValue(model.confidence) ?? criticalValue(model.confidence)
        let interactions = Set((model.explicitTerms ?? model.terms).filter { $0.predictorIDs.count > 1 }.flatMap(\.predictorIDs))
        let oddsEffects = Set(design.groups.filter {
            $0.predictors.count == 1 && model.predictors[$0.predictors[0]].coding != .effects &&
                !interactions.contains(model.predictors[$0.predictors[0]].id)
        }.flatMap(\.range))
        let coefficients = try estimates.indices.map { index in
            let se = errors[index]
            let value = estimates[index]
            guard se > 0, se.isFinite, value.isFinite else { throw Statistics.rangeError }
            let z = value / se
            let interval = Interval(lower: value - zCritical * se, upper: value + zCritical * se)
            guard z.isFinite, interval.lower.isFinite, interval.upper.isFinite else { throw Statistics.rangeError }
            let odds = exp(value), lower = exp(interval.lower), upper = exp(interval.upper)
            let showOdds = model.link == .logit && oddsEffects.contains(index) && odds.isFinite && upper.isFinite
            return Coefficient(term: design.names[index], estimate: value, standardError: se, z: z, p: erfc(abs(z) / sqrt(2)),
                interval: interval, oddsRatio: showOdds ? odds : nil, oddsInterval: showOdds ? Interval(lower: lower, upper: upper) : nil)
        }
        let probability = fitted.eta.map(model.link.evaluate)
        let loss = losses(data, probability)
        let xCov = x.multiply(covariance)
        var saturatedLoss = 0.0, pearson = 0.0
        var observations: [Observation] = []
        observations.reserveCapacity(n)
        for index in data.indices {
            if index.isMultiple(of: 256) { try cancellation() }
            let row = data[index], fitted = probability[index]
            let mean = row.positive / row.total
            let saturated = (row.positive > 0 ? row.positive * log(row.total / row.positive) : 0)
                + (row.negative > 0 ? row.negative * log(row.total / row.negative) : 0)
            saturatedLoss += saturated
            let delta = row.positive * fitted.complement - row.negative * fitted.probability
            let variance = row.total * fitted.probability * fitted.complement
            if variance > 0 { pearson += delta * delta / variance }
            else if delta != 0 { pearson = .infinity }
            let weight = weighted(row.positive, fitted.eventWeight) + weighted(row.negative, fitted.otherWeight)
            let residual = (delta < 0 ? -1.0 : 1.0) * sqrt(2 * max(0, loss[index] - saturated))
            let leverage = min(1, max(0, (0..<p).reduce(0.0) { $0 + x[index, $1] * xCov[index, $1] } * weight))
            observations.append(Observation(row: row.row + 1, observed: mean, probability: fitted.probability,
                                devianceResidual: residual, standardizedResidual: leverage < 1 ? residual / sqrt(1 - leverage) : nil,
                                leverage: leverage))
        }
        let total = positives + negatives
        let reducedLoss = positives * log1p(negatives / positives) + negatives * log1p(positives / negatives)
        let deviance = 2 * max(0, fitted.loss - saturatedLoss)
        let nullDeviance = 2 * max(0, reducedLoss - saturatedLoss)
        let line: FittedLine?
        let tests: [Test]
        if let (options, values) = lineInput, let lower = values.min(), let upper = values.max() {
            let curve = try (0...80).map { index -> FittedLine.Point in
                let fraction = Double(index) / 80
                let value = lower * (1 - fraction) + upper * fraction
                return FittedLine.Point(x: value, fit: try model.predict([.number(value)]))
            }
            line = FittedLine(options: options, predictorValues: values, curve: curve,
                              errorDeviance: deviance, totalDeviance: nullDeviance)
            let change = max(0, nullDeviance - deviance)
            tests = [try Test("Регрессия", 1, change), try Test(model.predictors[0].name, 1, change)]
        } else {
            line = nil
            tests = p == 1 ? [] : [try Test.wald("Регрессия", 1..<p, fit: fitted)] +
                (try design.groups.map { try Test.wald($0.name, $0.range, fit: fitted) })
        }
        let logBinomial = data.reduce(0.0) { sum, row in
            if row.positive == 0 || row.negative == 0 { return sum }
            let total = row.rawTotal ?? row.total, positive = row.rawPositive ?? row.positive
            return sum + row.caseWeight * (lgamma(total + 1) - lgamma(positive + 1) - lgamma(total - positive + 1))
        }
        let logLikelihood = -fitted.loss + logBinomial
        let aic = 2 * (Double(p) - logLikelihood)
        let aicc = n > p + 1 ? aic + 2 * Double(p * (p + 1)) / Double(n - p - 1) : nil
        let bic = -2 * logLikelihood + Double(p) * log(Double(n))
        let effectiveN = data.reduce(0.0) { $0 + $1.frequency }
        var goodness: [Test] = []
        if let count = Int(exactly: effectiveN.rounded(.towardZero)), count > p {
            let df = count - p
            goodness = [try Test("Девианс", df, deviance)]
            if pearson.isFinite { goodness.append(try Test("Пирсон", df, pearson)) }
        }
        let sorted = data.indices.sorted { fitted.eta[$0] < fitted.eta[$1] }
        let factorialResult: FactorialStatistics?
        if let factorial {
            let grouped = try factorialStatistics(factorial, model: model, matrix: x, fitted: fitted, data: data,
                                                    sorted: sorted, observations: observations, error: deviance,
                                                    totalDeviance: nullDeviance, nullLoss: reducedLoss,
                                                    evaluate: evaluate, cancellation: cancellation)
            factorialResult = grouped
            if let test = grouped.hosmer { goodness.append(test) }
        } else {
            factorialResult = nil
            if let hosmer = try hosmerLemeshow(sorted: sorted, data: data, eta: fitted.eta, probability: probability, total: total) {
                goodness.append(hosmer)
            }
        }
        let roc = receiverOperatingCurve(sorted: sorted, data: data, eta: fitted.eta, positives: positives, negatives: negatives)
        let auc = zip(roc, roc.dropFirst()).reduce(0.0) { sum, pair in
            sum + (pair.1.falsePositive - pair.0.falsePositive) * (pair.1.truePositive + pair.0.truePositive) / 2
        }
        return Result(model: model, coefficients: coefficients, tests: tests, goodnessOfFit: goodness, observations: observations,
                      roc: roc, auc: auc, events: factorial == nil ? positives : data.reduce(0) { $0 + ($1.rawPositive ?? $1.positive) },
                      trials: factorial == nil ? total : data.reduce(0) { $0 + ($1.rawTotal ?? $1.total) }, missing: missing,
                      devianceRSquared: nullDeviance > 0 ? max(0, 1 - deviance / nullDeviance) : nil,
                      adjustedDevianceRSquared: nullDeviance > 0 ? max(0, 1 - (deviance + Double(p - 1)) / nullDeviance) : nil,
                      aic: aic, aicc: aicc, bic: bic, line: line, factorial: factorialResult)
    }

    private static func hosmerLemeshow(sorted: [Int], data: [Counts], eta: [Double], probability: [Evaluation],
                                      total: Double) throws -> Test? {
        var groups = 0, statistic = 0.0
        var split = 1, cumulative = 0.0
        let count = Int(min(10, total))
        var expected = 0.0, expectedNegative = 0.0, observed = 0.0
        for (position, index) in sorted.enumerated() {
            let row = data[index], value = probability[index]
            cumulative += row.total
            expected += row.total * value.probability
            expectedNegative += row.total * value.complement
            observed += row.positive
            // Cut by trial count, keeping equal fitted values together across input formats.
            let last = position + 1 == sorted.count
            if !last, (eta[sorted[position + 1]] == eta[index] || cumulative < floor(total * Double(split) / Double(count))) { continue }
            guard expected > 0, expectedNegative > 0 else { return nil }
            let delta = observed - expected
            statistic += delta * delta * (1 / expected + 1 / expectedNegative)
            groups += 1
            expected = 0
            expectedNegative = 0
            observed = 0
            while split < count, floor(total * Double(split) / Double(count)) <= cumulative { split += 1 }
        }
        return groups > 2 ? try Test("Хосмер–Лемешоу", groups - 2, statistic) : nil
    }

    private static func receiverOperatingCurve(sorted: [Int], data: [Counts], eta: [Double],
                                               positives: Double, negatives: Double) -> [ROCPoint] {
        var points = [ROCPoint(falsePositive: 0, truePositive: 0)]
        var positive = 0.0, negative = 0.0
        for position in sorted.indices.reversed() {
            let index = sorted[position]
            positive += data[index].positive
            negative += data[index].negative
            if position == 0 || eta[sorted[position - 1]] != eta[index] {
                points.append(ROCPoint(falsePositive: negative / negatives, truePositive: positive / positives))
            }
        }
        return points
    }
}
