import Foundation

public enum RandomForestClassification {
    public static let title = "Random Forests Classification"

    struct Options {
        var forest = RandomForestRegression.Options()
        var event: Cell?
        var balancesClasses = false
        var weights: [Int: Double] = [:]
        var giniImportance: Bool?
        var curves: Set<CARTClassificationCurve> = [.roc, .gain, .cumulativeLift]
        var confusion = true, misclassification = false
    }

    struct Model: Codable, Equatable, Sendable, TreeClassificationScoring {
        let objectID: Int
        let inputs: [CARTRegression.PredictionInput]
        let classes: [Cell]
        let kind: Column.Kind
        let event: Int
        @BoostingTreeArchive private(set) var trees: [CARTRegression.StoredBoostingTree]
        var predictorReplacements: [Cell]?
        var trainingMissing: [Bool]? = nil
        var fitCount: Int { 0 }

        func validate() throws {
            guard objectID > 0, (2...100).contains(classes.count), classes.indices.contains(event), kind != .dateSerial,
                  Set(classes).count == classes.count, classes.allSatisfy({ $0 != .missing && $0.number?.isFinite != false
                      && (($0.number == nil) == (kind == .text)) }), (1...2048).contains(inputs.count),
                  inputs.allSatisfy({ $0.kind == .numeric || ($0.categorical && $0.kind == .text) }),
                  trainingMissing.map({ $0.count == inputs.count }) != false,
                  predictorReplacements.map({ replacements in
                      replacements.count == inputs.count && zip(replacements, inputs).allSatisfy(Self.accepts)
                  }) != false,
                  (1...3000).contains(trees.count), trees.reduce(0, { $0 + $1.nodeCount }) <= WorkbookReading.maxCells,
                  trees.allSatisfy({ $0.isValid(predictorCount: inputs.count, maximumNodes: 2 * RandomForestRegression.maximumLeaves - 1)
                      && $0.storesClasses(classes.count) }) else { throw WorkbookReading.archiveError }
        }

        private static func accepts(_ cell: Cell, _ input: CARTRegression.PredictionInput) -> Bool {
            cell == .missing || ((input.kind == .text ? cell.number == nil : cell.number?.isFinite == true)
                && (input.levels?.contains(cell) != false))
        }

        func score(_ columns: [[Cell]], cancellation: () throws -> Void) throws -> [TreeNetClassification.Prediction] {
            let expected = order.map { inputs[$0] }
            guard expected.count == columns.count, let count = columns.first?.count,
                  count <= WorkbookReading.maxCells / (expected.count + classes.count),
                  zip(columns, expected).allSatisfy({ values, input in
                      values.count == count && values.allSatisfy { Self.accepts($0, input) }
                  }) else { throw SigmaError.invalid("Проверьте число, типы и уровни предикторов прогноза Random Forests.") }
            var values = columns
            for (index, predictor) in order.enumerated() {
                try cancellation()
                values[predictor] = RandomForestClassification.replaceMissing(in: columns[index],
                    with: predictorReplacements?[predictor] ?? .missing)
            }
            return try (0..<count).map { row in
                try cancellation()
                var votes = Array(repeating: 0.0, count: classes.count)
                for (index, tree) in trees.enumerated() {
                    if index.isMultiple(of: 64) { try cancellation() }
                    let vote = tree.classificationVote(values, row: row)
                    votes[vote.index] += vote.weight
                }
                let total = votes.reduce(0, +)
                guard total.isFinite, total > 0, let winner = votes.indices.max(by: { votes[$0] < votes[$1] }) else {
                    throw Statistics.rangeError
                }
                return .init(fits: [], probabilities: votes.map { $0 / total }, index: winner)
            }
        }

        func value(_ output: TreeNetClassification.Output, _ fitted: TreeNetClassification.Prediction) -> Cell {
            switch output {
            case .predicted: classes[fitted.index]
            case .probability(let index): .number(fitted.probabilities[index])
            case .odds:
                fitted.probabilities[event] == 1 ? .missing : .number(fitted.probabilities[event] / fitted.probabilities[1 - event])
            case .fit, .sample: .missing
            }
        }
    }

