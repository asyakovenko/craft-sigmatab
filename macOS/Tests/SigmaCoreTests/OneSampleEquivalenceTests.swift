import Foundation
import XCTest
@testable import SigmaCore

final class OneSampleEquivalenceTests: XCTestCase {
    func testShiftedMeanDoesNotFalselyConfirmEquivalence() throws {
        let y: [Double] = [-10, 8, 4, 12, -2, -4, 6, -6, -6, 6, -4, -2, 12, 4, 8, -10]
        let column = Column(id: "C1", name: "Y", kind: .numeric, values: y.map { .number(1e16 + $0) })
        let sheet = Worksheet(id: 0, name: "Test", rowCount: y.count, columns: [column])
        let output = try SessionCommands.execute("TOST C1 10000000000000000;\nLLIMIT -4;\nULIMIT 4.",
                                                 workbook: Workbook(name: "Test", sheets: [sheet]), sheetID: 0)
        let tables = try XCTUnwrap(output.reports.first?.minitabTables)
        let estimate = try XCTUnwrap(tables.first { $0.title?.hasPrefix("Разность") == true })
        XCTAssertEqual(estimate.rows.first?.first?.number, 1)
        let row = try XCTUnwrap(tables.first { $0.title == "Решение" }?.rows.first)
        XCTAssertEqual(try XCTUnwrap(row[2].number), 0.06228024488312137, accuracy: 1e-12)
        XCTAssertEqual(row[3].text, "Эквивалентность не подтверждена")
    }

    func testPublishedSnackBagSealAndProjectRoundTrip() throws {
        let fallback = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Documents/REA/Minitab-22/20261125-analysis-components/one-sample-equivalence")
        let folder = ProcessInfo.processInfo.environment["MINITAB_EQUIVALENCE_SAMPLES"].map { URL(fileURLWithPath: $0) } ?? fallback
        let path = folder.appendingPathComponent("SnackBagSeal.MWX")
        guard FileManager.default.fileExists(atPath: path.path) else { throw XCTSkip("Provide SnackBagSeal.MWX.") }
        let book = try WorkbookReading.read(path)
        let sheet = try XCTUnwrap(book.sheets.first)
        let source = try XCTUnwrap(sheet.columns.first { $0.name == "Force" })
        let output = try SessionCommands.execute("""
        TOST \(source.id) 4.2;
          LLIMIT -0.1;
          ULIMIT 0.1;
          RMEAN;
          GINTERVAL;
          GHISTOGRAM;
          GINDPLOT;
          GBOXPLOT;
          TMETHOD;
          TDSTATISTICS;
          TDMEAN;
          TTEST.
        """, workbook: book, sheetID: sheet.id)
        XCTAssertNil(output.issue)
        XCTAssertEqual(output.workbook, book)
        let report = try XCTUnwrap(output.reports.first)
        let tables = try XCTUnwrap(report.minitabTables)
        XCTAssertTrue(tables.contains { $0.rows.contains { $0.contains(.number(28)) } })
        let pValues = tables.flatMap(\.rows).filter { $0.count == 4 && $0[1].number == 27 }.compactMap { $0[3].number }
        XCTAssertEqual(pValues.count, 2)
        XCTAssertEqual(try XCTUnwrap(pValues.max()), 0.169, accuracy: 0.0005)
        let plotted = try XCTUnwrap(tables.compactMap(OneSampleEquivalence.Plot.init(table:)).first)
        XCTAssertEqual(plotted.difference, 0.285, accuracy: 1e-12)
        XCTAssertEqual(plotted.lower, 0)
        XCTAssertEqual(try XCTUnwrap(plotted.upper), 0.520586, accuracy: 0.000001)
        XCTAssertEqual(plotted.confidence, 0.95)
        XCTAssertEqual(plotted.decision, "Эквивалентность не подтверждена")
        XCTAssertEqual(report.tTestPlots?.kinds, [.histogram, .individual, .boxplot])
        let project = SigmaProject(workbook: book, runs: [report])
        XCTAssertEqual(try SigmaProject.decode(project.encode()), project)
        let mpx = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".MPX")
        defer { try? FileManager.default.removeItem(at: mpx) }
        try MinitabProjectWriting.encode(project).write(to: mpx)
        let reopened = try WorkbookReading.openProject(mpx)
        XCTAssertEqual(reopened.runs.first?.minitabTables?.filter { !TTestPlots.isPlotTable($0) }, tables)
        XCTAssertEqual(reopened.runs.first?.tTestPlots, report.tTestPlots)
        XCTAssertEqual(reopened.runs.first?.inputs, ["Force"])
        XCTAssertEqual(reopened.workbook.sheets.first?.columns.first?.values, sheet.columns.first?.values)
    }

    func testSummariesOneSidedAndInvalidOptions() throws {
        let book = try DelimitedWorkbook.read(Data("X\n1".utf8), name: "TOST")
        let commands = """
        TOST 28 4.485 0.73188 4.2; LLIMIT -0.1; ULIMIT 0.1; RMEAN; CIALT; GINTERVAL; TDMEAN; TTEST.
        TOST 28 4.485 0.73188 4.2; LLIMIT 0; TTEST.
        TOST 28 4.485 0.73188 4.2; ULIMIT 0; TTEST.
        TOST 28 4.485 0.73188 4.2; LLIMIT 0.02; ULIMIT 1.2; GINTERVAL; TTEST.
        """
        let result = try SessionCommands.execute(commands.replacingOccurrences(of: "; ", with: ";\n"), workbook: book, sheetID: 0)
        XCTAssertNil(result.issue)
        XCTAssertEqual(result.reports.count, 4)
        guard result.reports.count == 4 else { return }
        let alternate = try XCTUnwrap(result.reports[0].minitabTables).flatMap(\.rows).flatMap { $0 }.compactMap(\.number)
        XCTAssertTrue(alternate.contains { abs($0 - 0.049414) < 0.000002 })
        let lower = try XCTUnwrap(result.reports[1].minitabTables?.last?.rows.first?.last?.number)
        let upper = try XCTUnwrap(result.reports[2].minitabTables?.last?.rows.first?.last?.number)
        XCTAssertEqual(lower, 0.0245, accuracy: 0.001)
        XCTAssertEqual(lower + upper, 1, accuracy: 1e-12)
        let positive = try XCTUnwrap(result.reports[3].minitabTables?.compactMap(OneSampleEquivalence.Plot.init(table:)).first)
        XCTAssertEqual(positive.upper, 0.61)
        XCTAssertEqual(positive.decision, "Эквивалентность подтверждена")
        for command in ["TOST 1 4.485 0.73188 4.2; LLIMIT 0.",
                        "TOST 28 4.485 0.73188 -4.2; LLIMIT -0.1; ULIMIT 0.1; RMEAN.",
                        "TOST 28 4.485 0.73188 4.2; LLIMIT 0.1; ULIMIT -0.1.",
                        "TOST 28 4.485 0.73188 4.2; LLIMIT -0.1; ULIMIT 0.1; CIALT; ALPHA 0.3.",
                        "TOST 28 4.485 0.73188 4.2; LLIMIT 0; GHISTOGRAM."] {
            let invalid = try SessionCommands.execute(command.replacingOccurrences(of: "; ", with: ";\n"), workbook: book, sheetID: 0)
            XCTAssertNotNil(invalid.issue, command)
            XCTAssertTrue(invalid.reports.isEmpty)
            XCTAssertEqual(invalid.workbook, book)
        }
    }
}
