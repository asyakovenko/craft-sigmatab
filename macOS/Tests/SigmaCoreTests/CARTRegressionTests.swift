import Foundation
import XCTest
@testable import SigmaCore

final class CARTRegressionTests: XCTestCase {
    func testRTPREDICTScoresNewSheetUsingTheReopenedTreeAndSurrogates() throws {
        let source = Worksheet(id: 1, name: "Training", rowCount: 12, columns: [
            Column(id: "C1", name: "Y", kind: .numeric, values: (0..<12).map { .number($0 < 6 ? 0 : 10) }),
            Column(id: "C2", name: "X", kind: .numeric, values: (0..<12).map { .number(Double($0)) }),
            Column(id: "C3", name: "Group", kind: .text,
                   values: (0..<12).map { .text($0 < 5 ? "A" : "B") }),
        ])
        let incoming = Worksheet(id: 2, name: "New rows", rowCount: 4, columns: [
            Column(id: "C1", name: "New X", kind: .numeric, values: [.number(0), .number(9), .missing, .missing],
                   storedRowCount: 4),
            Column(id: "C2", name: "New group", kind: .text, values: [.text("B"), .text("A"), .text("B"), .text("A")]),
        ])
        let workbook = Workbook(name: "Prediction", sheets: [source, incoming])
        let initial = try SessionCommands.execute("""
            RTREE;
              RESPONSE C1;
              CATEGORICAL C3;
              CONTINUOUS C2;
              NTEST;
              NLIMIT 2.
            """, workbook: workbook, sheetID: source.id)
        XCTAssertNil(initial.issue)
        let project = try SigmaProject.decode(SigmaProject(workbook: initial.workbook, runs: initial.reports).encode())
        let scored = try SessionCommands.execute("""
            RTPREDICT 1 0;
              CPREDICTORS C1 C2;
              SPCLASS C3;
              STNID C4.
            RTPREDICT 1 -1;
              KPREDICTORS * 'B';
              SPCLASS C5;
              STNID C6.
            RTPREDICT 1 0 1;
              KPREDICTORS * 'A';
              TPREDICTION.
            """, workbook: project.workbook, sheetID: incoming.id, availableModels: project.runs)
        XCTAssertNil(scored.issue)
        XCTAssertEqual(scored.worksheet.columns.first { $0.id == "C3" }?.values, [.number(0), .number(10), .number(10), .number(0)])
        XCTAssertEqual(scored.worksheet.columns.first { $0.id == "C4" }?.values, [.number(2), .number(3), .number(3), .number(2)])
        XCTAssertEqual(try XCTUnwrap(scored.worksheet.columns.first { $0.id == "C5" }?.values.first?.number),
                       5, accuracy: 1e-12)
        XCTAssertEqual(scored.worksheet.columns.first { $0.id == "C6" }?.values.first, .number(1))
        XCTAssertEqual(scored.workbook.sheets.first, source)
        XCTAssertEqual(scored.reports.count, 1)
        let updated = try XCTUnwrap(scored.updatedReports.first)
        XCTAssertEqual(updated.id, project.runs.first?.id)
        XCTAssertEqual(updated.minitabTables?.last?.rows.first, [.missing, .text("A"), .number(2), .number(0)])
        let unmatched = try SessionCommands.execute("""
            RTPREDICT 1 0;
              KPREDICTORS * 'Unknown';
              SPCLASS C3.
            """, workbook: project.workbook, sheetID: incoming.id, availableModels: project.runs)
        XCTAssertNotNil(unmatched.issue)
        XCTAssertEqual(unmatched.workbook, project.workbook)
    }

    func testRTPREDICTDistinguishesKnownCategoriesAbsentFromANodeAndMissingCells() throws {
        let response = [0.0, 0, 10, 10, 10, 10, 100, 100, 100, 100]
        let groups = ["A", "A", "B", "B", "B", "B", "A", "B", "C", "C"]
        let source = Worksheet(id: 1, name: "Training", rowCount: response.count, columns: [
            Column(id: "C1", name: "Y", kind: .numeric, values: response.map(Cell.number)),
            Column(id: "C2", name: "Segment", kind: .numeric, values: response.indices.map { .number($0 < 6 ? 0 : 1) }),
            Column(id: "C3", name: "Group", kind: .text, values: groups.map(Cell.text)),
        ])
        let prediction = Worksheet(id: 2, name: "Prediction", rowCount: 2, columns: [
            Column(id: "C1", name: "Segment", kind: .numeric, values: [.number(0), .number(0)]),
            Column(id: "C2", name: "Group", kind: .text, values: [.missing, .text("C")]),
        ])
        let workbook = Workbook(name: "Categories", sheets: [source, prediction])
        let fit = try SessionCommands.execute("""
            RTREE;
              RESPONSE C1;
              CONTINUOUS C2;
              CATEGORICAL C3;
              NTEST;
              NOSPLIT 4;
              NOTERMINAL 2;
              NLIMIT 3.
            """, workbook: workbook, sheetID: source.id)
        XCTAssertNil(fit.issue)
        let project = try SigmaProject.decode(SigmaProject(workbook: fit.workbook, runs: fit.reports).encode())
        let result = try SessionCommands.execute("""
            RTPREDICT 1 0;
              CPREDICTORS C1 C2;
              SPCLASS C3.
            """, workbook: project.workbook, sheetID: prediction.id, availableModels: project.runs)
        XCTAssertNil(result.issue)
        XCTAssertEqual(result.worksheet.columns.last?.values, [.number(10), .number(0)])
    }

    func testRTPREDICTRoutesKnownUnobservedLevelsThroughCategoricalSurrogates() throws {
        let response = [0.0, 0, 0, 10, 10, 10, 10, 10, 100, 100, 100, 100]
        let groups = ["A", "A", "A", "A", "B", "B", "B", "B", "A", "B", "C", "C"]
        let split = [0.0, 0, 0, 1, 1, 1, 1, 1, 1, 0, 1, 0]
        let sheet = Worksheet(id: 1, name: "Training", rowCount: response.count, columns: [
            Column(id: "C1", name: "Y", kind: .numeric, values: response.map(Cell.number)),
            Column(id: "C2", name: "Segment", kind: .numeric, values: response.indices.map { .number($0 < 8 ? 0 : 1) }),
            Column(id: "C3", name: "Split", kind: .numeric, values: split.map(Cell.number)),
            Column(id: "C4", name: "Group", kind: .text, values: groups.map(Cell.text)),
        ])
        let workbook = Workbook(name: "Surrogate categories", sheets: [sheet])
        let fit = try SessionCommands.execute("""
            RTREE;
              RESPONSE C1;
              CONTINUOUS C2 C3;
              CATEGORICAL C4;
              NTEST;
              NOSPLIT 4;
              NOTERMINAL 2;
              NLIMIT 3.
            """, workbook: workbook, sheetID: sheet.id)
        XCTAssertNil(fit.issue)
        let project = try SigmaProject.decode(SigmaProject(workbook: fit.workbook, runs: fit.reports).encode())
        let prediction = try SessionCommands.execute("""
            RTPREDICT 1 0;
              KPREDICTORS 0 * 'C';
              KPREDICTORS 0 * *;
              SPCLASS C5.
            """, workbook: project.workbook, sheetID: sheet.id, availableModels: project.runs)
        XCTAssertNil(prediction.issue)
        XCTAssertEqual(prediction.worksheet.columns.last?.values.prefix(2), [.number(0), .number(10)])
    }

    func testRTPREDICTRestoresTheOrderOfUnusedPredictorsInOlderProjects() throws {
        let sheet = Worksheet(id: 1, name: "Training", rowCount: 12, columns: [
            Column(id: "C1", name: "Y", kind: .numeric, values: (0..<12).map { .number($0 < 6 ? 0 : 10) }),
            Column(id: "C2", name: "X", kind: .numeric, values: (0..<12).map { .number(Double($0)) }),
            Column(id: "C3", name: "Unused", kind: .text, values: Array(repeating: .text("A"), count: 12)),
        ])
        let book = Workbook(name: "Legacy", sheets: [sheet])
        let fit = try SessionCommands.execute("""
            RTREE;
              RESPONSE C1;
              CATE C3;
              CONT C2;
              NTEST.
            """, workbook: book, sheetID: sheet.id)
        XCTAssertNil(fit.issue)
        let data = try SigmaProject(workbook: book, runs: fit.reports).encode()
        var archive = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        var runs = try XCTUnwrap(archive["runs"] as? [[String: Any]])
        var treeArchive = try XCTUnwrap(runs[0]["cartArchive"] as? [String: Any])
        var tree = try XCTUnwrap(treeArchive["tree"] as? [String: Any])
        var sequence = try XCTUnwrap(tree["_0"] as? [String: Any])
        XCTAssertNotNil(sequence.removeValue(forKey: "predictorProfile"))
        sequence.removeValue(forKey: "routesUnobservedCategoriesLeft")
        tree["_0"] = sequence
        treeArchive["tree"] = tree
        runs[0]["cartArchive"] = treeArchive
        archive["runs"] = runs
        let reopened = try SigmaProject.decode(JSONSerialization.data(withJSONObject: archive))
        let result = try SessionCommands.execute("""
            RTPREDICT 1 0;
              KPREDICTORS 9 'A';
              SPCLASS C4.
            """, workbook: reopened.workbook, sheetID: sheet.id, availableModels: reopened.runs)
        XCTAssertNil(result.issue)
        XCTAssertEqual(result.worksheet.columns.last?.values.first, .number(10))
    }

