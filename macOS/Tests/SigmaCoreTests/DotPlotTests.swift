import XCTest
@testable import SigmaCore

final class DotPlotTests: XCTestCase {
    func testGroupedDotCountsSurviveProjectExports() throws {
        let source = "Time,Team,Weight\n1,A,2\n1.5,A,1\n2,A,1\n2,B,3\n3,B,1\n4,B,2\n2,,5"
        let workbook = try DelimitedWorkbook.read(Data(source.utf8), name: "Complaint Resolution")
        let script = "DOTPLOT C1*C2;\nCUTPOINT 0 2 4;\nFREQUENCY C3;\nNOMISS."
        let result = try SessionCommands.execute(script, workbook: workbook, sheetID: 0)
        XCTAssertNil(result.issue)
        XCTAssertEqual(result.workbook, workbook)
        let project = try SigmaProject.decode(SigmaProject(workbook: workbook, runs: result.reports).encode())
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension("mpx")
        defer { try? FileManager.default.removeItem(at: url) }
        try MinitabProjectWriting.encode(project).write(to: url)
        let restored = try WorkbookReading.openProject(url)
        let table = try XCTUnwrap(restored.runs.first?.minitabTables?.first)
        XCTAssertEqual(DotPlot(table: table)?.domain, 0...4)
        let rows = table.rows
        XCTAssertEqual(rows.map { $0[1].text }, ["A", "A", "B"])
        XCTAssertEqual(rows.map { $0[2].number }, [1, 3, 3])
        XCTAssertEqual(rows.map { $0[3].number }, [3, 1, 6])
    }
}
