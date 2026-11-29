import Foundation

enum EqualVariances {
    static let title = "Проверка равенства дисперсий"

    enum Table: String, CaseIterable {
        case method = "TMETHOD", intervals = "TBONFERRONI", tests = "TTEST"
    }

    enum Plot: String, CaseIterable {
        case summary = "GINTERVAL", individual = "GINDPLOT", box = "GBOXPLOT"
    }

    enum Storage: String, CaseIterable {
        case deviations = "STDEVS", variances = "VARIANCES", bonferroni = "SBONFERRONI", comparison = "SMCI"
        case normalP = "SFPVALUE", leveneP = "SLPVALUE", multipleP = "SMPVALUE"

        var columns: Int { self == .bonferroni || self == .comparison ? 2 : 1 }
    }

    struct Options {
        var confidence = 0.95
        var normal = false
        var tables = Set(Table.allCases)
        var plots = Set<Plot>()
    }

    struct Result {
        let run: AnalysisRun
        let stored: [Storage: [Column]]
    }

    private typealias Limits = (lower: Double?, upper: Double?)
    private typealias Test = (name: String, statistic: Double?, df1: Double?, df2: Double?, p: Double?)

    private static func cell(_ value: Double?) -> Cell {
        guard let value, value.isFinite else { return .missing }
        return .number(value)
    }