    struct Result {
        var report: AnalysisRun
        let model: Model
        let fitted: [TreeNetClassification.Prediction?]
        let assignment: CARTRegression.Assignment
    }

    private struct PermutationSample {
        let tree: CARTRegression.StoredBoostingTree
        let outside: [Int]
        let random: RandomForestRegression.Randomizer
        let used: Set<Int>
    }

    static func trainingMissing(_ columns: [[Cell]], rows: [Int], cancellation: () throws -> Void) throws -> [Bool] {
        try columns.map { column in
            try cancellation()
            return rows.contains { column[$0] == .missing }
        }
    }

    static func replacement(in column: [Cell], categorical: Bool, training: [Int]) -> Cell {
        if categorical {
            var counts: [Cell: Int] = [:]
            for row in training where column[row] != .missing { counts[column[row], default: 0] += 1 }
            return counts.min {
                $0.value == $1.value ? Cell.levelPrecedes($0.key, $1.key) : $0.value > $1.value
            }?.key ?? .missing
        }
        let observed = training.compactMap { column[$0].number }.sorted()
        guard !observed.isEmpty else { return .missing }
        let lower = observed[(observed.count - 1) / 2], upper = observed[observed.count / 2]
        let median = (lower + upper) / 2
        return .number(median.isFinite ? median : RankTests.midpoint(lower, upper))
    }

    static func replaceMissing(in column: [Cell], with replacement: Cell) -> [Cell] {
        guard replacement != .missing, column.contains(.missing) else { return column }
        return column.map { $0 == .missing ? replacement : $0 }
    }

    private static func prediction(_ votes: ArraySlice<Int>, total: Int) -> TreeNetClassification.Prediction {
        let winner = votes.indices.max { votes[$0] < votes[$1] } ?? votes.startIndex
        return .init(fits: [], probabilities: votes.map { Double($0) / Double(total) }, index: winner - votes.startIndex)
    }

    static func predictorAttempts(_ count: Int, from total: Int, random: inout RandomForestRegression.Randomizer) -> [Int] {
        if count == total { return Array(0..<total) }
        // The engine draws from the entire predictor list on every attempt.
        return (0..<count).map { _ in min(total - 1, Int(random.nextUniform() * Float(total))) }
    }

    static func automaticBootstrap(size: Int, previousTrees: Int, isLast: Bool, outsideCounts: [Int],
                                   random: inout RandomForestRegression.Randomizer,
                                   cancellation: () throws -> Void) throws -> [Int] {
        let rowCount = outsideCounts.count
        var multiplicities = Array(repeating: 0, count: rowCount)
        func draw(excluding excluded: Int = -1) throws -> Int {
            while true {
                let index = Int(random.nextUniform() * Float(rowCount)) % rowCount
                if index != excluded { return index }
                try cancellation()
            }
        }
        if isLast, size == rowCount {
            // The last full-size sample includes rows absent from every previous tree.
            var excluded = 0, eligible = 0, remaining = size
            for row in outsideCounts.indices {
                if row.isMultiple(of: 4096) { try cancellation() }
                if outsideCounts[row] == previousTrees {
                    multiplicities[row] = 1
                    remaining -= 1
                } else {
                    eligible += 1
                    if Double(random.nextUniform()) < 1 / Double(eligible) { excluded = row }
                }
            }
            for step in 0..<remaining {
                if step.isMultiple(of: 4096) { try cancellation() }
                let first = try draw()
                var row = first
                if outsideCounts[row] == 0 || row == excluded {
                    let start = try draw(excluding: first)
                    row = start
                    while outsideCounts[row] == 0 || row == excluded {
                        row = (row + 1) % rowCount
                        if row == start {
                            row = first
                            break
                        }
                    }
                }
                multiplicities[row] += 1
            }
        } else {
            let excluded = try draw()
            for step in 0..<size {
                if step.isMultiple(of: 4096) { try cancellation() }
                var row = try draw()
                if previousTrees > 0, outsideCounts[row] == 0, multiplicities[row] == 0 {
                    row = try draw(excluding: row)
                }
                if row == excluded { row = try draw(excluding: excluded) }
                multiplicities[row] += 1
            }
        }
        if !multiplicities.contains(0) {
            // Preserve an out-of-bag row if the final-tree fallback populated every row.
            var least = 0, second: Int?
            for row in multiplicities.indices.dropFirst() {
                if multiplicities[row] <= multiplicities[least] {
                    second = least
                    least = row
                } else if second.map({ multiplicities[row] < multiplicities[$0] }) ?? true {
                    second = row
                }
            }
            if let second {
                multiplicities[second] += multiplicities[least]
                multiplicities[least] = 0
            }
        }
        return multiplicities
    }

