import Foundation
import XCTest
@testable import SigmaCore

final class AssistantControlComparisonTests: XCTestCase {
    func testStageDeviationAndBonettDecisionAfterChangesOfUnits() throws {
        // Symmetric samples, case 21 of the stage verification series.
        let a = [-8, 8, -2, 2, -3, 3, -2, 2, -1, 1, -8, 8]
        let b = [-2, 4, -7, 9, -8, 10, -3, 5, -8, 10, -8, 10]
        for unit in [1.0, 0x1p-537, 0x1p-560, 0x1p515] {
            let columns = zip(["C1", "C2"], [a, b]).map { id, sample in
                Column(id: id, name: id, kind: .numeric, values: sample.map { .number(Double($0) * unit) })
            }
            let sheet = Worksheet(id: 1, name: "Study", rowCount: a.count, columns: columns)
            let book = Workbook(name: sheet.name, sheets: [sheet])
            let result = try SessionCommands.execute("""
                XBIMRCHART C1 C2.
                XCAPA;
                  BASELINE;
                  ONECOLUMN C2 1;
                  IMPROVED;
                  ONECOLUMN C1 1;
                  LSPEC \(-20 * unit);
                  USPEC \(20 * unit).
                """, workbook: book, sheetID: 1)
            XCTAssertNil(result.issue)
            guard result.issue == nil else { continue }
            let project = SigmaProject(workbook: result.workbook, runs: result.reports)
            let saved = try SigmaProject.decode(project.encode())
            XCTAssertEqual(saved, project)
            let charts = try XCTUnwrap(saved.runs.first?.minitabTables)
            let capability = try XCTUnwrap(saved.runs.dropFirst().first?.minitabTables)
            XCTAssertEqual(try XCTUnwrap(charts[0].rows[0].last?.number) / unit, sqrt(292.0 / 11), accuracy: 1e-12)
            let p = try XCTUnwrap(charts[1].rows[1].last?.number)
            XCTAssertEqual(p, 0.04840529623557753, accuracy: 1e-12)
            XCTAssertLessThan(p, 0.05)
            // Reversed stages with a one-sided reduction test.
            XCTAssertEqual(try XCTUnwrap(capability[1].rows[1].last?.number), p / 2, accuracy: 1e-12)
        }
    }

    func testSubgroupSignalRulesAndStageResetAtLargeOffsets() throws {
        // Nine groups with mean 0.5 followed by one at 2.5. Each group has range 2.
        let x: [Double] = Array(repeating: [0.0, 0, 0, 2], count: 9).flatMap { $0 } + [2, 2, 2, 4]
        for offset in [0.0, 0x1p53, -0x1p53] {
            let columns = ["C1", "C2"].map { id in
                Column(id: id, name: id, kind: .numeric, values: x.map { .number(offset + $0) })
            }
            let sheet = Worksheet(id: 1, name: "Lots", rowCount: x.count, columns: columns)
            let output = try SessionCommands.execute("""
                XBXRCHART C1 C2;
                  SUBGROUPS 4 4.
                XBXSCHART C1 C2;
                  SUBGROUPS 4 4.
                """, workbook: Workbook(name: sheet.name, sheets: [sheet]), sheetID: 1)
            XCTAssertNil(output.issue)
            let project = SigmaProject(workbook: output.workbook, runs: output.reports)
            let restored = try SigmaProject.decode(project.encode())
            XCTAssertEqual(restored, project)
            XCTAssertEqual(restored.runs.count, 2)
            for run in restored.runs {
                let points = try XCTUnwrap(run.controlCharts?.first?.points)
                XCTAssertEqual(points.filter { $0.startsStage == true }.map(\.index), [1, 11])
                let signals = points.filter(\.isSignal)
                XCTAssertEqual(signals.map(\.index), [9, 10, 19, 20])
                XCTAssertEqual(signals.map(\.tests), [[2], [1], [2], [1]])
            }
        }
    }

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
