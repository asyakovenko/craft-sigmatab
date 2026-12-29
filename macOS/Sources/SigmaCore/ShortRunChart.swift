import Foundation

public enum ShortRunChart {
    public static let title = "Карта Z-MR"
    public enum Pooling: String, CaseIterable, Sendable {
        case runs = "SEPARATE", parts = "POOLED", common = "EQUAL", relative = "PROP"
    }

    static func report(measurement: Column, part: Column, pooling: Pooling, median: Bool, span: Int,
                       tests: [Int], sheet: Worksheet, command: String, cancellation: () throws -> Void) throws -> AnalysisRun {
        guard measurement.kind == .numeric, [.text, .numeric].contains(part.kind),
              measurement.dataRowCount == part.dataRowCount, (2...99).contains(span) else {
            throw SigmaError.invalid("Для Z-MR выберите измерения и идентификаторы одинаковой длины и окно от 2 до 99.")
        }
        let data = measurement.sampleNumbers
        for case let value? in data {
            guard value.isFinite, pooling != .relative || value > 0 else {
                throw SigmaError.invalid("Для логарифмирования нужны положительные измерения.")
            }
        }
        // In PROP use log(high/low) directly. Separate logs can round to
        // the same value, even after shifting by a common part reference.
        func difference(_ high: Double, _ low: Double) -> Double {
            guard pooling == .relative else { return high - low }
            if high < low { return -difference(low, high) }
            let change = (high - low) / low
            if change <= 0.5 { return log1p(change) }
            let ratio = high / low
            if ratio.isFinite { return log(ratio) }
            return Double(high.exponent - low.exponent) * log(2) + log(high.significand / low.significand)
        }
        typealias Reading = (value: Double, high: Double, low: Double)
        func offset(_ x: Reading, from pivot: Reading) -> Double {
            guard pooling == .relative else { return x.value }
            return TwoSampleEquivalence.Sample.logRatio(x.high, x.low, divisor: pivot.high, factor: pivot.low)
        }
        var rangesByRun = [[Reading?]]()
        let runs = try ControlCharts.stageRanges(data, column: part, starts: nil, cancellation: cancellation)
        var samplesByPart = [Cell: [Double]](), rangesByGroup = [Int: [Reading]]()
        var partIDs = [Cell: Int](), groups = [Int](), parts = [Cell]()
        for (index, run) in runs.enumerated() {
            try cancellation()
            guard let partID = run.range.lazy.map({ part.values[$0] }).first(where: { $0 != .missing && $0 != .text("") }) else {
                throw SigmaError.invalid("В серии отсутствует идентификатор детали.")
            }
            if partIDs[partID] == nil { partIDs[partID] = partIDs.count }
            let key: Int
            switch pooling {
            case .runs: key = index
            case .parts: key = partIDs[partID]!
            case .common, .relative: key = 0
            }
            parts.append(partID)
            groups.append(key)
            let segment = Array(data[run.range])
            samplesByPart[partID, default: []] += segment.compactMap { $0 }
            let ranges = try NormalCapabilityDispersion.movingRanges(segment, span: span, difference: { high, low in
                (value: difference(high, low), high: high, low: low)
            }, cancellation: cancellation)
            rangesByRun.append(ranges)
            rangesByGroup[key, default: []] += ranges.compactMap { $0 }
        }
        let means = try samplesByPart.mapValues { sample in
            // Use one origin for the part, including all its repeated runs.
            var origin = 0.0
            if pooling == .relative {
                let center = try Statistics.center(sample.map { log($0) })
                origin = sample.min { abs(log($0) - center) < abs(log($1) - center) } ?? 1
            }
            let values = pooling == .relative ? sample.map { difference($0, origin) } : sample
            return (origin, try Statistics.sampleCenter(values))
        }
        let constants = NormalCapabilityDispersion.rangeConstants(span)
        let d2 = span == 2 ? 2 / sqrt(Double.pi) : constants.d2
        let d3 = span == 2 ? sqrt(2 - 4 / Double.pi) : constants.d3
        let rangeCenter = median ? NormalCapabilityDispersion.medianConstant(span) : d2
        let estimates = try rangesByGroup.mapValues { ranges in
            guard !ranges.isEmpty else { throw SigmaError.invalid("Недостаточно последовательных измерений для оценки σ.") }
            let selected: [Reading]
            if median {
                let sorted = ranges.sorted { a, b in
                    pooling == .relative ? offset(a, from: b) < 0 : a.value < b.value
                }
                selected = [sorted[(sorted.count - 1) / 2], sorted[sorted.count / 2]]
            } else { selected = ranges }
            let typical = try Statistics.center(selected.map(\.value))
            // Center log ratios around an observed pair before rounding. This
            // keeps adjacent ratios distinct even when their logs coincide.
            let pivot = selected.min { abs($0.value - typical) < abs($1.value - typical) }!
            let offsets = selected.map { offset($0, from: pivot) }
            let center = try Statistics.center(offsets)
            let sigma = typical / rangeCenter
            guard sigma > 0, sigma.isFinite else { throw SigmaError.invalid("Для расчёта Z нужна положительная оценка σ.") }
            return (sigma: sigma, pivot: pivot, center: center, residual: Statistics.MeanResidual(offsets, mean: center))
        }
        let mrSD = d3 * (rangeCenter / d2)
        let zLimits = ControlLimits(lower: -3, center: 0, upper: 3)
        let mrLimits = ControlLimits(lower: max(0, rangeCenter - 3 * mrSD), center: rangeCenter, upper: rangeCenter + 3 * mrSD)
        var all = [[ControlChartPoint](), [ControlChartPoint]()]
        for (i, run) in runs.enumerated() {
            let (origin, mu) = means[parts[i]]!, estimate = estimates[groups[i]]!
            let sigma = estimate.sigma
            let z = try data[run.range].map { x -> Double? in
                guard let x else { return nil }
                let v = ((difference(x, origin) - mu.mean) - mu.residual) / sigma
                guard v.isFinite else { throw Statistics.rangeError }
                return v
            }
            // Subtracting already standardized points can lose a small range.
            let offsets = rangesByRun[i].map { $0.map { offset($0, from: estimate.pivot) } }
            let mr: [Double?] = try rangesByRun[i].enumerated().map { index, range in
                if index.isMultiple(of: 1024) { try cancellation() }
                guard let range else { return nil }
                if offsets[index] == estimate.center && estimate.residual.leading == 0 { return rangeCenter }
                let value = range.value / sigma
                guard value.isFinite else { throw Statistics.rangeError }
                return value
            }
            // Rules 2–4 use the original order, even when two values round to
            // the same plotted coordinate or the pooled center is far away.
            func sign(_ x: Double) -> Int8 { x > 0 ? 1 : (x < 0 ? -1 : 0) }
            let checkDirection = tests.contains(3) || tests.contains(4)
            for (j, kind) in [ControlChartKind.individuals, .movingRange].enumerated() {
                let samples = (j == 0 ? z : mr).enumerated().map { k, v in
                    var sample = ControlCharts.Sample(value: v, size: v == nil ? 0 : (j == 0 ? 1 : span),
                                                       limits: j == 0 ? zLimits : mrLimits, sd: j == 0 ? 1 : mrSD)
                    if j == 1, let x = offsets[k] {
                        sample.sideOfCenter = sign(x == estimate.center ? -estimate.residual.leading : x - estimate.center)
                    }
                    if checkDirection && k > 0 {
                        let row = run.range.lowerBound + k
                        if j == 0, let a = data[row-1], let b = data[row] {
                            sample.directionFromPrevious = sign(b - a)
                        } else if j == 1, let a = rangesByRun[i][k-1], let b = rangesByRun[i][k] {
                            sample.directionFromPrevious = sign(pooling == .relative ? offset(b, from: a) : b.value - a.value)
                        }
                    }
                    return sample
                }
                let points = ControlCharts.series(kind, samples, tests: tests).points
                all[j] += points.map { p in
                    .init(index: run.range.lowerBound + p.index, label: nil, size: p.size, exposure: nil,
                          value: p.value, limits: p.limits, tests: p.tests, benneyan: nil, stage: run.label, startsStage: p.index == 1)
                }
            }
        }
        let charts = zip([ControlChartKind.individuals, .movingRange], all).map { ControlChartSeries(kind: $0, points: $1, unit: nil) }
        var report = AnalysisRun(title: title + " · " + measurement.name, worksheet: sheet.name, worksheetID: sheet.id,
                                 worksheetRevision: sheet.dataRevision, inputs: [measurement.name,part.name],
                                 parameters: [pooling.rawValue, median ? "MMR" : "AMR", "Окно " + String(span)],
                                 metrics: [], controlCharts: charts)
        report.minitabTables = charts.map(ControlChartTables.table)
        report.minitabCommandLines = command.components(separatedBy: .newlines)
        report.minitabSourceColumns = [measurement.id,part.id]
        return report
    }
}