    static func fit(response: Column, predictors: [CARTRegression.Predictor], options: Options, sheet: Worksheet,
                    objectID: Int, retainsTrees: Bool, cancellation: @escaping () throws -> Void) throws -> Result {
        let settings = options.forest
        let invalid = SigmaError.invalid("Проверьте отклик, предикторы, веса и параметры Random Forests Classification.")
        let ids = Set(predictors.map(\.column.id))
        guard response.kind != .dateSerial, (1...2048).contains(predictors.count), ids.count == predictors.count,
              !ids.contains(response.id), predictors.allSatisfy({ predictor in
                  predictor.column.dataRowCount == response.dataRowCount && (predictor.column.kind == .numeric
                      || (predictor.categorical && predictor.column.kind == .text))
              }) else { throw invalid }
        var rows: [Int] = [], labels: [Cell] = []
        for (row, cell) in response.values.enumerated() where cell != .missing && cell != .text("") {
            if row.isMultiple(of: 4096) { try cancellation() }
            guard cell.number?.isFinite != false else { throw invalid }
            rows.append(row)
            labels.append(cell)
        }
        let classes = Set(labels).sorted(by: Cell.levelPrecedes)
        guard (2...100).contains(classes.count), (classes.count == 2 || options.event == nil),
              options.event.map(classes.contains) != false, options.weights.keys.allSatisfy({ (1...classes.count).contains($0) }),
              rows.count <= WorkbookReading.maxCells / (predictors.count + 3 * classes.count) else { throw invalid }
        let event = options.event.flatMap { classes.firstIndex(of: $0) } ?? classes.count - 1
        let indices = Dictionary(uniqueKeysWithValues: classes.enumerated().map { ($1, $0) })
        let actual = labels.compactMap { indices[$0] }
        var growth = settings.tree
        let assignment = try CARTRegression.boostingValidation(rows: rows, responses: actual.map(Double.init), options: growth,
                                                               rowCount: sheet.rowCount, cancellation: cancellation)
        let training = assignment.train, testing = assignment.holdout ? assignment.groups[0] : []
        let trainingCounts = classCounts(training, actual: actual, count: classes.count)
        guard trainingCounts.allSatisfy({ $0 > 0 }) else {
            throw SigmaError.invalid("В обучающей выборке должны быть представлены все классы отклика.")
        }
        let largestClass = Double(trainingCounts.max() ?? 1)
        let classWeights = trainingCounts.enumerated().map { index, count in
            options.balancesClasses ? largestClass / Double(count) : options.weights[index + 1] ?? 1
        }
        let weightScale = classWeights.max() ?? 1
        let weights = actual.map { max(classWeights[$0] / weightScale, .leastNonzeroMagnitude) }
        let sampleSize = min(settings.sampleSize ?? training.count, training.count)
        growth.minimumParent = min(sampleSize, settings.minimumParent ?? (sampleSize <= 2000 ? 2 : 5))
        // Probability mode uses Gini for both splitting and stored node impurity, needed for importance.
        growth.classificationCriterion = .probability
        let rawValues = predictors.map { predictor in rows.map { predictor.column.values[$0] } }
        guard rawValues.allSatisfy({ $0.allSatisfy { $0.number?.isFinite != false } }) else { throw invalid }
        let inputs = zip(predictors, rawValues).map { predictor, column in
            CARTRegression.PredictionInput(name: predictor.column.name, kind: predictor.column.kind, categorical: predictor.categorical,
                                           levels: predictor.categorical ? Set(training.map { column[$0] }.filter { $0 != .missing }) : nil)
        }
        let replacements = try zip(rawValues, inputs).map { column, input in
            try cancellation()
            return replacement(in: column, categorical: input.categorical, training: training)
        }
        let values = zip(rawValues, replacements).map { replaceMissing(in: $0, with: $1) }
        let numericRanks = try CARTRegression.classificationForestRanks(values, predictors: predictors, training: training,
                                                                        cancellation: cancellation)
        let missingPenalties = try CARTRegression.forestMissingPenalties(
            rawValues, training: training, exponent: growth.missingValuePenalty, cancellation: cancellation)
        let levels = inputs.map { $0.levels?.sorted(by: Cell.levelPrecedes) ?? [] }
        let splitCount = switch settings.predictorPercentage {
        case -1: TreeNetRegression.splitPredictorCount(predictors.count, percent: 0)
        case 0: predictors.count
        default: TreeNetRegression.splitPredictorCount(predictors.count, percent: settings.predictorPercentage)
        }
        var random = RandomForestRegression.Randomizer(seed: settings.seed)
        // Desktop RCFOREST advances both streams before drawing the first bootstrap sample.
        random.advance(344)
        var permutationRandom = random
        let nextPredictor: (() -> Int)? = splitCount == predictors.count ? nil : {
            random.index(predictors.count)
        }
        let search = CARTRegression.ForestClassificationSearch(attempts: splitCount, nextPredictor: nextPredictor,
                                                               nextUniform: { random.nextUniform() })
        let needsImportance = settings.importancePercent != nil || settings.summary
        let gini = options.giniImportance ?? (rows.count > 5000)
        var importance = Array(repeating: 0.0, count: predictors.count)
        var trees: [CARTRegression.StoredBoostingTree] = [], permutations: [PermutationSample] = []
        let width = classes.count
        var votes = Array(repeating: 0, count: rows.count * width), oob = votes
        var oobCounts = Array(repeating: 0, count: rows.count)
        var oobCurve: [MinitabProjectGraph.ResidualScatter.Point] = [], testCurve = oobCurve
        var nodeBudget = WorkbookReading.maxCells, permutationBudget = WorkbookReading.maxCells
        for step in 1...settings.trees {
            try cancellation()
            let multiplicities = try automaticBootstrap(size: sampleSize, previousTrees: step - 1, isLast: step == settings.trees,
                outsideCounts: training.map { oobCounts[$0] }, random: &random, cancellation: cancellation)
            var sample: [Int] = [], outside: [Int] = [], sampleWeights = weights
            for (row, count) in zip(training, multiplicities) {
                if count > 0 {
                    // Bootstrap multiplicity adds weight, while node size counts distinct source rows.
                    sample.append(row)
                    sampleWeights[row] *= Double(count)
                } else {
                    outside.append(row)
                }
            }
            let tree = try CARTRegression.fitForestClassifier(actual, weights: sampleWeights, values: values, predictors: predictors,
                training: sample, levels: levels, classCount: width, options: growth, numericRanks: numericRanks,
                weightScale: weightScale, missingPenalties: missingPenalties,
                search: search, selectPredictors: nil, cancellation: cancellation)
            if retainsTrees || needsImportance && !gini {
                guard tree.nodeCount <= nodeBudget else { throw Statistics.rangeError }
                nodeBudget -= tree.nodeCount
                if retainsTrees { trees.append(tree) }
            }
            for row in rows.indices {
                if row.isMultiple(of: 4096) { try cancellation() }
                votes[row * width + Int(tree.score(values, row: row))] += 1
            }
            for row in outside {
                oob[row * width + Int(tree.score(values, row: row))] += 1
                oobCounts[row] += 1
            }
            if needsImportance, gini {
                tree.addGiniImportance(to: &importance)
            } else if needsImportance, outside.count > 1 {
                let used = tree.splitPredictors
                if !used.isEmpty {
                    guard outside.count <= permutationBudget else { throw Statistics.rangeError }
                    permutationBudget -= outside.count
                    permutations.append(.init(tree: tree, outside: outside, random: permutationRandom, used: used))
                }
                permutationRandom.advance((outside.count - 1) * predictors.count)
            }
            if settings.performance {
                if let error = errorRate(training, actual: actual, votes: oob, width: width, counts: oobCounts, total: step) {
                    oobCurve.append(.init(x: Double(step), y: error))
                }
                if let error = errorRate(testing, actual: actual, votes: votes, width: width, counts: nil, total: step) {
                    testCurve.append(.init(x: Double(step), y: error))
                }
            }
        }
        if !permutations.isEmpty {
            importance = try permutationImportance(permutations, baseline: oob, counts: oobCounts, actual: actual,
                                                    values: values, width: width, cancellation: cancellation)
        }
        if let maximum = importance.max(), maximum > 0 { importance = importance.map { 100 * ($0 / maximum) } }
        let model = Model(objectID: objectID, inputs: inputs, classes: classes, kind: response.kind, event: event, trees: trees,
                          predictorReplacements: replacements,
                          trainingMissing: try trainingMissing(rawValues, rows: training, cancellation: cancellation))
        var fitted = Array<TreeNetClassification.Prediction?>(repeating: nil, count: sheet.rowCount)
        for (index, row) in rows.enumerated() {
            let start = index * width
            fitted[row] = prediction(votes[start..<start + width], total: settings.trees)
        }
        var report = AnalysisRun(title: title, worksheet: sheet.name, worksheetID: sheet.id, worksheetRevision: sheet.dataRevision,
                                 inputs: [response.name] + inputs.map(\.name), parameters: ["Out-of-bag"], metrics: [])
        report.minitabSourceColumns = [response.id] + predictors.map(\.column.id)
        if retainsTrees { report.storedRandomForestClassification = model }
        let oobScores = assessments(training, actual: actual, votes: oob, width: width, counts: oobCounts, total: settings.trees, weights: weights)
        let testScores = assessments(testing, actual: actual, votes: votes, width: width, counts: nil, total: settings.trees, weights: weights)
        let samples = testing.isEmpty ? [("Out-of-bag", oobScores)] : [("Out-of-bag", oobScores), ("Тестовая выборка", testScores)]
        var tables: [MinitabProjectTable] = [], graphs: [MinitabProjectGraph] = []
        if settings.method {
            let method: [[Cell]] = [[.text("Проверка"), .text(samples.map(\.0).joined(separator: " + "))],
                                   [.text("Построено деревьев"), .text(String(settings.trees))],
                                   [.text("Размер подвыборки"), .text(String(sampleSize))],
                                   [.text("Предикторы на разбиение"), .text(String(splitCount))],
                                   [.text("Минимум наблюдений для разбиения"), .text(String(growth.minimumParent))],
                                   [.text("Исходное состояние генератора"), .text(String(settings.seed))]]
            tables.append(.init(section: title, title: "Метод", headers: ["Настройка", "Значение"], rows: method))
        }
        if settings.response {
            let groups = testing.isEmpty ? [("Обучение", training)] : [("Обучение", training), ("Тестовая выборка", testing)]
            let information = groups.flatMap { name, group in
                let counts = classCounts(group, actual: actual, count: width)
                return model.probabilityOrder.map { index in
                    [Cell.text(name), classes[index], .number(Double(counts[index])),
                     .number(100 * Double(counts[index]) / Double(group.count)), .number(classWeights[index])]
                }
            }
            tables.append(.init(section: title, title: "Отклик", headers: ["Выборка", "Класс", "N", "%", "Вес"], rows: information))
        }
        if settings.summary {
            tables.append(summary(samples, model: model, importance: importance))
        }
        for (label, scores) in samples {
            if options.confusion {
                tables.append(confusion(scores, label: label, model: model))
            }
            if options.misclassification {
                let errors = scores.filter { $0.prediction != $0.actual }
                let byClass = Dictionary(grouping: errors, by: \.actual)
                let counts = Dictionary(grouping: scores, by: \.actual)
                let rates = model.probabilityOrder.map { index -> [Cell] in
                    let errors = byClass[index]?.count ?? 0, total = counts[index]?.count ?? 0
                    return [classes[index], .number(Double(errors)), .number(Double(total)),
                            total > 0 ? .number(Double(errors) / Double(total)) : .missing]
                }
                tables.append(.init(section: label, title: "Ошибки классификации", headers: ["Класс", "Ошибки", "N", "Доля"], rows: rates))
            }
        }
        if model.binary {
            let comparison = CARTClassificationDiagnostics.Comparison(
                training: CARTClassificationDiagnostics.buckets(oobScores, event: event),
                validation: testing.isEmpty ? nil : CARTClassificationDiagnostics.buckets(testScores, event: event))
            for curve in CARTClassificationCurve.allCases where options.curves.contains(curve) {
                if let table = try comparison.table(curve, event: classes[event], trainingLabel: "Out-of-bag",
                                                     validationLabel: "Тестовая выборка", crossValidated: false, cancellation: cancellation) {
                    tables.append(table)
                }
            }
        }
        if !oobCurve.isEmpty || !testCurve.isEmpty {
            var graph = MinitabProjectGraph(title: "Доля ошибок по числу деревьев")
            let series: [MinitabProjectGraph.XY.Series] = [("Out-of-bag", oobCurve), ("Тестовая выборка", testCurve)]
                .filter { !$0.1.isEmpty }.map { .init(label: $0.0, points: $0.1) }
            graph.xy = .init(xAxis: "Деревья", yAxis: "Доля ошибок", series: series, connected: true)
            graphs.append(graph)
        }
        if let percent = settings.importancePercent,
           let chart = RandomForestRegression.importanceGraph(importance, predictors: predictors, percent: percent) { graphs.append(chart) }
        report.minitabTables = tables.isEmpty ? nil : tables
        report.minitabGraphs = graphs.isEmpty ? nil : graphs
        return .init(report: report, model: model, fitted: fitted, assignment: assignment)
    }

