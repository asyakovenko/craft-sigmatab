import Foundation

public enum MixedEffectsModel {
    public enum Estimation: String, CaseIterable, Codable, Sendable {
        case reml = "REML"
        case ml = "ML"
    }

    public enum FixedEffectMethod: String, CaseIterable, Codable, Sendable {
        case kenwardRoger = "Кенвард–Роджер"
        case satterthwaite = "Саттертуэйт"
    }

    public struct RandomIntercept: Sendable {
        public let factor: Column
        public let parents: [Column]

        public init(_ factor: Column, within parents: [Column] = []) {
            self.factor = factor
            self.parents = parents
        }
    }

    public struct VarianceComponent: Codable, Equatable, Sendable {
        public let name: String
        public let variance: Double
        public let share: Double
        public let standardError: Double?
        public let z: Double?
        public let p: Double?
    }

    public struct FixedTest: Codable, Equatable, Sendable {
        public let name: String
        public let numeratorDF: Int
        public let denominatorDF: Double?
        public let f: Double
        public let p: Double?
    }

    public struct Coefficient: Codable, Equatable, Sendable {
        public let name: String
        public let value: Double
        public let standardError: Double
        public let df: Double?
        public let t: Double?
        public let p: Double?
        public let lower: Double?
        public let upper: Double?
    }

    public struct Observation: Codable, Equatable, Identifiable, Sendable {
        public let row: Int
        public let observed: Double
        public let marginalFit: Double
        public let conditionalFit: Double
        public let marginalStandardized: Double?
        public let conditionalStandardized: Double?
        public var id: Int { row }
    }

    public struct Result: Codable, Equatable, Sendable {
        public let estimation: Estimation
        public let confidence: Double
        public let variances: [VarianceComponent]
        public let fixedTests: [FixedTest]
        public let coefficients: [Coefficient]
        public let observations: [Observation]
        public let missing: Int
        public let s: Double
        public let rSquared: Double
        public let adjustedRSquared: Double
        public let deviance: Double
        public let aicc: Double?
        public let bic: Double
        public let predictionModel: PredictionModel?
        public var excludedZeroWeights: Int? = nil
        public var weightColumn: String? = nil
        public var fixedEffectMethod: FixedEffectMethod? = nil
        public var randomEffects: [RandomEffectEstimate]? = nil
        public var fittedMeans: [FittedMean]? = nil

        public func report(in sheet: Worksheet, response: String, fixed: [String]) -> AnalysisRun {
            report(in: sheet, response: response, fixed: fixed, shown: ["TRANDOM", "TMEANS"], diagnostics: [:])
        }

        private func baseReport(in sheet: Worksheet, response: String, fixed: [String]) -> AnalysisRun {
            let random = variances.dropLast().map { "случ. \($0.name)" }
            let inputs = ["\(response) ~ \((fixed + random).joined(separator: " + "))"]
            let method = fixedEffectMethod ?? .satterthwaite
            var parameters = [estimation.rawValue, method.rawValue, "Доверие \(confidence.formatted(.percent))"]
            if let weightColumn { parameters.append("Веса · \(weightColumn)") }
            let metrics = [AnalysisMetric("Использовано наблюдений", Double(observations.count)),
                           AnalysisMetric("Пропущено наблюдений", Double(missing))]
            return AnalysisRun(title: "Смешанная модель", worksheet: sheet.name, worksheetID: sheet.id,
                               worksheetRevision: sheet.dataRevision, inputs: inputs, parameters: parameters,
                               metrics: metrics, mixedEffects: self)
        }

