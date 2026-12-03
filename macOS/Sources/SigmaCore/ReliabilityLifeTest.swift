import Foundation

public enum ReliabilityLifeTest {
    public static let title = "Анализ времени до отказа"
    public static let intervalTitle = "Анализ времени до отказа с интервальным цензурированием"
    public static let defaultPercentiles: [Double] = (1...10).map { Double($0) }
        + [20, 30, 40, 50, 60, 70, 80] + (90...99).map { Double($0) }
    public typealias Analysis = ReliabilityDistributionID
    public typealias Overview = ReliabilityDistributionOverview

    public enum Table: String, CaseIterable, Codable, Sendable {
        case method = "TMETHOD", censoring = "TCENSOR", characteristics = "TCDISTRIBUTION"
        case probability = "TPROBABILITY", parameters = "TPARAMETER", goodness = "TGOODNESS", percentiles = "TPERCENTILE"
        case actuarial = "TACTUARIAL", hazard = "THAZARD", turnbull = "TTURNBULL", additionalTimes = "TATIMES"
        case logRank = "TLRANK", logRankCovariance = "TVCLRANK"
        case wilcoxon = "TWILCOXON", wilcoxonCovariance = "TVCWILCOXON", comparison = "TCHISQTESTS"
    }

    public enum Plot: String, CaseIterable, Codable, Sendable {
        case probability = "PPLOT", survival = "SPLOT", failure = "CFPLOT", hazard = "HPLOT"
    }

    public struct Probability: Codable, Equatable, Sendable {
        public let time: Double
        public let survival: Analysis.Estimate?
        public let atRisk: Int?
        public let failures: Int?

        public var failure: Analysis.Estimate? {
            survival.map { .init(value: 1 - $0.value, standardError: $0.standardError,
                                 lower: $0.upper.map { 1 - $0 }, upper: $0.lower.map { 1 - $0 }) }
        }
    }

    public struct Characteristics: Codable, Equatable, Sendable {
        public let mean: Analysis.Estimate?
        public let firstQuartile: Double?
        public let median: Double?
        public let thirdQuartile: Double?
        public internal(set) var actuarialMedian: Analysis.Estimate? = nil
    }

    public struct AdditionalTime: Codable, Equatable, Sendable {
        public let start: Double
        public let survival: Double
        public let medianRemaining: Analysis.Estimate
    }

    public struct Comparison: Codable, Equatable, Sendable {
        public let observed: [Double]
        public let expected: [Double]
        public let covariance: [[Double]]
        public let statistic: Double
        public let degreesOfFreedom: Int
        public let p: Double

        func valid(for count: Int) -> Bool {
            guard degreesOfFreedom > 0, degreesOfFreedom < count, statistic.isFinite, statistic >= 0,
                  (0...1).contains(p), observed.count == count, expected.count == count, covariance.count == count else {
                return false
            }
            return observed.allSatisfy { $0.isFinite && $0 >= 0 }
                && expected.allSatisfy { $0.isFinite && $0 >= 0 }
                && covariance.allSatisfy { row in row.count == count && row.allSatisfy(\.isFinite) }
        }
    }

    public struct Result: Codable, Equatable, Sendable {
        public let overview: Overview.Result
        public let times: [Double]
        public let failureProbability: Bool
        public let tables: Set<Table>
        public let plots: Set<Plot>
        public let probabilities: [[Probability]]
        public internal(set) var characteristics: [Characteristics]
        public let logRank: Comparison?
        public let wilcoxon: Comparison?
        public internal(set) var systemPercentiles: [[Analysis.Estimate?]]? = nil
        public internal(set) var showComponents: Bool? = nil
        public internal(set) var additionalTimes: [[AdditionalTime]]? = nil

        public var reportTitle: String { overview.samples.first?.intervalCounts == nil ? title : intervalTitle }

        public func report(in sheet: Worksheet) -> AnalysisRun {
            AnalysisRun(title: reportTitle, worksheet: sheet.name, worksheetID: sheet.id, worksheetRevision: sheet.dataRevision,
                        inputs: overview.inputs, metrics: [], reliabilityLifeTest: self)
        }

