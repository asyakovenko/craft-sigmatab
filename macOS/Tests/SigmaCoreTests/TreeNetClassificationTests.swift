import Foundation
import XCTest
@testable import SigmaCore

final class TreeNetClassificationTests: XCTestCase {
    @MainActor
    func testBCTMODELTunesClassificationAndRetainsWinnerAfterReopening() async throws {
        let rows = (0..<96).map { row in
            let group = row % 2
            return "\(group),\(group),\(row % 3)"
        }
        let csv = (["Outcome,Signal,Noise"] + rows).joined(separator: "\n")
        let book = try DelimitedWorkbook.read(Data(csv.utf8), name: "Classification tuning")
        let id = try XCTUnwrap(book.sheets.first?.id)
        let result = try await SessionCommands.executeInBackground("""
            BCTREE;
              RESPONSE C1;
              CONTINUOUS C2 C3;
              NTEST;
              MAXLKH;
              NODEFAULT;
              TSUMMARY;
              GOPART 1 2;
              NTREE 2;
              LRATE 0.125;
              SUBSAMPLE 1;
              SPCLASS C4;
              SBCTREE.
            BCTMODEL 1;
              LRATE 0.25 0.125;
              SUBSAMPLE 1 0.75;
              MAXNODE 2;
              NPRED 9;
              NTREE 3;
              FULLCOMB.
            """, workbook: book, sheetID: id)
        XCTAssertNil(result.issue)
        let tuned = try XCTUnwrap(result.reports.last)
        XCTAssertEqual(tuned.treeNetClassificationObjectID, 2)
        XCTAssertTrue(tuned.canTuneTreeNetModel)
        XCTAssertEqual(result.worksheet.columns.map(\.name).suffix(2), ["C4", "Class_1"])
        let comparison = try XCTUnwrap(tuned.minitabTables?.first)
        XCTAssertEqual(comparison.rows.count, 4)
        let rate = try XCTUnwrap(comparison.headers.firstIndex(of: "Темп обучения"))
        let fraction = try XCTUnwrap(comparison.headers.firstIndex(of: "Доля подвыборки"))
        XCTAssertEqual(comparison.rows.map { $0[rate].number }, [0.125, 0.25, 0.125, 0.25])
        XCTAssertEqual(comparison.rows.map { $0[fraction].number }, [0.75, 0.75, 1, 1])
        XCTAssertEqual(comparison.rows.map { $0.last?.number }, [2, 2, 2, 2])
        let loss = try XCTUnwrap(comparison.headers.firstIndex(of: TreeNetClassification.Criterion.likelihood.title))
        let winner = try XCTUnwrap(comparison.rows.first { $0[0].text.hasSuffix("*") })
        XCTAssertEqual(winner[loss].number, comparison.rows.compactMap { $0[loss].number }.min())
        XCTAssertEqual(winner[rate].number, 0.25)
        XCTAssertEqual(tuned.minitabGraphs?.count, 1)

        let project = SigmaProject(workbook: result.workbook, runs: result.reports)
        let native = try SigmaProject.decode(project.encode())
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: url) }
        try MinitabProjectWriting.encode(project).write(to: url)
        let exchange = try WorkbookReading.openProject(url)
        for reopened in [native, exchange] {
            let sheet = try XCTUnwrap(reopened.workbook.sheets.first)
            XCTAssertEqual(reopened.runs.last?.minitabGraphs, tuned.minitabGraphs)
            let next = try await SessionCommands.executeInBackground("""
                BCTMODEL 2;
                  MAXTDEPTH 2.
                BCPREDICT 3;
                  KPREDICTORS 0 0;
                  KPREDICTORS 1 0.
                """, workbook: reopened.workbook, sheetID: sheet.id, availableModels: reopened.runs)
            XCTAssertNil(next.issue)
            XCTAssertEqual(next.reports.first?.treeNetClassificationObjectID, 3)
            let nextComparison = try XCTUnwrap(next.reports.first?.minitabTables?.first)
            XCTAssertEqual(nextComparison.rows.count, 1)
            XCTAssertEqual(nextComparison.rows[0][rate].number, winner[rate].number)
            XCTAssertEqual(nextComparison.rows[0][fraction].number, winner[fraction].number)
            XCTAssertEqual(nextComparison.headers.last, "Макс. глубина")
            XCTAssertEqual(next.reports.last?.minitabTables?.first?.rows.map { $0[2].number }, [0, 1])
        }
    }

    @MainActor
    func testBinaryTreeNetPartialDependenceUsesHalfLogOddsAndSurvivesReopening() async throws {
        let events = [0, 1, 3, 4]
        let rows = events.enumerated().flatMap { index, count in
            (0..<4).map { row in "\(row < count ? 1 : 0),\(index / 2),\(index.isMultiple(of: 2) ? "A" : "B"),0" }
        }
        let csv = (["Event,Intensity,Type,Constant"] + rows).joined(separator: "\n")
        let book = try DelimitedWorkbook.read(Data(csv.utf8), name: "Binary partial dependence")
        let id = try XCTUnwrap(book.sheets.first?.id)
        let result = try await SessionCommands.executeInBackground("""
            BCTREE;
              RESPONSE C1;
              EVENT 1;
              CONTINUOUS C2 C4;
              CATEGORICAL C3;
              NTEST;
              NTREE 1;
              MAXNODE 4;
              LRATE 0.5;
              SUBSAMPLE 1;
              NODEFAULT;
              GOPART 2 2;
              GTPART 1 2;
              SBCTREE.
            """, workbook: book, sheetID: id)
        XCTAssertNil(result.issue)
        let run = try XCTUnwrap(result.reports.first)
        let graphs = try XCTUnwrap(run.minitabGraphs)
        let line = try XCTUnwrap(graphs.lazy.compactMap(\.xy).first)
        XCTAssertEqual(line.yAxis, "½ логарифма шансов события")
        XCTAssertEqual(line.series[0].points.map(\.x), [0, 1])
        for (point, expected) in zip(line.series[0].points, [-0.375, 0.375]) {
            XCTAssertEqual(point.y, expected, accuracy: 1e-12)
        }
        let pair = try XCTUnwrap(graphs.lazy.compactMap(\.pairedDependence).first)
        XCTAssertEqual(pair.responseAxis, line.yAxis)
        XCTAssertEqual(pair.points.map(\.fit).sorted(), [-0.5, -0.25, 0.25, 0.5])

        let project = SigmaProject(workbook: result.workbook, runs: result.reports)
        let native = try SigmaProject.decode(project.encode())
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: url) }
        try MinitabProjectWriting.encode(project).write(to: url)
        let exchange = try WorkbookReading.openProject(url)
        for reopened in [native, exchange] {
            let report = try XCTUnwrap(reopened.runs.first)
            let sheet = try XCTUnwrap(reopened.workbook.sheets.first)
            XCTAssertEqual(report.treeNetPartialDependenceColumns, ["C2", "C4", "C3"])
            let additional = try TreeNetRegression.partialDependence(of: report, predictorID: "C3", in: sheet,
                                                                      centered: true)
            let scatter = try XCTUnwrap(additional.minitabGraphs?.first?.individualValuePlots?.first)
            XCTAssertEqual(scatter.reference, 0)
            let values = scatter.panels[0].groups.compactMap { $0.values.first }
            XCTAssertEqual(values, [-0.125, 0.125])
        }

        var winner = run
        winner.automaticClassificationModel = .init(id: 7, classes: [.number(1), .number(0)], kind: .numeric, threshold: 0.5)
        var alternative = winner
        alternative.automaticClassificationModel?.logisticAlternative = true
        alternative.storedTreeNetClassification = nil
        try MinitabProjectWriting.encode(SigmaProject(workbook: result.workbook, runs: [winner])).write(to: url)
        let reopened = try WorkbookReading.openProject(url)
        let savedWinner = try XCTUnwrap(reopened.runs.first)
        XCTAssertEqual(savedWinner.automaticClassificationModel?.id, 7)
        let source = try XCTUnwrap(reopened.workbook.sheets.first)
        let commands = try SessionCommands.execute("ACGOPART 7 C2.\nACGTPART 7 C2 C3.",
            workbook: reopened.workbook, sheetID: source.id, availableModels: [alternative, savedWinner])
        XCTAssertNil(commands.issue)
        XCTAssertEqual(commands.reports.count, 2)
        let commandLine = try XCTUnwrap(commands.reports.first?.minitabGraphs?.first?.xy)
        XCTAssertEqual(commandLine.yAxis, line.yAxis)
        XCTAssertEqual(commandLine.series[0].points, line.series[0].points)
        let commandPair = try XCTUnwrap(commands.reports.last?.minitabGraphs?.first?.pairedDependence)
        XCTAssertEqual(commandPair.responseAxis, pair.responseAxis)
        XCTAssertEqual(commandPair.xAxis, "Intensity")
        XCTAssertEqual(commandPair.levelAxis, "Type")
        XCTAssertEqual(commandPair.points.map(\.fit).sorted(), pair.points.map(\.fit).sorted())
        XCTAssertEqual(commands.workbook, reopened.workbook)
        var otherWinner = alternative
        otherWinner.automaticClassificationModel?.logisticAlternative = nil
        for command in ["ACGOPART 7 C2.", "ACGTPART 7 C2 C3."] {
            let rejected = try SessionCommands.execute(command, workbook: reopened.workbook, sheetID: source.id,
                                                       availableModels: [otherWinner])
            XCTAssertTrue(rejected.issue?.contains("победитель ATCLASS — TreeNet") == true)
            XCTAssertTrue(rejected.reports.isEmpty)
        }
    }

    @MainActor
    func testMultinomialTreeNetPartialDependenceUsesEachClassFitAndSurvivesReopening() async throws {
        let cells = ["AAB", "AAC", "BBC", "BCC"]
        let rows = cells.enumerated().flatMap { index, labels in
            labels.map { "\($0),\(index / 2),\(index.isMultiple(of: 2) ? "Low" : "High")" }
        }
        let csv = (["Class,Intensity,Type"] + rows).joined(separator: "\n")
        let book = try DelimitedWorkbook.read(Data(csv.utf8), name: "Multinomial partial dependence")
        let id = try XCTUnwrap(book.sheets.first?.id)
        let fit = """
            BCTREE;
              RESPONSE C1;
              CONTINUOUS C2;
              CATEGORICAL C3;
              NTEST;
              NTREE 1;
              MAXNODE 4;
              LRATE 0.5;
              SUBSAMPLE 1;
              NODEFAULT;
              GOPART 1 2;
              GTPART 1 2;
              SBCTREE.
            """
        let result = try await SessionCommands.executeInBackground(fit, workbook: book, sheetID: id)
        XCTAssertNil(result.issue)
        let run = try XCTUnwrap(result.reports.first)
        let graphs = try XCTUnwrap(run.minitabGraphs)
        let classLabels = ["A", "B", "C"]
        XCTAssertEqual(graphs.compactMap(\.xy).count, 3)
        XCTAssertEqual(graphs.compactMap(\.pairedDependence).count, 3)
        let expectedLines = [[0.5, -0.5], [-0.25, 0.25], [-0.25, 0.25]]
        let expectedPairs = [[0.5, 0.5, -0.5, -0.5], [0, -0.5, 0.5, 0], [-0.5, 0, 0, 0.5]]
        for (index, label) in classLabels.enumerated() {
            let classGraphs = graphs.filter { $0.title.hasSuffix("Класс \(label)") }
            let line = try XCTUnwrap(classGraphs.compactMap(\.xy).first)
            XCTAssertEqual(line.series[0].points.map(\.x), [0, 1])
            for (point, expected) in zip(line.series[0].points, expectedLines[index]) {
                XCTAssertEqual(point.y, expected, accuracy: 1e-12)
            }
            let pair = try XCTUnwrap(classGraphs.compactMap(\.pairedDependence).first)
            let values = pair.points.sorted { a, b in
                a.x == b.x ? a.level.text > b.level.text : a.x.text < b.x.text
            }.map(\.fit)
            XCTAssertEqual(values.count, 4)
            for (value, expected) in zip(values, expectedPairs[index]) {
                XCTAssertEqual(value, expected, accuracy: 1e-12)
            }
        }

        // Numeric cuts need more than three observations on each side.
        let continuousRows = cells.enumerated().flatMap { index, labels in
            (labels + labels).map { "\($0),\(index / 2),\(index % 2)" }
        }
        let continuousCSV = (["Class,Intensity,Type"] + continuousRows).joined(separator: "\n")
        let continuous = try DelimitedWorkbook.read(Data(continuousCSV.utf8), name: "Numeric pairs")
        let continuousFit = fit.replacingOccurrences(of: "CONTINUOUS C2;", with: "CONTINUOUS C2 C3;")
            .replacingOccurrences(of: "CATEGORICAL C3;", with: "")
            .replacingOccurrences(of: "GTPART 1 2;", with: "GTPART 1 2;\n  SURFACE;\n  GCONTOUR;")
        let numeric = try await SessionCommands.executeInBackground(continuousFit, workbook: continuous,
                                                                    sheetID: try XCTUnwrap(continuous.sheets.first?.id))
        XCTAssertNil(numeric.issue)
        let numericTables = try XCTUnwrap(numeric.reports.first?.minitabTables)
        XCTAssertEqual(ScatterPlot3D.plots(in: numericTables).count, 3)
        XCTAssertEqual(ContourPlot.plots(in: numericTables).count, 3)
        for label in classLabels {
            XCTAssertTrue(numericTables.contains { $0.section == "TreeNet · Пары предикторов" && $0.title?.hasSuffix("Класс \(label)") == true })
        }

        let project = SigmaProject(workbook: result.workbook, runs: result.reports)
        let native = try SigmaProject.decode(project.encode())
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: url) }
        try MinitabProjectWriting.encode(project).write(to: url)
        let exchange = try WorkbookReading.openProject(url)
        for reopened in [native, exchange] {
            let report = try XCTUnwrap(reopened.runs.first)
            let sheet = try XCTUnwrap(reopened.workbook.sheets.first)
            XCTAssertEqual(report.treeNetPartialDependenceColumns, ["C2", "C3"])
            XCTAssertEqual(report.minitabGraphs, graphs)
            let additional = try TreeNetRegression.partialDependence(of: report, predictorID: "C2", in: sheet,
                                                                      centered: true)
            XCTAssertEqual(additional.minitabGraphs?.count, 3)
            for (graph, expected) in zip(try XCTUnwrap(additional.minitabGraphs), expectedLines) {
                let line = try XCTUnwrap(graph.xy)
                XCTAssertEqual(line.referenceY, 0)
                for (point, value) in zip(line.series[0].points, expected) {
                    XCTAssertEqual(point.y, value, accuracy: 1e-12)
                }
            }
            let paired = try TreeNetRegression.pairedDependence(of: report, xID: "C3", yID: "C2", in: sheet,
                                                                  centered: false)
            XCTAssertEqual(paired.minitabGraphs, graphs.filter { $0.pairedDependence != nil })
        }
    }

    func testTreeNetNumericSplitUsesNativeWeightedSums() throws {
        let residuals = [
            1.5066825981633267, 0.502407585528398, 0.09642024399040766, 1.4794162854583521,
            1.618300629389201, 0.07004603839578273, 0.23579456899578735, -0.522623715251777, 0
        ]
        let water = [37.5, 46.5, 46.5, 37.5, 42, 46.5, 42, 46.5, 45].map(Cell.number)
        let stability = [38.9, 36.6, 36.6, 38.2, 37.8, 37.5, 39.4, 37.4, 38].map(Cell.number)
        let predictors = [
            CARTRegression.Predictor(column: .init(id: "C1", name: "Water", kind: .numeric, values: water), categorical: false),
            CARTRegression.Predictor(column: .init(id: "C2", name: "Stability", kind: .numeric, values: stability), categorical: false)
        ]
        var options = CARTRegression.Options()
        options.minimumParent = 6
        options.maximumLeaves = 2
        let fit = try CARTRegression.fitResidualTree(
            residuals, weights: Array(repeating: 1, count: residuals.count), values: [water, stability],
            predictors: predictors, training: Array(0..<8), categoryLevelCounts: [], options: options, cancellation: {}
        )
        // The native cuts are tied on complementary groups. The first predictor is retained.
        XCTAssertEqual(fit.importance[0], 2.7541387014780048, accuracy: 1e-14)
        XCTAssertEqual(fit.importance[1], 0)
        XCTAssertEqual(fit.adjustments[8], 0.03656253816570293, accuracy: 1e-14)
    }

    @MainActor
    func testBinaryTreeNetInitialOddsUseTheFirstTreeSample() async throws {
        let rows = [0, 1, 1, 0, 0, 0, 0, 1].map { "\($0),1" }
        let csv = (["Outcome,Constant"] + rows).joined(separator: "\n")
        let book = try DelimitedWorkbook.read(Data(csv.utf8), name: "Binary startup")
        let id = try XCTUnwrap(book.sheets.first?.id)
        let result = try await SessionCommands.executeInBackground("""
            BCTREE;
              RESPONSE C1;
              EVENT 1;
              CONTINUOUS C2;
              NTEST;
              NTREE 1;
              LRATE 0.5;
              SUBSAMPLE 0.5;
              BRANDOMIZE 12345;
              SEPROB C3 C4;
              SBCTREE.
            """, workbook: book, sheetID: id)
        XCTAssertNil(result.issue)
        let model = try XCTUnwrap(result.reports.first?.storedTreeNetClassification)
        // MtbCore.dll draws one-based rows 2, 3, 7 and 8, containing three events.
        XCTAssertEqual(try XCTUnwrap(model.initial.first), log(3) / 2, accuracy: 1e-12)
        let event = try XCTUnwrap(result.worksheet.columns.first { $0.id == "C3" })
        for probability in event.values {
            XCTAssertEqual(try XCTUnwrap(probability.number), 0.75, accuracy: 1e-12)
        }
    }

    @MainActor
    func testBinaryTreeNetStratifiedSamplesMatchNativeOrderAndQuotas() async throws {
        let outcomes = [0, 1, 1, 0, 0, 0, 0, 1, 1, 0, 1, 0]
        let weights = [1, 0, 2, 1, 0, 1, 1, 1, 1, 1, 1, 1]
        let rows = zip(outcomes, weights).map { "\($0),1,\($1)" }
        let csv = (["Outcome,Constant,Weight"] + rows).joined(separator: "\n")
        let book = try DelimitedWorkbook.read(Data(csv.utf8), name: "Stratified binary sampling")
        let id = try XCTUnwrap(book.sheets.first?.id)
        let result = try await SessionCommands.executeInBackground("""
            BCTREE;
              RESPONSE C1;
              EVENT 1;
              CONTINUOUS C2;
              WEIGHT C3;
              NTEST;
              NTREE 4;
              LRATE 0.5;
              STSAMPLE 0.6 0.5;
              BRANDOMIZE 12345;
              SEPROB C4 C5;
              SBCTREE.
            """, workbook: book, sheetID: id)
        XCTAssertNil(result.issue)
        let model = try XCTUnwrap(result.reports.first?.storedTreeNetClassification)
        // Four native draws give weighted event proportions of 2/5, 3/6, 3/6 and 3/6.
        XCTAssertEqual(try XCTUnwrap(model.initial.first), log(2.0 / 3) / 2, accuracy: 1e-12)
        let event = try XCTUnwrap(result.worksheet.columns.first { $0.id == "C4" })
        XCTAssertEqual(try XCTUnwrap(event.values.first?.number), 0.48778122500975435, accuracy: 1e-12)
        XCTAssertEqual(event.values[1], .missing)
        XCTAssertEqual(event.values[4], .missing)

        XCTAssertEqual(result.reports.first?.treeNetTuningAllowsSubsample, false)
        let tuned = try await SessionCommands.executeInBackground("""
            BCTMODEL 1;
              LRATE 0.5;
              SUBSAMPLE 0.75 1.
            """, workbook: result.workbook, sheetID: id, availableModels: result.reports)
        XCTAssertNil(tuned.issue)
        let comparison = try XCTUnwrap(tuned.reports.first?.minitabTables?.first)
        XCTAssertEqual(comparison.rows.count, 1)
        let eventFraction = try XCTUnwrap(comparison.headers.firstIndex(of: "Доля событий в подвыборке"))
        XCTAssertEqual(comparison.rows[0][eventFraction...eventFraction + 1], [.number(0.6), .number(0.5)])
        XCTAssertEqual(tuned.worksheet.columns.first { $0.name == "P(1)_1" }?.values, event.values)
    }

    func testTreeNetHoldoutMatchesNativeRows() throws {
        let count = 30
        let rows = Array(0..<count).map { $0 * 2 }
        let responses = rows.map { Double($0) }
        for (seed, oneBasedRows) in [(12_345, [1, 2, 4, 6, 8, 12, 13, 20, 22, 23, 24, 26]), (6, [2, 5, 15, 18])] {
            var options = CARTRegression.Options()
            options.validation = .holdout(0.3)
            options.seed = seed
            let assignment = try CARTRegression.boostingValidation(rows: rows, responses: responses, options: options,
                                                                   rowCount: count * 2, cancellation: {})
            XCTAssertEqual(assignment.groups, [oneBasedRows.map { $0 - 1 }])
            let testRows = assignment.column.indices.filter { assignment.column[$0] == .text("Test") }
            XCTAssertEqual(testRows, oneBasedRows.map { ($0 - 1) * 2 })
            XCTAssertEqual(assignment.train.count, count - oneBasedRows.count)
            XCTAssertEqual(assignment.column[1], .missing)
        }
    }

    @MainActor
    func testBCTMODELRestoresTheSelectedSubsetAndAppendsStorage() async throws {
        let rows = (0..<48).map { row in
            let signal = row < 24 ? 0 : 1
            return "\(signal),\(signal),1,2"
        }
        let csv = (["Outcome,Signal,Unused,Core"] + rows).joined(separator: "\n")
        let book = try DelimitedWorkbook.read(Data(csv.utf8), name: "Elimination")
        let sheet = try XCTUnwrap(book.sheets.first)
        let trained = try await SessionCommands.executeInBackground("""
            BCTREE;
              RESPONSE C1;
              CONTINUOUS C2-C4;
              BOTTOM;
              CORE C4;
              NSTEP 1;
              BOTH;
              CVTEST 3;
              NTREE 3;
              LRATE 0.25;
              SUBSAMPLE 1;
              MAXLKH;
              SPCLASS C5;
              SBCTREE.
            """, workbook: book, sheetID: sheet.id)
        XCTAssertNil(trained.issue)
        let run = try XCTUnwrap(trained.reports.first)
        let evaluation = try XCTUnwrap(run.minitabTables?.first)
        XCTAssertEqual(evaluation.rows.map { $0[0].text }, ["1*", "2"])
        XCTAssertEqual(evaluation.rows.last?.last?.text, "Unused, Signal")
        XCTAssertEqual(run.treeNetAlternativeModelNumbers, [2])

        let project = SigmaProject(workbook: trained.workbook, runs: trained.reports)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: url) }
        try MinitabProjectWriting.encode(project).write(to: url)
        let reopened = try WorkbookReading.openProject(url)
        let original = try XCTUnwrap(reopened.workbook.sheets.first)
        let alternative = try await SessionCommands.executeInBackground("""
            BCTMODEL 1;
              PEMODEL 2.
            BCPREDICT 2;
              KPREDICTORS 2.
            BCTMODEL 2;
              LRATE 0.25 0.125.
            """, workbook: reopened.workbook, sheetID: original.id, availableModels: reopened.runs)
        XCTAssertNil(alternative.issue)
        XCTAssertEqual(alternative.reports.first?.treeNetClassificationPredictionInputs.map(\.name), ["Core"])
        XCTAssertEqual(alternative.reports.first?.treeNetAlternativeModelNumbers, [1])
        XCTAssertEqual(alternative.reports.dropFirst().first?.minitabTables?.first?.headers.first, "Core")
        XCTAssertEqual(alternative.reports.last?.treeNetClassificationObjectID, 3)
        XCTAssertEqual(alternative.reports.last?.treeNetClassificationPredictionInputs.map(\.name), ["Core"])
        XCTAssertEqual(alternative.worksheet.columns.first { $0.id == "C5" }, original.columns.first { $0.id == "C5" })
        XCTAssertNotNil(alternative.worksheet.columns.first { $0.name == "Class_1" })

        let importance = try await SessionCommands.executeInBackground("""
            BCTREE;
              RESPONSE C1;
              CONTINUOUS C2-C4;
              TOP;
              NSTEP 1;
              CVTEST 3;
              NTREE 3;
              SUBSAMPLE 1;
              MAXLKH;
              SBCTREE.
            """, workbook: book, sheetID: sheet.id)
        XCTAssertNil(importance.issue)
        XCTAssertEqual(importance.reports.first?.minitabTables?.first?.rows.last?.last?.text, "Signal")
        XCTAssertEqual(importance.reports.first?.treeNetClassificationPredictionInputs.count, 3)
        XCTAssertEqual(importance.reports.first?.treeNetAlternativeModelNumbers, [])
    }

    @MainActor
    func testBCTREEScoresBinaryAndMultinomialModelsAfterReopening() async throws {
        let rows = (0..<36).map { row in
            let group = row / 12
            return "\(group == 0 ? "Event" : "Other"),\(group),\(group)"
        }
        let book = try DelimitedWorkbook.read(Data((["Diagnosis,Group,Signal"] + rows).joined(separator: "\n").utf8), name: "TreeNet classes")
        let id = try XCTUnwrap(book.sheets.first?.id)
        let result = try await SessionCommands.executeInBackground("""
            BCTREE;
              RESPONSE C1;
              EVENT 'Event';
              CONTINUOUS C3;
              NTEST;
              NTREE 1;
              LRATE 1;
              SUBSAMPLE 1;
              SEPROB C4 C5;
              SPCLASS C6;
              SBCTREE.
            BCTREE;
              RESPONSE C2;
              CONTINUOUS C3;
              NTEST;
              NTREE 1;
              LRATE 1;
              SUBSAMPLE 1;
              SBCTREE.
            """, workbook: book, sheetID: id)
        XCTAssertNil(result.issue)
        XCTAssertEqual(result.reports.count, 2)
        let p = try XCTUnwrap(result.worksheet.columns.first { $0.id == "C4" }?.values.first?.number)
        // The native binary Newton step adds 1.5 to the half log odds of a pure event leaf.
        XCTAssertEqual(p, 1 / (1 + 2 * exp(-3)), accuracy: 1e-12)
        XCTAssertEqual(result.worksheet.columns.first { $0.id == "C6" }?.values.first, .text("Event"))

        let project = SigmaProject(workbook: result.workbook, runs: result.reports)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: url) }
        try MinitabProjectWriting.encode(project).write(to: url)
        let reopened = try WorkbookReading.openProject(url)
        let input = try XCTUnwrap(reopened.workbook.sheets.first)
        let scored = try await SessionCommands.executeInBackground("""
            BCPREDICT 2;
              KPREDICTORS 0;
              KPREDICTORS 1;
              KPREDICTORS 2.
            BCTMODEL 2;
              LRATE 1 0.5.
            """, workbook: reopened.workbook, sheetID: input.id, availableModels: reopened.runs)
        XCTAssertNil(scored.issue)
        let tuned = try XCTUnwrap(scored.reports.last)
        XCTAssertEqual(tuned.treeNetClassificationObjectID, 3)
        let comparison = try XCTUnwrap(tuned.minitabTables?.first)
        XCTAssertEqual(comparison.rows.count, 2)
        XCTAssertFalse(comparison.headers.contains(TreeNetClassification.Criterion.roc.title))
        let predictions = try XCTUnwrap(scored.reports.first?.minitabTables?.first?.rows)
        XCTAssertEqual(predictions.map { $0[1] }, [.number(0), .number(1), .number(2)])
        for (index, row) in predictions.enumerated() {
            let probabilities = row.dropFirst(2).compactMap(\.number)
            XCTAssertEqual(probabilities.reduce(0, +), 1, accuracy: 1e-12)
            XCTAssertEqual(probabilities[index], 1 / (1 + 2 * exp(-3)), accuracy: 1e-12)
        }
    }
}
