import CryptoKit
import Foundation
import XCTest
import ZIPFoundation
@testable import SigmaCore

final class CARTClassificationTests: XCTestCase {
    func testReportsAlternativeFromTheOfficialImportedCARTClassificationTree() throws {
        guard let path = ProcessInfo.processInfo.environment["MINITAB_CART_CLASSIFICATION_PROJECT"] else {
            throw XCTSkip("Set MINITAB_CART_CLASSIFICATION_PROJECT to HeartDiseaseBinary-ModelOps.MPX")
        }
        let project = try SigmaProject.decode(WorkbookReading.openProject(URL(fileURLWithPath: path)).encode())
        let sheet = try XCTUnwrap(project.workbook.sheets.first)
        let original = try XCTUnwrap(project.runs.first { $0.cartObjectID == 1 && $0.isCARTClassification })
        let result = try SessionCommands.execute("IECTREE 1 -1.", workbook: project.workbook, sheetID: sheet.id,
                                                 availableModels: project.runs)
        XCTAssertNil(result.issue)
        let report = try XCTUnwrap(result.reports.first)
        XCTAssertEqual(report.cartPredictionReference?.offset, -1)
        XCTAssertEqual(original.cartAlternatives.count, 11)
        XCTAssertEqual(original.cartAlternatives.first { $0.offset == -1 }?.terminalNodes, 2)
        XCTAssertNil(report.minitabGraphs)
        let tables = try XCTUnwrap(report.minitabTables)
        let cost = try XCTUnwrap(tables.first { $0.title == "Стоимость ошибок по числу конечных узлов" })
        XCTAssertEqual(cost.rows.compactMap { $0.first?.number }, [2, 4, 6, 7, 10, 11, 14, 18, 19, 20, 21])
        XCTAssertEqual(cost.rows.map { $0[2] }.filter { $0 != .missing }, [.text("Оптимальное")])
        XCTAssertEqual(cost.rows[1], [.number(4), .number(0.41485348306720476), .text("Оптимальное")])
        XCTAssertEqual(cost.rows[3], [.number(7), .number(0.39094577996139673), .missing])
        XCTAssertEqual(cost.rows[0], [.number(2), .number(0.5549657834707844), .missing])
        let plot = try XCTUnwrap(report.cartClassificationCostPlot?.xy)
        XCTAssertEqual(plot, original.cartClassificationCostPlot?.xy)
        XCTAssertEqual(plot.referenceX, 4)
        XCTAssertEqual(plot.series.map(\.label), ["Проверка"])
        XCTAssertEqual(plot.series.first?.points.map(\.x), [2, 4, 6, 7, 10, 11, 14, 18, 19, 20, 21])
        XCTAssertEqual(plot.series.first?.points.map(\.y), cost.rows.compactMap { $0[1].number })
        let nodes = try XCTUnwrap(tables.first { $0.title == "Узлы дерева" })
        XCTAssertEqual(nodes.rows.map { $0.first }, [.text("Узел 1"), .text("Конечный узел 1"), .text("Конечный узел 2")])
        let summary = try XCTUnwrap(tables.first { $0.title == "Сводка модели" })
        for (label, training, validation) in [
            ("Относительная стоимость", 0.4867959291103703, 0.5549657834707844),
            ("Доля ошибок", 73.0 / 303, 84.0 / 303),
            ("Среднее отрицательное логарифмическое правдоподобие", 0.5515432427338156, 0.5941816797670731),
            ("ROC AUC", 0.7566020354448149, 0.7071854711352868),
            ("95% ДИ ROC AUC · нижняя граница", 0, 0.6471887775240068),
            ("95% ДИ ROC AUC · верхняя граница", 1, 0.7671821647465669),
            ("Lift (10%)", 1.6188637325433772, 1.4163069544364508),
        ] {
            let row = try XCTUnwrap(summary.rows.first { $0.first == .text(label) })
            XCTAssertEqual(try XCTUnwrap(row[1].number), training, accuracy: 1e-12, label)
            XCTAssertEqual(try XCTUnwrap(row[2].number), validation, accuracy: 1e-12, label)
        }
        let confusion = try XCTUnwrap(tables.first { $0.title == ClassificationErrors.confusion })
        XCTAssertEqual(confusion.rows.map { Array($0.prefix(4)) }, [
            [.text("Yes"), .number(139), .number(101), .number(38)],
            [.text("No"), .number(164), .number(35), .number(129)],
            [.text("Все"), .number(303), .number(136), .number(167)],
        ])
        XCTAssertEqual(confusion.rows.map { Array($0[5...6]) }, [[100, 39], [45, 119], [145, 158]].map { $0.map(Cell.number) })
        let rates = try XCTUnwrap(tables.first { $0.title == ClassificationErrors.statistics })
        XCTAssertEqual(try XCTUnwrap(rates.rows.first?[1].number), 100 * (101.0 / 139), accuracy: 1e-12)
        XCTAssertEqual(try XCTUnwrap(rates.rows.first?[2].number), 100 * (100.0 / 139), accuracy: 1e-12)
        let errors = try XCTUnwrap(tables.first { $0.title == ClassificationErrors.misclassification })
        XCTAssertEqual(try XCTUnwrap(errors.rows.last?[4].number), (38.0 / 139 + 35.0 / 164) / 2, accuracy: 1e-12)
        XCTAssertEqual(try XCTUnwrap(errors.rows.last?[7].number), (39.0 / 139 + 45.0 / 164) / 2, accuracy: 1e-12)
        let importance = try XCTUnwrap(tables.first { $0.title == "Важность предикторов" })
        XCTAssertEqual(importance.rows.first, [.text("Thal"), .number(100)])
        let age = try XCTUnwrap(importance.rows.first { $0.first == .text("Age") })
        XCTAssertEqual(try XCTUnwrap(age[1].number), 30.188470269120486, accuracy: 1e-12)
        let importancePlot = try XCTUnwrap(report.cartClassificationImportancePlot?.bars)
        XCTAssertEqual(importancePlot.horizontal, true)
        let positive = importance.rows.filter { ($0[1].number ?? 0) > 0 }
        XCTAssertEqual(importancePlot.categories.map(Cell.text), positive.map { $0[0] })
        XCTAssertEqual(importancePlot.values, [positive.map { $0[1].number }])
        XCTAssertNotEqual(original.cartClassificationImportancePlot?.bars, importancePlot)
        let roc = try XCTUnwrap(tables.first { $0.title == CARTClassificationCurve.roc.rawValue })
        let validationROC = roc.rows.filter { $0.first == .text("Проверка") }
        XCTAssertEqual(validationROC.count, 19)
        XCTAssertEqual(try XCTUnwrap(validationROC[1][1].number), 5.0 / 164, accuracy: 1e-12)
        XCTAssertEqual(try XCTUnwrap(validationROC[1][2].number), 10.0 / 139, accuracy: 1e-12)
        let gain = try XCTUnwrap(tables.first { $0.title == CARTClassificationCurve.gain.rawValue })
        let validationGain = gain.rows.filter { $0.first == .text("Проверка") }
        XCTAssertEqual(validationGain.count, 19)
        XCTAssertEqual(try XCTUnwrap(validationGain[1][1].number), 15.0 / 303, accuracy: 1e-12)
        XCTAssertEqual(try XCTUnwrap(validationGain[1][2].number), 10.0 / 139, accuracy: 1e-12)

        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let exportedURL = directory.appendingPathComponent("Alternative.mpx")
        let outgoing = SigmaProject(workbook: result.workbook, runs: project.runs + result.reports)
        try MinitabProjectWriting.encode(outgoing).write(to: exportedURL, options: .atomic)
        let reopened = try WorkbookReading.openProject(exportedURL)
        XCTAssertEqual(reopened.runs.first { $0.id == original.id }?.minitabTables, original.minitabTables)
        let restored = try XCTUnwrap(reopened.runs.first { $0.id == report.id })
        XCTAssertEqual(restored.minitabTables, tables)
        XCTAssertEqual(restored.cartPredictionReference?.offset, -1)
        XCTAssertEqual(restored.cartClassificationCostPlot, report.cartClassificationCostPlot)

        XCTAssertEqual(restored.cartClassificationImportancePlot, report.cartClassificationImportancePlot)

        var legacy = try XCTUnwrap(JSONSerialization.jsonObject(with: project.encode()) as? [String: Any])
        var runs = try XCTUnwrap(legacy["runs"] as? [[String: Any]])
        let runIndex = try XCTUnwrap(runs.firstIndex { ($0["id"] as? String) == original.id.uuidString })
        var archive = try XCTUnwrap(runs[runIndex]["cartArchive"] as? [String: Any])
        var native = try XCTUnwrap(archive["nativeClassification"] as? [String: Any])
        var sequence = try XCTUnwrap(native["_0"] as? [String: Any])
        sequence.removeValue(forKey: "nativeCurves")
        sequence.removeValue(forKey: "nativeCostPlotRequested")
        sequence.removeValue(forKey: "nativeImportancePercent")
        var variants = try XCTUnwrap(sequence["variants"] as? [[String: Any]])
        for index in variants.indices {
            for key in ["classDiagnostics", "trainingLogLoss", "validationLogLoss", "nativeReport"] {
                variants[index].removeValue(forKey: key)
            }
        }
        sequence["variants"] = variants
        native["_0"] = sequence
        archive["nativeClassification"] = native
        runs[runIndex]["cartArchive"] = archive
        legacy["runs"] = runs
        let migrated = try SigmaProject.decode(JSONSerialization.data(withJSONObject: legacy))
        let legacyResult = try SessionCommands.execute("IECTREE 1 -1.", workbook: migrated.workbook, sheetID: sheet.id,
                                                       availableModels: migrated.runs)
        XCTAssertNil(legacyResult.issue)
        XCTAssertTrue(legacyResult.reports.first?.minitabTables == tables)
    }

