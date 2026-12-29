import Foundation

public struct TTestPlots: Codable, Equatable, Sendable {
    public enum Kind: String, CaseIterable, Codable, Sendable {
        case histogram = "GHISTOGRAM", individual = "GINDPLOT", boxplot = "GBOXPLOT"

        public var title: String {
            switch self {
            case .histogram: "Гистограмма"
            case .individual: "График отдельных значений"
            case .boxplot: "Диаграмма размаха"
            }
        }
    }

    public struct Sample: Codable, Equatable, Sendable {
        public let label: String
        public let values: [Double]
        public let mean: Double
        public let lower: Double?
        public let upper: Double?
        public let bins: [HistogramBin]?
        public let box: BoxPlotSummary?

        fileprivate init(label: String, values: [Double], mean: Double, lower: Double?, upper: Double?,
                         kinds: [Kind]) throws {
            self.label = label
            self.values = values
            self.mean = mean
            self.lower = lower
            self.upper = upper
            bins = try kinds.contains(.histogram) ? Statistics.histogram(values.map(Optional.some)) : nil
            box = kinds.contains(.boxplot) ? BoxPlotSummary.fit(values) : nil
        }
    }

    public let kinds: [Kind]
    public let samples: [Sample]
    public let confidence: Double
    public let reference: Double?

    public static func make(kinds selected: Set<Kind>, samples: [(label: String, values: [Double?])],
                            confidence: Double, alternative: Alternative, result: TTestResult,
                            reference: Double?) throws -> Self? {
        guard !selected.isEmpty else { return nil }
        let kinds = Kind.allCases.filter(selected.contains)
        if samples.count == 1, let sample = samples.first {
            return try singleSample(kinds: selected, label: sample.label, values: Statistics.observations(sample.values),
                                    interval: (result.estimate, result.lower, result.upper),
                                    confidence: confidence, reference: reference)
        }
        let series = try samples.map { sample -> Sample in
            let values = try Statistics.observations(sample.values)
            let (mean, residual) = try Statistics.sampleCenter(values)
            let sd = try Statistics.sampleDeviation(values, center: mean, residual: residual)
            let tail = alternative == .twoSided ? (1 - confidence) / 2 : 1 - confidence
            let critical = try StudentT.inverseSurvival(tail, df: Double(values.count - 1))
            let se = sd / sqrt(Double(values.count))
            return try Sample(label: sample.label, values: values, mean: mean,
                              lower: alternative == .less ? nil : Statistics.confidenceLimit(mean, residual: residual, multiple: -critical, se: se),
                              upper: alternative == .greater ? nil : Statistics.confidenceLimit(mean, residual: residual, multiple: critical, se: se), kinds: kinds)
        }
        let plots = Self(kinds: kinds, samples: series, confidence: confidence, reference: nil)
        try plots.validate()
        return plots
    }

    static func singleSample(kinds selected: Set<Kind>, label: String, values: [Double],
                             interval: (mean: Double, lower: Double?, upper: Double?),
                             confidence: Double, reference: Double?) throws -> Self? {
        guard !selected.isEmpty else { return nil }
        let kinds = Kind.allCases.filter(selected.contains)
        let sample = try Sample(label: label, values: values, mean: interval.mean,
                                lower: interval.lower, upper: interval.upper, kinds: kinds)
        let plots = Self(kinds: kinds, samples: [sample], confidence: confidence, reference: reference)
        try plots.validate()
        return plots
    }

    static func rawDiagnostics(kinds selected: Set<Kind>, samples: [(String, [Double], Double)]) throws -> Self? {
        guard !selected.isEmpty else { return nil }
        let kinds = Kind.allCases.filter(selected.contains)
        let series = try samples.map { label, values, mean in
            try Sample(label: label, values: values, mean: mean, lower: nil, upper: nil, kinds: kinds)
        }
        let plots = Self(kinds: kinds, samples: series, confidence: 0.95, reference: nil)
        try plots.validate()
        return plots
    }

