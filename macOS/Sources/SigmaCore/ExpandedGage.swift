import Foundation

public enum ExpandedGage {
    public static let title = "Расширенное исследование Gage R&R"

    public enum Section: String, CaseIterable, Codable, Identifiable, Sendable {
        case factors = "TFACTINFO", anova = "TANOVA", variance = "TVARCOMP", study = "TSTUDYVAR"
        case distinct = "TDCATEGORY", risk = "TRISK", variation = "GVARCOMP"
        public var id: Self { self }
        public var title: String {
            switch self {
            case .factors: "Факторы"
            case .anova: "Дисперсионный анализ"
            case .variance: "Компоненты дисперсии"
            case .study: "Вариация и допуск"
            case .distinct: "Число различимых категорий"
            case .risk: "Вероятности ошибок классификации"
            case .variation: "График компонентов вариации"
            }
        }
    }

    public enum Statistic: String, CaseIterable, Identifiable, Sendable {
        case variance = "VarComp", contribution = "%Contribution", sd = "StdDev", study = "StudyVar"
        case percentStudy = "%StudyVar", percentProcess = "%Process", percentTolerance = "%Tolerance"
        public var id: Self { self }
    }

    public struct Options: Codable, Equatable, Sendable {
        public var gage = GageRR.Options()
        public var sections = Set(Section.allCases.filter { $0 != .risk })
        public var chartFactors: [String]?
        public var mainEffects: [String]?
        public var interactions: [String]?
        public init() {}

        var valid: Bool {
            gage.valid && gage.design == nil && gage.method == .anova
                && (gage.historicalSigma.map { ($0 * $0).isFinite } ?? true)
        }
    }

    public struct Model: Sendable {
        public var terms: [RegressionTerm]
        public var nesting: [RegressionNesting]
        public var fixed: Set<String>
        public var partVariation: Set<RegressionTerm>

        public init(terms: [RegressionTerm], nesting: [RegressionNesting] = [], fixed: Set<String> = [],
                    partVariation: Set<RegressionTerm> = []) {
            self.terms = terms
            self.nesting = nesting
            self.fixed = fixed
            self.partVariation = partVariation
        }
    }

    public struct ANOVARow: Codable, Equatable, Sendable {
        public let source: String
        public let df: Int
        public let sequentialSS: Double
        public let adjustedSS: Double?
        public let f: Double?
        public let p: Double?
        public let denominatorDF: Double?
        public let approximate: Bool
        public let fixed: Bool
        public var meanSquare: Double? { df > 0 ? adjustedSS.map { $0 / Double(df) } : nil }
    }

    public struct Factor: Codable, Equatable, Identifiable, Sendable {
        public let id: String
        public let name: String
        public let levels: [Cell]
        public let fixed: Bool
        public let nestedIn: [String]
    }

    public struct Observation: Codable, Equatable, Identifiable, Sendable {
        public let id: Int
        public let value: Double
        public let levels: [Cell]
    }

    public struct Component: Codable, Equatable, Identifiable, Sendable {
        public enum Group: String, Codable, Sendable {
            case gage, repeatability, reproducibility, reproducibilityTerm, part, partTerm, total
        }

        public let id: Int
        public let group: Group
        public let name: String
        public let variance: Double
        public let contribution: Double?
        public let sigma: Double
        public let studyVariation: Double
        public let percentStudy: Double?
        public let percentProcess: Double?
        public let percentTolerance: Double?

        func value(_ statistic: Statistic) -> Double? {
            switch statistic {
            case .variance: variance
            case .contribution: contribution
            case .sd: sigma
            case .study: studyVariation
            case .percentStudy: percentStudy
            case .percentProcess: percentProcess
            case .percentTolerance: percentTolerance
            }
        }
    }

    public struct Result: Codable, Equatable, Sendable {
        public let options: Options
        public let inputs: [String]
        public let factors: [Factor]
        public let observations: [Observation]
        public let omittedRows: Int
        public let partID: String
        public let operatorID: String?
        public let full: [ANOVARow]
        public let reduced: [ANOVARow]?
        public let components: [Component]
        public let distinctCategories: Int?
        public let risk: GageMisclassification?
        public let vda5: GageVDA5.Result?
        public let controlCharts: [ControlChartSeries]
        public let mainFactors: [String]
        public let interactionFactors: [String]

        public func report(in sheet: Worksheet) -> AnalysisRun {
            AnalysisRun(title: ExpandedGage.title, worksheet: sheet.name, worksheetID: sheet.id,
                        worksheetRevision: sheet.dataRevision, inputs: inputs, metrics: [], expandedGage: self)
        }

