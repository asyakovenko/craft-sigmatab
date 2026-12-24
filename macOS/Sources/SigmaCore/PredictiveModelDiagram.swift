import Foundation

extension Array where Element == AnalysisRun {
    func uniqueModel(_ number: Int, by key: KeyPath<AnalysisRun, Int?>) throws -> AnalysisRun? {
        var match: AnalysisRun?
        for report in self where report[keyPath: key] == number {
            guard match == nil else {
                throw SigmaError.invalid("Номер модели \(number) неоднозначен. Выберите нужный отчёт и повторите действие из него.")
            }
            match = report
        }
        return match
    }
}

public enum PredictiveModelDiagram {
    public static let title = "Диаграмма прогнозных моделей"

    public struct Choice: Identifiable, Equatable, Sendable {
        public let id: String
        public let response: String
        public let responseID: String
        public let modelTitle: String
    }

    public static func choices(in project: SigmaProject, sheetID: Int) -> [Choice] {
        let runs = project.runs
        let linear = linearReports(runs)
        let binary = binaryReports(runs)
        var selectors = linear.enumerated().map { "multiple_regression|\($0.element.multipleRegressionObjectID ?? ($0.offset + 1))" }
        selectors += binary.indices.map { "binary_logistic_regression|\($0 + 1)" }
        for report in runs where report.worksheetID == sheetID && !project.isOutdated(report) {
            selectors += storedPredictiveSelectors(for: report)
        }
        var seen = Set<String>()
        return selectors.compactMap { selector in
            guard seen.insert(selector).inserted,
                  let bound = try? bind([selector], in: project.workbook, from: runs, cancellation: {}),
                  bound.sheet.id == sheetID, let model = bound.models.first,
                  PredictiveResponseOptimizer.canOptimize(model) else { return nil }
            return Choice(id: selector, response: model.response.name, responseID: model.response.id, modelTitle: model.report.title)
        }
    }

    static func storedPredictiveSelectors(for report: AnalysisRun) -> [String] {
        let references: [(String, Int?)] = [
            ("regression_multi_model", report.automaticRegressionObjectID),
            ("classification_multi_model", report.automaticClassificationModel?.id),
            ("classification_treenet", report.treeNetClassificationObjectID),
            ("classification_random_forest", report.randomForestClassificationObjectID),
            ("regression_treenet", report.treeNetRegressionObjectID),
            ("regression_random_forest", report.randomForestRegressionObjectID),
            ("mars_regression", report.marsObjectID),
        ]
        return references.compactMap { family, id in id.map { "\(family)|\($0)" } }
    }

    private static func linearReports(_ reports: [AnalysisRun]) -> [AnalysisRun] {
        reports.filter { $0.responseSurface != true && $0.fixedBatchStabilityModel != true && $0.automaticRegressionObjectID == nil &&
            ($0.regression != nil || $0.storedLinearRegression != nil) }
    }

    private static func binaryReports(_ reports: [AnalysisRun]) -> [AnalysisRun] {
        reports.filter { report in
            guard report.automaticClassificationModel == nil, case .binary? = report.generalizedFit else { return false }
            return true
        }
    }

    private enum PredictorOrder {
        case terms, ensemble, mars

        func key(for input: CARTRegression.PredictionInput, column: Int, term: Int) -> (Int, Int, Int) {
            switch self {
            case .terms: (input.categorical ? 1 : 0, term, 0)
            case .ensemble: (input.categorical ? 1 : 0, input.levels?.count ?? 0, column)
            case .mars: (input.categorical ? 0 : 1, column, 0)
            }
        }
    }

    private struct Selection {
        let selector: String
        let report: AnalysisRun
        let inputs: [CARTRegression.PredictionInput]
        let response: String?
        let predictorOrder: PredictorOrder
    }

    struct BoundModel {
        let selector: String
        let report: AnalysisRun
        let response: Column
        let columnIDs: [String]
    }

    struct Predictor {
        let id: Int
        let categorical: Bool
        var levels: Set<Cell>?
        var responses: [String] = []
    }

