import Accelerate
import Foundation

public enum RegressionFactorCoding: String, Codable, Sendable {
    case reference, effects
}

public struct RegressionTerm: Codable, Hashable, Sendable {
    public let predictorIDs: [String]

    public init(_ predictorIDs: [String]) { self.predictorIDs = predictorIDs }
}

public struct RegressionNesting: Hashable, Sendable {
    public let predictorID: String
    public let parentIDs: [String]

    public init(_ predictorID: String, within parentIDs: [String]) {
        self.predictorID = predictorID
        self.parentIDs = parentIDs
    }
}

public struct RegressionNestedLevels: Codable, Equatable, Sendable {
    public struct Group: Codable, Equatable, Sendable {
        public let parentLevels: [Cell]
        public let levels: [Cell]
    }

    public let ancestorIDs: [String]
    public let groups: [Group]
}

public struct RegressionPredictor: Codable, Equatable, Identifiable, Sendable {
    public let id: String
    public let name: String
    public let levels: [Cell]
    public let coding: RegressionFactorCoding?
    public let nested: RegressionNestedLevels?
    public var isCategorical: Bool { !levels.isEmpty }
    public var referenceLevel: Cell? { coding == .effects ? nil : levels.first }
    var width: Int {
        if let nested { return nested.groups.reduce(0) { $0 + max(0, $1.levels.count - 1) } }
        return isCategorical ? levels.count - 1 : 1
    }

    fileprivate func codedLevels(_ levels: [Cell]) -> ArraySlice<Cell> {
        coding == .effects ? levels.dropLast() : levels.dropFirst()
    }

    func encode(_ value: Cell, parents: [Cell] = []) throws -> [Double] {
        if let nested {
            guard let group = nested.groups.firstIndex(where: { $0.parentLevels == parents && $0.levels.contains(value) }) else {
                throw SigmaError.invalid("Уровень «\(value.text)» фактора «\(name)» отсутствует в выбранной группе.")
            }
            return nested.groups.enumerated().flatMap { index, block in
                index == group ? encodeLevels(value, in: block.levels) : Array(repeating: 0, count: max(0, block.levels.count - 1))
            }
        }
        if isCategorical {
            guard levels.contains(value) else { throw SigmaError.invalid("Неизвестный уровень предиктора «\(name)».") }
            return encodeLevels(value, in: levels)
        }
        guard let number = value.number, number.isFinite else {
            throw SigmaError.invalid("Укажите числовое значение предиктора «\(name)».")
        }
        return [number]
    }

    private func encodeLevels(_ value: Cell, in levels: [Cell]) -> [Double] {
        if coding == .effects, value == levels.last { return Array(repeating: -1, count: levels.count - 1) }
        return codedLevels(levels).map { $0 == value ? 1 : 0 }
    }
}

public struct RegressionPrediction: Codable, Equatable, Sendable {
    public let value: Double
    public let standardError: Double
    public let meanLower: Double
    public let meanUpper: Double
    public let predictionLower: Double
    public let predictionUpper: Double
}

public struct RegressionCoefficient: Codable, Equatable, Sendable {
    public let term: String
    public let estimate: Double
    public let standardError: Double
    public let t: Double?
    public let p: Double?
    public let lower: Double
    public let upper: Double
    public let vif: Double?
}

public struct RegressionANOVARow: Codable, Equatable, Sendable {
    public let source: String
    public let df: Int
    public let sumSquares: Double
    public let meanSquare: Double?
    public let f: Double?
    public let p: Double?
    public internal(set) var sequentialSumSquares: Double? = nil

    // Common scale for custom F ratios when dividing rounded MS would change the test.
    internal var scaledMeanSquare: Double? = nil

    fileprivate func inWorksheetUnits(_ scale: Double, resolution: Double = 0) throws -> Self {
        guard scale != 1 else { return self }
        func restored(_ x: Double) -> Double? {
            x > 0 && x / scale == 0 ? nil : x / scale
        }
        let ss = sumSquares / scale
        guard ss > 0 || sumSquares <= resolution else {
            throw SigmaError.invalid("Сумма квадратов выходит за числовой диапазон. Измените единицы отклика.")
        }
        return Self(source: source, df: df, sumSquares: ss, meanSquare: meanSquare.flatMap(restored),
                    f: f, p: p, sequentialSumSquares: sequentialSumSquares.flatMap(restored),
                    scaledMeanSquare: meanSquare)
    }
}

public struct RegressionMarginalMean: Codable, Equatable, Sendable {
    public let factor: String
    public let level: Cell
    public let context: String?
    public let prediction: RegressionPrediction
}

public struct RegressionObservation: Codable, Equatable, Identifiable, Sendable {
    public let row: Int
    public let fitted: Double
    public let residual: Double
    public let standardizedResidual: Double?
    public let leverage: Double
    public let cooksDistance: Double?
    public var id: Int { row }
}

public struct LinearRegressionModel: Codable, Equatable, Sendable {
    struct InputCoding: Codable, Equatable, Sendable {
        let midpoint: Double
        let halfSpan: Double

        init(origin: Double) {
            midpoint = origin
            halfSpan = 1
        }

        init?(low: Double, high: Double) {
            midpoint = low / 2 + high / 2
            halfSpan = high / 2 - low / 2
            guard midpoint.isFinite, halfSpan.isFinite, halfSpan != 0 else { return nil }
        }

        func encode(_ input: Cell) throws -> Cell {
            guard let value = input.number, value.isFinite else {
                throw SigmaError.invalid("Укажите числовое значение непрерывного фактора.")
            }
            let coded = (value - midpoint) / halfSpan
            guard coded.isFinite else { throw Statistics.rangeError }
            return .number(coded)
        }
    }

    public let response: String
    public internal(set) var predictors: [RegressionPredictor]
    public let confidence: Double
    public let additionalTerms: [RegressionTerm]?
    public let explicitTerms: [RegressionTerm]?
    public let weightColumn: String?
    fileprivate let yCenter: Double
    fileprivate let centers: [Double]
    fileprivate let scales: [Double]
    fileprivate let coefficients: [Double]
    fileprivate let inverse: [[Double]]
    fileprivate let s: Double
    fileprivate let critical: Double
    var surfaceCoding: [String: InputCoding]? = nil
    public internal(set) var responsePower: Double? = nil
    public internal(set) var responseColumnID: String? = nil
    var omitsConstant: Bool? = nil
    var savedIntervalKind: PredictionIntervalKind? = nil
    var comparisonErrorDF: Int? = nil
    var comparisonCovariateMeans: [String: Double]? = nil
    var factorialProjection: FactorialAnalysis.PredictionProjection? = nil
    var variabilityCountsColumnID: String? = nil
    var variabilityUsesMLE: Bool? = nil
    fileprivate var refinement: RegressionCorrection? = nil
    public var hasConstant: Bool { omitsConstant != true }
    public var intervalKind: PredictionIntervalKind { savedIntervalKind ?? .twoSided }
    public var acceptsSurfaceInputs: Bool { surfaceCoding != nil }

    func usingFactorialDesign(_ inputs: FactorialAnalysis.PredictionInputs) -> Self {
        Self(response: response, predictors: inputs.predictors, confidence: confidence,
             additionalTerms: nil, explicitTerms: inputs.terms, weightColumn: weightColumn,
             yCenter: yCenter, centers: centers, scales: scales, coefficients: coefficients,
             inverse: inverse, s: s, critical: critical, surfaceCoding: inputs.coding,
             responseColumnID: responseColumnID, savedIntervalKind: savedIntervalKind,
             comparisonErrorDF: comparisonErrorDF,
             comparisonCovariateMeans: inputs.covariateMeans.isEmpty ? nil : inputs.covariateMeans,
             factorialProjection: inputs.projection, variabilityUsesMLE: variabilityUsesMLE)
    }

    func leastSquaresExportParameters() -> (estimates: [Double], covariance: MixedMatrix, variance: Double)? {
        let width = coefficients.count
        // A native least-squares record cannot retain the low coefficient and
        // direction parts. Export data and the report with the usual warning.
        guard refinement == nil, hasConstant, width > 1, width <= LikelihoodRegression.maxParameters, centers.count == width, scales.count == width,
              scales.allSatisfy({ $0.isFinite && $0 > 0 }), inverse.count == width,
              inverse.allSatisfy({ $0.count == width }) else { return nil }
        var estimates = zip(coefficients, scales).map { $0 / $1 }
        estimates[0] = Statistics.compensatedSum([yCenter, estimates[0], -LinearRegression.dot(centers, estimates)])
        var factor = MixedMatrix(rows: width, columns: width)
        for i in 0..<width {
            for j in 0..<width { factor[i, j] = inverse[i][j] / scales[i] }
        }
        for j in 0..<width {
            for i in 1..<width { factor[0, j] -= centers[i] * factor[i, j] }
        }
        let covariance = factor.multiply(factor, transposeOther: true)
        let variance = s * s
        guard estimates.allSatisfy(\.isFinite), covariance.values.allSatisfy(\.isFinite),
              variance.isFinite, variance > 0 else { return nil }
        return (estimates, covariance, variance)
    }

    static func restoredLeastSquares(response: String, predictors: [RegressionPredictor], terms: [RegressionTerm],
                                coefficients: [Double], inverseCrossProduct: [[Double]], confidence: Double, errorDF: Int,
                                meanSquareError: Double, coding: [String: InputCoding]?, responsePower: Double?)
        throws -> LinearRegressionModel {
        let width = coefficients.count
        guard inverseCrossProduct.count == width else { throw Statistics.rangeError }
        let inverse = try predictionInverse(inverseCrossProduct)
        let critical = try StudentT.inverseSurvival((1 - confidence) / 2, df: Double(errorDF))
        return LinearRegressionModel(response: response, predictors: predictors, confidence: confidence,
                                     additionalTerms: nil, explicitTerms: terms, weightColumn: nil, yCenter: 0,
                                     centers: Array(repeating: 0, count: width), scales: Array(repeating: 1, count: width),
                                     coefficients: coefficients, inverse: inverse, s: sqrt(meanSquareError), critical: critical,
                                     surfaceCoding: coding, responsePower: responsePower, comparisonErrorDF: errorDF)
    }

    static func variabilityLikelihoodModel(response: Column, predictors: [RegressionPredictor], coefficients: [Double],
                                           covariance: MixedMatrix, centers: [Double], scales: [Double], offset: Double,
                                           confidence: Double, interval: PredictionIntervalKind, errorDF: Int) throws -> Self {
        let packed = (0..<covariance.rows).map { row in (0..<covariance.columns).map { covariance[row, $0] } }
        let inverse = try predictionInverse(packed)
        let critical = -Statistics.normalQuantile((1 - confidence) / (interval == .twoSided ? 2 : 1))
        return Self(response: response.name, predictors: predictors, confidence: confidence, additionalTerms: nil,
                    explicitTerms: nil, weightColumn: nil, yCenter: offset, centers: centers, scales: scales,
                    coefficients: coefficients, inverse: inverse, s: 1, critical: critical,
                    responseColumnID: response.id, savedIntervalKind: interval == .twoSided ? nil : interval,
                    comparisonErrorDF: errorDF, variabilityUsesMLE: true)
    }

    private static func predictionInverse(_ covariance: [[Double]]) throws -> [[Double]] {
        let width = covariance.count
        guard covariance.count == width, covariance.allSatisfy({ $0.count == width }) else {
            throw SigmaError.invalid("Повреждена матрица сохранённой модели.")
        }
        // Prediction uses the upper triangular inverse from QR, so recover U with (X'X)^-1 = U U'.
        var inverse = Array(repeating: Array(repeating: 0.0, count: width), count: width)
        for column in (0..<width).reversed() {
            for row in (0...column).reversed() {
                var value = covariance[row][column]
                for k in (column + 1)..<width { value -= inverse[row][k] * inverse[column][k] }
                if row == column {
                    guard value.isFinite, value > 0 else { throw Statistics.rangeError }
                    inverse[row][column] = sqrt(value)
                } else {
                    inverse[row][column] = value / inverse[column][column]
                }
            }
        }
        return inverse
    }

    public func predict(_ values: [Cell]) throws -> RegressionPrediction {
        guard variabilityCountsColumnID == nil else {
            throw SigmaError.invalid("Для модели вариации используйте прогноз с доверительным интервалом через PredictionFit.")
        }
        let fit = try predictionKernel()(values, 1)
        guard responsePower != nil else { return fit }
        return try RegressionPrediction(value: originalResponse(fit.value), standardError: fit.standardError,
                                        meanLower: originalResponse(fit.meanLower), meanUpper: originalResponse(fit.meanUpper),
                                        predictionLower: originalResponse(fit.predictionLower),
                                        predictionUpper: originalResponse(fit.predictionUpper))
    }

