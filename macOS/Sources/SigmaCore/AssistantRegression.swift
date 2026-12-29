import Foundation

public enum AssistantRegression {
    public static let title = "Регрессия"
    static let simpleTitle = "Помощник · Простая регрессия"
    static let multipleTitle = "Помощник · Множественная регрессия"

    public enum Choice: String, CaseIterable, Identifiable {
        case automatic, linear, quadratic
        public var id: Self { self }
        public var title: String {
            switch self {
            case .automatic: "Автоматический выбор"
            case .linear: "Линейная"
            case .quadratic: "Квадратичная"
            }
        }
    }

    static func simple(response: Column, predictor: Column, choice: Choice, alpha: Double, timeOrder: Bool,
                       sheet: Worksheet, lines: [String], cancellation: () throws -> Void) throws -> AnalysisRun {
        var options = FittedLine.Options()
        options.confidence = 1 - alpha
        options.showConfidence = true
        options.residual = .standardized
        options.diagnostics = [.normal, .fits]
        if timeOrder { options.diagnostics.insert(.order) }
        options.windowTitle = simpleTitle
        let linear = try FittedLine.fit(response: response, predictor: predictor, options: options, cancellation: cancellation)
        let quadratic: FittedLine.Result?
        var comparisonIssue: String?
        if choice == .quadratic || (linear.observed.count >= 4 && Set(linear.observed.map(\.x)).count >= 3) {
            options.degree = .quadratic
            do {
                quadratic = try FittedLine.fit(response: response, predictor: predictor, options: options, cancellation: cancellation)
            } catch SigmaError.invalid(let message) where choice == .linear {
                quadratic = nil
                comparisonIssue = "Использована линейная модель. Квадратичная модель не оценена. " + message
            }
        } else {
            quadratic = nil
        }
        let recommended = quadratic.flatMap { model in
            (model.fit.coefficients.last?.p ?? 1) <= alpha ? model : nil
        } ?? linear
        let selected: FittedLine.Result
        switch choice {
        case .automatic: selected = recommended
        case .linear: selected = linear
        case .quadratic:
            guard let quadratic else { throw SigmaError.invalid("Недостаточно данных для квадратичной модели.") }
            selected = quadratic
        }

        var run = selected.report(in: sheet, sourceColumns: [response.id, predictor.id])
        let candidates = [linear] + [quadratic].compactMap { $0 }
        let selection = MinitabProjectTable(section: nil, title: "Выбор модели",
            headers: ["Модель", "Скорр. R², %", "p-value старшего члена", "Рекомендована", "Использована"],
            rows: candidates.map { model in
                let degree = model.options.degree
                return [.text(degree.title), .number(100 * max(0, model.fit.adjustedRSquared)), cell(model.fit.coefficients.last?.p),
                        comparisonIssue == nil ? .text(degree == recommended.options.degree ? "Да" : "Нет") : .missing,
                        .text(degree == selected.options.degree ? "Да" : "Нет")]
            })
        run.minitabTables = [selection] + (run.minitabTables ?? [])
        return finish(run, fit: selected.fit, alpha: alpha, minimum: 40,
                      modelNote: comparisonIssue ?? (selected.options.degree == recommended.options.degree ? selected.options.degree.title
                        : "Рекомендована: " + recommended.options.degree.title),
                      timeTable: false, lines: lines)
    }

