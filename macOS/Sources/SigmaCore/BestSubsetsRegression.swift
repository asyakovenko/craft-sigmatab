import Foundation

public enum BestSubsetsRegression {
    public static let title = "Лучшие подмодели"

    public struct Options: Sendable {
        public var required = Set<String>()
        public var minimum: Int?
        public var maximum: Int?
        public var best = 2
        public var includeConstant = true
        public var expanded = false

        public init() {}
    }

    public struct Model: Equatable, Sendable {
        public let predictorIDs: [String]
        public let predictors: [String]
        public let rSquared: Double?
        public let adjustedRSquared: Double?
        public let predictedRSquared: Double?
        public let mallowsCP: Double?
        public let s: Double
        public let press: Double?
        public let aicc: Double?
        public let bic: Double?
        public let conditionNumber: Double?
    }

    public struct Result: Equatable, Sendable {
        public let response: String
        public let required: [String]
        public let models: [Model]
        public let count: Int
        public let missing: Int
        public let includeConstant: Bool
        public let expanded: Bool

        public func report(in sheet: Worksheet) -> AnalysisRun {
            let rHeaders = includeConstant ? ["R², %", "Скорр. R², %", "Прогнозный R², %"] : []
            let extra = expanded ? ["PRESS", "AICc", "BIC", "Число обусловленности"] : []
            let headers = ["Число предикторов"] + rHeaders + ["Cp Мэллоуза", "S"] + extra + ["Состав модели"]
            let rows = models.map { model -> [Cell] in
                var row: [Cell] = [.number(Double(model.predictors.count))]
                if includeConstant {
                    let scores = [model.rSquared, model.adjustedRSquared, model.predictedRSquared]
                    row += scores.map { $0.map { Cell.number(100 * $0) } ?? .missing }
                }
                row.append(model.mallowsCP.map(Cell.number) ?? .missing)
                row.append(.number(model.s))
                if expanded {
                    let scores = [model.press, model.aicc, model.bic, model.conditionNumber]
                    row += scores.map { $0.map(Cell.number) ?? .missing }
                }
                row.append(.text(model.predictors.joined(separator: ", ")))
                return row
            }
            var parameters: [String] = []
            if !includeConstant { parameters.append("Регрессия через начало координат") }
            if !required.isEmpty { parameters.append("Обязательные предикторы · \(required.joined(separator: ", "))") }
            var run = AnalysisRun(title: BestSubsetsRegression.title, worksheet: sheet.name, worksheetID: sheet.id,
                                  worksheetRevision: sheet.dataRevision, inputs: [response], parameters: parameters,
                                  metrics: [AnalysisMetric("Использовано строк", Double(count)),
                                            AnalysisMetric("Пропущено строк", Double(missing))])
            run.minitabTables = [MinitabProjectTable(section: nil, title: nil, headers: headers, rows: rows)]
            return run
        }
    }

    private typealias Candidate = (index: Int, column: [Double])
    private typealias RankedModel = (indices: [Int], sse: Double)

