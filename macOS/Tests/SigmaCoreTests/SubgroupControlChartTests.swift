import XCTest
@testable import SigmaCore

final class SubgroupControlChartTests: XCTestCase {
    func testEstimationSelectsSubgroupsAcrossLayouts() throws {
        let csv = "Value,Group,First,Second,Omit\n1,A,1,3,2\n3,A,90,110,\n90,B,6,10,\n110,B,,,\n6,C,,,\n10,C,,,"
        let book = try DelimitedWorkbook.read(Data(csv.utf8), name: "Process")
        for command in ["XRCHART C1 C2;\nOMIT C5", "XRCHART C1 2;\nESTIMATE 1 3", "XRCHART;\nRSUB C3 C4;\nOMIT 2"] {
            let output = try SessionCommands.execute(command + ".", workbook: book, sheetID: 0)
            XCTAssertNil(output.issue)
            let charts = try XCTUnwrap(output.reports.first?.controlCharts)
            XCTAssertEqual(charts[0].points.map(\.value), [2, 100, 8])
            XCTAssertEqual(charts[1].points.map(\.value), [2, 20, 4])
            XCTAssertEqual(charts[0].points[1].limits?.center, 5)
            XCTAssertEqual(charts[1].points[1].limits?.center ?? 0, 3, accuracy: 1e-10)
            XCTAssertTrue(charts[0].points[1].isSignal)
        }
        let pooled = try SessionCommands.execute("XSCHART C1 2;\nPOOLED;\nBIASED;\nOMIT 2.", workbook: book, sheetID: 0)
        XCTAssertNil(pooled.issue)
        XCTAssertEqual(try XCTUnwrap(pooled.reports.first?.metrics.last?.value), sqrt(5), accuracy: 1e-10)
        let bad = try SessionCommands.execute("RCHART C1 2;\nOMIT 4.", workbook: book, sheetID: 0)
        XCTAssertNotNil(bad.issue)
    }

    func testStandaloneSubgroupChartsUseTheirOwnSigmaEstimatorsAndRestoreFromMPX() throws {
        let book = try DelimitedWorkbook.read(Data("X\n1\n2\n3\n4\n8\n12".utf8), name: "Sizes")
        let output = try SessionCommands.execute("""
            XBARCHART C1 3.
            RCHART C1 3.
            SCHART C1 3.
            XBARCHART C1 3;
              RBAR.
            XBARCHART C1 3;
              SBAR.
            """, workbook: book, sheetID: 0)
        XCTAssertNil(output.issue)
        let runs = output.reports
        XCTAssertEqual(runs.map { $0.controlCharts?.map(\.kind) }, [[.mean], [.range], [.standardDeviation], [.mean], [.mean]])
        guard runs.count == 5 else { return }
        let pooled = sqrt(8.5) / (3 * sqrt(2 * Double.pi) / 8)
        let averageRange = 5 * sqrt(Double.pi) / 3
        let averageSD = 5 / sqrt(Double.pi)
        for (run, sigma) in zip(runs, [pooled, averageRange, averageSD, averageRange, averageSD]) {
            XCTAssertEqual(try XCTUnwrap(run.metrics.last?.value), sigma, accuracy: 0.002)
        }
        XCTAssertEqual(runs[0].controlCharts?[0].points.compactMap(\.value), [2, 8])
        XCTAssertEqual(runs[1].controlCharts?[0].points.compactMap(\.value), [2, 8])
        let deviations = try XCTUnwrap(runs[2].controlCharts?.first?.points)
        XCTAssertEqual(deviations.count, 2)
        for (point, expected) in zip(deviations, [1.0, 4.0]) {
            XCTAssertEqual(try XCTUnwrap(point.value), expected, accuracy: 1e-12)
        }
        let project = SigmaProject(workbook: book, runs: runs)
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension("mpx")
        defer { try? FileManager.default.removeItem(at: file) }
        try MinitabProjectWriting.encode(project).write(to: file)
        XCTAssertEqual(try WorkbookReading.openProject(file).runs.map(\.controlCharts), runs.map(\.controlCharts))
        let invalid = try SessionCommands.execute("SCHART C1 3;\nTEST 5.", workbook: book, sheetID: 0)
        XCTAssertNotNil(invalid.issue)
    }

