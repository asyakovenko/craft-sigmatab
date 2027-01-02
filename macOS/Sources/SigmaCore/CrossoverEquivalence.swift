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
        let byTreatment = zip(raw, treatmentOrder).map { $0.1 ? ($0.0.first, $0.0.second) : ($0.0.second, $0.0.first) }
        if logScale {
            for pair in raw {
                try pair.first.validateLogValues()
                try pair.second.validateLogValues()
            }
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
        let origins = byTreatment.map { test, reference in logScale ? test.ratioOrigin(reference) : 1 }
        let contrasts = try byTreatment.indices.map { index in
            let (test, reference) = byTreatment[index]
            return try test.pairedDifference(from: reference, label: test.label, logarithmic: logScale, origin: origins[index])
        }
        let shift = NormalCapability.distance(contrasts[0].mean / 2, -contrasts[1].mean / 2,
                                              (contrasts[0].meanResidual + contrasts[1].meanResidual) / 2)
        let offset = logScale ? contrasts[0].mean / 2 + contrasts[1].mean / 2 : shift.high
        let residual = shift.low
        func logContrast(at limit: Double) -> Double {
            offset + TwoSampleEquivalence.Sample.logRatio(origins[0], limit, divisor: limit, factor: origins[1]) / 2
        }
        let difference = logScale ? logContrast(at: 1) : offset
        let pooledDifferences = pooled(contrasts[0].deviation, contrasts[1].deviation)
        let standardError = pooledDifferences * rootWeight
        guard standardError.isFinite, standardError > 0 || scale == .ratio else {
            throw SigmaError.invalid("Для перекрёстного TOST нужна ненулевая изменчивость внутри последовательностей.")
        }
        let critical = try StudentT.inverseSurvival(options.alpha, df: df)
        let estimate: Double
        var endpoints: (Double, Double)?
        let testMean = zip(raw, treatmentOrder).reduce(0.0) { $0 + ($1.1 ? $1.0.first.mean : $1.0.second.mean) / 2 }
        if scale == .ratio {
            guard refMean != 0 else { throw SigmaError.invalid("Для отношения среднее эталона должно отличаться от нуля.") }
            estimate = testMean / refMean
            let testSD = pooled(byTreatment[0].0.deviation, byTreatment[1].0.deviation)
            let refSD = pooled(byTreatment[0].1.deviation, byTreatment[1].1.deviation)
            let testSE = testSD * rootWeight, referenceSE = refSD * rootWeight
            endpoints = testMean > critical * testSE
                ? try TwoSampleEquivalence.pairedInterval(byTreatment, estimate: estimate, referenceMean: refMean,
                    referenceSE: referenceSE, rootWeight: rootWeight, df: df, critical: critical) : nil
        } else {
            let margin = critical * standardError
            estimate = logScale ? TwoSampleEquivalence.Sample.ratioEstimate(difference, contrast: logContrast) : difference
            endpoints = logScale
                ? (TwoSampleEquivalence.Sample.ratioEstimate(difference, margin: -margin, contrast: logContrast),
                   TwoSampleEquivalence.Sample.ratioEstimate(difference, margin: margin, contrast: logContrast))
                : (difference + (residual - margin), difference + (residual + margin))
        }
        guard estimate.isFinite else { throw Statistics.rangeError }
        let level = 1 - options.alpha * (alternate ? 2 : 1)
        let symbol = ratio ? "ρ" : "Δ", measure = ratio ? "Отношение" : "Разность"
        var tests: [[Cell]] = [], nulls: [String] = [], alternatives: [String] = [], pValue = 0.0
        for (isLower, limit) in [(true, lower), (false, upper)] {
            guard let limit else { continue }
            let t: Double
            if scale == .ratio {
                let (contrast, deltas) = try TwoSampleEquivalence.ratioContrasts(byTreatment, at: limit)
                let contrastSE = pooled(deltas[0].deviation, deltas[1].deviation) * rootWeight
                t = (refMean > 0 ? 1 : -1) * contrast / contrastSE
            } else {
                let distance = logScale ? logContrast(at: limit) : (difference - limit) + residual
                t = distance / standardError
            }
            guard t.isFinite else { throw Statistics.rangeError }
            let p: Double
            if scale == .difference {
                p = try OneSampleEquivalence.differenceTail(t, lower: isLower, df: df, alpha: options.alpha,
                    distance: difference, residual: residual, limit: limit, error: standardError,
                    critical: critical, interval: &endpoints) { unit in
                    let n = Decimal(contrasts[0].count), m = Decimal(contrasts[1].count)
                    // Center each sequence separately before combining means.
                    let parts = try byTreatment.indices.map { index in
                        let (test, reference) = byTreatment[index]
                        return try Statistics.pairedMoments(zip(test.values, reference.values), count: test.count,
                                                            null: contrasts[index].mean, scale: unit)
                    }
                    let ss = parts[0].squares + parts[1].squares
                    let center = NormalCapability.distance(contrasts[0].mean / 2, -contrasts[1].mean / 2, -limit)
                    let mean = EqualVariances.decimal(center.high / unit) + EqualVariances.decimal(center.low / unit)
                        + (parts[0].mean + parts[1].mean) / 2
                    return (ss / (n+m-2) * (1/n + 1/m) / 4, mean)
                }
            } else {
                p = try StudentT.survival(isLower ? t : -t, df: df)
            }
            let value = AnalysisMetric.reportText(limit, precise: true)
            let null = symbol + (isLower ? " ≤ " : " ≥ ") + value
            nulls.append(null)
            alternatives.append(symbol + (isLower ? " > " : " < ") + value)
            tests.append([.text(null), .number(df), .number(t), .number(p)])
            pValue = max(pValue, p)
        }
        var ciLow = lower.flatMap { _ in endpoints?.0 }.flatMap { $0.isFinite ? $0 : nil }
        var ciHigh = upper.flatMap { _ in endpoints?.1 }.flatMap { $0.isFinite ? $0 : nil }
        if !alternate, let lower, let upper, let lo = ciLow, let hi = ciHigh {
            let midpoint = logScale ? exp(log(lower) / 2 + log(upper) / 2) : lower / 2 + upper / 2
            ciLow = min(lo, midpoint)
            ciHigh = max(hi, midpoint)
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
            // Center log products within each sequence before pooling their spread.
            let origin = raw[0].first.mean
            let totals = try raw.map { pair in
                let sums = zip(pair.first.values, pair.second.values).map { x, y in
                    logScale ? TwoSampleEquivalence.Sample.logRatio(x, pair.first.values[0],
                        divisor: pair.second.values[0], factor: y) : (x - origin) + (y - origin)
                }
                return try TwoSampleEquivalence.Sample(label: pair.first.label, observations: sums)
            }
            let direction = order == 2 ? 1.0 : -1.0
            let totalShift = logScale ? TwoSampleEquivalence.Sample.logRatio(raw[0].first.values[0],
                raw[1].first.values[0], divisor: raw[1].second.values[0], factor: raw[0].second.values[0]) : 0
            let carryover = direction * (totals[0].contrast(with: totals[1]) + totalShift)
            let periodShift = logScale ? TwoSampleEquivalence.Sample.logRatio(origins[1], origins[0]) : 0
            let period = direction * (contrasts[1].contrast(with: contrasts[0]) + periodShift) / 2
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
