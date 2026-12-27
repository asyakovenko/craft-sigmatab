import Foundation

public enum EMP {
    public static let title = "Оценка процесса измерений (EMP)"
    private static let probableErrorFactor = 0.6744897501960817

    public enum Section: String, CaseIterable, Codable, Identifiable, Sendable {
        case variation = "TVARCOMP", statistics = "TESTAT", resolution = "TRESO", risk = "TRISK"
        case variancePlot = "GVARIANCE", repeatability = "GREPEAT", signal = "GSIGNAL"
        case parallelism = "GPARALLELISM", mainEffects = "GMAIN", operatorDispersion = "GMRANGE"
        public var id: Self { self }
        public var title: String {
            switch self {
            case .variation: "Компоненты вариации"
            case .statistics: "Статистики и классификация EMP"
            case .resolution: "Эффективное разрешение измерений"
            case .risk: "Вероятности ошибок классификации"
            case .variancePlot: "Вклад компонентов вариации"
            case .repeatability: "Повторяемость измерений"
            case .signal: "Отношение сигнала к шуму"
            case .parallelism: "Параллельность профилей операторов"
            case .mainEffects: "Главные эффекты операторов (ANOME)"
            case .operatorDispersion: "Разброс измерений по операторам"
            }
        }
    }

    public enum Storage: String, CaseIterable, Identifiable, Sendable {
        case variance = "SVARCOMP", contribution = "SPCONTRIBUTION", deviation = "SSTDDEV"
        public var id: Self { self }
        public var title: String {
            switch self {
            case .variance: "Компоненты дисперсии"
            case .contribution: "Доли общей вариации, %"
            case .deviation: "Стандартные отклонения"
            }
        }
    }

    public struct Options: Codable, Equatable, Sendable {
        public static let defaultSections = Set(Section.allCases.filter { $0 != .risk })
        public var method = GageRR.Method.anova
        public var decisionAlpha = 0.05
        public var increment: Double?
        public var lowerSpec: Double?
        public var upperSpec: Double?
        public var historicalSigma: Double?
        public var sections = defaultSections
        public init() {}

        var valid: Bool {
            decisionAlpha > 0 && decisionAlpha < 0.5
                && [increment, historicalSigma].allSatisfy { $0.map { $0.isFinite && $0 > 0 } ?? true }
                && [lowerSpec, upperSpec].allSatisfy { $0?.isFinite ?? true }
                && (lowerSpec == nil || upperSpec == nil || (lowerSpec ?? 0) < (upperSpec ?? 0))
        }

        var canEstimateRisk: Bool { method == .anova && (lowerSpec != nil || upperSpec != nil) }
    }

    public enum Classification: Int, CaseIterable, Sendable {
        case first = 1, second, third, fourth

        public init(icc: Double) {
            switch icc {
            case 0.8...: self = .first
            case 0.5...: self = .second
            case 0.2...: self = .third
            default: self = .fourth
            }
        }

        public var title: String { "Класс \(rawValue)" }
    }

    public struct Component: Codable, Equatable, Identifiable, Sendable {
        public let source: GageRR.Source
        public let variance: Double
        public var id: GageRR.Source { source }
        public var sigma: Double { sqrt(variance) }
    }

    public struct Resolution: Codable, Equatable, Sendable {
        public let current: Double
        public let smallest: Double
        public let largest: Double
        public let lowerBound: Double

        public var guidance: String {
            if current < lowerBound { return "Округлите измерения до более крупного шага и повторите исследование." }
            if current < smallest { return "Рассмотрите округление измерений до более крупного шага." }
            if current > largest { return "Для устойчивых измерений нужен меньший шаг." }
            return "Шаг подходит для данной измерительной системы."
        }
    }

    public struct Result: Codable, Equatable, Sendable {
        public let options: Options
        public let study: GageRR.Result
        public let components: [Component]
        public let degreesOfFreedom: Double?
        public let resolution: Resolution
        public let risk: GageMisclassification?
        public let mainEffects: ControlChartSeries?
        public let operatorDispersion: ControlChartSeries?

