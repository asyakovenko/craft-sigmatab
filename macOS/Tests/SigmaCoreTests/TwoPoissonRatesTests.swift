import Foundation
import XCTest
@testable import SigmaCore

final class TwoPoissonRatesTests: XCTestCase {
    func testPublishedPostOfficeVisitsAndProjectRoundTrip() throws {
        guard let folder = ProcessInfo.processInfo.environment["MINITAB_TWO_POISSON_RATE_SAMPLES"] else {
            throw XCTSkip("MINITAB_TWO_POISSON_RATE_SAMPLES is not set")
        }
        let source = URL(fileURLWithPath: folder).appendingPathComponent("PostOfficeVisits.MWX")
        let original = try Data(contentsOf: source)
        let workbook = try WorkbookReading.read(source)
        let sheet = try XCTUnwrap(workbook.sheets.first)
        let result = try SessionCommands.execute("TWORATE 'Branch A' 'Branch B'.",
                                                 workbook: workbook, sheetID: sheet.id)
        XCTAssertNil(result.issue)
        let report = try XCTUnwrap(result.reports.first)
        let tables = try XCTUnwrap(report.minitabTables)
        XCTAssertEqual(tables[0].rows, [
            [.text("Branch A"), .number(40), .number(9983), .number(249.575)],
            [.text("Branch B"), .number(40), .number(10291), .number(257.275)]
        ])
        XCTAssertEqual(try XCTUnwrap(tables[1].rows[0][1].number), -7.7, accuracy: 1e-12)
        XCTAssertEqual(try XCTUnwrap(tables[1].rows[0][2].number), -14.67682485674682, accuracy: 1e-10)
        XCTAssertEqual(try XCTUnwrap(tables[1].rows[0][3].number), -0.7231751432531572, accuracy: 1e-10)
        XCTAssertEqual(try XCTUnwrap(tables[2].rows[0][3].number), 0.031073427992937053, accuracy: 1e-10)
        XCTAssertEqual(try XCTUnwrap(tables[2].rows[1][2].number), -2.1631219058572433, accuracy: 1e-12)
        XCTAssertEqual(try XCTUnwrap(tables[2].rows[1][3].number), 0.030531804664801182, accuracy: 1e-12)
        var project = SigmaProject(workbook: result.workbook, runs: result.reports)
        project.sessionHistory = result.history
        XCTAssertEqual(try SigmaProject.decode(project.encode()).runs.first?.minitabTables, tables)
        let exchange = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".MPX")
        defer { try? FileManager.default.removeItem(at: exchange) }
        try MinitabProjectWriting.encode(project).write(to: exchange)
        let reopened = try WorkbookReading.openProject(exchange)
        XCTAssertEqual(reopened.runs.first?.minitabTables, tables)
        XCTAssertEqual(reopened.workbook.minitabHistory, result.history.map(\.text))
        XCTAssertEqual(try Data(contentsOf: source), original)
    }

    func testUnequalExposureAndPooledVarianceOnlyForTest() throws {
        let sheet = Worksheet(id: 1, name: "Unequal exposure", rowCount: 0, columns: [])
        let workbook = Workbook(name: sheet.name, sheets: [sheet])
        let command = "TWORATE 8 32 6 21;\nLENGTH 2 3;\nALTERNATIVE 1;\nCONFIDENCE 90"
        let run = try SessionCommands.execute(command + ".", workbook: workbook, sheetID: sheet.id)
        let pooled = try SessionCommands.execute(command + ";\nPOOLED.", workbook: workbook, sheetID: sheet.id)
        XCTAssertNil(run.issue)
        XCTAssertNil(pooled.issue)
        let a = try XCTUnwrap(run.reports.first?.minitabTables)
        let b = try XCTUnwrap(pooled.reports.first?.minitabTables)
        XCTAssertEqual(a[1], b[1])
        XCTAssertEqual(a[1].rows[0][3], .missing)
        XCTAssertEqual(try XCTUnwrap(a[1].rows[0][2].number), 0.27499025289958046, accuracy: 1e-10)
        XCTAssertEqual(try XCTUnwrap(a[1].rows[1][2].number), -0.8338811602783938, accuracy: 1e-10)
        XCTAssertEqual(try XCTUnwrap(a[2].rows[0][3].number), 0.035517289228357174, accuracy: 1e-12)
        XCTAssertEqual(try XCTUnwrap(b[2].rows[1][2].number), 1.9425717247145282, accuracy: 1e-12)
        XCTAssertEqual(try XCTUnwrap(b[2].rows[3][3].number), 0.317097408664741, accuracy: 1e-12)
        let bad = try SessionCommands.execute(command + ";\nTEST 0.2;\nPOOLED.", workbook: workbook, sheetID: sheet.id)
        XCTAssertNotNil(bad.issue)
    }

    func testStackedFrequenciesAndNonzeroHypothesis() throws {
        var groups = Column(id: "C2", name: "Office", kind: .text,
                            values: [.text("B"), .text("A"), .text("B"), .text("A"), .missing])
        groups.levelOrder = [.text("B"), .text("A")]
        let sheet = Worksheet(id: 1, name: "Frequencies", rowCount: 5, columns: [
            Column(id: "C1", name: "Visits", kind: .numeric, values: [1, 2, 4, 6, 100].map { .number($0) }),
            groups,
            Column(id: "C3", name: "Weight", kind: .numeric, values: [1, 2, 2, 3, 7].map { .number($0) })
        ])
        let workbook = Workbook(name: sheet.name, sheets: [sheet])
        let options = ";\nLENGTH 2 3;\nTEST 0.2;\nALTERNATIVE -1."
        let result = try SessionCommands.execute("TWORATE C1 C2;\nSTACKED;\nFREQ C3" + options,
                                                 workbook: workbook, sheetID: sheet.id)
        let summary = try SessionCommands.execute("TWORATE 3 9 5 22" + options,
                                                  workbook: workbook, sheetID: sheet.id)
        XCTAssertNil(result.issue)
        XCTAssertNil(summary.issue)
        let report = try XCTUnwrap(result.reports.first)
        let tables = try XCTUnwrap(report.minitabTables)
        XCTAssertEqual(report.minitabSourceColumns, ["C1", "C2", "C3"])
        XCTAssertEqual(tables[0].rows[0].prefix(3), [.text("B"), .number(3), .number(9)])
        XCTAssertEqual(tables[0].rows[1].prefix(3), [.text("A"), .number(5), .number(22)])
        XCTAssertEqual(tables[1...2], try XCTUnwrap(summary.reports.first?.minitabTables)[1...2])
        XCTAssertEqual(tables[2].rows.count, 2)
        XCTAssertEqual(try XCTUnwrap(tables[2].rows[0][3].number), 0.3887353350074234, accuracy: 1e-12)
        XCTAssertEqual(try XCTUnwrap(tables[2].rows[1][3].number), 0.09462771584600871, accuracy: 1e-12)
    }
}
