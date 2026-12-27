import XCTest
@testable import SigmaCore

final class RandomForestRegressionTests: XCTestCase {
    func testIllnessArchivedAlternativesPreserveForestAndWinnerPredictions() throws {
        let env = ProcessInfo.processInfo.environment
        guard let directory = env["SIGMATAB_ILLNESS_ARCHIVES"], let samples = env["MINITAB_REGRESSION_SAMPLES"] else {
            throw XCTSkip("Set SIGMATAB_ILLNESS_ARCHIVES and MINITAB_REGRESSION_SAMPLES for C6–C8")
        }
        let source = try WorkbookReading.read(URL(fileURLWithPath: samples).appendingPathComponent("Illness.MWX"))
        let original = try XCTUnwrap(source.sheets.first)
        XCTAssertEqual(original.rowCount, 1616)
        XCTAssertEqual(original.columns.count, 9)
        // REA Illness reconstruction, seed 12345, 300 trees, minimum parent sizes 5 and 8.
        let cases = [
            ("Illness-RF2.MPX", 2, 89.48185532989206, 3.4041307871587696, [16.512932433647684, 43.51453777777778]),
            ("Illness-RF3.MPX", 3, 89.7260432596911, 3.3606187342383107, [16.498926487922105, 44.31773380952381]),
            ("Illness-RF3.sigmatab", 3, 89.7260432596911, 3.3606187342383107, [16.498926487922105, 44.31773380952381])
        ]
        var rf3Predictions: [Cell]?
        for (name, id, rSquared, mad, fits) in cases {
            let project = try WorkbookReading.openProject(URL(fileURLWithPath: directory).appendingPathComponent(name))
            let sheet = try XCTUnwrap(project.workbook.sheets.first, name)
            XCTAssertEqual(sheet.columns.map(\.name), original.columns.map(\.name), name)
            XCTAssertTrue(sheet.columns.map(\.values) == original.columns.map(\.values), name)
            XCTAssertEqual(project.runs.compactMap(\.randomForestRegressionObjectID), [id], name)
            let forest = try XCTUnwrap(project.runs.first { $0.randomForestRegressionObjectID == id }, name)
            XCTAssertEqual(forest.storedRandomForestRegression?.trees.count, 300, name)
            let summary = try XCTUnwrap(forest.minitabTables?.first { $0.title == "Сводка модели" }, name)
            for (label, expected) in [("R² (%)", rSquared), ("Среднее абсолютное отклонение (MAD)", mad)] {
                let value = summary.rows.first { $0.first?.text == label }?.dropFirst().first?.number
                XCTAssertEqual(try XCTUnwrap(value, label), expected, accuracy: 1e-9, name)
            }
            let batch = try SessionCommands.execute("""
                RRPREDICT \(id);
                  CPREDICTORS C1-C8;
                  SFIT C10.
                """, workbook: project.workbook, sheetID: sheet.id, availableModels: project.runs)
            XCTAssertNil(batch.issue, name)
            XCTAssertEqual(batch.worksheet.columns.count, 10, name)
            XCTAssertTrue(batch.worksheet.columns.prefix(9).elementsEqual(sheet.columns), name)
            let predictions = try XCTUnwrap(batch.worksheet.columns.first { $0.id == "C10" }, name).values
            var saved = project
            saved.workbook = batch.workbook
            saved.runs += batch.reports
            let data = try saved.encode()
            XCTAssertLessThanOrEqual(data.count, WorkbookReading.maxFile)
            let reopened = try SigmaProject.decode(data)
            XCTAssertTrue(reopened == saved, name)
            XCTAssertEqual(reopened.workbook.sheets.first?.columns.last?.values, predictions, name)
            XCTAssertEqual(predictions.count, original.rowCount, name)
            XCTAssertTrue(predictions.allSatisfy { $0.number?.isFinite == true }, name)
            if name == "Illness-RF3.sigmatab" {
                // The report dialog submits the selected forest without an explicit SFIT destination.
                var workbook = project.workbook
                for label in ["Fit", "Fit_1"] {
                    let previous = try XCTUnwrap(workbook.sheets.first).columns
                    let result = try SessionCommands.execute("RRPREDICT \(id);\n  CPREDICTORS C1 C2 C3 C4 C5 C6 C7 C8.",
                                                             workbook: workbook, sheetID: sheet.id, availableModels: [forest])
                    XCTAssertNil(result.issue)
                    let columns = result.worksheet.columns
                    XCTAssertEqual(columns.count, previous.count + 1)
                    XCTAssertTrue(columns.dropLast().elementsEqual(previous))
                    XCTAssertEqual(columns.last?.name, label)
                    XCTAssertTrue(columns.last?.values == predictions)
                    workbook = result.workbook
                }
            }
            // Row 288 lacks C1. Independent traversal of the archived trees uses the training median 8.
            XCTAssertEqual(original.columns[0].values[287], .missing)
            let expected = id == 2 ? 21.63987287184431 : 21.708271203756112
            XCTAssertEqual(try XCTUnwrap(predictions.dropFirst(287).first?.number), expected, accuracy: 1e-9, name)
            if id == 3 {
                if let rf3Predictions { XCTAssertTrue(predictions == rf3Predictions, name) }
                rf3Predictions = predictions
            }
            let winner = [16.79503242850484, 45.196344714511156]
            for (command, expected) in [("RRPREDICT \(id)", fits), ("ARTPREDICT 1", winner)] {
                let result = try SessionCommands.execute("""
                    \(command);
                      KPREDICTORS 6 0 0 0 0 0 0 0;
                      KPREDICTORS 10 1 1 0 1 0 1 0.
                    """, workbook: project.workbook, sheetID: sheet.id, availableModels: project.runs)
                XCTAssertNil(result.issue, name)
                XCTAssertTrue(result.worksheet.columns.map(\.values) == original.columns.map(\.values), name)
                let table = try XCTUnwrap(result.reports.first?.minitabTables?.first, command)
                let index = try XCTUnwrap(table.headers.firstIndex(of: "Прогноз"), command)
                XCTAssertEqual(table.rows.count, expected.count, command)
                for (row, fit) in zip(table.rows, expected) {
                    let value = try XCTUnwrap(row.dropFirst(index).first?.number, command)
                    XCTAssertEqual(value, fit, accuracy: 1e-9, "\(name) \(command)")
                }
            }
        }
    }

