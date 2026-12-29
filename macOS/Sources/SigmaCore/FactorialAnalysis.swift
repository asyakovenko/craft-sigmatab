import Foundation

public enum FactorialAnalysis {
    public static let title = "Анализ факторного плана"
    public static let generalTitle = "Анализ общего полного факторного плана"

    public static func isExportTable(_ table: MinitabProjectTable) -> Bool {
        table.section == title || table.section == generalTitle
    }

    public struct Layout: Codable, Equatable, Sendable {
        public let factors: [String]
        public var block: String?
        public var center: String?
        public var runOrder: String?
        public internal(set) var coded: Bool
        public var levels: [String: [Cell]]
        public var isGeneralFull: Bool? = nil
        public var standardOrder: String? = nil
        public var plackettBurmanRuns: Int? = nil
        public var splitPlot: SplitPlotDesign.Layout? = nil
        public var assistantObjective: AssistantDOEPlan.Objective? = nil
    }

    public enum Graph: String, CaseIterable, Codable, Sendable {
        case pareto = "GPARETO", normal = "GEFFECTS", halfNormal = "GHALF"
        case histogram = "GHISTOGRAM", normalResidual = "GNORMAL", fittedResidual = "GFITS", orderResidual = "GORDER"

        public var title: String {
            switch self {
            case .pareto: "Диаграмма Парето эффектов"
            case .normal: "Нормальный график эффектов"
            case .halfNormal: "Полунормальный график эффектов"
            case .histogram: "Гистограмма остатков"
            case .normalResidual: "Нормальный график остатков"
            case .fittedResidual: "Остатки по предсказанным значениям"
            case .orderResidual: "Остатки по порядку опытов"
            }
        }

        public static let effects: Set<Self> = [.pareto, .normal, .halfNormal]
        public static let residuals: Set<Self> = [.histogram, .normalResidual, .fittedResidual, .orderResidual]
    }

    public enum Residual: Int, CaseIterable, Codable, Sendable {
        case raw = 1, standardized, deleted

        public var title: String {
            switch self {
            case .raw: "Остатки"
            case .standardized: "Стандартизованные остатки"
            case .deleted: "Стьюдентизированные остатки"
            }
        }
    }

    public enum Output: String, CaseIterable, Sendable {
        case fits = "FITS", residuals = "RESIDUALS", standardized = "SRESIDUALS", deleted = "TRESIDUALS"
        case leverage = "HI", cook = "COOK", differenceFits = "DFITS", effects = "EFFECTS", coefficients = "COEFFICIENTS"
        case means = "SMEANS"
        case logResponse = "LNRESP", fittedDeviation = "BFITS", ratioResidual = "RRESIDUALS", ratioEffect = "REFFECTS"

        public var isVariabilityOnly: Bool {
            switch self {
            case .logResponse, .fittedDeviation, .ratioResidual, .ratioEffect: true
            default: false
            }
        }

        public var title: String {
            switch self {
            case .fits: "Предсказанные значения"
            case .residuals: "Остатки"
            case .standardized: "Стандартизованные остатки"
            case .deleted: "Стьюдентизированные остатки"
            case .leverage: "Рычаги"
            case .cook: "Расстояния Кука"
            case .differenceFits: "DFITS"
            case .effects: "Эффекты"
            case .coefficients: "Коэффициенты"
            case .means: "Скорректированные средние"
            case .logResponse: "Логарифмы стандартных отклонений"
            case .fittedDeviation: "Предсказанные стандартные отклонения"
            case .ratioResidual: "Относительные остатки"
            case .ratioEffect: "Относительные эффекты"
            }
        }
    }

    public enum VariabilityMethod: String, CaseIterable, Sendable {
        case leastSquares = "Взвешенные наименьшие квадраты"
        case maximumLikelihood = "Максимальное правдоподобие"
    }

    public struct Options: Sendable {
        public var confidence = 0.95
        public var tolerance = 1e-12
        public var intervalType = 0
        public var coded = false
        public var levels: [String: [Cell]] = [:]
        public var terms: [RegressionTerm]?
        public var meanTerms: [RegressionTerm] = []
        public var graphs: Set<Graph> = [.pareto]
        public var residual = Residual.raw
        public var curvature = true
        public var generalFull = false
        public var screeningCategories: Set<String>?
        var binaryResponseSurface = false
        var binarySurfaceCategoryCodes: Set<String> = []
        var regressionInterval = PredictionIntervalKind.twoSided
        public init() {}
    }

    public struct Factor: Codable, Equatable, Sendable {
        public let name: String
        public let low: Cell
        public let high: Cell
    }

    public struct Effect: Codable, Equatable, Identifiable, Sendable {
        public let term: String
        public let label: String
        public let value: Double
        public let statistic: Double?
        public var includedInModel: Bool? = nil
        public var id: String { label }
    }

    public struct EquationTerm: Codable, Equatable, Sendable {
        public let name: String
        public let estimate: Double
    }

    public struct FactorLevels: Codable, Equatable, Sendable {
        public let name: String
        public let levels: [Cell]
    }

    public struct Mean: Codable, Equatable, Sendable {
        public let term: String
        public let levels: [Cell]
        public let value: Double
        public let standardError: Double?
    }

    public struct Result: Codable, Equatable, Sendable {
        public internal(set) var fit: LinearRegressionResult
        public let anova: [RegressionANOVARow]
        public let factors: [Factor]
        public let effects: [Effect]
        public let excludedTerms: [String]
        public let margin: Double?
        public let pseudoSE: Double?
        public let graphs: Set<Graph>
        public let residual: Residual
        public let order: [Double?]?
        public let intervalType: Int
        public let sourceRowCount: Int
        public let uncodedEquation: [EquationTerm]?
        public var generalFactors: [FactorLevels]? = nil
        public var means: [Mean]? = nil
        public internal(set) var predictionModel: LinearRegressionModel? = nil
        struct ZeroDeviationRow: Codable, Equatable, Sendable {
            let logFit: Double
            let leverage: Double
        }

