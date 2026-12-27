import Foundation

public enum ResponseSurfaceAnalysis {
    public static let title = "Анализ поверхности отклика"
    public static let screeningTitle = "Анализ определяющего отсеивающего плана"
    public static let plackettBurmanTitle = "Анализ плана Плакетта — Бермана"

    public static func designColumns(for sheet: Worksheet, screening: Bool) -> FactorialAnalysis.Layout? {
        if screening, let layout = sheet.factorialLayout, layout.plackettBurmanRuns != nil { return layout }
        return sheet.responseSurfacePlan.flatMap { ($0.kind == .definitiveScreening) == screening ? $0.columns : nil }
    }

    public enum Kind: Int, Codable, Sendable {
        case boxBehnken = 3
        case centralComposite = 4
        case definitiveScreening = 10
    }

    public struct Layout: Codable, Equatable, Sendable {
        public let kind: Kind
        public let alpha: Double?
        public internal(set) var columns: FactorialAnalysis.Layout
        public var categorical: Set<String>
    }

    public struct Options: Sendable {
        public var categorical: Set<String> = []
        public var coded = false
        public var levels: [String: [Cell]] = [:]
        public var terms: [RegressionTerm]?
        public var confidence = 0.95
        public var interval = PredictionIntervalKind.twoSided
        public var screening = false
        public var plackettBurman = false
        public var curvature = false
        public var fullQuadratic = false
        public var effectPlots: Set<FactorialAnalysis.Graph> = [.pareto]
        public var allEffectTerms: Int?
        public var selection: RegressionSelection?
        var assistant = false

        public init() {}
    }