        public func storageColumn(_ statistic: Statistic) -> Column {
            Column(id: statistic.rawValue, name: statistic.rawValue, kind: .numeric,
                   values: components.map { $0.value(statistic).map(Cell.number) ?? .missing })
        }

        func validate() throws {
            let ids = Set(factors.map(\.id))
            guard options.valid, (1...10).contains(factors.count), ids.count == factors.count, ids.contains(partID),
                      operatorID.map({ $0 != partID && ids.contains($0) }) ?? true, omittedRows >= 0,
                      observations.count <= WorkbookReading.maxCells, observations.count >= 2,
                      Set(mainFactors).isSubset(of: ids), Set(interactionFactors).isSubset(of: ids),
                      factors.allSatisfy({ !$0.levels.isEmpty && Set($0.nestedIn).isSubset(of: ids) }),
                      observations.enumerated().allSatisfy({ $0.offset == $0.element.id &&
                          $0.element.value.isFinite && $0.element.levels.count == factors.count }),
                      full.count >= 3, reduced.map({ $0.count >= 3 }) ?? true,
                      (full + (reduced ?? [])).allSatisfy({ row in
                          row.df >= 0 && row.sequentialSS.isFinite && row.sequentialSS >= 0
                              && [row.adjustedSS, row.f, row.denominatorDF].allSatisfy { $0.map { $0.isFinite && $0 >= 0 } ?? true }
                              && (row.p.map { (0...1).contains($0) } ?? true)
                      }),
                      components.first?.group == .gage, components.last?.group == .total, components.count >= 6,
                      components.enumerated().allSatisfy({ index, c in
                          index == c.id && [c.variance, c.sigma, c.studyVariation].allSatisfy { $0.isFinite && $0 >= 0 }
                              && [c.contribution, c.percentStudy, c.percentProcess, c.percentTolerance]
                                  .allSatisfy { $0.map { $0.isFinite && $0 >= 0 } ?? true }
                      }),
                      risk?.valid ?? true, vda5?.valid ?? true,
                      controlCharts.allSatisfy({ chart in
                          chart.kind == .mean || chart.kind == .range || chart.kind == .standardDeviation
                      }) else { throw SigmaError.invalid("Повреждён отчёт расширенного Gage R&R.") }
        }
    }