    func testAmbiguousForestNumberNeverWritesPredictionsFromTheFirstReport() throws {
        let rows = (0..<36).map { "\($0),\($0 + 100),\($0 % 7)" }
        let book = try DelimitedWorkbook.read(Data((["Y,Z,X"] + rows).joined(separator: "\n").utf8), name: "Models")
        let id = try XCTUnwrap(book.sheets.first?.id)
        let forests = try ["C1", "C2"].map { response in
            let result = try SessionCommands.execute("""
                RRFOREST;
                  RESPONSE \(response);
                  CONTINUOUS C3;
                  NTREE 5;
                  BRANDOMIZE 12345;
                  SRRTREE 5.
                """, workbook: book, sheetID: id)
            XCTAssertNil(result.issue)
            return try XCTUnwrap(result.reports.first { $0.randomForestRegressionObjectID == 1 })
        }
        let project = try SigmaProject.decode(SigmaProject(workbook: book, runs: forests).encode())
        let command = "RRPREDICT 1;\nCPREDICTORS C3;\nSFIT C4."
        for models in [project.runs, Array(project.runs.reversed())] {
            let result = try SessionCommands.execute(command, workbook: book, sheetID: id, availableModels: models)
            XCTAssertTrue(result.issue?.contains("неоднозначен") == true)
            XCTAssertTrue(result.workbook == book)
            XCTAssertNil(result.lastColumnID)
            XCTAssertThrowsError(try PredictiveModelDiagram.bind(["regression_random_forest|1"], in: book,
                                                                from: models, cancellation: {}))
        }
        let predictions = try project.runs.map { model in
            let result = try SessionCommands.execute(command, workbook: book, sheetID: id, availableModels: [model])
            XCTAssertNil(result.issue)
            return try XCTUnwrap(result.worksheet.columns.last?.values.first?.number)
        }
        XCTAssertEqual(predictions[1] - predictions[0], 100, accuracy: 1e-9)
    }

    func testForestAlternativesLeaveWorkbookUnchangedWithoutRequestedColumns() throws {
        let rows = (0..<54).map { "\(3 + 2 * $0 + $0 % 3),\($0)" }
        let book = try DelimitedWorkbook.read(Data((["Y,X"] + rows).joined(separator: "\n").utf8), name: "Alternatives")
        let sheetID = try XCTUnwrap(book.sheets.first?.id)
        let saved = try SessionCommands.execute("""
            ATREGRESS;
              RESPONSE C1;
              CONTINUOUS C2;
              TERMS C2;
              NONE;
              CVTEST 3;
              BRANDOMIZE 12345;
              NTREE 3 12;
              SUBSAMPLE 0.7;
              LRATE 0.1;
              NOSPLIT 2 5 8;
              BFUNCTIONS 3;
              SMODEL.
            """, workbook: book, sheetID: sheetID)
        XCTAssertNil(saved.issue)
        let project = try SigmaProject.decode(SigmaProject(workbook: saved.workbook, runs: saved.reports).encode())
        var duplicate = try XCTUnwrap(project.runs.first { $0.automaticRegressionObjectID == 1 })
        duplicate.id = UUID()
        let rejected = try SessionCommands.execute("ARTMODEL 1;\nRF 2.", workbook: project.workbook,
                                                   sheetID: sheetID, availableModels: project.runs + [duplicate])
        XCTAssertTrue(rejected.issue?.contains("неоднозначен") == true)
        XCTAssertTrue(rejected.reports.isEmpty)
        XCTAssertEqual(rejected.workbook, project.workbook)

        var models = project.runs
        let candidates = [3, 1, 2]
        for candidate in candidates {
            let result = try SessionCommands.execute("ARTMODEL 1;\nRF \(candidate).", workbook: project.workbook,
                                                     sheetID: sheetID, availableModels: models)
            XCTAssertNil(result.issue)
            XCTAssertEqual(result.workbook, project.workbook)
            XCTAssertNil(result.lastColumnID)
            models += result.reports
        }
        XCTAssertEqual(models.compactMap(\.randomForestRegressionObjectID), [1, 2, 3])
        let reopened = try SigmaProject.decode(SigmaProject(workbook: project.workbook, runs: models).encode())
        func predict(_ id: Int, using runs: [AnalysisRun]) throws -> [Cell] {
            let result = try SessionCommands.execute("RRPREDICT \(id);\nCPREDICTORS C2;\nSFIT C3.",
                                                     workbook: reopened.workbook, sheetID: sheetID, availableModels: runs)
            XCTAssertNil(result.issue)
            return try XCTUnwrap(result.worksheet.columns.first { $0.id == "C3" }).values
        }
        var references = [[Cell]]()
        for (index, candidate) in candidates.enumerated() {
            // In isolation every candidate gets object 1. Together they keep selection order.
            let single = try SessionCommands.execute("ARTMODEL 1;\nRF \(candidate).", workbook: project.workbook,
                                                     sheetID: sheetID, availableModels: project.runs)
            XCTAssertNil(single.issue)
            let expected = try predict(1, using: single.reports)
            XCTAssertFalse(references.contains(expected))
            references.append(expected)
            XCTAssertEqual(try predict(index + 1, using: reopened.runs), expected, "RF \(candidate)")
        }
        XCTAssertEqual(reopened.workbook, project.workbook)
    }

