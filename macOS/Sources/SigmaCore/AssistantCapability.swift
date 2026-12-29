import Foundation

public enum AssistantCapability {
    public static let title = "Анализ пригодности процесса"
    public static let completeTitle = "Помощник · Полный анализ пригодности"
    public static let snapshotTitle = "Помощник · Экспресс-анализ пригодности"

    public static func continuous(_ columns: [Column], grouping: NormalCapability.Grouping, snapshot: Bool,
                                  options requested: NormalCapability.Options, in sheet: Worksheet,
                                  cancellation: () throws -> Void = {}) throws -> AnalysisRun {
        guard let first = columns.first, columns.allSatisfy({ $0.kind == .numeric }),
              Set(columns.map(\.id)).count == columns.count,
              columns.reduce(0, { $0 + $1.dataRowCount }) <= WorkbookReading.maxCells else {
            throw SigmaError.invalid("Выберите разные числовые столбцы измерений.")
        }
        if !snapshot {
            switch grouping {
            case .acrossRows: break
            case .size:
                guard columns.count == 1 else { throw SigmaError.invalid("Укажите один столбец измерений.") }
            case .identifiers(let subgroup):
                guard columns.count == 1, subgroup.id != first.id else {
                    throw SigmaError.invalid("Укажите разные столбцы измерений и подгрупп.")
                }
            }
        }
        var options = NormalCapability.Options(lower: requested.lower, upper: requested.upper, target: requested.target)
        options.confidence = .two
        let layout: NormalCapability.Grouping
        let data: [Column]
        if snapshot {
            options.scope = .overall
            layout = .size(1)
            data = [.init(id: first.id, name: first.name, kind: .numeric,
                          values: columns.flatMap { $0.values.prefix($0.dataRowCount) })]
        } else {
            var sixpack = CapabilitySixpack.Options()
            sixpack.assistantStability = true
            options.sixpack = sixpack
            layout = grouping
            data = columns
        }
        let baseline = try NormalCapability.fit(data, grouping: layout, options: options,
                                                probabilityPlot: true, cancellation: cancellation)
        let originalP = baseline.probability?.test.pValue
        var result = baseline
        var normality = "Для оценки нормальности недостаточно данных."
        if let originalP {
            if originalP >= 0.05 {
                normality = "Тест Андерсона — Дарлинга допускает нормальную модель."
            } else {
                normality = "Тест Андерсона — Дарлинга выявил отклонение от нормальности."
                options.boxCox = true
                if let transformed = try? NormalCapability.fit(data, grouping: layout, options: options,
                                                                probabilityPlot: true, cancellation: cancellation),
                   let transformedP = transformed.probability?.test.pValue, transformedP >= 0.05 {
                    if requested.boxCox {
                        result = transformed
                        normality = "После Бокса — Кокса нормальная модель допустима. p = \(decimal(transformedP))."
                    } else {
                        normality = "После Бокса — Кокса нормальная модель допустима. Повторите с преобразованием, чтобы применить её."
                    }
                }
                try cancellation()
            }
        }
        var rows: [[Cell]] = [
            [.text("Нормальность"), originalP.map(Cell.number) ?? .missing, .text(normality)],
            [.text("Объём данных"), .number(Double(result.count)),
             .text(result.count >= 100 ? "Не менее 100 наблюдений." : "Менее 100 наблюдений. Оценки пригодности могут быть неточными.")]
        ]
        if let diagnostic = result.sixpack {
            rows.append(stabilityRow(diagnostic.charts.flatMap(\.signals).count))
        }
        var inputs = columns.map(\.id)
        if !snapshot, case .identifiers(let ids) = grouping { inputs.append(ids.id) }
        var run = AnalysisRun(title: snapshot ? snapshotTitle : completeTitle, worksheet: sheet.name,
                              worksheetID: sheet.id, worksheetRevision: sheet.dataRevision, inputs: inputs,
                              metrics: continuousMetrics(result), normalCapability: result)
        run.minitabSourceColumns = inputs
        run.minitabTables = [card(rows)]
        if let target = requested.target {
            let values = try NormalCapabilityDispersion.layout(data, grouping: layout).data
            let mean = try Statistics.oneSample(values, null: target)
            run.minitabTables?.append(.init(section: nil, title: "Среднее относительно цели",
                headers: ["Цель", "Среднее", "t", "p"], rows: [[.number(target), .number(mean.estimate), .number(mean.statistic), .number(mean.p)]]))
        }
        return run
    }

    static func continuousMetrics(_ result: NormalCapability.Result) -> [AnalysisMetric] {
        var metrics = [AnalysisMetric("Наблюдения", Double(result.count))]
        if let ppk = result.overall?.centered?.estimate { metrics.append(.init("Ppk", ppk)) }
        if let z = result.overall?.benchmark { metrics.append(.init("Z процесса", z)) }
        if let rate = result.overall?.expected.total { metrics.append(.init("Ожидаемо вне допуска, PPM", rate * 1_000_000)) }
        return metrics
    }