    func testImportedCARTUsesCaseWeightsAndSavedCostsForTheSelectedVariant() throws {
        guard let path = ProcessInfo.processInfo.environment["MINITAB_CART_CLASSIFICATION_PROJECT"] else {
            throw XCTSkip("Set MINITAB_CART_CLASSIFICATION_PROJECT to HeartDiseaseBinary-ModelOps.MPX")
        }
        let url = URL(fileURLWithPath: path)
        let archive = try Archive(url: url, accessMode: .read)
        var data = Data()
        _ = try archive.extract(try XCTUnwrap(archive["/models/7/ClassificationTree1/8/.json"])) { data.append($0) }
        var root = try XCTUnwrap(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        var model = try XCTUnwrap(root["Model"] as? [String: Any])
        var information = try XCTUnwrap(model["model_information"] as? [String: Any])
        var method = try XCTUnwrap(information["method"] as? [String: Any])
        method["prior_probabilities"] = ["type": "user_entered", "probabilities_for_classes": [0.7, 0.3]]
        method["misclassification_cost_matrix"] = ["value": [[0, 2], [3, 0]]]
        method["model_validation"] = ["type": "test_percent"]
        information["method"] = method
        model["model_information"] = information

        var metadata = try XCTUnwrap(model["metadata"] as? [String: Any])
        metadata["tables"] = ["confusion_table": true, "misclassification_table": true,
                              "true_positive": true, "false_positive": false, "true_negative": false, "false_negative": false,
                              "terminal_node_type": 3, "effective_table": true, "effective_value": 1,
                              "criteria_table": true, "criteria_terminal_nodes": 2]
        model["metadata"] = metadata

        var tree = try XCTUnwrap(model["tree"] as? [String: Any])
        let index = try XCTUnwrap(tree["optimal_pruning_sequence_index"] as? Int) + 1
        var variants = try XCTUnwrap(tree["pruning_sequence"] as? [[String: Any]])
        var performance = try XCTUnwrap(variants[index]["model_performance"] as? [String: Any])
        var success = try XCTUnwrap(performance["prediction_success"] as? [String: Any])
        var training = try XCTUnwrap(success["training"] as? [String: Any])
        var counts = try XCTUnwrap(training["probability_unweighted"] as? [String: Any])
        counts["weighted_matrix"] = ["value": [[3.5, 1.25], [0.5, 4.75]]]
        training["probability_unweighted"] = counts
        success["training"] = training
        performance["prediction_success"] = success
        variants[index]["model_performance"] = performance
        tree["pruning_sequence"] = variants
        model["tree"] = tree
        root["Model"] = model

        let project = try WorkbookReading.openProject(url)
        let sheet = try XCTUnwrap(project.workbook.sheets.first)
        var source = try XCTUnwrap(project.runs.first { $0.cartObjectID == 1 && $0.isCARTClassification })
        let (_, sequence) = try MinitabCARTClassification.model(from: JSONSerialization.data(withJSONObject: root),
                                                               objectID: 1, rowCount: sheet.rowCount)
        source.cartArchive = .nativeClassification(sequence)
        let result = try SessionCommands.execute("IECTREE 1 -1.", workbook: project.workbook, sheetID: sheet.id, availableModels: [source])
        XCTAssertNil(result.issue)
        let tables = try XCTUnwrap(result.reports.first?.minitabTables)
        let matrix = try XCTUnwrap(tables.first { $0.title == ClassificationErrors.confusion })
        XCTAssertTrue(matrix.headers.contains("Тест · Взвешенное N"))
        XCTAssertEqual(Array(matrix.rows[0].prefix(5)), [.text("Yes"), .number(4), .number(4), .number(1), .number(87.5)])
        let rates = try XCTUnwrap(tables.first { $0.title == ClassificationErrors.statistics })
        XCTAssertEqual(rates.rows.map { $0.first }, [.text(ClassificationErrors.Rate.truePositive.title)])
        let errors = try XCTUnwrap(tables.first { $0.title == ClassificationErrors.misclassification })
        XCTAssertEqual(try XCTUnwrap(errors.rows.last?[4].number), 0.3625, accuracy: 1e-12)
        let best = try XCTUnwrap(tables.first { $0.title == CARTRegression.bestClassificationEffectivenessTitle })
        XCTAssertEqual(best.rows.count, 1)
        XCTAssertEqual(try XCTUnwrap(best.rows.first?[2].number), 38.0 / 167, accuracy: 1e-12)
        let criteria = try XCTUnwrap(tables.first { $0.title == CARTRegression.bestTerminalCriteriaTitle })
        XCTAssertEqual(criteria.rows, [[.number(1), .text("No"), .text("Thal ∈ {Normal}")],
                                       [.number(2), .text("Yes"), .text("Thal ∈ {Fixed, Reversible}")]])
        let summary = try XCTUnwrap(tables.first { $0.title == "Сводка модели" })
        let errorShare = try XCTUnwrap(summary.rows.first { $0.first == .text("Доля ошибок") })
        XCTAssertEqual(try XCTUnwrap(errorShare[1].number), 0.175, accuracy: 1e-12)
    }

    func testImportedCARTImportanceMatchesAllMinitabPruningVariants() throws {
        guard let path = ProcessInfo.processInfo.environment["MINITAB_CART_CLASSIFICATION_PROJECT"] else {
            throw XCTSkip("Set MINITAB_CART_CLASSIFICATION_PROJECT to HeartDiseaseBinary-ModelOps.MPX")
        }
        let url = URL(fileURLWithPath: path)
        let archive = try Archive(url: url, accessMode: .read)
        var data = Data()
        _ = try archive.extract(try XCTUnwrap(archive["/models/7/ClassificationTree1/8/.json"])) { data.append($0) }
        let json = try XCTUnwrap(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        let model = try XCTUnwrap(json["Model"] as? [String: Any])
        let tree = try XCTUnwrap(model["tree"] as? [String: Any])
        let optimal = try XCTUnwrap(tree["optimal_pruning_sequence_index"] as? Int)
        let variants = try XCTUnwrap(tree["pruning_sequence"] as? [[String: Any]])

        let project = try WorkbookReading.openProject(url)
        let sheet = try XCTUnwrap(project.workbook.sheets.first)
        let original = try XCTUnwrap(project.runs.first { $0.cartObjectID == 1 && $0.isCARTClassification })
        XCTAssertEqual(variants.count, original.cartAlternatives.count)
        for (index, variant) in variants.enumerated() {
            let offset = optimal - index
            let expected = try XCTUnwrap(variant["important_predictors"] as? [[String: Any]]).map { predictor in
                (name: try XCTUnwrap(predictor["predictor_label"] as? String),
                 value: try XCTUnwrap(predictor["value"] as? Double))
            }.filter { $0.value > 0 }.sorted { $0.value > $1.value }
            let result = try SessionCommands.execute("IECTREE 1 \(offset).", workbook: project.workbook, sheetID: sheet.id,
                                                     availableModels: project.runs)
            XCTAssertNil(result.issue)
            let bars = try XCTUnwrap(result.reports.first?.cartClassificationImportancePlot?.bars, "Offset \(offset)")
            XCTAssertEqual(bars.categories, expected.map(\.name), "Offset \(offset)")
            XCTAssertEqual(bars.values, [expected.map { $0.value }], "Offset \(offset)")
            if offset == 0 {
                XCTAssertEqual(original.cartClassificationImportancePlot?.bars, bars)
            }
        }
    }

    func testPredictsWithTheOfficialImportedCARTClassificationTree() throws {
        guard let path = ProcessInfo.processInfo.environment["MINITAB_CART_CLASSIFICATION_PROJECT"] else {
            throw XCTSkip("Set MINITAB_CART_CLASSIFICATION_PROJECT to HeartDiseaseBinary-ModelOps.MPX")
        }
        let opened = try WorkbookReading.openProject(URL(fileURLWithPath: path))
        let project = try SigmaProject.decode(opened.encode())
        let sheet = try XCTUnwrap(project.workbook.sheets.first)
        let original = try XCTUnwrap(project.runs.first { $0.cartObjectID == 1 && $0.isCARTClassification })
        XCTAssertEqual(original.cartPredictionReference?.offset, 0)
        XCTAssertEqual(original.cartPredictionInputs.map(\.name), ["Age", "Rest Blood Pressure", "Cholesterol",
            "Max Heart Rate", "Old Peak", "Sex", "Chest Pain Type", "Fasting Blood Sugar", "Rest ECG",
            "Exercise Angina", "Slope", "Major Vessels", "Thal"])
        let columns = "CPREDICTORS C1 C4 C5 C8 C10 C2 C3 C6 C7 C9 C11 C12 C13"
        let references = [(0, "12168aa8ac07d4365e7de9f343182b81a9ec7cf91d9a195bfdbf079ffde25745"),
                          (-1, "02623c475b7a1602eabe8873d68f1d317b69cb407cf8109e092492d645d0e6c3")]
        for (offset, expected) in references {
            let result = try SessionCommands.execute("CTPREDICT 1 \(offset);\n\(columns);\nTPREDICTION.",
                workbook: project.workbook, sheetID: sheet.id, availableModels: project.runs)
            XCTAssertNil(result.issue)
            let table = try XCTUnwrap(result.reports.first?.minitabTables?.first)
            XCTAssertEqual(table.headers.suffix(4), ["Конечный узел", "Прогноз", "P(Yes)", "P(No)"])
            XCTAssertEqual(table.rows.count, 303)
            let leaves: [UInt8] = try table.rows.map { row in
                let value = try XCTUnwrap(row[13].number)
                return try XCTUnwrap(UInt8(exactly: value))
            }
            XCTAssertEqual(SHA256.hash(data: Data(leaves)).map { String(format: "%02x", $0) }.joined(), expected)
            if offset == 0 {
                let probabilities = [0.09, 0.225, 20.0 / 27, 101.0 / 136]
                for (row, leaf) in zip(table.rows, leaves) {
                    let probability = probabilities[Int(leaf) - 1]
                    XCTAssertEqual(row[14], .text(leaf < 3 ? "No" : "Yes"))
                    XCTAssertEqual(try XCTUnwrap(row[15].number), probability, accuracy: 1e-14)
                    XCTAssertEqual(try XCTUnwrap(row[16].number), 1 - probability, accuracy: 1e-14)
                }
                let exportedURL = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
                defer { try? FileManager.default.removeItem(at: exportedURL) }
                let outgoing = SigmaProject(workbook: result.workbook, runs: project.runs + result.reports)
                try MinitabProjectWriting.encode(outgoing).write(to: exportedURL)
                let reopened = try WorkbookReading.openProject(exportedURL)
                XCTAssertEqual(reopened.runs.first { $0.id == original.id }?.minitabTables, original.minitabTables)
                XCTAssertEqual(reopened.runs.first { $0.cartObjectID == 1 }?.cartPredictionInputs, original.cartPredictionInputs)
                XCTAssertEqual(reopened.runs.first { $0.id == result.reports.first?.id }?.minitabTables, [table])
            }
        }
        let edge = try SessionCommands.execute("""
            CTPREDICT 1 0;
              KPREDICTORS 63 145 233 150.500000000001 2.3 'Male' 1 'True' 2 'No' 3 0 *;
              KPREDICTORS 63 145 233 150.500000000002 2.3 'Male' 1 'True' 2 'No' 3 0 *.
            """, workbook: project.workbook, sheetID: sheet.id, availableModels: project.runs)
        XCTAssertNil(edge.issue)
        let edgeTable = try XCTUnwrap(edge.reports.first?.minitabTables?.first)
        XCTAssertEqual(edgeTable.rows.map { $0[13] }, [.number(4), .number(2)])
    }

    func testPreservesOfficialCARTClassificationProjectWithItsSourceReport() throws {
        guard let path = ProcessInfo.processInfo.environment["MINITAB_CART_CLASSIFICATION_PROJECT"] else {
            throw XCTSkip("Set MINITAB_CART_CLASSIFICATION_PROJECT to HeartDiseaseBinary-ModelOps.MPX")
        }
        let url = URL(fileURLWithPath: path)
        let source = try WorkbookReading.Zip(Data(contentsOf: url), malformed: WorkbookReading.archiveError)
        let modelMember = "models/7/ClassificationTree1/8/.json"
        let metadataMember = "project_metadata_20.json"
        let project = try SigmaProject.decode(WorkbookReading.openProject(url).encode())
        XCTAssertFalse(project.workbook.unhandled.contains(Workbook.unsupportedModels))
        let sheet = try XCTUnwrap(project.workbook.sheets.first)
        XCTAssertEqual(sheet.rowCount, 303)
        let report = try XCTUnwrap(project.runs.first { $0.minitabCommandLines?.first?.hasPrefix("CTREE") == true })
        XCTAssertEqual(report.worksheetID, sheet.id)
        XCTAssertNotNil(report.minitabTables)

        let exported = try MinitabProjectWriting.encode(project)
        let archive = try WorkbookReading.Zip(exported, malformed: WorkbookReading.archiveError)
        XCTAssertEqual(try archive.contents(at: modelMember), try source.contents(at: modelMember))
        let originalRegistry = (try JSONSerialization.jsonObject(with: source.contents(at: metadataMember)) as? NSDictionary)?["Models"] as? NSDictionary
        let savedRegistry = (try JSONSerialization.jsonObject(with: archive.contents(at: metadataMember)) as? NSDictionary)?["Models"] as? NSDictionary
        XCTAssertNotNil(originalRegistry)
        XCTAssertEqual(savedRegistry, originalRegistry)
        let exportedURL = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: exportedURL) }
        try exported.write(to: exportedURL)
        let reopened = try WorkbookReading.openProject(exportedURL)
        XCTAssertFalse(reopened.workbook.unhandled.contains(Workbook.unsupportedModels))
        XCTAssertEqual(reopened.workbook.sheets.first?.columns, sheet.columns)
        XCTAssertEqual(reopened.runs.first { $0.id == report.id }?.minitabTables, report.minitabTables)

        var detached = project
        detached.runs.removeAll { $0.id == report.id }
        XCTAssertThrowsError(try MinitabProjectWriting.encode(detached))
        var edited = project
        var editedSheet = sheet
        try editedSheet.editCell(row: 0, columnID: "C1", text: "101")
        try edited.workbook.replaceSheet(editedSheet)
        XCTAssertThrowsError(try MinitabProjectWriting.encode(edited))
    }

