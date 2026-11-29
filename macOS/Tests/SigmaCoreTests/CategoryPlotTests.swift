import Foundation
import XCTest
@testable import SigmaCore

final class CategoryPlotTests: XCTestCase {
    func testStandalonePlotsAndNativePanels() throws {
        let sheet = Worksheet(id: 1, name: "Production", rowCount: 12, columns: [
            Column(id: "C1", name: "Volume", kind: .numeric, values: [0, 10, 10, 10, 10, 10, 2, 3, 4, 5, 6, 7].map(Cell.number)),
            Column(id: "C2", name: "Measure", kind: .numeric, values: (11...22).map { .number(Double($0)) }),
            Column(id: "C3", name: "Shift", kind: .text, values: (0..<12).map { .text($0 < 6 ? "A" : "B") })
        ])
        let workbook = Workbook(name: sheet.name, sheets: [sheet])
        func reopen(_ command: String) throws -> [MinitabProjectGraph] {
            let result = try SessionCommands.execute(command, workbook: workbook, sheetID: sheet.id)
            XCTAssertNil(result.issue)
            let first = try XCTUnwrap(result.reports.first)
            let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
            defer { try? FileManager.default.removeItem(at: file) }
            let project = SigmaProject(workbook: result.workbook, runs: result.reports)
            try MinitabProjectWriting.encode(project).write(to: file)
            let imported = try WorkbookReading.openProject(file)
            XCTAssertEqual(imported.runs.first?.minitabTables, first.minitabTables)
            XCTAssertNotNil(imported.runs.first?.minitabGraphCommand)
            return try XCTUnwrap(imported.runs.first?.minitabGraphs)
        }

        let boxes = try reopen("BOXPLOT C1 * C3;\nMEAN;\nCMEAN.")
        let box = try XCTUnwrap(boxes.first?.boxplots?.first)
        XCTAssertEqual(box.panels.first?.groups.map(\.label), ["A", "B"])
        XCTAssertEqual(box.panels.first?.groups.first?.summary?.lowerQuartile, 7.5)
        XCTAssertEqual(box.panels.first?.groups.first?.summary?.low, 10)
        XCTAssertEqual(box.panels.first?.groups.first?.summary?.outliers, [0])
        XCTAssertEqual(box.showsMeanSymbols, true)
        XCTAssertEqual(box.connectsMeans, true)

        let observations = try reopen("INDPLOT (C1 C2);\nPANEL;\nPANEL C3;\nSAME 2.")
        let plot = try XCTUnwrap(observations.first?.individualValuePlots?.first)
        XCTAssertEqual(plot.panels.map(\.label), ["Volume · A", "Volume · B", "Measure · A", "Measure · B"])
        XCTAssertEqual(plot.panels.map { $0.groups.first?.values.count }, [6, 6, 6, 6])
        XCTAssertEqual(plot.panels.first?.groups.first?.values, [0, 10, 10, 10, 10, 10])
        XCTAssertEqual(plot.valueRange, 0...22)
    }
}
