import Foundation

enum TwoVariances {
    static let title = "Сравнение двух дисперсий"
    private static let settingsSection = "Craft SigmaTab · TWOVARIANCES"

    static func exportSettings(_ report: AnalysisRun) -> MinitabProjectTable? {
        guard report.title == title, report.inputs.count == 2 else { return nil }
        return .init(section: settingsSection, title: "Выборки анализа", headers: ["Выборка"],
                     rows: report.inputs.map { [.text($0)] })
    }

    static func savedDetails(in tables: [MinitabProjectTable]) -> (inputs: [String], parameters: [String], settings: MinitabProjectTable?)? {
        let candidates = tables.filter { $0.section == settingsSection && $0.title == "Выборки анализа" && $0.headers == ["Выборка"] }
        guard candidates.count <= 1 else { return nil }
        if let settings = candidates.first {
            guard (try? settings.validate()) != nil, settings.rows.count == 2 else { return nil }
            let names = settings.rows.compactMap { row -> String? in
                if case .text(let name) = row[0], !name.isEmpty { return name }; return nil
            }
            guard names.count == 2 else { return nil }
            return (names, [], settings)
        }
        let samples = tables.filter { $0.section == title && $0.title == "Выборки" && $0.headers.first == "Выборка" }
        if samples.count == 1, let table = samples.first, (try? table.validate()) != nil, table.rows.count == 2 {
            let names = table.rows.compactMap { row -> String? in if case .text(let name) = row[0] { return name }; return nil }
            if names.count == 2 { return (names, [], nil) }
        }
        if let summary = TwoVarianceSummary(tables: tables) { return (summary.samples.map(\.label), [], nil) }
        return nil
    }

    enum Table: String, CaseIterable {
        case method = "TMETHOD", statistics = "TSTATISTICS", confidence = "TCONFIDENCE", test = "TTEST"
    }
    enum Plot: String, CaseIterable {
        case summary = "GINTERVAL", histogram = "GHISTOGRAM", individual = "GINDPLOT"
    }

    struct Options {
        var standardDeviation = false
        var hypothesis = OneVariance.Hypothesis(value: 1, usesStandardDeviation: false)
        var alpha = Decimal(5) / 100
        var significance: Double { Double(alpha.description) ?? .nan }
        var confidence: Double { Double((1 - alpha).description) ?? .nan }
        var alternative = Alternative.twoSided
        var useF = false
        var tables = Set(Table.allCases)
        var plots = Set<Plot>()
    }

    struct Inference {
        let name: String
        let lower: Double?
        let upper: Double?
        let statistic: Double?
        let df1: Double
        let df2: Double?
        let p: Double?
    }