    func testCARTRandomHoldoutMatchesNativeExactAssignments() throws {
        let rowCount = 14
        let weight: [Cell] = (0..<rowCount).map { row in
            if row == 4 { return .number(0) }
            if row == 11 { return .missing }
            return .number(1)
        }
        let sheet = Worksheet(id: 1, name: "Random validation", rowCount: rowCount, columns: [
            Column(id: "C1", name: "Response", kind: .numeric, values: (0..<rowCount).map { .number($0 < 7 ? 1 : 2) }),
            Column(id: "C2", name: "Predictor", kind: .numeric, values: (0..<rowCount).map { .number(Double($0)) }),
            Column(id: "C3", name: "Weights", kind: .numeric, values: weight),
        ])
        let workbook = Workbook(name: "Validation", sheets: [sheet])
        for command in ["CTREE", "RTREE"] {
            for (seed, expected) in [(12345, [4, 6, 7, 8]), (6, [3, 4, 10, 14])] {
                let result = try SessionCommands.execute("""
                    \(command);
                      RESPONSE C1;
                      CONTINUOUS C2;
                      WEIGHT C3;
                      TEST 0.3;
                      RANDOMIZE \(seed);
                      SSAMPLE C4.
                    """, workbook: workbook, sheetID: sheet.id)
                XCTAssertNil(result.issue)
                let sample = try XCTUnwrap(result.worksheet.columns.first { $0.id == "C4" }?.values)
                let tests = sample.indices.filter { sample[$0] == .text("Test") }.map { $0 + 1 }
                XCTAssertEqual(tests, expected)
                XCTAssertEqual(sample.indices.filter { sample[$0] == .missing }.map { $0 + 1 }, [5, 12])
                print("\(command) TEST 0.3 RANDOMIZE \(seed) · rows \(tests)")
            }
        }
        let reference = [
            (303, 91, "a4d4e9ab76e263bcc2ffa26bc87778c2e8eabce770999bf3532dadcadc4e9a45"),
            (5003, 1501, "9ba52990cb21f15d99fe4348447f7a440d5e30597e0ada6455ec6a240894028a"),
        ]
        for (count, testCount, digest) in reference {
            let heldOut = Set(try CARTHoldout.testRows(count: count, fraction: 0.3, seed: 12345, cancellation: {}))
            XCTAssertEqual(heldOut.count, testCount)
            let assignments = Data((0..<count).map { heldOut.contains($0) ? UInt8(1) : 0 })
            let actual = SHA256.hash(data: assignments).map { String(format: "%02x", $0) }.joined()
            XCTAssertEqual(actual, digest)
            print("CART TEST 0.3 RANDOMIZE 12345 · rows \(count - testCount)/\(testCount) · SHA256 \(actual)")
        }
        XCTAssertEqual(try CARTHoldout.testRows(count: 5, fraction: 0.5, seed: 12345, cancellation: {}), [0, 1])
        XCTAssertThrowsError(try CARTHoldout.testRows(count: 12, fraction: 0.001, seed: 12345, cancellation: {}))
    }

    func testCTREEClassProbabilityScoresHoldoutWithTheTrainedDistributions() throws {
        let outcome = [0, 0, 0, 0, 0, 0, 0, 1, 0, 0, 0, 1, 0, 0, 0, 0].map(Cell.number)
        let predictor = [0, 0, 0, 0, 1, 1, 1, 1, 0, 0, 0, 0, 1, 1, 1, 1].map(Cell.number)
        let sheet = Worksheet(id: 1, name: "Probability", rowCount: outcome.count, columns: [
            Column(id: "C1", name: "Class", kind: .numeric, values: outcome),
            Column(id: "C2", name: "Score", kind: .numeric, values: predictor),
            Column(id: "C3", name: "Validation", kind: .numeric, values: (0..<16).map { .number($0 < 8 ? 0 : 1) }),
        ])
        let workbook = Workbook(name: "Probability", sheets: [sheet])
        let result = try SessionCommands.execute("""
            CTREE;
              RESPONSE C1;
              CONTINUOUS C2;
              FPRIOR;
              CPROB;
              TEST C3 1;
              MINCOST;
              NOSPLIT 4;
              NOTERMINAL 2;
              NLIMIT 2.
            """, workbook: workbook, sheetID: sheet.id)
        XCTAssertNil(result.issue)
        guard result.issue == nil else { return }
        let project = try SigmaProject.decode(SigmaProject(workbook: result.workbook, runs: result.reports).encode())
        let original = try XCTUnwrap(project.runs.first)
        func relativeLoss(_ run: AnalysisRun) throws -> [Double] {
            let summary = try XCTUnwrap(run.minitabTables?.first { $0.title == "Сводка модели" })
            let row = try XCTUnwrap(summary.rows.first { $0.first == .text("Относительная стоимость") })
            return row.dropFirst().compactMap(\.number)
        }
        let rootLosses = try relativeLoss(original)
        XCTAssertEqual(rootLosses.count, 2)
        for loss in rootLosses { XCTAssertEqual(loss, 1, accuracy: 1e-12) }
        let selection = try XCTUnwrap(original.minitabTables?.first { $0.title == "Выбор дерева" })
        let twoLeafScore = try XCTUnwrap(selection.rows.first { $0.first == .number(2) })
        XCTAssertEqual(try XCTUnwrap(twoLeafScore[2].number), sqrt(3.0 / 343), accuracy: 1e-12)
        let candidate = try XCTUnwrap(original.cartAlternatives.first { $0.terminalNodes == 2 })
        XCTAssertEqual(candidate.offset, 1)
        let alternative = try SessionCommands.execute("IECTREE 1 \(candidate.offset).", workbook: project.workbook,
                                                      sheetID: sheet.id, availableModels: project.runs)
        XCTAssertNil(alternative.issue)
        let alternativeRun = try XCTUnwrap(alternative.reports.first)
        let losses = try relativeLoss(alternativeRun)
        XCTAssertEqual(try XCTUnwrap(losses.first), 6.0 / 7, accuracy: 1e-12)
        XCTAssertEqual(try XCTUnwrap(losses.last), 10.0 / 7, accuracy: 1e-12)
        let firstNode = try XCTUnwrap(alternativeRun.minitabTables?.first { $0.title == "Узлы дерева" }?.rows.first)
        XCTAssertEqual(firstNode[3], .text("Score ≤ 0.5"))
        let summary = try XCTUnwrap(alternativeRun.minitabTables?.first { $0.title == "Сводка модели" })
        let logLoss = try XCTUnwrap(summary.rows.first { $0.first == .text("Среднее отрицательное логарифмическое правдоподобие") })
        XCTAssertEqual(try XCTUnwrap(logLoss[1].number), (-log(0.25) - 3 * log(0.75)) / 8, accuracy: 1e-12)
        XCTAssertEqual(try XCTUnwrap(logLoss[2].number), (80 - 4 * log(0.75)) / 8, accuracy: 1e-12)
        print("CPROB · negative log-likelihood \(logLoss[1].text) / \(logLoss[2].text)")
        let method = try XCTUnwrap(alternativeRun.minitabTables?.first { $0.title == "Метод" })
        XCTAssertTrue(method.rows.contains([.text("Деление узлов"), .text("Вероятность класса")]))
        print("CPROB · root train/test 7/32, 7/32; split train/test 3/16, 5/16; relative split \(losses); SE \(twoLeafScore[2].text)")
    }

