import Foundation

public enum AssistantHypothesis {
    public static let title = "Проверка гипотез"

    public enum Kind: String, CaseIterable, Identifiable, Sendable {
        case oneT = "XTONE", twoT = "XTTWO", pairedT = "XPAIR"
        case oneSD = "XVONE", twoSD = "XVTWO", manySD = "XVARTEST"
        case oneProportion = "XPONE", twoProportions = "XPTWO", manyProportions = "XPCS"
        case goodness = "XTCHISQUARE", association = "XACHISQUARE", anova = "XONEWAY"

        public var id: Self { self }
        var reportTitle: String { "Помощник · " + title }
        public var title: String {
            switch self {
            case .oneT: "Одновыборочный t-тест"
            case .twoT: "Двухвыборочный t-тест"
            case .pairedT: "Парный t-тест"
            case .oneSD: "Проверка одного стандартного отклонения"
            case .twoSD: "Сравнение двух стандартных отклонений"
            case .manySD: "Сравнение нескольких стандартных отклонений"
            case .oneProportion: "Проверка доли дефектных изделий"
            case .twoProportions: "Сравнение двух долей дефектных изделий"
            case .manyProportions: "Сравнение нескольких долей дефектных изделий"
            case .goodness: "Критерий согласия χ²"
            case .association: "Критерий независимости χ²"
            case .anova: "Однофакторная ANOVA"
            }
        }

        public var usesSummary: Bool {
            self == .oneProportion || self == .twoProportions || self == .manyProportions || self == .goodness || self == .association
        }
        public var usesProportions: Bool {
            self == .oneProportion || self == .twoProportions || self == .manyProportions
        }
        public var canStack: Bool { self == .twoT || self == .twoSD || self == .manySD || self == .anova }
        public var needsTarget: Bool { self == .oneT || self == .oneSD || self == .oneProportion }
        public var hasAlternative: Bool { needsTarget || self == .twoT || self == .pairedT || self == .twoSD || self == .twoProportions }
        public var takesEffect: Bool { hasAlternative || self == .anova || self == .manyProportions }
        public var multipleSamples: Bool { self == .anova || self == .manySD }
    }

    struct Settings {
        var alpha = 0.05
        var alternative = Alternative.twoSided
        var target: Double?
        var effect: Double?
    }

    enum Input {
        case measurements([Column], factor: Column?)
        case proportions([TwoProportions.Sample], heading: String)
        case goodness(name: String, labels: [Cell], counts: [Double], targets: [Double], fractional: Bool)
        case association(CorrespondenceAnalysis.Table, row: String, column: String, sources: [Column])
    }

    private typealias NamedSample = (label: String, values: [Double?])