    func batchPredictionEvaluator(confidence level: Double, interval: PredictionIntervalKind, errorDF: Int?, center: Bool = false) throws
        -> ([Cell], Double) throws -> GeneralizedPredictionBatch.Estimate {
        let tail = (1 - level) / (interval == .twoSided ? 2 : 1)
        guard tail > 0, level > 0 else { throw Statistics.rangeError }
        let quantile: Double
        if level == confidence && interval == intervalKind { quantile = critical }
        else if variabilityUsesMLE == true { quantile = -Statistics.normalQuantile(tail) }
        else if let errorDF, errorDF > 0 {
            quantile = try StudentT.inverseSurvival(tail, df: Double(errorDF))
        } else {
            throw SigmaError.invalid("В модели нет степеней свободы для пересчёта интервала.")
        }
        let evaluate = try predictionKernel(critical: quantile, center: center)
        let hasPredictionInterval = variabilityCountsColumnID == nil
        return { values, weight in
            let fit = try evaluate(values, weight)
            return try .init(fit: originalResponse(fit.value), standardError: fit.standardError,
                             lower: interval.includesLower ? try? originalResponse(fit.meanLower) : nil,
                             upper: interval.includesUpper ? try? originalResponse(fit.meanUpper) : nil,
                             predictionLower: hasPredictionInterval && interval.includesLower ? try? originalResponse(fit.predictionLower) : nil,
                             predictionUpper: hasPredictionInterval && interval.includesUpper ? try? originalResponse(fit.predictionUpper) : nil,
                             modelScale: responsePower == nil ? nil : fit)
        }
    }

    private func predictionKernel(critical: Double? = nil, center: Bool = false) throws -> ([Cell], Double) throws -> RegressionPrediction {
        let encode = try predictionRowEncoder(center: center)
        return { values, weight in
            try predict(raw: encode(values), critical: critical, weight: weight)
        }
    }

    var diagnosticParameterCount: Int { coefficients.count }

    func validateSurfaceFit(width: Int) throws {
        guard (1...2_000).contains(width), coefficients.count == width, hasConstant,
              inverse.count == width, inverse.allSatisfy({ $0.count == width }),
              scales.allSatisfy({ $0.isFinite && $0 > 0 }), s >= 0, critical >= 0,
              confidence > 0, confidence < 1, factorialProjection == nil,
              predictors.allSatisfy({ $0.nested == nil }),
              surfaceCoding?.values.allSatisfy({ $0.halfSpan != 0 }) != false
        else { throw WorkbookReading.archiveError }
        _ = try responseEvaluator()
    }

    func worksheetDiagnostics(response: Column, in sheet: Worksheet, rows: IndexSet, cancellation: () throws -> Void) rethrows
        -> [RegressionObservation]? {
        let inputs = predictors.compactMap { predictor in sheet.columns.first { $0.id == predictor.id } }
        let weights = weightColumn.flatMap { name in
            sheet.columns.first { $0.id == name || $0.name.caseInsensitiveCompare(name) == .orderedSame }
        }
        let width = coefficients.count
        guard inputs.count == predictors.count, weightColumn == nil || weights != nil,
              width > 0, centers.count == width, scales.count == width, inverse.count == width,
              inverse.allSatisfy({ $0.count == width }), let encode = try? predictionRowEncoder() else { return nil }
        var diagnostics: [RegressionObservation] = []
        diagnostics.reserveCapacity(rows.count)
        for (index, row) in rows.enumerated() {
            if index.isMultiple(of: 256) { try cancellation() }
            let weight = weights.map { $0.values[row] } ?? .number(1)
            guard var measured = response.values[row].number, measured.isFinite,
                  let weightsValue = weight.number, weightsValue.isFinite, weightsValue > 0,
                  let raw = try? encode(inputs.map { $0.values[row] }) else { return nil }
            if let power = responsePower {
                guard measured > 0 else { return nil }
                measured = power == 0 ? log(measured) : pow(measured, power) * (power < 0 ? -1 : 1)
            }
            let scaled = raw.indices.map { (raw[$0] - centers[$0]) / scales[$0] }
            let (fitted, low) = fittedParts(scaled, raw: raw)
            let residual = (measured - fitted) - low
            let h = refinement?.leverage(scaled, subtractionTail(raw), inverse: inverse)
                ?? LinearRegression.leverage(scaled, inverse: inverse)
            guard fitted.isFinite, residual.isFinite, h.isFinite else { return nil }
            let leverage = min(1, weightsValue * h)
            let remainder = 1 - leverage
            let standardized = remainder > 1e-12 && s > 0 ? residual * sqrt(weightsValue) / (s * sqrt(remainder)) : nil
            diagnostics.append(RegressionObservation(row: row + 1, fitted: fitted, residual: residual,
                standardizedResidual: standardized.flatMap { $0.isFinite ? $0 : nil }, leverage: leverage, cooksDistance: nil))
        }
        return diagnostics
    }

    func responseEvaluator(center: Bool = false) throws -> ([Cell]) throws -> Double {
        let error = SigmaError.invalid("Сохранённая модель повреждена.")
        guard centers.count == coefficients.count, scales.count == coefficients.count else { throw error }
        let encode = try predictionRowEncoder(center: center)
        return { values in
            let row = try encode(values)
            let scaled = row.indices.map { (row[$0] - centers[$0]) / scales[$0] }
            return try originalResponse(fittedParts(scaled, raw: row).0)
        }
    }

    private func predictionRowEncoder(center: Bool = false) throws -> ([Cell]) throws -> [Double] {
        let error = SigmaError.invalid("Сохранённая модель повреждена.")
        let limit = factorialProjection?.width ?? coefficients.count
        guard (1...2_000).contains(limit) || factorialProjection == nil else { throw error }
        let layout = try RegressionDesign(predictors: predictors, terms: additionalTerms ?? [], limit: limit,
                                          limitError: error, explicitTerms: explicitTerms, includeConstant: hasConstant)
        guard factorialProjection?.validate(layoutWidth: layout.names.count, fittedWidth: coefficients.count)
                ?? (layout.names.count == coefficients.count) else { throw error }
        return { values in
            guard values.count == predictors.count else { throw SigmaError.invalid("Укажите значение для каждого предиктора.") }
            let inputs = try zip(predictors, values).map { predictor, value in
                try surfaceCoding?[predictor.id]?.encode(value) ?? value
            }
            let row = try layout.row(layout.encode(inputs))
            return factorialProjection?.project(row, center: center) ?? row
        }
    }

    func originalResponse(_ value: Double) throws -> Double {
        guard let power = responsePower else {
            guard value.isFinite else { throw Statistics.rangeError }
            return value
        }
        let base = power < 0 ? -value : value
        let original = power == 0 ? exp(value) : pow(base, 1 / power)
        guard (power == 0 || base >= 0), original.isFinite else { throw Statistics.rangeError }
        return original
    }

    // Native models keep an offset in yCenter. Imported models can carry it in
    // the intercept. Preserve the low part until a residual or bound is formed.
    // Refined scales are powers of two. Subtraction is exact for training
    // points in the local coordinates, but extrapolation can lose a bit.
    private func subtractionTail(_ raw: [Double]) -> [Double] {
        raw.indices.map { i in
            let a = raw[i], b = centers[i], d = a - b
            return (abs(a) >= abs(b) ? (a - d) - b : (-b - d) + a) / scales[i]
        }
    }

    fileprivate func fittedParts(_ design: [Double], raw: [Double]) -> (Double, Double) {
        if let refinement { return refinement.projection(design, subtractionTail(raw), coefficients, refinement.coefficients) }
        var sum = yCenter
        var low = 0.0
        var normalization = Statistics.Expansion()
        for i in design.indices {
            let x = design[i], coefficient = coefficients[i]
            // Carry the error of centering and dividing through the dot
            // product. A large slope magnifies even one lost bit in x.
            let delta = raw[i] - centers[i]
            let tail = abs(raw[i]) >= abs(centers[i]) ? (raw[i] - delta) - centers[i] : (-centers[i] - delta) + raw[i]
            let remainder = delta.addingProduct(-x, scales[i]) + tail
            if remainder != 0 { normalization.addProduct(remainder / scales[i], coefficient) }
            let product = x * coefficient
            // Recover multiplication error as well as addition error when terms cancel.
            low += (-product).addingProduct(x, coefficient)
            let next = sum + product
            low += abs(sum) >= abs(product) ? (sum - next) + product : (product - next) + sum
            sum = next
        }
        // Opposite corrections can be far larger than the intercept.
        // Leave nearly dependent designs on the same path as the fit.
        if normalization.parts.isEmpty || !LinearRegression.canRefine(inverse) {
            return Statistics.sumParts([sum, low])
        }
        return Statistics.sumParts([sum, low] + normalization.parts)
    }

    func predict(raw: [Double], critical quantile: Double? = nil, weight: Double = 1) throws -> RegressionPrediction {
        let width = raw.count
        guard coefficients.count == width, centers.count == width, scales.count == width,
              inverse.count == width, inverse.allSatisfy({ $0.count == width }) else {
            throw SigmaError.invalid("Сохранённая модель повреждена.")
        }
        let design = raw.indices.map { (raw[$0] - centers[$0]) / scales[$0] }
        let (value, residual) = fittedParts(design, raw: raw)
        let h = refinement?.leverage(design, subtractionTail(raw), inverse: inverse)
            ?? LinearRegression.leverage(design, inverse: inverse)
        let se = s * sqrt(h)
        guard weight.isFinite, weight > 0 else { throw Statistics.rangeError }
        let t = quantile ?? critical
        let predictionSE = s * sqrt(1 / weight + h)
        let bounds = [Statistics.confidenceLimit(value, residual: residual, multiple: -t, se: se),
                      Statistics.confidenceLimit(value, residual: residual, multiple: t, se: se),
                      Statistics.confidenceLimit(value, residual: residual, multiple: -t, se: predictionSE),
                      Statistics.confidenceLimit(value, residual: residual, multiple: t, se: predictionSE)]
        guard bounds.allSatisfy(\.isFinite), se.isFinite, value.isFinite else { throw Statistics.rangeError }
        return RegressionPrediction(value: value, standardError: se, meanLower: bounds[0], meanUpper: bounds[1],
                                    predictionLower: bounds[2], predictionUpper: bounds[3])
    }

    var comparisonTerms: [RegressionTerm] {
        let factors = Set(predictors.filter(\.isCategorical).map(\.id))
        return modelTerms.filter { Set($0.predictorIDs).isSubset(of: factors) }
    }

    var modelTerms: [RegressionTerm] {
        explicitTerms ?? (predictors.map { RegressionTerm([$0.id]) } + (additionalTerms ?? []))
    }

    func factorialMeanEvaluator(in sheet: Worksheet, fitted: LinearRegressionResult?,
                                levels: [String: [Cell]], fixedMeans: [String: Double]? = nil) throws -> ([String: Cell], Bool) throws -> Double {
        let error = SigmaError.invalid("Для факторных графиков нужна сохранённая модель без вложенных факторов.")
        let width = coefficients.count
        let limit = factorialProjection?.width ?? width
        guard (1...2_000).contains(limit), centers.count == width, scales.count == width,
              scales.allSatisfy({ $0.isFinite && $0 > 0 }),
              predictors.allSatisfy({ $0.nested == nil }), Set(predictors.map(\.id)).count == predictors.count,
              modelTerms.allSatisfy({ term in predictors.allSatisfy { p in (levels[p.id] == nil && !p.isCategorical) || term.predictorIDs.filter { $0 == p.id }.count <= 1 } }) else { throw error }
        let design = try RegressionDesign(predictors: predictors, terms: additionalTerms ?? [], limit: limit,
                                          limitError: error, explicitTerms: explicitTerms, includeConstant: hasConstant)
        guard factorialProjection?.validate(layoutWidth: design.names.count, fittedWidth: width)
                ?? (design.names.count == width) else { throw error }
        let covariates = predictors.filter { !$0.isCategorical && levels[$0.id] == nil }
        let averages: [String: Double] = covariates.isEmpty ? [:]
            : try fixedMeans ?? comparisonMeans(in: sheet, fitted: fitted, errorDF: fitted?.errorDF ?? comparisonErrorDF ?? 0)
        func encode(_ value: Cell, for predictor: RegressionPredictor) throws -> [Double] {
            try predictor.encode(surfaceCoding?[predictor.id]?.encode(value) ?? value)
        }
        let marginal = try predictors.map { predictor in
            let values = levels[predictor.id] ?? predictor.levels
            if values.isEmpty {
                guard let mean = averages[predictor.id] else { throw error }
                return try encode(.number(mean), for: predictor)
            }
            // With distinct factors in every term, the balanced mean of a product is the product of the means.
            let rows = try values.map { try encode($0, for: predictor) }
            return try (0..<predictor.width).map { column in
                try Statistics.center(rows.map { $0[column] })
            }
        }
        return { settings, center in
            let inputs = try predictors.enumerated().map { index, predictor in
                try settings[predictor.id].map { try encode($0, for: predictor) } ?? marginal[index]
            }
            let raw = design.row(inputs)
            let row = factorialProjection?.project(raw, center: center) ?? raw
            let scaled = row.indices.map { (row[$0] - centers[$0]) / scales[$0] }
            return try originalResponse(fittedParts(scaled, raw: row).0)
        }
    }

