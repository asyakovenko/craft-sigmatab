import Foundation

extension MixedEffectsModel {
    public struct FittedMean: Codable, Equatable, Sendable {
        public enum Kind: String, Codable, Sendable { case marginal, conditional, covariate }
        public let term: String
        public let level: String?
        public let kind: Kind
        public let value: Double
        public let standardError: Double?
        public let standardDeviation: Double?
        public let df: Double?
        public let t: Double?
        public let p: Double?
        public let lower: Double?
        public let upper: Double?
    }

    public struct RandomEffectEstimate: Codable, Equatable, Sendable {
        public let term: String
        public let level: String
        public let estimate: Double
        public let standardError: Double
        public let df: Double?
        public let t: Double?
        public let p: Double?
        public let lower: Double?
        public let upper: Double?
    }

    public struct PredictionVariable: Codable, Equatable, Identifiable, Sendable {
        public enum Kind: String, Codable, Sendable { case factor, covariate, random }
        public let id: String
        public let name: String
        public let kind: Kind
        public let levels: [Cell]
        public let average: Double?
        public let minimum: Double?
        public let maximum: Double?
    }

    public struct PredictionScenario: Sendable {
        public let values: [String: Cell]
        public let sourceRow: Int?

        public init(values: [String: Cell], sourceRow: Int? = nil) {
            self.values = values
            self.sourceRow = sourceRow
        }
    }

    public struct PredictionInterval: Codable, Equatable, Sendable {
        public let lower: Double
        public let upper: Double
    }

    public enum PredictionUnusualness: String, Codable, Sendable {
        case unusual = "X"
        case extremelyUnusual = "XX"

        static func classify(_ leverage: Double, coefficients: Int, observations: Int) -> Self? {
            let cutoff = min(0.99, 3 * Double(coefficients) / Double(observations))
            if leverage > cutoff * (5.0 / 3.0) { return .extremelyUnusual }
            return leverage > cutoff ? .unusual : nil
        }
    }

    public struct PredictionEstimate: Codable, Equatable, Sendable {
        public let value: Double
        public let standardError: Double
        public let confidenceDF: Double?
        public let confidenceInterval: PredictionInterval?
        public let predictionDF: Double?
        public let predictionInterval: PredictionInterval?
        public let unusualness: PredictionUnusualness?
    }

    public struct PredictionRow: Codable, Equatable, Sendable {
        public let sourceRow: Int?
        public let settings: [String]
        public let newGroups: [String]
        public let extrapolated: [String]
        public let conditional: PredictionEstimate?
        public let marginal: PredictionEstimate
    }

    public struct PredictionReport: Codable, Equatable, Sendable {
        public let confidence: Double
        public let rows: [PredictionRow]
        public var interval: PredictionIntervalKind? = nil
        public var showMarginal: Bool? = nil
        public var showConditional: Bool? = nil

        public func report(in sheet: Worksheet, model: PredictionModel, modelTable: Bool, commands: [String]) -> AnalysisRun {
            var report = AnalysisRun(title: "Прогноз · \(model.response)", worksheet: sheet.name, worksheetID: sheet.id,
                                     worksheetRevision: sheet.dataRevision, inputs: [model.response],
                                     parameters: ["Доверие \(confidence.formatted(.percent))"], metrics: [], mixedPrediction: self)
            var tables: [MinitabProjectTable] = []
            if modelTable {
                tables.append(MinitabProjectTable(section: nil, title: "Модель", headers: ["Отклик", "Предикторы"],
                                                  rows: [[.text(model.response), .text(model.variables.map(\.name).joined(separator: ", "))]]))
            }
            tables += predictionTables
            report.minitabTables = tables.isEmpty ? nil : tables
            report.minitabCommandLines = commands
            return report
        }

        fileprivate var predictionTables: [MinitabProjectTable] {
            var tables = [MinitabProjectTable]()
            let columns = worksheetColumns()
            for (conditional, visible, from) in [(true, showConditional, 2), (false, showMarginal, 10)] where visible != false {
                let table = Array(columns.prefix(2)) + columns[from..<(from + 8)]
                let indices = rows.indices.filter { !conditional || rows[$0].conditional != nil }
                if !indices.isEmpty {
                    tables.append(MinitabProjectTable(section: nil, title: conditional ? "Условный прогноз" : "Маргинальный прогноз",
                                                      headers: table.map(\.name), rows: indices.map { row in table.map { $0.values[row] } }))
                }
            }
            return tables
        }

        public func worksheetColumns() -> [Column] {
            var columns = [
                Column(id: "C1", name: "Строка", kind: .numeric,
                       values: rows.enumerated().map { .number(Double($1.sourceRow ?? $0 + 1)) }),
                Column(id: "C2", name: "Условия", kind: .text, values: rows.map { .text($0.settings.joined(separator: " · ")) })
            ]
            let fields: [(String, (PredictionEstimate) -> Double?)] = [
                ("Прогноз", { $0.value }), ("SE", { $0.standardError }),
                ("DF ДИ", { $0.confidenceDF }), ("ДИ ниж.", { interval == .upper ? nil : $0.confidenceInterval?.lower }),
                ("ДИ верх.", { interval == .lower ? nil : $0.confidenceInterval?.upper }), ("DF ПИ", { $0.predictionDF }),
                ("ПИ ниж.", { interval == .upper ? nil : $0.predictionInterval?.lower }),
                ("ПИ верх.", { interval == .lower ? nil : $0.predictionInterval?.upper })
            ]
            let modes: [(String, (PredictionRow) -> PredictionEstimate?)] = [
                ("Условный", { $0.conditional }), ("Маргинальный", { $0.marginal })
            ]
            for (mode, estimate) in modes {
                for (field, value) in fields {
                    let cells = rows.map { estimate($0).flatMap(value).map(Cell.number) ?? .missing }
                    columns.append(Column(id: "C\(columns.count + 1)", name: "\(mode) · \(field)", kind: .numeric, values: cells))
                }
            }
            return columns
        }
    }