        func report(in sheet: Worksheet, response: String, fixed: [String], shown: Set<String>, diagnostics: [String: Int]) -> AnalysisRun {
            var report = baseReport(in: sheet, response: response, fixed: fixed)
            let only = shown.contains("NODEFAULT")
            report.mixedTablesOnly = only
            var tables: [MinitabProjectTable] = []
            func add(_ key: String, _ title: String, _ headers: [String], _ rows: @autoclosure () -> [[Cell]]) {
                guard !only || shown.contains(key) else { return }
                tables.append(MinitabProjectTable(section: nil, title: title, headers: headers, rows: rows()))
            }
            func number(_ value: Double?) -> Cell { value.map(Cell.number) ?? .missing }
            add("TMETHOD", "Метод", ["Оценивание", "Фиксированные эффекты", "Доверие, %"],
                [[.text(estimation.rawValue), .text((fixedEffectMethod ?? .satterthwaite).rawValue), .number(confidence * 100)]])
            add("TFACTOR", "Факторы", ["Фактор", "Тип", "Число уровней", "Уровни"],
                (predictionModel?.variables ?? []).filter { $0.kind != .covariate }.map {
                    [.text($0.name), .text($0.kind == .random ? "Случайный" : "Фиксированный"),
                     .number(Double($0.levels.count)), .text($0.levels.map(\.text).joined(separator: ", "))]
                })
            add("TVARIANCE", "Компоненты дисперсии", ["Источник", "Дисперсия", "Доля, %", "SE", "Z", "p"], variances.map {
                [.text($0.name), .number($0.variance), .number(100 * $0.share), number($0.standardError), number($0.z), number($0.p)]
            })
            add("TFIXEDEFFECT", "Проверка фиксированных эффектов", ["Член", "DF числителя", "DF знаменателя", "F", "p"], fixedTests.map {
                [.text($0.name), .number(Double($0.numeratorDF)), number($0.denominatorDF), .number($0.f), number($0.p)]
            })
            add("TSUMMARY", "Сводка смешанной модели", ["S", "R², %", "Скорр. R², %", "−2 log L", "AICc", "BIC"],
                [[.number(s), .number(100 * rSquared), .number(100 * adjustedRSquared), .number(deviance), number(aicc), .number(bic)]])
            add("TCOEFFICIENTS", "Коэффициенты смешанной модели", ["Член", "Оценка", "SE", "DF", "t", "p", "Нижняя", "Верхняя"],
                coefficients.map { [.text($0.name), .number($0.value), .number($0.standardError), number($0.df), number($0.t),
                                     number($0.p), number($0.lower), number($0.upper)] })
            if shown.contains("TRANDOM"), let randomEffects {
                add("TRANDOM", "Оценки случайных эффектов", ["Член", "Уровень", "BLUP", "SE", "DF", "t", "p", "Нижняя", "Верхняя"],
                    randomEffects.map { [.text($0.term), .text($0.level), .number($0.estimate), .number($0.standardError),
                                         number($0.df), number($0.t), number($0.p), number($0.lower), number($0.upper)] })
            }
            if shown.contains("TCOVARIANCE"), let predictionModel {
                let names = variances.map(\.name)
                let columns = predictionModel.componentCovarianceColumns(names: names)
                if columns.count == names.count {
                    add("TCOVARIANCE", "Ковариации компонентов дисперсии", ["Компонент"] + names,
                        names.enumerated().map { index, name in [.text(name)] + columns.map { $0.values[index] } })
                }
            }
            if let fittedMeans {
                let rows = fittedMeans.filter { $0.kind != .covariate }
                if !rows.isEmpty {
                    add("TMEANS", "Скорректированные средние", ["Член", "Уровень", "Вид", "Среднее", "SE", "DF", "t", "p", "Нижняя", "Верхняя"],
                        rows.map { [.text($0.term), $0.level.map(Cell.text) ?? .missing,
                                    .text($0.kind == .conditional ? "Условное" : "Маргинальное"), .number($0.value), number($0.standardError),
                                    number($0.df), number($0.t), number($0.p), number($0.lower), number($0.upper)] })
                }
                let covariates = fittedMeans.filter { $0.kind == .covariate }
                if !covariates.isEmpty {
                    add("TMEANS", "Средние ковариат", ["Член", "Ковариата", "Среднее", "Станд. отклонение"],
                        covariates.map { [.text($0.term), $0.level.map(Cell.text) ?? .missing, .number($0.value), number($0.standardDeviation)] })
                }
            }
            for (key, conditional) in [("TDIAGNOSTICS", false), ("TCONDITIONAL", true)] {
                guard let mode = diagnostics[key] else { continue }
                let rows: [[Cell]] = observations.compactMap { row in
                    let fit = conditional ? row.conditionalFit : row.marginalFit
                    let standardized = conditional ? row.conditionalStandardized : row.marginalStandardized
                    guard mode == 1 || abs(standardized ?? 0) > 2 else { return nil }
                    return [.number(Double(row.row)), .number(row.observed), .number(fit), .number(row.observed - fit), number(standardized)]
                }
                add(key, conditional ? "Условная диагностика" : "Маргинальная диагностика",
                    ["Строка", "Отклик", "Расчёт", "Остаток", "Станд. остаток"], rows)
            }
            report.minitabTables = tables.isEmpty ? nil : tables
            return report
        }

        public func residualQuantiles(conditional: Bool) -> [RegressionQuantile] {
            let residuals = observations.compactMap { conditional ? $0.conditionalStandardized : $0.marginalStandardized }.sorted()
            return residuals.enumerated().map { index, residual in
                let probability = (Double(index + 1) - 0.3) / (Double(residuals.count) + 0.4)
                return RegressionQuantile(id: index, normal: Statistics.normalQuantile(probability), residual: residual)
            }
        }
    }

    public static let maximumRandomEffects = 9

