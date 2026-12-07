import Foundation

public enum TreeNetRegression {
    public static let title = "TreeNet Regression"
    public static let discoveryTitle = "Отбор предикторов TreeNet"
    public static let partialDependenceTitle = "Частичная зависимость TreeNet"
    static let maximumGraphs = 4100

    public struct PairPlotStyle: OptionSet, Sendable {
        public let rawValue: Int
        public init(rawValue: Int) { self.rawValue = rawValue }
        public static let surface = Self(rawValue: 1)
        public static let contour = Self(rawValue: 2)
    }
    public static let huberSwitchRange = 0.01...0.99
    static let defaultBoostingSeed = 987_654_321

    enum Loss: Equatable {
        case squared, absolute, huber(Double)

        var title: String {
            switch self {
            case .squared: "Квадратичная ошибка"
            case .absolute: "Абсолютное отклонение"
            case .huber: "Функция Хьюбера"
            }
        }
    }

    enum Plot: String, CaseIterable {
        case performance = "GRSQ"
        case importance = "GIMPORTANCE"
        case fits = "GFIT"
        case residuals = "GRBOX"
    }

    struct Options {
        var tree: CARTRegression.Options = {
            var settings = CARTRegression.Options()
            settings.minimumParent = 6
            settings.maximumLeaves = 6
            settings.maximumDepth = 1000
            settings.surrogateCount = 0
            return settings
        }()
        var loss = Loss.squared
        var trees = 300
        var learningRate: Double?
        var fraction = 0.5
        var predictorPercentage = 100
        var predictorsPerSplit: Int?
        var boostingSeed = TreeNetRegression.defaultBoostingSeed
        var automaticFolds = 5
        var plots = Set(Plot.allCases)
        var importancePercent = 100.0
        var percentResidualPlot = false
        var partialDependenceCount = 0
        var centersPartialDependence = true
        var pairedDependenceCount = 0
        var centersPairedDependence = true
        var pairPlotStyles: PairPlotStyle = .surface
    }

    struct PartialDependenceTraining: Codable, Equatable, Sendable {
        let predictorIDs: [String]
        let rows: [Int]
        let weights: [Double]

        func isValid(predictorCount: Int) -> Bool {
            predictorIDs.count == predictorCount && Set(predictorIDs).count == predictorIDs.count
                && !rows.isEmpty && rows.count <= WorkbookReading.maxCells && rows.count == weights.count
                && rows.allSatisfy { (0..<WorkbookReading.maxCells).contains($0) }
                && zip(rows, rows.dropFirst()).allSatisfy(<)
                && weights.allSatisfy { $0.isFinite && $0 > 0 && $0 <= 1 }
        }
    }

    struct StoredModel: Codable, Equatable, Sendable {
        let objectID: Int
        let inputs: [CARTRegression.PredictionInput]
        let initial: Double
        let rate: Double
        @BoostingTreeArchive private(set) var trees: [CARTRegression.StoredBoostingTree]
        var partialDependenceTraining: PartialDependenceTraining? = nil
        var elimination: StoredElimination? = nil
        var tuning: StoredTuning? = nil
        var nativePredictionOrder: [Int]? = nil
        var predictorReplacements: [Cell]? = nil
        var trainingMissing: [Bool]? = nil

        var predictionOrder: [Int] {
            nativePredictionOrder ?? (inputs.indices.filter { !inputs[$0].categorical } + inputs.indices.filter { inputs[$0].categorical })
        }

        func validate(maximumNodesPerTree: Int = 3999) throws {
            guard objectID > 0, initial.isFinite, (0.0001...1).contains(rate), (1...5000).contains(trees.count),
                  (1...2048).contains(inputs.count),
                  inputs.allSatisfy({ $0.kind == .numeric || ($0.kind == .text && $0.categorical) }),
                  trainingMissing.map({ $0.count == inputs.count }) != false,
                  nativePredictionOrder.map({ $0.count == inputs.count && Set($0) == Set(inputs.indices) }) != false,
                  predictorReplacements.map({ replacements in
                      replacements.count == inputs.count && zip(replacements, inputs).allSatisfy { replacement, input in
                          switch replacement {
                          case .missing: true
                          case .number(let value): input.kind == .numeric && value.isFinite && input.levels?.contains(replacement) != false
                          case .text: input.kind == .text && input.levels?.contains(replacement) == true
                          }
                      }
                  }) != false,
                  trees.allSatisfy({ $0.isValid(predictorCount: inputs.count, maximumNodes: maximumNodesPerTree) }),
                  elimination?.isValid != false,
                  tuning.map({ $0.isValid && $0.parameters.rate == rate && $0.parameters.predictors <= inputs.count
                      && trees.count <= $0.parameters.trees }) != false,
                  partialDependenceTraining.map({ $0.isValid(predictorCount: inputs.count)
                      && trees.allSatisfy(\.supportsPartialDependence) }) != false else {
                throw SigmaError.invalid("Повреждена сохранённая модель TreeNet Regression.")
            }
        }