    public struct PredictionModel: Codable, Equatable, Sendable {
        struct Effect: Codable, Equatable, Sendable {
            let label: String
            let keyIDs: [String]
            let levels: [[Cell]]
            let rows: [[Int]]
            var covariateIDs: [String]? = nil
            var trainingMultipliers: [Double]? = nil
            var multiplierScale: Double? = nil

            var scale: Double { multiplierScale ?? 1 }

            func multiplier(at row: Int) -> Double { trainingMultipliers?[row] ?? 1 }
        }

        public let response: String
        public let variables: [PredictionVariable]
        public let confidence: Double
        let predictors: [RegressionPredictor]
        let terms: [RegressionTerm]
        let effects: [Effect]
        let trainingDesign: Data
        let centers: [Double]
        let scales: [Double]
        let beta: [Double]
        let responseCenter: Double
        let errorVariance: Double
        let ratios: [Double]
        let residual: [Double]
        let componentCovariance: Data?
        public var responseID: String? = nil
        var explicitTerms: [RegressionTerm]? = nil
        var residualDiagonal: [Double]? = nil
        var adjustedFixedCovariance: Data? = nil
        var randomModelTerms: [RegressionTerm]? = nil
        var meanParents: [String: [String]]? = nil

        var fixedModelTerms: [RegressionTerm] { explicitTerms ?? (predictors.map { RegressionTerm([$0.id]) } + terms) }

        var factorialTerms: [RegressionTerm] {
            let random = randomModelTerms ?? effects.map {
                let keys = $0.label.contains(" (") ? Array($0.keyIDs.prefix(1)) : $0.keyIDs
                return RegressionTerm(keys + ($0.covariateIDs ?? []))
            }
            return fixedModelTerms + random
        }

        var comparisonTerms: [RegressionTerm] {
            let factors = Set(variables.filter { $0.kind != .covariate }.map(\.id))
            return factorialTerms.filter { Set($0.predictorIDs).isSubset(of: factors) }
        }

        var comparisonParents: [String: [String]] {
            if let meanParents { return meanParents }
            var parents = Dictionary(uniqueKeysWithValues: predictors.compactMap { predictor in
                predictor.nested.map { (predictor.id, $0.ancestorIDs) }
            })
            for effect in effects where effect.label.contains(" (") && !effect.label.contains(" × ") {
                if let child = effect.keyIDs.first { parents[child] = Array(effect.keyIDs.dropFirst()) }
            }
            return parents
        }

        func comparisonFactorIDs(_ term: RegressionTerm) -> Set<String> {
            let parents = comparisonParents
            var required = Set(term.predictorIDs)
            while true {
                let expanded = required.union(required.flatMap { parents[$0] ?? [] })
                if expanded == required { return required }
                required = expanded
            }
        }

        public var randomPredictions: [(term: String, level: String, estimate: Double)] {
            zip(effects, ratios).flatMap { effect, ratio -> [(String, String, Double)] in
                guard effect.scale > 0, effect.scale.isFinite,
                      effect.trainingMultipliers.map({ $0.count == residual.count }) != false else { return [] }
                return zip(effect.levels, effect.rows).compactMap { levels, rows in
                    guard rows.allSatisfy(residual.indices.contains) else { return nil }
                    let estimate = ratio * rows.reduce(0.0) { $0 + effect.multiplier(at: $1) * residual[$1] } / effect.scale
                    return estimate.isFinite ? (effect.label, levels.map(\.text).joined(separator: ", "), estimate) : nil
                }
            }
        }

        public func randomEffectEstimates(cancellation: () throws -> Void = {}) throws -> [RandomEffectEstimate] {
            let problem = try prepare()
            return try randomEffectEstimates(projection: problem.projection, active: problem.active,
                                             uncertainty: problem.uncertainty, interval: .twoSided, cancellation: cancellation)
        }

        func randomEffectEstimates(projection: MixedMatrix, active: [Int], uncertainty: MixedMatrix?,
                                   interval: PredictionIntervalKind, cancellation: () throws -> Void) throws -> [RandomEffectEstimate] {
            let tail = (1 - confidence) / (interval == .twoSided ? 2 : 1)
            let varianceRatios = ratios + [1]
            return try effects.indices.flatMap { index in
                let effect = effects[index]
                let ratio = ratios[index]
                let multipliers = Array(repeating: 1.0, count: effects.count)
                return try zip(effect.levels, effect.rows).map { levels, group in
                    try cancellation()
                    var weights = Array(repeating: 0.0, count: residual.count)
                    var value = 0.0
                    for column in group {
                        let weight = ratio * effect.multiplier(at: column)
                        value += weight * residual[column]
                        for row in weights.indices { weights[row] += weight * projection[row, column] }
                    }
                    value /= effect.scale
                    var selected = Array<[Int]?>(repeating: nil, count: effects.count)
                    selected[index] = group
                    // For w = P Z G, the prediction error is w′y − u. Its variance and
                    // derivatives follow from the squared residual weights for each kernel.
                    let gradient = errorGradient(weights: weights, known: selected, multipliers: multipliers)
                    let variance = LinearRegression.dot(varianceRatios, gradient)
                    let se = sqrt(errorVariance * variance) / effect.scale
                    guard value.isFinite, se.isFinite else { throw Statistics.rangeError }
                    let df = predictionDegrees(variance: variance, gradient: gradient, active: active, uncertainty: uncertainty)
                    let ratio = value / se
                    let t = ratio.isFinite ? ratio : nil
                    let p = try df.flatMap { df in try t.map { 2 * (try StudentT.survival(abs($0), df: df)) } }
                    let margin = try df.map { try StudentT.inverseSurvival(tail, df: $0) * se }
                    let lower = interval.includesLower ? margin.map { value - $0 } : nil
                    let upper = interval.includesUpper ? margin.map { value + $0 } : nil
                    guard lower?.isFinite != false, upper?.isFinite != false else { throw Statistics.rangeError }
                    return RandomEffectEstimate(term: effect.label, level: levels.map(\.text).joined(separator: ", "),
                                                estimate: value, standardError: se, df: df, t: t, p: p,
                                                lower: lower, upper: upper)
                }
            }
        }