    func testAlternativeTreeUsesTheStoredSequenceAfterReopeningTheProject() throws {
        let x = (0..<6).map { Cell.number(Double($0)) }
        let y = [0.0, 0, 5, 5, 20, 20].map(Cell.number)
        let source = Worksheet(id: 1, name: "Source", rowCount: x.count, columns: [
            Column(id: "C1", name: "Y", kind: .numeric, values: y),
            Column(id: "C2", name: "X", kind: .numeric, values: x),
        ])
        let initial = try SessionCommands.execute("""
            RTREE;
              RESPONSE C1;
              CONTINUOUS C2;
              NTEST;
              NOSPLIT 4;
              NOTERMINAL 2;
              SRTREES 0;
              SFIT 'Fit'.
            """, workbook: Workbook(name: source.name, sheets: [source]), sheetID: source.id)
        XCTAssertNil(initial.issue)
        let project = try SigmaProject.decode(SigmaProject(workbook: initial.workbook, runs: initial.reports).encode())
        var workbook = project.workbook
        let otherID = try workbook.addSheet(name: "Other", columns: [])
        let selected = try SessionCommands.execute("IERTREE 1 -1.", workbook: workbook, sheetID: otherID,
                                                   availableModels: project.runs)
        XCTAssertNil(selected.issue)
        XCTAssertEqual(selected.worksheet.id, otherID)
        let updated = try XCTUnwrap(selected.workbook.sheets.first { $0.id == source.id })
        XCTAssertEqual(updated.columns.first { $0.name == "Fit" }?.values, y)
        XCTAssertEqual(updated.columns.first { $0.name == "Fit[-1]" }?.values,
                       [2.5, 2.5, 2.5, 2.5, 20, 20].map(Cell.number))
        let report = try XCTUnwrap(selected.reports.first)
        let tree = try XCTUnwrap(report.minitabTables?.first { $0.title == "Узлы дерева" })
        XCTAssertEqual(tree.rows.count, 3)
        XCTAssertEqual(report.worksheetID, source.id)
        let unavailable = try SessionCommands.execute("IERTREE 1 1.", workbook: workbook, sheetID: otherID,
                                                      availableModels: project.runs)
        XCTAssertNotNil(unavailable.issue)
        XCTAssertEqual(unavailable.workbook, workbook)
    }

    func testRTREEFitsTwoLeavesAndSavesTheWorksheetAndReport() throws {
        let x = (0..<20).map { Cell.number(Double($0)) }
        let y = (0..<20).map { Cell.number($0 < 10 ? 2 : 9) }
        let sheet = Worksheet(id: 1, name: "Example", rowCount: x.count, columns: [
            Column(id: "C1", name: "Y", kind: .numeric, values: y),
            Column(id: "C2", name: "X", kind: .numeric, values: x),
        ])
        let result = try SessionCommands.execute("""
            RTREE;
              RESPONSE C1;
              CONTINUOUS C2;
              NTEST;
              NOSPLIT 4;
              NOTERMINAL 3;
              NLIMIT 2;
              SFIT C3;
              STNID C4.
            """, workbook: Workbook(name: sheet.name, sheets: [sheet]), sheetID: sheet.id)
        XCTAssertNil(result.issue)
        let report = try XCTUnwrap(result.reports.first)
        XCTAssertEqual(result.worksheet.columns.first { $0.id == "C3" }?.values, y)
        XCTAssertEqual(result.worksheet.columns.first { $0.id == "C4" }?.values,
                       (0..<20).map { .number($0 < 10 ? 2 : 3) })
        let tree = try XCTUnwrap(report.minitabTables?.first { $0.title == "Узлы дерева" })
        XCTAssertTrue(tree.rows.first?.contains(.text("X ≤ 9.5")) == true)
        let project = SigmaProject(workbook: result.workbook, runs: [report])
        XCTAssertEqual(try SigmaProject.decode(project.encode()), project)
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appending(path: "CART.mpx")
        try MinitabProjectWriting.encode(project).write(to: file, options: .atomic)
        let reopened = try WorkbookReading.openProject(file)
        XCTAssertEqual(reopened.workbook.sheets.first?.columns.map(\.values), result.worksheet.columns.map(\.values))
        XCTAssertTrue(reopened.runs.flatMap { $0.minitabTables ?? [] }.contains { $0.title == "Узлы дерева" })
    }

    func testWeightedLADUsesCategoricalSplitAndSurrogatesWithCrossValidation() throws {
        let rows = Array(0..<24)
        let categories = rows.map { i -> Cell in
            if i == 13 { return .missing }
            return .text(i < 12 ? "A" : "B")
        }
        let numeric = rows.map { i -> Cell in
            if [0, 1, 12, 14].contains(i) { return .missing }
            return .number(i < 12 ? 0 : 1)
        }
        let response = rows.map { Cell.number($0 < 12 ? ($0 == 2 ? 8 : 2) : 9) }
        let weights = rows.map { Cell.number($0 == 2 ? 2 : 1) }
        let folds = rows.map { Cell.number($0.isMultiple(of: 2) ? 1 : 2) }
        let sheet = Worksheet(id: 1, name: "Validation", rowCount: rows.count, columns: [
            Column(id: "C1", name: "Y", kind: .numeric, values: response),
            Column(id: "C2", name: "Group", kind: .text, values: categories),
            Column(id: "C3", name: "Code", kind: .numeric, values: numeric),
            Column(id: "C4", name: "Weight", kind: .numeric, values: weights),
            Column(id: "C5", name: "Fold", kind: .numeric, values: folds),
        ])
        let result = try SessionCommands.execute("""
            RTREE;
              RESPONSE C1;
              CATEGORICAL C2;
              CONTINUOUS C3;
              LAD;
              MINMAD;
              CVTEST C5;
              WEIGHT C4;
              SURROGATE 1;
              NLIMIT 2;
              SFIT C6;
              SSAMPLE C7.
            """, workbook: Workbook(name: sheet.name, sheets: [sheet]), sheetID: sheet.id)
        XCTAssertNil(result.issue)
        XCTAssertEqual(result.worksheet.columns.first { $0.id == "C6" }?.values,
                       rows.map { .number($0 < 12 ? 2 : 9) })
        XCTAssertEqual(result.worksheet.columns.first { $0.id == "C7" }?.values, folds)
        let report = try XCTUnwrap(result.reports.first)
        let nodes = try XCTUnwrap(report.minitabTables?.first { $0.title == "Узлы дерева" })
        XCTAssertTrue(nodes.rows.first?.contains(.text("Group ∈ {A}")) == true)
        XCTAssertEqual(nodes.rows[2][1], .number(12))
        let scores = try XCTUnwrap(report.minitabTables?.first { $0.title == "Выбор дерева" })
        XCTAssertEqual(scores.rows.first?[3], .text("Да"))
        XCTAssertEqual(scores.headers[1], "Относительное MAD проверки")
        let reference = 78.0
        let expected = 12.0 / reference
        XCTAssertEqual(try XCTUnwrap(scores.rows.first?[1].number), expected, accuracy: 1e-12)
        let variance = rows.reduce(0.0) { sum, i in
            let actual = response[i].number ?? 0
            let error = i == 2 ? 6.0 : 0
            let deviation = abs(actual - 8)
            return sum + (weights[i].number ?? 0) * pow(error - expected * deviation, 2)
        }
        XCTAssertEqual(try XCTUnwrap(scores.rows.first?[2].number), sqrt(variance) / reference, accuracy: 1e-12)
        let point = try XCTUnwrap(report.cartRegressionFitPlot?.xy?.series.first?.points.first)
        XCTAssertEqual(point.y, expected, accuracy: 1e-12)
    }

    func testSurrogateAgreementAccountsForMissingPredictorValues() throws {
        let response = Array(repeating: 0.0, count: 6) + Array(repeating: 10.0, count: 7)
        let primary = Array(repeating: Cell.text("A"), count: 6) + Array(repeating: .text("B"), count: 6) + [.missing]
        let sparse: [Cell] = [.text("A"), .missing, .missing, .missing, .missing, .missing,
                              .text("B"), .missing, .missing, .missing, .missing, .missing, .text("A")]
        let dense = Array(repeating: Cell.text("A"), count: 5) + Array(repeating: .text("B"), count: 8)
        let sheet = Worksheet(id: 1, name: "Surrogates", rowCount: response.count, columns: [
            Column(id: "C1", name: "Y", kind: .numeric, values: response.map(Cell.number)),
            Column(id: "C2", name: "Primary", kind: .text, values: primary),
            Column(id: "C3", name: "Sparse", kind: .text, values: sparse),
            Column(id: "C4", name: "Dense", kind: .text, values: dense),
        ])
        let result = try SessionCommands.execute("""
            RTREE;
              RESPONSE C1;
              CATEGORICAL C2 C3 C4;
              NTEST;
              NOSPLIT 4;
              NOTERMINAL 2;
              SURROGATE 1;
              NLIMIT 2;
              SFIT C5.
            """, workbook: Workbook(name: sheet.name, sheets: [sheet]), sheetID: sheet.id)
        XCTAssertNil(result.issue)
        let nodes = try XCTUnwrap(result.reports.first?.minitabTables?.first { $0.title == "Узлы дерева" })
        XCTAssertTrue(nodes.rows.first?.contains(.text("Primary ∈ {A}")) == true)
        XCTAssertEqual(result.worksheet.columns.first { $0.id == "C5" }?.values, response.map(Cell.number))
    }