    func testForestCommandsUseTheSessionBaseOnlyWhenBootstrapSeedIsOmitted() throws {
        let rows = (0..<36).map { "\($0 + $0 % 4),\($0)" }
        let book = try DelimitedWorkbook.read(Data((["Y,X"] + rows).joined(separator: "\n").utf8), name: "Forest base")
        let sheetID = book.sheets[0].id
        let seed = try SessionCommands.execute("BASE 1.", workbook: book, sheetID: sheetID)
        let implicit = try SessionCommands.execute("""
            RRFOREST;
              RESPONSE C1;
              CONTINUOUS C2;
              NTREE 5;
              SRRTREE 5.
            ATREGRESS;
              RESPONSE C1;
              CONTINUOUS C2;
              NTREE 3 5;
              LRATE 0.1;
              SUBSAMPLE 0.7;
              NOSPLIT 2.
            """, workbook: book, sheetID: sheetID, initialRandomState: seed.randomState)
        let explicit = try SessionCommands.execute("""
            RRFOREST;
              RESPONSE C1;
              CONTINUOUS C2;
              NTREE 5;
              BRANDOMIZE 39565533;
              SRRTREE 5.
            ATREGRESS;
              RESPONSE C1;
              CONTINUOUS C2;
              NTREE 3 5;
              LRATE 0.1;
              SUBSAMPLE 0.7;
              BRANDOMIZE 1519135997;
              NOSPLIT 2.
            """, workbook: book, sheetID: sheetID, initialRandomState: seed.randomState)
        XCTAssertNil(implicit.issue)
        XCTAssertNil(explicit.issue)
        let forest = try XCTUnwrap(implicit.reports.first?.storedRandomForestRegression)
        XCTAssertEqual(forest, explicit.reports.first?.storedRandomForestRegression)
        XCTAssertEqual(implicit.reports.dropFirst().first?.parameters.last, "База Random Forests: 1519135997")
        let comparison = try XCTUnwrap(implicit.reports.dropFirst().first?.minitabTables?.first { $0.title == "Выбор модели" })
        let explicitComparison = try XCTUnwrap(explicit.reports.dropFirst().first?.minitabTables?.first { $0.title == "Выбор модели" })
        let forestRow = try XCTUnwrap(comparison.rows.first { $0.first == .text("Random Forests") })
        let explicitForestRow = try XCTUnwrap(explicitComparison.rows.first { $0.first == .text("Random Forests") })
        XCTAssertEqual(Array(forestRow.prefix(3)), Array(explicitForestRow.prefix(3)))
        let twoDraws = try SessionCommands.execute("RANDOM 2 C3;\nUNIFORM 0 1.", workbook: book, sheetID: sheetID,
                                                   initialRandomState: seed.randomState)
        XCTAssertNil(twoDraws.issue)
        XCTAssertEqual(implicit.randomState, twoDraws.randomState)
        XCTAssertEqual(explicit.randomState, seed.randomState)
    }

    func testRRFORESTSearchesPureChildrenThatHaveEnoughBootstrapDraws() throws {
        let values: [Cell] = [.number(0), .number(1), .number(2), .number(3)]
        let predictor = Column(id: "C1", name: "X", kind: .numeric, values: values)
        var searched: [[Int]] = []
        let tree = try CARTRegression.fitForestTree(
            [0, 0, 10, 10], values: [values], predictors: [.init(column: predictor, categorical: false)],
            training: [0, 0, 0, 2, 3], categoryLevelCounts: [0],
            options: .init(minimumParent: 3, minimumLeaf: 1, maximumLeaves: 3, surrogateCount: 0),
            selectPredictors: { rows in searched.append(rows); return [0] }, cancellation: {}
        )
        XCTAssertEqual(searched, [[0, 0, 0, 2, 3], [0, 0, 0]])
        XCTAssertEqual(tree.nodeCount, 3)
    }

    func testRRFORESTClampsTheMinimumNodeSizeToTheBootstrapSize() throws {
        let rows = (0..<24).map { $0.isMultiple(of: 2) ? "0,0" : "10,1" }
        let book = try DelimitedWorkbook.read(Data((["Y,X"] + rows).joined(separator: "\n").utf8), name: "Forest minimum")
        let output = try SessionCommands.execute("""
            RRFOREST;
              RESPONSE C1;
              CONTINUOUS C2;
              NTREE 3 5;
              BRANDOMIZE 12345;
              NOSPLIT 99;
              SRRTREE 3.
            """, workbook: book, sheetID: book.sheets[0].id)
        XCTAssertNil(output.issue)
        let model = try XCTUnwrap(output.reports.first?.storedRandomForestRegression)
        XCTAssertTrue(model.trees.contains { $0.nodeCount == 3 })
    }

    func testRRFORESTKeepsTheFirstDrawnPredictorAtAnExactGainTie() throws {
        let values: [Cell] = [.number(0), .number(0), .number(1), .number(1)]
        let first = Column(id: "C1", name: "First", kind: .numeric, values: values)
        let second = Column(id: "C2", name: "Second", kind: .numeric, values: values)
        let tree = try CARTRegression.fitForestTree(
            [0, 0, 10, 10], values: [values, values],
            predictors: [.init(column: first, categorical: false), .init(column: second, categorical: false)],
            training: [0, 1, 2, 3], categoryLevelCounts: [0, 0],
            options: .init(minimumParent: 2, minimumLeaf: 1, maximumLeaves: 2, surrogateCount: 0),
            selectPredictors: { _ in [1, 0] }, cancellation: {}
        )
        XCTAssertEqual(tree.splitPredictors, [1])
    }

    func testRRFORESTUsesTheNativeNumericRowOrderWhenComparingSplitGains() throws {
        let age = [7.0, 8, 7, 8, 7, 7, 7, 7, 7].map(Cell.number)
        let group = [0.0, 0, 0, 0, 0, 1, 0, 1, 0].map(Cell.number)
        let response = [35.71, 30.95, 26.19, 30.95, 26.19, 30.95, 26.19, 30.95, 26.19]
        let ageColumn = Column(id: "C1", name: "Age", kind: .numeric, values: age)
        let groupColumn = Column(id: "C4", name: "Group", kind: .numeric, values: group)
        let tree = try CARTRegression.fitForestTree(
            response, values: [age, group],
            predictors: [.init(column: ageColumn, categorical: false), .init(column: groupColumn, categorical: true)],
            training: Array(response.indices), categoryLevelCounts: [0, 2],
            options: .init(minimumParent: 8, minimumLeaf: 1, maximumLeaves: 2, surrogateCount: 0),
            selectPredictors: { _ in [1, 0] }, cancellation: {}
        )
        XCTAssertEqual(tree.splitPredictors, [0])
    }