        func partialDependence(predictorIndex: Int, in sheet: Worksheet, centered: Bool, responseAxis: String? = nil,
                               classLabel: String? = nil, cancellation: () throws -> Void) throws -> MinitabProjectGraph? {
            guard inputs.indices.contains(predictorIndex), let training = partialDependenceTraining,
                  let source = sheet.columns.first(where: { $0.id == training.predictorIDs[predictorIndex] }),
                  source.kind == inputs[predictorIndex].kind, let lastRow = training.rows.last, lastRow < sheet.rowCount else {
                throw SigmaError.invalid("Для частичной зависимости нужен исходный лист сохранённой модели TreeNet.")
            }
            var masses: [Cell: Double] = [:]
            for (position, row) in training.rows.enumerated() {
                if position.isMultiple(of: 4096) { try cancellation() }
                guard source.values.indices.contains(row) else { continue }
                let value = source.values[row]
                if value != .missing, value.number?.isFinite != false { masses[value, default: 0] += training.weights[position] }
            }
            let values = masses.keys.sorted { lhs, rhs in
                if let a = lhs.number, let b = rhs.number { return a < b }
                return lhs.text < rhs.text
            }
            var ordinates: [Double] = []
            var average = 0.0, totalMass = 0.0
            for value in values {
                let fit = try marginalFit(predictorIndex, at: value, cancellation: cancellation)
                ordinates.append(fit)
                if centered, let mass = masses[value] {
                    totalMass += mass
                    average += (fit - average) * (mass / totalMass)
                }
            }
            if values.isEmpty { return nil }
            let axis = responseAxis ?? (centered ? "Центрированный прогноз" : "Прогноз")
            let classTitle = classLabel.map { " · Класс \($0)" } ?? ""
            var graph = MinitabProjectGraph(title: "\(TreeNetRegression.partialDependenceTitle) · \(source.name)\(classTitle)")
            if inputs[predictorIndex].categorical {
                let groups = zip(values, ordinates).map { point in
                    MinitabProjectGraph.IndividualValuePlot.Group(label: point.0.text, values: [point.1 - average])
                }
                graph.individualValuePlots = [.init(categoryAxis: source.name, valueAxis: axis, panels: [.init(label: "", groups: groups)],
                                                   reference: centered ? 0 : nil)]
            } else {
                let points = zip(values, ordinates).compactMap { point in
                    point.0.number.map { MinitabProjectGraph.ResidualScatter.Point(x: $0, y: point.1 - average) }
                }
                graph.xy = .init(xAxis: source.name, yAxis: axis, series: [.init(label: source.name, points: points)],
                                 connected: true, referenceY: centered ? 0 : nil)
            }
            guard graph.isValid else { throw Statistics.rangeError }
            return graph
        }

        func marginalFit(_ predictor: Int, at value: Cell, second: (Int, Cell)? = nil,
                         cancellation: () throws -> Void) throws -> Double {
            var fit = initial
            for (index, tree) in trees.enumerated() {
                if index.isMultiple(of: 256) { try cancellation() }
                fit += rate * tree.partialDependence(predictor: predictor, value: value, second: second)
            }
            guard fit.isFinite else { throw Statistics.rangeError }
            return fit
        }

