import XCTest
@testable import SigmaCore

final class BestSubsetsRegressionTests: XCTestCase {
    func testPublishedThermalExampleAndSessionOptions() throws {
        guard let directory = ProcessInfo.processInfo.environment["MINITAB_REGRESSION_SAMPLES"] else {
            throw XCTSkip("MINITAB_REGRESSION_SAMPLES is not set")
        }
        let file = URL(fileURLWithPath: directory).appendingPathComponent("ThermalEnergyTest.MWX")
        let workbook = try WorkbookReading.read(file)
        let sheet = try XCTUnwrap(workbook.sheets.first)
        var options = BestSubsetsRegression.Options()
        options.expanded = true
        let result = try BestSubsetsRegression.fit(response: sheet.columns[0], predictors: Array(sheet.columns.dropFirst()),
                                                   options: options)
        XCTAssertEqual(result.count, 29)
        XCTAssertEqual(result.models.map(\.predictors), [
            ["North"], ["Insolation"], ["South", "North"], ["North", "Time of Day"],
            ["East", "South", "North"], ["Insolation", "South", "North"],
            ["Insolation", "East", "South", "North"], ["Insolation", "South", "North", "Time of Day"],
            ["Insolation", "East", "South", "North", "Time of Day"]
        ])
        let model = try XCTUnwrap(result.models.first { $0.predictorIDs == ["C4", "C5"] })
        XCTAssertEqual(model.s, 8.932072877529718, accuracy: 1e-10)
        XCTAssertEqual(try XCTUnwrap(model.predictedRSquared), 0.8136138154560583, accuracy: 1e-10)
        XCTAssertEqual(try XCTUnwrap(model.press), 2736.5085930857445, accuracy: 1e-8)
        XCTAssertEqual(try XCTUnwrap(model.aicc), 215.79793472505366, accuracy: 1e-10)
        XCTAssertEqual(try XCTUnwrap(model.bic), 219.6004513783329, accuracy: 1e-10)
        XCTAssertEqual(try XCTUnwrap(model.conditionNumber), 1.8066654029986027, accuracy: 1e-10)

        let report = try SessionCommands.execute("""
            BREG C1 C2-C6;
              INCLUDE C5;
              NVARS 1 2;
              BEST 3;
              TEXPAND;
              NOWARN.
            """, workbook: workbook, sheetID: sheet.id)
        XCTAssertNil(report.issue)
        let run = try XCTUnwrap(report.reports.first)
        let table = try XCTUnwrap(run.minitabTables?.first)
        XCTAssertEqual(table.rows.map { $0[0] }, [2, 2, 2, 3, 3, 3].map(Cell.number))
        XCTAssertTrue(table.rows.allSatisfy { $0.last?.text.contains("North") == true })
        XCTAssertTrue(table.headers.contains("PRESS"))
        let project = SigmaProject(workbook: workbook, runs: [run])
        XCTAssertEqual(try SigmaProject.decode(project.encode()), project)
        let destination = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension("mpx")
        defer { try? FileManager.default.removeItem(at: destination) }
        try MinitabProjectWriting.encode(project).write(to: destination)
        let imported = try WorkbookReading.openProject(destination)
        XCTAssertEqual(imported.runs.first?.minitabTables?.first, table)

        let constantOff = try SessionCommands.execute("NOCONSTANT", workbook: workbook, sheetID: sheet.id)
        XCTAssertNil(constantOff.issue)
        let noIntercept = try SessionCommands.execute("""
            BREG C1 C2-C6;
              NVARS 2;
              BEST 1;
              TEXPAND.
            REGRESS;
              RESPONSE C1;
              CONTINUOUS C2 C3.
            """, workbook: workbook, sheetID: sheet.id, precedingHistory: constantOff.history)
        XCTAssertNil(noIntercept.issue)
        let shortTable = try XCTUnwrap(noIntercept.reports.first?.minitabTables?.first)
        XCTAssertFalse(shortTable.headers.contains("R², %"))
        XCTAssertEqual(shortTable.rows.count, 1)
        XCTAssertEqual(shortTable.rows.first?.last, .text("Insolation, East"))
        XCTAssertEqual(try XCTUnwrap(shortTable.rows.first?[2].number), 17.34522024133658, accuracy: 1e-10)
        XCTAssertEqual(noIntercept.reports.last?.regression?.model.hasConstant, false)
    }

    func testCollinearAlternativesUseOneCompleteCohort() throws {
        let x = [1.0, 2, 3, 4, 5, 6]
        let predictors = [
            Column(id: "C1", name: "X", kind: .numeric, values: x.map(Cell.number) + [.number(10)]),
            Column(id: "C2", name: "Duplicate", kind: .numeric, values: x.map { .number(2 * $0) } + [.number(20)]),
            Column(id: "C3", name: "Z", kind: .numeric, values: [0, 1, 1, 0, 1, 0].map(Cell.number) + [.missing])
        ]
        let response = Column(id: "C4", name: "Y", kind: .numeric, values: [3, 3, 7, 9, 8, 13, 500].map(Cell.number))
        var options = BestSubsetsRegression.Options()
        options.best = 5
        let result = try BestSubsetsRegression.fit(response: response, predictors: predictors, options: options)
        XCTAssertEqual(result.count, 6)
        XCTAssertEqual(result.missing, 1)
        XCTAssertEqual(result.models.map(\.predictorIDs), [["C1"], ["C2"], ["C3"], ["C1", "C3"], ["C2", "C3"]])
        XCTAssertTrue(result.models.allSatisfy { $0.mallowsCP == nil })
    }
}
