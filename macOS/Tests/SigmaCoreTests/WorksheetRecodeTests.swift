import XCTest
@testable import SigmaCore

final class WorksheetRecodeTests: XCTestCase {
    func testPublishedGradesAndMissingCode() throws {
        let book = workbook(
            Column(id: "C1", name: "Average", kind: .numeric,
                   values: [90.1, 90, 89.9, 73.1, 95.3, 70, 68.5, 85.5, 80, 88.5].map(Cell.number)),
            Column(id: "C2", name: "Data", kind: .numeric,
                   values: [91, 92, 77, -999, 95, 69, 78, 85, -999, 88].map(Cell.number))
        )
        let result = try SessionCommands.execute("""
        CODE (90:101)"A" (80:90)"B" (70:80)"C" (60:70)"D" (0:60)"F" C1 C3;
          ENDPOINTS 1;
          DTYPE TEXT;
          TSUMMARY.
        CODE (-999) '*' C2;
          ORIGINAL;
          NODEFAULT.
        """, workbook: book, sheetID: 0)
        XCTAssertNil(result.issue)
        XCTAssertEqual(result.worksheet.columns.last?.values, ["A", "A", "B", "C", "A", "C", "D", "B", "B", "B"].map(Cell.text))
        XCTAssertEqual(result.worksheet.columns[0], book.sheets[0].columns[0])
        XCTAssertEqual(result.worksheet.columns[1].values, [.number(91), .number(92), .number(77), .missing, .number(95), .number(69), .number(78), .number(85), .missing, .number(88)])
        XCTAssertEqual(result.reports.count, 1)
        XCTAssertFalse(try XCTUnwrap(result.history.first).text.contains("DTYPE"))
    }

    func testDateOutputAndMultipleStorageLocations() throws {
        let book = workbook(
            Column(id: "C1", name: "Season", kind: .text, values: ["March Equinox", "June Solstice", "September Equinox", "December Solstice"].map(Cell.text)),
            Column(id: "C2", name: "Group", kind: .text, values: ["A", "B", "B"].map(Cell.text))
        )
        let result = try SessionCommands.execute("""
        CODE ("March Equinox") "March 20, 2016" ("June Solstice") "June 20, 2016" ("September Equinox") "September 22, 2016" ("December Solstice") "December 21, 2016" C1;
          NEWWS "Calendar";
          TSUMMARY.
        CODE ("A") 1 ("B") 2 C2;
          AFTER "Calendar".
        """, workbook: book, sheetID: 0)
        XCTAssertNil(result.issue)
        XCTAssertEqual(result.worksheet, book.sheets[0])
        let calendar = try XCTUnwrap(result.workbook.sheets.last)
        XCTAssertEqual(calendar.name, "Calendar")
        XCTAssertEqual(calendar.columns.first?.kind, .dateSerial)
        XCTAssertEqual(calendar.columns.first?.numbers, ["2016-03-20", "2016-06-20", "2016-09-22", "2016-12-21"].map(WorksheetDates.parse))
        XCTAssertEqual(calendar.columns.dropFirst().first?.values, [.number(1), .number(2), .number(2), .missing])
        XCTAssertEqual(calendar.columns.dropFirst().first?.dataRowCount, 3)
        XCTAssertTrue(result.updatesFormulaModeOrAllSheets)

        var project = SigmaProject(workbook: result.workbook, runs: result.reports)
        project.sessionHistory = result.history
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".MPX")
        defer { try? FileManager.default.removeItem(at: file) }
        try MinitabProjectWriting.encode(project).write(to: file)
        let reopened = try WorkbookReading.openProject(file)
        XCTAssertEqual(reopened.workbook.sheets.last?.columns.first?.kind, .dateSerial)
        XCTAssertEqual(reopened.workbook.sheets.last?.columns.map(\.values), calendar.columns.map(\.values))
        XCTAssertEqual(reopened.runs.first?.minitabTables?.first?.rows, project.runs.first?.minitabTables?.first?.rows)
        XCTAssertEqual(try SigmaProject.decode(project.encode()).workbook, project.workbook)
    }

    func testRareCategoriesAndIncompatibleInputs() throws {
        let book = workbook(
            Column(id: "C1", name: "Paint flaw", kind: .text, values: ["A", "A", "A", "A", "A", "B", "B", "B", "C", "D"].map(Cell.text)),
            Column(id: "C2", name: "Score", kind: .numeric, values: [.number(1)])
        )
        let result = try SessionCommands.execute("""
        CODE C1 C3;
          LFVALUE 2 "Other".
        CODE C1 C4;
          LFPERCENT 75 "Other".
        """, workbook: book, sheetID: 0)
        XCTAssertNil(result.issue)
        let expected = ["A", "A", "A", "A", "A", "B", "B", "B", "Other", "Other"].map(Cell.text)
        XCTAssertEqual(result.worksheet.columns.first { $0.id == "C3" }?.values, expected)
        XCTAssertEqual(result.worksheet.columns.first { $0.id == "C4" }?.values, expected)
        let bad = try SessionCommands.execute("CODE (1) 2 C1 C2;\n  ORIGINAL.", workbook: book, sheetID: 0)
        XCTAssertNotNil(bad.issue)
        XCTAssertEqual(bad.workbook, book)
    }

    private func workbook(_ columns: Column...) -> Workbook {
        let rows = columns.map(\.dataRowCount).max() ?? 0
        let padded = columns.map { column in
            var copy = column
            copy.storedRowCount = column.dataRowCount
            copy.values += Array(repeating: .missing, count: rows - copy.values.count)
            return copy
        }
        return Workbook(name: "Recode", sheets: [Worksheet(id: 0, name: "Data", rowCount: rows, columns: padded)])
    }
}
