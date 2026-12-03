import Foundation
import XCTest
@testable import SigmaCore

final class CrossoverEquivalenceTests: XCTestCase {
    func testPublishedStomachAcidAndMPX() throws {
        let folder = ProcessInfo.processInfo.environment["MINITAB_EQUIVALENCE_CROSSOVER_SAMPLES"].map { URL(fileURLWithPath: $0) }
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Documents/REA/Minitab-22/20261125-analysis-components/crossover-equivalence")
        let file = folder.appendingPathComponent("StomachAcid.MWX")
        guard FileManager.default.fileExists(atPath: file.path) else { throw XCTSkip("Provide StomachAcid.MWX.") }
        let book = try WorkbookReading.read(file)
        let sheet = try XCTUnwrap(book.sheets.first)
        let result = try SessionCommands.execute("""
        TOST C1 C2 C3 C4 2;
          LLIMIT -0.1;
          ULIMIT 0.1;
          RMEAN;
          TLABEL "Brand" "Generic";
          TMETHOD;
          TDSTATISTICS;
          TEffects;
          TDMEAN;
          TTEST;
          GINTERVAL;
          GPROFILE;
          GPERIOD;
          GMEAN.
        """, workbook: book, sheetID: sheet.id)
        XCTAssertNil(result.issue)
        XCTAssertEqual(result.workbook, book)
        let run = try XCTUnwrap(result.reports.first)
        let tables = try XCTUnwrap(run.minitabTables)
        let profile = try XCTUnwrap(tables.first { $0.headers == ["Строка", "Brand", "Generic"] })
        XCTAssertEqual(profile.rows.count, 17)
        let interval = try XCTUnwrap(tables.compactMap(OneSampleEquivalence.Plot.init(table:)).first)
        XCTAssertEqual(interval.difference, -0.321041666667, accuracy: 1e-12)
        XCTAssertEqual(try XCTUnwrap(interval.lower), -0.427349123007, accuracy: 1e-12)
        XCTAssertEqual(interval.upper, 0)
        XCTAssertEqual(try XCTUnwrap(interval.upperLimit), 0.425034722222, accuracy: 1e-12)
        XCTAssertEqual(interval.decision, "Эквивалентность не подтверждена")
        let effects = try XCTUnwrap(tables.first { $0.title == "Эффекты" }?.rows)
        XCTAssertEqual(try XCTUnwrap(effects.first?[1].number), 0.451805555556, accuracy: 1e-12)
        XCTAssertEqual(try XCTUnwrap(effects.last?[1].number), -0.097708333333, accuracy: 1e-12)
        let tests = try XCTUnwrap(tables.first { $0.headers == ["H₀", "DF", "T", "p"] }?.rows)
        XCTAssertEqual(tests.compactMap { $0[1].number }, [15, 15])
        XCTAssertEqual(try XCTUnwrap(tests[0][3].number), 0.053472651622, accuracy: 1e-12)
        let project = SigmaProject(workbook: book, runs: [run])
        XCTAssertEqual(try SigmaProject.decode(project.encode()), project)
        let mpx = try MinitabProjectWriting.encode(project)
        let path = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".MPX")
        defer { try? FileManager.default.removeItem(at: path) }
        try mpx.write(to: path, options: .atomic)
        let reopened = try WorkbookReading.openProject(path)
        XCTAssertEqual(reopened.runs.first?.minitabTables, tables)
        XCTAssertEqual(reopened.runs.first?.inputs, sheet.columns.map(\.name))

        let ratios = try SessionCommands.execute(["RATIO", "LOG"].map { scale in
            "TOST C1 C2 C3 C4 2;\n \(scale);\n LLIMIT 0.9;\n ULIMIT 1.1;\n CIALT;\n GINTERVAL."
        }.joined(separator: "\n"), workbook: book, sheetID: sheet.id)
        XCTAssertNil(ratios.issue)
        let plots = ratios.reports.compactMap { $0.minitabTables?.compactMap(OneSampleEquivalence.Plot.init(table:)).first }
        guard plots.count == 2 else { XCTFail("Expected two ratios"); return }
        XCTAssertEqual(try XCTUnwrap(plots[0].lower), 0.900160942098, accuracy: 1e-10)
        XCTAssertEqual(try XCTUnwrap(plots[1].lower), 0.899189373046, accuracy: 1e-10)
        XCTAssertEqual(plots[0].decision, "Эквивалентность подтверждена")
        XCTAssertEqual(plots[1].decision, "Эквивалентность не подтверждена")
    }

    func testStackedSequencesAndMissingPeriods() throws {
        let input = try DelimitedWorkbook.read(Data("""
        Sequence,Period1,Period2
        B,10,8
        A,8,9
        A,99,
        B,15,12
        A,9,12
        B,14,10
        """.utf8), name: "Stacked")
        let valid = try SessionCommands.execute("""
        TOST C1 C2 C3 1;
          LLIMIT -5;
          ULIMIT 5;
          GINTERVAL;
          GPERIOD;
          GMEAN.
        """, workbook: input, sheetID: 0)
        XCTAssertNil(valid.issue)
        let tables = try XCTUnwrap(valid.reports.first?.minitabTables)
        let interval = try XCTUnwrap(tables.compactMap(OneSampleEquivalence.Plot.init(table:)).first)
        XCTAssertEqual(interval.difference, 2.5, accuracy: 1e-12)
        let periods = try XCTUnwrap(tables.first { $0.headers == ["Последовательность", "Строка", "Период 1", "Период 2"] })
        XCTAssertEqual(periods.rows.compactMap { $0[1].number }, [2, 5, 1, 4, 6])
        let invalid = try SessionCommands.execute("TOST C1 C2 C3 3;\n LLIMIT -5.", workbook: input, sheetID: 0)
        XCTAssertNotNil(invalid.issue)
        XCTAssertTrue(invalid.reports.isEmpty)
        XCTAssertEqual(invalid.workbook, input)
    }
}
