import Foundation

enum TwoVariances {
    static let title = "Сравнение двух дисперсий"

    enum Table: String, CaseIterable {
        case method = "TMETHOD", statistics = "TSTATISTICS", confidence = "TCONFIDENCE", test = "TTEST"
    }

    struct Options {
        var standardDeviation = false
        var hypothesis = OneVariance.Hypothesis(value: 1, usesStandardDeviation: false)
        var confidence = 0.95
        var alternative = Alternative.twoSided
        var useF = false
        var tables = Set(Table.allCases)
    }

    private struct Inference {
        let name: String
        let lower: Double?
        let upper: Double?
        let statistic: Double?
        let df1: Double
        let df2: Double?
        let p: Double?
    }

    static func report(_ first: OneVariance.Sample, _ second: OneVariance.Sample, options: Options,
                       sheet: Worksheet, columns: [String], command: [String]) throws -> AnalysisRun {
        guard [first, second].allSatisfy({ $0.count >= 2 && $0.variance > 0 && $0.variance.isFinite }) else {
            throw SigmaError.invalid("Для двух выборок нужны положительные дисперсии и не менее двух наблюдений в каждой.")
        }
        guard options.confidence > 0, options.confidence < 1, options.hypothesis.value > 0,
              options.hypothesis.value.isFinite else {
            throw SigmaError.invalid("Укажите положительное отношение при H₀ и уровень доверия между 0 и 100%.")
        }
        let fOnly = options.useF || first.observations == nil || second.observations == nil
        let ratio = first.variance / second.variance
        let estimates: [Inference]
        let individual: [(Double?, Double?)]
        if fOnly {
            estimates = [try fTest(first, second, ratio: ratio, options: options)]
            individual = try [first, second].map { sample in
                let df = Double(sample.count - 1)
                let tail = (1 - options.confidence) / 2
                return (try sample.variance * (df / ChiSquare.quantile(tail, df: df, upperTail: true)),
                        try sample.variance * (df / ChiSquare.quantile(tail, df: df)))
            }
        } else {
            guard let a = first.observations, let b = second.observations else { throw Statistics.rangeError }
            let gamma1 = try kurtosis(a, variance: first.variance)
            let gamma2 = try kurtosis(b, variance: second.variance)
            estimates = [try bonett(first, second, gamma1: gamma1, gamma2: gamma2, options: options),
                         try levene(a, b, options: options)]
            let critical = -Statistics.normalQuantile((1 - options.confidence) / 2)
            individual = zip([first, second], [gamma1, gamma2]).map { sample, kurtosis in
                let n = Double(sample.count)
                guard critical < n else { return (nil, nil) }
                let c = n / (n - critical)
                let error = sqrt((kurtosis - (n - 3) / n) / (n - 1))
                return (sample.variance * c * exp(-c * critical * error),
                        sample.variance * c * exp(c * critical * error))
            }
        }
        let scale = options.standardDeviation ? "σ" : "σ²"
        func numeric(_ value: Double?) -> Cell {
            guard let value, value.isFinite else { return .missing }
            return .number(value)
        }
        func scaled(_ variance: Double?) -> Cell {
            numeric(variance.map { options.standardDeviation ? sqrt($0) : $0 })
        }
        var tables: [MinitabProjectTable] = []
        if options.tables.contains(.statistics) {
            tables.append(.init(section: title, title: "Выборки",
                                headers: ["Выборка", "N", "Стандартное отклонение", "Дисперсия",
                                          "Нижняя граница для \(scale)", "Верхняя граница для \(scale)"],
                                rows: zip([first, second], individual).map { sample, range in
                [.text(sample.label), .number(Double(sample.count)), .number(sqrt(sample.variance)),
                 .number(sample.variance), scaled(range.0), scaled(range.1)]
            }))
        }
        if options.tables.contains(.confidence) {
            tables.append(.init(section: title, title: "Доверительный интервал для отношения",
                                headers: ["Метод", "Отношение \(scale)", "Нижняя граница", "Верхняя граница"],
                                rows: estimates.map { [.text($0.name), scaled(ratio), scaled($0.lower), scaled($0.upper)] }))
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
                                rows: [[numeric(sqrt(ratio)), numeric(ratio)]]))
        }
        let hypothesis = options.hypothesis
        let rate = hypothesis.usesStandardDeviation ? "σ₁ / σ₂" : "σ₁² / σ₂²"
        if options.tables.contains(.method) {
            tables.append(.init(section: title, title: "Гипотезы и уровень значимости",
                                headers: ["H₀", "H₁", "α"],
                                rows: [[.text("\(rate) = \(hypothesis.value)"),
                                        .text("\(rate) \(options.alternative.symbol) \(hypothesis.value)"),
                                        .number(1 - options.confidence)]]))
        }
        var result = AnalysisRun(title: title, worksheet: sheet.name, worksheetID: sheet.id,
                                 worksheetRevision: sheet.dataRevision, inputs: [first.label, second.label],
                                 parameters: [], metrics: [])
        result.minitabTables = tables
        result.minitabSourceColumns = columns
        result.minitabCommandLines = command
        return result
    }

    private static func fTest(_ a: OneVariance.Sample, _ b: OneVariance.Sample, ratio: Double,
                              options: Options) throws -> Inference {
        let n1 = Double(a.count - 1), n2 = Double(b.count - 1)
        let statistic = exp(log(a.variance) - log(b.variance) - options.hypothesis.logVariance)
        let right = try Statistics.fSurvival(statistic, numeratorDF: n1, denominatorDF: n2)
        let left = try Statistics.fSurvival(1 / statistic, numeratorDF: n2, denominatorDF: n1)
        let tail = (1 - options.confidence) / (options.alternative == .twoSided ? 2 : 1)
        func upperQuantile(_ numerator: Double, _ denominator: Double) throws -> Double {
            var lo = 0.0, hi = 1.0
            for _ in 0..<64 {
                let mid = (lo + hi) / 2
                if try StudentT.regularizedBeta(mid, a: denominator / 2, b: numerator / 2) >= tail { hi = mid }
                else { lo = mid }
            }
            let probability = (lo + hi) / 2
            return (1 - probability) / probability * denominator / numerator
        }
        return Inference(name: "F-тест",
                         lower: options.alternative == .less ? nil : try ratio / upperQuantile(n1, n2),
                         upper: options.alternative == .greater ? nil : try ratio * upperQuantile(n2, n1),
                         statistic: statistic, df1: n1, df2: n2, p: pValue(left: left, right: right, options.alternative))
    }

    private static func kurtosis(_ values: [Double], variance: Double) throws -> Double {
        let n = Double(values.count)
        let trim = values.count > 5 ? n / (2 * sqrt(n - 4)) : 0
        let whole = Int(trim)
        let ordered = values.sorted()
        let kept = Array(ordered.dropFirst(whole).dropLast(whole))
        let mean = try Statistics.center(kept)
        let fraction = trim - Double(whole)
        let adjustment = fraction * ((mean - ordered[whole]) + (mean - ordered[ordered.count - whole - 1]))
        let center = mean + adjustment / (n - 2 * trim)
        let deviation = sqrt(variance)
        return n / ((n - 1) * (n - 1)) * values.reduce(0.0) { $0 + pow(($1 - center) / deviation, 4) }
    }

    private static func bonett(_ a: OneVariance.Sample, _ b: OneVariance.Sample, gamma1: Double, gamma2: Double,
                               options: Options) throws -> Inference {
        let n1 = Double(a.count), n2 = Double(b.count)
        let observed = log(a.variance) - log(b.variance)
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
        let critical = -Statistics.normalQuantile((1 - options.confidence) / (options.alternative == .twoSided ? 2 : 1))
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
            return exp(center + direction * (critical < 0 ? -1 : 1) * (lo + hi) / 2)
        }
        var statistic: Double?
        var p: Double?
        if nullSE > 0, nullSE.isFinite {
            if a.count == b.count {
                let z = (observed - null) / nullSE
                statistic = z * z
                p = pValue(left: erfc(-z / sqrt(2)) / 2, right: erfc(z / sqrt(2)) / 2, options.alternative)
            } else {
                // Invert the lower limit; swapping the samples gives the upper-limit probability.
                func invertedTail(_ a: Double, _ b: Double, _ logRatio: Double) -> Double {
                    var low = -39.0
                    var high = min(39, min(a, b).nextDown)
                    if a < b {
                        let gap = b - a
                        high = min(high, a - (2 * gap / nullSE) / (sqrt(gap * gap + 4 * gap / nullSE) + gap))
                    }
                    func equation(_ z: Double) -> Double { logRatio + equalizer(z, a, b) - z * nullSE }
                    if equation(high) > 0 { return 0 }
                    if equation(low) < 0 { return 1 }
                    for _ in 0..<64 {
                        let mid = (low + high) / 2
                        if equation(mid) > 0 { low = mid } else { high = mid }
                    }
                    return erfc((low + high) / (2 * sqrt(2))) / 2
                }
                let right = invertedTail(n1, n2, observed - null)
                let left = invertedTail(n2, n1, null - observed)
                p = pValue(left: left, right: right, options.alternative)
            }
        }
        return Inference(name: "Бонетт", lower: options.alternative == .less ? nil : bound(-1),
                         upper: options.alternative == .greater ? nil : bound(1),
                         statistic: statistic, df1: 1, df2: nil, p: p)
    }

    private static func levene(_ a: [Double], _ b: [Double], options: Options) throws -> Inference {
        func deviations(_ values: [Double]) throws -> (mean: Double, variance: Double) {
            let median = RankTests.median(values.sorted())
            let deviations = values.map { abs($0 - median) }
            let average = try Statistics.center(deviations)
            return (average, try Statistics.sampleVariance(deviations, center: average))
        }
        let x = try deviations(a), y = try deviations(b)
        let n1 = Double(a.count), n2 = Double(b.count), df = n1 + n2 - 2
        let v1 = x.variance * ((n1 - 1) / df) * (1 / n1 + 1 / n2)
        let v2 = y.variance * ((n2 - 1) / df) * (1 / n1 + 1 / n2)
        let null = exp(options.hypothesis.logVariance / 2)
        let error = hypot(sqrt(v1), null * sqrt(v2))
        let score = error > 0 ? (x.mean - null * y.mean) / error : nil
        let p = try score.map {
            try pValue(left: StudentT.survival(-$0, df: df), right: StudentT.survival($0, df: df), options.alternative)
        }
        let probability = (1 - options.confidence) / (options.alternative == .twoSided ? 2 : 1)
        let critical = try StudentT.inverseSurvival(probability, df: df)
        func lower(_ mean1: Double, _ mean2: Double, _ variance1: Double, _ variance2: Double) -> Double? {
            guard mean1 > critical * sqrt(variance1) else { return nil }
            let c = (mean1 - critical * sqrt(variance1)) * (mean1 + critical * sqrt(variance1))
            let discriminant = variance2 * c + variance1 * mean2 * mean2
            let denominator = mean1 * mean2 + critical * sqrt(max(0, discriminant))
            return denominator > 0 ? c / denominator : nil
        }
        let lo = options.alternative == .less ? nil : lower(x.mean, y.mean, v1, v2)
        let hi = options.alternative == .greater ? nil : lower(y.mean, x.mean, v2, v1).map { 1 / $0 }
        return Inference(name: "Левен", lower: lo.map { $0 * $0 }, upper: hi.map { $0 * $0 },
                         statistic: score.map { $0 * $0 }, df1: 1, df2: df, p: p)
    }

    private static func pValue(left: Double, right: Double, _ direction: Alternative) -> Double {
        switch direction {
        case .twoSided: min(1, 2 * min(left, right))
        case .less: left
        case .greater: right
        }
    }
}
