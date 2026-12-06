import Foundation

extension TreeNetRegression {
    static let tuningSection = "Подбор гиперпараметров TreeNet"

    struct Tuning {
        var rates: [Double] = []
        var fractions: [Double] = []
        var sizes: [Int] = []
        var usesDepth = false
        var trees: Int?
        var predictors: [Int] = []
        var fullCombinations = false
    }

    struct TuningParameters: Codable, Equatable, Hashable, Sendable {
        var rate: Double
        var fraction: Double
        var leaves: Int
        var depth: Int
        var usesDepth: Bool
        var predictors: Int
        var trees: Int

        var isValid: Bool {
            (0.0001...1).contains(rate) && fraction > 0 && fraction <= 1 && (2...2000).contains(leaves)
                && (2...1000).contains(depth) && (1...2048).contains(predictors) && (1...5000).contains(trees)
        }

        func apply(to options: inout Options) {
            options.learningRate = rate
            options.fraction = fraction
            options.tree.maximumLeaves = leaves
            options.tree.maximumDepth = depth
            options.predictorsPerSplit = predictors
            options.trees = trees
        }
    }

    struct StoredTuning: Codable, Equatable, Sendable {
        let source: [String]
        let parameters: TuningParameters

        var isValid: Bool {
            (2...128).contains(source.count) && source.reduce(0, { $0 + $1.utf8.count }) <= 131_072 && parameters.isValid
        }
    }

    static func splitPredictorCount(_ count: Int, percent: Int) -> Int {
        percent == 0 ? Int(Double(count).squareRoot()) : max(1, count * percent / 100)
    }

    static func tuningPredictors(_ inputs: [CARTRegression.PredictionInput], ids: [String]?,
                                 in predictors: [CARTRegression.Predictor]) throws -> [CARTRegression.Predictor] {
        // Keep the fitted subset and its column order when the source was a discovery model.
        return try inputs.enumerated().map { index, input in
            if let ids, ids.indices.contains(index),
               let predictor = predictors.first(where: { $0.column.id == ids[index] }) { return predictor }
            let matches = predictors.filter { $0.column.name == input.name && $0.categorical == input.categorical }
            guard matches.count == 1 else { throw SigmaError.invalid("Не найдены исходные предикторы модели TreeNet.") }
            return matches[0]
        }
    }

    static func evaluateTuning<Trial>(
        _ request: Tuning, from initial: TuningParameters, predictorCount count: Int,
        cancellation: () throws -> Void, fit: (TuningParameters) throws -> Trial, rank: (Trial) -> Double?
    ) throws -> (comparison: [(parameters: TuningParameters, result: Trial)], winningIndex: Int) {
        var base = initial
        if let trees = request.trees { base.trees = trees }
        let rates = request.rates.isEmpty ? [base.rate] : Array(Set(request.rates)).sorted()
        let fractions = request.fractions.isEmpty ? [base.fraction] : Array(Set(request.fractions)).sorted()
        let counts = request.predictors.isEmpty ? [base.predictors] : Array(Set(request.predictors.map { min($0, count) })).sorted()
        if !request.sizes.isEmpty { base.usesDepth = request.usesDepth }
        let sizeKey: WritableKeyPath<TuningParameters, Int>
        if base.usesDepth { sizeKey = \.depth } else { sizeKey = \.leaves }
        let sizes = request.sizes.isEmpty ? [base[keyPath: sizeKey]] : Array(Set(request.sizes)).sorted()
        if !request.sizes.isEmpty {
            if base.usesDepth { base.leaves = 2000 } else { base.depth = 1000 }
        }

        var evaluated: [TuningParameters: Int] = [:]
        var comparison: [(parameters: TuningParameters, result: Trial)] = []
        func score(_ parameters: TuningParameters) throws -> Int {
            try cancellation()
            if let index = evaluated[parameters] { return index }
            let index = comparison.count
            comparison.append((parameters, try fit(parameters)))
            evaluated[parameters] = index
            return index
        }
        func better(_ candidate: Int, than best: Int) -> Bool {
            guard let value = rank(comparison[candidate].result) else { return false }
            guard let bestValue = rank(comparison[best].result) else { return true }
            return value < bestValue
        }

        var winner: Int?
        func consider(_ candidate: TuningParameters) throws {
            let index = try score(candidate)
            if let best = winner, !better(index, than: best) { return }
            winner = index
        }
        if request.fullCombinations {
            var candidate = base
            for predictors in counts {
                candidate.predictors = predictors
                for size in sizes {
                    candidate[keyPath: sizeKey] = size
                    for fraction in fractions {
                        candidate.fraction = fraction
                        for rate in rates {
                            candidate.rate = rate
                            try consider(candidate)
                        }
                    }
                }
            }
        } else {
            base.rate = request.rates.first ?? base.rate
            base.fraction = request.fractions.first ?? base.fraction
            base[keyPath: sizeKey] = request.sizes.first ?? base[keyPath: sizeKey]
            base.predictors = request.predictors.first.map { min($0, count) } ?? base.predictors
            func compare<Value>(_ values: [Value], at key: WritableKeyPath<TuningParameters, Value>) throws {
                var candidate = winner.map { comparison[$0].parameters } ?? base
                for value in values {
                    candidate[keyPath: key] = value
                    try consider(candidate)
                }
            }
            if !request.rates.isEmpty { try compare(rates, at: \TuningParameters.rate) }
            if !request.fractions.isEmpty { try compare(fractions, at: \TuningParameters.fraction) }
            if !request.sizes.isEmpty { try compare(sizes, at: sizeKey) }
            // The command reference describes the three stages above and omits NPRED from the order.
            if !request.predictors.isEmpty { try compare(counts, at: \TuningParameters.predictors) }
        }

        let winningIndex = try winner ?? score(base)
        return (comparison, winningIndex)
    }

