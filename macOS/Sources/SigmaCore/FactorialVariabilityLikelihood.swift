import Foundation

extension FactorialAnalysis {
    static func fitVariabilityLikelihood(_ prepared: Prepared, covariates: [Column], order: Column?,
                                         options: Options, cancellation: () throws -> Void) throws -> Outcome {
        let response = prepared.response
        let columns = prepared.predictors
        let predictors: [RegressionPredictor] = columns.map {
            .init(id: $0.id, name: $0.name, levels: [], coding: nil, nested: nil)
        }
        let failure = SigmaError.invalid("Для указанных строк и членов модели не найдена конечная оценка максимального правдоподобия.")
        let design = try RegressionDesign(predictors: predictors, terms: [], limit: LikelihoodRegression.maxParameters,
                                          limitError: failure)
        guard let weight = prepared.weight else { throw failure }
        let rows = response.values.indices.filter { response.values[$0].number != nil && weight.values[$0].number != nil }
        let n = rows.count, width = design.names.count
        guard n >= width else { throw failure }
        let counts = rows.compactMap { weight.values[$0].number }
        let logged = rows.map { index -> Double? in
            response.values[index].number.flatMap { $0 > 0 ? log($0) : nil }
        }
        guard let offset = logged.compactMap({ $0 }).max() else { throw failure }
        let centered = logged.map { $0.map { $0 - offset } }
        let designData = try LikelihoodRegression.designMatrix(design, predictors: columns, rows: rows, cancellation: cancellation)
        let x = designData.matrix
        let sum = zip(centered, counts).reduce(0.0) { sum, pair in
            sum + (pair.0.map { exp(2 * $0) * pair.1 } ?? 0)
        }
        let initial = log(sum / counts.reduce(0, +)) / 2
        var start = Array(repeating: 0.0, count: width)
        start[0] = initial
        // ν s²/σ² ~ χ²(ν). Subtract response-only constants from the negative log likelihood.
        let optimized = try LikelihoodRegression.fit(x: x, start: start, iterations: 100, coefficientTolerance: 1e-10,
                                                      noConvergence: failure, cancellation: cancellation) { index, eta in
            let nu = counts[index]
            guard let observed = centered[index] else {
                return .init(loss: nu * eta, score: -nu, weight: 0)
            }
            let delta = 2 * (observed - eta)
            let change = expm1(delta)
            return .init(loss: nu / 2 * (change - delta), score: nu * change, weight: 2 * nu * exp(delta))
        }
        // The expected information for η = ln σ is 2ν per observation, including zero deviations.
        var weighted = x
        for column in 0..<width {
            for row in 0..<n { weighted[row, column] *= 2 * counts[row] }
        }
        let information = x.multiply(weighted, transpose: true)
        guard let covariance = information.inversePositiveDefinite()?.matrix else { throw failure }
        let fit = LikelihoodRegression.Fit(estimates: optimized.estimates, covariance: covariance,
                                           eta: optimized.eta, loss: optimized.loss)
        let scaled = LikelihoodRegression.uncoded(fit, centers: designData.centers, scales: designData.scales)
        var estimates = scaled.estimates
        estimates[0] += offset
        let alpha = (1 - options.confidence) / 2
        let critical = -Statistics.normalQuantile(options.intervalType == 0 ? alpha : 2 * alpha)
        let coefficients = design.names.indices.map { index -> RegressionCoefficient in
            let estimate = estimates[index], se = scaled.standardErrors[index], z = estimate / se
            return .init(term: design.names[index], estimate: estimate, standardError: se,
                         t: z, p: erfc(abs(z) / sqrt(2)), lower: estimate - critical * se,
                         upper: estimate + critical * se, vif: nil)
        }
        guard coefficients.allSatisfy({ $0.estimate.isFinite && $0.standardError.isFinite && $0.standardError > 0
                && $0.t?.isFinite == true && $0.lower.isFinite && $0.upper.isFinite }) else { throw failure }
        let model = try LinearRegressionModel.variabilityLikelihoodModel(response: response, predictors: predictors,
            coefficients: fit.estimates, covariance: covariance, centers: designData.centers, scales: designData.scales,
            offset: offset, confidence: options.confidence, interval: options.regressionInterval, errorDF: n - width)
        var observations: [RegressionObservation] = []
        var zeros: [Int: Result.ZeroDeviationRow] = [:]
        for index in rows.indices {
            if index.isMultiple(of: 256) { try cancellation() }
            let estimate = offset + fit.eta[index]
            let fitted = exp(estimate)
            guard fitted.isFinite, fitted > 0 else { throw failure }
            let row = rows[index] + 1
            let leverage = min(1, max(0, 2 * counts[index] * covariance.quadratic((0..<width).map { x[index, $0] })))
            guard let observed = logged[index] else {
                zeros[row] = .init(logFit: estimate, leverage: leverage)
                continue
            }
            let residual = observed - estimate
            let standardized = leverage < 1 ? residual * sqrt(2 * counts[index] / (1 - leverage)) : nil
            observations.append(.init(row: row, fitted: estimate, residual: residual, standardizedResidual: standardized,
                                      leverage: leverage, cooksDistance: nil))
        }
        let regression = LinearRegressionResult(model: model, coefficients: coefficients, anova: [], observations: observations,
            missing: response.values.count - n, excludedZeroWeights: nil, errorDF: n - width, s: 0,
            rSquared: 0, adjustedRSquared: 0, predictedRSquared: nil, press: nil,
            residualHistogram: [], marginalMeans: nil)
        let oneBasedRows = rows.map { $0 + 1 }
        let effects = zip(prepared.terms, coefficients.dropFirst()).compactMap { term, coefficient -> Effect? in
            guard !term.label.isEmpty else { return nil }
            return .init(term: coefficient.term, label: term.label, value: 2 * coefficient.estimate, statistic: coefficient.t)
        }
        let means = try prepared.marginalMeans(options.meanTerms, covariates: covariates, rows: oneBasedRows, cancellation: cancellation) {
            let prediction = try model.predict(raw: $0)
            return (prediction.value, prediction.standardError)
        }
        var result = Result(fit: regression, anova: [], factors: prepared.factors, effects: effects,
                            excludedTerms: prepared.excludedTerms, margin: effects.isEmpty ? nil : -Statistics.normalQuantile(alpha),
                            pseudoSE: nil, graphs: options.graphs, residual: options.residual, order: order?.numbers,
                            intervalType: options.intervalType, sourceRowCount: response.values.count,
                            uncodedEquation: prepared.equation(estimates), means: means,
                            zeroDeviationRows: zeros.isEmpty ? nil : zeros)
        if let inputs = prepared.predictionInputs(rows: oneBasedRows, covariates: covariates, general: false) {
            result.predictionModel = model.usingFactorialDesign(inputs)
        }
        return Outcome(result: result, matrix: prepared.matrix(rows: oneBasedRows))
    }
}
