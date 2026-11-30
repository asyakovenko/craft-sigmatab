import XCTest
@testable import SigmaCore

final class EmpiricalCDFTests: XCTestCase {
    func testGroupedFrequencyCurvePreservesTiesAndMissingRowsThroughMPX() throws {
        let data = Data("Value,Group,Count\n1,A,1\n1,A,2\n2,A,1\n5,A,0\n3,B,1\n6,B,1\n*,B,3\n8,B,*\n9,,1".utf8)
        let workbook = try DelimitedWorkbook.read(data, name: "ECDF")
        let command = "ECDF C1;\nCONNECT C2;\nFREQUENCY C3;\nNOMISS;\nPROBABILITY;\nDISTRIBUTION;\nNORMAL."
        let result = try SessionCommands.execute(command, workbook: workbook, sheetID: 0)
        XCTAssertNil(result.issue)
        let project = SigmaProject(workbook: result.workbook, runs: result.reports)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension("mpx")
        defer { try? FileManager.default.removeItem(at: url) }
        try MinitabProjectWriting.encode(SigmaProject.decode(project.encode())).write(to: url)
        let restored = try WorkbookReading.openProject(url)
        let tables = try XCTUnwrap(restored.runs.first?.minitabTables)
        let plot = try XCTUnwrap(EmpiricalCDF(tables: tables))
        XCTAssertEqual(plot.scale, .probability)
        XCTAssertEqual(plot.series.map(\.name), ["Group = A", "Group = B"])
        XCTAssertEqual(plot.series[0].points.map(\.x), [1, 2])
        XCTAssertEqual(plot.series[0].points.map(\.probability), [0.75, 1])
        XCTAssertEqual(plot.series[1].points.map(\.x), [3, 6])
        XCTAssertEqual(plot.series[1].points.map(\.probability), [0.5, 1])
        XCTAssertEqual(try XCTUnwrap(plot.series[0].fit.first(where: { $0.x == 1.25 })).probability, 0.5, accuracy: 1e-12)
        let bad = try SessionCommands.execute("ECDF C1;\nFREQUENCY C2.", workbook: workbook, sheetID: 0)
        XCTAssertNotNil(bad.issue)
    }
}
