import Foundation
import XCTest
@testable import SigmaCore

final class EqualVariancesTests: XCTestCase {
    func testPublishedSixGroupsAndNativeGraphs() throws {
        let folder = try samples()
        let workbook = try WorkbookReading.read(folder.appendingPathComponent("RoadConditions.MWX"))
        let sheet = try XCTUnwrap(workbook.sheets.first)
        let result = try SessionCommands.execute("""
            VARTEST C3 C1 C2;
              STDEVS C4;
              SBONFERRONI C5 C6;
              SMCI C7 C8;
              SMPVALUE C9;
              SLPVALUE C10;
              GINTERVAL;
              GINDPLOT;
              GBOXPLOT.
            """, workbook: workbook, sheetID: sheet.id)
        XCTAssertNil(result.issue)
        let report = try XCTUnwrap(result.reports.first)
        let tables = try XCTUnwrap(report.minitabTables)
        XCTAssertEqual(tables[1].rows.count, 6)
        XCTAssertEqual(tables[1].rows[0].prefix(3), [.text("Advanced"), .text("Dirt"), .number(4)])
        XCTAssertEqual(try XCTUnwrap(tables[1].rows[0][4].number), 0.45310401932032135, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(tables[1].rows[0][5].number), 168.5545033959905, accuracy: 1e-8)
        XCTAssertEqual(try XCTUnwrap(tables[2].rows[0][4].number), 0.9430588939226481, accuracy: 1e-7)
        XCTAssertEqual(try XCTUnwrap(tables[2].rows[1][1].number), 0.41818181818181815, accuracy: 1e-12)
        XCTAssertEqual(try XCTUnwrap(tables[2].rows[1][4].number), 0.829951111436235, accuracy: 1e-12)
        XCTAssertEqual(try XCTUnwrap(result.worksheet.columns.first(where: { $0.id == "C7" })?.values.first?.number),
                       4.365107386291259, accuracy: 1e-8)
        XCTAssertEqual(result.worksheet.columns.first(where: { $0.id == "C9" })?.values.first, tables[2].rows[0][4])
        XCTAssertEqual(result.worksheet.columns.first(where: { $0.id == "C9" })?.storedRowCount, 1)
        var project = SigmaProject(workbook: result.workbook, runs: result.reports)
        project.sessionHistory = result.history
        XCTAssertEqual(try SigmaProject.decode(project.encode()).runs.first?.minitabTables, tables)
        let exchange = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: exchange) }
        try MinitabProjectWriting.encode(project).write(to: exchange)
        let reopened = try WorkbookReading.openProject(exchange)
        XCTAssertEqual(reopened.runs.first?.minitabTables, tables)
        XCTAssertEqual(reopened.runs.first?.minitabGraphs?.count, 3)
        XCTAssertEqual(reopened.workbook.minitabHistory, result.history.map(\.text))
    }

    func testNormalTestUsesFForTwoSeparateColumns() throws {
        let columns = [
            Column(id: "C1", name: "A", kind: .numeric, values: [1, 2, 4, 7, 9].map(Cell.number)),
            Column(id: "C2", name: "B", kind: .numeric, values: [2, 3, 4, 4, 6, 11, 14].map(Cell.number))
        ]
        let sheet = Worksheet(id: 1, name: "Samples", rowCount: 7, columns: columns)
        let workbook = Workbook(name: sheet.name, sheets: [sheet])
        let result = try SessionCommands.execute("VARTEST C1 C2;\nUNSTACKED;\nUSEBARTLETT;\nNODEFAULT;\nTTEST.",
                                                 workbook: workbook, sheetID: sheet.id)
        XCTAssertNil(result.issue)
        let table = try XCTUnwrap(result.reports.first?.minitabTables?.first)
        XCTAssertEqual(result.reports.first?.minitabTables?.count, 1)
        XCTAssertEqual(table.rows.first?[0], .text("F-тест"))
        XCTAssertEqual(try XCTUnwrap(table.rows.first?[1].number), 0.5583529411764705, accuracy: 1e-13)
        XCTAssertEqual(try XCTUnwrap(table.rows.first?[4].number), 0.5961190294666638, accuracy: 1e-12)
    }

    func testLegacyUnbalancedProjectAndBartlett() throws {
        let folder = try samples()
        let workbook = try WorkbookReading.read(folder.appendingPathComponent("TEST FOR EQUAL VARIANCES.MPJ"))
        let sheet = try XCTUnwrap(workbook.sheets.first)
        let robust = try SessionCommands.execute("VARTEST C1 C2.", workbook: workbook, sheetID: sheet.id)
        XCTAssertNil(robust.issue)
        let tables = try XCTUnwrap(robust.reports.first?.minitabTables)
        XCTAssertEqual(tables[1].rows.map { $0[1] }, [.number(20), .number(30), .number(15)])
        XCTAssertEqual(try XCTUnwrap(tables[2].rows[0][4].number), 3.4173439134033146e-7, accuracy: 1e-12)
        let normal = try SessionCommands.execute("VARTEST C1 C2;\nUSEBARTLETT;\nSFPVALUE C3.",
                                                  workbook: workbook, sheetID: sheet.id)
        XCTAssertNil(normal.issue)
        let stats = try XCTUnwrap(normal.reports.first?.minitabTables?[2].rows.first)
        XCTAssertEqual(try XCTUnwrap(stats[1].number), 34.092042081936434, accuracy: 1e-11)
        XCTAssertEqual(try XCTUnwrap(stats[4].number), 3.953731051091344e-8, accuracy: 1e-16)
        XCTAssertEqual(normal.worksheet.columns.first(where: { $0.id == "C3" })?.values.first, stats[4])
    }

    private func samples() throws -> URL {
        guard let path = ProcessInfo.processInfo.environment["MINITAB_EQUAL_VARIANCE_SAMPLES"] else {
            throw XCTSkip("MINITAB_EQUAL_VARIANCE_SAMPLES is not set")
        }
        return URL(fileURLWithPath: path, isDirectory: true)
    }
}
