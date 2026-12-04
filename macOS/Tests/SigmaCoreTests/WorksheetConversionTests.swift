import XCTest
@testable import SigmaCore

final class WorksheetConversionTests: XCTestCase {
    func testConvertReproducesMinitabSessionExampleAndReportsMapping() throws {
        let book = fixture()
        let result = try SessionCommands.execute("""
        CONVERT C1 C2 C3 C10.
        CONVERT C2 C1 C4 C11;
          NODEFAULT.
        """, workbook: book, sheetID: 0)

        XCTAssertNil(result.issue)
        let columns = result.worksheet.columns
        XCTAssertEqual(Array(columns.prefix(4)), book.sheets[0].columns)
        XCTAssertEqual(columns.first { $0.id == "C10" }?.kind, .text)
        XCTAssertEqual(columns.first { $0.id == "C10" }?.values, [.text("RED"), .text("YELLOW"), .text("RED"), .missing, .text("YELLOW")])
        XCTAssertEqual(columns.first { $0.id == "C11" }?.kind, .numeric)
        XCTAssertEqual(columns.first { $0.id == "C11" }?.values, [.number(1), .number(1), .number(2), .number(1), .missing])
        XCTAssertEqual(result.reports.count, 1)
        XCTAssertEqual(result.reports.first?.minitabTables?.first?.rows, [[.number(1), .text("RED")], [.number(2), .text("YELLOW")]])

        var project = SigmaProject(workbook: result.workbook, runs: result.reports)
        project.sessionHistory = result.history
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".MPX")
        defer { try? FileManager.default.removeItem(at: file) }
        try MinitabProjectWriting.encode(project).write(to: file)
        let reopened = try WorkbookReading.openProject(file)
        XCTAssertEqual(reopened.workbook.sheets.first?.columns.first { $0.id == "C10" }?.values,
                       columns.first { $0.id == "C10" }?.values)
        XCTAssertEqual(reopened.runs.first?.minitabTables?.first?.rows, project.runs.first?.minitabTables?.first?.rows)
        XCTAssertEqual(try SigmaProject.decode(project.encode()).runs.first, project.runs.first)
    }

    func testConvertTakesSnapshotAndRejectsInvalidTableWithoutMutation() throws {
        let book = fixture()
        let inPlace = try SessionCommands.execute("CONVERT C1 C2 C3 C1.", workbook: book, sheetID: 0)
        XCTAssertNil(inPlace.issue)
        XCTAssertEqual(inPlace.worksheet.columns[0].values, [.text("RED"), .text("YELLOW"), .text("RED"), .missing, .text("YELLOW")])

        for command in ["CONVERT C1 C4 C3 C10.", "CONVERT C2 C1 C3 C10."] {
            let result = try SessionCommands.execute(command, workbook: book, sheetID: 0)
            XCTAssertNotNil(result.issue)
            XCTAssertEqual(result.workbook, book)
            XCTAssertTrue(result.reports.isEmpty)
        }
    }

    private func fixture() -> Workbook {
        let columns = [
            Column(id: "C1", name: "Code", kind: .numeric, values: [.number(1), .number(2), .missing, .missing, .missing], storedRowCount: 2),
            Column(id: "C2", name: "Color", kind: .text, values: [.text("RED"), .text("YELLOW"), .missing, .missing, .missing], storedRowCount: 2),
            Column(id: "C3", name: "Observed code", kind: .numeric, values: [.number(1), .number(2), .number(1), .number(3), .number(2)]),
            Column(id: "C4", name: "Observed color", kind: .text, values: [.text("RED"), .text("RED"), .text("YELLOW"), .text("RED"), .text("BLUE")])
        ]
        return Workbook(name: "Conversion", sheets: [Worksheet(id: 0, name: "Data", rowCount: 5, columns: columns)])
    }
}
