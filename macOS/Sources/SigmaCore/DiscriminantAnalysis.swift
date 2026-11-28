import Foundation

public enum DiscriminantAnalysis {
    public enum Method: String, Codable, CaseIterable, Sendable {
        case linear, quadratic
    }

    public struct Distribution: Codable, Equatable, Sendable {
        public let mean: [Double]
        public let covariance: [[Double]]?

        public var deviations: [Double]? {
            covariance.map { matrix in matrix.indices.map { sqrt(max(0, matrix[$0][$0])) } }
        }
    }

    public struct Score: Codable, Equatable, Sendable {
        public let group: Int
        public let distances: [Double]
        public let probabilities: [Double]
    }

    public struct Observation: Codable, Equatable, Identifiable, Sendable {
        public let id: Int
        public let actual: Int
        public let fitted: Score
        public let validated: Score?
    }

    public enum PredictionInput: Sendable {
        case constant(Double)
        case column([Double?])

        var dataCount: Int? {
            if case .column(let values) = self { return values.count }
            return nil
        }

        fileprivate func value(at index: Int) -> Double? {
            switch self {
            case .constant(let value): value
            case .column(let values): values[index]
            }
        }
    }

    public struct Prediction: Codable, Equatable, Identifiable, Sendable {
        public let id: Int
        public let score: Score?
    }

    fileprivate struct Metric: Codable, Equatable, Sendable {
        let inverse: Data
        let logDeterminant: Double

        init(scatter: MixedMatrix, degrees: Int) throws {
            guard degrees >= scatter.rows, let fit = DiscriminantAnalysis.invertCovariance(scatter, degrees: degrees) else {
                throw SigmaError.invalid("Недостаточно наблюдений или ковариационная матрица вырождена.")
            }
            inverse = fit.matrix.packed
            logDeterminant = fit.logDeterminant
        }
    }

    public struct Result: Codable, Equatable, Sendable {
        public let method: Method
        public let grouping: String
        public let groupingKind: Column.Kind
        public let groupingDateDisplay: Column.DateDisplay?
        public let predictors: [String]
        public let groups: [Cell]
        public let priors: [Double]
        public let distributions: [Distribution]
        public let pooled: Distribution
        public let distances: [[Double]]
        public let coefficients: [[Double]]?
        public let observations: [Observation]
        public let rowCount: Int
        public let crossValidation: Bool
        public let detail: Int
        public internal(set) var predictions: [[Prediction]] = []
        fileprivate let metrics: [Metric]

        public func report(in sheet: Worksheet) -> AnalysisRun {
            AnalysisRun(title: "Дискриминантный анализ", worksheet: sheet.name, worksheetID: sheet.id,
                        worksheetRevision: sheet.dataRevision, inputs: [grouping] + predictors,
                        metrics: [], discriminant: self)
        }

        public func confusion(validated: Bool = false) -> [[Int]] {
            var counts = Array(repeating: Array(repeating: 0, count: groups.count), count: groups.count)
            for row in observations {
                let fitted = validated ? row.validated : row.fitted
                if let fitted { counts[fitted.group][row.actual] += 1 }
            }
            return counts
        }

        public var groupLabels: [String] {
            let column = Column(id: "", name: grouping, kind: groupingKind, values: [], dateDisplay: groupingDateDisplay)
            return groups.map { column.displayText(for: $0) }
        }

        public func fitColumn(validated: Bool = false) -> Column {
            var cells = Array(repeating: Cell.missing, count: rowCount)
            for row in observations {
                if let fitted = validated ? row.validated : row.fitted { cells[row.id - 1] = groups[fitted.group] }
            }
            return Column(id: "", name: validated ? "Группа при перекрёстной проверке" : "Предсказанная группа",
                          kind: groupingKind, values: cells, dateDisplay: groupingDateDisplay)
        }

        public func coefficientColumns() -> [Column] {
            let labels = groupLabels
            return (coefficients ?? []).enumerated().map { group, values in
                Column(id: "", name: "Коэффициенты группы \(labels[group])", kind: .numeric,
                       values: values.map(Cell.number))
            }
        }

        public func predict(_ inputs: [PredictionInput], cancellation: () throws -> Void = {}) throws -> [Prediction] {
            let lengths = inputs.compactMap(\.dataCount)
            let count = lengths.first ?? 1
            guard inputs.count == predictors.count, count > 0, count <= WorkbookReading.maxCells / groups.count,
                  lengths.allSatisfy({ $0 == count }) else {
                throw SigmaError.invalid("Укажите по одному числу или числовому столбцу одинаковой длины на предиктор.")
            }
            let fitted = try classifier(metrics: metrics, means: distributions.map(\.mean), priors: priors, method: method)
            return try (0..<count).map { index in
                try cancellation()
                let values = inputs.compactMap { $0.value(at: index) }
                let score = values.count == predictors.count ? try fitted.score(values) : nil
                return Prediction(id: index + 1, score: score)
            }
        }