    func comparisonFactors(for term: RegressionTerm) -> [MixedEffectsModel.PredictionVariable] {
        let ids = Set(term.predictorIDs)
        let required = ids.union(predictors.filter { ids.contains($0.id) }.flatMap { $0.nested?.ancestorIDs ?? [] })
        return predictors.filter { required.contains($0.id) }.map {
            .init(id: $0.id, name: $0.name, kind: .factor, levels: $0.levels, average: nil, minimum: nil, maximum: nil)
        }
    }

    func compare(in sheet: Worksheet, fitted: LinearRegressionResult?, terms: [RegressionTerm],
                 methods: [MixedEffectsModel.ComparisonMethod], controls: [String: Cell], alternative: Alternative,
                 confidence: Double, showIntervals: Bool, cancellation: () throws -> Void) throws -> MixedEffectsModel.ComparisonReport {
        let error = SigmaError.invalid("Для сравнения укажите категориальные члены сохранённой модели.")
        let withControl = !controls.isEmpty
        let requested = terms.map { $0.predictorIDs.sorted() }
        let available = Set(comparisonTerms.map { $0.predictorIDs.sorted() })
        guard !requested.isEmpty, Set(requested).count == requested.count, requested.allSatisfy(available.contains),
              !methods.isEmpty, Set(methods).count == methods.count, confidence > 0, confidence < 1,
              withControl || alternative == .twoSided, methods.allSatisfy({ withControl ? $0 != .tukey : $0 != .dunnett }),
              let df = fitted?.errorDF ?? comparisonErrorDF, df > 0, s.isFinite, s > 0 else { throw error }
        if predictors.contains(where: { $0.isCategorical && $0.coding == .reference }) {
            let members = Set(modelTerms.map { $0.predictorIDs.sorted() })
            guard members.allSatisfy({ ids in
                ids.count == 1 || ids.indices.allSatisfy { i in
                    var parent = ids
                    parent.remove(at: i)
                    return members.contains(parent)
                }
            }) else { throw SigmaError.invalid("Для неиерархической модели используйте кодирование факторов −1, 0, +1.") }
        }
        let required = Set(terms.flatMap { comparisonFactors(for: $0).map(\.id) })
        guard !withControl || Set(controls.keys) == required else {
            throw SigmaError.invalid("Укажите контрольные уровни всех выбранных факторов и их родительских групп.")
        }
        let width = coefficients.count
        guard centers.count == width, scales.count == width, scales.allSatisfy({ $0.isFinite && $0 > 0 }),
              inverse.count == width, inverse.allSatisfy({ $0.count == width }) else { throw error }
        let design = try RegressionDesign(predictors: predictors, terms: additionalTerms ?? [], limit: width,
                                          limitError: error, explicitTerms: explicitTerms, includeConstant: hasConstant)
        var means = try comparisonMeans(in: sheet, fitted: fitted, errorDF: df)
        if surfaceCoding != nil, let fitted {
            means = try designMeans(means, columns: sheet.columns, rows: fitted.observations.map {
                guard $0.row > 0 else { throw Statistics.rangeError }
                return $0.row - 1
            })
        }
        let families = try terms.flatMap { term -> [MixedEffectsModel.ComparisonFamily] in
            let rows = try LinearRegression.marginalMeanRows(design, model: self, averages: means, terms: [term], cancellation: cancellation)
            let count = rows.count
            guard let name = rows.first?.factor, count >= 2,
                  count * (withControl ? 1 : count - 1) / (withControl ? 1 : 2) <= WorkbookReading.maxCells / 12 / methods.count else {
                throw SigmaError.invalid("Для сравнения нужны минимум два уровня и допустимый размер отчёта.")
            }
            let control = withControl ? rows.firstIndex { $0.settings.allSatisfy { controls[$0.key] == $0.value } } : nil
            if withControl, control == nil { throw SigmaError.invalid("Контрольная комбинация уровней отсутствует в модели.") }
            let normalized = rows.map { row in row.design.indices.map { (row.design[$0] - centers[$0]) / scales[$0] } }
            let estimates = zip(rows, normalized).map { row, normalized in
                (value: fittedParts(normalized, raw: row.design).0, level: Optional(row.label))
            }
            var contrasts: [MixedEffectsModel.ComparisonContrast] = []
            var directions: [[Double]] = []
            for i in rows.indices {
                let others = control.map { $0 == i ? [] : [$0] } ?? Array(0..<i)
                for j in others {
                    try cancellation()
                    let direction = zip(normalized[i], normalized[j]).map(-)
                    let se = s * sqrt(LinearRegression.leverage(direction, inverse: inverse))
                    contrasts.append(.init(first: i, second: j, difference: LinearRegression.dot(direction, coefficients),
                                           standardError: se, df: Double(df)))
                    if methods.contains(.dunnett), se > 0 {
                        directions.append((0..<width).map { column in
                            (0...column).reduce(0.0) { $0 + direction[$1] * inverse[$1][column] } * s / se
                        })
                    }
                }
            }
            let correlation = directions.isEmpty ? nil : directions.map { a in directions.map { b in LinearRegression.dot(a, b) } }
            return try methods.map { method in
                try MixedEffectsModel.ComparisonFamily.make(term: name, method: method, alternative: alternative, confidence: confidence,
                                                           means: estimates, contrasts: contrasts, control: control,
                                                           correlations: correlation, cancellation: cancellation)
            }
        }
        return .init(families: families, showIntervals: showIntervals)
    }

    // Subtract the origin before averaging. A mean between two adjacent
    // worksheet values may be exactly representable only in the shifted basis.
    fileprivate func designMeans(_ averages: [String: Double], columns: [Column], rows: [Int]) throws -> [String: Double] {
        guard let surfaceCoding, !surfaceCoding.isEmpty else { return averages }
        var result = averages
        for (id, coding) in surfaceCoding where averages[id] != nil {
            guard let source = columns.first(where: { $0.id == id }) else { throw Statistics.rangeError }
            let values = try rows.map { row -> Double in
                guard source.values.indices.contains(row),
                      let value = try coding.encode(source.values[row]).number else { throw Statistics.rangeError }
                return value
            }
            result[id] = try Statistics.sampleCenter(values).mean
        }
        return result
    }

    private func comparisonMeans(in sheet: Worksheet, fitted: LinearRegressionResult?, errorDF: Int) throws -> [String: Double] {
        if let comparisonCovariateMeans { return comparisonCovariateMeans }
        let covariates = predictors.filter { !$0.isCategorical }
        guard !covariates.isEmpty else { return [:] }
        let byID = Dictionary(uniqueKeysWithValues: sheet.columns.map { ($0.id, $0) })
        let response = responseColumnID.flatMap { byID[$0] } ?? sheet.columns.first { $0.name == self.response }
        let columns = predictors.compactMap { byID[$0.id] }
        guard let response, columns.count == predictors.count else { throw Statistics.rangeError }
        let weights = weightColumn.flatMap { name in sheet.columns.first { $0.name == name } }
        let rows = fitted?.observations.map { $0.row - 1 } ?? response.values.indices.filter { row in
            response.values[row] != .missing && columns.allSatisfy { $0.values[row] != .missing }
                && (weights.map { ($0.values[row].number ?? 0) > 0 } ?? true)
        }
        guard rows.count == errorDF + coefficients.count, rows.allSatisfy(response.values.indices.contains) else {
            throw SigmaError.invalid("Средние ковариат исходной модели недоступны. Повторно подгоните модель на исходном листе.")
        }
        var means: [String: Double] = [:]
        for predictor in covariates {
            guard let column = byID[predictor.id] else { throw Statistics.rangeError }
            let values = rows.compactMap { column.values[$0].number }
            guard values.count == rows.count else { throw Statistics.rangeError }
            means[predictor.id] = try Statistics.center(values)
        }
        return means
    }
}

public struct RegressionQuantile: Identifiable, Sendable {
    public let id: Int
    public let normal: Double
    public let residual: Double
}

public struct LinearRegressionResult: Codable, Equatable, Sendable {
    static let title = "Линейная регрессия"

    public internal(set) var model: LinearRegressionModel
    public let coefficients: [RegressionCoefficient]
    public internal(set) var anova: [RegressionANOVARow]
    public let observations: [RegressionObservation]
    public let missing: Int
    public let excludedZeroWeights: Int?
    public let errorDF: Int
    public let s: Double
    public let rSquared: Double
    public let adjustedRSquared: Double
    public let predictedRSquared: Double?
    public let press: Double?
    public let residualHistogram: [HistogramBin]
    public let marginalMeans: [RegressionMarginalMean]?
    public internal(set) var selection: LinearRegression.SelectionReport? = nil
    public internal(set) var screeningEffects: ScreeningEffects? = nil

    public var leverageThreshold: Double { min(0.99, 3 * Double(coefficients.count) / Double(observations.count)) }

    public func report(in sheet: Worksheet, sequentialSS: Bool = false, generalLinear: Bool = false) -> AnalysisRun {
        let terms = model.explicitTerms ?? (model.predictors.map { RegressionTerm([$0.id]) } + (model.additionalTerms ?? []))
        let names = Dictionary(uniqueKeysWithValues: model.predictors.map { ($0.id, $0.name) })
        let termsNames = Dictionary(uniqueKeysWithValues: model.predictors.map { predictor in
            let parents = predictor.nested?.ancestorIDs.map { names[$0] ?? $0 } ?? []
            return (predictor.id, parents.isEmpty ? predictor.name : "\(predictor.name) (\(parents.joined(separator: ", ")))")
        })
        let formula = terms.isEmpty ? (model.hasConstant ? "1" : "0")
            : terms.map { $0.predictorIDs.map { termsNames[$0] ?? $0 }.joined(separator: " × ") }.joined(separator: " + ")
        var parameters = ["Доверие \(model.confidence.formatted(.percent))"]
        if anova.contains(where: { $0.scaledMeanSquare != nil && $0.meanSquare == nil }) {
            parameters.append("Средний квадрат слишком мал для отображения. F и p вычислены до округления.")
        }
        if anova.contains(where: { $0.sumSquares == 0 && ($0.scaledMeanSquare ?? 0) > 0 }) {
            parameters.append("Сумма квадратов в пределах погрешности расчёта округлена до нуля в единицах листа.")
        }
        if generalLinear, model.predictors.contains(where: \.isCategorical) {
            parameters.append(model.predictors.contains { $0.coding == .effects }
                ? "Кодирование факторов −1, 0, +1" : "Кодирование факторов 0, 1")
        }
        if let settings = selection?.settings {
            parameters.append(settings.method.title)
            if settings.method == .information { parameters.append(settings.useBIC ? "BIC" : "AICc") }
            if settings.method == .stepwise || settings.method == .forward {
                parameters.append("α для включения \(Cell.number(settings.entering).text)")
            }
            if settings.method == .stepwise || settings.method == .backward {
                parameters.append("α для исключения \(Cell.number(settings.removal).text)")
            }
        }
        if let selection, let validation = selection.validation {
            if let folds = validation.foldCount { parameters.append("Блоков перекрёстной проверки \(folds)") }
            if let column = validation.column { parameters.append("Столбец разделения \(column)") }
            if let seed = validation.seed { parameters.append("База генератора \(seed)") }
        }
        if model.intervalKind != .twoSided { parameters.append(model.intervalKind.title) }
        if !model.hasConstant { parameters.append("Регрессия через начало координат") }
        if sequentialSS { parameters.append("Последовательные суммы квадратов") }
        if let weights = model.weightColumn { parameters.append("Веса \(weights)") }
        if let power = model.responsePower { parameters.append("Преобразование Бокса — Кокса, λ = \(Cell.number(power).text)") }
        var metrics = [AnalysisMetric("Использовано строк", Double(observations.count)),
                       AnalysisMetric("Пропущено строк", Double(missing))]
        if let count = excludedZeroWeights, count > 0 { metrics.append(AnalysisMetric("Строк с нулевым весом", Double(count))) }
        if let selection, let validation = selection.validation, selection.steps.indices.contains(selection.selectedStep) {
            let step = selection.steps[selection.selectedStep]
            let final = selection.modelValidation
            if let count = validation.testRows { metrics.append(AnalysisMetric("Строк тестовой выборки", Double(count))) }
            if let r = final?.rSquared ?? step.validationRSquared {
                metrics.append(AnalysisMetric(validation.holdout ? "R² тестовой выборки, %" : "R² перекрёстной проверки, %", 100 * r))
            }
            if let s = final?.rmse ?? step.validationS {
                metrics.append(AnalysisMetric(validation.holdout ? "Тестовое S" : "S перекрёстной проверки", s))
            }
            if let mad = final?.mad ?? step.validationMAD {
                metrics.append(AnalysisMetric(validation.holdout ? "MAD тестовой выборки" : "MAD перекрёстной проверки", mad))
            }
        }
        if let press { metrics.append(AnalysisMetric("PRESS", press)) }
        var report = AnalysisRun(title: generalLinear ? "Общая линейная модель" : Self.title, worksheet: sheet.name,
                                 worksheetID: sheet.id, worksheetRevision: sheet.dataRevision,
                                 inputs: ["\(model.response) ~ \(formula)"], parameters: parameters, metrics: metrics,
                                 regression: self)
        if !generalLinear, let response = model.responseColumnID {
            let weights = model.weightColumn.flatMap { name in sheet.columns.first { $0.name == name }?.id }
            report.minitabSourceColumns = [response] + model.predictors.map(\.id) + [weights].compactMap { $0 }
        }
        return report
    }

