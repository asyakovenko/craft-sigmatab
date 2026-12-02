import XCTest
@testable import SigmaCore

final class GraphicalSummaryTests: XCTestCase {
    func testGroupedCommandStoresIntervalsAndReopensProject() throws {
        let csv = "Torque,Lot\n10,B\n2,A\n17,B\n5,A\n12,B\n7,A"
        let book = try DelimitedWorkbook.read(Data(csv.utf8), name: "Torque samples")
        let result = try SessionCommands.execute("GSUMMARY C1;\nBY C2;\nCONFIDENCE 90;\nSMCONF C3 C4;\nSSCONF C5 C6.",
                                                 workbook: book, sheetID: book.sheets[0].id)
        XCTAssertNil(result.issue)
        XCTAssertEqual(result.reports.map(\.parameters), [["Lot = A"], ["Lot = B"]])
        let sheet = result.workbook.sheets[0]
        for (index, report) in result.reports.enumerated() {
            let tables = try XCTUnwrap(report.minitabTables)
            XCTAssertNotNil(tables.compactMap(FittedHistogram.init(table:)).first)
            XCTAssertNotNil(tables.first { $0.section == GraphicalSummary.boxTitle })
            let intervals = try XCTUnwrap(tables.first { $0.section == GraphicalSummary.intervalSection })
            for (offset, expected) in [intervals.rows[1][2], intervals.rows[1][3], intervals.rows[2][2], intervals.rows[2][3]].enumerated() {
                XCTAssertEqual(sheet.columns[offset + 2].values[index], expected)
            }
        }
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: file) }
        try MinitabProjectWriting.encode(SigmaProject(workbook: result.workbook, runs: result.reports)).write(to: file)
        let restored = try WorkbookReading.openProject(file)
        XCTAssertEqual(restored.runs.map(\.minitabTables), result.reports.map(\.minitabTables))
    }

    func testSmallPValueCanBeExportedAsANumericBound() throws {
        let csv = (["Torque"] + Array(repeating: "1", count: 15) + ["30"]).joined(separator: "\n")
        let book = try DelimitedWorkbook.read(Data(csv.utf8), name: "Skewed")
        let output = try SessionCommands.execute("GSUMMARY C1.", workbook: book, sheetID: book.sheets[0].id)
        XCTAssertNil(output.issue)
        let stats = try XCTUnwrap(output.reports.first?.minitabTables?.first { $0.title == "Описательная статистика" })
        XCTAssertEqual(stats.rows.last, [.text("p-value <"), .number(0.005)])
        let project = SigmaProject(workbook: book, runs: output.reports)
        XCTAssertFalse(try MinitabProjectWriting.encode(project).isEmpty)
    }
}
