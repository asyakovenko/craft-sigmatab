import Foundation

public enum BinaryFactorialAnalysis {
    public static let title = "Двоичный отклик в факторном плане"
    public static let generalTitle = "Двоичный отклик в общем полном факторном плане"
    public static let screeningTitle = "Двоичный отклик в определяющем отсеивающем плане"
    public static let plackettBurmanTitle = "Двоичный отклик в плане Плакетта — Бермана"
    public static let surfaceTitle = "Анализ бинарного отклика плана поверхности"
    public static let surfaceTableSection = "BRSREG"

    public enum Output: String, CaseIterable, Sendable {
        case fits = "FITS", residuals = "RESIDUALS", standardized = "SRESIDUALS", deleted = "TRESIDUALS"
        case leverage = "HI", cook = "COOK", dfits = "DFITS", effects = "EFFECTS", coefficients = "COEFFICIENTS"
        case coefficientErrors = "SECOEFFICIENTS", deltaChi = "DCHISQUARE", deltaDev = "DDEVIANCE"
        case adjustedResponse = "SADJUSTEDRESP", internalWeight = "SIWEIGHTS"
        case means = "SMEANS"

        public var title: String {
            switch self {
            case .fits: "Вероятности события"
            case .residuals: "Остатки"
            case .standardized: "Стандартизованные остатки"
            case .deleted: "Остатки с удалённым наблюдением"
            case .leverage: "Рычаги"
            case .cook: "Расстояния Кука"
            case .dfits: "DFITS"
            case .effects: "Эффекты"
            case .coefficients: "Коэффициенты"
            case .coefficientErrors: "Стандартные ошибки коэффициентов"
            case .deltaChi: "Изменение χ² Пирсона"
            case .deltaDev: "Изменение девианса"
            case .adjustedResponse: "Скорректированный отклик"
            case .internalWeight: "Внутренние веса"
            case .means: "Скорректированные вероятности"
            }
        }
    }

    public struct Options: Sendable {
        public var model = FactorialAnalysis.Options()
        public var eventName = "Событие"
        public var link = BinaryLogistic.Link.logit
        public var pearson = false
        public var sequential = false
        public var hosmerGroups = 10
        public var iterations = 50
        public var convergence = 1e-8
        public var start: [Double]?
        public var oddsIncrements: [Double]?
        public var selection: RegressionSelection?
        public var allEffectTerms: Int?
        public var plackettBurman = false
        public var responseSurface = false
        public init() {}
    }

    public struct Odds: Codable, Equatable, Sendable {
        public let name: String
        public let unit: String
        public let ratio: Double?
        public let lower: Double?
        public let upper: Double?
    }

    public struct Result: Codable, Equatable, Sendable {
        public let fit: BinaryLogistic.Result
        public let eventName: String
        public let trialsColumn: String
        public let factors: [FactorialAnalysis.Factor]
        public let effects: [FactorialAnalysis.Effect]
        public let excludedTerms: [String]
        public let graphs: Set<FactorialAnalysis.Graph>
        public let residual: FactorialAnalysis.Residual
        public let pearson: Bool
        public let sequential: Bool
        public let order: [Double?]?
        public let sourceRowCount: Int
        public let uncodedEquation: [FactorialAnalysis.EquationTerm]?
        public let odds: [Odds]
        public var generalFactors: [FactorialAnalysis.FactorLevels]? = nil
        public var means: [FactorialAnalysis.Mean]? = nil
        public internal(set) var predictionModel: BinaryLogistic.Model? = nil
        public internal(set) var screening: Bool? = nil
        public internal(set) var selection: RegressionSelection? = nil
        public internal(set) var plackettBurman: Bool? = nil
        public internal(set) var screeningEffects: ScreeningEffects? = nil
        public internal(set) var responseSurface: Bool? = nil

        var isDefinitiveScreening: Bool {
            screening == true && plackettBurman != true && responseSurface != true
        }

