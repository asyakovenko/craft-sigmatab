import XCTest
@testable import SigmaCore

final class ScatterPlot3DTests: XCTestCase {
    func testGeneratedAxisTicksPreserveFiniteEndpointsAndAvoidDuplicates() {
        var axis = ScatterPlot3D.Axis()
        axis.minimum = 0
        axis.maximum = 1e308
        XCTAssertEqual(axis.displayedTicks, [0, 2.5e307, 5e307, 7.5e307, 1e308])
        let low = 1e16
        axis.minimum = low
        axis.maximum = low.nextUp
        XCTAssertEqual(axis.displayedTicks, [low, low.nextUp])
        axis.minimum = -1e16
        axis.maximum = 1
        XCTAssertEqual(axis.displayedTicks.last, 1)
    }

    func testGroupedSymbolListsAndColumnsSurviveReopening() throws {
        let book = try DelimitedWorkbook.read(Data("X,Y,Z,Group,Types,Colors\n1,3,5,A,2,25\n2,4,6,B,3,74\n".utf8), name: "Symbols")
        for attributes in ["TYPE 2 3;\nCOLOR 25 74", "TYPE C5;\nCOLOR C6"] {
            let result = try SessionCommands.execute("PLTX C3*C2*C1;\nSYMBOL C4;\n\(attributes).", workbook: book, sheetID: 0)
            XCTAssertNil(result.issue)
            let run = try XCTUnwrap(result.reports.first)
            if attributes.contains("C5") { XCTAssertEqual(run.minitabSourceColumns, ["C3", "C2", "C1", "C4", "C5", "C6"]) }
            let project = try SigmaProject.decode(SigmaProject(workbook: book, runs: [run]).encode())
            let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
            defer { try? FileManager.default.removeItem(at: url) }
            try MinitabProjectWriting.encode(project).write(to: url)
            let reopened = try WorkbookReading.openProject(url)
            XCTAssertEqual(reopened.runs.first?.minitabTables, run.minitabTables)
            let plot = try XCTUnwrap(reopened.runs.first?.minitabTables.flatMap { ScatterPlot3D.plots(in: $0).first?.plot })
            XCTAssertEqual(plot.points.count, 2)
            XCTAssertEqual(plot.settings.groupSymbols, [2, 3])
            XCTAssertEqual(plot.settings.groupColors, [25, 74])
        }
        for attributes in ["TYPE 2 3 4", "COLOR 25 74 26", "TYPE 2 41", "COLOR 25 1"] {
            let result = try SessionCommands.execute("PLTX C3*C2*C1;\nSYMBOL C4;\n\(attributes).", workbook: book, sheetID: 0)
            XCTAssertNotNil(result.issue, attributes)
        }
        let missing = try DelimitedWorkbook.read(Data("X,Y,Z,Group,Types\n1,3,5,A,2\n2,4,6,B,\n3,5,7,B,3\n".utf8), name: "Missing")
        let result = try SessionCommands.execute("PLTX C3*C2*C1;\nSYMBOL C4;\nTYPE C5.", workbook: missing, sheetID: 0)
        XCTAssertNotNil(result.issue)
    }

