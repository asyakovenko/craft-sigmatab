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
        var alpha = Decimal(5) / 100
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
        guard samples.count >= 2, samples.allSatisfy({ $0.count >= 2 && $0.deviation.isFinite && $0.deviation > 0 }) else {
            throw SigmaError.invalid("Нужны как минимум две группы с положительной дисперсией и двумя наблюдениями в каждой.")
        }
        guard let alpha = Double(options.alpha.description), alpha > 0, alpha < 1,
              let confidence = Double((1 - options.alpha).description), confidence > 0, confidence < 1 else {
            throw SigmaError.invalid("Уровень доверия должен быть между 0 и 100%.")
        }
        let counts = samples.map { Double($0.count) }
        let deviations = samples.map(\.deviation)
        let logs = samples.map(\.logVariance)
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
                let test = try TwoVariances.fTest(samples[0], samples[1], ratio: samples[0].varianceRatio(to: samples[1]),
                                                   options: .init(alpha: options.alpha), cancellation: cancellation)
                tests = [(test.name, test.statistic, test.df1, test.df2, test.p)]
            } else {
                tests = [try bartlett(samples, alpha: options.alpha, cancellation: cancellation)]
            }
            stored[.normalP] = [vector("p-value · нормальный критерий", [cell(tests[0].p)])]
        } else {
            let gamma = try samples.map { sample in
                try cancellation()
                return try TwoVariances.kurtosis(sample)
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
            let levene = try levene(observations, scale: deviations.max()!.binade, counts: counts,
                                    groupDF: groupDF, totalDF: totalDF, alpha: options.alpha, cancellation: cancellation)
            tests = [("Множественные сравнения", nil, nil, nil, multiple.p), levene]
            stored[.comparison] = storeLimits(comparisons, "Интервал множественного сравнения")
            stored[.multipleP] = [vector("p-value · множественные сравнения", [cell(multiple.p)])]
            stored[.leveneP] = [vector("p-value · Левен", [cell(levene.p)])]
        }
        stored[.deviations] = [vector("Стандартное отклонение", deviations.map(Cell.number))]
        stored[.variances] = [vector("Дисперсия", samples.map(\.varianceCell))]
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
                              parameters: OneVariance.Sample.warnings(samples), metrics: [])
        run.minitabTables = tables
        run.minitabCommandLines = command
        run.minitabSourceColumns = columns
        var graphs: [MinitabProjectGraph] = []
        let categories = factors.joined(separator: " · ")
        if options.plots.contains(.summary) {
            let limits = options.normal ? bonferroni : comparisons
            let groups = samples.indices.map { i -> MinitabProjectGraph.IndividualValuePlot.Group in
                let interval = MinitabProjectGraph.ConfidenceInterval(lower: cell(limits[i].lower).number,
                                    upper: cell(limits[i].upper).number, level: confidence)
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

    static func scaled(_ value: Decimal, by exponent: Int) -> Decimal {
        // Negative powers evaluated directly can lose the low bits.
        let power = pow(Decimal(2), abs(exponent))
        return exponent < 0 ? value / power : value * power
    }

    static func decimal(_ total: Statistics.Expansion) -> Decimal {
        var result = Decimal(0)
        // The scaled sums of squares are at least of order one. Parts
        // below 2^-160 cannot affect even the 38-digit Decimal result.
        for part in total.parts.reversed() { result += decimal(part) }
        return result
    }

    static func decimal(_ part: Double) -> Decimal {
        guard part.exponent >= -160 else { return 0 }
        let significand = Decimal(Int64(part.significand * 0x1p52))
        let value = scaled(significand, by: part.exponent - 52)
        return part < 0 ? -value : value
    }

    static let pi = Decimal(string: "3.141592653589793238462643383279502884", locale: Locale(identifier: "en_US_POSIX"))!
    private static let ln2 = Decimal(string: "0.693147180559945309417232121458176568", locale: Locale(identifier: "en_US_POSIX"))!

    static func logarithm(_ value: Decimal, shift: Int, subtractLinear: Bool = false) throws -> Decimal {
        guard !value.isNaN, value > 0 else { throw Statistics.rangeError }
        var x = value, exponent = shift
        while x > 1.5 { x /= 2; exponent += 1 }
        while x < 0.75 { x *= 2; exponent -= 1 }
        // log(x) = 2 atanh(u), |u| <= 1/5 after range reduction.
        let u = (x - 1) / (x + 1), square = u * u
        // Horner form avoids raising a tiny u to powers beyond the
        // Decimal exponent range. Only the leading term survives then.
        var sum = Decimal(0)
        if square > Decimal(sign: .plus, exponent: -36, significand: 1) {
            for odd in stride(from: 55, through: 3, by: -2) {
                sum = 1 / Decimal(odd) + square * sum
            }
            sum = square * (u * sum)
        }
        // For t near one the linear term in log(t) cancels from the
        // weighted sum. Evaluate log(t) - (t - 1) starting at u².
        if subtractLinear && exponent == 0 { return 2 * (sum - square / (1 - u)) }
        let log = Decimal(exponent) * ln2 + 2 * (u + sum)
        if !subtractLinear { return log }
        let t = exponent < -192 ? 0 : scaled(x, by: exponent)
        return log - (t - 1)
    }

    static func exponential(_ logFactor: Decimal) -> Decimal {
        var x = logFactor, halvings = 0
        while x < -0.5 { x /= 2; halvings += 1 }
        var factor = Decimal(1), term = factor
        for i in 1...36 {
            term *= x / Decimal(i)
            let next = factor + term
            if next == factor { break }
            factor = next
        }
        for _ in 0..<halvings { factor *= factor }
        return factor
    }

    static func probability(_ tail: Decimal, alpha: Decimal) throws -> Double {
        guard let rounded = Double(tail.description), (0...1).contains(rounded) else { throw Statistics.rangeError }
        // A strict rejection must not become equality in a binary64 cell.
        return rounded == Double(alpha.description) && tail < alpha ? rounded.nextDown : rounded
    }

    // Scale by a power of two per group. Only the short expansions of the
    // totals need Decimal precision, not the individual observations.
    static func sumOfSquares(_ sample: OneVariance.Sample, cancellation: () throws -> Void) throws -> Decimal {
        let scale = sample.deviation.binade
        guard let values = sample.observations, !values.isEmpty else {
            var squares = Statistics.Expansion()
            // Summarised samples already supply the variance or its root.
            if !sample.suppliedDeviation, let variance = sample.variance {
                squares.add(variance / scale / scale)
            } else {
                squares.addProduct(sample.deviation / scale, sample.deviation / scale)
            }
            return decimal(squares) * Decimal(sample.count - 1)
        }
        return try sumOfSquares(values, scale: scale, cancellation: cancellation)
    }

    static func sumOfSquares(_ values: [Double], scale: Double, cancellation: () throws -> Void) throws -> Decimal {
        guard let first = values.first else { return 0 }
        var sum = Statistics.Expansion(), squares = Statistics.Expansion()
        let origin = first / scale
        // A constant group can be arbitrarily far from the pooled scale.
        if !origin.isFinite {
            try cancellation()
            guard values.allSatisfy({ $0 == first }) else { throw Statistics.rangeError }
            return 0
        }
        for (i, observation) in values.enumerated() {
            if i.isMultiple(of: 1024) { try cancellation() }
            let x = observation / scale
            let high = x - origin
            let low = abs(x) > abs(origin) ? (x - high) - origin : (-origin - high) + x
            sum.add(high)
            squares.addProduct(high, high)
            if low != 0 {
                sum.add(low)
                squares.addProduct(2 * high, low)
                squares.addProduct(low, low)
            }
        }
        let total = decimal(sum)
        return decimal(squares) - total * total / Decimal(values.count)
    }

    private static func bartlett(_ samples: [OneVariance.Sample], alpha: Decimal,
                                 cancellation: () throws -> Void) throws -> Test {
        let peak = samples.map { $0.deviation.exponent }.max()!
        var pooled = Decimal(0), weight = Decimal(0), correction = Decimal(0)
        var groups: [(df: Decimal, variance: Decimal, shift: Int)] = []
        for sample in samples {
            try cancellation()
            let df = Decimal(sample.count - 1)
            let shift = 2 * (sample.deviation.exponent - peak)
            let ss = try sumOfSquares(sample, cancellation: cancellation)
            groups.append((df, ss / df, shift))
            // Smaller terms cannot contribute at Decimal precision in the
            // pooled sum. Their logarithms still contribute in full below.
            if shift >= -192 { pooled += ss / pow(Decimal(2), -shift) }
            correction += 1 / df
            weight += df
        }
        let degrees = samples.count - 1
        let variance = pooled / weight
        var ratio = Decimal(0)
        for group in groups {
            try cancellation()
            ratio -= try group.df * logarithm(group.variance / variance, shift: group.shift, subtractLinear: true)
        }
        let divisor = 1 + (correction - 1 / weight) / Decimal(3 * degrees)
        guard !ratio.isNaN else { throw Statistics.rangeError }
        let statistic = max(0, ratio / divisor)
        guard let b = Double(statistic.description), b.isFinite else { throw Statistics.rangeError }
        let estimate = try ChiSquare.survival(b, df: degrees)
        guard let level = Double(alpha.description) else { throw Statistics.rangeError }
        // Preserve the usual direct upper tail away from a decision boundary.
        // Close to it, evaluate the lower gamma series before rounding B.
        if estimate == 0 || estimate == 1 || abs(estimate - level) > 1e-8 * level {
            return ("Бартлетт", b, Double(degrees), nil, estimate)
        }
        let p = try chiSquareBoundary(statistic, degrees: degrees, alpha: alpha, lowerTail: false, cancellation: cancellation)
        return ("Бартлетт", b, Double(degrees), nil, p)
    }

    // Accumulate Gamma(k/2) by recurrence and rescale the product
    // in powers of two to avoid overflow for large groups.
    private static func logGamma(_ twice: Int, cancellation: () throws -> Void) throws -> Decimal {
        // For z >= 1024 the next Stirling term is below 5e-42.
        // Avoid thousands of recurrence steps for large summary counts.
        if twice >= 2048 {
            try cancellation()
            let z = Decimal(twice) / 2
            let t = 1 / (z * z)
            var c = -Decimal(691) / 360360
            c = 1 / Decimal(1188) + t * c
            c = -1 / Decimal(1680) + t * c
            c = 1 / Decimal(1260) + t * c
            c = -1 / Decimal(360) + t * c
            c = 1 / Decimal(12) + t * c
            return try (z - 0.5) * logarithm(z, shift: 0) - z + logarithm(2 * pi, shift: 0) / 2 + c / z
        }
        var product = Decimal(1), shift = 0
        for k in stride(from: twice.isMultiple(of: 2) ? 2 : 1, to: twice, by: 2) {
            if k % 1024 < 2 { try cancellation() }
            product *= Decimal(k) / 2
            if product > Decimal(sign: .plus, exponent: 30, significand: 1) {
                product /= pow(Decimal(2), 96)
                shift += 96
            }
        }
        let base = twice.isMultiple(of: 2) ? 0 : try logarithm(pi, shift: 0) / 2
        return try base + logarithm(product, shift: shift)
    }

    static func chiSquareBoundary(_ statistic: Decimal, degrees: Int, alpha: Decimal, lowerTail: Bool,
                                  cancellation: () throws -> Void) throws -> Double {
        // log(exp(-y) y^a / Gamma(a+1)), y = B/2, a = degrees/2.
        let logFactor = try -statistic / 2 + Decimal(degrees) / 2 * logarithm(statistic, shift: -1)
            - logGamma(degrees + 2, cancellation: cancellation)
        let factor = exponential(logFactor)
        var lower = factor
        var term = factor
        for i in 1...10_000 {
            term *= statistic / Decimal(degrees + 2 * i)
            let next = lower + term
            if next == lower {
                return try probability(lowerTail ? lower : 1 - lower, alpha: alpha)
            }
            lower = next
        }
        throw SigmaError.invalid("Расчёт распределения χ² не сошёлся.")
    }

    static func leveneBoundary(_ groups: [[Double]], scales: [Double], alpha: Decimal,
                               hypothesis: OneVariance.Hypothesis? = nil, alternative: Alternative = .twoSided,
                               cancellation: () throws -> Void) throws -> (statistic: Double, p: Double) {
        guard groups.count == scales.count, groups.count >= 2 else { throw Statistics.rangeError }
        var weights = Array(repeating: 1.0, count: groups.count)
        var varianceWeight: Double?
        if let h = hypothesis {
            // TWOVARIANCES compares the first spread with r times the
            // second. Keep both scale factors <= 2 even for extreme H0.
            guard groups.count == 2 else { throw Statistics.rangeError }
            let r = h.usesStandardDeviation ? h.value : sqrt(h.value)
            let shift = scales[1].exponent + r.exponent - scales[0].exponent
            weights[0] = Double(sign: .plus, exponent: min(0, -shift), significand: 1)
            weights[1] = Double(sign: .plus, exponent: min(0, shift), significand: r.significand)
            if !h.usesStandardDeviation {
                varianceWeight = Double(sign: .plus, exponent: h.value.exponent - 2 * r.exponent + 2 * min(0, shift),
                                        significand: h.value.significand)
            }
        }
        // A common median half-gap can exceed the variation of the
        // distances by hundreds of bits. Subtract it in binary expansions,
        // then convert to Decimal in units of the remaining variation.
        var centers: [(low: Double, high: Double, gap: Statistics.Expansion)] = []
        var spread = 0.0
        for (index, group) in groups.enumerated() {
            try cancellation()
            let x = group.sorted(), scale = scales[index]
            let low = x[(x.count - 1) / 2] / scale, high = x[x.count / 2] / scale
            var gap = Statistics.Expansion()
            gap.add(high)
            gap.add(-low)
            centers.append((low, high, gap))
            spread = max(spread, low - x[0] / scale, x[x.count - 1] / scale - high)
        }
        guard spread.isFinite, spread > 0 else { throw Statistics.rangeError }
        let unit = spread.binade
        var means: [(count: Decimal, mean: Decimal)] = []
        var total = Decimal(0), within = Decimal(0), weight = Decimal(0)
        for (index, group) in groups.enumerated() {
            let (low, high, gap) = centers[index]
            var factor = decimal(weights[index])
            var difference = Statistics.Expansion()
            var divisor = Decimal(1)
            if index > 0 {
                let first = centers[0].gap
                if let square = varianceWeight, square > 0, factor > 0 {
                    // For VTEST rationalise sqrt(H0)*gap - first. Even
                    // a refined root can lose the sign of this contrast.
                    factor = (factor + decimal(square) / factor) / 2
                    divisor = decimal(gap) * factor + decimal(first) * decimal(weights[0])
                    func addSquare(_ width: Statistics.Expansion, weight: Double) {
                        var squared = Statistics.Expansion()
                        for a in width.parts {
                            for b in width.parts { squared.addProduct(a, b) }
                        }
                        for part in squared.parts { difference.addProduct(part, weight) }
                    }
                    addSquare(gap, weight: square)
                    addSquare(first, weight: -weights[0] * weights[0])
                } else {
                    for part in gap.parts { difference.addProduct(part, weights[index]) }
                    for part in first.parts { difference.addProduct(part, -weights[0]) }
                }
            }
            var shift = Decimal(0)
            for part in difference.parts.reversed() {
                guard (part / unit).isFinite else { throw Statistics.rangeError }
                shift += decimal(part / unit)
            }
            if divisor > 0 { shift /= divisor }
            let n = Decimal(group.count)
            var sum = Decimal(0), squares = Decimal(0)
            for (i, value) in group.enumerated() {
                if i.isMultiple(of: 1024) { try cancellation() }
                let x = value / scales[index]
                let edge = x <= low ? low : high
                let offset = x - edge
                let error = abs(x) > abs(edge) ? (x - offset) - edge : (-edge - offset) + x
                let z = abs(decimal(offset / unit) + decimal(error / unit)) * factor
                sum += z
                squares += z * z
            }
            let adjusted = sum + n * shift / 2
            means.append((n, adjusted / n))
            within += squares - sum * sum / n
            total += adjusted
            weight += n
        }
        let mean = total / weight
        let between = means.reduce(Decimal(0)) { sum, pair in
            let delta = pair.mean - mean
            return sum + pair.count * delta * delta
        }
        let m = groups.count - 1
        let n = groups.reduce(0) { $0 + $1.count - 1 }
        let negative = means[0].mean < means[1].mean
        let result = try fBoundary(between: between, within: within, m: m, n: n, alpha: alpha,
                                   alternative: alternative, negative: negative, cancellation: cancellation)
        return (result.statistic, result.p)
    }

    // Decimal division can leave a short significand even for a
    // non-terminating quotient. Recover the remaining digits once.
    static func quotient(_ value: Decimal, _ divisor: Decimal) -> Decimal {
        let q = value / divisor
        guard !q.isNaN, q != 0, q.significand < Decimal(sign: .plus, exponent: 30, significand: 1) else { return q }
        return q + (value - q * divisor) / divisor
    }

    // Shared F tail for variance tests and the squared correlation t.
    // The first beta term times a/2 gives |dSF/d(log F)| for quantile refinement.
    static func fBoundary(between: Decimal, within: Decimal, m: Int, n: Int, alpha: Decimal,
                          alternative: Alternative = .twoSided, negative: Bool = false,
                          cancellation: () throws -> Void) throws -> (statistic: Double, p: Double, area: Decimal?, slope: Decimal?) {
        guard within > 0, between >= 0 else { throw Statistics.rangeError }
        if between == 0 { return (0, alternative == .twoSided ? 1 : 0.5, nil, nil) }
        let f = quotient(between * Decimal(n), within * Decimal(m))
        // Evaluate I_x(a/2, b/2) at x <= 1/2. For large F integrate
        // the upper tail directly instead of subtracting a CDF near one.
        let upper = between > within
        let (a, b) = upper ? (n, m) : (m, n)
        let x = quotient(min(between, within), within + between)
        let y = 1 - x
        let logC = try logGamma(a + b, cancellation: cancellation) - logGamma(a + 2, cancellation: cancellation)
            - logGamma(b, cancellation: cancellation)
        let logTerm = try logC + (Decimal(a) * logarithm(x, shift: 0) + Decimal(b) * logarithm(y, shift: 0)) / 2
        if upper, logTerm < -180, let value = Double(f.description), value.isFinite {
            // The tail can be smaller than Decimal.leastNonzeroMagnitude.
            var tail = try Statistics.fSurvival(value, numeratorDF: Double(m), denominatorDF: Double(n))
            if alternative != .twoSided {
                tail = (alternative == .less) == negative ? tail / 2 : 1 - tail / 2
            }
            return (value, tail, nil, nil)
        }
        let first = exponential(logTerm)
        let area = try betaSeries(x, a: Decimal(a), b: Decimal(b), first: first,
                                  cancellation: cancellation)
        guard let value = Double(f.description), value.isFinite else { throw Statistics.rangeError }
        var tail = upper ? area : 1 - area
        if alternative != .twoSided {
            tail = (alternative == .less) == negative ? tail / 2 : 1 - tail / 2
        }
        return (value, try probability(tail, alpha: alpha), tail, first * Decimal(a) / 2)
    }

    private static func betaSeries(_ x: Decimal, a: Decimal, b: Decimal, first: Decimal,
                                   cancellation: () throws -> Void) throws -> Decimal {
        var term = first, area = term
        for i in 1...10_000 {
            if i.isMultiple(of: 1024) { try cancellation() }
            term *= x * (a + b + Decimal(2*i - 2)) / (a + Decimal(2*i))
            let next = area + term
            if next == area { return area }
            area = next
        }
        throw Statistics.rangeError
    }

    // t² is F(1,ν), including non-integral Welch ν. Its beta normalizer is
    // 1/B(1/2,ν/2) = sqrt(ν*c4²(ν)/(2π)). The first term also gives the
    // derivative needed to refine the confidence limit without another PDF.
    static func tBoundary(_ t: Decimal, df: Decimal) throws -> (area: Decimal, slope: Decimal) {
        guard t > 0, df >= 1 else { throw Statistics.rangeError }
        let f = t*t, upper = f > df
        let a = upper ? df : 1, b = upper ? 1 : df
        let x = min(f, df) / (df + f)
        let logY = try logarithm(1-x, shift: 0, subtractLinear: true) - x
        let exponent = try (a * logarithm(x, shift: 0) + b * logY) / 2
        let normalizer = Statistics.decimalRoot(df * Statistics.c4Squared(df) / (2 * pi))
        let first = 2 * normalizer * exponential(exponent) / a
        let area = try betaSeries(x, a: a, b: b, first: first, cancellation: {})
        return (upper ? area : 1-area, first*a/t)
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
            p = TwoVariances.bonett(n1: counts[0], n2: counts[1], observed: logs[0] - logs[1],
                                     gamma1: gamma[0], gamma2: gamma[1], options: .init()).p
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

    private static func levene(_ observations: [[Double]], scale: Double, counts: [Double], groupDF: Double, totalDF: Double,
                               alpha: Decimal, cancellation: () throws -> Void) throws -> Test {
        var means: [Double] = []
        var origin = 0.0
        var within = 0.0
        var spread = 0.0
        for group in observations {
            try cancellation()
            let residuals = try TwoVariances.leveneDeviations(group, scale: scale)
            // Center before taking the weighted mean: the between-group spread
            // can be smaller than one ulp of the absolute deviations.
            if means.isEmpty { origin = residuals.mean }
            spread = max(spread, residuals.spread)
            means.append((residuals.mean - origin) + residuals.residual)
            within += residuals.variance * Double(residuals.count - 1)
        }
        let total = counts.reduce(0, +)
        let mean = zip(means, counts).reduce(0) { $0 + $1.0 * ($1.1 / total) }
        let between = zip(means, counts).reduce(0) { $0 + $1.1 * pow($1.0 - mean, 2) }
        if spread > 0, within < Double.leastNormalMagnitude, between < Double.leastNormalMagnitude,
           means.allSatisfy({ abs($0 - mean) <= spread * 0x1p20 }) {
            let refined = try leveneBoundary(observations, scales: Array(repeating: scale, count: observations.count),
                                             alpha: alpha, cancellation: cancellation)
            return ("Левен", refined.statistic, groupDF, totalDF, refined.p)
        }
        if within == 0 { return ("Левен", nil, groupDF, totalDF, between == 0 ? nil : 0) }
        let statistic = (between / groupDF) / (within / totalDF)
        let p = try Statistics.fSurvival(statistic, numeratorDF: groupDF, denominatorDF: totalDF)
        // Recompute only at the decision boundary. The rounded F alone
        // does not always determine which side of alpha the tail lies on.
        if let level = Double(alpha.description), p > 0, p < 1, abs(p - level) <= 1e-8 * level {
            let refined = try leveneBoundary(observations, scales: Array(repeating: scale, count: observations.count),
                                             alpha: alpha, cancellation: cancellation)
            return ("Левен", refined.statistic, groupDF, totalDF, refined.p)
        }
        return ("Левен", statistic, groupDF, totalDF, p)
    }
}