    static func report(_ first: OneVariance.Sample, _ second: OneVariance.Sample, options: Options,
                       sheet: Worksheet, columns: [String], valueAxis: String, command: [String],
                       cancellation: () throws -> Void = {}) throws -> AnalysisRun {
        guard [first, second].allSatisfy({ $0.count >= 2 && $0.deviation > 0 && $0.deviation.isFinite }) else {
            throw SigmaError.invalid("Для двух выборок нужны положительные дисперсии и не менее двух наблюдений в каждой.")
        }
        guard options.significance > 0, options.significance < 1, options.confidence > 0,
              options.confidence < 1, options.hypothesis.value > 0,
              options.hypothesis.value.isFinite else {
            throw SigmaError.invalid("Укажите положительное отношение при H₀ и уровень доверия между 0 и 100%.")
        }
        let fOnly = options.useF || first.observations == nil || second.observations == nil
        let ratio = first.varianceRatio(to: second)
        let sdRatio = first.deviationRatio(to: second)
        let estimates: [Inference]
        let individual: [(Double?, Double?)]
        func limit(_ sample: OneVariance.Sample, _ factor: Double) -> Double? {
            let value = options.standardDeviation ? sample.deviation * sqrt(factor)
                : exp(sample.logVariance + log(factor))
            return value > 0 && value.isFinite ? value : nil
        }
        if fOnly {
            estimates = [try fTest(first, second, ratio: ratio, options: options, cancellation: cancellation)]
            individual = try [first, second].map { sample in
                let df = Double(sample.count - 1)
                let tail = options.significance / 2
                return (try limit(sample, df / ChiSquare.quantile(tail, df: df, upperTail: true)),
                        try limit(sample, df / ChiSquare.quantile(tail, df: df)))
            }
        } else {
            guard let a = first.observations, let b = second.observations else { throw Statistics.rangeError }
            let gamma1 = try kurtosis(first)
            let gamma2 = try kurtosis(second)
            estimates = [bonett(n1: Double(first.count), n2: Double(second.count),
                                observed: ratio.isNormal ? log(ratio) : first.logVariance - second.logVariance,
                                gamma1: gamma1, gamma2: gamma2, options: options),
                         try levene(a, b, scaleX: first.deviation.binade, scaleY: second.deviation.binade,
                                    options: options, cancellation: cancellation)]
            let critical = -Statistics.normalQuantile(options.significance / 2)
            individual = zip([first, second], [gamma1, gamma2]).map { sample, kurtosis in
                let n = Double(sample.count)
                guard critical < n else { return (nil, nil) }
                let c = n / (n - critical)
                let error = sqrt((kurtosis - (n - 3) / n) / (n - 1))
                return (limit(sample, c * exp(-c * critical * error)),
                        limit(sample, c * exp(c * critical * error)))
            }
        }
        let scale = options.standardDeviation ? "σ" : "σ²"
        func numeric(_ value: Double?) -> Cell {
            guard let value, value.isFinite else { return .missing }
            return .number(value)
        }
        // A positive ratio may have an unrepresentable square. Do not report a rounded zero.
        func positive(_ value: Double?) -> Cell {
            guard let value, value > 0 else { return .missing }
            return numeric(value)
        }
        let estimate = positive(options.standardDeviation ? sdRatio : ratio)
        var tables: [MinitabProjectTable] = []
        if options.tables.contains(.statistics) {
            tables.append(.init(section: title, title: "Выборки",
                                headers: ["Выборка", "N", "Стандартное отклонение", "Дисперсия",
                                          "Нижняя граница для \(scale)", "Верхняя граница для \(scale)"],
                                rows: zip([first, second], individual).map { sample, range in
                [.text(sample.label), .number(Double(sample.count)), .number(sample.deviation),
                 sample.varianceCell, numeric(range.0), numeric(range.1)]
            }))
        }
        if options.tables.contains(.confidence) {
            tables.append(.init(section: title, title: "Доверительный интервал для отношения",
                                headers: ["Метод", "Отношение \(scale)", "Нижняя граница", "Верхняя граница"],
                                rows: estimates.map { [.text($0.name), estimate, positive($0.lower), positive($0.upper)] }))
        }
        if options.tables.contains(.test) {
            tables.append(.init(section: title, title: "Проверка гипотезы",
                                headers: ["Метод", "Статистика", "DF1", "DF2", "p-value"],
                                rows: estimates.map {
                [.text($0.name), numeric($0.statistic), .number($0.df1), numeric($0.df2), numeric($0.p)]
            }))
        }
        if options.tables.contains(.statistics) {
            tables.append(.init(section: title, title: "Отношения выборочных оценок",
                                headers: ["Отношение стандартных отклонений", "Отношение дисперсий"],
                                rows: [[positive(sdRatio), positive(ratio)]]))
        }
        let hypothesis = options.hypothesis
        let rate = hypothesis.usesStandardDeviation ? "σ₁ / σ₂" : "σ₁² / σ₂²"
        if options.tables.contains(.method) {
            tables.append(.init(section: title, title: "Гипотезы и уровень значимости",
                                headers: ["H₀", "H₁", "α"],
                                rows: [[.text("\(rate) = \(hypothesis.value)"),
                                        .text("\(rate) \(options.alternative.symbol) \(hypothesis.value)"),
                                        .number(options.significance)]]))
        }
        var warnings = OneVariance.Sample.warnings([first, second])
        if positive(ratio) == .missing {
            warnings.append("Отношение дисперсий выходит за числовой диапазон. Для сравнения используйте отношение стандартных отклонений.")
        }
        var result = AnalysisRun(title: title, worksheet: sheet.name, worksheetID: sheet.id,
                                 worksheetRevision: sheet.dataRevision, inputs: [first.label, second.label],
                                 parameters: warnings, metrics: [])
        if options.plots.contains(.summary) {
            let reference = options.standardDeviation == hypothesis.usesStandardDeviation ? hypothesis.value
                : (options.standardDeviation ? sqrt(hypothesis.value) : hypothesis.value * hypothesis.value)
            let limits = zip([first, second], individual).map { sample, limits in
                [Cell.text(sample.label), options.standardDeviation ? .number(sample.deviation) : sample.varianceCell,
                 numeric(limits.0), numeric(limits.1), .missing]
            }
            let ratios = estimates.map {
                [Cell.text($0.name), estimate, positive($0.lower), positive($0.upper), numeric($0.p)]
            }
            guard estimate != .missing else { throw Statistics.rangeError }
            tables += TwoVarianceSummary.tables(ratios: ratios, samples: limits, statistic: scale,
                                                confidence: options.confidence,
                                                reference: positive(reference))
        }
        if !options.plots.isEmpty {
            let samples = [first, second]
            var graphs: [MinitabProjectGraph] = []
            let values = samples.compactMap(\.observations)
            if values.count == 2 {
                if options.plots.contains(.summary) {
                    let groups = zip(samples, values).map { sample, data in
                        MinitabProjectGraph.Boxplot.Group(label: sample.label, count: data.count,
                                                         summary: BoxPlotSummary.fit(data), observations: data)
                    }
                    var graph = MinitabProjectGraph(title: "Диаграмма размаха выборок")
                    graph.boxplots = [.init(categoryAxis: "Выборка", valueAxis: valueAxis,
                                            panels: [.init(label: "", groups: groups)])]
                    graphs.append(graph)
                }
                if options.plots.contains(.histogram) {
                    let frequencies = try HistogramAnalysis.sharedFrequencies(values.flatMap { $0 })
                    let panels = try zip(samples, values).map { sample, data in
                        MinitabProjectGraph.Histogram.Panel(label: sample.label,
                            bins: try frequencies(data.map(Optional.some)), fit: [])
                    }
                    var graph = MinitabProjectGraph(title: "Гистограммы выборок")
                    graph.histograms = [.init(xAxis: valueAxis, yAxis: "Частота", panels: panels, sharedY: true)]
                    graphs.append(graph)
                }
                if options.plots.contains(.individual) {
                    var graph = MinitabProjectGraph(title: "График отдельных значений")
                    let groups = zip(samples, values).map { sample, data in
                        MinitabProjectGraph.IndividualValuePlot.Group(label: sample.label, values: data)
                    }
                    graph.individualValuePlots = [.init(categoryAxis: "Выборка", valueAxis: valueAxis,
                                                        panels: [.init(label: "", groups: groups)], showsMeanSymbols: false)]
                    graphs.append(graph)
                }
            } else if options.plots.contains(.individual) || options.plots.contains(.histogram) {
                throw SigmaError.invalid("Для гистограмм и графика отдельных значений нужны исходные наблюдения.")
            }
            guard graphs.allSatisfy(\.isValid) else { throw Statistics.rangeError }
            if !graphs.isEmpty { result.minitabGraphs = graphs }
        }
        result.minitabTables = tables
        result.minitabSourceColumns = columns
        result.minitabCommandLines = command
        return result
    }

