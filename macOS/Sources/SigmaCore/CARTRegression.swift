import Foundation

/// CART for a continuous response, with cost-complexity pruning and row-wise validation.
public enum CARTRegression {
    public static let title = "Дерево регрессии (CART)"

    enum Criterion: String {
        case squared = "LSE", absolute = "LAD"
    }

    public enum ClassificationCriterion: String, CaseIterable, Sendable {
        case gini = "GINI", entropy = "ENTROPY", twoing = "TWOING", probability = "CPROB"

        public var title: String {
            switch self {
            case .gini: "Джини"
            case .entropy: "Энтропия"
            case .twoing: "Twoing"
            case .probability: "Вероятность класса"
            }
        }
    }

    enum Validation {
        case automatic, none, folds(Int), foldIDs(Column), holdout(Double), testIDs(Column, Cell)
    }

    struct Options {
        var criterion = Criterion.squared
        var classificationCriterion = ClassificationCriterion.gini
        var validation = Validation.automatic
        var seed: Int?
        var standardErrors = 1.0
        var minimumParent = 10
        var minimumLeaf = 3
        var maximumDepth = 1024
        var maximumLeaves = 1024
        var missingValuePenalty = 0.0
        var categoryPenalty = 0.0
        var surrogateCount: Int?
        var additionalTrees = 10
    }

    struct Predictor {
        let column: Column
        let categorical: Bool

        var worksheetColumnNumber: Int {
            guard column.id.first == "C", let number = Int(column.id.dropFirst()), number > 0 else { return .max }
            return number
        }
    }

    struct Result {
        let report: AnalysisRun
        let fits: [Cell]
        let residuals: [Cell]
        let percentResiduals: [Cell]
        let leafIDs: [Cell]
        let sample: [Cell]
        let sampleKind: Column.Kind
    }

    private struct Observation {
        let row: Int
        let value: Double
        let weight: Double
        var rawClassWeight: Double? = nil
    }

    fileprivate enum Rule: Codable, Equatable, Sendable {
        case numeric(Int, Double)
        case treeNetNumeric(Int, Double)
        case treeNetNumericMissing(Int)
        case nativeForestNumeric(Int, Double, compareAsFloat: Bool)
        case category(Int, Set<Cell>, Set<Cell>)

        var predictor: Int {
            switch self {
            case let .numeric(predictor, _), let .treeNetNumeric(predictor, _),
                 let .treeNetNumericMissing(predictor), let .nativeForestNumeric(predictor, _, _),
                 let .category(predictor, _, _): predictor
            }
        }

        func left(_ cell: Cell, adjustsTreeNetCutoff: Bool = false) -> Bool? {
            switch self {
            case let .numeric(_, cutoff):
                return cell.number.map { $0 <= cutoff }
            case let .treeNetNumeric(_, cutoff):
                let boundary = adjustsTreeNetCutoff ? cutoff - abs(cutoff) * 1e-13 : cutoff
                return cell.number.map { $0 < boundary }
            case .treeNetNumericMissing:
                return cell.number != nil
            case let .nativeForestNumeric(_, cutoff, compareAsFloat):
                guard let value = cell.number else { return nil }
                let x = compareAsFloat ? Double(Float(value)) : value
                let c = compareAsFloat ? Double(Float(cutoff)) : cutoff
                let scale = abs(c + x)
                let difference = c - x
                return (scale == 0 ? difference : difference * (2 / scale)) > 1e-12
            case let .category(_, levels, known):
                return known.contains(cell) ? levels.contains(cell) : nil
            }
        }

        func description(_ name: String) -> String {
            switch self {
            case let .numeric(_, cutoff): "\(name) ≤ \(cutoff)"
            case let .treeNetNumeric(_, cutoff): "\(name) < \(cutoff)"
            case .treeNetNumericMissing: "\(name) заполнен"
            case let .nativeForestNumeric(_, cutoff, _): "\(name) < \(cutoff)"
            case let .category(_, levels, _):
                "\(name) ∈ {\(levels.map(CARTRegression.label).sorted().joined(separator: ", "))}"
            }
        }
    }

    fileprivate struct Surrogate: Codable, Equatable, Sendable {
        let rule: Rule
        let reversed: Bool
        var association: Double
        let improvement: Double
        var routesUnobservedCategoriesLeft: Bool? = nil
    }

    fileprivate struct Split: Codable, Equatable, Sendable {
        var rule: Rule
        let improvement: Double
        let surrogates: [Surrogate]
        let majorityLeft: Bool
        let left: Int
        let right: Int
        var reversed: Bool? = nil
        var nativeReportCutoff: Double? = nil

        func child(values: [[Cell]], row: Int, categoricalLevels: [Set<Cell>?]? = nil,
                   adjustsTreeNetCutoff: Bool = false, substitution: (predictor: Int, row: Int)? = nil) -> Int {
            func value(for predictor: Int) -> Cell {
                let position = substitution.flatMap { $0.predictor == predictor ? $0.row : nil } ?? row
                return values[predictor][position]
            }
            let primary = value(for: rule.predictor)
            if let matches = rule.left(primary, adjustsTreeNetCutoff: adjustsTreeNetCutoff) {
                return matches != (reversed == true) ? left : right
            }
            // LSE assigns a known category absent from this node to the left child.
            if categoricalLevels?[rule.predictor]?.contains(primary) == true { return left }
            for surrogate in surrogates {
                let observed = value(for: surrogate.rule.predictor)
                if let matches = surrogate.rule.left(observed) {
                    return matches != surrogate.reversed ? left : right
                }
                // New categorical surrogates assign unused levels left. Scoring validates the domain first.
                if surrogate.routesUnobservedCategoriesLeft == true && observed != .missing { return left }
            }
            return majorityLeft ? left : right
        }
    }

    fileprivate struct Node: Codable, Equatable, Sendable {
        let center: Double
        let loss: Double
        let count: Int
        var split: Split?
        var classProbabilities: [Double]? = nil
        var empiricalClassProbabilities: [Double]? = nil
        var partialDependenceLeftWeight: Double? = nil
    }

    private struct Subtree {
        let alpha: Double
        let cut: Set<Int>
        let leaves: Int

        func node(in nodes: [Node], values: [[Cell]], row: Int, categoricalLevels: [Set<Cell>?]? = nil,
                  adjustsTreeNetCutoff: Bool = false, substitution: (predictor: Int, row: Int)? = nil) -> Int {
            var node = 0
            while !cut.contains(node), let split = nodes[node].split {
                node = split.child(values: values, row: row, categoricalLevels: categoricalLevels,
                                   adjustsTreeNetCutoff: adjustsTreeNetCutoff, substitution: substitution)
            }
            return node
        }
    }

    private struct Candidate {
        let rule: Rule
        let improvement: Double
    }

    struct Score {
        let mean: Double
        let uncertainty: Double
    }

    enum Output: String, CaseIterable, Codable, Hashable, Sendable {
        case fit = "SFIT", residual = "SRESID", percentResidual = "SPRESID", leaf = "STNID", sample = "SSAMPLE"
    }

    struct Destination: Codable, Equatable, Sendable {
        let output: Output
        let name: String
    }

    public struct Alternative: Identifiable, Sendable {
        public let offset: Int
        public let terminalNodes: Int
        public var id: Int { offset }
    }

    public struct PredictionInput: Codable, Equatable, Sendable {
        public let name: String
        public let kind: Column.Kind?
        let categorical: Bool
        let levels: Set<Cell>?
    }

    struct PredictionTarget: Codable, Equatable, Sendable {
        let objectID: Int
        let offset: Int
    }

    struct Prediction {
        let fit: Cell
        let terminalNode: Cell
        var classProbabilities: [Double]? = nil
    }

    enum ClassOutput: Codable, Equatable, Hashable, Sendable {
        case predicted, leaf, probability(Int), odds, sample
    }

    struct ClassDestination: Codable, Equatable, Sendable {
        let output: ClassOutput
        let name: String
    }

    struct ClassificationArchive: Codable, Equatable, Sendable {
        let classes: [Cell]
        let event: Int
        let baseline: Double
        var destinations: [ClassDestination] = []
        var importancePercent: Double? = nil
        var terminalReports: TerminalStatisticsOptions? = nil
        var errorReports: ClassificationReportOptions? = nil

        var responseKind: Column.Kind { classes.first?.number == nil ? .text : .numeric }

        var probabilityOrder: [Int] { classes.count == 2 ? [event, 1 - event] : Array(classes.indices) }

        func probabilityName(_ index: Int, offset: Int? = nil) -> String {
            let variant = offset.map { "[\($0)]" } ?? ""
            if classes.count == 2 { return (index == event ? "PEvent" : "PNonEvent") + variant }
            return "PClass\(variant)(\(classes[index].text))"
        }

        func cell(_ output: ClassOutput, prediction: Prediction) -> Cell {
            switch output {
            case .predicted: return prediction.fit
            case .leaf: return prediction.terminalNode
            case .probability(let index): return prediction.classProbabilities.map { .number($0[index]) } ?? .missing
            case .odds:
                guard let p = prediction.classProbabilities?[event], p < 1 else { return .missing }
                let value = p / (1 - p)
                return value.isFinite ? .number(value) : .missing
            case .sample: return .missing
            }
        }
    }

    static func importedClassification(_ document: MinitabCARTClassification.Archive.Content,
                                       objectID: Int, rowCount: Int) throws -> StoredSequence {
        let invalid = MinitabCARTClassification.invalid
        let predictors = document.variables.predictors.sorted { $0.user_predictor_order < $1.user_predictor_order }
        let classes = document.variables.target.classes.map(\.cell)
        guard (1...2048).contains(predictors.count), (2...100).contains(classes.count),
              predictors.enumerated().allSatisfy({ $0 == $1.user_predictor_order }),
              Set(predictors.map(\.scoring_index)) == Set(predictors.indices) else { throw invalid }
        let levels = predictors.map { $0.classes?.map(\.cell) }
        let inputs = try zip(predictors, levels).map { predictor, values -> PredictionInput in
            guard let kind = Column.Kind(rawValue: predictor.data_type), kind != .dateSerial else { throw invalid }
            if predictor.type == "continuous", kind == .numeric, values == nil {
                return .init(name: predictor.name, kind: kind, categorical: false, levels: nil)
            }
            guard predictor.type == "categorical", let values, !values.isEmpty,
                  Set(values).count == values.count,
                  values.allSatisfy({ $0.number?.isFinite != false && (($0.number == nil) == (kind == .text)) })
            else { throw invalid }
            return .init(name: predictor.name, kind: kind, categorical: true, levels: Set(values))
        }
        var scoringOrder = [Int](repeating: 0, count: predictors.count)
        for (index, predictor) in predictors.enumerated() { scoringOrder[predictor.scoring_index] = index }
        func rule(_ split: MinitabCARTClassification.Split) throws -> Rule {
            guard scoringOrder.indices.contains(split.predictor_index), split.improvement.isFinite else { throw invalid }
            let index = scoringOrder[split.predictor_index]
            if let threshold = split.split_value, threshold.isFinite, !inputs[index].categorical {
                // The native CART scorer includes a relative tolerance on the left branch.
                let boundary = threshold + abs(threshold) * 1e-14
                guard boundary.isFinite else { throw invalid }
                return .numeric(index, boundary)
            }
            guard let values = levels[index], let directions = split.split_class_directions,
                  values.count == directions.count else { throw invalid }
            let left = zip(values, directions).compactMap { $1 == "left" ? $0 : nil }
            let known = zip(values, directions).compactMap { ["left", "right"].contains($1) ? $0 : nil }
            return .category(index, Set(left), Set(known))
        }
        let tree = document.tree
        guard (1...2047).contains(tree.nodes.count), (1...1024).contains(tree.pruning_sequence.count) else { throw invalid }
        let nodes = try tree.nodes.sorted { $0.index < $1.index }.enumerated().map { index, item -> Node in
            guard item.index == index else { throw invalid }
            var node = Node(center: Double(item.predicted_target_class_index), loss: 0, count: item.records_count.training.records_count,
                            classProbabilities: item.effectiveness.training.map(\.class_probability),
                            empiricalClassProbabilities: item.effectiveness.training.map(\.class_probability))
            if let split = item.split {
                guard let left = item.left_child_node_index, let right = item.right_child_node_index,
                      left > index, right > index, tree.nodes.indices.contains(left), tree.nodes.indices.contains(right),
                      ["left", "right"].contains(item.default_direction) else { throw invalid }
                let surrogates = try (item.surrogates ?? []).map {
                    Surrogate(rule: try rule($0), reversed: $0.reversed_sense,
                              association: $0.association ?? 0, improvement: $0.improvement)
                }
                node.split = try Split(rule: rule(split), improvement: split.improvement, surrogates: surrogates,
                                       majorityLeft: item.default_direction == "left", left: left, right: right,
                                       reversed: split.reversed_sense, nativeReportCutoff: split.split_value)
            } else if item.left_child_node_index != nil || item.right_child_node_index != nil {
                throw invalid
            }
            return node
        }
        let children = nodes.compactMap(\.split).flatMap { [$0.left, $0.right] }
        guard children.count == nodes.count - 1, Set(children).count == children.count else { throw invalid }
        func counts(_ data: MinitabCARTClassification.Variant.Performance.Success) throws -> [Int: Int] {
            let matrix = data.probability_unweighted.unweighted_matrix.value
            guard matrix.count == classes.count, matrix.allSatisfy({ $0.count == classes.count }) else { throw invalid }
            return Dictionary(uniqueKeysWithValues: matrix.joined().enumerated().compactMap { key, value in
                value == 0 ? nil : (key, value)
            })
        }
        func weightedCounts(_ data: MinitabCARTClassification.Variant.Performance.Success) throws -> [Int: Double]? {
            // The outer probability_weighted branch also adjusts for class proportions.
            // The confusion report uses case weights, without that adjustment.
            guard let matrix = data.probability_unweighted.weighted_matrix?.value else { return nil }
            guard matrix.count == classes.count, matrix.allSatisfy({ $0.count == classes.count }),
                  matrix.joined().allSatisfy({ $0.isFinite && $0 >= 0 }) else { throw invalid }
            guard matrix != data.probability_unweighted.unweighted_matrix.value.map({ $0.map(Double.init) }) else { return nil }
            return Dictionary(uniqueKeysWithValues: matrix.joined().enumerated().compactMap { key, value in
                value == 0 ? nil : (key, value)
            })
        }
        let terminalOptions = document.metadata.tables.flatMap { display -> TerminalStatisticsOptions? in
            let count = display.effective_table == true ? max(1, display.effective_value ?? 5) : nil
            let criteria = display.criteria_table == true ? max(1, display.criteria_terminal_nodes ?? 5) : nil
            guard count != nil || criteria != nil else { return nil }
            return .init(count: count, criteriaCount: criteria, selection: .init(rawValue: display.terminal_node_type ?? 1) ?? .best)
        }
        let caseWeights = tree.nodes.sorted { $0.index < $1.index }.map {
            let count = $0.records_count.training
            return count.weighted_records_count ?? Double(count.records_count)
        }
        var cuts = Set<Int>()
        let event = document.model_information.event_index ?? classes.count - 1
        let classPanels = classes.count == 2 ? [event] : Array(classes.indices)
        let variants = try tree.pruning_sequence.map { entry -> StoredVariant in
            let terminals = Set(entry.terminal_node_indicies)
            guard terminals.count == entry.terminal_node_indicies.count,
                  terminals.allSatisfy(nodes.indices.contains) else { throw invalid }
            let newCuts = Set(terminals.filter { nodes[$0].split != nil }).subtracting(cuts)
            cuts.formUnion(newCuts)
            let visited = active(nodes: nodes, cut: cuts)
            guard Set(visited.filter { cuts.contains($0) || nodes[$0].split == nil }) == terminals,
                  Set(visited.filter { !cuts.contains($0) && nodes[$0].split != nil }) == Set(entry.split_node_indicies)
            else { throw invalid }
            let measures = entry.model_performance
            var importance: [Double]?
            if let saved = entry.important_predictors {
                var values = Array(repeating: 0.0, count: predictors.count)
                var seen = Set<Int>()
                for item in saved {
                    guard scoringOrder.indices.contains(item.predictor_index), seen.insert(item.predictor_index).inserted,
                          (0...100).contains(item.value) else { throw invalid }
                    values[scoringOrder[item.predictor_index]] = item.value
                }
                importance = values
            }
            let diagnostics = try classPanels.enumerated().map { panel, classIndex in
                func groups(_ gains: [MinitabCARTClassification.Variant.Performance.Gain]?) throws -> [CARTClassificationDiagnostics.Bucket]? {
                    guard let group = gains?.first(where: { $0.target_class_index == classIndex }) else { return nil }
                    let weights = group.sum_of_weights_in_bin
                    let rates = group.mean_target_in_bin
                    guard weights.count == rates.count, weights.count <= rowCount else { throw invalid }
                    // The archive records groups in decreasing score order without saving their thresholds.
                    return try zip(weights, rates).enumerated().compactMap { index, pair in
                        let (weight, rate) = pair
                        guard weight.isFinite, weight >= 0, (0...1).contains(rate) else { throw invalid }
                        guard weight > 0 else { return nil }
                        let events = weight * rate
                        return .init(probability: 1 - Double(index) / Double(weights.count), events: events, nonevents: weight - events)
                    }
                }
                func roc(_ areas: [Double]?) -> CARTClassificationDiagnostics.ROCStatistics? {
                    guard let areas, areas.indices.contains(panel), (0...1).contains(areas[panel]) else { return nil }
                    return .init(area: areas[panel], variance: nil)
                }
                return CARTClassificationDiagnostics.Comparison(
                    training: try groups(measures.gains?.training) ?? [], validation: try groups(measures.gains?.test),
                    trainingROC: roc(measures.area_under_roc?.training), validationROC: roc(measures.area_under_roc?.test))
            }
            func interval(_ lower: Double?, _ upper: Double?) -> ClosedRange<Double>? {
                guard let lower, let upper, (0...1).contains(lower), (lower...1).contains(upper) else { return nil }
                return lower...upper
            }
            let confidence = measures.confidence_interval
            return StoredVariant(newCuts: newCuts.sorted(), leaves: terminals.count,
                                 training: [measures.relative_error.training], validation: measures.relative_error.test.map { [$0] } ?? [],
                                 trainingCounts: try counts(measures.prediction_success.training),
                                 validationCounts: try measures.prediction_success.test.map(counts), classDiagnostics: diagnostics,
                                 trainingLogLoss: classes.count == 2 ? measures.average_log_likelihood?.training : nil,
                                 validationLogLoss: classes.count == 2 ? measures.average_log_likelihood?.test : nil,
                                 nativeReport: .init(importance: importance, minimumTerminalNodeSize: entry.minimum_terminal_node_size,
                                                     trainingLift: measures.lift?.training, validationLift: measures.lift?.test,
                                                     trainingInterval: interval(confidence?.lower?.training, confidence?.upper?.training),
                                                     validationInterval: interval(confidence?.lower?.test, confidence?.upper?.test)),
                                 terminalWeights: terminalOptions.map { _ in
                                     Dictionary(uniqueKeysWithValues: terminals.map { ($0, caseWeights[$0]) })
                                 },
                                 weightedTrainingCounts: try weightedCounts(measures.prediction_success.training),
                                 weightedValidationCounts: try measures.prediction_success.test.flatMap(weightedCounts))
        }
        let baseline = 1 - (nodes.first?.classProbabilities?.max() ?? 0)
        let options = try importedErrorReportOptions(document, variants: variants, classCount: classes.count)
        let classification = ClassificationArchive(classes: classes, event: event, baseline: baseline, terminalReports: terminalOptions, errorReports: options)
        let graphs = document.metadata.graphs
        var curves = Set<CARTClassificationCurve>()
        if graphs?.roc_curve == true { curves.insert(.roc) }
        if graphs?.gain_chart == true { curves.insert(.gain) }
        if graphs?.lift_chart == true { curves.insert(.cumulativeLift) }
        let result = StoredSequence(objectID: objectID, nodes: nodes, predictorNames: inputs.map(\.name), variants: variants,
                                    optimal: tree.optimal_pruning_sequence_index, rowCount: rowCount, rows: [], sample: nil,
                                    sampleKind: .numeric, predictorProfile: inputs, nativeCurves: curves,
                                    nativeCostPlotRequested: graphs?.relative_cost_graph == true,
                                    nativeImportancePercent: graphs?.importance_chart == true ? (graphs?.importance_value ?? 100) : -1,
                                    classification: classification)
        try result.validate()
        return result
    }

    private static func importedErrorReportOptions(_ document: MinitabCARTClassification.Archive.Content,
                                                   variants: [StoredVariant], classCount: Int) throws -> ClassificationReportOptions? {
        guard let method = document.model_information.method else { return nil }
        let validationType = method.model_validation?.type
        let holdout = validationType == "test_variable" || validationType == "test_percent"
        let display = document.metadata.tables
        let probability = method.node_splitting == "class_probability"
        var options = ClassificationReportOptions(
            confusion: !probability && (display?.confusion_table ?? true),
            misclassification: !probability && (display?.misclassification_table ?? true),
            rates: Set(zip(ClassificationErrors.Rate.allCases, [
                display?.true_positive, display?.false_positive, display?.false_negative, display?.true_negative,
            ]).compactMap { $1 == false ? nil : $0 }), holdout: holdout
        )
        if variants.contains(where: { $0.weightedTrainingCounts != nil || $0.weightedValidationCounts != nil }) {
            options.weightScale = 1
        }
        if let matrix = method.misclassification_cost_matrix?.value {
            guard matrix.count == classCount, matrix.allSatisfy({ $0.count == classCount }) else { throw MinitabCARTClassification.invalid }
            for actual in matrix.indices {
                for predicted in matrix[actual].indices where predicted != actual {
                    let cost = matrix[actual][predicted]
                    guard cost.isFinite, cost > 0 else { throw MinitabCARTClassification.invalid }
                    if cost != 1 { options.overrides[actual * classCount + predicted] = cost }
                }
            }
        }
        let prior = method.prior_probabilities
        if let saved = prior?.probabilities_for_classes, !saved.isEmpty {
            options.priors = saved
        } else if prior?.type == "frequencies", let reference = variants.first {
            var counts = reference.weightedTrainingCounts ?? reference.trainingCounts?.mapValues(Double.init) ?? [:]
            if holdout, let check = reference.weightedValidationCounts ?? reference.validationCounts?.mapValues(Double.init) {
                counts.merge(check, uniquingKeysWith: +)
            }
            var totals = Array(repeating: 0.0, count: classCount)
            for (index, value) in counts { totals[index % classCount] += value }
            let total = totals.reduce(0, +)
            guard total.isFinite, total > 0 else { throw MinitabCARTClassification.invalid }
            options.priors = totals.map { $0 / total }
        } else if prior == nil || prior?.type == "equal" {
            options.priors = Array(repeating: 1 / Double(classCount), count: classCount)
        } else {
            throw MinitabCARTClassification.invalid
        }
        guard options.priors.count == classCount, options.priors.allSatisfy({ (0...1).contains($0) }),
              abs(options.priors.reduce(0, +) - 1) < 1e-7 else { throw MinitabCARTClassification.invalid }
        return options
    }

