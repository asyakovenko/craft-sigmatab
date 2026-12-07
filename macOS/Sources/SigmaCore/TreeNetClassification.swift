import Foundation

protocol TreeClassificationScoring {
    var inputs: [CARTRegression.PredictionInput] { get }
    var classes: [Cell] { get }
    var kind: Column.Kind { get }
    var event: Int { get }
    var fitCount: Int { get }
    func score(_ columns: [[Cell]], cancellation: () throws -> Void) throws -> [TreeNetClassification.Prediction]
    func value(_ output: TreeNetClassification.Output, _ fitted: TreeNetClassification.Prediction) -> Cell
}

extension TreeClassificationScoring {
    var binary: Bool { classes.count == 2 }
    var order: [Int] { inputs.indices.filter { !inputs[$0].categorical } + inputs.indices.filter { inputs[$0].categorical } }
    var probabilityOrder: [Int] { binary ? [event, 1 - event] : Array(classes.indices) }
}

public enum TreeNetClassification {
    public static let title = "TreeNet Classification"
    public static let discoveryTitle = "Отбор предикторов TreeNet Classification"

    enum Criterion: Codable, Sendable {
        case roc, likelihood, misclassification

        var title: String {
            switch self {
            case .roc: "Площадь под ROC"
            case .likelihood: "Среднее отрицательное логарифмическое правдоподобие"
            case .misclassification: "Доля ошибок"
            }
        }

        func ranked(_ value: Double) -> Double { self == .roc ? -value : value }
    }
    enum Output: Hashable { case predicted, probability(Int), fit(Int), odds, sample }

    struct Options {
        var growth = TreeNetRegression.Options()
        var event: Cell?
        var criterion: Criterion?
        var threshold = 0.5
        var balancesClasses = false
        var classWeights: [Int: Double] = [:]
        var stratifiedFractions: [Double] = []
        var curves: Set<CARTClassificationCurve> = [.roc, .gain, .cumulativeLift]
        var method = true, responseInformation = true, summary = true, confusion = true, performance = true, importance = true
        var discovery = false
    }

    final class Model: Codable, Equatable, Sendable, TreeClassificationScoring {
        let objectID: Int
        let inputs: [CARTRegression.PredictionInput]
        let classes: [Cell]
        let kind: Column.Kind
        let event: Int
        let threshold: Double
        let rate: Double
        let initial: [Double]
        let trees: [[CARTRegression.StoredBoostingTree]]
        let elimination: TreeNetRegression.StoredElimination?
        let tuning: TreeNetRegression.StoredTuning?
        let partialDependenceTraining: TreeNetRegression.PartialDependenceTraining?

        var fitCount: Int { initial.count }

        init(objectID: Int, inputs: [CARTRegression.PredictionInput], classes: [Cell], kind: Column.Kind, event: Int,
             threshold: Double, rate: Double, initial: [Double], trees: [[CARTRegression.StoredBoostingTree]],
             elimination: TreeNetRegression.StoredElimination? = nil,
             tuning: TreeNetRegression.StoredTuning? = nil,
             partialDependenceTraining: TreeNetRegression.PartialDependenceTraining? = nil) {
            self.objectID = objectID
            self.inputs = inputs
            self.classes = classes
            self.kind = kind
            self.event = event
            self.threshold = threshold
            self.rate = rate
            self.initial = initial
            self.trees = trees
            self.elimination = elimination
            self.tuning = tuning
            self.partialDependenceTraining = partialDependenceTraining
        }

        var dependenceSeries: [(model: TreeNetRegression.StoredModel, classLabel: String?)] {
            guard let partialDependenceTraining else { return [] }
            return initial.indices.map { index in
                (.init(objectID: objectID, inputs: inputs, initial: initial[index], rate: rate,
                       trees: trees.map { $0[index] }, partialDependenceTraining: partialDependenceTraining),
                 binary ? nil : classes[index].text)
            }
        }

        static func == (a: Model, b: Model) -> Bool {
            a.objectID == b.objectID && a.inputs == b.inputs && a.classes == b.classes && a.kind == b.kind
                && a.event == b.event && a.threshold == b.threshold && a.rate == b.rate && a.initial == b.initial
                && a.trees == b.trees && a.elimination == b.elimination
                && a.tuning == b.tuning && a.partialDependenceTraining == b.partialDependenceTraining
        }