    func testContinuousSurrogateUsesFullPrimaryBranchWeights() throws {
        let response = Array(repeating: 0.0, count: 6) + Array(repeating: 10.0, count: 7)
        let primary = Array(repeating: Cell.text("A"), count: 6) + Array(repeating: .text("B"), count: 6) + [.missing]
        let surrogate: [Cell] = [.number(1), .number(2)] + Array(repeating: .missing, count: 10) + [.number(2)]
        let sheet = Worksheet(id: 1, name: "Continuous surrogate", rowCount: response.count, columns: [
            Column(id: "C1", name: "Y", kind: .numeric, values: response.map(Cell.number)),
            Column(id: "C2", name: "Primary", kind: .text, values: primary),
            Column(id: "C3", name: "Surrogate", kind: .numeric, values: surrogate),
        ])
        let result = try SessionCommands.execute("""
            RTREE;
              RESPONSE C1;
              CATEGORICAL C2;
              CONTINUOUS C3;
              NTEST;
              NOSPLIT 4;
              NOTERMINAL 2;
              NLIMIT 2;
              SFIT C4.
            """, workbook: Workbook(name: sheet.name, sheets: [sheet]), sheetID: sheet.id)
        XCTAssertNil(result.issue)
        XCTAssertEqual(result.worksheet.columns.last?.values, response.map(Cell.number))
    }

    func testCrossValidationPoolsHeldOutErrorsAgainstTheFullResponse() throws {
        let response: [Double] = [0, 0, 10, 10, 1, 3, 7, 9]
        let predictor: [Double] = [0, 0, 1, 1, 0, 0, 1, 1]
        let folds: [Double] = [1, 1, 1, 1, 2, 2, 2, 2]
        let sheet = Worksheet(id: 1, name: "Folds", rowCount: response.count, columns: [
            Column(id: "C1", name: "Y", kind: .numeric, values: response.map(Cell.number)),
            Column(id: "C2", name: "X", kind: .numeric, values: predictor.map(Cell.number)),
            Column(id: "C3", name: "Fold", kind: .numeric, values: folds.map(Cell.number)),
        ])
        let outcome = try SessionCommands.execute("""
            RTREE;
              RESPONSE C1;
              CONTINUOUS C2;
              CVTEST C3;
              MAXRSQ;
              NOSPLIT 4;
              NOTERMINAL 2;
              NLIMIT 2.
            """, workbook: Workbook(name: sheet.name, sheets: [sheet]), sheetID: sheet.id)
        XCTAssertNil(outcome.issue)
        let table = try XCTUnwrap(outcome.reports.first?.minitabTables?.first { $0.title == "Выбор дерева" })
        XCTAssertEqual(table.headers[1], "R² проверки, %")
        let twoLeaves = try XCTUnwrap(table.rows.first { $0[0] == .number(2) })
        // Held-out squared errors paired with squared deviations from the overall response mean.
        let squaredErrors: [Double] = [4, 4, 4, 4, 1, 9, 9, 1]
        let squaredDeviations: [Double] = [25, 25, 25, 25, 16, 4, 4, 16]
        let total = squaredDeviations.reduce(0, +)
        let relativeError = squaredErrors.reduce(0, +) / total
        let standardError = sqrt(zip(squaredErrors, squaredDeviations).reduce(0.0) { sum, pair in
            sum + pow(pair.0 - relativeError * pair.1, 2)
        }) / total
        XCTAssertEqual(try XCTUnwrap(twoLeaves[1].number), 100 * (1 - relativeError), accuracy: 1e-12)
        XCTAssertEqual(try XCTUnwrap(twoLeaves[2].number), 100 * standardError, accuracy: 1e-12)
        XCTAssertEqual(twoLeaves[3], .text("Да"))
        let summary = try XCTUnwrap(outcome.reports.first?.minitabTables?.first { $0.title == "Сводка модели" })
        XCTAssertEqual(try XCTUnwrap(summary.rows.first?[2].number), try XCTUnwrap(twoLeaves[1].number), accuracy: 1e-12)
        let plot = try XCTUnwrap(outcome.reports.first?.cartRegressionFitPlot?.xy)
        XCTAssertEqual(plot.referenceX, 2)
        let series = try XCTUnwrap(plot.series.first)
        XCTAssertEqual(series.label, "Проверка")
        XCTAssertEqual(series.points.map(\.x), [2])
        XCTAssertEqual(try XCTUnwrap(series.points.first?.y), 100 * (1 - relativeError), accuracy: 1e-12)
    }

    func testRTREEGERRORUsesWeightedNodeErrorAndTrainingFits() throws {
        let data = Data("Y,X,Test,Weight\n0,0,0,1\n2,0,0,2\n4,0,0,1\n10,1,0,1\n10,1,0,1\n10,1,0,1\n5,0,1,2\n14,1,1,1".utf8)
        let workbook = try DelimitedWorkbook.read(data, name: "Node errors")
        let sheet = try XCTUnwrap(workbook.sheets.first)
        for (criterion, measure, fitting, testing) in [
            ("LSE", "MSE", [0.0, 2.0], [16.0, 9.0]),
            ("LAD", "MAD", [0.0, 1.0], [4.0, 3.0]),
        ] {
            let command = """
                RTREE;
                RESPONSE C1;
                CONTINUOUS C2;
                TEST C3 1;
                WEIGHT C4;
                \(criterion);
                NOSPLIT 4;
                NOTERMINAL 2;
                NODEFAULT;
                GERROR;
                SORT.
                """
            let outcome = try SessionCommands.execute(command, workbook: workbook, sheetID: sheet.id)
            XCTAssertNil(outcome.issue)
            let report = try XCTUnwrap(outcome.reports.first)
            let plot = try XCTUnwrap(report.minitabGraphs?.first?.individualValuePlots?.first)
            XCTAssertEqual(plot.valueAxis, measure)
            XCTAssertEqual(plot.panels.map(\.label), ["Обучение", "Проверка"])
            XCTAssertEqual(plot.panels.map { $0.groups.map(\.label) }, [["2", "1"], ["2", "1"]])
            XCTAssertEqual(plot.panels.map { $0.groups.flatMap(\.values) }, [fitting, testing])

            let project = try SigmaProject.decode(SigmaProject(workbook: workbook, runs: [report]).encode())
            let alternate = try SessionCommands.execute("IERTREE 1 -1.", workbook: project.workbook, sheetID: sheet.id,
                                                        availableModels: project.runs)
            XCTAssertNil(alternate.issue)
            let alternative = try XCTUnwrap(alternate.reports.first)
            XCTAssertEqual(alternative.minitabGraphs?.first?.individualValuePlots?.first?.panels.map { $0.groups.map(\.label) },
                           [["1"], ["1"]])

            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
            defer { try? FileManager.default.removeItem(at: directory) }
            let url = directory.appendingPathComponent("Node errors.mpx")
            try MinitabProjectWriting.encode(SigmaProject(workbook: workbook, runs: [report, alternative])).write(to: url)
            let reopened = try WorkbookReading.openProject(url)
            let plots = reopened.runs.flatMap { $0.minitabGraphs ?? [] }.flatMap { $0.individualValuePlots ?? [] }
            XCTAssertEqual(plots.first?.panels.map { $0.groups.flatMap(\.values) }, [fitting, testing])
            XCTAssertEqual(plots.last?.panels.map { $0.groups.map(\.label) }, [["1"], ["1"]])
        }
    }

    func testRTREELeafLimitExpandsTheEarlierChildBeforeTheHigherGainChild() throws {
        let workbook = try DelimitedWorkbook.read(
            Data("Y,X\n0,0\n0,1\n2,2\n2,3\n100,4\n100,5\n120,6\n120,7".utf8), name: "Leaf limit"
        )
        let sheet = try XCTUnwrap(workbook.sheets.first)
        let command = "RTREE;\nRESPONSE C1;\nCONTINUOUS C2;\nNTEST;\nNOSPLIT 4;\nNOTERMINAL 2;\nNLIMIT 3;\nSFIT C3."
        let outcome = try SessionCommands.execute(command, workbook: workbook, sheetID: sheet.id)
        XCTAssertNil(outcome.issue)
        let fits = try XCTUnwrap(outcome.worksheet.columns.last?.values)
        XCTAssertEqual(fits, [0.0, 0, 2, 2, 110, 110, 110, 110].map(Cell.number))
    }