        func designColumns(random: Bool, names: [String]) throws -> [Column] {
            let n = residual.count
            if random {
                let width = effects.reduce(0) { $0 + $1.rows.count }
                guard width <= 2_048, width <= WorkbookReading.maxCells / max(1, n) else { throw Statistics.rangeError }
                return effects.flatMap { effect in
                    zip(effect.levels, effect.rows).map { levels, rows in
                        var values = Array(repeating: Cell.number(0), count: n)
                        for row in rows { values[row] = .number(effect.multiplier(at: row) * effect.scale) }
                        let name = "\(effect.label) · \(levels.map(\.text).joined(separator: ", "))"
                        return Column(id: name, name: name, kind: .numeric, values: values)
                    }
                }
            }
            guard names.count == beta.count, let matrix = MixedMatrix(rows: n, columns: beta.count, packed: trainingDesign)
            else { throw Statistics.rangeError }
            return names.enumerated().map { index, name in
                let values = (0..<n).map { Cell.number(matrix[$0, index] * scales[index] + centers[index]) }
                return Column(id: name, name: name, kind: .numeric, values: values)
            }
        }

        func fixedCovarianceColumns(names: [String]) throws -> [Column] {
            let problem = try prepare()
            let count = beta.count
            guard names.count == count else { throw Statistics.rangeError }
            var transform = MixedMatrix.identity(count)
            for column in 1..<count {
                transform[0, column] = -centers[column] / scales[column]
                transform[column, column] = 1 / scales[column]
            }
            let matrix = transform.multiply(problem.fixedCovariance).multiply(transform, transposeOther: true)
            return try names.enumerated().map { index, name in
                let values = (0..<count).map { errorVariance * matrix[$0, index] }
                guard values.allSatisfy(\.isFinite) else { throw Statistics.rangeError }
                return Column(id: name, name: name, kind: .numeric, values: values.map(Cell.number))
            }
        }

        func componentCovarianceColumns(names: [String]) -> [Column] {
            let count = ratios.count + 1
            guard effects.count == ratios.count, names.count == count else { return [] }
            let active = (ratios + [1]).enumerated().compactMap { $0.element > 0 ? $0.offset : nil }
            let positions = Dictionary(uniqueKeysWithValues: zip(active, active.indices))
            let matrix = componentCovariance.flatMap { MixedMatrix(rows: active.count, columns: active.count, packed: $0) }
            let units = effects.map { errorVariance / $0.scale / $0.scale } + [errorVariance]
            return names.enumerated().map { index, name in
                let values: [Cell] = (0..<count).map { row in
                    guard let matrix, let i = positions[index], let j = positions[row] else { return .missing }
                    let covariance = matrix[j, i] * units[row] * units[index]
                    return covariance.isFinite ? .number(covariance) : .missing
                }
                return Column(id: name, name: name, kind: .numeric, values: values, storedRowCount: count)
            }
        }

        func fittedMeans(_ terms: [RegressionTerm], parents: [String: [String]], deviations: [String: Double],
                         interval: PredictionIntervalKind, cancellation: () throws -> Void) throws -> [FittedMean] {
            try meanContrasts(terms, parents: parents, deviations: deviations, interval: interval, problem: prepare(),
                              collectWeights: false, cancellation: cancellation).map(\.mean)
        }

        func factorialMeans(for panels: [[String]], cancellation: () throws -> Void) throws
            -> [[(settings: [String: Cell], value: Double, conditional: Bool)]] {
            guard !panels.isEmpty else { return [] }
            let problem = try prepare()
            let parents = comparisonParents
            var remaining = WorkbookReading.maxCells / 3
            return try panels.map { panel in
                var levels: [String: [Cell]] = [:]
                for (index, id) in panel.enumerated() where problem.variables[id]?.kind == .covariate {
                    guard let variable = problem.variables[id], let low = variable.minimum, let high = variable.maximum,
                          low < high else { throw Statistics.rangeError }
                    let curved = index == 0 && factorialTerms.contains { $0.predictorIDs.filter { $0 == id }.count > 1 }
                    let segments = curved ? 100 : 1
                    levels[id] = (0...segments).map {
                        let share = Double($0) / Double(segments)
                        return .number((1 - share) * low + share * high)
                    }
                }
                let means = try meanContrasts([RegressionTerm(panel)], parents: parents, deviations: [:],
                                              interval: .twoSided, problem: problem, collectWeights: false,
                                              plotLevels: levels, cancellation: cancellation)
                remaining -= means.count
                guard remaining >= 0 else { throw Statistics.rangeError }
                return means.map { ($0.settings, $0.mean.value, $0.mean.kind == .conditional) }
            }
        }

        private struct MeanContrast {
            let mean: FittedMean
            var settings: [String: Cell] = [:]
            var fixed: [Double] = []
            var weights: [Double] = []
            var known: [[Int]?] = []
            var multipliers: [Double] = []
        }