        var zeroDeviationRows: [Int: ZeroDeviationRow]? = nil
        var variabilityFixedCount: Int? = nil

        public var usesMaximumLikelihood: Bool { fit.model.variabilityUsesMLE == true }
        public var isVariabilityAnalysis: Bool { fit.model.variabilityCountsColumnID != nil }

        public var title: String {
            if isVariabilityAnalysis { return "Анализ вариации факторного плана" }
            return generalFactors == nil ? FactorialAnalysis.title : FactorialAnalysis.generalTitle
        }
        var inputs: [String] { [fit.model.response] + (generalFactors?.map(\.name) ?? factors.map(\.name)) }

        public func residual(_ row: RegressionObservation, as type: Residual) -> Double? {
            switch type {
            case .raw: return row.residual
            case .standardized: return row.standardizedResidual
            case .deleted:
                guard !usesMaximumLikelihood, let value = row.standardizedResidual, fit.errorDF > 1 else { return nil }
                let df = Double(fit.errorDF), denominator = df - value * value
                guard denominator > 0 else { return nil }
                let adjusted = value * sqrt((df - 1) / denominator)
                return adjusted.isFinite ? adjusted : nil
            }
        }

        public func values(for output: Output) -> [Cell] {
            switch output {
            case .effects: return effects.map { .number($0.value) }
            case .ratioEffect: return effects.map { exp($0.value) }.map { $0.isFinite ? .number($0) : .missing }
            case .coefficients: return fit.coefficients.map { .number($0.estimate) }
            case .means: return means?.map { .number($0.value) } ?? []
            default:
                var values = Array(repeating: Cell.missing, count: sourceRowCount)
                for row in fit.observations {
                    let value: Double?
                    switch output {
                    case .fits: value = row.fitted
                    case .logResponse: value = row.fitted + row.residual
                    case .fittedDeviation: value = exp(row.fitted)
                    case .ratioResidual: value = exp(row.residual)
                    case .residuals: value = row.residual
                    case .standardized: value = row.standardizedResidual
                    case .deleted: value = residual(row, as: .deleted)
                    case .leverage: value = row.leverage
                    case .cook: value = row.cooksDistance
                    case .differenceFits:
                        value = row.leverage < 1 ? residual(row, as: .deleted).map { $0 * sqrt(row.leverage / (1 - row.leverage)) } : nil
                    default: value = nil
                    }
                    if let value, value.isFinite { values[row.row - 1] = .number(value) }
                }
                for (row, observation) in zeroDeviationRows ?? [:] {
                    switch output {
                    case .fits: values[row - 1] = .number(observation.logFit)
                    case .fittedDeviation: values[row - 1] = .number(exp(observation.logFit))
                    case .ratioResidual: values[row - 1] = .number(0)
                    case .leverage: values[row - 1] = .number(observation.leverage)
                    default: break
                    }
                }
                return values
            }
        }

        public func limits(_ coefficient: RegressionCoefficient) throws -> (lower: Double?, upper: Double?) {
            guard usesMaximumLikelihood || fit.errorDF > 0 else { return (nil, nil) }
            if intervalType == 0 { return (coefficient.lower, coefficient.upper) }
            let tail = 1 - fit.model.confidence
            let critical = usesMaximumLikelihood ? -Statistics.normalQuantile(tail)
                : try StudentT.inverseSurvival(tail, df: Double(fit.errorDF))
            let margin = critical * coefficient.standardError
            return intervalType < 0 ? (coefficient.estimate - margin, nil) : (nil, coefficient.estimate + margin)
        }

        public func report(in sheet: Worksheet) -> AnalysisRun {
            var report = AnalysisRun(title: title, worksheet: sheet.name, worksheetID: sheet.id,
                                     worksheetRevision: sheet.dataRevision, inputs: inputs, metrics: [], factorialAnalysis: self)
            if let layout = sheet.factorialLayout {
                let dependencies = [fit.model.responseColumnID, layout.block, layout.center, layout.runOrder,
                                    fit.model.variabilityCountsColumnID].compactMap { $0 }.filter { !$0.isEmpty }
                report.minitabSourceColumns = dependencies + layout.factors + (predictionModel?.predictors.map(\.id) ?? [])
            }
            return report
        }

        var exportTables: [MinitabProjectTable] {
            func number(_ value: Double?) -> Cell { value.map(Cell.number) ?? .missing }
            let effect = Dictionary(effects.map { ($0.term, $0.value) }, uniquingKeysWith: { first, _ in first })
            var tables = [
                MinitabProjectTable(section: title, title: "Сводка модели",
                                    headers: ["S", "R², %", "Скорр. R², %", "ПСО Лента", "Граница Парето"],
                                    rows: [[number(fit.errorDF > 0 ? fit.s : nil), .number(100 * fit.rSquared),
                                            number(fit.errorDF > 0 ? 100 * fit.adjustedRSquared : nil),
                                            number(pseudoSE), number(margin)]]),
                MinitabProjectTable(section: title, title: "Коэффициенты и эффекты",
                                    headers: ["Член", "Эффект", "Коэффициент", "SE", usesMaximumLikelihood ? "Z" : "t", "p"],
                                    rows: fit.coefficients.map { item in
                                        [.text(item.term), number(effect[item.term]), .number(item.estimate),
                                         number(usesMaximumLikelihood || fit.errorDF > 0 ? item.standardError : nil), number(item.t), number(item.p)]
                                    }),
                MinitabProjectTable(section: title, title: "ANOVA",
                                    headers: ["Источник", "DF", "Сумма квадратов", "Средний квадрат", "F", "p"],
                                    rows: anova.map { row in
                                        [.text(row.source), .number(Double(row.df)), .number(row.sumSquares),
                                         number(row.meanSquare), number(row.f), number(row.p)]
                                    })
            ]
            if usesMaximumLikelihood {
                tables.removeLast()
                tables.removeFirst()
            }
            if let means, !means.isEmpty {
                tables.append(.init(section: title, title: "Подогнанные средние",
                                    headers: ["Член", "Уровни", "Среднее", "SE"], rows: means.map {
                    [.text($0.term), .text($0.levels.map(\.text).joined(separator: " × ")), .number($0.value), number($0.standardError)]
                }))
            }
            return tables
        }

