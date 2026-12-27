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

    func testLegacySurvivalFallbackAndContradictoryTails() throws {
        let workbook = try published("WindshieldStress.MWX")
        let sheet = try XCTUnwrap(workbook.sheets.first)
        let command = "PROBIT C3 C2 = C1;\nST;\nNORMAL;\nNAPPROXIMATION;\nSTRESS 1700."
        let result = try SessionCommands.execute(command, workbook: workbook, sheetID: sheet.id)
        let report = try XCTUnwrap(result.reports.first?.probit)
        let point = try XCTUnwrap(report.groups.first?.probabilities.first)
        XCTAssertGreaterThan(point.survival.value, 0)
        XCTAssertGreaterThan(try XCTUnwrap(point.survival.upper), point.survival.value)
        let data = try JSONEncoder().encode(report)
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        var groups = try XCTUnwrap(object["groups"] as? [[String: Any]])
        var rows = try XCTUnwrap(groups[0]["probabilities"] as? [[String: Any]])
        func read(_ row: [String: Any]) throws -> Probit.Result {
            groups[0]["probabilities"] = [row]
            object["groups"] = groups
            let decoded = try JSONDecoder().decode(Probit.Result.self, from: JSONSerialization.data(withJSONObject: object))
            try decoded.validate()
            return decoded
        }
        for field in ["survivalValue", "survivalLower", "survivalUpper"] {
            var damaged = rows[0]
            damaged[field] = 0.25
            XCTAssertThrowsError(try read(damaged))
            rows[0].removeValue(forKey: field)
        }
        let old = try read(rows[0]).groups[0].probabilities[0]
        XCTAssertEqual(old.survival.value, 1 - old.failure.value)
        XCTAssertEqual(old.survival.lower, old.failure.upper.map { 1 - $0 })
        XCTAssertEqual(old.survival.upper, old.failure.lower.map { 1 - $0 })
    }

    func testSurvivalTailsAndOneSidedLimitsSurviveExport() throws {
        let workbook = try published("WindshieldStress.MWX")
        let sheet = try XCTUnwrap(workbook.sheets.first)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: url) }
        for side in ["TWOCI", "LOWCI", "UPCI"] {
            let limits = side == "TWOCI" ? "C5 C6" : "C5"
            let result = try SessionCommands.execute("""
                PROBIT C3 C2 = C1;
                  ST;
                  NORMAL;
                  \(side);
                  STRESS 1700;
                  SURVPROBABILITY C4;
                  CLSURVPROBABILITY \(limits).
                """, workbook: workbook, sheetID: sheet.id)
            XCTAssertNil(result.issue)
            let report = try XCTUnwrap(result.reports.first?.probit)
            let row = try XCTUnwrap(report.groups.first?.probabilities.first)
            let eta = report.coefficients[0].estimate + report.coefficients[1].estimate * row.stress
            let expected = 0.5 * erfc(eta / sqrt(2))
            XCTAssertGreaterThan(expected, 0)
            XCTAssertEqual(row.failure.value, 1)
            XCTAssertEqual(row.survival.value / expected, 1, accuracy: 1e-12)
            XCTAssertGreaterThan(try XCTUnwrap(row.survival.lower), 0)
            XCTAssertEqual(result.worksheet.columns.first { $0.id == "C4" }?.values.first?.number, row.survival.value)
            let bound = side == "UPCI" ? row.survival.upper : row.survival.lower
            XCTAssertEqual(result.worksheet.columns.first { $0.id == "C5" }?.values.first?.number, bound)
            let cells = try XCTUnwrap(report.exportTables.last?.rows.first)
            XCTAssertEqual(cells[1].number, row.survival.value)
            XCTAssertEqual(cells[3].number, side == "UPCI" ? nil : row.survival.lower)
            XCTAssertEqual(cells[4].number, side == "LOWCI" ? nil : row.survival.upper)
            let project = SigmaProject(workbook: result.workbook, runs: result.reports)
            XCTAssertEqual(try SigmaProject.decode(project.encode()).runs.first?.probit, report)
            try MinitabProjectWriting.encode(project).write(to: url)
            XCTAssertEqual(try WorkbookReading.openProject(url).runs.first?.probit, report)
        }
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
        options.stresses = [3, 14]
        let estimated = try Probit.run(.init(response: events, counts: trial, stress: stress), options: options)
        XCTAssertEqual(estimated.natural.value, 0.11999449, accuracy: 5e-6)
        XCTAssertGreaterThan(try XCTUnwrap(estimated.natural.standardError), 0)
        XCTAssertEqual(estimated.coefficients[0].estimate, -3.00182958, accuracy: 0.00005)
        XCTAssertNil(estimated.groups[0].percentiles.first?.estimate)
        let eta = estimated.coefficients[0].estimate + 14 * estimated.coefficients[1].estimate
        let expected = (1 - estimated.natural.value) * 0.5 * erfc(eta / sqrt(2))
        XCTAssertEqual(estimated.groups[0].probabilities[1].survival.value / expected, 1, accuracy: 1e-12)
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