    static func bind(_ selectors: [String], in workbook: Workbook, from reports: [AnalysisRun],
                     cancellation: () throws -> Void) throws -> (sheet: Worksheet, models: [BoundModel], predictors: [String: Predictor]) {
        let invalid = SigmaError.invalid("Выберите разные отклики с сохранёнными моделями на одном листе.")
        guard !selectors.isEmpty, Set(selectors).count == selectors.count else { throw invalid }
        let models = try selectors.map { try resolve($0, from: reports) }
        guard let worksheetID = models.first?.report.worksheetID,
              let sheet = workbook.sheets.first(where: { $0.id == worksheetID }),
              models.allSatisfy({ $0.report.worksheetID == worksheetID &&
                  $0.report.worksheetRevision == sheet.dataRevision }) else { throw invalid }

        let byName = Dictionary(grouping: sheet.columns.indices) { sheet.columns[$0].name }
        var bound: [BoundModel] = []
        var responseIDs = Set<String>()
        var predictors: [String: Predictor] = [:]
        for model in models {
            try cancellation()
            let bindings = try model.inputs.enumerated().map { term, input in
                let matches = byName[input.name] ?? []
                guard matches.count == 1, let index = matches.first,
                      input.kind == nil || sheet.columns[index].kind == input.kind else {
                    throw SigmaError.invalid("Не удалось однозначно определить столбец «\(input.name)» на исходном листе.")
                }
                return (column: sheet.columns[index], input: input, key: model.predictorOrder.key(for: input, column: index, term: term))
            }
            let inputIDs = Set(bindings.map(\.column.id))
            let source = Set(model.report.minitabSourceColumns ?? [])
            let responseColumns = sheet.columns.filter { column in
                if let name = model.response { return column.name == name && !inputIDs.contains(column.id) }
                return source.contains(column.id) && !inputIDs.contains(column.id)
            }
            guard responseColumns.count == 1, let response = responseColumns.first,
                  responseIDs.insert(response.id).inserted else { throw invalid }
            bound.append(.init(selector: model.selector, report: model.report, response: response,
                               columnIDs: bindings.map(\.column.id)))
            for (column, input, _) in bindings.sorted(by: { $0.key < $1.key }) {
                let nextID = predictors.count + 1
                var predictor = predictors[column.id, default: .init(id: nextID, categorical: input.categorical, levels: input.levels)]
                guard predictor.categorical == input.categorical else {
                    throw SigmaError.invalid("Модели используют разные типы предиктора «\(column.name)».")
                }
                if let levels = input.levels {
                    predictor.levels = predictor.levels.map { $0.intersection(levels) } ?? levels
                }
                predictor.responses.append(response.name)
                predictors[column.id] = predictor
            }
        }
        return (sheet, bound, predictors)
    }