    static func report(_ kind: Kind, input: Input, settings: Settings, in sheet: Worksheet,
                       lines: [String], cancellation: () throws -> Void) throws -> AnalysisRun {
        let confidence = 1 - settings.alpha
        let options = settings
        guard confidence > 0, confidence < 1, options.target?.isFinite != false,
              options.effect.map({ $0 > 0 && $0.isFinite }) != false else {
            throw SigmaError.invalid("Проверьте уровень значимости, целевое значение и практически значимый эффект.")
        }
        var run: AnalysisRun
        var checks: [[Cell]] = [], diagnostics: [NamedSample] = []
        var p: Double?, power: Double?
        var powerMethod = ""
        let effect = options.effect
        switch input {
        case .measurements(let columns, let factor):
            let sources = columns + [factor].compactMap { $0 }
            let ids = sources.map(\.id)
            guard Set(ids).count == ids.count, columns.allSatisfy({ $0.kind == .numeric }) else {
                throw SigmaError.invalid("Укажите разные столбцы и числовые наблюдения.")
            }
            let samples: [NamedSample]
            if let factor, kind == .twoT || kind == .twoSD {
                let groups = try columns[0].testSamples(groupedBy: factor, cancellation: cancellation)
                samples = groups.map { (factor.displayText(for: $0.level), $0.values) }
            } else if let factor {
                let samplesAndMissing = try OneWayANOVA.factorSamples(columns[0], factor: factor)
                samples = samplesAndMissing.0.map { (factor.displayText(for: $0.level), $0.values.map(Optional.some)) }
            } else if kind == .pairedT, columns.count == 2 {
                let (first, second) = columns[0].pairedSampleNumbers(with: columns[1])
                samples = [(columns[0].name, first), (columns[1].name, second)]
            } else if kind == .oneT || kind == .twoT || kind == .oneSD || kind == .twoSD {
                samples = columns.map { ($0.name, $0.sampleNumbers) }
            } else {
                samples = columns.map { ($0.name, $0.numbers) }
            }
            let expected = kind.needsTarget ? 1 : 2
            guard kind.multipleSamples ? samples.count >= 3 : samples.count == expected else {
                throw SigmaError.invalid("Проверьте число выборок для выбранного теста.")
            }
            diagnostics = samples
            switch kind {
            case .oneT, .twoT, .pairedT:
                let result: TTestResult
                if kind == .pairedT {
                    let paired = try Statistics.pairedAnalysis(samples[0].values, samples[1].values, null: 0,
                                                               confidence: confidence, alternative: options.alternative)
                    diagnostics = [("Разность пар", paired.differences)]
                    result = paired.result
                } else if kind == .oneT {
                    result = try Statistics.oneSample(samples[0].values, null: options.target ?? 0,
                                                      confidence: confidence, alternative: options.alternative)
                } else {
                    result = try Statistics.twoSample(samples[0].values, samples[1].values, null: 0,
                                                      confidence: confidence, alternative: options.alternative)
                }
                let null = kind == .oneT ? options.target ?? 0 : 0
                let parameter = kind == .oneT ? "μ" : "μ₁ − μ₂"
                run = AnalysisRun(title: kind.title, worksheet: sheet.name, worksheetID: sheet.id, worksheetRevision: sheet.dataRevision,
                                  inputs: samples.map(\.label), parameters: ["H₀ \(parameter) = \(null)",
                                  "H₁ \(parameter) \(options.alternative.symbol) \(null)",
                                  kind == .twoT ? "Метод Уэлча" : "Критерий Стьюдента"], metrics: result.metrics(paired: kind == .pairedT))
                run.minitabTables = result.reportTables(sampleLabels: samples.map(\.label), paired: kind == .pairedT, confidence: confidence)
                run.tTestPlots = try TTestPlots.make(kinds: [.individual, .boxplot], samples: diagnostics, confidence: confidence,
                                                     alternative: options.alternative, result: result,
                                                     reference: kind == .twoT ? nil : null)
                p = result.p
                if let effect {
                    let delta = (options.alternative == .less ? -effect : effect) / result.standardError
                    power = try? tPower(df: result.df, delta: delta, alpha: options.alpha, alternative: options.alternative)
                    powerMethod = kind == .twoT ? "Приближение Уэлча" : "Нецентральное t-распределение"
                }
            case .oneSD, .twoSD, .manySD:
                let measured = try samples.map { name, data in
                    let values = try Statistics.observations(data)
                    return try OneVariance.Sample(label: name, values: values)
                }
                guard let alpha = Decimal(string: String(options.alpha), locale: Locale(identifier: "en_US_POSIX")) else {
                    throw Statistics.rangeError
                }
                if kind == .oneSD {
                    var settings = OneVariance.Options()
                    settings.confidence = confidence
                    settings.alternative = options.alternative
                    settings.usesStandardDeviation = true
                    settings.hypothesis = .init(value: options.target ?? 1, usesStandardDeviation: true)
                    run = try OneVariance.report(measured, options: settings, sheet: sheet, columns: ids,
                                                 command: lines, cancellation: cancellation)
                } else if kind == .twoSD {
                    var settings = TwoVariances.Options()
                    settings.alpha = alpha
                    settings.alternative = options.alternative
                    settings.standardDeviation = true
                    settings.hypothesis = .init(value: 1, usesStandardDeviation: true)
                    settings.plots = [.summary, .individual]
                    run = try TwoVariances.report(measured[0], measured[1], options: settings, sheet: sheet,
                                                   columns: ids, valueAxis: columns[0].name, command: lines, cancellation: cancellation)
                } else {
                    var settings = EqualVariances.Options()
                    settings.alpha = alpha
                    settings.plots = [.summary, .box]
                    run = try EqualVariances.fit(measured, levels: measured.map { [.text($0.label)] },
                                                factors: [factor?.name ?? "Выборка"], axis: "Измерение", sheet: sheet,
                                                columns: ids, command: lines, options: settings, cancellation: cancellation).run
                }
                p = probability(run, method: kind == .manySD ? "Множественные сравнения" : "Бонетт")
                if let effect, kind != .manySD {
                    let reference = kind == .oneSD ? options.target ?? 1 : measured[1].deviation
                    let delta = options.alternative == .less ? -effect : effect
                    let ratio = (reference + delta) / reference
                    if ratio > 0, ratio.isFinite {
                        let method: TestPower.Method = kind == .oneSD ? .oneVariance : .twoVariances
                        power = try? probabilityPower(method, baseline: 1, effect: ratio,
                            size: measured.map(\.count).min() ?? 0, settings: options, cancellation: cancellation)
                        powerMethod = "Приближение по дисперсиям"
                    }
                }
            case .anova:
                let input: OneWayANOVA.Input = factor.map { .stacked(response: columns[0], factor: $0) } ?? .separate(columns)
                let result = try OneWayANOVA.fit(input, method: .welch, comparison: .gamesHowell,
                                                 confidence: confidence, cancellation: cancellation)
                run = result.report(in: sheet, sourceColumns: sources)
                run.minitabTables = result.exportTables + [comparisonIntervals(result)]
                p = result.p
                if let effect {
                    var powers: [Double] = []
                    let family = Double(result.groups.count * (result.groups.count - 1) / 2)
                    for i in result.groups.indices {
                        for j in 0..<i {
                            try cancellation()
                            let first = result.groups[i], second = result.groups[j]
                            guard let s1 = first.sd, let s2 = second.sd else { continue }
                            let a = s1 * s1 / Double(first.count), b = s2 * s2 / Double(second.count)
                            let df = pow(a + b, 2) / (a * a / Double(first.count - 1) + b * b / Double(second.count - 1))
                            if let value = try? tPower(df: df, delta: effect / sqrt(a + b), alpha: options.alpha / family, alternative: .twoSided) {
                                powers.append(value)
                            }
                        }
                    }
                    power = powers.min()
                    powerMethod = "Минимум для попарных тестов Уэлча с поправкой Бонферрони"
                }
            default: throw SigmaError.invalid("Эта команда принимает сводные данные.")
            }
            run.minitabSourceColumns = ids

        case .proportions(let counts, let heading):
            guard counts.allSatisfy({ $0.trials > 0 && $0.events >= 0 && $0.events <= $0.trials }),
                  Set(counts.map(\.label)).count == counts.count else {
                throw SigmaError.invalid("Проверьте названия выборок и числа проверенных и дефектных изделий.")
            }
            let assumed = options.target.map { $0 / 100 }
            if kind == .oneProportion {
                guard counts.count == 1, let sample = counts.first,
                      let assumed, (0...1).contains(assumed) else {
                    throw SigmaError.invalid("Укажите одну выборку и целевой процент от 0 до 100.")
                }
                var opts = OneProportion.Options()
                opts.method = .clopperPearson
                opts.usesLikelihoodRatio = true
                opts.hypothesis = assumed
                opts.confidence = confidence
                opts.alternative = options.alternative
                let result = try OneProportion.estimate(sample, options: opts, cancellation: cancellation)
                run = OneProportion.Estimate.report([result], options: opts, sheet: sheet, columns: [], command: lines)
                p = result.p
            } else if kind == .twoProportions {
                guard counts.count == 2 else { throw SigmaError.invalid("Укажите две выборки.") }
                var opts = TwoProportions.Options()
                opts.confidence = confidence
                opts.alternative = options.alternative
                let result = try TwoProportions.test(.summary(counts[0], counts[1]), options: opts, cancellation: cancellation)
                run = result.report(sheet: sheet, columns: [], command: lines)
                p = result.fisherP
            } else {
                guard counts.count >= 3 else { throw SigmaError.invalid("Укажите не менее трёх выборок.") }
                let event = counts.first?.event?.text ?? "Дефект"
                let matrix = CorrespondenceAnalysis.Table(rowNames: counts.map(\.label), columnNames: [event, "Нет: " + event],
                    frequencies: counts.map { [Double($0.events), Double($0.trials - $0.events)] })
                run = try association(matrix, row: heading, column: "Результат", sheet: sheet, cancellation: cancellation)
                p = probability(run, method: "Пирсон")
                checks += expectedChecks(run)
            }
            checks += counts.map { [.text($0.label), .text("Проверено изделий"), .number(Double($0.trials))] }
            if let effect {
                let sign = options.alternative == .less ? -1.0 : 1.0
                let reference = assumed ?? counts[0].proportion
                let comparison = reference + sign * effect / 100
                if (0...1).contains(comparison), (0..<1).contains(reference), reference > 0 {
                    power = try? probabilityPower(kind == .oneProportion ? .oneProportion : .proportions,
                        baseline: reference, effect: comparison, size: counts.map(\.trials).min() ?? 0,
                        settings: options, cancellation: cancellation)
                    powerMethod = kind == .manyProportions ? "Ориентир для двух групп минимального размера" : "Нормальное приближение"
                }
            }

        case .goodness(let name, let labels, let counts, let targets, let fractional):
            run = try CategoricalGoodness.report(sheet: sheet, raw: nil, counts: counts, labels: labels,
                probabilities: targets.map { $0 / 100 }, historical: nil, sources: [], command: lines.joined(separator: "\n"),
                fractionalCounts: fractional, cancellation: cancellation)
            p = run.minitabTables?.last?.rows.first?.last?.number
            if let rows = run.minitabTables?.first?.rows {
                checks.append([.text(name), .text("Категории с ожидаемой частотой меньше 5"),
                               .number(Double(rows.count { ($0[3].number ?? 0) < 5 }))])
            }

        case .association(let table, let row, let column, let sources):
            run = try association(table, row: row, column: column, sheet: sheet, cancellation: cancellation)
            run.minitabSourceColumns = sources.map(\.id)
            p = probability(run, method: "Пирсон")
            checks += expectedChecks(run)
        }

        for (label, values) in diagnostics {
            try cancellation()
            let data = values.compactMap { $0 }
            let outliers = BoxPlotSummary.fit(data, whiskersAtObservations: true)?.outliers.count ?? 0
            checks += [[.text(label), .text("Наблюдения"), .number(Double(data.count))],
                       [.text(label), .text("Пропуски"), .number(Double(values.count - data.count))],
                       [.text(label), .text("Выбросы по межквартильному размаху"), .number(Double(outliers))]]
        }
        try cancellation()
        run.title = kind.reportTitle
        run.minitabCommandLines = lines
        let tTest = kind == .oneT || kind == .pairedT || kind == .twoT
        let conclusion = p.map { probability in
            let reject = tTest ? probability < options.alpha : probability <= options.alpha
            return reject ? "Нулевая гипотеза отклонена" : "Недостаточно данных для отклонения нулевой гипотезы"
        } ?? "p-value недоступно для этих данных"
        var tables = [MinitabProjectTable(section: nil, title: "Итог проверки", headers: ["α", "p-value", "Вывод"],
                                           rows: [[.number(options.alpha), cell(p), .text(conclusion)]])]
        tables += run.minitabTables ?? []
        if let effect, kind.takesEffect {
            tables.append(.init(section: nil, title: "Мощность для практически значимого эффекта",
                                headers: ["Эффект", "Мощность", "Метод"],
                                rows: [[.number(effect), cell(power), .text(powerMethod.isEmpty ? "Нет оценки при заданных параметрах" : powerMethod)]]))
        }
        tables.append(.init(section: nil, title: "Карта проверки", headers: ["Выборка", "Проверка", "Значение"], rows: checks))
        run.minitabTables = tables
        return run
    }