    fileprivate struct StoredVariant: Codable, Equatable, Sendable {
        struct NativeReport: Codable, Equatable, Sendable {
            let importance: [Double]?
            let minimumTerminalNodeSize: Int?
            let trainingLift: Double?
            let validationLift: Double?
            let trainingInterval: ClosedRange<Double>?
            let validationInterval: ClosedRange<Double>?
        }

        let newCuts: [Int]
        let leaves: Int
        let training: [Double?]
        let validation: [Double?]
        var trainingCounts: [Int: Int]? = nil
        var validationCounts: [Int: Int]? = nil
        var classDiagnostics: [CARTClassificationDiagnostics.Comparison]? = nil
        var trainingErrorRate: Double? = nil
        var validationErrorRate: Double? = nil
        var trainingLogLoss: Double? = nil
        var validationLogLoss: Double? = nil
        var nativeReport: NativeReport? = nil
        var foldFits: [Double]? = nil
        var terminalWeights: [Int: Double]? = nil
        var weightedTrainingCounts: [Int: Double]? = nil
        var weightedValidationCounts: [Int: Double]? = nil
    }

    fileprivate struct StoredRow: Codable, Equatable, Sendable {
        let row: Int
        let leaf: Int
        let response: Double
        var weight: Double? = nil
        var isTest: Bool? = nil
        var originalWeight: Double? = nil

        private enum CodingKeys: String, CodingKey {
            case row, leaf, response, weight, isTest
            case originalWeight = "errorTableWeight"
        }
    }

    enum ResidualType: Int, Codable, Sendable {
        case regular = 1, percent = 2

        func value(_ residual: Double, response: Double) -> Double? {
            switch self {
            case .regular: residual
            case .percent: response == 0 ? nil : 100 * (residual / response)
            }
        }
    }

    struct TerminalStatisticsOptions: Codable, Equatable, Sendable {
        enum Selection: Int, Codable, Sendable {
            case best = 1, worst, both
        }

        let count: Int?
        let criteriaCount: Int?
        let selection: Selection
    }

    fileprivate struct NodePlotOptions: Codable, Equatable, Sendable {
        let response: String
        let sortByError: Bool
        let absoluteError: Bool
        // Existing projects stored this option only when the response boxplot was enabled.
        var showsResponses: Bool? = nil
        var showsErrors: Bool? = nil
        var residualType: ResidualType? = nil
        var showsFits: Bool? = nil
        var residualBoxType: ResidualType? = nil
        var largestResidualPercent: Double? = nil
        var terminalStatistics: TerminalStatisticsOptions? = nil
    }

    private struct NodePlotSample {
        var responses: [Double] = []
        var residuals: [Double] = []
        var loss = 0.0
        var weight = 0.0

        var error: Double { loss / weight }
    }

    struct StoredSequence: Codable, Equatable, Sendable {
        var objectID = 0
        var destinations: [Destination] = []
        fileprivate let nodes: [Node]
        fileprivate let predictorNames: [String]
        fileprivate let variants: [StoredVariant]
        fileprivate let optimal: Int
        fileprivate let rowCount: Int
        fileprivate let rows: [StoredRow]
        fileprivate let sample: [Cell]?
        fileprivate let sampleKind: Column.Kind
        fileprivate var predictorProfile: [PredictionInput]? = nil
        fileprivate var routesUnobservedCategoriesLeft: Bool? = nil
        fileprivate var regressionImportancePercent: Double? = nil
        fileprivate var responseBoxplotOptions: NodePlotOptions? = nil
        fileprivate var nativeCurves: Set<CARTClassificationCurve>? = nil
        fileprivate var nativeCostPlotRequested: Bool? = nil
        // nil marks older Craft projects, -1 marks a native report with the chart disabled.
        fileprivate var nativeImportancePercent: Double? = nil
        var classification: ClassificationArchive? = nil

        func restoringNativeReport(commandID: UUID, read: (Int) -> Data?) -> Self? {
            guard nativeCurves == nil || nativeCostPlotRequested == nil || nativeImportancePercent == nil || classification?.errorReports == nil,
                  let data = read(objectID),
                  let (sourceID, updated) = try? MinitabCARTClassification.model(from: data, objectID: objectID, rowCount: rowCount),
                  sourceID == commandID else { return nil }
            return updated
        }

        var nativeCostPlotTable: MinitabProjectTable? {
            guard nativeCostPlotRequested == true, variants.indices.contains(optimal) else { return nil }
            let usesValidation = variants.contains { !($0.validation.isEmpty) }
            let costs = variants.reversed().map { variant in
                (leaves: variant.leaves, cost: (usesValidation ? variant.validation : variant.training).first ?? nil)
            }
            return CARTRegression.classificationCostPlotTable(costs, optimalLeaves: variants[optimal].leaves,
                                                              baseline: 1, usesValidation: usesValidation)
        }

        var nativeImportancePlotTable: MinitabProjectTable? {
            nativeImportancePlotTable(index: optimal)
        }

        private func nativeImportancePlotTable(index: Int) -> MinitabProjectTable? {
            guard let percent = nativeImportancePercent, variants.indices.contains(index),
                  let values = variants[index].nativeReport?.importance, values.count == predictorNames.count else { return nil }
            let ordered = values.indices.sorted { values[$0] == values[$1] ? $0 < $1 : values[$0] > values[$1] }
            return CARTRegression.importancePlotTable(
                ordered.map { [.text(predictorNames[$0]), .number(values[$0])] }, percent: percent
            )
        }

        private var scoringInputs: [PredictionInput] {
            if let predictorProfile { return predictorProfile }
            // Projects created before scoring was available contain the rules but no predictor profile.
            var inferred = predictorNames.map { PredictionInput(name: $0, kind: nil, categorical: false, levels: nil) }
            for node in nodes {
                guard let split = node.split else { continue }
                for rule in [split.rule] + split.surrogates.map(\.rule) {
                    let index = rule.predictor
                    switch rule {
                    case .numeric, .treeNetNumeric, .treeNetNumericMissing, .nativeForestNumeric:
                        inferred[index] = PredictionInput(name: predictorNames[index], kind: .numeric, categorical: false, levels: nil)
                    case let .category(_, _, known):
                        let kind: Column.Kind = known.contains { cell in
                            if case .text = cell { return true }
                            return false
                        } ? .text : .numeric
                        inferred[index] = PredictionInput(name: predictorNames[index], kind: kind, categorical: true, levels: nil)
                    }
                }
            }
            return inferred
        }

        var predictionInputs: [PredictionInput] {
            let inputs = scoringInputs
            return inputs.filter { !$0.categorical } + inputs.filter(\.categorical)
        }

        func restoringPredictorRoles(_ inferredRoles: @autoclosure () -> [Bool]?) -> StoredSequence {
            guard predictorProfile == nil, let roles = inferredRoles(), roles.count == predictorNames.count else { return self }
            var restored = self
            restored.predictorProfile = zip(scoringInputs, roles).map { input, categorical in
                PredictionInput(name: input.name, kind: categorical ? input.kind : .numeric,
                                categorical: categorical, levels: nil)
            }
            return restored
        }

        func predict(_ columns: [[Cell]], at offset: Int, cancellation: () throws -> Void) throws -> [Prediction] {
            let index = try variantIndex(offset)
            let inputs = scoringInputs
            let positions = inputs.indices.filter { !inputs[$0].categorical } + inputs.indices.filter { inputs[$0].categorical }
            guard columns.count == inputs.count, let rowCount = columns.first?.count, rowCount > 0,
                  rowCount <= WorkbookReading.maxCells / columns.count, columns.allSatisfy({ $0.count == rowCount }) else {
                throw SigmaError.invalid("Укажите все предикторы CART. Их столбцы должны иметь одинаковое число строк.")
            }
            var values = columns
            for (position, column) in zip(positions, columns) {
                let input = inputs[position]
                for (row, cell) in column.enumerated() {
                    if row.isMultiple(of: 4096) { try cancellation() }
                    let validType: Bool = switch cell {
                    case .missing: true
                    case .number(let value): input.kind != .text && value.isFinite
                    case .text: input.kind != .numeric
                    }
                    guard validType, cell == .missing || input.levels?.contains(cell) != false else {
                        throw SigmaError.invalid("Проверьте значение предиктора «\(input.name)» в строке \(row + 1).")
                    }
                }
                values[position] = column
            }
            let tree = Subtree(alpha: 0, cut: Set(variants[...index].flatMap(\.newCuts)), leaves: variants[index].leaves)
            let categoricalLevels = routesUnobservedCategoriesLeft == true ? inputs.map(\.levels) : nil
            let numbers = classification.map { _ in nodeNumbers(in: nodes, cut: tree.cut) }
            return try (0..<rowCount).map { row in
                if row.isMultiple(of: 4096) { try cancellation() }
                let leaf = tree.node(in: nodes, values: values, row: row, categoricalLevels: categoricalLevels)
                return prediction(at: leaf, number: numbers?[leaf] ?? leaf + 1)
            }
        }

        private func prediction(at leaf: Int, number: Int) -> Prediction {
            let node = nodes[leaf]
            let fit = classification.map { $0.classes[Int(node.center)] } ?? .number(node.center)
            return Prediction(fit: fit, terminalNode: .number(Double(number)), classProbabilities: node.classProbabilities)
        }

        var alternatives: [Alternative] {
            variants.indices.map { Alternative(offset: optimal - $0, terminalNodes: variants[$0].leaves) }
        }

        func validate() throws {
            let invalid = SigmaError.invalid("Повреждено сохранённое дерево CART.")
            let classDestinations = classification?.destinations ?? []
            let hasSample = classification == nil ? destinations.contains { $0.output == .sample }
                : classDestinations.contains { $0.output == .sample }
            guard objectID > 0, (1...2047).contains(nodes.count), variants.indices.contains(optimal),
                  (1...1024).contains(variants.count), (1...2048).contains(predictorNames.count),
                  predictorProfile.map({ $0.map(\.name) == predictorNames && $0.allSatisfy { $0.kind == .numeric || $0.categorical && $0.kind == .text } }) ?? true,
                  (1...WorkbookReading.maxCells).contains(rowCount), rows.count <= rowCount,
                  sample.map({ $0.count == rowCount }) ?? true,
                  Set(destinations.map(\.output)).count == destinations.count,
                  !destinations.contains(where: { $0.name.isEmpty }),
                  hasSample == (sample != nil) else { throw invalid }
            if let classification {
                let classes = classification.classes
                guard destinations.isEmpty, predictorProfile != nil, classes.count >= 2,
                      classes.count <= rowCount, classes.count <= WorkbookReading.maxCells / rowCount,
                      Set(classes).count == classes.count, classes.indices.contains(classification.event),
                      classes.allSatisfy({ $0 != .missing && $0.number?.isFinite != false
                          && ($0.number == nil) == (classification.responseKind == .text) }),
                      (0..<1).contains(classification.baseline),
                      Set(classDestinations.map(\.output)).count == classDestinations.count,
                      classDestinations.allSatisfy({ item in
                          guard !item.name.isEmpty else { return false }
                          switch item.output {
                          case .probability(let index): return classes.indices.contains(index)
                          case .odds: return classes.count == 2
                          default: return true
                          }
                      }) else { throw invalid }
            }
            var children = Set<Int>()
            for (index, node) in nodes.enumerated() {
                guard node.count > 0, node.count <= rowCount else { throw invalid }
                if let classification {
                    guard let center = Int(exactly: node.center), classification.classes.indices.contains(center),
                          let probabilities = node.classProbabilities, probabilities.count == classification.classes.count,
                          probabilities.allSatisfy({ (0...1).contains($0) }),
                          abs(probabilities.reduce(0, +) - 1) < 1e-7 else { throw invalid }
                }
                if let split = node.split {
                    guard split.left > index, split.right > index, nodes.indices.contains(split.left),
                          nodes.indices.contains(split.right), children.insert(split.left).inserted,
                          children.insert(split.right).inserted, predictorNames.indices.contains(split.rule.predictor),
                          split.surrogates.allSatisfy({ predictorNames.indices.contains($0.rule.predictor) }) else { throw invalid }
                }
            }
            guard children.count == nodes.count - 1,
                  rows.allSatisfy({ row in
                      (0..<rowCount).contains(row.row) && nodes.indices.contains(row.leaf) && nodes[row.leaf].split == nil
                          && row.response.isFinite && (row.weight.map { $0.isFinite && $0 > 0 } ?? true)
                          && (row.originalWeight.map { $0.isFinite && $0 > 0 } ?? true)
                  }),
                  Set(rows.map(\.row)).count == rows.count else { throw invalid }
            let cuts = variants.flatMap(\.newCuts)
            let width = classification == nil ? 5 : 1
            func validDiagnostics(_ variant: StoredVariant) -> Bool {
                guard let diagnostics = variant.classDiagnostics else { return true }
                guard let classification else { return false }
                let panels = classification.classes.count == 2 ? 1 : classification.classes.count
                return diagnostics.count == panels && diagnostics.allSatisfy { $0.valid(rowCount: rowCount) }
            }
            func validLogLoss(_ variant: StoredVariant) -> Bool {
                guard let training = variant.trainingLogLoss else { return variant.validationLogLoss == nil }
                return classification?.classes.count == 2 && training.isFinite && training >= 0
                    && (variant.validationLogLoss.map { !variant.validation.isEmpty && $0.isFinite && $0 >= 0 } ?? true)
            }
            func validCounts(_ counts: [Int: Int]?) -> Bool {
                guard let classification else { return counts == nil }
                guard let counts else { return false }
                let size = classification.classes.count * classification.classes.count
                var total = 0
                for (key, count) in counts {
                    guard (0..<size).contains(key), count > 0, count <= rowCount - total else { return false }
                    total += count
                }
                return total > 0
            }
            guard cuts.allSatisfy({ nodes.indices.contains($0) && nodes[$0].split != nil }), Set(cuts).count == cuts.count,
                  variants.allSatisfy({ $0.leaves > 0 && $0.leaves <= (nodes.count + 1) / 2
                      && $0.training.count == width && ($0.validation.isEmpty || $0.validation.count == width)
                      && validCounts($0.trainingCounts) && validDiagnostics($0) && validLogLoss($0)
                      && ($0.foldFits.map { fits in
                          classification == nil && responseBoxplotOptions != nil
                              && !rows.isEmpty && fits.count == rows.count && fits.allSatisfy(\.isFinite)
                      } ?? true)
                      && ($0.validation.isEmpty ? $0.validationCounts == nil : validCounts($0.validationCounts)) }),
                  zip(variants, variants.dropFirst()).allSatisfy({ $0.0.leaves > $0.1.leaves }) else { throw invalid }
        }

        private func leafTargets(cutting cuts: Set<Int>) -> [Int] {
            var leaves = Array(nodes.indices)
            for (index, node) in nodes.enumerated() {
                if let split = node.split, cuts.contains(index) || leaves[index] != index {
                    leaves[split.left] = leaves[index]
                    leaves[split.right] = leaves[index]
                }
            }
            return leaves
        }

        fileprivate func regressionDiagnostics(cutting cuts: Set<Int>, foldFits: [Double]?, cancellation: () throws -> Void)
            throws -> (graphs: [MinitabProjectGraph], errorTable: MinitabProjectTable?) {
            let plots = try nodePlots(cutting: cuts, cancellation: cancellation)
            guard let options = responseBoxplotOptions,
                  options.showsFits == true || options.residualBoxType != nil || options.largestResidualPercent != nil else {
                return (plots, nil)
            }
            let targets = leafTargets(cutting: cuts)
            var training: [MinitabProjectGraph.ResidualScatter.Point] = []
            var validation: [MinitabProjectGraph.ResidualScatter.Point] = []
            var trainingWeights: [Double] = [], validationWeights: [Double] = []
            for (index, row) in rows.enumerated() {
                if index.isMultiple(of: 4096) { try cancellation() }
                let fit = nodes[targets[row.leaf]].center
                if row.isTest == true {
                    validation.append(.init(x: row.response, y: fit))
                    if let weight = row.originalWeight { validationWeights.append(weight) }
                } else {
                    training.append(.init(x: row.response, y: fit))
                    if let weight = row.originalWeight { trainingWeights.append(weight) }
                    if let foldFits {
                        validation.append(.init(x: row.response, y: foldFits[index]))
                        if let weight = row.originalWeight { validationWeights.append(weight) }
                    }
                }
            }
            var samples = [MinitabProjectGraph.XY.Series(label: "Обучение", points: training)]
            if !validation.isEmpty {
                samples.append(.init(label: foldFits == nil ? "Тестовая выборка" : "Кросс-валидация", points: validation))
            }
            var diagnostics: [MinitabProjectGraph] = []
            if options.showsFits == true {
                var graph = MinitabProjectGraph(title: CARTRegression.fitsPlotTitle)
                graph.xy = .init(xAxis: options.response, yAxis: "Прогноз · \(options.response)", series: samples,
                                 connected: false, equalityLine: true, separatePanels: true)
                diagnostics.append(graph)
            }
            if let residualType = options.residualBoxType {
                let groups: [MinitabProjectGraph.Boxplot.Group] = samples.compactMap { sample in
                    let values = sample.points.compactMap { point -> Double? in
                        guard let value = residualType.value(point.x - point.y, response: point.x), value.isFinite else { return nil }
                        return value
                    }
                    guard let summary = BoxPlotSummary.fit(values, whiskersAtObservations: true) else { return nil }
                    return .init(label: sample.label, count: values.count, summary: summary, observations: values)
                }
                if !groups.isEmpty {
                    var graph = MinitabProjectGraph(title: CARTRegression.residualBoxPlotTitle)
                    let axis = residualType == .percent ? "Остатки, %" : "Остатки · \(options.response)"
                    graph.boxplots = [.init(categoryAxis: "Выборка", valueAxis: axis, panels: [.init(label: "", groups: groups)])]
                    diagnostics.append(graph)
                }
            }
            guard diagnostics.allSatisfy(\.isValid) else { throw Statistics.rangeError }
            let weights = trainingWeights.isEmpty ? nil : validation.isEmpty ? [trainingWeights] : [trainingWeights, validationWeights]
            let table = try options.largestResidualPercent.map {
                try MARSPercentError.table(samples, weights: weights, percent: $0, section: CARTRegression.title,
                                           cancellation: cancellation)
            }
            return (diagnostics + plots, table)
        }

        fileprivate func terminalTables(cutting cuts: Set<Int>,
                                            cancellation: () throws -> Void) throws -> [MinitabProjectTable] {
            guard let options = responseBoxplotOptions, let request = options.terminalStatistics else { return [] }
            let targets = leafTargets(cutting: cuts)
            let numbers = nodeNumbers(in: nodes, cut: cuts)
            var training: [Int: [StoredRow]] = [:], test: [Int: [StoredRow]] = [:]
            for row in rows {
                if row.row.isMultiple(of: 4096) { try cancellation() }
                let leaf = targets[row.leaf]
                if row.isTest == true { test[leaf, default: []].append(row) }
                else { training[leaf, default: []].append(row) }
            }

            func measures(_ sample: [StoredRow], fit: Double) throws -> [Cell] {
                guard let first = sample.first else { return [.number(0), .missing, .missing, .missing, .missing] }
                let mass = sample.reduce(0.0) { $0 + ($1.weight ?? 1) }
                let count = sample.reduce(0.0) { $0 + ($1.originalWeight ?? 1) }
                let mean = first.response + sample.reduce(0.0) {
                    $0 + ($1.response - first.response) * (($1.weight ?? 1) / mass)
                }
                var variance = 0.0, mse = 0.0, mad = 0.0, mape = 0.0, nonzeroMass = 0.0
                for row in sample {
                    let weight = (row.weight ?? 1) / mass
                    let centered = row.response - mean
                    let residual = abs(row.response - fit)
                    variance += (weight * centered) * centered
                    mse += (weight * residual) * residual
                    mad += weight * residual
                    if row.response != 0 {
                        mape += weight * (residual / abs(row.response))
                        nonzeroMass += weight
                    }
                }
                guard [count, variance, mse, mad, mape].allSatisfy(\.isFinite) else { throw Statistics.rangeError }
                return [.number(count), .number(sqrt(variance)), .number(mse), .number(mad),
                        nonzeroMass > 0 ? .number(mape / nonzeroMass) : .missing]
            }

            let candidates = try training.keys.sorted { numbers[$0] < numbers[$1] }.map { leaf in
                try cancellation()
                let fit = nodes[leaf].center
                let values = try measures(training[leaf] ?? [], fit: fit)
                let testValues = test.isEmpty || request.count == nil ? [] : try measures(test[leaf] ?? [], fit: fit)
                let row: [Cell] = [.number(Double(numbers[leaf])), .number(fit)] + values + testValues
                return (leaf: leaf, row: row)
            }
            let errorColumn = options.absoluteError ? 5 : 4
            let measures = ["N", "Ст. откл.", "MSE", "MAD", "MAPE"]
            let columns = test.isEmpty ? measures : ["Обучение", "Тест"].flatMap { label in measures.map { "\(label) · \($0)" } }

            let parents = request.criteriaCount == nil ? [:] : terminalParents(cutting: cuts)

            func tables(worst: Bool) -> [MinitabProjectTable] {
                let count = max(request.count ?? 0, request.criteriaCount ?? 0)
                let byError = candidates.sorted {
                    let left = $0.row[errorColumn].number ?? 0, right = $1.row[errorColumn].number ?? 0
                    return worst ? left > right : left < right
                }
                var ranked: [(leaf: Int, row: [Cell])] = []
                var from = byError.startIndex
                while from < byError.endIndex, ranked.count < count {
                    let boundary = byError[from].row[errorColumn].number ?? 0
                    let next = byError.indices.dropFirst(from + 1).first { index in
                        let error = byError[index].row[errorColumn].number ?? 0
                        return abs(boundary - error) > 1e-12 * max(1, boundary, error)
                    } ?? byError.endIndex
                    let tied = byError[from..<next].sorted {
                        let leftCount = $0.row[2].number ?? 0, rightCount = $1.row[2].number ?? 0
                        if leftCount != rightCount { return leftCount > rightCount }
                        return numbers[$0.leaf] < numbers[$1.leaf]
                    }
                    ranked += tied.prefix(count - ranked.count)
                    from = next
                }
                var result: [MinitabProjectTable] = []
                if let count = request.count {
                    result.append(.init(section: CARTRegression.title,
                                        title: worst ? CARTRegression.worstTerminalStatisticsTitle : CARTRegression.bestTerminalStatisticsTitle,
                                        headers: ["Конечный узел", "Прогноз"] + columns, rows: ranked.prefix(count).map(\.row)))
                }
                if let count = request.criteriaCount {
                    let rows = ranked.prefix(count).map {
                        Array($0.row.prefix(2)) + [.text(terminalCriteria(for: $0.leaf, parents: parents))]
                    }
                    result.append(.init(section: CARTRegression.title,
                                        title: worst ? CARTRegression.worstTerminalCriteriaTitle : CARTRegression.bestTerminalCriteriaTitle,
                                        headers: ["Конечный узел", "Прогноз", "Условия по предикторам"], rows: rows))
                }
                return result
            }

            switch request.selection {
            case .best: return tables(worst: false)
            case .worst: return tables(worst: true)
            case .both: return tables(worst: false) + tables(worst: true)
            }
        }

        private func terminalParents(cutting cuts: Set<Int>) -> [Int: (node: Int, left: Bool)] {
            var parents: [Int: (node: Int, left: Bool)] = [:]
            for index in active(nodes: nodes, cut: cuts) where !cuts.contains(index) {
                if let split = nodes[index].split {
                    parents[split.left] = (index, true)
                    parents[split.right] = (index, false)
                }
            }
            return parents
        }