        private func meanContrasts(_ terms: [RegressionTerm], parents: [String: [String]], deviations: [String: Double],
                                   interval: PredictionIntervalKind, problem: Prepared, collectWeights: Bool,
                                   plotLevels: [String: [Cell]]? = nil,
                                   cancellation: () throws -> Void) throws -> [MeanContrast] {
            let predictorByID = Dictionary(uniqueKeysWithValues: predictors.map { ($0.id, $0) })
            let covariates = variables.filter { $0.kind == .covariate }
            let covariateValues = Dictionary(uniqueKeysWithValues: covariates.compactMap { item in item.average.map { (item.id, $0) } })
            let averaged = try predictors.map { predictor -> [Double] in
                if predictor.isCategorical { return Array(repeating: 0, count: predictor.width) }
                guard let mean = covariateValues[predictor.id] else { throw Statistics.rangeError }
                return [mean]
            }
            let randomMultipliers = effects.map { effect in
                (effect.covariateIDs ?? []).reduce(1.0) { $0 * (covariateValues[$1] ?? .nan) } / effect.scale
            }
            guard randomMultipliers.allSatisfy(\.isFinite) else { throw Statistics.rangeError }
            var result: [MeanContrast] = []
            let tail = (1 - confidence) / (interval == .twoSided ? 2 : 1)
            for term in terms {
                let factors = term.predictorIDs.filter { plotLevels != nil || problem.variables[$0]?.kind != .covariate }
                guard term.predictorIDs.allSatisfy({ problem.variables[$0] != nil }) else { throw Statistics.rangeError }
                let label = term.predictorIDs.compactMap { problem.variables[$0]?.name }.joined(separator: " × ")
                if factors.isEmpty {
                    let covariates = Set(term.predictorIDs)
                    for variable in variables where covariates.contains(variable.id) {
                        guard let value = variable.average else { throw Statistics.rangeError }
                        result.append(MeanContrast(mean: FittedMean(term: label, level: variable.name, kind: .covariate, value: value,
                                                                    standardError: nil, standardDeviation: deviations[variable.id],
                                                                    df: nil, t: nil, p: nil, lower: nil, upper: nil)))
                    }
                    continue
                }
                var required = Set(factors)
                var expanded = required.union(required.flatMap { parents[$0] ?? [] })
                while expanded != required {
                    required = expanded
                    expanded.formUnion(required.flatMap { parents[$0] ?? [] })
                }
                var order: [String] = []
                var remaining = required
                while !remaining.isEmpty {
                    guard let next = variables.first(where: { remaining.contains($0.id) && remaining.isDisjoint(with: parents[$0.id] ?? []) })
                    else { throw Statistics.rangeError }
                    order.append(next.id)
                    remaining.remove(next.id)
                }
                let context = order.filter { !factors.contains($0) }
                let groupIDs = required.filter { problem.variables[$0]?.kind != .covariate }
                let fittedCombination = effects.first { Set($0.keyIDs) == groupIDs }
                let randomContexts = order.reduce(into: [String: [[Cell]]]()) { contexts, id in
                    guard let ancestors = parents[id], !ancestors.isEmpty, problem.variables[id]?.kind == .random,
                          let effect = effects.first(where: { Set($0.keyIDs).isSuperset(of: [id] + ancestors) }) else { return }
                    let indices = (ancestors + [id]).compactMap { effect.keyIDs.firstIndex(of: $0) }
                    contexts[id] = effect.levels.map { levels in indices.map { levels[$0] } }
                }
                var selected: [String: Cell] = [:]
                func append(_ depth: Int) throws {
                    try cancellation()
                    if depth < order.count {
                        let id = order[depth]
                        guard let variable = problem.variables[id] else { throw Statistics.rangeError }
                        var levels = plotLevels?[id] ?? variable.levels
                        if let nested = predictorByID[id]?.nested {
                            let parentLevels = nested.ancestorIDs.compactMap { selected[$0] }
                            levels = nested.groups.first(where: { $0.parentLevels == parentLevels })?.levels ?? []
                        }
                        if let keys = randomContexts[id] {
                            let parentLevels = (parents[id] ?? []).compactMap { selected[$0] }
                            let valid = Set(keys.filter { Array($0.dropLast()) == parentLevels }.compactMap(\.last))
                            levels = levels.filter(valid.contains)
                        }
                        if let fittedCombination, let index = fittedCombination.keyIDs.firstIndex(of: id) {
                            let valid = Set(fittedCombination.levels.compactMap { candidate -> Cell? in
                                guard zip(fittedCombination.keyIDs, candidate).allSatisfy({ selected[$0] == nil || selected[$0] == $1 }) else { return nil }
                                return candidate[index]
                            })
                            levels = levels.filter(valid.contains)
                        }
                        for level in levels {
                            selected[id] = level
                            try append(depth + 1)
                        }
                        selected[id] = nil
                        return
                    }
                    let width = 12 + predictors.count + (collectWeights ? residual.count : 0)
                    guard result.count < WorkbookReading.maxCells / width else { throw Statistics.rangeError }
                    let known = effects.enumerated().map { index, effect -> [Int]? in
                        let key = effect.keyIDs.compactMap { selected[$0] }
                        return key.count == effect.keyIDs.count ? problem.levels[index][key] : nil
                    }
                    var encoded = averaged
                    for (index, predictor) in predictors.enumerated() {
                        guard let level = selected[predictor.id] else { continue }
                        let parentLevels = (predictor.nested?.ancestorIDs ?? []).compactMap { selected[$0] }
                        encoded[index] = try predictor.encode(level, parents: parentLevels)
                    }
                    let raw = problem.design.row(encoded)
                    let normalized = raw.indices.map { (raw[$0] - centers[$0]) / scales[$0] }
                    var value = responseCenter + LinearRegression.dot(normalized, beta)
                    let conditional = known.contains { $0 != nil }
                    if plotLevels != nil {
                        let multipliers = effects.map { effect in
                            (effect.covariateIDs ?? []).reduce(1.0) {
                                $0 * (selected[$1]?.number ?? covariateValues[$1] ?? .nan)
                            } / effect.scale
                        }
                        var unusedWeights: [Double] = []
                        addRandomEffects(known: known, multipliers: multipliers, projection: problem.projection,
                                         value: &value, weights: &unusedWeights)
                        guard value.isFinite else { throw Statistics.rangeError }
                        let mean = FittedMean(term: label, level: "", kind: conditional ? .conditional : .marginal,
                                              value: value, standardError: nil, standardDeviation: nil,
                                              df: nil, t: nil, p: nil, lower: nil, upper: nil)
                        result.append(.init(mean: mean, settings: selected))
                        return
                    }
                    var weights = problem.leverageDesign.multiply(MixedMatrix(column: normalized)).values
                    addRandomEffects(known: known, multipliers: randomMultipliers, projection: problem.projection, value: &value, weights: &weights)
                    let gradient = errorGradient(weights: weights, known: known, multipliers: randomMultipliers)
                    let variance = LinearRegression.dot(problem.varianceRatios, gradient)
                    let correction: Double = conditional ? 0 : (problem.marginalCorrection?.quadratic(normalized) ?? 0)
                    let se = sqrt(errorVariance * (variance + correction))
                    let df = predictionDegrees(variance: variance, gradient: gradient, active: problem.active, uncertainty: problem.uncertainty)
                    let ratio = value / se
                    let t = ratio.isFinite ? ratio : nil
                    let p = try df.flatMap { df in try t.map { 2 * (try StudentT.survival(abs($0), df: df)) } }
                    let margin = try df.map { try StudentT.inverseSurvival(tail, df: $0) * se }
                    let lower = interval.includesLower ? margin.map { value - $0 } : nil
                    let upper = interval.includesUpper ? margin.map { value + $0 } : nil
                    guard value.isFinite, se.isFinite, lower?.isFinite != false, upper?.isFinite != false else { throw Statistics.rangeError }
                    let levels = factors.compactMap { selected[$0]?.text }.joined(separator: " × ")
                    let contextLabel = context.compactMap { id -> String? in
                        guard let name = problem.variables[id]?.name, let level = selected[id] else { return nil }
                        return "\(name) = \(level.text)"
                    }.joined(separator: ", ")
                    let mean = FittedMean(term: label, level: contextLabel.isEmpty ? levels : "\(levels) (\(contextLabel))",
                                          kind: conditional ? .conditional : .marginal, value: value, standardError: se,
                                          standardDeviation: nil, df: df, t: t, p: p, lower: lower, upper: upper)
                    result.append(collectWeights ? MeanContrast(mean: mean, settings: selected, fixed: normalized, weights: weights,
                                                                known: known, multipliers: randomMultipliers) : MeanContrast(mean: mean))
                }
                try append(0)
            }
            return result
        }

