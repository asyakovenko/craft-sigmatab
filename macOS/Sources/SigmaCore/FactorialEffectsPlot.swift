import Foundation

public enum FactorialEffectsPlot {
    public static let title = "Графики факторного плана"
    private static let fittedSection = "FACPLOT · Подогнанные средние"
    private static let observedSection = "FACPLOT · Средние по данным"

    public enum RegressionFamily: String {
        case linear = "multiple_regression"
        case generalLinear = "general_linear_model"
        case binary = "binary_logistic_regression"
        case poisson = "poisson_regression"

        public func model(in run: AnalysisRun) -> PredictionFit? {
            switch (self, run.generalizedFit) {
            case (.linear, _):
                return run.linearRegressionForFactorialPlot.map { .linear($0, errorDF: nil) }
            case (.generalLinear, _) where run.isGeneralLinearModel:
                return run.linearRegressionForFactorialPlot.map { .linear($0, errorDF: nil) }
            case (.binary, .binary(let model))
                where run.binaryFactorialAnalysis == nil && model.factorialProjection == nil && model.factorialInputCoding == nil:
                return .generalized(.binary(model))
            case (.poisson, .poisson(let model)):
                return .generalized(.poisson(model))
            default:
                return nil
            }
        }
    }

    public static func isPlotTable(_ table: MinitabProjectTable) -> Bool {
        (table.section == fittedSection || table.section == observedSection)
            && table.title != nil && table.headers.count == 3 && !table.rows.isEmpty
            && table.rows.allSatisfy { row in
                guard row.count == 3, row[0] != .missing, case .text = row[1] else { return false }
                return row[2].number?.isFinite == true
            }
    }

    static func tables(response: Column, factors: [Column], sheet: Worksheet, model: PredictionFit,
                       source: AnalysisRun, regression: Bool = false, main: Bool, interactions: Bool, full: Bool,
                       allTerms: Bool = false,
                       cancellation: () throws -> Void) throws -> [MinitabProjectTable] {
        let maximum = interactions ? 15 : 50
        guard (1...maximum).contains(factors.count), !factors.contains(where: { $0.id == response.id }),
              Set(factors.map(\.id)).count == factors.count else {
            throw SigmaError.invalid("Укажите от одного до \(maximum) разных факторов.")
        }
        var levels = regression ? [:] : sheet.factorialLayout?.levels ?? [:]
        for predictor in model.predictors where levels[predictor.id] == nil && predictor.isCategorical {
            levels[predictor.id] = predictor.levels
        }
        var measure = "Среднее"
        let terms: [RegressionTerm]
        var continuous = Set<String>()
        var means: [String: Double] = [:]
        let trainingRows: [Int]?
        let weights: Column?
        switch model {
        case .linear(let fitted, _):
            terms = fitted.modelTerms
            trainingRows = source.regression?.observations.map { $0.row - 1 }
            weights = sheet.columns.first { $0.name == fitted.weightColumn }
            for predictor in model.predictors where levels[predictor.id] == nil {
                if let coding = fitted.surfaceCoding?[predictor.id],
                   let column = sheet.columns.first(where: { $0.id == predictor.id }) {
                    let observed = Set(column.values.filter { $0.number?.isFinite == true })
                    levels[predictor.id] = [coding.midpoint - coding.halfSpan, coding.midpoint + coding.halfSpan].compactMap { target in
                        observed.min { a, b in
                            let da = abs(a.number! - target), db = abs(b.number! - target)
                            return da == db ? Cell.levelPrecedes(a, b) : da < db
                        }
                    }
                }
            }
        case .generalized(.binary(let fitted)):
            terms = fitted.explicitTerms ?? (model.predictors.map { RegressionTerm([$0.id]) } + fitted.terms)
            measure = "Вероятность события"
            trainingRows = source.binaryLogistic?.observations.map { $0.row - 1 }
            weights = nil
        case .generalized(.poisson(let fitted)):
            terms = fitted.explicitTerms ?? (model.predictors.map { RegressionTerm([$0.id]) } + fitted.terms)
            measure = "Ожидаемое число событий"
            trainingRows = source.poissonRegression?.observations.map { $0.row - 1 }
            weights = nil
        }
        let marginalLevels = levels
        if regression {
            let inputs = try model.predictors.map { predictor in
                guard let col = sheet.columns.first(where: { $0.id == predictor.id }) else { throw Statistics.rangeError }
                return col
            }
            let required = [response] + inputs
            let rows = trainingRows ?? (0..<response.dataRowCount).filter { row in
                required.allSatisfy { $0.values.indices.contains(row) && $0.values[row] != .missing }
                    && (weights.map { $0.values.indices.contains(row) && ($0.values[row].number ?? 0) > 0 } ?? true)
            }
            for (p, col) in zip(model.predictors, inputs) where !p.isCategorical {
                let values = rows.compactMap { col.values.indices.contains($0) ? col.values[$0].number : nil }
                guard let lo = values.min(), let hi = values.max(), hi > lo else { throw Statistics.rangeError }
                continuous.insert(p.id)
                levels[p.id] = [.number(lo), .number(hi)]
                if case .generalized = model { means[p.id] = try Statistics.center(values) }
            }
        }
        let curved: Bool
        let predict: ([String: Cell]) throws -> Double
        switch model {
        case .linear(let fitted, _):
            curved = false
            let fit = regression ? source.regression : source.factorialAnalysis?.fit
            predict = try fitted.factorialMeanEvaluator(in: sheet, fitted: fit, levels: marginalLevels)
        case .generalized(.binary(let fitted)):
            curved = true
            predict = try generalizedMean(predictors: model.predictors, terms: terms, centers: fitted.centers,
                                          scales: fitted.scales, estimates: fitted.estimates, means: means) {
                fitted.link.evaluate($0).probability
            }
        case .generalized(.poisson(let fitted)):
            curved = fitted.link != .identity
            predict = try generalizedMean(predictors: model.predictors, terms: terms, centers: fitted.centers,
                                          scales: fitted.scales, estimates: fitted.estimates, means: means,
                                          inverse: fitted.link.inverse)
        }
        let modeled = Set(terms.map { Set($0.predictorIDs) })
        func inModel(_ panel: [Column]) -> Bool {
            let ids = Set(panel.map(\.id))
            if panel.count == 1 { return modeled.contains(ids) }
            return modeled.contains { ids.isSubset(of: $0) }
        }
        var panels = main ? factors.map { [$0] } : []
        if interactions {
            for i in factors.indices {
                for j in factors.indices where i < j {
                    panels.append([factors[i], factors[j]])
                    if full { panels.append([factors[j], factors[i]]) }
                }
            }
        }
        if !allTerms { panels = panels.filter(inModel) }
        guard !panels.isEmpty else {
            throw SigmaError.invalid("В модели нет выбранных главных эффектов или парных взаимодействий.")
        }
        let activeIDs = Set(panels.filter(inModel).joined().map(\.id))
        for factor in factors where activeIDs.contains(factor.id) {
            guard let values = levels[factor.id], (2...100).contains(values.count), Set(values).count == values.count else {
                throw SigmaError.invalid("Для «\(factor.name)» нужно от 2 до 100 разных уровней.")
            }
        }
        var rowBudget = WorkbookReading.maxCells / 3
        return try panels.map { panel in
            try cancellation()
            let axis = panel[0], legend = panel.dropFirst().first
            if !inModel(panel) {
                let observed = try RawEffectsPlot.tables(response: response, factors: Array(panel.reversed()),
                                                         interaction: legend != nil, full: false, title: nil,
                                                         lower: nil, upper: nil, cancellation: cancellation)
                let rows = observed[1].rows.map { row in
                    let x = continuous.contains(axis.id) ? row[0] : .text(row[0].text)
                    return [x, .text(row[1].text), row[2]]
                }
                rowBudget -= rows.count
                guard rowBudget >= 0 else { throw SigmaError.invalid("Слишком много комбинаций уровней для факторных графиков.") }
                return .init(section: observedSection, title: observed[1].title,
                             headers: [axis.name, legend?.name ?? "", "Среднее"], rows: rows)
            }
            var axisLevels = levels[axis.id] ?? []
            let polynomial = terms.contains { $0.predictorIDs.filter { $0 == axis.id }.count > 1 }
            if continuous.contains(axis.id), curved || polynomial,
               let lo = axisLevels.first?.number, let hi = axisLevels.last?.number {
                axisLevels = (0...100).map { i in
                    let t = Double(i)/100
                    return .number((1-t)*lo + t*hi)
                }
            }
            let legendLevels = legend.flatMap { levels[$0.id] } ?? [.text("Среднее")]
            rowBudget -= axisLevels.count * legendLevels.count
            guard rowBudget >= 0 else { throw SigmaError.invalid("Слишком много комбинаций уровней для факторных графиков.") }
            let rows = try legendLevels.flatMap { series in
                try axisLevels.map { x -> [Cell] in
                    var settings = [axis.id: x]
                    if let legend { settings[legend.id] = series }
                    return [continuous.contains(axis.id) ? x : .text(x.text), .text(series.text), .number(try predict(settings))]
                }
            }
            return .init(section: fittedSection, title: panel.map(\.name).joined(separator: " × "),
                         headers: [axis.name, legend?.name ?? "", measure], rows: rows)
        }
    }