        private func terminalCriteria(for leaf: Int, parents: [Int: (node: Int, left: Bool)]) -> String {
            var path: [(split: Split, left: Bool)] = []
            var child = leaf
            while let parent = parents[child], let split = nodes[parent.node].split {
                path.append((split, parent.left))
                child = parent.node
            }
            var predictors: [Int] = []
            var lower: [Int: Double] = [:], upper: [Int: Double] = [:]
            var levels: [Int: Set<Cell>] = [:]
            for (split, left) in path.reversed() {
                let predictor = split.rule.predictor
                if lower[predictor] == nil && upper[predictor] == nil && levels[predictor] == nil {
                    predictors.append(predictor)
                }
                let matches = left != (split.reversed == true)
                switch split.rule {
                case let .numeric(_, boundary):
                    let cutoff = split.nativeReportCutoff ?? boundary
                    if matches { upper[predictor] = min(upper[predictor] ?? cutoff, cutoff) }
                    else { lower[predictor] = max(lower[predictor] ?? cutoff, cutoff) }
                case let .category(_, selected, known):
                    var branch = matches ? selected : known.subtracting(selected)
                    if left, routesUnobservedCategoriesLeft == true, let all = predictorProfile?[predictor].levels {
                        branch.formUnion(all.subtracting(known))
                    }
                    levels[predictor] = levels[predictor]?.intersection(branch) ?? branch
                default: break
                }
            }
            let conditions = predictors.compactMap { predictor -> String? in
                let name = predictorNames[predictor]
                if let categories = levels[predictor] {
                    let sorted = categories.sorted(by: Cell.levelPrecedes)
                    return "\(name) ∈ {\(sorted.map(\.text).joined(separator: ", "))}"
                }
                switch (lower[predictor], upper[predictor]) {
                case let (low?, high?): return "\(Cell.number(low).text) < \(name) ≤ \(Cell.number(high).text)"
                case let (low?, nil): return "\(name) > \(Cell.number(low).text)"
                case let (nil, high?): return "\(name) ≤ \(Cell.number(high).text)"
                case (nil, nil): return nil
                }
            }
            return conditions.isEmpty ? "Все наблюдения" : conditions.joined(separator: " и ")
        }

        fileprivate func classificationTerminalTables(_ variant: StoredVariant, cutting cuts: Set<Int>,
                                                       cancellation: () throws -> Void) throws -> [MinitabProjectTable] {
            guard let archive = classification, let request = archive.terminalReports,
                  let weights = variant.terminalWeights else { return [] }
            let mass = weights.values.reduce(0, +)
            let numbers = nodeNumbers(in: nodes, cut: cuts)
            guard mass.isFinite, mass > 0, weights.count == variant.leaves,
                  weights.allSatisfy({ leaf, weight in
                      nodes.indices.contains(leaf) && numbers[leaf] > 0 && (nodes[leaf].split == nil || cuts.contains(leaf))
                          && weight.isFinite && weight > 0
                          && Int(exactly: nodes[leaf].center).map(archive.classes.indices.contains) == true
                          && nodes[leaf].empiricalClassProbabilities.map {
                              $0.count == archive.classes.count && $0.allSatisfy { (0...1).contains($0) }
                          } == true
                  }) else {
                throw SigmaError.invalid("Повреждена статистика конечных узлов классификации CART.")
            }
            let parents = request.criteriaCount == nil ? [:] : terminalParents(cutting: cuts)
            let levels = archive.classes.count == 2 ? [archive.event] : Array(archive.classes.indices)
            let count = max(request.count ?? 0, request.criteriaCount ?? 0)
            var rules: [Int: String] = [:]
            var tables: [MinitabProjectTable] = []
            for worst in [false, true] {
                if worst && request.selection == .best || !worst && request.selection == .worst { continue }
                for level in levels {
                    try cancellation()
                    let candidates = weights.compactMap { leaf, weight -> (leaf: Int, weight: Double, p: Double)? in
                        guard let probability = nodes[leaf].empiricalClassProbabilities?[level] else { return nil }
                        return (leaf, weight, probability)
                    }.sorted { worst ? abs($0.p - 0.5) < abs($1.p - 0.5) : abs($0.p - 0.5) > abs($1.p - 0.5) }
                    var ranked: [(leaf: Int, weight: Double, p: Double)] = []
                    var start = 0
                    while start < candidates.count, ranked.count < count {
                        let distance = abs(candidates[start].p - 0.5)
                        let end = candidates.indices.dropFirst(start + 1).first {
                            abs(abs(candidates[$0].p - 0.5) - distance) > 1e-12
                        } ?? candidates.endIndex
                        let tied = candidates[start..<end].sorted {
                            if $0.weight != $1.weight { return $0.weight > $1.weight }
                            return numbers[$0.leaf] < numbers[$1.leaf]
                        }
                        ranked += tied.prefix(count - ranked.count)
                        start = end
                    }
                    let suffix = archive.classes.count == 2 ? "" : " · \(archive.classes[level].text)"
                    if let count = request.count {
                        let rows: [[Cell]] = ranked.prefix(count).map { entry in
                            let odds = entry.p / (1 - entry.p)
                            return [.number(Double(numbers[entry.leaf])), .number(100 * (entry.weight / mass)),
                                    .number(entry.p), .number(1 - entry.p), odds.isFinite ? .number(odds) : .missing]
                        }
                        tables.append(.init(section: CARTRegression.classificationTitle,
                                            title: (worst ? CARTRegression.worstClassificationEffectivenessTitle : CARTRegression.bestClassificationEffectivenessTitle) + suffix,
                                            headers: ["Конечный узел", "% от N", archive.classes.count == 2 ? "P(событие)" : "P(класс)",
                                                      archive.classes.count == 2 ? "P(не событие)" : "P(другие классы)", "Шансы"],
                                            rows: rows))
                    }
                    if let count = request.criteriaCount {
                        let rows: [[Cell]] = ranked.prefix(count).map { entry in
                            if rules[entry.leaf] == nil {
                                rules[entry.leaf] = terminalCriteria(for: entry.leaf, parents: parents)
                            }
                            let prediction = archive.classes[Int(nodes[entry.leaf].center)]
                            return [.number(Double(numbers[entry.leaf])), prediction, .text(rules[entry.leaf] ?? "")]
                        }
                        tables.append(.init(section: CARTRegression.classificationTitle,
                                            title: (worst ? CARTRegression.worstTerminalCriteriaTitle : CARTRegression.bestTerminalCriteriaTitle) + suffix,
                                            headers: ["Конечный узел", "Прогноз класса", "Условия по предикторам"], rows: rows))
                    }
                }
            }
            return tables
        }

        private func nodePlots(cutting cuts: Set<Int>, cancellation: () throws -> Void) throws -> [MinitabProjectGraph] {
            guard let options = responseBoxplotOptions,
                  (options.showsResponses ?? true) || options.showsErrors == true || options.residualType != nil else { return [] }
            let targets = leafTargets(cutting: cuts)
            let showsResponses = options.showsResponses ?? true
            var training: [Int: NodePlotSample] = [:], test: [Int: NodePlotSample] = [:]
            func add(_ row: StoredRow, leaf: Int, to samples: inout [Int: NodePlotSample]) {
                let weight = row.weight ?? 1
                let residual = row.response - nodes[leaf].center
                let loss = options.absoluteError ? abs(residual) : residual * residual
                if showsResponses { samples[leaf, default: .init()].responses.append(row.response) }
                if let value = options.residualType?.value(residual, response: row.response), value.isFinite {
                    samples[leaf, default: .init()].residuals.append(value)
                }
                samples[leaf, default: .init()].loss += weight * loss
                samples[leaf, default: .init()].weight += weight
            }
            for row in rows {
                if row.row.isMultiple(of: 4096) { try cancellation() }
                let leaf = targets[row.leaf]
                if row.isTest == true { add(row, leaf: leaf, to: &test) }
                else { add(row, leaf: leaf, to: &training) }
            }
            guard !training.isEmpty else { return [] }
            let numbers = nodeNumbers(in: nodes, cut: cuts)
            let ordered = training.keys.sorted { lhs, rhs in
                if options.sortByError, let left = training[lhs], let right = training[rhs] {
                    if left.error != right.error { return left.error < right.error }
                    if left.weight != right.weight { return left.weight > right.weight }
                }
                return numbers[lhs] < numbers[rhs]
            }
            let samples = test.isEmpty
                ? [("", training)]
                : [(CARTClassificationDiagnostics.trainingLabel, training), (CARTClassificationDiagnostics.validationLabel, test)]
            let layout: MinitabProjectGraph.IndividualValuePlot.PanelLayout? = samples.count == 2 ? .init(rows: 2, columns: 1) : nil
            var graphs: [MinitabProjectGraph] = []
            if showsResponses {
                let panels = try samples.map { label, data in
                    let groups: [MinitabProjectGraph.Boxplot.Group] = try ordered.compactMap { leaf in
                        try cancellation()
                        guard let values = data[leaf]?.responses,
                              let box = BoxPlotSummary.fit(values, whiskersAtObservations: true) else { return nil }
                        return .init(label: String(numbers[leaf]), count: values.count, summary: box, observations: values)
                    }
                    return MinitabProjectGraph.Boxplot.Panel(label: label, groups: groups)
                }
                let responses = rows.lazy.map(\.response)
                let range = responses.min().flatMap { low in responses.max().map { low...$0 } }
                let plot = MinitabProjectGraph.Boxplot(categoryAxis: "Конечный узел", valueAxis: options.response,
                                                      panels: panels, valueRange: range, panelLayout: layout)
                var graph = MinitabProjectGraph(title: CARTRegression.responseBoxplotTitle)
                graph.boxplots = [plot]
                graphs.append(graph)
            }
            if options.showsErrors == true {
                let metric = options.absoluteError ? "MAD" : "MSE"
                let panels = samples.map { label, data in
                    let groups: [MinitabProjectGraph.IndividualValuePlot.Group] = ordered.compactMap { leaf in
                        guard let error = data[leaf]?.error else { return nil }
                        return .init(label: String(numbers[leaf]), values: [error])
                    }
                    return MinitabProjectGraph.IndividualValuePlot.Panel(label: label, groups: groups)
                }
                let plot = MinitabProjectGraph.IndividualValuePlot(categoryAxis: "Конечный узел", valueAxis: metric,
                                                                  panels: panels, panelLayout: layout)
                var graph = MinitabProjectGraph(title: CARTRegression.terminalErrorPlotTitle)
                graph.individualValuePlots = [plot]
                graphs.append(graph)
            }
            if let residualType = options.residualType {
                let panels: [MinitabProjectGraph.IndividualValuePlot.Panel] = samples.compactMap { label, data in
                    let groups: [MinitabProjectGraph.IndividualValuePlot.Group] = ordered.compactMap { leaf in
                        guard let values = data[leaf]?.residuals, !values.isEmpty else { return nil }
                        return .init(label: String(numbers[leaf]), values: values)
                    }
                    return groups.isEmpty ? nil : .init(label: label, groups: groups)
                }
                if !panels.isEmpty {
                    let axis = residualType == .percent ? "Остаток, %" : "Остаток"
                    var lower = 0.0, upper = 0.0
                    for group in panels.lazy.flatMap(\.groups) {
                        lower = min(lower, group.values.min() ?? 0)
                        upper = max(upper, group.values.max() ?? 0)
                    }
                    let plot = MinitabProjectGraph.IndividualValuePlot(categoryAxis: "Конечный узел", valueAxis: axis,
                                                                      panels: panels, reference: 0, valueRange: lower...upper,
                                                                      panelLayout: panels.count == 2 ? layout : nil)
                    var graph = MinitabProjectGraph(title: CARTRegression.terminalResidualPlotTitle)
                    graph.individualValuePlots = [plot]
                    graphs.append(graph)
                }
            }
            guard graphs.allSatisfy(\.isValid) else { throw Statistics.rangeError }
            return graphs
        }

        private func variantIndex(_ offset: Int) throws -> Int {
            let (index, overflow) = optimal.subtractingReportingOverflow(offset)
            guard !overflow, variants.indices.contains(index) else {
                throw SigmaError.invalid("В сохранённой последовательности нет дерева с указанным смещением.")
            }
            return index
        }

        func alternative(_ offset: Int, of source: AnalysisRun, in sheet: Worksheet,
                         cancellation: () throws -> Void) throws -> (AnalysisRun, [Column]) {
            let index = try variantIndex(offset)
            let variant = variants[index]
            let cuts = Set(variants[...index].flatMap(\.newCuts))
            let tables = treeTables(nodes: nodes, cut: cuts, predictorNames: predictorNames, classes: classification?.classes ?? [])
            let summary = classification.map { classificationSummary(variant, classes: $0.classes, baseline: $0.baseline) }
                ?? summaryTable(training: variant.training, validation: variant.validation)
            var report = source
            report.id = UUID()
            report.title = classification == nil ? "Альтернативное дерево регрессии (CART)" : "Альтернативное дерево классификации (CART)"
            report.worksheet = sheet.name
            report.setCARTPredictionTarget(.init(objectID: objectID, offset: offset), classification: classification != nil)
            report.minitabGraphCommand = nil
            if source.nativeCARTClassification != nil, let classification {
                report.minitabGraphs = nil
                report.minitabOutputText = nil
                report.minitabTables = try importedClassificationTables(index: index, nodesTable: tables[0], archive: classification,
                                                                        cancellation: cancellation)
                return (report, [])
            }
            report.minitabTables = source.minitabTables?.compactMap { table in
                switch table.title {
                case "Сводка модели": return summary
                case "Узлы дерева": return tables[0]
                case "Важность предикторов": return tables[1]
                case CARTRegression.importancePlotTitle: return nil
                case CARTRegression.bestTerminalStatisticsTitle, CARTRegression.worstTerminalStatisticsTitle,
                     CARTRegression.bestTerminalCriteriaTitle, CARTRegression.worstTerminalCriteriaTitle: return nil
                case MARSPercentError.title where responseBoxplotOptions?.largestResidualPercent != nil: return nil
                case "Матрица ошибок · обучение", "Матрица ошибок · проверка":
                    guard let classification else { return table }
                    let counts = table.title == "Матрица ошибок · обучение" ? variant.trainingCounts : variant.validationCounts
                    return counts.map { classificationConfusion($0, classes: classification.classes, title: table.title ?? "") }
                case "Прогноз CART" where classification != nil: return nil
                case "Метод":
                    let rows = table.rows.map { row in
                        row.first == .text("Конечных узлов") ? [.text("Конечных узлов"), .text(String(variant.leaves))] : row
                    }
                    let value: Cell = classification == nil ? .number(Double(offset)) : .text(String(offset))
                    return .init(section: table.section, title: table.title, headers: table.headers,
                                 rows: rows + [[.text("Смещение дерева"), value]])
                case "Выбор дерева":
                    let rows = table.rows.map { row in
                        row.count == 4 ? Array(row.prefix(3)) + [row.first == .number(Double(variant.leaves)) ? .text("Да") : .missing] : row
                    }
                    return .init(section: table.section, title: table.title, headers: table.headers, rows: rows)
                default:
                    if let classification, let title = table.title,
                       CARTClassificationCurve(rawValue: title) != nil || CARTRegression.isClassificationTerminalTable(title)
                       || (classification.errorReports != nil && ClassificationErrors.titles.contains(title)) { return nil }
                    return table
                }
            }
            if let plot = CARTRegression.importancePlotTable(tables[1].rows,
                                                              percent: classification?.importancePercent ?? regressionImportancePercent) {
                report.minitabTables = (report.minitabTables ?? []) + [plot]
            }
            if let classification {
                let requested = Set((source.minitabTables ?? []).compactMap { $0.title.flatMap(CARTClassificationCurve.init(rawValue:)) })
                report.minitabTables = try (report.minitabTables ?? []) + classificationCurveTables(
                    variant, archive: classification, requested: requested, crossValidated: sampleKind == .numeric,
                    cancellation: cancellation
                )
                report.minitabTables? += try classificationTerminalTables(variant, cutting: cuts, cancellation: cancellation)
                report.minitabTables? += try classificationErrorTables(variant, archive: classification)
            }
            if responseBoxplotOptions != nil {
                let graphs = (report.minitabGraphs ?? []).filter { !CARTRegression.regressionGraphTitles.contains($0.title) }
                let diagnostics = try regressionDiagnostics(cutting: cuts, foldFits: variant.foldFits, cancellation: cancellation)
                report.minitabGraphs = graphs + diagnostics.graphs
                if let table = diagnostics.errorTable { report.minitabTables = (report.minitabTables ?? []) + [table] }
                let nodeTables = try terminalTables(cutting: cuts, cancellation: cancellation)
                if !nodeTables.isEmpty { report.minitabTables = (report.minitabTables ?? []) + nodeTables }
            }
            guard !destinations.isEmpty || classification?.destinations.isEmpty == false else { return (report, []) }
            guard sheet.rowCount == rowCount else {
                throw SigmaError.invalid("Чтобы записать результаты альтернативного дерева, восстановите исходное число строк листа.")
            }
            let leaves = leafTargets(cutting: cuts)
            var names = Set(sheet.columns.map { $0.name.lowercased() })
            func nameAtOffset(_ original: String) -> String {
                let marker = "[\(offset)]"
                let stem: String
                if classification != nil, let range = original.range(of: "[0]", options: .backwards),
                   range.upperBound == original.endIndex || (original[range.upperBound...].hasPrefix("(") && original.hasSuffix(")")) {
                    stem = original.replacingCharacters(in: range, with: marker)
                } else { stem = original + marker }
                var name = stem, suffix = 2
                while !names.insert(name.lowercased()).inserted {
                    name = "\(stem)_\(suffix)"
                    suffix += 1
                }
                return name
            }
            if let classification {
                let numbers = nodeNumbers(in: nodes, cut: cuts)
                let output = try classification.destinations.map { destination in
                    let name = nameAtOffset(destination.name)
                    if destination.output == .sample, let sample {
                        return Column(id: name, name: name, kind: sampleKind, values: sample)
                    }
                    var cells = Array(repeating: Cell.missing, count: rowCount)
                    for stored in rows {
                        if stored.row.isMultiple(of: 4096) { try cancellation() }
                        let leaf = leaves[stored.leaf]
                        cells[stored.row] = classification.cell(destination.output, prediction: prediction(at: leaf, number: numbers[leaf]))
                    }
                    let kind = destination.output == .predicted ? classification.responseKind : .numeric
                    return Column(id: name, name: name, kind: kind, values: cells)
                }
                return (report, output)
            }
            let output: [Column] = try destinations.map { destination in
                let name = nameAtOffset(destination.name)
                if destination.output == .sample, let sample {
                    return Column(id: name, name: name, kind: sampleKind, values: sample)
                }
                var cells = Array(repeating: Cell.missing, count: rowCount)
                for stored in rows {
                    if stored.row.isMultiple(of: 4096) { try cancellation() }
                    let leaf = leaves[stored.leaf]
                    let fit = nodes[leaf].center
                    let residual = stored.response - fit
                    let value: Double? = switch destination.output {
                    case .fit: fit
                    case .residual: residual
                    case .percentResidual: ResidualType.percent.value(residual, response: stored.response)
                    case .leaf: Double(leaf + 1)
                    case .sample: nil
                    }
                    if let value, value.isFinite { cells[stored.row] = .number(value) }
                }
                return Column(id: name, name: name, kind: .numeric, values: cells)
            }
            return (report, output)
        }

        private func importedClassificationTables(index: Int, nodesTable: MinitabProjectTable, archive: ClassificationArchive,
                                                  cancellation: () throws -> Void) throws -> [MinitabProjectTable] {
            var variant = variants[index]
            let classes = archive.classes
            let native = variant.nativeReport
            func transpose<Value>(_ counts: [Int: Value]?) -> [Int: Value]? {
                counts.map { source in
                    Dictionary(uniqueKeysWithValues: source.map { key, value in
                        (key % classes.count * classes.count + key / classes.count, value)
                    })
                }
            }
            // The saved matrices put predicted classes in rows.
            variant.trainingCounts = transpose(variant.trainingCounts)
            variant.validationCounts = transpose(variant.validationCounts)
            variant.weightedTrainingCounts = transpose(variant.weightedTrainingCounts)
            variant.weightedValidationCounts = transpose(variant.weightedValidationCounts)
            func errorRate(_ counts: [Int: Double]?) -> Double? {
                guard let counts else { return nil }
                let total = counts.values.reduce(0, +)
                let correct = classes.indices.reduce(0) { $0 + counts[$1 * (classes.count + 1), default: 0] }
                return total.isFinite && total > 0 ? (total - correct) / total : nil
            }
            variant.trainingErrorRate = errorRate(variant.weightedTrainingCounts ?? variant.trainingCounts?.mapValues(Double.init))
            variant.validationErrorRate = errorRate(variant.weightedValidationCounts ?? variant.validationCounts?.mapValues(Double.init))
            let modelDetails = MinitabProjectTable(section: nil, title: "Параметры дерева", headers: ["Показатель", "Значение"], rows: [
                [.text("Предикторов"), .number(Double(predictorNames.count))],
                [.text("Важных предикторов"), native?.importance.map { .number(Double($0.filter { $0 > 0 }.count)) } ?? .missing],
                [.text("Конечных узлов"), .number(Double(variant.leaves))],
                [.text("Минимальный размер конечного узла"), native?.minimumTerminalNodeSize.map { .number(Double($0)) } ?? .missing],
                [.text("Смещение дерева"), .number(Double(optimal - index))],
            ])
            // The native cost is already relative to the null risk.
            let summary = classificationSummary(variant, classes: classes, baseline: 1)
            var tables = [modelDetails, summary, nodesTable]
            if let importance = native?.importance, importance.count == predictorNames.count {
                let ordered = importance.indices.sorted { importance[$0] == importance[$1] ? $0 < $1 : importance[$0] > importance[$1] }
                tables.append(.init(section: nil, title: "Важность предикторов", headers: ["Предиктор", "Важность, %"],
                                    rows: ordered.map { [.text(predictorNames[$0]), .number(importance[$0])] }))
            }
            tables += try classificationTerminalTables(variant, cutting: Set(variants[...index].flatMap(\.newCuts)), cancellation: cancellation)
            if archive.errorReports != nil {
                tables += try classificationErrorTables(variant, archive: archive)
            } else {
                for (counts, label) in [(variant.trainingCounts, "обучение"), (variant.validationCounts, "проверка")] {
                    guard let counts else { continue }
                    tables.append(classificationConfusion(counts, classes: classes, title: "Матрица ошибок · " + label))
                }
            }
            tables.append(.init(section: nil, title: "Выбор дерева",
                                headers: ["Конечных узлов", "Обучение", "Проверка", "Выбрано"],
                                rows: variants.enumerated().map { row, item in
                                    [.number(Double(item.leaves)), (item.training.first ?? nil).map(Cell.number) ?? .missing,
                                     (item.validation.first ?? nil).map(Cell.number) ?? .missing, row == index ? .text("Да") : .missing]
                                }))
            if let nativeCostPlotTable { tables.append(nativeCostPlotTable) }
            if let table = nativeImportancePlotTable(index: index) { tables.append(table) }
            return try tables + classificationCurveTables(variant, archive: archive, requested: nativeCurves ?? [],
                                                          crossValidated: false, cancellation: cancellation)
        }
    }

    static let importancePlotTitle = "Относительная важность предикторов"

    private static func importancePlotTable(_ ordered: [[Cell]], percent: Double?) -> MinitabProjectTable? {
        guard let percent, (0...100).contains(percent) else { return nil }
        let important = ordered.prefix { ($0[1].number ?? 0) > 0 }
        let displayed = percent == 0 ? ordered[...] : important.prefix(Int(ceil(Double(important.count) * percent / 100)))
        guard !displayed.isEmpty else { return nil }
        return .init(section: nil, title: importancePlotTitle,
                     headers: ["Предиктор", "Относительная важность (%)"], rows: Array(displayed))
    }