        func validate() throws {
            try overview.validate()
            let count = overview.samples.count
            guard probabilities.count == count, characteristics.count == count,
                  times.allSatisfy(\.isFinite),
                  systemPercentiles.map({ lists in
                      lists.count == count && lists.allSatisfy { list in
                          list.count == overview.options.percentiles.count && list.allSatisfy { $0?.valid ?? true }
                      }
                  }) ?? true,
                  additionalTimes.map({ lists in
                      lists.count == count && lists.allSatisfy { list in
                          list.allSatisfy { $0.start.isFinite && (0...1).contains($0.survival) && $0.medianRemaining.valid }
                      }
                  }) ?? true,
                  probabilities.allSatisfy({ rows in
                      (times.isEmpty || rows.map(\.time) == times) && rows.allSatisfy { row in
                          row.time.isFinite && (row.atRisk.map { $0 >= 0 } ?? true)
                          && (row.failures.map { $0 >= 0 && $0 <= (row.atRisk ?? 0) } ?? true)
                          && (row.survival.map { estimate in
                              estimate.valid && [estimate.value, estimate.lower, estimate.upper].compactMap { $0 }
                                  .allSatisfy { (0...1).contains($0) }
                          } ?? true)
                      }
                  }), characteristics.allSatisfy({ values in
                      (values.mean?.valid ?? true) && (values.actuarialMedian?.valid ?? true) && [values.firstQuartile, values.median, values.thirdQuartile]
                          .compactMap { $0 }.allSatisfy(\.isFinite)
                  }), logRank?.valid(for: count) ?? true, wilcoxon?.valid(for: count) ?? true else { throw SigmaError.invalid("Повреждён отчёт анализа времени до отказа.") }
        }
    }

    public static func run(_ inputs: [Analysis.Input], by group: Column? = nil, mode: Overview.Mode = .parametric(.weibull),
                           options: Analysis.Options = .init(), times: [Double] = [], failureProbability: Bool = false,
                           tables: Set<Table>? = nil, plots: Set<Plot>? = nil, showCensored: Bool = false,
                           failureModes: FailureModes = .init(), cancellation: () throws -> Void = {}) throws -> Result {
        let (names, data) = try Analysis.prepare(inputs, by: group, cancellation: cancellation)
        if inputs.contains(where: { $0.failureMode != nil }) {
            guard inputs.allSatisfy({ $0.failureMode != nil }) else { throw badFailureModes }
            if case .parametric = mode { throw badFailureModes }
            let selected = try failureModes.selection(in: Set(data.flatMap { $0.records.compactMap { $0.failure ? $0.cause : nil } }))
            var prepared: [Analysis.PreparedSample] = []
            var budget = WorkbookReading.maxCells
            for sample in data {
                let labels = Set(sample.records.compactMap(\.cause)).intersection(selected).sorted(by: Cell.levelPrecedes)
                guard !labels.isEmpty else { throw badFailureModes }
                let slices: [Set<Cell>] = [selected] + (failureModes.showComponents ? labels.map { [$0] } : [])
                guard sample.records.count <= budget / slices.count else { throw Statistics.rangeError }
                budget -= sample.records.count * slices.count
                for (index, causes) in slices.enumerated() {
                    try cancellation()
                    let records = sample.records.map { record -> Analysis.Record in
                        let selected = record.failure && (record.cause.map(causes.contains) ?? false)
                        return .init(time: record.time, weight: record.weight, failure: selected)
                    }
                    let failures = records.reduce(0) { $0 + ($1.failure ? $1.weight : 0) }
                    let label = index == 0 ? sample.name : sample.name + " · " + labels[index - 1].text
                    prepared.append(.init(name: label, records: records, missing: sample.missing,
                                          failures: failures, censored: sample.failures + sample.censored - failures))
                }
            }
            try validateSize(prepared.count, times: times, options: options)
            let overview = try Overview.runPrepared(prepared, names: names, mode: mode, options: options,
                                                    showCensored: showCensored, times: times, cancellation: cancellation)
            let defaults = defaultOutput(mode, multiple: data.count > 1, failureProbability: failureProbability)
            return try makeResult(overview, times: times, failureProbability: failureProbability,
                                  tables: tables ?? defaults.0, plots: plots ?? defaults.1, cancellation: cancellation)
        }
        try validateSize(data.count, times: times, options: options)
        let overview = try Overview.runPrepared(data, names: names, mode: mode, options: options,
                                                showCensored: showCensored, times: times, cancellation: cancellation)
        let defaults = defaultOutput(mode, multiple: data.count > 1, failureProbability: failureProbability)
        let visibleTables = tables ?? defaults.0, visiblePlots = plots ?? defaults.1
        let comparisons: Set<Table> = [.logRank, .logRankCovariance, .wilcoxon, .wilcoxonCovariance, .comparison]
        var logRank: Comparison?, wilcoxon: Comparison?
        if data.count > 1, !visibleTables.isDisjoint(with: comparisons) {
            (logRank, wilcoxon) = try compare(data, cancellation: cancellation)
        }
        return try makeResult(overview, times: times, failureProbability: failureProbability, tables: visibleTables,
                              plots: visiblePlots, logRank: logRank, wilcoxon: wilcoxon, cancellation: cancellation)
    }