    static func fit(_ samples: [OneVariance.Sample], levels: [[Cell]], factors: [String], axis: String,
                    sheet: Worksheet, columns: [String], command: [String], options: Options,
                    cancellation: () throws -> Void) throws -> Result {
        guard samples.count >= 2, samples.allSatisfy({ $0.count >= 2 && $0.variance.isFinite && $0.variance > 0 }) else {
            throw SigmaError.invalid("Нужны как минимум две группы с положительной дисперсией и двумя наблюдениями в каждой.")
        }
        guard options.confidence > 0, options.confidence < 1 else {
            throw SigmaError.invalid("Уровень доверия должен быть между 0 и 100%.")
        }
        let alpha = 1 - options.confidence
        let counts = samples.map { Double($0.count) }
        let variances = samples.map(\.variance)
        let deviations = variances.map(sqrt)
        let logs = variances.map(log)
        let dfs = counts.map { $0 - 1 }
        let totalDF = dfs.reduce(0, +)
        let groupDF = Double(samples.count - 1)
        let observations = samples.compactMap(\.observations)
        let tail = alpha / (2 * Double(samples.count))
        var tests: [Test]
        let bonferroni: [Limits]
        var comparisons: [Limits] = []
        var stored: [Storage: [Column]] = [:]
        func vector(_ name: String, _ values: [Cell]) -> Column {
            Column(id: "", name: name, kind: .numeric, values: values)
        }
        func storeLimits(_ limits: [Limits], _ name: String) -> [Column] {
            [vector(name + " · нижняя граница", limits.map { cell($0.lower) }),
             vector(name + " · верхняя граница", limits.map { cell($0.upper) })]
        }

        if options.normal {
            bonferroni = try zip(deviations, dfs).map { sd, df in
                let upper = try ChiSquare.quantile(tail, df: df, upperTail: true)
                let lower = try ChiSquare.quantile(tail, df: df)
                return (sd * sqrt(df / upper), sd * sqrt(df / lower))
            }
            if samples.count == 2 {
                let test = try TwoVariances.fTest(samples[0], samples[1], ratio: variances[0] / variances[1], options: .init())
                tests = [(test.name, test.statistic, test.df1, test.df2, test.p)]
            } else {
                let peak = logs.max()!
                let shifted = logs.map { $0 - peak }
                let logPooled = log(zip(dfs, shifted).reduce(0) { $0 + ($1.0 / totalDF) * exp($1.1) })
                let logRatio = zip(dfs, shifted).reduce(0) { $0 + $1.0 * (logPooled - $1.1) }
                let correction = 1 + (dfs.reduce(0) { $0 + 1 / $1 } - 1 / totalDF) / (3 * groupDF)
                let statistic = max(0, logRatio / correction)
                tests = [("Бартлетт", statistic, groupDF, nil, try ChiSquare.survival(statistic, df: samples.count - 1))]
            }
            stored[.normalP] = [vector("p-value · нормальный критерий", [cell(tests[0].p)])]
        } else {
            let gamma = try zip(observations, variances).map { values, variance in
                try cancellation()
                return try TwoVariances.kurtosis(values, variance: variance)
            }
            let critical = -Statistics.normalQuantile(tail)
            bonferroni = zip(deviations.indices, deviations).map { index, sd in
                let n = counts[index]
                guard critical < n else { return (nil, nil) }
                let c = n / (n - critical)
                let error = sqrt((gamma[index] - (n - 3) / n) / (n - 1))
                let width = c * critical * error / 2
                return (sd * sqrt(c) * exp(-width), sd * sqrt(c) * exp(width))
            }
            let multiple = try multipleComparisons(samples, counts: counts, logs: logs, deviations: deviations,
                                                   gamma: gamma, alpha: alpha, cancellation: cancellation)
            comparisons = multiple.limits
            let levene = try levene(observations, counts: counts, groupDF: groupDF, totalDF: totalDF, cancellation: cancellation)
            tests = [("Множественные сравнения", nil, nil, nil, multiple.p), levene]
            stored[.comparison] = storeLimits(comparisons, "Интервал множественного сравнения")
            stored[.multipleP] = [vector("p-value · множественные сравнения", [cell(multiple.p)])]
            stored[.leveneP] = [vector("p-value · Левен", [cell(levene.p)])]
        }
        stored[.deviations] = [vector("Стандартное отклонение", deviations.map(Cell.number))]
        stored[.variances] = [vector("Дисперсия", variances.map(Cell.number))]
        stored[.bonferroni] = storeLimits(bonferroni, "Интервал Бонферрони")

        var tables: [MinitabProjectTable] = []
        if options.tables.contains(.method) {
            tables.append(.init(section: title, title: "Гипотезы и уровень значимости", headers: ["H₀", "H₁", "α"],
                                rows: [[.text("Все дисперсии равны"), .text("Хотя бы одна дисперсия отличается"), .number(alpha)]]))
        }
        if options.tables.contains(.intervals) {
            tables.append(.init(section: title, title: "Одновременные интервалы Бонферрони",
                                headers: factors + ["N", "Стандартное отклонение", "Нижняя граница", "Верхняя граница"],
                                rows: samples.indices.map { i in levels[i] + [
                                    .number(counts[i]), .number(deviations[i]), cell(bonferroni[i].lower), cell(bonferroni[i].upper)
                                ] }))
        }
        if options.tables.contains(.tests) {
            tables.append(.init(section: title, title: "Критерии равенства дисперсий",
                                headers: ["Метод", "Статистика", "DF1", "DF2", "p-value"], rows: tests.map {
                [.text($0.name), cell($0.statistic), cell($0.df1), cell($0.df2), cell($0.p)]
            }))
        }
        var run = AnalysisRun(title: title, worksheet: sheet.name, worksheetID: sheet.id, worksheetRevision: sheet.dataRevision,
                              inputs: columns.compactMap { id in sheet.columns.first(where: { $0.id == id })?.name },
                              parameters: [], metrics: [])
        run.minitabTables = tables
        run.minitabCommandLines = command
        run.minitabSourceColumns = columns
        var graphs: [MinitabProjectGraph] = []
        let categories = factors.joined(separator: " · ")
        if options.plots.contains(.summary) {
            let limits = options.normal ? bonferroni : comparisons
            let groups = samples.indices.map { i -> MinitabProjectGraph.IndividualValuePlot.Group in
                let interval = MinitabProjectGraph.ConfidenceInterval(lower: cell(limits[i].lower).number,
                                    upper: cell(limits[i].upper).number, level: options.confidence)
                return .init(label: samples[i].label, values: [deviations[i]], mean: deviations[i],
                             confidenceInterval: interval.isValid ? interval : nil)
            }
            var graph = MinitabProjectGraph(title: options.normal ? "Интервалы Бонферрони" : "Интервалы множественных сравнений")
            graph.individualValuePlots = [.init(categoryAxis: categories, valueAxis: "Стандартное отклонение",
                                                panels: [.init(label: "", groups: groups)], showsIndividualSymbols: false)]
            graphs.append(graph)
        }
        if options.plots.contains(.individual) {
            var graph = MinitabProjectGraph(title: "График отдельных значений")
            graph.individualValuePlots = [.init(categoryAxis: categories, valueAxis: axis, panels: [.init(label: "",
                groups: zip(samples, observations).map { .init(label: $0.label, values: $1) })])]
            graphs.append(graph)
        }
        if options.plots.contains(.box) {
            var graph = MinitabProjectGraph(title: "Диаграмма размаха выборок")
            graph.boxplots = [.init(categoryAxis: categories, valueAxis: axis, panels: [.init(label: "",
                groups: zip(samples, observations).map { .init(label: $0.label, count: $1.count,
                                                            summary: BoxPlotSummary.fit($1), observations: $1) })])]
            graphs.append(graph)
        }
        guard graphs.allSatisfy(\.isValid) else { throw Statistics.rangeError }
        if !graphs.isEmpty { run.minitabGraphs = graphs }
        return .init(run: run, stored: stored)
    }

