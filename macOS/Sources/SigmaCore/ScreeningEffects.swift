import Foundation

public struct ScreeningEffects: Codable, Equatable, Sendable {
    public let graphs: Set<FactorialAnalysis.Graph>
    public let factors: [String]
    public let effects: [FactorialAnalysis.Effect]
    public let alpha: Double
    public let margin: Double

    public var factorLabels: [String] { Array(DefinitiveScreeningDesign.factorNames.prefix(factors.count)) }

    func validate() throws {
        guard !graphs.isEmpty, graphs.isSubset(of: FactorialAnalysis.Graph.effects),
              (1...48).contains(factors.count), (1...2_000).contains(effects.count),
              Set(effects.map(\.id)).count == effects.count, alpha > 0, alpha < 1, margin.isFinite, margin > 0,
              effects.allSatisfy({ $0.value.isFinite && ($0.statistic?.isFinite ?? false) }) else {
            throw SigmaError.invalid("Повреждены данные графиков эффектов.")
        }
    }

    static func make(fit: LinearRegressionResult, design: RegressionDesign, factors: [Column], fittedColumns: [Column],
                     candidates: [RegressionTerm], categorical: Set<String>, categoricalLevels: [String: [Cell]],
                     weights: Column?, graphs: Set<FactorialAnalysis.Graph>, cancellation: () throws -> Void) throws -> Self? {
        guard !graphs.isEmpty, fit.errorDF > 0, fit.s > 0 else { return nil }
        let order = Dictionary(uniqueKeysWithValues: factors.enumerated().map { ($0.element.id, $0.offset) })
        func termKey(_ ids: [String]) -> [Int]? {
            let indices = ids.compactMap { order[$0] }
            return indices.count == ids.count ? indices.sorted() : nil
        }
        func label(_ indices: [Int]) -> String {
            indices.map { DefinitiveScreeningDesign.factorNames[$0] }.joined(separator: factors.count > 25 ? "×" : "")
        }

        let groups = design.groups.compactMap { group -> ([Int], Int, String)? in
            guard group.range.count == 1,
                  let key = termKey(group.predictors.map { design.predictors[$0].id }) else { return nil }
            return (key, group.range.lowerBound, group.name)
        }
        var effects = groups.compactMap { key, index, name -> FactorialAnalysis.Effect? in
            let coefficient = fit.coefficients[index], effect = 2 * fit.coefficients[index].estimate
            guard let statistic = coefficient.t, statistic.isFinite, effect.isFinite else { return nil }
            return .init(term: name, label: label(key), value: effect, statistic: statistic,
                         includedInModel: true)
        }
        let modeled = Set(groups.map(\.0))
        let omitted = Set(candidates.compactMap { termKey($0.predictorIDs) }).subtracting(modeled)
            .sorted { $0.lexicographicallyPrecedes($1) }
        if !omitted.isEmpty {
            let rows = fit.observations.map { $0.row - 1 }
            let roots = rows.map { sqrt(weights?.values[$0].number ?? 1) }
            let residuals = zip(fit.observations, roots).map { $0.residual * $1 }
            let byID = Dictionary(uniqueKeysWithValues: fittedColumns.map { ($0.id, $0) })
            let modelColumns = design.predictors.compactMap { byID[$0.id] }
            guard modelColumns.count == design.predictors.count else { throw Statistics.rangeError }
            var matrix = Array(repeating: [Double](), count: design.names.count)
            for row in rows {
                if row.isMultiple(of: 256) { try cancellation() }
                let values = try design.row(design.encode(modelColumns.map { $0.values[row] }))
                for index in values.indices { matrix[index].append(values[index]) }
            }
            let projection = try Projection(columns: matrix, roots: roots, residuals: residuals, cancellation: cancellation)
            var vectors: [Int: [Double]] = [:]
            for index in Set(omitted.flatMap { $0 }) {
                try cancellation()
                let factor = factors[index]
                guard let column = byID[factor.id], rows.allSatisfy({ column.values[$0] != .missing }) else { continue }
                if categorical.contains(factor.id) {
                    guard Set(rows.map { column.values[$0] }).count == 2 else { continue }
                    let model = try LinearRegression.modelPredictors([column], rows: rows, factors: [true],
                                                                     nesting: [], factorCoding: .effects,
                                                                     categoricalLevels: categoricalLevels.filter { $0.key == factor.id },
                                                                     cancellation: cancellation)
                    if let predictor = model.first, predictor.levels.count == 2 {
                        vectors[index] = rows.map { column.values[$0] == predictor.levels[0] ? 1 : -1 }
                    }
                } else {
                    vectors[index] = rows.compactMap { column.values[$0].number }
                }
            }
            for key in omitted {
                try cancellation()
                let inputs = key.compactMap { vectors[$0] }
                guard key.count == inputs.count, inputs.allSatisfy({ $0.count == rows.count }) else { continue }
                var vector = Array(repeating: 1.0, count: rows.count)
                for source in inputs {
                    for row in rows.indices { vector[row] *= source[row] }
                }
                guard let effect = projection.effect(of: vector, standardError: fit.s) else { continue }
                effects.append(.init(term: key.map { factors[$0].name }.joined(separator: " × "),
                                     label: label(key), value: effect.value, statistic: effect.statistic, includedInModel: false))
            }
        }
        guard !effects.isEmpty else { return nil }
        let alpha = significance(confidence: fit.model.confidence, selection: fit.selection?.settings)
        let margin = try StudentT.inverseSurvival(alpha / 2, df: Double(fit.errorDF))
        return .init(graphs: graphs, factors: factors.map(\.name), effects: effects, alpha: alpha, margin: margin)
    }
    static func significance(confidence: Double, selection: RegressionSelection?) -> Double {
        switch selection?.method {
        case .forward: selection?.entering ?? (1 - confidence)
        case .backward, .stepwise: selection?.removal ?? (1 - confidence)
        default: 1 - confidence
        }
    }