        func validate() throws {
            let zeros = zeroDeviationRows ?? [:]
            let rows = Set(fit.observations.map(\.row))
            guard sourceRowCount > 0, sourceRowCount <= WorkbookReading.maxCells,
                  !fit.observations.isEmpty, (0...fit.observations.count + zeros.count).contains(fit.errorDF),
                  zeros.allSatisfy({ (1...sourceRowCount).contains($0.key) && $0.value.logFit.isFinite
                      && exp($0.value.logFit).isFinite && (0...1).contains($0.value.leverage) }),
                  zeros.isEmpty || usesMaximumLikelihood,
                  rows.isDisjoint(with: zeros.keys),
                  fit.observations.allSatisfy({ (1...sourceRowCount).contains($0.row) }),
                  rows.count == fit.observations.count,
                  (-1...1).contains(intervalType), order.map({ $0.count == sourceRowCount }) ?? true,
                  effects.allSatisfy({ $0.value.isFinite && ($0.statistic?.isFinite ?? true) }),
                  margin.map({ $0.isFinite && $0 >= 0 }) ?? true else {
                throw SigmaError.invalid("Сохранённый отчёт факторного анализа повреждён.")
            }
        }
    }

    public struct Outcome: Sendable {
        public let result: Result
        public let matrix: [Column]
    }

    enum Kind: Hashable {
        case covariate, block, curvature, effect(Int)

        var title: String {
            switch self {
            case .covariate: "Ковариаты"
            case .block: "Блоки"
            case .curvature: "Кривизна"
            case .effect(1): "Линейные эффекты"
            case .effect(2): "Парные взаимодействия"
            case .effect(let order): "Взаимодействия порядка \(order)"
            }
        }
    }

    struct Term {
        var column: Column
        var kind: Kind
        var label: String
        var predictors: [String]
        var contrast: [Int]? = nil
    }

    struct PredictionProjection: Codable, Equatable, Sendable {
        let width: Int
        let columns: [Int?]
        var curvatureIndex: Int? = nil

        func validate(layoutWidth: Int, fittedWidth: Int) -> Bool {
            width == layoutWidth && columns.count == fittedWidth &&
                (curvatureIndex.map { columns.indices.contains($0) && columns[$0] == nil } ?? true) &&
                columns.compactMap { $0 }.allSatisfy { (0..<width).contains($0) }
        }

        func project(_ row: [Double], center: Bool = false) -> [Double] {
            columns.enumerated().map { index, column in
                column.map { row[$0] } ?? (center && index == curvatureIndex ? 1 : 0)
            }
        }
    }

    struct PredictionInputs {
        let predictors: [RegressionPredictor]
        let terms: [RegressionTerm]
        let coding: [String: LinearRegressionModel.InputCoding]
        let covariateMeans: [String: Double]
        let projection: PredictionProjection?
    }

    struct Prepared {
        let response: Column
        let weight: Column?
        let terms: [Term]
        let factors: [Factor]
        let excludedTerms: [String]
        let levels: [(String, [Cell])]
        let names: [String: String]
        var predictors: [Column] { terms.map(\.column) }
        var levelDescriptions: [FactorLevels] {
            levels.map { FactorLevels(name: names[$0.0] ?? $0.0, levels: $0.1) }
        }

        func predictionInputs(rows: [Int], covariates: [Column], general: Bool,
                              screeningCategories: Set<String>? = nil, binaryResponseSurface: Bool = false) -> PredictionInputs? {
            // A prediction averaged over blocks uses zero for each centered block contrast.
            let used = Set(terms.filter { $0.kind != .block && $0.kind != .curvature }.flatMap(\.predictors))
            var inputs: [RegressionPredictor] = []
            var coding: [String: LinearRegressionModel.InputCoding] = [:]
            for (id, levels) in levels where used.contains(id) {
                let name = names[id] ?? id
                if general || (binaryResponseSurface && screeningCategories?.contains(id) == true) {
                    inputs.append(.init(id: id, name: name, levels: levels, coding: .effects, nested: nil))
                } else if screeningCategories?.contains(id) != true,
                          levels.count == 2, let low = levels[0].number, let high = levels[1].number {
                    guard let transform = LinearRegressionModel.InputCoding(low: low, high: high) else { return nil }
                    coding[id] = transform
                    inputs.append(.init(id: id, name: name, levels: [], coding: nil, nested: nil))
                } else {
                    inputs.append(.init(id: id, name: name, levels: Array(levels.reversed()), coding: .effects, nested: nil))
                }
            }
            var averages: [String: Double] = [:]
            for column in covariates where used.contains(column.id) {
                guard let mean = try? Statistics.center(rows.compactMap({ column.values[$0 - 1].number })) else { return nil }
                averages[column.id] = mean
                inputs.append(.init(id: column.id, name: column.name, levels: [], coding: nil, nested: nil))
            }
            guard Set(inputs.map(\.id)) == used else { return nil }

            let widths = Dictionary(uniqueKeysWithValues: inputs.map { ($0.id, $0.width) })
            var starts: [[String]: Int] = [:]
            var groups: [RegressionTerm] = []
            var next = 1
            var fittedColumns: [Int?] = [0]
            for term in terms {
                guard term.kind != .block && term.kind != .curvature else {
                    fittedColumns.append(nil)
                    continue
                }
                let shape = term.predictors.compactMap { widths[$0] }
                guard shape.count == term.predictors.count else { return nil }
                if starts[term.predictors] == nil {
                    starts[term.predictors] = next
                    groups.append(RegressionTerm(term.predictors))
                    next += shape.reduce(1, *)
                }
                let offset = zip(shape, term.contrast ?? []).reduce(0) { $0 * $1.0 + $1.1 }
                fittedColumns.append(starts[term.predictors]! + offset)
            }
            let projection = next == fittedColumns.count && fittedColumns.enumerated().allSatisfy { $0.offset == $0.element }
                ? nil : PredictionProjection(width: next, columns: fittedColumns,
                                             curvatureIndex: terms.firstIndex { $0.kind == .curvature }.map { $0 + 1 })
            return PredictionInputs(predictors: inputs, terms: groups, coding: coding, covariateMeans: averages,
                                    projection: projection)
        }

