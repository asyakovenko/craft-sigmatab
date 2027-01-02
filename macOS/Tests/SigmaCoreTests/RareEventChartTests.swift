import XCTest
@testable import SigmaCore

final class RareEventChartTests: XCTestCase {
    func testEstimatedWeibullShapeAtAdjacentReadingsAndLimits() throws {
        for u in [0x1p-510, 1.0, 0x1p510] {
            let close = try ControlCharts.eventTime([u, u.nextUp, u.nextUp, u], input: .days)
            XCTAssertEqual(close.shape / 1.0805744554458148e16, 1, accuracy: 5e-12)
            XCTAssertEqual(close.scale, u.nextUp)
            XCTAssertTrue(close.series.signals.isEmpty)
            let sparse = try ControlCharts.eventTime([u.nextDown] + Array(repeating: u, count: 255),
                                                     input: .days, options: .init(tests: [1]))
            XCTAssertGreaterThan(sparse.shape, 0x1p60)
            XCTAssertEqual(sparse.series.signals.map(\.index), [1])

            // Both first readings round to a control limit. Only the second
            // series crosses it when the unrounded shape is used.
            let low = [0.19171167599577232, 0.10187150413936873] + Array(repeating: 1.033922744300161, count: 14)
            let high = [3.5212864889736486, 0.026694028365172262] + Array(repeating: 1.0, count: 14)
            let free = try ControlCharts.eventTime(low.map { $0 * u }, input: .hours, options: .init(tests: [1]))
            let fixed = try ControlCharts.eventTime(high.map { $0 * u }, input: .hours, scale: u, options: .init(tests: [1]))
            XCTAssertEqual(free.series.signals.map(\.index), [2])
            XCTAssertEqual(fixed.series.signals.map(\.index), [1])
        }
        XCTAssertThrowsError(try ControlCharts.eventTime([1, 1, 1], input: .days, scale: 1))
    }

    func testRareEventHistoricalParametersByStage() throws {
        let base = stagedEvents([1, 2, 3, 10, 20, 30, 2, 4, 6])
        let shapes = Column(id: "C3", name: "Shape", kind: .numeric,
                            values: [.number(1), .number(1), .number(2)] + Array(repeating: .missing, count: base.rowCount - 3),
                            storedRowCount: 3)
        let sheet = Worksheet(id: base.id, name: base.name, rowCount: base.rowCount, columns: base.columns + [shapes])
        let book = Workbook(name: sheet.name, sheets: [sheet])
        let result = try SessionCommands.execute("""
            TCHART C1;
              HPROCESS C2;
              WSHAPE C3;
              WSCALE 3 * 8;
              SSHAPE C4;
              SSCALE C5.
            """, workbook: book, sheetID: sheet.id)
        XCTAssertNil(result.issue)
        let report = try XCTUnwrap(result.reports.first)
        let chart = try XCTUnwrap(report.controlCharts?.first)
        let centers = chart.points.filter { $0.startsStage == true }.compactMap { $0.limits?.center }
        XCTAssertEqual(centers.count, 3)
        for (actual, expected) in zip(centers, [3 * log(2), 20 * log(2), 8 * sqrt(log(2))]) {
            XCTAssertEqual(actual, expected, accuracy: 1e-10)
        }
        let columns = result.worksheet.columns
        guard columns.count == 5 else { return XCTFail("Expected two output columns") }
        XCTAssertEqual(columns[3].sampleNumbers, [1, 1, 2])
        XCTAssertEqual(columns[4].sampleNumbers, [3, 20, 8])
        XCTAssertEqual(report.minitabSourceColumns, ["C1", "C2", "C3"])
        let restored = try roundTripMPX(SigmaProject(workbook: result.workbook, runs: result.reports))
        XCTAssertEqual(restored.runs.first?.controlCharts, [chart])
        XCTAssertEqual(restored.runs.first?.minitabSourceColumns, report.minitabSourceColumns)

        for clause in ["WSCALE 3 8", "WSHAPE 1 -2 2"] {
            let rejected = try SessionCommands.execute("TCHART C1;\nHPROCESS C2;\n" + clause + ";\nSSCALE C4.",
                                                       workbook: book, sheetID: sheet.id)
            XCTAssertTrue(rejected.issue?.contains("Строка 3") == true)
            XCTAssertEqual(rejected.worksheet.columns, sheet.columns)
            XCTAssertTrue(rejected.reports.isEmpty)
        }
    }

    func testHistoricalGProbabilityMixesSuppliedAndEstimatedStages() throws {
        let sheet = stagedEvents([0, 1, 2, 5, 6, 7, 1, 2, 3])
        let result = try SessionCommands.execute("""
            GCHART C1;
              HPROCESS C2;
              P 0.1 * 0.3;
              LOCATION C3.
            """, workbook: Workbook(name: sheet.name, sheets: [sheet]), sheetID: sheet.id)
        XCTAssertNil(result.issue)
        let rates = try XCTUnwrap(result.worksheet.columns.last).sampleNumbers.compactMap { $0 }
        XCTAssertEqual(rates.count, 3)
        for (actual, expected) in zip(rates, [0.1, 2.0 / 21, 0.3]) {
            XCTAssertEqual(actual, expected, accuracy: 1e-12)
        }
    }

    func testSessionFitsRepeatedRareEventStagesAndRestoresMPX() throws {
        let sheet = stagedEvents([1, 2, 3, 10, 20, 30, 2, 4, 6])
        let book = Workbook(name: sheet.name, sheets: [sheet])
        let result = try SessionCommands.execute("""
            TCHART C1;
              HPROCESS C2;
              WSHAPE 1;
              SSCALE C3.
            """, workbook: book, sheetID: sheet.id)
        XCTAssertNil(result.issue)
        let report = try XCTUnwrap(result.reports.first)
        let chart = try XCTUnwrap(report.controlCharts?.first)
        XCTAssertEqual(chart.points.filter { $0.startsStage == true }.map(\.index), [1, 4, 7])
        XCTAssertEqual(chart.points.filter { $0.startsStage == true }.compactMap(\.stage), ["Before", "After", "Before"])
        let centers = chart.points.filter { $0.startsStage == true }.compactMap { $0.limits?.center }
        XCTAssertEqual(centers.count, 3)
        for (actual, scale) in zip(centers, [2.0, 20, 4]) { XCTAssertEqual(actual, scale * log(2), accuracy: 1e-10) }
        let scales = try XCTUnwrap(result.worksheet.columns.last)
        XCTAssertEqual(scales.dataRowCount, 3)
        for (actual, expected) in zip(scales.sampleNumbers, [2.0, 20, 4]) {
            XCTAssertEqual(try XCTUnwrap(actual), expected, accuracy: 1e-10)
        }
        let reopened = try roundTripMPX(SigmaProject(workbook: result.workbook, runs: result.reports))
        XCTAssertEqual(reopened.runs.first?.controlCharts, [chart])
        XCTAssertEqual(reopened.runs.first?.minitabSourceColumns, ["C1", "C2"])
    }

    func testRareEventSelectedStageStartAndProbabilityStorage() throws {
        let sheet = stagedEvents([0, 1, 2, 5, 6, 7, 1, 2, 3])
        let book = Workbook(name: sheet.name, sheets: [sheet])
        let result = try SessionCommands.execute("""
            GCHART C1;
              HPROCESS C2;
                VALUES "After";
              LOCATION C3;
              STAGES C4.
            """, workbook: book, sheetID: sheet.id)
        XCTAssertNil(result.issue)
        let chart = try XCTUnwrap(result.reports.first?.controlCharts?.first)
        XCTAssertEqual(chart.points.filter { $0.startsStage == true }.map(\.index), [1, 4])
        let rates = try XCTUnwrap(result.worksheet.columns.first(where: { $0.id == "C3" })).sampleNumbers.compactMap { $0 }
        XCTAssertEqual(rates.count, 2)
        for (actual, expected) in zip(rates, [1.0 / 3, 1.0 / 6]) {
            XCTAssertEqual(actual, expected, accuracy: 1e-12)
        }
        let stages = try XCTUnwrap(result.worksheet.columns.first(where: { $0.id == "C4" }))
        XCTAssertEqual(stages.kind, .text)
        XCTAssertEqual(stages.values, Array(repeating: .text("Before"), count: 3) + Array(repeating: .text("After"), count: 6))
        let restored = try roundTripMPX(SigmaProject(workbook: result.workbook, runs: result.reports))
        XCTAssertEqual(restored.workbook.sheets.first?.columns.last?.values, stages.values)
        XCTAssertEqual(restored.runs.first?.controlCharts, [chart])
    }

