import XCTest
import ZIPFoundation
@testable import SigmaCore

final class ControlChartStageTests: XCTestCase {
    func testMPXLinksQuotedChartInputsAtTheirUTF16Offsets() throws {
        let book = try DelimitedWorkbook.read(Data("📏 Tool A,Week\n1,10\n3,11\n2,12".utf8), name: "Line")
        let command = "IMRCHART '📏 Tool A' C2;\nSTAMP 'Week';\nTITLE 'Week'."
        let result = try SessionCommands.execute(command, workbook: book, sheetID: 0)
        XCTAssertNil(result.issue)
        let data = try MinitabProjectWriting.encode(SigmaProject(workbook: book, runs: result.reports))
        let archive = try Archive(data: data, accessMode: .read)
        var metadata = Data()
        _ = try archive.extract(try XCTUnwrap(archive["/project_metadata_20.json"])) { metadata.append($0) }
        let root = try XCTUnwrap(try JSONSerialization.jsonObject(with: metadata) as? [String: Any])
        let commands = try XCTUnwrap(root["Commands"] as? [String: Any])
        let item = try XCTUnwrap((commands["Items"] as? [[String: Any]])?.first)
        let deps = try XCTUnwrap(item["DependentColumns"] as? [String])
        XCTAssertEqual(deps.count, 2)
        let lines = try XCTUnwrap(item["CommandLines"] as? [[String: Any]])
        let expected = [["'📏 Tool A'", "C2"], ["'Week'"], []]
        for (line, tokens) in zip(lines, expected) {
            let original = try XCTUnwrap(line["Original"] as? String) as NSString
            let slots = try XCTUnwrap(line["Slots"] as? [[String: Any]])
            XCTAssertEqual(slots.count, tokens.count)
            for (slot, token) in zip(slots, tokens) {
                let range = original.range(of: token)
                XCTAssertEqual(slot["Begin"] as? Int, range.location)
                XCTAssertEqual(slot["Length"] as? Int, range.length)
                XCTAssertEqual(slot["Variables"] as? [String], [token == expected[0][0] ? deps[0] : deps[1]])
                XCTAssertEqual(slot["Output"] as? Bool, false)
            }
        }
    }

    func testIndividualReportsKeepEachResponseWhenMPXIsReopened() throws {
        let book = try DelimitedWorkbook.read(Data("A,B,Week\n1,5,10\n3,4,11\n4,2,12".utf8), name: "Line")
        let result = try SessionCommands.execute("IMRCHART C2 C1;\nSTAMP C3.", workbook: book, sheetID: 0)
        XCTAssertNil(result.issue)
        XCTAssertEqual(result.reports.map(\.inputs), [["B"], ["A"]])
        XCTAssertEqual(Set(result.reports.map(\.title)).count, 2)
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension("mpx")
        defer { try? FileManager.default.removeItem(at: file) }
        try MinitabProjectWriting.encode(SigmaProject(workbook: book, runs: result.reports)).write(to: file)
        let restored = try WorkbookReading.openProject(file).runs
        XCTAssertEqual(restored.map(\.inputs), result.reports.map(\.inputs))
        XCTAssertEqual(restored.map(\.controlCharts), result.reports.map(\.controlCharts))
        XCTAssertEqual(restored.map(\.title), result.reports.map(\.title))
        XCTAssertEqual(restored.map(\.minitabSourceColumns), [["C2", "C3"], ["C1", "C3"]])
    }