        public var title: String {
            if responseSurface == true { return BinaryFactorialAnalysis.surfaceTitle }
            if plackettBurman == true { return BinaryFactorialAnalysis.plackettBurmanTitle }
            if screening == true { return BinaryFactorialAnalysis.screeningTitle }
            return generalFactors == nil ? BinaryFactorialAnalysis.title : BinaryFactorialAnalysis.generalTitle
        }

        public var margin: Double {
            let alpha = ScreeningEffects.significance(confidence: fit.model.confidence,
                selection: screening == true || responseSurface == true ? selection : nil)
            return -Statistics.normalQuantile(alpha / 2)
        }

        public func residual(at index: Int, as type: FactorialAnalysis.Residual) -> Double? {
            guard fit.observations.indices.contains(index), let statistics = fit.factorial,
                  statistics.diagnostics.indices.contains(index) else { return nil }
            let row = fit.observations[index], extra = statistics.diagnostics[index]
            switch type {
            case .raw: return pearson ? extra.pearson : row.devianceResidual
            case .standardized: return pearson ? extra.standardizedPearson : row.standardizedResidual
            case .deleted: return pearson ? extra.standardizedPearson : extra.deletedDeviance
            }
        }

        public func values(for kind: Output) -> [Cell] {
            if kind == .coefficients { return fit.coefficients.map { .number($0.estimate) } }
            if kind == .coefficientErrors { return fit.coefficients.map { .number($0.standardError) } }
            if kind == .effects { return effects.map { .number($0.value) } }
            if kind == .means { return means?.map { .number($0.value) } ?? [] }
            guard let statistics = fit.factorial else { return [] }
            var values = Array(repeating: Cell.missing, count: sourceRowCount)
            for (index, row) in fit.observations.enumerated() {
                let diagnostics = statistics.diagnostics[index]
                let value: Double?
                switch kind {
                case .fits: value = row.probability
                case .residuals: value = residual(at: index, as: .raw)
                case .standardized: value = residual(at: index, as: .standardized)
                case .deleted: value = residual(at: index, as: .deleted)
                case .leverage: value = row.leverage
                case .cook: value = diagnostics.cook
                case .dfits: value = diagnostics.dfits
                case .deltaChi: value = diagnostics.deltaChiSquare
                case .deltaDev: value = diagnostics.deltaDeviance
                case .adjustedResponse: value = diagnostics.adjustedResponse
                case .internalWeight: value = diagnostics.internalWeight
                default: value = nil
                }
                if let value, value.isFinite { values[row.row - 1] = .number(value) }
            }
            return values
        }

        public func report(in sheet: Worksheet, sourceColumns: [String]? = nil) -> AnalysisRun {
            var parameters = selection.map { [$0.method.title] } ?? []
            if let selection, selection.method == .information { parameters.append(selection.useBIC ? "BIC" : "AICc") }
            var run = AnalysisRun(title: title, worksheet: sheet.name, worksheetID: sheet.id,
                        worksheetRevision: sheet.dataRevision,
                        inputs: [fit.model.response, trialsColumn] + (generalFactors?.map(\.name) ?? factors.map(\.name)),
                        parameters: parameters, metrics: [], binaryFactorialAnalysis: self)
            if responseSurface == true {
                run.responseSurface = true
                run.minitabTables = modelTables(section: BinaryFactorialAnalysis.surfaceTableSection)
                run.minitabSourceColumns = sourceColumns
            }
            return run
        }

        var tabularFactorial: Self? {
            responseSurface == true || isDefinitiveScreening ? nil : self
        }

        var factorialCommand: String {
            if plackettBurman == true { return "BSCREEN" }
            return generalFactors == nil ? "BFFACTORIAL" : "BGFACTORIAL"
        }

