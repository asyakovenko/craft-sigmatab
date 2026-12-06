import XCTest
@testable import SigmaCore

final class SymmetryPlotTests: XCTestCase {
    func testEvenOddMissingAndTiedValues() throws {
        let data = "Even,Odd,Tied\n1,0,3\n3,1,3\n5,,3\n11,5,3\n,6,3\n,10,3"
        let book = try DelimitedWorkbook.read(Data(data.utf8), name: "Samples")
        let result = try SessionCommands.execute("SYMP C1-C3;\nTITLE \"Symmetry\".", workbook: book, sheetID: book.sheets[0].id)
        XCTAssertNil(result.issue)
        XCTAssertEqual(result.reports.map(\.title), Array(repeating:"Symmetry",count:3))
        let points = result.reports.compactMap { $0.minitabTables?.first?.rows }
        XCTAssertEqual(points, [
            [[1, 1, 3, 2], [7, 3, 4, 1]],
            [[1, 4, 5, 2], [5, 5, 6, 1]],
            [[0, 0, 4, 3], [0, 0, 5, 2], [0, 0, 6, 1]]
        ].map { $0.map { $0.map(Cell.number) } })
        let project = SigmaProject(workbook: book, runs: result.reports)
        let native = try SigmaProject.decode(project.encode())
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: url) }
        try MinitabProjectWriting.encode(native).write(to: url)
        let restored = try WorkbookReading.openProject(url)
        let restoredPoints = restored.runs.compactMap { $0.minitabTables?.first }.map { SymmetryPlot.points(in: $0) }
        XCTAssertEqual(restoredPoints.map { $0.map(\.sourceRows) }, [[[3, 2], [4, 1]], [[5, 2], [6, 1]], [[4, 3], [5, 2], [6, 1]]])

        let legacy = try XCTUnwrap(native.runs.first?.minitabTables?.first)
        let legacyTable = MinitabProjectTable(section: legacy.section, title: legacy.title,
                                               headers: Array(legacy.headers.prefix(2)),
                                               rows: legacy.rows.map { Array($0.prefix(2)) })
        let oldPoints = SymmetryPlot.points(in: legacyTable)
        XCTAssertEqual(oldPoints.map(\.upper), [1, 7])
        XCTAssertEqual(oldPoints.map(\.lower), [1, 3])
        XCTAssertTrue(oldPoints.allSatisfy { $0.sourceRows.isEmpty })
    }
}
