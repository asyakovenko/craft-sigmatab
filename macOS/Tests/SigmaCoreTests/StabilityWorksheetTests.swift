import XCTest
@testable import SigmaCore

final class StabilityWorksheetTests: XCTestCase {
    func testPublishedScheduleAndGroupedRepeats() throws {
        var book = Workbook(name: "Study", sheets: [])
        let id = try book.addSheet(name: "Schedule", columns: [])
        let out = try SessionCommands.execute("""
            SSWORKSHEET 9 5 2;
            TIME 0 3 6 9 12 18 24 36 48;
            BNAME 'A' 'B' 'C' 'D' 'E';
            NRANDOMIZE;
            SORDER C1;
            RORDER C2;
            XMATRIX C3 C4;
            SRESPONSE C5;
            TSUMMARY.
            """, workbook: book, sheetID: id)
        XCTAssertNil(out.issue)
        guard out.issue == nil else { return }
        let columns = out.worksheet.columns
        XCTAssertEqual(out.reports.count, 1)
        XCTAssertEqual(out.worksheet.rowCount, 90)
        XCTAssertEqual(columns[0].values.prefix(10), [1,6,2,7,3,8,4,9,5,10].map(Cell.number)[...])
        XCTAssertEqual(columns[1].values, (1...90).map { .number(Double($0)) })
        XCTAssertEqual(columns[2].values, [0,3,6,9,12,18,24,36,48].flatMap { Array(repeating: Cell.number($0), count: 10) })
        XCTAssertEqual(columns[3].values.prefix(10), ["A","A","B","B","C","C","D","D","E","E"].map(Cell.text)[...])
        XCTAssertTrue(columns[4].values.allSatisfy { $0 == .missing })
    }

    func testPerBatchDatesAndAtomicInvalidDestination() throws {
        var book = Workbook(name: "Study", sheets: [])
        let id = try book.addSheet(name: "Times", columns: [
            Column(id: "C1", name: "A", kind: .dateSerial, values: [1,2,5].map(Cell.number)),
            Column(id: "C2", name: "B", kind: .dateSerial, values: [1,5,8].map(Cell.number))
        ])
        let text = "SSWORKSHEET 2 2;\nTIME C1-C2;\nBRANDOMIZE 17;\nXMATRIX C3 C4;\nSORDER C5."
        let first = try SessionCommands.execute(text, workbook: book, sheetID: id)
        XCTAssertNil(first.issue)
        guard first.issue == nil else { return }
        let columns = first.worksheet.columns
        XCTAssertEqual(columns[2].kind, .dateSerial)
        XCTAssertEqual(columns[2].values, [1,1,1,1,2,2,5,5,5,5,8,8].map(Cell.number))
        for i in stride(from: 0, to: 12, by: 2) { XCTAssertEqual(columns[3].values[i], columns[3].values[i+1]) }
        let again = try SessionCommands.execute(text, workbook: book, sheetID: id)
        XCTAssertEqual(again.worksheet.columns, columns)
        let bad = try SessionCommands.execute(text.replacingOccurrences(of: "C3 C4", with: "C3 C3"), workbook: book, sheetID: id)
        XCTAssertNotNil(bad.issue)
        XCTAssertEqual(bad.workbook, book)
    }
}
