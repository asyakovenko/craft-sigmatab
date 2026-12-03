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
        let deviation: Double
        let values: [Double]

        var standardError: Double { deviation / sqrt(Double(count)) }
        var statistics: [Cell] {
            [.text(label), .number(Double(count)), .number(mean), .number(deviation), .number(standardError)]
        }

        init(label: String, count: Int, mean: Double, deviation: Double, values: [Double] = []) {
            self.label = label
            self.count = count
            self.mean = mean
            self.deviation = deviation
            self.values = values
        }

        init(label: String, observations: [Double?]) throws {
            let values = try Statistics.observations(observations)
            let mean = try Statistics.center(values)
            let deviation = try sqrt(Statistics.sampleVariance(values, center: mean))
            self.init(label: label, count: values.count, mean: mean, deviation: deviation, values: values)
        }

        func logSample() throws -> Self {
            guard !values.isEmpty, values.allSatisfy({ $0 > 0 }) else {
                throw SigmaError.invalid("Для LOG нужны исходные наблюдения, все строго положительные.")
            }
            return try Self(label: label, observations: values.map { log($0) })
        }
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
        let a = scale == .logarithmic ? try test.logSample() : test
        let b = scale == .logarithmic ? try reference.logSample() : reference
        let paired = pairedRows != nil
        let differenceLabel = "\(test.label) − \(reference.label)"
        let pairedDifference = paired && scale != .ratio
            ? try Sample(label: differenceLabel, observations: zip(a.values, b.values).map { $0 - $1 }) : nil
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
        let df = paired ? n1 - 1 : pooled ? n1 + n2 - 2
            : max(1, floor(1 / (pow(weight, 2) / (n1 - 1) + pow(1 - weight, 2) / (n2 - 1))))
        let critical = try StudentT.inverseSurvival(options.alpha, df: df)
        let difference = pairedDifference?.mean ?? (a.mean - b.mean)
        let estimate = scale == .ratio ? a.mean / b.mean : (scale == .logarithmic ? exp(difference) : difference)
        guard estimate.isFinite else { throw Statistics.rangeError }
        let ci: (Double, Double)?
        if scale == .ratio {
            // Normalize by the reference mean before solving the Fieller quadratic.
            let x = estimate, u = seA / abs(b.mean), v = seB / abs(b.mean)
            let quadratic = 1 - pow(critical * v, 2)
            var correlation = 0.0
            if paired, a.deviation > 0, b.deviation > 0 {
                let divisor = sqrt(n1 - 1)
                correlation = zip(a.values, b.values).reduce(0.0) {
                    let first = (($1.0 - a.mean) / divisor) / a.deviation
                    let second = (($1.1 - b.mean) / divisor) / b.deviation
                    return $0 + first * second
                }
                correlation = max(-1, min(1, correlation))
            }
            let radius = hypot(u * sqrt(max(0, quadratic) * (1 - correlation * correlation)), x * v - u * correlation)
            let root = critical * radius
            let center = x - (critical * u) * (critical * v) * correlation
            let firstMeanSeparated = !paired || a.mean > critical * seA
            ci = b.mean > 0 && firstMeanSeparated && quadratic > 0 && root.isFinite && (paired || radius > 0)
                ? ((center - root) / quadratic, (center + root) / quadratic) : nil
        } else {
            let radius = critical * standardError
            ci = scale == .logarithmic ? (exp(difference - radius), exp(difference + radius))
                : (difference - radius, difference + radius)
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

        let symbol = ratio ? "ρ" : "Δ"
        var nulls: [String] = [], alternatives: [String] = [], testRows: [[Cell]] = [], pValues: [Double] = []
        for (isLower, bound) in [(true, lower), (false, upper)] {
            guard let bound else { continue }
            let statistic: Double
            if scale == .ratio {
                let orientation = b.mean > 0 ? 1.0 : -1.0
                if paired {
                    // Evaluating the paired contrast directly retains its variance for highly correlated measurements.
                    let contrast = try Sample(label: differenceLabel, observations: zip(a.values, b.values).map { $0 - bound * $1 })
                    statistic = orientation * contrast.mean / contrast.standardError
                } else {
                    statistic = orientation * (a.mean - bound * b.mean) / hypot(seA, bound * seB)
                }
            } else {
                statistic = (difference - (scale == .logarithmic ? log(bound) : bound)) / standardError
            }
            guard statistic.isFinite else { throw Statistics.rangeError }
            let p = try StudentT.survival(isLower ? statistic : -statistic, df: df)
            let value = Cell.number(bound).text
            let null = symbol + (isLower ? " ≤ " : " ≥ ") + value
            nulls.append(null)
            alternatives.append(symbol + (isLower ? " > " : " < ") + value)
            testRows.append([.text(null), .number(df), .number(statistic), .number(p)])
            pValues.append(p)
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