        func predict(_ columns: [[Cell]], cancellation: () throws -> Void) throws -> [Cell] {
            guard columns.count == inputs.count, let rows = columns.first?.count, rows > 0,
                  rows <= WorkbookReading.maxCells / inputs.count, columns.allSatisfy({ $0.count == rows }) else {
                throw SigmaError.invalid("Укажите все предикторы TreeNet. Их столбцы должны иметь одинаковое число строк.")
            }
            var values = columns
            for (position, column) in zip(predictionOrder, columns) {
                let input = inputs[position]
                for (row, cell) in column.enumerated() {
                    if row.isMultiple(of: 4096) { try cancellation() }
                    let validType: Bool = switch cell {
                    case .missing: true
                    case .number(let value): input.kind == .numeric && value.isFinite
                    case .text: input.kind == .text
                    }
                    guard validType, cell == .missing || input.levels?.contains(cell) != false else {
                        throw SigmaError.invalid("Проверьте значение предиктора «\(input.name)» в строке \(row + 1).")
                    }
                }
                values[position] = RandomForestClassification.replaceMissing(in: column,
                    with: predictorReplacements?[position] ?? .missing)
            }
            return try (0..<rows).map { row in
                var fit = initial
                for (index, tree) in trees.enumerated() {
                    if index.isMultiple(of: 256) { try cancellation() }
                    fit += rate * tree.score(values, row: row)
                }
                guard fit.isFinite else { throw Statistics.rangeError }
                return .number(fit)
            }
        }
    }

    public static func partialDependence(of report: AnalysisRun, predictorID: String, in sheet: Worksheet,
                                         centered: Bool, cancellation: () throws -> Void = {}) throws -> AnalysisRun {
        let invalid = SigmaError.invalid("Для графика частичной зависимости нужны исходные данные сохранённой модели TreeNet.")
        guard report.worksheetID == sheet.id, report.worksheetRevision == sheet.dataRevision,
              let index = report.treeNetPartialDependenceColumns.firstIndex(of: predictorID) else { throw invalid }
        let series = report.treeNetDependenceSeries(centered: centered)
        let graphs = try series.compactMap { series in
            try series.model.partialDependence(predictorIndex: index, in: sheet, centered: centered, responseAxis: series.axis,
                                               classLabel: series.classLabel, cancellation: cancellation)
        }
        guard !graphs.isEmpty, let model = series.first?.model else { throw invalid }
        var result = AnalysisRun(title: partialDependenceTitle, worksheet: sheet.name, worksheetID: sheet.id,
                                 worksheetRevision: sheet.dataRevision, inputs: [model.inputs[index].name], metrics: [])
        result.minitabSourceColumns = report.minitabSourceColumns
        result.minitabGraphs = graphs
        return result
    }

    struct Result {
        var report: AnalysisRun
        let fits: [Cell]
        let residuals: [Cell]
        let percentResiduals: [Cell]
        let assignment: CARTRegression.Assignment
        let pairedDependenceTables: [MinitabProjectTable]
        let treeCount: Int
        let splitImportance: [Double]
        let trainingMeasures: [Double?]
        let validationMeasures: [Double?]
    }

    struct Subsampling {
        var seed: Int
        var predictorOrder: [Int] = []

        private mutating func nextKey() -> Float {
            seed = (seed * 16_807) % 2_147_483_647
            return Float(Double(seed) * 4.65661287e-10)
        }

        mutating func selectPredictors(_ count: Int) -> [Int] {
            // Keep the shuffled order for the next node and tree.
            for index in 0..<count {
                let remaining = predictorOrder.count - index
                let offset = min(remaining - 1, Int(Double(nextKey()) * Double(remaining)))
                predictorOrder.swapAt(index, index + offset)
            }
            return Array(predictorOrder.prefix(count))
        }

        mutating func select(_ rows: [Int], fraction: Double, excluding excluded: Set<Int> = [],
                             cancellation: () throws -> Void) throws -> [Int] {
            if fraction == 1 { return excluded.isEmpty ? rows : rows.filter { !excluded.contains($0) } }
            let keys = try rows.indices.map { position in
                if position.isMultiple(of: 4096) { try cancellation() }
                return nextKey()
            }
            let order = try CARTClassificationFolds.sortedRows(keys, cancellation: cancellation)
            let discarded = Int(Double(rows.count) * (1 - fraction))
            // Validation rows take part in ordering and keep zero weight if selected.
            return order.dropFirst(discarded).map { rows[$0] }.filter { !excluded.contains($0) }.sorted()
        }