    static func importancePlot(_ table: MinitabProjectTable) -> MinitabProjectGraph? {
        let entries: [(String, Double)] = table.rows.compactMap { row in
            guard row.count == 2, case .text(let name) = row[0], let value = row[1].number,
                  (0...100).contains(value) else { return nil }
            return (name, value)
        }
        guard table.headers.count == 2, entries.count == table.rows.count else { return nil }
        let bars = MinitabProjectGraph.Bars(categories: entries.map { $0.0 }, labels: ["Важность"],
                                            values: [entries.map { $0.1 }], categoryAxis: table.headers[0],
                                            valueAxis: table.headers[1], stacked: false, horizontal: true)
        guard bars.isValid else { return nil }
        return .init(title: importancePlotTitle, bars: bars)
    }

    static let classificationCostPlotTitle = "Стоимость ошибок по числу конечных узлов"

    static let regressionRSquaredPlotTitle = "R² по числу конечных узлов"
    static let regressionMADPlotTitle = "MAD по числу конечных узлов"
    static let responseBoxplotTitle = "Диаграмма размаха отклика по конечным узлам"
    static let terminalErrorPlotTitle = "Ошибка по конечным узлам"
    static let terminalResidualPlotTitle = "Остатки по конечным узлам"
    static let responseTableTitle = "Сведения об отклике"
    static let bestTerminalStatisticsTitle = "Прогноз и ошибки лучших конечных узлов"
    static let worstTerminalStatisticsTitle = "Прогноз и ошибки худших конечных узлов"
    static let bestTerminalCriteriaTitle = "Критерии отнесения к лучшим конечным узлам"
    static let worstTerminalCriteriaTitle = "Критерии отнесения к худшим конечным узлам"
    static let fitsPlotTitle = "Прогноз и фактический отклик"
    static let residualBoxPlotTitle = "Диаграмма размаха остатков"
    static let regressionGraphTitles: Set<String> = [responseBoxplotTitle, terminalErrorPlotTitle, terminalResidualPlotTitle,
                                                     fitsPlotTitle, residualBoxPlotTitle]

    private static func classificationCostPlotTable(_ points: [(leaves: Int, cost: Double?)], optimalLeaves: Int,
                                                    baseline: Double, usesValidation: Bool) -> MinitabProjectTable? {
        let relativeCosts = points.map { (leaves: $0.leaves, value: relativeCost($0.cost, baseline: baseline).number) }
        return terminalNodePlotTable(relativeCosts, optimalLeaves: optimalLeaves, usesValidation: usesValidation,
                                     title: classificationCostPlotTitle, valueAxis: "Относительная стоимость ошибок")
    }

    private static func terminalNodePlotTable(_ points: [(leaves: Int, value: Double?)], optimalLeaves: Int,
                                              usesValidation: Bool, title: String, valueAxis: String) -> MinitabProjectTable? {
        let rows: [[Cell]] = points.compactMap { point in
            guard let value = point.value, value.isFinite else { return nil }
            return [.number(Double(point.leaves)), .number(value), point.leaves == optimalLeaves ? .text("Оптимальное") : .missing]
        }
        guard !rows.isEmpty else { return nil }
        return .init(section: usesValidation ? CARTClassificationDiagnostics.validationLabel : CARTClassificationDiagnostics.trainingLabel,
                     title: title, headers: ["Конечных узлов", valueAxis, "Исходный выбор"], rows: rows)
    }

    static func terminalNodePlot(_ table: MinitabProjectTable) -> MinitabProjectGraph? {
        guard let title = table.title, let seriesLabel = table.section, table.headers.count == 3 else { return nil }
        let points: [MinitabProjectGraph.ResidualScatter.Point] = table.rows.compactMap { row in
            guard row.count == 3, let leaves = row[0].number, let cost = row[1].number else { return nil }
            return .init(x: leaves, y: cost)
        }
        guard points.count == table.rows.count else { return nil }
        let optimal = table.rows.first { $0[2] == .text("Оптимальное") }?.first?.number
        let plot = MinitabProjectGraph.XY(xAxis: table.headers[0], yAxis: table.headers[1],
                                         series: [.init(label: seriesLabel, points: points)], connected: true,
                                         referenceX: optimal)
        guard plot.isValid else { return nil }
        var graph = MinitabProjectGraph(title: title, timeSeries: nil, reportCard: nil, detectionScale: nil)
        graph.xy = plot
        return graph
    }

    struct Assignment {
        let name: String
        let train: [Int]
        let groups: [[Int]]
        let column: [Cell]
        let kind: Column.Kind
        let holdout: Bool
    }

    static func boostingValidation(rows: [Int], responses: [Double], options: Options, rowCount: Int,
                                   cancellation: () throws -> Void) throws -> Assignment {
        let records = zip(rows, responses).map { Observation(row: $0, value: $1, weight: 1) }
        return try assign(records, options: options, rowCount: rowCount, foldMethod: .treeNet, cancellation: cancellation)
    }

    struct StoredBoostingTree: Codable, Equatable, Sendable {
        fileprivate let nodes: [Node]
        fileprivate let centers: [Double]
        fileprivate var terminalWeights: [Double]? = nil

        func classificationVote(_ values: [[Cell]], row: Int) -> (index: Int, weight: Double) {
            let tree = Subtree(alpha: 0, cut: [], leaves: (nodes.count + 1) / 2)
            let leaf = tree.node(in: nodes, values: values, row: row, adjustsTreeNetCutoff: true)
            return (Int(centers[leaf]), terminalWeights?[leaf] ?? 1)
        }

        func score(_ values: [[Cell]], row: Int, substitution: (predictor: Int, row: Int)? = nil) -> Double {
            let tree = Subtree(alpha: 0, cut: [], leaves: (nodes.count + 1) / 2)
            return centers[tree.node(in: nodes, values: values, row: row, adjustsTreeNetCutoff: true, substitution: substitution)]
        }

        static func fromMinitab(_ archive: [MinitabTreeNetRegression.Node], levels: [[Cell]?],
                                inputs: [PredictionInput]) throws -> Self {
            let ordered = archive.sorted { $0.node_index < $1.node_index }
            let invalid = MinitabTreeNetRegression.invalid
            let nodes = try ordered.enumerated().map { index, item -> Node in
                guard item.node_index == index, item.update.isFinite else { throw invalid }
                var node = Node(center: item.update, loss: 0, count: 0)
                if item.left_child_node_index == nil, item.right_child_node_index == nil { return node }
                let predictor = item.predictor_index
                guard let left = item.left_child_node_index, let right = item.right_child_node_index,
                      inputs.indices.contains(predictor), item.default_direction != .undefined else { throw invalid }
                let rule: Rule
                if item.predictor_type == "continuous", !inputs[predictor].categorical {
                    rule = item.split_on_missing_value ? .treeNetNumericMissing(predictor)
                        : .treeNetNumeric(predictor, item.split_value)
                } else if item.predictor_type == "categorical", let classes = levels[predictor], inputs[predictor].categorical,
                          item.class_directions.count == classes.count + 1 {
                    let directions = zip([Cell.missing] + classes, item.class_directions)
                    let leftLevels = Set(directions.compactMap { $0.1 == .left ? $0.0 : nil })
                    let known = Set(directions.compactMap { $0.1 == .undefined ? nil : $0.0 })
                    rule = .category(predictor, leftLevels, known)
                } else { throw invalid }
                node.split = .init(rule: rule, improvement: 0, surrogates: [],
                                   majorityLeft: item.default_direction == .left, left: left, right: right)
                return node
            }
            return .init(nodes: nodes, centers: ordered.map(\.update))
        }

        static func fromMinitabForest(_ source: MinitabForestClassification.Tree, levels: [[Cell]?],
                                      scoringOrder: [Int]) throws -> Self {
            let count = source.node_number
            let invalid = WorkbookReading.archiveError
            guard (1...(2 * RandomForestRegression.maximumLeaves - 1)).contains(count),
                  [source.predictors, source.predictor_types, source.value_indices,
                   source.left_children, source.right_children].allSatisfy({ $0.count == count }),
                  source.classification_terminal_node_targets.count == source.classification_terminal_node_weights.count else {
                throw invalid
            }
            var centers = Array(repeating: 0.0, count: count)
            var weights = centers
            let nodes = try (0..<count).map { index -> Node in
                let value = source.value_indices[index]
                let left = source.left_children[index], right = source.right_children[index]
                if source.predictor_types[index] == 0 {
                    guard left == -1, right == -1, source.classification_terminal_node_targets.indices.contains(value),
                          source.classification_terminal_node_targets[value] > 0 else { throw invalid }
                    let center = Double(source.classification_terminal_node_targets[value] - 1)
                    centers[index] = center
                    weights[index] = source.classification_terminal_node_weights[value]
                    return .init(center: center, loss: 0, count: 0)
                }
                guard scoringOrder.indices.contains(source.predictors[index]) else { throw invalid }
                let predictor = scoringOrder[source.predictors[index]]
                let rule: Rule
                switch source.predictor_types[index] {
                case -1:
                    guard levels[predictor] == nil, source.split_values.indices.contains(value),
                          source.split_values[value].isFinite else { throw invalid }
                    rule = .nativeForestNumeric(predictor, source.split_values[value], compareAsFloat: source.compare_split_values_as_floats)
                case 1:
                    guard let classes = levels[predictor], source.split_levels.indices.contains(value) else { throw invalid }
                    let directions = source.split_levels[value]
                    guard directions.count == classes.count + 1 else { throw invalid }
                    let known = [Cell.missing] + classes
                    let leftLevels = Set(zip(known, directions).compactMap { $0.1 == 1 ? $0.0 : nil })
                    rule = .category(predictor, leftLevels, Set(known))
                default:
                    throw invalid
                }
                return .init(center: 0, loss: 0, count: 0,
                             split: .init(rule: rule, improvement: 0, surrogates: [],
                                          majorityLeft: source.default_direction_is_left, left: left, right: right))
            }
            return .init(nodes: nodes, centers: centers, terminalWeights: weights)
        }

        var splitPredictors: Set<Int> { Set(nodes.compactMap { $0.split?.rule.predictor }) }

        var supportsPartialDependence: Bool {
            nodes.allSatisfy { $0.split == nil || $0.partialDependenceLeftWeight != nil }
        }

        func partialDependence(predictor: Int, value: Cell, second: (index: Int, value: Cell)? = nil) -> Double {
            var pending = [(node: 0, weight: 1.0)]
            var estimate = 0.0
            while let branch = pending.popLast() {
                guard let split = nodes[branch.node].split else {
                    estimate += branch.weight * centers[branch.node]
                    continue
                }
                let specified = split.rule.predictor == predictor ? value
                    : (split.rule.predictor == second?.index ? second?.value : nil)
                if let specified {
                    let left = split.rule.left(specified, adjustsTreeNetCutoff: true) ?? split.majorityLeft
                    pending.append((left ? split.left : split.right, branch.weight))
                } else if let left = nodes[branch.node].partialDependenceLeftWeight {
                    pending.append((split.left, branch.weight * left))
                    pending.append((split.right, branch.weight * (1 - left)))
                }
            }
            return estimate
        }

        var nodeCount: Int { nodes.count }

        func storesClasses(_ count: Int) -> Bool {
            centers.allSatisfy { $0 >= 0 && $0 < Double(count) && $0.rounded(.towardZero) == $0 }
        }

        func addGiniImportance(to totals: inout [Double]) {
            for node in nodes {
                guard let split = node.split, node.loss > 0, let probabilities = node.classProbabilities else { continue }
                let reduction = max(0, node.loss - nodes[split.left].loss - nodes[split.right].loss)
                let impurity = probabilities.reduce(0) { $0 + $1 * (1 - $1) }
                let improvement = (reduction / node.loss) * impurity
                totals[split.rule.predictor] += improvement * improvement
            }
        }

        func isValid(predictorCount: Int, maximumNodes: Int = 3999) -> Bool {
            guard (1...maximumNodes).contains(nodes.count), centers.count == nodes.count,
                  centers.allSatisfy(\.isFinite),
                  terminalWeights.map({ $0.count == nodes.count && $0.allSatisfy { $0.isFinite && $0 >= 0 } }) != false else {
                return false
            }
            var children = Set<Int>()
            for (index, node) in nodes.enumerated() {
                guard let split = node.split else { continue }
                guard node.partialDependenceLeftWeight.map({ (0...1).contains($0) }) != false,
                      (0..<predictorCount).contains(split.rule.predictor), split.surrogates.isEmpty,
                      split.left > index, split.right > index, nodes.indices.contains(split.left),
                      nodes.indices.contains(split.right), children.insert(split.left).inserted,
                      children.insert(split.right).inserted else { return false }
                switch split.rule {
                case let .treeNetNumeric(_, cutoff), let .nativeForestNumeric(_, cutoff, _):
                    if !cutoff.isFinite { return false }
                default:
                    break
                }
            }
            return children.count == nodes.count - 1
        }
    }

    static func forestMissingPenalties(_ columns: [[Cell]], training: [Int], exponent: Double,
                                       cancellation: () throws -> Void) throws -> [Double] {
        guard exponent > 0 else { return [] }
        return try columns.map { column in
            try cancellation()
            let missing = training.count(where: { column[$0] == .missing })
            return pow(1 - Double(missing) / Double(training.count), exponent)
        }
    }

    static func fitForestTree(_ response: [Double], values: [[Cell]], predictors: [Predictor], training: [Int],
                              categoryLevelCounts: [Int], options: Options, selectPredictors: (([Int]) throws -> [Int])?,
                              missingPenalties: [Double] = [],
                              cancellation: @escaping () throws -> Void) throws -> StoredBoostingTree {
        let records = response.enumerated().map { Observation(row: $0.offset, value: $0.element, weight: 1) }
        let trainer = Trainer(records: records, predictors: predictors, values: values, categoryLevelCounts: categoryLevelCounts,
                              options: options, forestRegression: true, forestRegressionPredictors: selectPredictors,
                              forestMissingPenalties: missingPenalties, cancellation: cancellation)
        var nodes = try trainer.grow(training, inCreationOrder: true)
        // Keep the fitted partition and score new rows with the native relative comparison.
        for index in nodes.indices {
            guard var split = nodes[index].split,
                  case let .numeric(predictor, cutoff) = split.rule else { continue }
            split.rule = .nativeForestNumeric(predictor, cutoff, compareAsFloat: false)
            nodes[index].split = split
        }
        return StoredBoostingTree(nodes: nodes, centers: nodes.map(\.center))
    }

    struct ForestClassificationSearch {
        let attempts: Int
        let nextPredictor: (() -> Int)?
        let nextUniform: () -> Float
    }

    static func fitForestClassifier(_ response: [Int], weights: [Double], values: [[Cell]], predictors: [Predictor],
                                    training: [Int], levels: [[Cell]], classCount: Int, options: Options,
                                    numericRanks: [[Int]]? = nil, weightScale: Double = 1, missingPenalties: [Double] = [],
                                    search: ForestClassificationSearch? = nil,
                                    selectPredictors: (() -> [Int])?, cancellation: @escaping () throws -> Void) throws -> StoredBoostingTree {
        let records = response.indices.map { Observation(row: $0, value: Double(response[$0]), weight: weights[$0]) }
        let ranks = try numericRanks ?? classificationForestRanks(values, predictors: predictors, training: training,
                                                                  cancellation: cancellation)
        var defaultRandom = RandomForestRegression.Randomizer(seed: RandomForestRegression.Options().seed)
        let forestSearch = search ?? .init(attempts: predictors.count, nextPredictor: nil, nextUniform: { defaultRandom.nextUniform() })
        let trainer = Trainer(records: records, predictors: predictors, values: values, categoryLevelCounts: levels.map(\.count),
                              options: options, classCount: classCount, classificationCategoryLevels: levels,
                              forestSearch: forestSearch, forestNumericRanks: ranks,
                              forestWeightScale: weightScale, forestMissingPenalties: missingPenalties, cancellation: cancellation)
        let nodes = try trainer.grow(training, selectPredictors: selectPredictors)
        return StoredBoostingTree(nodes: nodes, centers: nodes.map(\.center))
    }

    static func classificationForestRanks(_ values: [[Cell]], predictors: [Predictor], training: [Int],
                                          cancellation: () throws -> Void) throws -> [[Int]] {
        try zip(values, predictors).map { column, predictor in
            guard !predictor.categorical else { return [] }
            let numbers = training.map { column[$0].number ?? 9e30 }
            let order = try CARTClassificationFolds.sortedRows(numbers, cancellation: cancellation)
            var ranks = Array(repeating: 0, count: column.count)
            for (rank, position) in order.enumerated() { ranks[training[position]] = rank }
            return ranks
        }
    }

    static func fitResidualTree(_ residuals: [Double], weights: [Double], values: [[Cell]],
                                predictors: [Predictor], training: [Int], categoryLevelCounts: [Int],
                                options: Options, terminalUpdate: (([Int]) -> Double)? = nil,
                                selectPredictors: (() -> [Int])? = nil, savesTree: Bool = false,
                                cancellation: @escaping () throws -> Void) throws
        -> (adjustments: [Double], importance: [Double], tree: StoredBoostingTree?) {
        let records = residuals.indices.map { Observation(row: $0, value: residuals[$0], weight: weights[$0]) }
        let trainer = Trainer(records: records, predictors: predictors, values: values,
                              categoryLevelCounts: categoryLevelCounts, options: options, treeNet: true,
                              storesPartialDependence: savesTree, cancellation: cancellation)
        let nodes = try trainer.grow(training, selectPredictors: selectPredictors)
        let tree = Subtree(alpha: 0, cut: [], leaves: (nodes.count + 1) / 2)
        let terminalByRow = try residuals.indices.map { row in
            if row.isMultiple(of: 4096) { try cancellation() }
            return tree.node(in: nodes, values: values, row: row, adjustsTreeNetCutoff: true)
        }
        var centers = nodes.map(\.center)
        if let terminalUpdate {
            // Robust losses update the leaves using the original training partition.
            for (node, members) in Dictionary(grouping: training, by: { tree.node(in: nodes, values: values, row: $0) }) {
                try cancellation()
                centers[node] = terminalUpdate(members)
            }
        }
        let adjustments = terminalByRow.map { centers[$0] }
        var importance = Array(repeating: 0.0, count: predictors.count)
        for node in nodes {
            if let split = node.split { importance[split.rule.predictor] += split.improvement }
        }
        return (adjustments, importance, savesTree ? StoredBoostingTree(nodes: nodes, centers: centers) : nil)
    }

