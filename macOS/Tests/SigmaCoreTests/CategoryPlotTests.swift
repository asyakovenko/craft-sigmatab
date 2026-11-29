import Foundation
import XCTest
@testable import SigmaCore

final class CategoryPlotTests: XCTestCase {
    func testFrequencyColumnsMatchExpandedObservations() throws {
        let columns = [[4, 10, 20, 100], [1, 2, 3, 4], [2, 0, 3, 0], [0, 1, 1, 2]]
        let sheet = Worksheet(id: 1, name: "Frequency", rowCount: 4, columns: columns.enumerated().map { index, values in
            Column(id: "C" + String(index + 1), name: "V" + String(index + 1), kind: .numeric,
                   values: values.map { .number(Double($0)) })
        })
        let workbook = Workbook(name: sheet.name, sheets: [sheet])
        func execute(_ command: String) throws -> [MinitabProjectGraph] {
            let result = try SessionCommands.execute(command, workbook: workbook, sheetID: sheet.id)
            XCTAssertNil(result.issue)
            return try XCTUnwrap(result.reports.first?.minitabGraphs)
        }
        let points = try execute("INDPLOT C1 C2;\nFREQUENCY C3 C4.")
        XCTAssertEqual(points.compactMap { $0.individualValuePlots?.first?.panels.first?.groups.first?.values },
                       [[4, 4, 20, 20, 20], [2, 3, 4, 4]])
        let boxes = try execute("BOXPLOT C1 C2;\nFREQUENCY C3.")
        XCTAssertEqual(boxes.compactMap { $0.boxplots?.first?.panels.first?.groups.first?.count }, [5, 5])
        XCTAssertEqual(boxes.compactMap { $0.boxplots?.first?.panels.first?.groups.first?.summary?.median }, [20, 3])
    }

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

        let fixed = try reopen("INDPLOT C1;\nNOJITTER.")
        let fixedPlot = try XCTUnwrap(fixed.first?.individualValuePlots?.first)
        XCTAssertEqual(fixedPlot.jitter, .init(x: 0, y: 0))
        let offset = try reopen("INDPLOT C1;\nJITTER 0.025 0.01.")
        let offsetPlot = try XCTUnwrap(offset.first?.individualValuePlots?.first)
        XCTAssertEqual(offsetPlot.jitter, .init(x: 0.025, y: 0.01))
        XCTAssertEqual(offsetPlot.panels, fixedPlot.panels)
        for verb in ["BOXPLOT", "INDPLOT"] {
            let command = verb + " (C1 C2);\nPANEL;\nPANEL C3;\nVLAST;\nRC 2 2;\nMARGIN 0.05."
            let graph = try XCTUnwrap(reopen(command).first)
            let labels = graph.boxplots?.first?.panels.map(\.label) ?? graph.individualValuePlots?.first?.panels.map(\.label)
            XCTAssertEqual(labels, ["Volume · A", "Measure · A", "Volume · B", "Measure · B"])
            let layout = try XCTUnwrap(graph.boxplots?.first?.panelLayout ?? graph.individualValuePlots?.first?.panelLayout)
            XCTAssertEqual(layout, .init(rows: 2, columns: 2, margin: 0.05, variablesFirst: false))
            let issue = try SessionCommands.execute(command.replacingOccurrences(of: "RC 2 2", with: "RC 1 2"),
                                                    workbook: workbook, sheetID: sheet.id).issue
            XCTAssertTrue(issue?.contains("не вмещает") == true)
        }
        let observations = try reopen("INDPLOT (C1 C2);\nPANEL;\nPANEL C3;\nSAME 2.")
        let plot = try XCTUnwrap(observations.first?.individualValuePlots?.first)
        XCTAssertEqual(plot.panels.map(\.label), ["Volume · A", "Volume · B", "Measure · A", "Measure · B"])
        XCTAssertEqual(plot.panels.map { $0.groups.first?.values.count }, [6, 6, 6, 6])
        XCTAssertEqual(plot.panels.first?.groups.first?.values, [0, 10, 10, 10, 10, 10])
        XCTAssertEqual(plot.valueRange, 0...22)
    }
}