    func testRareEventStoresStageLabelsForMissingPointsTogetherWithEstimates() throws {
        let sheet = Worksheet(id: 1, name: "Events", rowCount: 6, columns: [
            Column(id: "C1", name: "Intervals", kind: .numeric,
                   values: [.missing, .number(2), .number(4), .number(10), .missing, .number(30)]),
            Column(id: "C2", name: "Stage", kind: .numeric,
                   values: [.missing, .number(10), .number(10), .number(20), .number(20), .number(20)])
        ])
        let book = Workbook(name: sheet.name, sheets: [sheet])
        let prefix = "TCHART C1;\nHPROCESS C2;\nWSHAPE 1;\nSSCALE C3;\n"
        let result = try SessionCommands.execute(prefix + "STAGES C4.", workbook: book, sheetID: sheet.id)
        XCTAssertNil(result.issue)
        let written = result.worksheet.columns
        guard written.count == 4 else { return XCTFail("Expected estimates and stage indicators") }
        XCTAssertEqual(written[2].sampleNumbers, [3, 20])
        XCTAssertEqual(written[3].kind, .text)
        XCTAssertEqual(written[3].values, ["10", "10", "10", "20", "20", "20"].map(Cell.text))
        XCTAssertEqual(result.reports.first?.worksheetRevision, result.worksheet.dataRevision)
        let conflict = try SessionCommands.execute(prefix + "STAGES C3.", workbook: book, sheetID: sheet.id)
        XCTAssertNotNil(conflict.issue)
        XCTAssertEqual(conflict.worksheet.columns, sheet.columns)
        XCTAssertTrue(conflict.reports.isEmpty)
    }

    private func stagedEvents(_ values: [Double]) -> Worksheet {
        Worksheet(id: 1, name: "Events", rowCount: values.count, columns: [
            Column(id: "C1", name: "Intervals", kind: .numeric, values: values.map(Cell.number)),
            Column(id: "C2", name: "Stage", kind: .text,
                   values: ["Before", "After", "Before"].flatMap { Array(repeating: .text($0), count: 3) })
        ])
    }

    func testSessionStoresRareEventStatisticsAndPreservesWorksheet() throws {
        let source = try column("NeedleSticks")
        let sheet = Worksheet(id: 1, name: "Events", rowCount: source.values.count, columns: [source])
        let workbook = Workbook(name: sheet.name, sheets: [sheet])
        let script = """
            TCHART \(source.id);
              TEST 2 1;
              SSHAPE C2;
              SSCALE C3;
              PPOINTS C4;
              CENLINE C5;
              TRESULTS C6-C7.
            """
        let outcome = try SessionCommands.execute(script, workbook: workbook, sheetID: sheet.id)
        XCTAssertNil(outcome.issue)
        let report = try XCTUnwrap(outcome.reports.first)
        let chart = try XCTUnwrap(report.controlCharts?.first)
        let written = outcome.worksheet.columns
        guard written.count == 7 else { return XCTFail("Expected six output columns") }
        XCTAssertEqual(written[0], source)
        XCTAssertEqual(written[1].dataRowCount, 1)
        XCTAssertEqual(written[2].dataRowCount, 1)
        XCTAssertEqual(try XCTUnwrap(written[1].values.first?.number), 1.149459246432642, accuracy: 1e-10)
        XCTAssertEqual(try XCTUnwrap(written[2].values.first?.number), 4.641352117450831, accuracy: 1e-10)
        XCTAssertEqual(written[3].numbers, chart.points.map(\.value))
        XCTAssertEqual(written[4].numbers, chart.points.map { $0.limits?.center })
        XCTAssertEqual(written[5].values.first, .missing)
        XCTAssertEqual(written[5].values.indices.filter { written[5].values[$0] == .number(1) }, [38])
        XCTAssertFalse(written[6].values.contains(.number(1)))
        XCTAssertEqual(report.worksheetRevision, outcome.worksheet.dataRevision)

        let restored = try roundTripMPX(SigmaProject(workbook: outcome.workbook, runs: outcome.reports))
        XCTAssertEqual(restored.workbook.sheets.first?.columns.map(\.values), written.map(\.values))
        XCTAssertEqual(restored.runs.first?.controlCharts, [chart])
    }

    func testRareEventDisplayLimitsDoNotChangeSignalsOrStoredLimits() throws {
        let sheet = Worksheet(id: 1, name: "Events", rowCount: 8, columns: [
            Column(id: "C1", name: "Intervals", kind: .numeric, values: [1.0, 2, 3, 80, 1, 2, 3, 4].map(Cell.number)),
            Column(id: "C2", name: "Phase", kind: .text,
                   values: ["Before", "After"].flatMap { Array(repeating: Cell.text($0), count: 4) }),
            Column(id: "C3", name: "Percentiles", kind: .numeric,
                   values: [.number(25), .number(75)] + Array(repeating: .missing, count: 6), storedRowCount: 2)
        ])
        let book = Workbook(name: sheet.name, sheets: [sheet])
        for (verb, fit) in [("GCHART", "P 0.1 0.2"), ("TCHART", "WSHAPE 1;\nWSCALE 4 8")] {
            let base = "\(verb) C1;\nHPROCESS C2;\n\(fit);\n"
            let normal = try SessionCommands.execute(base + "CONLIMITS C4-C5.", workbook: book, sheetID: sheet.id)
            let altered = try SessionCommands.execute(base + "PLIMITS C3;\nLOWER 0.5;\nUPPER 10;\nCONLIMITS C4-C5.",
                                                      workbook: book, sheetID: sheet.id)
            XCTAssertNil(altered.issue)
            let original = try XCTUnwrap(normal.reports.first?.controlCharts?.first)
            let display = try XCTUnwrap(altered.reports.first?.controlCharts?.first)
            XCTAssertEqual(display.points, original.points)
            XCTAssertEqual(altered.worksheet.columns, normal.worksheet.columns)
            let lines = try XCTUnwrap(display.rareEventDisplayLines)
            XCTAssertEqual(lines.filter { $0.kind == .lower }.map(\.value), [0.5, 0.5])
            XCTAssertEqual(lines.filter { $0.kind == .upper }.map(\.value), [10, 10])
            let percentiles = lines.filter { $0.kind == .percentile }
            XCTAssertEqual(percentiles.map(\.start), [1, 1, 5, 5])
            XCTAssertEqual(percentiles.map(\.end), [4, 4, 8, 8])
            XCTAssertEqual(percentiles.compactMap(\.percentile), [25, 75, 25, 75])
            if verb == "TCHART" {
                XCTAssertEqual(try XCTUnwrap(percentiles.first?.value), -4 * log(0.75), accuracy: 1e-12)
                XCTAssertEqual(percentiles[1].value, -4 * log(0.25), accuracy: 1e-12)
                XCTAssertEqual(percentiles.last?.value, 10)
            }
            let project = SigmaProject(workbook: altered.workbook, runs: altered.reports)
            XCTAssertEqual(try SigmaProject.decode(project.encode()).runs.first?.controlCharts, [display])
            let restored = try roundTripMPX(project)
            XCTAssertEqual(restored.runs.first?.controlCharts, [display])
            XCTAssertEqual(try roundTripMPX(restored).runs.first?.controlCharts, [display])
            for invalid in ["PLIMITS 0", "PLIMITS 100", "LOWER -1", "LOWER 10;\nUPPER 9"] {
                let failure = try SessionCommands.execute(base + invalid + ";\nCONLIMITS C4-C5.", workbook: book, sheetID: sheet.id)
                XCTAssertNotNil(failure.issue)
                XCTAssertTrue(failure.reports.isEmpty)
                XCTAssertEqual(failure.worksheet.columns, sheet.columns)
            }
        }
    }

