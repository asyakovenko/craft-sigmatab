import XCTest
@testable import SigmaCore

final class RandomForestClassificationTests: XCTestCase {
    func testImportedForestROCAndLiftKeepRepeatedCoordinates() throws {
        guard let path = ProcessInfo.processInfo.environment["MINITAB_MARS_PROJECT"] else {
            throw XCTSkip("Set MINITAB_MARS_PROJECT to InjectionProcessMultipleResponses.MPX")
        }
        let project = try WorkbookReading.openProject(URL(fileURLWithPath: path))
        let plots = project.runs.compactMap(\.minitabGraphCommand).flatMap {
            $0.rebuildPreview(source: project.workbook.sheets.first, treeBudget: .init()).graphs
        }.filter { $0.title.hasPrefix("Fill State =") }.compactMap(\.xy)
        XCTAssertEqual(plots.count, 9)
        XCTAssertTrue(plots.allSatisfy { $0.isValid && $0.connected && $0.series.count == 1 })
        XCTAssertEqual(plots.flatMap { $0.series.map { $0.points.count } }, [201, 201, 201, 202, 202, 202, 202, 202, 202])
        XCTAssertTrue(plots.prefix(6).allSatisfy { $0.equalityLine == true && $0.referenceY == nil })
        XCTAssertTrue(plots.suffix(3).allSatisfy { $0.equalityLine != true && $0.referenceY == 1 })
        var roc = try XCTUnwrap(plots.first)
        let points = try XCTUnwrap(roc.series.first?.points)
        XCTAssertEqual(points.prefix(2).map(\.x), [0, 0])
        XCTAssertEqual(points.dropFirst().first?.y, 0.035175879396984924)
        roc.equalityLine = nil
        XCTAssertFalse(roc.isValid)
    }

    func testImportedCARTClassificationPreservesTrainingAndTestCurves() throws {
        guard let path = ProcessInfo.processInfo.environment["MINITAB_CART_CLASSIFICATION_PROJECT"] else {
            throw XCTSkip("Set MINITAB_CART_CLASSIFICATION_PROJECT to HeartDiseaseBinary-ModelOps.MPX")
        }
        let project = try WorkbookReading.openProject(URL(fileURLWithPath: path))
        let plots = project.runs.compactMap(\.minitabGraphCommand).flatMap {
            $0.rebuildPreview(source: project.workbook.sheets.first, treeBudget: .init()).graphs
        }.compactMap(\.xy)
        XCTAssertEqual(plots.count, 4)
        let cost = try XCTUnwrap(plots.first)
        XCTAssertEqual(cost.referenceX, 4)
        XCTAssertEqual(cost.series.first?.points.first?.x, 2)
        XCTAssertEqual(cost.series.first?.points.last?.x, 21)
        XCTAssertEqual(plots.dropFirst().map { $0.series.map { $0.points.count } }, [[5, 36], [5, 36], [6, 37]])
        XCTAssertTrue(plots.dropFirst().allSatisfy { $0.series.map(\.label) == ["Training", "Test"] })
        XCTAssertEqual(plots.filter { $0.equalityLine == true }.count, 2)
        XCTAssertEqual(plots.last?.referenceY, 1)
    }

