import XCTest
@testable import SigmaCore

final class SubgroupControlChartTests: XCTestCase {
    func testXRChartUsesFirstRowTimeAndSurvivesMPX() throws {
        let data = try DelimitedWorkbook.read(Data("Thickness,Batch\n0.2,A\n0.3,A\n0.4,B\n0.6,B\n0.7,B".utf8), name: "Paint")
        var book = data
        book.sheets[0].columns.append(Column(id: "C3", name: "Time", kind: .dateSerial,
            values: [.number(0.25), .number(0.25 + 1.0 / 1440), .number(7.0 / 24), .number(0.3), .missing],
            dateDisplay: .time))
        let result = try SessionCommands.execute("XRCHART C1 C2;\nSTAMP C3;\nTEST 1:3.", workbook: book, sheetID: 0)
        XCTAssertNil(result.issue)
        let run = try XCTUnwrap(result.reports.first)
        let series = try XCTUnwrap(run.controlCharts)
        XCTAssertEqual(series.map(\.kind), [.mean, .range])
        XCTAssertEqual(series[0].points.map(\.size), [2, 3])
        XCTAssertEqual(series[0].points.map { $0.label?.prefix(5) }, ["06:00", "07:00"])
        XCTAssertEqual(series.map(\.axisLabel), ["Time", "Time"])
        XCTAssertEqual(series[0].points.first?.limits?.center ?? 0, 0.44, accuracy: 1e-12)
        XCTAssertNotEqual(series[0].points[0].limits?.upper, series[0].points[1].limits?.upper)

        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension("mpx")
        defer { try? FileManager.default.removeItem(at: file) }
        let project = SigmaProject(workbook: book, runs: [run])
        XCTAssertEqual(try SigmaProject.decode(project.encode()).runs[0].controlCharts, series)
        try MinitabProjectWriting.encode(project).write(to: file)
        XCTAssertEqual(try WorkbookReading.openProject(file).runs.first?.controlCharts, series)
    }

    func testRowSubgroupsKeepSingleObservationAndEmptyRows() throws {
        let book = try DelimitedWorkbook.read(Data("Door A,Door B,Door C,Shift\n1,2,3,Monday\n4,,,Tuesday\n,,,Wednesday\n5,7,9,Thursday".utf8), name: "Doors")
        let result = try SessionCommands.execute("XSCHART;\nRSUB C1-C3;\nSTAMP C4;\nPOOLED.", workbook: book, sheetID: 0)
        XCTAssertNil(result.issue)
        let charts = try XCTUnwrap(result.reports.first?.controlCharts)
        XCTAssertEqual(charts.map(\.kind), [.mean, .standardDeviation])
        XCTAssertEqual(charts[0].points.map(\.size), [3, 1, 0, 3])
        XCTAssertEqual(charts[0].points.map(\.value), [2, 4, nil, 7])
        XCTAssertEqual(try XCTUnwrap(charts[1].points[0].value), 1, accuracy: 1e-12)
        XCTAssertNil(charts[1].points[1].value)
        XCTAssertNil(charts[1].points[2].value)
        XCTAssertEqual(try XCTUnwrap(charts[1].points[3].value), 2, accuracy: 1e-12)
        let pooledSigma = sqrt(2.5) / (0.75 * sqrt(Double.pi / 2))
        XCTAssertEqual(try XCTUnwrap(result.reports.first?.metrics.last?.value), pooledSigma, accuracy: 1e-12)
        XCTAssertEqual(charts[0].points.map(\.label), ["Monday", "Tuesday", "Wednesday", "Thursday"])
    }
}