        public mutating func addPredictions(_ inputs: [PredictionInput], cancellation: () throws -> Void = {}) throws {
            let requested = inputs.compactMap(\.dataCount).first ?? 1
            let previous = predictions.reduce(0) { $0 + $1.count }
            guard requested <= WorkbookReading.maxCells / groups.count - previous else {
                throw SigmaError.invalid("Превышен лимит размера прогноза.")
            }
            predictions.append(try predict(inputs, cancellation: cancellation))
        }

        func validate() throws {
            let width = predictors.count, count = groups.count
            let invalid = SigmaError.invalid("Повреждён сохранённый дискриминантный анализ.")
            func vector(_ values: [Double], count: Int) -> Bool {
                values.count == count && values.allSatisfy(\.isFinite)
            }
            func matrix(_ values: [[Double]], rows: Int, columns: Int) -> Bool {
                values.count == rows && values.allSatisfy { vector($0, count: columns) }
            }
            func distribution(_ distribution: Distribution) -> Bool {
                vector(distribution.mean, count: width) &&
                    (distribution.covariance.map { matrix($0, rows: width, columns: width) } ?? true)
            }
            func score(_ score: Score) -> Bool {
                groups.indices.contains(score.group) && vector(score.distances, count: count) &&
                    vector(score.probabilities, count: count) && score.probabilities.allSatisfy { (0...1).contains($0) } &&
                    abs(score.probabilities.reduce(0, +) - 1) < 1e-10
            }
            guard width > 0, count >= 2, width <= WorkbookReading.maxCells / width / count,
                  rowCount >= count, max(rowCount, count) <= WorkbookReading.maxCells / count, (0...4).contains(detail),
                  observations.count >= count, observations.count <= rowCount,
                  Set(groups).count == count, groupingDateDisplay == nil || groupingKind == .dateSerial,
                  groups.allSatisfy({ value in
                      switch value {
                      case .number(let code): groupingKind != .text && code.isFinite
                      case .text: groupingKind == .text
                      case .missing: false
                      }
                  }),
                  vector(priors, count: count), priors.allSatisfy({ $0 > 0 }),
                  abs(priors.reduce(0, +) - 1) < 1e-10,
                  distributions.count == count, distributions.allSatisfy(distribution), distribution(pooled),
                  matrix(distances, rows: count, columns: count),
                  method == .linear ? coefficients.map({ matrix($0, rows: count, columns: width + 1) }) == true : coefficients == nil,
                  metrics.count == (method == .linear ? 1 : count),
                  metrics.allSatisfy({ $0.logDeterminant.isFinite && $0.inverse.count == width * width * MemoryLayout<Double>.stride })
            else { throw invalid }
            var previous = 0
            var actual = Set<Int>()
            for row in observations {
                guard row.id > previous, row.id <= rowCount, groups.indices.contains(row.actual), score(row.fitted),
                      crossValidation ? row.validated.map(score) == true : row.validated == nil else { throw invalid }
                previous = row.id
                actual.insert(row.actual)
            }
            var predictionCount = 0
            for batch in predictions {
                guard batch.count <= WorkbookReading.maxCells / count - predictionCount,
                      batch.enumerated().allSatisfy({ index, row in row.id == index + 1 && (row.score.map(score) ?? true) })
                else { throw invalid }
                predictionCount += batch.count
            }
            guard actual.count == count else { throw invalid }
            _ = try classifier(metrics: metrics, means: distributions.map(\.mean), priors: priors, method: method)
        }
    }

    private struct Classifier {
        let inverses: [MixedMatrix]
        let means: [[Double]]
        let logDeterminants: [Double]
        let logPriors: [Double]

