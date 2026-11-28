import XCTest
@testable import SigmaCore

final class DemonstrationTestPlanTests: XCTestCase {
    private let sheet = Worksheet(id: 1, name: "План", rowCount: 0, columns: [])

    func testPublishedWeibullTimeAndProbabilityGraph() throws {
        let book = Workbook(name: sheet.name, sheets: [sheet])
        let result = try SessionCommands.execute("""
            DTESTPLAN 0;
              SCLOCATION 1000;
              SAMPLE 3;
              WEIBULL;
              SHSCALE 1.3;
              GPOPGRAPH;
              XMINIMUM 0;
              XMAXIMUM 10.
            """, workbook: book, sheetID: 1)
        XCTAssertNil(result.issue)
        let plan = try XCTUnwrap(result.reports.first?.demonstrationTestPlan)
        let row = try XCTUnwrap(plan.rows.first)
        XCTAssertEqual(row.sampleSize, 3)
        XCTAssertEqual(try XCTUnwrap(row.time), 998.9055314425693, accuracy: 1e-8)
        XCTAssertEqual(try XCTUnwrap(row.confidence), 0.95, accuracy: 1e-12)
        let ratioFour = row.curve.first { $0.improvement == 4 }
        XCTAssertEqual(try XCTUnwrap(ratioFour?.passing), 0.6101127186647731, accuracy: 1e-12)
        let project = SigmaProject(workbook: result.workbook, runs: result.reports)
        XCTAssertEqual(try SigmaProject.decode(project.encode()), project)
    }

    func testCombustorCriterionBothWaysAndIntegerMinimum() throws {
        let book = Workbook(name: sheet.name, sheets: [sheet])
        let result = try SessionCommands.execute("""
            DTESTPLAN 0 1 2;
              PTILE 1;
              TIME 2000;
              TTIME 2000;
              EXPONENTIAL.
            DTESTPLAN 1;
              RELIABILITY .99;
              TIME 2000;
              TTIME 2000;
              EXPONENTIAL.
            """, workbook: book, sheetID: 1)
        XCTAssertNil(result.issue)
        let plan = try XCTUnwrap(result.reports.first?.demonstrationTestPlan)
        let alternate = try XCTUnwrap(result.reports.last?.demonstrationTestPlan)
        XCTAssertEqual(plan.rows.map(\.sampleSize), [299, 473, 628])
        XCTAssertEqual(alternate.rows.first?.sampleSize, 473)
        XCTAssertEqual(try XCTUnwrap(plan.rows[1].confidence), 0.9502024611801512, accuracy: 1e-12)
        XCTAssertEqual(try XCTUnwrap(alternate.rows.first?.confidence), 0.9502024611801512, accuracy: 1e-12)
        XCTAssertTrue(plan.rows.allSatisfy { $0.curve.isEmpty })

        var options = DemonstrationTestPlan.Options()
        options.distribution = .exponential
        options.confidence = 0.875
        let exact = try DemonstrationTestPlan.run(goal: .reliability(probability: 0.5, time: 1), maxFailures: [0],
                                                  request: .testingTimes([1]), options: options)
        XCTAssertEqual(exact.rows.first?.sampleSize, 3)
        XCTAssertEqual(try XCTUnwrap(exact.rows.first?.confidence), 0.875, accuracy: 1e-15)
    }

    func testImprovementInReliabilityAndMeanTimeAcrossDistributions() throws {
        var options = DemonstrationTestPlan.Options()
        options.distribution = .exponential
        options.showGraph = true
        options.xMinimum = 1
        options.xMaximum = 1.01
        let run = try DemonstrationTestPlan.run(goal: .reliability(probability: 0.99, time: 2000), maxFailures: [1],
                                                request: .testingTimes([2000]), options: options)
        let points = try XCTUnwrap(run.rows.first?.curve)
        let middle = try XCTUnwrap(points.first { abs($0.improvement - 1.005) < 1e-12 })
        XCTAssertEqual(middle.passing, 0.3101501641836709, accuracy: 1e-10)
        XCTAssertEqual(run.graphDomain, 1...1.01)
        XCTAssertEqual(points.first?.improvement, 1)
        XCTAssertGreaterThan(try XCTUnwrap(points.last?.passing), 0.998)

        let targets: [(DemonstrationTestPlan.Distribution, Double, Double)] = [
            (.weibull, 1, 1000), (.exponential, 1, 1000), (.normal, 100, 1000),
            (.smallestExtreme, 100, 1057.7215664901533), (.lognormal, 0.5, 6.782755278982137),
            (.logistic, 100, 1000), (.loglogistic, 0.5, 6.456172573692682)
        ]
        for (distribution, assumed, parameter) in targets {
            var options = DemonstrationTestPlan.Options()
            options.distribution = distribution
            options.assumedParameter = assumed
            let result = try DemonstrationTestPlan.run(goal: .meanTime(1000), maxFailures: [0, 1],
                                                        request: .sampleSizes([20]), options: options)
            XCTAssertEqual(result.targetParameter, parameter, accuracy: 1e-9)
            for row in result.rows {
                XCTAssertEqual(try XCTUnwrap(row.confidence), 0.95, accuracy: 1e-12)
            }
        }
    }

    func testMixedFeasibilityAndInvalidGraphRange() throws {
        let book = Workbook(name: sheet.name, sheets: [sheet])
        let mixed = try SessionCommands.execute("""
            DTESTPLAN 0 1;
              SCLOCATION 1000;
              WEIBULL;
              SHSCALE 1.3;
              SAMPLE 1 3;
              GPOPGRAPH;
              OVMAXFAILURES.
            """, workbook: book, sheetID: 1)
        XCTAssertNil(mixed.issue)
        let plan = try XCTUnwrap(mixed.reports.first?.demonstrationTestPlan)
        XCTAssertEqual(plan.rows.map(\.sampleSize), [1, 3, 1, 3])
        XCTAssertNil(plan.rows[2].time)
        XCTAssertEqual(try XCTUnwrap(plan.rows[3].time), 1704.2877586334178, accuracy: 1e-7)
        XCTAssertTrue(plan.options.overlayFailures)
        let rejected = try SessionCommands.execute("""
            DTESTPLAN 0;
              SCLOCATION 1000;
              SAMPLE 3;
              WEIBULL;
              SHSCALE 1.3;
              GPOPGRAPH;
              XMINIMUM 9;
              XMAXIMUM 2.
            """, workbook: book, sheetID: 1)
        XCTAssertNotNil(rejected.issue)
        XCTAssertEqual(rejected.workbook, book)
    }
}
