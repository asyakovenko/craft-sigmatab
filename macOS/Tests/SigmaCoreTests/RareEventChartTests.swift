import XCTest
@testable import SigmaCore

final class RareEventChartTests: XCTestCase {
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
