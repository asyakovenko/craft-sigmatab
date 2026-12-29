import Foundation

enum LikelihoodRegression {
    typealias CenteredScore = (Int, Double) -> Double
    static let maxParameters = 128
    static let dependent = SigmaError.invalid("Предикторы линейно зависимы или не меняются.")

    struct Row {
        let loss: Double
        let score: Double
        let weight: Double
    }

    struct Fit {
        let estimates: [Double]
        let covariance: MixedMatrix
        let eta: [Double]
        let loss: Double
        var finalRows: [Row]? = nil
    }

    struct DesignMatrix {
        let matrix: MixedMatrix
        let centers: [Double]
        let scales: [Double]
    }

    static func designMatrix(_ design: RegressionDesign, predictors: [Column], rows: [Int], allowsConstantColumns: Bool = false,
                             cancellation: () throws -> Void) throws -> DesignMatrix {
        let n = rows.count, p = design.names.count
        var matrix = MixedMatrix(rows: n, columns: p)
        for (position, index) in rows.enumerated() {
            if position.isMultiple(of: 256) { try cancellation() }
            let row = try design.row(design.encode(predictors.map { $0.values[index] }))
            guard row.allSatisfy(\.isFinite) else { throw Statistics.rangeError }
            for column in row.indices { matrix[position, column] = row[column] }
        }
        var centers = Array(repeating: 0.0, count: p)
        var scales = Array(repeating: 1.0, count: p)
        for column in 1..<p {
            try cancellation()
            let center = try Statistics.center((0..<n).map { matrix[$0, column] })
            let deviation = (0..<n).reduce(0.0) { hypot($0, matrix[$1, column] - center) } / sqrt(Double(n))
            guard deviation.isFinite, deviation > 0 || allowsConstantColumns else { throw dependent }
            let scale = deviation > 0 ? deviation : 1
            centers[column] = center
            scales[column] = scale
            for row in 0..<n { matrix[row, column] = (matrix[row, column] - center) / scale }
        }
        return DesignMatrix(matrix: matrix, centers: centers, scales: scales)
    }

    static func fit(x: MixedMatrix, initial: Double, noConvergence: SigmaError, cancellation: () throws -> Void,
                    centeredScore: CenteredScore? = nil,
                    stopAfterStep: ((Int, [Double], MixedMatrix) -> Bool)? = nil,
                    evaluate: (Int, Double) -> Row) throws -> Fit {
        // Iterate on changes from the intercept. Adding a tiny fitted effect to
        // a large log mean before computing the score can flip a Wald decision.
        var start = Array(repeating: 0.0, count: x.columns)
        guard let centeredScore else {
            start[0] = initial
            return try fit(x: x, start: start, iterations: 80, noConvergence: noConvergence,
                           cancellation: cancellation, stopAfterStep: stopAfterStep, evaluate: evaluate)
        }
        let fitted = try fit(x: x, start: start, iterations: 80, refine: true, noConvergence: noConvergence,
                             cancellation: cancellation, stopAfterStep: stopAfterStep.map { stop in
            { iteration, offsets, covariance in stop(iteration, offsets.map { initial + $0 }, covariance) }
        }) { index, offset in
            let row = evaluate(index, initial + offset)
            guard abs(offset) < 0.5 else { return row }
            let score = centeredScore(index, offset)
            guard score.isFinite else { return row }
            return Row(loss: row.loss, score: score, weight: row.weight)
        }
        var estimates = fitted.estimates
        estimates[0] += initial
        return Fit(estimates: estimates, covariance: fitted.covariance,
                   eta: fitted.eta.map { initial + $0 }, loss: fitted.loss, finalRows: fitted.finalRows)
    }

