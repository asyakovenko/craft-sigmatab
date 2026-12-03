import XCTest
@testable import SigmaCore

final class StabilityStudyTests: XCTestCase {
    func testOriginalFixedBatchPredictionSurvivesMinitabRoundTrip() throws {
        guard let folder = ProcessInfo.processInfo.environment["MINITAB_STABILITY_SAMPLES"] else {
            throw XCTSkip("MINITAB_STABILITY_SAMPLES is not set")
        }
        let directory = URL(fileURLWithPath: folder)
        let original = try WorkbookReading.openProject(directory.appendingPathComponent("ShelfLife_model.MWX"))
        let sheet = try XCTUnwrap(original.workbook.sheets.first)
        let mwx = try MinitabWorksheetWriting.encode(sheet, runs: original.runs)
        let mpx = try MinitabProjectWriting.encode(original)
        var projects = [original]
        for (ext, bytes) in [("mwx", mwx), ("mpx", mpx)] {
            let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension(ext)
            defer { try? FileManager.default.removeItem(at: url) }
            try bytes.write(to: url)
            projects.append(try WorkbookReading.openProject(url))
        }
        for project in projects {
            XCTAssertEqual(project.runs.count, 1)
            let saved = try XCTUnwrap(project.runs.first { $0.fixedBatchStabilityModel == true })
            let model = try XCTUnwrap(saved.storedLinearRegression)
            for (batch, expected) in [("1", [94.87161439, 0.8018668444, 93.23398382, 96.50924496, 92.83241269, 96.91081609]),
                                      ("2", [91.36093387, 0.8018668444, 89.72330330, 92.99856444, 89.32173217, 93.40013557])] {
                let result = try model.predict([.number(54.79), .text(batch)])
                let values = [result.value, result.standardError, result.meanLower, result.meanUpper,
                              result.predictionLower, result.predictionUpper]
                for (value, reference) in zip(values, expected) { XCTAssertEqual(value, reference, accuracy: 1e-7) }
            }
        }
        let random = try WorkbookReading.openProject(directory.appendingPathComponent("ShelfLifeRandomBatches_model.MWX"))
        XCTAssertFalse(random.runs.contains { $0.fixedBatchStabilityModel == true })
        XCTAssertNotNil(random.runs.first?.randomBatchStabilityModel)
    }

    func testPredictAfterFittingFixedBatchStability() throws {
        guard let folder = ProcessInfo.processInfo.environment["MINITAB_STABILITY_SAMPLES"] else {
            throw XCTSkip("MINITAB_STABILITY_SAMPLES is not set")
        }
        let source = URL(fileURLWithPath: folder).appendingPathComponent("ShelfLife.MWX")
        let input = try WorkbookReading.openProject(source)
        let result = try SessionCommands.execute("""
            SHELFLIFE;
            RESPONSE C4;
            TIME C2;
            BATCH C3;
            LSPEC 90.
            PREDICT C4;
            KPREDICTORS 54.79 "2".
            """, workbook: input.workbook, sheetID: input.workbook.sheets[0].id)
        XCTAssertNil(result.issue)
        let prediction = try XCTUnwrap(result.reports.last?.generalizedPrediction?.rows.first?.estimate)
        XCTAssertEqual(prediction.fit, 91.36093387, accuracy: 1e-7)
        XCTAssertEqual(try XCTUnwrap(prediction.predictionUpper), 93.40013557, accuracy: 1e-7)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension("mpx")
        defer { try? FileManager.default.removeItem(at: url) }
        try MinitabProjectWriting.encode(SigmaProject(workbook: result.workbook, runs: result.reports)).write(to: url)
        let reopened = try WorkbookReading.openProject(url)
        XCTAssertTrue(reopened.runs.contains { $0.minitabTables?.contains { $0.title == "Срок годности" } == true })
        let model = try XCTUnwrap(reopened.runs.first { $0.fixedBatchStabilityModel == true }?.storedLinearRegression)
        XCTAssertEqual(try model.predict([.number(54.79), .text("2")]).predictionUpper, 93.40013557, accuracy: 1e-7)
    }

    func testRandomStabilityForecastFromAnalysisAndOriginalModel() throws {
        guard let folder = ProcessInfo.processInfo.environment["MINITAB_STABILITY_SAMPLES"] else {
            throw XCTSkip("MINITAB_STABILITY_SAMPLES is not set")
        }
        let directory = URL(fileURLWithPath: folder)
        let original = try WorkbookReading.openProject(directory.appendingPathComponent("ShelfLifeRandomBatches_model.MWX"))
        let raw = try WorkbookReading.openProject(directory.appendingPathComponent("ShelfLifeRandomBatches.MWX"))
        let study = try SessionCommands.execute("SHELFLIFE;\nRESPONSE C4;\nTIME C2;\nBATCH C3;\nRANDOM;\nLSPEC 90.",
                                               workbook: raw.workbook, sheetID: raw.workbook.sheets[0].id)
        XCTAssertNil(study.issue)
        for project in [original, SigmaProject(workbook: study.workbook, runs: study.reports)] {
            let sheet = project.workbook.sheets[0]
            let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension("mpx")
            defer { try? FileManager.default.removeItem(at: url) }
            try MinitabProjectWriting.encode(project).write(to: url)
            for loaded in [project, try WorkbookReading.openProject(url)] {
                let result = try SessionCommands.execute("PREDICT C4;\nKPREDICTORS 53.18 \"1\";\nKPREDICTORS 53.18 *.",
                    workbook: loaded.workbook, sheetID: sheet.id, availableModels: loaded.runs)
                XCTAssertNil(result.issue)
                let rows = try XCTUnwrap(result.reports.first?.mixedPrediction?.rows)
                XCTAssertEqual(rows.count, 2)
                XCTAssertNil(rows.last?.conditional)
                let marginal = try XCTUnwrap(rows.first?.marginal)
                let conditional = try XCTUnwrap(rows.first?.conditional)
                for (estimate, expected) in [(marginal,[92.68067826,0.38119344,91.84453872,93.51681780,90.14547917,95.21587735]),
                                             (conditional,[94.37412956,0.32480667,93.71801415,95.03024496,93.27735058,95.47090853])] {
                    let ci = try XCTUnwrap(estimate.confidenceInterval), pi = try XCTUnwrap(estimate.predictionInterval)
                    for (value, reference) in zip([estimate.value,estimate.standardError,ci.lower,ci.upper,pi.lower,pi.upper], expected) {
                        XCTAssertEqual(value, reference, accuracy: 1e-6)
                    }
                }
            }
        }
    }

