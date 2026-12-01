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
        XCTAssertEqual(format, .grayTIFF)
        XCTAssertEqual(dpi, 240)
        XCTAssertEqual(defaultFormat, .png)
        XCTAssertNil(defaultDPI)
        for invalid in ["TIF.", "GSAVE 'wrong.jpg';\nTIF.", "GSAVE;\nRESOLUTION 0.",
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
