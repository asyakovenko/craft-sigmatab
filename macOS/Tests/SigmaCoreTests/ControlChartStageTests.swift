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

    func testChartMetricsDoNotReplaceAnUnrelatedTable() throws {
        let book = try DelimitedWorkbook.read(Data("X\n1\n3\n2\n4".utf8), name: "Study")
        let result = try SessionCommands.execute("XSCHART C1 2.", workbook: book, sheetID: 0)
        var run = try XCTUnwrap(result.reports.first)
        run.minitabTables?.append(.init(section: nil, title: nil, headers: ["Показатель", "Значение"],
                                        rows: [[.text("Стоимость"), .number(12)]]))
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: file) }
        try MinitabProjectWriting.encode(SigmaProject(workbook: book, runs: [run])).write(to: file)
        let copy = try XCTUnwrap(WorkbookReading.openProject(file).runs.first)
        XCTAssertEqual(copy.minitabTables, run.minitabTables)
        XCTAssertEqual(copy.metrics, run.metrics)
    }

    func testChartSummaryMustAgreeWithPlottedValues() throws {
        let book = try DelimitedWorkbook.read(Data("X\n1\n3\n2\n4".utf8), name: "Study")
        let result = try SessionCommands.execute("PCHART C1 25.", workbook: book, sheetID: 0)
        let run = try XCTUnwrap(result.reports.first)
        let lines = try XCTUnwrap(run.minitabCommandLines)
        func restored(_ counts: [Double]) -> [AnalysisMetric]? {
            let table = MinitabProjectTable(section: nil, title: ControlChartTables.summaryTitle, headers: ["Показатель", "Значение"],
                                            rows: zip(run.metrics, counts).map { [.text($0.name), .number($1)] })
            return ControlChartTables.summary(in: [table], charts: run.controlCharts, lines: lines)?.metrics
        }
        XCTAssertEqual(restored([4, 0, 0.1]), run.metrics)
        XCTAssertNil(restored([999, 0, 0.1]))
        XCTAssertNil(restored([4, 999, 0.1]))
        XCTAssertNil(restored([4, 0, 1.5]))
        XCTAssertNil(restored([4, 0, 0.2]))
        XCTAssertNil(restored([3.5, 0.5, 0.1]))
        XCTAssertNil(restored([4, 0]))
        XCTAssertNil(restored([4, 0, .nan]))
        for options in [".", ";\nSUBGROUP 10."] {
            let count = try SessionCommands.execute("NPCHART C1 25" + options, workbook: book, sheetID: 0)
            let sample = try XCTUnwrap(count.reports.first)
            let commands = try XCTUnwrap(sample.minitabCommandLines)
            for p in [0, 0.1, 0.2] {
                let table = MinitabProjectTable(section: nil, title: ControlChartTables.summaryTitle,
                                                headers: ["Показатель", "Значение"],
                                                rows: zip(sample.metrics, [4.0, 0, p]).map { [.text($0.name), .number($1)] })
                let saved = ControlChartTables.summary(in: [table], charts: sample.controlCharts, lines: commands)
                XCTAssertEqual(saved?.metrics, p == 0.1 ? sample.metrics : nil)
            }
        }
    }

    func testMeasurementAndAttributeChartMetricsSurviveTwoMPXRoundTrips() throws {
        let book = try DelimitedWorkbook.read(Data("X,Stage\n1,A\n3,A\n,A\n2,A\n5,B\n4,B\n2,B\n4,B".utf8), name: "Study")
        let types = ["XSCHART C1 4", "XRCHART C1 4", "XBARCHART C1 4", "RCHART C1 4", "SCHART C1 4",
                     "ICHART C1", "MRCHART C1", "IMRCHART C1", "IMRC C1;\nHPROCESS C2",
                     "PCHART C1 25", "NPCHART C1 25", "CCHART C1", "UCHART C1 25", "PPRI C1 25", "UPRI C1 25",
                     "PCHART C1 25;\nHPROCESS C2", "UCHART C1 2.5", "UPRI C1 2.5;\nZSIGMA 1",
                     "UPRI C1 2.5;\nZSIGMA 1;\nHPROCESS C2"]
        let result = try SessionCommands.execute(types.map { $0 + "." }.joined(separator: "\n"), workbook: book, sheetID: 0)
        XCTAssertNil(result.issue)
        XCTAssertEqual(result.reports.count, types.count)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: url) }
        var project = SigmaProject(workbook: book, runs: result.reports)
        for _ in 1...2 {
            try MinitabProjectWriting.encode(project).write(to: url)
            project = try WorkbookReading.openProject(url)
            XCTAssertEqual(project.runs.count, types.count)
            for (name, (before, after)) in zip(types, zip(result.reports, project.runs)) {
                XCTAssertFalse(before.metrics.isEmpty, name)
                XCTAssertEqual(after.metrics, before.metrics, name)
                XCTAssertEqual(after.controlCharts, before.controlCharts, name)
                XCTAssertEqual(after.minitabTables, before.minitabTables, name)
            }
        }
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

    func testZoneRuleOrderAndSensitivitySurviveSigmatabReopen() throws {
        let book = try DelimitedWorkbook.read(Data("Value\n3\n3\n0\n3\n3".utf8), name: "Measurements")
        let output = try SessionCommands.execute("DEFTEST 5 2.\nICHART C1;\nMU 0;\nSIGMA 1;\nTEST 6 5;\nDEFTEST 6 4.",
                                                 workbook: book, sheetID: 0)
        XCTAssertNil(output.issue)
        let original = try XCTUnwrap(output.reports.first?.controlCharts)
        let points = try XCTUnwrap(original.first?.points)
        XCTAssertEqual(points.map(\.tests), [[], [], [5], [5], [6, 5]])

        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            .appendingPathExtension("sigmatab")
        defer { try? FileManager.default.removeItem(at: file) }
        try SigmaProject(workbook: book, runs: output.reports).encode().write(to: file, options: .atomic)
        let reopened = try WorkbookReading.openProject(file)
        let restored = try XCTUnwrap(reopened.runs.first)
        XCTAssertEqual(restored.controlCharts, original)
        XCTAssertEqual(restored.minitabCommandLines, output.reports.first?.minitabCommandLines)

        let repeated = try SessionCommands.execute(
            try XCTUnwrap(restored.minitabCommandLines).joined(separator: "\n"),
            workbook: reopened.workbook, sheetID: 0)
        XCTAssertNil(repeated.issue)
        XCTAssertEqual(try XCTUnwrap(repeated.reports.first?.controlCharts), original)
    }

    func testDispersionChartsValidateLocalDEFTESTRulesAndKeepSheetUnchanged() throws {
        let book = try DelimitedWorkbook.read(Data("X\n1\n2\n3\n4".utf8), name: "Measurements")
        let sheet = try XCTUnwrap(book.sheets.first)
        let charts: [(command: String, kind: ControlChartKind)] = [
            ("RCHART C1 2", .range),
            ("SCHART C1 2", .standardDeviation),
            ("MRCHART C1", .movingRange)
        ]
        for (command, kind) in charts {
            let accepted = try SessionCommands.execute("\(command);\nSIGMA 1;\nDEFTEST 1 2 2 8 3 6 4 13.",
                                                      workbook: book, sheetID: 0)
            XCTAssertNil(accepted.issue, command)
            XCTAssertEqual(accepted.reports.count, 1, command)
            XCTAssertEqual(accepted.workbook, book, command)
            XCTAssertEqual(accepted.worksheet, sheet, command)
            let report = try XCTUnwrap(accepted.reports.first, command)
            let chart = try XCTUnwrap(report.controlCharts?.first, command)
            XCTAssertEqual(chart.kind, kind, command)
            let limits = try XCTUnwrap(chart.points.last?.limits, command)
            let expected: (Double, Double, Double)
            if kind == .standardDeviation {
                let c4 = sqrt(2 / Double.pi)
                let sd = sqrt(1 - c4 * c4)
                expected = (c4, max(0, c4 - 2 * sd), c4 + 2 * sd)
            } else {
                // For n=2 the range is |N(0, 2)|. Round to the published d2/d3 precision.
                let d2 = (2 / sqrt(Double.pi) * 1000).rounded() / 1000
                let d3 = (sqrt(2 - 4 / Double.pi) * 10000).rounded() / 10000
                expected = (d2, max(0, d2 - 2 * d3), d2 + 2 * d3)
            }
            XCTAssertEqual(limits.center, expected.0, accuracy: 1e-12, command)
            XCTAssertEqual(limits.lower, expected.1, accuracy: 1e-12, command)
            XCTAssertEqual(limits.upper, expected.2, accuracy: 1e-12, command)
        }
    }

    func testDEFTESTValidatesInactiveRulesWithoutEnablingThem() throws {
        let book = try DelimitedWorkbook.read(Data("X\n1\n2\n3\n4".utf8), name: "Measurements")
        for base in ["RCHART C1 2;\nSIGMA 1", "SCHART C1 2;\nSIGMA 1", "MRCHART C1;\nSIGMA 1", "CCHART C1"] {
            let baseline = try SessionCommands.execute(base + ";\nDEFTEST 1 2.", workbook: book, sheetID: 0)
            let result = try SessionCommands.execute(base + ";\nDEFTEST 1 2 5 3 6 4 7 13 8 8.", workbook: book, sheetID: 0)
            XCTAssertNil(result.issue, base)
            XCTAssertEqual(result.reports.count, 1, base)
            XCTAssertEqual(result.reports.first?.controlCharts, try XCTUnwrap(baseline.reports.first?.controlCharts), base)
            XCTAssertEqual(result.workbook, book, base)
            for invalid in ["TEST 5", "TEST 6", "TEST 7", "TEST 8", "DEFTEST 5 1", "DEFTEST 6 7",
                            "DEFTEST 7 11", "DEFTEST 8 11", "DEFTEST 9 1", "DEFTEST 5 3 5 4"] {
                let input = base + ";\n" + invalid + "."
                let rejected = try SessionCommands.execute(input, workbook: book, sheetID: 0)
                XCTAssertNotNil(rejected.issue, input)
                XCTAssertTrue(rejected.reports.isEmpty, input)
                XCTAssertEqual(rejected.workbook, book, input)
                XCTAssertEqual(rejected.worksheet, book.sheets.first, input)
            }
        }
    }

    func testLocalDEFTESTOnRangeChartKeepsGlobalSensitivityForIndividualsChart() throws {
        let book = try DelimitedWorkbook.read(Data("Value\n0\n3\n3\n0\n0\n0".utf8), name: "Measurements")
        let output = try SessionCommands.execute(
            "DEFTEST 5 2.\nRCHART C1 2;\nDEFTEST 5 4.\nICHART C1;\nMU 0;\nSIGMA 1;\nTEST 5.",
            workbook: book, sheetID: 0)
        XCTAssertNil(output.issue)
        XCTAssertEqual(output.reports.count, 2)
        XCTAssertEqual(output.workbook, book)
        let charts = try output.reports.map { try XCTUnwrap($0.controlCharts?.first) }
        XCTAssertEqual(charts.map(\.kind), [.range, .individuals])
        XCTAssertEqual(charts.first?.points.map(\.value), [3, 3, 0])
        let points = try XCTUnwrap(charts.last?.points)
        XCTAssertEqual(points.map(\.tests), [[], [], [5], [5], [], []])
    }

    func testLocalDEFTESTReplaysFromCommandLinesForDispersionAndCountCharts() throws {
        let book = try DelimitedWorkbook.read(Data("X\n1\n1\n1\n20".utf8), name: "Measurements")
        for base in ["RCHART C1 2;\nSIGMA 1", "SCHART C1 2;\nSIGMA 1", "MRCHART C1;\nSIGMA 1", "CCHART C1"] {
            let original = try SessionCommands.execute(base + ";\nDEFTEST 1 2 5 3 6 4 7 13 8 8.",
                                                      workbook: book, sheetID: 0)
            XCTAssertNil(original.issue, base)
            XCTAssertEqual(original.reports.count, 1, base)
            let lines = try XCTUnwrap(original.reports.first?.minitabCommandLines, base)
            let replay = try SessionCommands.execute(lines.joined(separator: "\n"),
                                                      workbook: book, sheetID: 0)
            XCTAssertNil(replay.issue, base)
            XCTAssertEqual(replay.reports.count, 1, base)
            let expected = try XCTUnwrap(original.reports.first?.controlCharts?.first, base)
            let actual = try XCTUnwrap(replay.reports.first?.controlCharts?.first, base)
            XCTAssertEqual(actual, expected, base)
            XCTAssertEqual(replay.reports.first?.minitabCommandLines, lines, base)
            XCTAssertEqual(replay.workbook, book, base)
            XCTAssertFalse(actual.signals.isEmpty, base)
        }
    }

    func testGlobalDEFTESTRulesFiveAndSixDoNotAffectDispersionCharts() throws {
        let book = try DelimitedWorkbook.read(Data("X\n1\n2\n3\n4".utf8), name: "Measurements")
        let sheet = try XCTUnwrap(book.sheets.first)
        for command in ["RCHART C1 2", "SCHART C1 2", "MRCHART C1"] {
            let baseline = try SessionCommands.execute("\(command);\nSIGMA 1.", workbook: book, sheetID: 0)
            XCTAssertNil(baseline.issue, command)
            XCTAssertEqual(baseline.reports.count, 1, command)
            let baselineLines = try XCTUnwrap(baseline.reports.first?.minitabCommandLines, command)
            let output = try SessionCommands.execute("DEFTEST 5 3 6 3.\n\(command);\nSIGMA 1.",
                                                      workbook: book, sheetID: 0)
            XCTAssertNil(output.issue, command)
            XCTAssertEqual(output.reports.count, 1, command)
            XCTAssertEqual(output.workbook, book, command)
            XCTAssertEqual(output.worksheet, sheet, command)
            XCTAssertEqual(output.reports.first?.controlCharts, baseline.reports.first?.controlCharts, command)
            let lines = try XCTUnwrap(output.reports.first?.minitabCommandLines, command)
            XCTAssertEqual(lines, baselineLines, command)
            XCTAssertFalse(lines.joined().contains("DEFTEST"), command)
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
