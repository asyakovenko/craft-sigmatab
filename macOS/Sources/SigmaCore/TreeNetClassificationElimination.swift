import Foundation

extension TreeNetClassification {
    static let eliminationSection = "TreeNet Classification · Отбор предикторов"

    static func discover(response: Column, predictors: [CARTRegression.Predictor], weight: Column?, options requested: Options,
                         elimination: TreeNetRegression.Elimination, sheet: Worksheet, objectID: Int, retainTrees: Bool,
                         source: [String], cancellation: @escaping () throws -> Void) throws -> Result {
        let ids = predictors.map(\.column.id)
        guard elimination.retainedIDs.isSubset(of: Set(ids)) else {
            throw SigmaError.invalid("Укажите в CORE только столбцы из списка предикторов.")
        }
        var options = requested
        options.discovery = true
        var trial = options
        trial.method = false
        trial.responseInformation = false
        trial.summary = false
        trial.confusion = false
        trial.performance = false
        trial.importance = false
        trial.curves = []
        trial.growth.partialDependenceCount = 0
        trial.growth.pairedDependenceCount = 0
        let stepLimit = min(elimination.maximumSteps ?? predictors.count - 1, predictors.count - 1)
        let usesCountLimit = elimination.maximumSteps.map { $0 > predictors.count } ?? true
        var active = predictors
        var path: [[String]] = []
        var removed = "—"
        var steps: [(predictors: [CARTRegression.Predictor], quality: Evaluation, removed: String)] = []
        for step in 0...stepLimit {
            try cancellation()
            let fit = try fit(response: response, predictors: active, weight: weight, options: trial, sheet: sheet,
                              objectID: objectID, retainTrees: false, cancellation: cancellation)
            steps.append((active, fit.evaluation, removed))
            guard step < stepLimit, active.count > 1,
                  !(usesCountLimit && step > 0 && active.count <= elimination.count) else { break }
            let removals = elimination.removals(from: active, importance: fit.evaluation.importance)
            guard !removals.isEmpty else { break }
            path.append(removals.map { active[$0].column.id })
            removed = removals.prefix(25).map { active[$0].column.name }.joined(separator: ", ")
            let excluded = Set(removals)
            active = active.indices.filter { !excluded.contains($0) }.map { active[$0] }
        }

        let criterion = steps[0].quality.criterion
        var selected = 0
        if !elimination.importantFirst {
            var bestRank = Double.infinity
            for (index, step) in steps.enumerated() {
                guard let score = step.quality.score else { continue }
                let rank = criterion.ranked(score)
                if rank < bestRank {
                    bestRank = rank
                    selected = index
                }
            }
        }
        let saved = TreeNetRegression.StoredElimination(source: source, removedColumns: path, model: selected + 1)
        // TOP measures the impact of removal and retains the model fitted to all predictors.
        var result = try fit(response: response, predictors: steps[selected].predictors, weight: weight, options: options,
                             sheet: sheet, objectID: objectID, retainTrees: retainTrees,
                             elimination: !elimination.importantFirst && retainTrees && saved.isValid ? saved : nil,
                             cancellation: cancellation)
        result.report.title = discoveryTitle
        result.report.minitabSourceColumns = [response.id] + ids + (weight.map { [$0.id] } ?? [])
        let showsValidation = !result.assignment.groups.isEmpty
        let showsTraining = !showsValidation || elimination.includesTraining
        var headers = ["Модель", "Число деревьев"]
        if showsTraining { headers.append(criterion.title + " · обучение") }
        if showsValidation { headers.append(criterion.title + " · проверка") }
        headers += ["Число предикторов", "Исключённые предикторы"]
        let rows: [[Cell]] = steps.enumerated().map { index, entry in
            var row: [Cell] = [.text(String(index + 1) + (index == selected ? "*" : "")), .number(Double(entry.quality.treeCount))]
            if showsTraining { row.append(entry.quality.training.map(Cell.number) ?? .missing) }
            if showsValidation { row.append(entry.quality.validation.map(Cell.number) ?? .missing) }
            row += [.number(Double(entry.predictors.count)), .text(entry.removed)]
            return row
        }
        let caption = elimination.importantFirst ? TreeNetRegression.topEliminationTitle : TreeNetRegression.bottomEliminationTitle
        let table = MinitabProjectTable(section: eliminationSection, title: caption, headers: headers, rows: rows)
        result.report.minitabTables = [table] + (result.report.minitabTables ?? [])
        if options.performance, steps.count > 1 {
            let points = steps.enumerated().compactMap { index, entry in
                entry.quality.score.map { MinitabProjectGraph.ResidualScatter.Point(x: Double(index + 1), y: $0) }
            }
            if !points.isEmpty {
                var graph = MinitabProjectGraph(title: caption)
                graph.xy = .init(xAxis: "Модель", yAxis: criterion.title,
                                 series: [.init(label: showsValidation ? "Проверка" : "Обучение", points: points)],
                                 connected: true, referenceX: Double(selected + 1), referenceY: steps[selected].quality.score)
                guard graph.isValid else { throw Statistics.rangeError }
                result.report.minitabGraphs = [graph] + (result.report.minitabGraphs ?? [])
            }
        }
        return result
    }

    static func selectDiscoveredModel(_ number: Int, from report: AnalysisRun, response: Column,
                                      predictors: [CARTRegression.Predictor], weight: Column?, options requested: Options,
                                      sheet: Worksheet, objectID: Int, cancellation: @escaping () throws -> Void) throws -> Result {
        guard var saved = report.storedTreeNetClassification?.elimination, saved.isValid,
              (1...saved.removedColumns.count + 1).contains(number),
              let table = report.minitabTables?.first(where: { $0.section == eliminationSection }),
              table.rows.count == saved.removedColumns.count + 1 else {
            throw SigmaError.invalid("Указанной модели нет в таблице отбора TreeNet Classification.")
        }
        let excluded = Set(saved.removedColumns.prefix(number - 1).joined())
        let ids = predictors.map(\.column.id)
        let active = predictors.filter { !excluded.contains($0.column.id) }
        guard excluded.isSubset(of: Set(ids)), !active.isEmpty else {
            throw SigmaError.invalid("Исходные предикторы сохранённого отбора изменились.")
        }
        var options = requested
        options.discovery = true
        saved.model = number
        var result = try fit(response: response, predictors: active, weight: weight, options: options, sheet: sheet,
                             objectID: objectID, retainTrees: true, elimination: saved, cancellation: cancellation)
        result.report.title = discoveryTitle
        result.report.minitabSourceColumns = [response.id] + ids + (weight.map { [$0.id] } ?? [])
        let rows = table.rows.enumerated().map { index, row in
            [.text(String(index + 1) + (index == number - 1 ? "*" : ""))] + row.dropFirst()
        }
        let comparison = MinitabProjectTable(section: table.section, title: table.title, headers: table.headers, rows: rows)
        result.report.minitabTables = [comparison] + (result.report.minitabTables ?? [])
        if var graph = report.minitabGraphs?.first(where: { $0.title == TreeNetRegression.bottomEliminationTitle }) {
            graph.xy?.referenceX = Double(number)
            graph.xy?.referenceY = result.evaluation.score
            result.report.minitabGraphs = [graph] + (result.report.minitabGraphs ?? [])
        }
        return result
    }
}
