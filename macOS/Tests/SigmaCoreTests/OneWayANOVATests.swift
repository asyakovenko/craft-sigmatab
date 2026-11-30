import XCTest
@testable import SigmaCore

final class OneWayANOVATests: XCTestCase {
    func testMailingsSessionAnalysisKeepsSeparateConfidenceLevelsAndReopensMPX() throws {
        guard let folder = ProcessInfo.processInfo.environment["MINITAB_EXERCISES"] else {
            throw XCTSkip("MINITAB_EXERCISES is not set")
        }
        let url = URL(fileURLWithPath: folder).appendingPathComponent("Mailings.mwx")
        let workbook = try WorkbookReading.read(url)
        let sheet = try XCTUnwrap(workbook.sheets.first)
        let execution = try SessionCommands.execute("""
            ONEWAY;
              RESPONSE C3;
              CATEGORICAL C1;
              CONFIDENCE 90;
              TUKEY;
              TGROUPING;
              TMTEST;
              GINTPLOT;
              GMCI.
            ONEWAY;
              RESPONSE C3;
              CATEGORICAL C2.
            """, workbook: workbook, sheetID: sheet.id)
        XCTAssertNil(execution.issue)
        let region = try XCTUnwrap(execution.reports.first?.oneWayANOVA)
        let campaign = try XCTUnwrap(execution.reports.last?.oneWayANOVA)
        XCTAssertEqual(region.f, 30.44028228113673, accuracy: 1e-10)
        XCTAssertEqual(campaign.p, 0.9797153728810345, accuracy: 1e-10)
        let defaultTukey = try OneWayANOVA.fit(.stacked(response: sheet.columns[2], factor: sheet.columns[0]),
                                              method: .pooled, comparison: .tukey)
        XCTAssertEqual(region.pairs.count, defaultTukey.pairs.count)
        for (actual, expected) in zip(region.pairs, defaultTukey.pairs) {
            XCTAssertEqual(actual.lower, expected.lower, accuracy: 1e-10)
            XCTAssertEqual(actual.upper, expected.upper, accuracy: 1e-10)
        }
        XCTAssertGreaterThan(region.groups[0].lower, defaultTukey.groups[0].lower)
        XCTAssertEqual(region.pairs.filter(\.significant).count, 3)
        XCTAssertTrue(campaign.pairs.isEmpty)
        let archive = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: archive) }
        try MinitabProjectWriting.encode(SigmaProject(workbook: workbook, runs: execution.reports)).write(to: archive)
        let restored = try WorkbookReading.openProject(archive)
        XCTAssertEqual(restored.runs.compactMap(\.oneWayANOVA), [region, campaign])
        XCTAssertEqual(restored.runs.map(\.minitabCommandLines), execution.reports.map(\.minitabCommandLines))
        XCTAssertTrue(restored.runs[0].minitabTables?.contains { $0.title == "Попарные сравнения" } ?? false)
        XCTAssertEqual(restored.runs[0].minitabSourceColumns, ["C3", "C1"])
    }

    func testPublishedPaintHardnessWithTukey() throws {
        let sheet = try fixture("PaintHardness")
        let response = try find("Hardness", in: sheet)
        let factor = try find("Paint", in: sheet)
        let result = try OneWayANOVA.fit(.stacked(response: response, factor: factor), method: .pooled, comparison: .tukey)
        XCTAssertEqual(result.groups.map(\.count), [6, 6, 6, 6])
        XCTAssertEqual(result.f, 6.017868237547688, accuracy: 1e-11)
        XCTAssertEqual(result.p, 0.004296566581280222, accuracy: 1e-12)
        let sums = try XCTUnwrap(result.sumsOfSquares)
        XCTAssertEqual(sums.pooledSD, 3.95012, accuracy: 0.0000051)
        XCTAssertEqual(try XCTUnwrap(sums.predictedRSquared), 0.2432, accuracy: 0.000051)
        let pair = try XCTUnwrap(result.pairs.first { $0.first == 3 && $0.second == 1 })
        XCTAssertEqual(pair.difference, 9.5, accuracy: 1e-12)
        XCTAssertEqual(pair.lower, 3.116744507, accuracy: 1e-8)
        XCTAssertEqual(pair.upper, 15.883255493, accuracy: 1e-8)
        XCTAssertEqual(pair.p, 0.0024804122, accuracy: 1e-8)
        XCTAssertEqual(result.groups.map(\.letters), [["A", "B"], ["B"], ["A", "B"], ["A"]])
        let run = AnalysisRun(title: "ANOVA", worksheet: sheet.name, inputs: [response.name, factor.name],
                              metrics: [], oneWayANOVA: result)
        let project = SigmaProject(workbook: Workbook(name: "Paint", sheets: [sheet]), runs: [run])
        XCTAssertEqual(try SigmaProject.decode(project.encode()), project)
    }

    func testWelchAndGamesHowellAgainstIndependentOracle() throws {
        let sheet = try fixture("RoadConditions")
        let result = try OneWayANOVA.fit(.stacked(response: find("Correction Time", in: sheet), factor: find("RoadType", in: sheet)),
                                         method: .welch, comparison: .gamesHowell)
        XCTAssertEqual(result.dfWithin, 13.649188426794113, accuracy: 1e-11)
        XCTAssertEqual(result.f, 5.118830099679621, accuracy: 1e-11)
        XCTAssertEqual(result.p, 0.02194161220629202, accuracy: 1e-11)
        XCTAssertNil(result.sumsOfSquares)
        let pair = try XCTUnwrap(result.pairs.first { $0.first == 2 && $0.second == 0 })
        XCTAssertEqual(pair.df, 13.504803493449781, accuracy: 1e-11)
        XCTAssertEqual(pair.lower, -15.769978905551323, accuracy: 1e-8)
        XCTAssertEqual(pair.upper, -1.7300210944486771, accuracy: 1e-8)
        XCTAssertEqual(pair.p, 0.01485870651715604, accuracy: 1e-8)
    }

    func testSeparateColumnsFisherAndMissing() throws {
        let a = Column(id: "C1", name: "A", kind: .numeric, values: [.number(1), .number(2), .number(3), .missing])
        let b = Column(id: "C2", name: "B", kind: .numeric, values: [.number(3), .number(4), .number(5), .number(6)])
        let result = try OneWayANOVA.fit(.separate([a, b]), method: .pooled, comparison: .fisher)
        XCTAssertEqual(result.missing, 1)
        let comparison = try XCTUnwrap(result.pairs.first)
        XCTAssertEqual(comparison.difference, 2.5, accuracy: 1e-12)
        XCTAssertEqual(comparison.p, result.p, accuracy: 1e-12)
        let constant = Column(id: "C2", name: "Constant", kind: .numeric, values: [.number(2), .number(2)])
        XCTAssertThrowsError(try OneWayANOVA.fit(.separate([a, constant]), method: .welch, comparison: .gamesHowell))
        XCTAssertThrowsError(try OneWayANOVA.fit(.separate([a, a]), method: .pooled, comparison: .none))
    }

    func testStudentizedRangeAcrossDegreesOfFreedom() throws {
        XCTAssertEqual(try StudentizedRange(count: 4).survival(3.958293560945384, df: 20), 0.05, accuracy: 1e-9)
        let lowDF = try StudentizedRange(count: 10).survival(8, df: 1)
        XCTAssertEqual(lowDF, 0.29808653625687875, accuracy: 1e-8)
    }

    private func fixture(_ sample: String) throws -> Worksheet {
        guard let folder = ProcessInfo.processInfo.environment["MINITAB_ANOVA_SAMPLES"] else {
            throw XCTSkip("MINITAB_ANOVA_SAMPLES is not set")
        }
        let url = URL(fileURLWithPath: folder).appendingPathComponent("\(sample).MWX")
        return try XCTUnwrap(WorkbookReading.read(url).sheets.first)
    }

    private func find(_ name: String, in sheet: Worksheet) throws -> Column {
        try XCTUnwrap(sheet.columns.first { $0.name == name }, name)
    }
}