        func equation(_ estimates: [Double]) -> [EquationTerm]? {
            FactorialAnalysis.uncodedEquation(terms: terms, estimates: estimates, factorLevels: levels, named: names)
        }

        func matrix(rows: [Int]) -> [Column] {
            let intercept = Column(id: "Intercept", name: "Константа", kind: .numeric,
                                   values: Array(repeating: .number(1), count: rows.count))
            return [intercept] + predictors.map { source in
                var column = source
                column.values = rows.map { source.values[$0 - 1] }
                return column
            }
        }

        func marginalMeans(_ requested: [RegressionTerm], covariates: [Column], rows: [Int],
                           cancellation: () throws -> Void,
                           estimate: ([Double]) throws -> (Double, Double?)) throws -> [Mean]? {
            guard !requested.isEmpty else { return nil }
            let factorLevels = Dictionary(uniqueKeysWithValues: levels)
            let effects = Set(terms.filter {
                if case .effect = $0.kind { return true }
                return false
            }.map(\.predictors))
            let canonicalTerms = requested.map { term in
                levels.map(\.0).filter { term.predictorIDs.contains($0) }
            }
            guard Set(canonicalTerms).count == requested.count,
                  zip(canonicalTerms, requested).allSatisfy({ ids, term in
                      ids.count == term.predictorIDs.count && effects.contains(ids)
                  }) else {
                throw SigmaError.invalid("Для средних укажите неповторяющиеся факторные члены модели.")
            }
            let included = Set(terms.flatMap(\.predictors))
            let covariateMeans = try Dictionary(uniqueKeysWithValues: covariates.filter { included.contains($0.id) }.map { column in
                (column.id, try Statistics.center(rows.compactMap { column.values[$0 - 1].number }))
            })
            var result: [Mean] = []
            let limit = WorkbookReading.maxCells / (terms.count + 1)
            for ids in canonicalTerms {
                let selected = ids.map { factorLevels[$0]! }
                let name = ids.map { names[$0] ?? $0 }.joined(separator: " × ")
                var strides = [1]
                for values in selected {
                    guard values.count <= (limit - result.count) / strides.last! else { throw Statistics.rangeError }
                    strides.append(strides.last! * values.count)
                }
                for row in 0..<strides.last! {
                    if row.isMultiple(of: 256) { try cancellation() }
                    let positions = selected.indices.map { row / strides[$0] % selected[$0].count }
                    let fixed = Dictionary(uniqueKeysWithValues: zip(ids, positions))
                    let design = [1.0] + terms.map { term in
                        if term.kind == .block || term.kind == .curvature { return 0.0 }
                        // A factor averaged over equally weighted levels has a zero mean contrast.
                        return term.predictors.enumerated().reduce(1.0) { product, component in
                            let (index, id) = component
                            if let mean = covariateMeans[id] { return product * mean }
                            guard let position = fixed[id], let values = factorLevels[id] else { return 0 }
                            if let contrast = term.contrast {
                                return product * (position == contrast[index] ? 1 : position == values.count - 1 ? -1 : 0)
                            }
                            return position == 0 ? -product : product
                        }
                    }
                    let (value, standardError) = try estimate(design)
                    result.append(Mean(term: name, levels: zip(selected, positions).map { $0[$1] },
                                       value: value, standardError: standardError))
                }
            }
            return result
        }
    }

    public static func factorialTerms(_ ids: [String], through order: Int) throws -> [RegressionTerm] {
        guard (1...ids.count).contains(order) else {
            throw SigmaError.invalid("Порядок модели должен быть от 1 до числа факторов.")
        }
        var terms: [RegressionTerm] = []
        func append(_ start: Int, _ remaining: Int, _ prefix: [String]) throws {
            if remaining == 0 {
                guard terms.count < 2_000 else { throw Statistics.rangeError }
                terms.append(RegressionTerm(prefix))
                return
            }
            for index in start...(ids.count - remaining) { try append(index + 1, remaining - 1, prefix + [ids[index]]) }
        }
        for size in 1...order { try append(0, size, []) }
        return terms
    }

