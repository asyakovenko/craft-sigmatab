import Foundation

extension TreeNetRegression {
    static let eliminationSection = "TreeNet · Отбор предикторов"
    static let bottomEliminationTitle = "Исключение наименее важных предикторов"
    static let topEliminationTitle = "Исключение наиболее важных предикторов"

    struct StoredElimination: Codable, Equatable, Sendable {
        let source: [String]
        let removedColumns: [[String]]
        var model: Int

        var isValid: Bool {
            guard (2...128).contains(source.count), source.reduce(0, { $0 + $1.utf8.count }) <= 131_072,
                  removedColumns.count < 2048, (1...removedColumns.count + 1).contains(model),
                  removedColumns.allSatisfy({ !$0.isEmpty }) else { return false }
            let ids = removedColumns.flatMap { $0 }
            return ids.count < 2048 && Set(ids).count == ids.count
                && ids.allSatisfy { $0.first == "C" && Int($0.dropFirst()).map { $0 > 0 } == true }
        }
    }

    struct Elimination {
        let importantFirst: Bool
        var count = 1
        var maximumSteps: Int?
        var retainedIDs: Set<String> = []
        var includesTraining = false

        func removals(from active: [CARTRegression.Predictor], importance: [Double]) -> [Int] {
            // Evaluate the requested core on its own before dropping any of its columns.
            let unprotected = active.indices.filter { !retainedIDs.contains(active[$0].column.id) }
            let candidates = unprotected.isEmpty ? Array(active.indices) : unprotected
            let sheetOrder = candidates.sorted { active[$0].worksheetColumnNumber < active[$1].worksheetColumnNumber }
            let zeros = sheetOrder.filter { importance[$0] == 0 }
            let positive = sheetOrder.filter { importance[$0] > 0 }.sorted {
                importantFirst ? importance[$0] > importance[$1] : importance[$0] < importance[$1]
            }
            let ranked = (importantFirst ? [] : zeros) + positive.prefix(count)
            let excluded = Set(ranked.prefix(active.count - 1))
            return (importantFirst ? [] : zeros.filter(excluded.contains))
                + sheetOrder.filter { excluded.contains($0) && importance[$0] > 0 }
        }
    }

    private struct EliminationStep {
        let predictors: [CARTRegression.Predictor]
        let removed: String
        let trees: Int
        let training: Double?
        let validation: Double?

        var criterion: Double? { validation ?? training }
    }

