import Foundation

public enum FactorialEffectsPlot {
    public static let title = "Графики факторного плана"
    public static let surfaceTitle = "Факторные графики поверхности отклика"
    public static let screeningTitle = "Факторные графики отсеивающего плана"
    public static let mixedFamily = "mixed_effects_model"
    private static let fittedSection = "FACPLOT · Подогнанные средние"
    private static let conditionalSection = "FACPLOT · Условные средние"
    private static let observedSection = "FACPLOT · Средние по данным"

    enum Model {
        case regression(PredictionFit), mixed(MixedEffectsModel.PredictionModel)

        var responseIdentity: (id: String?, name: String) {
            switch self {
            case .regression(let fit): fit.responseIdentity
            case .mixed(let fit): (fit.responseID, fit.response)
            }
        }
    }

    public enum RegressionFamily: String {
        case linear = "multiple_regression"
        case generalLinear = "general_linear_model"
        case binary = "binary_logistic_regression"
        case poisson = "poisson_regression"
        case responseSurface = "response_surface_model"
        case definitiveScreening = "definitive_screening_model"

        public var isResponseDesign: Bool { self == .responseSurface || self == .definitiveScreening }

        public func model(in run: AnalysisRun) -> PredictionFit? {
            let binaryScreening = run.binaryFactorialAnalysis?.screening == true
                && run.binaryFactorialAnalysis?.plackettBurman != true
            let screening = run.definitiveScreening == true || binaryScreening
            switch (self, run.generalizedFit) {
            case (.definitiveScreening, _) where screening:
                return run.predictionFit
            case (.responseSurface, _) where !screening && (run.storedResponseSurface != nil || run.responseSurface == true):
                return run.predictionFit
            case (.linear, _):
                return run.linearRegressionForFactorialPlot.map { .linear($0, errorDF: nil) }
            case (.generalLinear, _) where run.isGeneralLinearModel:
                return run.predictionFit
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
        (table.section == fittedSection || table.section == observedSection || table.section == conditionalSection)
            && table.title != nil && table.headers.count == 3 && !table.rows.isEmpty
            && table.rows.allSatisfy { row in
                guard row.count == 3, row[0] != .missing, case .text = row[1] else { return false }
                return row[2].number?.isFinite == true
            }
    }

    private static func panels(for factors: [Column], main: Bool, interactions: Bool, full: Bool) -> [[Column]] {
        var panels = main ? factors.map { [$0] } : []
        if interactions {
            for i in factors.indices {
                for j in factors.indices where i < j {
                    panels.append([factors[i], factors[j]])
                    if full { panels.append([factors[j], factors[i]]) }
                }
            }
        }
        return panels
    }

    private static func modeled(_ panel: [Column], terms: Set<Set<String>>) -> Bool {
        let ids = Set(panel.map(\.id))
        return panel.count == 1 ? terms.contains(ids) : terms.contains { ids.isSubset(of: $0) }
    }

    private static func observedTable(response: Column, panel: [Column], continuousAxis: Bool,
                                      trials: Column? = nil, cancellation: () throws -> Void) throws -> MinitabProjectTable {
        let axis = panel[0], legend = panel.dropFirst().first
        let observed = try RawEffectsPlot.tables(response: response, factors: Array(panel.reversed()),
                                                 interaction: legend != nil, full: false, title: nil,
                                                 lower: nil, upper: nil, trials: trials, cancellation: cancellation)[1]
        let rows = observed.rows.map { row in
            [continuousAxis ? row[0] : .text(row[0].text), .text(row[1].text), row[2]]
        }
        return .init(section: observedSection, title: observed.title, headers: [axis.name, legend?.name ?? "", trials == nil ? "Среднее" : "Доля событий"], rows: rows)
    }

    static func mixedTables(response: Column, factors: [Column], model: MixedEffectsModel.PredictionModel,
                            main: Bool, interactions: Bool, full: Bool, allTerms: Bool,
                            cancellation: () throws -> Void) throws -> [MinitabProjectTable] {
        let maximum = interactions ? 15 : 50
        let modelIDs = Set(model.variables.map(\.id))
        let ids = factors.map(\.id)
        guard (1...maximum).contains(ids.count), Set(ids).count == ids.count, Set(ids).isSubset(of: modelIDs) else {
            throw SigmaError.invalid("Выберите разные переменные сохранённой модели со смешанными эффектами.")
        }
        let terms = Set(model.factorialTerms.map { Set($0.predictorIDs) })
        let candidates = panels(for: factors, main: main, interactions: interactions, full: full)
        let fitted = candidates.filter { modeled($0, terms: terms) }
        guard allTerms ? !candidates.isEmpty : !fitted.isEmpty else {
            throw SigmaError.invalid("В модели нет выбранных главных эффектов или парных взаимодействий.")
        }
        var points = try model.factorialMeans(for: fitted.map { $0.map(\.id) }, cancellation: cancellation).makeIterator()
        let choices = allTerms ? candidates : fitted
        var remaining = WorkbookReading.maxCells / 3
        return try choices.map { panel in
            try cancellation()
            let axis = panel[0], legend = panel.dropFirst().first
            let numeric = model.variables.first { $0.id == axis.id }?.kind == .covariate
            let table: MinitabProjectTable
            if modeled(panel, terms: terms), let fittedPoints = points.next() {
                let selected = Set(panel.map(\.id))
                func level(_ factor: Column, in settings: [String: Cell]) throws -> String {
                    guard let value = settings[factor.id] else { throw Statistics.rangeError }
                    let parents = model.comparisonFactorIDs(RegressionTerm([factor.id])).subtracting(selected)
                    let labels = model.variables.filter { parents.contains($0.id) }.compactMap { variable in
                        settings[variable.id].map { variable.name + " = " + $0.text }
                    }
                    return labels.isEmpty ? value.text : value.text + " (" + labels.joined(separator: ", ") + ")"
                }
                let rows = try fittedPoints.map { point -> [Cell] in
                    guard let x = point.settings[axis.id] else { throw Statistics.rangeError }
                    let axisValue = numeric ? x : .text(try level(axis, in: point.settings))
                    let series = try legend.map { try level($0, in: point.settings) } ?? "Среднее"
                    return [axisValue, .text(series), .number(point.value)]
                }
                guard !rows.isEmpty else {
                    throw SigmaError.invalid("Для выбранных факторов нет допустимых сочетаний уровней.")
                }
                table = .init(section: fittedPoints.contains { $0.conditional } ? conditionalSection : fittedSection,
                              title: panel.map(\.name).joined(separator: " × "),
                              headers: [axis.name, legend?.name ?? "", "Среднее"], rows: rows)
            } else {
                table = try observedTable(response: response, panel: panel, continuousAxis: numeric, cancellation: cancellation)
            }
            remaining -= table.rows.count
            guard remaining >= 0 else { throw Statistics.rangeError }
            return table
        }
    }

    static func tables(response: Column, factors: [Column], sheet: Worksheet, model: PredictionFit,
                       source: AnalysisRun, regression: Bool, responseDesign: Bool,
                       main: Bool, interactions: Bool, full: Bool,
                       allTerms: Bool = false,
                       cancellation: () throws -> Void) throws -> [MinitabProjectTable] {
        let maximum = interactions ? 15 : 50
        guard (1...maximum).contains(factors.count), !factors.contains(where: { $0.id == response.id }),
              Set(factors.map(\.id)).count == factors.count else {
            throw SigmaError.invalid("Укажите от одного до \(maximum) разных факторов.")
        }
        var levels = regression || responseDesign ? [:] : sheet.factorialLayout?.levels ?? [:]
        for predictor in model.predictors where levels[predictor.id] == nil && predictor.isCategorical {
            levels[predictor.id] = predictor.levels
        }
        var measure = "Среднее"
        let terms: [RegressionTerm]
        var continuous = Set<String>()
        var means: [String: Double] = [:]
        let trainingRows: [Int]?
        let weights: Column?
        let coding: [String: LinearRegressionModel.InputCoding]?
        let trials = responseDesign ? source.binaryFactorialAnalysis.flatMap { result in
            sheet.columns.first { $0.name == result.trialsColumn }
        } : nil
        switch model {
        case .linear(let fitted, _):
            terms = fitted.modelTerms
            trainingRows = source.regression?.observations.map { $0.row - 1 }
            weights = sheet.columns.first { $0.name == fitted.weightColumn }
            coding = fitted.surfaceCoding
            for predictor in model.predictors where !responseDesign && levels[predictor.id] == nil {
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
            trainingRows = (source.binaryFactorialAnalysis?.fit ?? source.binaryLogistic)?.observations.map { $0.row - 1 }
            weights = nil
            coding = fitted.factorialInputCoding
        case .generalized(.poisson(let fitted)):
            terms = fitted.explicitTerms ?? (model.predictors.map { RegressionTerm([$0.id]) } + fitted.terms)
            measure = "Ожидаемое число событий"
            trainingRows = source.poissonRegression?.observations.map { $0.row - 1 }
            weights = nil
            coding = nil
        }
        let marginalLevels = levels
        let codedWorksheet = responseDesign && sheet.responseSurfacePlan?.columns.coded == true
        func natural(_ value: Double, for id: String) -> Double {
            guard codedWorksheet, let scale = coding?[id] else { return value }
            return scale.midpoint + scale.halfSpan * value
        }
        if regression || responseDesign {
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
                if responseDesign {
                    means[p.id] = natural(try Statistics.center(values), for: p.id)
                } else if case .generalized = model {
                    means[p.id] = try Statistics.center(values)
                }
            }
        }
        let curved: Bool
        let predict: ([String: Cell]) throws -> Double
        switch model {
        case .linear(let fitted, _):
            curved = responseDesign && fitted.responsePower.map { $0 != 1 } == true
            let fit = regression || responseDesign ? source.regression : source.factorialAnalysis?.fit
            let evaluate = try fitted.factorialMeanEvaluator(in: sheet, fitted: fit, levels: marginalLevels,
                                                              fixedMeans: responseDesign ? means : nil)
            predict = { try evaluate($0, false) }
        case .generalized(.binary(let fitted)):
            curved = true
            let evaluate = try generalizedMean(predictors: model.predictors, terms: terms, centers: fitted.centers,
                                               scales: fitted.scales, estimates: fitted.estimates, means: means,
                                               coding: responseDesign ? coding ?? [:] : [:],
                                               projection: responseDesign ? fitted.factorialProjection : nil) {
                fitted.link.evaluate($0).probability
            }
            predict = { try evaluate($0, false) }
        case .generalized(.poisson(let fitted)):
            curved = fitted.link != .identity
            let evaluate = try generalizedMean(predictors: model.predictors, terms: terms, centers: fitted.centers,
                                               scales: fitted.scales, estimates: fitted.estimates, means: means,
                                               inverse: fitted.link.inverse)
            predict = { try evaluate($0, false) }
        }
        let modelTerms = Set(terms.map { Set($0.predictorIDs) })
        func inModel(_ panel: [Column]) -> Bool { modeled(panel, terms: modelTerms) }
        var panels = Self.panels(for: factors, main: main, interactions: interactions, full: full)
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
                let observed = try observedTable(response: response, panel: panel, continuousAxis: continuous.contains(axis.id),
                                                  trials: trials, cancellation: cancellation)
                rowBudget -= observed.rows.count
                guard rowBudget >= 0 else { throw SigmaError.invalid("Слишком много комбинаций уровней для факторных графиков.") }
                return observed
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
                try cancellation()
                return try axisLevels.map { x -> [Cell] in
                    var settings = [axis.id: x.number.map { .number(natural($0, for: axis.id)) } ?? x]
                    if let legend {
                        settings[legend.id] = series.number.map { .number(natural($0, for: legend.id)) } ?? series
                    }
                    return [continuous.contains(axis.id) ? x : .text(x.text), .text(series.text), .number(try predict(settings))]
                }
            }
            return .init(section: fittedSection, title: panel.map(\.name).joined(separator: " × "),
                         headers: [axis.name, legend?.name ?? "", measure], rows: rows)
        }
    }

