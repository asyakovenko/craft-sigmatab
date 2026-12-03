import Foundation

extension ReliabilityLifeTest {
    public enum CompetingEndpoint: String, CaseIterable, Sendable {
        case midpoint = "Середина интервала"
        case lower = "Левая граница"
        case upper = "Правая граница"
    }

    public struct FailureModes: Sendable {
        public var endpoint = CompetingEndpoint.midpoint
        public var keep: Set<Cell>?
        public var eliminate: Set<Cell> = []
        public var distributions: [Cell: Analysis.Model] = [:]
        public var showComponents = true

        public init() {}

        func selection(in causes: Set<Cell>) throws -> Set<Cell> {
            guard (keep?.isSubset(of: causes) ?? true), eliminate.isSubset(of: causes),
                  Set(distributions.keys).isSubset(of: causes), distributions.values.allSatisfy(Analysis.models.contains)
            else { throw badFailureModes }
            let selected = (keep ?? causes).subtracting(eliminate)
            guard (1...50).contains(selected.count) else { throw badFailureModes }
            return selected
        }

        func censor(_ row: IntervalReliability.Observation, retaining causes: Set<Cell>) -> IntervalReliability.Observation {
            guard row.upper.isFinite, row.failureMode.map(causes.contains) != true else { return row }
            let time: Double = if !row.lower.isFinite || endpoint == .upper { row.upper }
                else if endpoint == .lower { row.lower }
                else { row.lower / 2 + row.upper / 2 }
            return .init(lower: time, upper: .infinity, frequency: row.frequency)
        }
    }

    static let badFailureModes = SigmaError.invalid("Проверьте выбранные причины отказа во всех выборках.")

    public static func runIntervals(_ inputs: [IntervalReliability.Input], by group: Column? = nil,
                                    mode: Overview.Mode = .parametric(.weibull), options: Analysis.Options = .init(),
                                    times: [Double] = [], failureProbability: Bool = false,
                                    tables: Set<Table>? = nil, plots: Set<Plot>? = nil, failureModes: FailureModes = .init(),
                                    cancellation: () throws -> Void = {}) throws -> Result {
        let (names, sourceSamples) = try IntervalReliability.prepare(inputs, by: group, cancellation: cancellation)
        var samples = sourceSamples
        try validateSize(samples.count, times: times, options: options)
        let defaults = defaultOutput(mode, multiple: samples.count > 1, failureProbability: failureProbability)
        let tables = tables ?? defaults.0, plots = plots ?? defaults.1
        if inputs.contains(where: { $0.failureMode != nil }) {
            guard inputs.allSatisfy({ $0.failureMode != nil }) else { throw badFailureModes }
            if case .parametric(let model) = mode {
                guard options.method == .likelihood, options.valid else {
                    throw SigmaError.invalid("Для анализа нескольких причин отказа выберите метод максимального правдоподобия.")
                }
                return try competingResult(samples, names: names, model: model, options: options, times: times,
                                           failureProbability: failureProbability, tables: tables, plots: plots,
                                           failureModes: failureModes, cancellation: cancellation)
            }
            let selected = try failureModes.selection(in: Set(samples.flatMap { $0.rows.compactMap(\.failureMode) }))
            var budget = WorkbookReading.maxCells
            samples = try sourceSamples.flatMap { sample -> [IntervalReliability.Prepared] in
                let labels = Set(sample.rows.compactMap(\.failureMode)).intersection(selected).sorted(by: Cell.levelPrecedes)
                guard !labels.isEmpty else { throw badFailureModes }
                let slices: [Set<Cell>] = [selected] + (failureModes.showComponents ? labels.map { [$0] } : [])
                guard sample.rows.count <= budget / slices.count else { throw Statistics.rangeError }
                budget -= sample.rows.count * slices.count
                return try slices.enumerated().map { index, causes in
                    try cancellation()
                    let rows = sample.rows.map { failureModes.censor($0, retaining: causes) }
                        .sorted { ($0.upper, $0.lower) < ($1.upper, $1.lower) }
                    let label = index == 0 ? sample.name : sample.name + " · " + labels[index - 1].text
                    return .init(name: label, rows: rows, missing: sample.missing, counts: IntervalReliability.counts(rows))
                }
            }
            try validateSize(samples.count, times: times, options: options)
        }
        let overview = try Overview.runIntervalsPrepared(samples, names: names, mode: mode, options: options, times: times,
                                                         cancellation: cancellation)
        var result = try makeResult(overview, times: times, failureProbability: failureProbability, tables: tables,
                                    plots: plots, cancellation: cancellation)
        if case .intervalActuarial = mode, tables.contains(.additionalTimes) || tables.contains(.characteristics) {
            let rows = try overview.samples.map { try remainingTimes($0.riskTable, options: options, cancellation: cancellation) }
            if tables.contains(.additionalTimes) { result.additionalTimes = rows }
            for (i, values) in rows.enumerated() {
                if let first = values.first {
                    let estimate = first.medianRemaining
                    result.characteristics[i].actuarialMedian = .init(value: estimate.value + first.start,
                        standardError: estimate.standardError, lower: estimate.lower.map { $0 + first.start },
                        upper: estimate.upper.map { $0 + first.start })
                }
            }
        }
        return result
    }

