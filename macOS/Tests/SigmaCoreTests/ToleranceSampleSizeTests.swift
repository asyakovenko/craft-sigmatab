import XCTest
@testable import SigmaCore

final class ToleranceSampleSizeTests: XCTestCase {
    func testPublishedWasherPlanningAndStorage() throws {
        let sheet = Worksheet(id: 1, name: "План", rowCount: 0, columns: [])
        let book = Workbook(name: sheet.name, sheets: [sheet])
        let outcome = try SessionCommands.execute("""
            SSTI;
              MPPERCENT 96 97;
              SSAMPLE C1;
              SNPSAMPLE C2;
              SMERROR C3.
            SSTI;
              SAMPLE 50 100;
              SMERROR C4;
              SNPMERROR C5.
            """, workbook: book, sheetID: sheet.id)
        XCTAssertNil(outcome.issue)
        guard outcome.issue == nil else { return }
        let columns = outcome.worksheet.columns
        XCTAssertEqual(columns[0].values.map(\.number), [2480, 525])
        XCTAssertEqual(columns[1].values.map(\.number), [4654, 1036])
        XCTAssertEqual(try XCTUnwrap(columns[2].values[0].number), 1, accuracy: 1e-12)
        XCTAssertEqual(try XCTUnwrap(columns[2].values[1].number), 2, accuracy: 1e-12)
        XCTAssertEqual(try XCTUnwrap(columns[3].values[0].number), 4.40151076606, accuracy: 1e-8)
        XCTAssertEqual(try XCTUnwrap(columns[3].values[1].number), 3.69136635865, accuracy: 1e-8)
        XCTAssertEqual(try XCTUnwrap(columns[4].values[0].number), 4.28462804687, accuracy: 1e-8)
        XCTAssertEqual(try XCTUnwrap(columns[4].values[1].number), 4.64348473967, accuracy: 1e-8)
        let project = SigmaProject(workbook: outcome.workbook, runs: outcome.reports)
        XCTAssertEqual(try SigmaProject.decode(project.encode()), project)
    }

    func testDialogOutputSelectionSurvivesMPX() throws {
        var sheet = Worksheet(id: 1, name: "План", rowCount: 0, columns: [])
        sheet.dataRevision = UUID()
        let book = Workbook(name: sheet.name, sheets: [sheet])
        let output = try SessionCommands.execute("SSTI;\nMPPERCENT 96 97;\nNODEFAULT;\nTRESULTS.", workbook: book, sheetID: sheet.id)
        XCTAssertNil(output.issue)
        let project = SigmaProject(workbook: output.workbook, runs: output.reports)
        XCTAssertFalse(project.isOutdated(try XCTUnwrap(project.runs.first)))
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension("mpx")
        defer { try? FileManager.default.removeItem(at: file) }
        try MinitabProjectWriting.encode(project).write(to: file)
        let restored = try WorkbookReading.openProject(file)
        let tables = try XCTUnwrap(restored.runs.first?.minitabTables)
        XCTAssertEqual(tables.count, 1)
        XCTAssertEqual(tables[0].rows.map { $0[1].number }, [2480, 525])
        XCTAssertEqual(tables[0].rows.map { $0[2].number }, [4654, 1036])
    }

    func testOneSidedRangeAndLargeSamples() throws {
        let sheet = Worksheet(id: 1, name: "План", rowCount: 0, columns: [])
        let book = Workbook(name: sheet.name, sheets: [sheet])
        let outcome = try SessionCommands.execute("""
            SSTI;
              SAMPLE 50:100/50;
              ITYPE 1;
              TRESULTS;
              SSAMPLE C1;
              SNPSAMPLE C2.
            """, workbook: book, sheetID: sheet.id)
        XCTAssertNil(outcome.issue)
        let plan = try XCTUnwrap(outcome.reports.first?.toleranceSampleSize)
        XCTAssertEqual(plan.options.sections, [.results])
        XCTAssertEqual(outcome.worksheet.columns[0].values.map(\.number), [50, 100])
        XCTAssertEqual(outcome.worksheet.columns[1].values.map(\.number), [50, 100])
        XCTAssertEqual(try XCTUnwrap(plan.rows.first?.normal.maximumCoverage), 0.9932897913673452, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(plan.rows.first?.nonparametric.maximumCoverage), 0.9989746601327679, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(plan.rows.first?.achievedConfidence), 0.9230550247232868, accuracy: 1e-10)

        let large = try ToleranceSampleSize.plan(.sampleSizes([2_000_000, 1_000_000_000]))
        XCTAssertEqual(try XCTUnwrap(large.rows[0].normal.maximumCoverage), 0.9503759564382577, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(large.rows[1].normal.maximumCoverage), 0.9500168508896166, accuracy: 1e-9)
    }

    func testDocumentedMarginAndRejectedStorageAreAtomic() throws {
        let sheet = Worksheet(id: 1, name: "План", rowCount: 0, columns: [])
        let book = Workbook(name: sheet.name, sheets: [sheet])
        let outcome = try SessionCommands.execute("""
            SSTI;
              MERROR 2;
              SSAMPLE C1;
              SNPSAMPLE C2.
            """, workbook: book, sheetID: sheet.id)
        XCTAssertNil(outcome.issue)
        XCTAssertEqual(outcome.worksheet.columns.first?.values.first?.number, 525)
        XCTAssertEqual(outcome.worksheet.columns.last?.values.first?.number, 1036)

        let rejected = try SessionCommands.execute("""
            SSTI;
              SAMPLE 50;
              SMERROR C1;
              SNPMERROR C1.
            """, workbook: book, sheetID: sheet.id)
        XCTAssertNotNil(rejected.issue)
        XCTAssertEqual(rejected.workbook, book)
        XCTAssertThrowsError(try ToleranceSampleSize.plan(.maximumCoverages([0.95])))
        XCTAssertThrowsError(try ToleranceSampleSize.plan(.sampleSizes([50]), cancellation: { throw CancellationError() }))
    }
}