    func testTStageLabelCommandsPreserveSignalsAndProjectRoundTrips() throws {
        let sheet = Worksheet(id: 1, name: "Events", rowCount: 8, columns: [
            Column(id: "C1", name: "Intervals", kind: .numeric, values: [1.0, 2, 3, 80, 1, 2, 3, 4].map(Cell.number)),
            Column(id: "C2", name: "Phase", kind: .text,
                   values: ["Before", "After"].flatMap { Array(repeating: Cell.text($0), count: 4) })
        ])
        let workbook = Workbook(name: sheet.name, sheets: [sheet])
        let base = "TCHART C1;\nHPROCESS C2;\nWSHAPE 1;\nWSCALE 4 8;\nTEST 1;\n"
        let storage = "CONLIMITS C3 C4;\nCENLINE C5;\nTRESULTS C6."
        let baseline = try SessionCommands.execute(base + storage, workbook: workbook, sheetID: sheet.id)
        let labeled = try SessionCommands.execute(base + "INLABELS;\n" + storage, workbook: workbook, sheetID: sheet.id)
        XCTAssertNil(baseline.issue)
        XCTAssertNil(labeled.issue)
        let baselineChart = try XCTUnwrap(baseline.reports.first?.controlCharts?.first)
        let labeledChart = try XCTUnwrap(labeled.reports.first?.controlCharts?.first)
        XCTAssertEqual(labeledChart.rareEventLabelsInside, true)
        XCTAssertNil(baselineChart.rareEventLabelsInside)
        XCTAssertEqual(labeledChart.points, baselineChart.points)
        XCTAssertEqual(labeledChart.signals.map(\.index), [4])
        XCTAssertEqual(labeled.worksheet.columns, baseline.worksheet.columns)

        let outside = try SessionCommands.execute(base + "INLABELS;\nOUTLABELS;\n" + storage, workbook: workbook, sheetID: sheet.id)
        XCTAssertNil(outside.issue)
        XCTAssertEqual(outside.reports.first?.controlCharts, [baselineChart])

        let project = SigmaProject(workbook: labeled.workbook, runs: labeled.reports)
        XCTAssertEqual(try SigmaProject.decode(project.encode()).runs.first?.controlCharts, [labeledChart])
        let restored = try roundTripMPX(project)
        XCTAssertEqual(restored.runs.first?.controlCharts, [labeledChart])
        XCTAssertEqual(try roundTripMPX(restored).runs.first?.controlCharts, [labeledChart])

        let source = sheet.columns[0]
        let stage = sheet.columns[1]
        let fit = try ControlCharts.fitRareEventStages(source.numbers, stage: stage, chronological: false) { points, index in
            try ControlCharts.eventTime(points, input: .days, distribution: .exponential,
                                        scale: index == 0 ? 4 : 8, options: ControlChartOptions(tests: [1])).stageStatistics
        }
        let formReport = fit.report(in: sheet, source: source, title: "Контрольная карта T", stage: stage,
                                    sourceIDs: [source.id, stage.id], labelsInside: true)
        XCTAssertEqual(formReport.controlCharts, [labeledChart])
        XCTAssertEqual(try roundTripMPX(SigmaProject(workbook: workbook, runs: [formReport])).runs.first?.controlCharts,
                       [labeledChart])

        let invalid = try SessionCommands.execute(base + "INLABELS 3;\n" + storage, workbook: workbook, sheetID: sheet.id)
        XCTAssertNotNil(invalid.issue)
        XCTAssertEqual(invalid.worksheet.columns, sheet.columns)
    }

    func testTDisplayKeepsFullCalculationAndStoresOriginalObservationRange() throws {
        let sheet = Worksheet(id: 1, name: "Events", rowCount: 8, columns: [
            Column(id: "C1", name: "Intervals", kind: .numeric, values: [1.0, 2, 3, 80, 1, 2, 3, 4].map(Cell.number)),
            Column(id: "C2", name: "Phase", kind: .numeric, values: [1.0, 1, 1, 1, 2, 2, 2, 2].map(Cell.number))
        ])
        let workbook = Workbook(name: sheet.name, sheets: [sheet])
        let base = "TCHART C1;\nHPROCESS C2;\nWSHAPE 1;\nWSCALE 4 8;\nINLABELS;\nTEST 1;\n"
        let storage = "CONLIMITS C3 C4;\nCENLINE C5;\nTRESULTS C6."
        let baseline = try SessionCommands.execute(base + storage, workbook: workbook, sheetID: sheet.id)
        let displayed = try SessionCommands.execute(base + "DISPLAY 3;\n" + storage, workbook: workbook, sheetID: sheet.id)
        XCTAssertNil(displayed.issue)
        let chart = try XCTUnwrap(displayed.reports.first?.controlCharts?.first)
        XCTAssertEqual(chart.points, baseline.reports.first?.controlCharts?.first?.points)
        XCTAssertEqual(chart.visiblePoints.map(\.index), [6, 7, 8])
        XCTAssertEqual(chart.signals.map(\.index), [4])
        XCTAssertEqual(displayed.worksheet.columns, baseline.worksheet.columns)

        let allVisible = try SessionCommands.execute(base + "DISPLAY 100;\n" + storage, workbook: workbook, sheetID: sheet.id)
        XCTAssertNil(allVisible.issue)
        XCTAssertEqual(allVisible.reports.first?.controlCharts?.first?.visiblePoints.map(\.index), Array(1...8))

        let project = SigmaProject(workbook: displayed.workbook, runs: displayed.reports)
        XCTAssertEqual(try SigmaProject.decode(project.encode()).runs.first?.controlCharts, [chart])
        let exported = try roundTripMPX(project)
        XCTAssertEqual(exported.runs.first?.controlCharts, [chart])
        XCTAssertEqual(try roundTripMPX(exported).runs.first?.controlCharts, [chart])

        for invalid in ["DISPLAY", "DISPLAY 0", "DISPLAY -1", "DISPLAY 2.5", "DISPLAY 1 2"] {
            let result = try SessionCommands.execute(base + invalid + ";\n" + storage, workbook: workbook, sheetID: sheet.id)
            XCTAssertNotNil(result.issue, invalid)
            XCTAssertEqual(result.worksheet.columns, sheet.columns)
        }
    }