    static func tune(_ request: Tuning, from model: StoredModel, source: [String], response: Column,
                     predictors: [CARTRegression.Predictor], weight: Column?, options: Options, usesDepth: Bool, sheet: Worksheet,
                     objectID: Int, cancellation: @escaping () throws -> Void) throws -> Result {
        let selected = try tuningPredictors(model.inputs, ids: model.partialDependenceTraining?.predictorIDs, in: predictors)
        let count = selected.count
        let base = model.tuning?.parameters ?? TuningParameters(
            rate: model.rate, fraction: options.fraction, leaves: options.tree.maximumLeaves,
            depth: options.tree.maximumDepth, usesDepth: usesDepth,
            predictors: splitPredictorCount(count, percent: options.predictorPercentage),
            trees: options.trees)
        let absoluteLoss = options.loss == .absolute
        var trial = options
        trial.plots = []
        trial.partialDependenceCount = 0
        trial.pairedDependenceCount = 0
        let (comparison, winningIndex) = try evaluateTuning(request, from: base, predictorCount: count,
            cancellation: cancellation, fit: { parameters in
                parameters.apply(to: &trial)
                let result = try fit(response: response, predictors: selected, weight: weight, options: trial, sheet: sheet,
                                     objectID: objectID, storesModel: false, cancellation: cancellation)
                let measures = result.validationMeasures.isEmpty ? result.trainingMeasures : result.validationMeasures
                return (trees: result.treeCount, rSquared: measures[0], mad: measures[3])
            }, rank: { absoluteLoss ? $0.mad : $0.rSquared.map { -$0 } })
        let best = comparison[winningIndex].parameters
        let sizeKey: KeyPath<TuningParameters, Int> = best.usesDepth ? \.depth : \.leaves
        var final = options
        best.apply(to: &final)
        var result = try fit(response: response, predictors: selected, weight: weight, options: final, sheet: sheet,
                             objectID: objectID, storesModel: true, cancellation: cancellation)
        result.report.storedTreeNetRegression?.tuning = .init(source: source, parameters: best)
        result.report.title = tuningSection
        var headers = ["Модель", "Деревья"]
        if !absoluteLoss { headers.append("R² (%)") }
        headers += ["MAD", "Темп обучения", "Доля подвыборки", best.usesDepth ? "Макс. глубина" : "Макс. число конечных узлов"]
        if !request.predictors.isEmpty { headers.append("Число предикторов") }
        let rows: [[Cell]] = comparison.enumerated().map { index, entry in
            let number = String(index + 1)
            var row: [Cell] = [.text(index == winningIndex ? number + " *" : number), .number(Double(entry.result.trees))]
            if !absoluteLoss { row.append(entry.result.rSquared.map(Cell.number) ?? .missing) }
            row.append(entry.result.mad.map(Cell.number) ?? .missing)
            row.append(.number(entry.parameters.rate))
            row.append(.number(entry.parameters.fraction))
            row.append(.number(Double(entry.parameters[keyPath: sizeKey])))
            if !request.predictors.isEmpty { row.append(.number(Double(entry.parameters.predictors))) }
            return row
        }
        let table = MinitabProjectTable(section: tuningSection, title: "Сравнение моделей", headers: headers, rows: rows)
        result.report.minitabTables = [table] + (result.report.minitabTables ?? [])
        return result
    }
}

