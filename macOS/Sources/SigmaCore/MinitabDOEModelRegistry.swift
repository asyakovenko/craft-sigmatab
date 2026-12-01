import Foundation

struct MinitabDOEModelRegistry: Codable, Equatable, Sendable {
    let metadata: Data
    let members: [String: Data]

    private struct Directory: Decodable {
        struct Family: Decodable {
            struct Entry: Decodable {
                let Id: Int
                let Data: String
                let Columns: [String]
            }
            let type: String
            let Items: [Entry]

            private enum CodingKeys: String, CodingKey { case type = "Type", Items }
        }
        let Items: [Family]
    }

    private struct Document: Decodable {
        struct Content: Decodable {
            struct Metadata: Decodable {
                let worksheet_id: UUID
                let command_id: UUID
                let model_type: String
            }
            struct Variables: Decodable {
                struct Column: Decodable {
                    let name: String
                    let id: UUID
                    let variable_id: Int

                    var columnID: String { "C\(variable_id)" }
                }
                let target: Column
                let predictors: [Column]
            }
            struct Analysis: Decodable {
                struct Model: Decodable {
                    struct TermList: Decodable {
                        struct Term: Decodable {
                            let predictor_ids: [Int]
                            let coefficients: [Double]
                        }
                        let model_terms: [Term]
                    }
                    struct Matrix: Decodable {
                        struct Symmetric: Decodable { let dimension: Int; let data: [Double] }
                        let smatrix: Symmetric
                    }
                    let model_term_list: TermList
                    let covariance_matrix: Matrix
                    let model_analysis_type: String
                    let error_degrees_of_freedom: Int
                    let mean_square_error: Double
                    let confidence: Double
                    let lambda: Double
                    let counts_column_id: Int
                }
                let model_object: Model
            }
            let metadata: Metadata
            let variables: Variables
            let post_analysis_data: Analysis
        }
        let Model: Content
    }

