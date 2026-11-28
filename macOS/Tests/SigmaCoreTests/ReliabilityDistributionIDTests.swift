import Foundation
import XCTest
@testable import SigmaCore

final class ReliabilityDistributionIDTests: XCTestCase {
    func testRightCensoredCommandUsesTotalTimeAtRisk() throws {
        let sheet = Worksheet(id: 1, name: "Наработка", rowCount: 4, columns: [
            Column(id: "C1", name: "Время", kind: .numeric, values: [1, 2, 2, 4].map(Cell.number)),
            Column(id: "C2", name: "Событие", kind: .numeric, values: [1, 0, 1, 0].map(Cell.number)),
        ])
        let outcome = try SessionCommands.execute("""
            RDIDENTIFICATION C1;
              CENSOR C2;
              CVALUE 0;
              EXPONENTIAL.
            """,
            workbook: Workbook(name: sheet.name, sheets: [sheet]), sheetID: sheet.id)
        XCTAssertNil(outcome.issue)
        XCTAssertEqual(outcome.reports.count, 1)
        let report = try XCTUnwrap(outcome.reports.first?.reliabilityDistributionID)
        let sample = try XCTUnwrap(report.samples.first)
        XCTAssertEqual(sample.failures, 2)
        XCTAssertEqual(sample.censored, 2)
        XCTAssertEqual(try XCTUnwrap(sample.candidates.first?.parameters.first), 4.5, accuracy: 1e-12)
    }

    func testPublishedWindingsDistributionsAndIntervals() throws {
        let folder = ProcessInfo.processInfo.environment["MINITAB_RELIABILITY_ID_SAMPLES"]
            ?? NSHomeDirectory() + "/Documents/REA/Minitab-22/20261125-analysis-components/right-censored-distribution-id"
        let url = URL(fileURLWithPath: folder).appendingPathComponent("EngineWindingReliability.MWX")
        guard FileManager.default.fileExists(atPath: url.path) else { throw XCTSkip("Provide EngineWindingReliability.MWX.") }
        let book = try WorkbookReading.read(url)
        let sheet = try XCTUnwrap(book.sheets.first)
        let result = try SessionCommands.execute("""
            RDIDENTIFICATION C1;
              CENSOR C2;
              CVALUE 0;
              WEIBULL;
              LNORMAL;
              LLOGISTIC;
              EXPONENTIAL.
            """, workbook: book, sheetID: sheet.id)
        XCTAssertNil(result.issue)
        let report = try XCTUnwrap(result.reports.first?.reliabilityDistributionID)
        let sample = try XCTUnwrap(report.samples.first)
        XCTAssertEqual(sample.failures, 37)
        XCTAssertEqual(sample.censored, 13)
        let expected = [(68.204, 62.6158, 4.62515, 64.9829),
                        (67.800, 59.8995, 4.31085, 67.4153),
                        (67.721, 58.6087, 4.07051, 66.9996),
                        (70.871, 55.8452, 9.18089, 80.5676)]
        for (candidate, truth) in zip(sample.candidates, expected) {
            XCTAssertNil(candidate.issue)
            XCTAssertEqual(try XCTUnwrap(candidate.statistic), truth.0, accuracy: 0.0005)
            let median = try XCTUnwrap(candidate.percentiles.last.flatMap { $0 })
            XCTAssertEqual(median.value, truth.1, accuracy: 0.00015)
            XCTAssertEqual(try XCTUnwrap(median.standardError), truth.2, accuracy: 0.00015)
            XCTAssertEqual(try XCTUnwrap(candidate.meanTime?.value), truth.3, accuracy: 0.00015)
        }
        let median = try XCTUnwrap(sample.candidates.first?.percentiles.last.flatMap { $0 })
        XCTAssertEqual(try XCTUnwrap(median.lower), 54.1763, accuracy: 0.00015)
        XCTAssertEqual(try XCTUnwrap(median.upper), 72.3700, accuracy: 0.00015)
        let project = SigmaProject(workbook: result.workbook, runs: result.reports)
        XCTAssertEqual(try SigmaProject.decode(project.encode()), project)
    }

    func testGroupedFrequenciesAndCutoffsWithCensoringAliases() throws {
        let sheet = Worksheet(id: 1, name: "Ресурс", rowCount: 6, columns: [
            Column(id: "C1", name: "Время", kind: .numeric, values: [1, 3, 2, 4, 5, 6].map(Cell.number)),
            Column(id: "C2", name: "Статус", kind: .text, values: ["отказ", "снят", "отказ", "снят", "отказ", "снят"].map(Cell.text)),
            Column(id: "C3", name: "Группа", kind: .text, values: ["А", "А", "А", "Б", "Б", "Б"].map(Cell.text)),
            Column(id: "C4", name: "Частота", kind: .numeric, values: [2, 1, 1, 3, 1, 2].map(Cell.number)),
        ])
        let result = try SessionCommands.execute("""
            RDIDENTIFICATION C1;
              BY C3;
              CENSOR C2;
              CVALUE "снят";
              FREQUENCY C4;
              MAXPT;
              HJ;
              EXPONENTIAL.
            RDIDENTIFICATION C1;
              UPTIME 4;
              MKM;
              AVEPTS;
              EXPONENTIAL.
            RDIDENTIFICATION C1;
              UPFAIL 3;
              KM;
              ALLPTS;
              EXPONENTIAL.
            """, workbook: Workbook(name: sheet.name, sheets: [sheet]), sheetID: sheet.id)
        XCTAssertNil(result.issue)
        let reports = result.reports.compactMap(\.reliabilityDistributionID)
        XCTAssertEqual(reports.count, 3)
        let strata = try XCTUnwrap(reports.first?.samples)
        XCTAssertEqual(strata.map(\.name), ["А", "Б"])
        XCTAssertEqual(strata.map(\.failures), [3, 1])
        XCTAssertEqual(strata.map(\.censored), [1, 5])
        XCTAssertEqual(strata.map { $0.points.count }, [2, 1])
        let means = strata.compactMap { $0.candidates.first?.meanTime?.value }
        XCTAssertEqual(means.first ?? 0, 7.0 / 3, accuracy: 1e-12)
        XCTAssertEqual(means.last ?? 0, 29, accuracy: 1e-12)
        XCTAssertEqual(reports.dropFirst().compactMap { $0.samples.first?.failures }, [3, 2])
        let cutoff = reports.dropFirst().compactMap { $0.samples.first?.candidates.first?.meanTime?.value }
        XCTAssertEqual(cutoff.first ?? 0, 6, accuracy: 1e-12)
        XCTAssertEqual(cutoff.last ?? 0, 7.5, accuracy: 1e-12)
    }
}