        public var total: Double { variance(.total) ?? 0 }
        public var testRetest: Double { sqrt(variance(.repeatability) ?? 0) }
        public var probableError: Double { testRetest * EMP.probableErrorFactor }
        public var iccWithoutBias: Double? { correlation((variance(.partToPart) ?? 0) + (variance(.repeatability) ?? 0)) }
        public var iccWithBias: Double? {
            guard study.operatorCount != nil else { return nil }
            return correlation((variance(.partToPart) ?? 0) + (variance(.repeatability) ?? 0) + (variance(.operatorEffect) ?? 0))
        }
        public var iccWithInteraction: Double? { variance(.interaction) == nil ? nil : correlation(total) }
        public var biasImpact: Double? { impact(iccWithBias) }
        public var interactionImpact: Double? { impact(iccWithInteraction) }

        public var sections: Set<Section> {
            var visible = options.sections
            if risk == nil { visible.remove(.risk) }
            if study.operatorCount == nil { visible.subtract([.parallelism, .mainEffects, .operatorDispersion]) }
            return visible
        }

        public func contribution(_ component: Component) -> Double? {
            total > 0 ? 100 * (component.variance / total) : nil
        }

        public func storageColumn(_ statistic: Storage) -> Column {
            let name: String
            let values: [Cell]
            switch statistic {
            case .variance:
                name = "VarComp"
                values = components.map { .number($0.variance) }
            case .contribution:
                name = "%Total"
                values = components.map { contribution($0).map(Cell.number) ?? .missing }
            case .deviation:
                name = "StdDev"
                values = components.map { .number($0.sigma) }
            }
            return Column(id: statistic.rawValue, name: name, kind: .numeric, values: values)
        }

        public func report(in sheet: Worksheet) -> AnalysisRun {
            AnalysisRun(title: "\(EMP.title) · \(options.method.rawValue)", worksheet: sheet.name, worksheetID: sheet.id,
                        worksheetRevision: sheet.dataRevision, inputs: study.inputs, metrics: [], emp: self)
        }

        private func variance(_ source: GageRR.Source) -> Double? {
            components.first(where: { $0.source == source })?.variance
        }

        private func correlation(_ denominator: Double) -> Double? {
            denominator > 0 ? (variance(.partToPart) ?? 0) / denominator : nil
        }

        private func impact(_ adjusted: Double?) -> Double? {
            guard let adjusted, let baseline = iccWithoutBias else { return nil }
            return baseline - adjusted
        }

        func validate() throws {
            try study.validate()
            let allowed: [GageRR.Source] = [.repeatability, .operatorEffect, .interaction, .partToPart, .total]
            guard options.valid, study.options.method == .anova, !study.isNested,
                  components.map(\.source) == allowed.filter({ source in components.contains { $0.source == source } }),
                  [.repeatability, .partToPart, .total].allSatisfy({ variance($0) != nil }),
                  (variance(.operatorEffect) != nil) == (study.operatorCount != nil),
                  (options.method != .ranges || (study.operatorCount != nil && variance(.interaction) == nil)),
                  components.allSatisfy({ $0.variance.isFinite && $0.variance >= 0 }),
                  degreesOfFreedom.map({ $0.isFinite && $0 > 0 }) ?? (options.method == .ranges && study.repetitions > 20),
                  resolution.current.isFinite, resolution.current > 0,
                  [resolution.lowerBound, resolution.smallest, resolution.largest].allSatisfy({ $0.isFinite && $0 >= 0 }),
                  resolution.lowerBound <= resolution.smallest, resolution.smallest <= resolution.largest,
                  (risk != nil) == (options.sections.contains(.risk) && options.canEstimateRisk), risk?.valid ?? true,
                  Self.valid(mainEffects, count: study.operatorCount, kind: .mean),
                  Self.valid(operatorDispersion, count: study.operatorCount, kind: study.repetitions <= 8 ? .range : .standardDeviation)
            else { throw SigmaError.invalid("Повреждён отчёт EMP.") }
        }

