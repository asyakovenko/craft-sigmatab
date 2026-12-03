import Foundation

public enum CrossoverEquivalence {
    public static let title = "Тест эквивалентности для плана 2×2"

    enum Graph: String, CaseIterable {
        case profile = "GPROFILE", period = "GPERIOD", means = "GMEAN"
    }
    public static let periodsSection = "Craft SigmaTab · Отклики по периодам 2×2"
    public static let meansSection = "Craft SigmaTab · Средние по периодам 2×2"

    struct Sequence {
        let label: String
        let rows: [(index: Int, first: Double, second: Double)]
    }

    static func report(sheet: Worksheet, sequences: [Sequence], sources: [Column], order: Int,
                       labels: (reference: String, test: String), options: OneSampleEquivalence.Options,
                       scale: TwoSampleEquivalence.Scale, selected: Set<OneSampleEquivalence.Table>,
                       effects: Bool, intervalPlot: Bool, graphs: Set<Graph>, lines: [String]) throws -> AnalysisRun {
        guard sequences.count == 2, sequences.allSatisfy({ $0.rows.count >= 2 }) else {
            throw SigmaError.invalid("Для перекрёстного TOST нужны две последовательности и не менее двух полных пар в каждой.")
        }
        let ratio = scale != .difference
        if options.relative && ratio { throw SigmaError.invalid("RMEAN применяется к разности, а не к отношению.") }
        if ratio, [options.lower, options.upper].compactMap({ $0 }).contains(where: { $0 <= 0 }) {
            throw SigmaError.invalid("Границы отношения должны быть положительными.")
        }
        let logScale = scale == .logarithmic
        let treatmentOrder = order == 1 ? [false, true] : [true, false]
        let raw = try sequences.map { sequence in
            (first: try TwoSampleEquivalence.Sample(label: sequence.label, observations: sequence.rows.map(\.first)),
             second: try TwoSampleEquivalence.Sample(label: sequence.label, observations: sequence.rows.map(\.second)))
        }
        let used = try raw.map { pair in
            logScale ? (first: try pair.first.logSample(), second: try pair.second.logSample()) : pair
        }
        let refMean = zip(raw, treatmentOrder).reduce(0.0) { $0 + ($1.1 ? $1.0.second.mean : $1.0.first.mean) / 2 }
        guard !options.relative || refMean > 0 else {
            throw SigmaError.invalid("Для RMEAN среднее эталона должно быть положительным.")
        }
        let lower = options.lower.map { options.relative ? $0 * refMean : $0 }
        let upper = options.upper.map { options.relative ? $0 * refMean : $0 }
        guard lower != nil || upper != nil, lower?.isFinite != false, upper?.isFinite != false,
              (lower ?? -.infinity) < (upper ?? .infinity) else {
            throw SigmaError.invalid("Укажите одну границу или две возрастающие границы эквивалентности.")
        }
        let alternate = options.alternateInterval && lower != nil && upper != nil
        guard options.alpha > 0, options.alpha <= (alternate ? 0.25 : 0.5) else {
            throw SigmaError.invalid("Для TOST α должно быть в (0; 0,5], для CIALT — в (0; 0,25].")
        }
        let n1 = Double(raw[0].first.count), n2 = Double(raw[1].first.count)
        let df = n1 + n2 - 2
        let rootWeight = sqrt(1 / n1 + 1 / n2) / 2
        func pooled(_ a: Double, _ b: Double) -> Double {
            hypot(a * sqrt((n1 - 1) / df), b * sqrt((n2 - 1) / df))
        }
        let contrasts = try zip(used, treatmentOrder).map { pair, testFirst in
            let values = zip(pair.first.values, pair.second.values).map { testFirst ? $0.0 - $0.1 : $0.1 - $0.0 }
            return try TwoSampleEquivalence.Sample(label: pair.first.label, observations: values)
        }
        let difference = contrasts[0].mean / 2 + contrasts[1].mean / 2
        let pooledDifferences = pooled(contrasts[0].deviation, contrasts[1].deviation)
        let standardError = pooledDifferences * rootWeight
        guard standardError.isFinite, standardError > 0 || scale == .ratio else {
            throw SigmaError.invalid("Для перекрёстного TOST нужна ненулевая изменчивость внутри последовательностей.")
        }
        let critical = try StudentT.inverseSurvival(options.alpha, df: df)
        let estimate: Double
        let endpoints: (Double, Double)?
        var ratioSE: (test: Double, reference: Double, correlation: Double)?
        let testMean = zip(raw, treatmentOrder).reduce(0.0) { $0 + ($1.1 ? $1.0.first.mean : $1.0.second.mean) / 2 }
        if scale == .ratio {
            guard refMean != 0 else { throw SigmaError.invalid("Для отношения среднее эталона должно отличаться от нуля.") }
            estimate = testMean / refMean
            let byTreatment = zip(raw, treatmentOrder).map { $0.1 ? ($0.0.first, $0.0.second) : ($0.0.second, $0.0.first) }
            let testSD = pooled(byTreatment[0].0.deviation, byTreatment[1].0.deviation)
            let refSD = pooled(byTreatment[0].1.deviation, byTreatment[1].1.deviation)
            let testSE = testSD * rootWeight, referenceSE = refSD * rootWeight
            var correlation = 0.0
            if testSD > 0, refSD > 0 {
                let divisor = sqrt(df)
                for (test, reference) in byTreatment {
                    for (a, b) in zip(test.values, reference.values) {
                        correlation += ((a - test.mean) / divisor / testSD) * ((b - reference.mean) / divisor / refSD)
                    }
                }
                correlation = min(1, max(-1, correlation))
            }
            ratioSE = (testSE, referenceSE, correlation)
            // Express the Fieller quadratic on the scale of the reference mean.
            let u = testSE / abs(refMean), v = referenceSE / abs(refMean)
            let quadratic = 1 - pow(critical * v, 2)
            let center = estimate - (critical * u) * (critical * v) * correlation
            let radius = critical * hypot(u * sqrt(max(0, quadratic) * (1 - correlation * correlation)), estimate * v - u * correlation)
            endpoints = refMean > critical * referenceSE && testMean > critical * testSE && quadratic > 0 && radius.isFinite
                ? ((center - radius) / quadratic, (center + radius) / quadratic) : nil
        } else {
            let margin = critical * standardError
            estimate = logScale ? exp(difference) : difference
            endpoints = logScale ? (exp(difference - margin), exp(difference + margin)) : (difference - margin, difference + margin)
        }
        guard estimate.isFinite else { throw Statistics.rangeError }
        var ciLow = lower.flatMap { _ in endpoints?.0 }.flatMap { $0.isFinite ? $0 : nil }
        var ciHigh = upper.flatMap { _ in endpoints?.1 }.flatMap { $0.isFinite ? $0 : nil }
        if !alternate, let lower, let upper, let lo = ciLow, let hi = ciHigh {
            let midpoint = logScale ? exp(log(lower) / 2 + log(upper) / 2) : lower / 2 + upper / 2
            ciLow = min(lo, midpoint)
            ciHigh = max(hi, midpoint)
        }
        let level = 1 - options.alpha * (alternate ? 2 : 1)
        let symbol = ratio ? "ρ" : "Δ", measure = ratio ? "Отношение" : "Разность"
        var tests: [[Cell]] = [], nulls: [String] = [], alternatives: [String] = [], pValue = 0.0
        for (isLower, limit) in [(true, lower), (false, upper)] {
            guard let limit else { continue }
            let t: Double
            if let se = ratioSE {
                let contrastSE = hypot(limit * se.reference - se.test * se.correlation,
                                       se.test * sqrt(1 - se.correlation * se.correlation))
                t = (refMean > 0 ? 1 : -1) * (testMean - limit * refMean) / contrastSE
            } else {
                t = (difference - (logScale ? log(limit) : limit)) / standardError
            }
            guard t.isFinite else { throw Statistics.rangeError }
            let p = try StudentT.survival(isLower ? t : -t, df: df)
            let null = symbol + (isLower ? " ≤ " : " ≥ ") + Cell.number(limit).text
            nulls.append(null)
            alternatives.append(symbol + (isLower ? " > " : " < ") + Cell.number(limit).text)
            tests.append([.text(null), .number(df), .number(t), .number(p)])
            pValue = max(pValue, p)
        }
        let passed = pValue <= options.alpha
        let decision = tests.count == 2
            ? (passed ? "Эквивалентность подтверждена" : "Эквивалентность не подтверждена")
            : (passed ? "Односторонняя гипотеза подтверждена" : "Односторонняя гипотеза не подтверждена")
        let defaults = selected.isEmpty && !effects && !intervalPlot && graphs.isEmpty
        let visible = defaults ? Set(OneSampleEquivalence.Table.allCases) : selected
        var tables: [MinitabProjectTable] = []
        if visible.contains(.method) {
            let rows: [[Cell]] = zip(sequences, treatmentOrder).map { sequence, testFirst in
                [.text("Последовательность \(sequence.label)"),
                 .text(testFirst ? "\(labels.test) → \(labels.reference)" : "\(labels.reference) → \(labels.test)")]
            }
            tables.append(.init(section: nil, title: "Метод", headers: ["Последовательность", "Порядок воздействий"], rows: rows))
            var parameters: [[Cell]] = [[.text("Уровень значимости α"), .number(options.alpha)]]
            if options.relative { parameters.append([.text("Среднее эталона для RMEAN"), .number(refMean)]) }
            tables.append(.init(section: nil, title: "Параметры проверки", headers: ["Параметр", "Значение"], rows: parameters))
        }
        if visible.contains(.descriptive) {
            tables.append(.init(section: nil, title: "Описательная статистика",
                headers: ["Последовательность", "N", "Период 1 · Среднее", "Период 1 · Стандартное отклонение",
                          "Период 2 · Среднее", "Период 2 · Стандартное отклонение"],
                rows: raw.map { [.text($0.first.label), .number(Double($0.first.count)), .number($0.first.mean),
                                 .number($0.first.deviation), .number($0.second.mean), .number($0.second.deviation)] }))
            tables.append(.init(section: nil, title: "Внутрисубъектное стандартное отклонение", headers: ["Значение"],
                                rows: [[.number(pooledDifferences / (2 * sqrt(2)))]]))
        }
        if effects || defaults {
            let totals = try used.map { pair in
                try TwoSampleEquivalence.Sample(label: pair.first.label, observations: zip(pair.first.values, pair.second.values).map { $0.0 + $0.1 })
            }
            let direction = order == 2 ? 1.0 : -1.0
            let carryover = direction * (totals[0].mean - totals[1].mean)
            let period = direction * (contrasts[1].mean - contrasts[0].mean) / 2
            // Estimates for the effects table use a two-sided interval.
            let effectCritical = try StudentT.inverseSurvival(options.alpha / 2, df: df)
            let rows = try [("Перенос", carryover, pooled(totals[0].deviation, totals[1].deviation) * rootWeight * 2),
                            ("Воздействие", difference, standardError), ("Период", period, standardError)].map { label, estimate, se in
                guard se.isFinite, estimate.isFinite else { throw Statistics.rangeError }
                let base: [Cell] = [.text(label), .number(estimate), .number(se), .number(df)]
                let statistic = estimate / se
                guard statistic.isFinite else { return base + [.missing, .missing, .missing, .missing] }
                let p = try StudentT.survival(abs(statistic), df: df) * 2
                return base + [.number(statistic), .number(p), .number(estimate - effectCritical * se), .number(estimate + effectCritical * se)]
            }
            tables.append(.init(section: nil, title: "Эффекты",
                                headers: ["Эффект", "Оценка", "Стандартная ошибка", "DF", "T", "p", "Нижняя граница ДИ", "Верхняя граница ДИ"], rows: rows))
        }
        func cell(_ optional: Double?) -> Cell { optional.map(Cell.number) ?? .missing }
        if visible.contains(.difference) {
            var headers = [measure, "Нижняя граница ДИ", "Верхняя граница ДИ", "Нижний предел", "Верхний предел", "Уровень доверия"]
            var data: [Cell] = [.number(estimate), cell(ciLow), cell(ciHigh), cell(lower), cell(upper), .number(level)]
            if logScale { headers.append("Разность логарифмов"); data.append(.number(difference)) }
            if scale != .ratio { headers.append("Стандартная ошибка"); data.append(.number(standardError)) }
            tables.append(.init(section: nil, title: measure + " средних", headers: headers, rows: [data]))
        }
        if visible.contains(.test) || visible.contains(.difference) {
            tables.append(.init(section: nil, title: "Решение", headers: ["H₀", "H₁", "p", "Результат"],
                rows: [[.text(nulls.joined(separator: " или ")), .text(alternatives.joined(separator: " и ")), .number(pValue), .text(decision)]]))
        }
        if visible.contains(.test) {
            tables.append(.init(section: nil, title: "Проверка гипотез", headers: ["H₀", "DF", "T", "p"], rows: tests))
        }
        if intervalPlot || visible.contains(.difference), (lower != nil && ciLow == nil) || (upper != nil && ciHigh == nil) {
            tables.append(.init(section: nil, title: "Доверительный интервал", headers: ["Результат"],
                                rows: [[.text("Конечный доверительный интервал для заданных границ не определён.")]]))
        } else if intervalPlot {
            var headers = OneSampleEquivalence.Plot.headers
            headers[0] = measure
            tables.append(.init(section: OneSampleEquivalence.plotSection, title: "\(labels.test) / \(labels.reference)", headers: headers,
                rows: [[.number(estimate), cell(ciLow), cell(ciHigh), cell(lower), cell(upper), .number(level), .text(decision)]]))
        }
        if graphs.contains(.profile) {
            let rows: [[Cell]] = zip(sequences, treatmentOrder).flatMap { sequence, testFirst in
                sequence.rows.map { [.number(Double($0.index)), .number(testFirst ? $0.second : $0.first), .number(testFirst ? $0.first : $0.second)] }
            }
            tables.append(.init(section: TwoSampleEquivalence.profileSection, title: "Профили пар",
                                headers: ["Строка", labels.reference, labels.test], rows: rows))
        }
        if graphs.contains(.period) {
            let rows: [[Cell]] = sequences.flatMap { sequence in
                sequence.rows.map { [.text(sequence.label), .number(Double($0.index)), .number($0.first), .number($0.second)] }
            }
            tables.append(.init(section: periodsSection, title: "График периодов",
                                headers: ["Последовательность", "Строка", "Период 1", "Период 2"], rows: rows))
        }
        if graphs.contains(.means) {
            let rows: [[Cell]] = raw.map { [.text($0.first.label), .number($0.first.mean), .number($0.second.mean)] }
            tables.append(.init(section: meansSection, title: "Средние по периодам",
                                headers: ["Последовательность", "Период 1", "Период 2"], rows: rows))
        }
        var run = AnalysisRun(title: title, worksheet: sheet.name, worksheetID: sheet.id, worksheetRevision: sheet.dataRevision,
                              inputs: sources.map(\.name), parameters: [], metrics: [])
        run.minitabSourceColumns = sources.map(\.id)
        run.minitabCommandLines = lines
        run.minitabTables = tables
        return run
    }
}
