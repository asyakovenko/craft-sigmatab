import Foundation

public enum GageRR {
    public static let title = "Перекрёстное исследование Gage R&R"
    public static let nestedTitle = "Вложенное исследование Gage R&R"

    public enum Design: String, Codable, Equatable, Sendable {
        case crossed, nested
    }

    public enum Method: String, CaseIterable, Codable, Sendable {
        case anova = "ANOVA"
        case ranges = "X̄ и R"
    }

    public struct Options: Codable, Equatable, Sendable {
        public var method = Method.anova
        public var design: Design?
        public var alpha = 0.05
        public var multiplier = 6.0
        public var tolerance: Double?
        public var lowerSpec: Double?
        public var upperSpec: Double?
        public var historicalSigma: Double?
        public var useStudyVariation = false
        public var measureRisk: Bool?
        public var vda5: GageVDA5.Options?
        public var showContribution = true
        public var showStudyPercent = true
        public var separateCharts = false
        public var graphTitle: String?
        public var notes: [String: String] = [:]

        public init() {}

        var valid: Bool {
            (0...1).contains(alpha) && multiplier.isFinite && multiplier > 0
                && (design != .nested || method == .anova)
                && [tolerance, historicalSigma].allSatisfy { $0.map { $0.isFinite && $0 > 0 } ?? true }
                && [lowerSpec, upperSpec].allSatisfy { $0?.isFinite ?? true }
                && (tolerance == nil || (lowerSpec == nil && upperSpec == nil))
                && (lowerSpec == nil || upperSpec == nil || (upperSpec ?? 0) > (lowerSpec ?? 0))
                && (measureRisk != true || (method == .anova && (lowerSpec != nil || upperSpec != nil)))
                && (vda5?.valid ?? true)
        }
    }

    public enum Source: String, Codable, Identifiable, Sendable {
        case part = "Деталь"
        case nestedPart = "Деталь (оператор)"
        case operatorEffect = "Оператор"
        case interaction = "Деталь × оператор"
        case repeatability = "Повторяемость"
        case reproducibility = "Воспроизводимость"
        case gage = "Всего Gage R&R"
        case partToPart = "Между деталями"
        case total = "Общая вариация"
        public var id: Self { self }
    }

    public struct AnovaRow: Codable, Equatable, Identifiable, Sendable {
        public let source: Source
        public let df: Int
        public let sumSquares: Double
        public let meanSquare: Double?
        public let f: Double?
        public let p: Double?
        public var id: Source { source }
    }

    public struct Component: Codable, Equatable, Identifiable, Sendable {
        public let source: Source
        public let variance: Double
        public let contribution: Double?
        public let multiplier: Double
        public let studyPercent: Double?
        public let tolerancePercent: Double?
        public let processPercent: Double?
        public var id: Source { source }
        public var sigma: Double { sqrt(variance) }
        public var studyVariation: Double { multiplier * sigma }
    }

    public struct MeasurementGroup: Codable, Equatable, Identifiable, Sendable {
        public let id: Int
        public let part: String
        public let operatorName: String?
        public let measurements: [Double]
        public let mean: Double
    }

    public struct Result: Codable, Equatable, Sendable {
        public let options: Options
        public let inputs: [String]
        public let count: Int
        public let omittedRows: Int
        public let partCount: Int
        public let operatorCount: Int?
        public let repetitions: Int
        public let full: [AnovaRow]
        public let reduced: [AnovaRow]?
        public let components: [Component]
        public let distinctCategories: Int?
        public let groups: [MeasurementGroup]
        public let charts: [ControlChartSeries]
        public let risk: GageMisclassification?
        public let vda5: GageVDA5.Result?

        public var isNested: Bool { options.design == .nested }
        public var title: String { isNested ? GageRR.nestedTitle : GageRR.title }

        public func report(in sheet: Worksheet) -> AnalysisRun {
            AnalysisRun(title: "\(title) · \(options.method.rawValue)", worksheet: sheet.name, worksheetID: sheet.id,
                        worksheetRevision: sheet.dataRevision, inputs: inputs, metrics: [], gageRR: self)
        }

