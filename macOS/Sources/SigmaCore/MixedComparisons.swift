import Foundation

extension MixedEffectsModel {
    public enum ComparisonMethod: String, CaseIterable, Codable, Sendable {
        case tukey = "TUKEY", fisher = "FISHER", bonferroni = "BONFERRONI", sidak = "SIDAK", dunnett = "DUNNETT"

        public var title: String {
            switch self {
            case .tukey: "Тьюки"
            case .fisher: "Фишер"
            case .bonferroni: "Бонферрони"
            case .sidak: "Шидак"
            case .dunnett: "Даннетт"
            }
        }
    }

    struct ComparisonContrast {
        let first, second: Int
        let difference, standardError: Double
        let df: Double?
    }

    public struct ComparisonFamily: Codable, Equatable, Sendable {
        public struct Group: Codable, Equatable, Sendable {
            public let level: String
            public let mean: Double
            public let letters: [String]
            public let control: Bool
        }

        public struct Pair: Codable, Equatable, Sendable {
            public let first, second: Int
            public let difference, standardError: Double
            public let df, t, p, lower, upper: Double?
        }

        public let term: String
        public let method: ComparisonMethod
        public let alternative: Alternative
        public let confidence: Double
        public let groups: [Group]
        public let pairs: [Pair]

        static func make(term: String, method: ComparisonMethod, alternative: Alternative, confidence: Double,
                         means: [(value: Double, level: String?)], contrasts: [ComparisonContrast], control: Int?,
                         correlations: [[Double]]? = nil,
                         cancellation: () throws -> Void) throws -> Self {
            let twoSided = alternative == .twoSided
            let alpha = 1 - confidence
            let count = Double(contrasts.count)
            let range = StudentizedRange(count: means.count)
        let normal = method == .dunnett ? try correlations.flatMap { try StudentizedRange.CorrelatedNormal($0, cancellation: cancellation) } : nil
            var criticalValues: [Double: Double] = [:]
            let pairs = try contrasts.map { item -> Pair in
                try cancellation()
                guard item.difference.isFinite, item.standardError.isFinite else { throw Statistics.rangeError }
                guard let df = item.df, df > 0, item.standardError > 0 else {
                    return Pair(first: item.first, second: item.second, difference: item.difference,
                                standardError: item.standardError, df: item.df, t: nil, p: nil, lower: nil, upper: nil)
                }
                let statistic = item.difference / item.standardError
                let tailStatistic = twoSided ? abs(statistic) : (alternative == .less ? -statistic : statistic)
                let unadjusted = try (twoSided ? 2 : 1) * StudentT.survival(tailStatistic, df: df)
                let p: Double
                switch method {
                case .tukey: p = try range.survival(sqrt(2) * tailStatistic, df: df)
                case .dunnett: p = try range.dunnettSurvival(tailStatistic, df: df, twoSided: twoSided, normal: normal)
                case .bonferroni: p = min(1, count * unadjusted)
                case .sidak: p = -expm1(count * log1p(-unadjusted))
                case .fisher: p = unadjusted
                }
                let marginFactor: Double
                if let stored = criticalValues[df] { marginFactor = stored }
                else {
                    switch method {
                    case .tukey: marginFactor = try range.upperQuantile(alpha, df: df, cancellation: cancellation) / sqrt(2)
                    case .dunnett: marginFactor = try range.dunnettQuantile(alpha, df: df, twoSided: twoSided, normal: normal, cancellation: cancellation)
                    default:
                        let alphaPair = method == .bonferroni ? alpha / count : method == .sidak ? -expm1(log1p(-alpha) / count) : alpha
                        marginFactor = try StudentT.inverseSurvival(alphaPair / (twoSided ? 2 : 1), df: df)
                    }
                    criticalValues[df] = marginFactor
                }
                let margin = marginFactor * item.standardError
                let lower = alternative == .less ? nil : item.difference - margin
                let upper = alternative == .greater ? nil : item.difference + margin
                guard lower?.isFinite != false, upper?.isFinite != false, p.isFinite else { throw Statistics.rangeError }
                return Pair(first: item.first, second: item.second, difference: item.difference, standardError: item.standardError,
                            df: df, t: statistic.isFinite ? statistic : nil, p: p, lower: lower, upper: upper)
            }
            let order = means.indices.sorted { means[$0].value == means[$1].value ? $0 < $1 : means[$0].value > means[$1].value }
            let letters: [Int: [String]]
            if let control {
                var result = [control: ["A"]]
                for pair in pairs where pair.p.map({ $0 >= alpha }) == true { result[pair.first] = ["A"] }
                letters = result
            } else if pairs.allSatisfy({ $0.p != nil }) {
                let different = pairs.filter { ($0.p ?? 1) < alpha }.map { ($0.first, $0.second) }
                letters = try OneWayANOVA.comparisonLetters(ranked: order, different: different, cancellation: cancellation)
            } else { letters = [:] }
            let groups = means.enumerated().map { index, mean in
                Group(level: mean.level ?? "—", mean: mean.value, letters: letters[index] ?? [], control: index == control)
            }
            return Self(term: term, method: method, alternative: alternative, confidence: confidence, groups: groups, pairs: pairs)
        }
    }

    public struct ComparisonReport: Codable, Equatable, Sendable {
        public let families: [ComparisonFamily]
        public let showIntervals: Bool