    public static func fit(response: Column, fixed: [Column], categorical: Set<String> = [],
                           terms: [RegressionTerm] = [], random: [RandomIntercept],
                           estimation: Estimation = .reml, confidence: Double = 0.95,
                           explicitTerms: [RegressionTerm]? = nil, fixedNesting: [RegressionNesting] = [],
                           weights: Column? = nil, interval: PredictionIntervalKind = .twoSided,
                           fixedEffectMethod: FixedEffectMethod = .satterthwaite,
                           randomTerms: [RegressionTerm]? = nil,
                           meanTerms: [RegressionTerm] = [],
                           cancellation: () throws -> Void = {}) throws -> Result {
        let factorIDs = fixed.map(\.id) + random.map { $0.factor.id }
        let count = response.values.count
        guard response.kind == .numeric, !random.isEmpty,
              Set(factorIDs).count == factorIDs.count, confidence > 0, confidence < 1,
              !factorIDs.contains(response.id) else {
            throw SigmaError.invalid("Укажите числовой отклик, разные предикторы и хотя бы один случайный фактор.")
        }
        let grouping = try groupingColumns(random, fixed: fixed, categorical: categorical)
        let groupsByID = Dictionary(uniqueKeysWithValues: zip(random.map { $0.factor.id }, grouping))
        let fixedByID = Dictionary(uniqueKeysWithValues: fixed.map { ($0.id, $0) })
        let termsForRandom = randomTerms ?? random.map { RegressionTerm([$0.factor.id]) }
        guard (1...maximumRandomEffects).contains(termsForRandom.count),
              Set(termsForRandom.map { $0.predictorIDs.sorted() }).count == termsForRandom.count else {
            throw SigmaError.invalid("Укажите от 1 до \(maximumRandomEffects) разных случайных членов.")
        }
        let effectInputs = try termsForRandom.map { term -> (label: String, columns: [Column], covariates: [Column]) in
            let ids = term.predictorIDs
            let error = SigmaError.invalid("В случайном члене нужен объявленный случайный фактор. Повторять можно только ковариаты.")
            guard ids.contains(where: { groupsByID[$0] != nil }) else { throw error }
            var factors: [Column] = [], covariates: [Column] = [], names: [String] = [], declared = Set<String>()
            for id in ids {
                if let path = groupsByID[id] {
                    guard declared.insert(id).inserted else { throw error }
                    factors += path
                    let parents = path.dropFirst().map(\.name).joined(separator: ", ")
                    names.append(parents.isEmpty ? path[0].name : "\(path[0].name) (\(parents))")
                } else if let column = fixedByID[id] {
                    if column.kind == .numeric, !categorical.contains(id) {
                        covariates.append(column)
                    } else {
                        guard declared.insert(id).inserted else { throw error }
                        factors.append(column)
                    }
                    names.append(column.name)
                } else { throw error }
            }
            var keyIDs = Set<String>()
            return (names.joined(separator: " × "), factors.filter { keyIDs.insert($0.id).inserted }, covariates)
        }
        let inputs = fixed + effectInputs.flatMap(\.columns)
        guard inputs.allSatisfy({ $0.values.count == count }) else {
            throw SigmaError.invalid("Все столбцы модели должны иметь длину отклика.")
        }
        let complete = response.values.indices.filter { index in
            response.values[index] != .missing && inputs.allSatisfy { $0.values[index] != .missing }
        }
        let validatedWeights = try weights.map { column -> [Double?] in
            guard column.kind == .numeric, column.values.count == count else {
                throw SigmaError.invalid("Для весов укажите числовой столбец длиной с отклик.")
            }
            return try column.values.enumerated().map { row, value in
                if row.isMultiple(of: 256) { try cancellation() }
                if value == .missing { return nil }
                guard let number = value.number, number.isFinite, number >= 0 else {
                    throw SigmaError.invalid("Вес в строке \(row + 1) должен быть неотрицательным конечным числом.")
                }
                return number
            }
        }
        let rows = validatedWeights.map { values in complete.filter { (values[$0] ?? 0) > 0 } } ?? complete
        let zeroWeights = validatedWeights.map { values in complete.count { values[$0] == 0 } }
        let n = rows.count
        guard n <= WorkbookReading.maxCells / max(1, n) else {
            throw SigmaError.invalid("Для смешанной модели поддерживается до 1000 заполненных строк.")
        }
        guard n > fixed.count + 1 else { throw SigmaError.invalid("Недостаточно заполненных строк для смешанной модели.") }
        let observed = try rows.map { row in
            guard let value = response.values[row].number, value.isFinite else { throw Statistics.rangeError }
            for column in inputs {
                let cell = column.values[row]
                if column.kind == .text, case .text = cell { continue }
                guard column.kind != .text, cell.number?.isFinite == true else {
                    throw SigmaError.invalid("Проверьте данные столбца «\(column.name)» в строке \(row + 1).")
                }
            }
            return value
        }
        let activeWeights = validatedWeights.map { values in rows.compactMap { values[$0] } }
        let residualDiagonal = activeWeights.map { $0.map { 1 / $0 } }
        guard residualDiagonal?.allSatisfy(\.isFinite) != false else { throw Statistics.rangeError }
        let mean = try Statistics.center(observed)
        let y = observed.map { $0 - mean }
        let totalSS: Double
        if let activeWeights, let scale = activeWeights.max() {
            let relative = activeWeights.map { $0 / scale }
            let center = LinearRegression.dot(y, relative) / relative.reduce(0, +)
            totalSS = zip(y, activeWeights).reduce(0.0) { $0 + ($1.0 - center) * ($1.0 - center) * $1.1 }
        } else {
            totalSS = LinearRegression.dot(y, y)
        }
        guard totalSS > 0, totalSS.isFinite else { throw SigmaError.invalid("Смешанная модель требует изменяющегося отклика.") }
        let modelIDs = explicitTerms.map { Set($0.flatMap(\.predictorIDs) + fixedNesting.flatMap(\.parentIDs)) }
        let designFixed = fixed.filter { modelIDs?.contains($0.id) != false }
        let factors = designFixed.map { $0.kind != .numeric || categorical.contains($0.id) }
        let predictors = try LinearRegression.modelPredictors(designFixed, rows: rows, factors: factors, nesting: fixedNesting,
                                                              factorCoding: .effects, cancellation: cancellation)
        let design = try RegressionDesign(predictors: predictors, terms: terms, limit: n - 1,
                                          limitError: .invalid("Недостаточно строк для выбранных членов модели."), explicitTerms: explicitTerms)
        let width = design.names.count
        var x = MixedMatrix(rows: n, columns: width)
        for (index, row) in rows.enumerated() {
            if index.isMultiple(of: 256) { try cancellation() }
            let raw = try design.row(design.encode(designFixed.map { $0.values[row] }))
            guard raw.allSatisfy(\.isFinite) else { throw Statistics.rangeError }
            for column in raw.indices { x[index, column] = raw[column] }
        }
        var centers = [0.0], scales = [1.0]
        for column in 1..<width {
            let values = (0..<n).map { x[$0, column] }
            let center = try Statistics.center(values)
            let centered = values.map { $0 - center }
            let scale = centered.reduce(0, hypot)
            guard scale > 0, scale.isFinite else { throw SigmaError.invalid("Член модели «\(design.names[column])» не меняется.") }
            centers.append(center)
            scales.append(scale)
            for row in 0..<n { x[row, column] = centered[row] / scale }
        }

        let effects = try effectInputs.map { input -> PredictionModel.Effect in
            let (title, columns, covariates) = input
            var groups: [[Int]] = []
            var levels: [[Cell]] = []
            var positions: [[Cell]: Int] = [:]
            for (index, row) in rows.enumerated() {
                let key = columns.map { $0.values[row] }
                if let position = positions[key] { groups[position].append(index) }
                else {
                    positions[key] = groups.count
                    levels.append(key)
                    groups.append([index])
                }
            }
            guard groups.count > 1, !covariates.isEmpty || groups.count < n else {
                throw SigmaError.invalid("Для случайного фактора «\(title)» нужны разные группы и хотя бы одна группа с повтором.")
            }
            var effect = PredictionModel.Effect(label: title, keyIDs: columns.map(\.id), levels: levels, rows: groups)
            if !covariates.isEmpty {
                let values = rows.map { row in covariates.reduce(1.0) { $0 * ($1.values[row].number ?? .nan) } }
                guard values.allSatisfy(\.isFinite), let scale = values.map(abs).max(), scale > 0,
                      (1 / scale / scale).isFinite, 1 / scale / scale > 0 else { throw Statistics.rangeError }
                effect.covariateIDs = covariates.map(\.id)
                effect.trainingMultipliers = values.map { $0 / scale }
                effect.multiplierScale = scale
            }
            return effect
        }
        let kernels = effects.map { Kernel(name: $0.label, groups: $0.rows, multipliers: $0.trainingMultipliers) }
        guard !kernels.indices.contains(where: { i in kernels[..<i].contains { $0.sameCovariance(as: kernels[i]) } }) else {
            throw SigmaError.invalid("Два случайных члена задают одинаковый вклад в ковариацию.")
        }

        let df = estimation == .reml ? n - width : n
        let determinantCorrection = estimation == .reml ? 2 * scales.reduce(0.0) { $0 + log($1) } : 0
        let subject = MixedMatrix(column: y)
        let evaluation = try optimize(count: kernels.count, observations: n, cancellation: cancellation) { logarithms in
            profile(logarithms, design: x, response: subject, kernels: kernels, diagonal: residualDiagonal, df: df,
                    reml: estimation == .reml, determinantCorrection: determinantCorrection)
        }

        let allKernels = kernels + [Kernel(name: "Ошибка", groups: (0..<n).map { [$0] }, diagonal: residualDiagonal)]
        let varianceRatios = evaluation.ratios + [1]
        let componentUnits = effects.map { 1 / $0.scale / $0.scale } + [1]
        let components = zip(varianceRatios, componentUnits).map { $0 * evaluation.variance * $1 }
        let active = varianceRatios.indices.filter { varianceRatios[$0] > 0 }
        let covarianceOfComponents = information(evaluation, active.map { allKernels[$0] })
        let applied = active.map { allKernels[$0].apply(evaluation.leverageDesign) }
        let derivatives = applied.map { evaluation.leverageDesign.multiply($0, transpose: true) }
        let adjusted: MixedMatrix?
        if fixedEffectMethod == .kenwardRoger {
            guard let covarianceOfComponents,
                  let matrix = try adjustedFixedCovariance(evaluation, applied: applied, uncertainty: covarianceOfComponents,
                                                           cancellation: cancellation) else {
                throw SigmaError.invalid("Не удалось оценить поправку Кенварда–Роджера для этой модели.")
            }
            adjusted = matrix
        } else { adjusted = nil }
        let totalVariance = components.reduce(0, +)
        guard totalVariance.isFinite else { throw Statistics.rangeError }
        let variances = components.indices.map { index in
            let standardError = active.firstIndex(of: index).flatMap { i in
                covarianceOfComponents.flatMap {
                    let value = evaluation.variance * sqrt(max(0, $0[i, i])) * componentUnits[index]
                    return value.isFinite ? value : nil
                }
            }
            let z = standardError.flatMap { error -> Double? in
                let value = components[index] / error
                return value.isFinite ? value : nil
            }
            return VarianceComponent(name: allKernels[index].name, variance: components[index],
                                     share: components[index] / totalVariance, standardError: standardError,
                                     z: z, p: z.map { erfc($0 / sqrt(2)) / 2 })
        }
        let inference = Inference(profile: evaluation, derivatives: derivatives, covariance: covarianceOfComponents)
        let coefficients = try design.names.indices.map { index -> Coefficient in
            var contrast = Array(repeating: 0.0, count: width)
            if index == 0 {
                contrast = (0..<width).map { $0 == 0 ? 1 : -centers[$0] / scales[$0] }
            } else { contrast[index] = 1 / scales[index] }
            let estimate = LinearRegression.dot(contrast, evaluation.beta.values) + (index == 0 ? mean : 0)
            let covariance = evaluation.covariance.quadratic(contrast)
            let reportedCovariance = adjusted?.quadratic(contrast) ?? covariance
            let standardError = sqrt(max(0, reportedCovariance * evaluation.variance))
            let degrees = inference.degrees(for: contrast, variance: covariance)
            let ratio = estimate / standardError
            let t = ratio.isFinite ? ratio : nil
            let p = try degrees.flatMap { df in try t.map { 2 * (try StudentT.survival(abs($0), df: df)) } }
            let tail = (1 - confidence) / (interval == .twoSided ? 2 : 1)
            let margin = try degrees.map { try StudentT.inverseSurvival(tail, df: $0) * standardError }
            let lower = interval.includesLower ? margin.map { estimate - $0 } : nil
            let upper = interval.includesUpper ? margin.map { estimate + $0 } : nil
            guard [Optional(estimate), standardError, lower, upper].compactMap({ $0 }).allSatisfy(\.isFinite) else {
                throw Statistics.rangeError
            }
            return Coefficient(name: design.names[index], value: estimate, standardError: standardError, df: degrees,
                               t: t, p: p, lower: lower, upper: upper)
        }
        let fixedTests = try design.groups.map { group -> FixedTest in
            let block = evaluation.covariance.squareBlock(group.range)
            let reportedBlock = adjusted?.squareBlock(group.range) ?? block
            guard let inverse = reportedBlock.inversePositiveDefinite() else { throw rankError }
            let q = group.range.count
            let statistic = inverse.matrix.quadratic(Array(evaluation.beta.values[group.range])) / (evaluation.variance * Double(q))
            guard statistic.isFinite else { throw Statistics.rangeError }
            let degrees: Double?, scale: Double
            if adjusted != nil, q > 1 {
                let moments = inference.kenwardRogerMoments(group.range, block: block)
                degrees = moments?.degrees
                scale = moments?.scale ?? 1
            } else {
                degrees = inference.termDegrees(group.range, block: block)
                scale = 1
            }
            let f = scale * statistic
            guard f.isFinite else { throw Statistics.rangeError }
            let p = try degrees.map { try Statistics.fSurvival(f, numeratorDF: Double(q), denominatorDF: $0) }
            return FixedTest(name: group.name, numeratorDF: q, denominatorDF: degrees, f: f, p: p)
        }
        let fittedMeanCovariance = x.multiply(evaluation.covariance).multiply(x, transposeOther: true)
        let observations = rows.enumerated().map { index, row in
            let diagonal = residualDiagonal?[index] ?? 1
            let conditionalResidual = diagonal * evaluation.residual[index, 0]
            let marginal = mean + evaluation.marginal[index, 0]
            let randomVariance = zip(effects, evaluation.ratios).reduce(0.0) { sum, component in
                let basis = component.0.multiplier(at: index)
                return sum + component.1 * basis * basis
            }
            let marginalVariance = evaluation.variance * (diagonal + randomVariance - fittedMeanCovariance[index, index])
            let conditionalVariance = evaluation.variance * evaluation.projection[index, index]
            return Observation(row: row + 1, observed: observed[index], marginalFit: marginal,
                               conditionalFit: observed[index] - conditionalResidual,
                               marginalStandardized: marginalVariance > 0 ? (observed[index] - marginal) / sqrt(marginalVariance) : nil,
                               conditionalStandardized: conditionalVariance > 0 ? evaluation.residual[index, 0] / sqrt(conditionalVariance) : nil)
        }
        let conditionalSS = zip(evaluation.residual.values.indices, evaluation.residual.values)
            .reduce(0.0) { $0 + $1.1 * $1.1 * (residualDiagonal?[$1.0] ?? 1) }
        let k = Double(allKernels.count + (estimation == .ml ? width : 0))
        let effectiveN = Double(df)
        let predictorByID = Dictionary(uniqueKeysWithValues: predictors.map { ($0.id, $0) })
        let fixedVariables = try fixed.map { column -> PredictionVariable in
            let predictor = predictorByID[column.id]
            let isFactor = column.kind != .numeric || categorical.contains(column.id)
            let numeric = rows.compactMap { row in column.values[row].number }
            let levels = isFactor ? predictor?.levels ?? Set(rows.map { column.values[$0] }).sorted(by: levelOrder) : []
            return PredictionVariable(id: column.id, name: column.name, kind: isFactor ? .factor : .covariate,
                                      levels: levels, average: isFactor ? nil : try Statistics.center(numeric),
                                      minimum: isFactor ? nil : numeric.min(), maximum: isFactor ? nil : numeric.max())
        }
        let randomKeyIDs = Set(effects.flatMap(\.keyIDs))
        let randomVariables = random.map(\.factor).filter { randomKeyIDs.contains($0.id) }.map { column in
            PredictionVariable(id: column.id, name: column.name, kind: .random,
                               levels: Set(rows.map { column.values[$0] }).sorted(by: levelOrder),
                               average: nil, minimum: nil, maximum: nil)
        }
        var meanParents = Dictionary(uniqueKeysWithValues: predictors.compactMap { predictor in
            predictor.nested.map { (predictor.id, $0.ancestorIDs) }
        })
        for columns in grouping where columns.count > 1 { meanParents[columns[0].id] = columns.dropFirst().map(\.id) }
        let predictionModel = PredictionModel(response: response.name, variables: fixedVariables + randomVariables, confidence: confidence,
                                              predictors: predictors, terms: terms, effects: effects, trainingDesign: x.packed,
                                              centers: centers, scales: scales, beta: evaluation.beta.values,
                                              responseCenter: mean, errorVariance: evaluation.variance, ratios: evaluation.ratios,
                                              residual: evaluation.residual.values, componentCovariance: covarianceOfComponents?.packed,
                                              responseID: response.id, explicitTerms: explicitTerms, residualDiagonal: residualDiagonal,
                                              adjustedFixedCovariance: adjusted?.packed, randomModelTerms: termsForRandom,
                                              meanParents: meanParents.isEmpty ? nil : meanParents)
        let randomEstimates = try predictionModel.randomEffectEstimates(projection: evaluation.projection, active: active,
                                                                        uncertainty: covarianceOfComponents, interval: interval,
                                                                        cancellation: cancellation)
        let means: [FittedMean]?
        if meanTerms.isEmpty { means = nil }
        else {
            let fixedTerms = explicitTerms ?? (designFixed.map { RegressionTerm([$0.id]) } + terms)
            let modelTerms = Set((fixedTerms + termsForRandom).map { $0.predictorIDs.sorted() })
            let requested = meanTerms.map { $0.predictorIDs.sorted() }
            guard Set(requested).count == requested.count, requested.allSatisfy(modelTerms.contains) else {
                throw SigmaError.invalid("Для средних выберите разные члены, входящие в модель.")
            }
            let selected = Set(meanTerms.flatMap(\.predictorIDs))
            let covariates = Set(fixedVariables.filter { $0.kind == .covariate }.map(\.id))
            var deviations: [String: Double] = [:]
            for column in fixed where selected.contains(column.id) && covariates.contains(column.id) {
                deviations[column.id] = try Statistics.describe(rows.map { column.values[$0].number }).stdev
            }
            means = try predictionModel.fittedMeans(meanTerms, parents: meanParents, deviations: deviations, interval: interval,
                                                    cancellation: cancellation)
        }
        return Result(estimation: estimation, confidence: confidence, variances: variances, fixedTests: fixedTests,
                      coefficients: coefficients, observations: observations, missing: count - n - (zeroWeights ?? 0), s: sqrt(evaluation.variance),
                      rSquared: max(0, 1 - conditionalSS / totalSS),
                      adjustedRSquared: max(0, 1 - (conditionalSS / totalSS) * Double(n - 1) / Double(n - width)),
                      deviance: evaluation.value,
                      aicc: effectiveN > k + 1 ? evaluation.value + 2 * k + 2 * k * (k + 1) / (effectiveN - k - 1) : nil,
                      bic: evaluation.value + k * log(effectiveN), predictionModel: predictionModel,
                      excludedZeroWeights: zeroWeights, weightColumn: weights?.name,
                      fixedEffectMethod: fixedEffectMethod == .satterthwaite ? nil : fixedEffectMethod,
                      randomEffects: randomEstimates, fittedMeans: means)
    }