    static func fTest(_ a: OneVariance.Sample, _ b: OneVariance.Sample, ratio: Double,
                      options: Options, cancellation: () throws -> Void) throws -> Inference {
        let n1 = Double(a.count - 1), n2 = Double(b.count - 1)
        let logRatio = ratio.isNormal ? log(ratio) : a.logVariance - b.logVariance
        let statistic = exp(logRatio - options.hypothesis.logVariance)
        let right = try Statistics.fSurvival(statistic, numeratorDF: n1, denominatorDF: n2)
        let left = try Statistics.fSurvival(1 / statistic, numeratorDF: n2, denominatorDF: n1)
        let tail = options.significance / (options.alternative == .twoSided ? 2 : 1)
        func upperQuantile(_ numerator: Double, _ denominator: Double) throws -> Double {
            var lo = 0.0, hi = 1.0
            for _ in 0..<192 {
                let mid = (lo + hi) / 2
                if mid == lo || mid == hi { break }
                if try StudentT.regularizedBeta(mid, a: denominator / 2, b: numerator / 2) >= tail { hi = mid }
                else { lo = mid }
            }
            let probability = (lo + hi) / 2
            return (1 - probability) / probability * denominator / numerator
        }
        let rough = pValue(left: left, right: right, options.alternative)
        if rough > 0, rough < 1, abs(rough - options.significance) <= 1e-8 * options.significance {
            return try refinedF(a, b, options: options, quantile: upperQuantile, cancellation: cancellation)
        }
        func bound(_ factor: Double) -> Double {
            if options.standardDeviation { return a.deviationRatio(to: b) * sqrt(factor) }
            return ratio.isNormal ? ratio * factor : exp(logRatio + log(factor))
        }
        return Inference(name: "F-тест",
                         lower: options.alternative == .less ? nil : try bound(1 / upperQuantile(n1, n2)),
                         upper: options.alternative == .greater ? nil : try bound(upperQuantile(n2, n1)),
                         statistic: statistic, df1: n1, df2: n2, p: rough)
    }

