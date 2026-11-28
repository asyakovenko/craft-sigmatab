import Foundation
import XCTest
@testable import SigmaCore

final class AcceleratedLifeTests: XCTestCase {
    func testPublishedArrheniusModelAndGraphSubcommands() throws {
        let folder = ProcessInfo.processInfo.environment["MINITAB_ACCELERATED_LIFE_SAMPLES"]
            ?? NSHomeDirectory() + "/Documents/REA/Minitab-22/20261125-analysis-components/accelerated-life-testing"
        let url = URL(fileURLWithPath: folder).appendingPathComponent("CurrentLeakage.MWX")
        guard FileManager.default.fileExists(atPath: url.path) else { throw XCTSkip("Provide CurrentLeakage.MWX.") }
        let workbook = try WorkbookReading.read(url)
        let execution = try SessionCommands.execute("""
            LREGRESSION C1 C2=C4;
              SEND;
              FREQUENCY C3;
              ARRHENIUS;
              WEIBULL;
              ESTIMATE C5;
              PTILES 5;
              PERCENTILE C6;
              SEPERCENTILE C7;
              CLPERCENTILE C8 C9;
              RPLOT;
              PTILES 5 50;
              DVALUE 55;
              ONECI;
              PFAILURES;
              AFPPLOT;
              ONECI;
              AIPPLOT.
            """, workbook: workbook, sheetID: workbook.sheets[0].id)
        guard execution.issue == nil else { return XCTFail(execution.issue ?? "") }
        let result = try XCTUnwrap(execution.reports.first?.lifeRegression)
        XCTAssertEqual(result.excluded, 3)
        XCTAssertEqual(result.counts.right, 95)
        XCTAssertEqual(result.counts.interval, 58)
        XCTAssertEqual(result.coefficients[1].estimate.value, 0.755404611335, accuracy: 1e-9)
        XCTAssertEqual(result.logLikelihood, -191.130480119770, accuracy: 1e-8)
        XCTAssertEqual(result.percentiles.map(\.at), [5, 5])
        XCTAssertEqual(try XCTUnwrap(result.percentiles.first?.estimate.value), 759.8821301064, accuracy: 1e-6)
        XCTAssertEqual(try XCTUnwrap(result.percentiles.last?.estimate.lower), 17.589726254, accuracy: 1e-6)
        let plots = try XCTUnwrap(result.accelerationPlots)
        let panel = try XCTUnwrap(plots.relation.first)
        XCTAssertEqual(panel.design, 55)
        XCTAssertEqual(panel.curves.map(\.percent), [5, 50])
        let designPoint = try XCTUnwrap(panel.curves.first?.points.first { $0.at == 55 })
        XCTAssertEqual(designPoint.estimate, result.percentiles.first?.estimate)
        XCTAssertTrue(panel.curves.last?.points.allSatisfy { $0.estimate.lower == nil } ?? false)
        XCTAssertTrue(panel.failures.contains { $0.stress == 125 && $0.time == 3 && $0.frequency == 1 })
        XCTAssertEqual(panel.failures.reduce(0) { $0 + $1.frequency }, 58)
        let pooled = plots.fitted
        XCTAssertEqual(pooled.count, 4)
        XCTAssertEqual(pooled.filter(\.atDesign).map(\.profile), [[.number(55)]])
        let referenceScales = [136.7461732747, 37.2394771381, 11.7251289783, 14982.1399022781]
        for (series, scale) in zip(pooled, referenceScales) {
            XCTAssertEqual(exp(try XCTUnwrap(series.location)), scale, accuracy: 1e-6)
            XCTAssertEqual(1 / (try XCTUnwrap(series.scale)), 0.9962248180385, accuracy: 1e-8)
            XCTAssertEqual(series.curve.allSatisfy { $0.estimate.lower != nil }, series.atDesign)
        }
        for (series, statistic) in zip(pooled.prefix(3), [89.654, 77.746, 15.354]) {
            XCTAssertEqual(try XCTUnwrap(series.statistic), statistic, accuracy: 0.0005)
        }
        XCTAssertEqual(plots.individual.count, 3)
        for (series, statistic) in zip(plots.individual, [89.651, 77.769, 15.300]) {
            XCTAssertNil(series.issue)
            XCTAssertEqual(try XCTUnwrap(series.statistic), statistic, accuracy: 0.0005)
        }
        XCTAssertEqual(try XCTUnwrap(result.adjustedAndersonDarling), 36.952, accuracy: 0.0005)
        let project = SigmaProject(workbook: execution.workbook, runs: execution.reports)
        XCTAssertFalse(project.isOutdated(try XCTUnwrap(project.runs.first)))
        XCTAssertEqual(try SigmaProject.decode(project.encode()), project)
    }

    func testSecondStressUsesItsOwnTransform() throws {
        let count = 18
        let primary = (0..<count).map { 90.0 + 20 * Double($0 % 3) }
        let secondary = (0..<count).map { 1.0 + Double(($0 / 3) % 3) }
        let reciprocal = primary.map { 11604.83 / ($0 + 273.16) }
        let errors = [0.1, 0.3, -0.2, 0.15, -0.25, 0.2]
        let times = (0..<count).map { exp(-8 + 0.4 * reciprocal[$0] + 0.1 * secondary[$0] + errors[$0 % errors.count]) }
        func column(_ id: String, _ values: [Double]) -> Column {
            Column(id: id, name: id, kind: .numeric, values: values.map(Cell.number))
        }
        let response = column("C1", times), stress = column("C3", secondary)
        var options = LifeRegression.Options()
        options.distribution = .lognormal
        options.graphs = []
        options.percents = [5]
        options.profiles = [[.number(reciprocal[0]), .number(2)]]
        let transformed = try LifeRegression.run(.init(response: response, predictors: [column("C2", reciprocal), stress]),
                                                 options: options)
        var specialized = LifeRegression.Acceleration()
        specialized.specializedAnalysis = true
        specialized.relationships["C3"] = .linear
        options.acceleration = specialized
        options.relationship = .arrhenius
        options.profiles = [[.number(primary[0]), .number(2)]]
        let native = try LifeRegression.run(.init(response: response, predictors: [column("C2", primary), stress]), options: options)
        XCTAssertEqual(native.coefficients, transformed.coefficients)
        XCTAssertEqual(native.percentiles[0].estimate, transformed.percentiles[0].estimate)
    }

}
