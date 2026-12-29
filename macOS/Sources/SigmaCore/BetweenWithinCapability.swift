import Foundation

public enum BetweenWithinCapability {
    public static let title = "Пригодность между и внутри подгрупп"

    public struct Options: Codable, Equatable, Sendable {
        public var historicalBetween: Double?
        public var estimator = NormalCapability.Estimator.averageMovingRange

        public init(historicalBetween: Double? = nil) { self.historicalBetween = historicalBetween }

        var valid: Bool {
            (estimator.usesMovingRange || estimator == .successive)
                && (historicalBetween.map { $0.isFinite && $0 >= 0 } ?? true)
        }
    }

    public struct Components: Codable, Equatable, Sendable {
        public let within: Double
        public let between: Double
        public let commonSize: Int?
        public let groupsUsedBetween: Int?

        public var combined: Double { hypot(within, between) }

        var valid: Bool {
            [within, between, combined].allSatisfy { $0.isFinite && $0 >= 0 } && combined > 0
                && (commonSize.map { $0 >= 2 } ?? true) && (groupsUsedBetween.map { $0 >= 2 } ?? true)
                && (commonSize != nil) == (groupsUsedBetween != nil)
        }
    }

    // Shift clustered means before rounding. A distant first batch must not
    // erase differences among smaller subsequent batches.
    static func locations(_ means: [(mean: Double, residual: Double)?]) -> (origin: Double, offsets: [Double?]) {
        var low = Double.infinity, high = -Double.infinity
        for case let value? in means {
            low = min(low, value.mean)
            high = max(high, value.mean)
        }
        let origin = low <= high ? Statistics.origin(minimum: low, maximum: high) : 0
        return (origin, means.map { $0.map { ($0.mean - origin) + $0.residual } })
    }

    // Remove a variance component without squaring either deviation in worksheet units.
    static func removing(_ component: Double, from total: Double) -> Double {
        guard total > component else { return 0 }
        return total * sqrt(((total - component) / total) * (1 + component / total))
    }

    static func estimate(_ layout: NormalCapabilityDispersion.Layout, transform: (Double) -> Double,
                         withinMethod: NormalCapability.Estimator, options: NormalCapability.Options,
                         difference: ((Double, Double) -> Double)? = nil,
                         cancellation: () throws -> Void) throws -> Components {
        guard let settings = options.betweenWithin, layout.groups.contains(where: { $0.count > 1 }) else {
            throw SigmaError.invalid("Для BWCAPA нужна хотя бы одна подгруппа с двумя измерениями.")
        }
        let within = try options.historicalSigma ?? NormalCapabilityDispersion.estimate(
            layout, transform: transform, method: withinMethod, options: options, difference: difference, cancellation: cancellation
        ).sigma
        let result: Components
        if let between = settings.historicalBetween {
            result = Components(within: within, between: between, commonSize: nil, groupsUsedBetween: nil)
        } else {
            let groups = layout.groups.filter { !$0.isEmpty }
            let counts = Dictionary(grouping: groups, by: \.count)
            guard let common = counts.first(where: { $0.value.count > groups.count / 2 }),
                  common.key >= 2, common.value.count >= 2 else {
                throw SigmaError.invalid("Для оценки σ между подгруппами больше половины подгрупп должны быть одинакового размера и иметь минимум два измерения.")
            }
            let means = try common.value.enumerated().map { index, group in
                if index.isMultiple(of: 1024) { try cancellation() }
                return try Statistics.sampleCenter(group.map(transform))
            }
            let moving = try NormalCapabilityDispersion.movingEstimate(
                locations(means).offsets, method: settings.estimator, span: options.span,
                correction: options.withinCorrection, cancellation: cancellation)
            guard moving.sigma.isFinite, within.isFinite else { throw Statistics.rangeError }
            let between = removing(within / sqrt(Double(common.key)), from: moving.sigma)
            result = Components(within: within, between: between,
                                commonSize: common.key, groupsUsedBetween: means.count)
        }
        guard result.valid else { throw SigmaError.invalid("Для BWCAPA требуется положительное суммарное σ.") }
        return result
    }

    static func degreesOfFreedom(_ layout: NormalCapabilityDispersion.Layout, transform: (Double) -> Double,
                                 mean: Double, residual: Double, cancellation: () throws -> Void) throws -> Double? {
        let groups = layout.groups.filter { !$0.isEmpty }, groupsDF = Double(groups.count - 1)
        let n = Double(groups.reduce(0) { $0 + $1.count }), errorDF = n - Double(groups.count)
        guard groupsDF > 0, errorDF > 0 else { return nil }
        let size = (n - groups.reduce(0) { $0 + Double($1.count) * (Double($1.count) / n) }) / groupsDF
        // Only the relative contributions enter the Satterthwaite approximation.
        let errorWeight = sqrt((1 - 1 / size) / errorDF)
        var between = 0.0, within = 0.0
        for (index, group) in groups.enumerated() {
            if index.isMultiple(of: 1024) { try cancellation() }
            let values = group.map(transform)
            let (average, adjustment) = try Statistics.sampleCenter(values)
            let delta = (average - mean) + (adjustment - residual)
            between = hypot(between, delta * sqrt(Double(group.count) / (groupsDF * size)))
            for value in values {
                within = hypot(within, ((value - average) - adjustment) * errorWeight)
            }
        }
        let norm = hypot(within, between)
        guard norm > 0, norm.isFinite else { return nil }
        let df = 1 / (pow(within / norm, 4) / errorDF + pow(between / norm, 4) / groupsDF)
        return df.isFinite && df > 0 ? df : nil
    }
}