    static func fit(x: MixedMatrix, start: [Double], iterations: Int, refine: Bool = false,
                    likelihoodTolerance: Double = 0, coefficientTolerance: Double = 1e-8,
                    noConvergence: SigmaError, cancellation: () throws -> Void,
                    stepReported: (Double) -> Void = { _ in },
                    stopAfterStep: ((Int, [Double], MixedMatrix) -> Bool)? = nil,
                    evaluate: (Int, Double) -> Row) throws -> Fit {
        let n = x.rows, p = x.columns
        guard start.count == p else { throw noConvergence }
        var estimates = start
        var eta = x.multiply(MixedMatrix(column: start)).values
        var evaluations = eta.enumerated().map { evaluate($0.offset, $0.element) }
        var loss = evaluations.reduce(0.0) { $0 + $1.loss }
        guard loss.isFinite else { throw noConvergence }
        stepReported(loss)
        var converged = false
        for iteration in 0...iterations {
            try cancellation()
            var weightedDesign = x
            for column in 0..<p {
                for row in 0..<n { weightedDesign[row, column] *= evaluations[row].weight }
            }
            let information = x.multiply(weightedDesign, transpose: true)
            guard let covariance = information.inversePositiveDefinite()?.matrix,
                  covariance.values.allSatisfy(\.isFinite) else { throw iteration == 0 ? dependent : noConvergence }
            let gradient = x.multiply(MixedMatrix(column: evaluations.map(\.score)), transpose: true)
            let step = covariance.multiply(gradient)
            let direction = x.multiply(step).values
            guard let largest = direction.map(abs).max(), largest.isFinite else { throw noConvergence }
            // Use one final accepted Newton correction and refresh its covariance.
            let finishing = largest <= coefficientTolerance
            if converged || finishing && (!refine || largest == 0 || iteration == iterations) {
                return Fit(estimates: estimates, covariance: covariance, eta: eta, loss: loss,
                           finalRows: refine ? evaluations : nil)
            }
            guard iteration < iterations else { throw noConvergence }
            var fraction = 1.0
            var improved = false
            for _ in 0..<36 {
                try cancellation()
                let nextEta = zip(eta, direction).map { $0 + fraction * $1 }
                let next = nextEta.enumerated().map { evaluate($0.offset, $0.element) }
                let nextLoss = next.reduce(0.0) { $0 + $1.loss }
                // For canonical log/logit the curvature changes by at most
                // exp(largest) along the step. At convergence a full Newton
                // step still decreases the exact loss even if its rounded
                // difference is lost in the per-row log likelihoods.
                if nextLoss.isFinite, finishing || nextLoss <= loss + 8 * loss.ulp {
                    converged = finishing || (likelihoodTolerance > 0 && abs(loss - nextLoss) <= likelihoodTolerance
                        && fraction * largest <= coefficientTolerance)
                        || (stopAfterStep?(iteration + 1, nextEta, covariance) ?? false)
                    eta = nextEta
                    evaluations = next
                    loss = nextLoss
                    estimates = zip(estimates, step.values).map { $0 + fraction * $1 }
                    stepReported(loss)
                    improved = true
                    break
                }
                fraction /= 2
            }
            guard improved else { throw noConvergence }
        }
        throw noConvergence
    }

    static func uncoded(_ fit: Fit, centers: [Double], scales: [Double]) -> (estimates: [Double], standardErrors: [Double]) {
        (uncodedEstimates(fit.estimates, centers: centers, scales: scales),
         standardErrors(fit.covariance, centers: centers, scales: scales))
    }

    static func uncodedEstimates(_ estimates: [Double], centers: [Double], scales: [Double]) -> [Double] {
        let scaled = zip(estimates, scales).map(/)
        return [scaled[0] - LinearRegression.dot(scaled, centers)] + scaled.dropFirst()
    }

    static func standardErrors(_ covariance: MixedMatrix, centers: [Double], scales: [Double]) -> [Double] {
        let intercept = centers.indices.map { $0 == 0 ? 1 : -centers[$0] / scales[$0] }
        return scales.indices.map { index in
            index == 0 ? sqrt(covariance.quadratic(intercept)) : sqrt(covariance[index, index]) / scales[index]
        }
    }
}

public struct RegressionChiSquareTest: Codable, Equatable, Sendable {
    public let name: String
    public let df: Int
    public let statistic: Double
    public let p: Double

    init(_ name: String, _ df: Int, _ statistic: Double) throws {
        guard df > 0, statistic.isFinite, statistic >= 0 else { throw Statistics.rangeError }
        self.name = name
        self.df = df
        self.statistic = statistic
        p = try ChiSquare.survival(statistic, df: df)
    }

    static func wald(_ name: String, _ range: Range<Int>, fit: LikelihoodRegression.Fit) throws -> Self {
        guard let information = fit.covariance.squareBlock(range).inversePositiveDefinite()?.matrix else {
            throw LikelihoodRegression.dependent
        }
        return try Self(name, range.count, max(0, information.quadratic(Array(fit.estimates[range]))))
    }
}