extension TreeNetClassification {
    static let tuningTitle = "Подбор гиперпараметров TreeNet Classification"

    static func tune(_ request: TreeNetRegression.Tuning, from model: Model, source: [String], response: Column,
                     predictors: [CARTRegression.Predictor], weight: Column?, options: Options, usesDepth: Bool,
                     sheet: Worksheet, objectID: Int, cancellation: @escaping () throws -> Void) throws -> Result {
        let selected = try TreeNetRegression.tuningPredictors(model.inputs, ids: model.partialDependenceTraining?.predictorIDs,
                                                               in: predictors)
        let count = selected.count
        let growth = options.growth
        let base = model.tuning?.parameters ?? TreeNetRegression.TuningParameters(
            rate: model.rate, fraction: growth.fraction, leaves: growth.tree.maximumLeaves, depth: growth.tree.maximumDepth,
            usesDepth: usesDepth, predictors: TreeNetRegression.splitPredictorCount(count, percent: growth.predictorPercentage),
            trees: growth.trees)
        let stratified = !options.stratifiedFractions.isEmpty
        var search = request
        search.rates.sort()
        search.fractions = stratified ? [] : request.fractions.sorted()
        search.sizes.sort()
        search.predictors.sort()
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
        let (comparison, winningIndex) = try TreeNetRegression.evaluateTuning(search, from: base, predictorCount: count,
            cancellation: cancellation, fit: { parameters in
                parameters.apply(to: &trial.growth)
                let trial = try fit(response: response, predictors: selected, weight: weight, options: trial, sheet: sheet,
                                    objectID: objectID, retainTrees: false, cancellation: cancellation).evaluation
                return (trees: trial.treeCount, criterion: trial.criterion,
                        measures: trial.validationMeasures ?? trial.trainingMeasures)
            }, rank: { $0.measures.value(for: $0.criterion).map($0.criterion.ranked) })
        let winner = comparison[winningIndex].parameters
        var final = options
        winner.apply(to: &final.growth)
        var result = try fit(response: response, predictors: selected, weight: weight, options: final, sheet: sheet,
                             objectID: objectID, retainTrees: true, tuning: .init(source: source, parameters: winner),
                             cancellation: cancellation)
        result.report.title = tuningTitle
        var headers = ["Модель", "Деревья", Criterion.likelihood.title]
        if model.binary { headers.append(Criterion.roc.title) }
        headers += [Criterion.misclassification.title, "Темп обучения"]
        headers += stratified ? ["Доля событий в подвыборке", "Доля несобытий в подвыборке"] : ["Доля подвыборки"]
        headers.append(winner.usesDepth ? "Макс. глубина" : "Макс. число конечных узлов")
        if !request.predictors.isEmpty { headers.append("Число предикторов") }
        let rows: [[Cell]] = comparison.enumerated().map { index, entry in
            let number = String(index + 1)
            let measures = entry.result.measures
            var row: [Cell] = [.text(index == winningIndex ? number + " *" : number),
                               .number(Double(entry.result.trees)), .number(measures.loss)]
            if model.binary { row.append(measures.area.map(Cell.number) ?? .missing) }
            let parameters = entry.parameters
            row += [.number(measures.error), .number(parameters.rate)]
            row += (stratified ? options.stratifiedFractions : [parameters.fraction]).map(Cell.number)
            row.append(.number(Double(winner.usesDepth ? parameters.depth : parameters.leaves)))
            if !request.predictors.isEmpty { row.append(.number(Double(parameters.predictors))) }
            return row
        }
        let table = MinitabProjectTable(section: tuningTitle, title: "Сравнение моделей", headers: headers, rows: rows)
        result.report.minitabTables = [table] + (result.report.minitabTables ?? [])
        return result
    }
}