    func testCTREEClassProbabilityMatchesNativeWeightedCrossValidation() throws {
        let weights = [8, 1, 2, 5, 4, 3, 1, 7, 6, 2, 4, 3]
        let sheet = Worksheet(id: 1, name: "Weighted CV", rowCount: weights.count, columns: [
            Column(id: "C1", name: "Class", kind: .numeric, values: weights.indices.map { .number(Double($0 % 2)) }),
            Column(id: "C2", name: "Score", kind: .numeric, values: weights.indices.map { .number(Double($0 % 4 / 2)) }),
            Column(id: "C3", name: "Block", kind: .numeric, values: weights.indices.map { .number(Double($0 / 4 + 1)) }),
            Column(id: "C4", name: "Weight", kind: .numeric, values: weights.map { .number(Double($0)) }),
        ])
        let workbook = Workbook(name: "Weighted CV", sheets: [sheet])
        for (prior, cost, error) in [("EPRIOR", 0.8574207501909843, 0.12329195795229551),
                                     ("FPRIOR", 0.8609402045150164, 0.12345182936870602)] {
            for (rule, expectedLeaves) in [("MINCOST", 2), ("STERROR 1", 2), ("STERROR 4", 1)] {
                let result = try SessionCommands.execute("""
                    CTREE;
                      RESPONSE C1;
                      CONTINUOUS C2;
                      CVTEST C3;
                      WEIGHT C4;
                      \(prior);
                      CPROB;
                      \(rule);
                      NOSPLIT 4;
                      NOTERMINAL 2;
                      NLIMIT 2.
                    """, workbook: workbook, sheetID: sheet.id)
                XCTAssertNil(result.issue)
                let candidates = try XCTUnwrap(result.reports.first?.minitabTables?.first { $0.title == "Выбор дерева" })
                let split = try XCTUnwrap(candidates.rows.first { $0.first == .number(2) })
                let root = try XCTUnwrap(candidates.rows.first { $0.first == .number(1) })
                XCTAssertEqual(try XCTUnwrap(split[1].number), cost, accuracy: 1e-12)
                XCTAssertEqual(try XCTUnwrap(split[2].number), error, accuracy: 1e-12)
                XCTAssertEqual(try XCTUnwrap(root[1].number), 1, accuracy: 1e-12)
                XCTAssertEqual(try XCTUnwrap(root[2].number), 0, accuracy: 1e-7)
                XCTAssertEqual(candidates.rows.first { $0.last == .text("Да") }?.first, .number(Double(expectedLeaves)))
                print("CPROB \(prior) \(rule) · split \(split[1].text), SE \(split[2].text), selected \(expectedLeaves)")
            }
        }
    }

    func testCTREEWeightedCrossValidationMatchesNativeClassificationCosts() throws {
        let weights = [7, 10, 8, 1, 1, 8, 13, 2, 5, 7, 6, 3]
        let binaryCosts = "COST 1 2 5 2 1 2;"
        let multiclassCosts = "COST 2 1 2 3 1 7 1 2 5 3 2 3 1 3 3 2 3 8;"
        let scenarios: [(String, [Int], Int, String, Double, Double, [Int])] = [
            ("FPRIOR", weights, 2, binaryCosts, 0.7, 0.15615884437783006, [2, 2, 1]),
            ("EPRIOR", weights, 2, binaryCosts, 0.8088709677419355, 0.19223321948925456, [2, 1, 1]),
            ("FPRIOR", weights.map { 2 * $0 }, 2, binaryCosts, 0.7, 0.1104209778018184, [2, 2, 2]),
            ("FPRIOR", weights, 2, "", 0.6129032258064516, 0.11902180947855648, [2, 2, 2]),
            ("EPRIOR", [3, 10, 6, 3, 7, 5, 12, 4, 5, 1, 3, 11, 6, 10, 2, 1, 1, 13], 3,
             multiclassCosts, 0.8886904761904763, 0.0988254351605501, [2, 2, 1]),
        ]
        for (prior, weights, classes, costs, cost, error, leaves) in scenarios {
            let rows = weights.indices
            let sheet = Worksheet(id: 1, name: "Weighted CV", rowCount: weights.count, columns: [
                Column(id: "C1", name: "Class", kind: .numeric, values: rows.map { .number(Double($0 % classes + 1)) }),
                Column(id: "C2", name: "Score", kind: .numeric, values: rows.map { .number(Double($0 / classes % 2)) }),
                Column(id: "C3", name: "Block", kind: .numeric, values: rows.map { .number(Double($0 / (2 * classes) + 1)) }),
                Column(id: "C4", name: "Weight", kind: .numeric, values: weights.map { .number(Double($0)) }),
            ])
            let workbook = Workbook(name: "Weighted CV", sheets: [sheet])
            for (rule, expectedLeaves) in zip(["MINCOST", "STERROR 1", "STERROR 2"], leaves) {
                let run = try SessionCommands.execute("""
                    CTREE;
                      RESPONSE C1;
                      CONTINUOUS C2;
                      CVTEST C3;
                      WEIGHT C4;
                      \(prior);
                      \(costs)
                      \(rule);
                      NOSPLIT 4;
                      NOTERMINAL 2;
                      NLIMIT 2.
                    """, workbook: workbook, sheetID: sheet.id)
                XCTAssertNil(run.issue)
                let candidates = try XCTUnwrap(run.reports.first?.minitabTables?.first { $0.title == "Выбор дерева" })
                let split = try XCTUnwrap(candidates.rows.first { $0.first == .number(2) })
                let root = try XCTUnwrap(candidates.rows.first { $0.first == .number(1) })
                XCTAssertEqual(try XCTUnwrap(split[1].number), cost, accuracy: 1e-12)
                XCTAssertEqual(try XCTUnwrap(split[2].number), error, accuracy: 1e-12)
                XCTAssertEqual(try XCTUnwrap(root[1].number), 1, accuracy: 1e-12)
                XCTAssertEqual(try XCTUnwrap(root[2].number), 0, accuracy: 1e-7)
                XCTAssertEqual(candidates.rows.first { $0.last == .text("Да") }?.first, .number(Double(expectedLeaves)))
            }
        }
    }

    func testCPROBCrossValidationUsesSimplerTreesStandardErrorAtAnExactCostTie() {
        let scores = [(0.5, 0.25), (0.5, 0.0), (0.6, 0.0), (1.0, 0.0)].map {
            CARTRegression.Score(mean: $0.0, uncertainty: $0.1)
        }
        XCTAssertEqual(CARTRegression.choose(scores, standardErrors: 1, preferSimplerTies: true), 1)
    }

    func testCTREESelectsDifferentSplitsForEntropyAndTwoing() throws {
        func fit(_ frequencies: [[Int]], criterion: String) throws -> String {
            var response: [Cell] = [], predictor: [Cell] = []
            for (group, counts) in frequencies.enumerated() {
                for (level, count) in counts.enumerated() {
                    response += Array(repeating: .number(Double(level + 1)), count: count)
                    predictor += Array(repeating: .number(Double(group + 1)), count: count)
                }
            }
            let sheet = Worksheet(id: 1, name: "Splits", rowCount: response.count, columns: [
                Column(id: "C1", name: "Class", kind: .numeric, values: response),
                Column(id: "C2", name: "Score", kind: .numeric, values: predictor),
            ])
            let run = try SessionCommands.execute("""
                CTREE;
                  RESPONSE C1;
                  CONTINUOUS C2;
                  FPRIOR;
                  NTEST;
                  NOSPLIT 6;
                  NLIMIT 2;
                  \(criterion).
                """, workbook: Workbook(name: "Splits", sheets: [sheet]), sheetID: sheet.id)
            XCTAssertNil(run.issue)
            let restored = try SigmaProject.decode(SigmaProject(workbook: run.workbook, runs: run.reports).encode())
            let tables = try XCTUnwrap(restored.runs.first?.minitabTables)
            let method = try XCTUnwrap(tables.first { $0.title == "Метод" })
            let title = try XCTUnwrap(CARTRegression.ClassificationCriterion(rawValue: criterion)?.title)
            XCTAssertTrue(method.rows.contains([.text("Деление узлов"), .text(title)]))
            let tree = try XCTUnwrap(tables.first { $0.title == "Узлы дерева" })
            let split = try XCTUnwrap(tree.rows.first?[3].text)
            print("CTREE \(frequencies) \(criterion): \(split)")
            return split
        }
        let first = "Score ≤ 1.5"
        let second = "Score ≤ 2.5"
        let binary = [[0, 3], [4, 3], [5, 0]]
        let multiclass = [[0, 0, 3], [0, 2, 2], [1, 3, 0]]
        XCTAssertEqual(try fit(binary, criterion: "ENTROPY"), second)
        XCTAssertEqual(try fit(binary, criterion: "GINI"), first)
        XCTAssertEqual(try fit(binary, criterion: "TWOING"), first)
        XCTAssertEqual(try fit(multiclass, criterion: "TWOING"), second)
        XCTAssertEqual(try fit(multiclass, criterion: "GINI"), first)
    }

    func testCTREEMatchesNativeEntropyAndTwoingForThirteenCategoricalLevels() throws {
        let frequencies = [
            [11, 20, 8], [26, 3, 21], [5, 42, 4], [9, 3, 23], [22, 15, 31], [4, 7, 14],
            [17, 5, 15], [1, 15, 15], [6, 11, 13], [19, 3, 1], [12, 9, 14], [29, 12, 2], [21, 26, 7],
        ]
        var actual: [Cell] = [], predictor: [Cell] = []
        for (level, distribution) in frequencies.enumerated() {
            for (response, count) in distribution.enumerated() {
                actual += Array(repeating: .number(Double(response + 1)), count: count)
                predictor += Array(repeating: .text(String(format: "L%02d", level + 1)), count: count)
            }
        }
        let sheet = Worksheet(id: 1, name: "Categories", rowCount: actual.count, columns: [
            Column(id: "C1", name: "Class", kind: .numeric, values: actual),
            Column(id: "C2", name: "Group", kind: .text, values: predictor),
        ])
        for (criterion, expected) in [("ENTROPY", "L01, L03, L08, L09, L13"), ("TWOING", "L01, L03, L08, L13")] {
            let run = try SessionCommands.execute("""
                CTREE;
                  RESPONSE C1;
                  CATEGORICAL C2;
                  FPRIOR;
                  \(criterion);
                  NOSPLIT 4;
                  NOTERMINAL 2;
                  NLIMIT 2.
                """, workbook: Workbook(name: "Categories", sheets: [sheet]), sheetID: sheet.id)
            XCTAssertNil(run.issue)
            let tree = try XCTUnwrap(run.reports.first?.minitabTables?.first { $0.title == "Узлы дерева" })
            XCTAssertEqual(tree.rows.first?[3].text, "Group ∈ {\(expected)}", criterion)
        }
    }