    static func fit(response: Column, predictors: [Predictor], weight: Column?, options: Options, sheet: Worksheet,
                    storedOutputs: [Output] = [], importancePercent: Double?, includesResponseTable: Bool,
                    responseBoxplot: Bool, terminalErrorPlot: Bool, residualType: ResidualType?, sortNodesByError: Bool,
                    fitsPlot: Bool, residualBoxType: ResidualType?, largestResidualPercent: Double?,
                    terminalStatistics: TerminalStatisticsOptions?,
                    cancellation: @escaping () throws -> Void) throws -> Result {
        let ids = predictors.map(\.column.id)
        guard response.kind == .numeric, !ids.isEmpty, Set(ids).count == ids.count, !ids.contains(response.id),
              predictors.allSatisfy({ $0.categorical ? $0.column.kind != .dateSerial : $0.column.kind == .numeric }),
              weight?.kind != .text, weight?.kind != .dateSerial,
              weight.map({ !ids.contains($0.id) && $0.id != response.id }) ?? true,
              options.minimumParent >= 2, options.minimumLeaf >= 1, options.maximumDepth >= 1,
              (1...1024).contains(options.maximumLeaves), options.maximumDepth <= 1024,
              options.standardErrors.isFinite, options.standardErrors >= 0,
              (0...2).contains(options.missingValuePenalty), (0...5).contains(options.categoryPenalty),
              (0...1024).contains(options.additionalTrees) else {
            throw SigmaError.invalid("Проверьте отклик, предикторы и параметры дерева CART.")
        }
        let values = predictors.map { predictor in
            (0..<sheet.rowCount).map { row -> Cell in
                guard predictor.column.values.indices.contains(row) else { return .missing }
                let cell = predictor.column.values[row]
                return cell.number?.isFinite == false ? .missing : cell
            }
        }
        let rows = try (0..<sheet.rowCount).compactMap { row -> Observation? in
            if row.isMultiple(of: 4096) { try cancellation() }
            let w = weight.map { $0.values.indices.contains(row) ? $0.values[row].number : nil } ?? 1
            if let w, !w.isFinite || w < 0 {
                throw SigmaError.invalid("Веса CART должны быть неотрицательными конечными числами.")
            }
            guard let w, w > 0, response.values.indices.contains(row),
                  let y = response.values[row].number, y.isFinite else { return nil }
            return Observation(row: row, value: y, weight: w)
        }
        guard Set(rows.map(\.value)).count >= 2, let scale = rows.map(\.weight).max() else {
            throw SigmaError.invalid("Для CART нужны как минимум два разных значения отклика.")
        }
        let records = rows.map { Observation(row: $0.row, value: $0.value, weight: max($0.weight / scale, .leastNonzeroMagnitude)) }
        let profile = predictors.enumerated().map { index, predictor in
            let levels = predictor.categorical ? Set(records.lazy.map { values[index][$0.row] }.filter { $0 != .missing }) : nil
            return PredictionInput(name: predictor.column.name, kind: predictor.column.kind,
                                   categorical: predictor.categorical, levels: levels)
        }
        let categoricalLevels = options.criterion == .squared ? profile.map(\.levels) : nil
        let categoryLevelCounts = options.categoryPenalty > 0 ? predictors.indices.map { index in
            predictors[index].categorical ? Set(values[index].filter { $0 != .missing }).count : 0
        } : []
        let trainer = Trainer(records: records, predictors: predictors, values: values,
                              categoryLevelCounts: categoryLevelCounts, options: options, cancellation: cancellation)
        let assignment = try assign(records, options: options, rowCount: sheet.rowCount, cancellation: cancellation)
        let nodes = try trainer.grow(assignment.train, inCreationOrder: true)
        // All trees share the same weight scale, including trees trained on fewer rows.
        let pruningTolerance = 1e-5 / scale
        let master = try prune(nodes, tolerance: pruningTolerance, cancellation: cancellation)
        var scores: [Score] = []
        var validation = Array(repeating: [Double?](), count: master.count)
        let wantsFitDiagnostics = fitsPlot || residualBoxType != nil || largestResidualPercent != nil
        var foldFitsByCandidate: [[Double]?] = wantsFitDiagnostics && !assignment.holdout && !assignment.groups.isEmpty
            ? Array(repeating: nil, count: master.count) : []
        var selected = 0
        var displaysRSquared = false
        var displaysRelativeMAD = false
        func firstRetainedVariant() -> Int {
            let best = scores.indices.min { scores[$0].mean < scores[$1].mean } ?? selected
            return max(0, min(best, selected - options.additionalTrees))
        }
        if assignment.holdout {
            let test = assignment.groups[0]
            let reference = options.criterion == .squared ? trainer.responseVariance(test) : 0
            displaysRSquared = reference > 0
            scores = try master.indices.map { index in
                try cancellation()
                let tree = master[index]
                let predictions = test.map {
                    nodes[tree.node(in: nodes, values: values, row: records[$0].row, categoricalLevels: categoricalLevels)].center
                }
                validation[index] = trainer.metrics(test, predicted: predictions)
                return trainer.score(test, predicted: predictions, scale: displaysRSquared ? reference : 1)
            }
            selected = choose(scores, standardErrors: options.standardErrors)
        } else if !assignment.groups.isEmpty {
            var foldOptions = options
            switch options.validation {
            case .automatic, .folds:
                // Random folds use the same nominal training size, including when the folds differ by one row.
                let trainingCount = records.count - records.count / assignment.groups.count
                let scaledMinimum = Float(options.minimumLeaf) * Float(trainingCount) / Float(records.count)
                foldOptions.minimumLeaf = Int(Double(scaledMinimum).rounded())
            default:
                break
            }
            let foldTrainer = Trainer(records: records, predictors: predictors, values: values,
                                      categoryLevelCounts: categoryLevelCounts, options: foldOptions, cancellation: cancellation)
            var models: [(test: [Int], nodes: [Node], trees: [Subtree])] = []
            let all = Set(records.indices)
            for test in assignment.groups {
                try cancellation()
                let train = all.subtracting(test).sorted()
                let foldNodes = try foldTrainer.grow(train, inCreationOrder: true)
                let fold = try prune(foldNodes, tolerance: pruningTolerance, cancellation: cancellation)
                models.append((test, foldNodes, fold))
            }
            func predictions(in model: (test: [Int], nodes: [Node], trees: [Subtree]), at alpha: Double) -> [Double] {
                let tree = model.trees.last { $0.alpha <= alpha } ?? model.trees[0]
                return model.test.map {
                    model.nodes[tree.node(in: model.nodes, values: values, row: records[$0].row,
                                          categoricalLevels: categoricalLevels)].center
                }
            }
            let validationRows = models.flatMap(\.test)
            let baseline = trainer.lossDeviations(validationRows)
            let reference = zip(validationRows, baseline).reduce(0.0) { $0 + records[$1.0].weight * $1.1 }
            let hasReference = reference > 0 && reference.isFinite
            displaysRSquared = hasReference && options.criterion == .squared
            displaysRelativeMAD = hasReference && options.criterion == .absolute
            scores = try master.indices.map { index in
                try cancellation()
                let alpha = comparisonAlpha(in: master, index: index)
                let fitted = models.map { predictions(in: $0, at: alpha) }
                let pooled = fitted.flatMap { $0 }
                validation[index] = trainer.metrics(validationRows, predicted: pooled)
                if hasReference {
                    return trainer.pooledRelativeScore(validationRows, predicted: pooled, baseline: baseline,
                                                       reference: reference, weightScale: scale)
                }
                let fold = zip(models, fitted).map { trainer.score($0.0.test, predicted: $0.1, scale: 1).mean }
                let mean = fold.reduce(0, +) / Double(fold.count)
                let variance = fold.reduce(0) { $0 + pow($1 - mean, 2) } / Double(fold.count - 1)
                return Score(mean: mean, uncertainty: sqrt(variance / Double(fold.count)))
            }
            selected = choose(scores, standardErrors: options.standardErrors, stopAtFirstMiss: hasReference)
            if wantsFitDiagnostics {
                let worksheetOrder = validationRows.indices.sorted { validationRows[$0] < validationRows[$1] }
                for index in firstRetainedVariant()..<master.count {
                    try cancellation()
                    let alpha = comparisonAlpha(in: master, index: index)
                    let pooled = models.flatMap { predictions(in: $0, at: alpha) }
                    foldFitsByCandidate[index] = worksheetOrder.map { pooled[$0] }
                }
            }
        }
        guard scores.allSatisfy({ $0.mean.isFinite && $0.uncertainty.isFinite }) else { throw Statistics.rangeError }
        let tree = master[selected]
        let predictorNames = predictors.map { $0.column.name }
        var report = AnalysisRun(title: title, worksheet: sheet.name, worksheetID: sheet.id,
                                 worksheetRevision: sheet.dataRevision, inputs: [response.id] + ids,
                                 metrics: [])
        report.minitabSourceColumns = [response.id] + ids
        let start = firstRetainedVariant()
        var previous = Set<Int>()
        let stored = try (start..<master.count).map { index in
            try cancellation()
            let candidate = master[index]
            let fitted = assignment.train.map {
                nodes[candidate.node(in: nodes, values: values, row: records[$0].row, categoricalLevels: categoricalLevels)].center
            }
            let cuts = candidate.cut.subtracting(previous).sorted()
            previous = candidate.cut
            return StoredVariant(newCuts: cuts, leaves: candidate.leaves,
                                 training: trainer.metrics(assignment.train, predicted: fitted), validation: validation[index],
                                 foldFits: foldFitsByCandidate.isEmpty ? nil : foldFitsByCandidate[index])
        }
        let nodePlotOptions = responseBoxplot || terminalErrorPlot || residualType != nil || wantsFitDiagnostics || terminalStatistics != nil
            ? NodePlotOptions(response: response.name, sortByError: sortNodesByError, absoluteError: options.criterion == .absolute,
                              showsResponses: responseBoxplot, showsErrors: terminalErrorPlot, residualType: residualType,
                              showsFits: fitsPlot, residualBoxType: residualBoxType,
                              largestResidualPercent: largestResidualPercent, terminalStatistics: terminalStatistics) : nil
        let testRows = assignment.holdout && nodePlotOptions != nil ? Set(assignment.groups[0]) : []
        let mappedRows: [StoredRow] = nodePlotOptions != nil || storedOutputs.contains { $0 != .sample }
            ? try records.enumerated().map { index, observation in
                if index.isMultiple(of: 4096) { try cancellation() }
                let leaf = master[0].node(in: nodes, values: values, row: observation.row, categoricalLevels: categoricalLevels)
                return StoredRow(row: observation.row, leaf: leaf, response: observation.value,
                                 weight: nodePlotOptions == nil ? nil : observation.weight,
                                 isTest: testRows.contains(index) ? true : nil,
                                 originalWeight: (largestResidualPercent != nil || terminalStatistics != nil) && weight != nil
                                    ? rows[index].weight : nil)
            } : []
        let selectedVariant = stored[selected - start]
        report.storedCARTRegression = StoredSequence(nodes: nodes, predictorNames: predictorNames, variants: stored,
                                                     optimal: selected - start, rowCount: sheet.rowCount, rows: mappedRows,
                                                     sample: storedOutputs.contains(.sample) ? assignment.column : nil,
                                                     sampleKind: assignment.kind, predictorProfile: profile,
                                                     routesUnobservedCategoriesLeft: categoricalLevels != nil ? true : nil,
                                                     regressionImportancePercent: importancePercent,
                                                     responseBoxplotOptions: nodePlotOptions)
        var method: [[Cell]] = [
            [.text("Деление узлов"), .text(options.criterion.rawValue)],
            [.text("Валидация"), .text(assignment.name)],
        ]
        if options.missingValuePenalty > 0 {
            method.append([.text("Штраф за пропуски"), .number(options.missingValuePenalty)])
        }
        if options.categoryPenalty > 0 {
            method.append([.text("Штраф за число категорий"), .number(options.categoryPenalty)])
        }
        method += [
            [.text("Использовано строк"), .text(String(records.count))],
            [.text("Конечных узлов"), .text(String(tree.leaves))],
        ]
        let treeOutputs = treeTables(nodes: nodes, cut: tree.cut, predictorNames: predictorNames)
        report.minitabTables = [
            .init(section: nil, title: "Метод", headers: ["Параметр", "Значение"], rows: method),
            summaryTable(training: selectedVariant.training, validation: selectedVariant.validation),
        ] + treeOutputs
        if includesResponseTable {
            let table = try responseTable(records, training: assignment.train, testing: assignment.holdout ? assignment.groups[0] : [])
            report.minitabTables?.insert(table, at: 1)
        }
        if nodePlotOptions != nil, let sequence = report.storedCARTRegression {
            let diagnostics = try sequence.regressionDiagnostics(cutting: tree.cut, foldFits: selectedVariant.foldFits,
                                                                  cancellation: cancellation)
            report.minitabGraphs = diagnostics.graphs
            if let table = diagnostics.errorTable { report.minitabTables?.append(table) }
            report.minitabTables? += try sequence.terminalTables(cutting: tree.cut, cancellation: cancellation)
        }
        if let plot = importancePlotTable(treeOutputs[1].rows, percent: importancePercent) {
            report.minitabTables?.append(plot)
        }
        let usesValidation = !scores.isEmpty
        let isLAD = options.criterion == .absolute
        let chartMetrics = usesValidation ? validation : stored.map(\.training)
        let chartLeaves = usesValidation ? master.map(\.leaves) : stored.map(\.leaves)
        let baselineMAD = chartMetrics.last?[3] ?? nil
        let chartValues: [Double?]
        if displaysRelativeMAD {
            chartValues = scores.map(\.mean)
        } else if isLAD {
            chartValues = chartMetrics.map { relativeCost($0[3], baseline: baselineMAD ?? 0).number }
        } else if displaysRSquared {
            chartValues = scores.map { 100 * (1 - $0.mean) }
        } else {
            chartValues = chartMetrics.map { $0[0] }
        }
        let points = Array(zip(chartLeaves, chartValues).filter { $0.0 > 1 }.reversed())
        if let plot = terminalNodePlotTable(points, optimalLeaves: tree.leaves, usesValidation: usesValidation,
                                            title: isLAD ? regressionMADPlotTitle : regressionRSquaredPlotTitle,
                                            valueAxis: isLAD ? "Относительное MAD" : "R², %") {
            report.minitabTables?.append(plot)
        }
        if !scores.isEmpty {
            let measure: String
            if displaysRSquared { measure = "R² проверки, %" }
            else if displaysRelativeMAD { measure = "Относительное MAD проверки" }
            else { measure = options.criterion == .squared ? "MSE проверки" : "MAD проверки" }
            let rows = stored.indices.map { i -> [Cell] in
                let score = scores[start + i]
                return [.number(Double(stored[i].leaves)), .number(displaysRSquared ? 100 * (1 - score.mean) : score.mean),
                        .number(displaysRSquared ? 100 * score.uncertainty : score.uncertainty),
                        start + i == selected ? .text("Да") : .missing]
            }
            report.minitabTables?.append(.init(section: nil, title: "Выбор дерева",
                                              headers: ["Конечных узлов", measure, "Стандартная ошибка", "Выбрано"], rows: rows))
        }
        var fits = Array(repeating: Cell.missing, count: sheet.rowCount)
        var residuals = fits, percentResiduals = fits, leafIDs = fits
        for record in records {
            if record.row.isMultiple(of: 4096) { try cancellation() }
            let node = tree.node(in: nodes, values: values, row: record.row, categoricalLevels: categoricalLevels)
            let fitted = nodes[node].center
            let error = record.value - fitted
            fits[record.row] = .number(fitted)
            residuals[record.row] = .number(error)
            if let percent = ResidualType.percent.value(error, response: record.value), percent.isFinite {
                percentResiduals[record.row] = .number(percent)
            }
            leafIDs[record.row] = .number(Double(node + 1))
        }
        return Result(report: report, fits: fits, residuals: residuals, percentResiduals: percentResiduals,
                      leafIDs: leafIDs, sample: assignment.column, sampleKind: assignment.kind)
    }

    private static func responseTable(_ records: [Observation], training: [Int], testing: [Int]) throws -> MinitabProjectTable {
        func describe(_ sample: [Int]) throws -> [Cell] {
            let values = sample.map { records[$0].value }.sorted()
            guard let minimum = values.first, let maximum = values.last else { throw Statistics.rangeError }
            let mean = try Statistics.center(values)
            let stdev: Cell = values.count > 1 ? .number(sqrt(try Statistics.sampleVariance(values, center: mean))) : .missing
            let quartiles = [0.25, 0.5, 0.75].map { Cell.number(Statistics.empiricalPercentile($0, in: values)) }
            return [.number(mean), stdev, .number(minimum)] + quartiles + [.number(maximum)]
        }

        let statistics = ["Среднее", "Ст. откл.", "Минимум", "Q1", "Медиана", "Q3", "Максимум"]
        let train = try describe(training)
        let headers = testing.isEmpty ? statistics : ["Выборка"] + statistics
        let rows = testing.isEmpty ? [train] : try [[.text("Обучение")] + train, [.text("Тест")] + describe(testing)]
        return .init(section: nil, title: responseTableTitle, headers: headers, rows: rows)
    }

    private static func summaryTable(training: [Double?], validation: [Double?]) -> MinitabProjectTable {
        .init(section: nil, title: "Сводка модели", headers: ["Показатель", "Обучение", "Проверка"],
              rows: ["R², %", "RMSE", "MSE", "MAD", "MAPE"].enumerated().map { i, metric in
                  [.text(metric), training[i].map(Cell.number) ?? .missing,
                   validation.indices.contains(i) ? (validation[i].map(Cell.number) ?? .missing) : .missing]
              })
    }

    private static func treeTables(nodes: [Node], cut: Set<Int>, predictorNames: [String], classes: [Cell] = []) -> [MinitabProjectTable] {
        let displayed = active(nodes: nodes, cut: cut)
        let numbers = classes.isEmpty ? [] : nodeNumbers(in: nodes, cut: cut)
        func label(_ index: Int) -> Cell {
            guard !classes.isEmpty else { return .number(Double(index + 1)) }
            let suffix = cut.contains(index) || nodes[index].split == nil ? "Конечный узел" : "Узел"
            return .text("\(suffix) \(numbers[index])")
        }
        let treeTable = displayed.map { i -> [Cell] in
            let node = nodes[i]
            let split = cut.contains(i) ? nil : node.split
            let forecast: Cell = classes.isEmpty ? .number(node.center) : classes[Int(node.center)]
            let rule: Cell = split.map { .text($0.rule.description(predictorNames[$0.rule.predictor])) } ?? .text("Конечный")
            let left: Cell = split.map { label($0.left) } ?? .missing
            let right: Cell = split.map { label($0.right) } ?? .missing
            let structure: [Cell] = [label(i), .number(Double(node.count)), forecast, rule, left, right]
            return structure + (node.classProbabilities ?? []).map(Cell.number)
        }
        var importance = Array(repeating: 0.0, count: predictorNames.count)
        for i in displayed where !cut.contains(i) {
            guard let split = nodes[i].split else { continue }
            importance[split.rule.predictor] += split.improvement
            for surrogate in split.surrogates { importance[surrogate.rule.predictor] += surrogate.improvement }
        }
        let highest = importance.max() ?? 0
        return [
            .init(section: nil, title: "Узлы дерева", headers: ["Узел", "N", "Прогноз", "Разбиение", "Левый узел", "Правый узел"] + classes.map(\.text), rows: treeTable),
            .init(section: nil, title: "Важность предикторов", headers: ["Предиктор", "Важность, %"], rows: importance.indices
                .sorted { importance[$0] == importance[$1] ? $0 < $1 : importance[$0] > importance[$1] }
                .map { [.text(predictorNames[$0]), .number(highest > 0 ? 100 * (importance[$0] / highest) : 0)] }),
        ]
    }

    private static func label(_ cell: Cell) -> String {
        if let number = cell.number { return String(number) }
        return cell.text
    }

    private enum FoldMethod { case regression, classification, treeNet }

    private static func assign(_ records: [Observation], options: Options, rowCount: Int, foldMethod: FoldMethod = .regression,
                               cancellation: () throws -> Void) throws -> Assignment {
        let indices = Array(records.indices)
        let validation: Validation
        if case .automatic = options.validation {
            validation = records.count > 5000 ? .holdout(0.3) : .folds(min(10, records.count))
        } else { validation = options.validation }
        var column = Array(repeating: Cell.missing, count: rowCount)
        let invalid = SigmaError.invalid("Проверьте число блоков и значения идентификаторов валидации CART.")
        func ids(in source: Column) throws -> [[Int]] {
            var groups: [Cell: Int] = [:]
            var result: [[Int]] = []
            for i in indices {
                let row = records[i].row
                guard source.values.indices.contains(row), source.values[row] != .missing else { throw invalid }
                let id = source.values[row]
                if let index = groups[id] { result[index].append(i) }
                else {
                    groups[id] = result.count
                    result.append([i])
                }
            }
            return result
        }
        let groups: [[Int]], holdout: Bool
        switch validation {
        case .none, .automatic:
            return Assignment(name: "Без проверки", train: indices, groups: [], column: column, kind: .numeric, holdout: false)
        case .folds(let count):
            guard count >= 2, count <= min(1000, indices.count) else { throw invalid }
            switch foldMethod {
            case .treeNet:
                groups = try CARTClassificationFolds.assign(records.map(\.value), count: count, seed: 12_345,
                                                            secondarySeed: 13_579, cancellation: cancellation)
            case .classification:
                groups = try CARTClassificationFolds.assign(records.map(\.value), count: count, seed: options.seed ?? 12345,
                                                            cancellation: cancellation)
            case .regression:
                var generator = GageWorksheet.RandomKeys(base: Double(options.seed ?? 12345))
                let perm = try generator.permutation(indices.count, cancellation: cancellation)
                var folds = Array(repeating: [Int](), count: count)
                for (index, value) in perm.enumerated() { folds[index % count].append(value) }
                groups = folds
            }
            holdout = false
        case .foldIDs(let source):
            groups = try ids(in: source)
            guard (2...1000).contains(groups.count) else { throw invalid }
            holdout = false
        case .holdout(let fraction):
            guard fraction > 0, fraction < 1 else { throw invalid }
            let seed = options.seed ?? 12_345
            if foldMethod == .treeNet {
                let test = try CARTHoldout.legacyTestRows(count: indices.count, fraction: fraction, seed: seed,
                                                         cancellation: cancellation)
                guard !test.isEmpty, test.count < indices.count else {
                    throw SigmaError.invalid("Измените долю тестовой выборки TreeNet или начальное число, чтобы в обе выборки вошли строки.")
                }
                groups = [test]
            } else {
                groups = [try CARTHoldout.testRows(count: indices.count, fraction: fraction, seed: seed,
                                                  cancellation: cancellation)]
            }
            holdout = true
        case .testIDs(let source, let match):
            let assigned = try ids(in: source)
            guard assigned.count == 2, let test = assigned.first(where: { source.values[records[$0[0]].row] == match }) else {
                throw invalid
            }
            groups = [test]
            holdout = true
        }
        if holdout {
            let test = Set(groups[0])
            for index in indices { column[records[index].row] = .text(test.contains(index) ? "Test" : "Training") }
            return Assignment(name: "Тестовая выборка", train: indices.filter { !test.contains($0) },
                              groups: groups, column: column, kind: .text, holdout: true)
        }
        for (fold, group) in groups.enumerated() {
            for index in group { column[records[index].row] = .number(Double(fold + 1)) }
        }
        return Assignment(name: "Кросс-валидация · \(groups.count) блоков", train: indices, groups: groups,
                          column: column, kind: .numeric, holdout: false)
    }

    static func choose(_ scores: [Score], standardErrors: Double, stopAtFirstMiss: Bool = false,
                       preferSimplerTies: Bool = false) -> Int {
        func lowerScore(_ lhs: Int, _ rhs: Int) -> Bool { scores[lhs].mean < scores[rhs].mean }
        let bestIndex = stopAtFirstMiss || preferSimplerTies
            ? scores.indices.reversed().min(by: lowerScore) : scores.indices.min(by: lowerScore)
        guard let best = bestIndex else { return 0 }
        let cutoff = scores[best].mean + standardErrors * scores[best].uncertainty
        if stopAtFirstMiss {
            return scores.indices.dropFirst(best + 1).prefix { scores[$0].mean <= cutoff }.last ?? best
        }
        return scores.indices.last { scores[$0].mean <= cutoff } ?? best
    }

    private static func comparisonAlpha(in trees: [Subtree], index: Int) -> Double {
        guard index + 1 < trees.count else { return .infinity }
        return (sqrt(trees[index].alpha) * sqrt(trees[index + 1].alpha)) * 0.9999999
    }

    private static func active(nodes: [Node], cut: Set<Int>) -> [Int] {
        var result = [Int](), pending = [0]
        while let i = pending.popLast() {
            result.append(i)
            if !cut.contains(i), let split = nodes[i].split { pending.append(contentsOf: [split.right, split.left]) }
        }
        return result
    }

    private static func nodeNumbers(in nodes: [Node], cut: Set<Int>) -> [Int] {
        var numbers = Array(repeating: 0, count: nodes.count)
        var internalNodes = 0, terminalNodes = 0
        for node in active(nodes: nodes, cut: cut) {
            if cut.contains(node) || nodes[node].split == nil {
                terminalNodes += 1
                numbers[node] = terminalNodes
            } else {
                internalNodes += 1
                numbers[node] = internalNodes
            }
        }
        return numbers
    }

    private static func prune(_ nodes: [Node], tolerance: Double, cancellation: () throws -> Void) throws -> [Subtree] {
        var cut = Set<Int>()
        var result = [Subtree(alpha: 0, cut: cut, leaves: nodes.count / 2 + 1)]
        var leaves = Array(repeating: 1, count: nodes.count)
        var losses = nodes.map(\.loss)
        while (result.last?.leaves ?? 0) > 1 {
            try cancellation()
            var candidates: [(Int, Double)] = []
            for i in active(nodes: nodes, cut: cut).reversed() {
                if !cut.contains(i), let split = nodes[i].split {
                    leaves[i] = leaves[split.left] + leaves[split.right]
                    losses[i] = losses[split.left] + losses[split.right]
                    candidates.append((i, max(0, nodes[i].loss - losses[i]) / Double(leaves[i] - 1)))
                } else {
                    leaves[i] = 1
                    losses[i] = nodes[i].loss
                }
            }
            guard let minimum = candidates.map({ $0.1 }).min(), minimum.isFinite,
                  let previous = result.last else { throw Statistics.rangeError }
            let alpha = minimum <= previous.alpha + tolerance ? previous.alpha : minimum
            cut.formUnion(candidates.filter { $0.1 <= alpha + tolerance }.map { $0.0 })
            let count = active(nodes: nodes, cut: cut).count / 2 + 1
            let subtree = Subtree(alpha: alpha, cut: cut, leaves: count)
            if alpha == previous.alpha { result[result.count - 1] = subtree }
            else { result.append(subtree) }
        }
        return result
    }

    private struct Trainer {
        let records: [Observation]
        let predictors: [Predictor]
        let values: [[Cell]]
        let categoryLevelCounts: [Int]
        let options: Options
        var classCount = 0
        var misclassificationCosts: ClassificationCosts? = nil
        var splitClassFactors: [Double]? = nil
        var classificationCategoryLevels: [[Cell]] = []
        var forestSearch: ForestClassificationSearch? = nil
        private var forestClassifier: Bool { forestSearch != nil }
        var forestRegression = false
        var forestRegressionPredictors: (([Int]) throws -> [Int])? = nil
        var forestNumericRanks: [[Int]] = []
        var forestWeightScale = 1.0
        var forestMissingPenalties: [Double] = []
        var treeNet = false
        var storesPartialDependence = false
        let cancellation: () throws -> Void

        func weight(_ indices: [Int]) -> Double { indices.reduce(0) { $0 + records[$1].weight } }

