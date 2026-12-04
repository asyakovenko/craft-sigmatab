import Foundation

public enum AssistantCapabilityComparison {
    public static let title = "Сравнение пригодности до и после"
    private static let stages = ["До", "После"]

    public struct Measurements: Sendable {
        let columns: [Column]
        let grouping: NormalCapability.Grouping
        let boxCox: Bool

        public init(_ columns: [Column], grouping: NormalCapability.Grouping, boxCox: Bool = false) {
            self.columns = columns
            self.grouping = grouping
            self.boxCox = boxCox
        }
    }

    public struct Counts: Sendable {
        let column: Column
        let sizes: AttributeCapability.Sizes
        let laney: Bool

        public init(_ column: Column, sizes: AttributeCapability.Sizes, laney: Bool = false) {
            self.column = column
            self.sizes = sizes
            self.laney = laney
        }
    }

    public static func continuous(before: Measurements, after: Measurements, options: NormalCapability.Options,
                                  in sheet: Worksheet, cancellation: () throws -> Void = {}) throws -> AnalysisRun {
        let inputs = [before, after]
        let reports = try inputs.map { stage in
            var options = options
            options.boxCox = stage.boxCox
            return try AssistantCapability.continuous(stage.columns, grouping: stage.grouping, snapshot: false,
                                                       options: options, in: sheet, cancellation: cancellation)
        }
        guard let first = reports[0].normalCapability, let second = reports[1].normalCapability else {
            throw Statistics.rangeError
        }
        let layouts = try inputs.map { try NormalCapabilityDispersion.layout($0.columns, grouping: $0.grouping) }
        let data = layouts.map(\.data)
        let raw = data.map { $0.compactMap { $0 } }
        let sigma = try zip(raw, [first, second]).map { values, fit in
            sqrt(try Statistics.sampleVariance(values, center: fit.sampleMean))
        }
        let expected = [first, second].map { $0.overall?.expected.total }
        let ppm = expected.map { $0.map { $0 * 1_000_000 } }
        let rows = [
            row("Наблюдения", Double(first.count), Double(second.count)),
            row("Среднее", first.sampleMean, second.sampleMean),
            row("Стандартное отклонение", sigma[0], sigma[1]),
            row("Pp", first.overall?.spread?.estimate, second.overall?.spread?.estimate),
            row("Ppk", first.overall?.centered?.estimate, second.overall?.centered?.estimate),
            row("Z процесса", first.overall?.benchmark, second.overall?.benchmark),
            row("Ожидаемо вне допуска, %", expected[0].map { $0 * 100 }, expected[1].map { $0 * 100 }),
            row("Ожидаемо вне допуска, PPM", ppm[0], ppm[1]),
            row("λ Бокса — Кокса", first.lambda, second.lambda)
        ]
        let mean = try? Statistics.twoSample(data[0], data[1])
        var varianceOptions = TwoVariances.Options()
        varianceOptions.standardDeviation = true
        varianceOptions.hypothesis = .init(value: 1, usesStandardDeviation: true)
        varianceOptions.alternative = .greater
        varianceOptions.tables = [.test]
        let samples = zip(stages, zip(raw, sigma)).map { stage, sample in
            OneVariance.Sample(label: stage, count: sample.0.count, variance: sample.1 * sample.1, observations: sample.0)
        }
        let bonett = try? TwoVariances.report(samples[0], samples[1], options: varianceOptions, sheet: sheet,
                                              columns: [], valueAxis: "Измерение", command: [])
            .minitabTables?.first?.rows.first { $0.first == .text("Бонетт") }?.last?.number
        var metrics: [AnalysisMetric] = []
        if let first = ppm[0], let second = ppm[1] { metrics = reduction("Снижение PPM, %", first, second) }
        let charts = try zip(zip([first, second], layouts), raw).map { stage, data in
            guard stage.0.lambda != nil, let sixpack = stage.0.options.sixpack else { return stage.0.sixpack?.charts ?? [] }
            return try CapabilitySixpack.fit(layout: stage.1, transformed: data, transform: { $0 }, capability: options,
                                               options: sixpack, cancellation: cancellation).charts
        }
        var run = report(in: sheet, reports: reports, rows: rows, charts: charts,
                         tests: [("Изменение среднего (Уэлч)", mean?.p), ("Снижение разброса (Бонетт)", bonett)], metrics: metrics)
        let combined = raw.flatMap { $0 }
        let edges: [Double]
        if let automatic = HistogramAutomaticIntervals.cutpoints(for: combined) {
            edges = automatic
        } else {
            let bins = try Statistics.histogram(data.flatMap { $0 })
            edges = [bins[0].lower] + bins.map(\.upper)
        }
        let panels = try zip(stages, data).map { label, values in
            MinitabProjectGraph.Histogram.Panel(label: label, bins: try Statistics.histogram(values, cutpoints: edges), fit: [])
        }
        var graph = MinitabProjectGraph(title: "Распределение измерений до и после")
        graph.histograms = [.init(xAxis: "Измерение", yAxis: "Частота", panels: panels, sharedY: true)]
        run.minitabGraphs = [graph]
        return run
    }