        func validate() throws {
            guard options.valid, (2...WorkbookReading.maxCells).contains(partCount),
                  operatorCount.map({ (2...WorkbookReading.maxCells).contains($0) }) ?? true,
                  repetitions >= 2, repetitions <= count, omittedRows >= 0,
                  count <= WorkbookReading.maxCells, groups.count <= count / repetitions,
                  groups.count == partCount * (isNested ? 1 : operatorCount ?? 1), groups.count * repetitions == count,
                  !isNested || (operatorCount.map { partCount >= 2 * $0 && partCount.isMultiple(of: $0) } == true && reduced == nil),
                  groups.indices.allSatisfy({ groups[$0].id == $0 && groups[$0].measurements.count == repetitions
                      && groups[$0].mean.isFinite && groups[$0].measurements.allSatisfy(\.isFinite) }),
                  [full, reduced ?? []].flatMap({ $0 }).allSatisfy({
                      $0.df > 0 && $0.sumSquares.isFinite && $0.sumSquares >= 0
                          && [$0.meanSquare, $0.f].allSatisfy { $0.map { $0.isFinite && $0 >= 0 } ?? true }
                          && ($0.p.map { (0...1).contains($0) } ?? true)
                  }),
                  !components.isEmpty, Set(components.map(\.source)).count == components.count,
                  components.allSatisfy({
                      $0.variance.isFinite && $0.variance >= 0 && $0.studyVariation.isFinite
                          && [$0.contribution, $0.studyPercent, $0.tolerancePercent, $0.processPercent]
                          .allSatisfy { $0.map { $0.isFinite && $0 >= 0 } ?? true }
                  }),
                  distinctCategories.map({ $0 >= 1 }) ?? true,
                  (risk != nil) == (options.measureRisk == true), risk?.valid ?? true,
                  (vda5 != nil) == (options.vda5 != nil), vda5?.valid ?? true,
                  charts.map(\.kind) == [.mean, repetitions < 9 ? .range : .standardDeviation],
                  charts.allSatisfy({ series in
                      series.points.count == groups.count && series.points.enumerated().allSatisfy { index, point in
                          point.index == index + 1 && point.size == repetitions && point.value?.isFinite == true
                              && point.limits.map {
                                  $0.lower.isFinite && $0.center.isFinite && $0.upper.isFinite
                                      && $0.lower <= $0.center && $0.center <= $0.upper
                              } == true
                      }
                  }) else {
                throw SigmaError.invalid("Повреждён отчёт Gage R&R.")
            }
        }
    }

    private struct Key: Hashable {
        let part: Cell
        let operatorID: Cell
    }

    public static func fit(parts: Column, operators: Column?, measurements: Column, options: Options = .init(),
                           cancellation: () throws -> Void = {}) throws -> Result {
        try calculate(parts: parts, operators: operators, measurements: measurements,
                      options: options, cancellation: cancellation).result
    }