    func testTSplitPreservesFullCalculationAndProjectRoundTrips() throws {
        let sheet = Worksheet(id: 1, name: "Events", rowCount: 8, columns: [
            Column(id: "C1", name: "Intervals", kind: .numeric, values: [1.0, 2, 3, 80, 1, 2, 3, 4].map(Cell.number)),
            Column(id: "C2", name: "Phase", kind: .numeric, values: [1.0, 1, 1, 1, 2, 2, 2, 2].map(Cell.number))
        ])
        let workbook = Workbook(name: sheet.name, sheets: [sheet])
        let base = "TCHART C1;\nHPROCESS C2;\nWSHAPE 1;\nWSCALE 4 8;\nTEST 1;\n"
        let storage = "CONLIMITS C3 C4;\nTRESULTS C5."
        let baseline = try SessionCommands.execute(base + storage, workbook: workbook, sheetID: sheet.id)
        let full = try XCTUnwrap(baseline.reports.first?.controlCharts?.first)

        let cases: [(String, [Range<Int>])] = [
            ("SPLIT", [0..<4, 4..<8]),
            ("SPLIT 3", [0..<3, 3..<6, 6..<8]),
            ("DISPLAY 5;\nSPLIT 3", [3..<6, 6..<8]),
            ("SPLIT 100", [0..<8]),
        ]
        for (option, ranges) in cases {
            let result = try SessionCommands.execute(base + option + ";\n" + storage, workbook: workbook, sheetID: sheet.id)
            XCTAssertNil(result.issue, option)
            let chart = try XCTUnwrap(result.reports.first?.controlCharts?.first)
            XCTAssertEqual(chart.visibleSegments, ranges)
            XCTAssertEqual(ranges.flatMap { chart.points[$0].map(\.index) }, chart.visiblePoints.map(\.index))
            if option == "SPLIT 3" {
                XCTAssertNotEqual(chart.points[3].limits, chart.points[4].limits)
                XCTAssertEqual(chart.points[4].limits, chart.points[5].limits)
            }
            XCTAssertEqual(chart.points, full.points)
            XCTAssertEqual(chart.signals.map(\.index), [4])
            XCTAssertEqual(result.worksheet.columns, baseline.worksheet.columns)
            let project = SigmaProject(workbook: result.workbook, runs: result.reports)
            XCTAssertEqual(try SigmaProject.decode(project.encode()).runs.first?.controlCharts, [chart])
            let mpx = try roundTripMPX(project)
            XCTAssertEqual(mpx.runs.first?.controlCharts, [chart])
            XCTAssertEqual(try roundTripMPX(mpx).runs.first?.controlCharts, [chart])
        }
        for option in ["SPLIT 0", "SPLIT 2.5", "SPLIT -1", "SPLIT 1 2"] {
            let result = try SessionCommands.execute(base + option + ";\n" + storage, workbook: workbook, sheetID: sheet.id)
            XCTAssertNotNil(result.issue, option)
            XCTAssertEqual(result.worksheet.columns, sheet.columns)
        }
    }

    func testTNoSessionSuppressesOnlyTextTestResults() throws {
        let sheet = Worksheet(id: 1, name: "Events", rowCount: 8, columns: [
            Column(id: "C1", name: "Intervals", kind: .numeric, values: [1.0, 2, 3, 80, 1, 2, 3, 4].map(Cell.number)),
            Column(id: "C2", name: "Phase", kind: .numeric, values: [1.0, 1, 1, 1, 2, 2, 2, 2].map(Cell.number))
        ])
        let workbook = Workbook(name: sheet.name, sheets: [sheet])
        let base = "TCHART C1;\nHPROCESS C2;\nWSHAPE 1;\nWSCALE 4 8;\nTEST 1;\nDISPLAY 3;\n"
        let output = "TRESULTS C3."
        let title = "Результаты тестов карты T"
        let normal = try SessionCommands.execute(base + output, workbook: workbook, sheetID: sheet.id)
        let suppressed = try SessionCommands.execute(base + "NSESSION;\n" + output, workbook: workbook, sheetID: sheet.id)
        XCTAssertNil(normal.issue)
        XCTAssertNil(suppressed.issue)
        let report = try XCTUnwrap(normal.reports.first)
        let hiddenReport = try XCTUnwrap(suppressed.reports.first)
        let table = try XCTUnwrap(report.minitabTables?.first { $0.title == title })
        XCTAssertEqual(table.rows, [[.number(1), .text("4")]])
        XCTAssertFalse(hiddenReport.minitabTables?.contains { $0.title == title } ?? false)
        XCTAssertEqual(report.minitabTables?.filter { $0.title != title }, hiddenReport.minitabTables)
        XCTAssertEqual(normal.worksheet.columns, suppressed.worksheet.columns)
        XCTAssertEqual(report.controlCharts, hiddenReport.controlCharts)
        XCTAssertEqual(hiddenReport.controlCharts?.first?.signals.map(\.index), [4])
        XCTAssertEqual(hiddenReport.controlCharts?.first?.visiblePoints.map(\.index), [6, 7, 8])

        let enabled = try SessionCommands.execute(base + "NSESSION;\nSESSION;\n" + output,
                                                  workbook: workbook, sheetID: sheet.id)
        XCTAssertNil(enabled.issue)
        XCTAssertEqual(enabled.reports.first?.minitabTables, report.minitabTables)
        let disabled = try SessionCommands.execute(base + "SESSION;\nNSESSION;\n" + output,
                                                   workbook: workbook, sheetID: sheet.id)
        XCTAssertNil(disabled.issue)
        XCTAssertEqual(disabled.reports.first?.minitabTables, hiddenReport.minitabTables)

        for (session, expected) in [(normal, true), (suppressed, false)] {
            let project = SigmaProject(workbook: session.workbook, runs: session.reports)
            let native = try SigmaProject.decode(project.encode())
            let exported = try roundTripMPX(project)
            let repeated = try roundTripMPX(exported)
            for restored in [native, exported, repeated] {
                XCTAssertEqual(restored.runs.first?.minitabTables?.contains { $0.title == title } ?? false, expected)
                XCTAssertEqual(restored.runs.first?.controlCharts?.first?.signals.map(\.index), [4])
            }
        }

        let invalid = try SessionCommands.execute(base + "NSESSION 1;\n" + output, workbook: workbook, sheetID: sheet.id)
        XCTAssertNotNil(invalid.issue)
        XCTAssertEqual(invalid.worksheet.columns, sheet.columns)
    }

    func testGStoresPointsCenterAndNumberedTestsBeforeBenneyan() throws {
        let source = try column("PostSurgicalInfections")
        let sheet = Worksheet(id: 1, name: "Events", rowCount: source.values.count, columns: [source])
        let book = Workbook(name: sheet.name, sheets: [sheet])
        let result = try SessionCommands.execute("""
            GCHART C1;
              PPOINTS C2;
              CENLINE C3;
              TRESULTS C4-C6.
            """, workbook: book, sheetID: sheet.id)
        XCTAssertNil(result.issue)
        let chart = try XCTUnwrap(result.reports.first?.controlCharts?.first)
        let written = Array(result.worksheet.columns.dropFirst())
        guard written.count == 5 else { return XCTFail("Expected five storage columns") }
        XCTAssertEqual(written[0].numbers, chart.points.map(\.value))
        XCTAssertEqual(written[1].numbers, chart.points.map { $0.limits?.center })
        for (offset, rule) in [1, 2].enumerated() {
            XCTAssertEqual(written[offset + 2].numbers, chart.points.map { $0.value == nil ? nil : ($0.tests.contains(rule) ? 1 : 0) })
        }
        XCTAssertEqual(written[4].values.first, .missing)
        XCTAssertEqual(written[4].values.indices.filter { written[4].values[$0] == .number(1) }, [29, 30])

        let invalid = try SessionCommands.execute("GCHART C1;\nPPOINTS C2;\nTRESULTS C3-C4.",
                                                   workbook: book, sheetID: sheet.id)
        XCTAssertNotNil(invalid.issue)
        XCTAssertEqual(invalid.worksheet.columns, sheet.columns)
        XCTAssertTrue(invalid.reports.isEmpty)
    }

    func testRareEventStoresLimitsInPairsAndLeavesMissingPointsBlank() throws {
        let source = try column("NeedleSticks")
        let sheet = Worksheet(id: 1, name: "Events", rowCount: source.values.count, columns: [source])
        let book = Workbook(name: sheet.name, sheets: [sheet])
        let command = "TCHART \(source.id);\nCONLIMITS C2-C3."
        let result = try SessionCommands.execute(command, workbook: book, sheetID: sheet.id)
        XCTAssertNil(result.issue)
        let chart = try XCTUnwrap(result.reports.first?.controlCharts?.first)
        let lower = try XCTUnwrap(result.worksheet.columns.first { $0.id == "C2" })
        let upper = try XCTUnwrap(result.worksheet.columns.first { $0.id == "C3" })
        XCTAssertNil(lower.numbers[0])
        XCTAssertNil(upper.numbers[0])
        XCTAssertEqual(lower.numbers, chart.points.map { $0.value == nil ? nil : $0.limits?.lower })
        XCTAssertEqual(upper.numbers, chart.points.map { $0.value == nil ? nil : $0.limits?.upper })
        XCTAssertEqual(try XCTUnwrap(upper.numbers[1]), 23.99, accuracy: 0.005)
        let restored = try roundTripMPX(SigmaProject(workbook: result.workbook, runs: result.reports))
        XCTAssertEqual(restored.workbook.sheets.first?.columns.map(\.values), result.worksheet.columns.map(\.values))
    }