    private static func comparisonIntervals(_ result: OneWayANOVA.Result) -> MinitabProjectTable {
        // Minitab Assistant One-Way ANOVA: fit individual half-widths to Games–Howell pair margins.
        let count = result.groups.count
        var sums = Array(repeating: 0.0, count: count)
        for pair in result.pairs {
            let margin = (pair.upper - pair.lower) / 2
            sums[pair.first] += margin
            sums[pair.second] += margin
        }
        let shared = sums.reduce(0, +) / (2 * Double(count - 1))
        return .init(section: nil, title: "Интервалы сравнения средних",
                     headers: ["Выборка", "Среднее", "Нижняя граница", "Верхняя граница"],
                     rows: result.groups.map { group in
            let margin = max(0, (sums[group.id] - shared) / Double(count - 2))
            return [.text(group.name), .number(group.mean), cell(group.mean - margin), cell(group.mean + margin)]
        })
    }

    private static func association(_ matrix: CorrespondenceAnalysis.Table, row: String, column: String,
                                    sheet: Worksheet, cancellation: () throws -> Void) throws -> AnalysisRun {
        let columns = matrix.columnNames.count, rows = matrix.rowNames.count
        guard rows >= 2, columns >= 2, matrix.frequencies.count == rows,
              rows <= WorkbookReading.maxCells / columns,
              Set(matrix.rowNames).count == rows, Set(matrix.columnNames).count == columns,
              matrix.frequencies.allSatisfy({ values in
                  values.count == columns && values.allSatisfy { $0.isFinite && $0 >= 0 && $0.rounded() == $0 }
              }) else { throw SigmaError.invalid("Проверьте матрицу целых неотрицательных частот и её подписи.") }
        var run = AnalysisRun(title: CrossTabulation.title, worksheet: sheet.name, worksheetID: sheet.id,
                              worksheetRevision: sheet.dataRevision, inputs: [row, column], metrics: [])
        run.minitabTables = try CrossTabulation.tables(matrix, rowHeading: row, columnHeading: column,
            display: [.counts, .expected, .rowPercent, .contribution], test: true, margins: true, cancellation: cancellation)
        return run
    }