    private static func classCounts(_ rows: [Int], actual: [Int], count: Int) -> [Int] {
        rows.reduce(into: Array(repeating: 0, count: count)) { $0[actual[$1]] += 1 }
    }

    private static func errorRate(_ rows: [Int], actual: [Int], votes: [Int], width: Int, counts: [Int]?, total: Int) -> Double? {
        var errors = 0, observed = 0
        for row in rows where (counts?[row] ?? total) > 0 {
            let range = row * width..<(row + 1) * width
            let winner = range.max { votes[$0] < votes[$1] } ?? range.lowerBound
            observed += 1
            if winner - range.lowerBound != actual[row] { errors += 1 }
        }
        return observed > 0 ? Double(errors) / Double(observed) : nil
    }

    private static func assessments(_ rows: [Int], actual: [Int], votes: [Int], width: Int, counts: [Int]?, total: Int,
                                    weights: [Double]) -> [CARTClassificationDiagnostics.Assessment] {
        rows.compactMap { row in
            let count = counts?[row] ?? total
            guard count > 0 else { return nil }
            let score = prediction(votes[row * width..<(row + 1) * width], total: count)
            return .init(prediction: score.index, leaf: row, actual: actual[row], weight: weights[row],
                         probabilityLoss: 0, probabilities: score.probabilities)
        }
    }

