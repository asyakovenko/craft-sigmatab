import XCTest
@testable import SigmaCore

final class AutomatedCapabilityTests: XCTestCase {
    func testPublishedTileWarpingSelectsFirstAcceptableModelAndStoresIndices() throws {
        let directory = ProcessInfo.processInfo.environment["MINITAB_ATCAPA_SAMPLES"]
            ?? NSHomeDirectory() + "/Documents/REA/Minitab-22/20261125-analysis-components/automated-capability"
        let url = URL(fileURLWithPath: directory).appendingPathComponent("TileWarping.MWX")
        guard FileManager.default.fileExists(atPath: url.path) else { throw XCTSkip("Provide TileWarping.MWX.") }
        let workbook = try WorkbookReading.read(url)
        let result = try SessionCommands.execute("""
            ATCAPA C1 10;
              AUTO;
              USPEC 6;
              DISTRIBUTION C2;
              PPK C3;
              PPMT C4;
              GSAVE "TileWarping-Automated";
              PNGC.
            """, workbook: workbook, sheetID: workbook.sheets[0].id)
        XCTAssertNil(result.issue)
        guard result.issue == nil else { return }
        let report = try XCTUnwrap(result.reports.first?.automatedCapability)
        XCTAssertEqual(report.selected, .parametric(.weibull))
        XCTAssertEqual(report.evaluations.map(\.method), AutomatedCapability.Method.ordered)
        XCTAssertEqual(try XCTUnwrap(report.evaluations[0].pValue), 0.0100421, accuracy: 1e-7)
        XCTAssertEqual(report.selection?.pBound, .lower)
        XCTAssertTrue(try XCTUnwrap(report.selection).meets(0.25))
        let shiftedWeibull = try XCTUnwrap(report.evaluations.first { $0.method == .parametric(.shiftedWeibull) })
        XCTAssertEqual(try XCTUnwrap(shiftedWeibull.pValue), 0.467097, accuracy: 1e-6)
        XCTAssertNil(shiftedWeibull.pBound)
        XCTAssertTrue(shiftedWeibull.meets(0.4))
        let shiftedExponential = try XCTUnwrap(report.evaluations.first { $0.method == .parametric(.shiftedExponential) })
        XCTAssertEqual(shiftedExponential.pValue, 0.01)
        XCTAssertEqual(shiftedExponential.pBound, .upper)
        XCTAssertEqual(report.evaluations.last?.ppk ?? .nan, 0.6187, accuracy: 0.0002)
        XCTAssertEqual(result.worksheet.columns[1].kind, .text)
        XCTAssertEqual(try XCTUnwrap(result.worksheet.columns[2].sampleNumbers[0]), 0.5132674681439928, accuracy: 1e-10)
        XCTAssertEqual(result.worksheet.columns[3].sampleNumbers[0], 70_000)
        XCTAssertEqual(result.graphExports.count, 1)
        let project = SigmaProject(workbook: result.workbook, runs: result.reports)
        XCTAssertEqual(try SigmaProject.decode(project.encode()), project)
        let updated = try report.rerun(.parametric(.normal), in: workbook.sheets[0])
        XCTAssertEqual(updated.selected, .parametric(.normal))
        XCTAssertEqual(updated.options.preferred, .parametric(.normal))
        XCTAssertEqual(updated.selection?.ppk ?? .nan, 0.5743, accuracy: 0.0002)
        XCTAssertEqual(updated.selection?.cpk ?? .nan, 0.5838, accuracy: 0.0002)
    }

    func testExplicitGammaOrNonparametricWithGroupedRows() throws {
        let sheet = Worksheet(id: 1, name: "Batches", rowCount: 3, columns: [
            Column(id: "C1", name: "A", kind: .numeric, values: [.number(1), .missing, .number(4)]),
            Column(id: "C2", name: "B", kind: .numeric, values: [.number(2), .number(3), .number(8)])
        ])
        let workbook = Workbook(name: sheet.name, sheets: [sheet])
        for method in ["GAMMA", "NPAR"] {
            let result = try SessionCommands.execute("""
                ATCAPA;
                  RSUBS C1-C2;
                  \(method);
                  USPEC 6;
                  PERCENT;
                  N C3;
                  PPMT C4.
                """, workbook: workbook, sheetID: sheet.id)
            XCTAssertNil(result.issue)
            guard result.issue == nil else { continue }
            let report = try XCTUnwrap(result.reports.first?.automatedCapability)
            XCTAssertEqual(report.selected.id, method)
            XCTAssertFalse(report.options.automatic)
            XCTAssertEqual(report.evaluations.count, 1)
            XCTAssertEqual(result.worksheet.columns[2].sampleNumbers[0], 5)
            XCTAssertEqual(result.worksheet.columns[3].sampleNumbers[0], 20)
        }
    }

    func testAutomaticFallbackOnMultimodalData() throws {
        let values = [-12.0, -3.0, 15.0].flatMap { Array(repeating: Cell.number($0), count: 25) }
        let column = Column(id: "C1", name: "Value", kind: .numeric, values: values)
        let report = try AutomatedCapability.fit([column], grouping: .size(1), options: .init(lower: -15, upper: 12))
        XCTAssertEqual(report.selected, .nonparametric)
        XCTAssertFalse(report.evaluations.contains { $0.meets(report.options.alpha) })
        guard case .nonparametric(let capability) = report.analysis else { return XCTFail("Expected nonparametric capability") }
        XCTAssertEqual(capability.outside.count, 25)
    }

    func testConstantProcessRetainsObservedPerformance() throws {
        let values = Array(repeating: Cell.number(4), count: 8)
        let column = Column(id: "C1", name: "Value", kind: .numeric, values: values)
        let result = try AutomatedCapability.fit([column], grouping: .size(1), options: .init(upper: 3))
        XCTAssertEqual(result.selected, .nonparametric)
        XCTAssertTrue(result.evaluations.dropLast().allSatisfy { $0.failure != nil })
        guard case .nonparametric(let fit) = result.analysis else { return XCTFail("Expected nonparametric capability") }
        XCTAssertEqual(fit.stdev, 0)
        XCTAssertEqual(fit.outside.proportion, 1)
        XCTAssertNil(fit.cnpk)
    }

    func testExplicitJohnsonParametersAndDatedSubgroups() throws {
        let sheet = Worksheet(id: 1, name: "Process", rowCount: 6, columns: [
            Column(id: "C1", name: "A", kind: .numeric, values: [1, 2, 3, 4, 6, 8].map { .number(Double($0)) }),
            Column(id: "C2", name: "Day", kind: .dateSerial, values: [45000, 45000, 45001, 45001, 45002, 45002].map { .number(Double($0)) })
        ])
        let result = try SessionCommands.execute("""
            ATCAPA C1 C2;
              JOHNSON 2 0 1 0;
              USPEC 6;
              SDT C3.
            """, workbook: Workbook(name: sheet.name, sheets: [sheet]), sheetID: sheet.id)
        XCTAssertNil(result.issue)
        let report = try XCTUnwrap(result.reports.first?.automatedCapability)
        guard case .normal(let capability) = report.analysis else { return XCTFail("Expected transformed normal capability") }
        XCTAssertEqual(capability.johnsonParameters?.family, .lognormal)
        XCTAssertEqual(capability.subgroups, 3)
        XCTAssertNil(capability.within)
        XCTAssertEqual(result.worksheet.columns[2].values.first, .missing)
        XCTAssertNotNil(report.selection?.pValue)
    }
}
