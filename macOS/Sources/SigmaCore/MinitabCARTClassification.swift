import Foundation

enum MinitabCARTClassification {
    struct Partition<Value: Decodable>: Decodable {
        let training: Value
        let test: Value?
    }

    struct Split: Decodable {
        let predictor_index: Int
        let improvement: Double
        let reversed_sense: Bool
        let split_value: Double?
        let split_class_directions: [String]?
        let association: Double?
    }

    struct Matrix<Value: Decodable>: Decodable { let value: [[Value]] }

    struct Node: Decodable {
        struct Count: Decodable {
            let records_count: Int
            let weighted_records_count: Double?
        }
        struct Probability: Decodable { let class_probability: Double }

        let index: Int
        let default_direction: String
        let predicted_target_class_index: Int
        let left_child_node_index: Int?
        let right_child_node_index: Int?
        let split: Split?
        let surrogates: [Split]?
        let records_count: Partition<Count>
        let effectiveness: Partition<[Probability]>
    }

    struct Variant: Decodable {
        struct Importance: Decodable {
            let predictor_index: Int
            let value: Double
        }

        struct Performance: Decodable {
            struct ConfidenceInterval: Decodable {
                let lower: Partition<Double>?
                let upper: Partition<Double>?

                init(from decoder: Decoder) throws {
                    let values = try decoder.container(keyedBy: Bound.self)
                    lower = try? values.decode(Partition<Double>.self, forKey: .lower)
                    upper = try? values.decode(Partition<Double>.self, forKey: .upper)
                }

                private enum Bound: String, CodingKey { case lower, upper }
            }

            struct Gain: Decodable {
                let target_class_index: Int
                let sum_of_weights_in_bin: [Double]
                let mean_target_in_bin: [Double]
            }

            struct Success: Decodable {
                struct Probabilities: Decodable {
                    let unweighted_matrix: Matrix<Int>
                    let weighted_matrix: Matrix<Double>?
                }
                let probability_unweighted: Probabilities
            }
            let relative_error: Partition<Double>
            let prediction_success: Partition<Success>
            let average_log_likelihood: Partition<Double>?
            let area_under_roc: Partition<[Double]>?
            let confidence_interval: ConfidenceInterval?
            let gains: Partition<[Gain]>?
            let lift: Partition<Double>?
        }

        let terminal_node_indicies: [Int]
        let split_node_indicies: [Int]
        let model_performance: Performance
        let important_predictors: [Importance]?
        let minimum_terminal_node_size: Int?
    }

    struct Archive: Decodable {
        struct Content: Decodable {
            struct Metadata: Decodable {
                struct Graphs: Decodable {
                    let relative_cost_graph: Bool?
                    let importance_chart: Bool?
                    let importance_value: Double?
                    let roc_curve: Bool?
                    let gain_chart: Bool?
                    let lift_chart: Bool?
                }
                struct Tables: Decodable {
                    let confusion_table: Bool?
                    let misclassification_table: Bool?
                    let true_positive: Bool?
                    let false_positive: Bool?
                    let false_negative: Bool?
                    let true_negative: Bool?
                    let terminal_node_type: Int?
                    let criteria_table: Bool?
                    let criteria_terminal_nodes: Int?
                    let effective_table: Bool?
                    let effective_value: Int?
                }
                let command_id: UUID
                let graphs: Graphs?
                let tables: Tables?
            }
            struct Information: Decodable {
                struct Method: Decodable {
                    struct Validation: Decodable { let type: String }
                    struct Priors: Decodable {
                        let type: String
                        let probabilities_for_classes: [Double]?
                    }
                    let node_splitting: String?
                    let model_validation: Validation?
                    let prior_probabilities: Priors?
                    let misclassification_cost_matrix: Matrix<Double>?
                }
                let event_index: Int?
                let method: Method?
            }
            struct Variables: Decodable {
                struct Level: Decodable {
                    let cell: Cell

                    init(from decoder: Decoder) throws {
                        let value = try decoder.singleValueContainer()
                        if let number = try? value.decode(Double.self) { cell = .number(number) }
                        else { cell = .text(try value.decode(String.self)) }
                    }
                }
                struct Target: Decodable { let classes: [Level] }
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
            struct Tree: Decodable {
                let nodes: [Node]
                let pruning_sequence: [Variant]
                let optimal_pruning_sequence_index: Int
            }

            let metadata: Metadata
            let model_information: Information
            let variables: Variables
            let tree: Tree
        }

        let Model: Content
    }

    static let invalid = SigmaError.invalid("Повреждена исходная модель классификации CART.")

    static func model(from data: Data, objectID: Int, rowCount: Int) throws -> (UUID, CARTRegression.StoredSequence) {
        let document = try JSONDecoder().decode(Archive.self, from: data).Model
        let model = try CARTRegression.importedClassification(document, objectID: objectID, rowCount: rowCount)
        return (document.metadata.command_id, model)
    }
}