    public static func fit(response: Column, factors: [Column], partID: String, operatorID: String? = nil, model: Model,
                           options: Options = .init(), cancellation: () throws -> Void = {}) throws -> Result {
        let ids = factors.map(\.id)
        let known = Set(ids)
        let totalRows = response.dataRowCount
        guard options.valid, response.kind == .numeric, (1...(operatorID == nil ? 9 : 10)).contains(ids.count),
              known.count == ids.count, known.contains(partID), !known.contains(response.id),
              operatorID.map({ $0 != partID && known.contains($0) }) ?? true,
              model.fixed.isSubset(of: known),
              factors.allSatisfy({ $0.kind != .dateSerial && $0.values.count == response.values.count }) else {
            throw SigmaError.invalid("Укажите числовые измерения и разные столбцы факторов той же длины. Деталь обязательна.")
        }
        let terms = try validateModel(model, factors: ids, operatorID: operatorID)
        let rows = try (0..<totalRows).filter { row in
            if row.isMultiple(of: 1024) { try cancellation() }
            return response.values[row].number != nil && factors.allSatisfy { $0.values[row] != .missing }
        }
        guard rows.count > 2 else { throw SigmaError.invalid("В исследовании должно быть не менее трёх заполненных строк.") }
        let predictors = try LinearRegression.modelPredictors(factors, rows: rows, factors: ids.map { _ in true },
                                                              nesting: model.nesting, factorCoding: .effects,
                                                              cancellation: cancellation)
        let nesting = Dictionary(uniqueKeysWithValues: predictors.map { ($0.id, $0.nested?.ancestorIDs ?? []) })
        let data = rows.map { row in factors.map { $0.values[row] } }
        let y = rows.compactMap { response.values[$0].number }
        let origin = Statistics.origin(minimum: y.min() ?? 0, maximum: y.max() ?? 0)
        let offsets = origin == 0 ? y : y.map { $0 - origin }
        let (full, fit) = try ExpandedGageANOVA.fit(response: offsets, data: data, predictors: predictors, terms: terms,
                                                  fixed: model.fixed, alpha: options.gage.alpha, cancellation: cancellation)
        let repeatability = fit.repeatability
        let customPart = Set(model.partVariation.map { Set($0.predictorIDs) })
        let effects = zip(zip(fit.reducedTerms, fit.effects), fit.rows).map { estimate, row in
            let ids = Set(estimate.0.predictorIDs)
            let part = ids == [partID] || customPart.contains(ids)
            return Effect(name: row.source, variance: estimate.1, isPart: part,
                          factorID: ids.count == 1 ? ids.first : nil)
        }
        let partEffects = effects.filter(\.isPart)
        let gageEffects = effects.filter { !$0.isPart }
        var partVariance = partEffects.reduce(0.0) { $0 + $1.variance }
        let repro = gageEffects.reduce(0.0) { $0 + $1.variance }
        let gageVariance = repeatability + repro
        if let sigma = options.gage.historicalSigma, !options.gage.useStudyVariation, sigma * sigma >= gageVariance {
            partVariance = sigma * sigma - gageVariance
        }
        let total = partVariance + gageVariance
        guard total.isFinite else { throw Statistics.rangeError }
        let center = try Statistics.sampleCenter(offsets).mean
        let tolerance = try tolerance(options.gage, center: center, origin: origin)
        let studyScale = options.gage.multiplier
        func percent(_ value: Double, _ reference: Double) -> Double? {
            guard reference > 0 else { return nil }
            let result = 100 * (value / reference)
            return result.isFinite ? result : nil
        }

        var componentData: [(Component.Group, String, Double)] = [
            (.gage, "Всего Gage R&R", gageVariance), (.repeatability, "Повторяемость", repeatability),
            (.reproducibility, "Воспроизводимость", repro)
        ]
        componentData += gageEffects.map { (.reproducibilityTerm, $0.name, $0.variance) }
        componentData.append((.part, "Между деталями", partVariance))
        componentData += partEffects.map { (.partTerm, $0.name, $0.variance) }
        componentData.append((.total, "Общая вариация", total))

        let components = componentData.enumerated().map { index, component in
            let (group, label, variance) = component
            let sigma = sqrt(variance)
            return Component(id: index, group: group, name: label, variance: variance, contribution: percent(variance, total),
                             sigma: sigma, studyVariation: studyScale * sigma, percentStudy: percent(sigma, sqrt(total)),
                             percentProcess: options.gage.historicalSigma.flatMap { percent(sigma, $0) },
                             percentTolerance: tolerance.flatMap { percent(studyScale * sigma, $0) })
        }
        let ndc = Int(exactly: (1.41 * sqrt(partVariance / gageVariance)).rounded(.down)).map { max(1, $0) }
        let risk = options.sections.contains(.risk) && (options.gage.lowerSpec != nil || options.gage.upperSpec != nil)
            ? GageMisclassification.estimate(mean: center, partSigma: sqrt(partVariance), gageSigma: sqrt(gageVariance),
                                             lower: options.gage.lowerSpec.map { $0 - origin },
                                             upper: options.gage.upperSpec.map { $0 - origin }) : nil
        let vda = try options.gage.vda5.map { settings in
            let hasWidth = options.gage.tolerance != nil || (options.gage.lowerSpec != nil && options.gage.upperSpec != nil)
            let main = gageEffects.filter { $0.factorID != nil }
            let operatorVariance = main.first { $0.factorID == operatorID }?.variance
            let additional = main.filter { $0.factorID != operatorID }.map { ($0.name, sqrt($0.variance)) }
            let interaction = gageEffects.filter { $0.factorID == nil }
            return try GageVDA5.estimate(settings, repeatability: repeatability, operators: operatorVariance,
                                        interaction: interaction.isEmpty ? nil : interaction.reduce(0) { $0 + $1.variance },
                                        tolerance: hasWidth ? tolerance : nil, multiplier: studyScale, studyFactors: additional)
        }
        let chartFactors = options.chartFactors ?? operatorID.map { [$0] } ?? []
        let defaults = [partID, operatorID].compactMap { $0 }
        let mainFactors = options.mainEffects ?? defaults
        let interactions = options.interactions ?? (operatorID == nil || defaults.contains(where: { nesting[$0]?.isEmpty == false }) ? [] : defaults)
        guard Set(chartFactors).count == chartFactors.count, (0...2).contains(chartFactors.count),
              !chartFactors.contains(partID), Set(mainFactors).count == mainFactors.count,
              Set(interactions).count == interactions.count, interactions.isEmpty || interactions.count >= 2,
              Set(chartFactors + mainFactors + interactions).isSubset(of: known),
              interactions.allSatisfy({ nesting[$0]?.isEmpty == true }) else {
            throw SigmaError.invalid("Проверьте факторы графиков. Карты используют до двух факторов без детали, а график взаимодействий — невложенные факторы.")
        }
        let charts = try controlCharts(values: y, data: data, chartFactors: chartFactors, part: partID,
                                       ids: ids, nesting: nesting)
        let result = Result(options: options, inputs: [response.name] + factors.map(\.name),
                            factors: predictors.map { Factor(id: $0.id, name: $0.name, levels: $0.levels,
                                                             fixed: model.fixed.contains($0.id), nestedIn: $0.nested?.ancestorIDs ?? []) },
                            observations: zip(y, data).enumerated().map { Observation(id: $0.offset, value: $0.element.0, levels: $0.element.1) },
                            omittedRows: totalRows - rows.count, partID: partID, operatorID: operatorID,
                            full: full.rows, reduced: full.reducedTerms == fit.reducedTerms ? nil : fit.rows,
                            components: components, distinctCategories: ndc, risk: risk, vda5: vda,
                            controlCharts: charts, mainFactors: mainFactors, interactionFactors: interactions)
        try result.validate()
        return result
    }