    func testRandomBatchLimitsAndResidualsUseOnlyCompleteRows() throws {
        var book = Workbook(name: "Random", sheets: [])
        var times = [Cell](), response = [Cell](), batch = [Cell]()
        let noise = [0.14,-0.11,-0.18,0.15]
        for group in 0..<6 {
            for t in 0..<8 {
                times.append(.number(Double(t)))
                response.append(.number(100 + Double(group) + (1 + Double(group)/8)*Double(t) + noise[(group+t)%4]))
                batch.append(.text(String(group)))
            }
        }
        times.append(.number(100))
        response.append(.missing)
        batch.append(.text("0"))
        let id = try book.addSheet(name: "Samples", columns: [
            Column(id: "C1", name: "Months", kind: .numeric, values: times),
            Column(id: "C2", name: "Response", kind: .numeric, values: response),
            Column(id: "C3", name: "Batch", kind: .text, values: batch)])
        let source = "SHELFLIFE;\nRESPONSE C2;\nTIME C1;\nBATCH C3;\nRANDOM;\nUSPEC 130;\n"
        let result = try SessionCommands.execute(source+"GSHELFLIFE;\nGFOURPACK.", workbook: book, sheetID: id)
        XCTAssertNil(result.issue)
        let run = try XCTUnwrap(result.reports.first)
        let life = try XCTUnwrap(run.metrics.first { $0.name == "Срок годности" }?.value)
        XCTAssertTrue((5..<25).contains(life))
        let tables = try XCTUnwrap(run.minitabTables)
        XCTAssertEqual(tables.first { $0.title == "Срок годности" }?.rows.first?.first, .number(50))
        let graph = try XCTUnwrap(tables.first { $0.section == StabilityStudy.plotSection })
        let crossing = try XCTUnwrap(graph.rows.first { $0[1].number == life && $0[5].number != nil })
        XCTAssertEqual(try XCTUnwrap(crossing[5].number),130,accuracy: 1e-7)
        let residuals = try XCTUnwrap(tables.first { $0.section == BalancedANOVA.residualSection })
        XCTAssertEqual(residuals.rows.count,49)
        XCTAssertEqual(residuals.rows.last,[.missing,.missing])
        let invalid = try SessionCommands.execute(source+"BPERCENT 100.", workbook: book, sheetID: id)
        XCTAssertNotNil(invalid.issue)
        XCTAssertTrue(invalid.reports.isEmpty)
    }

    func testPoolingAndConfidenceBounds() throws {
        let x = [0.0,1,2,3,4]
        let noise = [0.1,-0.2,0.2,-0.2,0.1]
        for shift in [0.0, 5.0] {
            var book = Workbook(name: "Study", sheets: [])
            let y = zip(x, noise).map { 100 - $0 + $1 }
            let id = try book.addSheet(name: "Batches", columns: [
                Column(id: "C1", name: "Time", kind: .numeric, values: (x+x).map(Cell.number)),
                Column(id: "C2", name: "Y", kind: .numeric, values: (y+y.map { $0+shift }).map(Cell.number)),
                Column(id: "C3", name: "Batch", kind: .text, values: ["A","B"].flatMap { Array(repeating: .text($0), count: 5) })
            ])
            let result = try SessionCommands.execute("SHELFLIFE;\nTIME C1;\nRESPONSE C2;\nBATCH C3;\nLSPEC 90.", workbook: book, sheetID: id)
            XCTAssertNil(result.issue)
            let run = try XCTUnwrap(result.reports.first)
            let rows = try XCTUnwrap(run.minitabTables?.first { $0.title == "Уравнения регрессии" }?.rows)
            XCTAssertEqual(rows.count, shift == 0 ? 1 : 2)
            XCTAssertEqual(rows[0][2].number!, -1, accuracy: 1e-12)
            let life = try XCTUnwrap(run.metrics.first { $0.name == "Срок годности" }?.value)
            XCTAssertTrue((8.0..<10.0).contains(life))
            let wrongDirection = try SessionCommands.execute("SHELFLIFE;\nTIME C1;\nRESPONSE C2;\nUSPEC 130.", workbook: book, sheetID: id)
            XCTAssertNil(wrongDirection.issue)
            XCTAssertFalse(wrongDirection.reports[0].metrics.contains { $0.name == "Срок годности" })
        }
    }
}
