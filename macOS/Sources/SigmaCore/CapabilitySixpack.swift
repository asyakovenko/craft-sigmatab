import Foundation

public enum CapabilitySixpack {
    public static let betweenWithinTitle = "Диагностика пригодности подгрупп"
    public static let normalTitle = "Диагностика нормальной пригодности"
    public static let defaultBreakout = 25

    public enum Dispersion: String, Codable, CaseIterable, Sendable {
        case range = "Карта R", standardDeviation = "Карта S"
    }

    public struct Options: Codable, Equatable, Sendable {
        public var smallSubgroups = NormalCapability.Estimator.ranges
        public var largeSubgroups = NormalCapability.Estimator.deviations
        public var movingRange = NormalCapability.Estimator.averageMovingRange
        public var tests = [1]
        public var breakout: Int?
        public var dispersion: Dispersion?
        var assistantStability: Bool?

        public init() {}

        var valid: Bool {
            [.ranges, .deviations, .pooled].contains(smallSubgroups)
                && [.deviations, .pooled].contains(largeSubgroups)
                && movingRange.usesMovingRange
                && tests.allSatisfy { (1...8).contains($0) } && Set(tests).count == tests.count
                && (breakout.map { (1...WorkbookReading.maxCells).contains($0) } ?? true)
        }
    }

    public struct RecentGroup: Codable, Equatable, Identifiable, Sendable {
        public let index: Int
        public let label: String?
        public let values: [Double]
        public var id: Int { index }
    }

    public struct Diagnostics: Codable, Equatable, Sendable {
        public let charts: [ControlChartSeries]
        public let probability: NormalProbabilityPlot
        public let recent: [RecentGroup]?

        func valid(subgroups: Int, observations: Int, betweenWithin: Bool, breakout: Int?) -> Bool {
            probability.valid && probability.points.allSatisfy({ $0.id < observations })
                && CapabilitySixpack.valid(charts: charts, recent: recent, subgroups: subgroups,
                                           observations: observations, betweenWithin: betweenWithin, breakout: breakout)
        }
    }

    static func valid(charts: [ControlChartSeries], recent: [RecentGroup]?, subgroups: Int,
                      observations: Int, betweenWithin: Bool, breakout: Int?, quantileLimits: Bool = false) -> Bool {
        let expected: [[ControlChartKind]] = betweenWithin
            ? [[.individuals, .movingRange, .range], [.individuals, .movingRange, .standardDeviation]]
            : [[.individuals, .movingRange], [.mean, .range], [.mean, .standardDeviation]]
        guard expected.contains(charts.map(\.kind)), let count = charts.first?.points.count,
              (subgroups...WorkbookReading.maxCells).contains(count) else { return false }
        if betweenWithin {
            guard recent == nil else { return false }
        } else {
            let displayed = min(count, breakout ?? defaultBreakout)
            guard let recent, recent.count == displayed, recent.reduce(0, { $0 + $1.values.count }) <= observations,
                  recent.enumerated().allSatisfy({ index, group in
                      group.index == count - displayed + index + 1 && group.values.allSatisfy(\.isFinite)
                  }) else { return false }
        }
        return charts.allSatisfy { chart in
            let asymmetric = chart.kind == .individuals && quantileLimits
            return chart.points.count == count && chart.points.enumerated().allSatisfy { i, point in
                point.index == i + 1 && (0...observations).contains(point.size)
                    && (point.value?.isFinite ?? true) && point.tests.allSatisfy { (1...8).contains($0) }
                    && (point.limits.map { limits in
                        [limits.lower, limits.center, limits.upper].allSatisfy(\.isFinite)
                            && limits.lower <= limits.upper
                            && (asymmetric || (limits.lower <= limits.center && limits.center <= limits.upper))
                    } ?? true)
            }
        }
    }

    static func fit(layout: NormalCapabilityDispersion.Layout, transformed: [Double],
                    transform: (Double) -> Double, capability: NormalCapability.Options,
                    options: Options, cancellation: () throws -> Void) throws -> Diagnostics {
        let groups = try layout.groups.enumerated().map { index, group in
            if index.isMultiple(of: 1024) { try cancellation() }
            return group.map(transform)
        }
        let probability = try NormalProbabilityPlot.fit(sorted: transformed.sorted(), cancellation: cancellation)
        if capability.betweenWithin != nil {
            let charts = try betweenWithinCharts(layout: layout, groups: groups, transform: transform,
                                                 capability: capability, options: options, cancellation: cancellation)
            return Diagnostics(charts: charts, probability: probability, recent: nil)
        }
        let center = try capability.historicalMean ?? Statistics.center(transformed)
        let charts = try controlCharts(layout: layout, groups: groups, center: center, transform: transform,
                                       capability: capability, options: options, cancellation: cancellation)
        return Diagnostics(charts: charts, probability: probability, recent: recentGroups(groups, layout: layout, options: options))
    }