        private static func valid(_ chart: ControlChartSeries?, count: Int?, kind: ControlChartKind) -> Bool {
            guard let count else { return chart == nil }
            guard let chart, chart.kind == kind, chart.points.count == count else { return false }
            return chart.points.enumerated().allSatisfy { index, point in
                point.index == index + 1 && point.label != nil && point.size > 0 && point.value?.isFinite == true
                    && (point.limits.map { $0.lower.isFinite && $0.center.isFinite && $0.upper.isFinite
                        && $0.lower <= $0.center && $0.center <= $0.upper } ?? true)
            }
        }
    }

    public static func fit(parts: Column, operators: Column?, measurements: Column, options: Options = .init(),
                           cancellation: () throws -> Void = {}) throws -> Result {
        guard options.valid, options.method == .anova || operators != nil else {
            throw SigmaError.invalid("Проверьте границы допуска, уровень значимости и положительные значения шага и σ. Для X̄ и R укажите операторов.")
        }
        let (study, origin, means) = try GageRR.calculate(parts: parts, operators: operators, measurements: measurements,
                                                         options: .init(), cancellation: cancellation)
        let parts = study.partCount, operators = study.operatorCount ?? 1, repetitions = study.repetitions
        let groups = study.groups
        let grandMean = try Statistics.sampleCenter(means).mean
        let operatorMeans = try (0..<operators).map { index in
            try Statistics.sampleCenter(Array(means[(index * parts)..<((index + 1) * parts)])).mean
        }
        let ranges = groups.map { ($0.measurements.max() ?? 0) - ($0.measurements.min() ?? 0) }
        let meanRange = try Statistics.center(ranges)
        let repeatability: Double, operatorVariance: Double?, interaction: Double?, partVariance: Double, df: Double?
        if options.method == .anova {
            let variances = Dictionary(uniqueKeysWithValues: study.components.map { ($0.source, $0.variance) })
            repeatability = variances[.repeatability] ?? 0
            operatorVariance = variances[.operatorEffect]
            interaction = variances[.interaction]
            partVariance = variances[.partToPart] ?? 0
            df = (study.reduced ?? study.full).first { $0.source == .repeatability }.map { Double($0.df) }
        } else {
            let partMeans = try (0..<parts).map { index in
                try Statistics.sampleCenter(stride(from: index, to: means.count, by: parts).map { means[$0] }).mean
            }
            func rangeVariance(_ sample: [Double], adjustment: Double) throws -> Double {
                let factor = EMPTables.rangeFactor(repetitions: sample.count, groups: 1)
                guard factor > 0 else { throw Statistics.rangeError }
                return max(0, pow(((sample.max() ?? 0) - (sample.min() ?? 0)) / factor, 2) - adjustment)
            }
            let factor = EMPTables.rangeFactor(repetitions: repetitions, groups: groups.count)
            guard factor > 0 else { throw Statistics.rangeError }
            repeatability = pow(meanRange / factor, 2)
            operatorVariance = try rangeVariance(operatorMeans, adjustment: repeatability / Double(parts * repetitions))
            partVariance = try rangeVariance(partMeans, adjustment: repeatability / Double(operators * repetitions))
            interaction = nil
            df = EMPTables.rangeDegrees(repetitions: repetitions, groups: groups.count)
        }
        let gageVariance = repeatability + (operatorVariance ?? 0) + (interaction ?? 0)
        let total = gageVariance + partVariance
        guard total.isFinite else { throw Statistics.rangeError }
        var components = [Component(source: .repeatability, variance: repeatability)]
        if let operatorVariance { components.append(Component(source: .operatorEffect, variance: operatorVariance)) }
        if let interaction { components.append(Component(source: .interaction, variance: interaction)) }
        components += [Component(source: .partToPart, variance: partVariance), Component(source: .total, variance: total)]

        let risk: GageMisclassification?
        if options.sections.contains(.risk), options.canEstimateRisk {
            let historicalVariance = options.historicalSigma.map { $0 * $0 }
            let riskPart = historicalVariance.flatMap { $0.isFinite && $0 >= gageVariance ? $0 - gageVariance : nil }
            risk = GageMisclassification.estimate(mean: grandMean, partSigma: sqrt(riskPart ?? partVariance),
                                                  gageSigma: sqrt(gageVariance), lower: options.lowerSpec.map { $0 - origin },
                                                  upper: options.upperSpec.map { $0 - origin })
        } else { risk = nil }

        let probableError = sqrt(repeatability) * probableErrorFactor
        let resolution = Resolution(current: options.increment ?? inferredIncrement(groups),
                                    smallest: 0.22 * probableError, largest: 2.2 * probableError,
                                    lowerBound: 0.1 * probableError)
        let effects: ControlChartSeries?, dispersion: ControlChartSeries?
        if operators >= 2 {
            let alpha = options.decisionAlpha
            let critical = try df.map { try StudentT.inverseSurvival(alpha / 2, df: $0) }
            let delta = critical.map { $0 * (sqrt(repeatability) / sqrt(Double(parts * repetitions))) }
            let meanLimits = delta.map { ControlLimits(lower: grandMean - $0, center: grandMean, upper: grandMean + $0) }
            let labels = stride(from: 0, to: groups.count, by: parts).map { groups[$0].operatorName ?? "" }
            let useRanges = repetitions <= 8
            let subgroupDispersion = useRanges ? ranges : study.charts[1].points.map { pow($0.value ?? 0, 2) }
            let values = try (0..<operators).map { index in
                let average = try Statistics.center(Array(subgroupDispersion[(index * parts)..<((index + 1) * parts)]))
                return useRanges ? average : sqrt(average)
            }
            let dispersionCenter = try Statistics.center(values)
            let factors: (lower: Double, upper: Double)
            if let table = EMPTables.operatorRangeFactors(parts: parts, operators: operators, repetitions: repetitions, alpha: alpha) {
                factors = table
            } else {
                let rangeDF = EMPTables.rangeDegrees(repetitions: repetitions, groups: parts)
                let df = useRanges ? (rangeDF ?? 0) : Double(parts * (repetitions - 1))
                let ratio = useRanges ? EMPTables.rangeFactor(repetitions: repetitions, groups: parts)
                    / EMPTables.rangeFactor(repetitions: repetitions, groups: groups.count) : 1
                factors = try (ratio * sqrt(ChiSquare.quantile(alpha / 2, df: df) / df),
                               ratio * sqrt(ChiSquare.quantile(1 - alpha / 2, df: df) / df))
            }
            let dispersionLimits = ControlLimits(lower: dispersionCenter * factors.lower, center: dispersionCenter,
                                                 upper: dispersionCenter * factors.upper)
            func series(_ kind: ControlChartKind, values: [Double], limits: ControlLimits?) -> ControlChartSeries {
                let offset = kind == .mean ? origin : 0
                let points = values.enumerated().map { index, value in
                    let signal = limits.map { value < $0.lower || value > $0.upper } ?? false
                    return ControlChartPoint(index: index + 1, label: labels[index], size: parts * repetitions,
                                             exposure: nil, value: value + offset, limits: limits?.adding(offset),
                                             tests: signal ? [1] : [], benneyan: nil)
                }
                return ControlChartSeries(kind: kind, points: points, unit: nil)
            }
            effects = series(.mean, values: operatorMeans, limits: meanLimits)
            dispersion = series(useRanges ? .range : .standardDeviation, values: values, limits: dispersionLimits)
        } else { effects = nil; dispersion = nil }

        let result = Result(options: options, study: study, components: components, degreesOfFreedom: df,
                            resolution: resolution, risk: risk, mainEffects: effects, operatorDispersion: dispersion)
        try result.validate()
        return result
    }