    // EMP also needs the means before they are rounded to the original measurement scale.
    static func calculate(parts: Column, operators: Column?, measurements: Column, options: Options,
                          cancellation: () throws -> Void) throws -> (result: Result, origin: Double, means: [Double]) {
        guard options.vda5?.valid ?? true else {
            throw SigmaError.invalid("Для VDA 5 задайте положительные значения. Для uREST допускается до 100 значений.")
        }
        let nested = options.design == .nested
        guard options.valid, measurements.kind == .numeric,
              Set([parts.id, measurements.id] + [operators?.id].compactMap { $0 }).count == (operators == nil ? 2 : 3),
              !(options.method == .ranges || nested) || operators != nil else {
            throw SigmaError.invalid("Укажите разные столбцы деталей, операторов и числовых измерений. Для вложенного плана и X̄ и R нужны операторы.")
        }
        let length = measurements.dataRowCount
        var collected: [Key: [Double]] = [:]
        var minimum = Double.infinity, maximum = -Double.infinity
        for index in 0..<length {
            if index.isMultiple(of: 8192) { try cancellation() }
            guard index < parts.values.count, index < measurements.values.count,
                  parts.values[index] != .missing, let number = measurements.values[index].number else { continue }
            let label: Cell
            if let operators {
                guard index < operators.values.count, operators.values[index] != .missing else { continue }
                label = operators.values[index]
            } else { label = .missing }
            guard number.isFinite else { throw Statistics.rangeError }
            minimum = min(minimum, number)
            maximum = max(maximum, number)
            collected[Key(part: parts.values[index], operatorID: label), default: []].append(number)
        }
        let partIDs = Set(collected.keys.map(\.part)).sorted(by: Cell.levelPrecedes)
        let operatorIDs = Set(collected.keys.map(\.operatorID)).sorted(by: Cell.levelPrecedes)
        let o = operatorIDs.count
        let p = nested ? partIDs.count / max(1, o) : partIDs.count
        guard p >= 2, o >= (operators == nil ? 1 : 2), p <= length / max(1, o),
              let repetitions = collected.values.first?.count, repetitions >= 2,
              collected.count == p * o, collected.values.allSatisfy({ $0.count == repetitions }) else {
            throw SigmaError.invalid("Нужен сбалансированный план. Для каждой пары «деталь — оператор» требуется одинаковое число повторений, не меньше двух.")
        }
        let nestedParts = nested ? Dictionary(grouping: collected.keys, by: \.operatorID) : [:]
        if nested {
            guard partIDs.count == collected.count, nestedParts.values.allSatisfy({ $0.count == p }) else {
                throw SigmaError.invalid("Для вложенного плана у каждого оператора должен быть свой набор деталей. Число деталей у операторов должно совпадать.")
            }
        }
        guard options.method != .ranges || [p, o, repetitions].allSatisfy({ (2...100).contains($0) }) else {
            throw SigmaError.invalid("Для метода X̄ и R допускается от 2 до 100 деталей, операторов и повторений.")
        }
        let origin = Statistics.origin(minimum: minimum, maximum: maximum)
        var groups: [MeasurementGroup] = [], means: [Double] = []
        var errorSS = 0.0
        for operatorID in operatorIDs {
            try cancellation()
            let localParts = nested ? (nestedParts[operatorID] ?? []).map(\.part).sorted(by: Cell.levelPrecedes) : partIDs
            for part in localParts {
                let measurements = collected[Key(part: part, operatorID: operatorID)] ?? []
                let readings = origin == 0 ? measurements : measurements.map { $0 - origin }
                let (mean, residual) = try Statistics.sampleCenter(readings)
                means.append(mean)
                for value in readings {
                    let delta = (value - mean) - residual
                    errorSS += delta * delta
                }
                groups.append(MeasurementGroup(id: groups.count, part: part.text,
                    operatorName: operators == nil ? nil : operatorID.text, measurements: measurements,
                    mean: origin + mean))
            }
        }
        let center = try Statistics.sampleCenter(means).mean
        let partMeans = nested ? [] : try (0..<p).map { j in
            try Statistics.sampleCenter(stride(from: j, to: means.count, by: p).map { means[$0] }).mean
        }
        let operatorMeans = try (0..<o).map { i in try Statistics.sampleCenter(Array(means[(i * p)..<((i + 1) * p)])).mean }
        let n = Double(repetitions)
        let count = groups.count * repetitions
        func between(_ levels: [Double], _ multiplier: Double) -> Double {
            levels.reduce(0.0) { $0 + ($1 - center) * ($1 - center) } * multiplier
        }
        let partSS = nested ? means.indices.reduce(0.0) { sum, index in
            let residual = means[index] - operatorMeans[index / p]
            return sum + residual * residual * n
        } : between(partMeans, Double(o) * n)
        let operatorSS = between(operatorMeans, Double(p) * n)
        let interactionSS = nested ? 0 : means.indices.reduce(0.0) { sum, index in
            let residual = (means[index] - operatorMeans[index / p]) - (partMeans[index % p] - center)
            return sum + residual * residual * n
        }
        let errorDF = groups.count * (repetitions - 1)
        let partDF = (p - 1) * (nested ? o : 1), operatorDF = o - 1, interactionDF = (p - 1) * operatorDF
        let partMS = partSS / Double(partDF), operatorMS = o > 1 ? operatorSS / Double(operatorDF) : 0
        let interactionMS = o > 1 ? interactionSS / Double(interactionDF) : 0
        let errorMS = errorSS / Double(errorDF)
        let totalSS = partSS + operatorSS + interactionSS + errorSS
        guard totalSS.isFinite else { throw Statistics.rangeError }

        func row(_ source: Source, _ df: Int, _ ss: Double, against denominator: (ms: Double, df: Int)? = nil) throws -> AnovaRow {
            let ms = ss / Double(df)
            let f = denominator.flatMap { $0.ms > 0 ? ms / $0.ms : nil }.flatMap { $0.isFinite ? $0 : nil }
            let probability = try denominator.flatMap { d in
                try f.map { try Statistics.fSurvival($0, numeratorDF: Double(df), denominatorDF: Double(d.df)) }
            }
            return AnovaRow(source: source, df: df, sumSquares: ss, meanSquare: ms, f: f,
                            p: probability ?? (denominator?.ms == 0 && ms > 0 ? 0 : nil))
        }
        let total = AnovaRow(source: .total, df: count - 1, sumSquares: totalSS, meanSquare: nil, f: nil, p: nil)
        var full: [AnovaRow] = [], reduced: [AnovaRow]?
        var equipment = errorMS, appraiser: Double?, interaction: Double?, partVariance: Double
        if nested {
            full = try [row(.operatorEffect, operatorDF, operatorSS, against: (partMS, partDF)),
                        row(.nestedPart, partDF, partSS, against: (errorMS, errorDF)),
                        row(.repeatability, errorDF, errorSS), total]
            appraiser = max(0, (operatorMS - partMS) / (Double(p) * n))
            partVariance = max(0, (partMS - errorMS) / n)
        } else if options.method == .ranges {
            let within = try Statistics.center(groups.map { ($0.measurements.max() ?? 0) - ($0.measurements.min() ?? 0) })
            equipment = pow(within / rangeScale(repetitions, groups: groups.count), 2)
            let difference = (operatorMeans.max() ?? 0) - (operatorMeans.min() ?? 0)
            appraiser = max(0, pow(difference / rangeScale(o, groups: 1), 2) - equipment / (Double(p) * n))
            let partRange = (partMeans.max() ?? 0) - (partMeans.min() ?? 0)
            partVariance = pow(partRange / rangeScale(p, groups: 1), 2)
        } else if operators == nil {
            full = try [row(.part, partDF, partSS, against: (errorMS, errorDF)), row(.repeatability, errorDF, errorSS), total]
            partVariance = max(0, (partMS - errorMS) / n)
        } else {
            let interactionRow = try row(.interaction, interactionDF, interactionSS, against: (errorMS, errorDF))
            full = try [row(.part, partDF, partSS, against: (interactionMS, interactionDF)),
                        row(.operatorEffect, operatorDF, operatorSS, against: (interactionMS, interactionDF)),
                        interactionRow, row(.repeatability, errorDF, errorSS), total]
            let baseMS: Double
            if (interactionRow.p ?? 1) >= options.alpha {
                let pooledDF = errorDF + interactionDF, pooledSS = errorSS + interactionSS
                equipment = pooledSS / Double(pooledDF)
                baseMS = equipment
                reduced = try [row(.part, partDF, partSS, against: (equipment, pooledDF)),
                               row(.operatorEffect, operatorDF, operatorSS, against: (equipment, pooledDF)),
                               row(.repeatability, pooledDF, pooledSS), total]
            } else {
                baseMS = interactionMS
                interaction = max(0, (interactionMS - equipment) / n)
            }
            appraiser = max(0, (operatorMS - baseMS) / (Double(p) * n))
            partVariance = max(0, (partMS - baseMS) / (Double(o) * n))
        }
        let reproducibility = (appraiser ?? 0) + (interaction ?? 0)
        let gage = equipment + reproducibility
        if let historic = options.historicalSigma, !options.useStudyVariation, historic * historic >= gage {
            partVariance = historic * historic - gage
        }
        let combined = gage + partVariance
        guard combined.isFinite else { throw Statistics.rangeError }
        let tolerance: Double?
        if let lower = options.lowerSpec, let upper = options.upperSpec { tolerance = upper - lower }
        else if let specification = options.lowerSpec ?? options.upperSpec { tolerance = 2 * abs((specification - origin) - center) }
        else { tolerance = options.tolerance }
        guard tolerance?.isFinite ?? true else { throw Statistics.rangeError }
        func percentage(_ numerator: Double, _ denominator: Double) -> Double? {
            let result = 100 * (numerator / denominator)
            return result.isFinite ? result : nil
        }
        func component(_ source: Source, _ variance: Double) -> Component {
            Component(source: source, variance: variance, contribution: percentage(variance, combined),
                      multiplier: options.multiplier, studyPercent: percentage(sqrt(variance), sqrt(combined)),
                      tolerancePercent: tolerance.flatMap { percentage(options.multiplier * sqrt(variance), $0) },
                      processPercent: options.useStudyVariation
                          ? options.historicalSigma.flatMap { percentage(sqrt(variance), $0) } : nil)
        }
        var components = [component(.gage, gage), component(.repeatability, equipment)]
        if let appraiser {
            components.append(component(.reproducibility, reproducibility))
            if options.method == .anova && !nested { components.append(component(.operatorEffect, appraiser)) }
        }
        if let interaction { components.append(component(.interaction, interaction)) }
        components += [component(.partToPart, partVariance), component(.total, combined)]
        let ndc = Int(exactly: (1.41 * sqrt(partVariance / gage)).rounded(.down)).map { max(1, $0) }
        let risk = options.measureRisk == true ? GageMisclassification.estimate(
            mean: center, partSigma: sqrt(partVariance), gageSigma: sqrt(gage),
            lower: options.lowerSpec.map { $0 - origin }, upper: options.upperSpec.map { $0 - origin }) : nil
        let vda5 = try options.vda5.map {
            let hasWidth = options.tolerance != nil || (options.lowerSpec != nil && options.upperSpec != nil)
            return try GageVDA5.estimate($0, repeatability: equipment, operators: appraiser, interaction: interaction,
                                        tolerance: hasWidth ? tolerance : nil, multiplier: options.multiplier)
        }

        try cancellation()
        let control = try ControlCharts.subgroups(groups.flatMap { $0.measurements.map(Optional.some) },
                                                   grouping: .size(repetitions), dispersion: repetitions < 9 ? .range : .standardDeviation)
        let charts = control.series.map { series in
            ControlChartSeries(kind: series.kind, points: zip(series.points, groups).map { point, group in
                ControlChartPoint(index: point.index, label: [group.operatorName, group.part].compactMap { $0 }.joined(separator: " · "),
                                  size: point.size, exposure: nil, value: point.value, limits: point.limits,
                                  tests: point.tests, benneyan: nil)
            }, unit: nil)
        }
        let result = Result(options: options, inputs: [parts.name, operators?.name, measurements.name].compactMap { $0 },
                            count: count, omittedRows: length - count, partCount: partIDs.count, operatorCount: operators == nil ? nil : o,
                            repetitions: repetitions, full: full, reduced: reduced, components: components,
                            distinctCategories: ndc, groups: groups, charts: charts, risk: risk, vda5: vda5)
        try result.validate()
        return (result, origin, means)
    }

