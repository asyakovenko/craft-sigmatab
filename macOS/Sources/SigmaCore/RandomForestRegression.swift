import Foundation

public enum RandomForestRegression {
    public static let title = "Random Forests Regression"
    static let maximumLeaves = 4000

    struct Options {
        var tree = CARTRegression.Options(validation: .none, minimumParent: 2, minimumLeaf: 1, maximumLeaves: maximumLeaves,
                                          surrogateCount: 0)
        var trees = 300
        var sampleSize: Int?
        var minimumParent: Int?
        var seed = 12_345
        var predictorPercentage = -1
        var predictorsPerSplit: Int?
        var storedTrees: Int?
        var method = true, response = true, summary = true, performance = true
        var fits = true, residuals = true, percentResiduals = false
        var importancePercent: Double? = 100
        var largestResidualPercent: Double?
    }

    struct Result {
        var report: AnalysisRun
        let fits: [Cell]
        let residuals: [Cell]
        let percentResiduals: [Cell]
        let assignment: CARTRegression.Assignment
    }

    struct Randomizer {
        var seed: Int

        mutating func nextUniform() -> Float {
            // The Random Forests engine uses its own multiplier before rounding the fraction to Float.
            seed = (seed * 16_087) % 2_147_483_647
            return Float(Double(seed) / 2_147_483_647)
        }

        mutating func index(_ count: Int) -> Int {
            min(count - 1, Int(nextUniform() * Float(count)))
        }

        mutating func advance(_ draws: Int) {
            var remaining = draws, factor = 16_087
            while remaining > 0 {
                if !remaining.isMultiple(of: 2) { seed = (seed * factor) % 2_147_483_647 }
                factor = (factor * factor) % 2_147_483_647
                remaining /= 2
            }
        }

        mutating func regressionPredictors(count: Int, limit: Int, repeatable: Set<Int>, unavailable: Set<Int> = [],
                                           hasVariation: (Int) throws -> Bool) rethrows -> [Int] {
            var tried = Set<Int>()
            var result: [Int] = []
            var candidates = 0
            while candidates < count, result.count < limit {
                // The candidate draw uses the original predictor count, including previously drawn entries.
                let predictor = min(count - 1, Int(Double(nextUniform()) * Double(count)))
                // An all-missing predictor consumes a draw before duplicate checking in the native loop.
                if unavailable.contains(predictor) {
                    candidates += 1
                    continue
                }
                guard repeatable.contains(predictor) || tried.insert(predictor).inserted else { continue }
                candidates += 1
                if try hasVariation(predictor) { result.append(predictor) }
            }
            return result
        }

        mutating func permute(_ rows: inout [Int], cancellation: () throws -> Void) throws {
            guard rows.count > 1 else { return }
            // Minitab promotes the float draw before multiplying by the remaining size.
            for end in (1..<rows.count).reversed() {
                if end.isMultiple(of: 4096) { try cancellation() }
                let index = min(end, Int(Double(nextUniform()) * Double(end + 1)))
                rows.swapAt(end, index)
            }
        }
    }

    static func validate(_ model: TreeNetRegression.StoredModel) throws {
        guard model.initial == 0, !model.trees.isEmpty, model.trees.count <= 3000,
              model.rate == 1 / Double(model.trees.count), model.tuning == nil, model.elimination == nil,
              model.partialDependenceTraining == nil else { throw WorkbookReading.archiveError }
        try model.validate(maximumNodesPerTree: 2 * maximumLeaves - 1)
    }

    private static let measureNames = ["R² (%)", "Среднеквадратичная ошибка (RMSE)", "Средний квадрат ошибки (MSE)",
                                       "Среднее абсолютное отклонение (MAD)", "Средняя абсолютная относительная ошибка (MAPE)"]

