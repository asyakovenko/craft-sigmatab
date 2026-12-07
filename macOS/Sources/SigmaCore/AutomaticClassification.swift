import Foundation

public enum AutomaticClassification {
    public static let title = "Поиск лучшей модели двоичного отклика"
    enum Alternative {
        case logistic, cart, treeNet(Int?), forest(Int?)
    }

    struct Training: Codable, Equatable, Sendable {
        private indirect enum Source: Codable, Equatable, Sendable { case worksheet(Worksheet) }
        private let source: Source
        var sheet: Worksheet {
            switch source {
            case .worksheet(let sheet): sheet
            }
        }
        let command: String
        let bootstrapSeed: Int
        let outputs: [AutomaticRegression.Training.Output]

        init(sheet: Worksheet, command: String, bootstrapSeed: Int, outputs: [AutomaticRegression.Training.Output]) {
            source = .worksheet(sheet)
            self.command = command
            self.bootstrapSeed = bootstrapSeed
            self.outputs = outputs
        }

        func validate() throws {
            let keys = Set(outputs.map(\.key))
            guard command.utf8.count <= 65_536, (1...2_147_483_646).contains(bootstrapSeed),
                  keys.count == outputs.count, keys.isSubset(of: ["SSAMPLE", "SPCLASS", "SEPROB", "Other", "SFIT"]),
                  outputs.allSatisfy({ !$0.name.isEmpty }) else { throw WorkbookReading.archiveError }
            try Workbook.checkDimensions([sheet])
        }
    }

    struct SavedModel: Codable, Equatable, Sendable {
        let id: Int
        let classes: [Cell]
        let kind: Column.Kind
        let threshold: Double
        var training: Training? = nil
        var logisticAlternative: Bool? = nil

        var validForecastIdentity: Bool {
            (1...Int(Int32.max)).contains(id) && classes.count == 2 && Set(classes).count == 2
                && (0...1).contains(threshold) && kind != .dateSerial && classes.allSatisfy { cell in
                    cell != .missing && (kind == .numeric ? cell.number?.isFinite == true : cell.number == nil)
                }
        }
    }

    final class Archive: Codable {
        let model: SavedModel
        let logistic: BinaryLogistic.Result?

        init(model: SavedModel, logistic: BinaryLogistic.Result?) {
            self.model = model
            self.logistic = logistic
        }

        func validate() throws {
            guard model.validForecastIdentity, model.logisticAlternative != true || logistic != nil else {
                throw WorkbookReading.archiveError
            }
            try model.training?.validate()
            if let logistic {
                guard logistic.model.event == model.classes[0] else { throw WorkbookReading.archiveError }
                _ = try logistic.model.predictionEvaluator()
            }
        }
    }

    struct Forecast: TreeClassificationScoring {
        enum Fitted {
            case logistic(BinaryLogistic.Model)
            case cart(CARTRegression.StoredSequence)
            case treeNet(TreeNetClassification.Model)
            case forest(RandomForestClassification.Model)
        }

        let fitted: Fitted
        private let saved: SavedModel
        let event = 0
        var logistic: BinaryLogistic.Model? {
            if case .logistic(let model) = fitted { return model }
            return nil
        }
        var classes: [Cell] { saved.classes }
        var kind: Column.Kind { saved.kind }
        var fitCount: Int {
            if case .forest = fitted { return 0 }
            return 1
        }
        var isCART: Bool {
            if case .cart = fitted { return true }
            return false
        }
        var inputs: [CARTRegression.PredictionInput] {
            switch fitted {
            case .logistic(let model):
                model.predictors.map { predictor in
                    let levels = predictor.levels
                    return .init(name: predictor.name, kind: levels.first?.number == nil && !levels.isEmpty ? .text : .numeric,
                                 categorical: !levels.isEmpty, levels: levels.isEmpty ? nil : Set(levels))
                }
            case .cart(let tree): tree.predictionInputs
            case .treeNet(let model): model.order.map { model.inputs[$0] }
            case .forest(let model): model.order.map { model.inputs[$0] }
            }
        }

