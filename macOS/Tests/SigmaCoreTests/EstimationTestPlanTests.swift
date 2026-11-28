import XCTest
@testable import SigmaCore

final class EstimationTestPlanTests: XCTestCase {
    func testPublishedInsulationPlan() throws {
        let sheet = Worksheet(id: 1, name: "Изоляция", rowCount: 0, columns: [])
        let book = Workbook(name: sheet.name, sheets: [sheet])
        let outcome = try SessionCommands.execute("""
            ETESTPLAN;
              WEIBULL;
              PTILE 12 20;
              TIME 500 1000;
              EPTILE 10;
              DLOWER 100 200 300;
              UPTIME 1000.
            """, workbook: book, sheetID: sheet.id)
        XCTAssertNil(outcome.issue)
        let report = try XCTUnwrap(outcome.reports.first?.estimationTestPlan)
        XCTAssertEqual(report.planningEstimate, 393.0938453184413, accuracy: 1e-8)
        XCTAssertEqual(report.planningLocation, 6464.177066072134, accuracy: 1e-8)
        XCTAssertEqual(try XCTUnwrap(report.planningShapeOrScale), 0.8037076065003472, accuracy: 1e-10)
        let plan = try XCTUnwrap(report.scenarios.first)
        XCTAssertEqual(plan.rows.map(\.sampleSize), [354, 61, 15])
        XCTAssertEqual(try XCTUnwrap(plan.rows[1].actualConfidence), 0.9508917412042066, accuracy: 1e-9)
        let project = SigmaProject(workbook: outcome.workbook, runs: outcome.reports)
        XCTAssertEqual(try SigmaProject.decode(project.encode()), project)
    }
    func testGroupedFailureAndIntervalInformation() throws {
        let sheet = Worksheet(id: 1, name: "Группы", rowCount: 2, columns: [
            Column(id: "C1", name: "Время", kind: .numeric, values: [.number(500), .number(1000)]),
            Column(id: "C2", name: "Доли", kind: .numeric, values: [.number(25), .number(75)]),
        ])
        let book = Workbook(name: sheet.name, sheets: [sheet])
        let outcome = try SessionCommands.execute("""
            ETESTPLAN;
              EXPO;
              SCLOCATION 1000;
              ERELIABILITY 1000;
              DLOWER .05;
              UPTIME C1;
              PRPBROUP C2.
            ETESTPLAN;
              EXPONENTIAL;
              SCLOCATION 1000;
              ERELIABILITY 1000;
              DLOWER .05;
              UPFAIL 50.
            ETESTPLAN;
              EXPO;
              SCLOCATION 1000;
              EPTILE 50;
              DLOWER 50;
              NINSPECTIONS 3;
              ESITIMES 1500.
            """, workbook: book, sheetID: sheet.id)
        XCTAssertNil(outcome.issue)
        let reports = outcome.reports.compactMap(\.estimationTestPlan)
        XCTAssertEqual(reports.count, 3)
        guard reports.count == 3 else { return }
        XCTAssertEqual(reports[0].inputColumns, ["Время", "Доли"])
        XCTAssertEqual(reports.compactMap { $0.scenarios.first?.rows.first?.sampleSize }, [255, 292, 635])
        XCTAssertEqual(try XCTUnwrap(reports[0].scenarios.first?.expectedFailures), 0.5724577541932598, accuracy: 1e-12)
        XCTAssertEqual(try XCTUnwrap(reports[2].scenarios.first?.rows.first?.actualConfidence),
                       0.950085853783803, accuracy: 1e-9)
        XCTAssertEqual(reports[2].scenarios.first?.inspections.count, 3)
    }

    func testKnownScaleTwoSidedAndNonidentifiableInspection() throws {
        let sheet = Worksheet(id: 1, name: "План", rowCount: 0, columns: [])
        let book = Workbook(name: sheet.name, sheets: [sheet])
        let outcome = try SessionCommands.execute("""
            ETESTPLAN;
              NORMAL;
              SCLOCATION 500;
              SETSHSCALE 100;
              EPTILE 50;
              DLOWER 25;
              TWOSIDED.
            ETESTPLAN;
              NORMAL;
              SCLOCATION 500;
              SHSCALE 100;
              EPTILE 50;
              DUPPER 25;
              NINSPECTIONS 1;
              ESITIMES 500.
            """, workbook: book, sheetID: sheet.id)
        XCTAssertNil(outcome.issue)
        let reports = outcome.reports.compactMap(\.estimationTestPlan)
        XCTAssertEqual(reports.first?.scenarios.first?.rows.first?.sampleSize, 62)
        XCTAssertEqual(reports.last?.scenarios.first?.rows.first?.unavailable, .noInformation)
    }

    func testLogTimeAndEqualProbabilitySchedules() throws {
        var options = EstimationTestPlan.Options()
        options.distribution = .exponential
        options.planning.location = 1000
        let report = try EstimationTestPlan.run(target: .percentile(0.5), precisions: [50],
                                                censoring: [.equalLogTime(count: 3, first: 500, last: 1500),
                                                             .equalFailures(count: 3, total: 1)],
                                                options: options)
        XCTAssertEqual(report.scenarios.compactMap { $0.rows.first?.sampleSize }, [635, 744])
        XCTAssertEqual(try XCTUnwrap(report.scenarios.first?.inspections[1].time), sqrt(750000), accuracy: 1e-8)
        let endpoint = try XCTUnwrap(report.scenarios.last?.inspections.last)
        XCTAssertEqual(endpoint.cumulativeFailures, 1)
        XCTAssertNil(endpoint.time)
    }

}
