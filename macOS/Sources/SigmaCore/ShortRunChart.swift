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
        let data = try measurement.sampleNumbers.map { value -> Double? in
            guard let value else { return nil }
            guard value.isFinite, pooling != .relative || value > 0 else {
                throw SigmaError.invalid("Для логарифмирования нужны положительные измерения.")
            }
            return pooling == .relative ? log(value) : value
        }
        let runs = try ControlCharts.stageRanges(data, column: part, starts: nil, cancellation: cancellation)
        var samplesByPart = [Cell: [Double]](), rangesByGroup = [Int: [Double]]()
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
            rangesByGroup[key, default: []] += try NormalCapabilityDispersion.movingRanges(segment, span: span, cancellation: cancellation).compactMap { $0 }
        }
        let means = try samplesByPart.mapValues(Statistics.center)
        let constants = NormalCapabilityDispersion.rangeConstants(span)
        let d2 = span == 2 ? 2 / sqrt(Double.pi) : constants.d2
        let d3 = span == 2 ? sqrt(2 - 4 / Double.pi) : constants.d3
        let rangeCenter = median ? NormalCapabilityDispersion.medianConstant(span) : d2
        let sigmas = try rangesByGroup.mapValues { ranges in
            guard !ranges.isEmpty else { throw SigmaError.invalid("Недостаточно последовательных измерений для оценки σ.") }
            let typical: Double
            if median {
                let sorted = ranges.sorted()
                typical = sorted[(sorted.count - 1) / 2] / 2 + sorted[sorted.count / 2] / 2
            } else { typical = try Statistics.center(ranges) }
            let sigma = typical / rangeCenter
            guard sigma > 0, sigma.isFinite else { throw SigmaError.invalid("Для расчёта Z нужна положительная оценка σ.") }
            return sigma
        }
        let mrSD = d3 * (rangeCenter / d2)
        let zLimits = ControlLimits(lower: -3, center: 0, upper: 3)
        let mrLimits = ControlLimits(lower: max(0, rangeCenter - 3 * mrSD), center: rangeCenter, upper: rangeCenter + 3 * mrSD)
        var all = [[ControlChartPoint](), [ControlChartPoint]()]
        for (i, run) in runs.enumerated() {
            let mu = means[parts[i]]!, sigma = sigmas[groups[i]]!
            let z = try data[run.range].map { x -> Double? in
                guard let x else { return nil }
                let v = (x - mu) / sigma
                guard v.isFinite else { throw Statistics.rangeError }
                return v
            }
            let mr = try NormalCapabilityDispersion.movingRanges(z, span: span, cancellation: cancellation)
            for (j, kind) in [ControlChartKind.individuals, .movingRange].enumerated() {
                let samples = (j == 0 ? z : mr).map { v in
                    ControlCharts.Sample(value: v, size: v == nil ? 0 : (j == 0 ? 1 : span),
                                         limits: j == 0 ? zLimits : mrLimits, sd: j == 0 ? 1 : mrSD)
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
