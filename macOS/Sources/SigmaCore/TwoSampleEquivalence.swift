import Foundation

public enum TwoSampleEquivalence {
    public static let title = "Двухвыборочный тест эквивалентности"
    public static let pairedTitle = "Парный тест эквивалентности"
    public static let profileSection = "Craft SigmaTab · Профили пар"

    enum Scale: String { case difference, ratio = "RATIO", logarithmic = "LOG" }

    struct Sample {
        let label: String
        let count: Int
        let mean: Double
        let meanResidual: Double
        let deviation: Double
        let values: [Double]

        var standardError: Double { deviation / sqrt(Double(count)) }
        var statistics: [Cell] {
            [.text(label), .number(Double(count)), .number(mean), .number(deviation), .number(standardError)]
        }

        init(label: String, count: Int, mean: Double, deviation: Double, values: [Double] = [], meanResidual: Double = 0) {
            self.label = label
            self.count = count
            self.mean = mean
            self.meanResidual = meanResidual
            self.deviation = deviation
            self.values = values
        }

        init(label: String, observations: [Double?]) throws {
            let values = try Statistics.observations(observations)
            let (mean, residual) = try Statistics.sampleCenter(values)
            let deviation = try Statistics.sampleDeviation(values, center: mean, residual: residual)
            self.init(label: label, count: values.count, mean: mean,
                      deviation: deviation, values: values, meanResidual: residual)
        }

        func squares(_ unit: Double) throws -> Decimal {
            try OneSampleEquivalence.squares(values, count: count, deviation: deviation, unit: unit)
        }

        func centered(_ value: Double) -> Double {
            (value - mean) - meanResidual
        }

        func contrast(with other: Self, multiplier: Double = 1) -> Double {
            mean.addingProduct(-multiplier, other.mean) + meanResidual.addingProduct(-multiplier, other.meanResidual)
        }

        func validateLogValues() throws {
            guard !values.isEmpty, values.allSatisfy({ $0 > 0 }) else {
                throw SigmaError.invalid("Для LOG нужны исходные наблюдения, все строго положительные.")
            }
        }

        func logSample(relativeTo origin: Double) throws -> Self {
            try validateLogValues()
            // Center each treatment before taking logs so that its spread is retained.
            return try Self(label: label, observations: values.map { Self.logRatio($0, origin) })
        }

        // Log of (value * factor) / (base * divisor). Scale by powers of two
        // and keep both product errors when comparing to a nearby boundary.
        static func logRatio(_ value: Double, _ base: Double, divisor: Double = 1, factor: Double = 1) -> Double {
            let exponent = value.exponent + factor.exponent - base.exponent - divisor.exponent
            let denominator = base.significand * divisor.significand
            if (-2...2).contains(exponent) {
                let x = Double(sign: .plus, exponent: exponent, significand: value.significand)
                let numerator = x * factor.significand
                let low = (-numerator).addingProduct(x, factor.significand)
                let difference = numerator.addingProduct(-base.significand, divisor.significand) + low
                // Divide separately so proportional pairs give identical residuals.
                let delta = difference / base.significand / divisor.significand
                if abs(delta) <= 0.5 { return log1p(delta) }
            }
            return Double(exponent) * log(2.0) + log(value.significand * factor.significand / denominator)
        }

        // Keep narrow confidence limits distinct by exponentiating around a nearby power of two.
        static func ratioEstimate(_ difference: Double, margin: Double = 0, contrast: (Double) -> Double) -> Double {
            guard abs(difference) < log(Double.greatestFiniteMagnitude), abs(margin) < 1 else { return exp(difference + margin) }
            let exponent = Int((difference / log(2.0)).rounded())
            let unit = Double(sign: .plus, exponent: exponent, significand: 1)
            guard unit.isNormal else { return exp(difference + margin) }
            return unit * exp(contrast(unit) + margin)
        }

        func ratioOrigin(_ reference: Self) -> Double {
            guard let x = values.first, let y = reference.values.first else { return 1 }
            let ratio = x / y
            return ratio.isFinite && ratio > 0 ? ratio : 1
        }