        func score(_ values: [Double]) throws -> Score {
            let distances = means.indices.map { group in
                let index = inverses.count == 1 ? 0 : group
                let delta = zip(values, means[group]).map(-)
                let squared = inverses[index].quadratic(delta)
                return squared.isFinite ? max(0, squared) + logDeterminants[index] : squared
            }
            let adjusted = zip(distances, logPriors).map { $0 - 2 * $1 }
            guard adjusted.allSatisfy(\.isFinite), let winner = adjusted.indices.min(by: { adjusted[$0] < adjusted[$1] }) else {
                throw SigmaError.invalid("Значения предикторов выходят за диапазон вычислений модели.")
            }
            let weights = adjusted.map { exp(-0.5 * ($0 - adjusted[winner])) }
            let total = weights.reduce(0, +)
            return Score(group: winner, distances: inverses.count == 1 ? distances : adjusted,
                         probabilities: weights.map { $0 / total })
        }
    }

    private static func classifier(metrics: [Metric], means: [[Double]], priors: [Double], method: Method) throws -> Classifier {
        let width = means[0].count
        let inverses = metrics.compactMap { MixedMatrix(rows: width, columns: width, packed: $0.inverse) }
        guard inverses.count == metrics.count else {
            throw SigmaError.invalid("Повреждена сохранённая ковариационная матрица.")
        }
        return Classifier(inverses: inverses, means: means,
                          logDeterminants: method == .linear ? [0] : metrics.map(\.logDeterminant),
                          logPriors: priors.map(log))
    }

    public static func fit(grouping: Column, predictors: [Column], method: Method = .linear,
                           priorWeights: [Double]? = nil, crossValidation: Bool = false, detail: Int = 2,
                           cancellation: () throws -> Void = {}) throws -> Result {
        let width = predictors.count
        guard width > 0, predictors.allSatisfy({ $0.kind == .numeric }),
              Set(predictors.map(\.id) + [grouping.id]).count == width + 1, (0...4).contains(detail) else {
            throw SigmaError.invalid("Укажите столбец групп и отдельные числовые предикторы.")
        }
        let rowCount = ([grouping] + predictors).map(\.dataRowCount).max() ?? 0
        let capacity = WorkbookReading.maxCells
        guard width <= capacity / width, rowCount <= capacity / width else {
            throw SigmaError.invalid("Превышен лимит размера дискриминантного анализа.")
        }
        var groups: [Cell] = []
        var seen = Set<Cell>()
        var complete: [(id: Int, group: Cell, values: [Double])] = []
        for index in 0..<rowCount {
            try cancellation()
            guard index < grouping.values.count else { continue }
            let group = grouping.values[index]
            if group == .missing { continue }
            let values = predictors.compactMap { index < $0.values.count ? $0.values[index].number : nil }
            guard values.count == width, values.allSatisfy(\.isFinite) else { continue }
            if seen.insert(group).inserted { groups.append(group) }
            complete.append((index + 1, group, values))
        }
        if grouping.kind != .text { groups.sort(by: Cell.levelPrecedes) }
        let count = groups.count
        guard count >= 2, complete.count > count else {
            throw SigmaError.invalid("Нужны данные хотя бы о двух группах и несколько наблюдений в одной из них.")
        }
        guard max(rowCount, count) <= capacity / count, width <= capacity / width / count else {
            throw SigmaError.invalid("Превышен лимит размера дискриминантного анализа.")
        }
        let priors = try normalizedPriors(priorWeights, count: count)
        let indices = Dictionary(uniqueKeysWithValues: groups.enumerated().map { ($1, $0) })
        let observations = complete.map { ($0.id, indices[$0.group]!, $0.values) }
        var grouped = Array(repeating: [[Double]](), count: count)
        for (_, group, values) in observations { grouped[group].append(values) }

        let means = grouped.map { rows in (0..<width).map { column in
            let origin = rows[0][column]
            return origin + rows.reduce(0.0) { $0 + ($1[column] - origin) / Double(rows.count) }
        } }
        var scatters: [MixedMatrix] = []
        var pooledScatter = MixedMatrix(rows: width, columns: width)
        for (group, rows) in grouped.enumerated() {
            try cancellation()
            var centered = MixedMatrix(rows: rows.count, columns: width)
            for column in 0..<width {
                for row in rows.indices { centered[row, column] = rows[row][column] - means[group][column] }
            }
            let scatter = centered.multiply(centered, transpose: true)
            for column in 0..<width {
                for row in 0..<width { pooledScatter[row, column] += scatter[row, column] }
            }
            scatters.append(scatter)
        }
        let degrees = observations.count - count
        let metrics: [Metric]
        if method == .linear {
            metrics = [try Metric(scatter: pooledScatter, degrees: degrees)]
        } else {
            metrics = try grouped.indices.map { try Metric(scatter: scatters[$0], degrees: grouped[$0].count - 1) }
        }
        let fitted = try classifier(metrics: metrics, means: means, priors: priors, method: method)
        let classified = try observations.map { id, group, values in
            try cancellation()
            let score = try fitted.score(values)
            let validated: Score?
            if crossValidation {
                let n = grouped[group].count
                let remainingDegrees = method == .linear ? degrees - 1 : n - 2
                guard n > 1, remainingDegrees >= width else {
                    throw SigmaError.invalid("В строке \(id) недостаточно данных для перекрёстной проверки.")
                }
                let delta = zip(values, means[group]).map(-)
                var omittedMeans = means
                omittedMeans[group] = zip(means[group], delta).map { $0 - $1 / Double(n - 1) }
                var scatter = method == .linear ? pooledScatter : scatters[group]
                let scale = Double(n) / Double(n - 1)
                for column in 0..<width {
                    for row in 0..<width { scatter[row, column] -= scale * delta[row] * delta[column] }
                }
                let index = method == .linear ? 0 : group
                var updated = fitted.inverses
                var logDeterminants = fitted.logDeterminants
                guard let metric = invertCovariance(scatter, degrees: remainingDegrees) else {
                    throw SigmaError.invalid("В строке \(id) ковариационная матрица перекрёстной проверки вырождена.")
                }
                updated[index] = metric.matrix
                if method == .quadratic { logDeterminants[index] = metric.logDeterminant }
                validated = try Classifier(inverses: updated, means: omittedMeans, logDeterminants: logDeterminants,
                                           logPriors: fitted.logPriors).score(values)
            } else {
                validated = nil
            }
            return Observation(id: id, actual: group, fitted: score, validated: validated)
        }
        let groupDistances = try means.map { try fitted.score($0).distances }
        let coefficients = method == .linear ? means.enumerated().map { group, mean in
            let slopes = fitted.inverses[0].multiply(MixedMatrix(column: mean)).values
            let priorAdjustment = priors.allSatisfy { $0 == priors[0] } ? 0 : log(priors[group])
            return [-0.5 * LinearRegression.dot(mean, slopes) + priorAdjustment] + slopes
        } : nil
        let summaries = grouped.indices.map { group in
            distribution(mean: means[group], scatter: scatters[group], degrees: grouped[group].count - 1)
        }
        let pooledMean = (0..<width).map { column in grouped.indices.reduce(0.0) {
            $0 + means[$1][column] * (Double(grouped[$1].count) / Double(observations.count))
        } }
        let result = Result(method: method, grouping: grouping.name, groupingKind: grouping.kind,
                            groupingDateDisplay: grouping.dateDisplay, predictors: predictors.map(\.name), groups: groups, priors: priors,
                            distributions: summaries, pooled: distribution(mean: pooledMean, scatter: pooledScatter, degrees: degrees),
                            distances: groupDistances, coefficients: coefficients, observations: classified,
                            rowCount: rowCount, crossValidation: crossValidation, detail: detail, metrics: metrics)
        try result.validate()
        return result
    }

