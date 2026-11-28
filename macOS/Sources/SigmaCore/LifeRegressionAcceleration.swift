import Foundation

extension LifeRegression {
    public static let acceleratedTitle = "Ускоренные испытания на срок службы"

    public enum StressGraph: String, CaseIterable, Codable, Sendable {
        case relation = "RPLOT", fitted = "AFPPLOT", individual = "AIPPLOT"

        public var title: String {
            switch self {
            case .relation: "Зависимость срока службы от нагрузки"
            case .fitted: "Вероятности по общей модели"
            case .individual: "Вероятности по отдельным подгонкам"
            }
        }
    }

    public enum GraphIntervals: String, CaseIterable, Codable, Sendable {
        case none, selected, all
    }

    public struct Acceleration: Codable, Equatable, Sendable {
        public var specializedAnalysis = false
        public var graphs: Set<StressGraph> = []
        public var relationships: [String: Relationship] = [:]
        public var design: [String: Double] = [:]
        public var relationPercents: [Double] = [10, 50, 90]
        public var relationIntervals = GraphIntervals.selected
        public var fittedIntervals = GraphIntervals.selected
        public var showFailures = false

        public init() {}

        var valid: Bool {
            !relationPercents.isEmpty && relationPercents.count <= 100
                && relationPercents.allSatisfy { 0 < $0 && $0 < 100 }
                && Set(relationPercents).count == relationPercents.count
                && design.values.allSatisfy(\.isFinite)
        }
    }

    public struct StressPoint: Codable, Equatable, Sendable {
        public let at: Double
        public let estimate: Estimate
    }

    public struct RelationCurve: Codable, Equatable, Sendable {
        public let percent: Double
        public let points: [StressPoint]
    }

    public struct FailureMark: Codable, Equatable, Sendable {
        public let stress: Double
        public let time: Double
        public let frequency: Int
    }

    public struct RelationPlot: Codable, Equatable, Sendable {
        public let axis: Int
        public let profile: [Cell]
        public let design: Double?
        public let curves: [RelationCurve]
        public let failures: [FailureMark]
    }

    public struct ProbabilitySeries: Codable, Equatable, Sendable {
        public let profile: [Cell]
        public let atDesign: Bool
        public let location: Double?
        public let scale: Double?
        public let statistic: Double?
        public let observed: [ReliabilityDistributionID.Point]
        public let curve: [StressPoint]
        public let issue: String?
    }

    public struct AccelerationPlots: Codable, Equatable, Sendable {
        public let relation: [RelationPlot]
        public let fitted: [ProbabilitySeries]
        public let individual: [ProbabilitySeries]

        public var isEmpty: Bool { relation.isEmpty && fitted.isEmpty && individual.isEmpty }

        func validate(predictorCount: Int) -> Bool {
            func validPoints(_ points: [StressPoint]) -> Bool {
                points.allSatisfy { $0.at.isFinite && $0.estimate.valid }
            }
            return relation.allSatisfy { plot in
                (0..<predictorCount).contains(plot.axis) && plot.profile.count == predictorCount
                    && (plot.design?.isFinite ?? true)
                    && plot.curves.allSatisfy { (0..<100).contains($0.percent) && validPoints($0.points) }
                    && plot.failures.allSatisfy { $0.time.isFinite && $0.stress.isFinite && $0.frequency > 0 }
            } && (fitted + individual).allSatisfy { series in
                series.profile.count == predictorCount && (series.location?.isFinite ?? true)
                    && (series.scale.map { $0.isFinite && $0 > 0 } ?? true)
                    && (series.statistic.map { $0.isFinite && $0 >= 0 } ?? true)
                    && validPoints(series.curve) && series.observed.allSatisfy {
                        $0.time.isFinite && $0.probability > 0 && $0.probability < 1
                    }
            }
        }
    }

    public static func probabilityCoordinate(_ probability: Double, distribution: Distribution) -> Double {
        EstimationTestPlan.Family(distribution).quantile(probability)
    }

    struct StressLine {
        let location: Double
        let scale: Double
        let quantile: (Double) -> Estimate
    }