    static func make(_ selectors: [String], in workbook: Workbook, from reports: [AnalysisRun],
                     number: Int, showModels: Bool, showVariables: Bool, importancePercent: Double?,
                     cancellation: () throws -> Void) throws -> AnalysisRun {
        let (sheet, models, predictors) = try bind(selectors, in: workbook, from: reports, cancellation: cancellation)
        let responses = models.map(\.response)
        let details = modelDetails(models, in: workbook)
        let importance = averageImportance(models, details: details, on: sheet)
        let ranked = sheet.columns.filter { predictors[$0.id] != nil }.sorted {
            importance[$0.id, default: -.infinity] > importance[$1.id, default: -.infinity]
        }
        var tables: [MinitabProjectTable] = []
        if showModels {
            let rows: [[Cell]] = models.indices.map { index in
                let detail = details[index]
                return [.text(responses[index].name), .text(models[index].selector),
                        detail?.validation.map(Cell.text) ?? .missing,
                        detail?.metric.map { .text($0.name) } ?? .missing,
                        detail?.metric.map { .number($0.value) } ?? .missing]
            }
            tables.append(.init(section: title, title: "Модели",
                                headers: ["Отклик", "Сохранённая модель", "Проверка", "Показатель", "Оценка (%)"], rows: rows))
        }
        if showVariables {
            let rows: [[Cell]] = try ranked.compactMap { column in
                guard let entry = predictors[column.id] else { return nil }
                try cancellation()
                var lower = Double.infinity, upper = -Double.infinity, levels = Set<Cell>()
                var missing = false
                for (index, value) in column.values.enumerated() {
                    if index.isMultiple(of: 4_096) { try cancellation() }
                    if value == .missing { missing = true }
                    else if entry.categorical { levels.insert(value) }
                    else if let number = value.number, number.isFinite {
                        lower = min(lower, number)
                        upper = max(upper, number)
                    }
                }
                let low: Cell = lower.isFinite ? .number(lower) : .missing
                let high: Cell = upper.isFinite ? .number(upper) : .missing
                let categories: Cell = levels.isEmpty ? .missing : .text(levels.sorted(by: Cell.levelPrecedes).map(\.text).joined(separator: ", "))
                return [.text(column.name), .text(column.id), low, high, categories,
                        .text(missing ? "Да" : "Нет"), importance[column.id].map(Cell.number) ?? .missing,
                        .number(Double(entry.id)),
                        .text(entry.responses.joined(separator: ", "))]
            }
            tables.append(.init(section: title, title: "Диапазоны переменных",
                                headers: ["Переменная", "Столбец", "Минимум", "Максимум", "Уровни", "Пропуски",
                                          "Средняя важность (%)", "ID", "Отклики"],
                                rows: rows))
        }

        var diagram = AnalysisRun(title: title, worksheet: sheet.name, worksheetID: sheet.id,
                                  worksheetRevision: sheet.dataRevision, inputs: responses.map(\.name),
                                  parameters: ["model_diagram|\(number)"] + selectors, metrics: [])
        diagram.minitabTables = tables
        if let percent = importancePercent, !importance.isEmpty {
            let positive = ranked.filter { importance[$0.id, default: 0] > 0 }
            let count = Int(ceil(Double(positive.count) * percent / 100))
            var shown = percent == 0 ? ranked[...] : positive.prefix(count)
            if percent > 0, let cutoff = shown.last.flatMap({ importance[$0.id] }) {
                shown = positive.prefix { importance[$0.id, default: 0] >= cutoff }
            }
            let label = "Средняя важность"
            let bars = MinitabProjectGraph.Bars(categories: shown.map(\.name), labels: [label],
                                                 values: [shown.map { importance[$0.id] }], categoryAxis: "Предиктор",
                                                 valueAxis: "\(label) (%)", stacked: false, horizontal: true)
            if bars.isValid { diagram.minitabGraphs = [.init(title: "\(label) предикторов", bars: bars)] }
        }
        diagram.minitabSourceColumns = sheet.columns.filter { predictors[$0.id] != nil }.map(\.id) + responses.map(\.id)
        return diagram
    }

    static func modelDetails(_ models: [BoundModel], in workbook: Workbook) -> [MinitabDOEModelRegistry.DiagramDetails?] {
        models.map { model in
            selectorParts(model.selector).flatMap { family, id in
                workbook.minitabDOEModelRegistry?.diagramDetails(family: family, objectID: id, report: model.report)
            }
        }
    }

    static func averageImportance(_ models: [BoundModel], details: [MinitabDOEModelRegistry.DiagramDetails?],
                                  on sheet: Worksheet) -> [String: Double] {
        let columns = Dictionary(grouping: sheet.columns, by: \.id)
        var importanceSums: [String: Double] = [:]
        var missingImportance = Set<String>()
        for (model, detail) in zip(models, details) {
            for id in model.columnIDs {
                if let column = columns[id]?.first, let score = detail?.importance[column.name] {
                    importanceSums[id, default: 0] += score
                } else {
                    missingImportance.insert(id)
                }
            }
        }

        return importanceSums.filter { !missingImportance.contains($0.key) }.mapValues { $0 / Double(models.count) }
    }

    static func validate(_ parameters: [String]) throws {
        let types: Set<String> = ["multiple_regression", "binary_logistic_regression", "regression_multi_model",
                                  "classification_multi_model", "classification_treenet", "classification_random_forest",
                                  "regression_treenet", "regression_random_forest", "mars_regression"]
        let selectors = parameters.dropFirst()
        guard let diagram = parameters.first, (2...2_049).contains(parameters.count),
              selectorParts(diagram)?.0 == "model_diagram", Set(selectors).count == selectors.count,
              selectors.allSatisfy({ selectorParts($0).map { types.contains(String($0.0)) } == true }) else {
            throw WorkbookReading.archiveError
        }
    }

