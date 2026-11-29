import Foundation
import XCTest
@testable import SigmaCore

final class IntervalPlotTests: XCTestCase {
    func testOfficialPlantGrowthAndNativeMPX() throws {
        let (workbook, sheet) = try plantGrowth()
        let result = try SessionCommands.execute("INTPLOT 'Height'*'Fertilizer'.", workbook: workbook, sheetID: sheet.id)
        XCTAssertNil(result.issue)
        let run = try XCTUnwrap(result.reports.first)
        let rows = try XCTUnwrap(run.minitabTables?.first?.rows)
        let grow = try XCTUnwrap(rows.first(where: { $0[0] == .text("GrowFast") }))
        XCTAssertEqual(grow[1], .number(50))
        XCTAssertEqual(try XCTUnwrap(grow[2].number), 25.16, accuracy: 1e-12)
        XCTAssertEqual(try XCTUnwrap(grow[3].number), 23.941526379237416, accuracy: 1e-10)
        XCTAssertEqual(try XCTUnwrap(grow[4].number), 26.378473620762584, accuracy: 1e-10)
        XCTAssertEqual(rows.first(where: { $0[0] == .text("SuperPlant") })?[1], .number(49))
        let original = try XCTUnwrap(run.minitabGraphs?.first?.individualValuePlots?.first)
        var project = SigmaProject(workbook: result.workbook, runs: result.reports)
        project.sessionHistory = result.history
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: file) }
        try MinitabProjectWriting.encode(project).write(to: file)
        let reopened = try WorkbookReading.openProject(file)
        XCTAssertEqual(reopened.workbook.minitabHistory, result.history.map(\.text))
        XCTAssertEqual(reopened.runs.first?.minitabTables, run.minitabTables)
        XCTAssertEqual(reopened.runs.first?.minitabGraphs?.first?.individualValuePlots?.first, original)
    }

    func testPooledBonferroniChangesOneSidedEndpoint() throws {
        let (workbook, sheet) = try plantGrowth()
        let result = try SessionCommands.execute(
            "INTPLOT C2 * C1;\nINTBAR;\nCIBAR 90;\nPOOL;\nBONFERRONI;\nSIDE -1.",
            workbook: workbook, sheetID: sheet.id)
        XCTAssertNil(result.issue)
        let row = try XCTUnwrap(result.reports.first?.minitabTables?.first?.rows.first(where: { $0[0] == .text("GrowFast") }))
        XCTAssertEqual(try XCTUnwrap(row[3].number), 23.85835433787904, accuracy: 1e-10)
        XCTAssertEqual(row[4], .missing)
        let group = try XCTUnwrap(result.reports.first?.minitabGraphs?.first?.individualValuePlots?.first?.panels.first?
            .groups.first(where: { $0.label == "GrowFast" }))
        XCTAssertEqual(group.confidenceInterval?.upper, group.mean)
    }

    func testStandardErrorBarsAndFrequencyWeights() throws {
        let columns = [
            Column(id: "C1", name: "Value", kind: .numeric, values: [.number(1), .number(3), .number(99)]),
            Column(id: "C2", name: "Frequency", kind: .numeric, values: [.number(2), .number(1), .number(0)])
        ]
        let sheet = Worksheet(id: 1, name: "Counts", rowCount: 3, columns: columns)
        let result = try SessionCommands.execute(
            "INTPLOT C1;\nFREQUENCY C2;\nINTBAR;\nERRBAR 2;\nSIDE 1.",
            workbook: Workbook(name: sheet.name, sheets: [sheet]), sheetID: sheet.id)
        XCTAssertNil(result.issue)
        let run = try XCTUnwrap(result.reports.first)
        let row = try XCTUnwrap(run.minitabTables?.first?.rows.first)
        XCTAssertEqual(row[1], .number(3))
        XCTAssertEqual(try XCTUnwrap(row[2].number), 5.0 / 3, accuracy: 1e-13)
        XCTAssertEqual(row[3], .missing)
        XCTAssertEqual(try XCTUnwrap(row[4].number), 3, accuracy: 1e-13)
        XCTAssertEqual(run.minitabGraphs?.first?.individualValuePlots?.first?.errorBarMultiplier, 2)
    }

    private func plantGrowth() throws -> (Workbook, Worksheet) {
        guard let folder = ProcessInfo.processInfo.environment["MINITAB_INTERVAL_PLOT_SAMPLES"] else {
            throw XCTSkip("MINITAB_INTERVAL_PLOT_SAMPLES is not set")
        }
        let workbook = try WorkbookReading.read(URL(fileURLWithPath: folder).appendingPathComponent("PlantGrowth.MWX"))
        return try (workbook, XCTUnwrap(workbook.sheets.first))
    }
}
