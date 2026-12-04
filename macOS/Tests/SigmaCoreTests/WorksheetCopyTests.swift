import XCTest
@testable import SigmaCore

final class WorksheetCopyTests: XCTestCase {
    func testCopyColumnsToAnotherWorksheetAndKeepsSource() throws {
        let book = fixture()
        let input = """
        COPY C1 C2;
          STORE "Destination" C5 C7;
          INCLUDE;
            ROWS 1 3;
          VARNAMES.
        COPY C1;
          NEWWS "Extract";
          EXCLUDE;
            WHERE "C1 > 20".
        """
        let result = try SessionCommands.execute(input, workbook: book, sheetID: 0)
        XCTAssertNil(result.issue)
        XCTAssertEqual(result.workbook.sheets[0], book.sheets[0])
        let other = result.workbook.sheets[1]
        XCTAssertEqual(other.columns.first { $0.id == "C5" }?.name, "Reading")
        XCTAssertEqual(other.columns.first { $0.id == "C5" }?.values, [.number(10), .number(30)])
        XCTAssertEqual(other.columns.first { $0.id == "C7" }?.values, [.text("a"), .text("c")])
        XCTAssertEqual(result.workbook.sheets.last?.name, "Extract")
        XCTAssertEqual(result.workbook.sheets.last?.columns[0].values, [.number(10), .number(20)])
        XCTAssertEqual(result.history.count, 2)
    }

    func testCopyConstantsAndColumnsRetainsTypesOrderAndMissingValues() throws {
        let input = """
        LET K1 = 7
        LET K2 = 9
        LET K3 = "word"
        COPY K2 K1 K4 K5.
        COPY K4-K5 C7.
        COPY K3 C8.
        COPY C2 K6-K7;
          INCLUDE;
            ROWS 1:3/2;
          VARNAMES.
        COPY K6 K7;
          AFTER "Destination";
          VARNAMES.
        """
        let result = try SessionCommands.execute(input, workbook: fixture(), sheetID: 0)
        XCTAssertNil(result.issue)
        XCTAssertEqual(result.worksheet.constants?[4]?.value, 9)
        XCTAssertEqual(result.worksheet.constants?[5]?.value, 7)
        XCTAssertEqual(result.worksheet.columns.first { $0.id == "C7" }?.values, [.number(9), .number(7), .missing])
        XCTAssertEqual(result.worksheet.columns.first { $0.id == "C8" }?.values[0], .text("word"))
        XCTAssertEqual(result.worksheet.constants?[6]?.text, "a")
        XCTAssertEqual(result.worksheet.constants?[7]?.text, "c")
        XCTAssertEqual(result.workbook.sheets[1].constants?[1]?.text, "a")
        XCTAssertEqual(result.workbook.sheets[1].constants?[2]?.text, "c")
    }

    func testOverlappingCopyUsesSnapshotAndInvalidCopyIsAtomic() throws {
        let book = fixture()
        let overlap = try SessionCommands.execute("COPY C1 C2 C2 C1.", workbook: book, sheetID: 0)
        XCTAssertNil(overlap.issue)
        XCTAssertEqual(overlap.worksheet.columns[0].values, [.text("a"), .missing, .text("c")])
        XCTAssertEqual(overlap.worksheet.columns[1].values, [.number(10), .number(20), .number(30)])

        let bad = try SessionCommands.execute("COPY C1 K9-K10.", workbook: book, sheetID: 0)
        XCTAssertNotNil(bad.issue)
        XCTAssertEqual(bad.workbook, book)

        let badTarget = try SessionCommands.execute("COPY C1; STORE \"Unknown\" C5.", workbook: book, sheetID: 0)
        XCTAssertNotNil(badTarget.issue)
        XCTAssertEqual(badTarget.workbook, book)

        let badRows = try SessionCommands.execute("COPY C1 C3; INCLUDE; ROWS /.", workbook: book, sheetID: 0)
        XCTAssertNotNil(badRows.issue)
        XCTAssertEqual(badRows.workbook, book)
    }

    private func fixture() -> Workbook {
        let source = Worksheet(id: 0, name: "Source", rowCount: 3, columns: [
            Column(id: "C1", name: "Reading", kind: .numeric, values: [.number(10), .number(20), .number(30)]),
            Column(id: "C2", name: "Group", kind: .text, values: [.text("a"), .missing, .text("c")])
        ])
        let other = Worksheet(id: 1, name: "Destination", rowCount: 2, columns: [
            Column(id: "C1", name: "Existing", kind: .numeric, values: [.number(0), .number(0)])
        ])
        return Workbook(name: "Copy", sheets: [source, other])
    }
}