    static func prepare(response: Column, factors: [Column], covariates: [Column], block: Column?,
                        center: Column?, weight: Column?, order: Column?, additionalInputs: [Column] = [],
                        options: Options, keepCandidates: Bool = false,
                        cancellation: () throws -> Void) throws -> Prepared {
        let roles = [response] + factors + covariates + [block, center, weight].compactMap { $0 } + additionalInputs
        let n = response.values.count
        let screening = options.screeningCategories != nil
        let categories = (options.screeningCategories ?? []).union(factors.filter { $0.kind == .text }.map(\.id))
        func usesContrasts(_ id: String) -> Bool {
            options.generalFull || (options.binaryResponseSurface && categories.contains(id))
        }
        let maxFactors = screening ? 48 : options.generalFull ? 15 : 50
        guard n >= 2, response.kind != .text, (2...maxFactors).contains(factors.count), covariates.count <= 50,
              Set(roles.map(\.id)).count == roles.count, roles.allSatisfy({ $0.values.count == n }),
              (order.map { $0.values.count == n && $0.kind != .text } ?? true), covariates.allSatisfy({ $0.kind != .text }),
              (0..<1).contains(options.tolerance), options.tolerance.isFinite, options.confidence > 0, options.confidence < 1,
              (-1...1).contains(options.intervalType), (weight.map { $0.kind == .numeric } ?? true) else {
            throw SigmaError.invalid("Проверьте отклик, роли столбцов, уровень доверия и допуск.")
        }
        if options.generalFull && center != nil {
            throw SigmaError.invalid("Общий полный факторный план использует категориальные уровни без отдельного столбца кривизны.")
        }
        if let center {
            guard center.kind == .numeric, center.values.allSatisfy({ $0 == .missing || $0 == .number(0) || $0 == .number(1) }) else {
                throw SigmaError.invalid("Столбец центральных точек должен содержать 0 для центра и 1 для факторной точки.")
            }
        }
        if let weight, weight.values.contains(where: { cell in
            cell != .missing && !(cell.number.map { $0.isFinite && $0 >= 0 } ?? false)
        }) {
            throw SigmaError.invalid("Веса должны быть конечными и неотрицательными.")
        }
        let complete = (0..<n).filter { i in roles.allSatisfy { $0.values[i] != .missing } }
        let used = complete.filter { (weight?.values[$0].number ?? 1) > 0 }
        guard used.count >= 2 else { throw SigmaError.invalid("В модели осталось меньше двух полных наблюдений.") }
        let isCenter: (Int) -> Bool = { center?.values[$0] == .number(0) }
        let factorIDs = factors.map(\.id), coIDs = covariates.map(\.id)
        let allowedLevels = Set(factorIDs)
        guard options.levels.keys.allSatisfy(allowedLevels.contains) else {
            throw SigmaError.invalid("Дополнительные уровни задаются только для факторов.")
        }
        let natural = try factors.map { column -> [Cell] in
            let observed = Set(used.filter { !isCenter($0) }.map { column.values[$0] })
            let ordered = column.levelOrder?.filter(observed.contains)
            if usesContrasts(column.id) {
                let levels = options.levels[column.id] ?? (ordered?.count == observed.count ? ordered! : observed.sorted(by: Cell.levelPrecedes))
                guard (2...100).contains(levels.count), Set(levels).count == levels.count,
                      levels.allSatisfy({ cell in
                          if case .text(let value) = cell { return !value.isEmpty && levels.first?.number == nil }
                          return levels.first?.number != nil && cell.number?.isFinite == true
                      }) else {
                    throw SigmaError.invalid("Укажите от 2 до 100 разных уровней одного типа для «\(column.name)».")
                }
                return levels
            }
            let continuous = screening && !categories.contains(column.id)
            let observedOrder = observed.sorted(by: Cell.levelPrecedes)
            let fallback: [Cell]
            if options.coded && column.kind != .text && (!screening || continuous) {
                fallback = [.number(-1), .number(1)]
            } else if continuous {
                fallback = [observedOrder.first, observedOrder.last].compactMap { $0 }
            } else {
                fallback = ordered?.count == 2 ? ordered! : observedOrder
            }
            let levels = options.levels[column.id] ?? fallback
            let numeric = column.kind != .text && MinitabFactorialDesignFormat.valid(levels, isText: false)
            let labelled = (column.kind == .text || options.coded) && MinitabFactorialDesignFormat.valid(levels, isText: true)
            guard levels.count == 2, numeric || labelled else {
                throw SigmaError.invalid("Для «\(column.name)» укажите два уровня.")
            }
            return levels
        }
        let usedSet = Set(used)
        let codedValues = try factors.enumerated().map { (index, column) in
            if screening && !categories.contains(column.id) {
                guard let low = natural[index][0].number, let high = natural[index][1].number,
                      let coding = LinearRegressionModel.InputCoding(low: low, high: high) else { throw Statistics.rangeError }
                return try (0..<n).map { row -> Cell in
                    guard usedSet.contains(row) else { return .missing }
                    return options.coded ? column.values[row] : try coding.encode(column.values[row])
                }
            }
            let levels: [Cell]
            if options.binarySurfaceCategoryCodes.contains(column.id) {
                levels = natural[index].indices.map { .number(Double($0 + 1)) }
            } else if options.coded && column.kind != .text && (!screening || Set(column.values.filter { $0 != .missing }).isSubset(of: [.number(-1), .number(1)])) {
                levels = options.generalFull ? (1...natural[index].count).map { .number(Double($0)) } : [.number(-1), .number(1)]
            } else {
                levels = natural[index]
            }
            let transform: LinearRegressionModel.InputCoding?
            if !usesContrasts(column.id), let low = natural[index][0].number, let high = natural[index][1].number {
                transform = .init(low: low, high: high)
            } else {
                transform = nil
            }
            let position = Dictionary(uniqueKeysWithValues: levels.enumerated().map { ($0.element, $0.offset) })
            return try (0..<n).map { row -> Cell in
                guard usedSet.contains(row) else { return .missing }
                if transform != nil, isCenter(row) { return .number(0) }
                let value = column.values[row]
                if let level = position[value] {
                    return .number(usesContrasts(column.id) ? Double(level) : level == 0 ? -1 : 1)
                }
                if let transform, let number = value.number, number.isFinite {
                    return options.coded ? value : try transform.encode(value)
                }
                throw SigmaError.invalid("Строка \(row + 1) содержит неизвестный уровень фактора «\(column.name)».")
            }
        }
        let named = Dictionary(uniqueKeysWithValues: roles.map { ($0.id, $0.name) })
        let defaultTerms = (coIDs + [block?.id].compactMap { $0 } + factorIDs
            + (options.curvature ? [center?.id].compactMap { $0 } : [])).map { RegressionTerm([$0]) }
        let selected = options.terms ?? defaultTerms
        let orderIDs = Dictionary(uniqueKeysWithValues: (coIDs + [block?.id, center?.id].compactMap { $0 } + factorIDs).enumerated().map { ($1, $0) })
        var normalized: [[String]] = []
        for term in selected {
            let ids = term.predictorIDs
            let discrete = ids.filter { screening ? categories.contains($0) : allowedLevels.contains($0) }
            guard !ids.isEmpty, ids.allSatisfy({ orderIDs[$0] != nil }),
                  ids.count == 1 || !ids.contains(where: { $0 == block?.id || $0 == center?.id }),
                  Set(discrete).count == discrete.count else {
                throw SigmaError.invalid(screening ? "Квадраты допустимы для непрерывных предикторов."
                    : "Взаимодействия могут включать факторы и ковариаты без повторов факторов.")
            }
            normalized.append(ids.sorted { orderIDs[$0]! < orderIDs[$1]! })
        }
        guard (screening || !normalized.isEmpty), Set(normalized).count == normalized.count else {
            throw SigmaError.invalid("Выберите неповторяющиеся члены модели.")
        }
        let blockLevels = block.map { col in Set(used.map { col.values[$0] }).sorted(by: Cell.levelPrecedes) } ?? []
        let widths = Dictionary(uniqueKeysWithValues: zip(factorIDs, natural.map { $0.count - 1 }))
        let capacity = min(1_999, WorkbookReading.maxCells / n - 1)
        var termCount = max(0, blockLevels.count - 2)
        for ids in normalized {
            var width = 1
            for id in ids where usesContrasts(id) {
                let factorWidth = widths[id] ?? 1
                guard factorWidth <= capacity / width else { throw Statistics.rangeError }
                width *= factorWidth
            }
            termCount += width
            guard termCount <= capacity else { throw Statistics.rangeError }
        }

        let coByID = Dictionary(uniqueKeysWithValues: covariates.map { ($0.id, $0.values) })
        let factorByID = Dictionary(uniqueKeysWithValues: zip(factorIDs, codedValues))
        var columns: [Term] = []
        func append(_ name: String, _ kind: Kind, _ symbol: String, predictors: [String], contrast: [Int]? = nil, values: [Cell]) {
            let id = "FF\(columns.count + 1)"
            columns.append(Term(column: Column(id: id, name: name, kind: .numeric, values: values), kind: kind,
                                label: symbol, predictors: predictors, contrast: contrast))
        }
        let terms = normalized.enumerated().sorted { a, b in
            func priority(_ ids: [String]) -> Int {
                if ids.count == 1, ids[0] == block?.id { return 1 }
                if ids.count == 1, ids[0] == center?.id { return 2 }
                if screening, ids.count == 2, ids[0] != ids[1] { return 5 }
                return ids.allSatisfy { coByID[$0] != nil } ? 0 : 2 + ids.count
            }
            let left = priority(a.element), right = priority(b.element)
            return left == right ? a.offset < b.offset : left < right
        }.map(\.element)
        for ids in terms {
            try cancellation()
            let termName = ids.compactMap { named[$0] }.joined(separator: " × ")
            if let block, ids == [block.id] {
                for level in blockLevels.dropLast() {
                    append("\(block.name) = \(level.text)", .block, "", predictors: ids, values: block.values.map { cell in
                        cell == .missing ? .missing : .number(cell == level ? 1 : cell == blockLevels.last ? -1 : 0)
                    })
                }
            } else if let center, ids == [center.id] {
                append("Кривизна", .curvature, "", predictors: ids, values: center.values.map { cell in
                    cell.number.map { .number(1 - $0) } ?? .missing
                })
            } else {
                let arrays = ids.map { factorByID[$0] ?? coByID[$0]! }
                let symbol = ids.compactMap { id -> String? in
                    guard let i = factorIDs.firstIndex(of: id) else { return nil }
                    let letters = screening ? DefinitiveScreeningDesign.factorNames : TwoLevelFactorial.letters
                    return letters.indices.contains(i) ? letters[i] : "\(i + 1)"
                }
                let effect = symbol.count == ids.count
                let kind: Kind = effect ? .effect(ids.count) : .covariate
                let label = effect ? symbol.joined(separator: factors.count > 15 ? "×" : "") : options.generalFull ? termName : ""
                let indices = ids.map { usesContrasts($0) ? factorIDs.firstIndex(of: $0) : nil }
                var contrasts = [[Int]]()
                contrasts.append([])
                for index in indices {
                    let width = index.map { natural[$0].count - 1 } ?? 1
                    contrasts = contrasts.flatMap { prefix in (0..<width).map { prefix + [$0] } }
                }
                for contrast in contrasts {
                    let choices = indices.enumerated().compactMap { position, index -> String? in
                        index.map { "\(factors[$0].name) = \(natural[$0][contrast[position]].text)" }
                    }
                    let coefficientName = choices.isEmpty ? termName : ids.count == 1
                        ? choices[0] : termName + " · " + choices.joined(separator: ", ")
                    let values = try (0..<n).map { row -> Cell in
                        if !usedSet.contains(row) { return .missing }
                        var product = 1.0
                        for position in arrays.indices {
                            let raw = arrays[position][row].number ?? .nan
                            if let index = indices[position] {
                                product *= raw == Double(contrast[position]) ? 1 : raw == Double(natural[index].count - 1) ? -1 : 0
                            } else {
                                product *= raw
                            }
                        }
                        guard product.isFinite else { throw Statistics.rangeError }
                        return .number(product)
                    }
                    append(coefficientName, kind, label, predictors: ids,
                           contrast: options.generalFull || options.binaryResponseSurface ? contrast : nil, values: values)
                }
            }
        }

        let scaledWeight = used.map { weight?.values[$0].number ?? 1 }
        let peakWeight = scaledWeight.max() ?? 1
        let roots = scaledWeight.map { sqrt($0 / peakWeight) }
        let interceptSize = sqrt(LinearRegression.dot(roots, roots))
        var q = [roots.map { $0 / interceptSize }]
        var kept: [Term] = keepCandidates ? columns : [], excluded: [String] = []
        for term in keepCandidates ? [] : columns {
            try cancellation()
            let raw = used.map { term.column.values[$0].number! }
            let weighted = zip(raw, roots).map { $0 * $1 }
            let projection = LinearRegression.dot(weighted, q[0])
            let centered = zip(weighted, q[0]).map { $0 - $1 * projection }
            let length = sqrt(LinearRegression.dot(centered, centered))
            guard length.isFinite else { throw Statistics.rangeError }
            if length == 0 || q.count >= used.count {
                excluded.append(term.column.name)
                continue
            }
            var remainder = centered.map { $0 / length }
            for _ in 0..<2 {
                for column in q {
                    let scalar = LinearRegression.dot(remainder, column)
                    for i in remainder.indices { remainder[i] -= scalar * column[i] }
                }
            }
            let norm = sqrt(LinearRegression.dot(remainder, remainder))
            if norm * norm <= max(options.tolerance, 1e-28) {
                excluded.append(term.column.name)
            } else {
                q.append(remainder.map { $0 / norm })
                kept.append(term)
            }
        }
        guard !kept.isEmpty || (screening && normalized.isEmpty) else {
            throw SigmaError.invalid("Не осталось независимых членов факторной модели.")
        }

        var numericResponse = response
        numericResponse.storedRowCount = roles.map(\.dataRowCount).max()
        numericResponse.kind = .numeric
        let completeSet = Set(complete)
        numericResponse.values = response.values.enumerated().map { completeSet.contains($0.offset) ? $0.element : .missing }
        var numericWeight = weight
        if let weight {
            numericWeight?.values = weight.values.enumerated().map { completeSet.contains($0.offset) ? $0.element : .missing }
        }
        // Keep excluded zero-weight rows visible to the regression counter.
        let zeroWeight = completeSet.subtracting(usedSet)
        for i in kept.indices {
            for row in zeroWeight where kept[i].column.values[row] == .missing { kept[i].column.values[row] = .number(0) }
        }
        let factorsForReport = options.generalFull ? [] : zip(factors, natural).map { Factor(name: $0.name, low: $1[0], high: $1[1]) }
        return Prepared(response: numericResponse, weight: numericWeight, terms: kept, factors: factorsForReport,
                        excludedTerms: excluded, levels: Array(zip(factorIDs, natural)), names: named)
    }

