import Foundation
import XCTest
@testable import SigmaCore

final class ParametricGrowthTests: XCTestCase {
    private func airConditioners() throws -> Workbook {
        let root = ProcessInfo.processInfo.environment["MINITAB_RELIABILITY_SAMPLES_ROOT"]
            ?? NSHomeDirectory() + "/Documents/REA/Minitab-22/20261125-analysis-components"
        let sample = URL(fileURLWithPath: root, isDirectory: true)
            .appendingPathComponent("repairable-systems/AirConditionerReliability.MWX")
        guard FileManager.default.fileExists(atPath: sample.path) else {
            throw XCTSkip("Provide the AirConditionerReliability sample.")
        }
        return try WorkbookReading.read(sample)
    }

    func testAirConditionerModelThroughSessionAndSavedProject() throws {
        let book = try airConditioners()
        let sheet = try XCTUnwrap(book.sheets.first)
        let result = try SessionCommands.execute("""
            PGROWTH 'Failure';
              SYSTEM 'System';
              PARAMETERS C3;
              SSEPARAMETERS C4;
              CLPARAMETERS C5 C6;
              MCF C7;
              ROCOF C8;
              GMCFPLOT;
              CI.
            """, workbook: book, sheetID: sheet.id)
        guard result.issue == nil else { return XCTFail(result.issue ?? "") }
        XCTAssertEqual(result.reports.count, 1)
        func stored(_ id: String, _ row: Int) throws -> Double {
            let column = try XCTUnwrap(result.worksheet.columns.first { $0.id == id })
            return try XCTUnwrap(column.values[row].number)
        }
        XCTAssertEqual(try stored("C3", 0), 1.1080336851, accuracy: 1e-8)
        XCTAssertEqual(try stored("C3", 1), 128.7626503456, accuracy: 1e-6)
        XCTAssertEqual(try stored("C4", 0), 0.0669675328, accuracy: 1e-8)
        XCTAssertEqual(try stored("C4", 1), 22.4893367217, accuracy: 1e-6)
        XCTAssertEqual(try stored("C5", 0), 0.9842556045, accuracy: 1e-8)
        XCTAssertEqual(try stored("C6", 1), 181.3253271577, accuracy: 1e-6)
        let time = try XCTUnwrap(sheet.columns.first { $0.name == "Failure" }?.values.first?.number)
        let mcf = pow(time / 128.7626503456, 1.1080336851)
        XCTAssertEqual(try stored("C7", 0), mcf, accuracy: 1e-8)
        XCTAssertEqual(try stored("C8", 0), 1.1080336851 * mcf / time, accuracy: 1e-8)
        let report = try XCTUnwrap(result.reports.first?.parametricGrowth)
        let curve = try XCTUnwrap(report.curves.first)
        XCTAssertEqual(curve.units.count, 13)
        XCTAssertEqual(curve.units.reduce(0) { $0 + $1.failures }, 213)
        let published: [(String, Double, Double)] = [
            ("MIL-Hdbk-189 · TTT", 378.1702403, 0.10712249),
            ("MIL-Hdbk-189 · объединённый", 378.2812977, 0.44812433),
            ("Лаплас · TTT", 0.8629334, 0.38817409),
            ("Лаплас · объединённый", -0.4011965, 0.68827542),
            ("Андерсон — Дарлинг", 0.9418591, 0.38916806),
            ("Равенство форм", 10.8846007, 0.53883352)
        ]
        XCTAssertEqual(curve.tests.count, published.count)
        for (name, statistic, p) in published {
            let actual = try XCTUnwrap(curve.tests.first { $0.name == name })
            XCTAssertEqual(actual.statistic, statistic, accuracy: 1e-6)
            XCTAssertEqual(actual.p, p, accuracy: 1e-7)
        }
        let project = SigmaProject(workbook: result.workbook, runs: result.reports)
        XCTAssertEqual(try SigmaProject.decode(project.encode()), project)
    }

    func testAlternativeEstimatorsOnPublishedSample() throws {
        let book = try airConditioners()
        let sheet = try XCTUnwrap(book.sheets.first)
        let system = try XCTUnwrap(sheet.columns.first { $0.name == "System" })
        let failure = try XCTUnwrap(sheet.columns.first { $0.name == "Failure" })
        let input = ParametricGrowth.Input(start: failure, system: system)
        var options = ParametricGrowth.Options()
        options.method = .conditional
        let conditional = try XCTUnwrap(ParametricGrowth.run([input], options: options).curves.first?.model)
        XCTAssertEqual(conditional.shape.value, 1.0574141584, accuracy: 1e-9)
        XCTAssertEqual(conditional.scale.value, 113.5069903213, accuracy: 1e-7)
        XCTAssertEqual(try XCTUnwrap(conditional.shape.standardError), 0.0755247759, accuracy: 1e-9)
        XCTAssertNil(conditional.scale.standardError)
        options.method = .leastSquares
        let leastSquares = try XCTUnwrap(ParametricGrowth.run([input], options: options).curves.first?.model)
        XCTAssertEqual(leastSquares.shape.value, 0.8851442017, accuracy: 1e-8)
        XCTAssertEqual(leastSquares.scale.value, 68.1355230245, accuracy: 1e-6)
        XCTAssertNil(leastSquares.shape.standardError)
    }

    func testIntervalLikelihoodCountsAndZeroFailureWindow() throws {
        func column(_ name: String, _ values: [Double?]) -> Column {
            Column(id: name, name: name, kind: .numeric, values: values.map { $0.map(Cell.number) ?? .missing })
        }
        let input = ParametricGrowth.Input(start: column("Начало", [0, 1, 2, 3, 4]),
                                          end: column("Конец", [1, 2, 3, 4, nil]),
                                          cost: column("Отказы", [1, 0, 4, 7, 0]))
        var options = ParametricGrowth.Options()
        options.showSteps = true
        let curve = try XCTUnwrap(ParametricGrowth.run([input], options: options).curves.first)
        XCTAssertEqual(curve.model.shape.value, 2.6953138993, accuracy: 1e-7)
        XCTAssertEqual(curve.model.scale.value, 1.5909931749, accuracy: 1e-7)
        XCTAssertEqual(curve.units.first?.failures, 12)
        XCTAssertEqual(curve.units.first?.timeTruncated, true)
        XCTAssertEqual(curve.empirical.count, 12)
        XCTAssertEqual(curve.empirical.last?.y, 12)
        XCTAssertEqual(curve.tests.map(\.name), ["MIL-Hdbk-189"])
        XCTAssertGreaterThan(curve.model.steps.count, 1)
        options.fixedShape = 1
        options.data.side = .lower
        let poisson = try XCTUnwrap(ParametricGrowth.run([input], options: options).curves.first?.model)
        XCTAssertEqual(poisson.scale.value, 1.0 / 3, accuracy: 1e-10)
        XCTAssertEqual(try XCTUnwrap(poisson.scale.standardError), 1 / (3 * sqrt(12)), accuracy: 1e-10)
        XCTAssertEqual(try XCTUnwrap(poisson.prediction(at: 4, options: options)?.rate?.value), 3, accuracy: 1e-10)
        XCTAssertNil(poisson.scale.upper)
    }
}