    private static func selectorParts(_ selector: String) -> (Substring, Int)? {
        let fields = selector.split(separator: "|", omittingEmptySubsequences: false)
        guard fields.count == 2, let number = Int(fields[1]), number > 0 else { return nil }
        return (fields[0], number)
    }

    private static func resolve(_ selector: String, from reports: [AnalysisRun]) throws -> Selection {
        let invalid = SigmaError.invalid("Сохранённая модель «\(selector)» недоступна для MDIAGRAM.")
        guard let (family, number) = selectorParts(selector) else { throw invalid }
        let report: AnalysisRun?
        let inputs: [CARTRegression.PredictionInput]
        var response: String?
        var order: PredictorOrder = .terms
        switch family {
        case "multiple_regression":
            let candidates = reports.filter { $0.responseSurface != true && $0.fixedBatchStabilityModel != true && $0.automaticRegressionObjectID == nil }
            report = try candidates.uniqueModel(number, by: \.multipleRegressionObjectID) ??
                linearReports(reports).dropFirst(number - 1).first
            guard let report, case .linear(let model, _)? = report.predictionFit else { throw invalid }
            inputs = predictionInputs(model.predictors)
            response = model.response
        case "binary_logistic_regression":
            report = binaryReports(reports).dropFirst(number - 1).first
            guard let fit = report?.generalizedFit else { throw invalid }
            inputs = predictionInputs(fit.predictors)
            response = fit.responseIdentity.name
        case "regression_multi_model":
            report = try reports.uniqueModel(number, by: \.automaticRegressionObjectID)
            guard let report, let forecast = AutomaticRegression.ForecastModel(report) else { throw invalid }
            switch forecast {
            case .cart: throw invalid
            case .linear: break
            case .ensemble: order = .ensemble
            case .mars: order = .mars
            }
            inputs = forecast.inputs
            response = report.automaticRegressionTraining?.sheet.columns.first?.name ?? report.predictionFit?.responseIdentity.name
        case "classification_multi_model":
            report = reports.first { $0.automaticClassificationModel?.id == number && $0.automaticClassificationModel?.logisticAlternative != true }
            guard let report, let forecast = try? AutomaticClassification.Forecast(report), !forecast.isCART else { throw invalid }
            inputs = forecast.order.map { forecast.inputs[$0] }
            response = report.predictionFit?.responseIdentity.name
            if forecast.logistic == nil { order = .ensemble }
        case "classification_treenet":
            report = reports.first { $0.treeNetClassificationObjectID == number && $0.automaticClassificationModel == nil }
            inputs = report?.treeNetClassificationPredictionInputs ?? []
            order = .ensemble
        case "classification_random_forest":
            report = reports.first { $0.randomForestClassificationObjectID == number && $0.automaticClassificationModel == nil }
            inputs = report?.randomForestClassificationPredictionInputs ?? []
            order = .ensemble
        case "regression_treenet":
            report = reports.first { $0.treeNetRegressionObjectID == number }
            inputs = report?.treeNetPredictionInputs ?? []
            order = .ensemble
        case "regression_random_forest":
            report = try reports.uniqueModel(number, by: \.randomForestRegressionObjectID)
            inputs = report?.randomForestRegressionPredictionInputs ?? []
            order = .ensemble
        case "mars_regression":
            report = reports.first { $0.marsObjectID == number }
            inputs = report?.marsPredictionInputs ?? []
            response = report?.nativeMARS?.response ?? report?.fittedMARS?.response
            order = .mars
        default: throw invalid
        }
        guard let report, !inputs.isEmpty else { throw invalid }
        return .init(selector: selector, report: report, inputs: inputs, response: response, predictorOrder: order)
    }

    private static func predictionInputs(_ predictors: [RegressionPredictor]) -> [CARTRegression.PredictionInput] {
        predictors.map {
            let kind: Column.Kind = $0.isCategorical && $0.levels.first?.number == nil ? .text : .numeric
            return .init(name: $0.name, kind: kind, categorical: $0.isCategorical,
                         levels: $0.isCategorical ? Set($0.levels) : nil)
        }
    }
}