    public static func fit(response: Column, factors: [Column], covariates: [Column] = [], block: Column? = nil,
                           center: Column? = nil, weight: Column? = nil, order: Column? = nil, options: Options = Options(),
                           cancellation: () throws -> Void = {}) throws -> Outcome {
        let prepared = try prepare(response: response, factors: factors, covariates: covariates, block: block,
                                   center: center, weight: weight, order: order, options: options, cancellation: cancellation)
        let kept = prepared.terms
        let model = try LinearRegression.fit(response: prepared.response, predictors: prepared.predictors, weights: prepared.weight,
                                             confidence: options.confidence, allowSaturated: true,
                                             interval: options.regressionInterval, cancellation: cancellation)
        var effects: [Effect] = []
        if !options.generalFull {
            effects = zip(kept, model.coefficients.dropFirst()).compactMap { (term, coefficient) -> Effect? in
                guard !term.label.isEmpty else { return nil }
                return Effect(term: coefficient.term, label: term.label, value: coefficient.estimate * 2, statistic: coefficient.t)
            }
        }
        let grouped = Dictionary(grouping: kept.indices, by: { kept[$0].kind })
        var anova = Array(model.anova.prefix(1))
        var seen: Set<Kind> = []
        for part in kept where seen.insert(part.kind).inserted {
            guard let indices = grouped[part.kind] else { continue }
            if part.kind != .curvature {
                anova.append(try model.adjustedANOVA(part.kind.title, coefficientIndices: indices.map { $0 + 1 }))
            }
            if part.kind != .block {
                if options.generalFull {
                    let terms = Dictionary(grouping: indices, by: { kept[$0].predictors })
                    var shown: Set<[String]> = []
                    for index in indices {
                        let ids = kept[index].predictors
                        guard shown.insert(ids).inserted, let positions = terms[ids] else { continue }
                        let name = ids.compactMap { prepared.names[$0] }.joined(separator: " × ")
                        let row = try model.adjustedANOVA(name, coefficientIndices: positions.map { $0 + 1 })
                        anova.append(row)
                        let label = kept[index].label
                        if model.errorDF > 0, !label.isEmpty, let probability = row.p {
                            let statistic = positions.count == 1 ? model.coefficients[index + 1].t
                                : try StudentT.inverseSurvival(max(probability / 2, 1e-11), df: Double(model.errorDF))
                            if let statistic {
                                effects.append(Effect(term: name, label: label, value: statistic, statistic: statistic))
                            }
                        }
                    }
                } else {
                    anova += indices.map { model.anova[$0 + 1] }
                }
            }
        }
        anova += model.anova.dropFirst(kept.count + 1)

        let alpha = (1 - options.confidence) / 2
        var pse: Double?, margin: Double?
        if !effects.isEmpty {
            if model.errorDF > 0 {
                margin = try StudentT.inverseSurvival(alpha, df: Double(model.errorDF))
            } else {
                let sizes = effects.map { abs($0.value) }.sorted()
                let initial = 1.5 * median(sizes)
                let small = sizes.filter { $0 < 2.5 * initial }
                pse = small.isEmpty ? nil : 1.5 * median(small)
                if let pse { margin = pse * (try StudentT.inverseSurvival(alpha, df: Double(sizes.count) / 3)) }
            }
        }
        let equation = options.generalFull ? nil : prepared.equation(model.coefficients.map(\.estimate))
        let levels = options.generalFull ? prepared.levelDescriptions : nil
        let rows = model.observations.map(\.row)
        let means = try prepared.marginalMeans(options.meanTerms, covariates: covariates, rows: rows, cancellation: cancellation) {
            let prediction = try model.model.predict(raw: $0)
            return (prediction.value, model.errorDF > 0 ? prediction.standardError : nil)
        }
        var result = Result(fit: model, anova: anova, factors: prepared.factors, effects: effects, excludedTerms: prepared.excludedTerms,
                            margin: margin, pseudoSE: pse, graphs: options.graphs, residual: options.residual,
                            order: order?.numbers,
                            intervalType: options.intervalType, sourceRowCount: response.values.count, uncodedEquation: equation,
                            generalFactors: levels, means: means)
        if let inputs = prepared.predictionInputs(rows: rows, covariates: covariates, general: options.generalFull) {
            result.predictionModel = model.model.usingFactorialDesign(inputs)
        }
        return Outcome(result: result, matrix: prepared.matrix(rows: rows))
    }