        func pairedDifference(from other: Self, label: String, logarithmic: Bool, origin: Double) throws -> Self {
            // Each pair may have a very different magnitude from its neighbours.
            let pairs = zip(values, other.values)
            if logarithmic {
                return try Self(label: label, observations: pairs.map { Self.logRatio($0, $1, divisor: origin) })
            }
            var delta = pairs.map { $0 - $1 }
            guard delta.allSatisfy(\.isFinite) else { throw Statistics.rangeError }
            let base = try Statistics.centerPairs(&delta, from: pairs)
            let (mean, residual) = try Statistics.sampleCenter(delta)
            let sd = try Statistics.sampleDeviation(delta, center: mean, residual: residual)
            let estimate = base + mean
            guard estimate.isFinite else { throw Statistics.rangeError }
            return Self(label: label, count: delta.count, mean: estimate, deviation: sd,
                        meanResidual: (base - estimate) + mean + residual)
        }
    }

    // Keep the large offset of each sequence out of its variance, and retain
    // both offsets until the small terms in the combined mean are available.
    static func ratioContrasts(_ pairs: [(Sample, Sample)], at bound: Double) throws -> (mean: Double, samples: [Sample]) {
        var parts: [Double] = []
        let samples = try pairs.map { test, reference in
            guard let x0 = test.values.first, let y0 = reference.values.first else { throw Statistics.rangeError }
            let origin = x0.addingProduct(-bound, y0)
            let values = zip(test.values, reference.values).map { x, y in
                let (base, low) = Statistics.sumParts([x, -origin])
                return base.isFinite ? base.addingProduct(-bound, y) + low : x.addingProduct(-bound, y) - origin
            }
            let sample = try Sample(label: test.label, observations: values)
            parts += [origin, sample.mean, sample.meanResidual]
            return sample
        }
        let count = Double(samples.count)
        return (Statistics.compensatedSum(parts.map { $0 / count }), samples)
    }

    // Solve Fieller's quadratic for a displacement from the estimated ratio.
    // The variance of X - ratio*Y survives even when corr(X,Y) rounds to 1.
    static func pairedInterval(_ pairs: [(Sample, Sample)], estimate: Double, referenceMean: Double,
                               referenceSE: Double, rootWeight: Double, df: Double, critical: Double) throws -> (Double, Double)? {
        guard estimate.isFinite, referenceMean > critical * referenceSE else { return nil }
        let quadratic = 1 - pow(critical * (referenceSE / referenceMean), 2)
        guard quadratic > 0 else { return nil }
        let (mean, differences) = try ratioContrasts(pairs, at: estimate)
        let correction = mean / referenceMean
        let weight = rootWeight / sqrt(df)
        var se = 0.0, covariance = 0.0
        for (pair, difference) in zip(pairs, differences) {
            let ref = pair.1
            for (x, y) in zip(difference.values, ref.values) {
                let b = ref.centered(y)
                let delta = difference.centered(x).addingProduct(-correction, b) * weight / referenceMean
                se = hypot(se, delta)
                covariance = covariance.addingProduct(delta, b * weight / referenceMean)
            }
        }
        let shift = -critical * critical * covariance
        let radius = hypot(critical * sqrt(quadratic) * se, shift)
        guard radius.isFinite else { return nil }
        // Use the product of the roots for the smaller displacement.
        let small = radius == 0 ? 0 : (critical * se) * ((critical * se) / (abs(shift) + radius))
        let lower = shift > 0 ? -small : (shift - radius) / quadratic
        let upper = shift < 0 ? small : (shift + radius) / quadratic
        return (estimate + (correction + lower), estimate + (correction + upper))
    }

    // Welch TOST uses integer degrees. Near an integer compare the
    // unreduced ratio with the integer before taking its floor.
    private static func welchDegrees(_ a: Sample, _ b: Sample, weight: Double) throws -> Double {
        let raw = 1 / (weight * weight / Double(a.count-1) + (1-weight) * (1-weight) / Double(b.count-1))
        let candidate = raw.rounded()
        guard candidate > 1, abs(raw - candidate) <= 1e-12 * raw else { return max(1, floor(raw)) }
        let unit = max(a.deviation, b.deviation).binade
        let n = Decimal(a.count), m = Decimal(b.count)
        let x = try a.squares(unit) * m * (m-1)
        let y = try b.squares(unit) * n * (n-1)
        let k = Decimal(candidate)
        // At the maximum, even a one-bit difference in variance matters.
        // Compare the factors directly rather than squaring the tiny gap.
        let reaches = k == n+m-2 ? x*(m-1) == y*(n-1)
            : (x+y)*(x+y)*(n-1)*(m-1) >= k*(x*x*(m-1) + y*y*(n-1))
        return reaches ? candidate : candidate - 1
    }