        func grow(_ indices: [Int], inCreationOrder: Bool = false,
                  selectPredictors: (() -> [Int])? = nil) throws -> [Node] {
            var nodes = [try node(indices)]
            var pending: [(node: Int, depth: Int, indices: [Int], candidate: Candidate)] = []
            if options.maximumDepth > 1, options.maximumLeaves > 1,
               let candidate = try best(indices, selectPredictors: selectPredictors, forestClassRoot: forestClassifier) {
                pending.append((0, 1, indices, candidate))
            }
            var leaves = 1, head = 0
            while leaves < options.maximumLeaves, head < pending.count {
                try cancellation()
                let task: (node: Int, depth: Int, indices: [Int], candidate: Candidate)
                if inCreationOrder || forestClassifier {
                    // RTREE with a terminal node limit and classification forests process pending nodes in insertion order.
                    task = pending[head]
                    pending[head].indices = []
                    head += 1
                } else {
                    guard let next = pending.indices.max(by: { pending[$0].candidate.improvement < pending[$1].candidate.improvement }) else { break }
                    task = pending.remove(at: next)
                }
                let p = task.candidate.rule.predictor
                let known = task.indices.compactMap { index -> (Int, Bool)? in
                    task.candidate.rule.left(cell(p, at: index)).map { (index, $0) }
                }
                let masses = known.reduce(into: (left: 0.0, right: 0.0)) { masses, row in
                    if row.1 { masses.left += records[row.0].weight }
                    else { masses.right += records[row.0].weight }
                }
                let majority = masses.left > masses.right || (!treeNet && masses.left == masses.right)
                var alternatives: [Surrogate] = []
                let limit = min(options.surrogateCount ?? 10, predictors.count - 1)
                if limit > 0 {
                    alternatives = try predictors.indices.filter { $0 != p }.compactMap { other in
                        try cancellation()
                        return surrogate(other, known: known, nodeRows: task.indices,
                                         leftWeight: masses.left, rightWeight: masses.right)
                    }
                    sortSurrogates(&alternatives)
                    if alternatives.count > limit {
                        let cutoff = alternatives[limit - 1].association
                        // Retain candidates within the relative tolerance of the last ranked surrogate.
                        let end = alternatives.indices.dropFirst(limit).first {
                            (cutoff - alternatives[$0].association) / cutoff >= 1e-6
                        } ?? alternatives.endIndex
                        alternatives.removeSubrange(end...)
                    }
                }
                let left = nodes.count
                let importance = classCount > 0 && !forestClassifier
                    ? classificationVariableGain(rule: task.candidate.rule, rows: task.indices)
                    : task.candidate.improvement
                let split = Split(rule: task.candidate.rule, improvement: importance, surrogates: alternatives,
                                  majorityLeft: majority, left: left, right: left + 1)
                let parts = task.indices.reduce(into: ([Int](), [Int]())) { parts, index in
                    if split.child(values: values, row: records[index].row) == left { parts.0.append(index) }
                    else { parts.1.append(index) }
                }
                nodes[task.node].split = split
                if storesPartialDependence {
                    let leftMass = weight(parts.0)
                    nodes[task.node].partialDependenceLeftWeight = leftMass / (leftMass + weight(parts.1))
                }
                nodes += [try node(parts.0), try node(parts.1)]
                leaves += 1
                if task.depth + 1 < options.maximumDepth, leaves < options.maximumLeaves {
                    for (i, part) in [parts.0, parts.1].enumerated() {
                        if let candidate = try best(part, selectPredictors: selectPredictors) {
                            pending.append((left + i, task.depth + 1, part, candidate))
                        }
                    }
                }
            }
            return nodes
        }

        private func sortSurrogates(_ alternatives: inout [Surrogate]) {
            alternatives.sort { $0.association > $1.association }
            var start = alternatives.startIndex
            while start < alternatives.endIndex {
                let association = alternatives[start].association
                let end = alternatives[start...].firstIndex {
                    (association - $0.association) / association >= 6.5e-6
                } ?? alternatives.endIndex
                if end > start + 1 {
                    // Group before the limit so all surrogates tied at the cutoff can be kept.
                    alternatives[start..<end].sort {
                        predictors[$0.rule.predictor].worksheetColumnNumber < predictors[$1.rule.predictor].worksheetColumnNumber
                    }
                    for index in start..<end {
                        alternatives[index].association = association
                    }
                }
                start = end
            }
        }

        private func cell(_ predictor: Int, at index: Int) -> Cell { values[predictor][records[index].row] }

        private func node(_ indices: [Int]) throws -> Node {
            if classCount > 0 {
                let counts = classMass(indices)
                let total = counts.reduce(0, +)
                let winner = counts.indices.max { counts[$0] < counts[$1] } ?? 0
                let rawMass = indices.reduce(into: Array(repeating: 0.0, count: classCount)) { result, index in
                    let row = records[index]
                    result[Int(row.value)] += row.rawClassWeight ?? row.weight
                }
                let rawTotal = rawMass.reduce(0, +)
                let empirical = rawMass.map { $0 / rawTotal }
                guard total > 0 else {
                    let fallback = misclassificationCosts?.decision(empirical).prediction
                        ?? (empirical.indices.max { empirical[$0] < empirical[$1] } ?? 0)
                    return Node(center: Double(fallback), loss: 0, count: indices.count, classProbabilities: empirical,
                                empiricalClassProbabilities: empirical)
                }
                let decision = misclassificationCosts?.decision(counts) ?? (winner, total - counts[winner])
                // The sum of fractional Brier losses at the fitted probabilities equals weighted Gini impurity.
                let loss = options.classificationCriterion == .probability ? classificationImpurity(counts) : decision.1
                return Node(center: Double(decision.0), loss: loss, count: indices.count,
                            classProbabilities: counts.map { $0 / total }, empiricalClassProbabilities: empirical)
            }
            let estimate = center(indices, criterion: options.criterion)
            let impurity = loss(indices, center: estimate)
            guard estimate.isFinite, impurity.isFinite else { throw Statistics.rangeError }
            return Node(center: estimate, loss: impurity, count: indices.count)
        }

        private func center(_ indices: [Int], criterion: Criterion) -> Double {
            guard let first = indices.first else { return .nan }
            let mass = weight(indices)
            if criterion == .squared {
                if forestRegression {
                    var mean = 0.0
                    for (count, index) in indices.enumerated() {
                        mean = (mean * Double(count) + records[index].value) / Double(count + 1)
                    }
                    if mean.isFinite { return mean }
                }
                let start = records[first].value
                return start + indices.reduce(0.0) { $0 + (records[$1].value - start) * (records[$1].weight / mass) }
            }
            let sorted = indices.sorted { records[$0].value < records[$1].value }
            var cumulative = 0.0
            for (i, index) in sorted.enumerated() {
                cumulative += records[index].weight
                if cumulative > mass / 2 { return records[index].value }
                if cumulative == mass / 2, i + 1 < sorted.count {
                    return records[index].value / 2 + records[sorted[i + 1]].value / 2
                }
            }
            return records[sorted.last ?? first].value
        }

        private func loss(_ indices: [Int], center: Double) -> Double {
            indices.reduce(0) { result, index in
                let error = abs(records[index].value - center)
                return result + records[index].weight * (options.criterion == .squared ? error * error : error)
            }
        }

        private func best(_ indices: [Int], selectPredictors: (() -> [Int])?, forestClassRoot: Bool = false) throws -> Candidate? {
            if let forestSearch {
                return try bestForestSplit(indices, search: forestSearch, fixedPredictors: selectPredictors, root: forestClassRoot)
            }
            let minimum = options.minimumLeaf
            guard indices.count >= options.minimumParent, indices.count / 2 >= minimum else { return nil }
            let constantResponse = (selectPredictors != nil || forestRegression)
                && !indices.dropFirst().contains { records[$0].value != records[indices[0]].value }
            if constantResponse && !forestRegression { return nil }
            let predictorOrder = try forestRegressionPredictors?(indices) ?? selectPredictors?() ?? Array(predictors.indices)
            var byPredictor = Array<Candidate?>(repeating: nil, count: predictors.count)
            for p in predictorOrder {
                try cancellation()
                let categorical = predictors[p].categorical
                var groups = Dictionary(grouping: indices) { cell(p, at: $0) }
                let missing = groups[.missing, default: []]
                let includesMissing = treeNet && categorical
                let treeNetNumeric = treeNet && !categorical
                let missingSplit: Rule? = treeNetNumeric && !missing.isEmpty ? .treeNetNumericMissing(p) : nil
                // TreeNet's categorical search uses the parent size only. Numeric cuts require both sides to exceed the threshold.
                let splitMinimum = includesMissing ? 1 : minimum + (treeNetNumeric ? 1 : 0)
                if !includesMissing { groups[.missing] = nil }
                let known = includesMissing || missing.isEmpty ? indices : indices.filter { cell(p, at: $0) != .missing }
                let penalty = splitPenalty(p, availableCount: indices.count - missing.count, nodeCount: indices.count)
                func consider(_ rule: Rule, _ score: Double) {
                    let adjusted = score * penalty
                    guard adjusted.isFinite, adjusted > (byPredictor[p]?.improvement ?? 0) else { return }
                    byPredictor[p] = Candidate(rule: rule, improvement: adjusted)
                }
                if let missingSplit, !known.isEmpty {
                    let knownWeight = weight(known), missingWeight = weight(missing)
                    let difference = center(known, criterion: .squared) - center(missing, criterion: .squared)
                    let gain = knownWeight * missingWeight / (knownWeight + missingWeight) * difference * difference
                    consider(missingSplit, gain)
                }
                guard groups.count >= 2, known.count / 2 >= minimum else { continue }
                if classCount > 0 {
                    byPredictor[p] = try classificationSplit(p, groups: groups, known: known, nodeCount: indices.count)
                    continue
                }
                let estimate = center(known, criterion: options.criterion)
                let usesForestOrder = forestRegression && missing.isEmpty && options.criterion == .squared
                let forestSum = estimate * Double(known.count)
                let forestCorrection = forestSum * forestSum / Double(known.count)
                let usesForestSums = usesForestOrder && forestCorrection.isFinite
                let initial = loss(known, center: estimate)
                // The native gain calculation can accept a positive rounded gain even within a constant response.
                guard initial.isFinite, usesForestSums || (!constantResponse && initial > 0) else { continue }
                let levels = Set(groups.keys)
                func improvement(_ left: [Int], _ right: [Int]) -> Double {
                    initial - loss(left, center: center(left, criterion: options.criterion))
                        - loss(right, center: center(right, criterion: options.criterion))
                }
                if categorical, options.criterion == .absolute, groups.count <= 10 {
                    let keys = levels.sorted { label($0) < label($1) }
                    let groupCounts = keys.map { groups[$0, default: []].count }
                    for mask in 1..<(1 << (keys.count - 1)) {
                        if mask.isMultiple(of: 64) { try cancellation() }
                        let matching = keys.indices.filter { mask & (1 << $0) != 0 }
                        let count = matching.reduce(0) { $0 + groupCounts[$1] }
                        guard count >= splitMinimum, known.count - count >= splitMinimum else { continue }
                        let subset = Set(matching.map { keys[$0] })
                        let left = known.filter { subset.contains(cell(p, at: $0)) }
                        let right = known.filter { !subset.contains(cell(p, at: $0)) }
                        consider(.category(p, subset, levels), improvement(left, right))
                    }
                    continue
                }
                let usesForestCategoryMeans = usesForestOrder && categorical
                let keys: [Cell]
                let grouped: [[Int]]
                if usesForestOrder {
                    let sortedValues: [Double]
                    if categorical {
                        let means = groups.mapValues { rows in
                            rows.reduce(0.0) { $0 + records[$1].value } / Double(rows.count)
                        }
                        sortedValues = known.map { means[cell(p, at: $0), default: 0] }
                    } else {
                        sortedValues = known.map { cell(p, at: $0).number ?? 0 }
                    }
                    // The native sort can permute ties, changing the rounding of the response sums.
                    let order = try CARTClassificationFolds.sortedRows(sortedValues, cancellation: cancellation)
                    let byValue = Dictionary(grouping: order) { sortedValues[$0] }
                    let orderedValues = byValue.keys.sorted()
                    keys = orderedValues.map(Cell.number)
                    grouped = orderedValues.map { value in byValue[value, default: []].map { known[$0] } }
                } else if categorical {
                    // LSE considers boundaries between categories ordered by their weighted response means.
                    let estimates = groups.mapValues { center($0, criterion: options.criterion) }
                    keys = levels.sorted {
                        let left = estimates[$0, default: 0], right = estimates[$1, default: 0]
                        if left != right { return left < right }
                        return options.criterion == .squared ? Cell.levelPrecedes($0, $1) : label($0) < label($1)
                    }
                    grouped = keys.map { groups[$0, default: []] }
                } else {
                    keys = levels.sorted { ($0.number ?? 0) < ($1.number ?? 0) }
                    grouped = keys.map { groups[$0, default: []] }
                }
                guard keys.count >= 2 else { continue }
                let sorted = grouped.flatMap { $0 }
                let usesTreeNetSums = treeNetNumeric && options.criterion == .squared
                let usesNativeSums = usesTreeNetSums || usesForestSums
                let totalRows = usesNativeSums ? known : sorted
                let offset = usesNativeSums ? 0 : estimate
                let mass = weight(totalRows)
                let sum = usesForestSums ? forestSum : totalRows.reduce(0.0) {
                    $0 + records[$1].weight * (records[$1].value - offset)
                }
                var count = 0, leftMass = 0.0, leftSum = 0.0
                var remainingMass = mass, remainingSum = sum
                var bestNumericGain = 0.0
                var categories = Set<Cell>()
                // TreeNet scans numeric cuts from the high end and keeps the first tied cut.
                for step in 0..<(keys.count - 1) {
                    let i = treeNetNumeric ? keys.count - 2 - step : step
                    if i.isMultiple(of: 128) { try cancellation() }
                    let group = grouped[treeNetNumeric ? i + 1 : i]
                    count += group.count
                    for position in group.indices {
                        let index = group[usesTreeNetSums ? group.count - 1 - position : position]
                        if usesForestCategoryMeans { categories.insert(cell(p, at: index)) }
                        let rowWeight = records[index].weight
                        let weightedValue = rowWeight * (records[index].value - offset)
                        leftMass += rowWeight
                        leftSum += weightedValue
                        if usesNativeSums {
                            // Both native forest and TreeNet kernels remove each scanned row from the right sum.
                            remainingMass -= rowWeight
                            remainingSum -= weightedValue
                        }
                    }
                    if categorical && !usesForestCategoryMeans { categories.insert(keys[i]) }
                    guard count >= splitMinimum, sorted.count - count >= splitMinimum else { continue }
                    let score: Double
                    if options.criterion == .squared {
                        if usesForestSums {
                            score = remainingSum * remainingSum / remainingMass + leftSum * leftSum / leftMass - forestCorrection
                        } else if usesTreeNetSums {
                            guard leftMass > 0, remainingMass > 0 else { continue }
                            let difference = leftSum / leftMass - remainingSum / remainingMass
                            score = (difference * difference) * (leftMass * remainingMass) / mass
                        } else {
                            score = squaredGain(leftMass: leftMass, leftSum: leftSum, mass: mass, sum: sum)
                        }
                        if !categorical {
                            guard score.isFinite, score > bestNumericGain else { continue }
                            // CART uses a symmetric relative tolerance for gains at nearby numeric cuts.
                            if !treeNetNumeric, !forestRegression,
                               (score - bestNumericGain) / score <= 5e-9 * (1 + bestNumericGain / score) {
                                continue
                            }
                            bestNumericGain = score
                        }
                    } else {
                        let boundary = treeNetNumeric ? sorted.count - count : count
                        score = improvement(Array(sorted[..<boundary]), Array(sorted[boundary...]))
                    }
                    let rule: Rule
                    if categorical {
                        rule = .category(p, categories, levels)
                    } else if let missingSplit {
                        // The native splitter can retain the numeric gain while storing a missing-only split.
                        rule = missingSplit
                    } else {
                        let lower = keys[i].number ?? 0, upper = keys[i + 1].number ?? 0
                        if treeNetNumeric {
                            let mean = (lower + upper) / 2
                            let cutoff = mean.isFinite ? mean : lower / 2 + upper / 2
                            rule = .treeNetNumeric(p, cutoff == lower ? upper : cutoff)
                        } else {
                            rule = .numeric(p, midpoint(lower, upper))
                        }
                    }
                    consider(rule, score)
                }
            }
            let candidates = predictorOrder.compactMap { byPredictor[$0] }
            guard let strongest = candidates.max(by: { $0.improvement < $1.improvement }) else { return nil }
            if treeNet || forestRegression { return strongest }
            // CART gives the tied group its highest score and orders its splits by worksheet column number.
            let tied = candidates.lazy.filter { (strongest.improvement - $0.improvement) / strongest.improvement < 1e-6 }
            let selected = tied.min {
                predictors[$0.rule.predictor].worksheetColumnNumber < predictors[$1.rule.predictor].worksheetColumnNumber
            } ?? strongest
            return Candidate(rule: selected.rule, improvement: strongest.improvement)
        }

        private func bestForestSplit(_ indices: [Int], search: ForestClassificationSearch,
                                     fixedPredictors: (() -> [Int])?, root: Bool) throws -> Candidate? {
            // The root consumes predictor draws even if it cannot split.
            let rootOrder = root ? fixedPredictors?() : nil
            let usesSubset = fixedPredictors != nil || search.nextPredictor != nil
            let impure = indices.dropFirst().contains { records[$0].value != records[indices[0]].value }
            let minimum = options.minimumLeaf
            guard (root || indices.count >= options.minimumParent), indices.count / 2 >= minimum, !usesSubset || impure else {
                if root, rootOrder == nil, let draw = search.nextPredictor {
                    for _ in 0..<search.attempts { _ = draw() }
                }
                return nil
            }
            let order = rootOrder ?? fixedPredictors?()
            // The native tree gate accepts signed gains above the desktop minimum.
            let minimumGain = -1e10 / forestWeightScale
            var best: Candidate?
            for attempt in 0..<(order?.count ?? search.attempts) {
                try cancellation()
                let p = order?[attempt] ?? search.nextPredictor?() ?? attempt
                let candidate: Candidate?
                if predictors[p].categorical {
                    var groups = Dictionary(grouping: indices) { cell(p, at: $0) }
                    let known = groups.removeValue(forKey: .missing) == nil ? indices : indices.filter { cell(p, at: $0) != .missing }
                    guard groups.count >= 2, known.count / 2 >= minimum else { continue }
                    if classificationCategoryLevels[p].count <= 10 {
                        candidate = try forestExhaustiveCategorySplit(p, groups: groups, indices: known, nodeCount: indices.count)
                    } else if classCount == 2 {
                        candidate = try forestOrderedBinaryCategorySplit(p, groups: groups, indices: known, nodeCount: indices.count)
                    } else {
                        candidate = try forestMulticlassCategorySplit(p, groups: groups, indices: known, nodeCount: indices.count,
                                                                     nextUniform: search.nextUniform)
                    }
                } else {
                    guard indices.allSatisfy({ cell(p, at: $0).number != nil }) else { continue }
                    candidate = try forestNumericSplit(p, indices: indices)
                }
                if let candidate, candidate.improvement > (best?.improvement ?? minimumGain) {
                    best = candidate
                }
            }
            return best
        }

        private func classMass(_ indices: [Int], factors: [Double]? = nil) -> [Double] {
            let mass = indices.reduce(into: Array(repeating: 0.0, count: classCount)) {
                $0[Int(records[$1].value)] += records[$1].weight
            }
            return factors.map { zip(mass, $0).map(*) } ?? mass
        }

        private func classificationImpurity(_ counts: [Double]) -> Double {
            let total = counts.reduce(0, +)
            guard total > 0 else { return 0 }
            if options.classificationCriterion == .entropy {
                return counts.reduce(0) { sum, count in
                    let probability = count / total
                    return probability > 0 ? sum - count * log(probability) : sum
                }
            }
            return counts.reduce(0) { $0 + $1 * (1 - $1 / total) }
        }

        private func classificationVariableGain(rule: Rule, rows: [Int]) -> Double {
            let partition = rows.reduce(into: (left: [Int](), right: [Int]())) { parts, row in
                guard let left = rule.left(cell(rule.predictor, at: row)) else { return }
                if left { parts.left.append(row) } else { parts.right.append(row) }
            }
            if case .category = rule,
               min(partition.left.count, partition.right.count) < options.minimumLeaf { return 0 }
            let full = classMass(rows, factors: splitClassFactors)
            var left = classMass(partition.left, factors: splitClassFactors)
            var right = classMass(partition.right, factors: splitClassFactors)
            // Recover the node's class weights in the observed branches before measuring improvement.
            for i in full.indices {
                let observed = left[i] + right[i]
                guard observed > 0 else { continue }
                let scale = full[i] / observed
                left[i] *= scale
                right[i] *= scale
            }
            let gain = classificationGain(left: left, right: right, baseline: classificationImpurity(zip(left, right).map(+)))
            let penalty = splitPenalty(rule.predictor, availableCount: partition.left.count + partition.right.count,
                                       nodeCount: rows.count)
            return max(0, gain * penalty)
        }

        private func classificationGain(left: [Double], right: [Double], baseline: Double) -> Double {
            if options.classificationCriterion == .twoing, classCount > 2 {
                let leftMass = left.reduce(0, +), rightMass = right.reduce(0, +)
                guard leftMass > 0, rightMass > 0 else { return 0 }
                let separation = zip(left, right).reduce(0.0) { sum, pair in
                    sum + abs(pair.0 / leftMass - pair.1 / rightMass)
                }
                return (leftMass / (leftMass + rightMass)) * rightMass * separation * separation
            }
            return baseline - classificationImpurity(left) - classificationImpurity(right)
        }

        private func forestNumericSplit(_ predictor: Int, indices: [Int]) throws -> Candidate? {
            var right = classMass(indices)
            guard right.lazy.filter({ $0 > 0 }).prefix(2).count == 2 else { return nil }
            let ranks = forestNumericRanks[predictor]
            let sorted = indices.sorted { ranks[records[$0].row] < ranks[records[$1].row] }
            var left = Array(repeating: 0.0, count: classCount)
            var leftWeight = 0.0, rightWeight = right.reduce(0, +)
            var leftSquares = 0.0, rightSquares = right.reduce(0) { $0 + $1 * $1 }
            let baseline = rightSquares / rightWeight
            let minimumWeight = 1e-5 / forestWeightScale
            let penalty = splitPenalty(predictor, availableCount: indices.count, nodeCount: indices.count)
            var best: Candidate?
            for position in sorted.indices.dropLast() {
                if position.isMultiple(of: 128) { try cancellation() }
                let index = sorted[position], next = sorted[position + 1]
                let record = records[index], label = Int(record.value), weight = record.weight
                // The numeric splitter updates the sums of squared class weights one row at a time.
                leftSquares += (2 * left[label] + weight) * weight
                rightSquares += (weight - 2 * right[label]) * weight
                left[label] += weight
                right[label] -= weight
                leftWeight += weight
                rightWeight -= weight
                guard position + 1 >= options.minimumLeaf, sorted.count - position - 1 >= options.minimumLeaf,
                      leftWeight > minimumWeight, rightWeight > minimumWeight, record.value != records[next].value,
                      let cutoff = cell(predictor, at: index).number,
                      let upper = cell(predictor, at: next).number, cutoff < upper else { continue }
                let gain = ((rightSquares / rightWeight + leftSquares / leftWeight) - baseline) * penalty
                if gain.isFinite, gain > (best?.improvement ?? -Double.greatestFiniteMagnitude) {
                    best = Candidate(rule: .numeric(predictor, cutoff), improvement: gain)
                }
            }
            return best
        }

        private func classificationSplit(_ p: Int, groups: [Cell: [Int]], known: [Int], nodeCount: Int) throws -> Candidate? {
            let categorical = predictors[p].categorical
            let total = classMass(known, factors: splitClassFactors)
            let baseline = classificationImpurity(total)
            guard baseline > 0 else { return nil }
            let penalty = splitPenalty(p, availableCount: known.count, nodeCount: nodeCount)
            let minimum = options.minimumLeaf
            let randomSearch = categorical && classCount > 2
            let keys = randomSearch ? classificationCategoryLevels[p] : groups.keys.sorted(by: Cell.levelPrecedes)
            let levels = Set(groups.keys)
            let counts = keys.map { groups[$0, default: []].count }
            let masses = keys.map { classMass(groups[$0, default: []], factors: splitClassFactors) }
            func gain(_ left: [Double], count: Int) -> Double {
                guard count >= minimum, known.count - count >= minimum else { return 0 }
                let right = zip(total, left).map { max(0, $0 - $1) }
                return classificationGain(left: left, right: right, baseline: baseline)
            }
            if randomSearch {
                return try randomizedClassificationSplit(keys: keys, counts: counts, masses: masses, gain: gain)
                    .map { Candidate(rule: .category(p, $0.levels.intersection(levels), levels), improvement: $0.gain * penalty) }
            }
            var best: Candidate?
            func consider(_ left: [Double], count: Int, rule: @autoclosure () -> Rule) {
                let score = gain(left, count: count) * penalty
                if score > ((best?.improvement ?? 0) + baseline * 1e-14) {
                    best = Candidate(rule: rule(), improvement: score)
                }
            }
            let groupMasses = masses.map { $0.reduce(0, +) }
            let order = categorical ? keys.indices.sorted {
                let lhs = groupMasses[$0] > 0 ? masses[$0][1] / groupMasses[$0] : 0
                let rhs = groupMasses[$1] > 0 ? masses[$1][1] / groupMasses[$1] : 0
                return lhs == rhs ? $0 < $1 : lhs < rhs
            } : Array(keys.indices)
            var left = Array(repeating: 0.0, count: classCount)
            var subset = Set<Cell>()
            var count = 0
            for step in 0..<(order.count - 1) {
                if step.isMultiple(of: 128) { try cancellation() }
                let i = order[step]
                for j in left.indices { left[j] += masses[i][j] }
                count += counts[i]
                if categorical { subset.insert(keys[i]) }
                let lower = keys[i].number ?? 0
                consider(left, count: count, rule: categorical ? .category(p, subset, levels)
                    : .numeric(p, midpoint(lower, keys[order[step + 1]].number ?? 0)))
            }
            return best
        }