    private static func groupingColumns(_ random: [RandomIntercept], fixed: [Column], categorical: Set<String>) throws -> [[Column]] {
        let byID = Dictionary(uniqueKeysWithValues: random.map { ($0.factor.id, $0) })
        let fixedFactors = Set(fixed.filter { $0.kind != .numeric || categorical.contains($0.id) }.map(\.id))
        var visiting: Set<String> = []
        var resolved: [String: [Column]] = [:]
        func expand(_ intercept: RandomIntercept) throws -> [Column] {
            let id = intercept.factor.id
            if let known = resolved[id] { return known }
            guard visiting.insert(id).inserted else { throw SigmaError.invalid("Вложение случайных факторов содержит цикл.") }
            defer { visiting.remove(id) }
            var seen = Set([id])
            var columns = [intercept.factor]
            for parent in intercept.parents {
                let path: [Column]
                if let nested = byID[parent.id] { path = try expand(nested) }
                else {
                    guard fixedFactors.contains(parent.id), let fixedParent = fixed.first(where: { $0.id == parent.id }) else {
                        throw SigmaError.invalid("Родитель вложенного эффекта должен быть выбранным фактором.")
                    }
                    path = [fixedParent]
                }
                columns += path.filter { seen.insert($0.id).inserted }
            }
            resolved[id] = columns
            return columns
        }
        return try random.map(expand)
    }