    static func discover(response: Column, predictors: [CARTRegression.Predictor], weight: Column?,
                         options requested: Options, elimination: Elimination, sheet: Worksheet, objectID: Int,
                         storesModel: Bool, source: [String], model: Int? = nil,
                         cancellation: @escaping () throws -> Void) throws -> Result {
        let ids = predictors.map(\.column.id)
        guard elimination.retainedIDs.isSubset(of: Set(ids)) else {
            throw SigmaError.invalid("Укажите в CORE только столбцы из списка предикторов.")
        }
        var options = requested
        options.automaticFolds = 3
        var evaluation = options
        evaluation.plots = []
        evaluation.partialDependenceCount = 0
        evaluation.pairedDependenceCount = 0
        let isMAD = options.loss == .absolute
        let metric = isMAD ? "MAD" : "R² (%)"
        let metricIndex = isMAD ? 3 : 0
        let stepLimit = min(elimination.maximumSteps ?? predictors.count - 1, predictors.count - 1)
        var active = predictors
        var removed = "—"
        var steps: [EliminationStep] = []
        var removedColumns: [[String]] = []
        for step in 0...stepLimit {
            try cancellation()
            let fit = try fit(response: response, predictors: active, weight: weight, options: evaluation,
                              sheet: sheet, objectID: objectID, storesModel: false, cancellation: cancellation)
            steps.append(.init(predictors: active, removed: removed, trees: fit.treeCount,
                               training: fit.trainingMeasures[metricIndex],
                               validation: fit.validationMeasures.isEmpty ? nil : fit.validationMeasures[metricIndex]))
            guard step < stepLimit, active.count > 1 else { break }
            let names = elimination.removals(from: active, importance: fit.splitImportance)
            guard !names.isEmpty else { break }
            let excluded = Set(names)
            removed = names.prefix(25).map { active[$0].column.name }.joined(separator: ", ")
            removedColumns.append(names.map { active[$0].column.id })
            active = active.indices.filter { !excluded.contains($0) }.map { active[$0] }
        }

        var selected = 0
        if !elimination.importantFirst {
            for i in steps.indices.dropFirst() {
                guard let score = steps[i].criterion else { continue }
                let best = steps[selected].criterion ?? (isMAD ? .infinity : -.infinity)
                if isMAD ? score < best : score > best { selected = i }
            }
        }
        if let model {
            guard (1...steps.count).contains(model) else {
                throw SigmaError.invalid("Указанной модели нет в таблице отбора TreeNet.")
            }
            selected = model - 1
        }
        var result = try fit(response: response, predictors: steps[selected].predictors, weight: weight, options: options,
                             sheet: sheet, objectID: objectID, storesModel: storesModel, cancellation: cancellation)
        result.report.title = discoveryTitle
        result.report.minitabSourceColumns = [response.id] + ids + (weight.map { [$0.id] } ?? [])
        if !elimination.importantFirst, storesModel {
            let saved = StoredElimination(source: source, removedColumns: removedColumns, model: selected + 1)
            if saved.isValid { result.report.storedTreeNetRegression?.elimination = saved }
        }
        let showsValidation = !result.validationMeasures.isEmpty
        let showsTraining = !showsValidation || elimination.includesTraining
        let trainingLabel = isMAD ? "MAD обучения" : "R² обучения (%)"
        let validationLabel = isMAD ? "MAD проверки" : "R² проверки (%)"
        let headers = ["Модель", "Число деревьев", "Число предикторов"]
            + (showsTraining ? [trainingLabel] : []) + (showsValidation ? [validationLabel] : [])
            + ["Исключённые предикторы"]
        let rows = steps.enumerated().map { index, step in
            var row: [Cell] = [.text(String(index + 1) + (index == selected ? "*" : "")),
                               .number(Double(step.trees)), .number(Double(step.predictors.count))]
            if showsTraining { row.append(step.training.map(Cell.number) ?? .missing) }
            if showsValidation { row.append(step.validation.map(Cell.number) ?? .missing) }
            row.append(.text(step.removed))
            return row
        }
        let caption = elimination.importantFirst ? topEliminationTitle : bottomEliminationTitle
        let table = MinitabProjectTable(section: eliminationSection, title: caption, headers: headers, rows: rows)
        result.report.minitabTables = [table] + (result.report.minitabTables ?? [])
        if options.plots.contains(.performance), steps.count > 1 {
            let points = steps.enumerated().compactMap { i, step in
                step.criterion.map { MinitabProjectGraph.ResidualScatter.Point(x: Double(i + 1), y: $0) }
            }
            if !points.isEmpty {
                var graph = MinitabProjectGraph(title: caption)
                graph.xy = .init(xAxis: "Модель", yAxis: metric,
                                 series: [.init(label: showsValidation ? "Проверка" : "Обучение", points: points)],
                                 connected: true, referenceX: Double(selected + 1), referenceY: steps[selected].criterion)
                guard graph.isValid else { throw Statistics.rangeError }
                result.report.minitabGraphs = [graph] + (result.report.minitabGraphs ?? [])
            }
        }
        return result
    }

    static func selectDiscoveredModel(_ number: Int, from report: AnalysisRun, response: Column,
                                      predictors: [CARTRegression.Predictor], weight: Column?, options requested: Options,
                                      sheet: Worksheet, objectID: Int, cancellation: @escaping () throws -> Void) throws -> Result {
        guard var saved = report.storedTreeNetRegression?.elimination, saved.isValid,
              (1...saved.removedColumns.count + 1).contains(number),
              let table = report.minitabTables?.first(where: { $0.section == eliminationSection }),
              table.rows.count == saved.removedColumns.count + 1 else {
            throw SigmaError.invalid("Указанной модели нет в таблице отбора TreeNet.")
        }
        let excluded = Set(saved.removedColumns.prefix(number - 1).joined())
        let ids = predictors.map(\.column.id)
        let active = predictors.filter { !excluded.contains($0.column.id) }
        guard excluded.isSubset(of: Set(ids)), !active.isEmpty else {
            throw SigmaError.invalid("Исходные предикторы сохранённого отбора изменились.")
        }
        var options = requested
        options.automaticFolds = 3
        var result = try fit(response: response, predictors: active, weight: weight, options: options,
                             sheet: sheet, objectID: objectID, storesModel: true, cancellation: cancellation)
        saved.model = number
        result.report.storedTreeNetRegression?.elimination = saved
        result.report.minitabSourceColumns = [response.id] + ids + (weight.map { [$0.id] } ?? [])
        result.report.minitabTables = [table] + (result.report.minitabTables ?? [])
        if let graph = report.minitabGraphs?.first(where: { $0.title == bottomEliminationTitle }) {
            result.report.minitabGraphs = [graph] + (result.report.minitabGraphs ?? [])
        }
        return result
    }
}
