import Foundation

public enum ResamplingMethod: String, CaseIterable, Codable, Sendable {
    case bootstrapFunction = "BTFT", bootstrapDifference = "BTTM"
    case randomMean = "RNMN", randomProportion = "RNPR", randomDifference = "RNTM"

    public var title: String {
        switch self {
        case .bootstrapFunction: "Бутстрэп для одной выборки"
        case .bootstrapDifference: "Бутстрэп для разности средних"
        case .randomMean: "Рандомизационный тест для среднего"
        case .randomProportion: "Рандомизационный тест для доли"
        case .randomDifference: "Рандомизационный тест для разности средних"
        }
    }

    public var isBootstrap: Bool { self == .bootstrapFunction || self == .bootstrapDifference }
    public var usesTwoSamples: Bool { self == .bootstrapDifference || self == .randomDifference }

    public enum Statistic: String, CaseIterable, Identifiable, Sendable {
        case mean = "MEAN", median = "MEDIAN", sum = "SUM"
        case variance = "VARIANCE", deviation = "STDEV", proportion = "PROPORTION"

        public var id: Self { self }
        public var title: String {
            switch self {
            case .mean: "Среднее"
            case .median: "Медиана"
            case .sum: "Сумма"
            case .variance: "Дисперсия"
            case .deviation: "Стандартное отклонение"
            case .proportion: "Доля"
            }
        }

        func evaluate(_ values: [Double]) throws -> Double {
            switch self {
            case .mean:
                // Rounding of the observed mean affects tail counts in RNMN.
                let total = values.reduce(0, +)
                return total.isFinite ? total / Double(values.count) : try Statistics.center(values)
            case .median:
                let sorted = values.sorted()
                return sorted[(sorted.count - 1) / 2] / 2 + sorted[sorted.count / 2] / 2
            case .sum:
                let sum = values.reduce(0, +)
                guard sum.isFinite else { throw Statistics.rangeError }
                return sum
            case .variance, .deviation:
                let variance = try Statistics.sampleMoments(values).summary.variance
                return self == .variance ? variance : sqrt(variance)
            case .proportion:
                throw SigmaError.invalid("Для доли укажите события и испытания.")
            }
        }
    }
}

enum Resampling {
    enum Input {
        case samples([(name: String, values: [Double])])
        case events(name: String, count: Int, trials: Int)
    }

    struct Options {
        let count: Int
        var statistic = ResamplingMethod.Statistic.mean
        var confidence = 0.95
        var direction = 0
        var null: Double?
        var observed = true
        var difference = true
        var results = true
        var graph = true
    }

