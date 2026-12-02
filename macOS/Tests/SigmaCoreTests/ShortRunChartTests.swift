import XCTest
@testable import SigmaCore

final class ShortRunChartTests: XCTestCase {
    func testRepeatedPartAndRunBoundaries() throws {
        let data = "X,Part\n1,A\n3,A\n8,B\n12,B\n5,A\n11,A"
        let book = try DelimitedWorkbook.read(Data(data.utf8), name: "Parts")
        func run(_ method: String) throws -> [ControlChartSeries] {
            let result = try SessionCommands.execute("ZMRCHART C1 C2;\n" + method + ".", workbook: book, sheetID: book.sheets[0].id)
            XCTAssertNil(result.issue)
            return try XCTUnwrap(result.reports.first?.controlCharts)
        }
        let separate = try run("SEPARATE"), pooled = try run("POOLED")
        let d2 = 2 / sqrt(Double.pi)
        // All A observations share mean 5, while the runs have mean ranges of 2 and 6.
        XCTAssertEqual(try XCTUnwrap(separate[0].points[0].value), -2 * d2, accuracy: 1e-10)
        XCTAssertEqual(try XCTUnwrap(pooled[0].points[0].value), -d2, accuracy: 1e-10)
        XCTAssertEqual(pooled[1].points.filter { $0.value == nil }.map(\.index), [1,3,5])
        let common = try run("EQUAL;\nMMR")
        XCTAssertEqual(try XCTUnwrap(common[1].points[1].limits?.center), 0.954, accuracy: 0.001)

        let stored = try SessionCommands.execute("ZMRCHART C1 C2;\nPOOLED;\nPPOINTS C3-C4;\nCENLINE C5-C6.",
                                                 workbook: book, sheetID: book.sheets[0].id)
        XCTAssertNil(stored.issue)
        XCTAssertEqual(stored.reports.first?.worksheetRevision, stored.worksheet.dataRevision)
        let overwritten = try SessionCommands.execute("ZMRCHART C1 C2;\nPPOINTS C1 C3.", workbook: book, sheetID: book.sheets[0].id)
        XCTAssertNil(overwritten.issue)
        XCTAssertNotEqual(overwritten.reports.first?.worksheetRevision, overwritten.worksheet.dataRevision)
        let columns = stored.worksheet.columns
        guard columns.count == 6 else { return XCTFail("Ожидались четыре выходных столбца.") }
        XCTAssertEqual(columns[3].values, pooled[1].points.map { $0.value.map(Cell.number) ?? .missing })
        XCTAssertEqual(columns[4].values, Array(repeating: .number(0), count: 6))
    }
}
