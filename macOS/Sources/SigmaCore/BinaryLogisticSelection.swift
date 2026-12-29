import Foundation

enum BinaryLogisticSelection {
    static func select(_ options: RegressionSelection, design: RegressionDesign, matrix: MixedMatrix,
                       initial: Double, limit: Int, cancellation: () throws -> Void,
                       centeredScore: LikelihoodRegression.CenteredScore?,
                       evaluate: (Int, Double) -> LikelihoodRegression.Row,
                       validationRank: (([RegressionDesign.Group], LikelihoodRegression.Fit, () throws -> Void) throws -> Double?)? = nil) throws
        -> (groups: [RegressionDesign.Group], fit: LikelihoodRegression.Fit) {
        let groups = design.groups
        let positions = Dictionary(uniqueKeysWithValues: groups.indices.map { (groups[$0].predictors, $0) })
        let inputs = Dictionary(uniqueKeysWithValues: design.predictors.enumerated().map { ($1.id, $0) })
        func termIDs(_ terms: [RegressionTerm]) throws -> Set<Int> {
            Set(try terms.map { term in
                let parts = term.predictorIDs.compactMap { inputs[$0] }.sorted()
                guard parts.count == term.predictorIDs.count, let index = positions[parts] else {
                    throw SigmaError.invalid("Термы ENTER и FORCE должны входить в список TERMS.")
                }
                return index
            })
        }
        let parents = groups.map { group -> Set<Int> in
            guard options.hierarchy == .always, group.predictors.count > 1 else { return [] }
            return Set(group.predictors.indices.compactMap { index in
                var parts = group.predictors
                parts.remove(at: index)
                return positions[parts]
            })
        }
        let forced = try termIDs(options.force)
        var selected = try termIDs(options.enter).union(forced)
        guard selected.allSatisfy({ parents[$0].isSubset(of: selected) }) else {
            throw SigmaError.invalid("Добавьте в начальную модель термы, нужные для соблюдения иерархии.")
        }

        func columns(_ indices: Set<Int>) -> [Int] {
            [0] + indices.sorted().flatMap { groups[$0].range }
        }
        func extract(_ indices: [Int]) -> MixedMatrix {
            var part = MixedMatrix(rows: matrix.rows, columns: indices.count)
            for (next, previous) in indices.enumerated() {
                for row in 0..<matrix.rows { part[row, next] = matrix[row, previous] }
            }
            return part
        }
        func fit(_ x: MixedMatrix) throws -> LikelihoodRegression.Fit {
            try LikelihoodRegression.fit(x: x, initial: initial, noConvergence: BinaryLogistic.noConvergence,
                                        cancellation: cancellation, centeredScore: centeredScore, evaluate: evaluate)
        }
        func candidateFit(_ x: MixedMatrix) throws -> LikelihoodRegression.Fit? {
            do {
                return try fit(x)
            } catch let error as SigmaError {
                guard error.errorDescription == BinaryLogistic.noConvergence.errorDescription
                        || error.errorDescription == LikelihoodRegression.dependent.errorDescription else { throw error }
                try cancellation()
                return nil
            }
        }
        guard columns(selected).count <= limit else {
            throw SigmaError.invalid("Слишком много параметров в начальной логистической модели.")
        }

        var active = extract(columns(selected))
        var current = try fit(active)
        var visited: Set<Set<Int>> = [selected]
        var best: (groups: [RegressionDesign.Group], fit: LikelihoodRegression.Fit, rank: Double)?
        while true {
            try cancellation()
            var removals: [(index: Int, p: Double)] = []
            var offset = 1
            for index in options.method == .stepwise ? selected.sorted() : [] {
                let end = offset + groups[index].range.count
                if !forced.contains(index), !selected.contains(where: { parents[$0].contains(index) }) {
                    let reduced = selected.subtracting([index])
                    if !visited.contains(reduced) {
                        let test = try RegressionChiSquareTest.wald(groups[index].name, offset..<end, fit: current)
                        if test.p > options.removal { removals.append((index, test.p)) }
                    }
                }
                offset = end
            }
            var removed = false
            for removal in removals.sorted(by: { $0.p == $1.p ? $0.index < $1.index : $0.p > $1.p }) {
                let next = selected.subtracting([removal.index])
                let candidate = extract(columns(next))
                guard let fitted = try candidateFit(candidate) else { continue }
                current = fitted
                active = candidate
                selected = next
                visited.insert(selected)
                removed = true
                break
            }
            if removed { continue }

            let evaluations = current.finalRows ?? current.eta.enumerated().map { evaluate($0.offset, $0.element) }
            let residuals = MixedMatrix(column: evaluations.map(\.score))
            let activeScore = active.multiply(residuals, transpose: true)
            var additions: [(index: Int, p: Double)] = []
            for index in groups.indices where !selected.contains(index) && parents[index].isSubset(of: selected) {
                try cancellation()
                let range = groups[index].range
                guard active.columns + range.count <= limit, !visited.contains(selected.union([index])) else { continue }
                let candidate = extract(Array(range))
                var weighted = candidate
                for column in 0..<weighted.columns {
                    for row in 0..<weighted.rows { weighted[row, column] *= evaluations[row].weight }
                }
                let cross = active.multiply(weighted, transpose: true)
                let projected = current.covariance.multiply(cross)
                let information = candidate.multiply(weighted, transpose: true)
                    .subtract(cross.multiply(projected, transpose: true))
                guard let variance = information.inversePositiveDefinite(relativePivotTolerance: 1e-7)?.matrix else { continue }
                let score = candidate.multiply(residuals, transpose: true)
                    .subtract(projected.multiply(activeScore, transpose: true))
                let statistic = variance.quadratic(score.values)
                guard statistic.isFinite else { continue }
                let p = try ChiSquare.survival(max(0, statistic), df: range.count)
                if validationRank != nil || p < options.entering { additions.append((index, p)) }
            }
            var entered = false
            for addition in additions.sorted(by: { $0.p == $1.p ? $0.index < $1.index : $0.p < $1.p }) {
                let next = selected.union([addition.index])
                let candidate = extract(columns(next))
                guard let fitted = try candidateFit(candidate) else { continue }
                current = fitted
                active = candidate
                selected = next
                visited.insert(selected)
                if let validationRank {
                    let selectedGroups = selected.sorted().map { groups[$0] }
                    if let rank = try validationRank(selectedGroups, current, cancellation), rank < (best?.rank ?? .infinity) {
                        best = (selectedGroups, current, rank)
                    }
                }
                entered = true
                break
            }
            if !entered {
                if validationRank == nil { return (selected.sorted().map { groups[$0] }, current) }
                guard let best else { throw SigmaError.invalid("Нет моделей с проверочным результатом для FVALIDATION.") }
                return (best.groups, best.fit)
            }
        }
    }
}
