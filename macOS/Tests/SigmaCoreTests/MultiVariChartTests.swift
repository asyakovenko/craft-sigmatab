import XCTest
@testable import SigmaCore

final class MultiVariChartTests: XCTestCase {
    func testFactorOrderMeansAndMinimumCoverage() throws {
        let rows = "Y,A,B\n2,1,I\n4,1,I\n8,2,I\n5,1,II\n,2,II"
        let book = try DelimitedWorkbook.read(Data(rows.utf8), name: "Parts")
        let cmd = "MVARCHART;\nRESPONSE C1;\nFACTORS C2 C3;\nMUAON;\nMUBON;\nTITLE \"Variation\"."
        let output = try SessionCommands.execute(cmd, workbook: book, sheetID: book.sheets[0].id)
        XCTAssertNil(output.issue)
        XCTAssertEqual(output.reports.first?.title, "Variation")
        let plot = try XCTUnwrap(VariabilityChart(tables: try XCTUnwrap(output.reports.first?.minitabTables)))
        XCTAssertTrue(plot.settings.multiVari)
        XCTAssertEqual(plot.factors, ["B","A"])
        XCTAssertEqual(plot.groups.map(\.mean), [3,8,5])
        let means = plot.bands(at: 0).map(\.mean)
        XCTAssertEqual(try XCTUnwrap(means.first), 14.0/3, accuracy: 1e-12)
        XCTAssertEqual(means.last, 5)
        let sparse = try DelimitedWorkbook.read(Data("Y,A,B\n2,1,I\n3,2,II".utf8), name: "Sparse")
        XCTAssertNotNil(try SessionCommands.execute(cmd, workbook: sparse, sheetID: sparse.sheets[0].id).issue)
    }
}