        init(_ report: AnalysisRun) throws {
            let error = SigmaError.invalid("Модель ATCLASS для прогноза повреждена.")
            guard let saved = report.automaticClassificationModel, saved.validForecastIdentity else { throw error }
            self.saved = saved
            if let fit = report.binaryLogistic?.model, fit.event == saved.classes[0] {
                fitted = .logistic(fit)
            } else if let fit = report.storedCARTClassification, let classification = fit.classification,
                      classification.classes == saved.classes || classification.classes.reversed().elementsEqual(saved.classes) {
                fitted = .cart(fit)
            } else if let fit = report.storedTreeNetClassification, fit.classes.indices.contains(fit.event),
                      fit.probabilityOrder.map({ fit.classes[$0] }) == saved.classes {
                fitted = .treeNet(fit)
            } else if let fit = report.storedRandomForestClassification, fit.classes.indices.contains(fit.event),
                      fit.probabilityOrder.map({ fit.classes[$0] }) == saved.classes {
                fitted = .forest(fit)
            } else { throw error }
        }

        func score(_ columns: [[Cell]], cancellation: () throws -> Void) throws -> [TreeNetClassification.Prediction] {
            func prediction(_ p: Double, label: Cell, fits: [Double]) -> TreeNetClassification.Prediction {
                .init(fits: fits, probabilities: [p, 1 - p], index: label == classes[0] ? 0 : 1)
            }
            switch fitted {
            case .logistic(let model):
                let evaluate = try model.predictionEvaluator()
                return try (0..<(columns.first?.count ?? 1)).map { row in
                    try cancellation()
                    let p = try evaluate(columns.map { $0[row] }).probability
                    return prediction(p, label: p > saved.threshold ? classes[0] : classes[1], fits: [p])
                }
            case .cart(let tree):
                let error = SigmaError.invalid("В сохранённом дереве CART отсутствуют вероятности или номер узла.")
                guard let event = tree.classification?.classes.firstIndex(of: classes[0]) else { throw error }
                return try tree.predict(columns, at: 0, cancellation: cancellation).map { value in
                    guard let p = value.classProbabilities?[event], let node = value.terminalNode.number else { throw error }
                    return prediction(p, label: value.fit, fits: [node])
                }
            case .treeNet(let model):
                return try model.score(columns, cancellation: cancellation).map {
                    let p = $0.probabilities[model.event]
                    return prediction(p, label: model.classes[$0.index], fits: [p])
                }
            case .forest(let model):
                return try model.score(columns, cancellation: cancellation).map {
                    prediction($0.probabilities[model.event], label: model.classes[$0.index], fits: [])
                }
            }
        }

        func value(_ output: TreeNetClassification.Output, _ predicted: TreeNetClassification.Prediction) -> Cell {
            switch output {
            case .predicted: classes[predicted.index]
            case .probability(let index): .number(predicted.probabilities[index])
            case .fit(let index): .number(predicted.fits[index])
            case .odds, .sample: .missing
            }
        }
    }

    struct Options {
        var validation: CARTRegression.Validation?
        var event: Cell?
        var criterion = TreeNetClassification.Criterion.likelihood
        var seed = 12_345
        var threshold = 0.5
        var termSelection = AutomaticRegression.TermSelection.stepwise
        var terms: [RegressionTerm]?
        var cart = CARTRegression.Options()
        var treeNet = TreeNetClassification.Options()
        var forest = RandomForestClassification.Options()
        var rates: [Double]?
        var fractions = [0.5, 0.7]
        var leaves = [6]
        var depths: [Int]?
        var forestMinimums = [2]
        var treePredictorCounts: [Int]?
        var forestPredictorCounts: [Int]?
    }

    struct Result {
        var report: AnalysisRun
        let sample: Column
        let classes: Column
        let eventProbability: Column
        let otherProbability: Column
        let canStoreFits: Bool
    }

    private struct Candidate {
        var report: AnalysisRun
        let sample: String
        let measures: TreeNetClassification.Measures
        let eventProbability: [Cell]
        let predicted: [Cell]
        var canStoreFits = false
    }

