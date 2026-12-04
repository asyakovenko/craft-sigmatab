import Foundation
import XCTest
@testable import SigmaCore

final class AssistantCapabilityTests: XCTestCase {
    func testCompleteAndSnapshotUsePublishedRingData() throws {
        let folder = ProcessInfo.processInfo.environment["MINITAB_NORMAL_CAPABILITY_SAMPLES"]
            ?? NSHomeDirectory() + "/Documents/REA/Minitab-22/20261125-analysis-components/normal-capability"
        let sheet = try sample(folder, "PistonRingDiameter")
        let column = try XCTUnwrap(sheet.columns.first)
        let limits = NormalCapability.Options(lower: 73.95, upper: 74.05, target: 74)
        let complete = try AssistantCapability.continuous([column], grouping: .size(5), snapshot: false,
                                                          options: limits, in: sheet)
        XCTAssertEqual(try XCTUnwrap(complete.normalCapability?.overall?.centered?.estimate), 1.59573071141233, accuracy: 1e-10)
        XCTAssertEqual(complete.normalCapability?.sixpack?.charts.map(\.kind), [.mean, .range])
        XCTAssertNotNil(complete.minitabTables?.first { $0.title == "Карта проверки" }?.rows.first { $0[0] == .text("Устойчивость") })
        let snapshot = try AssistantCapability.continuous([column], grouping: .size(1), snapshot: true,
                                                          options: limits, in: sheet)
        XCTAssertNil(snapshot.normalCapability?.within)
        XCTAssertNil(snapshot.normalCapability?.sixpack)
        XCTAssertEqual(snapshot.normalCapability?.overall, complete.normalCapability?.overall)
        let project = SigmaProject(workbook: Workbook(name: sheet.name, sheets: [sheet]), runs: [complete, snapshot])
        XCTAssertEqual(try SigmaProject.decode(project.encode()), project)
    }

    func testAttributeAssistantUsesExactRatesAndSupportsNoDefects() throws {
        let folder = ProcessInfo.processInfo.environment["MINITAB_ATTRIBUTE_CAPABILITY_SAMPLES"]
            ?? NSHomeDirectory() + "/Documents/REA/Minitab-22/20261125-analysis-components/attribute-capability"
        let calls = try sample(folder, "UnansweredCalls")
        let binomial = try AssistantCapability.attribute(.binomial, counts: calls.columns[1], sizes: .column(calls.columns[0]),
                                                         maximum: 20, in: calls)
        XCTAssertEqual(try XCTUnwrap(binomial.attributeCapability?.rate.estimate), 511.0 / 5342.0, accuracy: 1e-12)
        XCTAssertEqual(binomial.attributeCapability?.options.tests, [1, 2])
        XCTAssertNotNil(binomial.metrics.first { $0.name == "p (ниже максимума)" })
        let wire = try sample(folder, "WireDefects")
        let poisson = try AssistantCapability.attribute(.poisson, counts: wire.columns[0], sizes: .column(wire.columns[1]),
                                                        maximum: 0.03, in: wire)
        XCTAssertEqual(try XCTUnwrap(poisson.attributeCapability?.rate.estimate), 329.0 / 12406.0, accuracy: 1e-12)
        let empty = Column(id: "C3", name: "Дефекты", kind: .numeric, values: Array(repeating: .number(0), count: 25))
        let zero = try AssistantCapability.attribute(.poisson, counts: empty, sizes: .constant(100), maximum: 0.01, in: wire)
        XCTAssertEqual(zero.attributeCapability?.rate.estimate, 0)
        XCTAssertEqual(zero.attributeCapability?.rate.lower, 0)
        XCTAssertEqual(try XCTUnwrap(zero.attributeCapability?.rate.upper), -log(0.025) / 2500, accuracy: 1e-9)
    }

    private func sample(_ folder: String, _ name: String) throws -> Worksheet {
        let url = URL(fileURLWithPath: folder).appendingPathComponent(name + ".MWX")
        guard FileManager.default.fileExists(atPath: url.path) else { throw XCTSkip("Provide \(name).MWX.") }
        return try XCTUnwrap(WorkbookReading.read(url).sheets.first)
    }
}