    private static func normalizedPriors(_ weights: [Double]?, count: Int) throws -> [Double] {
        guard let weights else { return Array(repeating: 1 / Double(count), count: count) }
        let invalid = SigmaError.invalid("Укажите по одному положительному априорному весу на группу.")
        guard weights.count == count, weights.allSatisfy({ $0.isFinite && $0 > 0 }), let maximum = weights.max() else {
            throw invalid
        }
        let scaled = weights.map { $0 / maximum }
        let sum = scaled.reduce(0, +)
        let priors = scaled.map { $0 / sum }
        guard priors.allSatisfy({ $0 > 0 }) else { throw invalid }
        return priors
    }

    private static func invertCovariance(_ scatter: MixedMatrix, degrees: Int) -> (matrix: MixedMatrix, logDeterminant: Double)? {
        var result = scatter
        for column in 0..<scatter.columns {
            for row in 0..<scatter.rows { result[row, column] /= Double(degrees) }
        }
        // A scale-relative Cholesky pivot also catches collinearity rounded above zero.
        let tolerance = sqrt(Double(scatter.rows) * Double.ulpOfOne)
        guard let fit = result.inversePositiveDefinite(relativePivotTolerance: tolerance),
              fit.matrix.values.allSatisfy(\.isFinite) else { return nil }
        return fit
    }

    private static func distribution(mean: [Double], scatter: MixedMatrix, degrees: Int) -> Distribution {
        let matrix = degrees > 0 ? mean.indices.map { row in
            mean.indices.map { column in scatter[row, column] / Double(degrees) }
        } : nil
        return Distribution(mean: mean, covariance: matrix)
    }
}
