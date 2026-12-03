import Foundation

struct MixtureOptimization: Codable, Equatable, Sendable {
    static let title = "Оптимизация откликов смеси"
    let designs: [MixtureRegression.Design]
    let total: Double
    let lower: [Double]
    let upper: [Double]
    let constraints: [MixtureDesign.Constraint]
    let minimumBlends: [[Double]]
    let maximumBlends: [[Double]]

    var count: Int { lower.count }
    var scale: Double { designs.first?.input == .amount ? total : 1 }

    init(models: [MixtureRegression.SavedModel], total: Double, region: MixturePlotRegion, vertices: [[Double]]) throws {
        guard let first = models.first, !vertices.isEmpty, models.allSatisfy({
            $0.design.sources == first.design.sources && $0.design.components == first.design.components
                && $0.design.input == first.design.input && $0.design.lower == first.design.lower
                && $0.design.coding == first.design.coding && $0.design.blocks == first.design.blocks
                && $0.design.amountIndex == first.design.amountIndex
        }) else { throw SigmaError.invalid("Выберите отклики, рассчитанные для одного плана смеси.") }
        designs = models.map(\.design)
        self.total = total
        lower = region.lower
        upper = region.upper
        constraints = region.constraints
        minimumBlends = region.lower.indices.map { index in vertices.min { $0[index] < $1[index] }! }
        maximumBlends = region.lower.indices.map { index in vertices.max { $0[index] < $1[index] }! }
    }

    func validate(targetCount: Int, factors: [ResponseOptimizer.Factor]) throws {
        let invalid = SigmaError.invalid("Повреждены параметры оптимизации смеси.")
        guard (2...20).contains(count), (1...10).contains(targetCount), designs.count == targetCount,
              total.isFinite, total > 0, upper.count == count, constraints.count <= 10,
              zip(lower, upper).allSatisfy({ (0...1).contains($0) && ($0...1).contains($1) }),
              constraints.allSatisfy({ rule in
                  rule.coefficients.count == count && rule.coefficients.allSatisfy(\.isFinite)
                      && (rule.lower?.isFinite ?? true) && (rule.upper?.isFinite ?? true)
                      && (rule.lower ?? -.infinity) <= (rule.upper ?? .infinity)
              }),
              designs.allSatisfy({ design in
                  design.components == count && design.sources == factors.map(\.id)
                      && design.lower.count == count && design.lower.allSatisfy { (0...1).contains($0) }
                      && design.lower.reduce(0, +) < 1
                      && design.coding.count == design.sources.count - count
              }),
              minimumBlends.count == count, maximumBlends.count == count,
              (minimumBlends + maximumBlends).allSatisfy(contains)
        else { throw invalid }
    }

    private func dot(_ a: [Double], _ b: [Double]) -> Double { LinearRegression.dot(a, b) }

    func contains(_ blend: [Double]) -> Bool {
        let tolerance = MixturePlotRegion.tolerance
        return blend.count == count && abs(blend.reduce(0, +) - 1) <= tolerance
            && lower.indices.allSatisfy { blend[$0] >= lower[$0] - tolerance && blend[$0] <= upper[$0] + tolerance }
            && constraints.allSatisfy { rule in
                let value = dot(rule.coefficients, blend)
                return value >= (rule.lower ?? -.infinity) - tolerance && value <= (rule.upper ?? .infinity) + tolerance
            }
    }

    func proportions(_ settings: [Cell]) -> [Double]? {
        let blend = settings.prefix(count).compactMap(\.number).map { $0 / scale }
        return contains(blend) ? blend : nil
    }

    func codedInputs(in settings: [Cell], target index: Int, model: LinearRegressionModel,
                     worksheetValues: Bool = false, block: Cell? = nil) throws -> [Cell] {
        let design = designs[index]
        var raw = settings
        if !worksheetValues {
            guard let blend = proportions(settings) else { throw Statistics.rangeError }
            let components: [Double]
            switch design.input {
            case .amount: components = blend.map { max(0, $0) * total }
            case .proportion: components = blend.map { max(0, $0) }
            case .pseudo:
                let span = 1 - design.lower.reduce(0, +)
                components = zip(blend, design.lower).map { ($0 - $1) / span }
            }
            raw = components.map(Cell.number) + settings.dropFirst(count)
        }
        var values = try design.row(raw)
        if let blockID = design.blocks {
            values.append(block ?? model.predictors.first(where: { $0.id == blockID })?.levels.first ?? .missing)
        }
        return values
    }

    private func conserving(_ blend: [Double], fixed: Int? = nil) -> [Double] {
        var normalized = blend
        if let pivot = blend.indices.filter({ $0 != fixed }).max(by: { blend[$0] < blend[$1] }) {
            normalized[pivot] = 1 - blend.indices.filter { $0 != pivot }.reduce(0) { $0 + blend[$1] }
        }
        return normalized
    }

    func adjusted(_ settings: [Cell], component index: Int, value: Cell) -> [Cell]? {
        guard let blend = proportions(settings), let value = value.number else { return nil }
        let proportion = value / scale
        let endpoint = proportion < blend[index] ? minimumBlends[index] : maximumBlends[index]
        let remaining = 1 - blend[index]
        if remaining > 1e-12 {
            var direction = blend.map { $0 * (1 - proportion) / remaining }
            direction[index] = proportion
            direction = conserving(direction, fixed: index)
            if contains(direction) { return direction.map { .number($0 * scale) } + settings.dropFirst(count) }
        }
        let length = endpoint[index] - blend[index]
        if abs(length) <= 1e-12 { return abs(proportion - blend[index]) < 1e-9 ? settings : nil }
        let amount = (proportion - blend[index]) / length
        guard amount >= -1e-9, amount <= 1 + 1e-9 else { return nil }
        let adjusted = zip(blend, endpoint).map { $0 + amount * ($1 - $0) }
        return conserving(adjusted, fixed: index).map { .number($0 * scale) } + settings.dropFirst(count)
    }

    func projector(vertices: [[Double]], halfSpaces: [(coefficients: [Double], upper: Double)]) -> ([Cell]) -> [Cell] {
        let origin = lower.indices.map { index in vertices.reduce(0) { $0 + $1[index] } / Double(vertices.count) }
        var basis: [[Double]] = []
        for vertex in vertices where basis.count < count - 1 {
            var direction = zip(vertex, origin).map(-)
            for axis in basis {
                let magnitude = dot(direction, axis)
                direction = zip(direction, axis).map { $0 - magnitude * $1 }
            }
            let length = sqrt(dot(direction, direction))
            if length > 1e-10 { basis.append(direction.map { $0 / length }) }
        }
        return { settings in
            if let blend = proportions(settings) {
                return conserving(blend).map { .number($0 * scale) } + settings.dropFirst(count)
            }
            let shift = settings.prefix(count).compactMap(\.number).map { $0 / scale }
            let centered = zip(shift, origin).map(-)
            var direction = Array(repeating: 0.0, count: count)
            for axis in basis {
                let length = dot(centered, axis)
                direction = zip(direction, axis).map { $0 + length * $1 }
            }
            var fraction = 1.0
            for bound in halfSpaces {
                let delta = dot(bound.coefficients, direction)
                if delta > 1e-12 {
                    fraction = min(fraction, max(0, (bound.upper - dot(bound.coefficients, origin)) / delta))
                }
            }
            let projected = zip(origin, direction).map { $0 + fraction * $1 }
            return conserving(projected).map { .number($0 * scale) } + settings.dropFirst(count)
        }
    }
}
