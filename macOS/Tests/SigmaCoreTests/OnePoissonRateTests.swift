import Foundation
import XCTest
@testable import SigmaCore

final class OnePoissonRateTests: XCTestCase {
    func testPublishedComplaintsAndMPXRoundTrip() throws {
        guard let folder = ProcessInfo.processInfo.environment["MINITAB_ONE_POISSON_RATE_SAMPLES"] else {
            throw XCTSkip("MINITAB_ONE_POISSON_RATE_SAMPLES is not set")
        }
        let input = URL(fileURLWithPath: folder).appendingPathComponent("CustomerComplaints.MWX")
        let original = try Data(contentsOf: input)
        let workbook = try WorkbookReading.read(input)
        let sheet = try XCTUnwrap(workbook.sheets.first)
        let result = try SessionCommands.execute("ONERATE 'Number of complaints';\nTEST 10;\nALTE 1.",
                                                 workbook: workbook, sheetID: sheet.id)
        XCTAssertNil(result.issue)
        let report = try XCTUnwrap(result.reports.first)
        let tables = try XCTUnwrap(report.minitabTables)
        let row = try XCTUnwrap(tables[0].rows.first)
        XCTAssertEqual(Array(row[1...2]), [.number(30), .number(598)])
        XCTAssertEqual(try XCTUnwrap(row[3].number), 598.0 / 30, accuracy: 1e-12)
        XCTAssertEqual(try XCTUnwrap(row[4].number), 18.611772399673406, accuracy: 1e-10)
        XCTAssertEqual(row[5], .missing)
        XCTAssertEqual(try XCTUnwrap(tables[1].rows.first?[2].number), 6.088237494699903e-52, accuracy: 1e-61)
        var project = SigmaProject(workbook: result.workbook, runs: result.reports)
        project.sessionHistory = result.history
        XCTAssertEqual(try SigmaProject.decode(project.encode()).runs.first?.minitabTables, tables)
        let exchange = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".MPX")
        defer { try? FileManager.default.removeItem(at: exchange) }
        try MinitabProjectWriting.encode(project).write(to: exchange)
        let reopened = try WorkbookReading.openProject(exchange)
        XCTAssertEqual(reopened.runs.first?.minitabTables, tables)
        XCTAssertEqual(reopened.workbook.minitabHistory, result.history.map(\.text))
        XCTAssertEqual(try Data(contentsOf: input), original)
    }

    func testExactDiscreteLikelihoodRatioTails() throws {
        let sheet = Worksheet(id: 1, name: "Exact", rowCount: 0, columns: [])
        let workbook = Workbook(name: sheet.name, sheets: [sheet])
        for (observed, rate, p) in [
            (0, 0.5, 0.007435936978225453), (8, 1.7, 0.021429032676055296),
            (17, 0.8, 0.0067371849324067146), (30, 0.8, 2.1025836307149767e-09),
            (8, 0.8, 1.0)
        ] {
            let result = try SessionCommands.execute("ONERATE 10 \(observed);\nTEST \(rate).",
                                                     workbook: workbook, sheetID: sheet.id)
            XCTAssertNil(result.issue)
            let tables = try XCTUnwrap(result.reports.first?.minitabTables)
            XCTAssertEqual(try XCTUnwrap(tables[1].rows[0][2].number), p, accuracy: 1e-12)
            if observed == 0 {
                XCTAssertEqual(tables[0].rows[0][4], .number(0))
                XCTAssertEqual(try XCTUnwrap(tables[0].rows[0][5].number), 0.36888794541139364, accuracy: 1e-10)
            }
        }
    }

    func testFrequencyColumnsExposureAndNormalBounds() throws {
        let sheet = Worksheet(id: 1, name: "Grouped", rowCount: 4, columns: [
            Column(id: "C1", name: "A", kind: .numeric, values: [.number(0), .number(2), .number(4), .missing]),
            Column(id: "C2", name: "Counts A", kind: .numeric, values: [.number(1), .number(4), .number(1), .number(2)]),
            Column(id: "C3", name: "B", kind: .numeric, values: [.number(1), .number(5), .number(8), .missing]),
            Column(id: "C4", name: "Counts B", kind: .numeric, values: [.number(2), .number(4), .number(1), .number(5)])
        ])
        let workbook = Workbook(name: sheet.name, sheets: [sheet])
        let result = try SessionCommands.execute(
            "ONERATE C1 C3;\nFREQ C2 C4;\nLENGTH 2 4;\nUSEZ;\nTEST 0.5.", workbook: workbook, sheetID: sheet.id)
        XCTAssertNil(result.issue)
        let report = try XCTUnwrap(result.reports.first)
        XCTAssertEqual(report.minitabSourceColumns, ["C1", "C3", "C2", "C4"])
        let tables = try XCTUnwrap(report.minitabTables)
        let first = tables[0].rows[0]
        let second = tables[0].rows[1]
        XCTAssertEqual(Array(first[1...3]), [.number(6), .number(12), .number(1)])
        XCTAssertEqual(Array(second[1...2]), [.number(7), .number(30)])
        XCTAssertEqual(first[6], .number(2))
        XCTAssertEqual(try XCTUnwrap(first[5].number), 1.5657928670380858, accuracy: 1e-10)
        XCTAssertEqual(try XCTUnwrap(first[8].number), 3.1315857340761716, accuracy: 1e-10)
        XCTAssertEqual(try XCTUnwrap(tables[1].rows[0][1].number), sqrt(6), accuracy: 1e-12)
        XCTAssertEqual(try XCTUnwrap(tables[1].rows[0][2].number), 0.014305878435429615, accuracy: 1e-12)
        let invalid = try SessionCommands.execute("ONERATE C1 C3;\nFREQ C2.", workbook: workbook, sheetID: sheet.id)
        XCTAssertNotNil(invalid.issue)
    }
}