        mutating func selectStratified(_ rows: [Int], labels: [Int], event: Int, fractions: [Double],
                                       cancellation: () throws -> Void) throws -> [Int] {
            if fractions == [1, 1] { return rows }
            let events = rows.reduce(0) { $0 + (labels[$1] == event ? 1 : 0) }
            var remaining = [events, rows.count - events]
            var quotas = zip(remaining, fractions).map { Int(Double($0) * $1) }
            var selected: [Int] = []
            selected.reserveCapacity(quotas.reduce(0, +))
            // Draw in worksheet order, using the remaining quota of each row's class.
            for (index, row) in rows.enumerated() {
                if index.isMultiple(of: 4096) { try cancellation() }
                let group = labels[row] == event ? 0 : 1
                if Double(nextKey()) <= Double(quotas[group]) / Double(remaining[group]) {
                    selected.append(row)
                    quotas[group] -= 1
                }
                remaining[group] -= 1
            }
            return selected
        }
    }

    private struct Surface {
        let learning: [Int]
        let testing: [Int]
        let samplingRows: [Int]
        let excludedFromSampling: Set<Int>
        var fitted: [Double]
        var importance: [Double]
        var sampling: Subsampling
        var huberFloor: Double?
    }

    private static func weightedQuantile(_ probability: Double, values: [Double], weights: [Double],
                                         rows: [Int]) -> Double {
        let sorted = rows.sorted { values[$0] < values[$1] }
        let target = rows.reduce(0.0) { $0 + weights[$1] } * probability
        var accumulated = 0.0
        for (position, row) in sorted.enumerated() {
            let previous = accumulated
            accumulated += weights[row]
            guard accumulated >= target else { continue }
            if position == 0 || position == sorted.count - 1 || accumulated == target { return values[row] }
            let fraction = (target - previous) / weights[row]
            return (1 - fraction) * values[sorted[position - 1]] + fraction * values[row]
        }
        return sorted.last.map { values[$0] } ?? 0
    }

