import XCTest
@testable import SigmaCore

final class WorksheetConditionalFormatTests: XCTestCase {
    func testMissingAndInclusiveBoundsSurviveMWX() throws {
        let book = fixture()
        let result = try SessionCommands.execute("""
        CFORMAT C1;
          MISSING;
          COLOR 121;
          TCOLOR 9.
        CFORMAT C1;
          BETWEEN 0 4;
          COLOR 121;
          TCOLOR 9;
          BOLD.
        """, workbook: book, sheetID: 0)
        XCTAssertNil(result.issue)
        XCTAssertEqual(result.worksheet.columns[0].values, book.sheets[0].columns[0].values)
        let exported = try MinitabWorksheetWriting.encode(result.worksheet)
        let reopened = try WorkbookReading.readMinitab(exported, isProject: false).sheets[0]
        XCTAssertEqual(reopened.columns[0].minitabConditionalFormat, result.worksheet.columns[0].minitabConditionalFormat)
        let subset = try SessionCommands.execute("SUBSET;\nINCLUDE;\nCFORMAT C1;\nNAME 'Highlighted'.",
                                                 workbook: result.workbook, sheetID: 0)
        XCTAssertNil(subset.issue)
        XCTAssertEqual(subset.workbook.sheets.last?.columns[0].values, [.missing, .number(0), .number(4)])
    }

    func testTextMatchesAreCaseSensitiveAndNotBetweenExcludesBounds() throws {
        let result = try SessionCommands.execute("""
        CFORMAT C2;
          TEXT "abc";
          COLOR 121.
        CFORMAT C1;
          NOTBETWEEN 0 4;
          COLOR 121.
        SUBSET;
          INCLUDE;
          CFORMAT C2;
          NAME "Text".
        SUBSET;
          INCLUDE;
          CFORMAT C1;
          NAME "Outside".
        """, workbook: fixture(), sheetID: 0)
        XCTAssertNil(result.issue)
        XCTAssertEqual(result.workbook.sheets.first { $0.name == "Text" }?.columns[1].values, [.text("xabcx")])
        XCTAssertEqual(result.workbook.sheets.last?.columns[0].values, [.number(-1), .number(5)])
    }

    func testComparisonsListsAndRanksSelectExpectedRows() throws {
        var book = fixture()
        book.sheets[0].columns[0].values[4] = .number(4)
        let rules: [(String, String, Set<Int>)] = [
            ("C1", "LT 0", [1]), ("C1", "EQUALS 4", [3, 4]),
            ("C1", "VALUES 0 4", [2, 3, 4]), ("C2", "NOVALUES \"Labels\" \"ABC\"", [1, 3, 4, 5]),
            ("C1", "HVALUE 1", [3, 4]), ("C1", "HPERCENT 49", [3, 4]),
            ("C1", "LVALUE 2", [1, 2]), ("C1", "LPERCENT 49", [1])
        ]
        for (column, rule, rows) in rules {
            let result = try SessionCommands.execute("CFORMAT \(column);\n  \(rule);\n  COLOR 121.",
                                                     workbook: book, sheetID: 0)
            XCTAssertNil(result.issue, rule)
            let styled = try XCTUnwrap(result.worksheet.columns.first { $0.id == column }).conditionalFormatting(cancellation: {})
            XCTAssertEqual(Set(styled.keys), rows, rule)
            XCTAssertTrue(styled.values.allSatisfy { $0.style.fill == 64 }, rule)
        }
    }

    func testDatePeriodAndRulePrioritySurviveMPX() throws {
        let now = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-12-04T12:00:00Z"))
        let dates = try [-2, -1, 0, 1].map { offset in
            let date = try XCTUnwrap(Calendar.current.date(byAdding: .day, value: offset, to: now))
            return Cell.number(WorksheetDates.serial(local: date))
        }
        let sheet = Worksheet(id: 0, name: "Dates", rowCount: 4, columns: [
            Column(id: "C1", name: "Date", kind: .dateSerial, values: dates)
        ])
        let result = try SessionCommands.execute("""
        CFORMAT C1;
          LAST 2;
          COLOR 121.
        CFORMAT C1;
          TODAY;
          TCOLOR 9;
          BOLD.
        """, workbook: Workbook(name: sheet.name, sheets: [sheet]), sheetID: sheet.id)
        XCTAssertNil(result.issue)
        let file = try MinitabProjectWriting.encode(SigmaProject(workbook: result.workbook))
        let reopened = try WorkbookReading.readMinitab(file, isProject: true).sheets[0].columns[0]
        let styled = reopened.conditionalFormatting(now: now, cancellation: {})
        XCTAssertEqual(Set(styled.keys), [1, 2])
        XCTAssertEqual(styled[1]?.style.fill, 64)
        XCTAssertEqual(styled[2]?.criterion, .today)
        XCTAssertEqual(styled[2]?.style.text, 69)
        XCTAssertEqual(styled[2]?.style.bold, true)
    }

    private func fixture() -> Workbook {
        let sheet = Worksheet(id: 0, name: "Data", rowCount: 6, columns: [
            Column(id: "C1", name: "Numbers", kind: .numeric, values: [
                .missing, .number(-1), .number(0), .number(4), .number(5), .missing
            ], storedRowCount: 5),
            Column(id: "C2", name: "Labels", kind: .text, values: [
                .missing, .text("xabcx"), .text("ABC"), .text("other"), .text("X"), .text("padding")
            ])
        ])
        return Workbook(name: sheet.name, sheets: [sheet])
    }
}
