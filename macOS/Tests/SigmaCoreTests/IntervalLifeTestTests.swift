import Foundation
import XCTest
@testable import SigmaCore

final class IntervalLifeTestTests: XCTestCase {
    func testPublishedMufflersAndPumpsThroughLTable() throws {
        let root = ProcessInfo.processInfo.environment["MINITAB_RELIABILITY_SAMPLES_ROOT"]
            ?? NSHomeDirectory() + "/Documents/REA/Minitab-22/20261125-analysis-components"
        let folder = URL(fileURLWithPath: root, isDirectory: true)
        let muffler = folder.appendingPathComponent("arbitrary-censored-distribution-id/MufflerReliability.MWX")
        let pump = folder.appendingPathComponent("interval-censored-distribution-analysis/WaterPumpReliability.MWX")
        guard [muffler, pump].allSatisfy({ FileManager.default.fileExists(atPath: $0.path) }) else {
            throw XCTSkip("Provide the published Muffler and WaterPump samples.")
        }
        let mufflers = try WorkbookReading.read(muffler), pumps = try WorkbookReading.read(pump)
        let mufflerSheet = try XCTUnwrap(mufflers.sheets.first)
        let pumpSheet = try XCTUnwrap(pumps.sheets.first)
        let one = try SessionCommands.execute("""
            LTABLE C1 C4 C2 C5;
              FREQUENCY C3 C6;
              WEIBULL;
              TIMES 50000;
              STIME C7;
              SURVPROBABILITY C8 C9;
              VCPARAM M1 M2;
              LOGLIKELIHOOD K1 K2.
            LTABLE C1 C4 C2 C5;
              FREQUENCY C3 C6;
              TURNBULL.
            LTABLE C4 C5;
              FREQUENCY C6;
              ACTUARIAL;
              TATIMES.
            """, workbook: mufflers, sheetID: mufflerSheet.id)
        XCTAssertNil(one.issue)
        XCTAssertEqual(one.reports.count, 3)
        let first = try XCTUnwrap(one.reports.first?.reliabilityLifeTest)
        let workbook = one.workbook
        let written = try XCTUnwrap(workbook.sheets.first)
        XCTAssertEqual(written.columns.first(where: { $0.id == "C7" })?.sampleNumbers, [50_000])
        XCTAssertEqual(try XCTUnwrap(written.columns.first(where: { $0.id == "C8" })?.sampleNumbers.first ?? nil),
                       0.7506816769872103, accuracy: 1e-7)
        XCTAssertEqual(try XCTUnwrap(first.probabilities[1].first?.survival?.value), 0.9467041269332225, accuracy: 1e-7)
        XCTAssertEqual(try XCTUnwrap(written.constants?[1]?.value), -2083.927120701421, accuracy: 1e-6)
        let diagonal = try XCTUnwrap(written.matrixColumns(2).first?.sampleNumbers.first ?? nil)
        let error = try XCTUnwrap(first.overview.samples[1].fit?.candidates.first?.inference?.parameters[0].standardError)
        XCTAssertEqual(diagonal, error * error, accuracy: 1e-10)
        let turnbull = try XCTUnwrap(one.reports[1].reliabilityLifeTest)
        let estimate = try XCTUnwrap(turnbull.probabilities[1].first { $0.time == 50_000 }?.survival)
        XCTAssertEqual(estimate.value, 0.9542421353670162, accuracy: 1e-12)
        XCTAssertTrue(turnbull.tables.contains(.turnbull))
        let actuarial = try XCTUnwrap(one.reports.last?.reliabilityLifeTest)
        let at50 = try XCTUnwrap(actuarial.additionalTimes?.first?.first { $0.start == 50_000 })
        XCTAssertEqual(at50.medianRemaining.value, 28_180.1, accuracy: 0.05)
        XCTAssertEqual(try XCTUnwrap(at50.medianRemaining.standardError), 606.103, accuracy: 0.001)
        let median = try XCTUnwrap(actuarial.characteristics.first?.actuarialMedian)
        XCTAssertEqual(median.value, 77_260.5, accuracy: 0.05)
        XCTAssertEqual(try XCTUnwrap(median.standardError), 620.465, accuracy: 0.001)
        let two = try SessionCommands.execute("""
            LTABLE C1 C2;
              FREQUENCY C3;
              FMODE C4;
              MIDPOINT;
              LNORMAL;
              RINDANALYSES;
              TIMES 50000.
            """, workbook: pumps, sheetID: pumpSheet.id)
        XCTAssertNil(two.issue)
        XCTAssertEqual(two.reports.count, 1)
        let pumpReport = try XCTUnwrap(two.reports.first?.reliabilityLifeTest)
        let fits = try XCTUnwrap(pumpReport.overview.samples.first?.competingFits)
        XCTAssertEqual(fits.map(\.name), ["Bearing", "Gasket"])
        XCTAssertEqual(fits.map(\.failures), [27, 26])
        XCTAssertEqual(try XCTUnwrap(fits[0].candidates.first?.parameters.first), 11.4288586, accuracy: 1e-6)
        XCTAssertEqual(try XCTUnwrap(fits[0].candidates.first?.parameters.last), 0.38687945, accuracy: 1e-6)
        XCTAssertEqual(try XCTUnwrap(fits[1].candidates.first?.parameters.last), 0.80535840, accuracy: 1e-6)
        let system = try XCTUnwrap(pumpReport.systemPercentiles?.first?.first ?? nil)
        XCTAssertEqual(system.value, 17_291.8, accuracy: 0.05)
        XCTAssertEqual(try XCTUnwrap(system.lower), 10_624.0, accuracy: 0.08)
        XCTAssertEqual(try XCTUnwrap(system.upper), 27_909.5, accuracy: 0.08)
        XCTAssertEqual(try XCTUnwrap(pumpReport.probabilities.first?.first?.survival?.value), 0.79466478584568, accuracy: 1e-7)
        let project = SigmaProject(workbook: two.workbook, runs: two.reports)
        XCTAssertEqual(try SigmaProject.decode(project.encode()), project)
    }
    func testComponentSelectionTransformsOtherFailuresAndBadStorageRollsBack() throws {
        let lower = Column(id: "C1", name: "Начало", kind: .numeric, values: [1, 2, 4, 5, 5, 6].map(Cell.number))
        let end = Column(id: "C2", name: "Конец", kind: .numeric, values: [2, 3, 5, 6, 7].map(Cell.number) + [.missing])
        let cause = Column(id: "C3", name: "Причина", kind: .text, values: ["A", "B", "A", "B", "A"].map(Cell.text) + [.missing])
        let sheet = Worksheet(id: 1, name: "Испытания", rowCount: 6, columns: [lower, end, cause])
        let book = Workbook(name: sheet.name, sheets: [sheet])
        let prefix = """
            LTABLE C1 C2;
              LNORMAL;
              FMODE C3;
              KEEP 'A';
              RPOINT;
              ECFPROBABILITY;
              TIMES 5;
            """
        let outcome = try SessionCommands.execute(prefix + "\n  CFPROBABILITY C4.", workbook: book, sheetID: sheet.id)
        XCTAssertNil(outcome.issue)
        let fit = try XCTUnwrap(outcome.reports.first?.reliabilityLifeTest)
        XCTAssertEqual(fit.overview.samples.first?.competingFits?.map(\.name), ["A"])
        let expected = try XCTUnwrap(fit.overview.samples.first?.competingFits?.first?.candidates.first?.inference?.probabilities[0]?.value)
        XCTAssertEqual(try XCTUnwrap(outcome.worksheet.columns.last?.sampleNumbers.first ?? nil), 1 - expected, accuracy: 1e-13)
        let invalid = try SessionCommands.execute(prefix + "\n  CFPROBABILITY C4;\n  LOGLIKELIHOOD K1.", workbook: book, sheetID: sheet.id)
        XCTAssertNotNil(invalid.issue)
        XCTAssertEqual(invalid.workbook, book)
        XCTAssertTrue(invalid.reports.isEmpty)
    }

}