        var exportTables: [MinitabProjectTable] {
            func value(_ number: Double?) -> Cell { number.map(Cell.number) ?? .missing }
            let section = factorialCommand
            var tables = modelTables(section: section)
            if let generalFactors, !generalFactors.isEmpty {
                tables.append(.init(section: section, title: "Кодирование факторов",
                                    headers: ["Фактор", "Уровни в порядке кодирования"], rows: generalFactors.map {
                    [.text($0.name), .text($0.levels.map(\.text).joined(separator: " · "))]
                }))
            }
            if !excludedTerms.isEmpty {
                tables.append(.init(section: section, title: "Исключённые члены", headers: ["Член"],
                                    rows: excludedTerms.map { [.text($0)] }))
            }
            let interval = fit.model.intervalKind
            tables.append(.init(section: section, title: "Проверка коэффициентов",
                                headers: ["Член", "Z", "p", "Нижняя ДГ", "Верхняя ДГ"], rows: fit.coefficients.map {
                [.text($0.term), .number($0.z), .number($0.p), value(interval.includesLower ? $0.interval.lower : nil),
                 value(interval.includesUpper ? $0.interval.upper : nil)]
            }))
            if let groups = fit.factorial?.hosmerTable, !groups.isEmpty {
                tables.append(.init(section: section, title: "Группы Хосмера — Лемешоу",
                                    headers: ["Группа", "Комбинации", "Испытания", "События", "Ожидаемые события"],
                                    rows: groups.enumerated().map { index, group in
                    [.number(Double(index + 1)), .number(Double(group.count)), .number(group.trials),
                     .number(group.observed), .number(group.expected)]
                }))
            }
            let points = screeningEffects?.effects ?? effects
            if !points.isEmpty {
                tables.append(.init(section: section, title: "Эффекты", headers: ["Член", "Обозначение", "Эффект", "Статистика"],
                                    rows: points.map { [.text($0.term), .text($0.label), .number($0.value), value($0.statistic)] }))
            }
            if !fit.goodnessOfFit.isEmpty {
                tables.append(.init(section: section, title: "Качество подгонки", headers: ["Критерий", "DF", "χ²", "p"],
                                    rows: fit.goodnessOfFit.map { [.text($0.name), .number(Double($0.df)), .number($0.statistic), .number($0.p)] }))
            }
            if let means, !means.isEmpty {
                tables.append(.init(section: section, title: "Подогнанные средние",
                                    headers: ["Член", "Уровни", "Среднее", "SE"], rows: means.map {
                    [.text($0.term), .text($0.levels.map(\.text).joined(separator: " × ")), .number($0.value), value($0.standardError)]
                }))
            }
            if !odds.isEmpty {
                tables.append(.init(section: section, title: "Отношения шансов",
                                    headers: ["Фактор", "Сравнение", "Отношение", "Нижняя граница", "Верхняя граница"], rows: odds.map {
                    [.text($0.name), .text($0.unit), value($0.ratio), value($0.lower), value($0.upper)]
                }))
            }
            return tables
        }

        private func modelTables(section: String) -> [MinitabProjectTable] {
            func value(_ number: Double?) -> Cell { number.map(Cell.number) ?? .missing }
            let summary = MinitabProjectTable(section: section, title: "Сводка модели",
                headers: ["События", "Испытания", "Девиансное R²", "Скорр. R²", "AIC", "AICc", "BIC"],
                rows: [[.number(fit.events), .number(fit.trials), value(fit.devianceRSquared),
                        value(fit.adjustedDevianceRSquared), .number(fit.aic), value(fit.aicc), .number(fit.bic)]])
            let coefficients = MinitabProjectTable(section: section, title: "Кодированные коэффициенты",
                headers: ["Член", "Коэффициент", "SE", "VIF"],
                rows: fit.coefficients.enumerated().map { index, row in
                    [.text(row.term), .number(row.estimate), .number(row.standardError),
                     value(fit.factorial?.vif[index])]
                })
            let deviance = MinitabProjectTable(section: section, title: "Анализ девианса",
                headers: ["Источник", "Степени свободы", "Девианс", "Средний девианс", "p"],
                rows: fit.factorial?.deviance.map {
                    [.text($0.name), .number(Double($0.df)), .number($0.deviance), value($0.mean), value($0.p)]
                } ?? [])
            return [summary, coefficients, deviance]
        }

