import Foundation

struct MixturePlotRegion {
    let lower: [Double]
    let upper: [Double]
    let constraints: [MixtureDesign.Constraint]
    static let tolerance = 1e-9

    init(model: MixtureRegression.SavedModel, layout: MixtureDesign.Layout?, total: Double,
         lower requestedLower: [Double]?, upper requestedUpper: [Double]?,
         constraints requestedConstraints: [MixtureDesign.Constraint]?, error: SigmaError) throws {
        try self.init(components: model.componentIDs, fallbackLower: model.design.lower, layout: layout, total: total,
                      lower: requestedLower, upper: requestedUpper, constraints: requestedConstraints, error: error)
    }

    init(components ids: [String], fallbackLower: [Double], layout: MixtureDesign.Layout?, total: Double,
         lower requestedLower: [Double]?, upper requestedUpper: [Double]?,
         constraints requestedConstraints: [MixtureDesign.Constraint]?, error: SigmaError) throws {
        let count = ids.count
        let layoutIDs = layout?.components ?? []
        guard total.isFinite, total > 0, count == fallbackLower.count,
              Set(layoutIDs).count == layoutIDs.count else { throw error }
        let indices = Dictionary(uniqueKeysWithValues: layoutIDs.enumerated().map { ($1, $0) })
        let lower = (requestedLower ?? ids.enumerated().map { i, id in
            guard let layout, let index = indices[id], layout.lower.indices.contains(index) else {
                return fallbackLower[i] * total
            }
            return layout.lower[index]
        }).map { $0 / total }
        let upper = (requestedUpper ?? ids.map { id in
            guard let layout, let index = indices[id], layout.upper.indices.contains(index) else { return total }
            return min(layout.upper[index], total)
        }).map { $0 / total }
        let limits: [MixtureDesign.Constraint]
        if let requestedConstraints { limits = requestedConstraints }
        else {
            limits = try (layout?.constraints ?? []).map { bound in
                let coefficients = ids.compactMap { id -> Double? in
                    guard let i = indices[id], bound.coefficients.indices.contains(i) else { return nil }
                    return bound.coefficients[i]
                }
                guard coefficients.count == count else { throw error }
                return .init(lower: bound.lower, coefficients: coefficients, upper: bound.upper)
            }
        }
        let constraints = limits.map {
            MixtureDesign.Constraint(lower: $0.lower.map { $0 / total }, coefficients: $0.coefficients,
                                     upper: $0.upper.map { $0 / total })
        }
        guard lower.count == count, upper.count == count, lower.allSatisfy({ (0...1).contains($0) }),
              upper.allSatisfy({ (0...1).contains($0) }), zip(lower, upper).allSatisfy(<=),
              lower.reduce(0, +) < 1, upper.reduce(0, +) >= 1 - Self.tolerance,
              constraints.count <= 10, constraints.allSatisfy({ bound in
                  bound.coefficients.count == count && bound.coefficients.allSatisfy(\.isFinite)
                      && (bound.lower != nil || bound.upper != nil)
                      && (bound.lower?.isFinite ?? true) && (bound.upper?.isFinite ?? true)
                      && (bound.lower ?? -.infinity) <= (bound.upper ?? .infinity)
              }) else { throw error }
        self.lower = lower
        self.upper = upper
        self.constraints = constraints
    }

    var halfSpaces: [(coefficients: [Double], upper: Double)] {
        var result: [(coefficients: [Double], upper: Double)] = []
        for index in lower.indices {
            let unit = lower.indices.map { $0 == index ? 1.0 : 0.0 }
            result.append((unit, upper[index]))
            result.append((unit.map { -$0 }, -lower[index]))
        }
        for constraint in constraints {
            if let upper = constraint.upper { result.append((constraint.coefficients, upper)) }
            if let lower = constraint.lower { result.append((constraint.coefficients.map { -$0 }, -lower)) }
        }
        return result
    }
}

extension MixtureRegression.SavedModel {
    func plotHolds(levels coded: [Double], amount: Double?, error: SigmaError) throws -> [String: Cell] {
        let ids = processIDs
        guard coded.count == ids.count, design.coding.count == ids.count + (amountID == nil ? 0 : 1),
              coded.allSatisfy({ (-1...1).contains($0) }) else { throw error }
        var held = [String: Cell]()
        for (i, id) in ids.enumerated() {
            let levels = design.coding[i].levels
            if let low = levels.first?.number, let high = levels.last?.number {
                held[id] = .number((low / 2 + high / 2) + coded[i] * (high / 2 - low / 2))
            } else {
                guard levels.count == 2, abs(coded[i]) == 1 else { throw error }
                held[id] = coded[i] < 0 ? levels.first : levels.last
            }
        }
        if let id = amountID {
            let totals = design.coding.last?.levels.compactMap(\.number) ?? []
            guard let low = totals.min(), let high = totals.max(), let amount, (low...high).contains(amount)
            else { throw error }
            held[id] = .number(amount)
        }
        if let block = design.blocks {
            guard let predictor = model.predictors.first(where: { $0.id == block }),
                  let level = predictor.levels.first else { throw error }
            held[block] = level
        }
        return held
    }

    func plotEvaluator(total: Double, held: [String: Cell], extrapolating: Bool = false)
        throws -> ([Double], [String: Cell]) throws -> Double {
        let evaluate = try model.responseEvaluator()
        let componentCount = componentIDs.count
        let tail = Array(design.sources.dropFirst(componentCount))
        let span = 1 - design.lower.reduce(0, +)
        return { proportions, moving in
            guard proportions.count == componentCount else { throw Statistics.rangeError }
            let scaled: [Double]
            switch design.input {
            case .amount: scaled = proportions.map { max(0, $0) * total }
            case .proportion: scaled = proportions.map { max(0, $0) }
            case .pseudo: scaled = zip(proportions, design.lower).map { ($0 - $1) / span }
            }
            let cells = scaled.map(Cell.number) + tail.map { moving[$0] ?? held[$0] ?? .missing }
            var terms = try design.row(cells, extrapolatingPseudo: extrapolating)
            if let block = design.blocks { terms.append(held[block] ?? .missing) }
            return try evaluate(terms)
        }
    }
}