    private static func rangeScale(_ size: Int, groups: Int) -> Double {
        let moments = NormalCapabilityDispersion.rangeConstants(size)
        return hypot(moments.d2, moments.d3 / sqrt(Double(groups)))
    }
}

extension GageRR.Result {
    package var componentTable: MinitabProjectTable {
        let fields: [(title: String, included: Bool, value: (GageRR.Component) -> Double?)] = [
            ("Дисперсия", true, { $0.variance }), ("% вклада", options.showContribution, { $0.contribution }),
            ("SD", true, { $0.sigma }), ("Вариация", true, { $0.studyVariation }),
            ("% исследования", options.showStudyPercent, { $0.studyPercent }),
            ("% допуска", components.contains { $0.tolerancePercent != nil }, { $0.tolerancePercent }),
            ("% процесса", components.contains { $0.processPercent != nil }, { $0.processPercent })
        ]
        let visible = fields.filter(\.included)
        let rows = components.map { component in
            [Cell.text(component.source.rawValue)] + visible.map { $0.value(component).map(Cell.number) ?? .missing }
        }
        return MinitabProjectTable(section: title, title: "Компоненты вариации",
                                   headers: ["Источник"] + visible.map(\.title), rows: rows)
    }

    package var riskTable: MinitabProjectTable? {
        risk?.exportTable(section: title)
    }