    func testCTREEUsesDirectionalCostsForPredictionsAndReports() throws {
        let sheet = Worksheet(id: 1, name: "Costs", rowCount: 8, columns: [
            Column(id: "C1", name: "Class", kind: .numeric, values: [1, 1, 1, 1, 1, 1, 1, 2].map(Cell.number)),
            Column(id: "C2", name: "Predictor", kind: .numeric, values: [0, 0, 0, 0, 1, 1, 1, 1].map(Cell.number)),
        ])
        let workbook = Workbook(name: "Costs", sheets: [sheet])
        let result = try SessionCommands.execute("""
            CTREE;
              RESPONSE C1;
              CONTINUOUS C2;
              FPRIOR;
              COST 1 2 5;
              NTEST;
              NOSPLIT 4;
              NOTERMINAL 2;
              SPCLASS C3.
            """, workbook: workbook, sheetID: sheet.id)
        XCTAssertNil(result.issue)
        guard result.issue == nil else { return }
        XCTAssertEqual(result.worksheet.columns.first { $0.id == "C3" }?.values,
                       [1, 1, 1, 1, 2, 2, 2, 2].map(Cell.number))
        let project = try SigmaProject.decode(SigmaProject(workbook: result.workbook, runs: result.reports).encode())
        let tables = try XCTUnwrap(project.runs.first?.minitabTables)
        let summary = try XCTUnwrap(tables.first { $0.title == "Сводка модели" })
        let misclassification = try XCTUnwrap(summary.rows.first { $0.first == .text("Доля ошибок") })
        XCTAssertEqual(try XCTUnwrap(misclassification[1].number), 0.375, accuracy: 1e-12)
        XCTAssertEqual(try XCTUnwrap(summary.rows.first?[1].number), 0.6, accuracy: 1e-12)
        let costs = try XCTUnwrap(tables.first { $0.title == "Заданные стоимости ошибок" })
        XCTAssertEqual(costs.rows, [[.number(1), .missing, .number(1)], [.number(2), .number(5), .missing]])
        let alternative = try SessionCommands.execute("IECTREE 1 -1.", workbook: project.workbook,
                                                      sheetID: sheet.id, availableModels: project.runs)
        XCTAssertNil(alternative.issue)
        let alternativeSummary = try XCTUnwrap(alternative.reports.first?.minitabTables?.first { $0.title == "Сводка модели" })
        XCTAssertEqual(try XCTUnwrap(alternativeSummary.rows.first?[1].number), 1, accuracy: 1e-12)
        XCTAssertEqual(try XCTUnwrap(alternativeSummary.rows.dropFirst().first?[1].number), 0.125, accuracy: 1e-12)
        print("COST 1 2 5. Two leaves: risk 0.375/0.625 = 0.6, error 3/8. One leaf: risk 0.625/0.625 = 1, error 1/8.")
    }

    func testCTREEStoresRequestedDiagnosticCurvesAndRestoresAlternativeCurves() throws {
        let response = ["No", "No", "No", "Yes", "Yes", "Yes", "No", "Yes"].map(Cell.text)
        let sheet = Worksheet(id: 1, name: "Diagnostics", rowCount: 8, columns: [
            Column(id: "C1", name: "Outcome", kind: .text, values: response),
            Column(id: "C2", name: "Score", kind: .numeric, values: [0, 0, 0, 1, 1, 1, 1, 0].map(Cell.number)),
        ])
        let result = try SessionCommands.execute("""
            CTREE;
              RESPONSE C1;
              CONTINUOUS C2;
              NTEST;
              NOSPLIT 4;
              NOTERMINAL 2;
              NODEFAULT;
              TSUMMARY;
              GROC;
              GGAIN;
              GLIFT 2.
            """, workbook: Workbook(name: "Diagnostics", sheets: [sheet]), sheetID: sheet.id)
        XCTAssertNil(result.issue)
        guard result.issue == nil else { return }
        let project = try SigmaProject.decode(SigmaProject(workbook: result.workbook, runs: result.reports).encode())
        let tables = try XCTUnwrap(project.runs.first?.minitabTables)
        XCTAssertEqual(tables.compactMap(\.title), ["Сводка модели", "Кривая ROC", "Кривая gain", "Кривая lift"])
        let auc = try XCTUnwrap(tables.first?.rows.first { $0.first == .text("ROC AUC") }?[1].number)
        XCTAssertEqual(auc, 0.75, accuracy: 1e-12)
        XCTAssertEqual(tables[1].rows.map { Array($0.suffix(2)) }, [[.number(0), .number(0)], [.number(0.25), .number(0.75)], [.number(1), .number(1)]])
        XCTAssertEqual(tables[2].rows.map { Array($0.suffix(2)) }, [[.number(0), .number(0)], [.number(0.5), .number(0.75)], [.number(1), .number(1)]])
        XCTAssertEqual(tables[3].rows.map { Array($0.suffix(2)) }, [[.number(0), .number(1.5)], [.number(0.5), .number(1.5)], [.number(1), .number(0.5)]])
        let alternative = try SessionCommands.execute("IECTREE 1 -1.", workbook: project.workbook,
                                                      sheetID: sheet.id, availableModels: project.runs)
        XCTAssertNil(alternative.issue)
        let restoredROC = try XCTUnwrap(alternative.reports.first?.minitabTables?.first { $0.title == "Кривая ROC" })
        XCTAssertEqual(restoredROC.rows.map { Array($0.suffix(2)) }, [[.number(0), .number(0)], [.number(1), .number(1)]])
    }

    func testCrossValidatedLiftMatchesNativeWeightedProbabilityGroups() throws {
        typealias Bucket = CARTClassificationDiagnostics.Bucket
        let buckets = [
            Bucket(probability: 0.95, events: 2),
            Bucket(probability: 0.5, nonevents: 1),
            Bucket(probability: 0.5 - 2e-12, events: 3),
            Bucket(probability: 0.5 - 4e-12, nonevents: 2),
            Bucket(probability: 0.5 - 6e-12, events: 2),
            Bucket(probability: 0.05, nonevents: 10),
        ]
        let comparison = CARTClassificationDiagnostics.Comparison(training: buckets, validation: buckets)
        func validationPoints(_ kind: CARTClassificationCurve, crossValidated: Bool) throws -> [[Cell]] {
            let table = try XCTUnwrap(comparison.table(kind, event: .text("Yes"), trainingLabel: "Training",
                                                       validationLabel: "Test", crossValidated: crossValidated))
            return table.rows.filter { $0.first == .text("Test") }
        }
        let lift = try validationPoints(.lift, crossValidated: true)
        let expected = [(0.0, 20.0 / 7), (0.1, 20.0 / 7), (0.4, 10.0 / 7), (0.5, 20.0 / 7), (1.0, 0.0)]
        XCTAssertEqual(lift.count, expected.count)
        for (point, coordinate) in zip(lift, expected) {
            XCTAssertEqual(try XCTUnwrap(point[1].number), coordinate.0, accuracy: 1e-12)
            XCTAssertEqual(try XCTUnwrap(point[2].number), coordinate.1, accuracy: 1e-12)
        }
        let cumulative = try validationPoints(.cumulativeLift, crossValidated: true)
        XCTAssertEqual(cumulative.count, expected.count)
        XCTAssertEqual(try XCTUnwrap(cumulative[2][2].number), 25.0 / 14, accuracy: 1e-12)
        XCTAssertEqual(try validationPoints(.gain, crossValidated: true).count, expected.count)
        XCTAssertEqual(try validationPoints(.lift, crossValidated: false).count, buckets.count + 1)
        XCTAssertEqual(try validationPoints(.roc, crossValidated: true).count, buckets.count + 1)
    }

    func testCrossValidatedGainAndLiftRebinLargeScoreSeries() throws {
        typealias Bucket = CARTClassificationDiagnostics.Bucket
        let heavy = Set([2, 10, 100, 201])
        for (weights, merged) in [
            (Array(repeating: 1.0, count: 203), [0: 2, 1: 2, 2: 2]),
            ((0..<205).map { heavy.contains($0) ? 6.0 : 1.0 }, [61: 2, 142: 2, 181: 2, 199: 3]),
        ] {
            let buckets = weights.enumerated().map { index, weight in
                Bucket(probability: 1 - Double(index) / Double(weights.count),
                       events: index.isMultiple(of: 3) ? weight : 0, nonevents: index.isMultiple(of: 3) ? 0 : weight)
            }
            let comparison = CARTClassificationDiagnostics.Comparison(training: buckets, validation: buckets)
            let total = weights.reduce(0, +)
            let totalEvents = buckets.reduce(0) { $0 + $1.events }
            for kind in [CARTClassificationCurve.gain, .lift, .cumulativeLift] {
                let table = try XCTUnwrap(comparison.table(kind, event: .text("Yes"), trainingLabel: "Training",
                                                           validationLabel: "Test", crossValidated: true))
                let rows = table.rows.filter { $0.first == .text("Test") }
                XCTAssertEqual(rows.count, 201)
                guard rows.count == 201 else { continue }
                var consumed = 0, cumulativeWeight = 0.0, cumulativeEvents = 0.0
                for group in 0..<200 {
                    let end = consumed + merged[group, default: 1]
                    let weight = weights[consumed..<end].reduce(0, +)
                    let events = buckets[consumed..<end].reduce(0) { $0 + $1.events }
                    consumed = end
                    cumulativeWeight += weight
                    cumulativeEvents += events
                    let expected: Double = switch kind {
                    case .gain: cumulativeEvents / totalEvents
                    case .lift: (events / weight) / (totalEvents / total)
                    default: (cumulativeEvents / totalEvents) / (cumulativeWeight / total)
                    }
                    XCTAssertEqual(try XCTUnwrap(rows[group + 1][1].number), cumulativeWeight / total, accuracy: 1e-12)
                    XCTAssertEqual(try XCTUnwrap(rows[group + 1][2].number), expected, accuracy: 1e-12)
                }
            }
        }
    }

    func testWeightedROCIntervalMatchesNativeVarianceWithTiedScores() throws {
        let weightedScores: [(Int, Double, Double)] = [
            (1, 0.1, 2), (1, 0.5, 0.5), (1, 0.8, 7), (1, 0.5, 3),
            (0, 0.1, 0.25), (0, 0.4, 2), (0, 0.8, 1), (0, 0.9, 5),
        ]
        let assessments = weightedScores.enumerated().map { index, record in
            let (actual, score, weight) = record
            return CARTClassificationDiagnostics.Assessment(prediction: score >= 0.5 ? 1 : 0, leaf: index,
                                                             actual: actual, weight: weight, probabilityLoss: 0,
                                                             probabilities: [1 - score, score])
        }
        let buckets = CARTClassificationDiagnostics.buckets(assessments, event: 1)
        let roc = try XCTUnwrap(CARTClassificationDiagnostics.rocStatistics(
            buckets, assessments: assessments, event: 1, aggregateByLeaf: false
        ))
        XCTAssertEqual(roc.area, 0.26545454545454544, accuracy: 1e-12)
        XCTAssertEqual(try XCTUnwrap(roc.variance), 0.10083954837749376, accuracy: 1e-12)
        XCTAssertEqual(try XCTUnwrap(roc.interval).lowerBound, 0)
        XCTAssertEqual(try XCTUnwrap(roc.interval).upperBound, 0.8878458794153705, accuracy: 1e-12)
    }

    func testRandomClassificationFoldsBalanceTargetRunsBeforeScoring() throws {
        let response = (0..<12).map { Cell.text($0 < 6 ? "No" : "Yes") }
        let sheet = Worksheet(id: 1, name: "Fold assignments", rowCount: 12, columns: [
            Column(id: "C1", name: "Outcome", kind: .text, values: response),
            Column(id: "C2", name: "Predictor", kind: .numeric, values: (0..<12).map { .number(Double($0)) }),
        ])
        let result = try SessionCommands.execute("""
            CTREE;
              RESPONSE C1;
              CONTINUOUS C2;
              CVTEST 3;
              RANDOMIZE 12345;
              SSAMPLE C3.
            """, workbook: Workbook(name: "Validation", sheets: [sheet]), sheetID: sheet.id)
        XCTAssertNil(result.issue)
        let ids = try XCTUnwrap(result.worksheet.columns.first { $0.id == "C3" }?.values)
        XCTAssertEqual(ids, [3, 1, 2, 3, 1, 2, 3, 1, 2, 1, 3, 2].map(Cell.number))
        for fold in 1...3 {
            let observed = zip(response, ids).filter { $0.1 == .number(Double(fold)) }.map(\.0)
            XCTAssertEqual(observed, [.text("No"), .text("No"), .text("Yes"), .text("Yes")])
        }
    }

