import XCTest
@testable import SigmaCore

final class AttributeCapabilityTests: XCTestCase {
    func testPublishedBinomialWithStoredResults() throws {
        let workbook = try sample("UnansweredCalls")
        let sheet = workbook.sheets[0]
        let session = try SessionCommands.execute("""
            BCAPA C2 C1;
              PAVERAGE C3;
              PALC C4;
              PPM C5;
              ZPROCESS C6;
              NAME 'Series';
              TITLE "Call quality".
            """, workbook: workbook, sheetID: sheet.id)
        XCTAssertNil(session.issue)
        let report = try XCTUnwrap(session.reports.first?.attributeCapability)
        XCTAssertEqual(report.totalDefects, 511)
        XCTAssertEqual(report.totalExposure, 5342)
        XCTAssertEqual(report.rate.estimate, 0.09565705728191688, accuracy: 1e-12)
        XCTAssertEqual(report.rate.lower, 0.08789875740671156, accuracy: 1e-10)
        XCTAssertEqual(report.rate.upper, 0.10386023929514021, accuracy: 1e-10)
        XCTAssertEqual(try XCTUnwrap(report.processZ?.estimate), 1.3067014837886979, accuracy: 1e-10)
        XCTAssertEqual(report.points.last?.cumulative, report.rate.estimate)
        XCTAssertFalse(report.equalSizes)
        XCTAssertEqual(report.chart.kind, .p)
        let ppm = session.worksheet.columns.first { $0.id == "C5" }?.sampleNumbers.compactMap { $0 }.first
        XCTAssertEqual(try XCTUnwrap(ppm), 95_657.05728191688, accuracy: 1e-7)
        XCTAssertEqual(session.worksheet.columns.last?.values.first, .text("Unanswered Calls"))
        let project = SigmaProject(workbook: session.workbook, runs: session.reports)
        XCTAssertEqual(try SigmaProject.decode(project.encode()), project)
    }

    func testPublishedPoissonTotalsAndSignal() throws {
        let workbook = try sample("WireDefects")
        let sheet = workbook.sheets[0]
        let session = try SessionCommands.execute("""
            PCAPA C1 C2;
              DPU C3;
              DPUL C4;
              DPUU C5;
              DEFECTS C6.
            """, workbook: workbook, sheetID: sheet.id)
        XCTAssertNil(session.issue)
        let report = try XCTUnwrap(session.reports.first?.attributeCapability)
        XCTAssertEqual(report.totalDefects, 329)
        XCTAssertEqual(report.totalExposure, 12_406)
        XCTAssertEqual(report.rate.estimate, 0.02651942608415283, accuracy: 1e-12)
        XCTAssertEqual(report.rate.lower, 0.0237309280802075, accuracy: 1e-10)
        XCTAssertEqual(report.rate.upper, 0.029545542465647272, accuracy: 1e-10)
        XCTAssertEqual(try XCTUnwrap(report.meanDefects?.estimate), 3.29, accuracy: 1e-12)
        XCTAssertEqual(report.chart.kind, .u)
        XCTAssertEqual(report.chart.signals.map(\.index), [36])
        XCTAssertEqual(report.points.count, 100)
        XCTAssertEqual(session.worksheet.columns.first { $0.id == "C3" }?.sampleNumbers, [report.rate.estimate])
    }

    func testEqualSamplesMissingRowsHistoricalAndMultipleInputs() throws {
        let sheet = Worksheet(id: 1, name: "Lots", rowCount: 4, columns: [
            .init(id: "C1", name: "Line A", kind: .numeric, values: [.number(2), .missing, .number(5), .number(1)]),
            .init(id: "C2", name: "Line B", kind: .numeric, values: [.number(3), .number(1), .number(2), .number(2)]),
            .init(id: "C3", name: "Target", kind: .numeric, values: [.number(7), .number(12), .missing, .missing]),
        ])
        let workbook = Workbook(name: "Lots", sheets: [sheet])
        let session = try SessionCommands.execute("""
            BCAPA C1-C2 20;
              P 0.15 0.20;
              TARGET C3;
              TEST 1 2;
              NOCHART;
              PDTARGET C4.
            """, workbook: workbook, sheetID: sheet.id)
        XCTAssertNil(session.issue)
        let result = try XCTUnwrap(session.reports.first?.attributeCapability)
        XCTAssertEqual(session.reports.count, 2)
        XCTAssertEqual(result.chart.points.map(\.value), [0.1, nil, 0.25, 0.05])
        XCTAssertEqual(result.points.map(\.id), [1, 3, 4])
        XCTAssertEqual(result.rate.estimate, 0.15)
        XCTAssertEqual(result.chart.points[0].limits?.center, 0.15)
        XCTAssertTrue(result.equalSizes)
        XCTAssertEqual(result.distribution.count, 3)
        XCTAssertFalse(result.options.showGraphs)
        XCTAssertEqual(session.worksheet.columns.last?.sampleNumbers, [7, 12])
    }

    private func sample(_ name: String) throws -> Workbook {
        let root = ProcessInfo.processInfo.environment["MINITAB_ATTRIBUTE_CAPABILITY_SAMPLES"]
            ?? NSHomeDirectory() + "/Documents/REA/Minitab-22/20261125-analysis-components/attribute-capability"
        let url = URL(fileURLWithPath: root).appendingPathComponent("\(name).MWX")
        guard FileManager.default.fileExists(atPath: url.path) else { throw XCTSkip("Provide \(name).MWX.") }
        return try WorkbookReading.read(url)
    }
}
