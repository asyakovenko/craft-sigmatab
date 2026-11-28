import Foundation

struct GLMTermTest {
    let numerators: [RegressionTerm]
    let denominator: RegressionTerm?
}

extension LinearRegressionResult {
    func glmTables(in sheet: Worksheet, requested: Set<String>, diagnostics: Int?, tests: [GLMTermTest],
                   means: [RegressionTerm]) throws -> [MinitabProjectTable] {
        let defaults = !requested.contains("NODEFAULT") || requested.contains("TEXPAND") || requested.contains("TSIMPLE")
        let expanded = requested.contains("TEXPAND")
        var tables: [MinitabProjectTable] = []
        func add(_ title: String, _ headers: [String], _ rows: [[Cell]]) {
            if !rows.isEmpty { tables.append(MinitabProjectTable(section: nil, title: title, headers: headers, rows: rows)) }
        }
        func cell(_ value: Double?) -> Cell { value.flatMap { $0.isFinite ? .number($0) : nil } ?? .missing }

        if requested.contains("TMETHOD") {
            var rows: [[Cell]] = [[.text("Отклик"), .text(model.response)],
                                  [.text("Уровень доверия, %"), .number(model.confidence * 100)]]
            if let weightColumn = model.weightColumn { rows.append([.text("Веса"), .text(weightColumn)]) }
            if let responsePower = model.responsePower { rows.append([.text("λ"), .number(responsePower)]) }
            add("Метод", ["Параметр", "Значение"], rows)
        }
        if defaults || requested.contains("TFACTOR") {
            let factors = model.predictors.filter(\.isCategorical).map { factor -> [Cell] in
                [.text(factor.name), .text("Фиксированный"), .number(Double(factor.levels.count)),
                 .text(factor.levels.map(\.text).joined(separator: ", "))]
            }
            add("Факторы", ["Фактор", "Тип", "Уровней", "Значения"], factors)
        }
        if defaults || requested.contains("TSUMMARY") {
            var titles = ["S", "R², %", "Скорр. R², %", "Прогнозный R², %"]
            var row = [.number(s), .number(100 * rSquared), .number(100 * max(0, adjustedRSquared)),
                       cell(predictedRSquared.map { 100 * $0 })]
            if expanded {
                let n = Double(observations.count)
                let p = Double(coefficients.count + 1)
                let sse = s * s * Double(errorDF)
                let weights = model.weightColumn.flatMap { name in sheet.columns.first { $0.name == name } }
                let weightAdjustment = weights.map { column in
                    observations.reduce(0.0) { sum, row in sum + log(column.values[row.row - 1].number ?? 1) }
                } ?? 0
                let likelihood = n * (log(2 * .pi) + 1 + log(sse) - log(n)) - weightAdjustment
                let aicc = n > p + 1 ? likelihood + 2 * p + 2 * p * (p + 1) / (n - p - 1) : nil
                titles += ["PRESS", "AICc", "BIC"]
                row += [cell(press), cell(aicc), cell(likelihood + p * log(n))]
            }
            add(expanded ? "Расширенная сводка модели" : "Сводка модели", titles, [row])
        }
        if defaults || requested.contains("TANOVA") {
            let headers = ["Источник", "DF"] + (expanded ? ["Последовательная сумма квадратов"] : [])
                + ["Сумма квадратов", "Средний квадрат", "F", "p"]
            let rows = anova.map { item -> [Cell] in
                var prefix: [Cell] = [.text(item.source), .number(Double(item.df))]
                if expanded { prefix.append(cell(item.sequentialSumSquares)) }
                return prefix + [.number(item.sumSquares), cell(item.meanSquare), cell(item.f), cell(item.p)]
            }
            add(expanded ? "Расширенная ANOVA" : "ANOVA", headers, rows)
        }
        if defaults || requested.contains("TCOEFFICIENTS") {
            let rows = coefficients.map { coefficient -> [Cell] in
                [.text(coefficient.term), .number(coefficient.estimate), .number(coefficient.standardError),
                 cell(coefficient.t), cell(coefficient.p), cell(coefficient.vif)]
            }
            add("Коэффициенты", ["Член модели", "Оценка", "SE", "t", "p", "VIF"], rows)
        }
        if requested.contains("TEQUATION") {
            let terms = coefficients.dropFirst().map { item in
                let sign = item.estimate < 0 ? " − " : " + "
                return sign + Cell.number(abs(item.estimate)).text + " · " + item.term
            }.joined()
            let label = model.responsePower == nil ? model.response : "BC(\(model.response))"
            let text = label + " = " + (coefficients.first.map { Cell.number($0.estimate).text } ?? "0") + terms
            add("Уравнение регрессии", ["Модель"], [[.text(text)]])
        }
        if defaults || requested.contains("TMEANS") {
            let rows = (marginalMeans ?? []).map { mean -> [Cell] in
                [.text(mean.factor), mean.level, mean.context.map(Cell.text) ?? .missing,
                 .number(mean.prediction.value), .number(mean.prediction.standardError),
                 model.intervalKind.includesLower ? .number(mean.prediction.meanLower) : .missing,
                 model.intervalKind.includesUpper ? .number(mean.prediction.meanUpper) : .missing]
            }
            add("Скорректированные средние", ["Член", "Уровень", "Родительские уровни", "Среднее", "SE", "Нижняя граница", "Верхняя граница"], rows)
            let continuous = model.predictors.filter { !$0.isCategorical }
            let covariates = try means.compactMap { term -> [Cell]? in
                guard term.predictorIDs.count == 1, let id = term.predictorIDs.first,
                      continuous.contains(where: { $0.id == id }), let column = sheet.columns.first(where: { $0.id == id }) else { return nil }
                let values = observations.compactMap { column.values[$0.row - 1].number }
                let mean = try Statistics.center(values)
                let sd = sqrt(try Statistics.sampleVariance(values, center: mean))
                return [.text(column.name), .number(mean), .number(sd)]
            }
            add("Ковариаты", ["Ковариата", "Среднее", "Стандартное отклонение"], covariates)
        }
        if let diagnostics {
            let rows = observations.filter { diagnostics == 1 || abs($0.standardizedResidual ?? 0) > 2 || $0.leverage > leverageThreshold }
                .map { row -> [Cell] in
                    [.number(Double(row.row)), .number(row.fitted), .number(row.residual),
                     cell(row.standardizedResidual), .number(row.leverage), cell(row.cooksDistance)]
                }
            add("Диагностика наблюдений", ["Строка", "Прогноз", "Остаток", "Станд. остаток", "Рычаг", "D Кука"], rows)
        }
        if requested.contains("TDW") {
            let residuals = observations.map(\.residual)
            let scale = residuals.map(abs).max() ?? 0
            if scale > 0 {
                let normalized = residuals.map { $0 / scale }
                let differences = zip(normalized.dropFirst(), normalized).map(-)
                let statistic = LinearRegression.dot(differences, differences) / LinearRegression.dot(normalized, normalized)
                add("Дарбин — Уотсон", ["Статистика"], [[.number(statistic)]])
            }
        }
        if !tests.isEmpty {
            let terms = model.explicitTerms ?? (model.predictors.map { RegressionTerm([$0.id]) } + (model.additionalTerms ?? []))
            let rows = anova.dropFirst().prefix(terms.count)
            let sources = Dictionary(uniqueKeysWithValues: zip(terms.map { $0.predictorIDs.sorted() }, rows))
            func termRow(_ term: RegressionTerm) throws -> RegressionANOVARow {
                guard let row = sources[term.predictorIDs.sorted()] else {
                    throw SigmaError.invalid("В итоговой модели нет одного из членов для TEST.")
                }
                return row
            }
            let values = try tests.flatMap { test in
                let error = try test.denominator.map(termRow)
                let meanSquare = error?.meanSquare ?? s * s
                let denominatorDF = error?.df ?? errorDF
                guard meanSquare > 0, denominatorDF > 0 else {
                    throw SigmaError.invalid("Для TEST требуется положительный средний квадрат знаменателя.")
                }
                return try test.numerators.map { term -> [Cell] in
                    let effect = try termRow(term)
                    let statistic = (effect.meanSquare ?? 0) / meanSquare
                    let probability = try Statistics.fSurvival(statistic, numeratorDF: Double(effect.df), denominatorDF: Double(denominatorDF))
                    return [.text(effect.source), .text(error?.source ?? "Ошибка"), .number(Double(effect.df)),
                            .number(Double(denominatorDF)), cell(statistic), cell(probability)]
                }
            }
            add("Пользовательские F-тесты", ["Член", "Знаменатель", "DF числителя", "DF знаменателя", "F", "p"], values)
        }
        return tables
    }
}
