import Foundation
import XCTest
@testable import SigmaCore

final class TwoVariancesTests: XCTestCase {
    func testPublishedHospitalWithBonettAndLeveneAndProjectRoundTrip() throws {
        guard let folder = ProcessInfo.processInfo.environment["MINITAB_TWO_VARIANCES_SAMPLES"] else {
            throw XCTSkip("MINITAB_TWO_VARIANCES_SAMPLES is not set")
        }
        let source = URL(fileURLWithPath: folder).appendingPathComponent("HospitalComparison.MWX")
        let bytes = try Data(contentsOf: source)
        let workbook = try WorkbookReading.read(source)
        let sheet = try XCTUnwrap(workbook.sheets.first)
        let result = try SessionCommands.execute("TWOVARIANCES 'Rating' 'Hospital';\nSTACKED;\nSTDEV.",
                                                 workbook: workbook, sheetID: sheet.id)
        XCTAssertNil(result.issue)
        let report = try XCTUnwrap(result.reports.first)
        let tables = try XCTUnwrap(report.minitabTables)
        XCTAssertEqual(tables[0].rows.map { $0[1] }, [.number(20), .number(20)])
        XCTAssertEqual(try XCTUnwrap(tables[0].rows[0][4].number), 5.893082359056654, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(tables[0].rows[1][5].number), 19.70933207416674, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(tables[1].rows[0][1].number), 0.6582409221864715, accuracy: 1e-12)
        XCTAssertEqual(try XCTUnwrap(tables[1].rows[0][2].number), 0.37247022750186387, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(tables[1].rows[0][3].number), 1.214985556093331, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(tables[1].rows[1][2].number), 0.3777933980238707, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(tables[1].rows[1][3].number), 1.29619362177113, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(tables[2].rows[0][4].number), 0.1484651042219438, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(tables[2].rows[1][4].number), 0.21411116901496924, accuracy: 1e-9)
        var project = SigmaProject(workbook: result.workbook, runs: result.reports)
        project.sessionHistory = result.history
        XCTAssertEqual(try SigmaProject.decode(project.encode()).runs.first?.minitabTables, tables)
        let exchange = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".MPX")
        defer { try? FileManager.default.removeItem(at: exchange) }
        try MinitabProjectWriting.encode(project).write(to: exchange)
        let reopened = try WorkbookReading.openProject(exchange)
        XCTAssertEqual(reopened.runs.first?.minitabTables, tables)
        XCTAssertEqual(reopened.workbook.minitabHistory, result.history.map(\.text))
        XCTAssertEqual(try Data(contentsOf: source), bytes)
    }

    func testSummaryScaleOneSidedAndNamedSamples() throws {
        let sheet = Worksheet(id: 1, name: "Summary", rowCount: 0, columns: [])
        let workbook = Workbook(name: sheet.name, sheets: [sheet])
        let result = try SessionCommands.execute(
            "TWOVARIANCES 8 5 12 1;\nVTEST 4;\nCONFIDENCE 90;\nALTERNATIVE 1;\nSNAMES 'First' 'Second'.",
            workbook: workbook, sheetID: sheet.id)
        XCTAssertNil(result.issue)
        let tables = try XCTUnwrap(result.reports.first?.minitabTables)
        XCTAssertEqual(tables[0].rows.map { $0[0] }, [.text("First"), .text("Second")])
        XCTAssertEqual(tables[1].rows[0][1], .number(5))
        XCTAssertEqual(try XCTUnwrap(tables[1].rows[0][2].number), 2.1353234077475682, accuracy: 1e-10)
        XCTAssertEqual(tables[1].rows[0][3], .missing)
        XCTAssertEqual(try XCTUnwrap(tables[2].rows[0][1].number), 1.25, accuracy: 1e-12)
        XCTAssertEqual(try XCTUnwrap(tables[2].rows[0][4].number), 0.3553487829397519, accuracy: 1e-12)
        let bad = try SessionCommands.execute("TWOVARIANCES 8 5 12 1;\nVTEST 4;\nSTEST 2.", workbook: workbook, sheetID: sheet.id)
        XCTAssertNotNil(bad.issue)
    }

    func testUnequalSamplesUseInvertedBonettTest() throws {
        guard let folder = ProcessInfo.processInfo.environment["MINITAB_TWO_VARIANCES_SAMPLES"] else {
            throw XCTSkip("MINITAB_TWO_VARIANCES_SAMPLES is not set")
        }
        let source = URL(fileURLWithPath: folder).appendingPathComponent("HospitalComparison.MWX")
        let original = try WorkbookReading.read(source)
        let columns = try XCTUnwrap(original.sheets.first?.columns)
        let pairs = Array(zip(columns[0].values, columns[1].values))
        let a = Array(pairs.filter { $0.1 == .text("A") }.map { $0.0 }.dropLast(4))
        let b = pairs.filter { $0.1 == .text("B") }.map { $0.0 }
        let sheet = Worksheet(id: 1, name: "Unbalanced", rowCount: 20, columns: [
            Column(id: "C1", name: "A", kind: .numeric, values: a + Array(repeating: .missing, count: 4)),
            Column(id: "C2", name: "B", kind: .numeric, values: b)
        ])
        let result = try SessionCommands.execute("TWOVARIANCES C1 C2;\nSTEST 0.8.",
                                                 workbook: Workbook(name: sheet.name, sheets: [sheet]), sheetID: sheet.id)
        XCTAssertNil(result.issue)
        let tables = try XCTUnwrap(result.reports.first?.minitabTables)
        XCTAssertEqual(tables[0].rows.map { $0[1] }, [.number(16), .number(20)])
        XCTAssertEqual(tables[2].rows[0][1], .missing)
        XCTAssertEqual(try XCTUnwrap(tables[2].rows[0][4].number), 0.6505491408890252, accuracy: 1e-9)
    }
}