    func testRareEventStoresLimitPairPerSourceAndRejectsConflicts() throws {
        let sheet = Worksheet(id: 1, name: "Events", rowCount: 4, columns: [
            Column(id: "C1", name: "Line A", kind: .numeric, values: [2.0, 4, 6, 8].map(Cell.number)),
            Column(id: "C2", name: "Line B", kind: .numeric, values: [1.0, 2, 3, 4].map(Cell.number))
        ])
        let book = Workbook(name: sheet.name, sheets: [sheet])
        let result = try SessionCommands.execute("GCHART C1-C2;\nCONL C3-C6.", workbook: book, sheetID: sheet.id)
        XCTAssertNil(result.issue)
        let charts = result.reports.compactMap { $0.controlCharts?.first }
        XCTAssertEqual(charts.count, 2)
        let bounds = Array(result.worksheet.columns.dropFirst(2))
        guard bounds.count == 4 else { return XCTFail("Expected a lower and upper limit column for each source") }
        for (index, chart) in charts.enumerated() {
            XCTAssertEqual(bounds[index * 2].numbers, chart.points.map { $0.limits?.lower })
            XCTAssertEqual(bounds[index * 2 + 1].numbers, chart.points.map { $0.limits?.upper })
        }
        XCTAssertNotEqual(bounds[1].values, bounds[3].values)

        for destinations in ["C3-C5", "C3 C4 C4 C5"] {
            let invalid = try SessionCommands.execute("GCHART C1-C2;\nCONLIMITS \(destinations).", workbook: book, sheetID: sheet.id)
            XCTAssertNotNil(invalid.issue)
            XCTAssertEqual(invalid.worksheet.columns, sheet.columns)
            XCTAssertTrue(invalid.reports.isEmpty)
        }
    }

    func testRareEventStorageRejectsConflictsAndStoresGProbability() throws {
        let source = try column("PostSurgicalInfections")
        let sheet = Worksheet(id: 1, name: "Events", rowCount: source.values.count, columns: [source])
        let workbook = Workbook(name: sheet.name, sheets: [sheet])
        let stored = try SessionCommands.execute("GCHART \(source.id);\nLOCATION C2.", workbook: workbook, sheetID: sheet.id)
        XCTAssertNil(stored.issue)
        let probability = try XCTUnwrap(stored.worksheet.columns.last)
        XCTAssertEqual(probability.id, "C2")
        XCTAssertEqual(probability.dataRowCount, 1)
        XCTAssertEqual(try XCTUnwrap(probability.values.first?.number), 0.09943181818181818, accuracy: 1e-12)
        for storage in ["SSHAPE C2;\nSSCALE C2.", "TEST 0;\nTRESULTS C2.", "SSHAPE C2-C3."] {
            let invalid = try SessionCommands.execute("TCHART \(source.id);\n" + storage, workbook: workbook, sheetID: sheet.id)
            XCTAssertNotNil(invalid.issue)
            XCTAssertEqual(invalid.worksheet.columns, sheet.columns)
            XCTAssertTrue(invalid.reports.isEmpty)
        }
    }

    func testRareEventFormStageFitMatchesSessionAndRejectsReversedDates() throws {
        let values = [2.875, 3.125, 4.75, 6.75, 7.125, 8.25]
        let dates = Column(id: "C1", name: "Dates", kind: .dateSerial, values: values.map(Cell.number), dateDisplay: .dateTime)
        let stage = Column(id: "C2", name: "Stage", kind: .text,
                           values: ["Before", "Before", "Before", "After", "After", "Before"].map(Cell.text))
        let sheet = Worksheet(id: 1, name: "Events", rowCount: values.count, columns: [dates, stage])
        let command = """
            TCHART C1;
              HPROCESS C2;
                VALUES "After";
              WSHAPE 1;
              WSCALE 1.
            """
        let session = try SessionCommands.execute(command, workbook: Workbook(name: sheet.name, sheets: [sheet]), sheetID: sheet.id)
        XCTAssertNil(session.issue)
        let expected = try XCTUnwrap(session.reports.first)
        let form = try ControlCharts.fitRareEventStages(dates.numbers, stage: stage, starts: [.text("After")],
                                                       chronological: true) { values, _ in
            let fit = try ControlCharts.eventTime(values, input: .dates, distribution: .exponential, scale: 1)
            return fit.stageStatistics
        }
        XCTAssertEqual(form.charts, expected.controlCharts)
        XCTAssertEqual(form.stageTable, expected.minitabTables?.first)
        XCTAssertEqual(form.charts.first?.points.map(\.value), [nil, 0.25, 1.625, nil, 0.375, 1.125])
        let reversed = [2.875, 3.125, 4.75, 2.75, 7.125, 8.25].map(Optional.some)
        XCTAssertThrowsError(try ControlCharts.fitRareEventStages(reversed, stage: stage, starts: [.text("After")],
                                                                  chronological: true) { values, _ in
            let fit = try ControlCharts.eventTime(values, input: .dates, distribution: .exponential, scale: 1)
            return fit.stageStatistics
        }) { error in
            XCTAssertTrue(error.localizedDescription.contains("хронологическом порядке"))
        }
    }

    func testRareEventDatesUseElapsedIntervalsAndRestartAtEachStage() throws {
        let dates = [2.875, 3.125, 4.75, 6.75, 7.125, 8.25]
        let sheet = Worksheet(id: 1, name: "Events", rowCount: dates.count, columns: [
            Column(id: "C1", name: "Dates", kind: .dateSerial, values: dates.map(Cell.number), dateDisplay: .dateTime),
            Column(id: "C2", name: "Stage", kind: .text,
                   values: ["Before", "Before", "Before", "After", "After", "After"].map(Cell.text))
        ])
        let book = Workbook(name: sheet.name, sheets: [sheet])
        let cases: [(String, [Double?])] = [
            ("GCHART C1;\nHPROCESS C2;\nP 0.1.", [nil, 0, 1, nil, 0, 1]),
            ("TCHART C1;\nHPROCESS C2;\nWSHAPE 1;\nWSCALE 1.", [nil, 0.25, 1.625, nil, 0.375, 1.125])
        ]
        for (command, expected) in cases {
            let result = try SessionCommands.execute(command, workbook: book, sheetID: sheet.id)
            XCTAssertNil(result.issue)
            let chart = try XCTUnwrap(result.reports.first?.controlCharts?.first)
            XCTAssertEqual(chart.points.map(\.value), expected)
        }
    }