    private struct Effect {
        let name: String
        let variance: Double
        let isPart: Bool
        let factorID: String?
    }

    private static func validateModel(_ model: Model, factors: [String], operatorID: String?) throws -> [RegressionTerm] {
        let ids = Set(factors)
        let terms = model.terms.map { Set($0.predictorIDs) }
        let unique = Set(terms)
        let nesting = Set(model.nesting.map(\.predictorID))
        guard model.terms.count <= (1 << factors.count) - 1, unique.count == terms.count,
              model.fixed.isDisjoint(with: nesting),
              zip(terms, model.terms).allSatisfy({ term, original in
                  !term.isEmpty && term.count == original.predictorIDs.count && term.isSubset(of: ids)
                      && (term.count == 1 || term.allSatisfy { unique.contains(term.subtracting([$0])) })
              }),
              factors.allSatisfy({ unique.contains([$0]) }),
              model.partVariation.allSatisfy({ term in
                  unique.contains(Set(term.predictorIDs)) && !term.predictorIDs.contains(where: { $0 == operatorID })
              }) else {
            throw SigmaError.invalid("Задайте иерархическую модель. Вклад деталей нельзя определять членами с оператором.")
        }
        return terms.map { term in RegressionTerm(factors.filter { term.contains($0) }) }
    }

    private static func tolerance(_ settings: GageRR.Options, center: Double, origin: Double) throws -> Double? {
        let tolerance: Double?
        if let lsl = settings.lowerSpec, let usl = settings.upperSpec { tolerance = usl - lsl }
        else if let limit = settings.lowerSpec ?? settings.upperSpec { tolerance = 2 * abs((limit - origin) - center) }
        else { tolerance = settings.tolerance }
        guard tolerance?.isFinite ?? true else { throw Statistics.rangeError }
        return tolerance
    }

    private static func controlCharts(values: [Double], data: [[Cell]], chartFactors: [String], part: String, ids: [String],
                                      nesting: [String: [String]]) throws -> [ControlChartSeries] {
        guard !chartFactors.isEmpty else { return [] }
        let keys = chartFactors + [part]
        let ordered = keys + keys.flatMap { nesting[$0] ?? [] }.filter { !keys.contains($0) }
        let indices = ordered.compactMap { ids.firstIndex(of: $0) }
        let groups = Dictionary(grouping: data.indices) { index in indices.map { data[index][$0] } }
        let sequence = groups.keys.sorted { $0.lexicographicallyPrecedes($1, by: Cell.levelPrecedes) }
        let largest = groups.values.map(\.count).max() ?? 0
        guard largest > 1 else { return [] }
        var input: [Double?] = []
        var labels: [Cell] = []
        for (index, key) in sequence.enumerated() {
            let rows = groups[key] ?? []
            input += rows.map { values[$0] }
            labels += rows.map { _ in .number(Double(index + 1)) }
        }
        let control = try ControlCharts.subgroups(input, grouping: .identifiers(labels),
                                                  dispersion: largest <= 25 ? .range : .standardDeviation)
        return control.series.map { chart in
            let points = zip(chart.points, sequence).map { point, key in
                ControlChartPoint(index: point.index, label: key.prefix(keys.count).map(\.text).joined(separator: " · "),
                                  size: point.size, exposure: nil, value: point.value, limits: point.limits,
                                  tests: point.tests, benneyan: nil)
            }
            return ControlChartSeries(kind: chart.kind, points: points, unit: nil)
        }
    }
}