        private func forestExhaustiveCategorySplit(_ predictor: Int, groups: [Cell: [Int]], indices: [Int],
                                                   nodeCount: Int) throws -> Candidate? {
            let totals = classMass(indices)
            guard totals.lazy.filter({ $0 > 0 }).prefix(2).count == 2 else { return nil }
            let levels = classificationCategoryLevels[predictor]
            let counts = levels.map { groups[$0, default: []].count }
            let masses = levels.map { classMass(groups[$0, default: []]) }
            let totalWeight = totals.reduce(0, +)
            let baseline = totals.reduce(0) { $0 + $1 * $1 } / totalWeight
            let penalty = splitPenalty(predictor, availableCount: indices.count, nodeCount: nodeCount)
            let lastLevel = levels.count - 1
            var bestGain = -Double.greatestFiniteMagnitude, bestMask = 0
            // Native masks enumerate the right branch in code order, with the last code fixed on the left.
            for mask in 1..<(1 << lastLevel) {
                if mask.isMultiple(of: 64) { try cancellation() }
                var right = Array(repeating: 0.0, count: classCount)
                var rightCount = 0
                for code in 0..<lastLevel where mask & (1 << code) != 0 {
                    rightCount += counts[code]
                    for label in right.indices { right[label] += masses[code][label] }
                }
                guard rightCount >= options.minimumLeaf, indices.count - rightCount >= options.minimumLeaf else { continue }
                let rightWeight = right.reduce(0, +), leftWeight = totalWeight - rightWeight
                guard rightWeight > 0, leftWeight > 0 else { continue }
                let rightSquares = right.reduce(0) { $0 + $1 * $1 }
                let leftSquares = zip(totals, right).reduce(0.0) { sum, masses in
                    let weight = masses.0 - masses.1
                    return sum + weight * weight
                }
                let gain = ((leftSquares / leftWeight + rightSquares / rightWeight) - baseline) * penalty
                if gain.isFinite, gain > bestGain {
                    bestGain = gain
                    bestMask = mask
                }
            }
            guard bestMask != 0 else { return nil }
            let left = Set(levels.indices.filter { bestMask & (1 << $0) == 0 }.map { levels[$0] })
            return Candidate(rule: .category(predictor, left, Set(levels)), improvement: bestGain)
        }

        private func forestOrderedBinaryCategorySplit(_ predictor: Int, groups: [Cell: [Int]], indices: [Int],
                                                      nodeCount: Int) throws -> Candidate? {
            var left = classMass(indices)
            guard left[0] > 0, left[1] > 0 else { return nil }
            let levels = classificationCategoryLevels[predictor]
            // Code zero is the reserved missing category and participates in the native sort.
            let masses = [[0.0, 0.0]] + levels.map { classMass(groups[$0, default: []]) }
            let counts = [0] + levels.map { groups[$0, default: []].count }
            let weights = masses.map { $0[0] + $0[1] }
            let shares = zip(masses, weights).map { mass, weight in weight > 0 ? mass[0] / weight : 0 }
            let order = try CARTClassificationFolds.sortedRows(shares, cancellation: cancellation)
            var right = [0.0, 0.0]
            var leftWeight = left[0] + left[1], rightWeight = 0.0
            let baseline = (left[0] * left[0] + left[1] * left[1]) / leftWeight
            let penalty = splitPenalty(predictor, availableCount: indices.count, nodeCount: nodeCount)
            let minimumLeftWeight = 10 / forestWeightScale, minimumRightWeight = 1 / forestWeightScale
            var rightCount = 0, bestGain = -Double.greatestFiniteMagnitude
            var cutoff: Double?
            for position in 1..<(order.count - 1) {
                if position.isMultiple(of: 128) { try cancellation() }
                let code = order[position], following = order[position + 1]
                rightCount += counts[code]
                rightWeight += weights[code]
                leftWeight -= weights[code]
                for label in 0..<2 {
                    right[label] += masses[code][label]
                    left[label] -= masses[code][label]
                }
                guard shares[following] - shares[code] > 1e-7,
                      leftWeight > minimumLeftWeight, rightWeight > minimumRightWeight,
                      rightCount >= options.minimumLeaf, indices.count - rightCount >= options.minimumLeaf else { continue }
                let rightSquares = right[0] * right[0] + right[1] * right[1]
                let leftSquares = left[0] * left[0] + left[1] * left[1]
                let gain = ((rightSquares / rightWeight + leftSquares / leftWeight) - baseline) * penalty
                if gain.isFinite, gain > bestGain {
                    bestGain = gain
                    cutoff = (shares[code] + shares[following]) * 0.5
                }
            }
            guard let cutoff else { return nil }
            let leftLevels = Set(levels.indices.filter { shares[$0 + 1] >= cutoff }.map { levels[$0] })
            return Candidate(rule: .category(predictor, leftLevels, Set(levels)), improvement: bestGain)
        }

        private func forestMulticlassCategorySplit(_ predictor: Int, groups: [Cell: [Int]], indices: [Int], nodeCount: Int,
                                                   nextUniform: () -> Float) throws -> Candidate? {
            let totals = classMass(indices)
            guard totals.lazy.filter({ $0 > 0 }).prefix(2).count == 2 else { return nil }
            let levels = classificationCategoryLevels[predictor]
            let masses = levels.map { classMass(groups[$0, default: []]) }
            let weights = masses.map { $0.reduce(0, +) }
            let baseline = totals.reduce(0) { $0 + $1 * $1 } / totals.reduce(0, +)
            let penalty = splitPenalty(predictor, availableCount: indices.count, nodeCount: nodeCount)
            var goesRight = levels.map { _ in nextUniform() < 0.5 }
            var right = Array(repeating: 0.0, count: classCount), left = right
            var rightWeight = 0.0, leftWeight = 0.0
            for code in levels.indices {
                for label in totals.indices {
                    // The native branch adds the category weight once per response class.
                    if goesRight[code] {
                        right[label] += masses[code][label]
                        rightWeight += weights[code]
                    } else {
                        left[label] += masses[code][label]
                        leftWeight += weights[code]
                    }
                }
            }
            var bestGain = -Double.greatestFiniteMagnitude
            for _ in 0..<1000 {
                let previousGain = bestGain
                for code in levels.indices where weights[code] > 0 {
                    if code.isMultiple(of: 64) { try cancellation() }
                    let sign = goesRight[code] ? -1.0 : 1.0
                    var movedRight = right, movedLeft = left
                    var movedRightWeight = rightWeight, movedLeftWeight = leftWeight
                    for label in totals.indices {
                        movedRight[label] += sign * masses[code][label]
                        movedLeft[label] -= sign * masses[code][label]
                        movedRightWeight += sign * weights[code]
                        movedLeftWeight -= sign * weights[code]
                    }
                    var score = 0.0
                    if movedRightWeight > 0, movedLeftWeight > 0 {
                        for label in totals.indices {
                            score += movedRight[label] * movedRight[label] / movedRightWeight
                                + movedLeft[label] * movedLeft[label] / movedLeftWeight
                        }
                    }
                    let gain = (score - baseline) * penalty
                    guard gain.isFinite, gain > bestGain else { continue }
                    bestGain = gain
                    goesRight[code].toggle()
                    (right, left) = (movedRight, movedLeft)
                    (rightWeight, leftWeight) = (movedRightWeight, movedLeftWeight)
                }
                if bestGain == previousGain { break }
            }
            let leftLevels = Set(levels.indices.filter { !goesRight[$0] }.map { levels[$0] })
            let leftCount = leftLevels.reduce(0) { $0 + groups[$1, default: []].count }
            guard leftCount >= options.minimumLeaf, indices.count - leftCount >= options.minimumLeaf else { return nil }
            return Candidate(rule: .category(predictor, leftLevels, Set(levels)), improvement: bestGain)
        }

        private func randomizedClassificationSplit(keys: [Cell], counts: [Int], masses: [[Double]],
                                                   gain: ([Double], Int) -> Double) throws -> (levels: Set<Cell>, gain: Double)? {
            var generator = CARTHoldout.MersenneTwister(seed: 5_489)
            var trial = Array(repeating: false, count: keys.count)
            var winner: [Bool]?
            var bestGain = 0.0
            func accept() -> Bool {
                var left = Array(repeating: 0.0, count: classCount)
                var count = 0
                for i in trial.indices where trial[i] {
                    count += counts[i]
                    for j in left.indices { left[j] += masses[i][j] }
                }
                let score = gain(left, count)
                guard score > 1e-11, 2 * (score - bestGain) > 1e-8 * (score + bestGain) else { return false }
                winner = trial
                bestGain = score
                return true
            }
            for _ in 0..<200 {
                try cancellation()
                for i in trial.indices { trial[i] = generator.unitInterval() <= 0.5 }
                _ = accept()
            }
            // Minitab changes branch orientation before checking single-category moves.
            if let winner { trial = winner.map { !$0 } }
            for _ in 0..<10 {
                let previous = bestGain
                let order = trial.indices.map { (index: $0, key: generator.unitInterval()) }.sorted { $0.key < $1.key }
                for (index, _) in order {
                    try cancellation()
                    trial[index].toggle()
                    if !accept() { trial[index].toggle() }
                }
                if bestGain == previous { break }
            }
            return winner.map { included in
                (Set(keys.indices.compactMap { included[$0] ? keys[$0] : nil }), bestGain)
            }
        }

        private func squaredGain(leftMass: Double, leftSum: Double, mass: Double, sum: Double) -> Double {
            let rightMass = mass - leftMass
            guard leftMass > 0, rightMass > 0 else { return 0 }
            let difference = leftSum / leftMass - (sum - leftSum) / rightMass
            return ((leftMass * rightMass) / mass) * difference * difference
        }

        private func midpoint(_ a: Double, _ b: Double) -> Double {
            max(a, min(b.nextDown, a / 2 + b / 2))
        }

        private func splitPenalty(_ predictor: Int, availableCount: Int, nodeCount: Int) -> Double {
            let completeness: Double
            if !forestMissingPenalties.isEmpty {
                completeness = forestMissingPenalties[predictor]
            } else {
                completeness = options.missingValuePenalty > 0 && availableCount < nodeCount
                    ? pow(Double(availableCount) / Double(nodeCount), options.missingValuePenalty) : 1
            }
            guard !categoryLevelCounts.isEmpty, categoryLevelCounts[predictor] > 1 else { return completeness }
            let levels = categoryLevelCounts[predictor]
            let categoryBase = min(1, log2(Double(nodeCount)) / Double(levels - 1))
            return completeness * pow(categoryBase, options.categoryPenalty)
        }

        private func surrogate(_ predictor: Int, known: [(Int, Bool)], nodeRows: [Int], leftWeight: Double,
                               rightWeight: Double) -> Surrogate? {
            let observed = known.filter { cell(predictor, at: $0.0) != .missing }
            let majorityWeight = max(leftWeight, rightWeight)
            let minorityWeight = min(leftWeight, rightWeight)
            guard observed.count >= 2, minorityWeight > 0 else { return nil }
            var winner: Rule?, flipped = false, best = majorityWeight
            if predictors[predictor].categorical {
                let levels = Dictionary(grouping: observed) { cell(predictor, at: $0.0) }
                var subset = Set<Cell>(), score = 0.0
                for (key, rows) in levels {
                    let mass = rows.reduce(into: (0.0, 0.0)) { value, row in
                        if row.1 { value.0 += records[row.0].weight }
                        else { value.1 += records[row.0].weight }
                    }
                    if mass.0 >= mass.1 { subset.insert(key) }
                    score += max(mass.0, mass.1)
                }
                if score > best, !subset.isEmpty, subset.count < levels.count {
                    winner = .category(predictor, subset, Set(levels.keys))
                    best = score
                }
            } else {
                let sorted = observed.sorted { (cell(predictor, at: $0.0).number ?? 0) < (cell(predictor, at: $1.0).number ?? 0) }
                var balance = 0.0
                for i in 0..<(sorted.count - 1) {
                    let row = sorted[i]
                    balance += (row.1 ? 1 : -1) * records[row.0].weight
                    guard let a = cell(predictor, at: row.0).number, let b = cell(predictor, at: sorted[i + 1].0).number, a < b else { continue }
                    // Start with the full primary branch weights, then move the observed values below the cut.
                    let score = max(rightWeight + balance, leftWeight - balance)
                    if (score - best) / (score + best) > 5e-13 {
                        winner = .numeric(predictor, midpoint(a, b))
                        flipped = balance < 0
                        best = score
                    }
                }
            }
            let association = (best - majorityWeight) / minorityWeight
            guard let winner, association >= 1e-5 else { return nil }
            let left = observed.compactMap { winner.left(cell(predictor, at: $0.0)) != flipped ? $0.0 : nil }
            let right = observed.compactMap { winner.left(cell(predictor, at: $0.0)) == flipped ? $0.0 : nil }
            guard !left.isEmpty, !right.isEmpty else { return nil }
            let importance: Double
            if classCount > 0, !forestClassifier {
                importance = classificationVariableGain(rule: winner, rows: nodeRows)
            } else {
                let rows = observed.map(\.0)
                let gain = loss(rows, center: center(rows, criterion: options.criterion))
                    - loss(left, center: center(left, criterion: options.criterion))
                    - loss(right, center: center(right, criterion: options.criterion))
                let availableCount = options.missingValuePenalty > 0
                    ? nodeRows.count { cell(predictor, at: $0) != .missing } : nodeRows.count
                let penalty = splitPenalty(predictor, availableCount: availableCount, nodeCount: nodeRows.count)
                importance = max(0, gain * penalty)
            }
            return Surrogate(rule: winner, reversed: flipped, association: min(1, association),
                             improvement: importance,
                             routesUnobservedCategoriesLeft: predictors[predictor].categorical ? true : nil)
        }

        func responseVariance(_ indices: [Int]) -> Double {
            loss(indices, center: center(indices, criterion: .squared)) / weight(indices)
        }

        func lossDeviations(_ indices: [Int]) -> [Double] {
            let reference = center(indices, criterion: options.criterion)
            return indices.map { observationLoss(records[$0].value, fitted: reference) }
        }

        private func observationLoss(_ response: Double, fitted: Double) -> Double {
            let deviation = abs(response - fitted)
            return options.criterion == .squared ? pow(deviation, 2) : deviation
        }

        func pooledRelativeScore(_ indices: [Int], predicted: [Double], baseline: [Double], reference: Double,
                                 weightScale: Double) -> Score {
            let errors = zip(indices, predicted).map { observationLoss(records[$0.0].value, fitted: $0.1) }
            let relativeError = zip(indices, errors).reduce(0.0) { $0 + records[$1.0].weight * ($1.1 / reference) }
            // The ratio variance uses paired residual and baseline errors for the same observation.
            let variance = indices.indices.reduce(0.0) { variance, offset in
                let residual = errors[offset] / reference - relativeError * (baseline[offset] / reference)
                return variance + records[indices[offset]].weight * residual * residual
            }
            return Score(mean: relativeError, uncertainty: sqrt(variance) / sqrt(weightScale))
        }

        func score(_ indices: [Int], predicted: [Double], scale: Double) -> Score {
            let errors = zip(indices, predicted).map { index, estimate -> Double in
                let error = abs(records[index].value - estimate)
                return options.criterion == .squared ? error * error / scale : error
            }
            let mass = weight(indices)
            let mean = zip(indices, errors).reduce(0) { $0 + (records[$1.0].weight / mass) * $1.1 }
            let variance = zip(indices, errors).reduce(0) { $0 + (records[$1.0].weight / mass) * pow($1.1 - mean, 2) }
            return Score(mean: mean, uncertainty: sqrt(variance / Double(max(1, indices.count - 1))))
        }

        func metrics(_ indices: [Int], predicted: [Double]) -> [Double?] {
            let mean = center(indices, criterion: .squared)
            var sum = 0.0, total = 0.0, absolute = 0.0, relative = 0.0, nonzero = 0.0
            for (index, fitted) in zip(indices, predicted) {
                let row = records[index]
                let error = abs(row.value - fitted)
                sum += row.weight * error * error
                total += row.weight * pow(row.value - mean, 2)
                absolute += row.weight * error
                if row.value != 0 {
                    relative += row.weight * (error / abs(row.value))
                    nonzero += row.weight
                }
            }
            let mse = sum / weight(indices)
            return [total > 0 ? 100 * (1 - sum / total) : nil, sqrt(mse), mse, absolute / weight(indices),
                    nonzero > 0 ? relative / nonzero : nil].map { $0?.isFinite == true ? $0 : nil }
        }
    }
}

extension CARTRegression {
    public static let classificationTitle = "Дерево классификации (CART)"
    static let bestClassificationEffectivenessTitle = "Эффективность классификации · лучшие конечные узлы"
    static let worstClassificationEffectivenessTitle = "Эффективность классификации · худшие конечные узлы"

    static func isClassificationTerminalTable(_ title: String) -> Bool {
        [bestClassificationEffectivenessTitle, worstClassificationEffectivenessTitle,
         bestTerminalCriteriaTitle, worstTerminalCriteriaTitle].contains { title == $0 || title.hasPrefix($0 + " · ") }
    }


    enum ClassPrior {
        case equal, observed, specified([Double])
    }

    struct ClassCost {
        let predicted: Int
        let actual: Int
        let value: Double
    }

    private struct ClassificationCosts {
        let classCount: Int
        let overrides: [Int: Double]
        let scale: Double

        init(_ entries: [ClassCost], classCount: Int) throws {
            self.classCount = classCount
            var overrides: [Int: Double] = [:]
            for entry in entries {
                guard (1...classCount).contains(entry.actual), (1...classCount).contains(entry.predicted),
                      entry.actual != entry.predicted, entry.value > 0, entry.value.isFinite else {
                    throw SigmaError.invalid("Для COST укажите разные номера классов и положительную стоимость.")
                }
                let key = (entry.actual - 1) * classCount + entry.predicted - 1
                guard overrides.updateValue(entry.value, forKey: key) == nil else {
                    throw SigmaError.invalid("Пара классов COST указана повторно.")
                }
            }
            self.overrides = overrides
            self.scale = max(1, overrides.values.max() ?? 1)
        }

        var isUnit: Bool { overrides.values.allSatisfy { $0 == 1 } }

        func value(actual: Int, prediction: Int) -> Double {
            actual == prediction ? 0 : overrides[actual * classCount + prediction, default: 1]
        }

        func decision(_ mass: [Double]) -> (prediction: Int, cost: Double) {
            let present = mass.indices.filter { mass[$0] > 0 }
            if present.count == 1 { return (present[0], 0) }
            var best = (prediction: 0, cost: Double.infinity)
            for prediction in mass.indices {
                let cost = present.reduce(0.0) { sum, actual in
                    sum + (value(actual: actual, prediction: prediction) / scale) * mass[actual]
                }
                if cost < best.cost * 0.99999 { best = (prediction, cost) }
            }
            return best
        }

        func splitFactors() -> [Double] {
            var defaults = Array(repeating: classCount - 1, count: classCount)
            var sums = Array(repeating: 0.0, count: classCount)
            for key in overrides.keys.sorted() {
                let actual = key / classCount
                defaults[actual] -= 1
                sums[actual] += overrides[key, default: 1] / scale
            }
            for level in sums.indices { sums[level] += Double(defaults[level]) / scale }
            let largest = sums.max() ?? 1
            return sums.map { $0 / largest }
        }

    }

    struct ClassificationResult {
        var report: AnalysisRun
        let predictions: [Cell]
        let leafIDs: [Cell]
        let probabilities: [[Cell]]
        let odds: [Cell]?
        let sample: [Cell]
        let sampleKind: Column.Kind
    }

    private static func relativeCost(_ value: Double?, baseline: Double) -> Cell {
        guard let value, baseline > 0 else { return .missing }
        let relativeCost = value / baseline
        return relativeCost.isFinite ? .number(relativeCost) : .missing
    }

    private static func classificationSummary(_ variant: StoredVariant, classes: [Cell], baseline: Double) -> MinitabProjectTable {
        let training = variant.training.first ?? nil
        let validation = variant.validation.first ?? nil
        var rows: [[Cell]] = [
            [.text("Относительная стоимость"), relativeCost(training, baseline: baseline),
             relativeCost(validation, baseline: baseline)],
            [.text("Доля ошибок"), (variant.trainingErrorRate ?? training).map(Cell.number) ?? .missing,
             (variant.validationErrorRate ?? validation).map(Cell.number) ?? .missing],
        ]
        if let logLoss = variant.trainingLogLoss {
            rows.append([.text("Среднее отрицательное логарифмическое правдоподобие"), .number(logLoss),
                         variant.validationLogLoss.map(Cell.number) ?? .missing])
        }
        if classes.count == 2, let diagnostic = variant.classDiagnostics?.first {
            let trainingAUC = diagnostic.trainingROC?.area ?? CARTClassificationDiagnostics.auc(diagnostic.training)
            let validationAUC = diagnostic.validationROC?.area ?? diagnostic.validation.flatMap(CARTClassificationDiagnostics.auc)
            let trainingLift = variant.nativeReport?.trainingLift ?? CARTClassificationDiagnostics.liftAtTenPercent(diagnostic.training)
            let validationLift = variant.nativeReport?.validationLift ?? diagnostic.validation.flatMap(CARTClassificationDiagnostics.liftAtTenPercent)
            rows.append([.text("ROC AUC"), trainingAUC.map(Cell.number) ?? .missing, validationAUC.map(Cell.number) ?? .missing])
            let trainingInterval = variant.nativeReport?.trainingInterval ?? diagnostic.trainingROC?.interval
            let validationInterval = variant.nativeReport?.validationInterval ?? diagnostic.validationROC?.interval
            if trainingInterval != nil || validationInterval != nil {
                if variant.nativeReport != nil {
                    rows.append([.text("95% ДИ ROC AUC · нижняя граница"), trainingInterval.map { .number($0.lowerBound) } ?? .missing,
                                 validationInterval.map { .number($0.lowerBound) } ?? .missing])
                    rows.append([.text("95% ДИ ROC AUC · верхняя граница"), trainingInterval.map { .number($0.upperBound) } ?? .missing,
                                 validationInterval.map { .number($0.upperBound) } ?? .missing])
                } else {
                    let format = FloatingPointFormatStyle<Double>.number.precision(.fractionLength(4)).grouping(.never)
                    func intervalCell(_ interval: ClosedRange<Double>?) -> Cell {
                        guard let interval else { return .missing }
                        return .text("\(interval.lowerBound.formatted(format)) … \(interval.upperBound.formatted(format))")
                    }
                    rows.append([.text("95% ДИ ROC AUC"), intervalCell(trainingInterval), intervalCell(validationInterval)])
                }
            }
            rows.append([.text("Lift (10%)"), trainingLift.map(Cell.number) ?? .missing, validationLift.map(Cell.number) ?? .missing])
        }
        return .init(section: nil, title: "Сводка модели", headers: ["Показатель", "Обучение", "Проверка"], rows: rows)
    }

