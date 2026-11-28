import Foundation
import XCTest
@testable import SigmaCore

final class IntervalReliabilityOverviewTests: XCTestCase {
    func testPublishedMufflerOverviewModes() throws {
        let folder = ProcessInfo.processInfo.environment["MINITAB_INTERVAL_RELIABILITY_SAMPLES"]
            ?? NSHomeDirectory() + "/Documents/REA/Minitab-22/20261125-analysis-components/arbitrary-censored-distribution-id"
        let url = URL(fileURLWithPath: folder).appendingPathComponent("MufflerReliability.MWX")
        guard FileManager.default.fileExists(atPath: url.path) else { throw XCTSkip("Provide MufflerReliability.MWX.") }
        let book = try WorkbookReading.read(url)
        let sheet = try XCTUnwrap(book.sheets.first)
        let outcome = try SessionCommands.execute("""
            IDOVIEW C1 C4 C2 C5;
              FREQUENCY C3 C6;
              WEIBULL;
              XMAXIMUM 100000.
            IDOVIEW C1 C4 C2 C5;
              FREQUENCY C3 C6;
              TURNBULL.
            IDOVIEW C4 C5;
              FREQUENCY C6;
              ACTURIAL.
            """, workbook: book, sheetID: sheet.id)
        XCTAssertNil(outcome.issue)
        XCTAssertEqual(outcome.reports.count, 3)
        XCTAssertEqual(outcome.reports.map(\.title), Array(repeating: ReliabilityDistributionOverview.intervalTitle, count: 3))
        let reports = outcome.reports.compactMap(\.reliabilityDistributionOverview)
        XCTAssertEqual(reports.map(\.mode), [.parametric(.weibull), .turnbull, .intervalActuarial])
        let parametric = reports[0]
        XCTAssertEqual(parametric.samples.map { $0.curve.last?.time }, [100_000, 100_000])
        XCTAssertEqual(parametric.samples.map { $0.intervalCounts?.right }, [83, 210])
        let reference = [(0.750681676987, 1.618350404156e-5, 2.155841089197e-5),
                         (0.946704126933, 5.981075787998e-6, 6.317787804912e-6)]
        for (index, expected) in reference.enumerated() {
            let estimate = try XCTUnwrap(parametric.samples[index].evaluate(at: 50_000))
            XCTAssertEqual(estimate.survival, expected.0, accuracy: 1e-7)
            XCTAssertEqual(try XCTUnwrap(estimate.density), expected.1, accuracy: 1e-11)
            XCTAssertEqual(try XCTUnwrap(estimate.hazard), expected.2, accuracy: 1e-11)
        }
        let table = try XCTUnwrap(reports[1].samples[1].turnbullTable)
        let at50 = try XCTUnwrap(table.first { $0.end == 50_000 })
        XCTAssertEqual(at50.probability, 34.0 / 1049, accuracy: 1e-12)
        XCTAssertEqual(at50.survival, 0.9542421353670162, accuracy: 1e-12)
        XCTAssertEqual(try XCTUnwrap(at50.standardError), 0.006451703867972608, accuracy: 1e-12)
        XCTAssertEqual(try XCTUnwrap(at50.lower), 0.9415970281468721, accuracy: 1e-12)
        XCTAssertEqual(try XCTUnwrap(at50.upper), 0.9668872425871603, accuracy: 1e-12)
        XCTAssertEqual(try XCTUnwrap(reports[1].samples[1].evaluate(at: 55_000)).survival, at50.survival)
        XCTAssertNil(table.last?.end)
        XCTAssertEqual(try XCTUnwrap(table.last?.probability), 210.0 / 1049, accuracy: 1e-12)
        XCTAssertNil(table.last?.probabilityError)
        let actuarial = try XCTUnwrap(reports[2].samples.first).riskTable
        XCTAssertEqual(actuarial.map(\.atRisk), [1049, 1049, 1046, 1035, 1001, 893, 714, 453, 210])
        XCTAssertEqual(actuarial.map(\.failures), [0, 3, 11, 34, 108, 179, 261, 243, 0])
        XCTAssertEqual(actuarial.first?.end, 20_000)
        XCTAssertEqual(actuarial.last?.start, 90_000)
        XCTAssertEqual(actuarial.last?.withdrawn, 210)
        XCTAssertEqual(actuarial[3].survival, at50.survival, accuracy: 1e-12)
        let conditional = 108.0 / 1001
        XCTAssertEqual(try XCTUnwrap(actuarial[4].hazard), 2 * conditional / ((2 - conditional) * 10_000), accuracy: 1e-12)
        let project = SigmaProject(workbook: outcome.workbook, runs: outcome.reports)
        XCTAssertEqual(try SigmaProject.decode(project.encode()), project)
    }

