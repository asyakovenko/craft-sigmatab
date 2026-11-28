import Foundation
import XCTest
@testable import SigmaCore

final class RepairableGrowthTests: XCTestCase {
    func testPublishedBrakeCurvesAndDifferenceThroughSession() throws {
        let root = ProcessInfo.processInfo.environment["MINITAB_RELIABILITY_SAMPLES_ROOT"]
            ?? NSHomeDirectory() + "/Documents/REA/Minitab-22/20261125-analysis-components"
        let sample = URL(fileURLWithPath: root, isDirectory: true)
            .appendingPathComponent("repairable-systems/BrakeReliability.MWX")
        guard FileManager.default.fileExists(atPath: sample.path) else {
            throw XCTSkip("Provide the BrakeReliability sample.")
        }
        let book = try WorkbookReading.read(sample)
        let sheet = try XCTUnwrap(book.sheets.first)
        let result = try SessionCommands.execute("""
            NGROWTH C2;
              SYSTEM C1;
              BY C3;
              TMCF C4 C5;
              MCF C6 C7;
              SEMCF C8 C9;
              TDMCF C10;
              DMCF C11;
              SEDMCF C12;
              CLDMCF C13 C14.
            """, workbook: book, sheetID: sheet.id)
        guard result.issue == nil else { return XCTFail(result.issue ?? "") }
        XCTAssertEqual(result.reports.count, 1)
        func values(_ id: String) throws -> [Double?] {
            try XCTUnwrap(result.worksheet.columns.first { $0.id == id }).sampleNumbers
        }
        let firstTimes = try values("C4")
        let matches = firstTimes.indices.filter { firstTimes[$0] == 500 }
        XCTAssertEqual(matches.count, 2)
        let firstLast = try XCTUnwrap(matches.last)
        XCTAssertEqual(try XCTUnwrap(values("C6")[firstLast]), 1.3571428571, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(values("C8")[firstLast]), 0.191853, accuracy: 1e-6)
        let day500 = try XCTUnwrap(values("C10").firstIndex(of: 500))
        XCTAssertEqual(try XCTUnwrap(values("C11")[day500]), -2.16420, accuracy: 0.000005)
        XCTAssertEqual(try XCTUnwrap(values("C12")[day500]), 0.546276, accuracy: 0.000001)
        XCTAssertEqual(try XCTUnwrap(values("C13")[day500]), -3.23488, accuracy: 0.000005)
        XCTAssertEqual(try XCTUnwrap(values("C14")[day500]), -1.09352, accuracy: 0.000005)
        XCTAssertEqual(try values("C10").last, 730)
        let project = SigmaProject(workbook: result.workbook, runs: result.reports)
        XCTAssertEqual(try SigmaProject.decode(project.encode()), project)
    }

    func testIntervalCostsUseEachSystemUntilRetirementAndGroupedDenominators() throws {
        func column(_ name: String, _ values: [Double?]) -> Column {
            Column(id: name, name: name, kind: .numeric, values: values.map { $0.map(Cell.number) ?? .missing })
        }
        let open = column("Начало", [0, 1.5, 0, 1.5])
        let end = column("Конец", [1, nil, 1.5, 3])
        let systems = column("Система", [1, 1, 2, 2])
        let cost = column("Затраты", [1.5, 0, 2.5, 1.25])
        var options = RepairableGrowth.Options()
        options.side = .upper
        let result = try RepairableGrowth.run([.init(start: open, end: end, system: systems, cost: cost)], options: options)
        let curve = try XCTUnwrap(result.curves.first)
        XCTAssertEqual(curve.points.map(\.time), [1, 1.5, 3])
        XCTAssertEqual(curve.points.map(\.atRisk), [2, 1.5, 1])
        XCTAssertEqual(curve.points[0].estimate.value, 1.375, accuracy: 1e-12)
        XCTAssertEqual(curve.points[1].estimate.value, 1.375 + 1.25 / 1.5, accuracy: 1e-12)
        XCTAssertEqual(try XCTUnwrap(curve.points.last?.estimate.value), 2.625 + 1.25 / 1.5, accuracy: 1e-12)
        XCTAssertEqual(try XCTUnwrap(curve.points.last?.estimate.standardError),
                       sqrt(2) * (1.25 / 4.5 - 0.0625), accuracy: 1e-12)
        XCTAssertNil(curve.points.last?.estimate.lower)
        XCTAssertEqual(curve.events.filter(\.retired).map(\.time), [1.5])

        let aggregate = try RepairableGrowth.run([.init(start: column("Начало", [0, 1, 2]), end: column("Конец", [1, 2, 3]),
                                                         systemsAtRisk: column("Под риском", [10, 8, 5]),
                                                         cost: column("Отказы", [2, 0, 4]))])
        let grouped = try XCTUnwrap(aggregate.curves.first)
        XCTAssertEqual(grouped.points.map(\.estimate.value), [0.2, 0.2, 1])
        XCTAssertTrue(grouped.points.allSatisfy { $0.estimate.standardError == nil })
    }
}