    public static func fitVariability(response: Column, counts: Column?, count: Double? = nil,
                                      factors: [Column], covariates: [Column] = [], block: Column? = nil, center: Column? = nil,
                                      order: Column? = nil, method: VariabilityMethod = .leastSquares,
                                      options: Options = Options(), cancellation: () throws -> Void = {}) throws -> Outcome {
        guard response.kind == .numeric, !options.generalFull,
              (counts == nil) != (count == nil),
              counts.map({ $0.kind == .numeric && $0.values.count == response.values.count }) ?? true else {
            throw SigmaError.invalid("Выберите столбец стандартных отклонений и задайте число повторов.")
        }
        func checkedCount(_ value: Double?) throws -> Double {
            guard let value, value.isFinite, value >= 2, Int(exactly: value) != nil else {
                throw SigmaError.invalid("Число повторов должно быть целым и не меньше двух.")
            }
            return value
        }
        let maximumLikelihood = method == .maximumLikelihood
        if maximumLikelihood && options.residual == .deleted {
            throw SigmaError.invalid("Для MLE доступны обычные и стандартизованные логарифмические остатки.")
        }
        var target = response
        target.values = try response.values.map { cell in
            if cell == .missing { return .missing }
            guard let deviation = cell.number, deviation.isFinite, maximumLikelihood ? deviation >= 0 : deviation > 0 else {
                throw SigmaError.invalid(maximumLikelihood ? "Стандартные отклонения должны быть неотрицательными."
                                                           : "Стандартные отклонения должны быть положительными.")
            }
            return .number(maximumLikelihood ? deviation : log(deviation))
        }
        let weight = maximumLikelihood ? { (count: Double) in count - 1 } : variabilityWeight
        let values: [Cell]
        if let counts {
            values = try zip(response.values, counts.values).map { deviation, cell in
                if deviation == .missing || cell == .missing { return .missing }
                return .number(weight(try checkedCount(cell.number)))
            }
        } else {
            values = Array(repeating: .number(weight(try checkedCount(count))), count: response.values.count)
        }
        let weights = Column(id: counts?.id ?? "VariabilityCount", name: counts?.name ?? "Число повторов",
                             kind: .numeric, values: values)
        var options = options
        options.regressionInterval = PredictionIntervalKind(rawValue: options.intervalType) ?? .twoSided
        let fitted: Outcome
        if maximumLikelihood {
            let prepared = try prepare(response: target, factors: factors, covariates: covariates, block: block,
                                       center: center, weight: weights, order: order, options: options, cancellation: cancellation)
            fitted = try fitVariabilityLikelihood(prepared, covariates: covariates, order: order,
                                                  options: options, cancellation: cancellation)
        } else {
            fitted = try fit(response: target, factors: factors, covariates: covariates, block: block,
                             center: center, weight: weights, order: order, options: options, cancellation: cancellation)
        }
        var result = fitted.result
        // An empty ID denotes a fixed repeat count. Both forms are confidence-only fits.
        result.fit.model.variabilityCountsColumnID = counts?.id ?? ""
        result.variabilityFixedCount = count.flatMap(Int.init(exactly:))
        result.predictionModel?.variabilityCountsColumnID = counts?.id ?? ""
        result.predictionModel?.responsePower = 0
        return Outcome(result: result, matrix: fitted.matrix)
    }