    static func generalizedMean(predictors: [RegressionPredictor], terms: [RegressionTerm],
                                centers: [Double], scales: [Double], estimates: [Double],
                                means: [String: Double], levels: [String: [Cell]] = [:],
                                coding: [String: LinearRegressionModel.InputCoding] = [:],
                                projection: FactorialAnalysis.PredictionProjection? = nil,
                                inverse: @escaping (Double) -> Double) throws -> ([String: Cell], Bool) throws -> Double {
        let invalid = SigmaError.invalid("Параметры сохранённой модели повреждены.")
        let width = estimates.count
        guard (2...LikelihoodRegression.maxParameters).contains(width), centers.count == width, scales.count == width,
              scales.allSatisfy({ $0.isFinite && $0 > 0 }), predictors.allSatisfy({ $0.nested == nil }) else { throw invalid }
        let limit = projection?.width ?? width
        guard (1...2_000).contains(limit) else { throw invalid }
        let design = try RegressionDesign(predictors: predictors, terms: [], limit: limit, limitError: invalid, explicitTerms: terms)
        guard projection?.validate(layoutWidth: design.names.count, fittedWidth: width) ?? (design.names.count == width) else {
            throw invalid
        }
        func encode(_ value: Cell, for predictor: RegressionPredictor) throws -> [Double] {
            try predictor.encode(coding[predictor.id]?.encode(value) ?? value)
        }
        // Average the encoded levels before applying the inverse link.
        let marginal = try predictors.map { predictor -> [Double] in
            let values = levels[predictor.id] ?? predictor.levels
            if values.isEmpty {
                guard let mean = means[predictor.id] else { throw invalid }
                return try encode(.number(mean), for: predictor)
            }
            let rows = try values.map { try encode($0, for: predictor) }
            return try (0..<predictor.width).map { offset in try Statistics.center(rows.map { $0[offset] }) }
        }
        return { settings, center in
            let encoded = try predictors.enumerated().map { index, predictor in
                try settings[predictor.id].map { try encode($0, for: predictor) } ?? marginal[index]
            }
            let raw = design.row(encoded)
            let row = projection?.project(raw, center: center) ?? raw
            let standardized = row.indices.map { (row[$0] - centers[$0]) / scales[$0] }
            let eta = LinearRegression.dot(standardized, estimates)
            let result = inverse(eta)
            guard eta.isFinite, result.isFinite, result >= 0 else { throw Statistics.rangeError }
            return result
        }
    }
}