    private static func records(from metadata: Data) throws -> [(path: String, variability: Bool)] {
        guard metadata.count <= WorkbookReading.maxFile else { throw WorkbookReading.archiveError }
        let directory = try JSONDecoder().decode(Directory.self, from: metadata)
        var paths = Set<String>()
        var records: [(String, Bool)] = []
        for family in directory.Items where !family.Items.isEmpty {
            guard ["VariabilityFactorial", "FractionalFactorial"].contains(family.type),
                  Set(family.Items.map(\.Id)).count == family.Items.count,
                  family.Items.count <= 128 - records.count else { throw WorkbookReading.archiveError }
            for item in family.Items {
                guard item.Id > 0, item.Columns.isEmpty, item.Data.hasSuffix("/"),
                      let path = try? WorkbookReading.archiveKey(item.Data + ".json"),
                      let parts = path.wholeMatch(of: #/models\/[0-9]+\/([^\/]+)\/[0-9]+\/\.json/#),
                      parts.1 == family.type + String(item.Id),
                      paths.insert(path).inserted else { throw WorkbookReading.archiveError }
                records.append((path, family.type == "VariabilityFactorial"))
            }
        }
        guard !records.isEmpty else { throw WorkbookReading.archiveError }
        return records
    }

    static func read(metadata: Data, sheets: [Worksheet], runs: [AnalysisRun], read member: (String) throws -> Data)
        throws -> Self {
        let records = try records(from: metadata)
        let registry = Self(metadata: metadata, members: try Dictionary(uniqueKeysWithValues: records.map {
            ($0.path, try member($0.path))
        }))
        _ = try registry.validated(sheets: sheets, runs: runs)
        return registry
    }

    func validated(sheets: [Worksheet], runs: [AnalysisRun]) throws -> (listing: [String: Any], nativeRuns: Set<UUID>) {
        let records = try Self.records(from: metadata)
        guard members.count == records.count else { throw WorkbookReading.archiveError }
        var nativeRuns = Set<UUID>()
        for (path, variability) in records {
            guard let data = members[path], data.count <= WorkbookReading.maxFile else { throw WorkbookReading.archiveError }
            let document = try JSONDecoder().decode(Document.self, from: data).Model
            let type = variability ? "variability_factorial" : "fractional_factorial"
            let model = document.post_analysis_data.model_object
            guard document.metadata.model_type == type, model.model_analysis_type == (variability ? "variability" : "factorial"),
                  let sheet = sheets.first(where: { $0.minitabIdentity?.id.flatMap(UUID.init(uuidString:)) == document.metadata.worksheet_id }),
                  let output = runs.first(where: { $0.id == document.metadata.command_id && $0.worksheetID == sheet.id }),
                  output.worksheetRevision == sheet.dataRevision, output.minitabGraphCommand != nil,
                  let run = runs.last(where: { run in
                      guard run.worksheetID == sheet.id, run.worksheetRevision == sheet.dataRevision,
                            run.factorialAnalysis?.isVariabilityAnalysis != true, let response = run.predictionFit?.responseIdentity else { return false }
                      return response.id.map { $0 == document.variables.target.columnID } ?? (response.name == document.variables.target.name)
                  }),
                  let fit = run.storedFactorialRegression, run.minitabGraphCommand == nil,
                  let native = MinitabStoredModel.retainedRecord(run, sheet: sheet),
                  Self.matches(document, variability: variability, native: native, fit: fit, sheet: sheet),
                  nativeRuns.insert(run.id).inserted
            else { throw SigmaError.invalid("Сохраните результаты модели DOE вместе с исходным листом и отчётом Minitab.") }
        }
        guard let object = try JSONSerialization.jsonObject(with: metadata) as? [String: Any] else { throw WorkbookReading.archiveError }
        return (object, nativeRuns)
    }

    static func writeVariability(_ record: [String: Any], run: AnalysisRun,
                                 worksheetID: String, columnIDs: [String: String],
                                 listing: inout [String: Any], members: inout [String: Data]) throws {
        guard let response = record["ResponseVarId"] as? Int, let result = run.factorialAnalysis,
              let name = record["ResponseLabel"] as? String,
              let terms = record["ModelTermList"] as? [String: Any],
              let predictors = terms["ModelPredictors"] as? [[String: Any]],
              let modelTerms = terms["ModelTerms"] as? [[String: Any]],
              let covariance = record["CovarianceMatrix"] as? [[Double]],
              let confidence = record["Confidence"] as? Double,
              var families = listing["Items"] as? [[String: Any]],
              let familyIndex = families.firstIndex(where: { $0["Type"] as? String == "VariabilityFactorial" }),
              var entries = families[familyIndex]["Items"] as? [[String: Any]] else { throw WorkbookReading.archiveError }

        func column(number: Int, name: String) throws -> [String: Any] {
            guard let id = columnIDs["C\(number)"] else { throw WorkbookReading.archiveError }
            return ["name": name, "id": id, "variable_id": number]
        }

        func mapped(_ source: [String: Any], _ keys: [String: String]) -> [String: Any] {
            Dictionary(uniqueKeysWithValues: keys.compactMap { key, target in source[key].map { (target, $0) } })
        }

        var predictorColumns: [Int: [String: Any]] = [:]
        var variables: [[String: Any]] = []
        var factorColumns: [[String: Any]] = []
        var covariateColumns: [[String: Any]] = []
        let predictorTypes = [1: "continuous", 3: "covariate", 5: "center_point", 6: "constant"]
        let predictorRecords = try predictors.map { predictor -> [String: Any] in
            guard let type = (predictor["PredictorType"] as? Int).flatMap({ predictorTypes[$0] }),
                  let number = predictor["ColumnID"] as? Int, let id = predictor["PredictorID"] as? Int,
                  let label = predictor["Label"] as? String else { throw WorkbookReading.archiveError }
            let text = predictor["DataType"] as? Int == 2
            if predictor["PredictorWasFit"] as? Bool == true, number > 0 {
                let binding = try column(number: number, name: label)
                predictorColumns[id] = binding
                var variable = binding
                variable["type"] = text ? "categorical" : "continuous"
                variable["data_type"] = text ? "text" : "numeric"
                variable["user_predictor_order"] = variables.count
                variable["scoring_index"] = variables.count
                variables.append(variable)
                if type == "continuous" { factorColumns.append(binding) }
                if type == "covariate" { covariateColumns.append(binding) }
            }
            var value = mapped(predictor, [
                "ColumnID": "column_id", "Label": "column_label", "PredictorID": "predictor_id",
                "PredictorWasFit": "was_predictor_fit", "HardToChange": "is_hard_to_change",
                "TextLevels": "text_levels", "NumericLevels": "numeric_levels", "MinimumColumnValue": "minimum",
                "MaximumColumnValue": "maximum", "Mean": "mean", "CodingLevelIndex": "coding_level_index",
                "Random": "is_random", "NestingPredictorIDs": "nesting_predictor_ids", "FactorLetter": "factor_letter"
            ])
            value["predictor_type"] = type
            value["data_type"] = text ? "text" : "numeric"
            value["nesting_levels"] = ["nested_data": []]
            value["format"] = ["type": text ? "text_format" : "numeric_format"]
            return value
        }
        let emptyMatrix: [String: Any] = ["matrix": ["column_count": 0, "row_count": 0, "data": []]]
        let emptyNested: [String: [Int]] = ["nested_data": []]
        var inputTerms: [[String: Any]] = []
        let termRecords = try modelTerms.enumerated().map { index, term -> [String: Any] in
            if index > 0 {
                guard let ids = term["PredictorIds"] as? [Int] else { throw WorkbookReading.archiveError }
                let columns = ids.compactMap { predictorColumns[$0] }
                guard columns.count == ids.count else { throw WorkbookReading.archiveError }
                inputTerms.append(["term_columns": columns])
            }
            var value = mapped(term, [
                "Coefficients": "coefficients", "UncodedCoefficients": "uncoded_coefficients", "PredictorIds": "predictor_ids",
                "SECoef": "standard_error_coefficients", "SEUncodedCoef": "standard_error_uncoded_coefficients",
                "Expanded": "expanded", "Label": "label", "TermLevelLabels": "term_level_labels",
                "DistinctNestingRows": "distinct_nesting_rows", "NestingPredictionWeights": "nesting_prediction_weights",
                "IgnoredLevels": "ignored_levels"
            ])
            value["nesting_kronecker"] = emptyMatrix
            value["distinct_nesting_x"] = ["keys": emptyNested, "values": emptyNested]
            return value
        }
        var object = mapped(record, [
            "ResponseLabel": "response_label", "TrialFrequencyLabel": "trial_frequency_label",
            "ResponseVarId": "response_column_id", "TrialFrequencyVarId": "trial_frequency_column_id",
            "WeightsVarId": "weights_column_id", "CountsVarId": "counts_column_id",
            "MeanSquareError": "mean_square_error", "Rho": "rho", "Lambda": "lambda", "Mean": "mean", "GeoMean": "geo_mean",
            "LevelsRotateSlowToFast": "levels_rotate_slow_to_fast", "HasWeights": "has_weights", "BinaryCoding": "binary_coding",
            "ErrorDF": "error_degrees_of_freedom", "ResponseMin": "response_min", "ResponseMax": "response_max",
            "IntervalType": "interval_type", "Timestamp": "timestamp", "Dispersion": "dispersion",
            "EstimateDispersion": "estimate_dispersion", "IsEventTrial": "is_event_trial",
            "IsCategoricalResponse": "is_categorical_response", "FirstCateRespLevel": "response_level_label",
            "EventName": "event_name", "CreationTime": "creation_time", "EventSubscript": "event_subscript",
            "IsHierarchical": "is_hierarchical", "Confidence": "confidence", "Goal": "goal", "Target": "target",
            "IsMLE": "is_mle", "IsPlackettBurman": "is_plackett_burman", "SweepAnalysis": "is_sweep_analysis",
            "InitializedFromProjectModel": "initialized_from_project_model", "R": "r", "Z": "z",
            "NestingKroneckers": "nesting_kroneckers"
        ])
        let packed = covariance.indices.flatMap { row in (0...row).map { covariance[row][$0] } }
        object.merge([
            "model_object_type": "factorial", "model_analysis_type": "variability", "analysis_unit": "coded",
            "display_unit": "uncoded", "link_function_type": "none", "assistant_model_type": "not_assistant", "model_terms": "",
            "model_term_list": ["model_predictors": predictorRecords, "model_terms": termRecords],
            "covariance_matrix": ["smatrix": ["dimension": covariance.count, "data": packed]],
            "uncoded_covariance_matrix": ["smatrix": ["dimension": 0, "data": []]], "comparison_matrix": emptyMatrix,
            "rows_to_use": ["rows": ["use_all_rows": true, "row_count": result.fit.observations.count]]
        ]) { _, new in new }

        func matchesResponse(_ item: [String: Any]) -> Bool {
            guard let path = item["Data"] as? String, let key = try? WorkbookReading.archiveKey(path + ".json"),
                  let bytes = members[key], let saved = try? JSONDecoder().decode(Document.self, from: bytes).Model else { return false }
            return saved.metadata.worksheet_id == UUID(uuidString: worksheetID) && saved.variables.target.variable_id == response
        }
        let current = entries.firstIndex(where: matchesResponse)
        // The worksheet model graph has one active model per response. Historical commands remain in the project.
        for index in families.indices where index != familyIndex {
            guard let prior = families[index]["Items"] as? [[String: Any]] else { throw WorkbookReading.archiveError }
            families[index]["Items"] = prior.filter { item in
                guard matchesResponse(item), let path = item["Data"] as? String,
                      let key = try? WorkbookReading.archiveKey(path + ".json") else { return true }
                members.removeValue(forKey: key)
                return false
            }
        }
        let path: String
        let modelID: Int
        if let current, let id = entries[current]["Id"] as? Int, let uri = entries[current]["Data"] as? String {
            modelID = id
            path = uri
        } else {
            let next = families[familyIndex]["NextTreeId"] as? Int ?? 1
            guard entries.count < 128, next > 0, next < Int.max,
                  !entries.contains(where: { $0["Id"] as? Int == next }) else { throw WorkbookReading.archiveError }
            modelID = next
            // Folder numbers identify members, and each family has its own ID namespace.
            path = "/models/\(next)/VariabilityFactorial\(next)/\(next)/"
            entries.append(["Id": next, "Data": path, "Columns": [], "Class_Version": [2]])
            families[familyIndex]["NextTreeId"] = next + 1
        }
        let key = try WorkbookReading.archiveKey(path + ".json")
        let id = run.id.uuidString.lowercased()
        var target = try column(number: response, name: name)
        target["type"] = "continuous"
        target["data_type"] = "numeric"
        let requested = Set((run.minitabCommandLines ?? []).compactMap {
            $0.split(whereSeparator: { $0.isWhitespace || $0 == ";" || $0 == "." }).first?.uppercased()
        })
        let tables = [
            "all_diagnostic_rows": false, "basic_tables": false, "display_anova_table": true,
            "display_association_table": false, "display_coefficients": true, "display_confusion_matrix_table": false,
            "display_deviance_step_table": false, "display_diagnostics_table": requested.contains("TDIAGNOSTICS"),
            "display_durbin_watson_table": false, "display_equation_table": true, "display_goodness_of_fit_table": false,
            "display_hosmer_frequency_table": false, "display_method_table": true, "display_misclassification_table": false,
            "display_model_selection_details_table": false, "display_odds_ratio_relative_risk_table": false,
            "display_only_explicitly_requested_tables": requested.contains("NODEFAULT"),
            "display_response_information_table": false, "display_summary_table": true, "expanded_tables": false,
            "full_model_selection_details": false, "show_average_negative_loglikelihood": false,
            "show_full_coefficients": false, "single_equation": true
        ]
        let residualTypes: [FactorialAnalysis.Residual: String] = [
            .raw: "residual_raw", .standardized: "residual_standardized", .deleted: "residual_deleted"
        ]
        let graphs: [String: Any] = [
            "residual_type": residualTypes[result.residual] ?? "residual_raw", "display_fourpack": requested.contains("GFOURPACK"),
            "display_histogram": result.graphs.contains(.histogram), "display_normal": result.graphs.contains(.normalResidual),
            "display_fits": result.graphs.contains(.fittedResidual), "display_order": result.graphs.contains(.orderResidual),
            "display_variable": false, "display_roc_curve": false, "display_pareto": result.graphs.contains(.pareto)
        ]
        var storage = Dictionary(uniqueKeysWithValues: [
            "cross_validation_residuals_column", "cross_validation_fits_column", "standard_error_coefficients_column",
            "adjusted_response_column", "internal_weights_column", "delta_betas_column", "standard_delta_betas_column",
            "delta_chi_square_column", "delta_deviance_column", "scale_parameter_constant", "mean_squared_error_constant",
            "test_statistics_column", "p_values_column", "anova_p_values_column", "s_column", "r_sq_column",
            "r_sq_adjusted_column", "r_sq_predicted_column", "vifs_column", "model_p_value_column", "press_column",
            "durbin_watson_statistic_column", "deleted_residuals_column", "x_prime_x_inverse_matrix"
        ].map { ("store_" + $0, false) })
        for (key, command) in ["fits_column": "LFITS", "residuals_column": "LRESIDUALS", "standardized_residuals_column": "SLRESIDUALS",
                               "leverages_column": "HI", "cooks_distance_column": "COOK", "dfits_column": "DFITS",
                               "coefficients_column": "COEFFICIENTS", "design_matrix": "XMATRIX",
                               "transformed_response_column": "LNRESP", "back_transformed_fits_column": "BFITS"] {
            storage["store_" + key] = requested.contains(command)
        }
        var termList = ["fixed_factor_columns": factorColumns, "model_terms": inputTerms]
        if !covariateColumns.isEmpty { termList["covariate_columns"] = covariateColumns }
        let model: [String: Any] = ["Model": [
            "metadata": [
                "command_id": id, "worksheet_id": worksheetID, "version": 2021.1102, "model_type": "variability_factorial",
                "dbm_context": "none", "output_group": [["output_group_id": id]], "model_id": modelID,
                "tables": tables, "graphs": graphs, "storage": storage
            ],
            "variables": ["target": target, "predictors": variables],
            "model_information": ["input_state": [
                "include_constant_term": true, "collinearity_tolerance": 0.0, "coding": "effects",
                "confidence_interval": "two_sided", "confidence": confidence, "standardized": false,
                "show_criteria_stats": false, "show_buttons": false, "link_function_type": "none",
                "selection_method": "none", "validation_type": "none", "termlist": termList,
                "continuous_response_model_data": ["box_cox": false, "box_cox_lambda": 0.0, "box_cox_round": true,
                                                   "sequential_sum_of_squares": false, "show_mad_statistics": false,
                                                   "pure_error_lack_of_fit_test": true],
                "row_indices": ["training": result.fit.observations.map { $0.row - 1 }, "test": [], "cross_validation_bin_assignments": []]
            ]],
            "post_analysis_data": ["model_object": object]
        ]]
        let data = try JSONSerialization.data(withJSONObject: model, options: [.sortedKeys, .withoutEscapingSlashes])
        _ = try JSONDecoder().decode(Document.self, from: data)
        guard current != nil || members[key] == nil else { throw WorkbookReading.archiveError }
        members[key] = data
        families[familyIndex]["Items"] = entries
        listing["Items"] = families
    }

    private static func matches(_ document: Document.Content, variability: Bool, native: [String: Any],
                                fit: LinearRegressionModel, sheet: Worksheet) -> Bool {
        let variables = document.variables
        let analysis = document.post_analysis_data.model_object
        let predictors = variables.predictors.map(\.columnID)
        guard predictors.count == fit.predictors.count, Set(predictors) == Set(fit.predictors.map(\.id)),
              ([variables.target] + variables.predictors).allSatisfy({ variable in
                  sheet.minitabIdentity?.columns[variable.columnID].flatMap(UUID.init(uuidString:)) == variable.id
                      && sheet.columns.contains { $0.id == variable.columnID && $0.name == variable.name }
              }),
              analysis.lambda == (fit.responsePower ?? 1),
              analysis.confidence == fit.confidence,
              native["ErrorDF"] as? Int == analysis.error_degrees_of_freedom,
              native["MeanSquareError"] as? Double == analysis.mean_square_error,
              variability ? fit.variabilityCountsColumnID == "C\(analysis.counts_column_id)" : [-1, 0].contains(analysis.counts_column_id),
              let terms = (native["ModelTermList"] as? [String: Any])?["ModelTerms"] as? [[String: Any]],
              terms.count == analysis.model_term_list.model_terms.count,
              zip(terms, analysis.model_term_list.model_terms).allSatisfy({ legacy, term in
                  guard let coefficients = legacy["Coefficients"] as? [Double] else { return false }
                  return legacy["PredictorIds"] as? [Int] == term.predictor_ids && matchesNumbers(coefficients, term.coefficients)
              }),
              let covariance = native["CovarianceMatrix"] as? [[Double]], covariance.count == terms.count,
              covariance.allSatisfy({ $0.count == terms.count }) else { return false }
        let packed = analysis.covariance_matrix.smatrix
        return packed.dimension == covariance.count
            && matchesNumbers(packed.data, covariance.indices.flatMap { row in (0...row).map { covariance[row][$0] } })
    }

    // Foundation can round the same source decimal differently in the worksheet and archive decoders.
    private static func matchesNumbers(_ lhs: [Double], _ rhs: [Double]) -> Bool {
        lhs.count == rhs.count && zip(lhs, rhs).allSatisfy { left, right in
            left.isFinite && right.isFinite && abs(left - right) <= 4 * max(left.ulp, right.ulp)
        }
    }
}