    func testRRFORESTAcceptsANativePositiveGainWithAConstantResponse() throws {
        let values = [8.0, 9, 10, 8, 9, 8, 8, 10, 10, 8, 8, 9].map(Cell.number)
        let predictor = Column(id: "C1", name: "Age", kind: .numeric, values: values)
        let tree = try CARTRegression.fitForestTree(
            Array(repeating: 33.33, count: values.count), values: [values],
            predictors: [.init(column: predictor, categorical: false)],
            training: Array(values.indices), categoryLevelCounts: [0],
            options: .init(minimumParent: 8, minimumLeaf: 1, maximumLeaves: 2, surrogateCount: 0),
            selectPredictors: nil, cancellation: {}
        )
        XCTAssertEqual(tree.splitPredictors, [0])
    }

    func testRRFORESTAcceptsAStrictlyBetterNumericCutWithinTheCARTTolerance() throws {
        let values: [Cell] = [.number(0), .number(1), .number(2)]
        let predictor = Column(id: "C1", name: "X", kind: .numeric, values: values)
        let tree = try CARTRegression.fitForestTree(
            [0, 2, -1e-10], values: [values], predictors: [.init(column: predictor, categorical: false)],
            training: [0, 1, 2], categoryLevelCounts: [0],
            options: .init(minimumParent: 2, minimumLeaf: 1, maximumLeaves: 2, surrogateCount: 0),
            selectPredictors: nil, cancellation: {}
        )
        XCTAssertEqual(tree.score([values], row: 0), 1)
        XCTAssertEqual(tree.score([values], row: 2), -1e-10)
    }

    func testRRFORESTPredictsOnTheRightAtANumericCut() throws {
        let values: [Cell] = [0, 1 - 2e-12, Double(1).nextDown, 1, 2].map(Cell.number)
        let predictor = Column(id: "C1", name: "X", kind: .numeric, values: values)
        let tree = try CARTRegression.fitForestTree(
            [10, 0, 0, 0, 20], values: [values], predictors: [.init(column: predictor, categorical: false)],
            training: [0, 4], categoryLevelCounts: [0],
            options: .init(minimumParent: 2, minimumLeaf: 1, maximumLeaves: 2, surrogateCount: 0),
            selectPredictors: nil, cancellation: {}
        )
        let restored = try JSONDecoder().decode(
            CARTRegression.StoredBoostingTree.self, from: JSONEncoder().encode(tree)
        )
        for model in [tree, restored] {
            XCTAssertEqual(values.indices.map { model.score([values], row: $0) }, [10, 10, 20, 20, 20])
        }
    }

    private func forestProject() throws -> SigmaProject {
        let values: [Cell] = [0, 0, 1, 1].map(Cell.number)
        let predictor = Column(id: "C1", name: "X", kind: .numeric, values: values)
        let tree = try CARTRegression.fitForestTree(
            [0, 0, 5, 5], values: [values], predictors: [.init(column: predictor, categorical: false)],
            training: [0, 1, 2, 3], categoryLevelCounts: [0],
            options: .init(minimumParent: 2, minimumLeaf: 1, maximumLeaves: 2, surrogateCount: 0),
            selectPredictors: nil, cancellation: {}
        )
        let count = 1_600
        let model = TreeNetRegression.StoredModel(objectID: 1, inputs: [.init(name: "X", kind: .numeric, categorical: false, levels: nil)],
                                                  initial: 0, rate: 1 / Double(count),
                                                  trees: Array(repeating: tree, count: count))
        var book = Workbook(name: "Forest archive", sheets: [])
        _ = try book.addSheet(name: "Data", columns: [predictor])
        let sheet = book.sheets[0]
        var run = AnalysisRun(title: "Forest", worksheet: sheet.name, worksheetID: sheet.id,
                              worksheetRevision: sheet.dataRevision, inputs: ["X"], parameters: [], metrics: [])
        run.storedRandomForestRegression = model
        return SigmaProject(workbook: book, runs: [run])
    }