    // Reuse the weighted projection for every candidate so the fitted model stays fixed.
    struct Projection {
        private let roots: [Double]
        private let reflectors: [[Double]]
        private let projectedResiduals: [Double]

        init(columns: [[Double]], roots: [Double], residuals: [Double], cancellation: () throws -> Void) throws {
            self.roots = roots
            let matrix = try columns.enumerated().map { index, column in
                let anchor = index == 0 ? 0 : column[0]
                let weighted = zip(column, roots).map { ($0 - anchor) * $1 }
                guard let scale = weighted.map(abs).max(), scale > 0, scale.isFinite else { throw Statistics.rangeError }
                return weighted.map { $0 / scale }
            }
            var vectors: [[Double]] = []
            let projection = try LinearRegression.qrFactor(matrix, rhs: residuals,
                                                          reflection: { _, reflector in vectors.append(reflector) },
                                                          cancellation: cancellation)
            guard projection.rank == matrix.count else { throw Statistics.rangeError }
            reflectors = vectors
            projectedResiduals = Array(projection.rhs.dropFirst(projection.rank))
        }

        func effect(of candidate: [Double], standardError: Double = 1) -> (value: Double, statistic: Double)? {
            var vector = zip(candidate, roots).map(*)
            let scale = vector.map(abs).max() ?? 0
            guard scale > 0, scale.isFinite else { return nil }
            vector = vector.map { $0 / scale }
            for (index, reflector) in reflectors.enumerated() {
                LinearRegression.reflect(reflector, from: index, in: &vector)
            }
            let residualized = Array(vector.dropFirst(reflectors.count))
            let length = residualized.reduce(0, hypot)
            guard length > sqrt(Double(roots.count)) * 1e-12 else { return nil }
            let score = LinearRegression.dot(residualized, projectedResiduals) / length
            let statistic = score / standardError
            let value = 2 * ((score / length) / scale)
            guard statistic.isFinite, value.isFinite else { return nil }
            return (value, statistic)
        }
    }

}