    public static func attribute(_ model: AttributeCapability.Model, before: Counts, after: Counts, maximum: Double,
                                 in sheet: Worksheet, cancellation: () throws -> Void = {}) throws -> AnalysisRun {
        let reports = try [before, after].map { stage in
            try AssistantCapability.attribute(model, counts: stage.column, sizes: stage.sizes, maximum: maximum,
                                              laney: stage.laney, in: sheet, cancellation: cancellation)
        }
        guard let first = reports[0].attributeCapability, let second = reports[1].attributeCapability else {
            throw Statistics.rangeError
        }
        let scale = model.displayScale
        var rows = [
            row("Подгруппы", Double(first.points.count), Double(second.points.count)),
            row("Число дефектов", first.totalDefects, second.totalDefects),
            row("Объём", first.totalExposure, second.totalExposure),
            row(model.rateLabel, first.rate.estimate * scale, second.rate.estimate * scale),
            row("Нижняя граница 95% ДИ", first.rate.lower * scale, second.rate.lower * scale),
            row("Верхняя граница 95% ДИ", first.rate.upper * scale, second.rate.upper * scale)
        ]
        let test: (String, Double?)
        if model == .binomial {
            rows.append(row("Дефектные изделия, PPM", first.rate.estimate * 1_000_000, second.rate.estimate * 1_000_000))
            rows.append(row("Z процесса", first.processZ?.estimate, second.processZ?.estimate))
            let exposure = first.totalExposure + second.totalExposure
            if exposure <= Double(Int32.max) {
                let samples = zip(stages, [first, second]).map { label, fit in
                    TwoProportions.Sample(label: label, trials: Int(fit.totalExposure), events: Int(fit.totalDefects))
                }
                var options = TwoProportions.Options()
                options.alternative = .greater
                test = ("Снижение доли дефектных изделий (точный тест Фишера)",
                        try TwoProportions.test(.summary(samples[0], samples[1]), options: options, cancellation: cancellation).fisherP)
            } else {
                let pooled = (first.totalDefects + second.totalDefects) / exposure
                let error = sqrt(pooled * (1 - pooled) * (1 / first.totalExposure + 1 / second.totalExposure))
                let p = error > 0 ? erfc((first.rate.estimate - second.rate.estimate) / (sqrt(2) * error)) / 2 : 1
                test = ("Снижение доли дефектных изделий (нормальное приближение)", p)
            }
        } else {
            let scale = max(first.totalExposure, second.totalExposure)
            let baseline = first.totalExposure / scale
            let probability = baseline / (baseline + second.totalExposure / scale)
            test = ("Снижение числа дефектов на единицу (точный условный тест)",
                    first.totalDefects == 0 ? 1 : try StudentT.regularizedBeta(probability, a: first.totalDefects, b: second.totalDefects + 1))
        }
        var run = report(in: sheet, reports: reports, rows: rows, charts: [[first.chart], [second.chart]], tests: [test],
                         metrics: reduction("Снижение частоты, %", first.rate.estimate, second.rate.estimate))
        let groups = zip(stages, [first, second]).map { label, fit in
            MinitabProjectGraph.IndividualValuePlot.Group(label: label, values: [fit.rate.estimate * scale], mean: fit.rate.estimate * scale,
                confidenceInterval: .init(lower: fit.rate.lower * scale, upper: fit.rate.upper * scale, level: 0.95))
        }
        var graph = MinitabProjectGraph(title: "Частота дефектов и 95% доверительные интервалы")
        graph.individualValuePlots = [.init(categoryAxis: "Этап", valueAxis: model.rateLabel,
                                            panels: [.init(label: "", groups: groups)], showsMeanSymbols: true, showsIndividualSymbols: false)]
        run.minitabGraphs = [graph]
        return run
    }