    public static func fit(response: Column, factors: [Column], covariates: [Column] = [], block: Column? = nil, center: Column? = nil, weights: Column? = nil,
                           options: Options = Options(), cancellation: () throws -> Void = {}) throws -> LinearRegressionResult {
        let ids = factors.map(\.id)
        let error = SigmaError.invalid(options.screening
            ? "Укажите числовой отклик, факторы и столбцы плана одной длины."
            : "Укажите числовой отклик, непрерывные факторы и столбцы плана одной длины.")
        let size = response.values.count
        let roles = [response] + factors + covariates + [block, center, weights].compactMap { $0 }
        let categorical = options.categorical.union(factors.filter { $0.kind == .text }.map(\.id))
        let continuous = ids.filter { !categorical.contains($0) }
        let covariateIDs = Set(covariates.map(\.id))
        let supportedLevels = options.screening ? Set(ids) : Set(continuous)
        guard response.kind != .text, (1...(options.plackettBurman ? 47 : options.screening ? 48 : 15)).contains(factors.count),
              options.screening || options.assistant || !continuous.isEmpty,
              options.selection?.method != .validation, options.screening || options.assistant || (options.selection == nil && covariates.isEmpty),
              covariates.count <= 50, covariates.allSatisfy({ $0.kind != .text }),
              Set(roles.map(\.id)).count == roles.count, roles.allSatisfy({ $0.values.count == size }),
              categorical.isSubset(of: Set(ids)), Set(options.levels.keys).isSubset(of: supportedLevels),
              !options.plackettBurman || options.screening,
              center == nil || options.plackettBurman || options.assistant,
              !options.curvature || center != nil else { throw error }
        let main = (covariates.map(\.id) + ids).map { RegressionTerm([$0]) }
        let additional = options.screening && !options.fullQuadratic ? [] : continuous.map { RegressionTerm([$0, $0]) }
            + ids.indices.flatMap { first in ids.dropFirst(first + 1).map { RegressionTerm([ids[first], $0]) } }
        var terms = options.terms ?? (main + additional)
        if let block, options.terms == nil { terms.insert(RegressionTerm([block.id]), at: 0) }
        if let center, options.curvature, !terms.contains(RegressionTerm([center.id])) {
            terms.insert(RegressionTerm([center.id]), at: 0)
        }
        let special = Set([block?.id, center?.id].compactMap { $0 })
        let available = Set(ids).union(special).union(covariateIDs)
        let used = Set(terms.flatMap(\.predictorIDs))
        guard !terms.isEmpty, used.isSubset(of: available), block.map({ terms.contains(RegressionTerm([$0.id])) }) ?? true,
              terms.allSatisfy({ term in
                  let parts = term.predictorIDs
                  return (1...2).contains(parts.count) && (parts.count == 1 || !parts.contains(where: special.contains))
                      && (parts.count == 1 || parts[0] != parts[1] || !categorical.contains(parts[0]))
              }) else {
            throw SigmaError.invalid("Укажите отдельные факторы, квадраты непрерывных факторов и парные взаимодействия.")
        }
        let effectGraphs = options.screening ? options.effectPlots.intersection(FactorialAnalysis.Graph.effects) : []
        let effectCandidates: [RegressionTerm]
        if !effectGraphs.isEmpty, let order = options.allEffectTerms {
            guard (1...2).contains(order) else {
                throw SigmaError.invalid("Для графиков эффектов укажите порядок 1 или 2.")
            }
            if options.selection != nil {
                effectCandidates = terms
            } else {
                let secondOrder = continuous.map { RegressionTerm([$0, $0]) }
                    + ids.indices.flatMap { i in ids.dropFirst(i + 1).map { RegressionTerm([ids[i], $0]) } }
                effectCandidates = ids.map { RegressionTerm([$0]) } + (order == 2 ? secondOrder : [])
            }
        } else {
            effectCandidates = []
        }
        let diagnosticIDs = Set(effectCandidates.flatMap(\.predictorIDs))
        var factorCoding = categorical
        if let block { factorCoding.insert(block.id) }
        var surfaceCoding: [String: LinearRegressionModel.InputCoding] = [:]
        var categoricalLevels: [String: [Cell]] = [:]
        func prepare(_ column: Column) throws -> Column {
            if column.id == center?.id {
                guard column.kind == .numeric, column.values.contains(.number(0)), column.values.contains(.number(1)),
                      column.values.allSatisfy({ $0 == .missing || $0 == .number(0) || $0 == .number(1) }) else { throw error }
                var indicator = column
                indicator.name = "Кривизна"
                indicator.values = column.values.map { $0.number.map { .number(1 - $0) } ?? .missing }
                return indicator
            }
            if factorCoding.contains(column.id) {
                guard options.screening, categorical.contains(column.id),
                      options.plackettBurman || options.levels[column.id] != nil else { return column }
                let observed = column.values.filter { $0 != .missing }
                let lowToHigh = options.levels[column.id] ?? column.levelOrder
                    ?? [observed.first, observed.first { $0 != observed.first }].compactMap { $0 }
                guard lowToHigh.count == 2 else { throw error }
                var factor = column
                if options.coded, column.kind == .numeric, Set(observed).isSubset(of: [.number(-1), .number(1)]) {
                    let labels: [Cell: Cell] = [.number(-1): lowToHigh[0], .number(1): lowToHigh[1]]
                    factor.kind = lowToHigh[0].number == nil ? .text : .numeric
                    factor.values = column.values.map { labels[$0] ?? .missing }
                } else {
                    guard Set(lowToHigh) == Set(observed) else { throw error }
                }
                categoricalLevels[column.id] = Array(lowToHigh.reversed())
                return factor
            }
            var predictor = column
            predictor.kind = .numeric
            if !covariateIDs.contains(column.id), !options.coded || (options.screening && options.levels[column.id] != nil) {
                let observed = column.values.compactMap(\.number)
                let limits = options.levels[column.id] ?? [observed.min(), observed.max()].compactMap { $0 }.map(Cell.number)
                guard limits.count == 2, let low = limits[0].number, let high = limits[1].number,
                      let coding = LinearRegressionModel.InputCoding(low: low, high: high) else { throw error }
                surfaceCoding[column.id] = coding
                if options.coded { return predictor }
                predictor.values = try column.values.enumerated().map { row, value in
                    if row.isMultiple(of: 256) { try cancellation() }
                    if value == .missing { return .missing }
                    return try coding.encode(value)
                }
            }
            return predictor
        }
        let prepared = try (covariates + [block, center].compactMap { $0 } + factors).compactMap { column -> Column? in
            if used.contains(column.id) { return try prepare(column) }
            if diagnosticIDs.contains(column.id) {
                do { return try prepare(column) }
                catch is SigmaError { return nil }
            }
            return nil
        }
        let predictors = prepared.filter { used.contains($0.id) }
        var numericResponse = response
        numericResponse.kind = .numeric
        var model = try LinearRegression.fit(response: numericResponse, predictors: predictors, categorical: factorCoding,
                                             factorCoding: .effects, weights: weights, confidence: options.confidence,
                                             allowSaturated: options.plackettBurman, explicitTerms: terms, interval: options.interval,
                                             categoricalLevels: categoricalLevels, selection: options.selection,
                                             cancellation: cancellation)
        let fittedIDs = Set(model.model.predictors.map(\.id))
        model.model.surfaceCoding = surfaceCoding.filter { fittedIDs.contains($0.key) }
        let design = try RegressionDesign(predictors: model.model.predictors, terms: [], limit: model.coefficients.count,
                                          limitError: Statistics.rangeError, explicitTerms: model.model.explicitTerms)
        model.screeningEffects = try ScreeningEffects.make(fit: model, design: design, factors: factors, fittedColumns: prepared,
                                                           candidates: effectCandidates, categorical: categorical,
                                                           categoricalLevels: categoricalLevels, weights: weights,
                                                           graphs: effectGraphs, cancellation: cancellation)
        guard !design.groups.isEmpty else { return model }
        let groups = design.groups.indices.map { index in
            let inputs = design.groups[index].predictors.map { model.model.predictors[$0].id }
            if inputs.contains(where: covariateIDs.contains) { return 0 }
            if inputs.count == 1 {
                if inputs[0] == block?.id { return 1 }
                return inputs[0] == center?.id ? 2 : 3
            }
            return inputs[0] == inputs[1] ? 4 : 5
        }
        let titles = ["Ковариаты", "Блоки", "Кривизна", "Линейные члены", "Квадратичные члены", "Парные взаимодействия"]
        var anova = Array(model.anova.prefix(1))
        for group in titles.indices {
            let members = groups.indices.filter { groups[$0] == group }
            if members.isEmpty { continue }
            anova.append(try model.adjustedANOVA(titles[group], coefficientIndices: members.flatMap { design.groups[$0].range }))
            if group != 1 && group != 2 { anova += members.map { model.anova[$0 + 1] } }
        }
        anova += model.anova.dropFirst(design.groups.count + 1)
        model.anova = anova
        return model
    }

