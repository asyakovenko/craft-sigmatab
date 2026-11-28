import XCTest
@testable import SigmaCore

final class GageRRTests: XCTestCase {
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
