import Foundation
import XCTest
@testable import SigmaCore

final class AssistantControlComparisonTests: XCTestCase {
    func testStagesAcrossAllFiveChartTypes() throws {
        let before: [Double] = [10, 12, 11, 14, 10, 15, 13, 11, 12, 16, 11, 13]
        let after: [Double] = [5, 6, 5, 8, 6, 7, 7, 5, 7, 6, 7, 5]
        let stacked = Column(id: "C3", name: "Stacked", kind: .numeric, values: (before + after).map(Cell.number))
        let stage = Column(id: "C4", name: "Machine", kind: .text,
                           values: (Array(repeating: "Old", count: 12) + Array(repeating: "New", count: 12)).map(Cell.text))
        let sheet = Worksheet(id: 1, name: "Two stages", rowCount: 24, columns: [
            .init(id: "C1", name: "Benchmark", kind: .numeric, values: before.map(Cell.number) + Array(repeating: .missing, count: 12)),
            .init(id: "C2", name: "Improvement", kind: .numeric, values: after.map(Cell.number) + Array(repeating: .missing, count: 12)),
            stacked, stage,
            .init(id: "C5", name: "Exposure", kind: .numeric, values: Array(repeating: .number(200), count: 24))
        ])
        let workbook = Workbook(name: sheet.name, sheets: [sheet])
        let result = try SessionCommands.execute("""
            XBIMRChart C3;
              Stages C4.
            XBXRChart C1 C2;
              Subgroups 3 4.
            XBXSChart C3;
              Stages C4;
              Subgroups 4.
            XBPChart C1 C2;
              Subgroups 100 C5.
            XBUChart C3;
              Stages C4;
              Subgroups C5.
            """, workbook: workbook, sheetID: sheet.id)
        XCTAssertNil(result.issue)
        XCTAssertEqual(result.workbook, workbook)
        XCTAssertEqual(result.reports.map { $0.controlCharts?.map(\.kind) ?? [] },
                       [[.individuals, .movingRange], [.mean, .range], [.mean, .standardDeviation], [.p], [.u]])
        let individual = try XCTUnwrap(result.reports.first?.controlCharts?.first?.points)
        let moving = try XCTUnwrap(result.reports.first?.controlCharts?.last?.points)
        XCTAssertEqual(individual.filter { $0.startsStage == true }.map(\.stage), ["Old", "New"])
        XCTAssertEqual(individual[12].index, 13)
        XCTAssertNil(moving[12].value)
        XCTAssertEqual(try XCTUnwrap(individual[0].limits?.center), 148.0 / 12, accuracy: 1e-12)
        XCTAssertEqual(try XCTUnwrap(individual[12].limits?.center), 74.0 / 12, accuracy: 1e-12)
        let proportion = try XCTUnwrap(result.reports[3].controlCharts?.first?.points)
        XCTAssertEqual(try XCTUnwrap(proportion[0].limits?.center), 148.0 / 1200, accuracy: 1e-12)
        XCTAssertEqual(try XCTUnwrap(proportion[12].limits?.center), 74.0 / 2400, accuracy: 1e-12)
        let project = SigmaProject(workbook: workbook, runs: result.reports)
        XCTAssertEqual(try SigmaProject.decode(project.encode()), project)
        let file = FileManager.default.temporaryDirectory.appending(path: "\(UUID()).MPX")
        defer { try? FileManager.default.removeItem(at: file) }
        try MinitabProjectWriting.encode(project).write(to: file)
        let restored = try WorkbookReading.openProject(file)
        XCTAssertEqual(restored.runs.map(\.controlCharts), result.reports.map(\.controlCharts))
    }
}
