import Foundation

public enum AssistantDOEAnalysis {
    public static let title = "Анализ и интерпретация DOE"

    public enum Kind: String, CaseIterable, Identifiable {
        case screening = "XPBFACT", linear = "XFFACT", quadratic = "XRSREG", augment = "XMFDES"
        public var id: Self { self }
        public var title: String {
            switch self {
            case .screening: "Отсеивающая модель"
            case .linear: "Линейная модель"
            case .quadratic: "Квадратичная модель"
            case .augment: "Добавить точки для оценки кривизны"
            }
        }
    }

    public static func actions(in sheet: Worksheet) -> [Kind] {
        if sheet.responseSurfacePlan?.kind == .centralComposite,
           let layout = sheet.responseSurfacePlan?.columns, (2...5).contains(layout.factors.count) {
            return [.quadratic]
        }
        guard let layout = sheet.factorialLayout, layout.isGeneralFull != true, layout.splitPlot == nil else { return [] }
        if layout.plackettBurmanRuns != nil { return (6...15).contains(layout.factors.count) ? [.screening] : [] }
        guard (2...5).contains(layout.factors.count) else { return [] }
        let hasCenter = sheet.columns.first { $0.id == layout.center }?.values.contains(.number(0)) == true
        return hasCenter ? [.linear, .augment] : [.linear]
    }

    public static func responses(in sheet: Worksheet) -> [Column] {
        let roles = ModifyDesign.designColumns(in: sheet)
        return sheet.columns.filter { $0.kind == .numeric && !roles.contains($0.id) }
    }

    public static func defaultResponse(in candidates: [Column]) -> Column? {
        var found: Column?
        for column in candidates where column.values.contains(where: { $0.number != nil }) {
            guard found == nil else { return nil }
            found = column
        }
        return found
    }

    static func fit(_ kind: Kind, response: Column?, in sheet: Worksheet, command: String,
                    cancellation: () throws -> Void) throws -> AnalysisRun {
        let eligible = responses(in: sheet)
        guard kind != .augment, actions(in: sheet).contains(kind),
              let layout = sheet.responseSurfacePlan?.columns ?? sheet.factorialLayout,
              let response = response ?? defaultResponse(in: eligible),
              eligible.contains(where: { $0.id == response.id }) else {
            throw SigmaError.invalid("Выберите числовой отклик на листе с подходящим планом эксперимента. В команде укажите RESPONSE и столбец.")
        }
        // Decode a local copy so the fit and optimizer share natural units and category labels.
        let decode = layout.coded && layout.factors.allSatisfy { layout.levels[$0] != nil }
        let design = decode ? try ModifyDesign.apply(.init(coded: false), to: sheet, cancellation: cancellation) : sheet
        let columns = Dictionary(uniqueKeysWithValues: design.columns.map { ($0.id, $0) })
        let factors = layout.factors.compactMap { columns[$0] }
        guard factors.count == layout.factors.count else { throw ModifyDesign.invalid }
        let candidates = layout.block.flatMap { columns[$0] }
        let center = kind == .linear
            ? layout.center.flatMap { columns[$0] }.flatMap { $0.values.contains(.number(0)) ? $0 : nil } : nil
        let usableRows = response.values.indices.filter { row in
            response.values[row].number != nil
                && factors.allSatisfy { $0.values.indices.contains(row) && $0.values[row] != .missing }
                && [candidates, center].compactMap { $0 }.allSatisfy { $0.values.indices.contains(row) && $0.values[row] != .missing }
        }
        let block = candidates.flatMap { column in
            Set(usableRows.map { column.values[$0] }).count > 1 ? column : nil
        }
        let usedCenter = center.flatMap { column in
            Set(usableRows.map { column.values[$0] }).count > 1 ? column : nil
        }

        var settings = ResponseSurfaceAnalysis.Options()
        settings.assistant = true
        settings.screening = kind == .screening
        settings.plackettBurman = kind == .screening
        settings.coded = layout.coded && !decode
        settings.categorical = sheet.responseSurfacePlan?.categorical ?? Set(factors.filter { $0.kind == .text }.map(\.id))
        settings.levels = layout.levels.filter { settings.screening || !settings.categorical.contains($0.key) }
        settings.curvature = usedCenter != nil
        settings.confidence = 0.90
        var selection = RegressionSelection(method: .backward)
        selection.alphaRemove = 0.10
        settings.selection = selection
        var terms = factors.map { RegressionTerm([$0.id]) }
        if kind != .screening {
            for index in factors.indices {
                for second in factors.dropFirst(index + 1) {
                    terms.append(RegressionTerm([factors[index].id, second.id]))
                }
            }
            if kind == .quadratic {
                terms += factors.filter { !settings.categorical.contains($0.id) }.map { RegressionTerm([$0.id, $0.id]) }
            }
        }
        if let block { terms.insert(RegressionTerm([block.id]), at: 0) }
        settings.terms = terms
        if kind == .screening { settings.allEffectTerms = 1 }
        let result = try ResponseSurfaceAnalysis.fit(response: response, factors: factors, block: block, center: usedCenter,
                                                    options: settings, cancellation: cancellation)
        var run = ResponseSurfaceAnalysis.report(result, in: sheet, screening: kind == .screening)
        run.title = "Помощник · " + kind.title
        run.minitabSourceColumns = [response.id] + layout.factors + [layout.block, layout.center, layout.runOrder].compactMap { $0 }
        run.minitabCommandLines = command.components(separatedBy: .newlines)
        var tables = try result.glmTables(in: sheet, requested: ["TEQUATION"], diagnostics: 0, tests: [], means: [])
        let retained = result.model.explicitTerms ?? []
        let retainedIDs = Set(retained.flatMap(\.predictorIDs))
        let curvature = usedCenter.map { retainedIDs.contains($0.id) } ?? false
        let unusual = result.observations.count { abs($0.standardizedResidual ?? 0) > 2 }
        var checks: [[Cell]] = [
            [.text("Использовано опытов"), .text(String(result.observations.count))],
            [.text("Необычные остатки"), .text(String(unusual))],
            [.text("Блоки"), .text(block.map { retainedIDs.contains($0.id) ? "Эффект блока сохранён" : "Эффект блока исключён" } ?? "Один блок")]
        ]
        if kind == .linear {
            checks.append([.text("Кривизна"), .text(curvature ? "Добавьте точки для оценки кривизны"
                : usedCenter != nil ? "Не обнаружена при α = 0,10" : "Недостаточно измеренных центральных и угловых точек")])
        }
        if let steps = result.selection {
            tables.append(.init(section: nil, title: "Обратный отбор", headers: ["Шаг", "Изменение", "p-value", "Модель"],
                rows: steps.steps.enumerated().map { index, step in
                    [.number(Double(index)), .text(step.change), step.p.map(Cell.number) ?? .missing, .text(step.terms.joined(separator: ", "))]
                }))
        }
        if kind == .screening {
            tables.append(.init(section: nil, title: "Факторы для следующего плана", headers: ["Фактор", "Сохранён в модели"],
                               rows: factors.map { [.text($0.name), .text(retainedIDs.contains($0.id) ? "Да" : "Нет")] }))
        } else if !curvature, let objective = layout.assistantObjective, objective.goal != .none {
            if !retainedIDs.isDisjoint(with: Set(layout.factors)),
               let optimum = try optimize(result, goal: objective, observed: response, block: block, sheet: sheet,
                                          cancellation: cancellation) {
                run.responseOptimization = optimum
                tables += optimum.exportTables
            } else {
                checks.append([.text("Оптимизация отклика"), .text("Для оптимизации нужны выбранные факторы и изменчивый отклик")])
            }
        }
        tables.insert(.init(section: nil, title: "Карта проверки", headers: ["Проверка", "Результат"], rows: checks), at: 0)
        run.minitabTables = tables
        return run
    }