        func validate() throws {
            guard objectID > 0, (2...100).contains(classes.count), Set(classes).count == classes.count,
                  kind != .dateSerial, classes.allSatisfy({ $0 != .missing && $0.number?.isFinite != false
                      && (($0.number == nil) == (kind == .text)) }), classes.indices.contains(event), (0...1).contains(threshold),
                  (0.0001...1).contains(rate), (1...2048).contains(inputs.count),
                  inputs.allSatisfy({ $0.kind == .numeric || ($0.categorical && $0.kind == .text) }),
                  initial.count == (binary ? 1 : classes.count), initial.allSatisfy(\.isFinite),
                  partialDependenceTraining.map({ $0.isValid(predictorCount: inputs.count)
                      && trees.allSatisfy { $0.allSatisfy(\.supportsPartialDependence) } }) != false,
                  elimination?.isValid != false, tuning?.isValid != false, (1...5000).contains(trees.count), trees.allSatisfy({ group in
                      group.count == initial.count && group.allSatisfy { $0.isValid(predictorCount: inputs.count) }
                  }) else { throw SigmaError.invalid("Повреждена модель классификации TreeNet.") }
        }

        func prediction(_ fits: [Double]) -> Prediction {
            TreeNetClassification.prediction(fits, event: event, threshold: threshold)
        }

        func score(_ columns: [[Cell]], cancellation: () throws -> Void) throws -> [Prediction] {
            let expected = order.map { inputs[$0] }
            guard columns.count == expected.count, let count = columns.first?.count,
                  columns.allSatisfy({ $0.count == count }), count <= WorkbookReading.maxCells / (expected.count + classes.count),
                  zip(columns, expected).allSatisfy({ values, input in
                      values.allSatisfy { cell in
                          cell == .missing || (input.kind == .text ? cell.number == nil : cell.number?.isFinite == true)
                      }
                  }) else { throw SigmaError.invalid("Проверьте типы и число предикторов модели TreeNet.") }
            var values = columns
            for (index, predictor) in order.enumerated() { values[predictor] = columns[index] }
            return try (0..<count).map { row in
                try cancellation()
                var fitted = initial
                for (step, group) in trees.enumerated() {
                    if step.isMultiple(of: 64) { try cancellation() }
                    for index in fitted.indices { fitted[index] += rate * group[index].score(values, row: row) }
                }
                return prediction(fitted)
            }
        }

        func value(_ output: Output, _ fitted: Prediction) -> Cell {
            switch output {
            case .predicted: classes[fitted.index]
            case .probability(let index): .number(fitted.probabilities[index])
            case .fit(let index): .number(fitted.fits[index])
            case .odds: .number(exp(min(2 * fitted.fits[0], 709)))
            case .sample: .missing
            }
        }
    }

    static func dependenceAxis(_ centered: Bool, binary: Bool) -> String {
        let label = binary ? "½ логарифма шансов события" : "Прогноз класса"
        return centered ? "\(label) (центрировано)" : label
    }

    struct Prediction {
        let fits: [Double]
        let probabilities: [Double]
        let index: Int
    }

    struct Result {
        var report: AnalysisRun
        let model: Model
        let fitted: [Prediction?]
        let assignment: CARTRegression.Assignment
        let evaluation: Evaluation
    }

    struct Evaluation {
        let criterion: Criterion
        let treeCount: Int
        let importance: [Double]
        let trainingMeasures: Measures
        let validationMeasures: Measures?

        var training: Double? { trainingMeasures.value(for: criterion) }
        var validation: Double? { validationMeasures?.value(for: criterion) }
        var score: Double? { validation ?? training }
    }

    private struct Surface {
        let training: [Int]
        let testing: [Int]
        let excluded: Set<Int>
        var initial: [Double] = []
        var fitted: [[Double]] = []
        var importance: [Double]
        var random: TreeNetRegression.Subsampling
    }

    struct Measures {
        var loss: Double
        var error: Double
        var area: Double?

        func value(for criterion: Criterion) -> Double? {
            switch criterion {
            case .roc: area
            case .likelihood: loss
            case .misclassification: error
            }
        }
    }

