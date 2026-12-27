import XCTest
@testable import SigmaCore

final class GageRRTests: XCTestCase {
    func testMPXRetainsGageReportsAndAssistantReviewWithoutDuplicatingTables() throws {
        let data = [[8.0, 10, 10, 14, 22, 24, 16, 6, 20, 10, 22, 28],
                    [1, 1, 2, 2, 3, 3, 1, 1, 2, 2, 3, 3], [1, 1, 1, 1, 1, 1, 2, 2, 2, 2, 2, 2],
                    [1, 1, 2, 2, 3, 3, 4, 4, 5, 5, 6, 6]]
        let cols = data.enumerated().map { index, values in
            Column(id: "C\(index + 1)", name: "Input \(index + 1)", kind: .numeric, values: values.map(Cell.number))
        }
        let sheet = Worksheet(id: 1, name: "Gauge", rowCount: 12, columns: cols)
        var options = GageRR.Options()
        options.method = .ranges
        options.showContribution = false
        options.tolerance = 24
        let ranges = try GageRR.fit(parts: cols[1], operators: cols[2], measurements: cols[0], options: options)
        options = .init()
        options.design = .nested
        options.lowerSpec = 0
        options.upperSpec = 24
        options.measureRisk = true
        options.vda5 = GageVDA5.Options()
        options.vda5?.resolution = 0.1
        let nested = try GageRR.fit(parts: cols[3], operators: cols[2], measurements: cols[0], options: options)
        let assistant = try AssistantMSA.crossed(parts: cols[1], operators: cols[2], measurements: cols[0],
                                                 tolerance: 24, historicalSigma: 10, in: sheet)
        XCTAssertFalse(ranges.componentTable.headers.contains("% вклада"))
        XCTAssertNil(ranges.riskTable)
        let risk = try XCTUnwrap(nested.risk)
        XCTAssertEqual(nested.riskTable?.rows[0][1].number, risk.jointFalseAccept * 100)
        XCTAssertEqual(nested.riskTable?.rows[1][2].number, risk.falseRejectGivenGood.map { $0 * 100 })
        let reports = [ranges.report(in: sheet), nested.report(in: sheet), assistant]
        var project = SigmaProject(workbook: Workbook(name: sheet.name, sheets: [sheet]), runs: reports)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: url) }
        for stale in [false, true] {
            if stale { project.workbook.sheets[0].dataRevision = UUID() }
            let warning = MinitabProjectWriting.graphSummaryWarning(for: project)
            XCTAssertTrue(warning?.contains("GAGERR") == true)
            XCTAssertTrue(warning?.contains("NTGAGE") == true)
            let file = try MinitabProjectWriting.fileContents(project)
            XCTAssertNil(file.compatibilityWarning)
            try file.data.write(to: url)
            project = try WorkbookReading.openProject(url)
            XCTAssertEqual(project.runs.count, 3)
            for (saved, original) in zip(project.runs, reports) {
                XCTAssertEqual(saved.gageRR, original.gageRR)
                XCTAssertEqual(saved.inputs, original.inputs)
                XCTAssertEqual(saved.metrics, original.metrics)
                XCTAssertEqual(saved.minitabTables, original.minitabTables)
                XCTAssertEqual(project.isOutdated(saved), stale)
            }
        }
    }

    func testShiftKeepsGaugeVarianceRiskSignalsAndEMPEffects() throws {
        let readings = [8.0, 10, 10, 14, 22, 24, 16, 6, 20, 10, 22, 28]
        let parts = Column(id: "C1", name: "Part", kind: .numeric, values: readings.indices.map { .number(Double($0 / 2 % 3)) })
        let operators = Column(id: "C2", name: "Operator", kind: .numeric, values: readings.indices.map { .number(Double($0 / 6)) })
        func study(_ shift: Double, method: GageRR.Method) throws -> (GageRR.Result, EMP.Result) {
            let values = readings.map { Cell.number(shift + $0) }
            let y = Column(id: "C3", name: "Response", kind: .numeric, values: values)
            var options = GageRR.Options()
            options.method = method
            options.upperSpec = shift + 60
            options.measureRisk = method == .anova
            var emp = EMP.Options()
            emp.method = method
            emp.upperSpec = options.upperSpec
            if method == .anova { emp.sections.insert(.risk) }
            return (try GageRR.fit(parts: parts, operators: operators, measurements: y, options: options),
                    try EMP.fit(parts: parts, operators: operators, measurements: y, options: emp))
        }
        for method in [GageRR.Method.anova, .ranges] {
            let (baseline, original) = try study(0, method: method)
            for shift in [1e16, -1e16] {
                let (gage, emp) = try study(shift, method: method)
                if method == .anova {
                    XCTAssertEqual(try XCTUnwrap(gage.components[0].contribution), 25, accuracy: 1e-10)
                    XCTAssertEqual(try XCTUnwrap(gage.full.last?.sumSquares), 1715.0 / 3, accuracy: 1e-10)
                    XCTAssertEqual(try XCTUnwrap(gage.risk?.falseAcceptGivenBad),
                                   try XCTUnwrap(baseline.risk?.falseAcceptGivenBad), accuracy: 1e-11)
                    XCTAssertEqual(try XCTUnwrap(emp.risk?.falseAcceptGivenBad),
                                   try XCTUnwrap(original.risk?.falseAcceptGivenBad), accuracy: 1e-11)
                }
                XCTAssertEqual(gage.groups.flatMap(\.measurements), readings.map { $0 + shift })
                XCTAssertEqual(gage.groups[0].mean, shift + 9)
                XCTAssertEqual(gage.charts[0].points.map(\.tests), baseline.charts[0].points.map(\.tests))
                XCTAssertEqual(gage.charts[0].points[0].value, shift + 9)
                XCTAssertEqual(gage.charts[1], baseline.charts[1])
                XCTAssertEqual(gage.components.map(\.source), baseline.components.map(\.source))
                for (value, expected) in zip(gage.components, baseline.components) {
                    XCTAssertEqual(value.variance, expected.variance, accuracy: 1e-10)
                    XCTAssertEqual(try XCTUnwrap(value.tolerancePercent),
                                   try XCTUnwrap(expected.tolerancePercent), accuracy: 1e-10)
                }
                XCTAssertEqual(emp.components.map(\.source), original.components.map(\.source))
                for (value, expected) in zip(emp.components, original.components) {
                    XCTAssertEqual(value.variance, expected.variance, accuracy: 1e-10)
                }
                XCTAssertEqual(emp.mainEffects?.points.map(\.tests), original.mainEffects?.points.map(\.tests))
            }
        }
    }

    func testPublishedGageDataThroughCommand() throws {
        let folder = ProcessInfo.processInfo.environment["MINITAB_GAGE_RR_SAMPLES"]
            ?? NSHomeDirectory() + "/Documents/REA/Minitab-22/20261125-analysis-components/crossed-gage-rr"
        let sample = URL(fileURLWithPath: folder).appendingPathComponent("GageData.MWX")
        guard FileManager.default.fileExists(atPath: sample.path) else { throw XCTSkip("Provide GageData.MWX.") }
        let workbook = try WorkbookReading.read(sample)
        let result = try SessionCommands.execute("""
            GAGERR;
              PARTS C1;
              OPERS C2;
              RESPONSE C3;
              TOLER 8;
              SVARCOMP C4 C5;
              SSTUDYVAR C6 C7;
              STOLERANCE C8;
              SDISTINCT C9.
            """, workbook: workbook, sheetID: workbook.sheets[0].id)
        XCTAssertNil(result.issue)
        XCTAssertEqual(result.reports.count, 1)
        guard result.issue == nil else { return }
        let report = try XCTUnwrap(result.reports.first?.gageRR)
        XCTAssertEqual(try XCTUnwrap(report.full.first { $0.source == .interaction }?.p), 0.974106404329, accuracy: 1e-10)
        XCTAssertEqual(report.reduced?.first { $0.source == .repeatability }?.df, 78)
        XCTAssertEqual(report.charts.map(\.kind), [.mean, .range])
        XCTAssertEqual(report.charts.last?.signals.map(\.label), ["B · 4"])
        let sheet = result.worksheet
        XCTAssertEqual(try XCTUnwrap(sheet.columns[3].sampleNumbers.first ?? nil), 0.09143, accuracy: 0.000005)
        XCTAssertEqual(try XCTUnwrap(sheet.columns[4].sampleNumbers.first ?? nil), 7.76, accuracy: 0.005)
        XCTAssertEqual(try XCTUnwrap(sheet.columns[6].sampleNumbers.first ?? nil), 27.86, accuracy: 0.005)
        XCTAssertEqual(try XCTUnwrap(sheet.columns[7].sampleNumbers.first ?? nil), 22.68, accuracy: 0.005)
        XCTAssertEqual(sheet.columns[8].sampleNumbers.first ?? nil, 4)
        let project = SigmaProject(workbook: result.workbook, runs: result.reports)
        XCTAssertEqual(try SigmaProject.decode(project.encode()), project)

        let ranges = try SessionCommands.execute("""
            GAGERR;
              PARTS C1;
              OPERS C2;
              RESPONSE C3;
              XBAR.
            """, workbook: workbook, sheetID: workbook.sheets[0].id)
        XCTAssertNil(ranges.issue)
        let rangeReport = try XCTUnwrap(ranges.reports.first?.gageRR)
        XCTAssertTrue(rangeReport.full.isEmpty)
        XCTAssertEqual(try XCTUnwrap(rangeReport.components.first?.variance), 0.09314496, accuracy: 0.0001)
        XCTAssertEqual(try XCTUnwrap(rangeReport.components.first { $0.source == .partToPart }?.variance),
                       1.21982, accuracy: 0.0004)
    }

    func testSignificantInteractionRemainsInModelAndIncompleteCellFails() throws {
        let parts = Column(id: "C1", name: "Part", kind: .numeric, values: [1, 1, 2, 2, 1, 1, 2, 2].map(Cell.number))
        let operators = Column(id: "C2", name: "Operator", kind: .text,
                               values: ["A", "A", "A", "A", "B", "B", "B", "B"].map(Cell.text))
        var measurements = Column(id: "C3", name: "Value", kind: .numeric, values: [0, 0.1, 8, 8.1, 8, 8.1, 0, 0.1].map(Cell.number))
        let result = try GageRR.fit(parts: parts, operators: operators, measurements: measurements)
        XCTAssertNil(result.reduced)
        XCTAssertLessThan(try XCTUnwrap(result.full.first { $0.source == .interaction }?.p), 0.001)
        XCTAssertGreaterThan(try XCTUnwrap(result.components.first { $0.source == .interaction }?.variance), 0)
        measurements.values[0] = .missing
        let sheet = Worksheet(id: 1, name: "Study", rowCount: 8, columns: [parts, operators, measurements])
        let workbook = Workbook(name: sheet.name, sheets: [sheet])
        let outcome = try SessionCommands.execute("GAGERR;\n PARTS C1;\n OPERS C2;\n RESPONSE C3;\n SDISTINCT C4.",
                                                   workbook: workbook, sheetID: sheet.id)
        XCTAssertNotNil(outcome.issue)
        XCTAssertEqual(outcome.workbook, workbook)
    }

    func testOneFactorStudyWithoutOperator() throws {
        let parts = Column(id: "C1", name: "Part", kind: .numeric, values: [1, 1, 2, 2].map(Cell.number))
        let measurements = Column(id: "C2", name: "Length", kind: .numeric, values: [0, 1, 4, 5].map(Cell.number))
        let result = try GageRR.fit(parts: parts, operators: nil, measurements: measurements)
        XCTAssertEqual(result.full.map(\.source), [.part, .repeatability, .total])
        XCTAssertEqual(result.components.map(\.variance), [0.5, 0.5, 7.75, 8.25])
        XCTAssertEqual(result.distinctCategories, 5)
    }
}