    private static func number(_ value: Double?) -> Cell {
        guard let value, value.isFinite else { return .missing }
        return .number(value)
    }

    private static func row(_ title: String, _ before: Double?, _ after: Double?) -> [Cell] {
        let difference = before.flatMap { first in after.map { $0 - first } }
        return [.text(title), number(before), number(after), number(difference)]
    }

    private static func reduction(_ name: String, _ before: Double, _ after: Double) -> [AnalysisMetric] {
        guard before > 0 else { return [] }
        let change = 100 * (1 - after / before)
        return change.isFinite ? [.init(name, change)] : []
    }

    private static func report(in sheet: Worksheet, reports: [AnalysisRun], rows: [[Cell]], charts: [[ControlChartSeries]],
                               tests: [(String, Double?)], metrics: [AnalysisMetric]) -> AnalysisRun {
        var ids = Set<String>()
        var run = AnalysisRun(title: "Помощник · " + title, worksheet: sheet.name, worksheetID: sheet.id,
                              worksheetRevision: sheet.dataRevision, inputs: reports.flatMap(\.inputs).filter { ids.insert($0).inserted },
                              metrics: metrics, controlCharts: stagedCharts(charts))
        run.minitabTables = [
            .init(section: nil, title: "Показатели до и после", headers: ["Показатель", "До", "После", "Изменение"], rows: rows),
            .init(section: nil, title: "Проверка изменений", headers: ["Гипотеза", "p"], rows: tests.map { [.text($0.0), number($0.1)] })
        ] + zip(stages, reports).flatMap { stage, report in
            (report.minitabTables ?? []).map { .init(section: stage, title: $0.title, headers: $0.headers, rows: $0.rows) }
        }
        return run
    }

    private static func stagedCharts(_ charts: [[ControlChartSeries]]) -> [ControlChartSeries] {
        var result: [ControlChartSeries] = []
        for (stage, series) in zip(stages, charts) {
            for chart in series {
                let index = result.firstIndex { $0.kind == chart.kind }
                let previous = index.map { result[$0].points } ?? []
                let offset = previous.last?.index ?? 0
                let points = chart.points.enumerated().map { position, point in
                    ControlChartPoint(index: offset + point.index, label: point.label, size: point.size, exposure: point.exposure,
                                      value: point.value, limits: point.limits, tests: point.tests, benneyan: point.benneyan,
                                      zoneScore: point.zoneScore, stage: stage, startsStage: position == 0)
                }
                let joined = ControlChartSeries(kind: chart.kind, points: previous + points, unit: chart.unit, axisLabel: chart.axisLabel)
                if let index { result[index] = joined }
                else { result.append(joined) }
            }
        }
        return result
    }
}
