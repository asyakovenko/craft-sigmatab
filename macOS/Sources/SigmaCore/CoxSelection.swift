import Foundation

extension CoxRegression {
    public typealias Selection = RegressionSelection

    public struct StepCoefficient: Codable, Equatable, Sendable {
        public let name: String
        public let value: Double
    }

    public struct SelectionStep: Codable, Equatable, Sendable {
        public let terms: [String]
        public let change: String?
        public let p: Double?
        public let logLikelihood: Double
        public let criterion: Double?
        public let selected: Bool
        public let coefficients: [StepCoefficient]?
    }

    static func select(_ options: Options, design: RegressionDesign, rows: [Observation], matrix: [[Double]], scales: [Double],
                       events: Int, cancellation: () throws -> Void) throws -> (Set<Int>, [SelectionStep]) {
        let all = Set(design.groups.indices)
        guard let settings = options.selection else { return (all, []) }
        let terms = design.groups.map(\.predictors)
        let positions = Dictionary(uniqueKeysWithValues: terms.enumerated().map { ($0.element, $0.offset) })
        let ids = design.predictors.map(\.id)
        func lookup(_ requested: [RegressionTerm]) throws -> Set<Int> {
            try Set(requested.map { item in
                let key = item.predictorIDs.compactMap { ids.firstIndex(of: $0) }.sorted()
                guard key.count == item.predictorIDs.count, let index = positions[key] else { throw invalid }
                return index
            })
        }
        func columns(_ groups: Set<Int>) -> [Int] {
            groups.sorted().flatMap { design.groups[$0].range.map { $0 - 1 } }
        }
        func parents(_ i: Int) -> Set<Int>? {
            let group = terms[i]
            guard group.count > 1 else { return [] }
            var lower: Set<Int> = []
            for offset in group.indices {
                var parent = group
                parent.remove(at: offset)
                guard !settings.categoricalOnly || parent.contains(where: { design.predictors[$0].isCategorical }) else { continue }
                guard let parentIndex = positions[parent] else { return nil }
                lower.insert(parentIndex)
            }
            return lower
        }
        func complete(_ groups: Set<Int>) -> Set<Int>? {
            var result = groups, pending = Array(groups)
            while let next = pending.popLast() {
                guard let lower = parents(next) else { return nil }
                for parent in lower where result.insert(parent).inserted { pending.append(parent) }
            }
            return result
        }
        func risk(_ columns: [Int]) -> RiskSets {
            RiskSets(rows: rows, x: matrix.map { row in columns.map { row[$0] } }, ties: options.ties)
        }
        var fittingOptions = options
        if settings.method != .backward { fittingOptions.robust = false }
        func model(_ groups: Set<Int>) throws -> Optimization {
            let selected = columns(groups)
            return try optimize(risk(selected), size: selected.count, options: fittingOptions, trace: fittingOptions.robust,
                                cancellation: cancellation)
        }
        func entryP(_ current: Optimization, selected: [Int], adding: [Int]) throws -> Double? {
            let union = (selected + adding).sorted()
            if union.count >= events { return nil }
            let coefficients = Dictionary(uniqueKeysWithValues: zip(selected, current.estimates))
            let estimates = union.map { coefficients[$0, default: 0] }
            guard let state = try risk(union).evaluate(estimates, cancellation: cancellation),
                  let covariance = state.information.inversePositiveDefinite(relativePivotTolerance: sqrt(options.rankTolerance))?.matrix else {
                return nil
            }
            return try ChiSquare.survival(max(0, covariance.quadratic(state.score)), df: adding.count)
        }
        func criterion(_ fit: Optimization) -> Double? {
            let n = Double(events), p = Double(fit.estimates.count), loss = -2 * fit.evaluation.logLikelihood
            if settings.useBIC { return loss + log(n) * p }
            return n > p + 1 ? loss + 2 * p + 2 * p * (p + 1) / (n - p - 1) : nil
        }
        var forced = try lookup(settings.force)
        var selection = settings.method == .backward ? all : forced.union(try lookup(settings.enter))
        if settings.hierarchy == .always {
            guard let required = complete(forced), let initial = complete(selection) else {
                throw SigmaError.invalid("Добавьте члены меньшего порядка для иерархического отбора.")
            }
            forced = required
            selection = initial
        }
        func snapshot(_ groups: Set<Int>, _ change: String?, _ probability: Double?, _ fit: Optimization) -> (Set<Int>, SelectionStep) {
            let selected = columns(groups)
            let detailed = settings.showDetails ? zip(selected, fit.estimates).map {
                StepCoefficient(name: design.names[$0 + 1], value: $1 / scales[$0])
            } : nil
            return (groups, SelectionStep(terms: groups.sorted().map { design.groups[$0].name }, change: change, p: probability,
                                          logLikelihood: fit.evaluation.logLikelihood, criterion: criterion(fit), selected: false,
                                          coefficients: detailed))
        }
        var fit = try model(selection)
        var history = [snapshot(selection, nil, nil, fit)]
        var visited: Set<Set<Int>> = [selection]
        var best = 0, bestCriterion = criterion(fit) ?? .infinity
        while true {
            try cancellation()
            let selected = columns(selection)
            if settings.method == .stepwise || settings.method == .backward {
                var covariance = fit.covariance
                if fittingOptions.robust && !selection.isEmpty {
                    let chosen = risk(selected)
                    let influence = try chosen.influence(fit.evaluation, cancellation: cancellation)
                    covariance = covariance.multiply(sandwich(influence, observations: rows, size: selected.count)).multiply(covariance)
                }
                var removal: (index: Int, p: Double)?
                var start = 0
                for i in selection.sorted() {
                    let width = design.groups[i].range.count, range = start..<(start + width)
                    start += width
                    let remaining = selection.subtracting([i])
                    guard !forced.contains(i), settings.hierarchy != .always || complete(remaining) == remaining,
                          let inverse = covariance.squareBlock(range).inversePositiveDefinite()?.matrix else { continue }
                    let value = try ChiSquare.survival(max(0, inverse.quadratic(Array(fit.estimates[range]))), df: width)
                    if value > settings.removal && value > (removal?.p ?? 0) { removal = (i, value) }
                }
                if let removal {
                    selection.remove(removal.index)
                    if !visited.insert(selection).inserted { selection = history.last!.0; break }
                    fit = try model(selection)
                    history.append(snapshot(selection, "− " + design.groups[removal.index].name, removal.p, fit))
                    continue
                }
            }
            if settings.method == .backward { break }
            var addition: (groups: Set<Int>, name: String, p: Double)?
            for index in all.subtracting(selection).sorted() {
                try cancellation()
                var candidate = selection.union([index])
                if settings.hierarchy == .always {
                    guard let expanded = complete(candidate), settings.addTogether || expanded == candidate else { continue }
                    candidate = expanded
                }
                let added = columns(candidate.subtracting(selection))
                guard let probability = try entryP(fit, selected: selected, adding: added),
                      settings.method == .information || probability < settings.entering else { continue }
                if probability < (addition?.p ?? .infinity) {
                    let names = candidate.subtracting(selection).sorted().map { design.groups[$0].name }
                    addition = (candidate, names.joined(separator: ", "), probability)
                }
            }
            guard let addition, visited.insert(addition.groups).inserted else { break }
            selection = addition.groups
            fit = try model(selection)
            history.append(snapshot(selection, "+ " + addition.name, addition.p, fit))
            if settings.method == .information {
                if let value = criterion(fit), value < bestCriterion { best = history.count - 1; bestCriterion = value }
                if (settings.hierarchy != .always || settings.addTogether) && history.count - 1 - best >= 8 { break }
            }
        }
        if settings.method == .information { selection = history[best].0 }
        if settings.hierarchy == .atEnd {
            guard let expanded = complete(selection) else {
                throw SigmaError.invalid("Добавьте члены меньшего порядка для иерархического отбора.")
            }
            if expanded != selection {
                selection = expanded
                history.append(snapshot(selection, "Восстановление иерархии", nil, try model(selection)))
            }
        }
        let steps = history.map { groups, step in
            SelectionStep(terms: step.terms, change: step.change, p: step.p, logLikelihood: step.logLikelihood,
                          criterion: step.criterion, selected: groups == selection, coefficients: step.coefficients)
        }
        return (selection, steps)
    }
}