    private static func weighted(_ total: Statistics.Expansion, _ factor: Double) -> Statistics.Expansion {
        var result = Statistics.Expansion()
        for part in total.parts { result.addProduct(part, factor) }
        return result
    }

    // Keep n·Σx² − (Σx)² as an expansion until the two divisors and the
    // null hypothesis have been applied. Rounding either SD loses exact ties.
    private static func squares(_ sample: OneVariance.Sample,
                                cancellation: () throws -> Void) throws -> Statistics.Expansion {
        let scale = sample.deviation.binade
        var squares = Statistics.Expansion(), sum = Statistics.Expansion()
        guard let values = sample.observations else {
            if !sample.suppliedDeviation, let variance = sample.variance {
                squares.add(variance / scale / scale)
            } else {
                squares.addProduct(sample.deviation / scale, sample.deviation / scale)
            }
            return weighted(weighted(squares, Double(sample.count - 1)), Double(sample.count))
        }
        for (i, value) in values.enumerated() {
            if i.isMultiple(of: 1024) { try cancellation() }
            let v = value / scale
            sum.add(v)
            squares.addProduct(v, v)
        }
        var result = weighted(squares, Double(sample.count))
        for u in sum.parts {
            for v in sum.parts { result.addProduct(-u, v) }
        }
        return result
    }

    // For integral beta parameters the short finite sum avoids a log/exp
    // round trip at an exact decimal threshold. With two df it has one term.
    private static func fTail(_ lhs: Statistics.Expansion, _ rhs: Statistics.Expansion,
                              m: Int, n: Int, fallback: Decimal) -> Decimal {
        let x = EqualVariances.decimal(lhs), y = EqualVariances.decimal(rhs)
        if m == n, x == y { return 0.5 }
        guard (m + n <= 128 && (m.isMultiple(of: 2) || n.isMultiple(of: 2)))
                || (m == 2 && fallback < 0.5) || (n == 2 && fallback > 0.5) else { return fallback }
        let reverse = m + n > 128 ? n == 2 : n.isMultiple(of: 2) && (x > y || !m.isMultiple(of: 2))
        let (r, s) = reverse ? (n, m) : (m, n)
        var denominator = lhs
        for part in rhs.parts { denominator.add(part) }
        let numerator = x > y ? rhs : lhs
        // Form the residual in the original binary units before division.
        let unit = 1e15
        let digits = (numerator.leading / denominator.leading * unit).rounded()
        var residue = weighted(numerator, unit)
        for part in denominator.parts { residue.addProduct(-digits, part) }
        let correction = EqualVariances.quotient(EqualVariances.decimal(residue), EqualVariances.decimal(denominator))
        let small = (Decimal(Int64(digits)) + correction) / Decimal(Int64(unit))
        let (v, w) = reverse == (x > y) ? (small, 1 - small) : (1 - small, small)
        var term = Decimal(1), sum = term
        for i in 1..<(r / 2) {
            term = term * v * Decimal(s + 2 * i - 2) / Decimal(2 * i)
            if sum + term == sum { break }
            sum += term
        }
        var answer = pow(w, s / 2) * sum
        if !s.isMultiple(of: 2) {
            var root = Statistics.decimalRoot(w)
            root += (w - root * root) / (2 * root)
            answer *= root
        }
        return reverse ? 1 - answer : answer
    }