    static func addCurvature(to sheet: Worksheet, cancellation: () throws -> Void) throws -> Worksheet {
        guard actions(in: sheet).contains(.augment), let layout = sheet.factorialLayout,
              let points = sheet.columns.first(where: { $0.id == layout.center }) else { throw ModifyDesign.invalid }
        let categorical = layout.factors.count { layout.levels[$0]?.first?.number == nil }
        guard categorical < layout.factors.count, points.values.contains(.number(0)) else { throw ModifyDesign.invalid }
        var prepared = sheet
        if categorical > 0, layout.coded {
            var uncoded = ModifyDesign.Options()
            uncoded.coded = false
            prepared = try ModifyDesign.apply(uncoded, to: sheet, cancellation: cancellation)
        }
        var options = ModifyDesign.Options()
        options.axial = .init(alpha: 1, center: categorical == 0 ? 3 : 2, assistant: true)
        return try ModifyDesign.apply(options, to: prepared, cancellation: cancellation)
    }

    private static func optimize(_ fit: LinearRegressionResult, goal: AssistantDOEPlan.Objective, observed: Column,
                                 block: Column?, sheet: Worksheet, cancellation: () throws -> Void) throws -> ResponseOptimizer.Result? {
        let values = fit.observations.compactMap { observed.values[$0.row - 1].number }
        guard let low = values.min(), let high = values.max(), high > low else { return nil }
        let model = PredictionFit.linear(fit.model, errorDF: fit.errorDF)
        let spec: ResponseOptimizer.Target
        switch goal.goal {
        case .none: return nil
        case .minimize: spec = .init(model: model, goal: .minimize, target: low, upper: high)
        case .maximize: spec = .init(model: model, goal: .maximize, lower: low, target: high)
        case .target:
            guard let target = goal.target else { return nil }
            let spread = high - low
            spec = .init(model: model, goal: .target, lower: min(low, target - spread),
                         target: target, upper: max(high, target + spread))
        }
        let family: OverlaidContour.Family = sheet.responseSurfacePlan == nil ? .factorial : .responseSurface
        let inputs = try ResponseOptimizer.factorialSettings(models: [model], in: sheet, family: family).factors.map { factor in
            guard factor.id == block?.id,
                  let level = fit.model.predictors.first(where: { $0.id == factor.id })?.levels.last else { return factor }
            return ResponseOptimizer.Factor(id: factor.id, name: factor.name, domain: .levels([level]))
        }
        return try ResponseOptimizer.optimize(targets: [spec], factors: inputs, factorial: true, cancellation: cancellation)
    }
}