    static func savedContinuousTitle(_ result: NormalCapability.Result, tables: [MinitabProjectTable]) -> String? {
        let expected = card([])
        guard tables.contains(where: { table in
            table.title == expected.title && table.headers == expected.headers && table.rows.count >= 2 &&
            table.rows[0].first == .text("Нормальность") && table.rows[1].first == .text("Объём данных") &&
            table.rows[1].dropFirst().first?.number == Double(result.count)
        }) else { return nil }
        if result.options.sixpack?.assistantStability == true { return completeTitle }
        return result.options.scope == .overall && result.sixpack == nil ? snapshotTitle : nil
    }

    public static func attribute(_ model: AttributeCapability.Model, counts: Column, sizes: AttributeCapability.Sizes,
                                 maximum: Double, laney: Bool = false, in sheet: Worksheet,
                                 cancellation: () throws -> Void = {}) throws -> AnalysisRun {
        if case .column(let sizesColumn) = sizes, counts.id == sizesColumn.id {
            throw SigmaError.invalid("Укажите разные столбцы дефектов и объёмов подгрупп.")
        }
        let options = AttributeCapability.Options(target: maximum, tests: [1, 2])
        let result = try AttributeCapability.fit(model, series: counts, sizes: sizes, options: options, laney: laney, cancellation: cancellation)
        let estimate = result.rate.estimate
        let small = result.points.count { $0.exposure * estimate < 0.5 }
        var rows = [
            stabilityRow(result.chart.signals.count),
            [.text("Размер подгрупп"), .number(Double(small)),
             .text(small == 0 ? "Ожидаемое число дефектов в каждой подгруппе не ниже 0,5."
                              : "В указанном числе подгрупп ожидается меньше 0,5 дефекта.")],
            [.text("Число подгрупп"), .number(Double(result.points.count)),
             .text(result.points.count >= 25 ? "Не менее 25 подгрупп." : "Менее 25 подгрупп для оценки стабильности.")],
            [.text("Точность оценки"), .number(result.rate.estimate * model.displayScale),
             .text("95% ДИ: \(decimal(result.rate.lower * model.displayScale)) – \(decimal(result.rate.upper * model.displayScale)).")]
        ]
        let dispersion = try? ControlCharts.diagnoseDispersion(model == .binomial ? .binomial : .poisson,
                                                              counts: result.points.map { counts.values[$0.id - 1].number },
                                                              sizes: result.points.map(\.exposure))
        try cancellation()
        if let dispersion {
            let description: String = switch dispersion.classification {
            case .withinLimits: "Разброс в пределах ожидаемого."
            case .overdispersed: "Разброс выше ожидаемого. Рассмотрите карту Лейни."
            case .underdispersed: "Разброс ниже ожидаемого. Рассмотрите карту Лейни."
            }
            let detail = laney ? "Применена карта Лейни. " + description.replacingOccurrences(of: " Рассмотрите карту Лейни.", with: "") : description
            rows.append([.text("Разброс"), .number(dispersion.ratio), .text(detail)])
        } else {
            rows.append([.text("Разброс"), .missing, .text("Диагностика разброса недоступна при этих данных.")])
        }
        let p = try belowMaximum(result, maximum: maximum)
        let heading = "Помощник · " + model.title
        var inputs = [counts.id]
        if case .column(let sizeColumn) = sizes { inputs.append(sizeColumn.id) }
        var run = AnalysisRun(title: heading, worksheet: sheet.name, worksheetID: sheet.id,
                              worksheetRevision: sheet.dataRevision, inputs: inputs,
                              metrics: [.init(model.rateLabel, estimate * model.displayScale), .init("p (ниже максимума)", p)],
                              dispersionDiagnostic: dispersion, attributeCapability: result)
        run.minitabTables = [card(rows), .init(section: nil, title: "Частота относительно максимума",
            headers: ["Максимум", "Оценка", "p (ниже максимума)"],
            rows: [[.number(maximum), .number(estimate * model.displayScale), .number(p)]])]
        return run
    }

    private static func belowMaximum(_ result: AttributeCapability.Result, maximum: Double) throws -> Double {
        if result.model == .poisson {
            let twiceExpected = 2 * (maximum * result.totalExposure)
            guard twiceExpected.isFinite else { throw Statistics.rangeError }
            return try ChiSquare.survival(twiceExpected, df: 2 * (Int(result.totalDefects) + 1))
        }
        let limit = maximum / 100
        if result.totalDefects == result.totalExposure || limit == 0 { return 1 }
        if limit == 1 { return 0 }
        return try StudentT.regularizedBeta(1 - limit, a: result.totalExposure - result.totalDefects, b: result.totalDefects + 1)
    }

    private static func decimal(_ value: Double) -> String {
        value.formatted(.number.precision(.significantDigits(1...5)))
    }

    private static func stabilityRow(_ signals: Int) -> [Cell] {
        [.text("Устойчивость"), .number(Double(signals)),
         .text(signals == 0 ? "Сигналов особых причин на картах нет." : "На контрольных картах есть сигналы особых причин.")]
    }

    private static func card(_ rows: [[Cell]]) -> MinitabProjectTable {
        .init(section: nil, title: "Карта проверки", headers: ["Проверка", "Значение", "Вывод"], rows: rows)
    }
}
