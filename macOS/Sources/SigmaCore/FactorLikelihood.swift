import Foundation

extension FactorAnalysis {
    struct LikelihoodFit {
        let loadings: MixedMatrix
        let iterations: [Iteration]
        let converged: Bool
        let boundary: [Int]
    }

    private struct Profile {
        let objective: Double
        let values: [Double]
        let vectors: MixedMatrix

        init?(matrix: MixedMatrix, logUniqueness: [Double], retained: Int, cancellation: () throws -> Void) throws {
            let scales = logUniqueness.map { exp(-$0 / 2) }
            var scaled = matrix
            for column in scales.indices {
                for row in scales.indices {
                    scaled[row, column] *= scales[row] * scales[column]
                }
            }
            try cancellation()
            guard scaled.values.allSatisfy(\.isFinite), let eigen = scaled.spectralDecomposition(),
                  eigen.values.allSatisfy({ $0.isFinite && $0 > 0 }) else {
                return nil
            }
            values = eigen.values
            vectors = eigen.vectors
            objective = values.dropLast(retained).reduce(0) { $0 + $1 - log($1) - 1 }
        }
    }

    static func fitLikelihood(_ matrix: MixedMatrix, count: Int, inverse: MixedMatrix, prior: [Double]?,
                              maximum: Int, tolerance: Double, cancellation: () throws -> Void) throws -> LikelihoodFit {
        let p = matrix.rows
        guard count > 0, count < p else {
            throw SigmaError.invalid("Для максимального правдоподобия число факторов должно быть меньше числа переменных.")
        }
        guard (1...10_000).contains(maximum), tolerance.isFinite, tolerance > 0, tolerance < 1 else {
            throw SigmaError.invalid("Задайте число итераций от 1 до 10 000 и критерий сходимости между 0 и 1.")
        }
        if let prior {
            guard prior.count == p, prior.allSatisfy({ $0 >= 0 && $0 <= 1 }) else {
                throw SigmaError.invalid("Укажите по одной начальной общности от 0 до 1 на каждую переменную.")
            }
        }
        let floor = log(tolerance)
        var logUnique = (0..<p).map { index in
            max(floor, prior.map { log(1 - $0[index]) } ?? -log(inverse[index, index]))
        }
        guard var profile = try Profile(matrix: matrix, logUniqueness: logUnique, retained: count, cancellation: cancellation) else {
            throw SigmaError.invalid("Для максимального правдоподобия нужна положительно определённая корреляционная матрица.")
        }
        var iterations = [Iteration(objective: profile.objective, change: 0, halvings: 0, exact: false)]
        var converged = false
        var atBoundary = Set<Int>()

        for _ in 1..<maximum {
            try cancellation()
            let residualCount = p - count
            var gradient = Array(repeating: 0.0, count: p)
            for i in 0..<p {
                for k in 0..<residualCount {
                    let v = profile.vectors[i, k]
                    gradient[i] += (1 - profile.values[k]) * v * v
                }
            }
            let free = (0..<p).filter { !atBoundary.contains($0) && (logUnique[$0] > floor || gradient[$0] < 0) }
            if free.isEmpty {
                converged = true
                break
            }

            // Approximate Hessian from the residual eigenspace. For a small matrix,
            // use the exact Hessian when its Newton direction is well conditioned.
            var residual = MixedMatrix(rows: free.count, columns: residualCount)
            for (i, row) in free.enumerated() {
                for k in 0..<residualCount { residual[i, k] = profile.vectors[row, k] }
            }
            let projection = residual.multiply(residual, transposeOther: true)
            var approximate = projection
            for i in free.indices {
                for j in free.indices { approximate[i, j] *= projection[i, j] }
                approximate[i, i] += 1e-12
            }
            let target = MixedMatrix(column: free.map { -gradient[$0] })
            let approximateStep = approximate.inversePositiveDefinite()?.matrix.multiply(target).values ?? target.values
            let exact = p <= 48 ? exactDirection(profile, residual: residual, projection: projection,
                                                 free: free, target: target) : nil
            let acceptableExact = exact.map { direction in
                (direction.map(abs).max() ?? 0) <= max(1, 2 * (approximateStep.map(abs).max() ?? 0))
            } ?? false
            let direction = acceptableExact ? exact ?? approximateStep : approximateStep
            var step = 1.0
            var accepted = false
            for halving in 0...25 {
                var candidate = logUnique
                for (i, row) in free.enumerated() {
                    candidate[row] = max(floor, logUnique[row] + step * direction[i])
                }
                if candidate.allSatisfy(\.isFinite),
                   let trial = try Profile(matrix: matrix, logUniqueness: candidate, retained: count, cancellation: cancellation),
                   trial.objective <= profile.objective + 1e-12 {
                    let change = zip(logUnique, candidate).map { abs($0 - $1) }.max() ?? 0
                    let improvement = profile.objective - trial.objective
                    // Once a descent step crosses the lower bound, estimate the remaining
                    // uniquenesses conditional on that boundary solution.
                    atBoundary.formUnion(free.filter { candidate[$0] == floor && logUnique[$0] > floor })
                    logUnique = candidate
                    profile = trial
                    iterations.append(Iteration(objective: trial.objective, change: change, halvings: halving, exact: acceptableExact))
                    converged = improvement < 1e-6 || change < tolerance
                    accepted = true
                    break
                }
                step /= 2
            }
            if converged || !accepted { break }
        }

        var loadings = MixedMatrix(rows: p, columns: count)
        for column in 0..<count {
            let k = p - 1 - column
            let weight = sqrt(max(0, profile.values[k] - 1))
            guard weight > 0 else {
                throw SigmaError.invalid("В оптимальном решении дисперсия одного из факторов равна нулю.")
            }
            for row in 0..<p {
                loadings[row, column] = profile.vectors[row, k] * exp(logUnique[row] / 2) * weight
            }
        }
        return LikelihoodFit(loadings: loadings, iterations: iterations, converged: converged,
                             boundary: logUnique.indices.filter { logUnique[$0] == floor })
    }

    private static func exactDirection(_ profile: Profile, residual: MixedMatrix, projection: MixedMatrix,
                                       free: [Int], target: MixedMatrix) -> [Double]? {
        let p = profile.values.count
        let q = residual.columns
        var weighted = residual
        for k in 0..<q {
            for i in free.indices { weighted[i, k] *= profile.values[k] }
        }
        let weightedProjection = weighted.multiply(residual, transposeOther: true)
        var hessian = projection
        for i in free.indices {
            for j in free.indices { hessian[i, j] *= weightedProjection[i, j] }
        }
        for k in 0..<q {
            let value = profile.values[k]
            for l in q..<p {
                let other = profile.values[l]
                guard other - value > Double.ulpOfOne * max(1, other) else { return nil }
                let scale = (1 - value) * (value + other) / (other - value)
                let cross = free.map { profile.vectors[$0, k] * profile.vectors[$0, l] }
                for i in free.indices {
                    for j in 0...i {
                        let entry = hessian[i, j] + scale * cross[i] * cross[j]
                        hessian[i, j] = entry
                        hessian[j, i] = entry
                    }
                }
            }
        }
        return hessian.inversePositiveDefinite()?.matrix.multiply(target).values
    }
}