    static func fit(response: Column, predictors: [CARTRegression.Predictor], weight: Column?, options: Options,
                    sheet: Worksheet, objectID: Int, storesModel: Bool,
                    cancellation: @escaping () throws -> Void) throws -> Result {
        let ids = predictors.map(\.column.id)
        var growth = options.tree
        let invalid = SigmaError.invalid("Проверьте отклик, предикторы и параметры TreeNet Regression.")
        if case let .huber(switching) = options.loss, !huberSwitchRange.contains(switching) { throw invalid }
        guard response.kind == .numeric, !ids.isEmpty, Set(ids).count == ids.count, !ids.contains(response.id),
              predictors.allSatisfy({ $0.categorical ? $0.column.kind != .dateSerial : $0.column.kind == .numeric }),
              weight.map({ $0.kind == .numeric && !ids.contains($0.id) && $0.id != response.id }) ?? true,
              (1...5000).contains(options.trees), (2...2000).contains(growth.maximumLeaves),
              (2...1000).contains(growth.maximumDepth), growth.minimumLeaf >= 3,
              options.fraction > 0, options.fraction <= 1,
              (0...100).contains(options.predictorPercentage),
              options.learningRate.map({ (0.0001...1).contains($0) }) ?? true,
              (1..<2_147_483_647).contains(options.boostingSeed) else { throw invalid }
        var originalRows: [Int] = [], responseValues: [Double] = [], weights: [Double] = []
        for row in 0..<sheet.rowCount {
            if row.isMultiple(of: 4096) { try cancellation() }
            let value: Double?
            if let weight { value = weight.values.indices.contains(row) ? weight.values[row].number : nil }
            else { value = 1 }
            guard let value else { continue }
            guard value.isFinite, value >= 0 else { throw invalid }
            guard value > 0, response.values.indices.contains(row),
                  let y = response.values[row].number, y.isFinite else { continue }
            originalRows.append(row)
            responseValues.append(y)
            weights.append(value)
        }
        guard Set(responseValues).count > 1, let scale = weights.max() else { throw invalid }
        growth.minimumLeaf = min(growth.minimumLeaf, max(3, originalRows.count / 3))
        growth.minimumParent = 2 * growth.minimumLeaf
        weights = weights.map { max($0 / scale, .leastNonzeroMagnitude) }
        let values = try predictors.map { predictor in
            try originalRows.enumerated().map { offset, row -> Cell in
                if offset.isMultiple(of: 4096) { try cancellation() }
                guard predictor.column.values.indices.contains(row) else { return .missing }
                let cell = predictor.column.values[row]
                return cell.number?.isFinite == false ? .missing : cell
            }
        }
        let categoryCounts = growth.categoryPenalty > 0 ? predictors.indices.map { index in
            predictors[index].categorical ? Set(values[index].filter { $0 != .missing }).count : 0
        } : []
        var validation = growth
        if case .automatic = validation.validation {
            validation.validation = originalRows.count > 2_000 ? .holdout(0.3) : .folds(min(options.automaticFolds, originalRows.count))
        }
        let assignment = try CARTRegression.boostingValidation(rows: originalRows, responses: responseValues,
                                                               options: validation, rowCount: sheet.rowCount,
                                                               cancellation: cancellation)
        let rate = options.learningRate ?? max(0.01, 0.1 * min(1, Double(assignment.train.count) / 10_000))
        let allRows = Array(weights.indices)
        let predictorCount = options.predictorsPerSplit ?? splitPredictorCount(predictors.count, percent: options.predictorPercentage)
        let predictorOrder = predictorCount < predictors.count ? Array(predictors.indices) : []
        func makeSurface(learning: [Int], testing: [Int], crossValidation: Bool = false) -> Surface {
            Surface(learning: learning, testing: testing, samplingRows: crossValidation ? allRows : learning,
                    excludedFromSampling: crossValidation ? Set(testing) : [],
                    fitted: [], importance: Array(repeating: 0, count: predictors.count),
                    sampling: Subsampling(seed: crossValidation ? defaultBoostingSeed : options.boostingSeed,
                                          predictorOrder: predictorOrder))
        }
        var master = makeSurface(learning: assignment.train, testing: assignment.holdout ? assignment.groups[0] : [])
        var folds: [Surface] = assignment.holdout ? [] : assignment.groups.map { testing in
            let heldOut = Set(testing)
            return makeSurface(learning: allRows.filter { !heldOut.contains($0) }, testing: testing, crossValidation: true)
        }
        var modelInitial = 0.0
        var modelTrees: [CARTRegression.StoredBoostingTree] = []
        func advance(_ surface: inout Surface, savesTree: Bool = false) throws {
            var sampling = surface.sampling
            let selected = try sampling.select(surface.samplingRows, fraction: options.fraction,
                                               excluding: surface.excludedFromSampling, cancellation: cancellation)
            guard !selected.isEmpty else { throw SigmaError.invalid("Увеличьте долю подвыборки TreeNet.") }
            if surface.fitted.isEmpty {
                // The first tree grows on the same sample that sets the initial fit.
                let initial: Double
                if options.loss == .squared {
                    let mass = selected.reduce(0.0) { $0 + weights[$1] }
                    initial = selected.reduce(0.0) { $0 + responseValues[$1] * (weights[$1] / mass) }
                } else {
                    // The native quantile can interpolate from an unselected row with zero sample weight.
                    var sampledWeights = Array(repeating: 0.0, count: weights.count)
                    for row in selected { sampledWeights[row] = weights[row] }
                    initial = weightedQuantile(0.5, values: responseValues, weights: sampledWeights, rows: surface.samplingRows)
                }
                if savesTree { modelInitial = initial }
                surface.fitted = Array(repeating: initial, count: weights.count)
            }
            let residuals = zip(responseValues, surface.fitted).map(-)
            let gradients: [Double], terminalUpdate: (([Int]) -> Double)?
            switch options.loss {
            case .squared:
                gradients = residuals
                terminalUpdate = nil
            case .absolute:
                gradients = residuals.map { $0 > 0 ? 1 : ($0 < 0 ? -1 : 0) }
                terminalUpdate = { weightedQuantile(0.5, values: residuals, weights: weights, rows: $0) }
            case .huber(let switching):
                let magnitude = residuals.map(abs)
                var threshold = weightedQuantile(switching, values: magnitude, weights: weights, rows: selected)
                if threshold <= 0 {
                    threshold = surface.learning.lazy.map { magnitude[$0] }.filter { $0 > 0 }.min() ?? 0
                }
                let limit = max(threshold, surface.huberFloor ?? 0)
                if surface.huberFloor == nil { surface.huberFloor = limit * 1e-5 }
                gradients = residuals.map { min(limit, max(-limit, $0)) }
                terminalUpdate = { rows in
                    let median = weightedQuantile(0.5, values: residuals, weights: weights, rows: rows)
                    let mass = rows.reduce(0.0) { $0 + weights[$1] }
                    let adjustment = rows.reduce(0.0) { sum, row in
                        let difference = residuals[row] - median
                        return sum + weights[row] * min(limit, max(-limit, difference))
                    }
                    return median + adjustment / mass
                }
            }
            let selectPredictors: (() -> [Int])? = predictorOrder.isEmpty ? nil : {
                sampling.selectPredictors(predictorCount)
            }
            let step = try CARTRegression.fitResidualTree(gradients, weights: weights, values: values, predictors: predictors,
                                                          training: selected, categoryLevelCounts: categoryCounts,
                                                          options: growth, terminalUpdate: terminalUpdate,
                                                          selectPredictors: selectPredictors, savesTree: savesTree,
                                                          cancellation: cancellation)
            if let tree = step.tree { modelTrees.append(tree) }
            surface.sampling = sampling
            for row in surface.fitted.indices { surface.fitted[row] += rate * step.adjustments[row] }
            for index in surface.importance.indices { surface.importance[index] += step.importance[index] }
        }
        func measures(_ indices: [Int], fitted: [Double]) -> [Double?] {
            let mass = indices.reduce(0.0) { $0 + weights[$1] }
            let mean = indices.reduce(0.0) { $0 + responseValues[$1] * (weights[$1] / mass) }
            var error = 0.0, total = 0.0, absolute = 0.0, relative = 0.0, nonzero = 0.0
            for row in indices {
                let residual = abs(responseValues[row] - fitted[row])
                let w = weights[row] / mass
                error += w * residual * residual
                let difference = responseValues[row] - mean
                total += w * difference * difference
                absolute += w * residual
                if responseValues[row] != 0 {
                    relative += w * residual / abs(responseValues[row])
                    nonzero += w
                }
            }
            return [total > 0 ? 100 * (1 - error / total) : nil, sqrt(error), error, absolute,
                    nonzero > 0 ? relative / nonzero : nil]
        }
        var bestError = Double.infinity
        var bestStep = 0
        var chosen = master
        var bestTraining: [Double?] = [], bestValidation: [Double?] = []
        var bestValidationFits: [Double] = []
        let needsValidationFits = !options.plots.isDisjoint(with: [.fits, .residuals])
        var history: [[Cell]] = []
        let absoluteLoss = options.loss == .absolute
        let selectionMetric = absoluteLoss ? 3 : 2
        let historyMetric = absoluteLoss ? 3 : 0
        let validationRows = assignment.groups.flatMap { $0 }
        let retainsTrees = storesModel || options.partialDependenceCount > 0 || options.pairedDependenceCount > 0
        for step in 1...options.trees {
            try cancellation()
            try advance(&master, savesTree: retainsTrees)
            var validationFits = master.fitted
            for fold in folds.indices {
                try advance(&folds[fold])
                for row in folds[fold].testing { validationFits[row] = folds[fold].fitted[row] }
            }
            let training = measures(assignment.train, fitted: master.fitted)
            let testing = validationRows.isEmpty ? [] : measures(validationRows, fitted: validationFits)
            let error = (testing.isEmpty ? training[selectionMetric] : testing[selectionMetric]) ?? .infinity
            let isSelected = testing.isEmpty ? step == options.trees && error.isFinite : error < bestError
            if isSelected {
                bestError = error
                bestStep = step
                chosen = master
                bestTraining = training
                bestValidation = testing
                if needsValidationFits { bestValidationFits = validationFits }
            }
            history.append([.number(Double(step)), training[historyMetric].map(Cell.number) ?? .missing,
                            testing.isEmpty ? .missing : testing[historyMetric].map(Cell.number) ?? .missing])
        }
        guard bestStep > 0 else { throw Statistics.rangeError }
        var fits = Array(repeating: Cell.missing, count: sheet.rowCount)
        var residuals = fits, percentResiduals = fits
        for (index, row) in originalRows.enumerated() {
            let fitted = chosen.fitted[index]
            let residual = responseValues[index] - fitted
            fits[row] = .number(fitted)
            residuals[row] = .number(residual)
            if responseValues[index] != 0 { percentResiduals[row] = .number(100 * (residual / responseValues[index])) }
        }
        var method: [[Cell]] = [
            [.text("Функция потерь"), .text(options.loss.title)],
            [.text("Критерий выбора числа деревьев"), .text(absoluteLoss ? "Минимальный MAD" : "Максимальный R²")],
            [.text("Валидация"), .text(assignment.name)],
            [.text("Темп обучения"), .text(Cell.number(rate).text)],
            [.text("Доля подвыборки"), .text(Cell.number(options.fraction).text)],
            [.text("Число предикторов для разбиения узла"), .text(String(predictorCount))],
            [.text("Минимальный размер конечного узла"), .text(String(growth.minimumLeaf))],
            [.text("Использовано строк"), .text(String(originalRows.count))],
        ]
        if case let .huber(switching) = options.loss {
            method.insert([.text("Порог переключения"), .text(Cell.number(switching).text)], at: 1)
        }
        let metrics = ["R² (%)", "RMSE", "MSE", "MAD", "MAPE"]
        let statistics: [[Cell]] = metrics.indices.map { index in
            [.text(metrics[index]), bestTraining[index].map(Cell.number) ?? .missing,
             bestValidation.isEmpty ? .missing : bestValidation[index].map(Cell.number) ?? .missing]
        }
        let maxImportance = chosen.importance.max() ?? 0
        let importanceOrder = chosen.importance.indices.sorted { chosen.importance[$0] > chosen.importance[$1] }
        // Minitab 22.6 takes the square root after normalizing each accumulated split gain.
        let relativeImportance = chosen.importance.map { maxImportance > 0 ? 100 * sqrt($0 / maxImportance) : 0 }
        let importance: [[Cell]] = importanceOrder.map {
            [.text(predictors[$0].column.name), .number(relativeImportance[$0])]
        }
        var report = AnalysisRun(title: title, worksheet: sheet.name, worksheetID: sheet.id,
                                 worksheetRevision: sheet.dataRevision, inputs: [response.name] + predictors.map(\.column.name),
                                 parameters: [assignment.name], metrics: [])
        var partialDependenceGraphs: [MinitabProjectGraph] = []
        var pairedDependenceTables: [MinitabProjectTable] = []
        if retainsTrees {
            let inputs = predictors.enumerated().map { index, predictor in
                let levels = predictor.categorical ? Set(values[index].filter { $0 != .missing }) : nil
                return CARTRegression.PredictionInput(name: predictor.column.name, kind: predictor.column.kind,
                                                     categorical: predictor.categorical, levels: levels)
            }
            let trainingRows = assignment.train.sorted()
            let training = PartialDependenceTraining(predictorIDs: ids, rows: trainingRows.map { originalRows[$0] },
                                                    weights: trainingRows.map { weights[$0] })
            let model = StoredModel(objectID: objectID, inputs: inputs, initial: modelInitial,
                                    rate: rate, trees: Array(modelTrees.prefix(bestStep)), partialDependenceTraining: training)
            if storesModel { report.storedTreeNetRegression = model }
            let important = importanceOrder.filter { relativeImportance[$0] > 0 }
            (pairedDependenceTables, partialDependenceGraphs) = try model.dependenceOutputs(
                important: important, in: sheet, options: options, cancellation: cancellation
            )
        }
        report.minitabSourceColumns = [response.id] + ids + (weight.map { [$0.id] } ?? [])
        report.minitabTables = [
            .init(section: nil, title: "Метод", headers: ["Параметр", "Значение"], rows: method),
            .init(section: nil, title: "Сводка модели", headers: ["Показатель", "Обучение", "Проверка"],
                  rows: [[.text("Построено деревьев"), .number(Double(options.trees)), .missing],
                         [.text("Оптимальное число деревьев"), .number(Double(bestStep)), .missing]] + statistics),
            .init(section: nil, title: absoluteLoss ? "MAD по числу деревьев" : "R² по числу деревьев",
                  headers: ["Деревьев", "Обучение", "Проверка"], rows: history),
            .init(section: nil, title: "Важность предикторов", headers: ["Предиктор", "Относительная важность (%)"], rows: importance),
        ]
        if !options.plots.isEmpty {
            let data = [
                (label: "Обучение", rows: assignment.train, fits: chosen.fitted),
                (label: assignment.holdout ? "Тестовая выборка" : "Кросс-валидация",
                 rows: validationRows.sorted(), fits: bestValidationFits),
            ]
            var graphs: [MinitabProjectGraph] = []
            if options.plots.contains(.performance) {
                let label = absoluteLoss ? "MAD" : "R² (%)"
                let series = data.enumerated().compactMap { index, sample -> MinitabProjectGraph.XY.Series? in
                    let points = history.enumerated().compactMap { step, cells in
                        cells[index + 1].number.map { MinitabProjectGraph.ResidualScatter.Point(x: Double(step + 1), y: $0) }
                    }
                    return points.isEmpty ? nil : .init(label: sample.label, points: points)
                }
                if !series.isEmpty {
                    var graph = MinitabProjectGraph(title: absoluteLoss ? "MAD по числу деревьев" : "R² по числу деревьев")
                    graph.xy = .init(xAxis: "Число деревьев", yAxis: label, series: series, connected: true,
                                     referenceX: Double(bestStep), referenceY: (bestValidation.isEmpty ? bestTraining : bestValidation)[historyMetric])
                    graphs.append(graph)
                }
            }
            if options.plots.contains(.importance) {
                let important = importanceOrder.filter { relativeImportance[$0] > 0 }
                let count = Int(ceil(Double(important.count) * options.importancePercent / 100))
                let displayed = options.importancePercent == 0 ? importanceOrder : Array(important.prefix(count))
                if !displayed.isEmpty {
                    let names = Dictionary(grouping: predictors, by: \.column.name)
                    let labels = displayed.map { index in
                        let column = predictors[index].column
                        return (names[column.name]?.count ?? 0) > 1 ? "\(column.name) [\(column.id)]" : column.name
                    }
                    let bars = MinitabProjectGraph.Bars(categories: labels, labels: ["Важность"],
                        values: [displayed.map { relativeImportance[$0] }], categoryAxis: "Предиктор",
                        valueAxis: "Относительная важность (%)", stacked: false, horizontal: true)
                    graphs.append(.init(title: "Относительная важность предикторов", bars: bars))
                }
            }
            if options.plots.contains(.fits) {
                let series = data.filter { !$0.rows.isEmpty }.map { sample in
                    let points = sample.rows.map { MinitabProjectGraph.ResidualScatter.Point(x: responseValues[$0], y: sample.fits[$0]) }
                    return MinitabProjectGraph.XY.Series(label: sample.label, points: points)
                }
                var graph = MinitabProjectGraph(title: "Прогноз и фактический отклик")
                graph.xy = .init(xAxis: "Фактический отклик", yAxis: "Прогноз", series: series, connected: false, equalityLine: true)
                graphs.append(graph)
            }
            if options.plots.contains(.residuals) {
                let groups = data.filter { !$0.rows.isEmpty }.compactMap { sample -> MinitabProjectGraph.Boxplot.Group? in
                    let residuals = sample.rows.compactMap { row -> Double? in
                        let residual = responseValues[row] - sample.fits[row]
                        if !options.percentResidualPlot { return residual.isFinite ? residual : nil }
                        guard responseValues[row] != 0 else { return nil }
                        let percent = 100 * (residual / responseValues[row])
                        return percent.isFinite ? percent : nil
                    }
                    guard let summary = BoxPlotSummary.fit(residuals, whiskersAtObservations: true) else { return nil }
                    return .init(label: sample.label, count: residuals.count, summary: summary, observations: residuals)
                }
                if !groups.isEmpty {
                    let title = options.percentResidualPlot ? "Процентные остатки" : "Остатки"
                    var graph = MinitabProjectGraph(title: title)
                    graph.boxplots = [.init(categoryAxis: "Выборка", valueAxis: title, panels: [.init(label: "", groups: groups)])]
                    graphs.append(graph)
                }
            }
            guard graphs.allSatisfy(\.isValid) else { throw Statistics.rangeError }
            report.minitabGraphs = graphs.isEmpty ? nil : graphs
        }
        if !partialDependenceGraphs.isEmpty {
            report.minitabGraphs = (report.minitabGraphs ?? []) + partialDependenceGraphs
        }
        return Result(report: report, fits: fits, residuals: residuals, percentResiduals: percentResiduals,
                      assignment: assignment, pairedDependenceTables: pairedDependenceTables,
                      treeCount: bestStep, splitImportance: chosen.importance,
                      trainingMeasures: bestTraining, validationMeasures: bestValidation)
    }
}
