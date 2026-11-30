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
                            let response = run.predictionFit?.responseIdentity else { return false }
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