    private static func levelOrder(_ first: Cell, _ second: Cell) -> Bool {
        if let a = first.number, let b = second.number { return a < b }
        return first.text < second.text
    }

    private static let rankError = SigmaError.invalid("Фиксированные эффекты не образуют независимую модель. Проверьте предикторы и уровни.")
}

extension MixedEffectsModel {
    struct Kernel {
        let name: String
        let groups: [[Int]]
        var diagonal: [Double]? = nil
        var multipliers: [Double]? = nil

        func sameCovariance(as other: Self) -> Bool {
            guard groups == other.groups else { return false }
            if multipliers == other.multipliers { return true }
            return groups.allSatisfy { group in
                guard let reference = group.first(where: { (multipliers?[$0] ?? 1) != 0 }) else {
                    return group.allSatisfy { (other.multipliers?[$0] ?? 1) == 0 }
                }
                let sign = (multipliers?[reference] ?? 1) == (other.multipliers?[reference] ?? 1) ? 1.0 : -1.0
                return group.allSatisfy { (multipliers?[$0] ?? 1) == sign * (other.multipliers?[$0] ?? 1) }
            }
        }

        func add(to matrix: inout MixedMatrix, variance: Double) {
            guard variance != 0 else { return }
            for group in groups {
                for column in group {
                    let factor = variance * (multipliers?[column] ?? 1)
                    for row in group { matrix[row, column] += factor * (multipliers?[row] ?? 1) }
                }
            }
        }

