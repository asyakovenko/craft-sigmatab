import Foundation

enum BinaryScreeningSelection {
    static func choose(_ settings: RegressionSelection, design: FactorialAnalysis.Prepared, trials: Column,
                       options: BinaryFactorialAnalysis.Options, cancellation: () throws -> Void) throws -> [RegressionTerm] {
        let error = SigmaError.invalid("Проверьте параметры и обязательные члены отбора двоичной модели.")
        guard settings.valid, settings.method != .validation, settings.method == .stepwise || settings.enter.isEmpty else { throw error }
        var terms: [[String]] = [], columns: [[Column]] = []
        var positions: [[String]: Int] = [:]
        for term in design.terms {
            let key = term.predictors.sorted()
            if let index = positions[key] {
                columns[index].append(term.column)
            } else {
                positions[key] = terms.count
                terms.append(key)
                columns.append([term.column])
            }
        }
        let categories = options.model.screeningCategories ?? []
        let parents = terms.map { key -> Set<Int> in
            guard settings.hierarchy != .none, key.count > 1,
                  !settings.categoricalOnly || !categories.isDisjoint(with: key) else { return [] }
            return Set(key.indices.compactMap { index in
                var lower = key
                lower.remove(at: index)
                return positions[lower]
            })
        }
        func complete(_ selected: Set<Int>) -> Set<Int> {
            var result = selected
            var pending = Array(result)
            while let index = pending.popLast() {
                for parent in parents[index] where result.insert(parent).inserted { pending.append(parent) }
            }
            return result
        }
        func lookup(_ list: [RegressionTerm]) throws -> Set<Int> {
            try Set(list.map {
                guard let index = positions[$0.predictorIDs.sorted()] else { throw error }
                return index
            })
        }
        let entered = try lookup(settings.enter)
        let forced = complete(try lookup(settings.force))
        let rows = design.response.values.indices.filter {
            design.response.values[$0] != .missing && (design.weight?.values[$0].number ?? 1) > 0
        }
        let counts = try rows.map { index -> (Double, Double) in
            guard let events = design.response.values[index].number, let total = trials.values[index].number,
                  events.rounded() == events, total.rounded() == total, events >= 0, total >= events, total > 0,
                  total <= Double(Int32.max) else { throw SigmaError.invalid("Проверьте числа событий и испытаний в строке \(index + 1).") }
            let weight = design.weight?.values[index].number ?? 1
            return (events * weight, (total - events) * weight)
        }
        let events = counts.reduce(0) { $0 + $1.0 }, others = counts.reduce(0) { $0 + $1.1 }
        guard events > 0, others > 0 else { throw error }
        let initial = options.link.intercept(events: events, others: others)
        let groupValues = try columns.map { group in
            try group.map { column in
                let values = rows.map { column.values[$0].number! }
                let center = try Statistics.center(values)
                let norm = values.reduce(0.0) { hypot($0, $1 - center) } / sqrt(Double(values.count))
                return norm > 0 ? values.map { ($0 - center) / norm } : Array(repeating: 0, count: values.count)
            }
        }
        func evaluate(_ row: Int, _ eta: Double) -> LikelihoodRegression.Row {
            let (event, other) = counts[row]
            let value = options.link.evaluate(eta)
            func scaled(_ count: Double, _ number: Double) -> Double { count == 0 ? 0 : count * number }
            return .init(loss: scaled(event, value.eventLoss) + scaled(other, value.otherLoss),
                         score: scaled(event, value.eventScore) - scaled(other, value.otherScore),
                         weight: scaled(event, value.eventWeight) + scaled(other, value.otherWeight))
        }
        struct Fit {
            let loss: Double
            let width: Int
        }
        var cache: [Set<Int>: Fit] = [:]
        func fit(_ indices: Set<Int>) throws -> Fit? {
            if let cached = cache[indices] { return cached }
            try cancellation()
            let values = indices.sorted().flatMap { groupValues[$0] }
            let width = values.count + 1
            guard width < rows.count, width <= LikelihoodRegression.maxParameters else { return nil }
            var x = MixedMatrix(rows: rows.count, columns: width)
            for row in rows.indices { x[row, 0] = 1 }
            for (index, column) in values.enumerated() {
                for row in rows.indices { x[row, index + 1] = column[row] }
            }
            let fitted: LikelihoodRegression.Fit
            do {
                fitted = try LikelihoodRegression.fit(x: x, start: [initial] + Array(repeating: 0, count: width - 1),
                                                      iterations: options.iterations, coefficientTolerance: options.convergence,
                                                      noConvergence: BinaryLogistic.noConvergence, cancellation: cancellation,
                                                      evaluate: evaluate)
            } catch SigmaError.invalid {
                try cancellation()
                return nil
            }
            let result = Fit(loss: fitted.loss, width: width)
            cache[indices] = result
            return result
        }
        func criterion(_ fit: Fit) -> Double {
            let p = Double(fit.width), n = Double(rows.count)
            if settings.useBIC { return 2 * fit.loss + p * log(n) }
            guard n > p + 1 else { return .infinity }
            return 2 * (fit.loss + p) + 2 * p * (p + 1) / (n - p - 1)
        }
        func probability(reduced: Fit, full: Fit) throws -> Double {
            try ChiSquare.survival(max(0, 2 * (reduced.loss - full.loss)), df: full.width - reduced.width)
        }
        var selected = settings.method == .backward ? Set(terms.indices) : forced.union(entered)
        if settings.hierarchy == .always { selected = complete(selected) }
        guard var current = try fit(selected) else { throw error }
        var best = selected, bestCriterion = criterion(current), stale = 0
        var visited: Set<Set<Int>> = [selected]
        while true {
            if settings.method == .backward || settings.method == .stepwise {
                var removal: (Set<Int>, Fit, Double)?
                for index in selected.sorted() where !forced.contains(index) {
                    let reduced = selected.subtracting([index])
                    guard (settings.hierarchy != .always || complete(reduced) == reduced),
                          !visited.contains(reduced), let candidate = try fit(reduced) else { continue }
                    let p = try probability(reduced: candidate, full: current)
                    if p > (removal?.2 ?? settings.removal) { removal = (reduced, candidate, p) }
                }
                if let (next, candidate, _) = removal {
                    selected = next
                    current = candidate
                    visited.insert(next)
                    continue
                }
            }
            if settings.method == .backward { break }
            var addition: (Set<Int>, Fit, Double)?
            for index in terms.indices where !selected.contains(index) {
                let proposed = selected.union([index])
                let next = settings.hierarchy == .always ? complete(proposed) : proposed
                guard (settings.addTogether || next == proposed), !visited.contains(next),
                      let candidate = try fit(next) else { continue }
                let p = try probability(reduced: current, full: candidate)
                if p < (addition?.2 ?? (settings.method == .information ? .infinity : settings.entering)) {
                    addition = (next, candidate, p)
                }
            }
            guard let (next, candidate, _) = addition else { break }
            selected = next
            current = candidate
            visited.insert(next)
            if settings.method == .information {
                let score = criterion(current)
                if score < bestCriterion {
                    best = next
                    bestCriterion = score
                    stale = 0
                } else {
                    stale += 1
                    if stale >= 8, settings.hierarchy != .always || settings.addTogether { break }
                }
            }
        }
        if settings.method == .information { selected = best }
        if settings.hierarchy == .atEnd { selected = complete(selected) }
        return selected.sorted().map { RegressionTerm(terms[$0]) }
    }
}
