import Foundation

enum MultipleModelPrediction {
    private static let invalid = SigmaError.invalid("Проверьте модели и значения предикторов для MMPREDICT.")
    private static let projectTypes: Set<String> = ["multiple_regression", "binary_logistic_regression", "regression_multi_model", "classification_multi_model"]

    static func isProjectSelector(_ value: String) -> Bool {
        let parts = value.split(separator: "|", omittingEmptySubsequences: false)
        return parts.count == 2 && projectTypes.contains(String(parts[0]))
    }

    struct Options {
        var predictors: [Cell]?
        var covariates: [Double]?
        var confidence = 0.95
        var interval = PredictionIntervalKind.twoSided
        var title = "Прогнозы"
    }

    private struct Input {
        let id: String
        let name: String
        let mean: Double?
    }

    private enum Family: Equatable {
        case linear, factorial, generalLinear, responseSurface, binary, binaryFactorial, poisson, mixed, stability
    }

    private enum Fit {
        case regression(PredictionFit, Family, means: [String: Double])
        case mixed(MixedEffectsModel.PredictionModel, Family)

        init?(_ report: AnalysisRun) {
            if let model = report.randomBatchStabilityModel ?? report.mixedPredictionModel {
                self = .mixed(model, report.randomBatchStabilityModel == nil ? .mixed : .stability)
                return
            }
            guard let fit = report.predictionFit else { return nil }
            switch fit {
            case .linear(let model, _):
                let family: Family = if report.responseSurface == true || report.storedResponseSurface != nil { .responseSurface }
                    else if report.factorialPredictionModel != nil { .factorial }
                    else if report.isGeneralLinearModel { .generalLinear }
                    else { .linear }
                let means = family == .factorial || family == .generalLinear ? model.comparisonCovariateMeans ?? [:] : [:]
                self = .regression(fit, family, means: means)
            case .generalized(.binary(let model)):
                let family: Family = model.factorialProjection != nil || model.factorialInputCoding != nil ? .binaryFactorial : .binary
                self = .regression(fit, family, means: family == .binaryFactorial ? model.factorialCovariateMeans ?? [:] : [:])
            case .generalized(.poisson):
                self = .regression(fit, .poisson, means: [:])
            }
        }

        var family: Family {
            switch self {
            case .regression(_, let family, _), .mixed(_, let family): family
            }
        }

        var response: (id: String?, name: String) {
            switch self {
            case .regression(let fit, _, _): fit.responseIdentity
            case .mixed(let model, _): (model.responseID, model.response)
            }
        }

        var variables: [Input] {
            switch self {
            case .regression(let fit, _, let means):
                fit.predictors.map { Input(id: $0.id, name: $0.name, mean: means[$0.id]) }
            case .mixed(let model, let family):
                model.variables.map { Input(id: $0.id, name: $0.name, mean: family == .mixed && $0.kind == .covariate ? $0.average : nil) }
            }
        }

        func predict(_ settings: [Cell], in sheet: Worksheet, options: Options, cancellation: () throws -> Void)
            throws -> GeneralizedPredictionBatch.Estimate {
            switch self {
            case .regression(let fit, _, _):
                let batch = try fit.predict(in: sheet, scenarios: [settings], confidence: options.confidence,
                                            interval: options.interval, cancellation: cancellation)
                guard case .fitted(let estimate)? = batch.rows.first else { throw invalid }
                return estimate
            case .mixed(let model, _):
                let values = Dictionary(uniqueKeysWithValues: zip(model.variables.map(\.id), settings))
                let result = try model.predict([.init(values: values)], confidence: options.confidence,
                                               interval: options.interval, cancellation: cancellation)
                guard let row = result.rows.first else { throw invalid }
                let estimate = row.conditional ?? row.marginal
                return .init(fit: estimate.value, standardError: estimate.standardError,
                             lower: options.interval.includesLower ? estimate.confidenceInterval?.lower : nil,
                             upper: options.interval.includesUpper ? estimate.confidenceInterval?.upper : nil,
                             predictionLower: options.interval.includesLower ? estimate.predictionInterval?.lower : nil,
                             predictionUpper: options.interval.includesUpper ? estimate.predictionInterval?.upper : nil)
            }
        }
    }