    static func multiple(response: Column, continuous: [Column], factor: Column?, order: Int, timeOrder: Bool,
                         sheet: Worksheet, lines: [String], cancellation: () throws -> Void) throws -> AnalysisRun {
        let predictors = continuous + [factor].compactMap { $0 }
        guard (2...5).contains(predictors.count), Set(predictors.map(\.id)).count == predictors.count,
              predictors.allSatisfy({ $0.id != response.id && $0.values.count == response.values.count }) else {
            throw SigmaError.invalid("Укажите от двух до пяти разных предикторов, включая не более одного категориального.")
        }
        let complete = response.values.indices.filter { row in
            response.values[row].number != nil && predictors.allSatisfy { $0.values[row] != .missing }
        }
        guard complete.count >= 3 else { throw SigmaError.invalid("Для регрессии нужны не менее трёх полных наблюдений.") }
        var included = Array(repeating: false, count: response.values.count)
        for row in complete { included[row] = true }
        var maskedResponse = response
        maskedResponse.storedRowCount = ([response] + predictors).map(\.dataRowCount).max()
        for row in response.values.indices where !included[row] { maskedResponse.values[row] = .missing }

        var origins: [String: Double] = [:]
        let standardized = try continuous.map { column -> Column in
            try cancellation()
            let data = complete.compactMap { column.values[$0].number }
            guard data.count == complete.count else { throw SigmaError.invalid("Укажите числовые непрерывные предикторы.") }
            let (summary, residual) = try Statistics.sampleMoments(data)
            let sd = sqrt(summary.variance)
            if order == 2, let low = data.min(), let high = data.max(),
               LinearRegression.needsProductCentering(low: low, high: high) {
                origins[column.id] = summary.mean
            }
            guard sd > 0 else { return column }
            var result = column
            for row in complete {
                if row.isMultiple(of: 1024) { try cancellation() }
                if let value = column.values[row].number { result.values[row] = .number(((value - summary.mean) - residual) / sd) }
            }
            return result
        } + [factor].compactMap { $0 }

        var terms: [RegressionTerm] = []
        if order == 2 {
            terms = continuous.map { RegressionTerm([$0.id, $0.id]) }
            for index in predictors.indices {
                for prior in 0..<index { terms.append(RegressionTerm([predictors[prior].id, predictors[index].id])) }
            }
        }
        let categoryIDs = Set([factor?.id].compactMap { $0 })
        var stepwise = LinearRegression.Selection(method: .stepwise)
        stepwise.alphaEnter = 0.10
        stepwise.alphaRemove = 0.10
        stepwise.addTogether = true
        let selection = try LinearRegression.fit(response: maskedResponse, predictors: standardized, categorical: categoryIDs,
                                                 additionalTerms: terms, selection: stepwise, cancellation: cancellation)
        let chosen = selection.model.explicitTerms ?? []
        var fit = selection
        if !chosen.isEmpty {
            let used = Set(chosen.flatMap(\.predictorIDs))
            let products = Set(chosen.filter { $0.predictorIDs.count == 2 }.flatMap(\.predictorIDs))
            let inputs = predictors.filter { used.contains($0.id) }
            var coding: [String: LinearRegressionModel.InputCoding] = [:]
            let adjusted = try inputs.map { column -> Column in
                guard products.contains(column.id), let origin = origins[column.id] else { return column }
                let shift = LinearRegressionModel.InputCoding(origin: origin)
                coding[column.id] = shift
                var adjusted = column
                adjusted.name = "(\(column.name) \(origin < 0 ? "+" : "−") \(abs(origin)))"
                for row in complete {
                    if row.isMultiple(of: 1024) { try cancellation() }
                    adjusted.values[row] = try shift.encode(column.values[row])
                }
                return adjusted
            }
            fit = try LinearRegression.fit(response: maskedResponse, predictors: adjusted,
                                           categorical: categoryIDs.intersection(used), explicitTerms: chosen, cancellation: cancellation)
            if !coding.isEmpty {
                // Leave the shift in the equation and ANOVA, but accept worksheet units for prediction.
                fit.model.surfaceCoding = coding
                for (i, column) in inputs.enumerated() where coding[column.id] != nil {
                    fit.model.predictors[i] = RegressionPredictor(id: column.id, name: column.name, levels: [], coding: nil, nested: nil)
                    fit.model.comparisonCovariateMeans?[column.id] = origins[column.id]
                }
            }
            fit.selection = selection.selection
        }
        var run = fit.report(in: sheet)
        run.title = multipleTitle
        run.minitabSourceColumns = [response.id] + predictors.map(\.id)
        run.minitabTables = try fit.glmTables(in: sheet, requested: ["TEQUATION"], diagnostics: 0, tests: [], means: [])
        if let steps = selection.selection {
            run.minitabTables?.append(.init(section: nil, title: "Пошаговый отбор",
                headers: ["Шаг", "Изменение", "p-value", "Члены модели"],
                rows: steps.steps.enumerated().map { index, step in
                    [.number(Double(index)), .text(step.change), cell(step.p), .text(step.terms.joined(separator: ", "))]
                }))
        }
        let note = chosen.isEmpty ? "Значимых предикторов не выбрано" : "Иерархический отбор, α = 0,10"
        let coefficients = fit.coefficients.count - 1
        // Minitab Assistant Multiple Regression, Appendix B.
        let limits = [3, 6, 8, 11, 14, 18, 21, 24, 27, 31, 34, 38, 41, 45, 48, 52, 56, 59, 63, 67, 70, 73]
        let minimum = limits.firstIndex { coefficients <= $0 }.map { 40 + 5 * $0 }
        return finish(run, fit: fit, alpha: 0.10, minimum: minimum, modelNote: note, timeTable: timeOrder, lines: lines)
    }

    private static func finish(_ analysis: AnalysisRun, fit: LinearRegressionResult, alpha: Double, minimum: Int?,
                               modelNote: String, timeTable: Bool, lines: [String]) -> AnalysisRun {
        var run = analysis
        run.minitabCommandLines = lines
        let count = fit.observations.count
        let threshold = 3 * Double(fit.coefficients.count) / Double(count)
        let unusual = fit.observations.count { abs($0.standardizedResidual ?? 0) > 2 || $0.leverage > threshold }
        let overall = fit.anova.first?.p
        let conclusion = overall.map { $0 <= alpha ? "Обнаружена статистически значимая связь" : "Связь статистически не подтверждена" }
            ?? "Оценена только константа"
        let summary = MinitabProjectTable(section: nil, title: "Итог регрессии", headers: ["α", "p-value модели", "Вывод"],
                                         rows: [[.number(alpha), cell(overall), .text(conclusion)]])
        let sizeNote = minimum.map { "Ориентир для оценки силы связи: \($0)" } ?? "Для модели такого размера ориентир не указан"
        let card = MinitabProjectTable(section: nil, title: "Карта проверки", headers: ["Проверка", "Значение", "Сведения"],
            rows: [[.text("Использовано наблюдений"), .number(Double(count)), .text(sizeNote)],
                   [.text("Пропуски"), .number(Double(fit.missing)), .text("Исключены неполные строки")],
                   [.text("Необычные наблюдения"), .number(Double(unusual)), .text("|стандартизованный остаток| > 2 или рычаг > \(Cell.number(threshold).text)")],
                   [.text("Нормальность"), .missing, .text(count >= 15 ? "Объём данных не требует отдельной проверки" : "При малой выборке результаты чувствительны к форме распределения остатков")],
                   [.text("Выбор модели"), .missing, .text(modelNote)]])
        var tables = [summary] + (run.minitabTables ?? []) + [card]
        if timeTable {
            tables.append(.init(section: nil, title: "Остатки по порядку", headers: ["Строка листа", "Стандартизованный остаток"],
                rows: fit.observations.map { [.number(Double($0.row)), cell($0.standardizedResidual)] }))
        }
        run.minitabTables = tables
        return run
    }

    private static func cell(_ value: Double?) -> Cell {
        value.flatMap { $0.isFinite ? .number($0) : nil } ?? .missing
    }
}