    func validate() throws {
        guard !kinds.isEmpty, Set(kinds).count == kinds.count, (1...2).contains(samples.count),
              (samples.count == 1 || reference == nil),
              confidence > 0, confidence < 1, reference?.isFinite != false,
              samples.reduce(0, { $0 + $1.values.count }) <= WorkbookReading.maxCells else {
            throw WorkbookReading.archiveError
        }
        var domain = reference.map { [$0] } ?? []
        for sample in samples {
            guard !sample.label.isEmpty, sample.values.count >= (samples.count == 1 ? 1 : 2),
                  sample.values.allSatisfy(\.isFinite),
                  sample.mean.isFinite, sample.lower?.isFinite != false, sample.upper?.isFinite != false,
                  (sample.lower != nil || sample.upper != nil || reference == nil),
                  (sample.lower ?? -.infinity) <= (sample.upper ?? .infinity),
                  (sample.bins != nil) == kinds.contains(.histogram), (sample.box != nil) == kinds.contains(.boxplot),
                  sample.box?.isValid != false else { throw WorkbookReading.archiveError }
            if let bins = sample.bins {
                guard !bins.isEmpty, bins.count <= 30, bins.allSatisfy({
                    $0.count >= 0 && $0.count <= sample.values.count && $0.lower.isFinite && $0.upper.isFinite && $0.lower < $0.upper
                }), bins.reduce(0, { $0 + $1.count }) == sample.values.count,
                    zip(bins, bins.dropFirst()).allSatisfy({ $0.upper == $1.lower }) else {
                    throw WorkbookReading.archiveError
                }
                domain += [bins.first?.lower, bins.last?.upper].compactMap { $0 }
            }
            domain += [sample.values.min(), sample.values.max(), sample.lower, sample.upper].compactMap { $0 }
        }
        // A finite H₀ and all observations can be farther apart than Double.max.
        // TTestPlotsView normalizes just the chart coordinates in this case.
        guard !domain.isEmpty, domain.allSatisfy(\.isFinite) else { throw Statistics.rangeError }
    }

    /// The report already renders these imported snapshots using the annotated t-test plots.
    public func duplicates(_ graph: MinitabProjectGraph) -> Bool {
        if kinds.contains(.boxplot), graph.title == Kind.boxplot.title, graph.boxplots?.count == 1,
           graph.boxplots?.first?.panels.first?.groups.map(\.label) == samples.map(\.label) { return true }
        if kinds.contains(.individual), graph.title == Kind.individual.title,
           let individual = graph.individualValuePlots, individual.count == 1,
           let panels = individual.first?.panels, panels.count == 1,
           panels[0].groups.map(\.label) == samples.map(\.label),
           panels[0].groups.map(\.values) == samples.map(\.values) { return true }
        guard let histograms = graph.histograms, histograms.count == 1, let histogram = histograms.first else { return false }
        return samples.contains { sample in
            guard let bins = sample.bins else { return false }
            return graph.title == Kind.histogram.title + " · " + sample.label
                && histogram.xAxis == sample.label && histogram.panels.count == 1 && histogram.panels.first?.bins == bins
        }
    }

    private static let section = "Craft SigmaTab · Графики t-теста"
    private static let summaryTitle = "Оценки на графиках"
    private static let summaryHeaders = ["Выборка", "Среднее", "Нижняя граница ДИ", "Верхняя граница ДИ",
                                         "Уровень доверия", "Значение при H₀", "Виды графиков"]
    private static let valueHeaders = ["Значение"]

    public static func isPlotTable(_ table: MinitabProjectTable) -> Bool { table.section == section }

    var tables: [MinitabProjectTable] {
        let flags = kinds.map(\.rawValue).joined(separator: " ")
        let summary = MinitabProjectTable(section: Self.section, title: Self.summaryTitle,
                                          headers: Self.summaryHeaders, rows: samples.map {
            [.text($0.label), .number($0.mean), $0.lower.map(Cell.number) ?? .missing,
             $0.upper.map(Cell.number) ?? .missing, .number(confidence), reference.map(Cell.number) ?? .missing, .text(flags)]
        })
        return [summary] + samples.enumerated().map { index, sample in
            .init(section: Self.section, title: "Наблюдения \(index + 1)", headers: Self.valueHeaders,
                  rows: sample.values.map { [.number($0)] })
        }
    }

    static func restore(tables: [MinitabProjectTable]) -> Self? {
        let plotTables = tables.filter(isPlotTable)
        guard let summary = plotTables.first(where: { $0.title == summaryTitle && $0.headers == summaryHeaders }),
              (1...2).contains(summary.rows.count), plotTables.count == summary.rows.count + 1,
              let first = summary.rows.first, first.count == summaryHeaders.count,
              let confidence = first[4].number, case .text(let flags) = first[6] else { return nil }
        let requested = flags.split(separator: " ").map(String.init)
        let kinds = requested.compactMap(Kind.init(rawValue:))
        guard kinds.count == requested.count else { return nil }
        var samples: [Sample] = []
        for (index, row) in summary.rows.enumerated() {
            guard row.count == summaryHeaders.count, case .text(let label) = row[0], let mean = row[1].number,
                  row[4...6].elementsEqual(first[4...6]),
                  let observations = plotTables.first(where: { $0.title == "Наблюдения \(index + 1)" && $0.headers == valueHeaders })
            else { return nil }
            let data = observations.rows.compactMap { $0.first?.number }
            guard data.count == observations.rows.count,
                  let sample = try? Sample(label: label, values: data, mean: mean, lower: row[2].number,
                                           upper: row[3].number, kinds: kinds) else { return nil }
            samples.append(sample)
        }
        let plots = Self(kinds: kinds, samples: samples, confidence: confidence, reference: first[5].number)
        guard (try? plots.validate()) != nil else { return nil }
        return plots
    }
}
