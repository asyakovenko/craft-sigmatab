import Foundation

extension BinaryLogistic {
    public struct FactorialControls: Sendable {
        let groups: [(name: String, columns: [Int])]
        let patterns: [Column]
        let weight: Column?
        let hosmerGroups: Int
        let sequential: Bool
        let interval: PredictionIntervalKind
        let iterations: Int
        let convergence: Double
        let start: [Double]?
    }

    public struct FactorialStatistics: Codable, Equatable, Sendable {
        public struct Deviance: Codable, Equatable, Sendable {
            public let name: String
            public let df: Int
            public let deviance: Double
            public let mean: Double?
            public let p: Double?
        }

        public struct Group: Codable, Equatable, Sendable {
            public let count: Int
            public let observed: Double
            public let expected: Double
            public let trials: Double
        }

        public struct Diagnostic: Codable, Equatable, Sendable {
            public let pearson: Double?
            public let deletedDeviance: Double?
            public let standardizedPearson: Double?
            public let cook: Double?
            public let dfits: Double?
            public let deltaChiSquare: Double?
            public let deltaDeviance: Double?
            public let adjustedResponse: Double?
            public let internalWeight: Double
        }

        public let deviance: [Deviance]
        public let hosmer: Test?
        public let hosmerTable: [Group]
        public let vif: [Double?]
        public let diagnostics: [Diagnostic]
    }