    func testPredictsFromOfficialInjectionProcessClassificationForest() throws {
        guard let path = ProcessInfo.processInfo.environment["MINITAB_MARS_PROJECT"] else {
            throw XCTSkip("Set MINITAB_MARS_PROJECT to InjectionProcessMultipleResponses.MPX")
        }
        let imported = try WorkbookReading.openProject(URL(fileURLWithPath: path))
        let project = try SigmaProject.decode(imported.encode())
        let sheet = try XCTUnwrap(project.workbook.sheets.first)
        let forest = try XCTUnwrap(project.runs.first { $0.randomForestClassificationObjectID == 1 })
        XCTAssertEqual(forest.randomForestClassificationPredictionInputs.map(\.name),
                       ["Injection Pressure", "Cooling Temperature", "Back Pressure", "Hold Pressure",
                        "Plastic Temperature", "Plastic Flow Rate"])

        XCTAssertEqual(forest.storedRandomForestClassification?.trainingMissing, Array(repeating: false, count: 6))

        let command = """
        RCPREDICT 1;
        KPREDICTORS 121.6 40.7931 0.40093 36.7306 383.297 47.1139;
        KPREDICTORS 112.5 35 0.6 35 400 30;
        KPREDICTORS * 40.7931 0.40093 36.7306 383.297 47.1139.
        """
        let prediction = try SessionCommands.execute(command, workbook: project.workbook, sheetID: sheet.id,
                                                      availableModels: project.runs)
        XCTAssertNil(prediction.issue)
        let table = try XCTUnwrap(prediction.reports.first?.minitabTables?.first)
        XCTAssertEqual(Array(table.headers.suffix(3)), ["P(Nominal)", "P(Overfill)", "P(Underfill)"])
        let published = [0.6870923038154555, 0.2367014906549244, 0.07620620552962008]
        let onSplit = [0.18762622022272338, 0.6165155070672, 0.1958582727100766]
        XCTAssertEqual(table.rows.map { $0.dropLast(3).last }, [.text("Nominal"), .text("Overfill"), .text("Nominal")])
        for (row, expected) in zip(table.rows, [published, onSplit, published]) {
            let probabilities = row.suffix(3).compactMap(\.number)
            XCTAssertEqual(probabilities.count, expected.count)
            for (actual, reference) in zip(probabilities, expected) {
                XCTAssertEqual(actual, reference, accuracy: 1e-12)
            }
        }

        let stored = try SessionCommands.execute("""
            RCPREDICT 1;
            CPREDICTORS C3 C5 C16 C15 C19 C20;
            SPCLASS C25;
            SEPROB C26-C28.
            """, workbook: project.workbook, sheetID: sheet.id, availableModels: project.runs)
        XCTAssertNil(stored.issue)
        let output = stored.worksheet.columns.suffix(4)
        XCTAssertEqual(output.map(\.id), ["C25", "C26", "C27", "C28"])
        XCTAssertTrue(output.allSatisfy { $0.values.filter { $0 != .missing }.count == 1_408 })
    }