    private static func classificationCurveTables(_ variant: StoredVariant, archive: ClassificationArchive,
                                                   requested: Set<CARTClassificationCurve>,
                                                   crossValidated: Bool,
                                                   cancellation: () throws -> Void) throws -> [MinitabProjectTable] {
        let levels = archive.classes.count == 2 ? [archive.event] : Array(archive.classes.indices)
        guard let diagnostics = variant.classDiagnostics, diagnostics.count == levels.count else { return [] }
        return try CARTClassificationCurve.allCases.filter(requested.contains).flatMap { kind in
            try zip(diagnostics, levels).compactMap { comparison, level in
                try comparison.table(kind, event: archive.classes[level], trainingLabel: CARTClassificationDiagnostics.trainingLabel,
                                     validationLabel: CARTClassificationDiagnostics.validationLabel, crossValidated: crossValidated,
                                     matchArchivedROC: variant.nativeReport != nil,
                                     cancellation: cancellation)
            }
        }
    }

    private static func classificationConfusion(_ counts: [Int: Int], classes: [Cell], title: String) -> MinitabProjectTable {
        .init(section: nil, title: title, headers: ["Фактический класс"] + classes.map(\.text),
              rows: classes.indices.map { actual in
                  [classes[actual]] + classes.indices.map { .number(Double(counts[actual * classes.count + $0, default: 0])) }
              })
    }

    struct ClassificationReportOptions: Codable, Equatable, Sendable {
        var confusion: Bool
        var misclassification: Bool
        var rates: Set<ClassificationErrors.Rate>
        var priors: [Double] = []
        var overrides: [Int: Double] = [:]
        var weightScale: Double? = nil
        var holdout = false
    }

    private static func classificationErrorTables(_ variant: StoredVariant, archive: ClassificationArchive) throws -> [MinitabProjectTable] {
        guard let options = archive.errorReports, options.confusion || options.misclassification else { return [] }
        let size = archive.classes.count * archive.classes.count
        let training = variant.weightedTrainingCounts ?? variant.trainingCounts?.mapValues(Double.init) ?? [:]
        let validation = variant.weightedValidationCounts ?? variant.validationCounts?.mapValues(Double.init)
        let samples = [training] + (validation.map { [$0] } ?? [])
        guard options.priors.count == archive.classes.count, options.priors.allSatisfy({ (0...1).contains($0) }),
              options.overrides.allSatisfy({ (0..<size).contains($0.key) && $0.value.isFinite && $0.value > 0 }),
              samples.allSatisfy({ sample in
                  sample.allSatisfy { (0..<size).contains($0.key) && $0.value.isFinite && $0.value > 0 }
              }),
              options.weightScale.map({ $0.isFinite && $0 > 0 }) ?? true else {
            throw SigmaError.invalid("Повреждена статистика ошибок классификации CART.")
        }
        return ClassificationErrors.tables(classes: archive.classes, order: archive.probabilityOrder,
                                            samples: samples, settings: options)
    }

    static func classify(response: Column, predictors: [Predictor], weight: Column?, event: Cell?,
                         prior: ClassPrior, costs: [ClassCost], options: Options, sheet: Worksheet, storeProbabilities: Bool,
                         storeOdds: Bool, retainRowOutputs: Bool, storeSample: Bool,
                         curves: Set<CARTClassificationCurve>, importancePercent: Double?,
                         terminalReports: TerminalStatisticsOptions?, errorReports: ClassificationReportOptions,
                         cancellation: @escaping () throws -> Void) throws -> ClassificationResult {
        let ids = predictors.map(\.column.id)
        guard response.kind != .dateSerial, !ids.isEmpty, Set(ids).count == ids.count, !ids.contains(response.id),
              predictors.allSatisfy({ $0.categorical ? $0.column.kind != .dateSerial : $0.column.kind == .numeric }),
              weight.map({ $0.kind == .numeric && !ids.contains($0.id) && $0.id != response.id }) ?? true,
              options.minimumParent >= 2, options.minimumLeaf >= 1, (1...1024).contains(options.maximumDepth),
              (1...1024).contains(options.maximumLeaves), options.standardErrors.isFinite else {
            throw SigmaError.invalid("Проверьте отклик, предикторы и параметры классификации CART.")
        }
        let values = predictors.map { predictor in
            (0..<sheet.rowCount).map { row -> Cell in
                guard predictor.column.values.indices.contains(row) else { return .missing }
                let value = predictor.column.values[row]
                return value.number?.isFinite == false ? .missing : value
            }
        }
        let rows = try response.values.prefix(sheet.rowCount).enumerated().compactMap { row, value -> (Int, Cell, Double)? in
            if row.isMultiple(of: 4096) { try cancellation() }
            let w = weight.map { $0.values.indices.contains(row) ? $0.values[row].number : nil } ?? 1
            if let w, !w.isFinite || w < 0 {
                throw SigmaError.invalid("Веса CART должны быть неотрицательными конечными числами.")
            }
            guard let w, w > 0, value != .missing, value.number?.isFinite != false else { return nil }
            return (row, value, w)
        }
        let classes = Set(rows.map { $0.1 }).sorted(by: Cell.levelPrecedes)
        guard classes.count >= 2, let weightScale = rows.map({ $0.2 }).max(),
              classes.count <= WorkbookReading.maxCells / max(sheet.rowCount, 1) else {
            throw SigmaError.invalid("Для классификации CART нужны два или более класса и допустимый размер таблицы вероятностей.")
        }
        let classIndex = Dictionary(uniqueKeysWithValues: classes.enumerated().map { ($0.element, $0.offset) })
        guard event.map({ classes.count == 2 && classIndex[$0] != nil }) ?? true,
              !storeOdds || classes.count == 2 else {
            throw SigmaError.invalid("Событие и отношение шансов можно указать для двоичного отклика CART.")
        }
        let eventIndex = event.flatMap { classIndex[$0] } ?? classes.count - 1
        let records = rows.map { row, value, weight in
            Observation(row: row, value: Double(classIndex[value] ?? 0),
                        weight: max(weight / weightScale, .leastNonzeroMagnitude))
        }
        let mass = records.reduce(into: Array(repeating: 0.0, count: classes.count)) {
            $0[Int($1.value)] += $1.weight
        }
        let priors: [Double]
        switch prior {
        case .equal: priors = classes.map { _ in 1 / Double(classes.count) }
        case .observed:
            let total = mass.reduce(0, +)
            priors = mass.map { $0 / total }
        case .specified(let probabilities):
            guard probabilities.count == classes.count, probabilities.allSatisfy({ (0...1).contains($0) }),
                  abs(probabilities.reduce(0, +) - 1) <= 1e-10 else {
                throw SigmaError.invalid("Укажите по одной априорной вероятности на класс. Сумма должна быть равна 1.")
            }
            priors = probabilities
        }
        let probabilityMode = options.classificationCriterion == .probability
        let inputCosts = try ClassificationCosts(costs, classCount: classes.count)
        let customCosts = probabilityMode || inputCosts.isUnit ? nil : inputCosts
        let splitFactors = customCosts?.splitFactors()

        let assignment = try assign(records, options: options, rowCount: sheet.rowCount,
                                    foldMethod: .classification, cancellation: cancellation)
        let categoryLevelCounts = options.categoryPenalty > 0 ? predictors.indices.map { index in
            predictors[index].categorical ? Set(values[index].filter { $0 != .missing }).count : 0
        } : []
        let categoryLevels: [Set<Cell>?] = predictors.indices.map { index in
            predictors[index].categorical ? Set(records.lazy.map { values[index][$0.row] }.filter { $0 != .missing }) : nil
        }
        let orderedCategoryLevels = categoryLevels.map { $0?.sorted(by: Cell.levelPrecedes) ?? [] }
        func train(_ indices: [Int]) throws -> ([Node], [Subtree]) {
            let mass = indices.reduce(into: Array(repeating: 0.0, count: classes.count)) {
                $0[Int(records[$1].value)] += records[$1].weight
            }
            let adjusted = records.map { record in
                let index = Int(record.value)
                let probability = mass[index] > 0 ? (record.weight / mass[index]) * priors[index] : 0
                return Observation(row: record.row, value: record.value, weight: probability, rawClassWeight: record.weight)
            }
            let trainer = Trainer(records: adjusted, predictors: predictors, values: values,
                                  categoryLevelCounts: categoryLevelCounts, options: options,
                                  classCount: classes.count, misclassificationCosts: customCosts,
                                  splitClassFactors: splitFactors, classificationCategoryLevels: orderedCategoryLevels,
                                  cancellation: cancellation)
            let nodes = try trainer.grow(indices)
            return (nodes, try prune(nodes, tolerance: 1e-12, cancellation: cancellation))
        }
        let (nodes, trees) = try train(assignment.train)
        typealias Assessment = CARTClassificationDiagnostics.Assessment
        func predictions(_ indices: [Int], _ nodes: [Node], _ tree: Subtree) throws -> [Assessment] {
            try indices.enumerated().map { offset, index in
                if offset.isMultiple(of: 4096) { try cancellation() }
                let record = records[index]
                let node = tree.node(in: nodes, values: values, row: record.row)
                let actual = Int(record.value)
                let distribution = nodes[node].classProbabilities ?? []
                let probabilityLoss = probabilityMode ? distribution.enumerated().reduce(0.0) { sum, entry in
                    let difference = entry.element - (entry.offset == actual ? 1 : 0)
                    return sum + difference * difference
                } : 0
                return Assessment(prediction: Int(nodes[node].center), leaf: node,
                                  actual: actual, weight: record.weight, probabilityLoss: probabilityLoss,
                                  probabilities: nodes[node].empiricalClassProbabilities ?? [])
            }
        }
        func error(_ pairs: [Assessment], crossValidated: Bool = false) -> (score: Score, rate: Double) {
            let totals = pairs.reduce(into: Array(repeating: 0.0, count: classes.count)) {
                $0[$1.actual] += $1.weight
            }
            var misses = 0.0, weight = 0.0, squaredWeight = 0.0, loss = 0.0, squaredLoss = 0.0
            let classConditionalLoss = probabilityMode || crossValidated
            var classMoments = classConditionalLoss
                ? Array(repeating: (first: 0.0, second: 0.0), count: classes.count) : []
            for pair in pairs {
                let share = pair.weight / totals[pair.actual]
                let adjusted = share * priors[pair.actual]
                weight += adjusted
                squaredWeight += adjusted * adjusted
                let missed = pair.actual != pair.prediction
                if missed { misses += adjusted }
                let caseLoss: Double
                if probabilityMode {
                    caseLoss = pair.probabilityLoss
                } else if let customCosts {
                    caseLoss = customCosts.value(actual: pair.actual, prediction: pair.prediction) / customCosts.scale
                } else {
                    caseLoss = missed ? 1 : 0
                }
                if classConditionalLoss {
                    classMoments[pair.actual].first += share * caseLoss
                    classMoments[pair.actual].second += share * caseLoss * caseLoss
                } else if customCosts != nil {
                    loss += adjusted * caseLoss
                    squaredLoss += adjusted * caseLoss * caseLoss
                }
            }
            guard weight > 0 else { return (Score(mean: 0, uncertainty: 0), 0) }
            let rate = min(1, misses / weight)
            if classConditionalLoss {
                var mean = 0.0, uncertainty = 0.0
                for level in classes.indices where totals[level] > 0 {
                    let moments = classMoments[level]
                    let prior = priors[level]
                    mean += prior * moments.first
                    let withinClassVariance = max(0, moments.second - moments.first * moments.first)
                    // The sampling variance uses the original case-weight totals of each actual class.
                    let frequency = totals[level] * weightScale
                    let standardError = prior * sqrt(withinClassVariance) / sqrt(max(frequency, .leastNonzeroMagnitude))
                    uncertainty = hypot(uncertainty, standardError)
                }
                return (Score(mean: mean, uncertainty: uncertainty), rate)
            }
            if customCosts != nil {
                let variance = max(0, squaredLoss / weight - (loss / weight) * (loss / weight))
                return (Score(mean: loss, uncertainty: sqrt(variance * squaredWeight)), rate)
            }
            return (Score(mean: rate, uncertainty: sqrt(rate * (1 - rate) * squaredWeight) / weight), rate)
        }
        let folds: [(test: [Int], nodes: [Node], trees: [Subtree])]
        if assignment.holdout || assignment.groups.isEmpty { folds = [] }
        else {
            let all = Set(records.indices)
            folds = try assignment.groups.map { test in
                try cancellation()
                let (nodes, trees) = try train(all.subtracting(test).sorted())
                return (test, nodes, trees)
            }
        }
        func validate(_ index: Int) throws -> [Assessment] {
            if assignment.holdout { return try predictions(assignment.groups[0], nodes, trees[index]) }
            let alpha = comparisonAlpha(in: trees, index: index)
            return try folds.flatMap { test, nodes, trees in
                try predictions(test, nodes, trees.last { $0.alpha <= alpha } ?? trees[0])
            }
        }
        func holdoutCurveCases(_ cases: [Assessment]) -> [Assessment] {
            let distribution = Dictionary(grouping: cases, by: \.leaf).mapValues { group in
                let masses = group.reduce(into: Array(repeating: 0.0, count: classes.count)) { $0[$1.actual] += $1.weight }
                let total = masses.reduce(0, +)
                return masses.map { $0 / total }
            }
            return cases.map { assessment in
                var copy = assessment
                copy.probabilities = distribution[copy.leaf] ?? copy.probabilities
                return copy
            }
        }
        func counts(_ pairs: [Assessment]) -> [Int: Int] {
            pairs.reduce(into: [:]) { result, pair in
                result[pair.actual * classes.count + pair.prediction, default: 0] += 1
            }
        }
        var reporting = errorReports
        reporting.priors = priors
        reporting.overrides = inputCosts.overrides
        reporting.weightScale = weight == nil ? nil : weightScale
        reporting.holdout = assignment.holdout
        if probabilityMode {
            reporting.confusion = false
            reporting.misclassification = false
        }
        func weightedCounts(_ pairs: [Assessment]) -> [Int: Double]? {
            guard reporting.weightScale != nil, reporting.confusion || reporting.misclassification else { return nil }
            return pairs.reduce(into: [:]) {
                $0[$1.actual * classes.count + $1.prediction, default: 0] += $1.weight
            }
        }
        let scoreDetails: [(score: Score, rate: Double, counts: [Int: Int], weightedCounts: [Int: Double]?)] = assignment.groups.isEmpty ? [] : try trees.indices.map { index in
            try cancellation()
            let pairs = try validate(index)
            let error = error(pairs, crossValidated: !folds.isEmpty)
            return (error.score, error.rate, counts(pairs), weightedCounts(pairs))
        }
        let scores = scoreDetails.map(\.score)
        let selected = choose(scores, standardErrors: options.standardErrors,
                              preferSimplerTies: !folds.isEmpty)
        let tree = trees[selected]
        let baseline = probabilityMode ? priors.reduce(0) { $0 + $1 * (1 - $1) }
            : customCosts?.decision(priors).cost ?? (1 - (priors.max() ?? 1))
        let best = scores.indices.min { scores[$0].mean < scores[$1].mean } ?? selected
        let start = max(0, min(best, selected - options.additionalTrees))
        let diagnosticLevels = classes.count == 2 ? [eventIndex] : Array(classes.indices)
        var priorCuts = Set<Int>()
        let variants = try (start..<trees.count).map { index in
            try cancellation()
            let candidate = trees[index]
            let fitted = try predictions(assignment.train, nodes, candidate)
            let validation = scores.isEmpty ? nil : try validate(index)
            let curveValidation = assignment.holdout ? validation.map(holdoutCurveCases) : validation
            let diagnostics = try diagnosticLevels.map { event in
                try cancellation()
                let training = CARTClassificationDiagnostics.buckets(fitted, event: event)
                let test = curveValidation.map { CARTClassificationDiagnostics.buckets($0, event: event) }
                var comparison = CARTClassificationDiagnostics.Comparison(training: training, validation: test)
                if classes.count == 2 {
                    comparison.trainingROC = CARTClassificationDiagnostics.rocStatistics(
                        training, assessments: fitted, event: event, aggregateByLeaf: true
                    )
                    if let validation, let test {
                        let scores = assignment.holdout ? CARTClassificationDiagnostics.buckets(validation, event: event) : test
                        comparison.validationROC = CARTClassificationDiagnostics.rocStatistics(
                            scores, assessments: validation, event: event, aggregateByLeaf: assignment.holdout
                        )
                    }
                }
                return comparison
            }
            let cuts = candidate.cut.subtracting(priorCuts).sorted()
            priorCuts = candidate.cut
            let fittedError = error(fitted)
            func logLoss(_ sample: [Assessment]) -> Double? {
                guard classes.count == 2 else { return nil }
                return CARTClassificationDiagnostics.averageNegativeLogLikelihood(sample, event: eventIndex)
            }
            return StoredVariant(newCuts: cuts, leaves: candidate.leaves, training: [fittedError.score.mean],
                                 validation: scores.isEmpty ? [] : [scores[index].mean],
                                 trainingCounts: counts(fitted), validationCounts: scores.isEmpty ? nil : scoreDetails[index].counts,
                                 classDiagnostics: diagnostics,
                                 trainingErrorRate: probabilityMode || customCosts != nil ? fittedError.rate : nil,
                                 validationErrorRate: (probabilityMode || customCosts != nil) && !scores.isEmpty ? scoreDetails[index].rate : nil,
                                 trainingLogLoss: logLoss(fitted), validationLogLoss: validation.flatMap(logLoss),
                                 terminalWeights: terminalReports.map { _ in
                                     fitted.reduce(into: [Int: Double]()) { $0[$1.leaf, default: 0] += $1.weight }
                                 },
                                 weightedTrainingCounts: weightedCounts(fitted),
                                 weightedValidationCounts: scores.isEmpty ? nil : scoreDetails[index].weightedCounts)
        }
        let chosen = variants[selected - start]
        let method: [[Cell]] = [
            [.text("Деление узлов"), .text(options.classificationCriterion.title)], [.text("Валидация"), .text(assignment.name)],
            [.text("Использовано строк"), .text(String(records.count))],
            [.text("Конечных узлов"), .text(String(tree.leaves))],
            [.text("Событие"), .text(classes[eventIndex].text)],
        ]
        let frequencies = records.reduce(into: Array(repeating: 0, count: classes.count)) { $0[Int($1.value)] += 1 }
        let responseRows = classes.indices.map { [classes[$0], .number(Double(frequencies[$0])), .number(priors[$0])] }
        let treeOutputs = treeTables(nodes: nodes, cut: tree.cut, predictorNames: predictors.map(\.column.name), classes: classes)
        var tables: [MinitabProjectTable] = [
            .init(section: nil, title: "Метод", headers: ["Параметр", "Значение"], rows: method),
            .init(section: nil, title: "Отклик", headers: ["Класс", "Строки", "Априорная вероятность"], rows: responseRows),
            classificationSummary(chosen, classes: classes, baseline: baseline),
        ] + treeOutputs
        if let plot = importancePlotTable(treeOutputs[1].rows, percent: importancePercent) {
            tables.append(plot)
        }
        // Minitab's cost plot omits the one-node null tree.
        let plotCosts: [(leaves: Int, cost: Double?)] = scores.isEmpty
            ? variants.reversed().map { ($0.leaves, $0.training.first ?? nil) }
            : trees.indices.reversed().map { (trees[$0].leaves, scores[$0].mean) }
        if let plot = classificationCostPlotTable(plotCosts.filter { $0.leaves > 1 }, optimalLeaves: tree.leaves,
                                                  baseline: baseline, usesValidation: !scores.isEmpty) {
            tables.append(plot)
        }
        if !scores.isEmpty {
            tables.append(.init(section: nil, title: "Выбор дерева", headers: ["Конечных узлов", "Стоимость проверки", "Стандартная ошибка", "Выбрано"],
                                rows: (start..<trees.count).map { index in
                                    [.number(Double(trees[index].leaves)), relativeCost(scores[index].mean, baseline: baseline),
                                     relativeCost(scores[index].uncertainty, baseline: baseline),
                                     index == selected ? .text("Да") : .missing]
                                }))
        }
        var report = AnalysisRun(title: classificationTitle, worksheet: sheet.name, worksheetID: sheet.id,
                                 worksheetRevision: sheet.dataRevision, inputs: [response.name] + predictors.map(\.column.name),
                                 parameters: [options.classificationCriterion.title, assignment.name], metrics: [])
        report.minitabSourceColumns = [response.id] + ids + (weight.map { [$0.id] } ?? [])
        let archive = ClassificationArchive(classes: classes, event: eventIndex, baseline: baseline,
                                            importancePercent: importancePercent, terminalReports: terminalReports, errorReports: reporting)
        report.minitabTables = try tables + classificationErrorTables(chosen, archive: archive) + classificationCurveTables(
            chosen, archive: archive, requested: curves, crossValidated: !assignment.holdout, cancellation: cancellation
        )
        let profile = predictors.enumerated().map { index, predictor in
            PredictionInput(name: predictor.column.name, kind: predictor.column.kind,
                            categorical: predictor.categorical, levels: categoryLevels[index])
        }
        let unpruned = Subtree(alpha: 0, cut: [], leaves: (nodes.count + 1) / 2)
        let mappedRows: [StoredRow] = retainRowOutputs ? try records.map { record in
            if record.row.isMultiple(of: 4096) { try cancellation() }
            let leaf = unpruned.node(in: nodes, values: values, row: record.row)
            return StoredRow(row: record.row, leaf: leaf, response: record.value)
        } : []
        report.storedCARTClassification = StoredSequence(nodes: nodes, predictorNames: predictors.map(\.column.name),
                                                         variants: variants, optimal: selected - start, rowCount: sheet.rowCount,
                                                         rows: mappedRows, sample: storeSample ? assignment.column : nil,
                                                         sampleKind: assignment.kind, predictorProfile: profile, classification: archive)
        if let sequence = report.storedCARTClassification {
            report.minitabTables? += try sequence.classificationTerminalTables(chosen, cutting: tree.cut, cancellation: cancellation)
        }
        var fittedClasses = Array(repeating: Cell.missing, count: sheet.rowCount)
        var leaves = fittedClasses
        var probabilities = storeProbabilities ? classes.map { _ in fittedClasses } : []
        var odds = storeOdds ? fittedClasses : nil
        let numbers = nodeNumbers(in: nodes, cut: tree.cut)
        for record in records {
            if record.row.isMultiple(of: 4096) { try cancellation() }
            let id = tree.node(in: nodes, values: values, row: record.row)
            let node = nodes[id]
            fittedClasses[record.row] = classes[Int(node.center)]
            leaves[record.row] = .number(Double(numbers[id]))
            guard let distribution = node.classProbabilities else { continue }
            for level in probabilities.indices { probabilities[level][record.row] = .number(distribution[level]) }
            if odds != nil {
                let prediction = Prediction(fit: fittedClasses[record.row], terminalNode: leaves[record.row], classProbabilities: distribution)
                odds?[record.row] = archive.cell(.odds, prediction: prediction)
            }
        }
        return ClassificationResult(report: report, predictions: fittedClasses, leafIDs: leaves,
                                    probabilities: probabilities, odds: odds, sample: assignment.column, sampleKind: assignment.kind)
    }
}
