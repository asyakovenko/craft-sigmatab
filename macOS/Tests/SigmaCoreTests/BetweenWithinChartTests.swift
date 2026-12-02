import XCTest
@testable import SigmaCore

final class BetweenWithinChartTests: XCTestCase {
    func testAcrossRowsAndSpreadChoice() throws {
        let rows = (1...4).map { i in (1...10).map { String($0 * i) }.joined(separator: ",") }
        let header = (1...10).map { "X" + String($0) }.joined(separator: ",")
        let book = try DelimitedWorkbook.read(Data(([header] + rows).joined(separator: "\n").utf8), name: "Groups")
        func run(_ text: String) throws -> SessionCommands.Result {
            try SessionCommands.execute(text, workbook: book, sheetID: book.sheets[0].id)
        }
        let large = try run("BWCHART;\nRSUB C1-C10.")
        XCTAssertNil(large.issue)
        XCTAssertEqual(large.reports.first?.controlCharts?.map(\.kind), [.individuals, .movingRange, .standardDeviation])
        let split = try run("BWCHART;\nRSUB C1-C10 2.")
        XCTAssertNil(split.issue)
        XCTAssertEqual(split.reports.count, 2)
        XCTAssertEqual(split.reports.map { $0.controlCharts?.last?.kind }, [.range, .range])
        XCTAssertNotNil(try run("BWCHART;\nRSUB C1-C10 3.").issue)
    }
}