        func apply(_ matrix: MixedMatrix) -> MixedMatrix {
            var result = MixedMatrix(rows: matrix.rows, columns: matrix.columns)
            if let diagonal {
                for column in 0..<matrix.columns {
                    for row in diagonal.indices { result[row, column] = diagonal[row] * matrix[row, column] }
                }
                return result
            }
            for column in 0..<matrix.columns {
                for group in groups {
                    let value = group.reduce(0.0) { $0 + (multipliers?[$1] ?? 1) * matrix[$1, column] }
                    for row in group { result[row, column] = value * (multipliers?[row] ?? 1) }
                }
            }
            return result
        }

        func traceTimes(_ matrix: MixedMatrix) -> Double {
            if let diagonal { return diagonal.indices.reduce(0.0) { $0 + diagonal[$1] * matrix[$1, $1] } }
            var result = 0.0
            for group in groups {
                for column in group {
                    let factor = multipliers?[column] ?? 1
                    for row in group { result += factor * (multipliers?[row] ?? 1) * matrix[row, column] }
                }
            }
            return result
        }
    }
}

private extension MixedEffectsModel {
    struct Profile {
        let value: Double
        let gradient: [Double]
        let ratios: [Double]
        let variance: Double
        let beta: MixedMatrix
        let covariance: MixedMatrix
        let projection: MixedMatrix
        let traceBasis: MixedMatrix
        let leverageDesign: MixedMatrix
        let residual: MixedMatrix
        let marginal: MixedMatrix
    }