    private static func competingResult(_ prepared: [IntervalReliability.Prepared], names: [String], model: Analysis.Model,
                                        options suppliedOptions: Analysis.Options, times: [Double], failureProbability: Bool,
                                        tables: Set<Table>, plots: Set<Plot>, failureModes: FailureModes,
                                        cancellation: () throws -> Void) throws -> Result {
        var options = suppliedOptions
        options.models = [model]
        let selected = try failureModes.selection(in: Set(prepared.flatMap { $0.rows.compactMap(\.failureMode) }))
        var overviews: [Overview.Sample] = [], probabilities: [[Probability]] = []
        var percentiles: [[Analysis.Estimate?]] = [], summaries: [Characteristics] = []
        let critical = -Statistics.normalQuantile((1 - options.confidence) / (options.confidenceSide == .twoSided ? 2 : 1))
        for sample in prepared {
            try cancellation()
            let labels = Set(sample.rows.compactMap(\.failureMode)).intersection(selected).sorted(by: Cell.levelPrecedes)
            guard !labels.isEmpty else { throw SigmaError.invalid("В выборке «\(sample.name)» отсутствуют выбранные причины отказа.") }
            let fits = try labels.map { label in
                let rows = try sample.rows.map { row in
                    try cancellation()
                    return failureModes.censor(row, retaining: [label])
                }.sorted { ($0.upper, $0.lower) < ($1.upper, $1.lower) }
                let counts = IntervalReliability.counts(rows)
                let prepared = IntervalReliability.Prepared(name: label.text, rows: rows, missing: sample.missing, counts: counts)
                var perComponent = options
                perComponent.models = [failureModes.distributions[label] ?? model]
                return try IntervalReliability.fit(prepared, options: perComponent, times: times, cancellation: cancellation)
            }
            let candidates = fits.compactMap { $0.candidates.first }
            if let failed = fits.first(where: { $0.candidates.first?.issue != nil }) {
                throw SigmaError.invalid("\(sample.name) · \(failed.name) · \(failed.candidates.first?.issue ?? "")")
            }
            let curves = candidates.compactMap(Overview.FittedCurve.init)
            guard curves.count == fits.count else { throw Statistics.rangeError }
            let extents = sample.rows.flatMap { [$0.lower, $0.upper] }.filter(\.isFinite)
            guard let minimum = extents.min(), let maximum = extents.max() else { throw Statistics.rangeError }
            let observed = minimum...maximum
            let domains = curves.map { $0.domain(observed: observed) }
            let extent = (domains.map(\.lowerBound).min() ?? minimum)...(domains.map(\.upperBound).max() ?? maximum)
            let reading: (Double) -> Overview.Reading? = { Overview.combinedReading(curves, at: $0) }
            let plotted = try Overview.readings(in: extent, options: options, at: reading)
            func variance(_ time: Double) -> Double? {
                var sum = 0.0
                for (curve, fit) in zip(curves, candidates) {
                    guard let covariance = fit.inference?.covariance,
                          let value = curve.logSurvivalVariance(at: time, covariance: covariance) else { return nil }
                    sum += value
                }
                return sum.isFinite ? sum : nil
            }
            let family: EstimationTestPlan.Family = Set(candidates.map(\.model)).count == 1
                ? (curves.first?.family ?? .logistic) : .logistic
            func bounds(survival: Double, variance: Double) -> (lower: Double?, upper: Double?) {
                guard survival > 0, survival < 1 else { return (nil, nil) }
                let score = family.quantile(failure: 1 - survival, survival: survival)
                let density = exp(-Analysis.terms(score, failure: true, family: family).0)
                guard density > 0, density.isFinite else { return (nil, nil) }
                let delta = critical * survival * sqrt(variance) / density
                guard delta.isFinite else { return (nil, nil) }
                return (family.tails(score + delta).survival, family.tails(score - delta).survival)
            }
            let observedCounts = sample.counts
            overviews.append(Overview.Sample(name: sample.name, failures: observedCounts.exact + observedCounts.left + observedCounts.interval,
                                             censored: observedCounts.right, missing: sample.missing, range: observed, fit: nil, curve: plotted,
                                             riskTable: [], censoredPoints: nil, intervalCounts: observedCounts, competingFits: fits))
            probabilities.append(try times.map { time in
                try cancellation()
                let value = reading(time).map { reading -> Analysis.Estimate in
                    let p = reading.survival
                    guard p > 0, p < 1, let v = variance(time) else {
                        return .init(value: p, standardError: nil, lower: nil, upper: nil)
                    }
                    let ci = bounds(survival: p, variance: v)
                    return .init(value: p, standardError: p * sqrt(v),
                                 lower: options.confidenceSide == .upper ? nil : ci.lower,
                                 upper: options.confidenceSide == .lower ? nil : ci.upper)
                }
                return Probability(time: time, survival: value, atRisk: nil, failures: nil)
            })
            func quantile(_ failure: Double) -> Double? {
                guard failure > 0, failure < 1 else { return nil }
                let component = curves.compactMap { $0.quantile(failure) }
                let lowerBounds = curves.compactMap { $0.quantile(-expm1(log1p(-failure) / Double(curves.count))) }
                guard component.count == curves.count, let upper = component.min(), let lower = lowerBounds.min() else { return nil }
                let target = 1 - failure
                var a = lower, b = upper
                for _ in 0..<64 {
                    let middle = a / 2 + b / 2
                    if (reading(middle)?.survival ?? 0) > target { a = middle } else { b = middle }
                }
                return a / 2 + b / 2
            }
            func estimate(_ failure: Double) -> Analysis.Estimate? {
                guard let value = quantile(failure) else { return nil }
                guard let h = reading(value)?.hazard, h > 0, let v = variance(value) else {
                    return .init(value: value, standardError: nil, lower: nil, upper: nil)
                }
                let se = sqrt(v) / h
                // Project the probability interval at the fitted percentile through the same system quantile.
                let ci = bounds(survival: 1 - failure, variance: v)
                let low = ci.upper.flatMap { quantile(1 - $0) }
                let high = ci.lower.flatMap { quantile(1 - $0) }
                return .init(value: value, standardError: se.isFinite ? se : nil,
                             lower: options.confidenceSide == .upper ? nil : low,
                             upper: options.confidenceSide == .lower ? nil : high)
            }
            percentiles.append(options.percentiles.map { estimate($0 / 100) })
            summaries.append(.init(mean: nil, firstQuartile: estimate(0.25)?.value, median: estimate(0.5)?.value,
                                   thirdQuartile: estimate(0.75)?.value))
        }
        return Result(overview: .init(mode: .parametric(model), inputs: names, options: options, samples: overviews), times: times,
                      failureProbability: failureProbability, tables: tables, plots: plots, probabilities: probabilities,
                      characteristics: summaries, logRank: nil, wilcoxon: nil, systemPercentiles: percentiles,
                      showComponents: failureModes.showComponents)
    }