        public func report(in sheet: Worksheet, response: String, grouping: Bool = true, tests: Bool = true) -> AnalysisRun {
            var report = AnalysisRun(title: "Сравнение средних · \(response)", worksheet: sheet.name,
                                     worksheetID: sheet.id, worksheetRevision: sheet.dataRevision, inputs: [response],
                                     metrics: [])
            report.mixedComparisons = self
            var tables: [MinitabProjectTable] = []
            func cell(_ value: Double?) -> Cell { value.map(Cell.number) ?? .missing }
            for family in families {
                let label = "\(family.term) · \(family.method.title) · \(family.confidence.formatted(.percent))"
                if grouping {
                    let rows = family.groups.sorted { $0.mean > $1.mean }.map { group -> [Cell] in
                        [.text(group.level), .number(group.mean), group.letters.isEmpty ? .missing : .text(group.letters.joined(separator: " ")),
                         group.control ? .text("Контроль") : .missing]
                    }
                    tables.append(MinitabProjectTable(section: label, title: "Группы средних",
                                                     headers: ["Уровень", "Среднее", "Группа", "Роль"], rows: rows))
                }
                if tests {
                    let rows = family.pairs.map { pair -> [Cell] in
                        [.text(family.groups[pair.first].level), .text(family.groups[pair.second].level), .number(pair.difference),
                         .number(pair.standardError), cell(pair.df), cell(pair.lower), cell(pair.upper), cell(pair.t), cell(pair.p)]
                    }
                    tables.append(MinitabProjectTable(section: label, title: "Разности средних",
                                                     headers: ["Уровень", "Сравнение с", "Разность", "SE", "DF", "Нижняя", "Верхняя", "t", "p"], rows: rows))
                }
            }
            report.minitabTables = tables.isEmpty ? nil : tables
            return report
        }
    }
}

extension AnalysisRun {
    var comparisonLinearModel: LinearRegressionModel? {
        if responseSurface == true { return nil }
        if generalLinearTablesOnly != nil || title == "Общая линейная модель" { return regression?.model }
        return storedLinearRegression
    }

    public var comparisonTerms: [RegressionTerm] { mixedEffects?.comparisonTerms ?? comparisonLinearModel?.comparisonTerms ?? [] }

    public var comparisonResponse: String? { mixedEffects?.predictionModel?.response ?? comparisonLinearModel?.response }

    public func comparisonFactors(for term: RegressionTerm) -> [MixedEffectsModel.PredictionVariable] {
        mixedEffects?.comparisonFactors(for: term) ?? comparisonLinearModel?.comparisonFactors(for: term) ?? []
    }

    public func compare(in sheet: Worksheet, terms: [RegressionTerm], methods: [MixedEffectsModel.ComparisonMethod],
                        controls: [String: Cell] = [:], alternative: Alternative = .twoSided, confidence: Double = 0.95,
                        showIntervals: Bool = true, cancellation: () throws -> Void = {}) throws -> MixedEffectsModel.ComparisonReport {
        if let mixedEffects {
            return try mixedEffects.compare(terms: terms, methods: methods, controls: controls, alternative: alternative,
                                            confidence: confidence, showIntervals: showIntervals, cancellation: cancellation)
        }
        guard let model = comparisonLinearModel else { throw SigmaError.invalid("Для сравнения нужна сохранённая линейная модель.") }
        return try model.compare(in: sheet, fitted: regression, terms: terms, methods: methods, controls: controls,
                                 alternative: alternative, confidence: confidence, showIntervals: showIntervals, cancellation: cancellation)
    }
}

extension MixedEffectsModel.Result {
    public var comparisonTerms: [RegressionTerm] { predictionModel?.comparisonTerms ?? [] }

    public func comparisonFactors(for term: RegressionTerm) -> [MixedEffectsModel.PredictionVariable] {
        guard let predictionModel else { return [] }
        let ids = predictionModel.comparisonFactorIDs(term)
        return predictionModel.variables.filter { ids.contains($0.id) }
    }

    public func compare(terms: [RegressionTerm], methods: [MixedEffectsModel.ComparisonMethod], controls: [String: Cell] = [:],
                        alternative: Alternative = .twoSided, confidence: Double = 0.95, showIntervals: Bool = true,
                        cancellation: () throws -> Void = {}) throws -> MixedEffectsModel.ComparisonReport {
        guard let predictionModel, !terms.isEmpty, Set(terms.map { $0.predictorIDs.sorted() }).count == terms.count else {
            throw SigmaError.invalid("Для сравнения нужна сохранённая модель и неповторяющиеся члены.")
        }
        let required = Set(terms.flatMap { predictionModel.comparisonFactorIDs($0) })
        guard controls.isEmpty || Set(controls.keys) == required else {
            throw SigmaError.invalid("Укажите контрольные уровни для каждого члена.")
        }
        let families = try terms.flatMap { term in
            let required = predictionModel.comparisonFactorIDs(term)
            let levels = controls.filter { required.contains($0.key) }
            guard controls.isEmpty || !levels.isEmpty else { throw SigmaError.invalid("Укажите контрольные уровни для каждого члена.") }
            return try predictionModel.compare(term, methods: methods, controls: levels, alternative: alternative,
                                               confidence: confidence, fixedTests: fixedTests, cancellation: cancellation)
        }
        return .init(families: families, showIntervals: showIntervals)
    }
}