    static func profile(_ logarithms: [Double], design x: MixedMatrix, response y: MixedMatrix, kernels: [Kernel],
                        diagonal: [Double]?, df: Int, reml: Bool, determinantCorrection: Double) -> Profile? {
        let ratios = logarithms.map { expm1($0) }
        var h = MixedMatrix.identity(x.rows)
        if let diagonal { for i in diagonal.indices { h[i, i] = diagonal[i] } }
        for (kernel, ratio) in zip(kernels, ratios) { kernel.add(to: &h, variance: ratio) }
        guard let inverseH = h.inversePositiveDefinite() else { return nil }
        let hx = inverseH.matrix.multiply(x)
        guard let c = x.multiply(hx, transpose: true).inversePositiveDefinite() else { return nil }
        let l = hx.multiply(c.matrix)
        let beta = l.multiply(y, transpose: true)
        let marginal = x.multiply(beta)
        let error = y.subtract(marginal)
        let residual = inverseH.matrix.multiply(error)
        let variance = LinearRegression.dot(residual.values, error.values) / Double(df)
        guard variance > 0, variance.isFinite else { return nil }
        let projection = inverseH.matrix.subtract(l.multiply(hx, transposeOther: true))
        let traceBasis = reml ? projection : inverseH.matrix
        let logLikelihood = Double(df) * (log(2 * Double.pi) + log(variance) + 1)
        let determinant = reml ? inverseH.logDeterminant + c.logDeterminant + determinantCorrection : inverseH.logDeterminant
        let objective = logLikelihood + determinant
        let gradient: [Double] = kernels.indices.map { index in
            let applied = kernels[index].apply(residual)
            let quadratic = LinearRegression.dot(applied.values, residual.values)
            let score = kernels[index].traceTimes(traceBasis) - quadratic / variance
            return (1 + ratios[index]) * score
        }
        guard objective.isFinite, gradient.allSatisfy(\.isFinite) else { return nil }
        return Profile(value: objective, gradient: gradient, ratios: ratios, variance: variance, beta: beta,
                       covariance: c.matrix, projection: projection, traceBasis: traceBasis, leverageDesign: l,
                       residual: residual, marginal: marginal)
    }

    static func information(_ fit: Profile, _ kernels: [Kernel]) -> MixedMatrix? {
        let residuals = kernels.map { $0.apply(fit.residual) }
        let projected = residuals.map { fit.projection.multiply($0) }
        let matrices = kernels.map { $0.apply(fit.traceBasis) }
        var information = MixedMatrix(rows: kernels.count, columns: kernels.count)
        for i in kernels.indices {
            for j in 0...i {
                // Work in units of the estimated residual variance to keep the information matrix scaled.
                let trace = matrices[i].traceProduct(matrices[j])
                let quadratic = LinearRegression.dot(residuals[i].values, projected[j].values)
                let value = quadratic / fit.variance - trace / 2
                information[i, j] = value
                information[j, i] = value
            }
        }
        return information.inversePositiveDefinite()?.matrix
    }

    static func adjustedFixedCovariance(_ fit: Profile, applied: [MixedMatrix], uncertainty: MixedMatrix,
                                        cancellation: () throws -> Void) rethrows -> MixedMatrix? {
        // H is V divided by the residual variance. In these units the adjustment uses
        // (K_r H⁻¹ X C)′ P (K_s H⁻¹ X C), with C = (X′ H⁻¹ X)⁻¹ and P the GLS projection.
        var adjusted = fit.covariance
        for i in applied.indices {
            try cancellation()
            let projected = fit.projection.multiply(applied[i])
            for j in 0...i {
                let term = applied[j].multiply(projected, transpose: true)
                let weight = 2 * uncertainty[i, j]
                for column in 0..<adjusted.columns {
                    for row in column..<adjusted.rows {
                        let sum = term[row, column] + term[column, row]
                        adjusted[row, column] += weight * (i == j ? sum / 2 : sum)
                        adjusted[column, row] = adjusted[row, column]
                    }
                }
            }
        }
        return adjusted.values.allSatisfy(\.isFinite) ? adjusted : nil
    }

    struct Inference {
        let profile: Profile
        let derivatives: [MixedMatrix]
        let covariance: MixedMatrix?

        func degrees(for contrast: [Double], variance: Double) -> Double? {
            guard let covariance, variance > 0 else { return nil }
            let gradient = derivatives.map { $0.quadratic(contrast) }
            let error = covariance.quadratic(gradient)
            let df = 2 * variance * variance / error
            return error > 0 && df.isFinite && df > 0 ? df : nil
        }