        func compare(_ term: RegressionTerm, methods: [ComparisonMethod], controls: [String: Cell], alternative: Alternative,
                     confidence: Double, fixedTests: [FixedTest], cancellation: () throws -> Void) throws -> [ComparisonFamily] {
            let sortedIDs = term.predictorIDs.sorted()
            guard let modeled = comparisonTerms.first(where: { $0.predictorIDs.sorted() == sortedIDs }) else {
                throw SigmaError.invalid("Для сравнения выберите категориальный член модели.")
            }
            let withControl = !controls.isEmpty
            guard confidence > 0, confidence < 1, !methods.isEmpty, Set(methods).count == methods.count,
                  withControl || alternative == .twoSided,
                  methods.allSatisfy({ withControl ? $0 != .tukey : $0 != .dunnett }) else {
                throw SigmaError.invalid("Проверьте метод, уровень доверия и тип сравнения.")
            }
            let problem = try prepare()
            let means = try meanContrasts([modeled], parents: comparisonParents, deviations: [:], interval: .twoSided,
                                         problem: problem, collectWeights: true, cancellation: cancellation)
            let count = means.count
            guard let name = means.first?.mean.term, count >= 2,
                  count <= WorkbookReading.maxCells / max(1, residual.count + beta.count),
                  count * (withControl ? 1 : count - 1) / (withControl ? 1 : 2) <= WorkbookReading.maxCells / 12 / methods.count else {
                throw SigmaError.invalid("Для сравнения нужны как минимум два уровня и допустимый размер отчёта.")
            }
            let control: Int?
            if withControl {
                guard Set(controls.keys) == comparisonFactorIDs(modeled),
                      let index = means.firstIndex(where: { mean in controls.allSatisfy { mean.settings[$0.key] == $0.value } }) else {
                    throw SigmaError.invalid("Укажите контрольные уровни всех факторов и их родительских групп.")
                }
                control = index
            } else { control = nil }
            let fixedTerm = fixedModelTerms.firstIndex { $0.predictorIDs.sorted() == sortedIDs }
            let df = fixedTerm.flatMap { fixedTests.indices.contains($0) ? fixedTests[$0].denominatorDF : nil }
            if fixedTerm != nil, df == nil { throw SigmaError.invalid("Не удалось оценить степени свободы фиксированного члена.") }
            var raw: [ComparisonContrast] = []
            for i in means.indices {
                let other = control.map { $0 == i ? [] : [$0] } ?? Array(0..<i)
                for j in other {
                    try cancellation()
                    let a = means[i], b = means[j]
                    let weights = zip(a.weights, b.weights).map { $0.0 - $0.1 }
                    let gradient = errorGradient(weights: weights) { index, group in
                        (a.known[index] == group ? a.multipliers[index] : 0) - (b.known[index] == group ? b.multipliers[index] : 0)
                    }
                    let variance = LinearRegression.dot(problem.varianceRatios, gradient)
                    let correction = fixedTerm == nil ? 0 : (problem.marginalCorrection?.quadratic(zip(a.fixed, b.fixed).map { $0.0 - $0.1 }) ?? 0)
                    let se = sqrt(errorVariance * (variance + correction))
                    let pairDF = df ?? predictionDegrees(variance: variance, gradient: gradient, active: problem.active,
                                                         uncertainty: problem.uncertainty)
                    raw.append(ComparisonContrast(first: i, second: j, difference: a.mean.value - b.mean.value,
                                                  standardError: se, df: pairDF))
                }
            }
            return try methods.map { method in
                try ComparisonFamily.make(term: name, method: method, alternative: alternative, confidence: confidence,
                                          means: means.map { ($0.mean.value, $0.mean.level) }, contrasts: raw, control: control,
                                          cancellation: cancellation)
            }
        }