    func testLargeClassificationForestKeepsWeightedVotesInBothProjectFormats() throws {
        let levels: [Cell] = [.text("A"), .text("B")]
        let input = CARTRegression.PredictionInput(name: "X", kind: .text, categorical: true, levels: Set(levels))
        let tree = try CARTRegression.StoredBoostingTree.fromMinitabForest(
            .init(tree_index: 1, node_number: 3, predictors: [0, -1, -1], predictor_types: [1, 0, 0],
                  value_indices: [0, 0, 1], left_children: [1, -1, -1], right_children: [2, -1, -1],
                  split_values: [], split_levels: [[1, 0, 1]], classification_terminal_node_targets: [1, 2],
                  classification_terminal_node_weights: [1.25, 3.5], default_direction_is_left: false,
                  compare_split_values_as_floats: false), levels: [levels], scoringOrder: [0]
        )
        let model = RandomForestClassification.Model(objectID: 1, inputs: [input],
            classes: [.number(0), .number(1)], kind: .numeric, event: 1,
            trees: Array(repeating: tree, count: 1_600), predictorReplacements: [.text("B")], trainingMissing: [true])
        let workbook = try DelimitedWorkbook.read(Data("X\nA\nB\n".utf8), name: "Classification forest")
        let sheet = try XCTUnwrap(workbook.sheets.first)
        var report = AnalysisRun(title: RandomForestClassification.title, worksheet: sheet.name, worksheetID: sheet.id,
                                 worksheetRevision: sheet.dataRevision, inputs: ["X"], parameters: [], metrics: [])
        report.storedRandomForestClassification = model
        let project = SigmaProject(workbook: workbook, runs: [report])
        let legacy = try JSONEncoder().encode(project)
        let packed = try project.encode()
        XCTAssertLessThan(packed.count, legacy.count / 3)
        XCTAssertEqual(try SigmaProject.decode(legacy), project)
        XCTAssertEqual(try SigmaProject.decode(packed), project)

        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: file) }
        try MinitabProjectWriting.encode(project).write(to: file)
        let reopened = try WorkbookReading.openProject(file)
        let extracted = try XCTUnwrap(reopened.runs.first { $0.randomForestClassificationObjectID == 1 })
        XCTAssertGreaterThan(extracted.minitabGraphCommand?.packedTreeBytes ?? 0, 0)
        XCTAssertEqual(extracted.storedRandomForestClassification, model)
        let restored = try XCTUnwrap(extracted.storedRandomForestClassification)
        let scenarios = [levels + [.missing]]
        let expected = try model.score(scenarios, cancellation: {})
        let predictions = try restored.score(scenarios, cancellation: {})
        XCTAssertEqual(predictions.map(\.index), [1, 0, 0])
        XCTAssertEqual(predictions.map(\.probabilities), expected.map(\.probabilities))
    }

    func testImportedForestCategoryTableRoutesMissingAndReturnsLeafWeight() throws {
        let source = MinitabForestClassification.Tree(tree_index: 1, node_number: 3,
            predictors: [0, -1, -1], predictor_types: [1, 0, 0], value_indices: [0, 0, 1],
            left_children: [1, -1, -1], right_children: [2, -1, -1], split_values: [],
            split_levels: [[1, 0, 1]], classification_terminal_node_targets: [1, 2],
            classification_terminal_node_weights: [1.25, 3.5], default_direction_is_left: false,
            compare_split_values_as_floats: false)
        let levels: [Cell] = [.text("A"), .text("B")]
        let tree = try CARTRegression.StoredBoostingTree.fromMinitabForest(source, levels: [levels], scoringOrder: [0])
        let votes = (0..<3).map { tree.classificationVote([[.missing] + levels], row: $0) }
        XCTAssertEqual(votes.map(\.index), [0, 1, 0])
        XCTAssertEqual(votes.map(\.weight), [1.25, 3.5, 1.25])
    }

    func testNodeSizeCountsDistinctRowsAndExemptsRoot() throws {
        let data = Data("Response,X\n0,0\n1,1\n0,2\n1,3\n1,4\n0,5\n".utf8)
        let book = try DelimitedWorkbook.read(data, name: "Distinct rows per node")
        let sheet = try XCTUnwrap(book.sheets.first)
        for (minimum, expectedNodes) in [(2, 5), (3, 3), (7, 3)] {
            let result = try SessionCommands.execute("""
                RCFOREST;
                  RESPONSE C1;
                  CONTINUOUS C2;
                  NTREE 3;
                  NOSPLIT \(minimum);
                  BRANDOMIZE 1950096750;
                  NODEFAULT;
                  SCTREE.
                """, workbook: book, sheetID: sheet.id)
            XCTAssertNil(result.issue)
            let forest = try XCTUnwrap(result.reports.first?.storedRandomForestClassification)
            // After desktop initialization the seed is 12345; MtbCore draws rows 2, 4 and 5 twice each.
            XCTAssertEqual(forest.trees.first?.nodeCount, expectedNodes, "NOSPLIT \(minimum)")
        }
    }

    func testEqualGiniKeepsFirstEvaluatedPredictor() throws {
        let data = Data("Response,FirstColumn,SecondColumn\n0,1,1\n0,2,2\n1,3,3\n1,4,4\n".utf8)
        let book = try DelimitedWorkbook.read(data, name: "Equal Gini")
        let columns = try XCTUnwrap(book.sheets.first).columns
        let predictors = columns.dropFirst().map { CARTRegression.Predictor(column: $0, categorical: false) }
        let tree = try CARTRegression.fitForestClassifier([0, 0, 1, 1], weights: [1, 1, 1, 1],
            values: predictors.map(\.column.values), predictors: predictors, training: [0, 1, 2, 3], levels: [[], []],
            classCount: 2, options: .init(validation: .none, minimumParent: 2, minimumLeaf: 1, surrogateCount: 0),
            selectPredictors: { [1, 0] }, cancellation: {})
        XCTAssertEqual(tree.splitPredictors, [1])
    }

    func testForestAcceptsEligibleNumericAndCategoricalCutsWithZeroGiniGain() throws {
        let response = [0, 1, 0, 1]
        let continuous = [10.0, 10, 20, 20].map(Cell.number)
        let categorical = ["A", "A", "B", "B"].map(Cell.text)
        let wide = [1.0, 1, 2, 2].map(Cell.number)
        let inputs: [(Column.Kind, [Cell], [Cell], [Double])] = [
            (.numeric, continuous, [], [1, 1, 1, 1]),
            (.text, categorical, [.text("A"), .text("B")], [1, 1, 1, 1]),
            (.numeric, wide, (1...11).map { .number(Double($0)) }, [0.999999, 1.000001, 50_000_000, 50_000_000]),
        ]
        for (kind, values, levels, weights) in inputs {
            let column = Column(id: "C1", name: "Predictor", kind: kind, values: values)
            let tree = try CARTRegression.fitForestClassifier(response, weights: weights, values: [values],
                predictors: [.init(column: column, categorical: !levels.isEmpty)], training: Array(values.indices),
                levels: [levels], classCount: 2,
                options: .init(validation: .none, minimumParent: 2, minimumLeaf: 1, maximumLeaves: 2, surrogateCount: 0),
                selectPredictors: nil, cancellation: {})
            XCTAssertEqual(tree.nodeCount, 3, "\(kind)")
            let output = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(tree)) as? [String: Any])
            let nodes = try XCTUnwrap(output["nodes"] as? [[String: Any]])
            let split = nodes.first?["split"] as? [String: Any]
            XCTAssertEqual(split?["improvement"] as? Double, 0, "\(kind)")
        }
    }

    func testNumericCutRoutesUnseenValuesAboveLowerTrainingValueRight() throws {
        let data = Data("Response,X\n0,10\n1,20\n".utf8)
        let book = try DelimitedWorkbook.read(data, name: "Numeric forest cut")
        let sheet = try XCTUnwrap(book.sheets.first)
        let predictor = CARTRegression.Predictor(column: sheet.columns[1], categorical: false)
        let tree = try CARTRegression.fitForestClassifier([0, 1], weights: [1, 1],
            values: [predictor.column.values], predictors: [predictor], training: [0, 1], levels: [[]],
            classCount: 2, options: .init(validation: .none, minimumParent: 2, minimumLeaf: 1, surrogateCount: 0),
            selectPredictors: nil, cancellation: {})
        let probes = [[5.0, 10, 10.01, 15, 20].map(Cell.number)]
        XCTAssertEqual(probes[0].indices.map { tree.score(probes, row: $0) }, [0, 0, 1, 1, 1])
    }

    func testNumericGiniDistinguishesNearTiesAndKeepsNativeOrderForEqualValues() throws {
        let cases: [([Double], [Int], [Double], Int, Double)] = [
            ([10, 20, 30], [1, 0, 1], [1, 1, 1], 3, 1),
            ([10, 20, 30], [1, 0, 1], [1, 1, 1 + 1e-14], 3, 0),
            ([20, 10, 20, 10], [0, 0, 1, 1], [1, 1, 4, 1], 1, 1),
        ]
        for (numbers, labels, weights, nodeCount, firstPrediction) in cases {
            let values = numbers.map(Cell.number)
            let column = Column(id: "C1", name: "X", kind: .numeric, values: values)
            let predictor = CARTRegression.Predictor(column: column, categorical: false)
            let tree = try CARTRegression.fitForestClassifier(labels, weights: weights, values: [values],
                predictors: [predictor], training: Array(numbers.indices), levels: [[]], classCount: 2,
                options: .init(validation: .none, minimumParent: 2, minimumLeaf: 1, maximumLeaves: 2, surrogateCount: 0),
                selectPredictors: nil, cancellation: {})
            XCTAssertEqual(tree.nodeCount, nodeCount, "\(numbers), \(weights)")
            XCTAssertEqual(tree.score([values], row: 0), firstPrediction, "\(numbers), \(weights)")
        }
    }

    func testCategoricalForestKeepsFirstCodedPartitionAtAnExactGiniTie() throws {
        let categories = ["A", "A", "A", "A", "B", "B", "C", "C", "C", "D", "E"].map(Cell.text)
        let response = [0, 0, 1, 1, 1, 1, 0, 1, 1, 0, 0]
        let predictor = CARTRegression.Predictor(column: .init(id: "C1", name: "Group", kind: .text,
                                                               values: categories), categorical: true)
        let tree = try CARTRegression.fitForestClassifier(response, weights: Array(repeating: 1, count: response.count),
            values: [categories], predictors: [predictor], training: Array(response.indices.dropLast()),
            levels: [["A", "B", "C", "D", "E"].map(Cell.text)], classCount: 2,
            options: .init(validation: .none, minimumParent: 2, minimumLeaf: 1, maximumLeaves: 2, surrogateCount: 0),
            selectPredictors: nil, cancellation: {})
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(tree)) as? [String: Any])
        let nodes = try XCTUnwrap(object["nodes"] as? [[String: Any]])
        // Minitab isolates B at the tie with D and sends E, which is absent from this node, to the low-value branch.
        XCTAssertEqual(nodes.compactMap { $0["count"] as? Int }, [10, 8, 2])
        let split = try XCTUnwrap(nodes.first?["split"] as? [String: Any])
        let rule = try XCTUnwrap(split["rule"] as? [String: Any])
        let category = try XCTUnwrap(rule["category"] as? [String: Any])
        let left = try XCTUnwrap(category["_1"])
        let cells = try JSONDecoder().decode(Set<Cell>.self, from: JSONSerialization.data(withJSONObject: left))
        XCTAssertEqual(cells, Set(["A", "C", "D", "E"].map(Cell.text)))
    }

    func testCategoricalForestLeavesPureWeightedNodesTerminal() throws {
        let values = [Cell.text("A"), .text("B")]
        let column = Column(id: "C1", name: "Group", kind: .text, values: values)
        let tree = try CARTRegression.fitForestClassifier([0, 0], weights: [0.7645708662128131, 0.573025940277384],
            values: [values], predictors: [.init(column: column, categorical: true)], training: [0, 1], levels: [values],
            classCount: 2, options: .init(validation: .none, minimumParent: 2, minimumLeaf: 1, surrogateCount: 0),
            selectPredictors: nil, cancellation: {})
        XCTAssertEqual(tree.nodeCount, 1)
    }

    func testWideBinaryForestHonorsNativeWeightLimitsAndRoutesAbsentLevels() throws {
        let values = (1...11).map { Cell.number(Double($0)) }
        let response = values.indices.map { $0 < 6 ? 1 : 0 }
        let column = Column(id: "C1", name: "Level", kind: .numeric, values: values)
        let options = CARTRegression.Options(validation: .none, minimumParent: 2, minimumLeaf: 1, maximumLeaves: 2,
                                             surrogateCount: 0)
        let predictor = CARTRegression.Predictor(column: column, categorical: true)
        let light = try CARTRegression.fitForestClassifier(response, weights: Array(repeating: 1, count: 11),
            values: [values], predictors: [predictor], training: Array(values.indices), levels: [values],
            classCount: 2, options: options, selectPredictors: nil, cancellation: {})
        XCTAssertEqual(light.nodeCount, 1)

        let weights = values.indices.map { $0 < 6 ? 2.0 : 3.0 }
        let supported = try CARTRegression.fitForestClassifier(response, weights: weights,
            values: [values], predictors: [predictor], training: Array(values.indices.dropFirst()), levels: [values],
            classCount: 2, options: options, selectPredictors: nil, cancellation: {})
        XCTAssertEqual(supported.nodeCount, 3)
        XCTAssertEqual(values.indices.map { supported.score([values], row: $0) }, response.map(Double.init))
    }

    func testWideMulticlassForestKeepsNativePartitionAndSignedGain() throws {
        let values = (1...11).map { Cell.number(Double($0)) }
        let column = Column(id: "C1", name: "Level", kind: .numeric, values: values)
        let tree = try CARTRegression.fitForestClassifier(values.indices.map { $0 % 3 },
            weights: Array(repeating: 2, count: values.count), values: [values],
            predictors: [.init(column: column, categorical: true)], training: Array(values.indices), levels: [values],
            classCount: 3, options: .init(validation: .none, minimumParent: 2, minimumLeaf: 1, maximumLeaves: 2,
                                         surrogateCount: 0), selectPredictors: nil, cancellation: {})
        let encoded = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(tree)) as? [String: Any])
        let nodes = try XCTUnwrap(encoded["nodes"] as? [[String: Any]])
        let split = try XCTUnwrap(nodes.first?["split"] as? [String: Any])
        let gain = try XCTUnwrap(split["improvement"] as? Double)
        XCTAssertEqual(gain.bitPattern, (-2.4069264069264076).bitPattern)
        XCTAssertEqual(nodes.compactMap { $0["count"] as? Int }, [11, 4, 7])
    }

    func testClassificationForestExpandsNodesInCreationOrder() throws {
        let labels = [[1, 0, 0, 0], [0, 1, 0, 1], [1, 0, 0, 0], [1, 1, 1, 1]]
        let rows = labels.enumerated().flatMap { group, values in
            values.map { "\($0),\(group / 2),\(group % 2)" }
        }
        let data = Data((["Response,Root,Child"] + rows).joined(separator: "\n").utf8)
        let book = try DelimitedWorkbook.read(data, name: "Node order")
        let columns = try XCTUnwrap(book.sheets.first).columns
        let predictors = columns.dropFirst().map { CARTRegression.Predictor(column: $0, categorical: false) }
        let response = columns[0].values.compactMap { $0.number.map(Int.init) }
        var first = true
        let tree = try CARTRegression.fitForestClassifier(response, weights: Array(repeating: 1, count: rows.count),
            values: predictors.map(\.column.values), predictors: predictors, training: Array(rows.indices), levels: [[], []],
            classCount: 2, options: .init(validation: .none, minimumParent: 2, minimumLeaf: 1, surrogateCount: 0),
            selectPredictors: { defer { first = false }; return first ? [0] : [1] }, cancellation: {})
        let treeData = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(tree)) as? [String: Any])
        let nodes = try XCTUnwrap(treeData["nodes"] as? [[String: Any]])
        let children = nodes.dropFirst().prefix(2).compactMap { ($0["split"] as? [String: Any])?["left"] as? Int }
        // Both child cuts pass the native class boundary check. The right gain is 2.25, the left gain is 0.25.
        XCTAssertEqual(children, [3, 5])
    }

    func testBootstrapUsesNativePredictorAttemptsWithReplacement() throws {
        let rows = (0..<6).map { "\($0 % 2),1,1,\($0 % 2),1" }
        let data = Data((["Response,Constant1,Constant2,Signal,Constant3"] + rows).joined(separator: "\n").utf8)
        let book = try DelimitedWorkbook.read(data, name: "Candidate attempts")
        let sheet = try XCTUnwrap(book.sheets.first)
        let result = try SessionCommands.execute("""
            RCFOREST;
              RESPONSE C1;
              CONTINUOUS C2-C5;
              NTREE 3 5;
              NPRED 75;
              BRANDOMIZE 1950096750;
              NODEFAULT;
              SCTREE.
            """, workbook: book, sheetID: sheet.id)
        XCTAssertNil(result.issue)
        let forest = try XCTUnwrap(result.reports.first?.storedRandomForestClassification)
        // Desktop initialization yields seed 12345. The first bootstrap then leaves state 1030674825.
        // The next attempts select C5, C3, C3.
        XCTAssertEqual(forest.trees.first?.splitPredictors, [])
    }

    func testFullSizeBootstrapMatchesNativeFinalTree() throws {
        var random = RandomForestRegression.Randomizer(seed: 12_345)
        var outsideCounts = Array(repeating: 0, count: 6)
        let expected = [[0, 0, 2, 0, 2, 2], [0, 0, 2, 0, 0, 4], [2, 1, 0, 3, 0, 0]]
        for step in expected.indices {
            let sample = try RandomForestClassification.automaticBootstrap(size: 6, previousTrees: step, isLast: step == 2,
                outsideCounts: outsideCounts, random: &random, cancellation: {})
            XCTAssertEqual(sample, expected[step])
            for row in sample.indices where sample[row] == 0 { outsideCounts[row] += 1 }
        }
        XCTAssertEqual(outsideCounts, [2, 2, 1, 2, 2, 1])
        XCTAssertEqual(random.seed, 875_829_980)
    }

    func testBinaryProbabilitiesCountOneVotePerTree() throws {
        let data = Data("Response,Constant\n0,1\n1,1\n0,1\n1,1\n0,1\n1,1\n".utf8)
        let book = try DelimitedWorkbook.read(data, name: "Votes")
        let sheet = try XCTUnwrap(book.sheets.first)
        let result = try SessionCommands.execute("""
            RCFOREST;
              RESPONSE C1;
              EVENT 1;
              CONTINUOUS C2;
              NTREE 3 5;
              NOSPLIT 6;
              BRANDOMIZE 12345;
              NODEFAULT;
              TMETHOD;
              TCONFUSION;
              SCTREE;
              SEPROB C3 C4;
              SPCLASS C5;
              SODDS C6.
            """, workbook: book, sheetID: sheet.id)
        XCTAssertNil(result.issue)
        let columns = result.worksheet.columns
        guard columns.count == 6 else { return XCTFail("Missing stored classifications") }
        // The desktop initializer and automatic sampler produce terminal votes [1, 0, 0] for this fixture.
        let forest = try XCTUnwrap(result.reports.first?.storedRandomForestClassification)
        XCTAssertEqual(forest.trees.map { $0.score([[.number(1)]], row: 0) }, [1, 0, 0])
        XCTAssertEqual(columns[2].values, Array(repeating: .number(1.0 / 3), count: 6))
        XCTAssertEqual(columns[3].values, Array(repeating: .number(2.0 / 3), count: 6))
        XCTAssertEqual(columns[4].values, Array(repeating: .number(0), count: 6))
        for cell in columns[5].values { XCTAssertEqual(try XCTUnwrap(cell.number), 0.5, accuracy: 1e-12) }
        XCTAssertNoThrow(try MinitabProjectWriting.encode(.init(workbook: result.workbook, runs: result.reports)))
    }

    func testMissingPredictorsUseTrainingMedianAndModeAfterReopeningMPX() throws {
        let numericRows = Array(repeating: "0,10", count: 9) + Array(repeating: "1,20", count: 9)
        let categoryRows = Array(repeating: "0,A", count: 7) + Array(repeating: "1,B", count: 6)
            + Array(repeating: "1,C", count: 6)
        let cases: [(String, [String], Cell, Int)] = [
            ("CONTINUOUS", numericRows, .number(15), 1),
            ("CATEGORICAL", categoryRows, .text("A"), 0),
        ]
        for (kind, rows, replacement, predictedClass) in cases {
            let data = Data((["Response,X"] + rows).joined(separator: "\n").utf8)
            let book = try DelimitedWorkbook.read(data, name: "Missing forest predictor")
            let sheet = try XCTUnwrap(book.sheets.first)
            let fitted = try SessionCommands.execute("""
                RCFOREST;
                  RESPONSE C1;
                  \(kind) C2;
                  NTREE 9;
                  BRANDOMIZE 12345;
                  SCTREE.
                """, workbook: book, sheetID: sheet.id)
            XCTAssertNil(fitted.issue)
            let project = SigmaProject(workbook: fitted.workbook, runs: fitted.reports)
            let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
            defer { try? FileManager.default.removeItem(at: url) }
            try MinitabProjectWriting.encode(project).write(to: url)
            let reopened = try WorkbookReading.openProject(url)
            for version in [project, reopened] {
                let model = try XCTUnwrap(version.runs.first?.storedRandomForestClassification)
                let forecasts = try model.score([[.missing, replacement]], cancellation: {})
                XCTAssertEqual(forecasts[1].index, predictedClass)
                XCTAssertEqual(forecasts[0].probabilities, forecasts[1].probabilities, kind)
            }
        }
    }

    func testForestFitsMissingPredictorsAsTrainingMedianAndMode() throws {
        let numericRows = Array(repeating: "0,10", count: 9) + Array(repeating: "1,20", count: 9)
        let categoryRows = Array(repeating: "0,A", count: 7) + Array(repeating: "1,B", count: 6)
            + Array(repeating: "1,C", count: 6)
        for (kind, rows, replacement) in [("CONTINUOUS", numericRows, "15"), ("CATEGORICAL", categoryRows, "A")] {
            let forests = try ["", replacement].map { value in
                let added = Array(repeating: "1,\(value)", count: 7)
                let data = Data((["Response,X"] + added + rows).joined(separator: "\n").utf8)
                let book = try DelimitedWorkbook.read(data, name: "Missing training values")
                let sheet = try XCTUnwrap(book.sheets.first)
                XCTAssertEqual(sheet.columns[1].values.filter { $0 == .missing }.count, value.isEmpty ? 7 : 0)
                let result = try SessionCommands.execute("""
                    RCFOREST;
                      RESPONSE C1;
                      \(kind) C2;
                      NTREE 9;
                      BRANDOMIZE 12345;
                      NODEFAULT;
                      SCTREE.
                    """, workbook: book, sheetID: sheet.id)
                XCTAssertNil(result.issue)
                return try XCTUnwrap(result.reports.first?.storedRandomForestClassification).trees
            }
            XCTAssertEqual(forests[0].count, 9)
            XCTAssertTrue(forests[0] == forests[1], kind)
        }
    }

    func testForestMissingPenaltyUsesFractionBeforeImputing() throws {
        let rows = Array(repeating: "0,0,0", count: 12) + Array(repeating: "0,,0", count: 12)
            + Array(repeating: "1,10,10", count: 9)
        let data = Data((["Response,Sparse,Complete"] + rows).joined(separator: "\n").utf8)
        let book = try DelimitedWorkbook.read(data, name: "Missing forest penalty")
        let sheet = try XCTUnwrap(book.sheets.first)
        for (penalty, expectedPredictor) in [(0, 0), (2, 1)] {
            let result = try SessionCommands.execute("""
                RCFOREST;
                  RESPONSE C1;
                  CONTINUOUS C2-C3;
                  NPRED 100;
                  NTREE 9;
                  BRANDOMIZE 12345;
                  MPENALTY \(penalty);
                  NODEFAULT;
                  SCTREE.
                """, workbook: book, sheetID: sheet.id)
            XCTAssertNil(result.issue)
            let trees = try XCTUnwrap(result.reports.first?.storedRandomForestClassification).trees
            XCTAssertEqual(Set(trees.flatMap(\.splitPredictors)), [expectedPredictor], "MPENALTY \(penalty)")
        }
    }

    func testMulticlassForestPredictsAfterReopeningProject() throws {
        let levels = ["A", "B", "C"]
        let rows = (0..<45).map { "\(levels[$0 % 3]),\(levels[$0 % 3])" }
        let data = Data((["Response,Group"] + rows).joined(separator: "\n").utf8)
        let workbook = try DelimitedWorkbook.read(data, name: "Forest classes")
        let sheet = try XCTUnwrap(workbook.sheets.first)
        let fitted = try SessionCommands.execute("""
            RCFOREST;
              RESPONSE C1;
              CATEGORICAL C2;
              NTREE 9;
              BRANDOMIZE 12345;
              NODEFAULT;
              TCONFUSION;
              SEPROB C3-C5;
              SPCLASS C6;
              SCTREE.
            """, workbook: workbook, sheetID: sheet.id)
        XCTAssertNil(fitted.issue)
        guard fitted.issue == nil else { return }
        let report = try XCTUnwrap(fitted.reports.first)
        XCTAssertFalse(try XCTUnwrap(report.minitabTables).isEmpty)
        for (index, column) in fitted.worksheet.columns.dropFirst(2).prefix(3).enumerated() {
            XCTAssertEqual(column.values, (0..<45).map { .number($0 % 3 == index ? 1 : 0) })
        }
        XCTAssertEqual(fitted.worksheet.columns.last?.values, (0..<45).map { .text(levels[$0 % 3]) })

        let project = SigmaProject(workbook: fitted.workbook, runs: fitted.reports)
        let native = try SigmaProject.decode(project.encode())
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: url) }
        try MinitabProjectWriting.encode(project).write(to: url)
        let exchange = try WorkbookReading.openProject(url)
        for reopened in [native, exchange] {
            let source = try XCTUnwrap(reopened.workbook.sheets.first)
            let forecast = try SessionCommands.execute("""
                RCPREDICT 1;
                  KPREDICTORS 'C';
                  KPREDICTORS 'A'.
                """, workbook: reopened.workbook, sheetID: source.id, availableModels: reopened.runs)
            XCTAssertNil(forecast.issue)
            XCTAssertEqual(forecast.reports.first?.minitabTables?.first?.rows,
                           [[.text("C"), .text("C"), .number(0), .number(0), .number(1)],
                            [.text("A"), .text("A"), .number(1), .number(0), .number(0)]])
        }
    }
}