    static func run(_ method: ResamplingMethod, input: Input, options: Options, sheet: Worksheet,
                    state: inout MinitabRandomState, cancellation: () throws -> Void) throws -> (AnalysisRun, [Double]) {
        let n = options.count
        var resamples: [Double] = []
        resamples.reserveCapacity(n)
        var originals: [(String, [Double])] = []
        var firstDraw: [(String, [Double])] = []
        var observedTable: MinitabProjectTable
        let estimate: Double
        let name: String
        let usesProportion: Bool
        switch input {
        case let .events(label, count, trials):
            usesProportion = true
            estimate = Double(count) / Double(trials)
            name = "Доля"
            observedTable = .init(section: "Исходная выборка", title: nil,
                                  headers: ["Выборка", "N", "События", name],
                                  rows: [[.text(label), .number(Double(trials)), .number(Double(count)), .number(estimate)]])
            let parameters: [Double] = [Double(trials), options.null ?? estimate, 0]
            var spare: Double?
            for _ in 0..<n {
                try cancellation()
                let value = try RandomDataDistribution.binomial.draw(parameters: parameters, state: &state, spare: &spare,
                                                                      countTrials: true, cancellation: cancellation)
                resamples.append(value / Double(trials))
            }
        case .samples(let samples):
            usesProportion = false
            let first = samples[0].values
            let second = samples.count > 1 ? samples[1].values : []
            let firstEstimate = try options.statistic.evaluate(first)
            estimate = method.usesTwoSamples ? try firstEstimate - ResamplingMethod.Statistic.mean.evaluate(second) : firstEstimate
            name = method.usesTwoSamples ? "Разность средних" : options.statistic.title
            originals = samples.map { ($0.name, $0.values) }
            observedTable = .init(section: samples.count == 1 ? "Исходная выборка" : "Исходные выборки", title: nil,
                                  headers: ["Выборка", "N", "Среднее", "Ст. откл.", "Дисперсия", "Сумма",
                                            "Минимум", "Медиана", "Максимум"],
                                  rows: try samples.map { sample in
                let info = try Statistics.describe(sample.values.map(Optional.some))
                let mean = try ResamplingMethod.Statistic.mean.evaluate(sample.values)
                return [.text(sample.name), .number(Double(info.count)), .number(mean),
                        info.stdev.map(Cell.number) ?? .missing, info.stdev.map { .number($0 * $0) } ?? .missing,
                        .number(try ResamplingMethod.Statistic.sum.evaluate(sample.values)),
                        .number(info.min), .number(info.median), .number(info.max)]
            })
            let shift = method == .randomMean ? (options.null ?? firstEstimate) - firstEstimate : 0
            let shifted = shift == 0 ? first : first.map { $0 + shift }
            let pool = method == .randomDifference ? first + second : []
            let poolTotal = method == .randomDifference ? try ResamplingMethod.Statistic.sum.evaluate(pool) : 0
            for _ in 0..<n {
                try cancellation()
                if method == .randomDifference {
                    let rows = try state.sampledRows(count: first.count, population: pool.count, replacement: false,
                                                     cancellation: cancellation)
                    let a = rows.map { pool[$0] }
                    let difference = try ResamplingMethod.Statistic.mean.evaluate(a) - (poolTotal - ResamplingMethod.Statistic.sum.evaluate(a)) / Double(second.count)
                    resamples.append(difference)
                    if n == 1 {
                        let selected = Set(rows)
                        let b = pool.indices.filter { !selected.contains($0) }.map { pool[$0] }
                        firstDraw = [("Повтор · " + samples[0].name, a), ("Повтор · " + samples[1].name, b)]
                    }
                } else {
                    let rows = try state.sampledRows(count: shifted.count, population: shifted.count, replacement: true,
                                                     cancellation: cancellation)
                    let a = rows.map { shifted[$0] }
                    var value = try options.statistic.evaluate(a)
                    if method.usesTwoSamples {
                        let rows = try state.sampledRows(count: second.count, population: second.count, replacement: true,
                                                         cancellation: cancellation)
                        let b = rows.map { second[$0] }
                        value -= try ResamplingMethod.Statistic.mean.evaluate(b)
                        if n == 1 { firstDraw.append(("Повтор · " + samples[1].name, b)) }
                    }
                    resamples.append(value)
                    if n == 1 { firstDraw.insert(("Повтор · " + samples[0].name, a), at: 0) }
                }
            }
        }
        let (average, residual) = try Statistics.sampleCenter(resamples)
        guard estimate.isFinite else { throw Statistics.rangeError }
        var metrics = [AnalysisMetric(name, estimate), AnalysisMetric("Число повторов", Double(n)),
                       AnalysisMetric("Среднее повторов", average)]
        var tables: [MinitabProjectTable] = options.observed ? [observedTable] : []
        if method.usesTwoSamples && options.difference {
            tables.append(.init(section: "Разность исходных средних", title: nil,
                                headers: ["Первая выборка", "Вторая выборка", "Разность"],
                                rows: [[.text(originals[0].0), .text(originals[1].0), .number(estimate)]]))
        }
        var headers = ["Повторы", "Среднее"]
        var results: [Cell] = [.number(Double(n)), .number(average)]
        if !usesProportion, n > 1 {
            let deviation = sqrt(try Statistics.sampleVariance(resamples, center: average, residual: residual))
            headers.append("Ст. откл.")
            results.append(.number(deviation))
            metrics.append(.init("Стандартное отклонение повторов", deviation))
        }
        var notes: [String] = []
        if method.isBootstrap && n > 1 {
            let tail = (1 - options.confidence) / (options.direction == 0 ? 2 : 1)
            let lowerRank = tail * Double(n)
            let upperRank = Double(n + 1) - lowerRank
            if lowerRank > 1 && upperRank < Double(n - 1) {
                let sorted = resamples.sorted()
                func quantile(_ rank: Double) -> Double {
                    let index = Int(rank) - 1
                    return sorted[index] + (rank - Double(index + 1)) * (sorted[index + 1] - sorted[index])
                }
                if options.direction <= 0 {
                    let low = quantile(lowerRank)
                    headers.append("Нижняя граница ДИ")
                    results.append(.number(low))
                    metrics.append(.init("Нижняя граница ДИ", low))
                }
                if options.direction >= 0 {
                    let high = quantile(upperRank)
                    headers.append("Верхняя граница ДИ")
                    results.append(.number(high))
                    metrics.append(.init("Верхняя граница ДИ", high))
                }
            }
        }
        if let null = options.null {
            var direction = options.direction
            let distance = abs(estimate - null)
            let lower = null - distance, upper = null + distance
            if usesProportion, direction == 0, lower < 0 || upper > 1 {
                direction = estimate < null ? -1 : 1
                notes.append("Для двустороннего теста отражённая граница за пределами [0, 1]. Показан односторонний тест.")
            }
            let symbol = direction < 0 ? "<" : direction > 0 ? ">" : "≠"
            let hypothesis = method.usesTwoSamples ? "μ₁ − μ₂" : usesProportion ? "p" : "μ"
            if options.results {
                tables.append(.init(section: "Гипотезы", title: nil, headers: ["Гипотеза", "Условие"],
                                    rows: [[.text("H₀"), .text("\(hypothesis) = \(Cell.number(null).text)")],
                                           [.text("H₁"), .text("\(hypothesis) \(symbol) \(Cell.number(null).text)")]]))
            }
            if n > 1 {
                let extremes = resamples.filter { value in
                    if direction < 0 { return value <= estimate }
                    if direction > 0 { return value >= estimate }
                    return value <= lower || value >= upper
                }.count
                let p = Double(extremes) / Double(n)
                headers.append("p-value")
                if extremes == 0 {
                    let limit = Double(direction == 0 ? 2 : 1) / Double(n)
                    results.append(.text("< " + Cell.number(limit).text))
                    metrics.append(.init("Верхняя граница p-value", limit))
                } else {
                    results.append(.number(p))
                    metrics.append(.init("p-value", p))
                }
            }
        }
        if options.results {
            let section = method.isBootstrap ? "Результаты бутстрэпа" : "Рандомизационный тест"
            tables.append(.init(section: section, title: nil, headers: headers, rows: [results]))
        }
        let histogram = options.graph && n > 1 ? try HistogramAnalysis.automaticHistogram(resamples.map(Optional.some)) : []
        var run = AnalysisRun(title: method.title, worksheet: sheet.name, worksheetID: sheet.id,
                              worksheetRevision: sheet.dataRevision, inputs: originals.map(\.0),
                              parameters: method.isBootstrap ? ["Доверительный уровень \(Cell.number(100 * options.confidence).text)%"] : [],
                              metrics: options.results ? metrics : [], histogram: histogram)
        run.minitabTables = tables.isEmpty ? nil : tables
        run.minitabOutputText = notes.isEmpty ? nil : notes
        if options.graph && n == 1 {
            var graph = MinitabProjectGraph(title: "Исходные и повторные выборки")
            if usesProportion {
                graph.bars = .init(categories: ["Событие", "Остальные"], labels: ["Исходная", "Повторная"],
                                   values: [[estimate, 1 - estimate], [average, 1 - average]],
                                   categoryAxis: "Категория", valueAxis: "Доля", stacked: false)
            } else {
                let groups = (originals + firstDraw).map { label, values in
                    MinitabProjectGraph.IndividualValuePlot.Group(label: label, values: values)
                }
                graph.individualValuePlots = [.init(categoryAxis: "Выборка", valueAxis: "Значение",
                                                    panels: [.init(label: "", groups: groups)])]
            }
            guard graph.isValid else { throw Statistics.rangeError }
            run.minitabGraphs = [graph]
        }
        return (run, resamples)
    }
}