    var exportTables: [MinitabProjectTable] {
        func number(_ value: Double?) -> Cell { value.map(Cell.number) ?? .missing }
        func table(_ name: String, _ headers: [String], _ rows: [[Cell]]) -> MinitabProjectTable {
            MinitabProjectTable(section: title, title: name, headers: headers, rows: rows)
        }
        func anova(_ name: String, _ rows: [GageRR.AnovaRow]) -> MinitabProjectTable {
            table(name, ["Источник", "Степени свободы", "SS", "MS", "F", "p"], rows.map {
                [.text($0.source.rawValue), .number(Double($0.df)), .number($0.sumSquares),
                 number($0.meanSquare), number($0.f), number($0.p)]
            })
        }
        var settings: [[Cell]] = [
            [.text("Метод"), .text(options.method.rawValue)],
            [.text("Столбцы"), .text(inputs.joined(separator: " · "))],
            [.text("Измерения"), .number(Double(count))],
            [.text("Строки с пропусками"), .number(Double(omittedRows))],
            [.text("Детали"), .number(Double(partCount))],
            [.text("Повторения"), .number(Double(repetitions))],
            [.text("Множитель вариации"), .number(options.multiplier)]
        ]
        if let operatorCount {
            settings.append([.text("Операторы"), .number(Double(operatorCount))])
            if !isNested && options.method == .anova {
                settings.append([.text("Порог исключения взаимодействия"), .number(options.alpha)])
            }
        }
        for (name, value) in [("Допуск", options.tolerance), ("Нижняя граница", options.lowerSpec),
                              ("Верхняя граница", options.upperSpec), ("Историческая σ", options.historicalSigma)] {
            if let value { settings.append([.text(name), .number(value)]) }
        }
        if let ndc = distinctCategories { settings.append([.text("Число различимых категорий"), .number(Double(ndc))]) }
        for (key, value) in options.notes.sorted(by: { $0.key < $1.key }) {
            settings.append([.text(key), .text(value)])
        }
        var tables = [table("Условия исследования", ["Параметр", "Значение"], settings)]
        if !full.isEmpty {
            let name = isNested ? "Вложенная ANOVA" : operatorCount == nil ? "Однофакторная ANOVA" : "ANOVA с взаимодействием"
            tables.append(anova(name, full))
        }
        if let reduced { tables.append(anova("ANOVA без взаимодействия", reduced)) }
        tables.append(componentTable)
        if let riskTable { tables.append(riskTable) }
        if let vda5 { tables += vda5.exportTables(section: title) }
        return tables
    }
}

extension GageMisclassification {
    func exportTable(section: String) -> MinitabProjectTable {
        func percent(_ value: Double?) -> Cell { value.map { .number($0 * 100) } ?? .missing }
        return MinitabProjectTable(section: section, title: "Вероятности ошибок классификации",
                                   headers: ["Решение", "От всех изделий, %", "При известном состоянии, %"], rows: [
            [.text("Принять негодную деталь"), percent(jointFalseAccept), percent(falseAcceptGivenBad)],
            [.text("Отклонить годную деталь"), percent(jointFalseReject), percent(falseRejectGivenGood)]
        ])
    }
}