    struct Report: TabularReport {
        enum Design: String, Codable { case surface, screening, plackettBurman }
        let design: Design
        let fit: LinearRegressionResult

        init?(_ run: AnalysisRun) {
            guard let fit = run.regression, run.automaticRegressionObjectID == nil,
                  run.multipleRegressionObjectID == nil else { return nil }
            if run.responseSurface == true, run.storedFactorialRegression == nil {
                design = run.definitiveScreening == true ? .screening : .surface
            } else if run.storedFactorialRegression == fit.model, run.responseSurface != true {
                design = .plackettBurman
            } else { return nil }
            self.fit = fit
        }

        func restoreDesign(in run: inout AnalysisRun) {
            if design == .plackettBurman {
                run.storedFactorialRegression = fit.model
            } else {
                run.responseSurface = true
                if design == .screening { run.definitiveScreening = true }
            }
        }

        func validate() throws {
            let width = fit.coefficients.count
            try fit.model.validateSurfaceFit(width: width)
            guard fit.errorDF == fit.observations.count - width, fit.errorDF >= 0,
                  fit.missing >= 0, !fit.anova.isEmpty,
                  fit.observations.allSatisfy({ (1...WorkbookReading.maxCells).contains($0.row) }),
                  Set(fit.observations.map(\.row)).count == fit.observations.count,
                  fit.selection.map({ $0.steps.indices.contains($0.selectedStep) }) != false
            else { throw WorkbookReading.archiveError }
            try fit.screeningEffects?.validate()
        }