    private static func remainingTimes(_ rows: [Overview.RiskRow], options: Analysis.Options,
                                       cancellation: () throws -> Void) throws -> [AdditionalTime] {
        let critical = -Statistics.normalQuantile((1 - options.confidence) / (options.confidenceSide == .twoSided ? 2 : 1))
        var result: [AdditionalTime] = []
        var limit = 0
        var greenwood = [0.0]
        for row in rows {
            let exposure = Double(row.atRisk) - Double(row.withdrawn) / 2
            let increment = Double(row.failures) < exposure ? Double(row.failures) / exposure / (exposure - Double(row.failures)) : 0
            greenwood.append(greenwood.last! + increment)
        }
        for (i, row) in rows.enumerated() where row.end != nil && row.failures > 0 {
            try cancellation()
            let initial = i == 0 ? 1 : rows[i - 1].survival
            let target = initial / 2
            limit = max(i, limit)
            while limit < rows.count, rows[limit].end != nil, rows[limit].survival > target { limit += 1 }
            guard initial > 0, limit < rows.count, let end = rows[limit].end else { break }
            let step = rows[limit]
            let before = limit == 0 ? 1 : rows[limit - 1].survival
            let exposure = Double(step.atRisk) - Double(step.withdrawn) / 2
            let q = Double(step.failures) / exposure
            guard q > 0, before > 0 else { continue }
            let frac = (1 - target / before) / q, width = end - step.start
            let elapsed = step.start - row.start + width * frac
            let partialFailures = Double(step.failures) * frac
            let remaining = exposure - partialFailures
            guard remaining > 0 else { continue }
            let relativeVariance = greenwood[limit] - greenwood[i] + partialFailures / exposure / remaining
            let se = width * target / before / q * sqrt(max(0, relativeVariance))
            let lower = elapsed - critical * se, upper = elapsed + critical * se
            guard elapsed.isFinite else { continue }
            let estimate = Analysis.Estimate(value: elapsed, standardError: se.isFinite ? se : nil,
                lower: options.confidenceSide != .upper && lower.isFinite ? lower : nil,
                upper: options.confidenceSide != .lower && upper.isFinite ? upper : nil)
            result.append(.init(start: row.start, survival: initial, medianRemaining: estimate))
        }
        return result
    }
}
