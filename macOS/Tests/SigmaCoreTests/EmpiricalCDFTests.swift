import XCTest
@testable import SigmaCore

final class EmpiricalCDFTests: XCTestCase {
    func testGroupedFrequencyCurvePreservesTiesAndMissingRowsThroughMPX() throws {
        let data = Data("Value,Group,Count\n1,A,1\n1,A,2\n2,A,1\n5,A,0\n3,B,1\n6,B,1\n*,B,3\n8,B,*\n9,,1".utf8)
        let workbook = try DelimitedWorkbook.read(data, name: "ECDF")
        let command = "ECDF C1;\nCONNECT C2;\nFREQUENCY C3;\nNOMISS;\nPROBABILITY;\nDISTRIBUTION;\nNORMAL;\nPTILES 50;\nPSHOW 2;\nPTILES 2;\nDVALUE;\nPSHOW 3."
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
        let references = plot.series[0].references
        XCTAssertEqual(references.count, 2)
        XCTAssertEqual(references[0].point.x, 1.25)
        XCTAssertEqual(references[0].point.probability, 0.5)
        XCTAssertEqual(references[0].labels, .value)
        XCTAssertEqual(references[1].point.x, 2)
        XCTAssertEqual(references[1].point.probability, 0.9331927987311419, accuracy: 1e-12)
        XCTAssertEqual(references[1].labels, .probability)
        let bad = try SessionCommands.execute("ECDF C1;\nFREQUENCY C2.", workbook: workbook, sheetID: 0)
        XCTAssertNotNil(bad.issue)
    }
    func testHistoricalLognormalPercentileExtendsFitOutsideObservedRange() throws {
        let workbook = try DelimitedWorkbook.read(Data("X\n5\n6".utf8), name: "ECDF")
        let command = "ECDF C1;\nDISTRIBUTION;\nLNORMAL;\nHPARAMETERS 0 1;\nPTILES 50."
        let result = try SessionCommands.execute(command, workbook: workbook, sheetID: 0)
        XCTAssertNil(result.issue)
        let series = try XCTUnwrap(result.reports.first?.minitabTables.flatMap(EmpiricalCDF.init)?.series.first)
        XCTAssertEqual(series.points.first?.x, 5)
        XCTAssertEqual(series.fit.first?.x, 1)
        XCTAssertEqual(series.references.first?.point.probability, 0.5)
        let invalid = try SessionCommands.execute("ECDF C1;\nPTILES 50.", workbook: workbook, sheetID: 0)
        XCTAssertNotNil(invalid.issue)
    }

}