    static func recentGroups(_ groups: [[Double]], layout: NormalCapabilityDispersion.Layout,
                             options: Options) -> [RecentGroup] {
        let first = max(0, groups.count - (options.breakout ?? defaultBreakout))
        return groups.indices.dropFirst(first).map {
            RecentGroup(index: $0 + 1, label: layout.labels[$0], values: groups[$0])
        }
    }

    static func controlCharts(layout: NormalCapabilityDispersion.Layout, groups: [[Double]], center: Double,
                              transform: (Double) -> Double, capability: NormalCapability.Options,
                              options: Options, individualsLimits: ControlLimits? = nil,
                              cancellation: () throws -> Void) throws -> [ControlChartSeries] {
        let assistant = options.assistantStability == true
        let tests = Set(options.tests)
        let spreadTests: Set<Int> = assistant ? [1] : tests
        if layout.individuals {
            let values = groups.map(\.first)
            let sigma = try capability.historicalSigma ?? NormalCapabilityDispersion.movingEstimate(
                values, method: options.movingRange, span: capability.span, correction: true, cancellation: cancellation
            ).sigma
            let limits = try individualsLimits ?? ControlCharts.limits(center, sigma, 3)
            let samples = groups.indices.map {
                ControlCharts.Sample(value: values[$0], label: layout.labels[$0], size: groups[$0].count, limits: limits, sd: sigma)
            }
            let moving = try movingSeries(values, layout: layout, span: capability.span, sigma: sigma,
                                          tests: spreadTests, cancellation: cancellation)
            return [ControlCharts.series(.individuals, samples, tests: assistant ? [1, 2] : tests.sorted()), moving]
        }
        let maxSize = groups.map(\.count).max() ?? 0
        let useRange = options.dispersion.map { $0 == .range } ?? (maxSize <= 8)
        let method = switch options.dispersion {
        case .range: NormalCapability.Estimator.ranges
        case .standardDeviation: options.largeSubgroups
        case nil: maxSize <= 8 ? options.smallSubgroups : options.largeSubgroups
        }
        let sigma = try capability.historicalSigma ?? NormalCapabilityDispersion.estimate(
            layout, transform: transform, method: method, options: capability, cancellation: cancellation
        ).sigma
        let means = try groups.indices.map { index -> ControlCharts.Sample in
            if index.isMultiple(of: 1024) { try cancellation() }
            let group = groups[index], label = layout.labels[index], size = group.count
            guard size > 0 else { return ControlCharts.Sample(label: label, size: 0) }
            let sd = sigma / sqrt(Double(size))
            return ControlCharts.Sample(value: try Statistics.center(group), label: label, size: size,
                                        limits: try ControlCharts.limits(center, sd, 3), sd: sd)
        }
        let spread = try subgroupSpread(groups, labels: layout.labels, useRange: useRange, sigma: sigma,
                                        tests: spreadTests, cancellation: cancellation)
        let meanTests = assistant ? [1, 2, 7] : tests.sorted()
        let testLengths = assistant ? [7: min(15, max(12, Int((Double(layout.groups.count) * 0.33).rounded())))] : [:]
        return [ControlCharts.series(.mean, means, tests: meanTests, testLengths: testLengths), spread]
    }

