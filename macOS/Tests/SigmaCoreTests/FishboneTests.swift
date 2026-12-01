import Foundation
import XCTest
@testable import SigmaCore

final class FishboneTests: XCTestCase {
    func testSurfaceFlawsFromPublishedWorksheetAndRoundTrip() throws {
        guard let folder = ProcessInfo.processInfo.environment["MINITAB_FISHBONE_SAMPLES"] else {
            throw XCTSkip("MINITAB_FISHBONE_SAMPLES is not set")
        }
        let workbook = try WorkbookReading.read(URL(fileURLWithPath: folder).appendingPathComponent("SurfaceFlaws.MWX"))
        let script = """
            FISHBONE;
                BRANCH 1 'Man';
                SUBBRANCH 3 C7;
                BRANCH 2 C2;
                SUBBRANCH 4 C8;
                BRANCH 3 C3;
                BRANCH 4 C4;
                BRANCH 5 C5;
                SUBBRANCH 1 C9;
                BRANCH 6 C6;
                EFFECT "Surface Flaws".
            """
        let result = try SessionCommands.execute(script, workbook: workbook, sheetID: 0)
        XCTAssertNil(result.issue)
        let run = try XCTUnwrap(result.reports.first)
        let table = try XCTUnwrap(run.minitabTables?.first)
        let plot = try XCTUnwrap(Fishbone(table: table))
        XCTAssertEqual(plot.effect, "Surface Flaws")
        XCTAssertEqual(plot.branches.map(\.number), [1, 2, 3, 4, 5, 6])
        XCTAssertEqual(plot.branches.map(\.label), Fishbone.defaultLabels)
        XCTAssertEqual(plot.branches.map { $0.causes.count }, [4, 4, 3, 3, 3, 2])
        XCTAssertEqual(plot.branches[0].causes[2].subcauses, ["Mentors", "Testing"])
        XCTAssertEqual(plot.branches[1].causes[3].subcauses, ["Too slow", "Erratic"])
        XCTAssertEqual(plot.branches[4].causes[0].subcauses, ["Accuracy", "Condition"])
        XCTAssertEqual(run.minitabSourceColumns?.sorted(), (1...9).map { "C\($0)" })

        let project = SigmaProject(workbook: workbook, runs: [run])
        XCTAssertEqual(try SigmaProject.decode(project.encode()), project)
        let folderURL = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folderURL, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folderURL) }
        let native = folderURL.appendingPathComponent("Surface-Flaws.mpx")
        try MinitabProjectWriting.encode(project).write(to: native, options: .atomic)
        let reopened = try WorkbookReading.openProject(native)
        XCTAssertEqual(reopened.workbook.sheets.first?.columns.map(\.values), workbook.sheets.first?.columns.map(\.values))
        let restored = try XCTUnwrap(reopened.runs.first)
        XCTAssertEqual(restored.minitabTables, run.minitabTables)
        XCTAssertEqual(restored.minitabCommandLines, run.minitabCommandLines)
    }

    func testFigureUnitEllipsesSurviveProjectExchangeAndGraphOptions() throws {
        let sheet = Worksheet(id: 0, name: "Review", rowCount: 0, columns: [])
        let workbook = Workbook(name: "Review", sheets: [sheet])
        let result = try SessionCommands.execute("""
            LET K1 = 0.1.
            FISHBONE;
                BRANCH 1 "Manual entry";
                EFFECT "Incorrect invoices";
                ELLIPSE K1 .2 .4 .5;
                    UNIT 0;
                    ECOLOR 25;
                    ESIZE 2;
                ELLIPSE .7 .1 .9 .3 .8 .4 .6 .2;
                    TYPE 1;
                    COLOR 44;
                    ETYPE 3.
            """, workbook: workbook, sheetID: 0)
        XCTAssertNil(result.issue)
        let run = try XCTUnwrap(result.reports.first)
        let chart = try XCTUnwrap(run.minitabTables.flatMap(Fishbone.init(tables:)))
        XCTAssertEqual(chart.ellipses.count, 2)
        XCTAssertEqual(chart.ellipses.first?.edge, .red)
        XCTAssertEqual(chart.ellipses.first?.lineWidth, 2)
        XCTAssertEqual(chart.ellipses.last?.fill, .yellow)
        XCTAssertEqual(chart.ellipses.last?.lineType, 3)
        let edited = try Fishbone.annotate(run, with: Array(chart.ellipses.suffix(1)))
        XCTAssertEqual(edited.id, run.id)
        XCTAssertEqual(edited.minitabTables?.first, run.minitabTables?.first)
        let restoredOptions = try Fishbone.options(for: edited, in: result.worksheet)
        XCTAssertEqual(restoredOptions.ellipses, Array(chart.ellipses.suffix(1)))
        let project = SigmaProject(workbook: result.workbook, runs: [edited])
        XCTAssertEqual(try SigmaProject.decode(project.encode()), project)
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let path = folder.appendingPathComponent("Ellipses.mpx")
        try MinitabProjectWriting.encode(project).write(to: path, options: .atomic)
        let mp = try WorkbookReading.openProject(path)
        XCTAssertEqual(mp.runs.first?.minitabTables.flatMap(Fishbone.init(tables:))?.ellipses, restoredOptions.ellipses)
        XCTAssertEqual(try Fishbone.annotate(edited, with: []).minitabTables, [try XCTUnwrap(run.minitabTables?.first)])
        for invalid in ["ELLIPSE 0 0 .4 .4;\nUNIT 1.", "ELLIPSE 0 0 0 .4.", "ECOLOR 25."] {
            let outcome = try SessionCommands.execute("FISHBONE;\n" + invalid, workbook: workbook, sheetID: 0)
            XCTAssertNotNil(outcome.issue, invalid)
            XCTAssertTrue(outcome.reports.isEmpty, invalid)
        }
    }

    func testEditingTheSavedDiagramKeepsWorksheetBindingsAndReportID() throws {
        let causes = Column(id: "C1", name: "Findings", kind: .text, values: [.text("Manual entry"), .text("Old software")])
        let details = Column(id: "C2", name: "Details", kind: .text, values: [.text("Wrong field"), .missing])
        let sheet = Worksheet(id: 0, name: "Review", rowCount: 2, columns: [causes, details])
        let workbook = Workbook(name: "Review", sheets: [sheet])
        let result = try SessionCommands.execute("""
            FISHBONE;
                BRANCH 1 'Findings';
                SUBBRANCH 1 C2;
                NOEMPTY;
                EFFECT "Invoice errors";
                WTITLE "Investigate";
                GSAVE "original.png".
            """, workbook: workbook, sheetID: 0)
        let original = try XCTUnwrap(result.reports.first)
        let settings = try Fishbone.options(for: original, in: sheet)
        XCTAssertEqual(settings.branches[1]?.input, .column("C1"))
        XCTAssertEqual(settings.branches[1]?.children[1], .column("C2"))
        XCTAssertEqual(settings.windowTitle, "Investigate")
        XCTAssertTrue(settings.hideEmpty)
        let renamed = Column(id: "C1", name: "Causes", kind: .text, values: causes.values)
        let changedSheet = Worksheet(id: 0, name: sheet.name, rowCount: 2, columns: [renamed, details])
        XCTAssertEqual(try Fishbone.options(for: original, in: changedSheet).branches[1]?.input, .column("C1"))
        let amended = try Fishbone.edit(original, commands: [
            "FISHBONE", "BRANCH 1 C1", "SUBBRANCH 1 C2", "BRANCH 2 \"Rejected invoice\"",
            "EFFECT \"Incorrect totals\"", "WTITLE \"Investigate\"", "NOEMPTY"
        ], in: sheet)
        XCTAssertEqual(amended.id, original.id)
        XCTAssertEqual(amended.inputs, original.inputs)
        XCTAssertFalse(amended.minitabCommandLines?.contains(where: { $0.contains("GSAVE") }) ?? true)
        let graph = try XCTUnwrap((amended.minitabTables?.first).flatMap(Fishbone.init(table:)))
        XCTAssertEqual(graph.effect, "Incorrect totals")
        XCTAssertEqual(graph.branches.map(\.number), [1, 2])
        XCTAssertEqual(graph.branches[0].causes.first?.subcauses, ["Wrong field"])
        let project = SigmaProject(workbook: workbook, runs: [amended])
        XCTAssertEqual(try SigmaProject.decode(project.encode()), project)
        XCTAssertThrowsError(try Fishbone.edit(original, commands: ["FISHBONE", "GSAVE \"other.png\""], in: sheet))
    }

    func testLongColumnLabelsPreserveSourceAndLiteralCausesInSavedProjects() throws {
        let prefix = "1234567890123456789é"
        let long = prefix + " continued"
        let column = Column(id: "C1", name: "Causes", kind: .text, values: [.text(prefix), .text(long)])
        let sheet = Worksheet(id: 0, name: "Review", rowCount: 2, columns: [column])
        let book = Workbook(name: "Labels", sheets: [sheet])
        let command = "FISH;\nBRAN 1 C1;\nSUBB 1 C1;\nBRAN 2 \"" + long + "\";\nEFFE \"" + long + "\"."
        let result = try SessionCommands.execute(command, workbook: book, sheetID: 0)
        let report = try XCTUnwrap(result.reports.first)
        let project = SigmaProject(workbook: result.workbook, runs: [report])
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let mpx = directory.appendingPathComponent("Labels.mpx")
        try MinitabProjectWriting.encode(project).write(to: mpx)
        for reopened in [try SigmaProject.decode(project.encode()), try WorkbookReading.openProject(mpx)] {
            let saved = try XCTUnwrap(reopened.runs.first)
            let chart = try XCTUnwrap(saved.minitabTables.flatMap(Fishbone.init(tables:)))
            XCTAssertEqual(chart.branches[0].causes.map(\.label), [prefix, prefix])
            XCTAssertEqual(chart.branches[0].causes[0].subcauses, [prefix, prefix])
            XCTAssertEqual(chart.branches[1].causes[0].label, long)
            XCTAssertEqual(chart.effectLabel, prefix)
            XCTAssertEqual(chart.effect, long)
            XCTAssertEqual(reopened.workbook.sheets[0].columns[0].values, column.values)
        }
    }

    func testAbbreviatedBranchInputsAndAnnotationEdits() throws {
        let sheet = Worksheet(id: 0, name: "Workshop", rowCount: 1, columns: [
            Column(id: "C1", name: "Cause", kind: .text, values: [.text("From sheet")])
        ])
        let book = Workbook(name: "Demo", sheets: [sheet])
        let result = try SessionCommands.execute("""
            FISH;
              BRAN 1 'Cause';
              SUBB 1 "Cause";
              BRAN 2 "Cause";
              NOEM;
              EFFE "Invoice";
              WTIT "Review";
              ELLI .1 .2 .4 .5;
              ECOL 25;
              GSAV "invoice.emf".
            """, workbook: book, sheetID: 0)
        XCTAssertNil(result.issue)
        let report = try XCTUnwrap(result.reports.first)
        let options = try Fishbone.options(for: report, in: sheet)
        XCTAssertEqual(options.branches[1]?.input, .column("C1"))
        XCTAssertEqual(options.branches[1]?.children[1], .literals(["Cause"]))
        XCTAssertEqual(options.branches[2]?.input, .literals(["Cause"]))
        XCTAssertEqual(options.windowTitle, "Review")
        XCTAssertEqual(options.effect, "Invoice")
        XCTAssertEqual(options.ellipses.first?.edge, .red)
        let amended = try Fishbone.annotate(report, with: [])
        XCTAssertTrue(try Fishbone.options(for: amended, in: sheet).ellipses.isEmpty)
    }

    func testGSAVEUsesTheGraphTitleAndValidatesRasterOptions() throws {
        let sheet = Worksheet(id: 0, name: "Workshop", rowCount: 0, columns: [])
        let workbook = Workbook(name: "Workshop", sheets: [sheet])
        let result = try SessionCommands.execute("""
            LET K1 = "invoice.tif".
            LET K2 = 240.
            FISHBONE;
                BRANCH 1 "Missing order number";
                EFFECT "Invoice errors";
                TITLE "Verified causes";
                WTITLE "Review";
                GSAVE K1;
                TIFB;
                RESO K2.
            FISHBONE;
                GSAVE.
            """, workbook: workbook, sheetID: 0)
        XCTAssertNil(result.issue)
        XCTAssertEqual(result.reports.first?.title, "Review")
        XCTAssertEqual(result.graphExports.map(\.path), ["invoice.tif", "Minitab"])
        guard case .fishbone(let chart, let title, let format, let dpi) = result.graphExports.first?.plot,
              case .fishbone(_, _, let defaultFormat, let defaultDPI) = result.graphExports.last?.plot else {
            return XCTFail("Expected two diagram exports")
        }
        XCTAssertEqual(chart.effect, "Invoice errors")
        XCTAssertEqual(chart.branches.first?.causes.map(\.label), ["Missing order number"])
        XCTAssertEqual(title, "Verified causes")
        XCTAssertEqual(format, .raster(.grayTIFF))
        XCTAssertEqual(dpi, 240)
        XCTAssertEqual(defaultFormat, .raster(.png))
        XCTAssertNil(defaultDPI)
        for clauses in ["GSAVE \"invoice.emf\".", "GSAVE;\nEMF."] {
            let vector = try SessionCommands.execute("FISHBONE;\nBRANCH 1 \"Invoice\";\n" + clauses, workbook: workbook, sheetID: 0)
            let report = try XCTUnwrap(vector.reports.first)
            guard case .fishbone(_, _, .emf, _) = vector.graphExports.first?.plot else { return XCTFail("Expected EMF") }
            XCTAssertNoThrow(try Fishbone.options(for: report, in: sheet))
        }
        for invalid in ["GSAVE;\nEMF;\nTIF.", "TIF.", "GSAVE 'wrong.jpg';\nTIF.", "GSAVE;\nRESOLUTION 0.",
                        "GSAVE;\nGIF;\nBMP.", "GSAVE;\nGSAV."] {
            let outcome = try SessionCommands.execute("FISHBONE;\n" + invalid, workbook: workbook, sheetID: 0)
            XCTAssertNotNil(outcome.issue, invalid)
            XCTAssertTrue(outcome.graphExports.isEmpty, invalid)
            XCTAssertTrue(outcome.reports.isEmpty, invalid)
        }
    }

    func testLiteralCausesAndBranchOptions() throws {
        let sheet = Worksheet(id: 0, name: "Workshop", rowCount: 0, columns: [])
        let workbook = Workbook(name: "Workshop", sheets: [sheet])
        let result = try SessionCommands.execute("""
            FISHBONE;
                NOLABELS;
                NOEMPTY;
                NAME 3 "Метод";
                BRANCH 3 "Повторная проверка" "Новая проверка";
                SUBBRANCH 2 "Спорное решение";
                EFFECT "Задержка";
                WTITLE "Контроль".
            FISHBONE.
            """, workbook: workbook, sheetID: 0)
        XCTAssertNil(result.issue)
        XCTAssertEqual(result.reports.count, 2)
        XCTAssertEqual(result.reports.first?.title, "Контроль")
        let table = try XCTUnwrap(result.reports.first?.minitabTables?.first)
        let branch = try XCTUnwrap(Fishbone(table: table)?.branches.first)
        XCTAssertEqual(branch.number, 3)
        XCTAssertEqual(branch.label, "Метод")
        XCTAssertEqual(branch.causes.map(\.label), ["Повторная проверка", "Новая проверка"])
        XCTAssertEqual(branch.causes[1].subcauses, ["Спорное решение"])
        XCTAssertEqual((result.reports.last?.minitabTables?.first).flatMap(Fishbone.init(table:))?.branches.count, 6)
        let invalid = try SessionCommands.execute("""
            FISHBONE;
            BRANCH 1 "Вход";
            SUBBRANCH 2 "Причина".
            """, workbook: workbook, sheetID: 0)
        XCTAssertNotNil(invalid.issue)
        XCTAssertTrue(invalid.reports.isEmpty)
    }
}