    func designColumns(in sheet: Worksheet, cancellation: () throws -> Void) throws -> [[Double]] {
        let design = try RegressionDesign(predictors: model.predictors, terms: model.additionalTerms ?? [],
                                          limit: coefficients.count, limitError: Statistics.rangeError,
                                          explicitTerms: model.explicitTerms, includeConstant: model.hasConstant)
        let predictors = try model.predictors.map { predictor in
            guard let column = sheet.columns.first(where: { $0.id == predictor.id }) else {
                throw SigmaError.invalid("Исходный предиктор \(predictor.name) отсутствует на листе.")
            }
            return column
        }
        var columns = design.names.map { _ in [Double]() }
        for row in observations {
            if row.row.isMultiple(of: 256) { try cancellation() }
            let values = predictors.map { $0.values[row.row - 1] }
            let encoded = try design.row(design.encode(values))
            for j in encoded.indices { columns[j].append(encoded[j]) }
        }
        return columns
    }

    func adjustedANOVA(_ name: String, coefficientIndices: [Int]) throws -> RegressionANOVARow {
        let scale: Double = s > 0 && s < 0x1p-480 ? 0x1p511 : 1
        let squares = try LinearRegression.adjustedSS(coefficientIndices, coefficients: model.coefficients,
                                                      inverse: model.inverse, scale: scale)
        return try LinearRegression.anovaRow(name, df: coefficientIndices.count, ss: squares,
                                              errorMS: (s * scale) * (s * scale), errorDF: errorDF)
            .inWorksheetUnits(scale * scale)
    }

    public var residualQuantiles: [RegressionQuantile] {
        let sorted = observations.sorted { $0.residual < $1.residual }
        return sorted.enumerated().map { index, item in
            let probability = (Double(index + 1) - 0.3) / (Double(sorted.count) + 0.4)
            return RegressionQuantile(id: item.row, normal: Statistics.normalQuantile(probability), residual: item.residual)
        }
    }
}

struct RegressionDesign {
    struct Group {
        let predictors: [Int]
        let offsets: [[Int]]
        let name: String
        let range: Range<Int>
    }

    private struct Component {
        let label: String?
        let context: [Int: Cell]
    }

    let groups: [Group]
    let names: [String]
    let ancestors: [[Int]]
    let predictors: [RegressionPredictor]
    let includeConstant: Bool

    init(predictors: [RegressionPredictor], terms: [RegressionTerm], limit: Int, limitError: SigmaError,
         explicitTerms: [RegressionTerm]? = nil, includeConstant: Bool = true) throws {
        let ids = predictors.map(\.id)
        guard Set(ids).count == ids.count else { throw SigmaError.invalid("В модели повторяются предикторы.") }
        let positions = Dictionary(uniqueKeysWithValues: zip(ids, ids.indices))
        let ancestors = try predictors.map { predictor -> [Int] in
            guard let nested = predictor.nested else { return [] }
            let indices = nested.ancestorIDs.compactMap { positions[$0] }
            guard !indices.isEmpty, Set(indices).count == nested.ancestorIDs.count,
                  nested.groups.allSatisfy({ $0.parentLevels.count == indices.count && !$0.levels.isEmpty }) else {
                throw SigmaError.invalid("Сохранённое вложение факторов повреждено.")
            }
            return indices
        }
        let titles = predictors.indices.map { index in
            let name = predictors[index].name
            let parents = ancestors[index].map { predictors[$0].name }
            return parents.isEmpty ? name : "\(name) (\(parents.joined(separator: ", ")))"
        }
        let components = try predictors.indices.map { index -> [Component] in
            let predictor = predictors[index]
            guard predictor.width > 0, predictor.width <= limit - (includeConstant ? 1 : 0) else { throw limitError }
            if let nested = predictor.nested {
                return nested.groups.flatMap { group in
                    let pairs = Array(zip(ancestors[index], group.parentLevels))
                    let context = Dictionary(uniqueKeysWithValues: pairs)
                    let label = pairs.map { "\(predictors[$0].name) = \($1.text)" }.joined(separator: ", ")
                    return predictor.codedLevels(group.levels).map {
                        Component(label: "\(predictor.name) = \($0.text) [\(label)]", context: context)
                    }
                }
            }
            if predictor.isCategorical {
                return predictor.codedLevels(predictor.levels).map { Component(label: "\(predictor.name) = \($0.text)", context: [:]) }
            }
            return [Component(label: nil, context: [:])]
        }
        let mainEffects = ids.indices.map { [$0] }
        let interactions = try (explicitTerms ?? terms).map { term in
            let indices = term.predictorIDs.compactMap { positions[$0] }.sorted()
            let factors = indices.filter { predictors[$0].isCategorical }
            guard indices.count == term.predictorIDs.count, indices.count >= (explicitTerms == nil ? 2 : 1),
                  Set(factors).count == factors.count else {
                throw SigmaError.invalid("Член модели должен содержать выбранные предикторы. Возводить в степень можно только ковариаты.")
            }
            guard indices.count <= limit else { throw limitError }
            let selection = Set(indices)
            guard indices.allSatisfy({ selection.isDisjoint(with: ancestors[$0]) }) else {
                throw SigmaError.invalid("Вложенный фактор и один из его родителей уже связаны вложением. Удалите их произведение из модели.")
            }
            return indices
        }
        let all = explicitTerms == nil ? mainEffects + interactions : interactions
        let known = Set(all)
        guard known.count == all.count, explicitTerms == nil || !known.isEmpty || predictors.isEmpty else {
            throw SigmaError.invalid("Укажите неповторяющиеся члены модели.")
        }
        for term in interactions where explicitTerms == nil && term.count > 2 {
            for index in term.indices where index == 0 || term[index] != term[index - 1] {
                var parent = term
                parent.remove(at: index)
                guard known.contains(parent) else {
                    throw SigmaError.invalid("Добавьте член меньшего порядка «\(parent.map { titles[$0] }.joined(separator: " × "))».")
                }
            }
        }
        var names = includeConstant ? ["Константа"] : [String]()
        var groups: [Group] = []
        for term in all {
            let start = names.count
            let name = term.map { titles[$0] }.joined(separator: " × ")
            var offsets: [[Int]] = []
            func append(at depth: Int, choices: [Int], labels: [String], context: [Int: Cell]) throws {
                if depth == term.count {
                    guard names.count < limit else { throw limitError }
                    let suffix = labels.joined(separator: ", ")
                    names.append(labels.isEmpty ? name : (term.count == 1 ? suffix : "\(name) · \(suffix)"))
                    offsets.append(choices)
                    return
                }
                for (offset, component) in components[term[depth]].enumerated() {
                    guard component.context.allSatisfy({ context[$0.key] == nil || context[$0.key] == $0.value }) else { continue }
                    try append(at: depth + 1, choices: choices + [offset], labels: labels + (component.label.map { [$0] } ?? []),
                               context: context.merging(component.context) { first, _ in first })
                }
            }
            // The columns of nested factors from different parent groups never overlap.
            try append(at: 0, choices: [], labels: [], context: [:])
            guard !offsets.isEmpty else { throw SigmaError.invalid("Член модели «\(name)» не имеет общей группы вложения.") }
            groups.append(Group(predictors: term, offsets: offsets, name: name, range: start..<names.count))
        }
        self.names = names
        self.groups = groups
        self.ancestors = ancestors
        self.predictors = predictors
        self.includeConstant = includeConstant
    }

    func encode(_ values: [Cell]) throws -> [[Double]] {
        try predictors.indices.map { index in
            try predictors[index].encode(values[index], parents: ancestors[index].map { values[$0] })
        }
    }

    func row(_ encoded: [[Double]]) -> [Double] {
        var raw: [Double] = includeConstant ? [1] : []
        raw.reserveCapacity(names.count)
        for group in groups {
            for offsets in group.offsets {
                raw.append(zip(group.predictors, offsets).reduce(1.0) { $0 * encoded[$1.0][$1.1] })
            }
        }
        return raw
    }
}

