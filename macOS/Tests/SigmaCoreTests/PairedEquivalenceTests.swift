import Foundation
import XCTest
@testable import SigmaCore

final class PairedEquivalenceTests: XCTestCase {
    func testFiellerSmallRootNearUnboundedInterval() throws {
        // At df = 2, the squared one-sided critical t is 162/19.
        let x = [0.633400152057351, 1, 1.3665998479426489]
        let y = [0.4068289859982943, 1, 1.5931710140017057]
        let columns = [x, y].enumerated().map { index, values in
            Column(id: "C\(index+1)", name: "X\(index+1)", kind: .numeric, values: values.map(Cell.number))
        }
        let sheet = Worksheet(id: 1, name: "Study", rowCount: x.count, columns: columns)
        let result = try SessionCommands.execute("TOST C1 C2;\nPAIRED;\nRATIO;\nLLIMIT 0.8;\nGINTERVAL.",
            workbook: Workbook(name: "Study", sheets: [sheet]), sheetID: 1)
        let plot = try XCTUnwrap(result.reports.first?.minitabTables?.first { $0.section == OneSampleEquivalence.plotSection }?.rows.first)
        XCTAssertEqual(try XCTUnwrap(plot[1].number), 0.8090169945000054, accuracy: 1e-12)
    }

    func testPublishedContactLensAndMPX() throws {
        let folder = ProcessInfo.processInfo.environment["MINITAB_EQUIVALENCE_PAIRED_SAMPLES"].map { URL(fileURLWithPath: $0) }
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Documents/REA/Minitab-22/20261125-analysis-components/paired-equivalence")
        let file = folder.appendingPathComponent("ContactLensCleaner.MWX")
        guard FileManager.default.fileExists(atPath: file.path) else { throw XCTSkip("Provide ContactLensCleaner.MWX.") }
        let book = try WorkbookReading.read(file)
        let sheet = try XCTUnwrap(book.sheets.first)
        let a = try XCTUnwrap(sheet.columns.first { $0.name == "New" })
        let b = try XCTUnwrap(sheet.columns.first { $0.name == "Leading Brand" })
        let result = try SessionCommands.execute("""
        TOST \(a.id) \(b.id);
          PAIRED;
          LLIMIT -0.5;
          ULIMIT 0.5;
          GINTERVAL;
          GPROFILE;
          GHISTOGRAM;
          GBOXPLOT;
          TDMEAN;
          TTEST.
        """, workbook: book, sheetID: sheet.id)
        XCTAssertNil(result.issue)
        XCTAssertEqual(result.workbook, book)
        let run = try XCTUnwrap(result.reports.first)
        let tables = try XCTUnwrap(run.minitabTables)
        let plot = try XCTUnwrap(tables.compactMap(OneSampleEquivalence.Plot.init(table:)).first)
        XCTAssertEqual(try XCTUnwrap(plot.lower), -0.319604943016, accuracy: 1e-12)
        XCTAssertEqual(try XCTUnwrap(plot.upper), 0.081033514445, accuracy: 1e-12)
        XCTAssertEqual(plot.decision, "Эквивалентность подтверждена")
        let tests = try XCTUnwrap(tables.first { $0.headers == ["H₀", "DF", "T", "p"] }?.rows)
        XCTAssertEqual(tests.compactMap { $0[1].number }, [13, 13])
        XCTAssertEqual(try XCTUnwrap(tests[0][3].number), 0.002532610794, accuracy: 1e-12)
        XCTAssertEqual(run.tTestPlots?.samples.count, 1)
        XCTAssertEqual(run.tTestPlots?.samples.first?.values.count, 14)
        let profile = try XCTUnwrap(tables.first { $0.headers == ["Строка", "Leading Brand", "New"] })
        XCTAssertEqual(profile.rows.count, 14)
        let project = SigmaProject(workbook: book, runs: [run])
        XCTAssertEqual(try SigmaProject.decode(project.encode()), project)
        let path = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".MPX")
        defer { try? FileManager.default.removeItem(at: path) }
        try MinitabProjectWriting.encode(project).write(to: path)
        let restored = try WorkbookReading.openProject(path)
        XCTAssertEqual(restored.runs.first?.minitabTables?.filter { !TTestPlots.isPlotTable($0) }, tables)
        XCTAssertEqual(restored.runs.first?.tTestPlots, run.tTestPlots)
        XCTAssertEqual(restored.runs.first?.inputs, ["New", "Leading Brand"])

        let ratios = try SessionCommands.execute(["RATIO", "LOG"].map { scale in
            "TOST \(a.id) \(b.id);\n PAIRED;\n \(scale);\n LLIMIT 0.994;\n ULIMIT 1.006;\n CIALT;\n GINTERVAL."
        }.joined(separator: "\n"), workbook: book, sheetID: sheet.id)
        XCTAssertNil(ratios.issue)
        let intervals = ratios.reports.compactMap { $0.minitabTables?.compactMap(OneSampleEquivalence.Plot.init(table:)).first }
        guard intervals.count == 2 else { XCTFail("Expected two intervals"); return }
        XCTAssertEqual(try XCTUnwrap(intervals[0].lower), 0.996403954882, accuracy: 1e-10)
        XCTAssertEqual(try XCTUnwrap(intervals[0].upper), 1.000914968775, accuracy: 1e-10)
        XCTAssertEqual(try XCTUnwrap(intervals[1].lower), 0.996398924283, accuracy: 1e-10)
        XCTAssertEqual(try XCTUnwrap(intervals[1].upper), 1.000927595621, accuracy: 1e-10)
    }

    func testMissingPartnersExcludedByRow() throws {
        let book = try DelimitedWorkbook.read(Data("Test,Reference\n10,9\n,99\n16,\n11,9\n14,10".utf8), name: "Pairs")
        let result = try SessionCommands.execute("""
        TOST C1 C2;
          PAIRED;
          LLIMIT 0;
          GPROFILE;
          TDSTATISTICS;
          TTEST.
        """, workbook: book, sheetID: 0)
        XCTAssertNil(result.issue)
        let tables = try XCTUnwrap(result.reports.first?.minitabTables)
        let plot = try XCTUnwrap(tables.first { $0.headers == ["Строка", "Reference", "Test"] })
        XCTAssertEqual(plot.rows.compactMap { $0[0].number }, [1, 4, 5])
        XCTAssertEqual(tables.first { $0.headers.last == "p" }?.rows.first?[1].number, 2)
    }
}