    private static func summary(_ samples: [(String, [CARTClassificationDiagnostics.Assessment])], model: Model,
                                importance: [Double]) -> MinitabProjectTable {
        var rows: [[Cell]] = [[.text("Доля ошибок")]]
        if model.binary {
            rows += ["Среднее отрицательное логарифмическое правдоподобие", "Площадь под ROC", "95% ДИ площади под ROC (нижняя граница)",
                     "95% ДИ площади под ROC (верхняя граница)", "Lift при 10%"].map { [.text($0)] }
        }
        rows += [[.text("Предикторов")], [.text("Важных предикторов")]]
        for (_, scores) in samples {
            let failures = scores.count { $0.actual != $0.prediction }
            var metrics: [Double?] = [scores.isEmpty ? nil : Double(failures) / Double(scores.count)]
            if model.binary {
                let groups = CARTClassificationDiagnostics.buckets(scores, event: model.event)
                let roc = CARTClassificationDiagnostics.rocStatistics(groups, assessments: scores, event: model.event, aggregateByLeaf: false)
                metrics += [CARTClassificationDiagnostics.averageNegativeLogLikelihood(scores, event: model.event), roc?.area,
                            roc?.interval?.lowerBound, roc?.interval?.upperBound, CARTClassificationDiagnostics.liftAtTenPercent(groups)]
            }
            metrics += [Double(model.inputs.count), Double(importance.filter { $0 > 0 }.count)]
            for index in rows.indices { rows[index].append(metrics[index].map(Cell.number) ?? .missing) }
        }
        return .init(section: title, title: "Сводка модели", headers: ["Показатель"] + samples.map(\.0), rows: rows)
    }