public enum LinearRegression {
    public static func fit(response: Column, predictors: [Column], categorical: Set<String> = [],
                           factorCoding: RegressionFactorCoding = .reference, additionalTerms: [RegressionTerm] = [],
                           nesting: [RegressionNesting] = [], weights: Column? = nil, confidence: Double = 0.95,
                           allowSaturated: Bool = false, explicitTerms: [RegressionTerm]? = nil,
                           includeConstant: Bool = true, interval: PredictionIntervalKind = .twoSided,
                           sequentialSS: Bool = false, referenceLevels: [String: Cell] = [:],
                           categoricalLevels: [String: [Cell]] = [:],
                           selection: Selection? = nil, validation: Validation? = nil, means: [RegressionTerm]? = nil,
                           worksheetProducts: Bool = false,
                           cancellation: () throws -> Void = {}) throws -> LinearRegressionResult {
        guard response.kind == .numeric, !predictors.isEmpty, confidence > 0, confidence < 1,
              Set(predictors.map(\.id)).count == predictors.count,
              predictors.allSatisfy({ $0.id != response.id && $0.values.count == response.values.count }) else {
            throw SigmaError.invalid("Укажите числовой отклик, разные предикторы и уровень доверия от 0 до 100%.")
        }
        let splitColumn = validation?.column
        guard selection?.method == .validation ? validation != nil : (validation == nil || selection?.method == .stepwise),
              splitColumn.map({ $0.values.count == response.values.count }) ?? true else {
            throw SigmaError.invalid("Для отбора с проверкой задайте тестовую выборку или блоки одинаковой длины с откликом.")
        }
        let completeRows = response.values.indices.filter { row in
            response.values[row] != .missing && predictors.allSatisfy { $0.values[row] != .missing }
                && (splitColumn.map { $0.values[row] != .missing } ?? true)
        }
        var rows: [Int], activeWeights: [Double]?
        let zeroWeightRows: Int?
        if let weights {
            guard weights.kind == .numeric, weights.values.count == response.values.count else {
                throw SigmaError.invalid("Для весов нужен числовой столбец той же длины, что и отклик.")
            }
            let validated = try weights.values.enumerated().map { row, cell -> Double? in
                if row.isMultiple(of: 256) { try cancellation() }
                if cell == .missing { return nil }
                guard let value = cell.number, value.isFinite, value >= 0 else {
                    throw SigmaError.invalid("Вес должен быть конечным неотрицательным числом (строка \(row + 1)).")
                }
                return value
            }
            rows = completeRows.filter { (validated[$0] ?? 0) > 0 }
            activeWeights = rows.compactMap { validated[$0] }
            zeroWeightRows = completeRows.count { validated[$0] == 0 }
        } else {
            rows = completeRows
            activeWeights = nil
            zeroWeightRows = nil
        }
        var n = rows.count
        let inputs = [response] + predictors + [weights, splitColumn].compactMap { $0 }
        let missing = (inputs.map(\.dataRowCount).max() ?? 0) - n - (zeroWeightRows ?? 0)
        let minimumErrorDF = allowSaturated && selection == nil ? 0 : 1
        let constantCount = includeConstant ? 1 : 0
        let minimumTerms = selection == nil ? explicitTerms?.count ?? predictors.count : 0
        guard n > 0, n >= minimumTerms + constantCount + minimumErrorDF, selection == nil || n > 1 else { throw degreesError }
        guard selection == nil || nesting.isEmpty else {
            throw SigmaError.invalid("Пошаговый отбор не поддерживает вложенные факторы.")
        }
        var roots = activeWeights?.map(sqrt) ?? Array(repeating: 1, count: n)
        let partition = try validation?.partition(rows, cancellation: cancellation)
        let interceptScale = activeWeights == nil ? sqrt(Double(n)) : norm(roots)
        let anchor = activeWeights.flatMap { weights in weights.indices.max { weights[$0] < weights[$1] } } ?? 0
        let fractions = activeWeights.map { weights in
            let relative = weights.map { $0 / weights[anchor] }
            let sum = relative.reduce(0, +)
            return relative.map { $0 / sum }
        }
        func center(_ values: [Double]) throws -> Double {
            guard let fractions else { return try Statistics.center(values) }
            let baseline = values[anchor]
            let mean = baseline + zip(values, fractions).reduce(0.0) { $0 + ($1.0 - baseline) * $1.1 }
            guard mean.isFinite else { throw Statistics.rangeError }
            return mean
        }
        let y = try rows.map { row in
            guard let number = response.values[row].number, number.isFinite else { throw Statistics.rangeError }
            return number
        }
        let yCenter = includeConstant ? try center(y) : 0
        var centeredY = y.map { $0 - yCenter }
        var weightedY = zip(centeredY, roots).map { $0 * $1 }
        // Keep squared residuals in range, including the QR and selection paths.
        // Return linear quantities and ANOVA entries in worksheet units only once.
        let responseScale: Double = weightedY.allSatisfy { abs($0) < 0x1p-480 } ? 0x1p511 : 1
        if responseScale != 1 { weightedY = weightedY.map { $0 * responseScale } }
        let squareScale = responseScale * responseScale
        func coefficients(_ values: [Double]) -> [Double] {
            responseScale == 1 ? values : values.map { $0 / responseScale }
        }
        // A stored response center can round to an observation. QR fits the
        // remaining intercept, so remove that offset from the total SS as well.
        let correction = includeConstant ? try center(centeredY) : 0
        let squares = zip(centeredY, roots).lazy.map { value, root in
            let delta = (value - correction) * root * responseScale
            return delta * delta
        }
        let (sum, low) = Statistics.sumParts(squares)
        var total = sum + low
        guard total.isFinite else { throw Statistics.rangeError }
        guard total > 0 else {
            if centeredY.contains(where: { $0 != 0 }) { throw Statistics.rangeError }
            throw SigmaError.invalid("Значения отклика должны различаться.")
        }
        let factors = predictors.map { $0.kind != .numeric || categorical.contains($0.id) }
        var predictorsInModel = try modelPredictors(predictors, rows: rows, factors: factors,
                                                    nesting: nesting, factorCoding: factorCoding, referenceLevels: referenceLevels,
                                                    categoricalLevels: categoricalLevels,
                                                    cancellation: cancellation)
        let cellLimit = WorkbookReading.maxCells / n
        let degreesLimit = selection == nil ? n - minimumErrorDF : cellLimit
        var design = try RegressionDesign(predictors: predictorsInModel, terms: additionalTerms,
                                          limit: min(degreesLimit, cellLimit),
                                          limitError: selection != nil || cellLimit < degreesLimit ? sizeError : degreesError,
                                          explicitTerms: explicitTerms, includeConstant: includeConstant)
        // A translation preserves every candidate space only if the parents
        // of each product must be present at every selection step.
        let keepsParents = selection.map { $0.hierarchy == .always && !$0.categoricalOnly } ?? true
        var origins = worksheetProducts && keepsParents
            ? try productOrigins(design, columns: predictors, rows: rows, sequential: sequentialSS, cancellation: cancellation) : [:]
        let shifts = predictors.map { origins[$0.id] ?? 0 }
        let sourceDesign = design, shifted = !origins.isEmpty
        func encodedRow(_ row: Int, worksheet: Bool = false) throws -> [Double] {
            var encoded = try sourceDesign.encode(predictors.map { $0.values[row] })
            if shifted && !worksheet {
                for i in encoded.indices { encoded[i][0] -= shifts[i] }
            }
            return sourceDesign.row(encoded)
        }
        var columns = design.names.map { _ in [Double]() }
        for column in columns.indices { columns[column].reserveCapacity(n) }
        for (index, row) in rows.enumerated() {
            if index.isMultiple(of: 256) { try cancellation() }
            let raw = try encodedRow(row)
            guard raw.allSatisfy(\.isFinite) else { throw Statistics.rangeError }
            for column in raw.indices { columns[column].append(raw[column]) }
        }
        // Multiplying each row by the square root of its weight gives ordinary least squares on the transformed design.
        var centers = includeConstant ? [0.0] : [], scales = includeConstant ? [interceptScale] : []
        if includeConstant { columns[0] = roots.map { $0 / interceptScale } }
        for group in design.groups {
            try cancellation()
            for column in group.range {
                let center = includeConstant ? try center(columns[column]) : 0
                let deltas = zip(columns[column], roots).map { ($0 - center) * $1 }
                let spread = norm(deltas)
                guard spread.isFinite, spread > 0 || selection != nil else { throw variationError(group.name) }
                let scale = spread > 0 ? spread : 1
                centers.append(center)
                scales.append(scale)
                columns[column] = deltas.map { $0 / scale }
            }
        }
        let sourceRows = rows, sourceWeights = activeWeights, sourceColumns = columns, sourceY = weightedY
        // A factor contrast multiplies the covariate by 0 or ±1. The
        // encoded columns are just as exact as ordinary numeric inputs.
        let exactColumns = design.groups.allSatisfy { group in
            group.predictors.filter { !factors[$0] }.count <= 1
        }
        func sample(_ order: [Int], _ training: [Int]?, worksheet: Bool = false) throws -> (columns: [[Double]], weights: [Double]?) {
            var raw = Array(repeating: [Double](), count: order.count + 1)
            for i in 0..<(training?.count ?? sourceRows.count) {
                if i.isMultiple(of: 256) { try cancellation() }
                let index = training?[i] ?? i
                let designRow = try encodedRow(sourceRows[index], worksheet: worksheet)
                for j in order.indices { raw[j].append(designRow[order[j]]) }
                raw[order.count].append(y[index])
            }
            let w = sourceWeights.map { weights in training.map { $0.map { weights[$0] } } ?? weights }
            return (raw, w)
        }
        var previous: (indices: [Int], training: [Int]?, fit: RegressionRefinement?)?
        func refinement(_ indices: [Int], _ training: [Int]?, _ factor: QRFactor? = nil) throws -> RegressionRefinement? {
            guard exactColumns, indices.count >= constantCount + 2, (training?.count ?? sourceRows.count) > indices.count else { return nil }
            if let previous, previous.indices == indices, previous.training == training { return previous.fit }
            // Only the complete design has unit column norms. A training fold
            // can be nearly singular even when the full design is well separated.
            if includeConstant, indices.count == 3, training == nil {
                guard RegressionRefinement.needed(sourceColumns[indices[1]], sourceColumns[indices[2]],
                                                  intercept: sourceColumns[0]) else { return nil }
            } else {
                let qr = try factor ?? qrFactor(indices.map { j in
                    training.map { $0.map { sourceColumns[j][$0] } } ?? sourceColumns[j]
                }, rhs: training.map { $0.map { sourceY[$0] } } ?? sourceY, cancellation: cancellation)
                guard shifted || qr.rank < indices.count || indices.indices.contains(where: { abs(qr.columns[$0][$0]) < 0x1p-7 })
                else { return nil }
            }
            // Test conditioning in the centered basis but refine and store
            // the original columns, including unshifted factor contrasts.
            let data = try sample(Array(indices.dropFirst(constantCount)), training, worksheet: true)
            let fit = try RegressionRefinement.fit(data.columns, includeConstant: includeConstant, weights: data.weights,
                                                   responseScale: responseScale, cancellation: cancellation)
            if fit == nil, selection == nil { throw collinearityError }
            previous = (indices, training, fit)
            return fit
        }
        func preciseSquares(_ order: [Int], _ training: [Int]?) throws -> SumsOfSquares? {
            let data = try sample(order, training)
            return try crossProducts(data.columns, weights: data.weights, cancellation: cancellation)
        }
        func boundary(_ indices: [Int], _ tested: [Int], _ training: [Int]?, sequential: Bool = false) throws -> Contrast? {
            guard !tested.isEmpty else { return nil }
            if tested.count == 1, let term = tested.first, !sequential || term == indices.last,
               let i = indices.firstIndex(of: term),
               let refined = try refinement(indices, training) {
                let t = refined.estimates[i] / refined.errors[i]
                let df = refined.residuals.count - indices.count
                let sums = SumsOfSquares(terms: [t*t], error: Decimal(df), df: df, unit: 1)
                return try contrast(sums, tested: [0], cancellation: cancellation)
            }
            guard includeConstant, !tested.contains(0), indices.first == 0 else { return nil }
            let group = Set(tested)
            let order = sequential ? Array(indices.dropFirst()) : indices.filter { $0 != 0 && !group.contains($0) } + tested
            let positions = order.indices.filter { group.contains(order[$0]) }
            if tested.count > 1, let fit = try refinement([0] + order, training) {
                // In a poorly conditioned design the centered Gram matrix
                // can lose the entire contrast. Use the orthogonal projections.
                let sums = SumsOfSquares(terms: Array(fit.projectionSS.dropFirst()), error: fit.errorSS,
                                         df: fit.residuals.count - indices.count, unit: 1)
                return try contrast(sums, tested: positions, cancellation: cancellation)
            }
            // Translating a product's parents leaves the highest-order
            // coefficient unchanged but can change the main effects.
            if shifted, !sequential, sourceDesign.groups.contains(where: {
                $0.predictors.count == 1 && tested.contains(where: $0.range.contains)
            }) { return nil }
            guard let sums = try preciseSquares(order, training) else { return nil }
            return try contrast(sums, tested: positions, cancellation: cancellation)
        }
        let sourceCenters = centers, sourceScales = scales, sourceRoots = roots
        typealias Fit = (coefficients: [Double], inverse: [[Double]], sse: Double, projected: [Double])
        func solve(_ indices: [Int], _ training: [Int]?, _ input: [[Double]], _ target: [Double], total: Double)
            throws -> (fit: Fit, residuals: [Double]?, refinement: RegressionRefinement?) {
            let factor = try qrFactor(input, rhs: target, cancellation: cancellation)
            if let refined = try refinement(indices, training, factor) {
                return ((refined.coefficients, refined.inverse, refined.sse, refined.projected), refined.residuals, refined)
            }
            var fit = try solveQR(factor)
            // A dominant fitted effect can erase the small terms and residuals
            // during Householder reflections, even for an orthogonal design.
            // Subtract a fitted linear combination in worksheet coordinates,
            // then solve the small correction with the same QR and rank test.
            guard includeConstant, target.count > indices.count, needsCorrection(fit.sse, total: total),
                  canRefine(fit.inverse) else { return (fit, nil, nil) }
            let base = indices.enumerated().map { fit.coefficients[$0.offset] / sourceScales[$0.element] }
            var rhs = [Double]()
            rhs.reserveCapacity(target.count)
            for i in target.indices {
                if i.isMultiple(of: 256) { try cancellation() }
                let index = training?[i] ?? i
                let designRow = try encodedRow(sourceRows[index])
                var residual = Statistics.Expansion()
                residual.add(y[index] * responseScale)
                residual.add(-yCenter * responseScale)
                for (j, column) in indices.enumerated() {
                    residual.addProduct(-base[j], designRow[column])
                    residual.addProduct(base[j], sourceCenters[column])
                }
                let value = residual.leading * sourceRoots[index]
                guard value.isFinite else { return (fit, nil, nil) }
                rhs.append(value)
            }
            let delta = try qr(input, rhs: rhs, cancellation: cancellation)
            for j in indices.indices {
                fit.coefficients[j] = delta.coefficients[j].addingProduct(base[j], sourceScales[indices[j]])
            }
            fit.sse = delta.sse
            for i in rhs.indices {
                if i.isMultiple(of: 256) { try cancellation() }
                for j in indices.indices { rhs[i] = rhs[i].addingProduct(-input[j][i], delta.coefficients[j]) }
                rhs[i] /= sourceRoots[training?[i] ?? i] * responseScale
            }
            return (fit, rhs, nil)
        }
        func stepModel(_ indices: [Int], _ values: [Double], _ inverse: [[Double]], _ s: Double,
                       _ refined: RegressionRefinement?) -> LinearRegressionModel {
            var model = LinearRegressionModel(response: response.name, predictors: [], confidence: confidence,
                                              additionalTerms: nil, explicitTerms: nil, weightColumn: nil,
                                              yCenter: refined == nil ? yCenter : 0,
                                              centers: refined?.centers ?? indices.map { centers[$0] },
                                              scales: refined?.scales ?? indices.map { scales[$0] },
                                              coefficients: coefficients(values),
                                              inverse: inverse, s: s, critical: 0)
            model.refinement = refined?.correction
            model.omitsConstant = includeConstant ? nil : true
            return model
        }
        var finalIndices = Array(columns.indices)
        var finalTraining: [Int]?
        var selectionReport: SelectionReport?
        var usedPredictors = predictors
        var finalTerms = explicitTerms
        if let selection {
            let result = try select(selection, design: design, columns: columns, rhs: weightedY, total: total,
                                    weights: activeWeights, roots: roots, validation: partition, responseScale: responseScale,
                                    refinedFit: { try refinement($0, $1, $2)?.sse },
                                     refinedErrors: { indices, training, factor, testing in
                guard let fit = try refinement(indices, training, factor) else { return nil }
                let model = stepModel(indices, fit.coefficients, fit.inverse, 0, fit)
                // Score the same projection as the saved model. A fresh back
                // substitution can lose the entire difference between two slopes.
                return try testing.enumerated().map { pos, row in
                    if pos.isMultiple(of: 256) { try cancellation() }
                    let data = try encodedRow(sourceRows[row], worksheet: true)
                    let raw = indices.map { data[$0] }
                    let scaled = raw.indices.map { (raw[$0] - model.centers[$0]) / model.scales[$0] }
                    let (high, low) = model.fittedParts(scaled, raw: raw)
                    return ((y[row] - high) - low) * sourceRoots[row] * responseScale
                }
            }, refinedSSE: { indices, training, inputs, targets, sampleTotal in
                try solve(indices, training, inputs, targets, total: sampleTotal).fit.sse
            }, boundary: { indices, tested, training in
                try boundary(indices, tested, training)?.p
            }, details: { indices, training, s, df, sampleTotal in
                let inputs = indices.map { index in training.map { $0.map { columns[index][$0] } } ?? columns[index] }
                let targets = training.map { $0.map { weightedY[$0] } } ?? weightedY
                let (fit, _, refined) = try solve(indices, training, inputs, targets, total: sampleTotal)
                var model = stepModel(indices, fit.coefficients, fit.inverse, s, refined)
                if refined == nil && !origins.isEmpty && indices.count > 1 {
                    // Show the coefficients in worksheet units, including interim steps.
                    let active = Set(indices)
                    let terms = design.groups.filter { active.contains($0.range.lowerBound) }.map { group in
                        RegressionTerm(group.predictors.map { predictors[$0].id })
                    }
                    let step = try RegressionDesign(predictors: design.predictors, terms: [], limit: design.names.count,
                                                    limitError: sizeError, explicitTerms: terms)
                    model.surfaceCoding = origins.mapValues { .init(origin: $0) }
                    model = try worksheetParameters(model, design: step, columns: inputs, cancellation: cancellation)
                }
                return try coefficientTable(indices.map { design.names[$0] }, model: model, df: df, refined: refined) { i in
                    try boundary(indices, [indices[i]], training)
                }.map { SelectionReport.Coefficient(term: $0.term, estimate: $0.estimate, p: $0.p) }
            }, cancellation: cancellation)
            let chosen = result.groups.map { group in
                RegressionTerm(design.groups[group].predictors.map { predictors[$0].id })
            }
            let used = Set(chosen.flatMap(\.predictorIDs))
            origins = origins.filter { used.contains($0.key) }
            usedPredictors = predictors.filter { used.contains($0.id) }
            predictorsInModel = predictorsInModel.filter { used.contains($0.id) }
            finalTerms = chosen
            finalIndices = result.columns
            columns = result.columns.map { columns[$0] }
            centers = result.columns.map { centers[$0] }
            scales = result.columns.map { scales[$0] }
            if let partition, partition.holdout {
                let training = partition.training(excluding: partition.testing[0], count: n)
                finalTraining = training
                rows = training.map { rows[$0] }
                activeWeights = activeWeights.map { values in training.map { values[$0] } }
                roots = training.map { roots[$0] }
                centeredY = training.map { centeredY[$0] }
                weightedY = training.map { weightedY[$0] }
                columns = columns.map { column in training.map { column[$0] } }
                n = training.count
                total = result.total
            }
            design = try RegressionDesign(predictors: predictorsInModel, terms: [], limit: columns.count,
                                          limitError: degreesError, explicitTerms: chosen, includeConstant: includeConstant)
            selectionReport = result.report
        }
        let p = columns.count
        let (decomposition, residuals, refined) = try solve(finalIndices, finalTraining, columns, weightedY, total: total)
        let errorDF = n - p
        let sse = decomposition.sse
        let mse = errorDF > 0 ? sse / Double(errorDF) : 0
        let s = sqrt(mse) / responseScale
        let tail = (1 - confidence) / (interval == .twoSided ? 2 : 1)
        let critical = errorDF > 0 ? try StudentT.inverseSurvival(tail, df: Double(errorDF)) : 0
        var model = LinearRegressionModel(response: response.name, predictors: predictorsInModel, confidence: confidence,
                                          additionalTerms: selection != nil || additionalTerms.isEmpty ? nil : additionalTerms,
                                          explicitTerms: finalTerms,
                                          weightColumn: weights?.name,
                                          yCenter: refined == nil ? yCenter : 0, centers: refined?.centers ?? centers,
                                          scales: refined?.scales ?? scales, coefficients: coefficients(decomposition.coefficients),
                                          inverse: decomposition.inverse, s: s, critical: critical)
        model.refinement = refined?.correction
        model.responseColumnID = response.id
        model.omitsConstant = includeConstant ? nil : true
        model.savedIntervalKind = interval == .twoSided ? nil : interval
        model.comparisonErrorDF = errorDF
        if predictorsInModel.contains(where: \.isCategorical) {
            var averages: [String: Double] = [:]
            for source in usedPredictors where predictorsInModel.contains(where: { $0.id == source.id && !$0.isCategorical }) {
                averages[source.id] = try Statistics.center(rows.compactMap { source.values[$0].number })
            }
            if !averages.isEmpty { model.comparisonCovariateMeans = averages }
        }
        if refined == nil && !origins.isEmpty { model.surfaceCoding = origins.mapValues { .init(origin: $0) } }
        let parameters = try worksheetParameters(model, design: design, columns: columns, cancellation: cancellation)
        var partial: [Int: Double] = [:]
        var refinedBounds: [(Double,Double)]?
        if let refined, critical > 0, let level = Decimal(string: String(confidence)) {
            let alpha = (1 - level) * (interval == .twoSided ? 1 : 2)
            refinedBounds = try refined.limits(critical: critical, df: errorDF, alpha: alpha, cancellation: cancellation)
        }
        let fit = try coefficientTable(design.names, model: parameters, df: errorDF, refined: refined, refinedBounds: refinedBounds) { i in
            let result = try boundary(finalIndices, [finalIndices[i]], finalTraining)
            partial[i] = result?.p
            return result
        }
        let observedY = refined == nil ? centeredY : finalTraining.map { $0.map { y[$0] } } ?? y
        let checked = try observations(rows, y: observedY, roots: roots, columns: columns, model: model,
                                       residuals: residuals, refinedLeverage: refined?.leverage,
                                       pressScale: responseScale, cancellation: cancellation)
        let modelSource = factorCoding == .effects ? "Модель" : "Регрессия"
        var anova: [RegressionANOVARow] = []
        // Use the fitted projections directly even when SSE rounds to total SS.
        var contributions = decomposition.projected.map { $0 * $0 }
        if refined == nil, residuals != nil, let sums = try preciseSquares(Array(finalIndices.dropFirst()), finalTraining) {
            // Recover each projected SS directly in its original order.
            // Back substitution through the rounded inverse can leak a
            // dominant later effect into a much smaller earlier term.
            for (j, value) in sums.terms.enumerated() {
                if let ss = Double(value.description) {
                    let scaled = sqrt(ss) * sums.unit * responseScale
                    if (scaled * scaled).isFinite { contributions[j+1] = scaled * scaled }
                }
            }
        }
        let modelSS = contributions.dropFirst(constantCount).reduce(0, +)
        if p > constantCount {
            var overall = try anovaRow(modelSource, df: p - constantCount, ss: modelSS, errorMS: mse, errorDF: errorDF,
                                       refined: p - constantCount == 1 ? partial[constantCount] : nil)
            if p - constantCount > 1, let area = overall.p, abs(area - 0.05) < 5e-10,
               let test = try boundary(finalIndices, Array(finalIndices.dropFirst(constantCount)), finalTraining, sequential: true) {
                overall = try anovaRow(modelSource, df: p - constantCount, ss: modelSS, errorMS: mse,
                                       errorDF: errorDF, refined: test.p)
            }
            anova.append(overall)
        }
        for term in design.groups {
            let seq = contributions[term.range].reduce(0, +)
            let ss: Double
            if sequentialSS {
                ss = seq
            } else if let refined, term.range.count > 1 {
                // With a nearly singular block even the Wald covariance can
                // lose rank. Put the block last and sum its projections.
                let last: RegressionRefinement
                if term.range.upperBound == p {
                    last = refined
                } else {
                    let order = finalIndices.indices.filter { !term.range.contains($0) } + Array(term.range)
                    guard let reordered = try refinement(order.map { finalIndices[$0] }, finalTraining) else {
                        throw RegressionRefinement.unreliable
                    }
                    last = reordered
                }
                ss = last.projected.suffix(term.range.count).reduce(0) { $0 + $1 * $1 }
            } else {
                ss = try adjustedSS(Array(term.range), coefficients: parameters.coefficients, inverse: parameters.inverse, scale: responseScale)
            }
            let single = term.range.count == 1 && (!sequentialSS || term.range.upperBound == p)
            var row = try anovaRow(term.name, df: term.range.count, ss: ss, errorMS: mse, errorDF: errorDF,
                                   refined: single ? partial[term.range.lowerBound] : nil)
            if !single, let area = row.p, abs(area - 0.05) < 5e-10,
               let test = try boundary(finalIndices, Array(finalIndices[term.range]), finalTraining, sequential: sequentialSS) {
                row = try anovaRow(term.name, df: term.range.count, ss: ss, errorMS: mse, errorDF: errorDF, refined: test.p)
            }
            row.sequentialSumSquares = seq
            anova.append(row)
        }
        if errorDF > 0 {
            anova.append(try anovaRow("Ошибка", df: errorDF, ss: sse))
            let scaledY = responseScale == 1 ? centeredY : centeredY.map { $0 * responseScale }
            anova += try lackOfFit(y: scaledY, rows: rows, predictors: usedPredictors, weights: activeWeights, sse: sse, errorDF: errorDF)
        } else {
            anova.append(RegressionANOVARow(source: "Ошибка", df: 0, sumSquares: sse, meanSquare: nil, f: nil, p: nil))
        }
        anova.append(RegressionANOVARow(source: "Всего", df: n - 1, sumSquares: total, meanSquare: nil, f: nil, p: nil))
        if squareScale != 1 {
            // An exact zero projection or residual may contain QR roundoff. Allow
            // underflow only within the squared relative tolerance used for rank.
            let resolution = total * pow(Double.ulpOfOne * Double(n) * 8, 2)
            anova = try anova.map { try $0.inWorksheetUnits(squareScale, resolution: resolution) }
        }
        let histogram = try HistogramAnalysis.automaticHistogram(checked.rows.map { Optional($0.residual) })
        let meanTerms = means ?? (factorCoding == .effects
            ? predictorsInModel.filter(\.isCategorical).map { RegressionTerm([$0.id]) } : [])
        let requestedMeans = try marginalMeans(design, model: model, columns: usedPredictors, rows: rows,
                                               terms: meanTerms, cancellation: cancellation)
        return LinearRegressionResult(model: model, coefficients: fit, anova: anova, observations: checked.rows,
                                      missing: missing, excludedZeroWeights: zeroWeightRows,
                                      errorDF: errorDF, s: s,
                                      rSquared: modelSS < sse ? modelSS / total : max(0, 1 - sse / total),
                                      adjustedRSquared: 1 - mse / (total / Double(n - constantCount)),
                                      predictedRSquared: checked.press.map { max(0, 1 - $0 / total) },
                                      press: checked.press.flatMap { $0 > 0 && $0 / squareScale == 0 ? nil : $0 / squareScale },
                                      residualHistogram: histogram, marginalMeans: requestedMeans.isEmpty ? nil : requestedMeans,
                                      selection: selectionReport)
    }