    private static func measures(_ rows: [Int], observed: [Double], sums: [Double], counts: [Int]) -> [Double?] {
        let eligible = rows.filter { counts[$0] > 0 }
        guard !eligible.isEmpty else { return Array(repeating: nil, count: measureNames.count) }
        let mean = eligible.reduce(0.0) { $0 + observed[$1] } / Double(eligible.count)
        var total = 0.0, square = 0.0, absolute = 0.0, relative = 0.0
        var nonzero = 0
        for row in eligible {
            let difference = observed[row] - mean
            total += difference * difference
            let error = abs(observed[row] - sums[row] / Double(counts[row]))
            square += error * error
            absolute += error
            if observed[row] != 0 {
                relative += error / abs(observed[row])
                nonzero += 1
            }
        }
        let count = Double(eligible.count), mse = square / count
        return [total > 0 ? 100 * (1 - square / total) : nil, sqrt(mse), mse, absolute / count,
                nonzero > 0 ? relative / Double(nonzero) : nil]
    }

    static func fit(response: Column, predictors: [CARTRegression.Predictor], options: Options, sheet: Worksheet,
                    objectID: Int, cancellation: @escaping () throws -> Void) throws -> Result {
        let invalid = SigmaError.invalid("Проверьте отклик, предикторы и параметры Random Forests Regression.")
        let ids = Set(predictors.map(\.column.id))
        guard response.kind == .numeric, (1...2048).contains(predictors.count), ids.count == predictors.count,
              !ids.contains(response.id), predictors.allSatisfy({ predictor in
                  predictor.column.dataRowCount == response.dataRowCount && (predictor.column.kind == .numeric
                      || (predictor.categorical && predictor.column.kind == .text))
              }), (3...3000).contains(options.trees), (1..<2_147_483_647).contains(options.seed),
              (-1...100).contains(options.predictorPercentage), options.sampleSize.map({ $0 >= 5 }) != false,
              options.storedTrees.map({ (1...3000).contains($0) }) != false else { throw invalid }
        var rows: [Int] = [], observed: [Double] = []
        for (row, cell) in response.values.enumerated() where cell != .missing {
            if row.isMultiple(of: 4096) { try cancellation() }
            guard let value = cell.number, value.isFinite else { throw invalid }
            rows.append(row)
            observed.append(value)
        }
        guard rows.count >= 2, Set(observed).count > 1, rows.count <= WorkbookReading.maxCells / predictors.count else { throw invalid }
        var growth = options.tree
        let assignment = try CARTRegression.boostingValidation(rows: rows, responses: observed, options: growth,
                                                               rowCount: sheet.rowCount, cancellation: cancellation)
        let training = assignment.train
        let testing = assignment.holdout ? assignment.groups[0] : []
        guard training.count >= 2 else { throw invalid }
        let sampleSize = min(options.sampleSize ?? training.count, training.count)
        growth.minimumParent = min(sampleSize, options.minimumParent ?? (sampleSize <= 2000 ? 2 : 5))
        let rawValues = predictors.map { predictor in rows.map { predictor.column.values[$0] } }
        guard rawValues.allSatisfy({ $0.allSatisfy { $0.number?.isFinite != false } }) else { throw invalid }
        let inputs = zip(predictors, rawValues).map { predictor, column in
            CARTRegression.PredictionInput(name: predictor.column.name, kind: predictor.column.kind, categorical: predictor.categorical,
                                           levels: predictor.categorical ? Set(training.map { column[$0] }.filter { $0 != .missing }) : nil)
        }
        let replacements = try zip(rawValues, inputs).map { column, input in
            try cancellation()
            return RandomForestClassification.replacement(in: column, categorical: input.categorical, training: training)
        }
        let values = zip(rawValues, replacements).map { RandomForestClassification.replaceMissing(in: $0, with: $1) }
        let missingPenalties = try CARTRegression.forestMissingPenalties(
            rawValues, training: training, exponent: growth.missingValuePenalty, cancellation: cancellation)
        let categoryCounts = inputs.map { $0.levels?.count ?? 0 }
        let defaultSplitCount = switch options.predictorPercentage {
        case -1: TreeNetRegression.splitPredictorCount(predictors.count, percent: 0)
        case 0: predictors.count
        default: TreeNetRegression.splitPredictorCount(predictors.count, percent: options.predictorPercentage)
        }
        let splitCount = options.predictorsPerSplit ?? defaultSplitCount
        var random = Randomizer(seed: options.seed)
        // The desktop regression entry point advances both the bootstrap and importance streams.
        random.advance(717)
        var importanceRandom = random
        // The native count includes code zero, so its repeatable type 2 describes one real level.
        let repeatable = Set(predictors.indices.filter { categoryCounts[$0] == 1 })
        let unavailable = Set(predictors.indices.filter { replacements[$0] == .missing })
        let selectPredictors: (([Int]) throws -> [Int])? = splitCount == predictors.count ? nil : { node in
            try random.regressionPredictors(count: predictors.count, limit: splitCount, repeatable: repeatable,
                                             unavailable: unavailable) { predictor in
                try cancellation()
                let column = values[predictor]
                var minimum = Double.infinity
                var maximum = -Double.infinity
                if predictors[predictor].categorical {
                    for (level, rows) in Dictionary(grouping: node, by: { column[$0] }) where level != .missing {
                        let mean = rows.reduce(0.0) { $0 + observed[$1] } / Double(rows.count)
                        minimum = min(minimum, mean)
                        maximum = max(maximum, mean)
                    }
                } else {
                    for row in node {
                        guard let number = column[row].number else { continue }
                        minimum = min(minimum, number)
                        maximum = max(maximum, number)
                    }
                }
                guard minimum < maximum else { return false }
                return (maximum - minimum) / (abs(maximum) + abs(minimum)) >= 1e-6
            }
        }
        var trees: [CARTRegression.StoredBoostingTree] = []
        let storedCount = min(options.storedTrees ?? 0, options.trees)
        var all = Array(repeating: 0.0, count: rows.count), oob = all
        var oobCounts = Array(repeating: 0, count: rows.count), counts = oobCounts
        var treeFits = all
        var importanceDeltas = options.importancePercent != nil || options.summary
            ? Array(repeating: all, count: predictors.count) : []
        var scores: [MinitabProjectGraph.ResidualScatter.Point] = [], testScores = scores
        var nodeBudget = WorkbookReading.maxCells
        for step in 1...options.trees {
            try cancellation()
            var sample: [Int] = [], selected = Array(repeating: false, count: training.count)
            for draw in 0..<sampleSize {
                if draw.isMultiple(of: 4096) { try cancellation() }
                let index = random.index(training.count)
                sample.append(training[index])
                selected[index] = true
            }
            let tree = try CARTRegression.fitForestTree(observed, values: values, predictors: predictors, training: sample,
                                                        categoryLevelCounts: categoryCounts, options: growth,
                                                        selectPredictors: selectPredictors, missingPenalties: missingPenalties,
                                                        cancellation: cancellation)
            if step <= storedCount {
                guard tree.nodeCount <= nodeBudget else { throw Statistics.rangeError }
                nodeBudget -= tree.nodeCount
                trees.append(tree)
            }
            for row in rows.indices {
                if row.isMultiple(of: 4096) { try cancellation() }
                let fitted = tree.score(values, row: row)
                treeFits[row] = fitted
                all[row] += fitted
                counts[row] += 1
            }
            let outside = training.indices.filter { !selected[$0] }.map { training[$0] }
            for row in outside {
                oob[row] += treeFits[row]
                oobCounts[row] += 1
            }
            if !importanceDeltas.isEmpty, outside.count > 1 {
                let used = tree.splitPredictors
                for predictor in predictors.indices {
                    try cancellation()
                    var shuffled = outside
                    try importanceRandom.permute(&shuffled, cancellation: cancellation)
                    guard used.contains(predictor) else { continue }
                    for (index, row) in outside.enumerated() {
                        if index.isMultiple(of: 4096) { try cancellation() }
                        let permuted = tree.score(values, row: row, substitution: (predictor, shuffled[index]))
                        importanceDeltas[predictor][row] += permuted - treeFits[row]
                    }
                }
            }
            if options.performance {
                if let r2 = measures(training, observed: observed, sums: oob, counts: oobCounts)[0] {
                    scores.append(.init(x: Double(step), y: r2))
                }
                if let r2 = measures(testing, observed: observed, sums: all, counts: counts)[0] {
                    testScores.append(.init(x: Double(step), y: r2))
                }
            }
        }
        guard all.allSatisfy(\.isFinite), oob.allSatisfy(\.isFinite) else { throw Statistics.rangeError }
        var fits = Array(repeating: Cell.missing, count: sheet.rowCount), residuals = fits, percents = fits
        for (index, row) in rows.enumerated() {
            let fit = all[index] / Double(options.trees), residual = observed[index] - fit
            fits[row] = .number(fit)
            residuals[row] = .number(residual)
            if observed[index] != 0 { percents[row] = .number(100 * residual / observed[index]) }
        }
        var report = AnalysisRun(title: title, worksheet: sheet.name, worksheetID: sheet.id, worksheetRevision: sheet.dataRevision,
                                 inputs: [response.name] + inputs.map(\.name), parameters: ["Out-of-bag"], metrics: [])
        report.minitabSourceColumns = [response.id] + predictors.map(\.column.id)
        if !trees.isEmpty {
            let missing = try RandomForestClassification.trainingMissing(rawValues, rows: training, cancellation: cancellation)
            report.storedRandomForestRegression = .init(objectID: objectID, inputs: inputs, initial: 0,
                                                        rate: 1 / Double(trees.count), trees: trees,
                                                        predictorReplacements: replacements, trainingMissing: missing)
        }
        var tables: [MinitabProjectTable] = []
        if options.method {
            let info = [("Проверка", testing.isEmpty ? "Out-of-bag" : "Out-of-bag и тестовая выборка"),
                        ("Построено деревьев", String(options.trees)), ("Размер подвыборки", String(sampleSize)),
                        ("Предикторы на разбиение", String(splitCount)), ("Минимум наблюдений для разбиения", String(growth.minimumParent)),
                        ("Исходное состояние генератора", String(options.seed))]
            var method: [[Cell]] = info.map { [.text($0), .text($1)] }
            if growth.missingValuePenalty > 0 {
                method.append([.text("Штраф за пропуски"), .number(growth.missingValuePenalty)])
            }
            if growth.categoryPenalty > 0 {
                method.append([.text("Штраф за число категорий"), .number(growth.categoryPenalty)])
            }
            tables.append(.init(section: title, title: "Метод", headers: ["Настройка", "Значение"], rows: method))
        }
        if options.response {
            let sets = testing.isEmpty ? [("Обучение", training)] : [("Обучение", training), ("Тестовая выборка", testing)]
            let stats: [[Cell]] = try sets.map { name, group in
                let summary = try Statistics.describe(group.map { observed[$0] })
                return [.text(name), .number(Double(group.count)), .number(summary.mean), .number(summary.min), .number(summary.max)]
            }
            tables.append(.init(section: title, title: "Отклик", headers: ["Выборка", "N", "Среднее", "Минимум", "Максимум"], rows: stats))
        }
        let oobMetrics = measures(training, observed: observed, sums: oob, counts: oobCounts)
        let outside = training.filter { oobCounts[$0] > 0 }
        let importance = try relativeImportance(importanceDeltas, observed: observed, sums: oob, counts: oobCounts,
                                                rows: outside, baseline: oobMetrics[2], cancellation: cancellation)
        if options.summary {
            let testMetrics = measures(testing, observed: observed, sums: all, counts: counts)
            var headers = ["Показатель", "Out-of-bag"]
            if !testing.isEmpty { headers.append("Тестовая выборка") }
            let summary = measureNames.indices.map { index in
                var values: [Cell] = [.text(measureNames[index]), oobMetrics[index].map(Cell.number) ?? .missing]
                if !testing.isEmpty { values.append(testMetrics[index].map(Cell.number) ?? .missing) }
                return values
            }
            var details: [[Cell]] = [[.text("Предикторов"), .number(Double(predictors.count))],
                                     [.text("Важных предикторов"), .number(Double(importance.filter { $0 > 0 }.count))]]
            if !testing.isEmpty { details = details.map { $0 + [.missing] } }
            tables.append(.init(section: title, title: "Сводка модели", headers: headers, rows: summary + details))
        }
        var graphs: [MinitabProjectGraph] = []
        if !scores.isEmpty || !testScores.isEmpty {
            let series: [MinitabProjectGraph.XY.Series] = [("Out-of-bag", scores), ("Тестовая выборка", testScores)]
                .filter { !$0.1.isEmpty }.map { .init(label: $0.0, points: $0.1) }
            var graph = MinitabProjectGraph(title: "R² по числу деревьев")
            graph.xy = .init(xAxis: "Деревья", yAxis: "R² (%)", series: series, connected: true)
            graphs.append(graph)
        }
        if let percent = options.importancePercent,
           let chart = importanceGraph(importance, predictors: predictors, percent: percent) { graphs.append(chart) }
        if options.fits || options.residuals || options.largestResidualPercent != nil {
            let samples = [evaluationSeries("Out-of-bag", rows: outside, observed: observed, sums: oob, counts: oobCounts),
                           evaluationSeries("Тестовая выборка", rows: testing, observed: observed, sums: all, counts: counts)]
                .filter { !$0.points.isEmpty }
            if !samples.isEmpty {
                if options.fits { graphs.append(fitsGraph(samples)) }
                if options.residuals, let box = residualGraph(samples, percent: options.percentResiduals) { graphs.append(box) }
                if let percent = options.largestResidualPercent {
                    tables.append(try percentErrorTable(samples, percent: percent, cancellation: cancellation))
                }
            }
        }
        guard graphs.allSatisfy(\.isValid) else { throw Statistics.rangeError }
        if !graphs.isEmpty { report.minitabGraphs = graphs }
        if !tables.isEmpty { report.minitabTables = tables }
        return .init(report: report, fits: fits, residuals: residuals, percentResiduals: percents, assignment: assignment)
    }