    func testSessionCommandsReproducePublishedCalendarCharts() throws {
        for (name, command, center, upper, signals) in [
            ("PostSurgicalInfections", "GCHART", 5.63, 62.10, [30, 31]),
            ("NeedleSticks", "TCHART", 3.37, 23.99, [39])
        ] {
            let source = try column(name)
            let sheet = Worksheet(id: 1, name: name, rowCount: source.values.count, columns: [source])
            let script = "\(command) \(source.id)."
            let result = try SessionCommands.execute(script, workbook: Workbook(name: name, sheets: [sheet]), sheetID: sheet.id)
            XCTAssertNil(result.issue)
            let report = try XCTUnwrap(result.reports.first)
            let chart = try XCTUnwrap(report.controlCharts?.first)
            let limits = try XCTUnwrap(chart.points.dropFirst().first?.limits)
            XCTAssertNil(chart.points.first?.value)
            XCTAssertEqual(limits.center, center, accuracy: 0.005)
            XCTAssertEqual(limits.upper, upper, accuracy: 0.005)
            XCTAssertEqual(chart.signals.map(\.index), signals)
            XCTAssertEqual(report.minitabSourceColumns, [source.id])
            XCTAssertEqual(result.history.map(\.text), [script])
            var project = SigmaProject(workbook: result.workbook, runs: result.reports)
            project.sessionHistory = result.history
            XCTAssertEqual(try SigmaProject.decode(project.encode()).runs.first?.controlCharts, [chart])
            let restored = try roundTripMPX(project)
            XCTAssertEqual(restored.runs.first?.controlCharts, [chart])
            XCTAssertEqual(restored.runs.first?.minitabSourceColumns, [source.id])
            XCTAssertEqual(restored.runs.first?.inputs, [source.name])
            XCTAssertEqual(restored.workbook.minitabHistory, [script])
            XCTAssertEqual(try roundTripMPX(restored).runs.first?.controlCharts, [chart])
        }
    }

    func testSessionRareEventParametersAndMultipleNumericColumns() throws {
        let values: [Cell] = [.number(1), .number(2), .number(3), .number(6)]
        let sheet = Worksheet(id: 1, name: "Intervals", rowCount: values.count, columns: [
            Column(id: "C1", name: "Before", kind: .numeric, values: values),
            Column(id: "C2", name: "After", kind: .numeric, values: values)
        ])
        let workbook = Workbook(name: sheet.name, sheets: [sheet])
        let time = try SessionCommands.execute("""
            TCHART C1-C2;
              UNITS "Hours";
              WSHAPE 1;
              WSCALE 3;
              TEST 0.
            """, workbook: workbook, sheetID: sheet.id)
        XCTAssertNil(time.issue)
        XCTAssertEqual(time.reports.map(\.inputs), [["Before"], ["After"]])
        for report in time.reports {
            let chart = try XCTUnwrap(report.controlCharts?.first)
            XCTAssertEqual(chart.unit, .hours)
            XCTAssertEqual(chart.points.map(\.value), [1, 2, 3, 6])
            XCTAssertEqual(try XCTUnwrap(chart.points.first?.limits?.center), 3 * log(2), accuracy: 1e-12)
            XCTAssertTrue(chart.signals.isEmpty)
        }
        let timeProject = SigmaProject(workbook: time.workbook, runs: time.reports)
        XCTAssertEqual(try roundTripMPX(timeProject).runs.map(\.controlCharts), time.reports.map(\.controlCharts))
        let geometric = try SessionCommands.execute("GCHART C1;\nP 0.1;\nBENNEYAN 0;\nTEST 0.",
                                                    workbook: workbook, sheetID: sheet.id)
        XCTAssertNil(geometric.issue)
        XCTAssertEqual(geometric.reports.first?.controlCharts?.first?.points.map(\.value), [1, 2, 3, 6])
        XCTAssertEqual(geometric.reports.first?.controlCharts?.first?.unit, .opportunities)
        let bad = try SessionCommands.execute("TCHART C1;\nUNITS \"Minutes\".", workbook: workbook, sheetID: sheet.id)
        XCTAssertTrue(bad.issue?.contains("Строка 2") == true)
        XCTAssertTrue(bad.reports.isEmpty)
    }

    func testMPXRestoresRareEventFormReportWithoutCommandHistory() throws {
        let values: [Double?] = [1, 1, 1, 4, nil, 12]
        let input = Column(id: "C1", name: "Opportunities", kind: .numeric, values: values.map { $0.map(Cell.number) ?? .missing })
        let sheet = Worksheet(id: 1, name: "Events", rowCount: values.count, columns: [input])
        let chart = try ControlCharts.geometric(values, input: .until, probability: 0.1).series
        let run = AnalysisRun(title: "G", worksheet: sheet.name, worksheetID: sheet.id, inputs: [input.name],
                              metrics: [.init("Вероятность события", 0.1)], controlCharts: [chart])
        let restored = try roundTripMPX(SigmaProject(workbook: Workbook(name: "Events", sheets: [sheet]), runs: [run]))
        XCTAssertEqual(restored.runs.first?.controlCharts, [chart])
        XCTAssertEqual(restored.runs.first?.inputs, [input.name])
        XCTAssertEqual(restored.runs.first?.minitabSourceColumns, [input.id])

        let table = try XCTUnwrap(restored.runs.first?.minitabTables?.first(where: ControlChartTables.isRareEventPointTable))
        var badRows = table.rows
        let unitColumn = try XCTUnwrap(table.headers.firstIndex(of: "Единица"))
        badRows[0][unitColumn] = .text("hours")
        let invalid = MinitabProjectTable(section: table.section, title: table.title, headers: table.headers, rows: badRows)
        XCTAssertNil(ControlChartTables.restore(tables: [invalid], lines: []))
    }

    private func roundTripMPX(_ project: SigmaProject) throws -> SigmaProject {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension("mpx")
        defer { try? FileManager.default.removeItem(at: file) }
        try MinitabProjectWriting.encode(project).write(to: file)
        return try WorkbookReading.openProject(file)
    }

    func testEstimatedGeometricProbabilityKeepsHalfAndExactMedian() throws {
        for count in [11, 12, 31, 94, 255] {
            let data = Array(repeating: Double?.some(0), count: count - 1) + [Double(count - 2)]
            let fit = try ControlCharts.geometric(data, input: .between, benneyan: false, options: .init(tests: [2]))
            XCTAssertEqual(fit.probability, 0.5)
            XCTAssertEqual(fit.series.points.first?.limits?.center, 0)
            XCTAssertTrue(fit.series.signals.isEmpty)
        }
    }

    func testGeometricKnotNearLargestConsecutiveInteger() throws {
        let data = [9007199254740985.0, 9007199254740986.0, 9007199254740987.0, 9007199254740988.0]
        for (rate, indices) in [(1.4997003247565415e-19, [1, 2]), (1.4997003247565417e-19, [1]),
                                (1.499700324756542e-19, [])] {
            let fit = try ControlCharts.geometric(data.map(Optional.some), input: .between, probability: rate)
            XCTAssertEqual(fit.series.signals.map(\.index), indices)
        }
    }

    func testGeometricTailSmallerThanNormalDouble() throws {
        // Independent Mills ratio by continued fraction at 38.4 sigma.
        let options = ControlChartOptions(limitWidth: 38.4)
        let rare = try ControlCharts.geometric([741475, 741476], input: .between, probability: 0.001, options: options)
        XCTAssertEqual(try XCTUnwrap(rare.series.points[0].limits?.upper), 741475.6874346726, accuracy: 1e-8)
        XCTAssertEqual(rare.series.signals.map(\.index), [2])
        let frequent = try ControlCharts.geometric([1], input: .between, probability: 0.999, options: options)
        XCTAssertEqual(frequent.benneyanLength, 741477)
    }

    func testOpportunityUntilUsesOriginalCountForComparisons() throws {
        for (x, p, expected) in [(9007199254740996.0, 1.49970032475654e-19, 1),
                                 (9007199254740994.0, 1.4997003247565405e-19, 0)] {
            let chart = try ControlCharts.geometric([x], input: .until, probability: p)
            XCTAssertEqual(chart.series.signals.count, expected)
        }
        let counts = (0..<6).map { Optional(0x1p53 + 2.0 * Double($0)) }
        let trend = try ControlCharts.geometric(counts, input: .until, probability: 0.1, options: .init(tests: [3]))
        XCTAssertEqual(trend.series.signals.map(\.index), [6])
    }