    private static func generalizedMean(predictors: [RegressionPredictor], terms: [RegressionTerm],
                                        centers: [Double], scales: [Double], estimates: [Double],
                                        means: [String: Double], inverse: @escaping (Double) -> Double) throws
        -> ([String: Cell]) throws -> Double {
        let invalid = SigmaError.invalid("Параметры сохранённой модели повреждены.")
        let width = estimates.count
        guard (2...LikelihoodRegression.maxParameters).contains(width), centers.count == width, scales.count == width,
              scales.allSatisfy({ $0.isFinite && $0 > 0 }), predictors.allSatisfy({ $0.nested == nil }) else { throw invalid }
        let design = try RegressionDesign(predictors: predictors, terms: [], limit: width, limitError: invalid, explicitTerms: terms)
        guard design.names.count == width else { throw invalid }
        // Average the encoded levels before applying the inverse link.
        let marginal = try predictors.map { predictor -> [Double] in
            if !predictor.isCategorical {
                guard let mean = means[predictor.id] else { throw invalid }
                return try predictor.encode(.number(mean))
            }
            let rows = try predictor.levels.map { try predictor.encode($0) }
            return try (0..<predictor.width).map { offset in try Statistics.center(rows.map { $0[offset] }) }
        }
        return { settings in
            let encoded = try predictors.enumerated().map { index, predictor in
                try settings[predictor.id].map { try predictor.encode($0) } ?? marginal[index]
            }
            let row = design.row(encoded)
            let standardized = row.indices.map { (row[$0] - centers[$0]) / scales[$0] }
            let eta = LinearRegression.dot(standardized, estimates)
            let result = inverse(eta)
            guard eta.isFinite, result.isFinite, result >= 0 else { throw Statistics.rangeError }
            return result
        }
    }
}