    private static func probability(_ run: AnalysisRun, method: String) -> Double? {
        for table in run.minitabTables ?? [] where table.headers.last == "p-value" {
            if let row = table.rows.first(where: { $0.dropLast().contains(.text(method)) }) { return row.last?.number }
        }
        return nil
    }

    private static func expectedChecks(_ run: AnalysisRun) -> [[Cell]] {
        let rows = run.minitabTables?.first { $0.title == "Малые ожидаемые частоты" }?.rows ?? []
        return rows.map { [.text("Таблица частот"), $0[0], $0[1]] }
    }

    private static func cell(_ value: Double?) -> Cell {
        guard let value, value.isFinite else { return .missing }
        return .number(value)
    }

    private static func tPower(df: Double, delta: Double, alpha: Double, alternative: Alternative) throws -> Double {
        let critical = try StudentT.inverseSurvival(alternative == .twoSided ? alpha / 2 : alpha, df: df)
        switch alternative {
        case .greater: return try StudentT.noncentralTail(critical, df: df, delta: delta, upper: true)
        case .less: return try StudentT.noncentralTail(-critical, df: df, delta: delta, upper: false)
        case .twoSided:
            return try min(1, StudentT.noncentralTail(-critical, df: df, delta: delta, upper: false)
                + StudentT.noncentralTail(critical, df: df, delta: delta, upper: true))
        }
    }

    private static func probabilityPower(_ method: TestPower.Method, baseline: Double, effect: Double, size: Int,
                                         settings: Settings, cancellation: () throws -> Void) throws -> Double? {
        try TestPower.calculate(method: method, reference: baseline, alpha: settings.alpha, alternative: settings.alternative,
                                sizes: [size], effects: [effect], targets: [], draw: false, additionalSizes: [],
                                lengths: [], variance: .init(), levels: 2, cancellation: cancellation).rows.first?.power
    }
}
