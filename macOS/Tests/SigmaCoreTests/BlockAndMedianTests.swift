import XCTest
@testable import SigmaCore

final class BlockAndMedianTests: XCTestCase {
    func testMoodReportRetainsDiagnosticsAndWorksheetLinkInMPX() throws {
        let sheet = Worksheet(id: 1, name: "Set-up", rowCount: 6, columns: [
            Column(id: "C1", name: "Minutes", kind: .numeric, values: [2, 3, 4, 9, 8, 27].map(Cell.number)),
            Column(id: "C2", name: "Product", kind: .text, values: ["B", "A", "B", "A", "B", "A"].map(Cell.text))
        ])
        let workbook = Workbook(name: sheet.name, sheets: [sheet])
        let outcome = try SessionCommands.execute("MOOD C1 C2.", workbook: workbook, sheetID: sheet.id)
        XCTAssertNil(outcome.issue)
        let expected = try XCTUnwrap(outcome.reports.first?.moodMedian)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: url) }
        try MinitabProjectWriting.encode(SigmaProject(workbook: workbook, runs: outcome.reports)).write(to: url)
        let reopened = try WorkbookReading.openProject(url)
        let report = try XCTUnwrap(reopened.runs.first)
        XCTAssertEqual(report.moodMedian, expected)
        XCTAssertEqual(report.minitabSourceColumns, ["C1", "C2"])
        XCTAssertEqual(report.minitabCommandLines, ["MOOD C1 C2."])
        XCTAssertEqual(report.worksheetID, reopened.workbook.sheets.first?.id)
        XCTAssertEqual(report.inputs, outcome.reports.first?.inputs)
        XCTAssertEqual(report.parameters, outcome.reports.first?.parameters)
    }

    func testMultipleLognormalProbabilityPlotRetainsAllGroupsInMPX() throws {
        let sheet = Worksheet(id: 1, name: "Set-up", rowCount: 6, columns: [
            Column(id: "C1", name: "Minutes", kind: .numeric, values: [2, 3, 4, 9, 8, 27].map(Cell.number)),
            Column(id: "C2", name: "Product", kind: .text, values: ["B", "A", "B", "A", "B", "A"].map(Cell.text))
        ])
        let workbook = Workbook(name: sheet.name, sheets: [sheet])
        let outcome = try SessionCommands.execute("""
            PPLOT C1;
              LNORMAL;
              SYMBOL C2;
              FITD C2;
              CONFIDENCE 95.
            """, workbook: workbook, sheetID: sheet.id)
        XCTAssertNil(outcome.issue)
        XCTAssertEqual(outcome.reports.count, 1)
        let report = try XCTUnwrap(outcome.reports.first)
        let tables = try XCTUnwrap(report.minitabTables)
        XCTAssertEqual(tables.first?.rows.map { $0[0].text }, ["A", "B"])
        XCTAssertEqual(tables.first?.rows.map { $0[1].number }, [3, 3])
        XCTAssertEqual(try XCTUnwrap(tables.first?.rows[0][2].number), log(9), accuracy: 1e-12)
        XCTAssertEqual(try XCTUnwrap(tables.first?.rows[1][3].number), log(2), accuracy: 1e-12)
        XCTAssertEqual(tables.last?.rows.count, 6)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: url) }
        try MinitabProjectWriting.encode(SigmaProject(workbook: workbook, runs: outcome.reports)).write(to: url)
        let reopened = try WorkbookReading.openProject(url)
        XCTAssertEqual(reopened.runs.first?.minitabTables, tables)
        XCTAssertEqual(reopened.runs.first?.minitabSourceColumns, ["C1", "C2"])
        XCTAssertEqual(reopened.runs.first?.inputs, ["Minutes"])
        XCTAssertEqual(reopened.runs.first?.parameters, ["Product"])
    }

    func testProbabilityPlotReferenceLinesRetainScaleAndLabelsInMPX() throws {
        let sheet = Worksheet(id: 1, name: "Set-up", rowCount: 3, columns: [
            Column(id: "C1", name: "Minutes", kind: .numeric, values: [2, 4, 8].map(Cell.number))
        ])
        let workbook = Workbook(name: sheet.name, sheets: [sheet])
        let outcome = try SessionCommands.execute("""
            PPLOT C1;
              LNORMAL;
              PTILES 50;
              PSHOW 3.
            PPLOT C1;
              LNORMAL;
              PTILES 8;
              DVALUE;
              PSHOW 2.
            """, workbook: workbook, sheetID: sheet.id)
        XCTAssertNil(outcome.issue)
        XCTAssertEqual(outcome.reports.count, 2)
        let tables = try outcome.reports.map { report in
            try XCTUnwrap(report.minitabTables?.first { $0.section == "PPLOT · Процентили" })
        }
        let median = try XCTUnwrap(tables.first?.rows.first)
        XCTAssertEqual(try XCTUnwrap(median[1].number), 0, accuracy: 1e-12)
        XCTAssertEqual(try XCTUnwrap(median[2].number), 4, accuracy: 1e-12)
        XCTAssertEqual(median[3], .number(3))
        let fixedValue = try XCTUnwrap(tables.last?.rows.first)
        XCTAssertEqual(try XCTUnwrap(fixedValue[1].number), 1, accuracy: 1e-12)
        XCTAssertEqual(fixedValue[2], .number(8))
        XCTAssertEqual(fixedValue[3], .number(2))

        let project = SigmaProject(workbook: workbook, runs: outcome.reports)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: url) }
        try MinitabProjectWriting.encode(project).write(to: url)
        let reopened = try WorkbookReading.openProject(url)
        XCTAssertEqual(reopened.runs.map(\.minitabTables), outcome.reports.map(\.minitabTables))
        XCTAssertEqual(try SigmaProject.decode(project.encode()), project)
    }

    func testProbabilityPlotFrequenciesMatchExpandedGroupsAndRestoreSources() throws {
        func textColumn(_ groups: [String]) -> Column {
            Column(id: "C3", name: "Product", kind: .text, values: groups.map(Cell.text))
        }
        func numeric(_ id: String, _ name: String, _ values: [Double?]) -> Column {
            Column(id: id, name: name, kind: .numeric, values: values.map { $0.map(Cell.number) ?? .missing })
        }
        let counts = Worksheet(id: 1, name: "Counts", rowCount: 6, columns: [
            numeric("C1", "X", [2, 4, 999, 999, 3, 6]), numeric("C2", "Y", [10, 20, 999, 999, 30, 40]),
            textColumn(["A", "A", "A", "A", "B", "B"]),
            numeric("C4", "Count X", [-2.9, 1, 0, nil, 1, 2]), numeric("C5", "Count Y", [1, 2.8, 0, nil, 2, 1])
        ])
        let raw = Worksheet(id: 1, name: "Raw", rowCount: 6, columns: [
            numeric("C1", "X", [2, 2, 4, 3, 6, 6]), numeric("C2", "Y", [10, 20, 20, 30, 30, 40]),
            textColumn(["A", "A", "A", "B", "B", "B"])
        ])
        let base = "PPLOT C1-C2;\nLNORMAL;\nSYMBOL C3;\nFITD C3;\nOVERLAY"
        let workbook = Workbook(name: counts.name, sheets: [counts])
        let expected = try SessionCommands.execute(base + ".", workbook: Workbook(name: raw.name, sheets: [raw]), sheetID: raw.id)
        let actual = try SessionCommands.execute(base + ";\nFREQUENCY C4 C5.", workbook: workbook, sheetID: counts.id)
        XCTAssertNil(actual.issue)
        let report = try XCTUnwrap(actual.reports.first)
        let target = try XCTUnwrap(expected.reports.first?.minitabTables.flatMap(GroupedProbabilityPlot.init))
        let plot = try XCTUnwrap(report.minitabTables.flatMap(GroupedProbabilityPlot.init))
        XCTAssertEqual(plot.groups.map(\.fit), target.groups.map(\.fit))
        XCTAssertEqual(plot.groups.map(\.count), [3, 3, 3, 3])
        XCTAssertEqual(plot.groups.map(\.sourceRows), [
            [0: 1, 1: 1, 2: 2], [0: 5, 1: 6, 2: 6],
            [0: 1, 1: 2, 2: 2], [0: 5, 1: 5, 2: 6]
        ])

        let shared = try SessionCommands.execute(base + ";\nFREQUENCY C4.", workbook: workbook, sheetID: counts.id)
        XCTAssertNil(shared.issue)
        let combined = try XCTUnwrap(shared.reports.first?.minitabTables.flatMap(GroupedProbabilityPlot.init))
        XCTAssertEqual(combined.groups[2].fit.points.map(\.value), [log(10), log(10), log(20)])

        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: url) }
        try MinitabProjectWriting.encode(SigmaProject(workbook: workbook, runs: actual.reports)).write(to: url)
        let reopened = try XCTUnwrap(WorkbookReading.openProject(url).runs.first)
        XCTAssertEqual(reopened.minitabSourceColumns, ["C1", "C2", "C3", "C4", "C5"])
        XCTAssertEqual(reopened.inputs, ["X", "Y"])
        XCTAssertEqual(reopened.parameters, ["Product", "Count X", "Count Y"])
        XCTAssertEqual(reopened.minitabTables, report.minitabTables)
    }

    func testPublishedFriedmanAndMoodReportsRoundTrip() throws {
        let advertising = try sample("AdvertisingEffectiveness")
        let advertisingColumns = try XCTUnwrap(advertising.sheets.first).columns
        let friedman = try FriedmanTest.fit(response: advertisingColumns[0], treatment: advertisingColumns[2],
                                           block: advertisingColumns[1])
        XCTAssertEqual(friedman.blocks, 12)
        XCTAssertEqual(friedman.df, 2)
        XCTAssertEqual(friedman.treatments.map(\.name), ["direct-mail", "magazine", "newspaper"])
        XCTAssertEqual(friedman.treatments.map(\.rankSum), [16, 24, 32])
        for (row, median) in zip(friedman.treatments, [6.1, 8.15, 13.3]) {
            XCTAssertEqual(row.median, median, accuracy: 1e-12)
        }
        XCTAssertEqual(friedman.overallMedian, 9.183333333333, accuracy: 1e-11)
        XCTAssertEqual(friedman.test.statistic, 10.666666666667, accuracy: 1e-11)
        XCTAssertEqual(friedman.test.p, 0.004827949994, accuracy: 1e-11)
        XCTAssertNil(friedman.adjusted)
        XCTAssertEqual(friedman.diagnostics.fitted.count, 36)
        for i in 0..<36 {
            let observed = try XCTUnwrap(advertisingColumns[0].values[i].number)
            let fit = try XCTUnwrap(friedman.diagnostics.fitted[i])
            let residual = try XCTUnwrap(friedman.diagnostics.residuals[i])
            XCTAssertEqual(fit + residual, observed, accuracy: 1e-12)
        }

        let fish = try sample("FishWeights")
        let fishColumns = try XCTUnwrap(fish.sheets.first).columns
        let mood = try MoodMedianTest.fit(response: fishColumns[0], factor: fishColumns[1])
        XCTAssertEqual(mood.overallMedian, 19)
        XCTAssertEqual(mood.df, 3)
        XCTAssertEqual(mood.test.statistic, 1.438492063492, accuracy: 1e-11)
        XCTAssertEqual(mood.test.p, 0.696537297140, accuracy: 1e-11)
        XCTAssertEqual(mood.groups.map(\.below), [4, 3, 2, 4])
        XCTAssertEqual(mood.groups.map(\.above), [3, 3, 4, 2])
        XCTAssertEqual(mood.groups.map(\.iqr), [4, 9.5, 7.25, 4.25])
        for (row, bounds) in zip(mood.groups, [(17.4666666667, 22.5333333333), (15.3571428571, 25.6428571429),
                                               (15.7857142857, 26.5714285714), (14.4285714286, 20.6428571429)]) {
            XCTAssertEqual(row.interval.lower, bounds.0, accuracy: 1e-9)
            XCTAssertEqual(row.interval.upper, bounds.1, accuracy: 1e-9)
            XCTAssertEqual(row.interval.confidence, 0.95)
        }
        XCTAssertEqual(mood.diagnostics.fitted[0], 19)
        XCTAssertEqual(mood.diagnostics.residuals[0], 3)
        let project = SigmaProject(workbook: fish, runs: [
            AnalysisRun(title: "Friedman", worksheet: "Advertising", inputs: [], metrics: [], friedman: friedman),
            AnalysisRun(title: "Mood", worksheet: "Fish", inputs: [], metrics: [], moodMedian: mood)
        ])
        XCTAssertEqual(try SigmaProject.decode(project.encode()), project)
    }

    func testFriedmanKeepsResidualsBelowOneUnitOfTheResponse() throws {
        let treatments = numeric("Treatment", [1, 2, 3, 1, 2, 3, 1, 2, 3, 1, 2, 3, nil])
        let blocks = numeric("Block", [1, 1, 1, 2, 2, 2, 3, 3, 3, 4, 4, 4, nil])
        for offset in [0.0, 1e16, -1e16] {
            let y = numeric("Y", [0.0, 4, 8, 6, 8, 6, 2, 6, 12, 8, 6, 8].map { $0 + offset } + [nil])
            let result = try FriedmanTest.fit(response: y, treatment: treatments, block: blocks)
            XCTAssertEqual(result.test.statistic, 2)
            let numerators = [-5, 0, 5, 1, 0, -13, -5, 0, 11, 13, 0, -1]
            for (row, value) in numerators.enumerated() {
                XCTAssertEqual(try XCTUnwrap(result.diagnostics.residuals[row]), Double(value) / 3, accuracy: 1e-12)
            }
            XCTAssertEqual(result.diagnostics.fitted[1], offset + 4)
            XCTAssertNil(result.diagnostics.residuals[12])
        }
    }

    func testMoodKeepsCountsSpreadAndMedianDifferenceAtLargeOffsets() throws {
        let labels = numeric("Group", [1, 1, 1, 1, 1, 1, 2, 2, 2, 2, 2, 2, nil])
        for offset in [0.0, 1e16, -1e16] {
            let y = numeric("Y", [0.0, 2, 4, 6, 8, 10, 6, 8, 10, 12, 14, 16].map { $0 + offset } + [nil])
            let result = try MoodMedianTest.fit(response: y, factor: labels)
            XCTAssertEqual(result.groups.map(\.below), [5, 2])
            XCTAssertEqual(result.groups.map(\.iqr), [7, 7])
            XCTAssertEqual(result.test.statistic, 108.0 / 35, accuracy: 1e-12)
            XCTAssertEqual(result.overallMedian, offset + 8)
            XCTAssertEqual(result.diagnostics.residuals[0], -5)
            XCTAssertEqual(result.diagnostics.residuals[11], 5)
            XCTAssertNil(result.diagnostics.fitted[12])
            XCTAssertEqual(result.exportTables.last?.rows.first?.first?.number, -6)
            XCTAssertEqual(try XCTUnwrap(result.difference).lower, -16)
            XCTAssertEqual(try XCTUnwrap(result.difference).upper, 4)
            try result.validate()
            let bytes = try JSONEncoder().encode(result)
            let reopened = try JSONDecoder().decode(MoodMedianTest.Result.self, from: bytes)
            XCTAssertEqual(reopened.medianDifference, -6)
            if offset == 0 { continue }
            var object = try XCTUnwrap(JSONSerialization.jsonObject(with: bytes) as? [String: Any])
            var groups = try XCTUnwrap(object["groups"] as? [[String: Any]])
            groups[0]["medianResidual"] = 20
            object["groups"] = groups
            let damaged = try JSONDecoder().decode(MoodMedianTest.Result.self, from: JSONSerialization.data(withJSONObject: object))
            XCTAssertThrowsError(try damaged.validate())
        }
    }

    func testFriedmanCorrectsTiesAndChecksCompleteBlocks() throws {
        let y = numeric("Y", [0.15, 0.55, 0.55, 0.26, 0.26, 0.66, 0.23, -0.22, 0.77, 0.99, 0.99, 0.99, nil])
        let treatments = text("Treatment", ["a", "b", "c", "a", "b", "c", "a", "b", "c", "a", "b", "c", nil])
        let blocks = numeric("Block", [1, 1, 1, 2, 2, 2, 3, 3, 3, 4, 4, 4, nil])
        let result = try FriedmanTest.fit(response: y, treatment: treatments, block: blocks)
        XCTAssertEqual(result.test.statistic, 2.375, accuracy: 1e-12)
        XCTAssertEqual(try XCTUnwrap(result.adjusted).statistic, 3.8, accuracy: 1e-12)
        XCTAssertEqual(try XCTUnwrap(result.adjusted).p, 0.149568619223, accuracy: 1e-11)
        XCTAssertEqual(result.overallMedian, 0.378333333333, accuracy: 1e-11)
        XCTAssertEqual(try XCTUnwrap(result.diagnostics.fitted[0]), 0.216666666667, accuracy: 1e-11)
        XCTAssertNil(result.diagnostics.fitted.last ?? nil)
        var duplicated = treatments
        duplicated.values[1] = .text("a")
        XCTAssertThrowsError(try FriedmanTest.fit(response: y, treatment: duplicated, block: blocks))
        var incomplete = blocks
        incomplete.values[2] = .number(5)
        XCTAssertThrowsError(try FriedmanTest.fit(response: y, treatment: treatments, block: incomplete))
        incomplete = blocks
        incomplete.values[0] = .missing
        XCTAssertThrowsError(try FriedmanTest.fit(response: y, treatment: treatments, block: incomplete))
    }

    func testMoodReassignsTiesAndExcludesSingletonFromTest() throws {
        let y = numeric("Y", [-8, -7, -6, 0, 0, 1, -5, -4, 0, 0, 0, 2, -3, -2, 0, 0, 0, 3, -50, nil])
        let levels = Array(repeating: "A" as String?, count: 6) + Array(repeating: "B", count: 6) +
            Array(repeating: "C", count: 6) + ["D", nil]
        let result = try MoodMedianTest.fit(response: y, factor: text("Group", levels))
        XCTAssertTrue(result.tiesAbove)
        XCTAssertEqual(result.overallMedian, 0)
        XCTAssertEqual(result.groups.map(\.below), [3, 2, 2, 1])
        XCTAssertEqual(result.groups.map(\.included), [true, true, true, false])
        XCTAssertEqual(result.df, 2)
        XCTAssertEqual(result.missing, 1)
        XCTAssertEqual(result.test.statistic, 0.467532467532, accuracy: 1e-11)
        XCTAssertEqual(result.groups.last?.interval.confidence, 0)
        XCTAssertNil(result.diagnostics.residuals.last ?? nil)

        let withSingletons = numeric("Y", [-5, -4, -3, 0, 1, -2, 0, 0, 2, 3, -1, 0, 4])
        let shortLevels = text("Group", Array(repeating: "A", count: 5) +
                               Array(repeating: "B", count: 5) + ["C", "D", "E"])
        let reassigned = try MoodMedianTest.fit(response: withSingletons, factor: shortLevels)
        XCTAssertTrue(reassigned.tiesAbove)
        XCTAssertEqual(reassigned.groups.map(\.below), [3, 1, 1, 0, 0])
        XCTAssertEqual(reassigned.test.statistic, 5.0 / 3.0, accuracy: 1e-12)
    }

    func testMoodAndGraphicalSummaryKeepExactZeroMedianLimit() throws {
        // At n = 6 the two enclosing coverages are 0.96875 and 0.78125.
        let x = -5 * (0.96875 - 0.95), y = 0.95 - 0.78125
        let first = numeric("C1", [x, y, y, y, y, y])
        let sheet = Worksheet(id: 1, name: "W", rowCount: 6, columns: [first])
        let summary = try GraphicalSummary.reports(sheet: sheet, responses: [first], groups: [],
                                                   confidence: 0.95, command: "GSUMMARY C1.", cancellation: {})
        XCTAssertEqual(summary.first?.medianBounds, [0, y])
        let response = numeric("C1", [x, y, y, y, y, y, 2, 3, 4, 5, 6, 7])
        let factor = text("C2", Array(repeating: "A", count: 6) + Array(repeating: "B", count: 6))
        let result = try MoodMedianTest.fit(response: response, factor: factor)
        XCTAssertEqual(result.groups.first?.interval.lower, 0)
        XCTAssertEqual(result.groups.first?.interval.upper, y)
    }

    func testMoodTwoGroupIntervalAndSmallSampleCoverage() throws {
        let y = numeric("Y", [1, 2, 3, 7, 9, 10, 5, 8, 12, 13, 14, 17])
        let labels = text("Group", Array(repeating: "A", count: 6) + Array(repeating: "B", count: 6))
        let result = try MoodMedianTest.fit(response: y, factor: labels)
        let difference = try XCTUnwrap(result.difference)
        XCTAssertEqual(difference.lower, -16, accuracy: 1e-12)
        XCTAssertEqual(difference.upper, 5, accuracy: 1e-12)
        XCTAssertEqual(difference.confidence, 0.95, accuracy: 1e-12)
        let small = try MedianInterval.interpolated([1, 2, 3], confidence: 0.95)
        XCTAssertEqual(small.lower, 1)
        XCTAssertEqual(small.upper, 3)
        XCTAssertEqual(small.confidence, 0.75, accuracy: 1e-12)
    }

    private func numeric(_ name: String, _ values: [Double?]) -> Column {
        Column(id: name, name: name, kind: .numeric, values: values.map { $0.map(Cell.number) ?? .missing })
    }

    private func text(_ name: String, _ values: [String?]) -> Column {
        Column(id: name, name: name, kind: .text, values: values.map { $0.map(Cell.text) ?? .missing })
    }

    private func sample(_ name: String) throws -> Workbook {
        guard let folder = ProcessInfo.processInfo.environment["MINITAB_BLOCK_MEDIAN_SAMPLES"] else {
            throw XCTSkip("MINITAB_BLOCK_MEDIAN_SAMPLES is not set")
        }
        return try WorkbookReading.read(URL(fileURLWithPath: folder).appendingPathComponent(name + ".MWX"))
    }
}