        func validate() throws {
            try screeningEffects?.validate()
            guard let statistics = fit.factorial, (1...WorkbookReading.maxCells).contains(sourceRowCount),
                  statistics.diagnostics.count == fit.observations.count,
                  statistics.vif.count == fit.coefficients.count,
                  fit.observations.allSatisfy({ (1...sourceRowCount).contains($0.row) }),
                  Set(fit.observations.map(\.row)).count == fit.observations.count,
                  order.map({ $0.count == sourceRowCount }) ?? true else {
                throw SigmaError.invalid("Сохранённый двоичный факторный анализ повреждён.")
            }
        }
    }

    public struct Outcome: Sendable {
        public let result: Result
        public let matrix: [Column]

        public func covarianceColumns() throws -> [Column] {
            let covariance = try BinaryLogistic.uncodedCovariance(result.fit.model)
            return covariance.enumerated().map { index, values in
                let term = result.fit.coefficients[index].term
                return Column(id: "V\(index + 1)", name: term, kind: .numeric, values: values.map(Cell.number))
            }
        }
    }

    public static func fit(response: Column, trials: Column, factors: [Column], covariates: [Column] = [],
                           block: Column? = nil, center: Column? = nil, weight: Column? = nil, order: Column? = nil,
                           options: Options = Options(), cancellation: () throws -> Void = {}) throws -> Outcome {
        var options = options
        if options.responseSurface {
            options.model.binaryResponseSurface = true
            let categories = (options.model.screeningCategories ?? []).union(factors.filter { $0.kind == .text }.map(\.id))
            options.model.screeningCategories = categories
            let continuous = factors.filter { !categories.contains($0.id) }
            let containsBlocks = block.map { column in
                options.model.terms?.contains(RegressionTerm([column.id])) ?? true
            } ?? true
            guard (2...10).contains(factors.count), continuous.count >= 2, center == nil,
                  options.model.terms?.allSatisfy({ $0.predictorIDs.count <= 2 }) ?? true, containsBlocks else {
                throw SigmaError.invalid("Укажите от 2 до 10 факторов, не менее двух непрерывных, члены до второго порядка и выбранный блок в модели.")
            }
        }
        let screening = options.model.screeningCategories != nil
        if screening { options.model.screeningCategories?.formUnion(factors.filter { $0.kind == .text }.map(\.id)) }
        guard response.kind == .numeric, trials.kind == .numeric, options.selection == nil || (screening && options.start == nil),
              let interval = PredictionIntervalKind(rawValue: options.model.intervalType),
              options.hosmerGroups >= 2, options.iterations > 0,
              options.convergence.isFinite, options.convergence > 0,
              !options.eventName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw SigmaError.invalid("Проверьте числа событий и испытаний, число групп и параметры сходимости.")
        }
        var design = try FactorialAnalysis.prepare(response: response, factors: factors, covariates: covariates,
                                                   block: block, center: center, weight: weight, order: order,
                                                   additionalInputs: [trials], options: options.model, keepCandidates: options.selection != nil,
                                                   cancellation: cancellation)
        let selectionDesign = options.selection != nil ? design : nil
        if let selection = options.selection {
            options.model.terms = try BinaryScreeningSelection.choose(selection, design: design, trials: trials,
                                                                      options: options, cancellation: cancellation)
            design = try FactorialAnalysis.prepare(response: response, factors: factors, covariates: covariates,
                                                   block: block, center: center, weight: weight, order: order,
                                                   additionalInputs: [trials], options: options.model, cancellation: cancellation)
        }
        let general = options.model.generalFull
        let groupsTerms = general || options.responseSurface
        let indexedTerms = Dictionary(grouping: design.terms.indices, by: { design.terms[$0].predictors })
        var used: Set<[String]> = []
        let grouped = design.terms.enumerated().compactMap { index, term -> (name: String, columns: [Int], label: String)? in
            if groupsTerms || term.kind == .block {
                guard used.insert(term.predictors).inserted, let indices = indexedTerms[term.predictors] else { return nil }
                let name = term.kind == .block ? term.kind.title : term.predictors.compactMap { design.names[$0] }.joined(separator: " × ")
                return (name, indices.map { $0 + 1 }, term.kind == .block ? "" : term.label)
            }
            return (term.column.name, [index + 1], term.label)
        }
        let patternRoles = factors + covariates + [block, center].compactMap { $0 }
        let configured = options.model.terms.map { Set($0.flatMap(\.predictorIDs)) }
            ?? Set(patternRoles.filter { options.model.curvature || $0.id != center?.id }.map(\.id))
        let patterns = patternRoles.filter { configured.contains($0.id) }
        let controls = BinaryLogistic.FactorialControls(groups: grouped.map { ($0.name, $0.columns) }, patterns: patterns,
                                                        weight: design.weight, hosmerGroups: options.hosmerGroups,
                                                        sequential: options.sequential, interval: interval, iterations: options.iterations,
                                                        convergence: options.convergence, start: options.start)
        let fit = try BinaryLogistic.fit(response: design.response, trials: trials, predictors: design.predictors,
                                         explicitTerms: screening && design.terms.isEmpty ? [] : nil,
                                         confidence: options.model.confidence, link: options.link, factorial: controls,
                                         cancellation: cancellation)
        let effects: [FactorialAnalysis.Effect]
        if groupsTerms, let statistics = fit.factorial {
            effects = zip(grouped, statistics.deviance.dropFirst()).compactMap { term, row in
                guard !term.label.isEmpty, let p = row.p else { return nil }
                let z = term.columns.count == 1 ? fit.coefficients[term.columns[0]].z
                    : -Statistics.normalQuantile(max(p / 2, 1e-11))
                return FactorialAnalysis.Effect(term: term.name, label: term.label, value: z, statistic: z)
            }
        } else {
            effects = zip(design.terms, fit.coefficients.dropFirst()).compactMap { term, estimate -> FactorialAnalysis.Effect? in
                guard !term.label.isEmpty else { return nil }
                return FactorialAnalysis.Effect(term: estimate.term, label: term.label, value: 2 * estimate.estimate, statistic: estimate.z)
            }
        }
        let odds: [Odds]
        if options.responseSurface, let categories = options.model.screeningCategories {
            let continuous = try screeningOdds(design, fit: fit, factors: factors, covariates: covariates,
                categories: categories, increments: options.oddsIncrements, surface: true)
            let categorical = try generalOdds(design, fit: fit, covariates: [], increments: nil, categories: categories)
            odds = continuous + categorical
        } else if let categories = options.model.screeningCategories {
            odds = try screeningOdds(design, fit: fit, factors: factors, covariates: covariates,
                                    categories: categories, increments: options.oddsIncrements)
        } else {
            odds = general ? try generalOdds(design, fit: fit, covariates: covariates, increments: options.oddsIncrements)
                : Self.odds(design, fit: fit)
        }
        let rows = fit.observations.map(\.row)
        var means: [FactorialAnalysis.Mean]?
        if !options.model.meanTerms.isEmpty {
            let evaluate = try fit.model.predictionEvaluator(interval: interval)
            means = try design.marginalMeans(options.model.meanTerms, covariates: covariates, rows: rows, cancellation: cancellation) {
                let prediction = try evaluate($0.dropFirst().map(Cell.number))
                return (prediction.probability, prediction.standardError)
            }
        }
        let hasCategories = options.model.screeningCategories.map {
            !$0.isDisjoint(with: design.terms.flatMap(\.predictors))
        } ?? false
        var result = Result(fit: fit, eventName: options.eventName, trialsColumn: trials.name, factors: design.factors,
                            effects: effects, excludedTerms: design.excludedTerms, graphs: options.model.graphs,
                            residual: options.model.residual, pearson: options.pearson, sequential: options.sequential,
                            order: order?.numbers, sourceRowCount: response.values.count,
                            uncodedEquation: general || hasCategories ? nil : design.equation(fit.coefficients.map(\.estimate)), odds: odds,
                            generalFactors: general ? design.levelDescriptions : nil, means: means)
        result.screening = screening && !options.responseSurface ? true : nil
        result.responseSurface = options.responseSurface ? true : nil
        result.plackettBurman = options.plackettBurman ? true : nil
        result.selection = options.selection
        if screening {
            let graphs = options.model.graphs.intersection(FactorialAnalysis.Graph.effects)
            if !graphs.isEmpty, fit.observations.count > fit.coefficients.count {
                var candidates = selectionDesign?.terms ?? []
                if let order = options.allEffectTerms, options.selection == nil {
                    guard (1...2).contains(order) else { throw SigmaError.invalid("Для графиков эффектов укажите порядок 1 или 2.") }
                    var diagnostic = options.model
                    let categories = diagnostic.screeningCategories ?? []
                    let ids = factors.map(\.id)
                    let squares = order == 2 ? ids.filter { !categories.contains($0) }.map { RegressionTerm([$0, $0]) } : []
                    diagnostic.terms = try FactorialAnalysis.factorialTerms(ids, through: order) + squares
                    let full = try FactorialAnalysis.prepare(response: response, factors: factors, covariates: covariates, block: block,
                                                             center: center, weight: weight, order: nil, additionalInputs: [trials],
                                                             options: diagnostic, keepCandidates: true, cancellation: cancellation)
                    candidates = full.terms
                }
                let omitted = options.allEffectTerms == nil ? [] : candidates
                result.screeningEffects = try screeningEffects(result, design: design, candidates: omitted, response: response,
                                                                trials: trials, graphs: graphs, cancellation: cancellation)
            }
        }
        if let inputs = design.predictionInputs(rows: rows, covariates: covariates, general: general,
                screeningCategories: options.model.screeningCategories, binaryResponseSurface: options.responseSurface) {
            result.predictionModel = fit.model.usingFactorialDesign(inputs)
        }
        return Outcome(result: result, matrix: design.matrix(rows: rows))
    }

    private static func screeningEffects(_ result: Result, design: FactorialAnalysis.Prepared, candidates: [FactorialAnalysis.Term],
                                         response: Column, trials: Column, graphs: Set<FactorialAnalysis.Graph>,
                                         cancellation: () throws -> Void) throws -> ScreeningEffects? {
        var effects = result.effects.map { effect in
            var included = effect
            included.includedInModel = true
            return included
        }
        let included = Set(design.terms.map { $0.predictors.sorted() })
        let omitted = candidates.filter { !$0.label.isEmpty && !included.contains($0.predictors.sorted()) }
        if !omitted.isEmpty, let diagnostics = result.fit.factorial?.diagnostics,
           diagnostics.allSatisfy({ $0.internalWeight > 0 && $0.internalWeight.isFinite }) {
            let rows = result.fit.observations.map { $0.row - 1 }
            let roots = diagnostics.map { sqrt($0.internalWeight) }
            let columns = [Array(repeating: 1.0, count: rows.count)] + design.terms.map { term in
                rows.map { term.column.values[$0].number! }
            }
            let model = result.fit.model
            let residuals = rows.enumerated().map { index, row in
                let scaled = columns.indices.map { (columns[$0][index] - model.centers[$0]) / model.scales[$0] }
                let evaluation = model.link.evaluate(LinearRegression.dot(scaled, model.estimates))
                let events = response.values[row].number!
                let other = trials.values[row].number! - events
                let score = (events == 0 ? 0 : events * evaluation.eventScore)
                    - (other == 0 ? 0 : other * evaluation.otherScore)
                return score * (design.weight?.values[row].number ?? 1) / roots[index]
            }
            let projection = try ScreeningEffects.Projection(columns: columns, roots: roots, residuals: residuals,
                                                              cancellation: cancellation)
            for term in omitted {
                try cancellation()
                let candidate = rows.compactMap { term.column.values[$0].number }
                guard candidate.count == rows.count, let effect = projection.effect(of: candidate) else { continue }
                effects.append(.init(term: term.column.name, label: term.label, value: effect.value,
                                     statistic: effect.statistic, includedInModel: false))
            }
        }
        guard !effects.isEmpty else { return nil }
        let alpha = ScreeningEffects.significance(confidence: result.fit.model.confidence, selection: result.selection)
        return .init(graphs: graphs, factors: design.factors.map(\.name), effects: effects, alpha: alpha, margin: result.margin)
    }

    private static func generalOdds(_ design: FactorialAnalysis.Prepared, fit: BinaryLogistic.Result,
                                    covariates: [Column], increments: [Double]?, categories: Set<String>? = nil) throws -> [Odds] {
        let steps = increments ?? Array(repeating: 1, count: covariates.count)
        guard steps.count == covariates.count, steps.allSatisfy({ $0.isFinite && $0 != 0 }) else {
            throw SigmaError.invalid("Укажите один конечный ненулевой шаг для каждой ковариаты.")
        }
        guard fit.model.link == .logit else { return [] }
        let crossed = Set(design.terms.filter { $0.predictors.count > 1 }.flatMap(\.predictors))
        let main = Dictionary(grouping: design.terms.indices.filter { index in
            let term = design.terms[index]
            return term.kind != .block && term.predictors.count == 1 && !crossed.contains(term.predictors[0])
        }, by: { design.terms[$0].predictors[0] })
        guard !main.isEmpty else { return [] }
        let covariance = try BinaryLogistic.uncodedCovariance(fit.model)
        let interval = fit.model.intervalKind
        let z = interval.criticalValue(fit.model.confidence)
        func row(_ name: String, _ unit: String, logRatio: Double, variance: Double) -> Odds {
            let margin = z * sqrt(max(0, variance))
            func ratio(_ value: Double) -> Double? {
                let estimate = exp(value)
                return estimate.isFinite && estimate > 0 ? estimate : nil
            }
            return Odds(name: name, unit: unit, ratio: ratio(logRatio),
                        lower: interval.includesLower ? ratio(logRatio - margin) : nil,
                        upper: interval.includesUpper ? ratio(logRatio + margin) : nil)
        }
        let continuous = zip(covariates, steps).compactMap { column, step -> Odds? in
            guard let indices = main[column.id], indices.count == 1 else { return nil }
            let index = indices[0] + 1
            return row(column.name, step.formatted(), logRatio: fit.coefficients[index].estimate * step,
                       variance: covariance[index][index] * step * step)
        }
        let categorical = design.levels.flatMap { id, levels -> [Odds] in
            guard categories?.contains(id) ?? true, let indices = main[id], indices.count == levels.count - 1 else { return [] }
            let columns = indices.map { $0 + 1 }
            let estimates = columns.map { fit.coefficients[$0].estimate }
            let effects = estimates + [-estimates.reduce(0, +)]
            let withLast = columns.map { i in -columns.reduce(0.0) { $0 + covariance[i][$1] } }
            let variances = columns.map { covariance[$0][$0] } + [-withLast.reduce(0, +)]
            return columns.indices.flatMap { base in
                ((base + 1)..<levels.count).map { level in
                    let cross = level == columns.count ? withLast[base] : covariance[columns[base]][columns[level]]
                    return row(design.names[id] ?? id, "\(levels[level].text) / \(levels[base].text)",
                               logRatio: effects[level] - effects[base], variance: variances[level] + variances[base] - 2 * cross)
                }
            }
        }
        return continuous + categorical
    }

    private static func screeningOdds(_ design: FactorialAnalysis.Prepared, fit: BinaryLogistic.Result,
                                      factors: [Column], covariates: [Column], categories: Set<String>,
                                      increments: [Double]?, surface: Bool = false) throws -> [Odds] {
        let continuous = factors.filter { !categories.contains($0.id) } + covariates
        let levels = Dictionary(uniqueKeysWithValues: design.levels)
        func halfRange(_ id: String) -> Double {
            guard let values = levels[id], values.count == 2, let low = values[0].number, let high = values[1].number else { return 1 }
            return high / 2 - low / 2
        }
        let steps = increments ?? continuous.map { surface ? abs(halfRange($0.id)) : 1 }
        guard steps.count == continuous.count, steps.allSatisfy({ $0.isFinite && $0 != 0 }) else {
            throw SigmaError.invalid("Укажите конечный ненулевой шаг для каждого непрерывного фактора и ковариаты.")
        }
        guard fit.model.link == .logit else { return [] }
        let byID = Dictionary(uniqueKeysWithValues: zip(continuous.map(\.id), steps))
        let crossed = Set(design.terms.filter { $0.predictors.count > 1 }.flatMap(\.predictors))
        let interval = fit.model.intervalKind
        let critical = interval.criticalValue(fit.model.confidence)
        return zip(design.terms, fit.coefficients.dropFirst()).compactMap { term, coefficient in
            guard term.kind != .block, term.predictors.count == 1, let id = term.predictors.first else { return nil }
            if crossed.contains(id) {
                guard surface, let step = byID[id] else { return nil }
                return Odds(name: coefficient.term, unit: step.formatted(), ratio: nil, lower: nil, upper: nil)
            }
            let unit: String, delta: Double
            if !surface, categories.contains(id), let pair = levels[id] {
                unit = "\(pair[1].text) / \(pair[0].text)"
                delta = 2
            } else if let step = byID[id] {
                unit = step.formatted()
                delta = step / halfRange(id)
            } else { return nil }
            func ratio(_ logRatio: Double) -> Double? {
                let value = exp(logRatio)
                return value.isFinite && value > 0 ? value : nil
            }
            let estimate = delta * coefficient.estimate
            let margin = abs(delta) * coefficient.standardError * critical
            return Odds(name: coefficient.term, unit: unit, ratio: ratio(estimate),
                        lower: interval.includesLower ? ratio(estimate - margin) : nil,
                        upper: interval.includesUpper ? ratio(estimate + margin) : nil)
        }
    }

    private static func odds(_ design: FactorialAnalysis.Prepared, fit: BinaryLogistic.Result) -> [Odds] {
        guard fit.model.link == .logit else { return [] }
        let factors = Dictionary(uniqueKeysWithValues: design.levels)
        let crossed = Set(design.terms.filter { $0.predictors.count > 1 }.flatMap(\.predictors))
        return zip(design.terms, fit.coefficients.dropFirst()).compactMap { term, coefficient in
            guard term.predictors.count == 1, let levels = factors[term.predictors[0]] else { return nil }
            let difference: Double, unit: String
            if let low = levels[0].number, let high = levels[1].number {
                difference = 1
                unit = (high / 2 - low / 2).formatted()
            } else {
                difference = 2
                unit = "\(levels[1].text) / \(levels[0].text)"
            }
            func ratio(_ value: Double) -> Double? {
                let result = exp(value * difference)
                return result.isFinite && result > 0 ? result : nil
            }
            let show = !crossed.contains(term.predictors[0])
            return Odds(name: coefficient.term, unit: unit, ratio: show ? ratio(coefficient.estimate) : nil,
                        lower: show && fit.model.intervalKind.includesLower ? ratio(coefficient.interval.lower) : nil,
                        upper: show && fit.model.intervalKind.includesUpper ? ratio(coefficient.interval.upper) : nil)
        }
    }
}