    func testEstimationExcludesWholeWindowsAndPreservesDisplayedRows() throws {
        let data = "Value,Omit\n2,4\n3,\n5,\n100,\n8,\n11,\n15,"
        let book = try DelimitedWorkbook.read(Data(data.utf8), name: "Measurements")
        for selection in ["OMIT C2", "ESTIMATE 1:3 5:7"] {
            let command = "IMRCHART C1;\nRSPAN 3;\n" + selection + "."
            let result = try SessionCommands.execute(command, workbook: book, sheetID: 0)
            XCTAssertNil(result.issue)
            let report = try XCTUnwrap(result.reports.first)
            let charts = try XCTUnwrap(report.controlCharts)
            XCTAssertEqual(charts[0].points.map(\.value), [2, 3, 5, 100, 8, 11, 15])
            XCTAssertEqual(charts[1].points.map(\.value), [nil, nil, 3, 97, 95, 92, 7])
            XCTAssertEqual(try XCTUnwrap(charts[0].points[3].limits?.center), 44.0 / 6, accuracy: 1e-10)
            XCTAssertEqual(try XCTUnwrap(charts[1].points[3].limits?.center), 5, accuracy: 1e-10)
            XCTAssertTrue(charts[0].points[3].isSignal)
            if selection == "OMIT C2" { XCTAssertTrue(report.minitabSourceColumns?.contains("C2") == true) }
        }
        for option in ["OMIT 2;\nESTIMATE 1", "OMIT 8", "ESTIMATE 1 3 5"] {
            let result = try SessionCommands.execute("IMRCHART C1;\n" + option + ".", workbook: book, sheetID: 0)
            XCTAssertNotNil(result.issue)
        }
    }

    func testIndividualDispersionMethodsAndRangeSpan() throws {
        let book = try DelimitedWorkbook.read(Data("X\n1\n3\n9\n11".utf8), name: "Measurements")
        for verb in ["IMRCHART", "ICHART", "MRCHART"] {
            let output = try SessionCommands.execute(verb + " C1;\nMMR.", workbook: book, sheetID: 0)
            XCTAssertNil(output.issue)
            let charts = try XCTUnwrap(output.reports.first?.controlCharts)
            for chart in charts {
                let limits = try XCTUnwrap(chart.points.last?.limits)
                if chart.kind == .individuals {
                    XCTAssertEqual(limits.upper, 6 + 3 * 2 / 0.954, accuracy: 1e-9)
                } else {
                    XCTAssertEqual(chart.points.map(\.value), [nil, 2, 6, 2])
                    XCTAssertEqual(limits.center, 2 * ControlCharts.rangeConstants[0].d2 / 0.954, accuracy: 1e-9)
                }
            }
        }
        for (option, correction) in [("BIASED", 1.0), ("UNBIASED", 0.905763)] {
            let output = try SessionCommands.execute("ICHART C1;\nSRMSSD;\n" + option + ".", workbook: book, sheetID: 0)
            XCTAssertNil(output.issue)
            let sigma = try XCTUnwrap(output.reports.first?.metrics.last?.value)
            XCTAssertEqual(sigma, sqrt(44.0 / 6) / correction, accuracy: 1e-5)
        }
        let long = try ControlCharts.individuals((1...99).map { Double($0) }, span: 99)
        XCTAssertEqual(long.series[1].points.compactMap(\.value), [98])
        XCTAssertThrowsError(try ControlCharts.individuals([1, 2], span: 100))
        let invalid = try SessionCommands.execute("MRCHART C1;\nSRMSSD.", workbook: book, sheetID: 0)
        XCTAssertNotNil(invalid.issue)
    }

    func testStageLimitsAndBoundarySurviveMPX() throws {
        let book = try DelimitedWorkbook.read(Data("Value,Process,Week\n1,old,32\n2,old,33\n4,old,34\n10,new,35\n14,new,36\n15,new,37".utf8), name: "Process")
        let result = try SessionCommands.execute("IMRCHART C1;\nHPROCESS C2;\nSTAMP C3.", workbook: book, sheetID: 0)
        XCTAssertNil(result.issue)
        let run = try XCTUnwrap(result.reports.first)
        let charts = try XCTUnwrap(run.controlCharts)
        XCTAssertEqual(charts[0].points[0].limits?.center ?? 0, 7.0 / 3, accuracy: 1e-12)
        XCTAssertEqual(charts[0].points[3].limits?.center, 13)
        XCTAssertEqual(charts[1].points.map(\.value), [nil, 1, 2, nil, 4, 1])
        XCTAssertEqual(charts[0].points.map(\.label), ["32", "33", "34", "35", "36", "37"])

        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension("mpx")
        defer { try? FileManager.default.removeItem(at: file) }
        let project = SigmaProject(workbook: book, runs: [run])
        XCTAssertEqual(try SigmaProject.decode(project.encode()).runs[0].controlCharts, charts)
        try MinitabProjectWriting.encode(project).write(to: file)
        XCTAssertEqual(try WorkbookReading.openProject(file).runs.first?.controlCharts, charts)
    }