    private static func refinedF(_ a: OneVariance.Sample, _ b: OneVariance.Sample, options: Options,
                                 quantile: (Double, Double) throws -> Double,
                                 cancellation: () throws -> Void) throws -> Inference {
        try cancellation()
        let m = a.count - 1, n = b.count - 1
        let h = options.hypothesis
        let shift = a.deviation.exponent - b.deviation.exponent
        let exponent = 2 * shift - (h.usesStandardDeviation ? 2 : 1) * h.value.exponent
        guard abs(exponent) <= 192, m <= Int.max - n - 2 else { throw Statistics.rangeError }
        let a1 = try weighted(squares(a, cancellation: cancellation), Double(b.count))
        let b1 = try weighted(squares(b, cancellation: cancellation), Double(a.count))
        let ss1 = EqualVariances.decimal(a1), ss2 = EqualVariances.decimal(b1)
        let lhs = weighted(a1, Double(sign: .plus, exponent: max(0, exponent), significand: 1))
        var rhs = weighted(b1, Double(sign: .plus, exponent: max(0, -exponent), significand: h.value.significand))
        if h.usesStandardDeviation { rhs = weighted(rhs, h.value.significand) }
        let test = try EqualVariances.fBoundary(between: EqualVariances.decimal(lhs), within: EqualVariances.decimal(rhs),
                                               m: m, n: n, alpha: options.alpha, cancellation: cancellation)
        guard let approx = test.area else { throw Statistics.rangeError }
        let sf = fTail(lhs, rhs, m: m, n: n, fallback: approx)
        guard !sf.isNaN, (0...1).contains(sf) else { throw Statistics.rangeError }
        let p: Decimal = switch options.alternative {
        case .twoSided: 2 * min(sf, 1 - sf)
        case .less: 1 - sf
        case .greater: sf
        }
        let result = try EqualVariances.probability(p, alpha: options.alpha)
        let level = options.alternative == .twoSided ? options.alpha / 2 : options.alpha
        let observed = (ss1 * Decimal(n)) / (ss2 * Decimal(m))
        func limit(upper: Bool) throws -> Double {
            let (d1, d2) = upper ? (n, m) : (m, n)
            let q = EqualVariances.decimal(try quantile(Double(d1), Double(d2)))
            let edge = try EqualVariances.fBoundary(between: q * Decimal(d1), within: Decimal(d2),
                                                   m: d1, n: d2, alpha: level, cancellation: cancellation)
            guard let area = edge.area, let slope = edge.slope, slope > 0 else { throw Statistics.rangeError }
            let critical = q * (1 + (area - level) / slope)
            let value = upper ? observed * critical : observed / critical
            let sd = options.standardDeviation
            guard let number = Double((sd ? Statistics.decimalRoot(value) : value).description) else {
                throw Statistics.rangeError
            }
            let rounded = Double(sign: .plus, exponent: sd ? shift : shift * 2, significand: number)
            let reference = sd == h.usesStandardDeviation ? h.value : (sd ? sqrt(h.value) : h.value * h.value)
            let side = upper ? 1 - sf : sf
            if side == level { return reference }
            // A rounded endpoint must not hide a strict exclusion of H0.
            if rounded == reference, reference.isFinite, reference > 0, side < level {
                return upper ? rounded.nextDown : rounded.nextUp
            }
            return rounded
        }
        return Inference(name: "F-тест",
                         lower: options.alternative == .less ? nil : try limit(upper: false),
                         upper: options.alternative == .greater ? nil : try limit(upper: true),
                         statistic: test.statistic, df1: Double(m), df2: Double(n), p: result)
    }

    static func kurtosis(_ sample: OneVariance.Sample) throws -> Double {
        guard let (values, deviation) = sample.momentData else { throw Statistics.rangeError }
        return try kurtosis(values, deviation: deviation)
    }

    static func kurtosis(_ values: [Double], deviation: Double) throws -> Double {
        let n = Double(values.count)
        let trim = values.count > 5 ? n / (2 * sqrt(n - 4)) : 0
        let whole = Int(trim)
        let ordered = values.sorted()
        let kept = Array(ordered.dropFirst(whole).dropLast(whole))
        let (mean, residual) = try Statistics.sampleCenter(kept)
        let fraction = trim - Double(whole)
        let left = (mean - ordered[whole]) + residual
        let right = (mean - ordered[ordered.count - whole - 1]) + residual
        let correction = residual + fraction * (left + right) / (n - 2 * trim)
        return n / ((n - 1) * (n - 1)) * values.reduce(0.0) { $0 + pow((($1 - mean) - correction) / deviation, 4) }
    }