    func testClassificationVariantsAndPredictionsSurviveReopeningOnAnotherSheet() throws {
        let source = Worksheet(id: 1, name: "Training", rowCount: 12, columns: [
            Column(id: "C1", name: "Outcome", kind: .text,
                   values: (0..<12).map { .text($0 < 6 ? "No" : "Yes") }),
            Column(id: "C2", name: "Score", kind: .numeric, values: (0..<12).map { .number(Double($0)) }),
            Column(id: "C3", name: "Group", kind: .text,
                   values: (0..<12).map { .text($0 < 5 ? "A" : "B") }),
        ])
        let newRows = Worksheet(id: 2, name: "New rows", rowCount: 3, columns: [
            Column(id: "C1", name: "New score", kind: .numeric, values: [.number(0), .number(10), .missing], storedRowCount: 3),
            Column(id: "C2", name: "New group", kind: .text, values: [.text("B"), .text("A"), .text("B")]),
        ])
        let initial = try SessionCommands.execute("""
            CTREE;
              RESPONSE C1;
              EVENT 'Yes';
              CATEGORICAL C3;
              CONTINUOUS C2;
              NTEST;
              SCTREES 0;
              SPCLASS C4;
              STNID 'TNodeId[0]'.
            """, workbook: Workbook(name: "Classifier", sheets: [source, newRows]), sheetID: source.id)
        XCTAssertNil(initial.issue)
        let project = SigmaProject(workbook: initial.workbook, runs: initial.reports)
        XCTAssertEqual(try SigmaProject.decode(project.encode()), project)
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appending(path: "Classifier.mpx")
        try MinitabProjectWriting.encode(project).write(to: file, options: .atomic)
        let reopened = try WorkbookReading.openProject(file)
        let restoredSheet = try XCTUnwrap(reopened.workbook.sheets.first { $0.name == newRows.name })
        XCTAssertEqual(reopened.runs.first?.cartObjectID, 1)
        let diagnosticTitles = Set(CARTClassificationCurve.allCases.map(\.rawValue))
        let originalCurves = initial.reports.first?.minitabTables?.filter { $0.title.map(diagnosticTitles.contains) == true }
        let reopenedCurves = reopened.runs.first?.minitabTables?.filter { $0.title.map(diagnosticTitles.contains) == true }
        XCTAssertEqual(reopenedCurves, originalCurves)
        let execution = try SessionCommands.execute("""
            IECTREE 1 -1.
            CTPREDICT 1 0;
              CPREDICTORS C1 C2;
              SPCLASS C3;
              SEPROB C4 C5;
              STNID C6.
            CTPREDICT 1 -1 1;
              KPREDICTORS * 'B';
              SEPROB C7 C8;
              TPREDICTION.
            """, workbook: reopened.workbook, sheetID: restoredSheet.id, availableModels: reopened.runs)
        XCTAssertNil(execution.issue)
        guard execution.issue == nil else { return }
        XCTAssertEqual(execution.worksheet.columns.first { $0.id == "C3" }?.values, [.text("No"), .text("Yes"), .text("Yes")])
        XCTAssertEqual(execution.worksheet.columns.first { $0.id == "C4" }?.values, [.number(0), .number(1), .number(1)])
        XCTAssertEqual(execution.worksheet.columns.first { $0.id == "C5" }?.values, [.number(1), .number(0), .number(0)])
        XCTAssertEqual(execution.worksheet.columns.first { $0.id == "C6" }?.values, [.number(1), .number(2), .number(2)])
        XCTAssertEqual(execution.worksheet.columns.first { $0.id == "C7" }?.values.first, .number(0.5))
        XCTAssertEqual(execution.worksheet.columns.first { $0.id == "C8" }?.values.first, .number(0.5))
        let training = try XCTUnwrap(execution.workbook.sheets.first)
        XCTAssertEqual(training.columns.first { $0.name == "TNodeId[-1]" }?.values, Array(repeating: .number(1), count: 12))
        XCTAssertEqual(execution.reports.first?.minitabTables?.last?.title, "Прогноз CART")
        let withAlternative = SigmaProject(workbook: execution.workbook, runs: reopened.runs + execution.reports)
        try MinitabProjectWriting.encode(withAlternative).write(to: file, options: .atomic)
        let reread = try WorkbookReading.openProject(file)
        let restoredAlternative = try XCTUnwrap(reread.runs.first { $0.cartPredictionReference?.offset == -1 })
        XCTAssertEqual(restoredAlternative.minitabTables?.last?.title, "Прогноз CART")
        let rejected = try SessionCommands.execute("""
            CTPREDICT 1 0;
              KPREDICTORS * 'unknown';
              SPCLASS C3.
            """, workbook: project.workbook, sheetID: newRows.id, availableModels: project.runs)
        XCTAssertNotNil(rejected.issue)
        XCTAssertEqual(rejected.workbook, project.workbook)
    }