        var exportTables: [MinitabProjectTable] {
            func number(_ value: Double?) -> Cell { value.map(Cell.number) ?? .missing }
            func percent(_ value: Double?) -> Cell { number(value.map { $0 * 100 }) }
            let section: String
            switch design {
            case .surface: section = title
            case .screening: section = screeningTitle
            case .plackettBurman: section = plackettBurmanTitle
            }
            let hasError = fit.errorDF > 0
            var tables = [
                MinitabProjectTable(section: section, title: "Сводка модели",
                                    headers: ["S", "R², %", "Скорр. R², %", "Прогнозный R², %"],
                                    rows: [[number(hasError ? fit.s : nil), percent(fit.rSquared),
                                            percent(hasError ? fit.adjustedRSquared : nil), percent(fit.predictedRSquared)]]),
                MinitabProjectTable(section: section, title: "Коэффициенты в кодированных единицах",
                                    headers: ["Член", "Коэффициент", "SE", "t", "p", "VIF"],
                                    rows: fit.coefficients.map {
                                        [.text($0.term), .number($0.estimate), number(hasError ? $0.standardError : nil),
                                         number($0.t), number($0.p), number($0.vif)]
                                    }),
                MinitabProjectTable(section: section, title: "ANOVA",
                                    headers: ["Источник", "DF", "Сумма квадратов", "Средний квадрат", "F", "p"],
                                    rows: fit.anova.map {
                                        [.text($0.source), .number(Double($0.df)), .number($0.sumSquares),
                                         number($0.meanSquare), number($0.f), number($0.p)]
                                    })
            ]
            if let selection = fit.selection {
                tables.append(.init(section: section, title: "Отбор модели",
                                    headers: ["Шаг", "Изменение", "p", "S", "R², %", "Скорр. R², %", "AICc", "BIC", "Cp", "Модель"],
                                    rows: selection.steps.enumerated().map { index, step in
                    [.number(Double(index)), .text(step.change), number(step.p), .number(step.s), percent(step.rSquared),
                     percent(step.adjustedRSquared), number(step.aicc), number(step.bic), number(step.mallowsCP),
                     index == selection.selectedStep ? .text("Итоговая") : .missing]
                }))
            }
            if let effects = fit.screeningEffects {
                tables.append(.init(section: section, title: "Эффекты",
                                    headers: ["Обозначение", "Член", "Эффект", "Статистика", "Граница", "В модели"],
                                    rows: effects.effects.map {
                    [.text($0.label), .text($0.term), .number($0.value), number($0.statistic), .number(effects.margin),
                     .text($0.includedInModel == false ? "Нет" : "Да")]
                }))
            }
            tables.append(.init(section: section, title: "Остатки",
                                headers: ["Строка", "Подгонка", "Остаток", "Станд. остаток", "Рычаг", "Расстояние Кука"],
                                rows: fit.observations.map {
                [.number(Double($0.row)), .number($0.fitted), .number($0.residual), number($0.standardizedResidual),
                 .number($0.leverage), number($0.cooksDistance)]
            }))
            return tables
        }
    }

    public static func report(_ result: LinearRegressionResult, in sheet: Worksheet, screening: Bool = false) -> AnalysisRun {
        let plackettBurman = screening && sheet.factorialLayout?.plackettBurmanRuns != nil
        var parameters = ["Коэффициенты непрерывных факторов в кодированных единицах"]
        if let selection = result.selection?.settings {
            parameters.append(selection.method.title)
            if selection.method == .information { parameters.append(selection.useBIC ? "BIC" : "AICc") }
        }
        var run = AnalysisRun(title: plackettBurman ? plackettBurmanTitle : screening ? screeningTitle : title, worksheet: sheet.name, worksheetID: sheet.id, worksheetRevision: sheet.dataRevision,
                              inputs: [result.model.response] + result.model.predictors.map(\.name),
                              parameters: parameters,
                              metrics: [], regression: result)
        if plackettBurman {
            run.storedFactorialRegression = result.model
        } else {
            run.responseSurface = true
            if screening { run.definitiveScreening = true }
        }
        return run
    }
}