    private static func multipleComparisons(_ samples: [OneVariance.Sample], counts: [Double], logs: [Double],
                                            deviations: [Double], gamma: [Double], alpha: Double,
                                            cancellation: () throws -> Void) throws -> (limits: [Limits], p: Double?) {
        let k = samples.count
        let r = counts.map { ($0 - 3) / $0 }
        let sumSquares = zip(logs, counts).map { $0 + log($1 - 1) }
        func pooled(_ i: Int, _ j: Int) -> Double {
            let ratio = sumSquares[j] - sumSquares[i]
            let a = 1 / (1 + exp(ratio)), b = 1 / (1 + exp(-ratio))
            return (counts[i] + counts[j]) * (gamma[i] / counts[i] * a * a + gamma[j] / counts[j] * b * b)
        }
        func error(_ combined: Double, _ i: Int) -> Double { max(0, (combined - r[i]) / (counts[i] - 1)) }
        let critical: Double
        var widths = Array(repeating: 0.0, count: k)
        let p: Double?
        if k == 2 {
            let joint = pooled(0, 1)
            let a = sqrt(error(joint, 0)), b = sqrt(error(joint, 1))
            let ratio = hypot(a, b) / (a + b)
            widths = [a * ratio, b * ratio]
            critical = -Statistics.normalQuantile(alpha / 2)
            p = try TwoVariances.bonett(samples[0], samples[1], gamma1: gamma[0], gamma2: gamma[1], options: .init()).p
        } else {
            let range = StudentizedRange(count: k)
            critical = try range.upperQuantile(alpha, df: .infinity, cancellation: cancellation) / sqrt(2)
            for i in 0..<k {
                try cancellation()
                for j in (i + 1)..<k {
                    let joint = pooled(i, j)
                    let spread = sqrt(error(joint, i) + error(joint, j))
                    widths[i] += spread
                    widths[j] += spread
                }
            }
            let adjustment = widths.reduce(0, +) / (2 * Double(k - 1))
            widths = widths.map { ($0 - adjustment) / Double(k - 2) }
            var threshold = 0.0
            for i in 0..<k {
                try cancellation()
                for j in (i + 1)..<k {
                    let diff = logs[i] - logs[j]
                    let error = widths[i] + widths[j]
                    guard error > 0 else { continue }
                    if counts[i] == counts[j] {
                        threshold = max(threshold, abs(diff) / error)
                    } else {
                        let right = TwoVariances.bonettRoot(counts[i], counts[j], logRatio: diff, error: error)
                        let left = TwoVariances.bonettRoot(counts[j], counts[i], logRatio: -diff, error: error)
                        threshold = max(threshold, left, right)
                    }
                }
            }
            p = try range.survival(sqrt(2) * threshold, df: .infinity)
        }
        let limits: [Limits] = counts.indices.map { i in
            guard counts[i] > critical, widths[i] >= 0 else { return (nil, nil) }
            let center = deviations[i] * sqrt(counts[i] / (counts[i] - critical))
            let halfWidth = critical * widths[i] / 2
            return (center * exp(-halfWidth), center * exp(halfWidth))
        }
        return (limits, p)
    }

    private static func levene(_ observations: [[Double]], counts: [Double], groupDF: Double, totalDF: Double,
                               cancellation: () throws -> Void) throws -> Test {
        var means: [Double] = []
        var within = 0.0
        for group in observations {
            try cancellation()
            let median = RankTests.median(group.sorted())
            let residuals = group.map { abs($0 - median) }
            let mean = try Statistics.center(residuals)
            means.append(mean)
            within += residuals.reduce(0) { $0 + pow($1 - mean, 2) }
        }
        let total = counts.reduce(0, +)
        let mean = zip(means, counts).reduce(0) { $0 + $1.0 * ($1.1 / total) }
        let between = zip(means, counts).reduce(0) { $0 + $1.1 * pow($1.0 - mean, 2) }
        if within == 0 { return ("Левен", nil, groupDF, totalDF, between == 0 ? nil : 0) }
        let statistic = (between / groupDF) / (within / totalDF)
        return ("Левен", statistic, groupDF, totalDF,
                try Statistics.fSurvival(statistic, numeratorDF: groupDF, denominatorDF: totalDF))
    }
}