        func termDegrees(_ range: Range<Int>, block: MixedMatrix) -> Double? {
            if range.count == 1 {
                var contrast = Array(repeating: 0.0, count: profile.beta.rows)
                contrast[range.lowerBound] = 1
                return degrees(for: contrast, variance: block[0, 0])
            }
            guard let spectrum = block.spectralDecomposition(), covariance != nil else { return nil }
            var ratios = 0.0
            for index in range.indices {
                var contrast = Array(repeating: 0.0, count: profile.beta.rows)
                let column = index - range.lowerBound
                for row in range { contrast[row] = spectrum.vectors[row - range.lowerBound, column] }
                guard let df = degrees(for: contrast, variance: spectrum.values[column]) else { return nil }
                if df > 2 { ratios += df / (df - 2) }
            }
            let rank = Double(range.count)
            return ratios > rank ? 2 * ratios / (ratios - rank) : 1
        }

        func kenwardRogerMoments(_ range: Range<Int>, block: MixedMatrix) -> (degrees: Double, scale: Double)? {
            guard let covariance, let inverse = block.inversePositiveDefinite()?.matrix else { return nil }
            let moments = derivatives.map { inverse.multiply($0.squareBlock(range)) }
            let traces = moments.map { matrix in (0..<matrix.rows).reduce(0.0) { $0 + matrix[$1, $1] } }
            let a1 = covariance.quadratic(traces)
            var a2 = 0.0
            for i in moments.indices {
                for j in 0...i {
                    a2 += (i == j ? 1 : 2) * covariance[i, j] * moments[i].traceProduct(moments[j])
                }
            }
            guard a2 > 0 else { return nil }
            let q = Double(range.count)
            let b = (a1 + 6 * a2) / (2 * q)
            let g = ((q + 1) * a1 - (q + 4) * a2) / ((q + 2) * a2)
            let divisor = 3 * q + 2 * (1 - g)
            let c1 = g / divisor, c2 = (q - g) / divisor, c3 = (q + 2 - g) / divisor
            let normalized = 1 - a2 / q
            let v1 = 1 - c2 * b
            let numerator = (1 + c1 * b) * normalized * normalized
            let denominator = v1 * v1 * (1 - c3 * b)
            let df = 4 + (q + 2) * denominator / (numerator - denominator)
            guard df.isFinite, df > 0 else { return nil }
            let scale = df > 2 && normalized > 0 ? df * normalized / (df - 2) : 1
            return scale.isFinite ? (df, scale) : nil
        }
    }

    static func optimize(count: Int, observations: Int, cancellation: () throws -> Void,
                         evaluate: ([Double]) -> Profile?) throws -> Profile {
        let upper = log1p(1e8)
        let tolerance = 1e-8 * Double(observations)
        var best: Profile?
        var hadValidFit = false
        let ones = MixedMatrix.identity(count)
        for start in [0.0, log(2)] {
            var position = Array(repeating: start, count: count)
            guard var current = evaluate(position) else { continue }
            hadValidFit = true
            var inverse = ones
            var converged = false
            for _ in 0..<140 {
                try cancellation()
                let projected = position.indices.map { index in
                    position[index] == 0 && current.gradient[index] > 0 ? 0 : current.gradient[index]
                }
                let peak = projected.map(abs).max() ?? 0
                if peak < tolerance {
                    converged = true
                    break
                }
                var direction = inverse.multiply(MixedMatrix(column: projected)).values.map { -$0 }
                for i in position.indices where projected[i] == 0 || (position[i] == 0 && direction[i] < 0) { direction[i] = 0 }
                if LinearRegression.dot(current.gradient, direction) >= 0 {
                    inverse = ones
                    direction = projected.map { -$0 }
                }
                let length = max(1, (direction.map(abs).max() ?? 0) / 3)
                direction = direction.map { $0 / length }
                var step = 1.0
                var improvement: (point: [Double], profile: Profile)?
                while step > 1e-11 {
                    try cancellation()
                    let trial = zip(position, direction).map { min(upper, max(0, $0 + step * $1)) }
                    let change = zip(trial, position).map { $0 - $1 }
                    let decrease = LinearRegression.dot(current.gradient, change)
                    if decrease < 0, let candidate = evaluate(trial),
                       candidate.value <= current.value + 1e-4 * decrease {
                        improvement = (trial, candidate)
                        break
                    }
                    step /= 2
                }
                guard let improvement else {
                    converged = peak < 30 * tolerance
                    break
                }
                let displacement = zip(improvement.point, position).map { $0 - $1 }
                let gradientChange = zip(improvement.profile.gradient, current.gradient).map { $0 - $1 }
                let curvature = LinearRegression.dot(displacement, gradientChange)
                if curvature > 1e-14 {
                    let applied = inverse.multiply(MixedMatrix(column: gradientChange)).values
                    let scale = (curvature + LinearRegression.dot(gradientChange, applied)) / (curvature * curvature)
                    for i in position.indices {
                        for j in position.indices {
                            inverse[i, j] += scale * displacement[i] * displacement[j]
                                - (displacement[i] * applied[j] + applied[i] * displacement[j]) / curvature
                        }
                    }
                } else { inverse = ones }
                position = improvement.point
                current = improvement.profile
            }
            if converged, best.map({ current.value < $0.value }) ?? true { best = current }
        }
        guard let best else {
            if !hadValidFit { throw rankError }
            throw SigmaError.invalid("Оценки компонентов дисперсии не сошлись. Проверьте структуру случайных факторов.")
        }
        return best
    }
}