    // Stage reports only need p. Keep the two deviations in worksheet units:
    // their squares can round to zero or overflow even when the ratio is ordinary.
    static func bonettProbability(_ x: [Double], _ y: [Double], deviations: (Double?, Double?),
                                  alternative: Alternative) throws -> Double? {
        guard let a = deviations.0, let b = deviations.1, a > 0, b > 0 else { return nil }
        let ratio = a / b
        let observed = 2 * (ratio.isNormal ? log(ratio) : log(a) - log(b))
        return try bonett(n1: Double(x.count), n2: Double(y.count), observed: observed,
                          gamma1: kurtosis(x, deviation: a), gamma2: kurtosis(y, deviation: b),
                          options: .init(alternative: alternative)).p
    }

    static func bonett(n1: Double, n2: Double, observed: Double, gamma1: Double, gamma2: Double,
                       options: Options) -> Inference {
        let r1 = (n1 - 3) / n1, r2 = (n2 - 3) / n2

        func fromKurtosis(_ gamma: Double) -> Double {
            sqrt(max(0, (gamma - r1) / (n1 - 1) + (gamma - r2) / (n2 - 1)))
        }
        func standardError(at logRatio: Double) -> Double {
            let x = logRatio - observed + log((n2 - 1) / (n1 - 1))
            let a = 1 / (1 + exp(x)), b = 1 / (1 + exp(-x))
            return fromKurtosis((n1 + n2) * (gamma1 / n1 * a * a + gamma2 / n2 * b * b))
        }

        let null = options.hypothesis.logVariance
        let nullSE = standardError(at: null)
        let critical = -Statistics.normalQuantile(options.significance / (options.alternative == .twoSided ? 2 : 1))
        let maxSE = fromKurtosis((n1 + n2) * max(gamma1 / n1, gamma2 / n2))
        func equalizer(_ z: Double, _ a: Double, _ b: Double) -> Double {
            log1p(-z / b) - log1p(-z / a)
        }
        func bound(_ direction: Double) -> Double? {
            guard critical < min(n1, n2), maxSE.isFinite else { return nil }
            let center = observed + equalizer(critical, n1, n2)
            var lo = 0.0, hi = abs(critical) * maxSE
            for _ in 0..<64 {
                let mid = (lo + hi) / 2
                let logRatio = center + direction * (critical < 0 ? -mid : mid)
                if mid < abs(critical) * standardError(at: logRatio) { lo = mid } else { hi = mid }
            }
            let limit = center + direction * (critical < 0 ? -1 : 1) * (lo + hi) / 2
            return exp(options.standardDeviation ? limit / 2 : limit)
        }
        var statistic: Double?
        var p: Double?
        if nullSE > 0, nullSE.isFinite {
            if n1 == n2 {
                let z = (observed - null) / nullSE
                statistic = z * z
                p = pValue(left: erfc(-z / sqrt(2)) / 2, right: erfc(z / sqrt(2)) / 2, options.alternative)
            } else {
                // Invert the lower limit; swapping the samples gives the upper-limit probability.
                let right = erfc(bonettRoot(n1, n2, logRatio: observed - null, error: nullSE) / sqrt(2)) / 2
                let left = erfc(bonettRoot(n2, n1, logRatio: null - observed, error: nullSE) / sqrt(2)) / 2
                p = pValue(left: left, right: right, options.alternative)
            }
        }
        return Inference(name: "Бонетт", lower: options.alternative == .less ? nil : bound(-1),
                         upper: options.alternative == .greater ? nil : bound(1),
                         statistic: statistic, df1: 1, df2: nil, p: p)
    }

    static func bonettRoot(_ a: Double, _ b: Double, logRatio: Double, error: Double) -> Double {
        var low = -39.0
        var high = min(39, min(a, b).nextDown)
        if a < b {
            let gap = b - a
            high = min(high, a - (2 * gap / error) / (sqrt(gap * gap + 4 * gap / error) + gap))
        }
        func equation(_ z: Double) -> Double { logRatio + log1p(-z / b) - log1p(-z / a) - z * error }
        if equation(high) > 0 { return .infinity }
        if equation(low) < 0 { return -.infinity }
        for _ in 0..<64 {
            let mid = (low + high) / 2
            if equation(mid) > 0 { low = mid } else { high = mid }
        }
        return (low + high) / 2
    }