    func testGeometricLengthBeforeRoundingAndUnderflowedTail() throws {
        let almostOne = try ControlCharts.geometric([0], input: .between, probability: 0.9999999999999992)
        XCTAssertEqual(almostOne.benneyanLength, 8502443813988645)
        let high = try ControlCharts.geometric([1], input: .between, probability: 0.001,
                                               options: .init(limitWidth: 39))
        XCTAssertEqual(try XCTUnwrap(high.series.points.first?.limits?.upper), 764699.5513210162, accuracy: 1e-8)
        XCTAssertEqual(high.benneyanLength, 111)
    }

    func testGeometricSignalsRespectDiscreteKnotsAndBenneyanRuns() throws {
        // At this binary64 probability p > Phi(-3), but p^2 < Phi(-3).
        let col = Column(id: "C1", name: "Counts", kind: .numeric,
                         values: [.number(0), .number(0), .missing, .number(0), .number(0), .number(0)])
        let sheet = Worksheet(id: 1, name: "Events", rowCount: col.values.count, columns: [col])
        let result = try SessionCommands.execute("""
            GCHART C1;
              P 0.0013498980316300946;
              TEST 1;
              TRESULTS C2-C3.
            """, workbook: Workbook(name: sheet.name, sheets: [sheet]), sheetID: 1)
        XCTAssertNil(result.issue)
        let chart = try XCTUnwrap(result.reports.first?.controlCharts?.first)
        XCTAssertEqual(chart.points.first?.limits?.lower, 0)
        XCTAssertEqual(chart.signals.map(\.index), [2, 5, 6])
        XCTAssertTrue(chart.points.allSatisfy { $0.tests.isEmpty })
        XCTAssertEqual(result.worksheet.columns.last?.numbers, [0, 1, nil, 0, 1, 1])
        let project = SigmaProject(workbook: result.workbook, runs: result.reports)
        XCTAssertEqual(try SigmaProject.decode(project.encode()).runs.first?.controlCharts?.first, chart)
        XCTAssertEqual(try roundTripMPX(project).runs.first?.controlCharts?.first, chart)

        // The unrounded upper limits lie just below 3 and just above 9.
        for (rate, x, outside) in [(0.8083206883834674, 3.0, true), (0.4835478420719362, 9.0, false)] {
            let g = try ControlCharts.geometric([x], input: .between, probability: rate)
            XCTAssertEqual(g.series.signals.count, outside ? 1 : 0)
        }
    }

    func testGChartPublishedDateExample() throws {
        let column = try column("PostSurgicalInfections")
        XCTAssertEqual(column.kind, .dateSerial)
        let result = try ControlCharts.geometric(column.numbers, input: .dates)
        XCTAssertEqual(result.probability, 0.09943181818181818, accuracy: 1e-12)
        XCTAssertEqual(result.intervals, 36)
        XCTAssertEqual(result.benneyanLength, 3)
        XCTAssertNil(result.series.points[0].value)
        XCTAssertEqual(result.series.points[1].value, 14)
        XCTAssertEqual(result.series.signals.map(\.index), [30, 31])
        XCTAssertTrue(result.series.signals.allSatisfy { $0.benneyan == true && $0.tests.isEmpty })
        let limits = try XCTUnwrap(result.series.points[1].limits)
        XCTAssertEqual(limits.lower, 0)
        XCTAssertEqual(limits.center, 5.630760951508996, accuracy: 1e-10)
        XCTAssertEqual(limits.upper, 62.09781882524749, accuracy: 1e-9)
    }

    func testTChartPublishedDateTimeExample() throws {
        let column = try column("NeedleSticks")
        XCTAssertEqual(column.kind, .dateSerial)
        let result = try ControlCharts.eventTime(column.numbers, input: .dates)
        XCTAssertEqual(result.shape, 1.149459246432642, accuracy: 1e-10)
        XCTAssertEqual(result.scale, 4.641352117450831, accuracy: 1e-10)
        XCTAssertNil(result.series.points[0].value)
        XCTAssertEqual(result.series.signals.map(\.index), [39])
        XCTAssertEqual(result.series.signals.map(\.tests), [[2]])
        let limits = try XCTUnwrap(result.series.points[1].limits)
        XCTAssertEqual(limits.center, 3.37, accuracy: 0.005)
        XCTAssertEqual(limits.upper, 23.99, accuracy: 0.005)
        XCTAssertEqual(limits.lower, 0.014802507, accuracy: 1e-8)

        let sheet = Worksheet(id: 1, name: "NeedleSticks", rowCount: column.values.count, columns: [column])
        let workbook = Workbook(name: sheet.name, sheets: [sheet])
        let fit = try ControlCharts.fitRareEventStages(column.numbers, stage: nil, chronological: true) { values, _ in
            try ControlCharts.eventTime(values, input: .dates).stageStatistics
        }
        let report = fit.report(in: sheet, source: column, title: "T", stage: nil, sourceIDs: [column.id])
        let hidden = fit.report(in: sheet, source: column, title: "T", stage: nil, sourceIDs: [column.id], showTestResults: false)
        XCTAssertEqual(report.minitabTables?.first?.rows, [[.number(2), .text("39")]])
        XCTAssertNil(hidden.minitabTables)
        XCTAssertEqual(report.controlCharts, hidden.controlCharts)
        let restored = try roundTripMPX(SigmaProject(workbook: workbook, runs: [report]))
        let tables = try XCTUnwrap(restored.runs.first?.minitabTables)
        XCTAssertEqual(tables.first { $0.title == "Результаты тестов карты T" }?.rows, [[.number(2), .text("39")]])
        XCTAssertEqual(tables.first { $0.headers == ["Показатель", "Значение"] }?.rows,
                       report.metrics.map { [.text($0.name), .number($0.value)] })
    }

    func testTChartSignalsAtBothLimitsAfterChangingTimeUnits() throws {
        // Weibull shape 1/2, scale 1.5 days. Bounds from the normal tail at 3,
        // with observations eight binary64 steps on either side of each limit.
        let days = [2.7370313412945213e-6, 2.737031341294528e-6, 65.49306872765305, 65.49306872765328]
        for (unit, multiplier) in [("Days", 1.0), ("Hours", 24.0)] {
            let column = Column(id: "C1", name: "Time", kind: .numeric, values: days.map { .number($0 * multiplier) })
            let sheet = Worksheet(id: 1, name: "Intervals", rowCount: days.count, columns: [column])
            let result = try SessionCommands.execute("""
                TCHART C1;
                  UNITS "\(unit)";
                  WSHAPE 0.5;
                  WSCALE \(1.5 * multiplier);
                  TEST 1.
                """, workbook: Workbook(name: sheet.name, sheets: [sheet]), sheetID: 1)
            XCTAssertNil(result.issue)
            let project = SigmaProject(workbook: result.workbook, runs: result.reports)
            let series = try XCTUnwrap(result.reports.first?.controlCharts?.first)
            XCTAssertEqual(series.signals.map(\.index), [1, 4], unit)
            XCTAssertEqual(try SigmaProject.decode(project.encode()).runs.first?.controlCharts?.first, series)
            XCTAssertEqual(try roundTripMPX(project).runs.first?.controlCharts?.first, series)
        }
    }

    func testTimeRulesKeepUnroundedSideWhenReadingEqualsDisplayedLimit() throws {
        // Nearest binary64 at z = -3...3 for Weibull shape 1/2, scale 1.5.
        let edges = [2.7370313412945247e-6, 0.0007943909936746421, 0.044765802250324435,
                     0.7206795208773021, 5.084041046088922, 21.46872555392574, 65.49306872765317]
        for (rule, index, outside) in [(1, 0, true), (1, 6, true), (2, 3, true), (5, 1, true),
                                       (5, 5, false), (6, 2, false), (6, 4, true), (7, 2, true), (8, 4, true)] {
            let n = ControlCharts.defaultTestLengths[rule - 1]
            let series = try ControlCharts.eventTime(Array(repeating: edges[index], count: n), input: .days,
                shape: 0.5, scale: 1.5, options: .init(tests: [rule]), display: .init(percentiles: [50])).series
            XCTAssertEqual(series.signals.count, outside ? 1 : 0, "rule \(rule), z=\(index - 3)")
            XCTAssertEqual(series.points.first?.limits?.lower, edges[0])
            XCTAssertEqual(series.points.first?.limits?.center, edges[3])
            XCTAssertEqual(series.points.first?.limits?.upper, edges[6])
            XCTAssertNil(series.rareEventDisplayLines)
        }
    }