    static func report(sheet: Worksheet, test: Sample, reference: Sample, sources: [Column],
                       options: OneSampleEquivalence.Options, scale: Scale, pooled: Bool,
                       tables selected: Set<OneSampleEquivalence.Table>, intervalPlot: Bool,
                       diagnostics: Set<TTestPlots.Kind>, lines: [String], pairedRows: [Int]? = nil,
                       profile: Bool = false) throws -> AnalysisRun {
        guard test.count >= 2, reference.count >= 2, test.deviation >= 0, reference.deviation >= 0,
              test.deviation > 0 || reference.deviation > 0 else {
            throw SigmaError.invalid("Для TOST нужны две выборки от двух наблюдений и ненулевая общая изменчивость.")
        }
        guard diagnostics.isEmpty || !test.values.isEmpty && !reference.values.isEmpty else {
            throw SigmaError.invalid("Диагностические графики требуют исходных наблюдений.")
        }
        let ratio = scale != .difference
        if options.relative, ratio || reference.mean <= 0 {
            throw SigmaError.invalid("RMEAN применяется к разности при положительном среднем эталона.")
        }
        if ratio, [options.lower, options.upper].compactMap({ $0 }).contains(where: { $0 <= 0 }) {
            throw SigmaError.invalid("Границы для отношения должны быть положительными.")
        }
        if scale == .ratio, reference.mean == 0 {
            throw SigmaError.invalid("Для отношения среднее эталона должно отличаться от нуля.")
        }
        let lower = options.lower.map { options.relative ? $0 * reference.mean : $0 }
        let upper = options.upper.map { options.relative ? $0 * reference.mean : $0 }
        guard lower != nil || upper != nil,
              (lower ?? -.infinity) < (upper ?? .infinity),
              lower?.isFinite != false, upper?.isFinite != false else {
            throw SigmaError.invalid("Укажите одну границу или две возрастающие границы эквивалентности.")
        }
        let alternate = options.alternateInterval && lower != nil && upper != nil
        guard options.alpha > 0, options.alpha <= (alternate ? 0.25 : 0.5) else {
            throw SigmaError.invalid("Уровень значимости α должен быть больше нуля и не превышать 0,5, либо 0,25 для CIALT.")
        }
        let xOrigin = test.values.first ?? 1
        let yOrigin = reference.values.first ?? 1
        let a = scale == .logarithmic ? try test.logSample(relativeTo: xOrigin) : test
        let b = scale == .logarithmic ? try reference.logSample(relativeTo: yOrigin) : reference
        let paired = pairedRows != nil
        let origin = paired && scale == .logarithmic ? test.ratioOrigin(reference) : 1
        let differenceLabel = "\(test.label) − \(reference.label)"
        let pairedDifference = paired && scale != .ratio
            ? try test.pairedDifference(from: reference, label: differenceLabel, logarithmic: scale == .logarithmic, origin: origin) : nil
        let n1 = Double(a.count), n2 = Double(b.count)
        let pooledDeviation = pooled && !paired
            ? hypot(a.deviation * sqrt((n1 - 1) / (n1 + n2 - 2)), b.deviation * sqrt((n2 - 1) / (n1 + n2 - 2))) : nil
        let seA = pooledDeviation.map { $0 / sqrt(n1) } ?? a.standardError
        let seB = pooledDeviation.map { $0 / sqrt(n2) } ?? b.standardError
        let standardError = pairedDifference?.standardError ?? hypot(seA, seB)
        guard standardError.isFinite, standardError > 0 else {
            throw SigmaError.invalid("Для TOST нужна ненулевая стандартная ошибка.")
        }
        let weight = pow(seA / standardError, 2)
        let df = try paired ? n1 - 1 : pooled ? n1 + n2 - 2 : welchDegrees(a, b, weight: weight)
        let critical = try StudentT.inverseSurvival(options.alpha, df: df)
        let contrast = NormalCapability.distance(a.mean, b.mean, a.meanResidual - b.meanResidual)
        let offset = pairedDifference?.mean ?? (scale == .difference && contrast.shift == 0 ? contrast.high : a.contrast(with: b))
        let residual = pairedDifference?.meanResidual ?? contrast.low
        func logContrast(at bound: Double) -> Double {
            offset + (paired ? Sample.logRatio(origin, bound) : Sample.logRatio(xOrigin, yOrigin, divisor: bound))
        }
        let difference = scale == .logarithmic ? logContrast(at: 1) : offset
        let estimate = scale == .ratio ? a.mean / b.mean
            : (scale == .logarithmic ? Sample.ratioEstimate(difference, contrast: logContrast) : difference)
        guard estimate.isFinite else { throw Statistics.rangeError }
        var ci: (Double, Double)?
        if scale == .ratio && paired {
            ci = a.mean > critical * seA
                ? try pairedInterval([(a, b)], estimate: estimate, referenceMean: b.mean,
                                     referenceSE: seB, rootWeight: 1 / sqrt(n1), df: df, critical: critical) : nil
        } else if scale == .ratio {
            let u = seA / abs(b.mean), v = seB / abs(b.mean)
            let quadratic = 1 - pow(critical * v, 2)
            let radius = hypot(u * sqrt(max(0, quadratic)), estimate * v)
            let root = critical * radius
            ci = b.mean > 0 && quadratic > 0 && root.isFinite && radius > 0
                ? ((estimate - root) / quadratic, (estimate + root) / quadratic) : nil
        } else {
            let radius = critical * standardError
            ci = scale == .logarithmic
                ? (Sample.ratioEstimate(difference, margin: -radius, contrast: logContrast),
                   Sample.ratioEstimate(difference, margin: radius, contrast: logContrast))
                : (difference + (residual - radius), difference + (residual + radius))
        }

        let symbol = ratio ? "ρ" : "Δ"
        var nulls: [String] = [], alternatives: [String] = [], testRows: [[Cell]] = [], pValues: [Double] = []
        for (isLower, bound) in [(true, lower), (false, upper)] {
            guard let bound else { continue }
            let statistic: Double
            if scale == .ratio {
                let orientation = b.mean > 0 ? 1.0 : -1.0
                if paired {
                    // Evaluating the paired contrast directly retains its variance for highly correlated measurements.
                    let contrast = try ratioContrasts([(a, b)], at: bound)
                    statistic = orientation * contrast.mean / contrast.samples[0].standardError
                } else {
                    statistic = orientation * a.contrast(with: b, multiplier: bound) / hypot(seA, bound * seB)
                }
            } else {
                statistic = (scale == .logarithmic ? logContrast(at: bound) : (difference - bound) + residual) / standardError
            }
            guard statistic.isFinite else { throw Statistics.rangeError }
            let p: Double
            if scale == .difference {
                p = try OneSampleEquivalence.differenceTail(statistic, lower: isLower, df: df, alpha: options.alpha,
                    distance: difference, residual: residual, limit: bound, error: standardError,
                    critical: critical, interval: &ci) { unit in
                    let n = Decimal(a.count), m = Decimal(b.count)
                    if paired {
                        let pair = try Statistics.pairedMoments(zip(a.values, b.values), count: a.count, null: bound, scale: unit)
                        return (pair.squares / (n-1) / n, pair.mean)
                    }
                    let x = try a.squares(unit), y = try b.squares(unit)
                    if pooled { return ((x+y) / (n+m-2) * (1/n + 1/m), nil) }
                    return (x / (n-1) / n + y / (m-1) / m, nil)
                }
            } else {
                p = try StudentT.survival(isLower ? statistic : -statistic, df: df)
            }
            let value = AnalysisMetric.reportText(bound, precise: true)
            let null = symbol + (isLower ? " ≤ " : " ≥ ") + value
            nulls.append(null)
            alternatives.append(symbol + (isLower ? " > " : " < ") + value)
            testRows.append([.text(null), .number(df), .number(statistic), .number(p)])
            pValues.append(p)
        }
        let midpoint = lower.flatMap { lo in upper.map { hi in
            scale == .logarithmic ? exp(log(lo) / 2 + log(hi) / 2) : lo / 2 + hi / 2
        } }
        var ciLower = lower.flatMap { _ in ci?.0 }.flatMap { $0.isFinite ? $0 : nil }
        var ciUpper = upper.flatMap { _ in ci?.1 }.flatMap { $0.isFinite ? $0 : nil }
        if !alternate, let midpoint, let lo = ciLower, let hi = ciUpper {
            ciLower = min(midpoint, lo)
            ciUpper = max(midpoint, hi)
        }
        let p = pValues.max() ?? 1
        let passed = p <= options.alpha
        let decision = testRows.count == 2
            ? (passed ? "Эквивалентность подтверждена" : "Эквивалентность не подтверждена")
            : (passed ? "Односторонняя гипотеза подтверждена" : "Односторонняя гипотеза не подтверждена")
        let level = 1 - options.alpha * (alternate ? 2 : 1)
        let measure = ratio ? "Отношение" : "Разность"
        let results = selected.isEmpty && !intervalPlot && !profile && diagnostics.isEmpty ? Set(OneSampleEquivalence.Table.allCases) : selected
        var tables: [MinitabProjectTable] = []
        if results.contains(.method) {
            var rows: [[Cell]] = [[.text("Тестовая выборка"), .text(test.label)], [.text("Эталонная выборка"), .text(reference.label)],
                                  [.text("Уровень значимости α"), .number(options.alpha)]]
            if !paired { rows.insert([.text("Дисперсии"), .text(pooled ? "Равные" : "Не предполагаются равными")], at: 2) }
            if options.relative { rows.append([.text("Среднее эталона для RMEAN"), .number(reference.mean)]) }
            if scale == .logarithmic { rows.append([.text("Шкала расчёта"), .text("Натуральный логарифм")]) }
            tables.append(.init(section: nil, title: "Метод", headers: ["Параметр", "Значение"], rows: rows))
        }
        if results.contains(.descriptive) {
            tables.append(.init(section: nil, title: "Описательная статистика",
                                headers: ["Выборка", "N", "Среднее", "Стандартное отклонение", "Стандартная ошибка"],
                                rows: [test.statistics, reference.statistics]))
            if let pooledDeviation {
                tables.append(.init(section: nil, title: "Объединённое стандартное отклонение",
                                    headers: ["Значение"], rows: [[.number(pooledDeviation)]]))
            }
        }
        func cell(_ value: Double?) -> Cell { value.map(Cell.number) ?? .missing }
        if results.contains(.difference) {
            var headers = [measure, "Нижняя граница ДИ", "Верхняя граница ДИ", "Нижний предел", "Верхний предел", "Уровень доверия"]
            var row: [Cell] = [.number(estimate), cell(ciLower), cell(ciUpper), cell(lower), cell(upper), .number(level)]
            if scale != .ratio {
                headers.append(contentsOf: scale == .logarithmic ? ["Разность логарифмов", "Стандартная ошибка"] : ["Стандартная ошибка"])
                if scale == .logarithmic { row.append(.number(difference)) }
                row.append(.number(standardError))
                if let pairedDifference {
                    headers.append("Стандартное отклонение парных разностей")
                    row.append(.number(pairedDifference.deviation))
                }
            }
            tables.append(.init(section: nil, title: measure + " средних", headers: headers, rows: [row]))
        }
        if results.contains(.test) || results.contains(.difference) {
            tables.append(.init(section: nil, title: "Решение", headers: ["H₀", "H₁", "p", "Результат"],
                                rows: [[.text(nulls.joined(separator: " или ")), .text(alternatives.joined(separator: " и ")),
                                        .number(p), .text(decision)]]))
        }
        if results.contains(.test) {
            tables.append(.init(section: nil, title: "Проверка гипотез", headers: ["H₀", "DF", "T", "p"], rows: testRows))
        }
        if intervalPlot || results.contains(.difference), (lower != nil && ciLower == nil) || (upper != nil && ciUpper == nil) {
            tables.append(.init(section: nil, title: "Доверительный интервал",
                                headers: ["Результат"], rows: [[.text("Конечный доверительный интервал для заданных границ не определён.")]]))
        } else if intervalPlot {
            var headers = OneSampleEquivalence.Plot.headers
            headers[0] = measure
            tables.append(.init(section: OneSampleEquivalence.plotSection, title: "\(test.label) / \(reference.label)",
                                headers: headers, rows: [[.number(estimate), cell(ciLower), cell(ciUpper), cell(lower), cell(upper),
                                                          .number(level), .text(decision)]]))
        }
        if profile, let pairedRows {
            let rows: [[Cell]] = zip(pairedRows, zip(reference.values, test.values)).map { index, pair in
                [.number(Double(index)), .number(pair.0), .number(pair.1)]
            }
            tables.append(.init(section: profileSection, title: "Профили пар", headers: ["Строка", reference.label, test.label], rows: rows))
        }
        var report = AnalysisRun(title: paired ? pairedTitle : title, worksheet: sheet.name, worksheetID: sheet.id, worksheetRevision: sheet.dataRevision,
                                 inputs: sources.map(\.name), parameters: [], metrics: [])
        report.minitabCommandLines = lines
        report.minitabSourceColumns = sources.isEmpty ? nil : sources.map(\.id)
        report.minitabTables = tables.isEmpty ? nil : tables
        if !diagnostics.isEmpty {
            let samples = try paired
                ? [Sample(label: differenceLabel, observations: zip(test.values, reference.values).map { $0 - $1 })]
                : [test, reference]
            report.tTestPlots = try TTestPlots.rawDiagnostics(kinds: diagnostics, samples: samples.map { ($0.label, $0.values, $0.mean) })
        }
        return report
    }
}