    func testHeartDiseaseMWXReproducesPublishedRootAndSavesTheReport() throws {
        guard let path = ProcessInfo.processInfo.environment["MINITAB_CART_CLASSIFICATION_MWX"] else {
            throw XCTSkip("MINITAB_CART_CLASSIFICATION_MWX is not set")
        }
        let workbook = try WorkbookReading.read(URL(fileURLWithPath: path))
        let sheet = try XCTUnwrap(workbook.sheets.first)
        XCTAssertEqual(sheet.rowCount, 303)
        let execution = try SessionCommands.execute("""
            CTREE;
              RESPONSE C14;
              EVENT 'Yes';
              CONTINUOUS C1 C4 C5 C8 C10;
              CATEGORICAL C2 C3 C6 C7 C9 C11-C13;
              CVTEST 10;
              RANDOMIZE 12345;
              TNTYPE 3;
              TEFFECTIVE 7;
              TCRITERIA 7;
              SPCLASS C15;
              STNID C16;
              SSAMPLE C17.
            """, workbook: workbook, sheetID: sheet.id)
        XCTAssertNil(execution.issue)
        let project = try SigmaProject.decode(SigmaProject(workbook: execution.workbook, runs: execution.reports).encode())
        let tables = try XCTUnwrap(project.runs.first?.minitabTables)
        let response = try XCTUnwrap(tables.first { $0.title == "Отклик" })
        XCTAssertEqual(response.rows, [[.text("No"), .number(164), .number(0.5)], [.text("Yes"), .number(139), .number(0.5)]])
        let nodes = try XCTUnwrap(tables.first { $0.title == "Узлы дерева" })
        let root = try XCTUnwrap(nodes.rows.first)
        XCTAssertEqual(root[3], .text("Thal ∈ {Normal}"))
        let children = nodes.rows.filter { root[4...5].contains($0[0]) }
        XCTAssertEqual(children.map { $0[1] }, [.number(167), .number(136)])
        let method = try XCTUnwrap(tables.first { $0.title == "Метод" })
        XCTAssertTrue(method.rows.contains([.text("Конечных узлов"), .text("4")]))
        let summary = try XCTUnwrap(tables.first { $0.title == "Сводка модели" })
        let confusion = try XCTUnwrap(tables.first { $0.title == ClassificationErrors.confusion })
        // Native MPX /commands/1/groups/2/group.json, confusion_table and misclassification_table.
        XCTAssertEqual(confusion.rows.map { Array($0.prefix(4)) }, [
            [.text("Yes"), .number(139), .number(121), .number(18)],
            [.text("No"), .number(164), .number(42), .number(122)],
            [.text("Все"), .number(303), .number(163), .number(140)],
        ])
        XCTAssertEqual(confusion.rows.map { Array($0[5...6]) }, [[111, 28], [35, 129], [146, 157]].map { $0.map(Cell.number) })
        let originalError = try XCTUnwrap(tables.first { $0.title == ClassificationErrors.misclassification }?.rows.last)
        XCTAssertEqual(try XCTUnwrap(originalError[4].number), 0.1927969819266538, accuracy: 1e-12)
        XCTAssertEqual(try XCTUnwrap(originalError[7].number), 0.20742674153360238, accuracy: 1e-12)
        let candidates = try XCTUnwrap(tables.first { $0.title == "Выбор дерева" })
        let costPlot = try XCTUnwrap(project.runs.first?.cartClassificationCostPlot?.xy)
        XCTAssertEqual(costPlot.referenceX, 4)
        let validation = try XCTUnwrap(costPlot.series.first)
        XCTAssertEqual(validation.label, "Проверка")
        XCTAssertEqual(validation.points.map(\.x), [2, 4, 6, 7, 10, 11, 14, 18, 19, 20, 21])
        // Validation series in HeartDiseaseBinary-ModelOps.MPX, /commands/1/graphs/3/graph.json.
        let nativeCosts = [0.5549657834707844, 0.41485348306720476, 0.3970433409370065, 0.39094577996139673,
                           0.4541147569749079, 0.4480171959992981, 0.4480171959992981, 0.4508247060887875,
                           0.4641165116687138, 0.4713107562730303, 0.49070012282856645]
        for (point, expected) in zip(validation.points, nativeCosts) {
            XCTAssertEqual(point.y, expected, accuracy: 1e-12)
        }
        func rows(_ table: MinitabProjectTable) -> String { table.rows.map { $0.map(\.text).joined(separator: " | ") }.joined(separator: "; ") }
        let importance = try XCTUnwrap(tables.first { $0.title == "Важность предикторов" })
        XCTAssertEqual(importance.rows.first, [.text("Chest Pain Type"), .number(100)])
        XCTAssertEqual(try XCTUnwrap(importance.rows[1][1].number), 94.65309757716963, accuracy: 1e-11)
        XCTAssertEqual(try XCTUnwrap(importance.rows[2][1].number), 80.44672951711985, accuracy: 1e-11)
        print("HeartDiseaseBinary CTREE \(rows(method)) / \(rows(summary)) / \(rows(confusion)) / \(rows(candidates))")
        let reference = try XCTUnwrap(project.runs.first?.cartAlternatives.first { $0.terminalNodes == 7 })
        let alternative = try SessionCommands.execute("IECTREE 1 \(reference.offset).", workbook: project.workbook,
                                                       sheetID: sheet.id, availableModels: project.runs)
        XCTAssertNil(alternative.issue)
        XCTAssertEqual(alternative.reports.first?.cartPredictionReference?.offset, reference.offset)
        XCTAssertEqual(alternative.reports.first?.cartClassificationCostPlot?.xy, costPlot)
        let alternativeTables = try XCTUnwrap(alternative.reports.first?.minitabTables)
        let alternativeNodes = try XCTUnwrap(alternativeTables.first { $0.title == "Узлы дерева" })
        XCTAssertEqual(alternativeNodes.rows.first?[4], .text("Узел 2"))
        XCTAssertEqual(alternativeNodes.rows.first?[5], .text("Узел 5"))
        let terminals = alternativeNodes.rows.filter { $0[4] == .missing }
        XCTAssertEqual(terminals.map { $0[1] }, [100, 35, 5, 27, 29, 17, 90].map(Cell.number))
        // Native seven-node tree in the published Minitab example, indexed by terminal node.
        let nativeNodeCounts = [100.0, 35, 5, 27, 29, 17, 90]
        let nativeEvents = [9.0, 5, 4, 20, 8, 13, 80]
        for (title, order) in [(CARTRegression.bestClassificationEffectivenessTitle, [1, 7, 2, 3, 6, 4, 5]),
                               (CARTRegression.worstClassificationEffectivenessTitle, [5, 4, 6, 3, 2, 7, 1])] {
            let effectiveness = try XCTUnwrap(alternativeTables.first { $0.title == title })
            XCTAssertEqual(effectiveness.rows.compactMap { $0.first?.number }, order.map(Double.init))
            for (row, node) in zip(effectiveness.rows, order) {
                let event = nativeEvents[node - 1]
                let count = nativeNodeCounts[node - 1]
                XCTAssertEqual(try XCTUnwrap(row[1].number), 100 * count / 303, accuracy: 1e-12)
                XCTAssertEqual(try XCTUnwrap(row[2].number), event / count, accuracy: 1e-12)
                XCTAssertEqual(try XCTUnwrap(row[3].number), (count - event) / count, accuracy: 1e-12)
                XCTAssertEqual(try XCTUnwrap(row[4].number), event / (count - event), accuracy: 1e-12)
            }
            print("HeartDiseaseBinary \(title): \(rows(effectiveness))")
        }
        let bestCriteria = try XCTUnwrap(alternativeTables.first { $0.title == CARTRegression.bestTerminalCriteriaTitle })
        XCTAssertEqual(bestCriteria.rows.first, [.number(1), .text("No"), .text("Thal ∈ {Normal} и Chest Pain Type ∈ {2, 3}")])
        let worstCriteria = try XCTUnwrap(alternativeTables.first { $0.title == CARTRegression.worstTerminalCriteriaTitle })
        XCTAssertEqual(worstCriteria.rows.first, [.number(5), .text("No"),
                                                 .text("Thal ∈ {Fixed, Reversible} и Chest Pain Type ∈ {1, 2, 3} и Major Vessels ∈ {0, 4}")])
        let alternativeSummary = try XCTUnwrap(alternativeTables.first { $0.title == "Сводка модели" })
        let alternativeConfusion = try XCTUnwrap(alternativeTables.first { $0.title == ClassificationErrors.confusion })
        XCTAssertEqual(alternativeConfusion.rows.map { Array($0.prefix(4)) }, [
            [.text("Yes"), .number(139), .number(117), .number(22)],
            [.text("No"), .number(164), .number(22), .number(142)],
            [.text("Все"), .number(303), .number(139), .number(164)],
        ])
        XCTAssertEqual(alternativeConfusion.rows.map { Array($0[5...6]) }, [[105, 34], [24, 140], [129, 174]].map { $0.map(Cell.number) })
        let rates = try XCTUnwrap(alternativeTables.first { $0.title == ClassificationErrors.statistics })
        let expectedRates = [(117.0 / 139, 105.0 / 139), (22.0 / 164, 24.0 / 164),
                             (22.0 / 139, 34.0 / 139), (142.0 / 164, 140.0 / 164)]
        XCTAssertEqual(rates.rows.count, expectedRates.count)
        for (row, (training, validation)) in zip(rates.rows, expectedRates) {
            XCTAssertEqual(try XCTUnwrap(row[1].number), 100 * training, accuracy: 1e-12)
            XCTAssertEqual(try XCTUnwrap(row[2].number), 100 * validation, accuracy: 1e-12)
        }
        let errors = try XCTUnwrap(alternativeTables.first { $0.title == ClassificationErrors.misclassification })
        let allErrors = try XCTUnwrap(errors.rows.last)
        XCTAssertEqual(allErrors[2], .number(44))
        XCTAssertEqual(allErrors[5], .number(58))
        XCTAssertEqual(try XCTUnwrap(allErrors[4].number), (22.0 / 139 + 22.0 / 164) / 2, accuracy: 1e-12)
        XCTAssertEqual(try XCTUnwrap(allErrors[7].number), (34.0 / 139 + 24.0 / 164) / 2, accuracy: 1e-12)
        XCTAssertEqual(try XCTUnwrap(alternativeSummary.rows.first?[1].number), 0.2924, accuracy: 0.00005)
        XCTAssertEqual(try XCTUnwrap(alternativeSummary.rows.first?[2].number), 0.3909, accuracy: 0.00005)
        let alternativeImportance = try XCTUnwrap(alternativeTables.first { $0.title == "Важность предикторов" })
        XCTAssertEqual(alternativeImportance.rows.first, [.text("Chest Pain Type"), .number(100)])
        XCTAssertEqual(try XCTUnwrap(alternativeImportance.rows[1][1].number), 86.54977938324245, accuracy: 1e-11)
        let restECG = try XCTUnwrap(alternativeImportance.rows.first { $0[0] == .text("Rest ECG") })
        XCTAssertEqual(try XCTUnwrap(restECG[1].number), 4.025702025186785, accuracy: 1e-11)
        print("HeartDiseaseBinary IECTREE 1 \(reference.offset) · 7 nodes / \(rows(alternativeSummary)) / \(rows(alternativeConfusion))")
        let logLoss = try XCTUnwrap(alternativeSummary.rows.first { $0.first == .text("Среднее отрицательное логарифмическое правдоподобие") })
        XCTAssertEqual(try XCTUnwrap(logLoss[1].number), 0.3971, accuracy: 0.00005)
        XCTAssertEqual(try XCTUnwrap(logLoss[2].number), 0.5094, accuracy: 0.00005)
        let auc = try XCTUnwrap(alternativeSummary.rows.first { $0.first == .text("ROC AUC") })
        XCTAssertEqual(try XCTUnwrap(auc[1].number), 0.8861, accuracy: 0.00005)
        XCTAssertEqual(try XCTUnwrap(auc[2].number), 0.8200, accuracy: 0.00005)
        let interval = try XCTUnwrap(alternativeSummary.rows.first { $0.first == .text("95% ДИ ROC AUC") })
        let intervalFormat = FloatingPointFormatStyle<Double>.number.precision(.fractionLength(4)).grouping(.never)
        XCTAssertEqual(interval[1], .text("\(0.5590.formatted(intervalFormat)) … \(1.0.formatted(intervalFormat))"))
        XCTAssertEqual(interval[2], .text("\(0.7702.formatted(intervalFormat)) … \(0.8697.formatted(intervalFormat))"))
        let lift = try XCTUnwrap(alternativeSummary.rows.first { $0.first == .text("Lift (10%)") })
        XCTAssertEqual(try XCTUnwrap(lift[1].number), 1.9376, accuracy: 0.00005)
        XCTAssertEqual(try XCTUnwrap(lift[2].number), 1.8165, accuracy: 0.00005)
        XCTAssertEqual(project.workbook.sheets.first?.columns.last?.values.filter { $0 != .missing }.count, 303)
        let foldIDs = try XCTUnwrap(project.workbook.sheets.first?.columns.last?.values)
        let foldBytes = try foldIDs.map { try XCTUnwrap($0.number.flatMap(UInt8.init(exactly:))) }
        let digest = SHA256.hash(data: Data(foldBytes)).map { String(format: "%02x", $0) }.joined()
        // Reference from CreateTheBins in MtbCore.dll with RANDOMIZE 12345 and ten folds.
        XCTAssertEqual(digest, "003089e9fcfd4e7d568f91070d8d2d3c2ac6ba8b94fea596c7869b82e56641a1")
    }

    func testCTREEChartsHonorRequestsAndSurviveReopening() throws {
        let workbook = try DelimitedWorkbook.read(Data("Class,Signal,Constant\nNo,0,1\nNo,1,1\nYes,2,1\nYes,3,1".utf8),
                                                   name: "Importance")
        let sheet = try XCTUnwrap(workbook.sheets.first)
        let command = "CTREE;\nRESPONSE C1;\nCONTINUOUS C2 C3;\nNTEST;\nNOSPLIT 4;\nNOTERMINAL 2"
        let defaults = try SessionCommands.execute(command + ".", workbook: workbook, sheetID: sheet.id)
        XCTAssertNil(defaults.issue)
        XCTAssertEqual(defaults.reports.first?.cartClassificationImportancePlot?.bars?.categories, ["Signal"])

        let explicit = try SessionCommands.execute(command + ";\nNODEFAULT;\nGIMPORTANCE 0;\nGCOST.", workbook: workbook, sheetID: sheet.id)
        XCTAssertNil(explicit.issue)
        let run = try XCTUnwrap(explicit.reports.first)
        let chart = try XCTUnwrap(run.cartClassificationImportancePlot?.bars)
        let cost = try XCTUnwrap(run.cartClassificationCostPlot?.xy)
        XCTAssertEqual(cost.referenceX, 2)
        XCTAssertEqual(cost.series.first?.label, "Обучение")
        XCTAssertEqual(cost.series.first?.points, [.init(x: 2, y: 0)])
        XCTAssertEqual(chart.categories, ["Signal", "Constant"])
        XCTAssertEqual(chart.values, [[100, 0]])
        let suppressed = try SessionCommands.execute(command + ";\nNODEFAULT.", workbook: workbook, sheetID: sheet.id)
        XCTAssertNil(suppressed.issue)
        XCTAssertNil(suppressed.reports.first?.cartClassificationImportancePlot)
        XCTAssertNil(suppressed.reports.first?.cartClassificationCostPlot)
        let invalid = try SessionCommands.execute(command + ";\nGIMPORTANCE 101.", workbook: workbook, sheetID: sheet.id)
        XCTAssertNotNil(invalid.issue)

        let project = try SigmaProject.decode(SigmaProject(workbook: explicit.workbook, runs: [run]).encode())
        XCTAssertEqual(project.runs.first?.cartClassificationImportancePlot?.bars, chart)
        let result = try SessionCommands.execute("IECTREE 1 0.", workbook: project.workbook, sheetID: sheet.id,
                                                 availableModels: project.runs)
        XCTAssertNil(result.issue)
        XCTAssertEqual(result.reports.first?.cartClassificationImportancePlot?.bars, chart)
        XCTAssertEqual(result.reports.first?.cartClassificationCostPlot?.xy, cost)
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("Importance.mpx")
        try MinitabProjectWriting.encode(SigmaProject(workbook: result.workbook, runs: project.runs + result.reports))
            .write(to: url, options: .atomic)
        let roundTrip = try WorkbookReading.openProject(url)
        for expected in project.runs + result.reports {
            let reopened = roundTrip.runs.first { $0.id == expected.id }
            XCTAssertEqual(reopened?.cartClassificationImportancePlot?.bars, chart)
            XCTAssertEqual(reopened?.cartClassificationCostPlot?.xy, cost)
        }
    }