    private static func inferredIncrement(_ groups: [GageRR.MeasurementGroup]) -> Double {
        var power = 0
        for group in groups {
            for value in group.measurements where value != 0 {
                let sections = String(abs(value)).split(separator: "e")
                let exponent = sections.count == 2 ? Int(sections[1]) ?? 0 : 0
                let fraction = sections[0].split(separator: ".").dropFirst().first ?? ""
                let places = fraction.reversed().drop(while: { $0 == "0" }).count
                power = min(power, exponent - places)
            }
        }
        return max(pow(10, Double(power)), .leastNonzeroMagnitude)
    }
}

extension EMP.Result: TabularReport {
    var exportTables: [MinitabProjectTable] {
        func number(_ value: Double?) -> Cell { value.map(Cell.number) ?? .missing }
        func table(_ title: String, _ headers: [String], _ rows: [[Cell]]) -> MinitabProjectTable {
            MinitabProjectTable(section: EMP.title, title: title, headers: headers, rows: rows)
        }
        var conditions: [[Cell]] = [
            [.text("Метод"), .text(options.method.rawValue)],
            [.text("Детали"), .number(Double(study.partCount))],
            [.text("Повторения"), .number(Double(study.repetitions))],
            [.text("Строки с пропусками"), .number(Double(study.omittedRows))]
        ]
        if let count = study.operatorCount {
            conditions.append([.text("Операторы"), .number(Double(count))])
            conditions.append([.text("Уровень значимости"), .number(options.decisionAlpha)])
        }
        for (name, value) in [("Нижняя граница", options.lowerSpec), ("Верхняя граница", options.upperSpec),
                              ("Историческая σ", options.historicalSigma), ("Шаг измерений", options.increment)] {
            if let value { conditions.append([.text(name), .number(value)]) }
        }
        var tables = [table("Условия исследования", ["Параметр", "Значение"], conditions)]
        if sections.contains(.variation) {
            tables.append(table(EMP.Section.variation.title, ["Источник", "Дисперсия", "% общей", "Ст. отклонение"],
                                components.map { [.text($0.source.rawValue), .number($0.variance),
                                                  number(contribution($0)), .number($0.sigma)] }))
        }
        if sections.contains(.statistics) {
            func statistic(_ name: String, _ value: Double?, classify: Bool = false) -> [Cell] {
                let label = classify ? value.map { Cell.text(EMP.Classification(icc: $0).title) } : nil
                return [.text(name), number(value), label ?? .missing]
            }
            var rows = [statistic("Ошибка повторного измерения", testRetest), statistic("Степени свободы", degreesOfFreedom),
                        statistic("Вероятная ошибка", probableError), statistic("ICC без смещения", iccWithoutBias, classify: true)]
            if study.operatorCount != nil {
                rows += [statistic("ICC со смещением", iccWithBias, classify: true), statistic("Влияние смещения", biasImpact)]
            }
            if components.contains(where: { $0.source == .interaction }) {
                rows += [statistic("ICC со смещением и взаимодействием", iccWithInteraction, classify: true),
                         statistic("Влияние смещения и взаимодействия", interactionImpact)]
            }
            tables.append(table("Статистики EMP", ["Статистика", "Значение", "Класс"], rows))
        }
        if sections.contains(.resolution) {
            tables.append(table(EMP.Section.resolution.title, ["Показатель", "Значение"], [
                [.text("Вероятная ошибка"), .number(probableError)],
                [.text("Нижняя граница шага"), .number(resolution.lowerBound)],
                [.text("Наименьший эффективный шаг"), .number(resolution.smallest)],
                [.text("Текущий шаг измерений"), .number(resolution.current)],
                [.text("Наибольший эффективный шаг"), .number(resolution.largest)],
                [.text("Рекомендация"), .text(resolution.guidance)]
            ]))
        }
        if sections.contains(.risk), let risk {
            tables.append(table(EMP.Section.risk.title, ["Решение", "Совместная вероятность", "Условная вероятность"], [
                [.text("Принять негодную деталь"), .number(risk.jointFalseAccept), number(risk.falseAcceptGivenBad)],
                [.text("Отклонить годную деталь"), .number(risk.jointFalseReject), number(risk.falseRejectGivenGood)]
            ]))
        }
        return tables
    }
}