    @MainActor
    func testCancelledForestSaveStopsBeforePackingTrees() async throws {
        let project = try forestProject()
        let cancelled = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try project.encode()
        }
        do {
            _ = try await cancelled.value
            XCTFail("Cancelled save completed the archive")
        } catch is CancellationError {}
        XCTAssertEqual(try SigmaProject.decode(project.encode()), project)
    }

    func testImportedForestOnlyUsesCompactStorageWhenProjectWouldOverflow() throws {
        let mpx = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: mpx) }
        try MinitabProjectWriting.encode(forestProject()).write(to: mpx)
        var project = try WorkbookReading.openProject(mpx)
        let standard = try project.fileContents(protection: nil)
        XCTAssertNil(standard.compatibilityWarning)
        let ordinary = standard.data
        let original = try XCTUnwrap(JSONSerialization.jsonObject(with: ordinary) as? [String: Any])
        XCTAssertEqual(original["version"] as? Int, 1)
        XCTAssertEqual(try SigmaProject.decode(ordinary), project)

        // Fill to within one base64 block of the real limit before the settings key.
        let padding = (WorkbookReading.maxFile - ordinary.count) / 4 * 3
        project.dialogSettings = ["fixture": Data(count: padding)]
        let file = try project.fileContents(protection: nil)
        XCTAssertTrue(file.compatibilityWarning?.contains("beta.1") == true)
        let compact = file.data
        XCTAssertLessThanOrEqual(compact.count, WorkbookReading.maxFile)
        let reopened = try SigmaProject.decode(compact)
        XCTAssertTrue(reopened == project)
        XCTAssertTrue(try SigmaProject.decode(reopened.encode()) == project)

        var saved = try XCTUnwrap(JSONSerialization.jsonObject(with: compact) as? [String: Any])
        XCTAssertEqual(saved["version"] as? Int, 2)
        saved.removeValue(forKey: "dialogSettings")
        var smaller = project
        smaller.dialogSettings = nil
        let trimmed = try SigmaProject.decode(JSONSerialization.data(withJSONObject: saved))
        XCTAssertEqual(trimmed, smaller)
        XCTAssertNil(try trimmed.fileContents(protection: nil).compatibilityWarning)

        let password = "FixtureCase"
        let protected = try project.fileContents(protection: ProjectFileProtection(password: password))
        XCTAssertNotNil(protected.compatibilityWarning)
        XCTAssertThrowsError(try ProjectFileProtection.open(protected.data))
        XCTAssertTrue(try ProjectFileProtection.open(protected.data, password: password).project == project)

        let reference = try XCTUnwrap(saved["embeddedForestDigests"] as? [String: String])
        let key = try XCTUnwrap(reference.keys.first)
        let digest = try XCTUnwrap(reference[key])
        for invalid in [[:], [UUID().uuidString: digest], [key: Data(count: 32).base64EncodedString()]] {
            saved["embeddedForestDigests"] = invalid
            XCTAssertThrowsError(try SigmaProject.decode(JSONSerialization.data(withJSONObject: saved)))
        }
        saved["embeddedForestDigests"] = reference
        saved["version"] = 1
        XCTAssertThrowsError(try SigmaProject.decode(JSONSerialization.data(withJSONObject: saved)))
        saved["version"] = 2
        saved["runs"] = original["runs"]
        XCTAssertThrowsError(try SigmaProject.decode(JSONSerialization.data(withJSONObject: saved)))

        // A modified model can no longer be reconstructed from the MPX bytes.
        let index = try XCTUnwrap(project.runs.firstIndex { $0.storedRandomForestRegression != nil })
        project.runs[index].storedRandomForestRegression?.nativePredictionOrder = [0]
        XCTAssertThrowsError(try project.encode())
    }

    func testProjectPacksLargeForestWithoutChangingTrees() throws {
        let project = try forestProject()
        let model = try XCTUnwrap(project.runs.first?.storedRandomForestRegression)
        let legacy = try JSONEncoder().encode(project)
        let packed = try project.encode()

        XCTAssertLessThan(packed.count, legacy.count / 3)
        XCTAssertEqual(try SigmaProject.decode(legacy), project)
        XCTAssertEqual(try SigmaProject.decode(packed), project)

        let mpx = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: mpx) }
        try MinitabProjectWriting.encode(project).write(to: mpx)
        let restored = try WorkbookReading.openProject(mpx)
        let restoredRun = try XCTUnwrap(restored.runs.first { $0.storedRandomForestRegression != nil })
        XCTAssertEqual(restoredRun.storedRandomForestRegression, model)
        XCTAssertGreaterThan(restoredRun.minitabGraphCommand?.packedTreeBytes ?? 0, 0)
        try MinitabProjectWriting.encode(restored).write(to: mpx)
        XCTAssertEqual(try WorkbookReading.openProject(mpx).runs.first?.storedRandomForestRegression, model)

        let usedBudget = BoostingTreeArchive.Budget()
        XCTAssertTrue(usedBudget.reserve(BoostingTreeArchive.Budget.maximumBytes))
        let decoder = JSONDecoder()
        decoder.userInfo[BoostingTreeArchive.budgetKey] = usedBudget
        XCTAssertThrowsError(try decoder.decode(SigmaProject.self, from: packed))

        var document = try XCTUnwrap(JSONSerialization.jsonObject(with: packed) as? [String: Any])
        var runs = try XCTUnwrap(document["runs"] as? [[String: Any]])
        var forest = try XCTUnwrap(runs[0]["storedRandomForestRegression"] as? [String: Any])
        var trees = try XCTUnwrap(forest["trees"] as? [String: Any])
        trees["expandedBytes"] = try XCTUnwrap(trees["expandedBytes"] as? Int) - 1
        forest["trees"] = trees
        runs[0]["storedRandomForestRegression"] = forest
        document["runs"] = runs
        let malformed = try JSONSerialization.data(withJSONObject: document)
        XCTAssertThrowsError(try SigmaProject.decode(malformed))
    }

    func testRRFORESTNumericGainUsesNativeRoundingBeforePickingACut() throws {
        let values: [Cell] = [.number(0), .number(1), .number(2)]
        let predictor = Column(id: "C1", name: "X", kind: .numeric, values: values)
        let tree = try CARTRegression.fitForestTree(
            [100, 102, Double(100).nextDown], values: [values],
            predictors: [.init(column: predictor, categorical: false)],
            training: [0, 1, 2], categoryLevelCounts: [0],
            options: .init(minimumParent: 2, minimumLeaf: 1, maximumLeaves: 2, surrogateCount: 0),
            selectPredictors: nil, cancellation: {}
        )
        XCTAssertEqual(values.indices.map { tree.score([values], row: $0) }, [100, 101, 101])
    }

    func testRRFORESTCategoricalGainUsesNativeRoundingAfterOrderingByResponseMean() throws {
        let values: [Cell] = [.text("A"), .text("B"), .text("C")]
        let predictor = Column(id: "C1", name: "Category", kind: .text, values: values)
        let response = [100_000.31, 99_999.69, Double(100_000).nextDown]
        let tree = try CARTRegression.fitForestTree(
            response, values: [values], predictors: [.init(column: predictor, categorical: true)],
            training: [0, 1, 2], categoryLevelCounts: [3],
            options: .init(minimumParent: 2, minimumLeaf: 1, maximumLeaves: 2, surrogateCount: 0),
            selectPredictors: nil, cancellation: {}
        )
        // After ordering B, C, A by mean response, the DLL sees exactly equal gains and keeps the first cut.
        XCTAssertEqual(tree.score([values], row: 1), response[1])
        XCTAssertEqual(tree.score([values], row: 0), tree.score([values], row: 2))
    }

    func testRRFORESTNativeCandidateDrawRetriesConstantsAndRepeatsOnlySingleLevelCategories() {
        let constant: Set<Int> = [0, 6]
        var random = RandomForestRegression.Randomizer(seed: 7)
        XCTAssertEqual(random.regressionPredictors(count: 8, limit: 5, repeatable: []) { !constant.contains($0) },
                       [3, 1, 2, 5, 4])
        XCTAssertEqual(random.seed, 1_208_325_097)
        random.seed = 7
        XCTAssertEqual(random.regressionPredictors(count: 8, limit: 5, repeatable: Set(0..<8)) { !constant.contains($0) },
                       [3, 1, 1, 2])
        XCTAssertEqual(random.seed, 768_042_764)
    }

    func testRRFORESTDoesNotUseTwoCandidateSlotsForTheSameBinaryPredictor() throws {
        let rows = (0..<10).map { row in
            let response = [6, 7].contains(row) ? 10 : 0
            return "\(response),A,A,\(row == 7 ? "B" : "A"),A,A,G\(response),A,A"
        }
        let data = Data((["Response,X1,X2,X3,X4,X5,X6,X7,X8"] + rows).joined(separator: "\n").utf8)
        let workbook = try DelimitedWorkbook.read(data, name: "Forest distinct candidates")
        let fitted = try SessionCommands.execute("""
            RRFOREST;
              RESPONSE C1;
              CATEGORICAL C2-C9;
              BRANDOMIZE 1;
              NTREE 3 5;
              NOSPLIT 5;
              SRRTREE 1.
            """, workbook: workbook, sheetID: workbook.sheets[0].id)
        XCTAssertNil(fitted.issue)
        let tree = try XCTUnwrap(fitted.reports.first?.storedRandomForestRegression?.trees.first)
        // After bootstrap, native draws are 2, 2, 5. Predictor 5 wins once the duplicate is skipped.
        XCTAssertEqual(tree.splitPredictors, [5])
    }

    func testRRFORESTRetriesCategoricalCandidatesWithEqualResponseMeans() throws {
        let rows = (0..<10).map { row in
            let response = row == 7 ? 10 : row == 6 ? 0 : 5
            let flat = [6, 7].contains(row) ? "B" : "A"
            let weaker = [3, 7].contains(row) ? "B" : "A"
            let stronger = row == 7 ? "B" : "A"
            return "\(response),A,A,\(flat),A,A,\(weaker),\(stronger),A"
        }
        let data = Data((["Response,X1,X2,X3,X4,X5,X6,X7,X8"] + rows).joined(separator: "\n").utf8)
        let workbook = try DelimitedWorkbook.read(data, name: "Forest equal category means")
        let fitted = try SessionCommands.execute("""
            RRFOREST;
              RESPONSE C1;
              CATEGORICAL C2-C9;
              BRANDOMIZE 1;
              NTREE 3 5;
              NOSPLIT 5;
              SRRTREE 1.
            """, workbook: workbook, sheetID: workbook.sheets[0].id)
        XCTAssertNil(fitted.issue)
        let tree = try XCTUnwrap(fitted.reports.first?.storedRandomForestRegression?.trees.first)
        // The first candidate has two categories with mean 5. The retry reaches predictors 5 and 6.
        XCTAssertEqual(tree.splitPredictors, [6])
    }

    func testRRFORESTRepeatedAllMissingDrawsCanExhaustTheCandidateBudget() throws {
        let response = (0..<10).map { Cell.number($0.isMultiple(of: 2) ? 0 : 10) }
        let columns = [
            Column(id: "C1", name: "Response", kind: .numeric, values: response),
            Column(id: "C2", name: "All missing", kind: .numeric,
                   values: Array(repeating: .missing, count: 10), storedRowCount: 10),
            Column(id: "C3", name: "Constant", kind: .numeric, values: Array(repeating: .number(1), count: 10)),
            Column(id: "C4", name: "Perfect predictor", kind: .numeric, values: response)
        ]
        let sheet = Worksheet(id: 1, name: "Forest unavailable candidate", rowCount: 10, columns: columns)
        let workbook = Workbook(name: sheet.name, sheets: [sheet])
        let fitted = try SessionCommands.execute("""
            RRFOREST;
              RESPONSE C1;
              CONTINUOUS C2-C4;
              BRANDOMIZE 22;
              NTREE 3 5;
              NOSPLIT 5;
              SRRTREE 1.
            """, workbook: workbook, sheetID: sheet.id)
        XCTAssertNil(fitted.issue)
        let tree = try XCTUnwrap(fitted.reports.first?.storedRandomForestRegression?.trees.first)
        // The native sampler draws C2 three times. Each rejected draw consumes one attempt.
        XCTAssertEqual(tree.nodeCount, 1)
        XCTAssertEqual(tree.score(Array(columns.dropFirst()).map(\.values), row: 9), 4)
    }

    func testRRFORESTReproducesBootstrapFitsAndOutOfBagSummary() throws {
        let input = Data("Response,Constant\n0,1\n1,1\n2,1\n3,1\n4,1\n5,1\n".utf8)
        let workbook = try DelimitedWorkbook.read(input, name: "Forest reference")
        let id = try XCTUnwrap(workbook.sheets.first?.id)
        let fitted = try SessionCommands.execute("""
            RRFOREST;
              RESPONSE C1;
              CONTINUOUS C2;
              BRANDOMIZE 12345;
              NTREE 3 5;
              NOSPLIT 6;
              NODEFAULT;
              TSUMMARY;
              SFIT C3;
              SRRTREE 2.
            """, workbook: workbook, sheetID: id)
        XCTAssertNil(fitted.issue)
        let report = try XCTUnwrap(fitted.reports.first)
        let table = try XCTUnwrap(report.minitabTables?.first)
        let expectedAll = (2.4 + 2 + 2.8) / 3
        // After the desktop initializer, native out-of-bag rows are [1, 4], [1, 4], and [1, 3, 4].
        let expectedMSE = (pow(1 - expectedAll, 2) + pow(3 - 2.8, 2) + pow(4 - expectedAll, 2)) / 3
        let mse = try XCTUnwrap(table.rows.first { $0[0] == .text("Средний квадрат ошибки (MSE)") })
        XCTAssertEqual(try XCTUnwrap(mse[1].number), expectedMSE, accuracy: 1e-12)
        let fits = try XCTUnwrap(fitted.worksheet.columns.first { $0.id == "C3" })
        XCTAssertEqual(fits.values.compactMap(\.number).count, 6)
        for value in fits.values.compactMap(\.number) { XCTAssertEqual(value, expectedAll, accuracy: 1e-12) }

        let project = SigmaProject(workbook: fitted.workbook, runs: fitted.reports)
        let native = try SigmaProject.decode(project.encode())
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: url) }
        try MinitabProjectWriting.encode(project).write(to: url)
        let exchange = try WorkbookReading.openProject(url)
        for reopened in [native, exchange] {
            let sheet = try XCTUnwrap(reopened.workbook.sheets.first)
            let prediction = try SessionCommands.execute("""
                RRPREDICT 1;
                  KPREDICTORS 1.
                """, workbook: reopened.workbook, sheetID: sheet.id, availableModels: reopened.runs)
            XCTAssertNil(prediction.issue)
            XCTAssertEqual(prediction.reports.first?.minitabTables?.first?.rows, [[.number(1), .number(2.2)]])
        }
    }

    func testRRFORESTDiagnosticsUseOutOfBagPredictions() throws {
        let csv = "Response,Group,Unused\n0,A,1\n1,A,1\n2,A,1\n10,B,1\n11,B,1\n12,B,1\n"
        let workbook = try DelimitedWorkbook.read(Data(csv.utf8), name: "Forest diagnostics")
        let result = try SessionCommands.execute("""
            RRFOREST;
              RESPONSE C1;
              CATEGORICAL C2;
              CONTINUOUS C3;
              NPRED 0;
              NTREE 3 5;
              NOSPLIT 5;
              BRANDOMIZE 824734749;
              NODEFAULT;
              GFIT;
              GRBOX;
              RTYPE 2;
              GIMPORTANCE 0;
              TPERROR 40;
              SRRTREE.
            """, workbook: workbook, sheetID: workbook.sheets[0].id)
        XCTAssertNil(result.issue)
        let report = try XCTUnwrap(result.reports.first)
        let graphs = try XCTUnwrap(report.minitabGraphs)
        let scatter = try XCTUnwrap(graphs.compactMap(\.xy).first)
        let points = try XCTUnwrap(scatter.series.first?.points)
        XCTAssertEqual(scatter.equalityLine, true)
        XCTAssertEqual(points.map(\.x), [0, 1, 2, 10, 11])
        for (point, fit) in zip(points, [1.125, 1, 1, 35.0 / 3, 12]) {
            XCTAssertEqual(point.y, fit, accuracy: 1e-12)
        }
        let box = try XCTUnwrap(graphs.compactMap(\.boxplots).first?.first)
        let residuals = try XCTUnwrap(box.panels.first?.groups.first?.observations)
        XCTAssertEqual(residuals.count, 4)
        XCTAssertEqual(residuals[2], -100.0 / 6, accuracy: 1e-12)
        let bars = try XCTUnwrap(graphs.compactMap(\.bars).first)
        XCTAssertEqual(bars.categories, ["Group", "Unused"])
        XCTAssertEqual(bars.values, [[100, 0]])
        let error = try XCTUnwrap(report.minitabTables?.first { $0.headers.contains("% MSE") })
        XCTAssertEqual(error.rows.first?[1], .number(1))
        let largest = try XCTUnwrap(error.rows.last)
        XCTAssertEqual(largest[0], .number(40))
        XCTAssertEqual(largest[1], .number(2))
        let largestMSE = 1.125 * 1.125 + 25.0 / 9
        XCTAssertEqual(try XCTUnwrap(largest[2].number), 100 * largestMSE / (largestMSE + 2), accuracy: 1e-12)
        let project = SigmaProject(workbook: result.workbook, runs: result.reports)
        XCTAssertTrue(MinitabProjectWriting.graphSummaryWarning(for: project)?.contains("RRFOREST") == true)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: url) }
        try MinitabProjectWriting.encode(project).write(to: url)
        let reopened = try WorkbookReading.openProject(url)
        XCTAssertEqual(reopened.runs.first?.minitabGraphs, graphs)
        XCTAssertTrue(reopened.runs.first?.minitabTables?.contains(error) == true)
        let command = try XCTUnwrap(reopened.runs.first?.minitabGraphCommand)
        XCTAssertFalse(command.members.keys.contains { $0.contains("/figures/") || $0.contains("/graphs/") })
        let group = try XCTUnwrap(command.members.first { $0.key.hasSuffix("/group.json") }?.value)
        let text = String(decoding: group, as: UTF8.self)
        XCTAssertTrue(text.contains(#""Range":{"Min":"#))
        XCTAssertTrue(text.contains(#""Type":"barchart""#))
        XCTAssertFalse(text.contains(#""ClassId":157,"#))
        try MinitabProjectWriting.encode(reopened).write(to: url)
        XCTAssertEqual(try WorkbookReading.openProject(url).runs.first?.minitabGraphs, graphs)
    }

    func testRRFORESTUsesTrainingMissingFractionForBootstrapSplitPenalty() throws {
        let training = ["0,,0", "0,0,1", "0,,0", "0,0,0", "0,,0",
                        "10,1,1", "0,,0", "0,0,0", "0,0,0", "10,1,1"]
        let rows = ["Response,Sparse,Complete,Role"] + training.map { $0 + ",Training" } +
            Array(repeating: "0,0,0,Test", count: 8)
        let workbook = try DelimitedWorkbook.read(Data(rows.joined(separator: "\n").utf8), name: "Forest penalty")

        // The first bootstrap draws [9, 3, 1, 5, 3], none of the four training rows with missing values.
        for (penalty, predictor) in [(0, 0), (1, 0), (2, 1)] {
            let fitted = try SessionCommands.execute("""
                RRFOREST;
                  RESPONSE C1;
                  CONTINUOUS C2 C3;
                  TEST C4 'Test';
                  BRANDOMIZE 12345;
                  NTREE 3 5;
                  NPRED 0;
                  NOSPLIT 5;
                  MPENALTY \(penalty);
                  SRRTREE 1.
                """, workbook: workbook, sheetID: workbook.sheets[0].id)
            XCTAssertNil(fitted.issue)
            let report = try XCTUnwrap(fitted.reports.first)
            let tree = try XCTUnwrap(report.storedRandomForestRegression?.trees.first)
            XCTAssertEqual(tree.splitPredictors, [predictor], "MPENALTY \(penalty)")
            let method = try XCTUnwrap(report.minitabTables?.first { $0.title == "Метод" })
            XCTAssertEqual(method.rows.first { $0.first == .text("Штраф за пропуски") }?.last,
                           penalty > 0 ? .number(Double(penalty)) : nil)
        }
    }

    func testRRFORESTCategoryPenaltyChangesTheSplitterAndAppearsInMethod() throws {
        let training = ["0,A,0", "0,B,1", "0,C,0", "0,D,0", "0,A,0",
                        "10,E,1", "0,B,0", "0,C,0", "0,D,0", "10,E,1"]
        let rows = ["Response,Category,Numeric"] + training
        let workbook = try DelimitedWorkbook.read(Data(rows.joined(separator: "\n").utf8), name: "Forest category penalty")

        // First bootstrap [9, 3, 1, 5, 3]. Five declared categories, three observed in this node.
        for (penalty, predictor) in [(0, 0), (1, 0), (2, 1)] {
            let fitted = try SessionCommands.execute("""
                RRFOREST;
                  RESPONSE C1;
                  CATEGORICAL C2;
                  CONTINUOUS C3;
                  BRANDOMIZE 12345;
                  NTREE 3 5;
                  NPRED 0;
                  NOSPLIT 5;
                  CPENALTY \(penalty);
                  SRRTREE 1.
                """, workbook: workbook, sheetID: workbook.sheets[0].id)
            XCTAssertNil(fitted.issue)
            let report = try XCTUnwrap(fitted.reports.first)
            let tree = try XCTUnwrap(report.storedRandomForestRegression?.trees.first)
            XCTAssertEqual(tree.splitPredictors, [predictor], "CPENALTY \(penalty)")
            let method = try XCTUnwrap(report.minitabTables?.first { $0.title == "Метод" })
            XCTAssertEqual(method.rows.first { $0.first == .text("Штраф за число категорий") }?.last,
                           penalty > 0 ? .number(Double(penalty)) : nil)
        }
    }

    func testRRFORESTReusesTrainingMedianAndModeForStoredPrediction() throws {
        let training = (0..<6).map { _ in "2,0,Left,Training" } +
            (0..<4).map { _ in "8,10,Right,Training" } + ["2,,,Training"]
        let holdout = ["2,,,Test"] + Array(repeating: "8,10,Right,Test", count: 5)
        let header = ["Response,Numeric,Category,Role"]
        let workbook = try DelimitedWorkbook.read(
            Data((header + training + holdout).joined(separator: "\n").utf8), name: "Forest missing predictors")
        let id = try XCTUnwrap(workbook.sheets.first?.id)

        for (predictor, replacement, distinct) in
            [("CONTINUOUS C2", "0", "10"), ("CATEGORICAL C3", "'Left'", "'Right'")] {
            let fitted = try SessionCommands.execute("""
                RRFOREST;
                  RESPONSE C1;
                  \(predictor);
                  TEST C4 'Test';
                  BRANDOMIZE 12345;
                  NTREE 17;
                  SFIT C5;
                  SRRTREE.
                """, workbook: workbook, sheetID: id)
            XCTAssertNil(fitted.issue)
            let fits = try XCTUnwrap(fitted.worksheet.columns.first { $0.id == "C5" })
            XCTAssertEqual(try XCTUnwrap(fits.values[training.count].number), 2, accuracy: 1e-12)

            let project = SigmaProject(workbook: fitted.workbook, runs: fitted.reports)
            let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
            defer { try? FileManager.default.removeItem(at: url) }
            try MinitabProjectWriting.encode(project).write(to: url)
            for reopened in [try SigmaProject.decode(project.encode()), try WorkbookReading.openProject(url)] {
                let sheet = try XCTUnwrap(reopened.workbook.sheets.first)
                let prediction = try SessionCommands.execute("""
                    RRPREDICT 1;
                      KPREDICTORS *;
                      KPREDICTORS \(replacement);
                      KPREDICTORS \(distinct).
                    """, workbook: reopened.workbook, sheetID: sheet.id, availableModels: reopened.runs)
                XCTAssertNil(prediction.issue)
                let rows = try XCTUnwrap(prediction.reports.first?.minitabTables?.first?.rows)
                XCTAssertEqual(rows.count, 3)
                let values = rows.compactMap { $0.last?.number }
                XCTAssertEqual(values.count, 3)
                if values.count == 3 {
                    XCTAssertEqual(values[0], values[1], accuracy: 1e-12)
                    XCTAssertNotEqual(values[0], values[2])
                }
            }
        }
    }

    func testRRFORESTGrowsCategoricalSplitsAndScoresAHoldout() throws {
        let rows = (0..<24).map { i in "\(i.isMultiple(of: 2) ? "2,Left" : "8,Right"),\(i < 20 ? "Training" : "Test")" }
        let book = try DelimitedWorkbook.read(Data((["Response,Group,Role"] + rows).joined(separator: "\n").utf8),
                                               name: "Forest holdout")
        let result = try SessionCommands.execute("""
            RRFOREST;
              RESPONSE C1;
              CATEGORICAL C2;
              TEST C3 'Test';
              SSAMPLE C4;
              BRANDOMIZE 12345;
              NTREE 3;
              SRRTREE.
            RRPREDICT 1;
              KPREDICTORS 'Left';
              KPREDICTORS 'Right'.
            """, workbook: book, sheetID: book.sheets[0].id)
        XCTAssertNil(result.issue)
        let report = try XCTUnwrap(result.reports.first)
        let model = try XCTUnwrap(report.storedRandomForestRegression)
        XCTAssertEqual(model.trees.map(\.nodeCount), [3, 3, 3])
        let scatter = try XCTUnwrap(report.minitabGraphs?.compactMap(\.xy).first { $0.equalityLine == true })
        XCTAssertEqual(scatter.series.map(\.label), ["Out-of-bag", "Тестовая выборка"])
        XCTAssertEqual(scatter.series.last?.points.map(\.y), [2, 8, 2, 8])
        let summary = try XCTUnwrap(report.minitabTables?.first { $0.title == "Сводка модели" })
        let mse = try XCTUnwrap(summary.rows.first { $0[0] == .text("Средний квадрат ошибки (MSE)") })
        XCTAssertEqual(mse, [.text("Средний квадрат ошибки (MSE)"), .number(0), .number(0)])
        XCTAssertEqual(result.reports.last?.minitabTables?.first?.rows, [[.text("Left"), .number(2)], [.text("Right"), .number(8)]])
        let split = try XCTUnwrap(result.worksheet.columns.first { $0.id == "C4" })
        XCTAssertEqual(Array(split.values.suffix(4)), Array(repeating: .text("Test"), count: 4))
    }

}