    static func run(selector: String?, responses: [Column], in active: Worksheet, workbook: Workbook, reports: [AnalysisRun],
                    options: Options, command: String, cancellation: () throws -> Void) throws -> AnalysisRun {
        let sheet: Worksheet
        let models: [Fit]
        if let selector {
            guard isProjectSelector(selector), let family = selector.split(separator: "|").first else { throw invalid }
            let bound = try PredictiveModelDiagram.bind([selector], in: workbook, from: reports, cancellation: cancellation)
            let expected: Family = family == "multiple_regression" || family == "regression_multi_model" ? .linear : .binary
            guard let report = bound.models.first?.report, let fit = Fit(report), fit.family == expected else { throw invalid }
            models = [fit]
            sheet = bound.sheet
        } else {
            guard !responses.isEmpty, Set(responses.map(\.id)).count == responses.count else { throw invalid }
            models = try responses.map { response in
                try cancellation()
                for report in reports.reversed() where report.worksheetID == active.id {
                    guard let fit = Fit(report) else { continue }
                    let identity = fit.response
                    guard identity.id.map({ $0 == response.id }) ?? (identity.name == response.name) else { continue }
                    guard report.worksheetRevision == active.dataRevision else {
                        throw SigmaError.invalid("Данные для отклика «\(response.name)» изменились. Повторно подберите модель.")
                    }
                    return fit
                }
                throw SigmaError.invalid("На листе нет сохранённой модели отклика «\(response.name)».")
            }
            sheet = active
        }
        guard let first = models.first, models.allSatisfy({ $0.family == first.family }) else {
            throw SigmaError.invalid("Для MMPREDICT выберите модели одного семейства на одном листе.")
        }
        let columnsByName = Dictionary(grouping: sheet.columns, by: \.name)
        let columnsByID = Dictionary(uniqueKeysWithValues: sheet.columns.map { ($0.id, $0) })
        func column(id: String?, name: String) throws -> Column {
            if let id, let column = columnsByID[id], column.name == name { return column }
            guard let matches = columnsByName[name], matches.count == 1, let column = matches.first else { throw invalid }
            return column
        }
        var predictors: [Input] = [], covariates: [Input] = []
        var roles: [String: Bool] = [:]
        let projections = try models.map { model in
            try model.variables.map { variable in
                let source = try column(id: variable.id, name: variable.name)
                let isCovariate = variable.mean != nil
                if let role = roles[source.id] {
                    guard role == isCovariate else {
                        throw SigmaError.invalid("Столбец «\(source.name)» задан как предиктор и ковариата в разных моделях.")
                    }
                } else {
                    roles[source.id] = isCovariate
                    let input = Input(id: source.id, name: source.name, mean: variable.mean)
                    if isCovariate { covariates.append(input) } else { predictors.append(input) }
                }
                return source.id
            }
        }
        let supplied = options.predictors ?? []
        guard supplied.count == predictors.count,
              covariates.isEmpty || options.covariates.map({ $0.count == covariates.count }) != false else { throw invalid }
        let covariateValues = covariates.isEmpty ? [] : options.covariates ?? covariates.compactMap(\.mean)
        let inputs = predictors + covariates
        let values = supplied + covariateValues.map(Cell.number)
        let settings = Dictionary(uniqueKeysWithValues: zip(inputs.map(\.id), values))
        let estimates = try zip(models, projections).map { model, projection in
            try cancellation()
            return try model.predict(projection.compactMap { settings[$0] }, in: sheet, options: options, cancellation: cancellation)
        }
        let percentage = (options.confidence * 100).formatted(.number.precision(.fractionLength(0...4))) + "%"
        typealias Bound = (title: String, value: KeyPath<GeneralizedPredictionBatch.Estimate, Double?>)
        var bounds: [Bound] = []
        let hasPrediction = estimates.contains { $0.predictionLower != nil || $0.predictionUpper != nil }
        if options.interval.includesLower { bounds.append(("\(percentage) ДИ, нижняя", \.lower)) }
        if options.interval.includesUpper { bounds.append(("\(percentage) ДИ, верхняя", \.upper)) }
        if hasPrediction, options.interval.includesLower { bounds.append(("\(percentage) ПИ, нижняя", \.predictionLower)) }
        if hasPrediction, options.interval.includesUpper { bounds.append(("\(percentage) ПИ, верхняя", \.predictionUpper)) }
        let settingsRows = zip(inputs, values).map { [Cell.text($0.name), $1] }
        let predictionRows = zip(models, estimates).map { model, estimate in
            [Cell.text(model.response.name), .number(estimate.fit), .number(estimate.standardError)] + bounds.map {
                estimate[keyPath: $0.value].map(Cell.number) ?? .missing
            }
        }
        var report = AnalysisRun(title: PredictiveResponseOptimizer.predictionTitle, worksheet: sheet.name, worksheetID: sheet.id,
                                 worksheetRevision: sheet.dataRevision, inputs: models.map { $0.response.name }, metrics: [])
        let fitLabel = first.family == .binary || first.family == .binaryFactorial ? "Вероятность события" : "Прогноз"
        report.minitabTables = [
            .init(section: nil, title: "Настройки предикторов", headers: ["Предиктор", "Значение"], rows: settingsRows),
            .init(section: nil, title: options.title, headers: ["Отклик", fitLabel, "Стандартная ошибка оценки"] + bounds.map(\.title),
                  rows: predictionRows),
        ]
        report.minitabSourceColumns = inputs.map(\.id) + (try models.map { try column(id: $0.response.id, name: $0.response.name).id })
        report.minitabCommandLines = command.components(separatedBy: .newlines)
        return report
    }
}