    func testRangeChartAllowsSubgroupsThrough99() throws {
        let csv = (["X"] + (1...100).map(String.init)).joined(separator: "\n")
        let book = try DelimitedWorkbook.read(Data(csv.utf8), name: "Ranges")
        for size in [26, 50, 99] {
            let output = try SessionCommands.execute("RCHART C1 \(size).", workbook: book, sheetID: 0)
            XCTAssertNil(output.issue)
            XCTAssertEqual(output.reports.first?.controlCharts?.first?.points.first?.value, Double(size - 1))
        }
        let invalid = try SessionCommands.execute("RCHART C1 100.", workbook: book, sheetID: 0)
        XCTAssertNotNil(invalid.issue)
    }

    func testXbarSingletonsRespectGapsSpanAndHistoricalSigma() throws {
        let csv = "Time,X\nA,1\nB,3\nC,\nD,8\nE,10\nF,16"
        let book = try DelimitedWorkbook.read(Data(csv.utf8), name: "Individuals")
        let output = try SessionCommands.execute("""
            XBARCHART C2 1;
              STAMP C1.
            XBARCHART C2 C1;
              MMR.
            XBARCHART C2 1;
              RSPAN 3.
            XBARCHART C2 1;
              SIGMA 2.
            XBARCHART C2 1;
              SRMSSD.
            """, workbook: book, sheetID: 0)
        XCTAssertNil(output.issue)
        XCTAssertEqual(output.reports.count, 5)
        let expected = [10.0/3/1.1283791671, 2/0.954, 8/1.69256875, 2, sqrt(44.0/6)/0.905763]
        for (run, sigma) in zip(output.reports, expected) {
            let chart = try XCTUnwrap(run.controlCharts?.first)
            XCTAssertEqual(chart.kind, .mean)
            XCTAssertEqual(chart.points.map(\.value), [1, 3, nil, 8, 10, 16])
            XCTAssertEqual(try XCTUnwrap(run.metrics.last?.value), sigma, accuracy: 0.002)
            XCTAssertEqual(try XCTUnwrap(chart.points.last?.limits?.center), 7.6, accuracy: 1e-10)
        }
        XCTAssertEqual(output.reports.first?.controlCharts?.first?.points.last?.label, "F")
        let bad = try SessionCommands.execute("XBARCHART C2 1;\nRSPAN 100.", workbook: book, sheetID: 0)
        XCTAssertNotNil(bad.issue)
    }

    func testUncorrectedPooledSigmaAndSChartLimitsForUnequalGroups() throws {
        let book = try DelimitedWorkbook.read(Data("X,G\n1,A\n3,A\n4,B\n8,B\n12,B".utf8), name: "Groups")
        let output = try SessionCommands.execute("""
            XBARCHART C1 C2;
              BIASED.
            SCHART C1 C2;
              BIAS.
            SCHART C1 C2;
              UNBIASED;
              POOLED.
            """, workbook: book, sheetID: 0)
        XCTAssertNil(output.issue)
        XCTAssertEqual(output.reports.count, 3)
        guard output.reports.count == 3 else { return }
        let pooled = sqrt(34.0 / 3)
        let sbar = (sqrt(2.0) + 4) / 2
        XCTAssertEqual(try XCTUnwrap(output.reports[0].metrics.last?.value), pooled, accuracy: 1e-12)
        XCTAssertEqual(try XCTUnwrap(output.reports[1].metrics.last?.value), sbar, accuracy: 1e-12)
        let points = try XCTUnwrap(output.reports[1].controlCharts?.first?.points)
        XCTAssertEqual(points.count, 2)
        for (point, c4) in zip(points, [sqrt(2 / Double.pi), sqrt(Double.pi) / 2]) {
            let limits = try XCTUnwrap(point.limits)
            XCTAssertEqual(limits.center, sbar, accuracy: 1e-12)
            XCTAssertEqual(limits.upper, sbar * (1 + 3 * sqrt(1 - c4 * c4) / c4), accuracy: 1e-12)
        }
        XCTAssertEqual(try XCTUnwrap(output.reports[2].metrics.last?.value), pooled / sqrt(8 / (3 * Double.pi)), accuracy: 1e-12)
        let conflict = try SessionCommands.execute("XBARCHART C1 C2;\nBIASED;\nUNBIASED.", workbook: book, sheetID: 0)
        XCTAssertNotNil(conflict.issue)
    }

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