    func testRTREETCRITERIAReportsPathsWithIndependentNodeCounts() throws {
        let data = Data("Y,X\n0,0\n0,1\n2,2\n2,3\n100,4\n100,5\n120,6\n120,7".utf8)
        let workbook = try DelimitedWorkbook.read(data, name: "Terminal criteria")
        let sheet = try XCTUnwrap(workbook.sheets.first)
        let command = "RTREE;\nRESPONSE C1;\nCONTINUOUS C2;\nNTEST;\nNOSPLIT 4;\nNOTERMINAL 2;\nNLIMIT 3;\nNODEFAULT;\nTNTYPE 3;\nTRSTAT 1;\nTCRITERIA 2."
        let outcome = try SessionCommands.execute(command, workbook: workbook, sheetID: sheet.id)
        XCTAssertNil(outcome.issue)
        let report = try XCTUnwrap(outcome.reports.first)
        let tables = try XCTUnwrap(report.minitabTables)
        XCTAssertEqual(tables.map { $0.rows.count }, [1, 2, 1, 2])
        guard tables.count == 4 else { return }
        XCTAssertEqual(tables[1].rows, [
            [.number(1), .number(0), .text("X ≤ \(Cell.number(1.5).text)")],
            [.number(2), .number(2), .text("\(Cell.number(1.5).text) < X ≤ \(Cell.number(3.5).text)")],
        ])
        XCTAssertEqual(tables[3].rows.first, [.number(3), .number(110), .text("X > \(Cell.number(3.5).text)")])

        let project = try SigmaProject.decode(SigmaProject(workbook: workbook, runs: [report]).encode())
        let alternate = try SessionCommands.execute("IERTREE 1 -1.", workbook: project.workbook, sheetID: sheet.id, availableModels: project.runs)
        XCTAssertNil(alternate.issue)
        let smaller = try XCTUnwrap(alternate.reports.first?.minitabTables)
        XCTAssertEqual(smaller.dropFirst().first?.rows.first, [.number(1), .number(1), .text("X ≤ \(Cell.number(3.5).text)")])

        let criteriaOnly = try SessionCommands.execute(
            command.replacingOccurrences(of: ";\nTRSTAT 1;\nTCRITERIA 2.", with: ";\nTCRITERIA."),
            workbook: workbook, sheetID: sheet.id
        )
        XCTAssertNil(criteriaOnly.issue)
        XCTAssertEqual(criteriaOnly.reports.first?.minitabTables?.map { $0.rows.count }, [3, 3])

        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).mpx")
        defer { try? FileManager.default.removeItem(at: url) }
        try MinitabProjectWriting.encode(project).write(to: url)
        let reopened = try WorkbookReading.openProject(url)
        XCTAssertEqual(reopened.runs.first?.minitabTables?.map(\.rows), tables.map(\.rows))
    }

    func testRTREETRSTATReportsRankedNodesAndSeparateWeightedHoldoutErrors() throws {
        let data = Data("Y,X,Weight,Test\n0,0,1,0\n2,0,2,0\n4,0,1,0\n10,1,1,0\n10,1,1,0\n10,1,1,0\n5,0,2,1\n10,1,1,1\n12,1,3,1".utf8)
        let workbook = try DelimitedWorkbook.read(data, name: "Terminal diagnostics")
        let sheet = try XCTUnwrap(workbook.sheets.first)
        let command = "RTREE;\nRESPONSE C1;\nCONTINUOUS C2;\nTEST C4 1;\nWEIGHT C3;\nNOSPLIT 4;\nNOTERMINAL 2;\nNODEFAULT;\nTNTYPE 3;\nTRSTAT 1."
        let outcome = try SessionCommands.execute(command, workbook: workbook, sheetID: sheet.id)
        XCTAssertNil(outcome.issue)
        let report = try XCTUnwrap(outcome.reports.first)
        let tables = try XCTUnwrap(report.minitabTables)
        XCTAssertEqual(tables.count, 2)
        let best = try XCTUnwrap(tables.first?.rows.first)
        let worst = try XCTUnwrap(tables.last?.rows.first)
        XCTAssertEqual(Array(best.prefix(5)), [.number(2), .number(10), .number(3), .number(0), .number(0)])
        XCTAssertEqual(Array(worst.prefix(3)), [.number(1), .number(2), .number(4)])
        XCTAssertEqual(Array(worst.suffix(5)), [.number(2), .number(0), .number(9), .number(3), .number(0.6)])
        XCTAssertEqual(try XCTUnwrap(best[9].number), 3, accuracy: 1e-12)
        XCTAssertEqual(try XCTUnwrap(best[10].number), 1.5, accuracy: 1e-12)

        let project = try SigmaProject.decode(SigmaProject(workbook: workbook, runs: [report]).encode())
        let alternate = try SessionCommands.execute("IERTREE 1 -1.", workbook: project.workbook, sheetID: sheet.id, availableModels: project.runs)
        XCTAssertNil(alternate.issue)
        let smaller = try XCTUnwrap(alternate.reports.first?.minitabTables)
        XCTAssertEqual(smaller.map { $0.rows.first?.first?.number }, [1, 1])
        XCTAssertEqual(smaller.first?.rows.first?[2].number, 7)

        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).mpx")
        defer { try? FileManager.default.removeItem(at: url) }
        try MinitabProjectWriting.encode(project).write(to: url)
        let reopened = try WorkbookReading.openProject(url)
        XCTAssertEqual(reopened.runs.first?.minitabTables?.map(\.rows), tables.map(\.rows))
    }

    func testRTREETRESPONSEUsesEligibleUnweightedRowsAndSeparatesHoldout() throws {
        let data = Data("Y,X,Weight,Test\n0,0,1,0\n2,1,1,0\n4,2,3,0\n10,3,1,0\n5,4,1,1\n9,5,7,1\n100,6,0,1\n*,7,2,1\n200,8,*,1".utf8)
        let workbook = try DelimitedWorkbook.read(data, name: "Response")
        let sheet = try XCTUnwrap(workbook.sheets.first)
        let command = "RTREE;\nRESPONSE C1;\nCONTINUOUS C2;\nWEIGHT C3;\nNLIMIT 1;\nNODEFAULT;\nTRESPONSE"
        let holdout = try SessionCommands.execute(command + ";\nTEST C4 1.", workbook: workbook, sheetID: sheet.id)
        XCTAssertNil(holdout.issue)
        let report = try XCTUnwrap(holdout.reports.first)
        XCTAssertEqual(report.minitabTables?.count, 1)
        let table = try XCTUnwrap(report.minitabTables?.first)
        XCTAssertEqual(table.title, "Сведения об отклике")
        XCTAssertEqual(table.rows.compactMap { $0.first?.text }, ["Обучение", "Тест"])
        let train = table.rows[0].compactMap(\.number)
        let test = table.rows[1].compactMap(\.number)
        XCTAssertEqual(train, [4, sqrt(56.0 / 3.0), 0, 0.5, 3, 8.5, 10])
        XCTAssertEqual(test, [7, sqrt(8), 5, 5, 7, 9, 9])

        let full = try SessionCommands.execute(command + ";\nNTEST.", workbook: workbook, sheetID: sheet.id)
        XCTAssertNil(full.issue)
        XCTAssertEqual(full.reports.first?.minitabTables?.first?.headers.count, 7)
        XCTAssertEqual(full.reports.first?.minitabTables?.first?.rows.first?.first?.number, 5)

        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).mpx")
        defer { try? FileManager.default.removeItem(at: url) }
        try MinitabProjectWriting.encode(SigmaProject(workbook: workbook, runs: [report])).write(to: url)
        let reopened = try WorkbookReading.openProject(url)
        XCTAssertEqual(reopened.runs.first?.minitabTables?.first?.rows, table.rows)
    }

    func testRTREETPERRORRanksMAPEIndependentlyAndUsesCumulativeWeights() throws {
        let data = Data("Y,X,Weight\n100,0,1\n2,1,1\n0,2,8\n-5,3,1".utf8)
        let workbook = try DelimitedWorkbook.read(data, name: "Residual contribution")
        let sheet = try XCTUnwrap(workbook.sheets.first)
        let command = "RTREE;\nRESPONSE C1;\nCONTINUOUS C2;\nNTEST;\nWEIGHT C3;\nNLIMIT 1;\nNODEFAULT;\nTPERROR 25."
        let outcome = try SessionCommands.execute(command, workbook: workbook, sheetID: sheet.id)
        XCTAssertNil(outcome.issue)
        let report = try XCTUnwrap(outcome.reports.first)
        let table = try XCTUnwrap(report.minitabTables?.first)
        XCTAssertEqual(report.minitabTables?.count, 1)
        XCTAssertEqual(table.title, "Доля ошибки от крупнейших остатков")
        XCTAssertEqual(table.headers, ["Крупнейшие остатки (%)", "N", "Сумма весов", "% MSE", "% MAD", "% MAPE"])
        XCTAssertEqual(table.rows.compactMap { $0.first?.number }, [1, 2, 2.5, 3, 4, 5, 7.5, 10, 15, 20, 25])
        let worst = try XCTUnwrap(table.rows.last)
        XCTAssertEqual(Array(worst.prefix(3)), [.number(25), .number(3), .number(10)])
        let fit = 97.0 / 11.0
        let errors = [100, 2, 0, -5].map { abs($0 - fit) }
        let absolute = errors.reduce(0, +)
        let relative = errors[0] / 100 + errors[1] / 2 + errors[3] / 5
        XCTAssertEqual(try XCTUnwrap(worst[4].number), 100 * (absolute - errors[1]) / absolute, accuracy: 1e-12)
        XCTAssertEqual(try XCTUnwrap(worst[5].number), 100 * (errors[1] / 2) / relative, accuracy: 1e-12)

        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).mpx")
        defer { try? FileManager.default.removeItem(at: url) }
        try MinitabProjectWriting.encode(SigmaProject(workbook: workbook, runs: [report])).write(to: url)
        let reopened = try WorkbookReading.openProject(url)
        XCTAssertEqual(reopened.runs.first?.minitabTables?.first?.rows, table.rows)
    }

    func testRTREEGFITUsesOutOfFoldPredictionsAndRebuildsAlternative() throws {
        let data = Data("Y,X,Fold,Hold\n0,0,1,0\n2,0,2,0\n4,0,3,1\n10,1,1,0\n12,1,2,0\n14,1,3,1".utf8)
        let workbook = try DelimitedWorkbook.read(data, name: "Fits")
        let sheet = try XCTUnwrap(workbook.sheets.first)
        let command = "RTREE;\nRESPONSE C1;\nCONTINUOUS C2;\nCVTEST C3;\nNOSPLIT 4;\nNOTERMINAL 2;\nMAXRSQ;\nNODEFAULT;\nGFIT;\nGRBOX."
        let outcome = try SessionCommands.execute(command, workbook: workbook, sheetID: sheet.id)
        XCTAssertNil(outcome.issue)
        let report = try XCTUnwrap(outcome.reports.first)
        let plot = try XCTUnwrap(report.minitabGraphs?.first?.xy)
        XCTAssertEqual(plot.equalityLine, true)
        XCTAssertEqual(plot.separatePanels, true)
        XCTAssertEqual(plot.series.map(\.label), ["Обучение", "Кросс-валидация"])
        XCTAssertEqual(plot.series.map { $0.points.map(\.x) }, [[0, 2, 4, 10, 12, 14], [0, 2, 4, 10, 12, 14]])
        XCTAssertEqual(plot.series.map { $0.points.map(\.y) }, [[2, 2, 2, 12, 12, 12], [3, 2, 1, 13, 12, 11]])
        let box = try XCTUnwrap(report.minitabGraphs?.last?.boxplots?.first)
        XCTAssertEqual(box.panels.first?.groups.map(\.label), ["Обучение", "Кросс-валидация"])
        XCTAssertEqual(box.panels.first?.groups.compactMap(\.observations), [[-2, 0, 2, -2, 0, 2], [-3, 0, 3, -3, 0, 3]])

        let project = try SigmaProject.decode(SigmaProject(workbook: workbook, runs: [report]).encode())
        let alternate = try SessionCommands.execute("IERTREE 1 -1.", workbook: project.workbook, sheetID: sheet.id,
                                                    availableModels: project.runs)
        XCTAssertNil(alternate.issue)
        let resized = try XCTUnwrap(alternate.reports.first)
        let newPlot = try XCTUnwrap(resized.minitabGraphs?.first?.xy)
        XCTAssertEqual(newPlot.series.first?.points.count, 6)
        for point in newPlot.series.first?.points ?? [] { XCTAssertEqual(point.y, 7, accuracy: 1e-12) }
        XCTAssertEqual(newPlot.series.last?.points.map(\.y), [8, 7, 6, 8, 7, 6])

        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).mpx")
        defer { try? FileManager.default.removeItem(at: url) }
        try MinitabProjectWriting.encode(SigmaProject(workbook: workbook, runs: [report, resized])).write(to: url)
        let reopened = try WorkbookReading.openProject(url)
        XCTAssertEqual(reopened.runs.flatMap { $0.minitabGraphs ?? [] }.compactMap(\.xy), [plot, newPlot])
        let boxes = reopened.runs.flatMap { $0.minitabGraphs ?? [] }.flatMap { $0.boxplots ?? [] }
        XCTAssertEqual(boxes.first?.panels.first?.groups.compactMap(\.observations),
                       [[-2, 0, 2, -2, 0, 2], [-3, 0, 3, -3, 0, 3]])

        let holdoutCommand = command.replacingOccurrences(of: "CVTEST C3", with: "TEST C4 1")
            .replacingOccurrences(of: "GRBOX.", with: "GRBOX;\nRTYPE 2.")
        let holdout = try SessionCommands.execute(holdoutCommand, workbook: workbook, sheetID: sheet.id)
        XCTAssertNil(holdout.issue)
        let holdoutGraphs = try XCTUnwrap(holdout.reports.first?.minitabGraphs)
        let holdoutPlot = try XCTUnwrap(holdoutGraphs.first?.xy)
        XCTAssertEqual(holdoutPlot.series.map(\.label), ["Обучение", "Тестовая выборка"])
        XCTAssertEqual(holdoutPlot.series.map { $0.points.map(\.y) }, [[1, 1, 11, 11], [1, 11]])
        let holdoutBox = try XCTUnwrap(holdoutGraphs.last?.boxplots?.first)
        let groups = try XCTUnwrap(holdoutBox.panels.first).groups
        let residuals = groups.compactMap(\.observations)
        XCTAssertEqual(residuals.map(\.count), [3, 2])
        let expectedResiduals: [Double] = [50, -10, 100 * (1.0 / 12), 75, 100 * (3.0 / 14)]
        for (actual, expected) in zip(residuals.joined(), expectedResiduals) {
            XCTAssertEqual(actual, expected, accuracy: 1e-12)
        }
    }

    func testRTREEGRESIDUALUsesSignedResidualsAndKeepsTestRowsSeparate() throws {
        let data = Data("Y,X,Test\n-4,0,0\n-2,0,0\n0,0,0\n8,1,0\n10,1,0\n12,1,0\n-1,0,1\n15,1,1".utf8)
        let workbook = try DelimitedWorkbook.read(data, name: "Residuals")
        let sheet = try XCTUnwrap(workbook.sheets.first)
        let command = "RTREE;\nRESPONSE C1;\nCONTINUOUS C2;\nTEST C3 1;\nNOSPLIT 4;\nNOTERMINAL 2;\nNODEFAULT;\nGRESIDUAL"
        let raw = try SessionCommands.execute(command + ".", workbook: workbook, sheetID: sheet.id)
        XCTAssertNil(raw.issue)
        let rawPlot = try XCTUnwrap(raw.reports.first?.minitabGraphs?.first?.individualValuePlots?.first)
        XCTAssertEqual(rawPlot.valueAxis, "Остаток")
        XCTAssertEqual(rawPlot.reference, 0)
        XCTAssertEqual(rawPlot.panels.map { $0.groups.map(\.values) }, [[[-2, 0, 2], [-2, 0, 2]], [[1], [5]]])

        let percent = try SessionCommands.execute(command + ";\nRTYPE 2;\nSPRESID C4.", workbook: workbook, sheetID: sheet.id)
        XCTAssertNil(percent.issue)
        let report = try XCTUnwrap(percent.reports.first)
        let plot = try XCTUnwrap(report.minitabGraphs?.first?.individualValuePlots?.first)
        let expected = [[[50.0, 0], [-25, 0, 100.0 * (2.0 / 12.0)]], [[-100], [100.0 * (5.0 / 15.0)]]]
        XCTAssertEqual(plot.valueAxis, "Остаток, %")
        XCTAssertEqual(plot.panels.map(\.label), ["Обучение", "Проверка"])
        XCTAssertEqual(plot.panels.map { $0.groups.map(\.label) }, [["1", "2"], ["1", "2"]])
        XCTAssertEqual(plot.panels.map { $0.groups.map(\.values) }, expected)
        XCTAssertEqual(percent.worksheet.columns.last?.values,
                       [.number(50), .number(0), .missing, .number(-25), .number(0), .number(100.0 * (2.0 / 12.0)),
                        .number(-100), .number(100.0 * (5.0 / 15.0))])

        let project = try SigmaProject.decode(SigmaProject(workbook: workbook, runs: [report]).encode())
        let alternate = try SessionCommands.execute("IERTREE 1 -1.", workbook: project.workbook, sheetID: sheet.id,
                                                    availableModels: project.runs)
        XCTAssertNil(alternate.issue)
        let alternative = try XCTUnwrap(alternate.reports.first)
        let alternatePlot = try XCTUnwrap(alternative.minitabGraphs?.first?.individualValuePlots?.first)
        XCTAssertEqual(alternatePlot.panels.map { $0.groups.map(\.label) }, [["1"], ["1"]])
        XCTAssertEqual(alternatePlot.panels.last?.groups.first?.values, [500, 100.0 * (11.0 / 15.0)])

        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).mpx")
        defer { try? FileManager.default.removeItem(at: url) }
        try MinitabProjectWriting.encode(SigmaProject(workbook: workbook, runs: [report, alternative])).write(to: url)
        let reopened = try WorkbookReading.openProject(url)
        let plots = reopened.runs.flatMap { $0.minitabGraphs ?? [] }.flatMap { $0.individualValuePlots ?? [] }
        XCTAssertEqual(plots.first?.panels.map { $0.groups.map(\.values) }, expected)
        XCTAssertEqual(plots.first?.reference, 0)
        XCTAssertEqual(plots.last?.panels.map { $0.groups.map(\.values) }, alternatePlot.panels.map { $0.groups.map(\.values) })

        let invalid = try SessionCommands.execute(command + ";\nRTYPE 3.", workbook: workbook, sheetID: sheet.id)
        XCTAssertNotNil(invalid.issue)
    }

    func testRTREEGBOXUsesTrainingOrderAndKeepsTestResponsesSeparate() throws {
        let data = Data("Y,X,Test\n0,0,0\n2,0,0\n4,0,0\n10,1,0\n10,1,0\n10,1,0\n3,0,1\n12,1,1".utf8)
        let workbook = try DelimitedWorkbook.read(data, name: "Boxplot")
        let sheet = try XCTUnwrap(workbook.sheets.first)
        let command = "RTREE;\nRESPONSE C1;\nCONTINUOUS C2;\nTEST C3 1;\nNOSPLIT 4;\nNOTERMINAL 2;\nNODEFAULT;\nGBOX"
        let byID = try SessionCommands.execute(command + ".", workbook: workbook, sheetID: sheet.id)
        XCTAssertNil(byID.issue)
        XCTAssertEqual(byID.reports.first?.minitabGraphs?.first?.boxplots?.first?.panels.first?.groups.map(\.label), ["1", "2"])

        let sorted = try SessionCommands.execute(command + ";\nSORT.", workbook: workbook, sheetID: sheet.id)
        XCTAssertNil(sorted.issue)
        let report = try XCTUnwrap(sorted.reports.first)
        let plot = try XCTUnwrap(report.minitabGraphs?.first?.boxplots?.first)
        XCTAssertEqual(plot.panels.map(\.label), ["Обучение", "Проверка"])
        XCTAssertEqual(plot.panels.map { $0.groups.map(\.label) }, [["2", "1"], ["2", "1"]])
        XCTAssertEqual(plot.panels.map { $0.groups.compactMap { $0.summary?.median } }, [[10, 2], [12, 3]])

        let project = try SigmaProject.decode(SigmaProject(workbook: workbook, runs: [report]).encode())
        let alternative = try SessionCommands.execute("IERTREE 1 -1.", workbook: project.workbook, sheetID: sheet.id,
                                                       availableModels: project.runs)
        XCTAssertNil(alternative.issue)
        let alternate = try XCTUnwrap(alternative.reports.first)
        XCTAssertEqual(alternate.minitabGraphs?.first?.boxplots?.first?.panels.map { $0.groups.compactMap { $0.summary?.median } },
                       [[7], [7.5]])
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("Boxplot.mpx")
        try MinitabProjectWriting.encode(SigmaProject(workbook: workbook, runs: [report, alternate])).write(to: url)
        let reopened = try WorkbookReading.openProject(url)
        let medians = reopened.runs.flatMap { $0.minitabGraphs ?? [] }.compactMap { graph in
            graph.boxplots?.first?.panels.map { $0.groups.compactMap { $0.summary?.median } }
        }
        XCTAssertEqual(medians, [[[10, 2], [12, 3]], [[7], [7.5]]])
    }

    func testRTREEGIMPORTANCEForOriginalAndAlternativeTrees() throws {
        let data = Data("Y,X,Z,Constant\n0,0,0,1\n0,0,0,1\n2,0,1,1\n2,0,1,1\n10,1,0,1\n10,1,0,1\n12,1,1,1\n12,1,1,1".utf8)
        let workbook = try DelimitedWorkbook.read(data, name: "Importance")
        let sheet = try XCTUnwrap(workbook.sheets.first)
        let command = "RTREE;\nRESPONSE C1;\nCONTINUOUS C2 C3 C4;\nNTEST;\nSURROGATE 0;\nNOSPLIT 4;\nNOTERMINAL 2"
        let defaults = try SessionCommands.execute(command + ".", workbook: workbook, sheetID: sheet.id)
        XCTAssertNil(defaults.issue)
        XCTAssertEqual(defaults.reports.first?.cartImportancePlot?.bars?.categories, ["X", "Z"])
        let partial = try SessionCommands.execute(command + ";\nGIMPORTANCE 50.", workbook: workbook, sheetID: sheet.id)
        XCTAssertNil(partial.issue)
        XCTAssertEqual(partial.reports.first?.cartImportancePlot?.bars?.categories, ["X"])
        let suppressed = try SessionCommands.execute(command + ";\nNODEFAULT;\nTMETHOD.", workbook: workbook, sheetID: sheet.id)
        XCTAssertNil(suppressed.issue)
        XCTAssertNil(suppressed.reports.first?.cartImportancePlot)
        let explicit = try SessionCommands.execute(command + ";\nNODEFAULT;\nGIMPORTANCE 0.", workbook: workbook, sheetID: sheet.id)
        XCTAssertNil(explicit.issue)
        let run = try XCTUnwrap(explicit.reports.first)
        let bars = try XCTUnwrap(run.cartImportancePlot?.bars)
        XCTAssertEqual(bars.categories, ["X", "Z", "Constant"])
        XCTAssertEqual(bars.values, [[100, 4, 0]])

        let project = try SigmaProject.decode(SigmaProject(workbook: workbook, runs: [run]).encode())
        XCTAssertEqual(project.runs.first?.cartImportancePlot?.bars, bars)
        let alternative = try SessionCommands.execute("IERTREE 1 -1.", workbook: project.workbook, sheetID: sheet.id,
                                                       availableModels: project.runs)
        XCTAssertNil(alternative.issue)
        let alternate = try XCTUnwrap(alternative.reports.first)
        XCTAssertEqual(alternate.cartImportancePlot?.bars?.values, [[100, 0, 0]])

        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("Importance.mpx")
        try MinitabProjectWriting.encode(SigmaProject(workbook: workbook, runs: [run, alternate])).write(to: url)
        let reopened = try WorkbookReading.openProject(url)
        XCTAssertEqual(reopened.runs.compactMap { $0.cartImportancePlot?.bars?.values }, [[[100, 4, 0]], [[100, 0, 0]]])
    }

    func testGRSQReportsRelativeMADAndSurvivesReopening() throws {
        let workbook = try DelimitedWorkbook.read(Data("Y,X\n0,0\n2,0\n8,1\n10,1".utf8), name: "MAD")
        let sheet = try XCTUnwrap(workbook.sheets.first)
        let command = "RTREE;\nRESPONSE C1;\nCONTINUOUS C2;\nLAD;\nNTEST;\nNOSPLIT 4;\nNOTERMINAL 2"
        let results = try SessionCommands.execute(command + ";\nNODEFAULT;\nGRSQ.", workbook: workbook, sheetID: sheet.id)
        XCTAssertNil(results.issue)
        let run = try XCTUnwrap(results.reports.first)
        let plot = try XCTUnwrap(run.cartRegressionFitPlot?.xy)
        XCTAssertEqual(plot.referenceX, 2)
        XCTAssertEqual(plot.yAxis, "Относительное MAD")
        XCTAssertEqual(plot.series.first?.label, "Обучение")
        XCTAssertEqual(plot.series.first?.points, [.init(x: 2, y: 0.25)])
        let suppressed = try SessionCommands.execute(command + ";\nNODEFAULT;\nTMETHOD.", workbook: workbook, sheetID: sheet.id)
        XCTAssertNil(suppressed.issue)
        XCTAssertNil(suppressed.reports.first?.cartRegressionFitPlot)
        let project = try SigmaProject.decode(SigmaProject(workbook: workbook, runs: [run]).encode())
        let alternative = try SessionCommands.execute("IERTREE 1 0.", workbook: project.workbook, sheetID: sheet.id,
                                                       availableModels: project.runs)
        XCTAssertNil(alternative.issue)
        XCTAssertEqual(alternative.reports.first?.cartRegressionFitPlot?.xy, plot)
    }

    func testCARTBreaksPredictorTiesByWorksheetColumnNumber() throws {
        for categorical in [false, true] {
            for (increase, expected) in [(0.0, "Early"), (1e-7, "Early"), (1e-4, "Late")] {
                let response = [0.0, 0, 1, 1, 2 + increase, 2 + increase]
                let numeric = [0.0, 0, 1, 1, 1, 1]
                let early = Column(id: "C2", name: "Early", kind: categorical ? .text : .numeric,
                                   values: categorical ? numeric.map { .text($0 == 0 ? "A" : "B") } : numeric.map(Cell.number))
                let sheet = Worksheet(id: 1, name: "Predictor ties", rowCount: response.count, columns: [
                    Column(id: "C1", name: "Y", kind: .numeric, values: response.map(Cell.number)),
                    Column(id: "C3", name: "Late", kind: .numeric, values: [0.0, 0, 0, 0, 1, 1].map(Cell.number)),
                    early,
                ])
                let clauses = categorical ? "CONTINUOUS C3;\n  CATEGORICAL C2" : "CONTINUOUS C3 C2"
                let result = try SessionCommands.execute("""
                    RTREE;
                      RESPONSE C1;
                      \(clauses);
                      LSE;
                      NTEST;
                      NOSPLIT 4;
                      NOTERMINAL 2;
                      NLIMIT 2.
                    """, workbook: Workbook(name: sheet.name, sheets: [sheet]), sheetID: sheet.id)
                XCTAssertNil(result.issue)
                let tree = try XCTUnwrap(result.reports.first?.minitabTables?.first { $0.title == "Узлы дерева" })
                let rule = try XCTUnwrap(tree.rows.first?[3].text)
                XCTAssertTrue(rule.hasPrefix(expected + " "), rule)
            }
        }
    }

    func testSquaredCARTKeepsEarlierNumericCutWhenGainsAreNearlyEqual() throws {
        for (increase, cut) in [(1e-9, 0.5), (1e-6, 1.5)] {
            let response = [0.0, 0, 1, 1, 2 + increase, 2 + increase]
            let sheet = Worksheet(id: 1, name: "Numeric cut", rowCount: response.count, columns: [
                Column(id: "C1", name: "Y", kind: .numeric, values: response.map(Cell.number)),
                Column(id: "C2", name: "X", kind: .numeric, values: [0.0, 0, 1, 1, 2, 2].map(Cell.number)),
            ])
            let result = try SessionCommands.execute("""
                RTREE;
                  RESPONSE C1;
                  CONTINUOUS C2;
                  LSE;
                  NTEST;
                  NOSPLIT 4;
                  NOTERMINAL 2;
                  NLIMIT 2.
                """, workbook: Workbook(name: sheet.name, sheets: [sheet]), sheetID: sheet.id)
            XCTAssertNil(result.issue)
            let tree = try XCTUnwrap(result.reports.first?.minitabTables?.first { $0.title == "Узлы дерева" })
            XCTAssertEqual(tree.rows.first?[3], .text("X ≤ \(cut)"))
        }
    }

    func testSquaredCARTUsesKnownCategoriesThatAreAbsentFromTheTrainingFold() throws {
        let response = [0.0, 0, 10, 10, 10, 10, 0, 0]
        let groups = ["A", "A", "B", "B", "B", "B", "C", "C"]
        let folds = [1.0, 2, 1, 1, 2, 2, 3, 3]
        let sheet = Worksheet(id: 1, name: "Categories", rowCount: response.count, columns: [
            Column(id: "C1", name: "Y", kind: .numeric, values: response.map(Cell.number)),
            Column(id: "C2", name: "Group", kind: .text, values: groups.map(Cell.text)),
            Column(id: "C3", name: "Fold", kind: .numeric, values: folds.map(Cell.number)),
            Column(id: "C4", name: "Holdout", kind: .numeric, values: folds.map { .number($0 == 3 ? 1 : 0) }),
        ])
        let workbook = Workbook(name: "Categories", sheets: [sheet])
        let command = """
            RTREE;
              RESPONSE C1;
              CATEGORICAL C2;
              CVTEST C3;
              MAXRSQ;
              NOSPLIT 2;
              NOTERMINAL 1;
              NLIMIT 2;
              SFIT C5.
            """
        let crossValidation = try SessionCommands.execute(command, workbook: workbook, sheetID: sheet.id)
        XCTAssertNil(crossValidation.issue)
        let candidates = try XCTUnwrap(crossValidation.reports.first?.minitabTables?.first { $0.title == "Выбор дерева" })
        let split = try XCTUnwrap(candidates.rows.first { $0[0] == .number(2) })
        XCTAssertEqual(split[1], .number(100))

        let holdout = try SessionCommands.execute(command.replacingOccurrences(of: "CVTEST C3", with: "TEST C4 1"),
                                                  workbook: workbook, sheetID: sheet.id)
        XCTAssertNil(holdout.issue)
        XCTAssertEqual(holdout.worksheet.columns.last?.values, response.map(Cell.number))
    }

    func testSquaredCARTOnlyTestsCategoricalBoundariesInResponseMeanOrder() throws {
        let group: [Cell] = [.text("A"), .text("B"), .text("B"), .text("B"), .text("B"), .text("C"), .text("C"), .text("D")]
        let response: [Double] = [100, 20, 20, 20, 20, 10, 10, 0]
        let sheet = Worksheet(id: 1, name: "Categorical boundaries", rowCount: response.count, columns: [
            Column(id: "C1", name: "Y", kind: .numeric, values: response.map(Cell.number)),
            Column(id: "C2", name: "Group", kind: .text, values: group),
        ])
        let result = try SessionCommands.execute("""
            RTREE;
              RESPONSE C1;
              CATEGORICAL C2;
              NTEST;
              NOSPLIT 8;
              NOTERMINAL 4;
              NLIMIT 2;
              SFIT C3.
            """, workbook: Workbook(name: sheet.name, sheets: [sheet]), sheetID: sheet.id)
        XCTAssertNil(result.issue)
        let fits = try XCTUnwrap(result.worksheet.columns.last?.values)
        XCTAssertEqual(fits.count, response.count)
        for fit in fits {
            XCTAssertEqual(try XCTUnwrap(fit.number), 25, accuracy: 1e-12)
        }
    }

    func testPruningGroupsCloseWeakLinksOnTheSameStep() throws {
        let groupMeans = [0.0, 1, 10, 11.000001]
        let observations = groupMeans.indices.flatMap { group in (1...3).map { (group, $0) } }
        let sheet = Worksheet(id: 1, name: "Close pruning steps", rowCount: observations.count, columns: [
            Column(id: "C1", name: "Y", kind: .numeric, values: observations.map { .number(groupMeans[$0.0]) }),
            Column(id: "C2", name: "X", kind: .numeric, values: observations.map { .number(Double($0.0)) }),
            Column(id: "C3", name: "Fold", kind: .numeric, values: observations.map { .number(Double($0.1)) }),
        ])
        let result = try SessionCommands.execute("""
            RTREE;
              RESPONSE C1;
              CONTINUOUS C2;
              CVTEST C3;
              MAXRSQ;
              NOSPLIT 4;
              NOTERMINAL 2;
              NLIMIT 4.
            """, workbook: Workbook(name: sheet.name, sheets: [sheet]), sheetID: sheet.id)
        XCTAssertNil(result.issue)
        let selection = try XCTUnwrap(result.reports.first?.minitabTables?.first { $0.title == "Выбор дерева" })
        XCTAssertEqual(selection.rows.compactMap { $0.first?.number }, [4, 2, 1])
    }

    func testCrossValidatedTreeSelectionStopsAtFirstCandidateOutsideTolerance() throws {
        let response: [Double] = [11, 7, 6, 13, 18, 12, 12, 19, 21, 20, 15, 16, 12, 16, 21, 23]
        let folds: [Double] = [2, 2, 2, 1, 3, 1, 1, 1, 3, 1, 1, 1, 1, 3, 1, 2]
        let predictor = response.indices.map(Double.init)
        let sheet = Worksheet(id: 1, name: "Folds", rowCount: response.count, columns: [
            Column(id: "C1", name: "Y", kind: .numeric, values: response.map(Cell.number)),
            Column(id: "C2", name: "X", kind: .numeric, values: predictor.map(Cell.number)),
            Column(id: "C3", name: "Fold", kind: .numeric, values: folds.map(Cell.number)),
        ])
        let outcome = try SessionCommands.execute("""
            RTREE;
              RESPONSE C1;
              CONTINUOUS C2;
              CVTEST C3;
              STERROR 1;
              NOSPLIT 2;
              NOTERMINAL 1;
              NLIMIT 8.
            """, workbook: Workbook(name: sheet.name, sheets: [sheet]), sheetID: sheet.id)
        XCTAssertNil(outcome.issue)
        let table = try XCTUnwrap(outcome.reports.first?.minitabTables?.first { $0.title == "Выбор дерева" })
        let selected = try XCTUnwrap(table.rows.first { $0[3] == .text("Да") })
        XCTAssertEqual(selected[0], .number(4))
        let optimum = try XCTUnwrap(table.rows.first { $0[0] == .number(6) })
        XCTAssertEqual(try XCTUnwrap(optimum[1].number), 8.719186599370921, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(selected[1].number), -0.9417745593, accuracy: 1e-9)
        let cutoff = try XCTUnwrap(optimum[1].number) - XCTUnwrap(optimum[2].number)
        let rejected = try XCTUnwrap(table.rows.first { $0[0] == .number(3) })
        let rootOnly = try XCTUnwrap(table.rows.first { $0[0] == .number(1) })
        XCTAssertLessThan(try XCTUnwrap(rejected[1].number), cutoff)
        XCTAssertGreaterThan(try XCTUnwrap(rootOnly[1].number), cutoff)
    }

    func testRandomFoldsScaleMinimumLeafSizeWhileAssignedFoldsKeepIt() throws {
        let predictor = Array(repeating: 0.0, count: 12) + Array(repeating: 1.0, count: 12)
        let sheet = Worksheet(id: 1, name: "Folds", rowCount: predictor.count, columns: [
            Column(id: "C1", name: "Y", kind: .numeric, values: predictor.map { .number($0 * 10) }),
            Column(id: "C2", name: "X", kind: .numeric, values: predictor.map(Cell.number)),
        ])
        let command = """
            RTREE;
              RESPONSE C1;
              CONTINUOUS C2;
              CVTEST 2;
              RANDOMIZE 12345;
              MAXRSQ;
              NOSPLIT 12;
              NOTERMINAL 7;
              NLIMIT 2;
              SSAMPLE C3.
            """
        let random = try SessionCommands.execute(command, workbook: Workbook(name: sheet.name, sheets: [sheet]),
                                                 sheetID: sheet.id)
        XCTAssertNil(random.issue)
        let comparison = command.replacingOccurrences(of: "CVTEST 2", with: "CVTEST C3")
            .replacingOccurrences(of: "RANDOMIZE 12345;", with: "")
            .replacingOccurrences(of: "SSAMPLE C3.", with: "SSAMPLE C4.")
        let assigned = try SessionCommands.execute(comparison, workbook: random.workbook, sheetID: sheet.id)
        XCTAssertNil(assigned.issue)
        func validationRSquared(_ tables: [MinitabProjectTable]?) throws -> Double {
            let comparison = try XCTUnwrap(tables?.first { $0.title == "Выбор дерева" })
            let twoLeaves = try XCTUnwrap(comparison.rows.first { $0[0] == .number(2) })
            return try XCTUnwrap(twoLeaves[1].number)
        }
        XCTAssertEqual(try validationRSquared(random.reports.first?.minitabTables), 100, accuracy: 1e-12)
        XCTAssertLessThan(try validationRSquared(assigned.reports.first?.minitabTables), 1)
    }

    func testSurrogateLimitKeepsEquallyRankedAlternativesForMissingValues() throws {
        let response: [Double] = [0, 0, 0, 0, 0, 10, 10, 10, 10]
        let primary: [Cell] = [.number(0), .number(0), .number(0), .number(0), .number(0),
                               .number(1), .number(1), .number(1), .missing]
        let surrogate: [Cell] = [.number(0), .number(0), .number(0), .number(0), .number(0),
                                 .number(1), .number(1), .number(0), .missing]
        let sheet = Worksheet(id: 1, name: "Surrogates", rowCount: response.count, columns: [
            Column(id: "C1", name: "Y", kind: .numeric, values: response.map(Cell.number)),
            Column(id: "C2", name: "Primary", kind: .numeric, values: primary),
            Column(id: "C3", name: "First", kind: .numeric, values: surrogate),
            Column(id: "C4", name: "Second", kind: .numeric, values: surrogate.dropLast() + [.number(1)]),
        ])
        let outcome = try SessionCommands.execute("""
            RTREE;
              RESPONSE C1;
              CONTINUOUS C2 C3 C4;
              NTEST;
              NOSPLIT 4;
              NOTERMINAL 2;
              NLIMIT 2;
              SURROGATE 1;
              SFIT C5.
            """, workbook: Workbook(name: sheet.name, sheets: [sheet]), sheetID: sheet.id)
        XCTAssertNil(outcome.issue)
        XCTAssertEqual(outcome.worksheet.columns.last?.values, response.map(Cell.number))
    }

    func testSurrogateOrderingGroupsCloseAssociationsBeforeApplyingTheLimit() throws {
        for (weightDifference, expected) in [(0.0, [0.0, 10, 10]), (8e-6, [0.0, 10, 10]), (2e-5, [10.0, 10, 0])] {
            let response = [0.0, 0, 0, 0, 10, 10, 10]
            let sheet = Worksheet(id: 1, name: "Surrogate order", rowCount: response.count, columns: [
                Column(id: "C1", name: "Y", kind: .numeric, values: response.map(Cell.number)),
                Column(id: "C2", name: "Primary", kind: .numeric, values: [0.0, 0, 0, 0, 1, 1, 1].map(Cell.number)),
                Column(id: "C3", name: "Earlier", kind: .numeric, values: [0.0, 0, 0, 0, 0, 1, 1].map(Cell.number)),
                Column(id: "C4", name: "Later", kind: .numeric, values: [0.0, 0, 0, 0, 1, 0, 1].map(Cell.number)),
                Column(id: "C5", name: "Weights", kind: .numeric,
                       values: [1.0, 1, 1, 1, 1, 1 - weightDifference, 1].map(Cell.number)),
            ])
            let workbook = Workbook(name: sheet.name, sheets: [sheet])
            let result = try SessionCommands.execute("""
                RTREE;
                  RESPONSE C1;
                  CONTINUOUS C2 C4 C3;
                  WEIGHT C5;
                  NTEST;
                  NOSPLIT 4;
                  NOTERMINAL 2;
                  NLIMIT 2;
                  SURROGATE 1.
                """, workbook: workbook, sheetID: sheet.id)
            XCTAssertNil(result.issue)
            let project = try SigmaProject.decode(SigmaProject(workbook: result.workbook, runs: result.reports).encode())
            let prediction = try SessionCommands.execute("""
                RTPREDICT 1 0;
                  KPREDICTORS * 1 0;
                  KPREDICTORS * 1 *;
                  KPREDICTORS * * 1;
                  SPCLASS C6.
                """, workbook: project.workbook, sheetID: sheet.id, availableModels: project.runs)
            XCTAssertNil(prediction.issue)
            XCTAssertEqual(prediction.worksheet.columns.last?.values.prefix(3), ArraySlice(expected.map(Cell.number)))
        }
    }

    func testNearZeroSurrogateAssociationUsesTheDefaultBranch() throws {
        let response: [Double] = [0, 0, 0, 0, 0, 10, 10, 10, 10]
        let primary: [Cell] = Array(repeating: .number(0), count: 5)
            + Array(repeating: .number(1), count: 3) + [.missing]
        let surrogate = Array(repeating: 0.0, count: 7) + [1, 1]
        let weights = Array(repeating: 1.0, count: 7) + [1e-6, 1]
        let sheet = Worksheet(id: 1, name: "Surrogates", rowCount: response.count, columns: [
            Column(id: "C1", name: "Y", kind: .numeric, values: response.map(Cell.number)),
            Column(id: "C2", name: "Primary", kind: .numeric, values: primary),
            Column(id: "C3", name: "Surrogate", kind: .numeric, values: surrogate.map(Cell.number)),
            Column(id: "C4", name: "Weight", kind: .numeric, values: weights.map(Cell.number)),
        ])
        let outcome = try SessionCommands.execute("""
            RTREE;
              RESPONSE C1;
              CONTINUOUS C2 C3;
              WEIGHT C4;
              NTEST;
              NOSPLIT 4;
              NOTERMINAL 1;
              NLIMIT 2;
              SFIT C5.
            """, workbook: Workbook(name: sheet.name, sheets: [sheet]), sheetID: sheet.id)
        XCTAssertNil(outcome.issue)
        let fitted = try XCTUnwrap(outcome.worksheet.columns.last?.values.last?.number)
        XCTAssertEqual(fitted, 10.0 / 6, accuracy: 1e-12)
    }

    func testCARTPenaltiesChangeSplitSelectionAtTheNativeMultipliers() throws {
        let response: [Double] = [0, 0, 0, 10, 10, 10, 0, 10]
        let sparse: [Cell] = [.number(0), .number(0), .number(0), .number(1), .number(1), .number(1), .missing, .missing]
        let complete: [Double] = [0, 0, 0, 1, 1, 1, 0, 0]
        let sheet = Worksheet(id: 1, name: "Penalty", rowCount: response.count, columns: [
            Column(id: "C1", name: "Y", kind: .numeric, values: response.map(Cell.number)),
            Column(id: "C2", name: "Sparse", kind: .numeric, values: sparse),
            Column(id: "C3", name: "Complete", kind: .numeric, values: complete.map(Cell.number)),
            Column(id: "C4", name: "Categories", kind: .numeric, values: response.indices.map { .number(Double($0)) }),
        ])
        let book = Workbook(name: sheet.name, sheets: [sheet])
        func command(_ predictors: String, _ penalty: String) -> String {
            let clauses = ["RTREE", "RESPONSE C1", predictors.replacingOccurrences(of: "; ", with: ";\n  "),
                           "NTEST", "NOSPLIT 4", "NOTERMINAL 2", "NLIMIT 2", "SURROGATE 0", penalty]
            return clauses.joined(separator: ";\n  ") + "."
        }
        func assertSplit(_ predictors: String, _ penalty: String, _ expected: String,
                         file: StaticString = #filePath, line: UInt = #line) throws {
            let outcome = try SessionCommands.execute(command(predictors, penalty), workbook: book, sheetID: sheet.id)
            XCTAssertNil(outcome.issue, file: file, line: line)
            let tables = try XCTUnwrap(outcome.reports.first?.minitabTables, file: file, line: line)
            let root = try XCTUnwrap(tables.first { $0.title == "Узлы дерева" }?.rows.first, file: file, line: line)
            XCTAssertTrue(root[3].text.hasPrefix(expected + " "), root[3].text, file: file, line: line)
            let label = penalty.hasPrefix("MPENALTY") ? "Штраф за пропуски" : "Штраф за число категорий"
            XCTAssertTrue(tables.first?.rows.contains { $0[0] == .text(label) } == true, file: file, line: line)
        }
        // The unpenalized gains are 150 (sparse), 120 (complete) and 200 (eight categories).
        try assertSplit("CONTINUOUS C2 C3", "MPENALTY 0.5", "Sparse")
        try assertSplit("CONTINUOUS C2 C3", "MPENALTY 1", "Complete")
        try assertSplit("CATEGORICAL C4; CONTINUOUS C3", "CPENALTY 0.5", "Categories")
        try assertSplit("CATEGORICAL C4; CONTINUOUS C3", "CPENALTY 1", "Complete")
        for invalid in ["MPENALTY -0.1", "MPENALTY 2.1", "CPENALTY -1", "CPENALTY 5.1"] {
            let outcome = try SessionCommands.execute(command("CONTINUOUS C2 C3", invalid), workbook: book, sheetID: sheet.id)
            XCTAssertNotNil(outcome.issue)
        }
    }
}
