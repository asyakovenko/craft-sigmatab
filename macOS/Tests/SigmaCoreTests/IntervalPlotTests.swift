import Foundation
import XCTest
@testable import SigmaCore

final class IntervalPlotTests: XCTestCase {
    func testByPanelsOverlayAndSharedRangeSurviveMPX() throws {
        let sheet = Worksheet(id: 1, name: "Layout", rowCount: 6, columns: [
            Column(id: "C1", name: "A", kind: .numeric, values: [1, 2, 3, 7, 8, 9].map(Cell.number)),
            Column(id: "C2", name: "B", kind: .numeric, values: [11, 12, 13, 17, 18, 19].map(Cell.number)),
            Column(id: "C3", name: "Batch", kind: .text, values: ["Low", "Low", "Low", "High", "High", "High"].map(Cell.text))
        ])
        let workbook = Workbook(name: sheet.name, sheets: [sheet])
        func execute(_ command: String) throws -> [MinitabProjectGraph.IndividualValuePlot] {
            let result = try SessionCommands.execute(command, workbook: workbook, sheetID: sheet.id)
            XCTAssertNil(result.issue)
            let report = try XCTUnwrap(result.reports.first)
            let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
            defer { try? FileManager.default.removeItem(at: file) }
            let project = SigmaProject(workbook: result.workbook, runs: result.reports)
            try MinitabProjectWriting.encode(project).write(to: file)
            let output = try WorkbookReading.openProject(file)
            XCTAssertEqual(output.runs.first?.minitabGraphs, report.minitabGraphs)
            let graphs = try XCTUnwrap(output.runs.first?.minitabGraphs)
            return graphs.flatMap { $0.individualValuePlots ?? [] }
        }
        let laidOut = try execute("INTPLOT C1 C2;\nPANEL.")
        XCTAssertEqual(laidOut.count, 1)
        XCTAssertEqual(laidOut.first?.panels.map(\.label), ["A", "B"])

        let byCategory = try execute("INTPLOT C1 C2;\nPANEL;\nPANEL C3;\nVLAST;\nRC 2 2;\nMARGIN .04.")
        XCTAssertEqual(byCategory.first?.panels.map(\.label), ["A · High", "B · High", "A · Low", "B · Low"])
        XCTAssertEqual(byCategory.first?.panelLayout, .init(rows: 2, columns: 2, margin: 0.04, variablesFirst: false))
        let byResponse = try execute("INTPLOT C1 C2;\nPANEL;\nPANEL C3;\nVFIRST;\nRC 1 4.")
        XCTAssertEqual(byResponse.first?.panels.map(\.label), ["A · High", "A · Low", "B · High", "B · Low"])
        XCTAssertEqual(byResponse.first?.panelLayout, .init(rows: 1, columns: 4, variablesFirst: true))

        for command in ["INTPLOT C1 C2;\nPANEL;\nRC 1 1.", "INTPLOT C1 C2;\nPANEL;\nMARGIN .26.",
                        "INTPLOT C1 C2;\nPANEL;\nVLAST.", "INTPLOT C1 C2;\nRC 0 2."] {
            let invalid = try SessionCommands.execute(command, workbook: workbook, sheetID: sheet.id)
            XCTAssertNotNil(invalid.issue, command)
            XCTAssertTrue(invalid.reports.isEmpty, command)
        }

        let overlaid = try execute("INTPLOT C1 C2;\nOVERLAY;\nPANEL C3;\nSAME 2.")
        let plot = try XCTUnwrap(overlaid.first)
        XCTAssertEqual(overlaid.count, 1)
        XCTAssertEqual(plot.panels.map(\.label), ["High", "Low"])
        XCTAssertEqual(plot.panels[0].groups.map(\.mean), [8, 18])
        XCTAssertEqual(plot.panels[1].groups.map(\.mean), [2, 12])
        XCTAssertEqual(plot.panels[0].groups.map(\.series), ["A", "B"])
        let range = try XCTUnwrap(plot.valueRange)
        XCTAssertLessThan(range.lowerBound, 1)
        XCTAssertGreaterThan(range.upperBound, 19)

        let separate = try execute("INTPLOT C1 C2;\nOVERLAY;\nSEPARATE C3;\nSAME 2.")
        XCTAssertEqual(separate.count, 2)
        XCTAssertEqual(separate.map(\.valueRange), [range, range])
    }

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
