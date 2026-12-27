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

    static func estimate(_ layout: NormalCapabilityDispersion.Layout, transform: (Double) -> Double,
                         withinMethod: NormalCapability.Estimator, options: NormalCapability.Options,
                         cancellation: () throws -> Void) throws -> Components {
        guard let settings = options.betweenWithin, layout.groups.contains(where: { $0.count > 1 }) else {
            throw SigmaError.invalid("Для BWCAPA нужна хотя бы одна подгруппа с двумя измерениями.")
        }
        let within = try options.historicalSigma ?? NormalCapabilityDispersion.estimate(
            layout, transform: transform, method: withinMethod, options: options, cancellation: cancellation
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
            // Moving ranges only need differences. Keep sub-ULP differences between group means.
            let anchor = transform(common.value[0][0])
            let means = try common.value.enumerated().map { index, group -> Double? in
                if index.isMultiple(of: 1024) { try cancellation() }
                let (mean, residual) = try Statistics.sampleCenter(group.map(transform))
                return (mean - anchor) + residual
            }
            let moving = try NormalCapabilityDispersion.movingEstimate(means, method: settings.estimator, span: options.span,
                                                                      correction: options.withinCorrection, cancellation: cancellation)
            let variance = moving.sigma * moving.sigma - (within / sqrt(Double(common.key))) * (within / sqrt(Double(common.key)))
            guard variance.isFinite else { throw Statistics.rangeError }
            result = Components(within: within, between: sqrt(max(0, variance)),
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
        var msBetween = 0.0, msError = 0.0
        for (index, group) in groups.enumerated() {
            if index.isMultiple(of: 1024) { try cancellation() }
            let values = group.map(transform)
            let (average, adjustment) = try Statistics.sampleCenter(values)
            msBetween += pow(((average - mean) + (adjustment - residual)) * sqrt(Double(group.count) / groupsDF), 2)
            msError += values.reduce(0) { $0 + pow((($1 - average) - adjustment) / sqrt(errorDF), 2) }
        }
        let within = (1 - 1 / size) * msError, between = msBetween / size
        let sum = within + between
        guard sum > 0, sum.isFinite else { return nil }
        let df = 1 / (pow(within / sum, 2) / errorDF + pow(between / sum, 2) / groupsDF)
        return df.isFinite && df > 0 ? df : nil
    }
}
