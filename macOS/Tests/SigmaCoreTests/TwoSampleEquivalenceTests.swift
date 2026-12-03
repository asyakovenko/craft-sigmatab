import Foundation
import XCTest
@testable import SigmaCore

final class TwoSampleEquivalenceTests: XCTestCase {
    func testPublishedCatFoodAndMPX() throws {
        let folder = ProcessInfo.processInfo.environment["MINITAB_EQUIVALENCE_TWO_SAMPLES"].map { URL(fileURLWithPath: $0) }
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Documents/REA/Minitab-22/20261125-analysis-components/two-sample-equivalence")
        let file = folder.appendingPathComponent("CatFoodProtein.MWX")
        guard FileManager.default.fileExists(atPath: file.path) else { throw XCTSkip("Provide CatFoodProtein.MWX.") }
        let book = try WorkbookReading.read(file)
        let sheet = try XCTUnwrap(book.sheets.first)
        let test = try XCTUnwrap(sheet.columns.first { $0.name == "Discount" })
        let reference = try XCTUnwrap(sheet.columns.first { $0.name == "Original" })
        let execution = try SessionCommands.execute("""
        TOST \(test.id) \(reference.id);
          LLIMIT -0.5;
          ULIMIT 0.5;
          UEVARIANCE;
          GINTERVAL;
          GHISTOGRAM;
          GINDPLOT;
          GBOXPLOT;
          TDSTATISTICS;
          TTEST.
        """, workbook: book, sheetID: sheet.id)
        XCTAssertNil(execution.issue)
        XCTAssertEqual(execution.workbook, book)
        let report = try XCTUnwrap(execution.reports.first)
        let tables = try XCTUnwrap(report.minitabTables)
        let interval = try XCTUnwrap(tables.compactMap(OneSampleEquivalence.Plot.init(table:)).first)
        XCTAssertEqual(interval.difference, -0.121222222222, accuracy: 1e-12)
        XCTAssertEqual(try XCTUnwrap(interval.lower), -0.483449456582, accuracy: 1e-12)
        XCTAssertEqual(try XCTUnwrap(interval.upper), 0.241005012138, accuracy: 1e-12)
        XCTAssertEqual(interval.decision, "Эквивалентность подтверждена")
        let tests = try XCTUnwrap(tables.first { $0.headers == ["H₀", "DF", "T", "p"] }?.rows)
        XCTAssertEqual(tests.compactMap { $0[1].number }, [12, 12])
        XCTAssertEqual(try XCTUnwrap(tests[0][3].number), 0.043501839933, accuracy: 1e-12)
        XCTAssertEqual(report.tTestPlots?.samples.map { $0.values.count }, [10, 9])
        let project = SigmaProject(workbook: book, runs: [report])
        XCTAssertEqual(try SigmaProject.decode(project.encode()), project)
        let path = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".MPX")
        defer { try? FileManager.default.removeItem(at: path) }
        try MinitabProjectWriting.encode(project).write(to: path)
        let reopened = try WorkbookReading.openProject(path)
        XCTAssertEqual(reopened.runs.first?.minitabTables?.filter { !TTestPlots.isPlotTable($0) }, tables)
        XCTAssertEqual(reopened.runs.first?.tTestPlots, report.tTestPlots)
        XCTAssertEqual(reopened.runs.first?.inputs, ["Discount", "Original"])
        XCTAssertEqual(reopened.runs.first?.minitabGraphs?.filter { $0.histograms != nil }.count, 2)
    }

    func testStackedReferenceSummaryAndRatios() throws {
        let book = try DelimitedWorkbook.read(Data("""
        Response,Group,Test,Reference
        10,Test,10,9
        12,Test,12,11
        14,Test,14,13
        11,Test,11,10
        9,Standard,,
        11,Standard,,
        13,Standard,,
        10,Standard,,
        """.utf8), name: "Independent")
        let results = try SessionCommands.execute("""
        TOST C1 C2;
          STACKED;
          REFERENCE "Standard";
          LLIMIT 0;
          TTEST.
        TOST 4 11.75 1.707825127659933 4 10.75 1.707825127659933;
          LLIMIT 0;
          TTEST.
        TOST C3 C4;
          RATIO;
          LLIMIT 0.8;
          ULIMIT 1.25;
          CIALT;
          GINTERVAL;
          TTEST.
        TOST C3 C4;
          LOG;
          LLIMIT 0.8;
          ULIMIT 1.25;
          CIALT;
          GINTERVAL;
          TTEST.
        """, workbook: book, sheetID: 0)
        XCTAssertNil(results.issue)
        guard results.reports.count == 4 else { XCTFail("Expected four reports"); return }
        let rows = try results.reports.prefix(2).map { try XCTUnwrap($0.minitabTables?.last?.rows.first) }
        XCTAssertEqual(try XCTUnwrap(rows[0].last?.number), try XCTUnwrap(rows[1].last?.number), accuracy: 1e-12)
        let plots = try results.reports.suffix(2).map {
            try XCTUnwrap($0.minitabTables?.compactMap(OneSampleEquivalence.Plot.init(table:)).first)
        }
        XCTAssertEqual(plots[0].difference, 11.75 / 10.75, accuracy: 1e-12)
        XCTAssertEqual(plots[0].confidence, 0.90, accuracy: 1e-12)
        XCTAssertEqual(plots[1].difference, pow(10 * 12 * 14 * 11 / (9 * 11 * 13 * 10.0), 0.25), accuracy: 1e-12)
        XCTAssertEqual(try XCTUnwrap(plots[0].lower), 0.886726122693, accuracy: 1e-12)
        XCTAssertEqual(try XCTUnwrap(plots[0].upper), 1.352674496698, accuracy: 1e-12)
        XCTAssertEqual(try XCTUnwrap(plots[1].lower), 0.891214287940, accuracy: 1e-12)
        XCTAssertEqual(try XCTUnwrap(plots[1].upper), 1.344558088044, accuracy: 1e-12)
        XCTAssertTrue(plots.allSatisfy(\.isRatio))
        let undefined = try SessionCommands.execute("""
        TOST 2 1 1 2 0.01 1;
          RATIO;
          LLIMIT 0.8;
          ULIMIT 1.25;
          TTEST;
          GINTERVAL.
        """, workbook: book, sheetID: 0)
        XCTAssertNil(undefined.issue)
        let undefinedTables = try XCTUnwrap(undefined.reports.first?.minitabTables)
        XCTAssertTrue(undefinedTables.compactMap(OneSampleEquivalence.Plot.init(table:)).isEmpty)
        XCTAssertTrue(undefinedTables.contains { $0.title == "Доверительный интервал" })
        for text in [
            "TOST C1 C2;\n STACKED;\n REFERENCE \"Unknown\";\n LLIMIT 0.",
            "TOST C3 C4;\n RATIO;\n LLIMIT 0.",
            "TOST 4 11.75 1 4 10.75 1;\n LOG;\n LLIMIT 0.8."
        ] {
            let invalid = try SessionCommands.execute(text, workbook: book, sheetID: 0)
            XCTAssertNotNil(invalid.issue, text)
            XCTAssertEqual(invalid.workbook, book)
            XCTAssertTrue(invalid.reports.isEmpty)
        }
    }
}