    func testRuleColumnOrderDeterminesFirstDisplayedFailure() throws {
        let sheet = Worksheet(id: 0, name: "Production", rowCount: 9, columns: [
            Column(id: "C1", name: "Count", kind: .numeric, values: Array(repeating: .number(6), count: 9)),
            Column(id: "C2", name: "Rule: order", kind: .numeric, values: [.number(2), .missing, .number(1), .number(2)])
        ])
        let book = Workbook(name: "Chart", sheets: [sheet])
        for command in ["ICHART C1;\nMU 0;\nSIGMA 1", "XBARCHART C1 1;\nMU 0;\nSIGMA 1", "CCHART C1;\nMU 1"] {
            for selection in ["'Rule: order'", "2 1:2"] {
                let result = try SessionCommands.execute(command + ";\nTEST " + selection + ".", workbook: book, sheetID: 0)
                XCTAssertNil(result.issue)
                let report = try XCTUnwrap(result.reports.first)
                let series = try XCTUnwrap(report.controlCharts?.first)
                XCTAssertEqual(series.points.last?.tests, [2, 1])
                let restored = ControlChartTables.restore(tables: try XCTUnwrap(report.minitabTables),
                                                          lines: try XCTUnwrap(report.minitabCommandLines))
                XCTAssertEqual(restored?.first, series)
                if selection.hasPrefix("'") { XCTAssertTrue(report.minitabSourceColumns?.contains("C2") == true) }
            }
        }
        for selection in ["0 2", "1:9", "1:3:4", "8:1"] {
            let invalid = try SessionCommands.execute("ICHART C1;\nTEST " + selection + ".", workbook: book, sheetID: 0)
            XCTAssertNotNil(invalid.issue)
        }
    }

    func testCustomSensitivityForZoneRulesUsesKOfKPlusOne() throws {
        let book = try DelimitedWorkbook.read(Data("Value\n3\n3\n0\n3\n1.5\n1.5\n1.5".utf8), name: "Measurements")
        for command in ["ICHART C1", "XBARCHART C1 1"] {
            let output = try SessionCommands.execute(command + ";\nMU 0;\nSIGMA 1;\nTEST 5 6;\nDEFTEST 5 3 6 3.", workbook: book, sheetID: 0)
            XCTAssertNil(output.issue)
            let points = try XCTUnwrap(output.reports.first?.controlCharts?.first?.points)
            XCTAssertEqual(points.filter { $0.tests.contains(5) }.map(\.index), [4])
            XCTAssertEqual(points.filter { $0.tests.contains(6) }.map(\.index), [4, 5, 6, 7])
        }
        for definition in ["5 1", "6 7", "2 8 2 9", "3", "7 11", "8 11"] {
            let invalid = try SessionCommands.execute("ICHART C1;\nDEFTEST " + definition + ".", workbook: book, sheetID: 0)
            XCTAssertNotNil(invalid.issue)
        }
    }

    func testSpecialCauseRunsRestartAtEachStageChange() throws {
        let rows = (0..<12).map { i in "0.5," + (i < 4 || i >= 8 ? "A" : "B") }.joined(separator: "\n")
        let book = try DelimitedWorkbook.read(Data(("Value,Process\n" + rows).utf8), name: "Process")
        let chart = try SessionCommands.execute("ICHART C1;\nHPROCESS C2;\nMU 0;\nSIGMA 1;\nTEST 2.", workbook: book, sheetID: 0)
        XCTAssertNil(chart.issue)
        let series = try XCTUnwrap(chart.reports.first?.controlCharts?.first)
        XCTAssertTrue(series.signals.isEmpty)
        XCTAssertEqual(series.points.filter { $0.startsStage == true }.map(\.index), [1, 5, 9])

        let triggered = try SessionCommands.execute("ICHART C1;\nHPROCESS C2;\nVALUES 'B';\nMU 0 *;\nSIGMA 1.", workbook: book, sheetID: 0)
        XCTAssertNil(triggered.issue)
        let selected = try XCTUnwrap(triggered.reports.first?.controlCharts?.first)
        XCTAssertEqual(selected.points.filter { $0.startsStage == true }.map(\.index), [1, 5])
        XCTAssertEqual(selected.points.last?.limits?.center, 0.5)
    }
}