        public func predict(_ scenarios: [PredictionScenario], confidence: Double, interval: PredictionIntervalKind = .twoSided,
                            cancellation: () throws -> Void = {}) throws -> PredictionReport {
            guard !scenarios.isEmpty, confidence > 0, confidence < 1 else {
                throw SigmaError.invalid("Укажите хотя бы один сценарий и уровень доверия от 0 до 100%.")
            }
            let problem = try prepare()
            let rows = try scenarios.map { scenario in
                try cancellation()
                do {
                    return try makePrediction(scenario, confidence: confidence, interval: interval, problem: problem)
                } catch let error as SigmaError {
                    if let row = scenario.sourceRow {
                        throw SigmaError.invalid("Строка \(row). \(error.localizedDescription)")
                    }
                    throw error
                }
            }
            return PredictionReport(confidence: confidence, rows: rows, interval: interval == .twoSided ? nil : interval)
        }

        private struct Prepared {
            let design: RegressionDesign
            let variables: [String: PredictionVariable]
            let levels: [[[Cell]: [Int]]]
            let leverageDesign: MixedMatrix
            let projection: MixedMatrix
            let varianceRatios: [Double]
            let active: [Int]
            let uncertainty: MixedMatrix?
            let marginalCorrection: MixedMatrix?
            let fixedCovariance: MixedMatrix
        }

        func validateStored() throws {
            _ = try predictionLayout()
        }

        private func predictionLayout() throws -> (training: MixedMatrix, design: RegressionDesign,
                                                     variables: [String: PredictionVariable], levels: [[[Cell]: [Int]]]) {
            let n = residual.count, p = beta.count
            let ids = variables.map(\.id)
            let damaged = SigmaError.invalid("Сохранённые параметры прогноза повреждены.")
            guard n > 0, n <= WorkbookReading.maxCells / n, p > 0, p < n,
                  Set(ids).count == ids.count, Set(predictors.map(\.id)).count == predictors.count, effects.count == ratios.count,
                  errorVariance > 0, errorVariance.isFinite, responseCenter.isFinite,
                  ratios.allSatisfy({ $0 >= 0 && $0.isFinite }), ratios.reduce(1, +).isFinite,
                  residualDiagonal.map({ $0.count == n && $0.allSatisfy { $0 > 0 && $0.isFinite } }) != false,
                  p == centers.count, p == scales.count, centers.allSatisfy(\.isFinite),
                  scales.allSatisfy({ $0 > 0 && $0.isFinite }), beta.allSatisfy(\.isFinite), residual.allSatisfy(\.isFinite),
                  variables.allSatisfy({ variable in
                      guard let low = variable.minimum, let high = variable.maximum else { return true }
                      return low.isFinite && high.isFinite && low <= high
                  }),
                  let training = MixedMatrix(rows: n, columns: p, packed: trainingDesign) else { throw damaged }
            let variablesByID = Dictionary(uniqueKeysWithValues: zip(ids, variables))
            guard predictors.allSatisfy({ variablesByID[$0.id] != nil }) else { throw damaged }
            let design = try RegressionDesign(predictors: predictors, terms: terms, limit: p, limitError: damaged,
                                              explicitTerms: explicitTerms)
            guard design.names.count == p else { throw damaged }
            let levels = try effects.map { effect -> [[Cell]: [Int]] in
                guard !effect.keyIDs.isEmpty, effect.keyIDs.allSatisfy({ variablesByID[$0] != nil }),
                      effect.levels.count == effect.rows.count, Set(effect.levels).count == effect.levels.count,
                      effect.levels.allSatisfy({ $0.count == effect.keyIDs.count }),
                      effect.rows.allSatisfy({ !$0.isEmpty && $0.allSatisfy((0..<n).contains) }) else { throw damaged }
                if let covariates = effect.covariateIDs {
                    guard !covariates.isEmpty, covariates.allSatisfy({ variablesByID[$0]?.kind == .covariate }),
                          effect.scale > 0, effect.scale.isFinite, let multipliers = effect.trainingMultipliers,
                          multipliers.count == n, multipliers.allSatisfy({ $0.isFinite && abs($0) <= 1 }) else { throw damaged }
                } else if effect.trainingMultipliers != nil || effect.multiplierScale != nil { throw damaged }
                let all = effect.rows.flatMap { $0 }
                guard all.count == n, Set(all).count == n else { throw damaged }
                return Dictionary(uniqueKeysWithValues: zip(effect.levels, effect.rows))
            }
            return (training, design, variablesByID, levels)
        }