    func testEstimatedTimeScalePreservesSignalsAndStoredRowsAcrossUnits() throws {
        // For fixed k, compare x^k to the hazard times the mean of x^k.
        // The first three readings round to their respective control limits.
        for (k, n, x, outside) in [(1.0, 16, 10.552917819500982, true),
                                   (0.75, 8, 106.79901539809305, true),
                                   (1.5, 8, 0.011180222090701195, true),
                                   (2.0, 8, 0.034382529401730345, false)] {
            for unit in [0x1p-510, 1.0, 0x1p510] {
                let values = [Cell.number(x * unit)] + Array(repeating: Cell.number(unit), count: n - 1)
                let time = Column(id: "C1", name: "Time", kind: .numeric, values: values)
                let book = Workbook(name: "T", sheets: [Worksheet(id: 1, name: "W", rowCount: n, columns: [time])])
                let output = try SessionCommands.execute("""
                    TCHART C1;
                      WSHAPE \(k);
                      TEST 1;
                      TRESULTS C2;
                      CONLIMITS C3 C4.
                    """, workbook: book, sheetID: 1)
                XCTAssertNil(output.issue)
                let project = SigmaProject(workbook: output.workbook, runs: output.reports)
                let saved = try SigmaProject.decode(project.encode())
                let chart = try XCTUnwrap(saved.runs.first?.controlCharts?.first)
                XCTAssertEqual(chart.signals.map(\.index), outside ? [1] : [])
                let limits = try XCTUnwrap(chart.points.first?.limits)
                let sheet = try XCTUnwrap(saved.workbook.sheets.first)
                for (id, value) in [("C2", outside ? 1.0 : 0.0), ("C3", limits.lower), ("C4", limits.upper)] {
                    XCTAssertEqual(sheet.columns.first { $0.id == id }?.values.first, .number(value))
                }
            }
        }
    }

    func testTimeLimitsWithAlmostCompleteCancellation() throws {
        // Distances to +3 and -3 are less than 2e-16 of one binary64 step.
        for (shape, scale, x, outside) in [(0.5, 1.163897515896881, 50.81814666705281, false),
                                            (1.0, 1.2560015207119863, 0.001696619369916636, true),
                                            (0.3, 1.503771523270029, 4.0972837576205243e-10, true),
                                            (0.32, 1.239774036879351, 1.3379798909332257e-9, false)] {
            let chart = try ControlCharts.eventTime([x], input: .days, shape: shape, scale: scale)
            XCTAssertEqual(chart.series.signals.count, outside ? 1 : 0)
        }
        let midpoint = try ControlCharts.eventTime([1], input: .days, shape: 0.25, scale: 0.045882527447091245)
        XCTAssertEqual(midpoint.series.points[0].limits?.upper, 87.46926862298751)
        let zero = try ControlCharts.eventTime([0], input: .days, shape: 0.005, scale: 1,
                                               options: .init(limitWidth: 2.5))
        XCTAssertEqual(zero.series.signals.count, 1)
        let fractional = try ControlCharts.eventTime([1.923848974990618], input: .days, shape: 4, scale: 1.5,
                                                     options: .init(limitWidth: 1.5))
        XCTAssertEqual(fractional.series.signals.count, 1)
    }

    func testTChartKeepsLimitsWhenOnlyTheScaledPowerIsRepresentable() throws {
        let small = try ControlCharts.eventTime([1, 2], input: .days, shape: 0.008, scale: 1e165)
        let large = try ControlCharts.eventTime([1, 2], input: .days, shape: 0.002, scale: 1e-200)
        let lower = try XCTUnwrap(small.series.points.first?.limits?.lower)
        let upper = try XCTUnwrap(large.series.points.first?.limits?.upper)
        XCTAssertEqual(lower / 2.1099976110521995e-194, 1, accuracy: 1e-12)
        XCTAssertEqual(upper / 1.0617450922497558e210, 1, accuracy: 1e-12)
    }

    func testExponentialWeibullAndProbabilityZones() throws {
        let duration = [1.0, 2, 3, 6].map(Optional.some)
        let exponent = try ControlCharts.eventTime(duration, input: .hours, distribution: .exponential)
        XCTAssertEqual(exponent.shape, 1)
        XCTAssertEqual(exponent.scale, 3)
        XCTAssertEqual(exponent.series.unit, .hours)
        let zones = try ControlCharts.eventTime([4, 0.5, 4], input: .days, distribution: .exponential,
                                                scale: 1, options: .init(tests: [5]))
        XCTAssertEqual(zones.series.signals.map(\.tests), [[5]])
        let fitted = try ControlCharts.eventTime(duration, input: .days, shape: 2)
        XCTAssertEqual(fitted.scale, sqrt(12.5), accuracy: 1e-12)
        let zeroData: [Double?] = [0, 0, 1, 1, 4, 7]
        let zeroWeibull = try ControlCharts.eventTime(zeroData, input: .days)
        XCTAssertGreaterThan(zeroWeibull.shape, 0)
        XCTAssertEqual(zeroWeibull.intervals, 6)
        XCTAssertEqual(zeroWeibull.series.signals.map(\.index), [1, 2])
        let zeroExponential = try ControlCharts.eventTime(zeroData, input: .days, distribution: .exponential)
        XCTAssertEqual(zeroExponential.shape, 1)
        XCTAssertGreaterThan(zeroExponential.scale, 0)
    }

    func testInputModesGapsAndRoundTrip() throws {
        let g = try ControlCharts.geometric([1, 1, nil, 1, 1, 1, 101], input: .until, probability: 0.1)
        XCTAssertEqual(g.series.points.map(\.value), [0, 0, nil, 0, 0, 0, 100])
        XCTAssertEqual(g.series.signals.map(\.index), [6, 7])
        XCTAssertEqual(g.series.signals.last?.tests, [1])
        XCTAssertNil(g.series.signals.last?.benneyan)
        let date = try ControlCharts.eventTime([2, 2.5, nil, 5, 5.25], input: .dates, distribution: .exponential)
        XCTAssertEqual(date.series.points.map(\.value), [nil, 0.5, nil, nil, 0.25])
        XCTAssertEqual(date.missing, 2)
        XCTAssertThrowsError(try ControlCharts.geometric([7, nil, 6], input: .dates, probability: 0.1))
        XCTAssertThrowsError(try ControlCharts.geometric([0, 2], input: .until))
        XCTAssertThrowsError(try ControlCharts.eventTime([3, -1], input: .days))
        XCTAssertThrowsError(try ControlCharts.eventTime([2, 2], input: .days))
        let run = AnalysisRun(title: "G", worksheet: "Process", inputs: ["Events"], metrics: [], controlCharts: [g.series])
        let project = SigmaProject(workbook: Workbook(name: "Process", sheets: []), runs: [run])
        XCTAssertEqual(try SigmaProject.decode(project.encode()), project)
    }

    private func column(_ name: String) throws -> Column {
        guard let folder = ProcessInfo.processInfo.environment["MINITAB_RARE_EVENT_SAMPLES"] else {
            throw XCTSkip("MINITAB_RARE_EVENT_SAMPLES is not set")
        }
        let file = URL(fileURLWithPath: folder).appendingPathComponent("\(name).MWX")
        return try XCTUnwrap(WorkbookReading.read(file).sheets.first?.columns.first)
    }
}
