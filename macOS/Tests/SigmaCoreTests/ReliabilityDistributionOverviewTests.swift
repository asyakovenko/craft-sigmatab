import Foundation
import XCTest
@testable import SigmaCore

final class ReliabilityDistributionOverviewTests: XCTestCase {
    func testNonparametricOverviewSessionCommand() throws {
        let sheet = Worksheet(id: 1, name: "Ресурс", rowCount: 6, columns: [
            Column(id: "C1", name: "Время", kind: .numeric, values: [1, 2, 2, 3, 4, 7].map(Cell.number)),
            Column(id: "C2", name: "Отказ", kind: .numeric, values: [1, 1, 0, 1, 1, 0].map(Cell.number)),
        ])
        let outcome = try SessionCommands.execute("""
            RDOVIEW C1;
              CENSOR C2;
              KMESTIMATE.
            RDOVIEW C1;
              CENSOR C2;
              INTBY 5 2.
            RDOVIEW C1;
              CENSOR C2;
              ACTUARIAL;
              INTENDPOINTS 0 2 4 5.
            """, workbook: Workbook(name: sheet.name, sheets: [sheet]), sheetID: sheet.id)
        XCTAssertNil(outcome.issue)
        let reports = outcome.reports.compactMap(\.reliabilityDistributionOverview)
        XCTAssertEqual(reports.count, 3)
        let km = try XCTUnwrap(reports.first?.samples.first)
        XCTAssertEqual(km.riskTable.map(\.atRisk), [6, 5, 3, 2, 1])
        XCTAssertEqual(km.riskTable.map(\.failures), [1, 1, 1, 1, 0])
        XCTAssertEqual(km.riskTable[3].survival, 2.0 / 9, accuracy: 1e-12)
        XCTAssertEqual(try XCTUnwrap(km.riskTable[1].hazard), 0.2, accuracy: 1e-12)
        XCTAssertNil(km.riskTable.last?.hazard)
        let life = try XCTUnwrap(reports.dropFirst().first?.samples.first)
        XCTAssertEqual(life.riskTable.map(\.atRisk), [6, 4, 2, 1])
        XCTAssertEqual(life.riskTable.map(\.failures), [1, 2, 1, 0])
        XCTAssertEqual(life.riskTable.map(\.withdrawn), [1, 0, 0, 1])
        XCTAssertEqual(life.riskTable.compactMap(\.end), [2, 4, 5])
        XCTAssertEqual(life.riskTable[2].survival, 9.0 / 44, accuracy: 1e-12)
        XCTAssertEqual(try XCTUnwrap(life.riskTable[0].hazard), 0.1, accuracy: 1e-12)
        XCTAssertEqual(try XCTUnwrap(life.riskTable[2].hazard), 2.0 / 3, accuracy: 1e-12)
        XCTAssertEqual(reports.last?.samples.first?.riskTable, life.riskTable)
        let project = SigmaProject(workbook: outcome.workbook, runs: outcome.reports)
        XCTAssertEqual(try SigmaProject.decode(project.encode()), project)
    }

    func testOfficialWindingsLognormalCurvesAndCensoredMarkers() throws {
        let folder = ProcessInfo.processInfo.environment["MINITAB_RELIABILITY_ID_SAMPLES"]
            ?? NSHomeDirectory() + "/Documents/REA/Minitab-22/20261125-analysis-components/right-censored-distribution-id"
        let url = URL(fileURLWithPath: folder).appendingPathComponent("EngineWindingReliability.MWX")
        guard FileManager.default.fileExists(atPath: url.path) else { throw XCTSkip("Provide EngineWindingReliability.MWX.") }
        let book = try WorkbookReading.read(url)
        let sheet = try XCTUnwrap(book.sheets.first)
        let outcome = try SessionCommands.execute("""
            RDOVIEW C1 C3;
              CENSOR C2 C4;
              CVALUE 0;
              LNORMAL;
              TITLE "Ресурс обмоток";
              XMAXIMUM 160.
            """, workbook: book, sheetID: sheet.id)
        XCTAssertNil(outcome.issue)
        let report = try XCTUnwrap(outcome.reports.first?.reliabilityDistributionOverview)
        XCTAssertEqual(report.options.title, "Ресурс обмоток")
        XCTAssertEqual(report.mode, .parametric(.lognormal))
        XCTAssertEqual(report.samples.map(\.failures), [37, 34])
        XCTAssertEqual(report.samples.map(\.censored), [13, 6])
        XCTAssertEqual(report.samples.first?.curve.last?.time, 160)
        let at80 = try XCTUnwrap(report.samples.first?.evaluate(at: 50))
        let at100 = try XCTUnwrap(report.samples.last?.evaluate(at: 50))
        XCTAssertEqual(at80.survival, 0.6448792152632186, accuracy: 2e-6)
        XCTAssertEqual(at100.survival, 0.3491478800041735, accuracy: 2e-6)
        XCTAssertEqual(try XCTUnwrap(at80.density), 0.015315679297461492, accuracy: 1e-7)
        XCTAssertEqual(try XCTUnwrap(at100.hazard), 0.029001700011055433, accuracy: 1e-7)
        let plotted = try ReliabilityDistributionOverview.run([.init(time: sheet.columns[0], censoring: .indicator(sheet.columns[1]))],
            mode: .parametric(.lognormal), showCensored: true)
        XCTAssertNotNil(plotted.samples.first?.censoredPoints?.first)
    }
}