    static func modelPredictors(_ predictors: [Column], rows: [Int], factors: [Bool], nesting: [RegressionNesting],
                                factorCoding: RegressionFactorCoding, referenceLevels: [String: Cell] = [:],
                                categoricalLevels: [String: [Cell]] = [:],
                                cancellation: () throws -> Void)
        throws -> [RegressionPredictor] {
        let ancestors = try nestingAncestors(nesting, predictors: predictors, factors: factors)
        var predictorsInModel: [RegressionPredictor] = []
        for (index, column) in predictors.enumerated() {
            try cancellation()
            let factor = factors[index]
            let values = rows.map { column.values[$0] }
            guard values.allSatisfy({ value in
                if column.kind == .text, case .text = value { return true }
                return column.kind != .text && (value.number?.isFinite == true)
            }) else { throw SigmaError.invalid("Проверьте значения столбца «\(column.name)».") }
            var levels = factor ? Set(values).sorted(by: levelOrder) : []
            if factor, levels.count < 2 { throw variationError(column.name) }
            if let order = categoricalLevels[column.id] {
                guard factor, ancestors[index].isEmpty, order.count == levels.count, Set(order) == Set(levels) else {
                    throw SigmaError.invalid("Проверьте порядок уровней столбца «\(column.name)».")
                }
                levels = order
            }
            if let reference = referenceLevels[column.id] {
                guard factor, factorCoding == .reference, ancestors[index].isEmpty, let index = levels.firstIndex(of: reference) else {
                    throw SigmaError.invalid("Опорный уровень столбца «\(column.name)» не входит в модель.")
                }
                let first = levels.remove(at: index)
                levels.insert(first, at: 0)
            }
            var nested: RegressionNestedLevels?
            let parents = ancestors[index]
            if !parents.isEmpty {
                var grouped: [[Cell]: Set<Cell>] = [:]
                for (row, value) in zip(rows, values) {
                    let group = parents.map { predictors[$0].values[row] }
                    grouped[group, default: []].insert(value)
                }
                let groups = grouped.keys.sorted { $0.lexicographicallyPrecedes($1, by: levelOrder) }.map { key in
                    RegressionNestedLevels.Group(parentLevels: key, levels: grouped[key, default: []].sorted(by: levelOrder))
                }
                guard groups.contains(where: { $0.levels.count > 1 }) else { throw variationError(column.name) }
                nested = RegressionNestedLevels(ancestorIDs: parents.map { predictors[$0].id }, groups: groups)
            }
            predictorsInModel.append(RegressionPredictor(id: column.id, name: column.name, levels: levels,
                                                         coding: factor && factorCoding == .effects ? .effects : nil, nested: nested))
        }
        return predictorsInModel
    }

