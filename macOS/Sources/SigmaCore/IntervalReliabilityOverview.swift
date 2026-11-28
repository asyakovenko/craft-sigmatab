import Foundation

extension ReliabilityDistributionOverview {
    public static func runIntervals(_ inputs: [IntervalReliability.Input], by group: Column? = nil,
                                    mode: Mode = .parametric(.weibull), options supplied: Analysis.Options = .init(),
                                    cancellation: () throws -> Void = {}) throws -> Result {
        guard inputs.allSatisfy({ $0.failureMode == nil }) else {
            throw SigmaError.invalid("Для нескольких причин отказа используйте анализ времени до отказа.")
        }
        let (names, prepared) = try IntervalReliability.prepare(inputs, by: group, cancellation: cancellation)
        return try runIntervalsPrepared(prepared, names: names, mode: mode, options: supplied, times: nil, cancellation: cancellation)
    }

    static func runIntervalsPrepared(_ prepared: [IntervalReliability.Prepared], names: [String], mode: Mode,
                                     options supplied: Analysis.Options, times: [Double]?,
                                     cancellation: () throws -> Void) throws -> Result {
        var options = supplied
        if case .parametric(let model) = mode { options.models = [model] }
        guard options.valid else { throw SigmaError.invalid("Проверьте распределение, уровень доверия и границы оси.") }
        let critical = -Statistics.normalQuantile((1 - options.confidence) / (options.confidenceSide == .twoSided ? 2 : 1))
        let samples = try prepared.map { sample -> Sample in
            try cancellation()
            var low = Double.infinity, high = -Double.infinity
            for row in sample.rows {
                if row.lower.isFinite { low = min(low, row.lower); high = max(high, row.lower) }
                if row.upper.isFinite { low = min(low, row.upper); high = max(high, row.upper) }
            }
            guard low.isFinite, high.isFinite, low <= high else { throw Statistics.rangeError }
            let counts = sample.counts
            let failures = counts.exact + counts.left + counts.interval
            let range = low...high
            let fit: Analysis.Sample?, curve: [Reading], risk: [RiskRow], turnbull: [TurnbullRow]?
            switch mode {
            case .parametric:
                fit = try IntervalReliability.fit(sample, options: options, times: times, cancellation: cancellation)
                curve = try readings(fit?.candidates.first.flatMap(FittedCurve.init), observed: range, options: options)
                risk = []; turnbull = nil
            case .turnbull:
                fit = nil; curve = []; risk = []
                let masses = try IntervalReliability.turnbull(sample.rows, uncertainty: true, cancellation: cancellation)
                var survival = 1.0
                turnbull = masses.map { mass in
                    let probability = min(1, max(0, mass.probability))
                    survival = max(0, survival - probability)
                    let standardError = mass.upper.isFinite ? mass.survivalError : nil
                    return TurnbullRow(start: mass.lower.isFinite ? mass.lower : nil, end: mass.upper.isFinite ? mass.upper : nil,
                                       probability: probability, probabilityError: mass.upper.isFinite ? mass.standardError : nil,
                                       survival: survival, standardError: standardError,
                                       lower: options.confidenceSide == .upper ? nil : standardError.map { max(0, survival - critical * $0) },
                                       upper: options.confidenceSide == .lower ? nil : standardError.map { min(1, survival + critical * $0) })
                }
            case .intervalActuarial:
                fit = nil; curve = []; turnbull = nil
                risk = try intervalLifeTable(sample, critical: critical, side: options.confidenceSide, cancellation: cancellation)
            case .kaplanMeier, .actuarial:
                throw SigmaError.invalid("Для интервальных данных выберите распределение, Тёрнбулла или таблицу дожития.")
            }
            return Sample(name: sample.name, failures: failures, censored: counts.right, missing: sample.missing, range: range,
                          fit: fit, curve: curve, riskTable: risk, censoredPoints: nil, intervalCounts: counts, turnbullTable: turnbull)
        }
        return Result(mode: mode, inputs: names, options: options, samples: samples)
    }

    private static func intervalLifeTable(_ sample: IntervalReliability.Prepared, critical: Double,
                                          side: Analysis.ConfidenceSide, cancellation: () throws -> Void) throws -> [RiskRow] {
        let invalid = SigmaError.invalid("Для таблицы дожития нужны неперекрывающиеся неотрицательные интервалы. Для перекрывающихся интервалов выберите метод Тёрнбулла.")
        var intervals: [(start: Double, end: Double)] = []
        var edges: Set<Double> = [0]
        for row in sample.rows {
            try cancellation()
            guard row.lower == -.infinity || row.lower >= 0, row.upper >= 0 else { throw invalid }
            guard !row.exact, row.upper.isFinite else { continue }
            let lower = row.lower.isFinite ? row.lower : 0
            guard lower < row.upper else { throw invalid }
            if let last = intervals.last, last.end == row.upper, last.start == lower { continue }
            guard (intervals.last?.end ?? 0) <= lower else { throw invalid }
            intervals.append((lower, row.upper))
            edges.insert(lower)
            edges.insert(row.upper)
        }
        let exact = sample.rows.filter(\.exact)
        var intervalIndex = 0
        for row in exact {
            try cancellation()
            while intervalIndex < intervals.count, intervals[intervalIndex].end < row.upper { intervalIndex += 1 }
            if intervalIndex == intervals.count || intervals[intervalIndex].start > row.upper {
                edges.insert(row.upper)
            }
        }
        if edges.count == 1, let finalCensor = sample.rows.lazy.filter({ $0.upper == .infinity }).map(\.lower).max() {
            edges.insert(finalCensor)
        }
        let boundaries = edges.sorted()
        var counts = Array(repeating: (events: 0, censorings: 0), count: boundaries.count)
        func edge(_ value: Double, includingEqual: Bool) -> Int {
            var low = 0, high = boundaries.count
            while low < high {
                let middle = low + (high - low) / 2
                if boundaries[middle] < value || (includingEqual && boundaries[middle] == value) { low = middle + 1 }
                else { high = middle }
            }
            return max(0, low - 1)
        }
        for row in sample.rows {
            try cancellation()
            if row.upper.isFinite {
                counts[edge(row.upper, includingEqual: false)].events += row.frequency
            } else {
                counts[edge(row.lower, includingEqual: true)].censorings += row.frequency
            }
        }
        let total = sample.counts.exact + sample.counts.right + sample.counts.left + sample.counts.interval
        var state = Survival(remaining: total, critical: critical, side: side)
        var result: [RiskRow] = []
        for i in boundaries.indices {
            try cancellation()
            guard state.remaining > 0 else { break }
            let end = boundaries.indices.contains(i + 1) ? boundaries[i + 1] : nil
            result.append(state.lifeInterval(start: boundaries[i], end: end, failures: counts[i].events,
                                             withdrawals: counts[i].censorings))
        }
        return result
    }
}
