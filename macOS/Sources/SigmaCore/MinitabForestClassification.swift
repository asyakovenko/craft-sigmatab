import Foundation

enum MinitabForestClassification {
    struct Tree: Decodable {
        let tree_index: Int
        let node_number: Int
        let predictors: [Int]
        let predictor_types: [Int]
        let value_indices: [Int]
        let left_children: [Int]
        let right_children: [Int]
        let split_values: [Double]
        let split_levels: [[Int]]
        let classification_terminal_node_targets: [Int]
        let classification_terminal_node_weights: [Double]
        let default_direction_is_left: Bool
        let compare_split_values_as_floats: Bool
    }

    private struct Archive: Decodable {
        struct Content: Decodable {
            struct Metadata: Decodable { let command_id: UUID }
            struct ModelInformation: Decodable {
                struct RowIndices: Decodable { let training: [Int]? }
                let row_indices: RowIndices?
            }
            struct Variables: Decodable {
                struct Level: Decodable {
                    let cell: Cell

                    init(from decoder: Decoder) throws {
                        let value = try decoder.singleValueContainer()
                        if let number = try? value.decode(Double.self) {
                            cell = .number(number)
                        } else {
                            cell = .text(try value.decode(String.self))
                        }
                    }
                }
                struct Target: Decodable {
                    let data_type: String
                    let classes: [Level]
                }
                struct Predictor: Decodable {
                    let name: String
                    let type: String
                    let data_type: String
                    let user_predictor_order: Int
                    let scoring_index: Int
                    let classes: [Level]?
                }
                let target: Target
                let predictors: [Predictor]
            }
            struct Trees: Decodable {
                struct Statistics: Decodable {
                    let sample_nonmissing_count: Int
                    let median: Double
                    let most_frequent_level: Int
                }
                let model_size: Int
                let predictor_count: Int
                let target_class_count: Int
                let learn_sample_statistics: [Statistics]
                let trees_in_model: [Tree]
            }
            let metadata: Metadata
            let model_information: ModelInformation?
            let variables: Variables
            let trees: Trees
        }
        let Model: Content
    }

    static func model(from data: Data, objectID: Int, commandLines: (UUID) -> [String]?)
        throws -> (UUID, RandomForestClassification.Model) {
        let document = try JSONDecoder().decode(Archive.self, from: data).Model
        let target = document.variables.target
        let classes = target.classes.map(\.cell)
        let raw = document.trees
        let predictors = document.variables.predictors.sorted { $0.user_predictor_order < $1.user_predictor_order }
        guard (2...100).contains(classes.count), raw.target_class_count == classes.count,
              (1...2048).contains(predictors.count), raw.predictor_count == predictors.count,
              raw.learn_sample_statistics.count == predictors.count,
              predictors.enumerated().allSatisfy({ $0 == $1.user_predictor_order }),
              Set(predictors.map(\.scoring_index)) == Set(predictors.indices),
              raw.model_size == raw.trees_in_model.count, (1...3000).contains(raw.model_size),
              target.data_type == "numeric" || target.data_type == "text" else { throw WorkbookReading.archiveError }

        let levels = predictors.map { $0.type == "categorical" ? $0.classes?.map(\.cell) : nil }
        let inputs = try zip(predictors, levels).map { predictor, values -> CARTRegression.PredictionInput in
            guard predictor.data_type == "numeric" || predictor.data_type == "text" else { throw WorkbookReading.archiveError }
            let kind: Column.Kind = predictor.data_type == "numeric" ? .numeric : .text
            if predictor.type == "continuous", kind == .numeric {
                return .init(name: predictor.name, kind: kind, categorical: false, levels: nil)
            }
            guard predictor.type == "categorical", let values, !values.isEmpty,
                  Set(values).count == values.count, values.allSatisfy({
                      $0.number?.isFinite != false && (($0.number == nil) == (kind == .text))
                  }) else { throw WorkbookReading.archiveError }
            return .init(name: predictor.name, kind: kind, categorical: true, levels: Set(values))
        }
        let replacements: [Cell] = try predictors.enumerated().map { index, predictor in
            let stats = raw.learn_sample_statistics[predictor.scoring_index]
            if stats.sample_nonmissing_count == 0 { return .missing }
            if let values = levels[index] {
                guard (1...values.count).contains(stats.most_frequent_level) else { throw WorkbookReading.archiveError }
                return values[stats.most_frequent_level - 1]
            }
            guard stats.median.isFinite else { throw WorkbookReading.archiveError }
            return .number(stats.median)
        }
        var byScoringIndex = Array(repeating: 0, count: predictors.count)
        for (index, predictor) in predictors.enumerated() { byScoringIndex[predictor.scoring_index] = index }
        let trees = try raw.trees_in_model.enumerated().map { index, tree in
            guard tree.tree_index == index + 1 else { throw WorkbookReading.archiveError }
            return try CARTRegression.StoredBoostingTree.fromMinitabForest(tree, levels: levels, scoringOrder: byScoringIndex)
        }

        let kind: Column.Kind = target.data_type == "numeric" ? .numeric : .text
        var event = classes.count - 1
        if classes.count == 2 {
            let lines = commandLines(document.metadata.command_id) ?? []
            guard !lines.isEmpty else { throw WorkbookReading.archiveError }
            for (index, line) in lines.enumerated() {
                let clause = try SessionSyntax.read(line[...], number: index + 1)
                guard ["EVENT", "EVEN"].contains(clause.verb) else { continue }
                guard clause.tokens.count == 2 else { throw WorkbookReading.archiveError }
                let token = clause.tokens[1]
                let value = kind == .text ? Cell.text(token.value) : Double(token.value).map(Cell.number)
                guard let value, let position = classes.firstIndex(of: value) else { throw WorkbookReading.archiveError }
                event = position
            }
        }
        let trainingMissing: [Bool]?
        if let rows = document.model_information?.row_indices?.training, !rows.isEmpty,
           rows.count <= WorkbookReading.maxCells, Set(rows).count == rows.count,
           rows.allSatisfy((0..<WorkbookReading.maxCells).contains),
           raw.learn_sample_statistics.allSatisfy({ (0...rows.count).contains($0.sample_nonmissing_count) }) {
            trainingMissing = predictors.map { raw.learn_sample_statistics[$0.scoring_index].sample_nonmissing_count < rows.count }
        } else {
            trainingMissing = nil
        }
        let forest = RandomForestClassification.Model(objectID: objectID, inputs: inputs, classes: classes, kind: kind,
                                                      event: event, trees: trees, predictorReplacements: replacements,
                                                      trainingMissing: trainingMissing)
        try forest.validate()
        return (document.metadata.command_id, forest)
    }
}