    static func betweenWithinCharts(layout: NormalCapabilityDispersion.Layout, groups: [[Double]],
                                            transform: (Double) -> Double, capability: NormalCapability.Options,
                                            options: Options, cancellation: () throws -> Void) throws -> [ControlChartSeries] {
        typealias Sample = ControlCharts.Sample
        let sizes = layout.groups.map(\.count)
        let positiveSizes = sizes.filter { $0 > 0 }
        let frequencies = Dictionary(grouping: positiveSizes, by: { $0 }).mapValues(\.count)
        let common = frequencies.first { $0.value > positiveSizes.count / 2 }?.key
        let chartSize = common ?? positiveSizes.max() ?? 0
        let useRange = chartSize <= 8
        let withinMethod = useRange ? options.smallSubgroups : options.largeSubgroups
        let withinSigma = try capability.historicalSigma ?? NormalCapabilityDispersion.estimate(
            layout, transform: transform, method: withinMethod, options: capability, cancellation: cancellation
        ).sigma
        let means = try groups.map { $0.isEmpty ? nil : try Statistics.sampleCenter($0) }
        let anchor = means.lazy.compactMap { $0?.mean }.first ?? 0
        let offsets = means.map { $0.map { ($0.mean - anchor) + $0.residual } }
        let center = try capability.historicalMean ?? (anchor + Statistics.sampleCenter(Statistics.observations(offsets)).mean)
        let meanSigma: Double
        if let historical = capability.betweenWithin?.historicalBetween {
            meanSigma = hypot(historical, withinSigma / sqrt(Double(chartSize)))
        } else {
            let selected = zip(sizes, offsets).compactMap { $0.0 == chartSize ? $0.1 : nil }
            meanSigma = try NormalCapabilityDispersion.movingEstimate(selected.map(Optional.some), method: options.movingRange,
                                                                      span: capability.span, correction: true,
                                                                      cancellation: cancellation).sigma
        }
        let individuals = try means.indices.map { index -> Sample in
            guard let value = means[index]?.mean else { return Sample(label: layout.labels[index], size: 0) }
            let n = sizes[index]
            let extra = withinSigma * withinSigma * (1 / Double(n) - 1 / Double(chartSize))
            let scale = sqrt(max(0, meanSigma * meanSigma + extra))
            return Sample(value: value, label: layout.labels[index], size: n,
                          limits: try ControlCharts.limits(center, scale, 3), sd: scale)
        }
        let tests = Set(options.tests)
        let moving = try movingSeries(offsets, layout: layout, span: capability.span, sigma: meanSigma,
                                      tests: tests, cancellation: cancellation)
        let spread = try subgroupSpread(groups, labels: layout.labels, useRange: useRange, sigma: withinSigma,
                                        tests: tests, cancellation: cancellation)
        return [ControlCharts.series(.individuals, individuals, tests: tests.sorted()), moving, spread]
    }

    private static func movingSeries(_ values: [Double?], layout: NormalCapabilityDispersion.Layout,
                                     span: Int, sigma: Double, tests: Set<Int>,
                                     cancellation: () throws -> Void) throws -> ControlChartSeries {
        let observedRanges = try NormalCapabilityDispersion.movingRanges(values, span: span, cancellation: cancellation)
        let constants = NormalCapabilityDispersion.rangeConstants(span)
        let spreadSD = constants.d3 * sigma
        let movingLimits = try ControlCharts.limits(constants.d2 * sigma, spreadSD, 3, nonnegative: true)
        let moving = observedRanges.indices.map { index in
            ControlCharts.Sample(value: observedRanges[index], label: layout.labels[index], size: layout.groups[index].count,
                                 limits: movingLimits, sd: spreadSD)
        }
        return ControlCharts.series(.movingRange, moving, tests: tests.sorted())
    }

    private static func subgroupSpread(_ groups: [[Double]], labels: [String?], useRange: Bool, sigma: Double,
                                       tests: Set<Int>, cancellation: () throws -> Void) throws -> ControlChartSeries {
        let within = try groups.indices.map { index -> ControlCharts.Sample in
            if index.isMultiple(of: 1024) { try cancellation() }
            let values = groups[index], size = values.count, label = labels[index]
            guard size >= 2 else { return ControlCharts.Sample(label: label, size: size) }
            let value: Double, correction: Double, scale: Double
            if useRange {
                guard size <= 100, let low = values.min(), let high = values.max() else {
                    throw SigmaError.invalid("Для карты R размер подгруппы не должен превышать 100.")
                }
                value = high - low
                (correction, scale) = NormalCapabilityDispersion.rangeConstants(size)
            } else {
                value = sqrt(try Statistics.sampleMoments(values).summary.variance)
                correction = Statistics.c4(degreesOfFreedom: Double(size - 1))
                scale = sqrt(1 - correction * correction)
            }
            let sd = scale * sigma
            return ControlCharts.Sample(value: value, label: label, size: size,
                                        limits: try ControlCharts.limits(correction * sigma, sd, 3, nonnegative: true), sd: sd)
        }
        return ControlCharts.series(useRange ? .range : .standardDeviation, within, tests: tests.sorted())
    }
}