    private static func nestingAncestors(_ nesting: [RegressionNesting], predictors: [Column], factors: [Bool]) throws -> [[Int]] {
        let index = Dictionary(uniqueKeysWithValues: predictors.indices.map { (predictors[$0].id, $0) })
        var direct: [Int: [Int]] = [:]
        for item in nesting {
            let parents = item.parentIDs.compactMap { index[$0] }
            guard let child = index[item.predictorID], factors[child], direct[child] == nil,
                  !parents.isEmpty, Set(parents).count == item.parentIDs.count, parents.allSatisfy({ factors[$0] }) else {
                throw SigmaError.invalid("Для вложения укажите выбранные факторы без повторов.")
            }
            direct[child] = parents
        }
        var resolved: [Int: Set<Int>] = [:]
        var visiting: Set<Int> = []
        func visit(_ child: Int) throws -> Set<Int> {
            if let known = resolved[child] { return known }
            guard visiting.insert(child).inserted else { throw SigmaError.invalid("Вложение факторов содержит цикл.") }
            defer { visiting.remove(child) }
            let parents = direct[child] ?? []
            var result = Set(parents)
            for parent in parents { result.formUnion(try visit(parent)) }
            resolved[child] = result
            return result
        }
        return try predictors.indices.map { try visit($0).sorted() }
    }

    private static func marginalMeans(_ design: RegressionDesign, model: LinearRegressionModel, columns: [Column], rows: [Int],
                                      terms: [RegressionTerm], cancellation: () throws -> Void) throws -> [RegressionMarginalMean] {
        guard !terms.isEmpty else { return [] }
        var averages: [String: Double] = [:]
        for (predictor, column) in zip(model.predictors, columns) where !predictor.isCategorical {
            averages[predictor.id] = try Statistics.center(rows.compactMap { column.values[$0].number })
        }
        averages = try model.designMeans(averages, columns: columns, rows: rows)
        return try marginalMeanRows(design, model: model, averages: averages, terms: terms, cancellation: cancellation).map { row in
            RegressionMarginalMean(factor: row.factor, level: row.level, context: row.context, prediction: try model.predict(raw: row.design))
        }
    }

    struct MarginalMeanRow {
        let factor: String
        let level: Cell
        let context: String?
        let design: [Double]
        let settings: [String: Cell]

        var label: String { context.map { "\(level.text) (\($0))" } ?? level.text }
    }

    static func marginalMeanRows(_ design: RegressionDesign, model: LinearRegressionModel, averages: [String: Double],
                                 terms: [RegressionTerm], cancellation: () throws -> Void) throws -> [MarginalMeanRow] {
        let ids = Dictionary(uniqueKeysWithValues: model.predictors.enumerated().map { ($0.element.id, $0.offset) })
        let total = WorkbookReading.maxCells / max(1, design.names.count)
        let averaged = try model.predictors.map { predictor in
            if predictor.isCategorical {
                guard predictor.nested == nil || predictor.coding == .effects else {
                    throw SigmaError.invalid("Для скорректированных средних с вложенными факторами укажите EFFECT.")
                }
                let average = predictor.coding == .effects ? 0 : 1 / Double(predictor.levels.count)
                return Array(repeating: average, count: predictor.width)
            }
            guard let mean = averages[predictor.id], mean.isFinite else { throw Statistics.rangeError }
            return [mean]
        }
        var means: [MarginalMeanRow] = []
        for term in terms {
            let indices = term.predictorIDs.compactMap { ids[$0] }.sorted()
            // Selection can remove a term or one of its predictors.
            guard indices.count == term.predictorIDs.count else { continue }
            let factors = indices.filter { model.predictors[$0].isCategorical }
            guard !factors.isEmpty else { continue }
            let title = factors.map { model.predictors[$0].name }.joined(separator: " × ")
            let context = Set(factors.flatMap { design.ancestors[$0] }).subtracting(factors).sorted()
            let fixedIndices = (factors + context).sorted {
                let left = design.ancestors[$0].count, right = design.ancestors[$1].count
                return left == right ? $0 < $1 : left < right
            }
            var values: [Int: Cell] = [:]
            var scenario = averaged
            func append(at depth: Int) throws {
                try cancellation()
                if depth == fixedIndices.count {
                    guard means.count < total else { throw sizeError }
                    let levels = factors.compactMap { values[$0] }
                    let label = levels.count == 1 ? levels[0] : Cell.text(levels.map(\.text).joined(separator: " × "))
                    let names = context.compactMap { index in
                        values[index].map { "\(model.predictors[index].name) = \($0.text)" }
                    }
                    means.append(MarginalMeanRow(factor: title, level: label, context: names.isEmpty ? nil : names.joined(separator: ", "),
                                                 design: design.row(scenario), settings: Dictionary(uniqueKeysWithValues: values.map {
                                                     (model.predictors[$0.key].id, $0.value)
                                                 })))
                    return
                }
                let index = fixedIndices[depth], predictor = model.predictors[index]
                let parents = design.ancestors[index].compactMap { values[$0] }
                let levels = predictor.nested.map { nesting in
                    nesting.groups.first { $0.parentLevels == parents }?.levels ?? []
                } ?? predictor.levels
                for level in levels {
                    values[index] = level
                    scenario[index] = try predictor.encode(level, parents: parents)
                    try append(at: depth + 1)
                }
                values[index] = nil
            }
            try append(at: 0)
        }
        return means
    }

    // A translated product spans the same model only with the intercept and
    // both parent terms. Sequential SS additionally needs the parents first.
    private static func productOrigins(_ design: RegressionDesign, columns: [Column], rows: [Int],
                                       sequential: Bool, cancellation: () throws -> Void) throws -> [String: Double] {
        let products = design.groups.filter { $0.predictors.count == 2 }
        guard !products.isEmpty, design.includeConstant,
              design.predictors.allSatisfy({ $0.nested == nil }),
              design.groups.allSatisfy({ $0.predictors.count <= 2 }) else { return [:] }
        var parents: [Int: Int] = [:]
        for group in design.groups where group.predictors.count == 1 {
            parents[group.predictors[0]] = group.range.lowerBound
        }
        var origins: [String: Double] = [:]
        var seen = Set<Int>()
        for product in products {
            for i in product.predictors {
                guard let main = parents[i], !sequential || main < product.range.lowerBound else { return [:] }
                guard !design.predictors[i].isCategorical, seen.insert(i).inserted else { continue }
                try cancellation()
                let data = rows.compactMap { columns[i].values[$0].number }
                guard data.count == rows.count, let low = data.min(), let high = data.max() else { return [:] }
                if needsProductCentering(low: low, high: high) {
                    origins[columns[i].id] = try Statistics.sampleCenter(data).mean
                }
            }
        }
        return origins
    }

    static func needsProductCentering(low: Double, high: Double) -> Bool {
        // More than 2^10 spans from zero, squaring can erase over 20 bits
        // of the quadratic variation before the QR decomposition.
        let origin = Statistics.origin(minimum: low, maximum: high)
        return abs(origin) > 1024 * (high - low)
    }

    // Expand the fitted polynomial back into worksheet units for inference.
    // Apply each change of basis to the estimate and to the corresponding row
    // of R⁻¹ together. Keep the well-conditioned model for actual prediction.
    private static func worksheetParameters(_ model: LinearRegressionModel, design: RegressionDesign,
                                            columns: [[Double]], cancellation: () throws -> Void) throws -> LinearRegressionModel {
        guard let coding = model.surfaceCoding else { return model }
        let count = model.coefficients.count
        var rows = (0..<count).map { i in
            (model.inverse[i] + [model.coefficients[i]]).map { $0 / model.scales[i] }
        }
        var scales = model.scales
        scales[0] = 1
        func add(_ i: Int, to j: Int, times factor: Double) {
            guard factor != 0 else { return }
            for k in 0...count { rows[j][k] = rows[j][k].addingProduct(factor, rows[i][k]) }
        }
        for i in 1..<count { add(i, to: 0, times: -model.centers[i]) }
        let origins = design.predictors.map { coding[$0.id]?.midpoint ?? 0 }
        var main = Array(repeating: 0, count: origins.count)
        for group in design.groups where group.predictors.count == 1 {
            let i = group.predictors[0]
            main[i] = group.range.lowerBound
            add(main[i], to: 0, times: -origins[i])
        }
        for group in design.groups where group.predictors.count == 2 {
            try cancellation()
            let i = group.predictors[0], j = group.predictors[1]
            let a = origins[i], b = origins[j]
            guard a != 0 || b != 0 else { continue }
            // A factor contributes one column per contrast. Each product
            // changes only the matching parent column, in either term order.
            for (product, offsets) in zip(group.range, group.offsets) {
                let left = main[i] + offsets[0], right = main[j] + offsets[1]
                add(product, to: 0, times: a * b)
                add(product, to: left, times: -b)
                add(product, to: right, times: -a)
                // VIF uses the norm of the original centered, weighted product.
                var spread = 0.0
                for r in columns[product].indices {
                    if r.isMultiple(of: 4096) { try cancellation() }
                    let delta = columns[product][r] * scales[product]
                    let first = columns[left][r] * scales[left]
                    let second = columns[right][r] * scales[right]
                    spread = hypot(spread, delta.addingProduct(b, first).addingProduct(a, second))
                }
                guard spread.isFinite, spread > 0 else { throw Statistics.rangeError }
                scales[product] = spread
            }
        }
        var estimates: [Double] = []
        for i in rows.indices {
            estimates.append(rows[i].removeLast() * scales[i])
            for j in rows[i].indices { rows[i][j] *= scales[i] }
        }
        return LinearRegressionModel(response: model.response, predictors: model.predictors, confidence: model.confidence,
                                     additionalTerms: model.additionalTerms, explicitTerms: model.explicitTerms,
                                     weightColumn: model.weightColumn, yCenter: model.yCenter,
                                     centers: Array(repeating: 0, count: count), scales: scales, coefficients: estimates,
                                     inverse: rows, s: model.s, critical: model.critical,
                                     savedIntervalKind: model.savedIntervalKind)
    }

    fileprivate static func canRefine(_ inverse: [[Double]]) -> Bool {
        inverse.indices.allSatisfy { inverse[$0].indices.contains($0) && abs(inverse[$0][$0]) < 10_000 }
    }

    // A one-column partial F is t². Near 5%, recompute the tested block from
    // the worksheet, before QR centering, weight roots or SSE subtraction
    // round it. Keep the existing QR for fitting, prediction and rank.
    private struct Contrast {
        let p: Double
        let magnitude: Double
        let gap: Double
    }

    private struct SumsOfSquares {
        let terms: [Decimal]
        let error: Decimal
        let df: Int
        let unit: Double
    }

    private static func crossProducts(_ columns: [[Double]], weights: [Double]?,
                                      cancellation: () throws -> Void) throws -> SumsOfSquares? {
        // For adjusted SS, test the final block. For sequential SS,
        // test at its original position. Both use the full residual SS.
        // Eliminate the intercept by centering the cross-products. Scaling
        // each column by a power of two does not change the F ratio.
        let width = columns.count, n = columns[0].count
        let scales = columns.map { $0.lazy.map(abs).max()?.binade ?? 0 }
        guard scales.allSatisfy({ $0 > 0 }), n > width else { return nil }
        let weightUnit = weights?.max()?.binade ?? 1
        let origin = columns.indices.map { EqualVariances.decimal(columns[$0][0] / scales[$0]) }
        var gram = Array(repeating: Array(repeating: Decimal(0), count: width), count: width)
        var sums = Array(repeating: Decimal(0), count: width)
        var row = sums, mass = Decimal(0)
        for i in 0..<n {
            if i.isMultiple(of: 256) { try cancellation() }
            let w = weights.map { EqualVariances.decimal($0[i] / weightUnit) } ?? 1
            guard w > 0 else { return nil }
            mass += w
            for j in 0..<width {
                row[j] = EqualVariances.decimal(columns[j][i] / scales[j]) - origin[j]
                let weighted = row[j] * w
                sums[j] += weighted
                for k in 0...j { gram[j][k] += row[k] * weighted }
            }
        }
        for j in 0..<width {
            for k in 0...j { gram[j][k] -= sums[j] * sums[k] / mass }
        }
        let diagonal = gram.indices.map { gram[$0][$0] }
        let last = width - 1
        var terms = [Decimal]()
        for k in 0..<last {
            try cancellation()
            // Restrict refinement to well-conditioned models. A tiny
            // remaining pivot requires a separate rank decision.
            guard gram[k][k] > 0, gram[k][k] > diagonal[k] / 100_000_000 else { return nil }
            // Decimal can return NaN when a tiny covariance is divided
            // by a pivot. Compute the reciprocal at the pivot's scale.
            let reciprocal = 1 / gram[k][k]
            terms.append(gram[last][k] * gram[last][k] * reciprocal)
            for j in (k+1)...last {
                let multiplier = gram[j][k] * reciprocal
                for i in (k+1)...j { gram[j][i] -= multiplier * gram[i][k] }
            }
        }
        return SumsOfSquares(terms: terms, error: gram[last][last], df: n - width, unit: scales[last] * sqrt(weightUnit))
    }

