import Foundation

enum MinitabTreeNetRegression {
    enum Direction: String, Decodable { case left, right, undefined }

    struct Node: Decodable {
        let node_index: Int
        let predictor_index: Int
        let predictor_type: String?
        let split_value: Double
        let split_on_missing_value: Bool
        let default_direction: Direction
        let class_directions: [Direction]
        let update: Double
        let left_child_node_index: Int?
        let right_child_node_index: Int?
    }

    private struct Archive: Decodable {
        struct Content: Decodable {
            struct Metadata: Decodable { let command_id: UUID }
            struct Variables: Decodable {
                struct Predictor: Decodable {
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

                    let name: String
                    let type: String
                    let data_type: String
                    let user_predictor_order: Int
                    let scoring_index: Int
                    let classes: [Level]?
                }
                let predictors: [Predictor]
            }

            struct Trees: Decodable {
                struct List: Decodable {
                    struct Tree: Decodable {
                        let tree_index: Int
                        let node_number: Int
                        let nodes: [Node]
                    }
                    let target_class_index: Int
                    let trees_in_model: [Tree]
                }
                let number_of_target_classes: Int
                let model_size: Int
                let optimal_tree_index: Int
                let tree_lists: [List]
            }
            let metadata: Metadata
            let variables: Variables
            let trees: Trees
        }
        let Model: Content
    }

    static let invalid = SigmaError.invalid("Повреждена исходная модель TreeNet Regression.")

    static func model(from data: Data, objectID: Int) throws -> (UUID, TreeNetRegression.StoredModel) {
        let document = try JSONDecoder().decode(Archive.self, from: data).Model
        let predictors = document.variables.predictors.sorted { $0.scoring_index < $1.scoring_index }
        let treeData = document.trees
        let selected = treeData.optimal_tree_index
        guard (1...2048).contains(predictors.count),
              predictors.enumerated().allSatisfy({ $0 == $1.scoring_index }),
              Set(predictors.map(\.user_predictor_order)) == Set(predictors.indices),
              (1...5000).contains(selected), treeData.model_size >= selected,
              treeData.number_of_target_classes == 1,
              treeData.tree_lists.count == 1, let list = treeData.tree_lists.first,
              list.target_class_index == 1, list.trees_in_model.count >= selected else { throw invalid }

        let levels = predictors.map { $0.classes?.map(\.cell) }
        let inputs = try zip(predictors, levels).map { predictor, classes -> CARTRegression.PredictionInput in
            guard predictor.data_type == "numeric" || predictor.data_type == "text" else { throw invalid }
            let kind: Column.Kind = predictor.data_type == "numeric" ? .numeric : .text
            if predictor.type == "continuous", kind == .numeric {
                return .init(name: predictor.name, kind: kind, categorical: false, levels: nil)
            }
            guard predictor.type == "categorical", let classes, !classes.isEmpty,
                  Set(classes).count == classes.count, classes.allSatisfy({ level in
                      switch level {
                      case .number(let value): kind == .numeric && value.isFinite
                      case .text: kind == .text
                      case .missing: false
                      }
                  }) else { throw invalid }
            return .init(name: predictor.name, kind: kind, categorical: true, levels: Set(classes))
        }

        let trees = try list.trees_in_model.prefix(selected).enumerated().map { index, tree in
            guard tree.tree_index == index + 1, tree.node_number == tree.nodes.count,
                  (1...3999).contains(tree.node_number) else { throw invalid }
            return try CARTRegression.StoredBoostingTree.fromMinitab(tree.nodes, levels: levels, inputs: inputs)
        }

        // The MPX updates include shrinkage and the first tree holds the starting estimate.
        let order = predictors.indices.sorted { predictors[$0].user_predictor_order < predictors[$1].user_predictor_order }
        let model = TreeNetRegression.StoredModel(objectID: objectID, inputs: inputs, initial: 0, rate: 1,
                                                   trees: trees, nativePredictionOrder: order)
        try model.validate()
        return (document.metadata.command_id, model)
    }
}