    static func validateSize(_ count: Int, times: [Double], options: Analysis.Options) throws {
        guard count > 0, times.allSatisfy(\.isFinite), times.count <= WorkbookReading.maxCells / count,
              options.percentiles.count <= WorkbookReading.maxCells / count else {
            throw SigmaError.invalid("Проверьте список времён и процентилей.")
        }
    }

    static func makeResult(_ overview: Overview.Result, times: [Double], failureProbability: Bool,
                           tables: Set<Table>, plots: Set<Plot>, logRank: Comparison? = nil, wilcoxon: Comparison? = nil,
                           cancellation: () throws -> Void) throws -> Result {
        let mode = overview.mode
        let samples = overview.samples
        let rows = try samples.map { sample -> [Probability] in
            try cancellation()
            if case .parametric = mode {
                let estimate = sample.fit?.candidates.first?.inference?.probabilities
                return times.enumerated().map { i, time in
                    Probability(time: time, survival: estimate?[i], atRisk: nil, failures: nil)
                }
            }
            if let table = sample.turnbullTable {
                let steps = table.compactMap { row -> (Double, Analysis.Estimate)? in
                    guard let time = row.end else { return nil }
                    return (time, .init(value: row.survival, standardError: row.standardError, lower: row.lower, upper: row.upper))
                }
                if times.isEmpty {
                    return steps.map { Probability(time: $0.0, survival: $0.1, atRisk: nil, failures: nil) }
                }
                let initial = Analysis.Estimate(value: 1, standardError: 0,
                    lower: overview.options.confidenceSide == .upper ? nil : 1,
                    upper: overview.options.confidenceSide == .lower ? nil : 1)
                return try times.map { time in
                    try cancellation()
                    var low = 0, high = steps.count
                    while low < high {
                        let mid = low + (high - low) / 2
                        if steps[mid].0 <= time { low = mid + 1 } else { high = mid }
                    }
                    let estimate: Analysis.Estimate? = time <= sample.range.upperBound
                        ? (low > 0 ? steps[low - 1].1 : initial) : nil
                    return Probability(time: time, survival: estimate, atRisk: nil, failures: nil)
                }
            }
            let steps = sample.riskTable.filter { $0.end != nil }
            func probability(at time: Double, _ row: Overview.RiskRow?, lookup: Bool = false) -> Probability {
                let lower = row == nil ? 1 : row?.lower
                let upper = row == nil ? 1 : row?.upper
                let estimate = Analysis.Estimate(value: row?.survival ?? 1, standardError: row?.standardError ?? 0,
                    lower: overview.options.confidenceSide == .upper ? nil : lower,
                    upper: overview.options.confidenceSide == .lower ? nil : upper)
                let remaining = row.map { $0.atRisk - $0.failures - $0.withdrawn } ?? (sample.failures + sample.censored)
                let exact = row?.end == time
                return Probability(time: time, survival: estimate, atRisk: lookup && !exact ? remaining : row?.atRisk,
                                   failures: lookup && !exact ? 0 : row?.failures)
            }
            if times.isEmpty { return steps.compactMap { row in row.end.map { probability(at: $0, row) } } }
            return try times.map { time in
                try cancellation()
                var low = 0, high = steps.count
                while low < high {
                    let middle = low + (high - low) / 2
                    if let end = steps[middle].end, end <= time { low = middle + 1 }
                    else { high = middle }
                }
                return probability(at: time, low > 0 ? steps[low - 1] : nil, lookup: true)
            }
        }
        let summaries = samples.map { sample in
            characteristics(sample, mode: mode, options: overview.options)
        }
        return Result(overview: overview, times: times, failureProbability: failureProbability, tables: tables,
                      plots: plots, probabilities: rows, characteristics: summaries, logRank: logRank, wilcoxon: wilcoxon)
    }