    private static func relativeImportance(_ changes: [[Double]], observed: [Double], sums: [Double], counts: [Int],
                                           rows: [Int], baseline: Double?, cancellation: () throws -> Void) throws -> [Double] {
        guard let baseline, baseline > 0, baseline.isFinite else { return Array(repeating: 0, count: changes.count) }
        let increases = try changes.map { deltas in
            var squaredError = 0.0
            for (index, row) in rows.enumerated() {
                if index.isMultiple(of: 4096) { try cancellation() }
                let residual = observed[row] - (sums[row] + deltas[row]) / Double(counts[row])
                squaredError += residual * residual
            }
            let increase = squaredError / Double(rows.count) / baseline - 1
            guard increase.isFinite else { throw Statistics.rangeError }
            // The native regression report cuts off relative increases before normalizing the chart.
            return increase >= 1e-5 ? increase : 0
        }
        guard let maximum = increases.max(), maximum > 0 else { return increases }
        return increases.map { 100 * ($0 / maximum) }
    }

    static func importanceGraph(_ importance: [Double], predictors: [CARTRegression.Predictor],
                                        percent: Double) -> MinitabProjectGraph? {
        let ordered = importance.indices.sorted { importance[$0] == importance[$1] ? $0 < $1 : importance[$0] > importance[$1] }
        let positive = ordered.filter { importance[$0] > 0 }
        let shown = percent == 0 ? ordered : Array(positive.prefix(Int(ceil(Double(positive.count) * percent / 100))))
        guard !shown.isEmpty else { return nil }
        let names = Dictionary(grouping: predictors, by: \.column.name)
        let labels = shown.map { index in
            let column = predictors[index].column
            return (names[column.name]?.count ?? 0) > 1 ? "\(column.name) [\(column.id)]" : column.name
        }
        let bars = MinitabProjectGraph.Bars(categories: labels, labels: ["Важность"], values: [shown.map { importance[$0] }],
                                             categoryAxis: "Предиктор", valueAxis: "Относительная важность (%)",
                                             stacked: false, horizontal: true)
        return .init(title: "Относительная важность предикторов", bars: bars)
    }