    func testOverlappingIntervalsUseConstrainedTurnbullInformation() throws {
        let start = Column(id: "C1", name: "Начало", kind: .numeric, values: [0, 1, 2, 5, 5].map(Cell.number))
        let end = Column(id: "C2", name: "Конец", kind: .numeric, values: [2, 3, 4, 5].map(Cell.number) + [.missing])
        let frequency = Column(id: "C3", name: "Частота", kind: .numeric, values: Array(repeating: .number(2), count: 5))
        let input = IntervalReliability.Input(lower: start, upper: end, frequency: frequency)
        let overview = try ReliabilityDistributionOverview.runIntervals([input], mode: .turnbull)
        let table = try XCTUnwrap(overview.samples.first?.turnbullTable)
        XCTAssertEqual(table.map(\.start), [1, 2, 5, 5])
        XCTAssertEqual(table.map(\.end), [2, 3, 5, nil])
        XCTAssertEqual(table.map(\.probability), [0.3, 0.3, 0.2, 0.2])
        XCTAssertEqual(try XCTUnwrap(table[0].standardError), sqrt(0.0285), accuracy: 1e-12)
        XCTAssertEqual(try XCTUnwrap(table[1].standardError), sqrt(0.024), accuracy: 1e-12)
        XCTAssertEqual(try XCTUnwrap(table[1].probabilityError), sqrt(0.0285), accuracy: 1e-12)
        XCTAssertThrowsError(try ReliabilityDistributionOverview.runIntervals([input], mode: .intervalActuarial))
    }

    func testWarrantyOutputAndConflictingModesAreTransactional() throws {
        func column(_ id: String, _ values: [Double?]) -> Column {
            Column(id: id, name: id, kind: .numeric, values: values.map { $0.map(Cell.number) ?? .missing })
        }
        let sheet = Worksheet(id: 1, name: "Гарантия", rowCount: 3, columns: [
            column("C1", [100, 2, 4]), column("C2", [50, 3, nil]),
        ])
        let book = Workbook(name: sheet.name, sheets: [sheet])
        let command = """
            IDOVIEW C1 C2;
              WDATA;
              SHPROW;
              STWDATA;
            """
        let good = try SessionCommands.execute(command + "\n  TURNBULL.", workbook: book, sheetID: sheet.id)
        XCTAssertNil(good.issue)
        let stored = try XCTUnwrap(good.workbook.sheets.first)
        XCTAssertEqual(stored.columns.count, 5)
        XCTAssertEqual(stored.columns.last?.sampleNumbers, [5, 4, 47, 94])
        let result = try XCTUnwrap(good.reports.first?.reliabilityDistributionOverview)
        XCTAssertEqual(result.inputs, ["C1", "C2"])
        let invalid = try SessionCommands.execute(command + "\n  TURNBULL;\n  ACTUARIAL.", workbook: book, sheetID: sheet.id)
        XCTAssertNotNil(invalid.issue)
        XCTAssertTrue(invalid.reports.isEmpty)
        XCTAssertEqual(invalid.workbook, book)
    }
}