extension ExpandedGage.Result: TabularReport {
    var exportTables: [MinitabProjectTable] {
        func number(_ value: Double?) -> Cell { value.map(Cell.number) ?? .missing }
        let gage = options.gage, sections = options.sections
        var settings: [[Cell]] = [
            [.text("Наблюдения"), .number(Double(observations.count))],
            [.text("Пропущено строк"), .number(Double(omittedRows))],
            [.text("Порог исключения взаимодействий"), .number(gage.alpha)],
            [.text("Множитель σ"), .number(gage.multiplier)]
        ]
        for (name, value) in [("Допуск", gage.tolerance), ("LSL", gage.lowerSpec),
                              ("USL", gage.upperSpec), ("Историческая σ", gage.historicalSigma)] {
            if let value { settings.append([.text(name), .number(value)]) }
        }
        if sections.contains(.distinct), let distinctCategories {
            settings.append([.text(ExpandedGage.Section.distinct.title), .number(Double(distinctCategories))])
        }
        for (key, value) in gage.notes.sorted(by: { $0.key < $1.key }) {
            settings.append([.text(key), .text(value)])
        }
        var tables = [MinitabProjectTable(section: nil, title: "Условия исследования",
                                           headers: ["Параметр", "Значение"], rows: settings)]
        if sections.contains(.factors) {
            let rows: [[Cell]] = factors.map { factor in
                let context = factor.nestedIn.compactMap { id in factors.first { $0.id == id }?.name }
                let levels = factor.levels.prefix(8).map(\.text).joined(separator: ", ") + (factor.levels.count > 8 ? ", …" : "")
                return [.text(factor.name), .text(factor.fixed ? "Фиксированный" : "Случайный"),
                        context.isEmpty ? .missing : .text(context.joined(separator: ", ")),
                        .number(Double(factor.levels.count)), .text(levels)]
            }
            tables.append(.init(section: nil, title: ExpandedGage.Section.factors.title,
                                headers: ["Фактор", "Эффект", "Вложен в", "Уровни", "Значения"], rows: rows))
        }
        if sections.contains(.anova) {
            func anova(_ title: String, _ analysis: [ExpandedGage.ANOVARow]) -> MinitabProjectTable {
                let rows: [[Cell]] = analysis.map {
                    [.text($0.source), .number(Double($0.df)), .number($0.sequentialSS), number($0.adjustedSS),
                     number($0.meanSquare), number($0.f), number($0.denominatorDF), number($0.p),
                     $0.approximate ? .text("Приближённый") : .missing]
                }
                return .init(section: nil, title: title, headers: ["Источник", "df", "Seq SS", "Adj SS", "Adj MS",
                                                                  "F", "df знаменателя", "p", "F-тест"], rows: rows)
            }
            tables.append(anova("ANOVA · все члены модели", full))
            if let reduced { tables.append(anova("ANOVA · члены итоговой модели", reduced)) }
        }
        func componentsTable(_ section: ExpandedGage.Section, _ fields: [(String, ExpandedGage.Statistic)]) {
            guard sections.contains(section) else { return }
            let rows = components.map { item in
                [Cell.text(item.name)] + fields.map { number(item.value($0.1)) }
            }
            tables.append(.init(section: nil, title: section.title, headers: ["Источник"] + fields.map(\.0), rows: rows))
        }
        componentsTable(.variance, [("Дисперсия", .variance)] + (gage.showContribution ? [("% вклада", .contribution)] : []))
        var study: [(String, ExpandedGage.Statistic)] = [("SD", .sd), ("Вариация", .study)]
        if gage.showStudyPercent { study.append(("% исследования", .percentStudy)) }
        if gage.useStudyVariation, components.contains(where: { $0.percentProcess != nil }) { study.append(("% процесса", .percentProcess)) }
        if components.contains(where: { $0.percentTolerance != nil }) { study.append(("% допуска", .percentTolerance)) }
        componentsTable(.study, study)
        if let risk { tables.append(risk.exportTable(section: ExpandedGage.title)) }
        if let vda5 { tables += vda5.exportTables(section: ExpandedGage.title) }
        return tables
    }
}