    private static func confusion(_ scores: [CARTClassificationDiagnostics.Assessment], label: String, model: Model) -> MinitabProjectTable {
        let width = model.classes.count, order = model.probabilityOrder
        var counts = Array(repeating: 0, count: width * width)
        for score in scores { counts[score.actual * width + score.prediction] += 1 }
        func cells(_ label: Cell, counts: [Int], correct: Int) -> [Cell] {
            let total = counts.reduce(0, +)
            return [label, .number(Double(total))] + counts.map { .number(Double($0)) }
                + [total > 0 ? .number(100 * Double(correct) / Double(total)) : .missing]
        }
        let rows = order.map { actual in
            cells(.text(model.classes[actual].text), counts: order.map { counts[actual * width + $0] }, correct: counts[actual * width + actual])
        }
        let totals = order.map { predicted in order.reduce(0) { $0 + counts[$1 * width + predicted] } }
        let correct = order.reduce(0) { $0 + counts[$1 * width + $1] }
        let all = cells(.text("Все"), counts: totals, correct: correct)
        return .init(section: label, title: "Матрица ошибок",
                     headers: ["Фактический класс", "N"] + order.map { model.classes[$0].text } + ["% верных"], rows: rows + [all])
    }

    private static func permutationImportance(_ samples: [PermutationSample], baseline: [Int], counts: [Int], actual: [Int],
                                              values: [[Cell]], width: Int, cancellation: () throws -> Void) throws -> [Double] {
        let eligible = counts.indices.filter { counts[$0] > 0 }
        func margin(_ row: Int, _ votes: [Int]) -> Double {
            let start = row * width, trueClass = start + actual[row]
            var other = 0
            for index in start..<start + width where index != trueClass { other = max(other, votes[index]) }
            return Double(votes[trueClass] - other) / Double(counts[row])
        }
        return try values.indices.map { predictor in
            var scores = baseline
            for sample in samples where sample.used.contains(predictor) {
                try cancellation()
                var shuffled = sample.outside, random = sample.random
                random.advance(predictor * (shuffled.count - 1))
                try random.permute(&shuffled, cancellation: cancellation)
                for (index, row) in sample.outside.enumerated() {
                    if index.isMultiple(of: 4096) { try cancellation() }
                    let regular = Int(sample.tree.score(values, row: row))
                    let permuted = Int(sample.tree.score(values, row: row, substitution: (predictor, shuffled[index])))
                    scores[row * width + regular] -= 1
                    scores[row * width + permuted] += 1
                }
            }
            let difference = eligible.reduce(0.0) { $0 + margin($1, baseline) - margin($1, scores) } / Double(eligible.count)
            return difference >= 1e-7 ? difference : 0
        }
    }
}