    static func defaultOutput(_ mode: Overview.Mode, multiple: Bool, failureProbability: Bool) -> (Set<Table>, Set<Plot>) {
        let probability: Plot = failureProbability ? .failure : .survival
        switch mode {
        case .parametric:
            return ([.method, .censoring, .characteristics, .parameters, .goodness, .percentiles, .probability],
                    [.probability, probability])
        case .turnbull:
            return ([.method, .censoring, .probability, .turnbull], [probability])
        case .kaplanMeier:
            let tables: Set<Table> = [.method, .censoring, .characteristics, .probability]
            return (multiple ? tables.union([.comparison]) : tables, [probability, .hazard])
        case .intervalActuarial:
            return ([.method, .censoring, .characteristics, .probability, .actuarial, .hazard], [probability, .hazard])
        case .actuarial:
            let tables: Set<Table> = [.method, .censoring, .characteristics, .probability, .actuarial, .hazard]
            return (multiple ? tables.union([.comparison]) : tables, [probability, .hazard])
        }
    }

    private static func characteristics(_ sample: Overview.Sample, mode: Overview.Mode,
                                        options: Analysis.Options) -> Characteristics {
        var mean: Analysis.Estimate?
        let quartiles = [25.0, 50, 75].map { percentile -> Double? in
            if case .parametric = mode {
                return sample.quantile(percentile / 100)
            }
            let target = 1 - percentile / 100
            var last = 1.0
            for row in sample.riskTable {
                guard let end = row.end else { break }
                if row.survival <= target {
                    let actuarial = if case .actuarial = mode { true } else { mode == .intervalActuarial }
                    if actuarial, last > row.survival {
                        return row.start + (end - row.start) * (last - target) / (last - row.survival)
                    }
                    return end
                }
                last = row.survival
            }
            return nil
        }
        if case .parametric = mode { mean = sample.fit?.candidates.first?.meanTime }
        if case .kaplanMeier = mode, sample.failures > 0, sample.range.lowerBound >= 0 {
            var area = 0.0, previousTime = 0.0, previousSurvival = 1.0
            var terms: [(Double, Double)] = []
            for row in sample.riskTable {
                area += (row.start - previousTime) * previousSurvival
                if row.failures > 0, row.atRisk > row.failures {
                    let increment = Double(row.failures) / Double(row.atRisk) / Double(row.atRisk - row.failures)
                    terms.append((area, increment))
                }
                previousTime = row.start
                previousSurvival = row.survival
            }
            let df = Double(sample.failures)
            let variance = terms.reduce(0.0) { $0 + pow(area - $1.0, 2) * $1.1 } * (df + 1) / df
            if area.isFinite, variance.isFinite {
                let se = sqrt(variance)
                let critical = -Statistics.normalQuantile((1 - options.confidence) / (options.confidenceSide == .twoSided ? 2 : 1))
                let lower = area - critical * se, upper = area + critical * se
                mean = .init(value: area, standardError: se,
                             lower: options.confidenceSide != .upper && lower.isFinite ? lower : nil,
                             upper: options.confidenceSide != .lower && upper.isFinite ? upper : nil)
            }
        }
        return Characteristics(mean: mean, firstQuartile: quartiles[0], median: quartiles[1], thirdQuartile: quartiles[2])
    }

