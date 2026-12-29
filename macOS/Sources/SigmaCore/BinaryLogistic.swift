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

        func predictionEquation(cancellation: () throws -> Void) throws -> MinitabProjectTable {
            let damaged = SigmaError.invalid("Параметры сохранённой логистической модели повреждены.")
            let width = estimates.count
            guard (1...LikelihoodRegression.maxParameters).contains(width), centers.count == width, scales.count == width,
                  scales.allSatisfy({ $0.isFinite && $0 > 0 }), factorialProjection == nil,
                  predictors.allSatisfy({ $0.nested == nil }) else { throw damaged }
            let design = try RegressionDesign(predictors: predictors, terms: terms, limit: width, limitError: damaged,
                                              explicitTerms: explicitTerms)
            guard design.names.count == width else { throw damaged }
            let coefficients = LikelihoodRegression.uncodedEstimates(estimates, centers: centers, scales: scales)
            guard coefficients.allSatisfy(\.isFinite) else { throw damaged }
            let heading = "\(link.rawValue)(P(\(event?.text ?? response))) = "
            func equation(constant: Double, terms: [(String, Double)]) -> Cell {
                let expression = terms.filter { $0.1 != 0 }.map { name, value in
                    (value < 0 ? " − " : " + ") + Cell.number(abs(value)).text + " · " + name
                }.joined()
                return .text(heading + Cell.number(constant).text + expression)
            }
            let factors = predictors.indices.filter { predictors[$0].isCategorical }
            if factors.isEmpty || factors.count == predictors.count {
                var names = Array(design.names.dropFirst())
                if !factors.isEmpty {
                    for group in design.groups {
                        for (column, offsets) in zip(group.range, group.offsets) {
                            let indicators = zip(group.predictors, offsets).map { index, offset in
                                let predictor = predictors[index]
                                if predictor.coding == .effects {
                                    let level = predictor.levels[offset].text
                                    let reference = predictor.levels[predictor.levels.count - 1].text
                                    return "(I(\(predictor.name) = \(level)) − I(\(predictor.name) = \(reference)))"
                                }
                                return "I(\(predictor.name) = \(predictor.levels[offset + 1].text))"
                            }
                            names[column - 1] = indicators.joined(separator: " × ")
                        }
                    }
                }
                return .init(section: nil, title: "Уравнение регрессии", headers: ["Модель"],
                             rows: [[equation(constant: coefficients[0], terms: Array(zip(names, coefficients.dropFirst())))]])
            }

            var levels: [[Cell]] = [[]]
            for index in factors {
                try cancellation()
                let choices = predictors[index].levels
                guard levels.count <= WorkbookReading.maxCells / width / choices.count else { throw Statistics.rangeError }
                levels = levels.flatMap { selected in choices.map { selected + [$0] } }
            }
            let rows = try levels.map { values -> [Cell] in
                try cancellation()
                let codes = try Dictionary(uniqueKeysWithValues: zip(factors, values).map { index, level in
                    (index, try predictors[index].encode(level))
                })
                var terms: [[Int]: Double] = [[]: coefficients[0]]
                for group in design.groups {
                    let numeric = group.predictors.filter { codes[$0] == nil }
                    for (column, offsets) in zip(group.range, group.offsets) {
                        let factor = zip(group.predictors, offsets).reduce(1.0) { value, item in
                            value * (codes[item.0]?[item.1] ?? 1)
                        }
                        terms[numeric, default: 0] += coefficients[column] * factor
                    }
                }
                let constant = terms.removeValue(forKey: []) ?? 0
                let named = terms.keys.sorted { $0.lexicographicallyPrecedes($1) }.map { key in
                    (key.map { predictors[$0].name }.joined(separator: " × "), terms[key, default: 0])
                }
                return values + [equation(constant: constant, terms: named)]
            }
            return .init(section: nil, title: "Уравнение регрессии",
                         headers: factors.map { predictors[$0].name } + ["Модель"], rows: rows)
        }

        func predictionEvaluator(confidence level: Double? = nil, interval: PredictionIntervalKind = .twoSided, center: Bool = false) throws
            -> ([Cell]) throws -> Prediction {
            let confidence = level ?? self.confidence
            let damaged = SigmaError.invalid("Параметры сохранённой логистической модели повреждены.")
            let width = estimates.count
            guard (1...LikelihoodRegression.maxParameters).contains(width), centers.count == width, scales.count == width,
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

    struct CrossValidation: Codable, Equatable, Sendable {
        struct Prediction: Codable, Equatable, Sendable {
            let row: Int
            let fold: Int
            let probability: Double
            let devianceResidual: Double?
        }

        let folds: Int
        let predictions: [Prediction]
        let averageLoss: Double
        var separationWarnings: [String]? = nil
    }

    struct TestValidation: Codable, Equatable, Sendable {
        let observations: [Observation]
        let averageLoss: Double
        let devianceRSquared: Double?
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
        var crossValidation: CrossValidation? = nil
        var testValidation: TestValidation? = nil

        public func report(in sheet: Worksheet, trials: Column? = nil, frequency: Column? = nil,
                           eventName: String? = nil, selection: RegressionSelection? = nil) -> AnalysisRun {
            let names = Dictionary(model.predictors.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
            let terms = model.explicitTerms ?? (model.predictors.map { RegressionTerm([$0.id]) } + model.terms)
            let labels = terms.map {
                $0.predictorIDs.compactMap { names[$0] }.joined(separator: " × ")
            }
            var parameters = [model.link.rawValue, "Доверие \(model.confidence.formatted(.percent))"]
            if let event = eventName ?? model.event?.text { parameters.append("Событие \(event)") }
            if let trials { parameters.append("Испытания \(trials.name)") }
            if let frequency { parameters.append("Частоты \(frequency.name)") }
            if let selection {
                if let validation = selection.binaryValidation {
                    parameters.append("\(selection.method.title): \(validation.criterion.title)")
                } else {
                    parameters.append("\(selection.method.title): α входа \(Cell.number(selection.entering).text), α удаления \(Cell.number(selection.removal).text)")
                }
            }
            var metrics = [AnalysisMetric("Использовано строк", Double(observations.count)),
                           AnalysisMetric("Исключено строк", Double(missing)),
                           AnalysisMetric("Число событий", events), AnalysisMetric("Число испытаний", self.trials)]
            if let test = testValidation {
                parameters.append("Проверка на отдельной выборке")
                metrics.append(AnalysisMetric("Проверочных строк", Double(test.observations.count)))
                metrics.append(AnalysisMetric("Проверочное среднее отрицательное логарифмическое правдоподобие", test.averageLoss))
                if let rSquared = test.devianceRSquared {
                    metrics.append(AnalysisMetric("Проверочный R² девианса, %", 100 * rSquared))
                }
            }
            if let validation = crossValidation {
                parameters.append("Кросс-валидация · \(validation.folds) блоков")
                parameters.append(contentsOf: validation.separationWarnings ?? [])
                metrics.append(AnalysisMetric("Проверочное среднее отрицательное логарифмическое правдоподобие", validation.averageLoss))
            }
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
                           factorial: FactorialControls? = nil, selection: RegressionSelection? = nil,
                           foldIDs: Column? = nil, testSet: (column: Column, testValue: Cell)? = nil,
                           cancellation: () throws -> Void = {}) throws -> Result {
        if let selection {
            let forwardValidation = selection.method == .validation && selection.binaryValidation != nil && testSet != nil
                && trials == nil && frequency == nil
            guard (selection.method == .stepwise || forwardValidation), selection.valid, selection.hierarchy != .atEnd,
                  !selection.categoricalOnly, !selection.addTogether, line == nil, factorial == nil else {
                throw SigmaError.invalid("Проверьте параметры пошагового отбора двоичной регрессии.")
            }
        }
        if let validationIDs = foldIDs ?? testSet?.column {
            guard validationIDs.values.count == response.values.count, line == nil, factorial == nil,
                  foldIDs == nil || testSet == nil else {
                throw SigmaError.invalid("Укажите один столбец проверки той же длины, что и отклик.")
            }
        }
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
        let validationRows = (foldIDs ?? testSet?.column)?.dataRowCount ?? 0
        let missing = max(inputs.map(\.dataRowCount).max() ?? 0, validationRows) - data.count
        var testData: [Counts] = []
        if let (column, testValue) = testSet {
            let groups = Dictionary(grouping: data, by: { column.values[$0.row] })
            guard groups.count == 2, !groups.keys.contains(.missing), !groups.keys.contains(.text("")),
                  groups.keys.allSatisfy({ $0.number?.isFinite ?? true }), let heldOut = groups[testValue] else {
                throw SigmaError.invalid("Для TEST укажите два значения в столбце разбиения и одно из них для проверки.")
            }
            testData = heldOut
            data.removeAll { column.values[$0.row] == testValue }
        }
        let positive = data.reduce(0) { $0 + $1.positive }
        let negative = data.reduce(0) { $0 + $1.negative }
        let n = data.count
        guard positive > 0, negative > 0, n > 1 else {
            throw SigmaError.invalid("Среди полных строк нужны и события, и несобытия.")
        }
        var definitions = try predictors.map { column in
            let factor = column.kind != .numeric || categorical.contains(column.id)
            let levels = factor ? Set(data.map { column.values[$0.row] }).sorted(by: Cell.levelPrecedes) : []
            guard !factor || levels.count >= 2 else {
                throw SigmaError.invalid("У фактора «\(column.name)» нужен как минимум второй уровень.")
            }
            return RegressionPredictor(id: column.id, name: column.name, levels: levels, coding: factor ? factorCoding : nil, nested: nil)
        }
        let evaluate: (Int, Double) -> LikelihoodRegression.Row = { index, eta in
            let row = data[index], value = link.evaluate(eta)
            return LikelihoodRegression.Row(loss: weighted(row.positive, value.eventLoss) + weighted(row.negative, value.otherLoss),
                score: weighted(row.positive, value.eventScore) - weighted(row.negative, value.otherScore),
                weight: weighted(row.positive, value.eventWeight) + weighted(row.negative, value.otherWeight))
        }
        let initial = link.intercept(events: positive, others: negative)
        let centeredScore = link == .logit ? logitScore(positive: positive, negative: negative) { data[$0] } : nil
        let rows = data.map(\.row)
        let limit = min(n, LikelihoodRegression.maxParameters, WorkbookReading.maxCells / n)
        let limitError = SigmaError.invalid("Слишком мало полных строк или слишком много параметров логистической модели.")
        var modelTerms = explicitTerms
        var modelColumns = predictors
        let selectedFit: LikelihoodRegression.Fit?
        if let selection {
            let candidates = try RegressionDesign(predictors: definitions, terms: additionalTerms,
                limit: min(2_000, WorkbookReading.maxCells / n), limitError: limitError, explicitTerms: explicitTerms)
            let designMatrix = try LikelihoodRegression.designMatrix(candidates, predictors: predictors, rows: rows,
                allowsConstantColumns: true, cancellation: cancellation)
            let validationRank: (([RegressionDesign.Group], LikelihoodRegression.Fit, () throws -> Void) throws -> Double?)?
            if let validation = selection.binaryValidation {
                let holdout = testData
                let allDefinitions = definitions
                validationRank = { groups, fit, check in
                    let used = Set(groups.flatMap(\.predictors))
                    let terms = groups.map { group in RegressionTerm(group.predictors.map { allDefinitions[$0].id }) }
                    let indices = predictors.indices.filter(used.contains)
                    let design = try RegressionDesign(predictors: indices.map { allDefinitions[$0] }, terms: [],
                        limit: limit, limitError: limitError, explicitTerms: terms)
                    let offsets = [0] + groups.flatMap(\.range)
                    var scores: [(event: Bool, probability: Double)] = []
                    for counts in holdout {
                        try check()
                        let values = indices.map { predictors[$0].values[counts.row] }
                        guard let encoded = try? design.encode(values) else { return nil }
                        let raw = design.row(encoded)
                        let row = zip(raw, offsets).map { value, offset in
                            (value - designMatrix.centers[offset]) / designMatrix.scales[offset]
                        }
                        let eta = LinearRegression.dot(row, fit.estimates)
                        guard eta.isFinite else { throw Statistics.rangeError }
                        scores.append((counts.positive > 0, validationPoint(counts, eta: eta, link: link).probability))
                    }
                    return validation.measures(scores)?.value(for: validation.criterion).map(validation.criterion.ranked)
                }
            } else {
                validationRank = nil
            }
            let selected = try BinaryLogisticSelection.select(selection, design: candidates, matrix: designMatrix.matrix,
                initial: initial, limit: validationRank == nil ? limit : min(limit, n - 1),
                cancellation: cancellation, centeredScore: centeredScore,
                evaluate: evaluate, validationRank: validationRank)
            modelTerms = selected.groups.map { group in RegressionTerm(group.predictors.map { definitions[$0].id }) }
            let used = Set(selected.groups.flatMap(\.predictors))
            modelColumns = predictors.indices.filter(used.contains).map { predictors[$0] }
            definitions = definitions.indices.filter(used.contains).map { definitions[$0] }
            selectedFit = selected.fit
        } else {
            selectedFit = nil
        }
        let interactions = selection == nil ? additionalTerms : []
        let design = try RegressionDesign(predictors: definitions, terms: interactions,
            limit: limit, limitError: limitError, explicitTerms: modelTerms)
        let matrix = try LikelihoodRegression.designMatrix(design, predictors: modelColumns, rows: rows, cancellation: cancellation)
        let x = matrix.matrix
        let fitted: LikelihoodRegression.Fit
        if let selectedFit {
            fitted = selectedFit
        } else if let factorial {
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
                                                  cancellation: cancellation, centeredScore: centeredScore, evaluate: evaluate)
        }
        var model = Model(response: response.name, event: event, predictors: definitions, confidence: confidence,
                          terms: interactions, explicitTerms: modelTerms, centers: matrix.centers, scales: matrix.scales,
                          estimates: fitted.estimates,
                          covariance: fitted.covariance.packed, savedLink: link == .logit ? nil : link, responseColumnID: response.id,
                          savedIntervalKind: factorial?.interval)
        model.hasUnweightedRows = trials == nil && frequency == nil
        let lineInput = line.map { options in (options, data.compactMap { predictors[0].values[$0.row].number }) }
        var result = try summarize(model, design: design, x: x, data: data, positives: positive, negatives: negative,
                                   fitted: fitted, missing: missing, lineInput: lineInput,
                                   factorial: factorial, evaluate: evaluate, cancellation: cancellation)
        if let foldIDs {
            result.crossValidation = try crossValidate(foldIDs, designMatrix: matrix, data: data, link: link,
                                                       evaluate: evaluate, cancellation: cancellation)
        }
        if testSet != nil {
            result.testValidation = try validateTestSet(testData, predictors: modelColumns, design: design, model: model,
                                                        fit: fitted, cancellation: cancellation)
        }
        return result
    }

    private static func validateTestSet(_ data: [Counts], predictors: [Column], design: RegressionDesign,
                                        model: Model, fit: LikelihoodRegression.Fit,
                                        cancellation: () throws -> Void) throws -> TestValidation {
        var loss = 0.0, errorDeviance = 0.0
        let observations = try data.map { counts -> Observation in
            try cancellation()
            let raw = try design.row(design.encode(predictors.map { $0.values[counts.row] }))
            let row = raw.indices.map { (raw[$0] - model.centers[$0]) / model.scales[$0] }
            let eta = LinearRegression.dot(row, fit.estimates)
            guard eta.isFinite else { throw Statistics.rangeError }
            let point = validationPoint(counts, eta: eta, link: model.link)
            let p = point.probability
            let slope = model.link.evaluate(eta).slope
            let variance = fit.covariance.quadratic(row)
            let leverage = counts.total * (slope * slope / (p * (1 - p))) * variance
            guard leverage.isFinite, leverage >= 0, point.residual.isFinite else { throw Statistics.rangeError }
            loss += point.loss
            errorDeviance += point.residual * point.residual
            return Observation(row: counts.row + 1, observed: counts.positive / counts.total, probability: p,
                               devianceResidual: point.residual, standardizedResidual: point.residual / sqrt(1 + leverage),
                               leverage: leverage)
        }
        let events = data.reduce(0.0) { $0 + $1.positive }
        let others = data.reduce(0.0) { $0 + $1.negative }
        let total = events + others
        let nullLoss = events > 0 && others > 0 ? events * log1p(others / events) + others * log1p(events / others) : 0
        let totalDeviance = 2 * max(0, nullLoss - data.reduce(0.0) { $0 + $1.saturatedLoss })
        guard loss.isFinite, errorDeviance.isFinite, totalDeviance.isFinite else { throw Statistics.rangeError }
        return TestValidation(observations: observations, averageLoss: loss / total,
                              devianceRSquared: totalDeviance > 0 ? 1 - errorDeviance / totalDeviance : nil)
    }

    private static func crossValidate(_ labels: Column, designMatrix: LikelihoodRegression.DesignMatrix, data: [Counts], link: Link,
                                      evaluate: (Int, Double) -> LikelihoodRegression.Row,
                                      cancellation: () throws -> Void) throws -> CrossValidation {
        let matrix = designMatrix.matrix
        let groups = Dictionary(grouping: data.indices, by: { labels.values[data[$0].row] })
        guard (2...1000).contains(groups.count), !groups.keys.contains(.missing), !groups.keys.contains(.text("")),
              groups.keys.allSatisfy({ $0.number?.isFinite ?? true }) else {
            throw SigmaError.invalid("Укажите от 2 до 1000 блоков и назначьте блок каждой полной строке.")
        }
        var predictions: [CrossValidation.Prediction] = []
        var warnings: [String] = []
        var loss = 0.0
        let keys = groups.keys.sorted(by: Cell.levelPrecedes)
        for (fold, label) in keys.enumerated() {
            try cancellation()
            let validation = groups[label] ?? []
            let training = data.indices.filter { labels.values[data[$0].row] != label }
            let positive = training.reduce(0.0) { $0 + data[$1].positive }
            let negative = training.reduce(0.0) { $0 + data[$1].negative }
            let failure = SigmaError.invalid("Блок «\(label.text)»: не удалось оценить модель на остальных строках.")
            guard training.count >= matrix.columns, positive > 0, negative > 0 else { throw failure }
            let columns = try (0..<matrix.columns).map { column in
                try cancellation()
                return training.map { matrix[$0, column] }
            }
            let factor = try LinearRegression.qrFactor(columns, rhs: Array(repeating: 0, count: training.count),
                                                       cancellation: cancellation)
            guard factor.rank == matrix.columns else { throw failure }
            var design = MixedMatrix(rows: training.count, columns: matrix.columns)
            for column in columns.indices {
                try cancellation()
                for (index, value) in columns[column].enumerated() { design[index, column] = value }
            }
            let estimate: LikelihoodRegression.Fit
            var separation: String?
            let observed = training.map { data[$0].positive / data[$0].total }
            let binaryRows = observed.allSatisfy { $0 == 0 || $0 == 1 }
            do {
                let centeredScore = link == .logit ? logitScore(positive: positive, negative: negative) { data[training[$0]] } : nil
                estimate = try LikelihoodRegression.fit(x: design, initial: link.intercept(events: positive, others: negative),
                    noConvergence: failure, cancellation: cancellation, centeredScore: centeredScore, stopAfterStep: { iteration, eta, covariance in
                        guard iteration > 8, eta.allSatisfy(\.isFinite) else { return false }
                        if binaryRows, zip(observed, eta).allSatisfy({ (2 * $0.0 - 1) * $0.1 > 0 }) {
                            separation = "Полное разделение"
                            return true
                        }
                        let confident = zip(observed, eta).contains { outcome, linear in
                            let probability = link.evaluate(linear).probability
                            return outcome * probability + (1 - outcome) * (1 - probability) > 0.95
                        }
                        guard confident else { return false }
                        // Use the working information that produced this step.
                        let errors = LikelihoodRegression.standardErrors(covariance, centers: designMatrix.centers,
                                                                         scales: designMatrix.scales)
                        guard errors.contains(where: { $0.isFinite && $0 >= sqrt(50_000.0) }) else { return false }
                        separation = "Квазиполное разделение"
                        return true
                    }) { index, eta in
                        evaluate(training[index], eta)
                    }
            } catch is SigmaError {
                throw failure
            }
            if let separation { warnings.append("\(separation) в блоке «\(label.text)»") }
            for row in validation {
                if row.isMultiple(of: 256) { try cancellation() }
                let eta = estimate.estimates.indices.reduce(0.0) { $0 + matrix[row, $1] * estimate.estimates[$1] }
                guard eta.isFinite else { throw failure }
                let point = validationPoint(data[row], eta: eta, link: link)
                guard point.residual.isFinite else { throw failure }
                predictions.append(.init(row: data[row].row + 1, fold: fold + 1,
                                         probability: point.probability, devianceResidual: point.residual))
                loss += point.loss
            }
        }
        guard loss.isFinite else { throw Statistics.rangeError }
        return CrossValidation(folds: keys.count, predictions: predictions, averageLoss: loss / data.reduce(0) { $0 + $1.total },
                               separationWarnings: warnings.isEmpty ? nil : warnings)
    }

    private static func validationPoint(_ counts: Counts, eta: Double, link: Link)
        -> (probability: Double, loss: Double, residual: Double) {
        // The validation link bounds probabilities before computing the deviance.
        let probability = min(1 - 1e-12, max(1e-12, link.evaluate(eta).probability))
        let loss = -counts.positive * log(probability) - counts.negative * log1p(-probability)
        let delta = counts.positive / counts.total - probability
        return (probability, loss, devianceResidual(loss: loss, saturatedLoss: counts.saturatedLoss, delta: delta))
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
        var saturatedLoss: Double {
            (positive > 0 ? positive * log(total / positive) : 0)
                + (negative > 0 ? negative * log(total / negative) : 0)
        }
    }

    private static func devianceResidual(loss: Double, saturatedLoss: Double, delta: Double) -> Double {
        (delta < 0 ? -1.0 : 1.0) * sqrt(2 * max(0, loss - saturatedLoss))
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

    // For odds (positive / negative) * exp(offset), keep the product
    // residuals when the observed and fitted counts nearly cancel.
    private static func logitScore(positive: Double, negative: Double,
                                   row: @escaping (Int) -> Counts) -> LikelihoodRegression.CenteredScore {
        { index, offset in
            let counts = row(index)
            let product = counts.negative * positive
            let low = (-product).addingProduct(counts.negative, positive)
            let delta = (-product).addingProduct(counts.positive, negative) - low
            return delta.addingProduct(-product, expm1(offset)) / (negative + positive * exp(offset))
        }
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
            let saturated = row.saturatedLoss
            saturatedLoss += saturated
            let delta = row.positive * fitted.complement - row.negative * fitted.probability
            let variance = row.total * fitted.probability * fitted.complement
            if variance > 0 { pearson += delta * delta / variance }
            else if delta != 0 { pearson = .infinity }
            let weight = weighted(row.positive, fitted.eventWeight) + weighted(row.negative, fitted.otherWeight)
            let residual = devianceResidual(loss: loss[index], saturatedLoss: saturated, delta: delta)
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
