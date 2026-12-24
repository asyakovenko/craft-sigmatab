import Foundation
import XCTest
@testable import SigmaCore

final class ProbitTests: XCTestCase {
    private func published(_ name: String) throws -> Workbook {
        let path = ProcessInfo.processInfo.environment["MINITAB_PROBIT_SAMPLES"]
            ?? NSHomeDirectory() + "/Documents/REA/Minitab-22/20261125-analysis-components/probit-analysis"
        let input = URL(fileURLWithPath: path).appendingPathComponent(name)
        guard FileManager.default.fileExists(atPath: input.path) else { throw XCTSkip("Provide \(name).") }
        return try WorkbookReading.read(input)
    }

    func testBriefZeroRetainsProbitCoefficients() throws {
        let book = try published("WindshieldStress.MWX")
        let id = try XCTUnwrap(book.sheets.first?.id)
        let command = "PROBIT C3 C2 = C1;\nST;\nNORMAL;\nCOEFFICIENT C9."
        let normal = try SessionCommands.execute(command, workbook: book, sheetID: id)
        let quiet = try SessionCommands.execute("BRIEF 0.\n" + command, workbook: book, sheetID: id)
        XCTAssertNil(normal.issue)
        XCTAssertNil(quiet.issue)
        XCTAssertFalse(normal.reports.isEmpty)
        let model = try XCTUnwrap(quiet.reports.first?.probit)
        XCTAssertEqual(model.options.brief, 0)
        XCTAssertEqual(model.options.graphs, [.probability])
        XCTAssertFalse(try XCTUnwrap(model.groups.first).graph.isEmpty)
        let coefficients = try XCTUnwrap(quiet.worksheet.columns.first { $0.id == "C9" }).sampleNumbers
        XCTAssertEqual(try XCTUnwrap(coefficients[0]), -6.20375705, accuracy: 1e-7)
        XCTAssertEqual(try XCTUnwrap(coefficients[1]), 0.00895958533, accuracy: 1e-9)
        XCTAssertNotEqual(normal.workbook, book)
        XCTAssertEqual(quiet.workbook, normal.workbook)
    }

    func testPublishedNormalModelAndFiducialPercentilesThroughSession() throws {
        let workbook = try published("WindshieldStress.MWX")
        let sheet = try XCTUnwrap(workbook.sheets.first)
        let result = try SessionCommands.execute("""
            PROBIT C3 C2 = C1;
              ST;
              NORMAL;
              PPERCENT C4;
              PERCENTILE C5;
              SEPERCENTILE C6;
              CLPERCENTILE C7 C8;
              COEFFICIENT C9;
              SECOEFFICIENT C10;
              LOGLIKELIHOOD K1.
            """, workbook: workbook, sheetID: sheet.id)
        guard result.issue == nil else { return XCTFail(result.issue ?? "") }
        func column(_ id: String) throws -> [Double?] {
            try XCTUnwrap(result.worksheet.columns.first { $0.id == id }).sampleNumbers
        }
        let percents = try column("C4")
        XCTAssertEqual(percents.count, 27)
        let first = try XCTUnwrap(percents.firstIndex(of: 1))
        let median = try XCTUnwrap(percents.firstIndex(of: 50))
        XCTAssertEqual(try XCTUnwrap(column("C5")[first]), 432.7665888, accuracy: 0.0001)
        XCTAssertEqual(try XCTUnwrap(column("C6")[first]), 45.8542, accuracy: 0.00005)
        XCTAssertEqual(try XCTUnwrap(column("C7")[first]), 300.019, accuracy: 0.0005)
        XCTAssertEqual(try XCTUnwrap(column("C8")[median]), 733.152, accuracy: 0.0005)
        XCTAssertEqual(try XCTUnwrap(column("C9")[0]), -6.20375705, accuracy: 1e-7)
        XCTAssertEqual(try XCTUnwrap(column("C9")[1]), 0.00895958533, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(column("C10")[0]), 1.065645165, accuracy: 1e-7)
        let project = SigmaProject(workbook: result.workbook, runs: result.reports)
        XCTAssertEqual(result.reports.count, 1)
        XCTAssertFalse(project.isOutdated(try XCTUnwrap(result.reports.first)))
        XCTAssertEqual(try SigmaProject.decode(project.encode()), project)
        let overwritten = try SessionCommands.execute("""
            PROBIT C3 C2=C1;
              NATRESPONSE K1;
              COEFFICIENT C11.
            """, workbook: result.workbook, sheetID: sheet.id)
        XCTAssertNil(overwritten.issue)
        let updated = SigmaProject(workbook: overwritten.workbook, runs: result.reports)
        XCTAssertTrue(updated.isOutdated(try XCTUnwrap(result.reports.first)))
    }

