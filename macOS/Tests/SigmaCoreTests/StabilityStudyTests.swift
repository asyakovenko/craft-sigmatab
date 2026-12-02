import XCTest
@testable import SigmaCore

final class StabilityStudyTests: XCTestCase {
    func testPoolingAndConfidenceBounds() throws {
        let x = [0.0,1,2,3,4]
        let noise = [0.1,-0.2,0.2,-0.2,0.1]
        for shift in [0.0, 5.0] {
            var book = Workbook(name: "Study", sheets: [])
            let y = zip(x, noise).map { 100 - $0 + $1 }
            let id = try book.addSheet(name: "Batches", columns: [
                Column(id: "C1", name: "Time", kind: .numeric, values: (x+x).map(Cell.number)),
                Column(id: "C2", name: "Y", kind: .numeric, values: (y+y.map { $0+shift }).map(Cell.number)),
                Column(id: "C3", name: "Batch", kind: .text, values: ["A","B"].flatMap { Array(repeating: .text($0), count: 5) })
            ])
            let result = try SessionCommands.execute("SHELFLIFE;\nTIME C1;\nRESPONSE C2;\nBATCH C3;\nLSPEC 90.", workbook: book, sheetID: id)
            XCTAssertNil(result.issue)
            let run = try XCTUnwrap(result.reports.first)
            let rows = try XCTUnwrap(run.minitabTables?.first { $0.title == "Уравнения регрессии" }?.rows)
            XCTAssertEqual(rows.count, shift == 0 ? 1 : 2)
            XCTAssertEqual(rows[0][2].number!, -1, accuracy: 1e-12)
            let life = try XCTUnwrap(run.metrics.first { $0.name == "Срок годности" }?.value)
            XCTAssertTrue((8.0..<10.0).contains(life))
            let wrongDirection = try SessionCommands.execute("SHELFLIFE;\nTIME C1;\nRESPONSE C2;\nUSPEC 130.", workbook: book, sheetID: id)
            XCTAssertNil(wrongDirection.issue)
            XCTAssertFalse(wrongDirection.reports[0].metrics.contains { $0.name == "Срок годности" })
        }
    }
}
