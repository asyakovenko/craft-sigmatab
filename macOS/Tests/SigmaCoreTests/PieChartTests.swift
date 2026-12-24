import XCTest
@testable import SigmaCore

final class PieChartTests: XCTestCase {
    func testNativePieAndLineKeepCountsAndMeans() throws {
        guard let root = ProcessInfo.processInfo.environment["MINITAB_SAMPLES"] else {
            throw XCTSkip("MINITAB_SAMPLES is not set")
        }
        let file = URL(fileURLWithPath: root)
            .appendingPathComponent("releases/20261218_D69_D75_ACCEPTANCE/D69-D75-Graph-1218.MPX")
        let project = try WorkbookReading.openProject(file)
        let graphs = project.runs.flatMap { $0.minitabGraphs ?? [] }
        let line = try XCTUnwrap(graphs.first { $0.title.hasPrefix("Line Plot") }?.timeSeries)
        XCTAssertEqual(line.stamps, ["1", "2"])
        XCTAssertEqual(line.values, [12.041666666666666, 11.491666666666667])
        let table = try XCTUnwrap(graphs.first { $0.title.hasPrefix("Pie Chart") }?.tables?.first)
        let chart = try XCTUnwrap(PieChart(table: table))
        XCTAssertEqual(chart.panels.first?.slices.map(\.amount), [12, 12])
        XCTAssertEqual(try SigmaProject.decode(project.encode()), project)
    }

    func testGreenBeltPanelsUseTheirOwnDenominatorAfterProjectExport() throws {
        let source = "Pitch,Result,Count\nPitch 1,not sold,50\nPitch 1,sold,32\nPitch 2,not sold,60\nPitch 2,sold,26"
        let workbook = try DelimitedWorkbook.read(Data(source.utf8), name: "Sales Pitch")
        let command = "PIECHART C3*C2;\nPANEL C1;\nSLABEL;\nPERCENT."
        let result = try SessionCommands.execute(command, workbook: workbook, sheetID: 0)
        XCTAssertNil(result.issue)
        XCTAssertEqual(result.workbook, workbook)
        let project = SigmaProject(workbook: result.workbook, runs: result.reports)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension("mpx")
        defer { try? FileManager.default.removeItem(at: url) }
        try MinitabProjectWriting.encode(SigmaProject.decode(project.encode())).write(to: url)
        let restored = try WorkbookReading.openProject(url)
        let table = try XCTUnwrap(restored.runs.first?.minitabTables?.first)
        let chart = try XCTUnwrap(PieChart(table: table))
        XCTAssertEqual(chart.labels, .percent)
        XCTAssertEqual(chart.panels.map { $0.slices.map(\.colorIndex) }, [[0, 1], [0, 1]])
        let rows = table.rows
        XCTAssertEqual(rows.map { $0[1].text }, ["Pitch = Pitch 1", "Pitch = Pitch 1", "Pitch = Pitch 2", "Pitch = Pitch 2"])
        XCTAssertEqual(rows.map { $0[3].text }, ["not sold", "sold", "not sold", "sold"])
        XCTAssertEqual(rows.map { $0[4].number }, [50, 32, 60, 26])
        XCTAssertEqual(try XCTUnwrap(rows[1][5].number), 32.0 / 82, accuracy: 1e-12)
        XCTAssertEqual(try XCTUnwrap(rows[3][5].number), 26.0 / 86, accuracy: 1e-12)
    }

    func testWeightedDataAndInclusiveCombineKeepOthersLast() throws {
        let workbook = try DelimitedWorkbook.read(Data("Category,Frequency\nA,6\nB,2\nC,1\nD,1".utf8), name: "Pie")
        let script = "PIECHART C1;\nFREQUENCY C2;\nCOMBINE 10;\nINCREASING;\nDONUT."
        let result = try SessionCommands.execute(script, workbook: workbook, sheetID: 0)
        XCTAssertNil(result.issue)
        let table = try XCTUnwrap(result.reports.first?.minitabTables?.first)
        XCTAssertEqual(PieChart(table: table)?.style, .donut)
        let rows = table.rows
        XCTAssertEqual(rows.map { $0[3].text }, ["B", "A", "Другие"])
        XCTAssertEqual(rows.map { $0[4].number }, [2, 6, 2])
    }
}