    private static func evaluationSeries(_ label: String, rows: [Int], observed: [Double], sums: [Double],
                                         counts: [Int]) -> MinitabProjectGraph.XY.Series {
        .init(label: label, points: rows.map { .init(x: observed[$0], y: sums[$0] / Double(counts[$0])) })
    }

    private static func fitsGraph(_ samples: [MinitabProjectGraph.XY.Series]) -> MinitabProjectGraph {
        var graph = MinitabProjectGraph(title: "Прогноз и фактический отклик")
        graph.xy = .init(xAxis: "Фактический отклик", yAxis: "Прогноз", series: samples, connected: false, equalityLine: true)
        return graph
    }

    static func residualGraph(_ samples: [MinitabProjectGraph.XY.Series], percent: Bool) -> MinitabProjectGraph? {
        let groups = samples.compactMap { sample -> MinitabProjectGraph.Boxplot.Group? in
            let residuals = sample.points.compactMap { point -> Double? in
                let residual = point.x - point.y
                if !percent { return residual.isFinite ? residual : nil }
                guard point.x != 0 else { return nil }
                let value = 100 * (residual / point.x)
                return value.isFinite ? value : nil
            }
            guard let summary = BoxPlotSummary.fit(residuals, whiskersAtObservations: true) else { return nil }
            return .init(label: sample.label, count: residuals.count, summary: summary, observations: residuals)
        }
        guard !groups.isEmpty else { return nil }
        let title = percent ? "Процентные остатки" : "Остатки"
        var graph = MinitabProjectGraph(title: title)
        graph.boxplots = [.init(categoryAxis: "Выборка", valueAxis: title, panels: [.init(label: "", groups: groups)])]
        return graph
    }