    static func leveneDeviations(_ values: [Double], scale: Double) throws
        -> (count: Int, mean: Double, variance: Double, residual: Double, spread: Double) {
        let sorted = values.sorted()
        // Subtract before averaging the middle pair. Their midpoint may round to one endpoint.
        let low = sorted[(sorted.count - 1) / 2] / scale, high = sorted[sorted.count / 2] / scale
        // The middle half-gap is common to all deviations. Adding it to
        // each observation can erase their spread or double the variance.
        let offsets = values.map { value in
            let z = value / scale
            return z <= low ? low - z : z - high
        }
        let (summary, residual) = try Statistics.sampleMoments(offsets)
        let (mean, lowPart) = Statistics.sumParts([high / 2, -low / 2, summary.mean, residual])
        let spread = max(low - sorted[0] / scale, sorted[sorted.count - 1] / scale - high)
        return (summary.count, mean, summary.variance, lowPart, spread)
    }

    private static func levene(_ a: [Double], _ b: [Double], scaleX: Double, scaleY: Double,
                               options: Options, cancellation: () throws -> Void) throws -> Inference {
        // A single unit can erase the smaller sample's variance before applying H₀.
        let x = try leveneDeviations(a, scale: scaleX), y = try leveneDeviations(b, scale: scaleY)
        let shift = scaleX.exponent - scaleY.exponent
        let n1 = Double(a.count), n2 = Double(b.count), df = n1 + n2 - 2
        let v1 = x.variance * ((n1 - 1) / df) * (1 / n1 + 1 / n2)
        let v2 = y.variance * ((n2 - 1) / df) * (1 / n1 + 1 / n2)
        let h = options.hypothesis
        let ratio = h.usesStandardDeviation ? h.value : sqrt(h.value)
        // Divide both terms by a power of two, not by a rounded reciprocal of H₀.
        // The contrast can be much smaller than either rounded mean.
        let power = max(0, ratio.exponent - shift)
        let wx = Double(sign: .plus, exponent: -power, significand: 1)
        let wy = Double(sign: .plus, exponent: -power - shift, significand: ratio)
        var rootError = 0.0
        if !h.usesStandardDeviation {
            // Recover the low part of sqrt(H₀) without squaring a tiny root in worksheet units.
            let r = ratio.significand
            let square = Double(sign: .plus, exponent: h.value.exponent - 2 * ratio.exponent,
                                significand: h.value.significand)
            rootError = square.addingProduct(-r, r) / (2 * square)
        }
        let delta = (wx * x.mean).addingProduct(-wy, y.mean)
        let correction = (wx * x.residual).addingProduct(-wy, y.residual + rootError * y.mean)
        let error = hypot(wx * sqrt(v1), wy * sqrt(v2))
        let score = error > 0 ? (delta + correction) / error : nil
        var statistic = score.map { $0 * $0 }
        var p = try score.map {
            try pValue(left: StudentT.survival(-$0, df: df), right: StudentT.survival($0, df: df), options.alternative)
        }
        // A tiny standard error can amplify the last bits of sqrt(H0)
        // enough to move even a seemingly distant p across the cutoff.
        let small = 64 * Double.ulpOfOne * max(wx * x.mean, wy * y.mean)
        // Keep the full exponent range of Double for a large F or a
        // tiny tail far from the decision boundary.
        let spread = max(wx * x.spread, wy * y.spread)
        let cancellationRisk = error < small && spread > 0 && abs(delta + correction) < min(small, spread * 0x1p20)
        let nearLevel = p.map { $0 > 0 && $0 < 1 && abs($0 - options.significance) <= 1e-8 * options.significance }
        if cancellationRisk || nearLevel == true {
            let refined = try EqualVariances.leveneBoundary([a, b], scales: [scaleX, scaleY], alpha: options.alpha,
                                                            hypothesis: h, alternative: options.alternative,
                                                            cancellation: cancellation)
            statistic = refined.statistic
            p = refined.p
        }
        let probability = options.significance / (options.alternative == .twoSided ? 2 : 1)
        let critical = try StudentT.inverseSurvival(probability, df: df)
        func lower(_ mean1: Double, _ mean2: Double, _ variance1: Double, _ variance2: Double) -> Double? {
            guard mean1 > critical * sqrt(variance1) else { return nil }
            let c = (mean1 - critical * sqrt(variance1)) * (mean1 + critical * sqrt(variance1))
            // The discriminant has fourth-power units. Compute its square
            // root directly so a change of units cannot erase a finite limit.
            let root = hypot(sqrt(variance2) * sqrt(c), sqrt(variance1) * mean2)
            let denominator = mean1 * mean2 + critical * root
            return denominator > 0 ? c / denominator : nil
        }
        let lo = options.alternative == .less ? nil : lower(x.mean, y.mean, v1, v2)
        let hi = options.alternative == .greater ? nil : lower(y.mean, x.mean, v2, v1).map { 1 / $0 }
        func bound(_ value: Double) -> Double {
            let sd = Double(sign: .plus, exponent: shift, significand: value)
            return options.standardDeviation ? sd : sd * sd
        }
        return Inference(name: "Левен", lower: lo.map(bound), upper: hi.map(bound),
                         statistic: statistic, df1: 1, df2: df, p: p)
    }