    private struct Scores {
        var observed: [Double]
        var expected: [Double]
        var covariance: MixedMatrix

        init(count: Int) {
            observed = Array(repeating: 0, count: count)
            expected = observed
            covariance = MixedMatrix(rows: count, columns: count)
        }

        mutating func add(events: [Int], totalEvents: Int, risk: [Int], totalRisk: Int, weight: Double) {
            let n = Double(totalRisk), d = Double(totalEvents)
            let factor = n > 1 ? weight * weight * d * (n - d) / (n - 1) : 0
            let active = risk.indices.filter { risk[$0] > 0 }
            for (i, row) in active.enumerated() {
                let fraction = Double(risk[row]) / n
                observed[row] += weight * Double(events[row])
                expected[row] += weight * d * fraction
                covariance[row, row] += factor * fraction * (1 - fraction)
                for column in active.prefix(i) {
                    covariance[row, column] -= factor * fraction * Double(risk[column]) / n
                }
            }
        }

        func result() throws -> Comparison? {
            guard let eigen = covariance.spectralDecomposition(), let maximum = eigen.values.last, maximum > 0 else {
                return nil
            }
            let difference = zip(observed, expected).map { $0 - $1 }
            var statistic = 0.0, df = 0
            for index in eigen.values.indices where eigen.values[index] > maximum * 1e-12 {
                let projection = difference.indices.reduce(0.0) { $0 + difference[$1] * eigen.vectors[$1, index] }
                statistic += projection * projection / eigen.values[index]
                df += 1
            }
            guard df > 0, statistic.isFinite else { return nil }
            let matrix = difference.indices.map { i in difference.indices.map { j in covariance[max(i, j), min(i, j)] } }
            return Comparison(observed: observed, expected: expected, covariance: matrix, statistic: statistic,
                              degreesOfFreedom: df, p: try ChiSquare.survival(statistic, df: df))
        }
    }

    private static func compare(_ samples: [Analysis.PreparedSample], cancellation: () throws -> Void)
        throws -> (Comparison?, Comparison?) {
        let count = samples.count
        guard count <= 50 else { throw SigmaError.invalid("Для сравнения кривых выберите до 50 выборок.") }
        var rank = Scores(count: count), wilcoxon = Scores(count: count)
        var risk = samples.map { $0.failures + $0.censored }, totalRisk = risk.reduce(0, +)
        var offsets = Array(repeating: 0, count: count)
        var next = samples.map { $0.records[0].time }
        while let time = next.min(), time.isFinite {
            try cancellation()
            var events = Array(repeating: 0, count: count), removed = events
            for i in next.indices where next[i] == time {
                let records = samples[i].records
                while offsets[i] < records.count, records[offsets[i]].time == time {
                    let row = records[offsets[i]]
                    if row.failure { events[i] += row.weight }
                    removed[i] += row.weight
                    offsets[i] += 1
                }
                next[i] = offsets[i] < records.count ? records[offsets[i]].time : .infinity
            }
            let failures = events.reduce(0, +)
            if failures > 0 {
                rank.add(events: events, totalEvents: failures, risk: risk, totalRisk: totalRisk, weight: 1)
                wilcoxon.add(events: events, totalEvents: failures, risk: risk, totalRisk: totalRisk, weight: Double(totalRisk))
            }
            for i in risk.indices { risk[i] -= removed[i]; totalRisk -= removed[i] }
        }
        return try (rank.result(), wilcoxon.result())
    }
}