    private static func percentErrorTable(_ samples: [MinitabProjectGraph.XY.Series], percent: Double,
                                          cancellation: () throws -> Void) throws -> MinitabProjectTable {
        let levels = ([1.0, 2, 2.5, 3, 4, 5, 7.5, 10, 15, 20] + (3...10).map { Double($0 * 10) }).filter { $0 < percent } + [percent]
        var rows = levels.map { [Cell.number($0)] }
        var headers = ["Крупнейшие остатки (%)"]
        for sample in samples {
            try cancellation()
            headers += ["N", "% MSE", "% MAD", "% MAPE"].map { samples.count > 1 ? "\(sample.label) · \($0)" : $0 }
            let ordered = sample.points.enumerated().sorted { lhs, rhs in
                let a = abs(lhs.element.x - lhs.element.y), b = abs(rhs.element.x - rhs.element.y)
                return a == b ? lhs.offset < rhs.offset : a > b
            }
            var sums = [(squared: 0.0, absolute: 0.0, relative: 0.0)]
            for (index, entry) in ordered.enumerated() {
                if index.isMultiple(of: 4096) { try cancellation() }
                let point = entry.element
                let error = abs(point.x - point.y)
                let previous = sums[index]
                sums.append((previous.squared + error * error, previous.absolute + error,
                             previous.relative + (point.x == 0 ? 0 : error / abs(point.x))))
            }
            let n = ordered.count, total = sums[n]
            guard total.squared.isFinite, total.absolute.isFinite, total.relative.isFinite else { throw Statistics.rangeError }
            func ratio(_ part: Double, _ whole: Double) -> Cell { whole > 0 ? .number(100 * (part / whole)) : .missing }
            for (index, level) in levels.enumerated() {
                let count = min(n, Int(ceil(level * Double(n) / 100)))
                let part = sums[count]
                rows[index] += [.number(Double(count)), ratio(part.squared, total.squared), ratio(part.absolute, total.absolute),
                                ratio(part.relative, total.relative)]
            }
        }
        return .init(section: title, title: "Доля ошибки от крупнейших остатков", headers: headers, rows: rows)
    }

}