    func testCTREESeparatesWeightedConfusionAndMisclassificationReports() throws {
        let csv = "Outcome,Score,Weight,Split\nNo,0,0.5,Train\nYes,1,0.2,Train\nYes,2,0.2,Train\nNo,3,0.7,Check\nYes,4,0.9,Check"
        let workbook = try DelimitedWorkbook.read(Data(csv.utf8), name: "Weighted reports")
        let sheet = try XCTUnwrap(workbook.sheets.first)
        let command = "CTREE;\nRESPONSE C1;\nEVENT 'Yes';\nCONTINUOUS C2;\nWEIGHT C3;\nTEST C4 'Check';\nPRIOR 0.6 0.4;\nNLIMIT 1;\nNODEFAULT"
        let confusion = try SessionCommands.execute(command + ";\nTCONFUSION;\nTPOSITIVE;\nFNEGATIVE.", workbook: workbook, sheetID: sheet.id)
        XCTAssertNil(confusion.issue)
        let tables = try XCTUnwrap(confusion.reports.first?.minitabTables)
        XCTAssertEqual(tables.map(\.title), ["Матрица ошибок", "Показатели матрицы ошибок"])
        let totalsRow = try XCTUnwrap(tables.first?.rows.last)
        XCTAssertEqual(Array(totalsRow.prefix(4)), [.text("Все"), .number(1), .number(0), .number(1)])
        XCTAssertEqual(Array(totalsRow[5...7]), [.number(2), .number(0), .number(2)])
        XCTAssertEqual(try XCTUnwrap(totalsRow[4].number), 100 * (0.5 / 0.9), accuracy: 1e-12)
        XCTAssertEqual(try XCTUnwrap(totalsRow[8].number), 100 * (0.7 / 1.6), accuracy: 1e-12)
        XCTAssertEqual(tables.last?.rows.map { $0.dropFirst() }, [[.number(0), .number(0)], [.number(100), .number(100)]])

        let errors = try SessionCommands.execute(command + ";\nTMISSCLASS.", workbook: workbook, sheetID: sheet.id)
        XCTAssertNil(errors.issue)
        let report = try XCTUnwrap(errors.reports.first?.minitabTables)
        XCTAssertEqual(report.map(\.title), ["Заданные стоимости ошибок", "Ошибки классификации"])
        let totals = try XCTUnwrap(report.last?.rows.last)
        XCTAssertEqual(try XCTUnwrap(totals[3].number), 100 * (0.4 / 0.9), accuracy: 1e-12)
        XCTAssertEqual(try XCTUnwrap(totals[7].number), 100 * (0.9 / 1.6), accuracy: 1e-12)
        XCTAssertEqual(try XCTUnwrap(totals[8].number), 0.4, accuracy: 1e-12)
    }

    func testCTREETerminalReportsRankBinaryNodesByWeightWhenPurityTies() throws {
        let workbook = try DelimitedWorkbook.read(Data("Outcome,Score,Weight\nNo,0,1\nNo,1,1\nYes,2,4\nYes,3,2".utf8), name: "Terminal reports")
        let sheet = try XCTUnwrap(workbook.sheets.first)
        let command = """
            CTREE;
              RESPONSE C1;
              EVENT 'Yes';
              CONTINUOUS C2;
              WEIGHT C3;
              NTEST;
              NOSPLIT 2;
              NOTERMINAL 1;
              NLIMIT 2;
              NODEFAULT;
              TNTYPE 3;
              TEFFECTIVE 1;
              TCRITERIA 2.
            """
        let outcome = try SessionCommands.execute(command, workbook: workbook, sheetID: sheet.id)
        XCTAssertNil(outcome.issue)
        let report = try XCTUnwrap(outcome.reports.first)
        let tables = try XCTUnwrap(report.minitabTables)
        XCTAssertEqual(tables.map { $0.rows.count }, [1, 2, 1, 2])
        guard tables.count == 4 else { return }
        XCTAssertEqual(tables[0].rows.first, [.number(2), .number(75), .number(1), .number(0), .missing])
        XCTAssertEqual(tables[2].rows, tables[0].rows)
        XCTAssertEqual(tables[1].rows, [
            [.number(2), .text("Yes"), .text("Score > \(Cell.number(1.5).text)")],
            [.number(1), .text("No"), .text("Score ≤ \(Cell.number(1.5).text)")],
        ])
        let project = try SigmaProject.decode(SigmaProject(workbook: workbook, runs: [report]).encode())
        let alternate = try SessionCommands.execute("IECTREE 1 -1.", workbook: project.workbook, sheetID: sheet.id, availableModels: project.runs)
        XCTAssertNil(alternate.issue)
        let alternateTables = try XCTUnwrap(alternate.reports.first?.minitabTables)
        let effectiveness = alternateTables.first { $0.title == tables[0].title }
        XCTAssertEqual(effectiveness?.rows.first, [.number(1), .number(100), .number(0.75), .number(0.25), .number(3)])
        XCTAssertEqual(alternateTables.first { $0.title == tables[1].title }?.rows.first?.last, .text("Все наблюдения"))
    }

    func testCTREETerminalReportsUseObservedProbabilitiesForEachClass() throws {
        let workbook = try DelimitedWorkbook.read(Data("Outcome,Score,Weight\nA,0,1\nB,1,2\nC,2,3".utf8), name: "Multinomial terminal reports")
        let sheet = try XCTUnwrap(workbook.sheets.first)
        let result = try SessionCommands.execute("""
            CTREE;
              RESPONSE C1;
              CONTINUOUS C2;
              WEIGHT C3;
              NTEST;
              EPRIOR;
              NLIMIT 1;
              NODEFAULT;
              TEFFECTIVE;
              TCRITERIA.
            """, workbook: workbook, sheetID: sheet.id)
        XCTAssertNil(result.issue)
        let tables = try XCTUnwrap(result.reports.first?.minitabTables)
        XCTAssertEqual(tables.count, 6)
        let rates = tables.compactMap { table in
            table.rows.first.flatMap { $0.count == 5 ? $0[2].number : nil }
        }
        XCTAssertEqual(rates.count, 3)
        for (rate, expected) in zip(rates, [1.0 / 6, 1.0 / 3, 0.5]) {
            XCTAssertEqual(rate, expected, accuracy: 1e-12)
        }
    }

    func testCTREEGrowsAndStoresBinaryClassesAndProbabilities() throws {
        let sheet = Worksheet(id: 1, name: "Training", rowCount: 7, columns: [
            Column(id: "C1", name: "Outcome", kind: .text,
                   values: [.text("No"), .text("No"), .text("No"), .text("Yes"), .text("Yes"), .text("Yes"), .missing]),
            Column(id: "C2", name: "Score", kind: .numeric, values: [0, 0, 1, 2, 3, 3, 10].map(Cell.number)),
        ])
        let result = try SessionCommands.execute("""
            CTREE;
              RESPONSE C1;
              EVENT 'Yes';
              CONTINUOUS C2;
              GINI;
              NTEST;
              NOSPLIT 4;
              NOTERMINAL 2;
              NLIMIT 2;
              SPCLASS C3;
              STNID C4;
              SEPROB C5 C6.
            """, workbook: Workbook(name: "Classification", sheets: [sheet]), sheetID: sheet.id)
        XCTAssertNil(result.issue)
        guard result.issue == nil else { return }
        XCTAssertEqual(result.worksheet.columns.dropFirst(2).map(\.values), [
            sheet.columns[0].values,
            [1, 1, 1, 2, 2, 2].map(Cell.number) + [.missing],
            [0, 0, 0, 1, 1, 1].map(Cell.number) + [.missing],
            [1, 1, 1, 0, 0, 0].map(Cell.number) + [.missing],
        ])
        let report = try XCTUnwrap(result.reports.first)
        XCTAssertEqual(report.minitabCommandLines?.first, "CTREE;")
        XCTAssertFalse(try XCTUnwrap(report.minitabTables).isEmpty)
    }

    func testCTREEUsesCategoricalSplitsAndKeepsHoldoutRowsOutOfTraining() throws {
        let actual = ([1.0, 1, 1, 2, 2, 2, 3, 3, 3, 1, 2, 3]).map(Cell.number)
        let category = ["A", "A", "A", "B", "B", "B", "C", "C", "C", "A", "B", "C"].map(Cell.text)
        let partition = Array(repeating: Cell.text("learn"), count: 9) + Array(repeating: .text("check"), count: 3)
        let sheet = Worksheet(id: 1, name: "Three classes", rowCount: 12, columns: [
            Column(id: "C1", name: "Outcome", kind: .numeric, values: actual),
            Column(id: "C2", name: "Group", kind: .text, values: category),
            Column(id: "C3", name: "Partition", kind: .text, values: partition),
        ])
        let result = try SessionCommands.execute("""
            CTREE;
              RESPONSE C1;
              CATEGORICAL C2;
              FPRIOR;
              TEST C3 'check';
              NOSPLIT 4;
              NOTERMINAL 2;
              SPCLASS C4;
              SSAMPLE C5.
            """, workbook: Workbook(name: "Holdout", sheets: [sheet]), sheetID: sheet.id)
        XCTAssertNil(result.issue)
        XCTAssertEqual(result.worksheet.columns.dropFirst(3).first?.values, actual)
        XCTAssertEqual(result.worksheet.columns.last?.values.suffix(3), [.text("Test"), .text("Test"), .text("Test")])
        let tables = try XCTUnwrap(result.reports.first?.minitabTables)
        let confusion = try XCTUnwrap(tables.first { $0.title == ClassificationErrors.confusion })
        for (index, row) in confusion.rows.prefix(3).enumerated() {
            XCTAssertEqual(row[index + 2], .number(3))
            XCTAssertEqual(row[index + 7], .number(1))
        }
        XCTAssertFalse(tables.contains { $0.title == ClassificationErrors.statistics })
        let predictions = try SessionCommands.execute("""
            CTPREDICT 1 0;
              CPREDICTORS C2.
            """, workbook: result.workbook, sheetID: sheet.id, availableModels: result.reports)
        XCTAssertNil(predictions.issue)
        let stored = predictions.worksheet.columns.suffix(5)
        XCTAssertEqual(stored.map(\.name), ["TNodeId[0]", "TClass[0]", "PClass[0](1)", "PClass[0](2)", "PClass[0](3)"])
    }
}
