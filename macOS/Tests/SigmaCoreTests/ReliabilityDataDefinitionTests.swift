import XCTest
@testable import SigmaCore

final class ReliabilityDataDefinitionTests: XCTestCase {
    func testCommonMenuRoutesMatchRightCensoredCalculations() throws {
        let sheet = sampleSheet()
        var definition = ReliabilityDataDefinition()
        definition.rows = [.init(sample: "C1", censoring: "C2", censorValue: .text("Censored"), frequency: "C3")]
        let input = ReliabilityDistributionID.Input(time: sheet.columns[0], frequency: sheet.columns[2],
                                                     censoring: .indicator(sheet.columns[1], value: .text("Censored")))
        var options = ReliabilityDataDefinition.Options()
        options.fit.models = [.weibull, .exponential]
        let identification = try definition.run(.identification, in: sheet, options: options)
        XCTAssertEqual(identification.reliabilityDistributionID,
                       try ReliabilityDistributionID.run([input], options: options.fit))
        let overview = try definition.run(.overview, in: sheet, options: options)
        XCTAssertEqual(overview.reliabilityDistributionOverview,
                       try ReliabilityDistributionOverview.run([input], options: options.fit))
        let parametric = try definition.run(.parametric, in: sheet, options: options)
        XCTAssertEqual(parametric.reliabilityLifeTest, try ReliabilityLifeTest.run([input], options: options.fit))
        let nonparametric = try definition.run(.nonparametric, in: sheet, options: options)
        XCTAssertEqual(nonparametric.reliabilityLifeTest,
                       try ReliabilityLifeTest.run([input], mode: .kaplanMeier, options: options.fit))
    }