    static func factorialStatistics(_ settings: FactorialControls, model: Model, matrix: MixedMatrix,
                                    fitted: LikelihoodRegression.Fit, data: [Counts], sorted: [Int],
                                    observations: [Observation], error: Double, totalDeviance: Double, nullLoss: Double,
                                    evaluate: (Int, Double) -> LikelihoodRegression.Row,
                                    cancellation: () throws -> Void) throws -> FactorialStatistics {
        let p = matrix.columns, n = matrix.rows
        func deviance(_ name: String, _ df: Int, _ value: Double, test: Bool = true) throws -> FactorialStatistics.Deviance {
            let probability = test && df > 0 ? try ChiSquare.survival(value, df: df) : nil
            return FactorialStatistics.Deviance(name: name, df: df, deviance: value, mean: df > 0 ? value / Double(df) : nil, p: probability)
        }
        func loss(for columns: [Int]) throws -> Double {
            if columns.count == p { return fitted.loss }
            if columns.count == 1 { return nullLoss }
            var design = MixedMatrix(rows: n, columns: columns.count)
            for (index, column) in columns.enumerated() {
                for row in 0..<n { design[row, index] = matrix[row, column] }
            }
            let start = columns.map { fitted.estimates[$0] }
            return try LikelihoodRegression.fit(x: design, start: start, iterations: settings.iterations,
                                                 coefficientTolerance: settings.convergence, noConvergence: noConvergence,
                                                 cancellation: cancellation, evaluate: evaluate).loss
        }
        var tests = [try deviance("Модель", p - 1, max(0, totalDeviance - error))]
        var included = [0]
        var previous = nullLoss
        for group in settings.groups {
            try cancellation()
            let change: Double
            if settings.sequential {
                included += group.columns
                let next = try loss(for: included)
                change = 2 * max(0, previous - next)
                previous = next
            } else {
                let omitted = Set(group.columns)
                let reduced = try loss(for: (0..<p).filter { !omitted.contains($0) })
                change = 2 * max(0, reduced - fitted.loss)
            }
            tests.append(try deviance(group.name, group.columns.count, change))
        }
        tests.append(try deviance("Ошибка", n - p, error, test: false))
        tests.append(try deviance("Всего", n - 1, totalDeviance, test: false))

        let weights = fitted.eta.enumerated().map { evaluate($0, $1).weight }
        let sum = weights.reduce(0, +)
        let vif: [Double?] = [nil] + (1..<p).map { column -> Double? in
            let center = data.indices.reduce(0.0) { $0 + matrix[$1, column] * (weights[$1] / sum) }
            let ss = data.indices.reduce(0.0) { partial, row in
                let delta = matrix[row, column] - center
                return partial + weights[row] * delta * delta
            }
            let value = ss * fitted.covariance[column, column]
            return value.isFinite ? max(1, value) : nil
        }
        let diagnostics = zip(data, observations).enumerated().map { index, pair -> FactorialStatistics.Diagnostic in
            let (counts, observation) = pair
            let prediction = model.link.evaluate(fitted.eta[index]), h = observation.leverage
            let delta = counts.positive * prediction.complement - counts.negative * prediction.probability
            let variance = counts.total * prediction.complement * prediction.probability
            let pearson = variance > 0 ? delta / sqrt(variance) : nil
            let normalized = h < 1 ? pearson.map { $0 / sqrt(1 - h) } : nil
            let chi = normalized.map { $0 * $0 }
            let change = chi.map { observation.devianceResidual * observation.devianceResidual + h * $0 }
            let sign = delta < 0 ? -1.0 : 1
            let adjusted = prediction.slope > 0 ? fitted.eta[index] + delta / (counts.total * prediction.slope) : nil
            return FactorialStatistics.Diagnostic(
                pearson: finite(pearson), deletedDeviance: finite(change.map { sign * sqrt($0) }),
                standardizedPearson: finite(normalized), cook: finite(chi.map { $0 * h / (Double(p - 1) * (1 - h)) }),
                dfits: finite(normalized.map { $0 * sqrt(h / (1 - h)) }), deltaChiSquare: finite(chi),
                deltaDeviance: finite(change), adjustedResponse: finite(adjusted), internalWeight: weights[index])
        }

        let trials = data.reduce(0.0) { $0 + ($1.rawTotal ?? $1.total) }
        let width = trials / Double(settings.hosmerGroups)
        var patternIndices: [[Cell]: Int] = [:]
        var patterns: [(trials: Double, observed: Double, expected: Double)] = []
        for index in sorted {
            let row = data[index], size = row.rawTotal ?? row.total
            let key = settings.patterns.map { $0.values[row.row] }
            let observed = row.rawPositive ?? row.positive
            let expected = size * observations[index].probability
            if let position = patternIndices[key] {
                patterns[position].trials += size
                patterns[position].observed += observed
                patterns[position].expected += expected
            } else {
                patternIndices[key] = patterns.count
                patterns.append((size, observed, expected))
            }
        }
        var assigned = 0.0, observed = 0.0, expected = 0.0, groupTrials = 0.0, count = 0
        var groups: [FactorialStatistics.Group] = []
        var statistic = 0.0, valid = true
        for (position, pattern) in patterns.enumerated() {
            count += 1
            groupTrials += pattern.trials
            observed += pattern.observed
            expected += pattern.expected
            let target = floor(max(Double(groups.count + 1) * width, assigned + width))
            if position + 1 < patterns.count, assigned + groupTrials < target { continue }
            groups.append(.init(count: count, observed: observed, expected: expected, trials: groupTrials))
            let delta = observed - expected
            let expectedNegative = groupTrials - expected
            if expected > 0 && expectedNegative > 0 {
                statistic += delta * delta * (1 / expected + 1 / expectedNegative)
            } else { valid = false }
            assigned += groupTrials
            count = 0
            observed = 0
            expected = 0
            groupTrials = 0
        }
        let hosmer = valid && groups.count > 2 && statistic.isFinite
            ? try Test("Хосмер–Лемешоу", groups.count - 2, statistic) : nil
        return FactorialStatistics(deviance: tests, hosmer: hosmer, hosmerTable: groups, vif: vif, diagnostics: diagnostics)
    }

    static func uncodedCovariance(_ model: Model) throws -> [[Double]] {
        let p = model.estimates.count
        guard let covariance = MixedMatrix(rows: p, columns: p, packed: model.covariance) else {
            throw SigmaError.invalid("Ковариационная матрица недоступна.")
        }
        let first = (0..<p).map { $0 == 0 ? 1.0 : -model.centers[$0] / model.scales[$0] }
        let cross = covariance.multiply(MixedMatrix(column: first)).values
        let variance = LinearRegression.dot(first, cross)
        return (0..<p).map { i in
            (0..<p).map { j in
                if i == 0 { return j == 0 ? variance : cross[j] / model.scales[j] }
                if j == 0 { return cross[i] / model.scales[i] }
                return covariance[i, j] / model.scales[i] / model.scales[j]
            }
        }
    }

    private static func finite(_ value: Double?) -> Double? { value.flatMap { $0.isFinite ? $0 : nil } }
}