    private static func contrast(_ sums: SumsOfSquares, tested: [Int],
                                 cancellation: () throws -> Void) throws -> Contrast? {
        let between = tested.reduce(Decimal(0)) { $0 + sums.terms[$1] }, within = sums.error
        guard between > 0, within > 0 else { return nil }
        let alpha = Decimal(1) / 20
        let result = try EqualVariances.fBoundary(between: between, within: within,
            m: tested.count, n: sums.df, alpha: alpha, cancellation: cancellation)
        guard let area = result.area, let gap = Double((alpha - area).description), abs(gap) <= 1e-8 else { return nil }
        // Backward elimination uses strict >, forward entry uses strict <.
        let p = result.p == 0.05 && area > alpha ? result.p.nextUp : result.p
        return Contrast(p: p, magnitude: sqrt(result.statistic), gap: gap)
    }

    private static func coefficientTable(_ names: [String], model: LinearRegressionModel,
                                         df: Int, refined: RegressionRefinement? = nil, refinedBounds: [(Double,Double)]? = nil,
                                         boundary: (Int) throws -> Contrast?) throws -> [RegressionCoefficient] {
        let raw = model.coefficients.indices.map { model.coefficients[$0] / model.scales[$0] }
        let correction = dot(raw, model.centers)
        func intercept(_ margin: Double) -> Double {
            Statistics.compensatedSum([model.yCenter, raw[0], -correction, margin])
        }
        let interceptWeights = model.centers.indices.map { index in
            index == 0 ? 1 / model.scales[0] : -model.centers[index] / model.scales[index]
        }
        return try names.indices.map { index in
            let constant = index == 0 && model.hasConstant
            let accurate = try refined?.parameter(index)
            let estimate = accurate?.estimate ?? (constant ? intercept(0) : raw[index])
            let variance = constant ? leverage(interceptWeights, inverse: model.inverse) : dot(model.inverse[index], model.inverse[index])
            let se = accurate?.error ?? (constant ? model.s * sqrt(variance) : model.s * sqrt(variance) / model.scales[index])
            let t = se > 0 ? estimate / se : nil
            var statistic = t.flatMap { $0.isFinite ? $0 : nil }
            var probability = try t.map { 2 * (try StudentT.survival(abs($0), df: Double(df))) }
            let margin = model.critical * se
            var lower = constant ? intercept(-margin) : estimate - margin
            var upper = constant ? intercept(margin) : estimate + margin
            if !constant || refined != nil, let area = probability, abs(area - 0.05) < 5e-10,
               let test = try boundary(index) {
                probability = test.p
                statistic = copysign(test.magnitude, estimate)
                if model.critical > 0, model.confidence == 0.95, model.intervalKind == .twoSided {
                    // Invert the small tail difference locally. Subtracting
                    // two rounded numbers here can give the opposite sign.
                    let density = try ContinuousDistribution.student.calculate("PDF", x: test.magnitude,
                                                                               first: Double(df), second: 0, third: 0)
                    let endpoint = test.gap / (2 * density) * se
                    if estimate > 0 { lower = endpoint } else { upper = -endpoint }
                }
            }
            if let refinedBounds { (lower, upper) = refinedBounds[index] }
            guard [estimate, se, lower, upper, variance].allSatisfy(\.isFinite) else { throw Statistics.rangeError }
            return RegressionCoefficient(term: names[index], estimate: estimate, standardError: se, t: statistic,
                                         p: probability, lower: lower, upper: upper, vif: constant || !model.hasConstant ? nil : max(1, refined?.vifs[index] ?? variance))
        }
    }

    private static func observations(_ indices: [Int], y: [Double], roots: [Double], columns: [[Double]], model: LinearRegressionModel,
                                     residuals: [Double]?, refinedLeverage: [Double]?, pressScale: Double, cancellation: () throws -> Void) throws -> (rows: [RegressionObservation], press: Double?) {
        var press: Double? = 0
        let rows = try indices.indices.map { row in
            if row.isMultiple(of: 256) { try cancellation() }
            let x = columns.map { $0[row] }
            let centered: Double
            if refinedLeverage != nil, let residuals {
                centered = y[row] - residuals[row]
            } else {
                centered = dot(x, model.coefficients) / roots[row]
            }
            let fitted = model.yCenter + centered
            let residual = residuals?[row] ?? (y[row] - centered)
            let h = min(1, refinedLeverage?[row] ?? leverage(x, inverse: model.inverse))
            let remainder = 1 - h
            let weightedResidual = residual * roots[row]
            let standardized = remainder > 1e-12 && model.s > 0 ? weightedResidual / (model.s * sqrt(remainder)) : nil
            let cooks = columns.isEmpty ? nil : standardized.map { $0 * $0 * h / (Double(columns.count) * remainder) }
            if remainder > 1e-12, let previous = press {
                let sum = previous + pow(weightedResidual * pressScale / remainder, 2)
                press = sum.isFinite ? sum : nil
            } else { press = nil }
            guard fitted.isFinite, residual.isFinite, h.isFinite else { throw Statistics.rangeError }
            return RegressionObservation(row: indices[row] + 1, fitted: fitted, residual: residual,
                                         standardizedResidual: standardized.flatMap { $0.isFinite ? $0 : nil },
                                         leverage: h, cooksDistance: cooks.flatMap { $0.isFinite ? $0 : nil })
        }
        return (rows, press)
    }

    fileprivate static func adjustedSS(_ term: [Int], coefficients: [Double], inverse: [[Double]], scale: Double) throws -> Double {
        // The adjusted sum of squares is the Wald quadratic form for the term's coefficient block.
        if term.count == 1, let i = term.first {
            // With large weights a row of R⁻¹ can be representable even when
            // its squared norm rounds to a subnormal or zero. Divide first.
            let length = norm(inverse[i])
            guard length > 0, length.isFinite else { throw collinearityError }
            let effect = coefficients[i] * scale / length
            return effect * effect
        }
        var cholesky = Array(repeating: Array(repeating: 0.0, count: term.count), count: term.count)
        var transformed = Array(repeating: 0.0, count: term.count)
        for i in 0..<term.count {
            for j in 0...i {
                var value = dot(inverse[term[i]], inverse[term[j]])
                for k in 0..<j { value -= cholesky[i][k] * cholesky[j][k] }
                if i == j {
                    guard value > 0, value.isFinite else { throw collinearityError }
                    cholesky[i][j] = sqrt(value)
                } else {
                    cholesky[i][j] = value / cholesky[j][j]
                }
            }
            var right = coefficients[term[i]] * scale
            for j in 0..<i { right -= cholesky[i][j] * transformed[j] }
            transformed[i] = right / cholesky[i][i]
        }
        return dot(transformed, transformed)
    }

    private struct Replicates {
        var weight = 0.0
        var mean = 0.0
    }

    private static func lackOfFit(y: [Double], rows: [Int], predictors: [Column], weights: [Double]?, sse: Double,
                                  errorDF: Int) throws -> [RegressionANOVARow] {
        var groups: [[Cell]: Replicates] = [:]
        // Accumulate in worksheet order, independent of the dictionary hash seed.
        var pure = 0.0, correction = 0.0
        for row in y.indices {
            let key = predictors.map { $0.values[rows[row]] }
            var group = groups[key, default: Replicates()]
            let weight = weights?[row] ?? 1
            let previous = group.weight
            group.weight += weight
            guard group.weight.isFinite else { throw Statistics.rangeError }
            let delta = y[row] - group.mean
            group.mean += delta * (weight / group.weight)
            let contrast = delta * (sqrt(weight) * sqrt(previous / group.weight))
            let increment = contrast * contrast - correction
            let next = pure + increment
            guard next.isFinite else { throw Statistics.rangeError }
            correction = (next - pure) - increment
            pure = next
            groups[key] = group
        }
        let pureDF = y.count - groups.count
        guard pureDF > 0 else { return [] }
        let lackDF = errorDF - pureDF
        var result: [RegressionANOVARow] = []
        if lackDF > 0 {
            result.append(try anovaRow("Недостаток согласия", df: lackDF, ss: max(0, sse - pure),
                                       errorMS: pure / Double(pureDF), errorDF: pureDF))
        }
        result.append(try anovaRow("Чистая ошибка", df: pureDF, ss: pure))
        return result
    }

    static func anovaRow(_ name: String, df: Int, ss: Double, errorMS: Double? = nil,
                                errorDF: Int = 0, refined: Double? = nil) throws -> RegressionANOVARow {
        let ms = ss / Double(df)
        guard ss.isFinite, ms.isFinite else { throw Statistics.rangeError }
        if let errorMS, errorMS > 0 {
            let f = ms / errorMS
            let p = try refined ?? Statistics.fSurvival(f, numeratorDF: Double(df), denominatorDF: Double(errorDF))
            return RegressionANOVARow(source: name, df: df, sumSquares: ss, meanSquare: ms, f: f.isFinite ? f : nil, p: p)
        }
        return RegressionANOVARow(source: name, df: df, sumSquares: ss, meanSquare: ms, f: nil, p: nil)
    }

    static func qr(_ columns: [[Double]], rhs: [Double], cancellation: () throws -> Void)
        throws -> (coefficients: [Double], inverse: [[Double]], sse: Double, projected: [Double]) {
        try solveQR(qrFactor(columns, rhs: rhs, cancellation: cancellation))
    }

    typealias QRFactor = (columns: [[Double]], rhs: [Double], rank: Int)

    private static func solveQR(_ factor: QRFactor)
        throws -> (coefficients: [Double], inverse: [[Double]], sse: Double, projected: [Double]) {
        let (columns, rhs, rank) = factor
        let p = columns.count
        guard rank == p else { throw collinearityError }
        var inverse = Array(repeating: Array(repeating: 0.0, count: p), count: p)
        for i in (0..<p).reversed() {
            inverse[i][i] = 1 / columns[i][i]
            for j in (i + 1)..<p {
                var sum = 0.0
                for k in (i + 1)...j { sum += columns[k][i] * inverse[k][j] }
                inverse[i][j] = -sum / columns[i][i]
            }
        }
        let upper = Array(rhs.prefix(p))
        let beta = inverse.map { dot($0, upper) }
        let sse = rhs.dropFirst(p).reduce(0) { $0 + $1 * $1 }
        guard beta.allSatisfy(\.isFinite), sse.isFinite else { throw Statistics.rangeError }
        return (beta, inverse, sse, upper)
    }

    static func qrFactor(_ columns: [[Double]], rhs: [Double], reflection: ((Int, [Double]) -> Void)? = nil,
                         cancellation: () throws -> Void)
        throws -> QRFactor {
        var columns = columns, rhs = rhs
        let p = columns.count, n = rhs.count
        let tolerance = Double.ulpOfOne * Double(max(n, p)) * 8
        for k in 0..<p {
            try cancellation()
            var v = Array(columns[k][k...])
            let length = norm(v)
            guard length > tolerance, length.isFinite else { return (columns, rhs, k) }
            let diagonal = -copysign(length, v[0])
            v[0] -= diagonal
            let vNorm = norm(v)
            for i in v.indices { v[i] /= vNorm }
            reflection?(k, v)
            for j in (k + 1)..<p { reflect(v, from: k, in: &columns[j]) }
            reflect(v, from: k, in: &rhs)
            columns[k][k] = diagonal
        }
        return (columns, rhs, p)
    }

    static func reflect(_ vector: [Double], from start: Int, in column: inout [Double]) {
        if vector.count >= 128 {
            precondition(start >= 0 && start <= column.count - vector.count)
            let n = Int32(vector.count)
            column.withUnsafeMutableBufferPointer { buffer in
                let tail = buffer.baseAddress!.advanced(by: start)
                let product = cblas_ddot(n, vector, 1, tail, 1)
                cblas_daxpy(n, -2 * product, vector, 1, tail, 1)
            }
            return
        }
        var product = 0.0
        for i in vector.indices { product += vector[i] * column[start + i] }
        for i in vector.indices { column[start + i] -= 2 * product * vector[i] }
    }

    static func leverage(_ row: [Double], inverse: [[Double]]) -> Double {
        var sum = 0.0
        for column in row.indices {
            var element = 0.0
            for i in 0...column { element += row[i] * inverse[i][column] }
            sum += element * element
        }
        return sum
    }

    static func dot(_ a: [Double], _ b: [Double]) -> Double {
        zip(a, b).reduce(0) { $0 + $1.0 * $1.1 }
    }

    private static func norm(_ values: [Double]) -> Double { values.reduce(0, hypot) }

    private static func levelOrder(_ first: Cell, _ second: Cell) -> Bool {
        if let a = first.number, let b = second.number { return a < b }
        return first.text < second.text
    }

    private static let sizeError = SigmaError.invalid("Расширенная матрица предикторов превышает лимит размера листа.")
    private static let degreesError = SigmaError.invalid("Нужны заполненные строки, оставляющие хотя бы одну степень свободы ошибки.")
    private static let collinearityError = SigmaError.invalid("Предикторы линейно зависимы. Уберите дублирующий предиктор или уровень.")

    private static func variationError(_ column: String) -> SigmaError {
        .invalid("У предиктора «\(column)» нет вариации среди заполненных строк.")
    }
}