        private func prepare() throws -> Prepared {
            let (training, design, variablesByID, levels) = try predictionLayout()
            let n = residual.count, p = beta.count
            let damaged = SigmaError.invalid("Сохранённые параметры прогноза повреждены.")
            var h = MixedMatrix.identity(n)
            if let residualDiagonal {
                for row in 0..<n { h[row, row] = residualDiagonal[row] }
            }
            for (effect, ratio) in zip(effects, ratios) {
                Kernel(name: effect.label, groups: effect.rows, multipliers: effect.trainingMultipliers).add(to: &h, variance: ratio)
            }
            guard let inverse = h.inversePositiveDefinite()?.matrix else { throw damaged }
            let hx = inverse.multiply(training)
            guard let covariance = training.multiply(hx, transpose: true).inversePositiveDefinite()?.matrix else { throw damaged }
            let leverageDesign = hx.multiply(covariance)
            let projection = inverse.subtract(leverageDesign.multiply(hx, transposeOther: true))
            let varianceRatios = ratios + [1]
            let active = varianceRatios.indices.filter { varianceRatios[$0] > 0 }
            let uncertainty = try componentCovariance.map { packed in
                guard let matrix = MixedMatrix(rows: active.count, columns: active.count, packed: packed) else { throw damaged }
                return matrix
            }
            let adjusted = try adjustedFixedCovariance.map { packed in
                guard let adjusted = MixedMatrix(rows: p, columns: p, packed: packed) else { throw damaged }
                return adjusted
            }
            return Prepared(design: design, variables: variablesByID, levels: levels, leverageDesign: leverageDesign,
                            projection: projection, varianceRatios: varianceRatios, active: active, uncertainty: uncertainty,
                            marginalCorrection: adjusted?.subtract(covariance), fixedCovariance: adjusted ?? covariance)
        }

        private func makePrediction(_ scenario: PredictionScenario, confidence: Double, interval: PredictionIntervalKind,
                                    problem: Prepared) throws -> PredictionRow {
            guard scenario.values.keys.allSatisfy({ problem.variables[$0] != nil }) else {
                throw SigmaError.invalid("Некоторые переменные отсутствуют в модели.")
            }
            var values = scenario.values
            var extrapolated: [String] = []
            for variable in variables where variable.kind == .covariate {
                guard let number = values[variable.id]?.number ?? (values[variable.id] == nil ? variable.average : nil),
                      number.isFinite else { throw SigmaError.invalid("Для «\(variable.name)» нужно числовое значение.") }
                values[variable.id] = .number(number)
                if let low = variable.minimum, let high = variable.maximum, !(low...high).contains(number) {
                    extrapolated.append(variable.name)
                }
            }
            for variable in variables where variable.kind == .factor {
                guard let value = values[variable.id], variable.levels.contains(value) else {
                    throw SigmaError.invalid("Выберите известный уровень фактора «\(variable.name)».")
                }
            }

            let design = problem.design
            let raw = try design.row(design.encode(predictors.map { values[$0.id] ?? .missing }))
            let normalized = raw.indices.map { (raw[$0] - centers[$0]) / scales[$0] }
            guard normalized.allSatisfy(\.isFinite) else { throw Statistics.rangeError }
            let fixedValue = responseCenter + LinearRegression.dot(normalized, beta)
            let marginalWeights = problem.leverageDesign.multiply(MixedMatrix(column: normalized)).values
            let known = effects.enumerated().map { index, effect -> [Int]? in
                let key = effect.keyIDs.compactMap { values[$0] }
                return key.count == effect.keyIDs.count ? problem.levels[index][key] : nil
            }
            let multipliers = effects.map { effect in
                (effect.covariateIDs ?? []).reduce(1.0) { $0 * (values[$1]?.number ?? .nan) } / effect.scale
            }
            guard multipliers.allSatisfy({ ($0 * $0).isFinite }) else { throw Statistics.rangeError }
            let marginal = try estimate(value: fixedValue, weights: marginalWeights, known: Array(repeating: nil, count: effects.count),
                                        multipliers: multipliers, confidence: confidence, interval: interval, problem: problem,
                                        varianceCorrection: problem.marginalCorrection?.quadratic(normalized) ?? 0)
            var conditional: PredictionEstimate?
            if known.contains(where: { $0 != nil }) {
                var value = fixedValue
                var weights = marginalWeights
                addRandomEffects(known: known, multipliers: multipliers, projection: problem.projection, value: &value, weights: &weights)
                conditional = try estimate(value: value, weights: weights, known: known, multipliers: multipliers, confidence: confidence,
                                           interval: interval, problem: problem)
            }
            let settings = variables.map { variable -> String in
                let value = values[variable.id]
                if variable.kind == .random, value == nil || value == .missing { return "\(variable.name) = новая группа" }
                if variable.kind == .covariate, scenario.values[variable.id] == nil {
                    return "\(variable.name) = \(value?.text ?? "—") (среднее)"
                }
                return "\(variable.name) = \(value?.text ?? "—")"
            }
            let newGroups = effects.indices.compactMap { known[$0] == nil ? effects[$0].label : nil }
            return PredictionRow(sourceRow: scenario.sourceRow, settings: settings, newGroups: newGroups, extrapolated: extrapolated,
                                 conditional: conditional, marginal: marginal)
        }

        private func addRandomEffects(known: [[Int]?], multipliers: [Double], projection: MixedMatrix, value: inout Double,
                                      weights: inout [Double]) {
            for (index, selection) in known.enumerated() {
                guard let selection, ratios[index] > 0 else { continue }
                for column in selection {
                    let weight = ratios[index] * multipliers[index] * effects[index].multiplier(at: column)
                    value += weight * residual[column]
                    for row in weights.indices { weights[row] += weight * projection[row, column] }
                }
            }
        }