    private static func prediction(_ fits: [Double], event: Int, threshold: Double) -> Prediction {
        if fits.count == 1 {
            let logOdds = 2 * fits[0]
            let tail = exp(-abs(logOdds))
            let upper = 1 / (1 + tail), lower = tail / (1 + tail)
            let probability = logOdds >= 0 ? upper : lower
            let other = logOdds >= 0 ? lower : upper
            let probabilities = event == 0 ? [probability, other] : [other, probability]
            return .init(fits: fits, probabilities: probabilities, index: probability > threshold ? event : 1 - event)
        }
        let largest = fits.indices.max(by: { fits[$0] < fits[$1] }) ?? 0
        let masses = fits.map { exp($0 - fits[largest]) }
        let sum = masses.reduce(0, +)
        return .init(fits: fits, probabilities: masses.map { $0 / sum }, index: largest)
    }

    static func fit(response: Column, predictors: [CARTRegression.Predictor], weight: Column?, options: Options,
                    sheet: Worksheet, objectID: Int, retainTrees: Bool, elimination: TreeNetRegression.StoredElimination? = nil,
                    tuning: TreeNetRegression.StoredTuning? = nil, cancellation: @escaping () throws -> Void) throws -> Result {
        let invalid = SigmaError.invalid("Проверьте отклик, предикторы, веса и параметры классификации TreeNet.")
        let settings = options.growth
        var growth = settings.tree
        let ids = Set(predictors.map(\.column.id))
        guard response.kind != .dateSerial, !ids.isEmpty, ids.count == predictors.count, !ids.contains(response.id),
              predictors.allSatisfy({ $0.categorical ? $0.column.kind != .dateSerial : $0.column.kind == .numeric }),
              weight.map({ $0.kind == .numeric && !ids.contains($0.id) && $0.id != response.id }) != false,
              (1...5000).contains(settings.trees), (2...2000).contains(growth.maximumLeaves), (2...1000).contains(growth.maximumDepth),
              growth.minimumLeaf >= 3, settings.fraction > 0, settings.fraction <= 1, (0...1).contains(options.threshold),
              settings.learningRate.map({ (0.0001...1).contains($0) }) != false,
              (1..<2_147_483_647).contains(settings.boostingSeed), (0...100).contains(settings.predictorPercentage)
        else { throw invalid }
        var rows: [Int] = [], labels: [Cell] = [], weights: [Double] = []
        for row in response.values.indices where response.values[row] != .missing {
            if row.isMultiple(of: 4096) { try cancellation() }
            let label = response.values[row]
            if label == .text("") { continue }
            let rawWeight: Double? = weight.map { $0.values.indices.contains(row) ? $0.values[row].number : nil } ?? 1
            guard let rawWeight else { continue }
            guard rawWeight.isFinite, rawWeight >= 0, label.number?.isFinite != false else { throw invalid }
            if rawWeight > 0 { rows.append(row); labels.append(label); weights.append(rawWeight) }
        }
        let classes = Set(labels).sorted(by: Cell.levelPrecedes)
        guard (2...100).contains(classes.count), let scale = weights.max() else { throw invalid }
        let binary = classes.count == 2
        let drawsDependence = settings.partialDependenceCount > 0 || settings.pairedDependenceCount > 0
        let event = options.event.flatMap { classes.firstIndex(of: $0) } ?? classes.count - 1
        let criterion = options.criterion ?? (binary ? .roc : .misclassification)
        guard (binary || (options.event == nil && criterion != .roc && options.stratifiedFractions.isEmpty)),
              options.event.map(classes.contains) != false, options.classWeights.keys.allSatisfy({ (1...classes.count).contains($0) }) else { throw invalid }
        let indices = Dictionary(uniqueKeysWithValues: classes.enumerated().map { ($1, $0) })
        let actual = try labels.map { label in
            guard let index = indices[label] else { throw invalid }
            return index
        }
        let allRows = Array(rows.indices)
        let components = binary ? [event] : Array(classes.indices)
        weights = weights.map { max($0 / scale, .leastNonzeroMagnitude) }
        var mass = Array(repeating: 0.0, count: classes.count)
        for row in allRows { mass[actual[row]] += weights[row] }
        if options.balancesClasses {
            for row in allRows { weights[row] /= mass[actual[row]] }
        } else if !options.classWeights.isEmpty {
            let maximum = max(1, options.classWeights.values.max() ?? 1)
            for row in allRows { weights[row] = max(weights[row] * ((options.classWeights[actual[row] + 1] ?? 1) / maximum), .leastNonzeroMagnitude) }
        }
        if case .automatic = growth.validation {
            growth.validation = rows.count > 500 ? .holdout(0.3) : .folds(min(options.discovery ? 3 : 5, rows.count))
        }
        let assignment = try CARTRegression.boostingValidation(rows: rows, responses: actual.map(Double.init), options: growth,
                                                               rowCount: sheet.rowCount, cancellation: cancellation)
        let foldCount = assignment.holdout ? 0 : assignment.groups.count
        guard rows.count <= WorkbookReading.maxCells / max(predictors.count, components.count * (1 + foldCount)),
              settings.trees <= WorkbookReading.maxCells / components.count else { throw Statistics.rangeError }
        growth.minimumLeaf = min(growth.minimumLeaf, max(3, rows.count / 3))
        growth.minimumParent = 2 * growth.minimumLeaf
        let values = try predictors.map { predictor in
            try rows.enumerated().map { offset, row -> Cell in
                if offset.isMultiple(of: 4096) { try cancellation() }
                guard predictor.column.values.indices.contains(row) else { return .missing }
                let value = predictor.column.values[row]
                return value.number?.isFinite == false ? .missing : value
            }
        }
        let categoryCounts = predictors.indices.map { predictors[$0].categorical && growth.categoryPenalty > 0
            ? Set(values[$0].filter { $0 != .missing }).count : 0 }
        let baseline = assignment.train.reduce(0.0) { $0 + (actual[$1] == event ? weights[$1] : 0) }
            / assignment.train.reduce(0.0) { $0 + weights[$1] }
        let threshold = options.threshold == 0 ? baseline : options.threshold
        let rate = settings.learningRate ?? max(0.01, 0.1 * min(1, Double(assignment.train.count) / 10_000))
        let splitCount = settings.predictorsPerSplit
            ?? TreeNetRegression.splitPredictorCount(predictors.count, percent: settings.predictorPercentage)
        guard (1...predictors.count).contains(splitCount) else { throw invalid }
        let order = splitCount < predictors.count ? Array(predictors.indices) : []
        func initial(_ included: [Int]) throws -> [Double] {
            var classMass = Array(repeating: 0.0, count: classes.count)
            for row in included { classMass[actual[row]] += weights[row] }
            if binary && classMass.contains(0) {
                throw SigmaError.invalid("В подвыборке первого дерева должны быть оба класса отклика. Увеличьте долю подвыборки TreeNet.")
            }
            let logMass = classMass.map { log(max($0, .leastNonzeroMagnitude)) }
            if binary { return [(logMass[event] - logMass[1 - event]) / 2] }
            let center = logMass.reduce(0, +) / Double(logMass.count)
            return logMass.map { $0 - center }
        }
        func surface(_ training: [Int], testing: [Int], cross: Bool) -> Surface {
            .init(training: training, testing: testing, excluded: cross ? Set(testing) : [],
                  importance: Array(repeating: 0, count: predictors.count),
                  random: .init(seed: cross ? TreeNetRegression.defaultBoostingSeed : settings.boostingSeed, predictorOrder: order))
        }
        var master = surface(assignment.train, testing: assignment.holdout ? assignment.groups[0] : [], cross: false)
        var folds: [Surface] = assignment.holdout ? [] : assignment.groups.map { test in
            let held = Set(test)
            return surface(allRows.filter { !held.contains($0) }, testing: test, cross: true)
        }
        var trees: [[CARTRegression.StoredBoostingTree]] = []
        func rowPrediction(_ fitted: [[Double]], _ row: Int) -> Prediction {
            prediction(fitted.map { $0[row] }, event: event, threshold: threshold)
        }
        func advance(_ sample: inout Surface, saves: Bool) throws {
            var random = sample.random
            let pool = sample.excluded.isEmpty ? sample.training : allRows
            let selected: [Int]
            if options.stratifiedFractions.isEmpty {
                selected = try random.select(pool, fraction: settings.fraction, excluding: sample.excluded, cancellation: cancellation)
            } else {
                selected = try random.selectStratified(sample.training, labels: actual, event: event,
                                                       fractions: options.stratifiedFractions, cancellation: cancellation)
            }
            guard !selected.isEmpty else { throw SigmaError.invalid("Увеличьте долю подвыборки TreeNet.") }
            if sample.fitted.isEmpty {
                // Binary TreeNet reuses the first tree's sample to initialize the log odds.
                sample.initial = try initial(binary ? selected : sample.training)
                sample.fitted = sample.initial.map { Array(repeating: $0, count: rows.count) }
            }
            let probabilities = allRows.map { rowPrediction(sample.fitted, $0).probabilities }
            var iteration: [CARTRegression.StoredBoostingTree] = []
            for (component, level) in components.enumerated() {
                try cancellation()
                let gradientScale = binary ? 2.0 : 1.0
                let gradients = allRows.map { row in
                    let residual = actual[row] == level
                        ? (binary ? probabilities[row][1 - level] : 1 - probabilities[row][level]) : -probabilities[row][level]
                    return gradientScale * residual
                }
                let update: ([Int]) -> Double = { members in
                    var numerator = 0.0, denominator = 0.0
                    for row in members {
                        let residual = gradients[row], magnitude = abs(residual)
                        numerator += weights[row] * residual
                        denominator += weights[row] * magnitude * (gradientScale - magnitude)
                    }
                    // The native engine bounds the Newton step before applying multinomial normalization.
                    let step = denominator > 0 && abs(numerator) <= 10 * denominator
                        ? numerator / denominator : (numerator > 0 ? 10 : -10)
                    return binary ? step : step * Double(classes.count - 1) / Double(classes.count)
                }
                let choose: (() -> [Int])? = order.isEmpty ? nil : { random.selectPredictors(splitCount) }
                let step = try CARTRegression.fitResidualTree(gradients, weights: weights, values: values, predictors: predictors,
                                                              training: selected, categoryLevelCounts: categoryCounts, options: growth,
                                                              terminalUpdate: update, selectPredictors: choose, savesTree: saves,
                                                              cancellation: cancellation)
                if let tree = step.tree { iteration.append(tree) }
                for row in allRows { sample.fitted[component][row] += rate * step.adjustments[row] }
                for index in predictors.indices { sample.importance[index] += step.importance[index] }
            }
            if saves { trees.append(iteration) }
            sample.random = random
        }

        func assess(_ rows: [Int], _ fitted: [[Double]]) -> [CARTClassificationDiagnostics.Assessment] {
            rows.map { row in
                let result = rowPrediction(fitted, row)
                let probability = result.probabilities[actual[row]]
                return .init(prediction: result.index, leaf: 0, actual: actual[row], weight: weights[row],
                             probabilityLoss: probability == 0 ? 80 : -log(probability), probabilities: result.probabilities)
            }
        }
        func measures(_ records: [CARTClassificationDiagnostics.Assessment], area: Bool) -> Measures {
            var total = 0.0, loss = 0.0, error = 0.0
            for row in records {
                total += row.weight
                loss += row.probabilityLoss * row.weight
                if row.prediction != row.actual { error += row.weight }
            }
            let auc = area ? CARTClassificationDiagnostics.auc(CARTClassificationDiagnostics.buckets(records, event: event)) : nil
            return .init(loss: loss / total, error: error / total, area: auc)
        }
        func score(_ measures: Measures) -> Double? { measures.value(for: criterion) }
        var best: (step: Int, score: Double?, surface: Surface, validation: [CARTClassificationDiagnostics.Assessment])?
        var trace: [[MinitabProjectGraph.ResidualScatter.Point]] = [[], []]
        for step in 1...settings.trees {
            try cancellation()
            try advance(&master, saves: retainTrees || drawsDependence)
            var tested = assess(master.testing, master.fitted)
            for index in folds.indices {
                try advance(&folds[index], saves: false)
                tested += assess(folds[index].testing, folds[index].fitted)
            }
            let train = score(measures(assess(master.training, master.fitted), area: criterion == .roc))
            let validation = tested.isEmpty ? nil : score(measures(tested, area: criterion == .roc))
            if options.performance, let train { trace[0].append(.init(x: Double(step), y: train)) }
            if options.performance, let validation { trace[1].append(.init(x: Double(step), y: validation)) }
            let current = (tested.isEmpty ? train : validation).map(criterion.ranked)
            if tested.isEmpty || best == nil || current.map({ value in best?.score.map { value < $0 } ?? true }) == true {
                best = (step, current, master, tested)
            }
        }
        guard let best else { throw invalid }
        let inputs = predictors.enumerated().map { index, predictor in
            CARTRegression.PredictionInput(name: predictor.column.name, kind: predictor.column.kind, categorical: predictor.categorical,
                                           levels: predictor.categorical ? Set(values[index].filter { $0 != .missing }) : nil)
        }
        let dependenceTraining = (retainTrees || drawsDependence)
            ? TreeNetRegression.PartialDependenceTraining(predictorIDs: predictors.map(\.column.id),
                                                          rows: assignment.train.map { rows[$0] },
                                                          weights: assignment.train.map { weights[$0] })
            : nil
        let model = Model(objectID: objectID, inputs: inputs, classes: classes, kind: response.kind, event: event,
                          threshold: threshold, rate: rate, initial: master.initial, trees: Array(trees.prefix(best.step)),
                          elimination: elimination, tuning: tuning, partialDependenceTraining: dependenceTraining)
        var report = AnalysisRun(title: title, worksheet: sheet.name, worksheetID: sheet.id, worksheetRevision: sheet.dataRevision,
                                 inputs: [response.name] + inputs.map(\.name), parameters: [assignment.name], metrics: [])
        if retainTrees { report.storedTreeNetClassification = model }
        report.minitabSourceColumns = [response.id] + predictors.map(\.column.id) + (weight.map { [$0.id] } ?? [])
        let training = assess(master.training, best.surface.fitted)
        let trainingMeasures = measures(training, area: binary)
        let testingMeasures = best.validation.isEmpty ? nil : measures(best.validation, area: binary)
        let testingLabel = assignment.holdout ? "Тестовая выборка" : "Кросс-валидация"
        let metricLabel = criterion.title
        var tables: [MinitabProjectTable] = []
        if options.method {
            let info = [("Критерий выбора числа деревьев", metricLabel), ("Валидация", assignment.name),
                        ("Темп обучения", Cell.number(rate).text), ("Использовано строк", String(rows.count))]
            tables.append(.init(section: title, title: "Метод", headers: ["Настройка", "Значение"], rows: info.map { [.text($0), .text($1)] }))
        }
        if options.responseInformation {
            var counts = Array(repeating: 0, count: classes.count)
            for value in actual { counts[value] += 1 }
            let info: [[Cell]] = classes.indices.map { index in
                let label = Cell.text(classes[index].text + (binary && index == event ? " (событие)" : ""))
                return [label, .number(Double(counts[index])), .number(100 * Double(counts[index]) / Double(rows.count))]
            }
            tables.append(.init(section: title, title: "Отклик", headers: ["Класс", "Число строк", "%"], rows: info))
        }
        if options.summary {
            let entries: [(String, Double?, Double?)] = [("Построено деревьев", Double(settings.trees), nil),
                ("Оптимальное число деревьев", Double(best.step), nil), ("Доля ошибок", trainingMeasures.error, testingMeasures?.error),
                ("Среднее отрицательное логарифмическое правдоподобие", trainingMeasures.loss, testingMeasures?.loss),
                ("Площадь под ROC", trainingMeasures.area, testingMeasures?.area)]
            let rows = entries.filter { binary || $0.0 != "Площадь под ROC" }.map {
                [Cell.text($0.0), $0.1.map(Cell.number) ?? .missing, $0.2.map(Cell.number) ?? .missing]
            }
            tables.append(.init(section: title, title: "Сводка модели", headers: ["Показатель", "Обучение", testingLabel], rows: rows))
        }
        for (sample, name) in [(training, "Обучение"), (best.validation, testingLabel)] where options.confusion && !sample.isEmpty {
            var cells = Array(repeating: Array(repeating: 0, count: classes.count), count: classes.count)
            for record in sample { cells[record.actual][record.prediction] += 1 }
            tables.append(.init(section: title, title: "Матрица классификации · " + name, headers: ["Факт / прогноз"] + classes.map(\.text),
                                rows: classes.indices.map { [.text(classes[$0].text)] + cells[$0].map { .number(Double($0)) } }))
        }
        if !options.curves.isEmpty {
            for level in (binary ? [event] : Array(classes.indices)) {
                let comparison = CARTClassificationDiagnostics.Comparison(
                    training: CARTClassificationDiagnostics.buckets(training, event: level),
                    validation: best.validation.isEmpty ? nil : CARTClassificationDiagnostics.buckets(best.validation, event: level))
                for curve in CARTClassificationCurve.allCases where options.curves.contains(curve) {
                    if let table = try comparison.table(curve, event: classes[level], trainingLabel: "Обучение", validationLabel: testingLabel,
                                                        crossValidated: !assignment.holdout, cancellation: cancellation) { tables.append(table) }
                }
            }
        }
        report.minitabTables = tables.isEmpty ? nil : tables
        var graphs: [MinitabProjectGraph] = []
        if options.performance {
            let labels = ["Обучение", testingLabel]
            let series = trace.indices.compactMap { index -> MinitabProjectGraph.XY.Series? in
                trace[index].isEmpty ? nil : .init(label: labels[index], points: trace[index])
            }
            if !series.isEmpty {
                var graph = MinitabProjectGraph(title: metricLabel + " по числу деревьев")
                graph.xy = .init(xAxis: "Число деревьев", yAxis: metricLabel, series: series, connected: true, referenceX: Double(best.step))
                graphs.append(graph)
            }
        }
        if options.importance, let maximum = best.surface.importance.max(), maximum > 0 {
            let ordered = predictors.indices.sorted { best.surface.importance[$0] > best.surface.importance[$1] }
            let important = ordered.filter { best.surface.importance[$0] > 0 }
            let count = Int(ceil(Double(important.count) * settings.importancePercent / 100))
            let display = settings.importancePercent == 0 ? ordered : Array(important.prefix(count))
            var graph = MinitabProjectGraph(title: "Относительная важность предикторов")
            graph.bars = .init(categories: display.map { inputs[$0].name }, labels: ["Важность"],
                               values: [display.map { 100 * sqrt(best.surface.importance[$0] / maximum) }],
                               categoryAxis: "Предиктор", valueAxis: "Важность", stacked: false, horizontal: true)
            graphs.append(graph)
        }
        if drawsDependence {
            let important = inputs.indices.filter { best.surface.importance[$0] > 0 }
                .sorted { best.surface.importance[$0] > best.surface.importance[$1] }
            let singles = min(settings.partialDependenceCount, important.count)
            let pairs = min(settings.pairedDependenceCount, important.count * (important.count - 1) / 2)
            guard (singles + pairs) * model.initial.count <= TreeNetRegression.maximumGraphs - graphs.count else {
                throw SigmaError.invalid("Уменьшите число предикторов и пар для графиков частичной зависимости TreeNet.")
            }
            var tables = report.minitabTables ?? []
            for series in model.dependenceSeries {
                let dependence = try series.model.dependenceOutputs(
                    important: important, in: sheet, options: settings,
                    responseAxis: { dependenceAxis($0, binary: binary) }, classLabel: series.classLabel,
                    cancellation: cancellation)
                tables += dependence.tables
                graphs += dependence.graphs
            }
            report.minitabTables = tables
        }
        report.minitabGraphs = graphs.filter(\.isValid)
        var fitted = Array<Prediction?>(repeating: nil, count: sheet.rowCount)
        for (index, row) in rows.enumerated() { fitted[row] = rowPrediction(best.surface.fitted, index) }
        let evaluation = Evaluation(criterion: criterion, treeCount: best.step, importance: best.surface.importance,
                                    trainingMeasures: trainingMeasures, validationMeasures: testingMeasures)
        return .init(report: report, model: model, fitted: fitted, assignment: assignment, evaluation: evaluation)
    }
}