    static func stressPlots(settings: Acceleration, options: Options, metadata: [RegressionPredictor],
                            profiles: [[Cell]], rows: [IntervalReliability.Observation],
                            transformed: [IntervalReliability.Observation], interval: Bool, logarithmic: Bool,
                            fitted: ([Cell]) throws -> StressLine,
                            individual: ([IntervalReliability.Observation]) throws -> StressLine,
                            cancellation: () throws -> Void) throws -> AccelerationPlots {
        let factorIndices = metadata.indices.filter { metadata[$0].isCategorical }
        let numericIndices = metadata.indices.filter { !metadata[$0].isCategorical }
        guard !numericIndices.isEmpty else {
            throw SigmaError.invalid("Для графиков ускоренных испытаний укажите числовую нагрузку.")
        }
        let order: ([Cell], [Cell]) -> Bool = { $0.lexicographicallyPrecedes($1, by: Cell.levelPrecedes) }
        var relationPlots: [RelationPlot] = []
        var plottedValues = 0
        let means: [Double?] = try metadata.indices.map { j in
            guard !metadata[j].isCategorical else { return nil }
            return try Statistics.center(profiles.compactMap { $0[j].number })
        }
        if settings.graphs.contains(.relation) {
            let groups = Dictionary(grouping: profiles.indices, by: { i in factorIndices.map { profiles[i][$0] } })
            let percents = settings.relationPercents.sorted()
            let intervalPercent = percents[(percents.count - 1) / 2]
            for axis in numericIndices {
                try cancellation()
                let otherNumeric = numericIndices.filter { $0 != axis }
                let design = settings.design[metadata[axis].id]
                let observedStress = profiles.compactMap { $0[axis].number }
                guard let minStress = observedStress.min(), let maxStress = observedStress.max() else { throw invalid }
                let start = min(minStress, design ?? minStress), end = max(maxStress, design ?? maxStress)
                let inside = options.profiles.filter { $0.count == metadata.count }.compactMap { row -> Double? in
                    guard let value = row[axis].number, (start...end).contains(value) else { return nil }
                    return value
                }
                let width = end - start
                guard width.isFinite else { throw Statistics.rangeError }
                var grid = Set((0...64).map { start + width * (Double($0) / 64) })
                grid.formUnion(observedStress)
                grid.formUnion(inside)
                if let design { grid.insert(design) }
                let stresses = grid.sorted()
                for key in groups.keys.sorted(by: order) {
                    try cancellation()
                    let group = groups[key]!
                    var profile = profiles[group[0]]
                    profile[axis] = .missing
                    for i in otherNumeric {
                        guard let value = settings.design[metadata[i].id] ?? means[i] else { throw invalid }
                        profile[i] = .number(value)
                    }
                    let panelSize = stresses.count * percents.count
                    guard panelSize <= WorkbookReading.maxCells - plottedValues else { throw Statistics.rangeError }
                    plottedValues += panelSize
                    var curves = Array(repeating: [StressPoint](), count: percents.count)
                    for (index, stress) in stresses.enumerated() {
                        if index.isMultiple(of: 64) { try cancellation() }
                        var at = profile
                        at[axis] = .number(stress)
                        let fit = try fitted(at)
                        for (i, percent) in percents.enumerated() {
                            let showLimits = settings.relationIntervals == .all
                                || settings.relationIntervals == .selected && percent == intervalPercent
                            let estimate = fit.quantile(percent / 100)
                            if estimate.value.isFinite && (!logarithmic || estimate.value > 0) {
                                curves[i].append(StressPoint(at: stress, estimate: limits(estimate, shown: showLimits)))
                            }
                        }
                    }
                    var failures: [FailureMark] = []
                    if settings.showFailures {
                        for i in group {
                            let row = rows[i]
                            guard row.lower.isFinite, row.upper.isFinite, let stress = profiles[i][axis].number,
                                  otherNumeric.allSatisfy({ profiles[i][$0] == profile[$0] }) else { continue }
                            let time = row.lower / 2 + row.upper / 2
                            if !logarithmic || time > 0 {
                                failures.append(FailureMark(stress: stress, time: time, frequency: row.frequency))
                            }
                        }
                    }
                    relationPlots.append(RelationPlot(axis: axis, profile: profile, design: design, curves: zip(percents, curves)
                        .map { RelationCurve(percent: $0, points: $1) }, failures: failures))
                }
            }
        }

        var pooledPlots: [ProbabilitySeries] = [], independentPlots: [ProbabilitySeries] = []
        let common = settings.graphs.contains(.fitted), separate = settings.graphs.contains(.individual)
        guard common || separate else { return AccelerationPlots(relation: relationPlots, fitted: [], individual: []) }
        let groups = Dictionary(grouping: profiles.indices, by: { profiles[$0] })
        let family = EstimationTestPlan.Family(options.distribution)
        let probabilities = (0...64).map { index in
            let fraction = Double(index) / 64
            let z = family.quantile(0.01) * (1 - fraction) + family.quantile(0.99) * fraction
            return family.tails(z).failure
        }
        func series(_ profile: [Cell], line: StressLine?, observed: [ReliabilityDistributionID.Point], atDesign: Bool,
                    showLimits: Bool, issue: String?) -> ProbabilitySeries {
            let curve = line.map { model in probabilities.compactMap { probability -> StressPoint? in
                let point = model.quantile(probability)
                guard point.value.isFinite, !logarithmic || point.value > 0 else { return nil }
                return StressPoint(at: probability, estimate: limits(point, shown: showLimits))
            } } ?? []
            let statistic = line.flatMap { model in
                ReliabilityDistributionID.adjustedAndersonDarling(observed.map {
                    let time = logarithmic ? log($0.time) : $0.time
                    return (model: family.tails((time - model.location) / model.scale).failure, empirical: $0.probability)
                })
            }
            return ProbabilitySeries(profile: profile, atDesign: atDesign, location: line?.location, scale: line?.scale,
                                     statistic: statistic, observed: observed, curve: curve, issue: issue)
        }
        let hasDesign = common && !settings.design.isEmpty
        var designated: Set<[Cell]> = []
        if hasDesign {
            for profile in groups.keys {
                var reference = profile
                for i in numericIndices {
                    guard let value = settings.design[metadata[i].id] ?? means[i] else { throw invalid }
                    reference[i] = .number(value)
                }
                designated.insert(reference)
            }
        }
        guard (groups.count * ((common ? 1 : 0) + (separate ? 1 : 0)) + designated.count)
            <= (WorkbookReading.maxCells - plottedValues) / probabilities.count else { throw Statistics.rangeError }
        for profile in groups.keys.sorted(by: order) {
            try cancellation()
            let group = groups[profile]!
            let observations = group.map { rows[$0] }
            var observed: [ReliabilityDistributionID.Point] = []
            var issue: String?
            if observations.contains(where: { $0.upper.isFinite }) {
                do {
                    observed = try plotPositions(observations, interval: interval, total: observations.reduce(0) { $0 + $1.frequency },
                                                 cancellation: cancellation).filter { !logarithmic || $0.time > 0 }
                } catch let error as SigmaError { issue = error.localizedDescription }
            }
            let atDesign = designated.remove(profile) != nil
            if common {
                pooledPlots.append(series(profile, line: try fitted(profile), observed: observed, atDesign: atDesign,
                    showLimits: settings.fittedIntervals == .all || settings.fittedIntervals == .selected && atDesign, issue: issue))
            }
            if separate {
                do {
                    guard observations.contains(where: { $0.upper.isFinite }) else {
                        throw SigmaError.invalid("На этом уровне нагрузки нет наблюдаемых отказов.")
                    }
                    let line = try individual(group.map { transformed[$0] })
                    independentPlots.append(series(profile, line: line, observed: observed, atDesign: false,
                                                  showLimits: options.graphConfidence, issue: issue))
                } catch let error as SigmaError {
                    independentPlots.append(series(profile, line: nil, observed: observed, atDesign: false, showLimits: false,
                                                  issue: error.localizedDescription))
                }
            }
        }
        for profile in designated.sorted(by: order) {
            try cancellation()
            pooledPlots.append(series(profile, line: try fitted(profile), observed: [], atDesign: true,
                                      showLimits: settings.fittedIntervals != .none, issue: nil))
        }
        return AccelerationPlots(relation: relationPlots, fitted: pooledPlots, individual: independentPlots)
    }

    private static func limits(_ estimate: Estimate, shown: Bool) -> Estimate {
        shown ? estimate : Estimate(value: estimate.value, standardError: nil, lower: nil, upper: nil)
    }
}