        private func errorGradient(weights: [Double], known: [[Int]?], multipliers: [Double]) -> [Double] {
            errorGradient(weights: weights) { known[$0] == $1 ? multipliers[$0] : 0 }
        }

        private func errorGradient(weights: [Double], target: (Int, [Int]) -> Double) -> [Double] {
            effects.indices.map { index in
                let effect = effects[index]
                return effect.rows.reduce(0.0) { variance, group in
                    let weight = group.reduce(0.0) { $0 + weights[$1] * effect.multiplier(at: $1) }
                    let error = weight - target(index, group)
                    return variance + error * error
                }
            } + [weights.enumerated().reduce(0.0) { $0 + $1.element * $1.element * (residualDiagonal?[$1.offset] ?? 1) }]
        }

        private func predictionDegrees(variance: Double, gradient: [Double], active: [Int], uncertainty: MixedMatrix?) -> Double? {
            guard let uncertainty else { return nil }
            let covariance = uncertainty.quadratic(active.map { gradient[$0] })
            let df = 2 * variance * variance / covariance
            return covariance > 0 && df > 0 && df.isFinite ? df : nil
        }

        private func estimate(value: Double, weights: [Double], known: [[Int]?], multipliers: [Double],
                              confidence: Double, interval: PredictionIntervalKind,
                              problem: Prepared, varianceCorrection: Double = 0) throws -> PredictionEstimate {
            let gradient = errorGradient(weights: weights, known: known, multipliers: multipliers)
            // Each component multiplies the squared error of the prediction weights for that effect.
            // At the optimum these are also the derivatives required by Satterthwaite's approximation.
            let predictionGradient = gradient.enumerated().map { index, derivative in
                if index == effects.count { return derivative + 1 }
                return derivative + (known[index] == nil ? multipliers[index] * multipliers[index] : 0)
            }
            func bounds(_ derivatives: [Double]) throws -> (Double, Double?, PredictionInterval?) {
                let variance = LinearRegression.dot(problem.varianceRatios, derivatives)
                // The correction changes the interval width. Degrees of freedom use the unadjusted variance.
                let se = sqrt(errorVariance * (variance + varianceCorrection))
                guard value.isFinite, se.isFinite else { throw Statistics.rangeError }
                guard let df = predictionDegrees(variance: variance, gradient: derivatives, active: problem.active,
                                                 uncertainty: problem.uncertainty) else { return (se, nil, nil) }
                let tail = (1 - confidence) / (interval == .twoSided ? 2 : 1)
                let delta = try StudentT.inverseSurvival(tail, df: df) * se
                let lower = value - delta, upper = value + delta
                guard lower.isFinite, upper.isFinite else { throw Statistics.rangeError }
                return (se, df, PredictionInterval(lower: lower, upper: upper))
            }
            let confidenceResult = try bounds(gradient)
            let predictionResult = try bounds(predictionGradient)
            let standardError = confidenceResult.0
            let standardized = standardError / sqrt(errorVariance)
            // The prediction diagnostic treats numerical equality with the residual mean square as unit leverage.
            let tolerance = 1e-12 * max(standardError, errorVariance) + 1e-30
            let leverage = abs(standardError - errorVariance) <= tolerance ? 1 : standardized * standardized
            return PredictionEstimate(value: value, standardError: confidenceResult.0,
                                      confidenceDF: confidenceResult.1, confidenceInterval: confidenceResult.2,
                                      predictionDF: predictionResult.1, predictionInterval: predictionResult.2,
                                      unusualness: PredictionUnusualness.classify(leverage, coefficients: beta.count, observations: residual.count))
        }
    }
}

extension MixedEffectsModel.PredictionReport: TabularReport {
    func validate() throws {
        func valid(_ estimate: MixedEffectsModel.PredictionEstimate) -> Bool {
            estimate.standardError >= 0
                && [estimate.confidenceDF, estimate.predictionDF].compactMap { $0 }.allSatisfy { $0 > 0 }
                && [estimate.confidenceInterval, estimate.predictionInterval].compactMap { $0 }.allSatisfy { $0.lower <= $0.upper }
        }
        guard confidence > 0, confidence < 1, !rows.isEmpty, rows.count <= WorkbookReading.maxCells / 10,
              rows.allSatisfy({ row in
                  (row.sourceRow ?? 1) > 0 && valid(row.marginal) && (row.conditional.map(valid) ?? true)
              }) else { throw WorkbookReading.archiveError }
    }

    var exportTables: [MinitabProjectTable] {
        var tables = predictionTables
        let diagnostics = rows.enumerated().compactMap { index, row -> [Cell]? in
            let conditional = showConditional == false ? nil : row.conditional?.unusualness
            let marginal = showMarginal == false ? nil : row.marginal.unusualness
            guard conditional != nil || marginal != nil || !row.newGroups.isEmpty || !row.extrapolated.isEmpty else { return nil }
            func names(_ items: [String]) -> Cell { items.isEmpty ? .missing : .text(items.joined(separator: ", ")) }
            return [.number(Double(row.sourceRow ?? index + 1)), names(row.newGroups), names(row.extrapolated),
                    conditional.map { .text($0.rawValue) } ?? .missing, marginal.map { .text($0.rawValue) } ?? .missing]
        }
        if !diagnostics.isEmpty {
            tables.append(MinitabProjectTable(section: nil, title: "Диагностика прогноза",
                headers: ["Строка", "Новые группы", "Экстраполяция", "Условный", "Маргинальный"], rows: diagnostics))
        }
        return tables
    }
}