    private static func pValue(left: Double, right: Double, _ direction: Alternative) -> Double {
        switch direction {
        case .twoSided: min(1, 2 * min(left, right))
        case .less: left
        case .greater: right
        }
    }
}

public struct TwoVarianceSummary: Equatable, Sendable {
    public struct Interval: Equatable, Sendable {
        public let label: String
        public let estimate: Double
        public let lower: Double?
        public let upper: Double?
        public let p: Double?
    }

    public let ratios: [Interval]
    public let samples: [Interval]
    public let confidence: Double
    public let statistic: String
    public let reference: Double?
    private let level: Double?

    public func probabilityText(_ p: Double) -> String {
        MinitabProjectTable.inferenceProbability(p, level: level)
    }

    private static let section = "Craft SigmaTab · Сводный график двух дисперсий"
    private static let ratioTitle = "Интервалы отношения"
    private static let sampleTitle = "Интервалы выборок"
    private static let headers = ["Название", "Оценка", "Нижняя граница", "Верхняя граница", "p-value",
                                  "Уровень доверия", "Показатель", "Отношение при H₀"]

    public static func isPlotTable(_ table: MinitabProjectTable) -> Bool { table.section == section }

    static func tables(ratios: [[Cell]], samples: [[Cell]], statistic: String, confidence: Double,
                       reference: Cell) -> [MinitabProjectTable] {
        [(ratioTitle, ratios), (sampleTitle, samples)].map { title, rows in
            .init(section: section, title: title, headers: headers,
                  rows: rows.map { $0 + [.number(confidence), .text(statistic), reference] })
        }
    }

    init?(tables: [MinitabProjectTable]) {
        let data = tables.filter(Self.isPlotTable)
        guard data.count == 2, let ratios = data.first(where: { $0.title == Self.ratioTitle }),
              let samples = data.first(where: { $0.title == Self.sampleTitle }),
              data.allSatisfy({ $0.headers == Self.headers }),
              (1...2).contains(ratios.rows.count), samples.rows.count == 2,
              let first = ratios.rows.first, first.count == Self.headers.count,
              let confidence = first[5].number, confidence > 0, confidence < 1,
              case .text(let statistic) = first[6], statistic == "σ" || statistic == "σ²",
              first[7].number.map({ $0.isFinite && $0 >= 0 }) != false else { return nil }
        func intervals(_ rows: [[Cell]]) -> [Interval]? {
            let intervals = rows.compactMap { row -> Interval? in
                guard row.count == Self.headers.count, row.suffix(3) == first.suffix(3),
                      case .text(let label) = row[0], let estimate = row[1].number,
                      estimate.isFinite, estimate >= 0,
                      row[2...3].compactMap(\.number).allSatisfy({ $0.isFinite && $0 >= 0 }),
                      (row[2].number ?? 0) <= (row[3].number ?? .infinity),
                      row[4].number.map({ (0...1).contains($0) }) != false else { return nil }
                return .init(label: label, estimate: estimate, lower: row[2].number, upper: row[3].number, p: row[4].number)
            }
            return intervals.count == rows.count ? intervals : nil
        }
        guard let ratioIntervals = intervals(ratios.rows), let sampleIntervals = intervals(samples.rows) else { return nil }
        self.level = MinitabProjectTable.varianceLevel(in: tables)
        self.ratios = ratioIntervals
        self.samples = sampleIntervals
        self.confidence = confidence
        self.statistic = statistic
        self.reference = first[7].number
    }
}