    func testSymbolSettingsAndRowsSurviveProjectReopen() throws {
        let book = try DelimitedWorkbook.read(Data("X,Y,Z,Group\n1,3,5,A\n2,4,6,B\n".utf8), name: "Symbols")
        let result = try SessionCommands.execute("PLTX C3 * C2 * C1;\nSYMBOL C4;\nTYPE 2;\nCOLOR 25;\nSIZE 2.", workbook: book, sheetID: 0)
        XCTAssertNil(result.issue)
        let run = try XCTUnwrap(result.reports.first)
        let original = try XCTUnwrap(ScatterPlot3D.plots(in: try XCTUnwrap(run.minitabTables)).first?.plot)
        XCTAssertEqual(original.settings.symbol, 2)
        XCTAssertEqual(original.settings.color, 25)
        XCTAssertEqual(original.settings.symbolSize, 2)
        XCTAssertEqual(original.points.map(\.row), [1, 2])
        let native = try SigmaProject.decode(SigmaProject(workbook: book, runs: [run]).encode())
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: url) }
        try MinitabProjectWriting.encode(native).write(to: url)
        let reopened = try WorkbookReading.openProject(url)
        let saved = try XCTUnwrap(reopened.runs.first?.minitabTables.flatMap { ScatterPlot3D.plots(in: $0).first?.plot })
        XCTAssertEqual(saved.settings.symbol, 2)
        XCTAssertEqual(saved.settings.color, 25)
        XCTAssertEqual(saved.settings.symbolSize, 2)
        XCTAssertEqual(saved.points.map(\.row), [1, 2])
    }

    func testSessionProjectsSelectedRowsAndReopensTheGroupedPoints() throws {
        let csv = "Time,Temp,Quality,Operator\n24,350,0.1,A\n26,350,0.2,B\n28,350,,A\n34,425,8.5,B\n38,475,0.2,A"
        let book = try DelimitedWorkbook.read(Data(csv.utf8), name: "Dinner")
        let sheet = book.sheets[0]
        let command = """
        PLTX C3*C2*C1;
          PROJECT C4;
            DIRECTION 3;
            BASE 0;
          SYMBOL C4;
          EXCLUDE;
            ROWS 5;
          GSAVE "Dinner.png";
            PNGC.
        """
        let output = try SessionCommands.execute(command, workbook: book, sheetID: sheet.id)
        XCTAssertNil(output.issue)
        XCTAssertEqual(output.history.count, 1)
        XCTAssertEqual(output.graphExports.map(\.path), ["Dinner.png"])
        XCTAssertEqual(output.workbook, book)
        let report = try XCTUnwrap(output.reports.first)
        let tables = try XCTUnwrap(report.minitabTables)
        XCTAssertEqual(report.minitabSourceColumns, ["C3", "C2", "C1", "C4"])
        XCTAssertEqual(tables.last?.rows, [
            [.number(1), .number(24), .number(350), .number(0.1), .text("A"), .number(0)],
            [.number(2), .number(26), .number(350), .number(0.2), .text("B"), .number(0)],
            [.number(4), .number(34), .number(425), .number(8.5), .text("B"), .number(0)]
        ])

        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: url) }
        try MinitabProjectWriting.encode(SigmaProject(workbook: book, runs: [report])).write(to: url)
        let reopened = try WorkbookReading.openProject(url)
        XCTAssertEqual(reopened.runs.first?.minitabTables, tables)
        XCTAssertEqual(reopened.runs.first?.minitabSourceColumns, report.minitabSourceColumns)
        XCTAssertEqual(reopened.workbook.sheets.first?.columns.map(\.values), sheet.columns.map(\.values))
    }

    func testMissingRowsFollowOmitMissingAndRestoreAxisScales() throws {
        let book = try DelimitedWorkbook.read(Data("X,Y,Z,Group\n1,2,3,A\n2,3,4,\n3,,5,B\n4,5,6,B\n".utf8), name: "Missing")
        let sheet = book.sheets[0]
        func reopenedPlot(_ command: String) throws -> (original: ScatterPlot3D, restored: ScatterPlot3D) {
            let output = try SessionCommands.execute(command, workbook: book, sheetID: sheet.id)
            XCTAssertNil(output.issue)
            let report = try XCTUnwrap(output.reports.first)
            let original = try XCTUnwrap(ScatterPlot3D.plots(in: try XCTUnwrap(report.minitabTables)).first?.plot)
            let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
            defer { try? FileManager.default.removeItem(at: url) }
            try MinitabProjectWriting.encode(SigmaProject(workbook: book, runs: [report])).write(to: url)
            let reopened = try WorkbookReading.openProject(url)
            let restored = try XCTUnwrap(reopened.runs.first?.minitabTables.flatMap { ScatterPlot3D.plots(in: $0).first?.plot })
            return (original, restored)
        }

        let kept = try reopenedPlot("PLTX C3*C2*C1;\nSYMBOL C4;\nSIZE 2;\nNOLEGEND.")
        XCTAssertFalse(kept.original.settings.omitMissing)
        XCTAssertEqual(kept.original.points.map(\.row), [1, 2, 4])
        XCTAssertEqual(kept.original.points.map(\.group), [[.text("A")], [.missing], [.text("B")]])
        XCTAssertEqual(kept.original.settings.symbolSize, 2)
        XCTAssertFalse(kept.original.settings.legend)
        XCTAssertEqual(kept.restored.points.map(\.row), [1, 2, 4])
        XCTAssertEqual(kept.restored.points.map(\.group), [[.text("A")], [.missing], [.text("B")]])
        XCTAssertEqual(kept.restored.settings.axes.map(\.minimum), kept.original.settings.axes.map(\.minimum))
        XCTAssertEqual(kept.restored.settings.axes.map(\.maximum), kept.original.settings.axes.map(\.maximum))
        XCTAssertEqual(kept.restored.settings.axes.map(\.ticks), kept.original.settings.axes.map(\.ticks))
        XCTAssertFalse(kept.restored.settings.omitMissing)
        XCTAssertEqual(kept.restored.settings.symbolSize, 2)
        XCTAssertFalse(kept.restored.settings.legend)

        let omitted = try reopenedPlot("PLTX C3*C2*C1;\nSYMBOL C4;\nNOMISS.")
        XCTAssertTrue(omitted.original.settings.omitMissing)
        XCTAssertEqual(omitted.original.points.map(\.row), [1, 4])
        XCTAssertTrue(omitted.restored.settings.omitMissing)
        XCTAssertEqual(omitted.restored.points.map(\.row), [1, 4])
        XCTAssertEqual(omitted.restored.settings.axes.map(\.minimum), omitted.original.settings.axes.map(\.minimum))
        XCTAssertEqual(omitted.restored.settings.axes.map(\.maximum), omitted.original.settings.axes.map(\.maximum))
    }
}