    public static func fit(response: Column, predictors: [Column], options: Options = Options(),
                           cancellation: () throws -> Void = {}) throws -> Result {
        let ids = Set(predictors.map(\.id))
        let required = predictors.indices.filter { options.required.contains(predictors[$0].id) }
        let free = predictors.indices.filter { !options.required.contains(predictors[$0].id) }
        let minimum = options.minimum ?? (free.isEmpty ? 0 : 1)
        let maximum = options.maximum ?? free.count
        guard !predictors.isEmpty, response.kind != .text, ids.count == predictors.count, !ids.contains(response.id),
              predictors.allSatisfy({ $0.kind != .text && $0.values.count == response.values.count }),
              options.required.isSubset(of: ids), predictors.count <= 100, free.count <= 31, (1...5).contains(options.best),
              minimum >= (required.isEmpty ? 1 : 0), maximum >= minimum, maximum <= free.count else {
            throw SigmaError.invalid("Проверьте числовой отклик, уникальность предикторов и диапазон размера моделей. Допустимо до 31 свободного и до 100 предикторов всего.")
        }
        let rows = try response.values.indices.filter { row in
            if row.isMultiple(of: 4096) { try cancellation() }
            return response.values[row] != .missing && predictors.allSatisfy { $0.values[row] != .missing }
        }
        let n = rows.count
        let constant = options.includeConstant ? 1 : 0
        let supportedMaximum = min(maximum, n - required.count - constant - 1)
        guard supportedMaximum >= minimum else {
            throw SigmaError.invalid("Недостаточно полных строк для модели с указанным числом предикторов.")
        }
        func values(_ column: Column) throws -> [Double] {
            try rows.map { row in
                guard let value = column.values[row].number, value.isFinite else { throw Statistics.rangeError }
                return value
            }
        }
        func normalized(_ values: [Double], centered: Bool) throws -> (column: [Double], norm: Double) {
            let center = centered ? try Statistics.center(values) : 0
            let deviations = values.map { $0 - center }
            let norm = deviations.reduce(0, hypot)
            guard norm.isFinite else { throw Statistics.rangeError }
            return (norm == 0 ? deviations : deviations.map { $0 / norm }, norm)
        }
        let (y, responseNorm) = try normalized(values(response), centered: options.includeConstant)
        let total = responseNorm * responseNorm
        guard total.isFinite, total > 0 else {
            throw SigmaError.invalid("Для отбора требуется ненулевая вариация отклика.")
        }
        var columns: [[Double]] = []
        var correlations: [[Double]] = []
        for predictor in predictors {
            try cancellation()
            let data = try values(predictor)
            let column = try normalized(data, centered: options.includeConstant).column
            columns.append(column)
            if options.expanded {
                correlations.append(options.includeConstant ? column : try normalized(data, centered: true).column)
            }
        }

        let ordered = required + free
        let width = ordered.count
        let tolerance = 8 * Double.ulpOfOne * Double(max(n, width))
        func axis(_ column: [Double]) -> [Double]? {
            let length = column.reduce(0, hypot)
            return length > tolerance ? column.map { $0 / length } : nil
        }
        func project(_ column: [Double], along axis: [Double]) -> [Double] {
            let coordinate = LinearRegression.dot(column, axis)
            return zip(column, axis).map { $0 - coordinate * $1 }
        }

        var candidates: [Candidate] = free.map { ($0, columns[$0]) }
        var residual = y
        var fullMSE: Double?
        let orderedColumns = ordered.map { columns[$0] }
        let decomposition = width < n ? try LinearRegression.qrFactor(orderedColumns, rhs: y, cancellation: cancellation) : nil
        if let decomposition, decomposition.rank == width {
            // Preserve the complete-design QR geometry while reducing the search to the free dimensions.
            let base = required.count
            let tail = decomposition.rhs.dropFirst(width).reduce(0, hypot)
            residual = Array(decomposition.rhs[base..<width]) + [tail]
            candidates = free.enumerated().map { offset, index in
                let position = base + offset
                return (index, (base..<width).map { $0 <= position ? decomposition.columns[position][$0] : 0 } + [0])
            }
            if n > width + constant { fullMSE = tail * tail / Double(n - width - constant) }
        } else {
            var outstanding = orderedColumns
            for _ in required {
                guard let first = outstanding.first, let unit = axis(first) else {
                    throw SigmaError.invalid("Обязательные предикторы линейно зависимы.")
                }
                residual = project(residual, along: unit)
                outstanding = outstanding.dropFirst().map { project($0, along: unit) }
            }
            candidates = Array(zip(free, outstanding))
        }

        var shortlist = Array(repeating: [RankedModel](), count: supportedMaximum + 1)
        var visited = 0
        func search(_ active: [Int], _ remaining: [Candidate], _ response: [Double]) throws {
            visited += 1
            if visited.isMultiple(of: 256) { try cancellation() }
            let size = active.count
            if size >= minimum {
                let error = LinearRegression.dot(response, response)
                let indices = (required + active).sorted()
                var best = shortlist[size]
                let point = best.firstIndex {
                    abs(error - $0.sse) <= 32 * Double.ulpOfOne
                        ? indices.lexicographicallyPrecedes($0.indices) : error < $0.sse
                } ?? best.count
                if point < options.best {
                    best.insert((indices, error), at: point)
                    shortlist[size] = Array(best.prefix(options.best))
                }
            }
            guard size < supportedMaximum, size + remaining.count >= minimum else { return }
            for offset in remaining.indices {
                let candidate = remaining[offset]
                guard let unit = axis(candidate.column) else { continue }
                let rest = size + 1 == supportedMaximum ? [] : remaining.dropFirst(offset + 1).map {
                    (index: $0.index, column: project($0.column, along: unit))
                }
                try search(active + [candidate.index], rest, project(response, along: unit))
            }
        }
        try cancellation()
        try search([], candidates, residual)

        let intercept = options.includeConstant ? [Array(repeating: 1 / sqrt(Double(n)), count: n)] : []
        let models = try shortlist.flatMap { ranks in
            try ranks.compactMap { candidate -> Model? in
                let matrix = intercept + candidate.indices.map { columns[$0] }
                let factor = try LinearRegression.qrFactor(matrix, rhs: y, cancellation: cancellation)
                guard factor.rank == matrix.count else { return nil }
                let fit = try LinearRegression.qr(matrix, rhs: y, cancellation: cancellation)
                let df = Double(n - matrix.count)
                let s = responseNorm * sqrt(fit.sse / df)
                let cp = fullMSE.flatMap { $0 > 0 ? fit.sse / $0 - Double(n - 2 * matrix.count) : nil }
                var press = 0.0
                var hasPress = true
                for row in y.indices {
                    if row.isMultiple(of: 4096) { try cancellation() }
                    let x = matrix.map { $0[row] }
                    let difference = 1 - LinearRegression.leverage(x, inverse: fit.inverse)
                    if difference <= 1e-12 { hasPress = false; break }
                    let error = (y[row] - LinearRegression.dot(x, fit.coefficients)) / difference
                    press += error * error
                }
                let p = Double(matrix.count + 1)
                let likelihood = Double(n) * (log(2 * .pi) + 1 + log(total) + log(fit.sse) - log(Double(n)))
                let correction = Double(n) - p - 1
                let aicc = correction > 0 ? likelihood + 2 * p + 2 * p * (p + 1) / correction : nil
                let bic = likelihood + p * log(Double(n))
                var condition: Double?
                if options.expanded {
                    var correlation = MixedMatrix(rows: candidate.indices.count, columns: candidate.indices.count)
                    for (i, row) in candidate.indices.enumerated() {
                        for (j, column) in candidate.indices.enumerated() {
                            correlation[i, j] = LinearRegression.dot(correlations[row], correlations[column])
                        }
                    }
                    if let values = correlation.spectralDecomposition()?.values,
                       let first = values.first, let last = values.last, first > 0 {
                        let value = last / first
                        condition = value.isFinite ? value : nil
                    }
                }
                let predicted = hasPress && press.isFinite && options.includeConstant ? max(0, 1 - press) : nil
                let rawPress = total * press
                return Model(predictorIDs: candidate.indices.map { predictors[$0].id },
                             predictors: candidate.indices.map { predictors[$0].name },
                             rSquared: options.includeConstant ? max(0, 1 - fit.sse) : nil,
                             adjustedRSquared: options.includeConstant ? max(0, 1 - fit.sse * Double(n - 1) / df) : nil,
                             predictedRSquared: predicted, mallowsCP: cp.flatMap { $0.isFinite ? $0 : nil }, s: s,
                             press: hasPress && rawPress.isFinite ? rawPress : nil,
                             aicc: aicc.flatMap { $0.isFinite ? $0 : nil }, bic: bic.isFinite ? bic : nil,
                             conditionNumber: condition)
            }
        }
        guard !models.isEmpty else { throw SigmaError.invalid("Для заданного размера нет линейно независимой подмодели.") }
        return Result(response: response.name, required: required.map { predictors[$0].name }, models: models,
                      count: n, missing: (([response] + predictors).map(\.dataRowCount).max() ?? 0) - n,
                      includeConstant: options.includeConstant, expanded: options.expanded)
    }
}