    static func fit(response: Column, predictors input: [CARTRegression.Predictor], sheet: Worksheet,
                    options: Options, objectID: Int, savedObjectID: Int?, alternative: Alternative? = nil,
                    cancellation: @escaping () throws -> Void) throws -> Result {
        let storesModel = savedObjectID != nil || alternative != nil
        let predictors = input.filter { !$0.categorical } + input.filter(\.categorical)
        let ids = predictors.map(\.column.id)
        let levels = BinaryLogistic.levels(in: response)
        guard response.kind != .dateSerial, levels.count == 2, levels.allSatisfy({ $0.number?.isFinite != false }),
              let event = options.event ?? levels.last, levels.contains(event), let eventIndex = levels.firstIndex(of: event),
              !ids.isEmpty, Set(ids).count == ids.count, !ids.contains(response.id),
              predictors.allSatisfy({ $0.column.dataRowCount == response.dataRowCount
                  && ($0.column.kind == .numeric || ($0.categorical && $0.column.kind == .text)) }) else {
            throw SigmaError.invalid("Для ATCLASS нужны два класса отклика и предикторы одинаковой длины.")
        }
        let rows = response.values.indices.filter { levels.contains(response.values[$0]) }
        let outcomes = rows.map { response.values[$0] == levels[1] ? 1.0 : 0.0 }
        var partition = CARTRegression.Options()
        partition.seed = options.seed
        let defaultValidation: CARTRegression.Validation = rows.count >= 1_500
            ? .holdout(0.3) : .folds(min(rows.count, rows.count < 1_000 ? 5 : 3))
        partition.validation = options.validation ?? defaultValidation
        let split = try CARTRegression.boostingValidation(rows: rows, responses: outcomes, options: partition,
                                                          rowCount: sheet.rowCount, cancellation: cancellation)
        let sample = Column(id: "Sample_Id", name: "Sample_Id", kind: split.kind, values: split.column,
                            storedRowCount: response.dataRowCount)
        let validation: CARTRegression.Validation = split.holdout ? .testIDs(sample, .text("Test")) : .foldIDs(sample)
        let threshold = options.threshold == 0 ? Double(rows.count { response.values[$0] == event }) / Double(rows.count) : options.threshold

        func logistic() throws -> Candidate {
            let terms: [RegressionTerm]
            if let explicit = options.terms { terms = explicit }
            else {
                guard ids.count <= 44 else { throw SigmaError.invalid("Для большого числа предикторов задайте TERMS.") }
                terms = ids.map { RegressionTerm([$0]) } + predictors.indices.flatMap { i in
                    predictors.indices.dropFirst(i).compactMap { j in
                        i == j && predictors[i].categorical ? nil : RegressionTerm([ids[i], ids[j]])
                    }
                }
            }
            let forward = options.termSelection == .forwardValidation
            let validationScoring = RegressionSelection.BinaryValidation(criterion: options.criterion, threshold: threshold)
            var selection = RegressionSelection(method: forward ? .validation : .stepwise)
            selection.hierarchy = .none
            if forward { selection.binaryValidation = validationScoring }
            let termSelection = options.termSelection == .fixed ? nil : selection
            let model = try BinaryLogistic.fit(response: response, event: event, predictors: predictors.map(\.column),
                categorical: Set(predictors.filter(\.categorical).map(\.column.id)), explicitTerms: terms,
                selection: termSelection, foldIDs: split.holdout ? nil : sample,
                testSet: split.holdout ? (sample, .text("Test")) : nil, cancellation: cancellation)
            let validationRows = model.crossValidation?.predictions.map { ($0.row, $0.probability) }
                ?? model.testValidation?.observations.map { ($0.row, $0.probability) } ?? []
            guard let measures = validationScoring.measures(validationRows.map { (response.values[$0.0 - 1] == event, $0.1) }) else {
                throw SigmaError.invalid("Нет проверочных прогнозов логистической модели.")
            }
            var p = Array(repeating: Cell.missing, count: sheet.rowCount)
            for obs in model.observations + (model.testValidation?.observations ?? []) { p[obs.row - 1] = .number(obs.probability) }
            let predicted = p.map { value in value.number.map { $0 > threshold ? event : levels[1 - eventIndex] } ?? .missing }
            return Candidate(report: model.report(in: sheet, selection: termSelection), sample: split.name,
                measures: measures, eventProbability: p, predicted: predicted, canStoreFits: true)
        }

        func cart() throws -> Candidate {
            var config = options.cart
            config.validation = validation
            let fit = try CARTRegression.classify(response: response, predictors: predictors, weight: nil, event: event,
                prior: .equal, costs: [], options: config, sheet: sheet, storeProbabilities: true, storeOdds: false,
                retainRowOutputs: false, storeSample: false, curves: [.roc], importancePercent: 100,
                terminalReports: nil, errorReports: .init(confusion: true, misclassification: true, rates: []),
                cancellation: cancellation)
            var report = fit.report
            if storesModel { report.storedCARTClassification?.objectID = objectID }
            return Candidate(report: report, sample: split.name, measures: try tableMeasures(report),
                eventProbability: fit.probabilities[eventIndex], predicted: fit.predictions)
        }

        func candidate(_ report: AnalysisRun, _ scoring: any TreeClassificationScoring,
                       _ fitted: [TreeNetClassification.Prediction?], sample: String,
                       measures: TreeNetClassification.Measures, canStoreFits: Bool = false) -> Candidate {
            Candidate(report: report, sample: sample, measures: measures,
                      eventProbability: fitted.map { $0.map { scoring.value(.probability(scoring.event), $0) } ?? .missing },
                      predicted: fitted.map { $0.map { scoring.value(.predicted, $0) } ?? .missing }, canStoreFits: canStoreFits)
        }

        var tuning: [MinitabProjectTable] = []
        func treeNet(_ requested: Int?) throws -> Candidate {
            var config = options.treeNet
            config.event = event
            config.criterion = options.criterion
            config.threshold = threshold
            config.growth.tree.validation = validation
            let rate = max(0.01, 0.1 * min(1, Double(rows.count) / 10_000))
            var best: Candidate?
            var index = 0
            var grid: [[Cell]] = []
            let counts: [Int?] = options.treePredictorCounts?.map(Optional.some) ?? [nil]
            let rates = options.rates ?? [0.001, rate == 0.1 ? 0.01 : rate, 0.1]
            for fraction in options.fractions {
                config.growth.fraction = fraction
                for depthOrLeaves in options.depths ?? options.leaves {
                    config.growth.tree.maximumLeaves = options.depths == nil ? depthOrLeaves : 2_000
                    if options.depths != nil { config.growth.tree.maximumDepth = depthOrLeaves }
                    for (rate, count) in rates.flatMap({ rate in counts.map { (rate, $0) } }) {
                        index += 1
                        guard requested == nil || requested == index else { continue }
                        try cancellation()
                        config.growth.learningRate = rate
                        config.growth.predictorsPerSplit = count.map { min($0, predictors.count) }
                        let fit = try TreeNetClassification.fit(response: response, predictors: predictors, weight: nil,
                            options: config, sheet: sheet, objectID: objectID, retainTrees: storesModel, cancellation: cancellation)
                        guard let measures = fit.evaluation.validationMeasures,
                              let value = measures.value(for: options.criterion), value.isFinite else { continue }
                        grid.append([.number(Double(index)), .number(rate), .number(fraction), .number(Double(depthOrLeaves)),
                                     .number(value), .number(Double(fit.evaluation.treeCount))])
                        if best.map({ score($0) <= options.criterion.ranked(value) }) != true {
                            best = candidate(fit.report, fit.model, fit.fitted, sample: split.name, measures: measures, canStoreFits: true)
                        }
                    }
                }
            }
            guard let best else { throw SigmaError.invalid("Нет проверочных показателей TreeNet.") }
            if grid.count > 1 {
                tuning.append(.init(section: "TreeNet", title: "Оптимизация гиперпараметров",
                                    headers: ["Модель", "Скорость", "Доля", options.depths == nil ? "Листья" : "Глубина",
                                              options.criterion.title, "Деревьев"], rows: grid))
            }
            return best
        }

        func forest(_ requested: Int?) throws -> Candidate {
            var config = options.forest
            config.event = event
            config.forest.tree.validation = split.holdout ? validation : .none
            var best: Candidate?
            var grid: [[Cell]] = []
            let counts: [Int?] = options.forestPredictorCounts?.map(Optional.some) ?? [nil]
            let candidates = options.forestMinimums.flatMap { minimum in counts.map { (minimum, $0) } }
            for (offset, candidateSettings) in candidates.enumerated() {
                let index = offset + 1
                guard requested == nil || requested == index else { continue }
                try cancellation()
                let (minimum, count) = candidateSettings
                config.forest.minimumParent = minimum
                config.forest.predictorsPerSplit = count.map { min($0, predictors.count) }
                let fit = try RandomForestClassification.fit(response: response, predictors: predictors,
                    options: config, sheet: sheet, objectID: objectID, retainsTrees: storesModel, cancellation: cancellation)
                let measures = try tableMeasures(fit.report)
                grid.append([.number(Double(index)), .number(Double(minimum)), measures.value(for: options.criterion).map(Cell.number) ?? .missing])
                let entry = candidate(fit.report, fit.model, fit.fitted, sample: split.holdout ? split.name : "Out-of-bag", measures: measures)
                if best.map({ score($0) <= score(entry) }) != true { best = entry }
            }
            guard let best else { throw SigmaError.invalid("Нет проверочных показателей Random Forests.") }
            if grid.count > 1 {
                tuning.append(.init(section: "Random Forests", title: "Оптимизация гиперпараметров",
                                    headers: ["Модель", "Минимум для разбиения", options.criterion.title], rows: grid))
            }
            return best
        }

        func score(_ item: Candidate) -> Double {
            guard let measure = item.measures.value(for: options.criterion), measure.isFinite else { return .infinity }
            return options.criterion.ranked(measure)
        }
        var candidates: [Candidate] = []
        var failures: [[Cell]] = []
        if let alternative {
            let candidate = switch alternative {
            case .logistic: try logistic()
            case .cart: try cart()
            case .treeNet(let index): try treeNet(index)
            case .forest(let index): try forest(index)
            }
            candidates.append(candidate)
        } else {
            let families = [("Логистическая регрессия", logistic), ("CART", cart),
                            ("TreeNet", { try treeNet(nil) }), ("Random Forests", { try forest(nil) })]
            for (name, fit) in families {
                do { candidates.append(try fit()) }
                catch let error as SigmaError {
                    try cancellation()
                    failures.append([.text(name), .text(error.localizedDescription)])
                }
            }
        }
        let ranked = candidates.enumerated().sorted {
            let lhs = score($0.element), rhs = score($1.element)
            return lhs == rhs ? $0.offset < $1.offset : lhs < rhs
        }.map(\.element)
        guard let winner = ranked.first, score(winner).isFinite else {
            throw SigmaError.invalid("ATCLASS не получил проверочных показателей. " + failures.compactMap { $0.last?.text }.joined(separator: " · "))
        }
        var report = winner.report
        let comparison = MinitabProjectTable(section: "ATCLASS · " + options.criterion.title, title: "Сравнение моделей",
            headers: ["Модель", "Проверка", "Log loss", "ROC AUC", "Доля ошибок", "Выбрано"],
            rows: ranked.enumerated().map { index, item in
                [.text(item.report.title), .text(item.sample), .number(item.measures.loss), item.measures.area.map(Cell.number) ?? .missing,
                 .number(item.measures.error), index == 0 ? .text("Да") : .missing]
            })
        if alternative == nil { report.title = title + " · " + report.title }
        if case .logistic = alternative {
            report.automaticClassificationModel = .init(id: objectID, classes: [event, levels[1 - eventIndex]],
                                                        kind: response.kind, threshold: threshold, logisticAlternative: true)
        } else if let savedObjectID {
            report.automaticClassificationModel = .init(id: savedObjectID, classes: [event, levels[1 - eventIndex]],
                                                        kind: response.kind, threshold: threshold)
        }
        report.minitabSourceColumns = [response.id] + ids
        report.minitabTables = (alternative == nil ? [comparison] : []) + tuning + (report.minitabTables ?? [])
        if !failures.isEmpty {
            report.minitabTables?.insert(.init(section: nil, title: "Диагностика моделей",
                                              headers: ["Модель", "Сообщение"], rows: failures), at: 1)
        }
        return Result(report: report, sample: sample,
            classes: Column(id: "Class", name: "Класс", kind: response.kind, values: winner.predicted),
            eventProbability: Column(id: "Event", name: "P(" + event.text + ")", kind: .numeric, values: winner.eventProbability),
            otherProbability: Column(id: "Other", name: "P(" + levels[1 - eventIndex].text + ")", kind: .numeric,
                values: winner.eventProbability.map { $0.number.map { .number(1 - $0) } ?? .missing }),
            canStoreFits: winner.canStoreFits)
    }

    private static func tableMeasures(_ report: AnalysisRun) throws -> TreeNetClassification.Measures {
        let rows = report.minitabTables?.first { $0.title == "Сводка модели" }?.rows ?? []
        func value(_ names: String...) -> Double? {
            rows.first { names.contains($0.first?.text ?? "") }?.last?.number
        }
        guard let loss = value("Среднее отрицательное логарифмическое правдоподобие"), loss.isFinite,
              let error = value("Доля ошибок"), error.isFinite else {
            throw SigmaError.invalid("Нет проверочных показателей модели " + report.title + ".")
        }
        return .init(loss: loss, error: error, area: value("ROC AUC", "Площадь под ROC"))
    }
}