    func testPublishedWeibullFactorScoreAndProbabilityLimitsThroughSession() throws {
        let workbook = try published("LightBulbVoltage.csv")
        let sheet = try XCTUnwrap(workbook.sheets.first)
        let result = try SessionCommands.execute("""
            PROBIT C1 C2=C3 C4;
              ST;
              WEIBULL;
              STRESS 117;
              SURVPROBABILITY C5 C6;
              CLSURVPROBABILITY C7 C8 C9 C10;
              VCCOEFFICIENT M1;
              LOGLIKELIHOOD K1.
            """, workbook: workbook, sheetID: sheet.id)
        guard result.issue == nil else { return XCTFail(result.issue ?? "") }
        let report = try XCTUnwrap(result.reports.first?.probit)
        XCTAssertEqual(report.groups.map(\.label), ["A", "B"])
        XCTAssertEqual(report.events, 192)
        XCTAssertEqual(report.coefficients[0].estimate, -97.01903072, accuracy: 1e-6)
        XCTAssertEqual(report.coefficients[1].estimate, 20.01918791, accuracy: 1e-6)
        XCTAssertEqual(report.coefficients[2].estimate, 0.17936755, accuracy: 1e-7)
        let slopes = try XCTUnwrap(report.tests.first { $0.name == "Равенство наклонов" })
        XCTAssertEqual(slopes.statistic, 0.258462875, accuracy: 1e-7)
        XCTAssertEqual(try XCTUnwrap(report.groups[1].potency?.value), 0.991080238, accuracy: 1e-8)
        XCTAssertEqual(try XCTUnwrap(report.groups[1].potency?.lower), 0.97536258, accuracy: 1e-7)
        XCTAssertEqual(try XCTUnwrap(report.groups[1].potency?.upper), 1.00678395, accuracy: 1e-7)
        func first(_ id: String) throws -> Double {
            try XCTUnwrap(result.worksheet.columns.first { $0.id == id }?.values.first?.number)
        }
        XCTAssertEqual(try first("C5"), 0.830607993, accuracy: 1e-7)
        XCTAssertEqual(try first("C6"), 0.800867428, accuracy: 1e-7)
        XCTAssertEqual(try first("C7"), 0.780679, accuracy: 1e-6)
        XCTAssertEqual(try first("C8"), 0.878549, accuracy: 1e-6)
        XCTAssertEqual(try first("C9"), 0.745980, accuracy: 1e-6)
        XCTAssertEqual(try first("C10"), 0.854567, accuracy: 1e-6)
        XCTAssertEqual(try XCTUnwrap(result.worksheet.constants?[1]?.value), -214.21252485, accuracy: 1e-7)
        XCTAssertEqual(try report.covarianceColumns().count, 3)
    }

    func testEstimatesNaturalResponseAndRecodesGroupedFrequencyInput() throws {
        let x = Array(-1...6).map(Double.init)
        let y = [120.0, 121, 140, 260, 560, 860, 980, 999]
        func numeric(_ id: String, _ values: [Double]) -> Column {
            Column(id: id, name: id, kind: .numeric, values: values.map(Cell.number))
        }
        let events = numeric("C1", y), trial = numeric("C2", Array(repeating: 1_000, count: x.count)), stress = numeric("C3", x)
        var options = Probit.Options()
        options.estimateNatural = true
        options.natural = 0.1
        options.stresses = [3]
        let estimated = try Probit.run(.init(response: events, counts: trial, stress: stress), options: options)
        XCTAssertEqual(estimated.natural.value, 0.11999449, accuracy: 5e-6)
        XCTAssertGreaterThan(try XCTUnwrap(estimated.natural.standardError), 0)
        XCTAssertEqual(estimated.coefficients[0].estimate, -3.00182958, accuracy: 0.00005)
        XCTAssertNil(estimated.groups[0].percentiles.first?.estimate)
        options.estimateNatural = false
        options.natural = 0.12
        let grouped = try Probit.run(.init(response: events, counts: trial, stress: stress), options: options)
        options.format = .frequency
        options.event = .text("Да")
        let binary = Column(id: "C4", name: "Событие", kind: .text,
                            values: Array(repeating: [Cell.text("Да"), .text("Нет")], count: x.count).flatMap { $0 })
        let frequency = numeric("C5", y.flatMap { [$0, 1_000 - $0] })
        let duplicatedStress = numeric("C6", x.flatMap { [$0, $0] })
        let recoded = try Probit.run(.init(response: binary, counts: frequency, stress: duplicatedStress), options: options)
        XCTAssertEqual(recoded.coefficients.map(\.estimate), grouped.coefficients.map(\.estimate))
        XCTAssertEqual(recoded.tests, grouped.tests)
        XCTAssertEqual(try recoded.columns(for: .event).first?.sampleNumbers.count, 16)
    }
}