    private static func variabilityWeight(_ count: Double) -> Double {
        // 1 / Var(log(s)), where (n−1)s²/σ² follows a chi-squared distribution.
        var x = (count - 1) / 2
        var trigamma = 0.0
        while x < 16 {
            trigamma += 1 / (x * x)
            x += 1
        }
        let z = 1 / x
        let z2 = z * z
        trigamma += z + z2 / 2 + z * z2 * (1.0 / 6 - z2 * (1.0 / 30 - z2 * (1.0 / 42 - z2 / 30)))
        return 4 / trigamma
    }

    private static func median(_ sorted: [Double]) -> Double {
        sorted[(sorted.count - 1) / 2] / 2 + sorted[sorted.count / 2] / 2
    }

    private static func uncodedEquation(terms: [Term], estimates: [Double],
                                        factorLevels: [(String, [Cell])], named: [String: String]) -> [EquationTerm]? {
        let hierarchy = Set(terms.map(\.predictors))
        guard terms.allSatisfy({ term in
            guard term.kind != .block && term.kind != .curvature, term.predictors.count <= 10 else { return false }
            let ids = term.predictors
            return ids.count == 1 || ids.indices.allSatisfy { index in
                hierarchy.contains(Array(ids.prefix(index)) + Array(ids.dropFirst(index + 1)))
            }
        }) else { return nil }
        let encoding = Dictionary(uniqueKeysWithValues: factorLevels.map { id, levels -> (String, (Double, Double)) in
            if let low = levels[0].number, let high = levels[1].number {
                let half = high / 2 - low / 2
                return (id, (-(low / 2 + high / 2) / half, 1 / half))
            }
            return (id, (0, 1))
        })
        var expanded: [[String]: Double] = [[]: estimates[0]]
        for (term, estimate) in zip(terms, estimates.dropFirst()) {
            var parts: [[String]: Double] = [[]: estimate]
            for id in term.predictors {
                let (offset, multiplier) = encoding[id] ?? (0, 1)
                var next: [[String]: Double] = [:]
                for (ids, value) in parts {
                    if offset != 0 { next[ids, default: 0] += value * offset }
                    next[ids + [id], default: 0] += value * multiplier
                }
                parts = next
            }
            for (ids, value) in parts { expanded[ids, default: 0] += value }
        }
        guard expanded.values.allSatisfy(\.isFinite) else { return nil }
        let order = [[]] + terms.map(\.predictors)
        return order.compactMap { ids in
            expanded[ids].map { value in
                EquationTerm(name: ids.compactMap { named[$0] }.joined(separator: " × "), estimate: value)
            }
        }
    }
}