    func testStackedIntervalsAndNamedDefinitionsSurviveProjectFiles() throws {
        var sheet = sampleSheet()
        var definition = ReliabilityDataDefinition()
        definition.censoring = .interval
        definition.layout = .stacked
        definition.group = "C4"
        definition.rows = [.init(sample: "C1", end: "C5", frequency: "C3")]
        let id = try sheet.saveReliabilityDefinition(definition, named: "Pump batches")
        try sheet.renameReliabilityDefinition(id, to: "Pump life")
        XCTAssertEqual(sheet.reliabilityDefinitions.map(\.name), ["Pump life"])
        let expected = try ReliabilityLifeTest.runIntervals(
            [.init(lower: sheet.columns[0], upper: sheet.columns[4], frequency: sheet.columns[2])],
            by: sheet.columns[3], mode: .turnbull)
        let run = try definition.run(.nonparametric, in: sheet)
        XCTAssertEqual(run.reliabilityLifeTest, expected)
        let project = SigmaProject(workbook: Workbook(name: "Tests", sheets: [sheet]), runs: [run])
        for (suffix, data) in [("sigmatab", try project.encode()), ("mpx", try MinitabProjectWriting.encode(project)),
                               ("mwx", try MinitabWorksheetWriting.encode(sheet))] {
            let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + "." + suffix)
            defer { try? FileManager.default.removeItem(at: url) }
            try data.write(to: url)
            let restored = try WorkbookReading.openProject(url)
            let reopened = try XCTUnwrap(restored.workbook.sheets.first)
            XCTAssertEqual(reopened.reliabilityDefinitions, sheet.reliabilityDefinitions)
            if suffix != "mwx" { XCTAssertEqual(restored.runs.first?.reliabilityLifeTest, expected) }
            XCTAssertEqual(try reopened.reliabilityDefinitions[0].definition.run(.nonparametric, in: reopened).reliabilityLifeTest, expected)
        }
        var invalid = definition
        invalid.group = "C99"
        XCTAssertThrowsError(try invalid.run(.nonparametric, in: sheet))
        XCTAssertThrowsError(try sheet.saveReliabilityDefinition(invalid, named: "Invalid"))
        try sheet.deleteReliabilityDefinition(id)
        XCTAssertTrue(sheet.reliabilityDefinitions.isEmpty)
    }

    func testPublishedDishwasherFailureModesUseOtherFailuresAsCensored() throws {
        guard let folder = ProcessInfo.processInfo.environment["MINITAB_RDD_SAMPLES"] else {
            throw XCTSkip("Укажите папку с DishwasherReliability.MWX.")
        }
        let file = URL(fileURLWithPath: folder).appendingPathComponent("DishwasherReliability.MWX")
        let sheet = try XCTUnwrap(WorkbookReading.read(file).sheets.first)
        let columns = Dictionary(uniqueKeysWithValues: sheet.columns.map { ($0.name, $0.id) })
        var definition = ReliabilityDataDefinition()
        definition.censoring = .uncensored
        definition.rows = [.init(sample: try XCTUnwrap(columns["Cycles"]), failureMode: try XCTUnwrap(columns["Failure"]))]
        let run = try definition.run(.nonparametric, in: sheet)
        let results = try XCTUnwrap(run.reliabilityLifeTest)
        let samples = results.overview.samples
        XCTAssertEqual(samples.count, 3)
        let expected: [(Double, Double)] = [(195.94, 0.492308), (141.90, 0.951351), (10.02, 0.953846)]
        for (sample, item) in zip(samples, expected) {
            let value = try XCTUnwrap(sample.riskTable.first { abs(($0.end ?? 0) - item.0) < 1e-9 })
            XCTAssertEqual(value.survival, item.1, accuracy: 0.0000006)
        }
        XCTAssertEqual(results.characteristics.compactMap(\.median), [195.94, 729.3, 257.47])
    }

    func testCutoffsAndWarrantyLayoutsUseEquivalentInputs() throws {
        let source = sampleSheet()
        var definition = ReliabilityDataDefinition()
        var options = ReliabilityDataDefinition.Options()
        options.fit.models = [.exponential]
        for (mode, cutoff, failures) in [(ReliabilityDataDefinition.Censoring.rightTime, 12.0, 4),
                                         (.rightFailure, 5.0, 4), (.uncensored, nil, 12)] {
            definition.censoring = mode
            definition.rows = [.init(sample: "C1", frequency: "C3", cutoff: cutoff)]
            let run = try definition.run(.identification, in: source, options: options)
            let result = try XCTUnwrap(run.reliabilityDistributionID?.samples.first)
            XCTAssertEqual(result.failures, failures)
            XCTAssertEqual(result.censored, 12 - failures)
        }

        func column(_ i: Int, _ cells: [Double?]) -> Column {
            Column(id: "C\(i)", name: "C\(i)", kind: .numeric, values: cells.map { $0.map(Cell.number) ?? .missing })
        }
        let annual = Worksheet(id: 0, name: "Warranty", rowCount: 4, columns: [
            column(1, [100, 120, 130, nil]), column(2, [3, nil, nil, nil]),
            column(3, [4, 5, nil, nil]), column(4, [6, 7, 8, nil])
        ])
        let byCohort = Worksheet(id: 0, name: "Warranty", rowCount: 4, columns: [
            column(1, [100, 3, 4, 6]), column(2, [120, 5, 7, nil]), column(3, [130, 8, nil, nil])
        ])
        definition.censoring = .warranty
        definition.sales = "C1"
        definition.returns = ["C2", "C3", "C4"]
        let first = try definition.run(.nonparametric, in: annual)
        definition.layout = .stacked
        definition.returns = ["C1", "C2", "C3"]
        let second = try definition.run(.nonparametric, in: byCohort)
        XCTAssertEqual(first.reliabilityLifeTest?.overview.samples, second.reliabilityLifeTest?.overview.samples)
        XCTAssertEqual(first.reliabilityLifeTest?.overview.samples.first?.failures, 33)
        XCTAssertEqual(second.reliabilityLifeTest?.overview.samples.first?.censored, 317)
    }

    func testDeletedColumnDoesNotSilentlyRebindSavedDefinition() throws {
        var sheet = sampleSheet()
        var definition = ReliabilityDataDefinition()
        definition.censoring = .uncensored
        definition.rows = [.init(sample: "C5")]
        let id = try sheet.saveReliabilityDefinition(definition, named: "Lifetime")
        let old = sheet.columns[4]
        try sheet.deleteColumn(id: old.id)
        sheet.columns.append(old)
        XCTAssertThrowsError(try sheet.reliabilityDefinitions[0].validate(in: sheet))
        try sheet.saveReliabilityDefinition(definition, named: "Lifetime", replacing: id)
        XCTAssertNoThrow(try sheet.reliabilityDefinitions[0].validate(in: sheet))
    }

    private func sampleSheet() -> Worksheet {
        let columns: [(String, Column.Kind, [Cell])] = [
            ("Life", .numeric, [4, 7, 9, 12, 16, 23, 31, 40].map(Cell.number)),
            ("Status", .text, ["Failed", "Failed", "Censored", "Failed", "Failed", "Censored", "Failed", "Failed"].map(Cell.text)),
            ("Frequency", .numeric, [2, 1, 1, 2, 2, 1, 1, 2].map(Cell.number)),
            ("Batch", .text, ["A", "A", "A", "A", "B", "B", "B", "B"].map(Cell.text)),
            ("End", .numeric, [.number(5), .number(8), .missing, .number(13), .number(16), .missing, .number(34), .number(42)])
        ]
        return Worksheet(id: 0, name: "Life", rowCount: 8, columns: columns.enumerated().map { index, value in
            Column(id: "C\(index + 1)", name: value.0, kind: value.1, values: value.2)
        })
    }
}
