import Foundation
import XCTest
@testable import SigmaCore

final class CrossoverEquivalenceTests: XCTestCase {
    func testLogCrossoverPreservesSpreadWithinEachSequence() throws {
        let u = Double.ulpOfOne
        for (first, last, limit, expected) in [
            (0.0625, [1.0, 1 + 3*u, 1 + 3*u], 0.25, 2.0),
            (4.0, [1.0-u, 1+u, 1+u, 1+u], 2.0, 1.0)
        ] {
            let ones = Array(repeating: 1.0, count: last.count)
            let data = [Array(repeating: first, count: last.count), ones, ones, last]
            let columns = data.enumerated().map { index, values in
                Column(id: "C\(index+1)", name: "X\(index+1)", kind: .numeric, values: values.map(Cell.number))
            }
            let sheet = Worksheet(id: 1, name: "Study", rowCount: last.count, columns: columns)
            let cmd = "TOST C1 C2 C3 C4 2;\nLOG;\nLLIMIT \(limit);\nTEFFECTS;\nTTEST."
            let result = try SessionCommands.execute(cmd, workbook: Workbook(name: "Study", sheets: [sheet]), sheetID: 1)
            let test = try XCTUnwrap(result.reports.first?.minitabTables?.first { $0.title == "Проверка гипотез" }?.rows.first)
            XCTAssertEqual(try XCTUnwrap(test[2].number), expected, accuracy: 1e-12)
            XCTAssertGreaterThan(try XCTUnwrap(test[3].number), 0.05)
            if limit == 0.25 {
                let effects = try XCTUnwrap(result.reports.first?.minitabTables?.first { $0.title == "Эффекты" })
                XCTAssertEqual(try XCTUnwrap(effects.rows[0][2].number) / u, log1p(3*u) / (3*u), accuracy: 1e-12)
            }
        }
    }

    func testRatioKeepsOffsetsThatCancelAcrossSequences() throws {
        let a = 0x1p52
        for (high, low, offsets, expected) in [
            (2*a, a, [0.0, 2, 2], 0.05805826175840782),
            (2*a, a, [1.0, 2, 5], 0.04536658584239025),
            (a, a/8, [0.125, 0.5, 0.875], 0.04104313991736694),
            (a, a/8, [0.0, 2.25, 2.25], 0.05805826175840782)
        ] {
            let first = Array(repeating: high, count: 3)
            let data = [first, Array(repeating: low, count: 3), first, offsets.map { low + $0 }]
            let columns = data.enumerated().map { index, values in
                Column(id: "C\(index+1)", name: "X\(index+1)", kind: .numeric, values: values.map(Cell.number))
            }
            let sheet = Worksheet(id: 1, name: "Study", rowCount: 3, columns: columns)
            let result = try SessionCommands.execute("TOST C1 C2 C3 C4 2;\nRATIO;\nLLIMIT 1;\nTTEST.",
                workbook: Workbook(name: "Study", sheets: [sheet]), sheetID: 1)
            let row = try XCTUnwrap(result.reports.first?.minitabTables?.first { $0.title == "Проверка гипотез" }?.rows.first)
            XCTAssertEqual(try XCTUnwrap(row[3].number), expected, accuracy: 1e-14)
        }
    }

    func testRatioRetainsNearProportionalPairs() throws {
        let y = [32.0, 36, 40, 44, 48, 52].map { $0 * 0x1p46 }
        let x = y.enumerated().map { $0.element + Double(2 * ($0.offset + 1)) }
        let columns = [x, y, y, x].enumerated().map { index, values in
            Column(id: "C\(index+1)", name: "X\(index+1)", kind: .numeric, values: values.map(Cell.number))
        }
        let sheet = Worksheet(id: 1, name: "Study", rowCount: x.count, columns: columns)
        for (args, p, low) in [("C1 C2;\nPAIRED;", 0.002966772258796129, 1.0000000000000016),
                               ("C1 C2 C3 C4 2;", 0.00003533011645855228, 1.0000000000000018)] {
            let cmd = "TOST \(args)\nRATIO;\nLLIMIT 1;\nGINTERVAL;\nTTEST."
            let result = try SessionCommands.execute(cmd, workbook: Workbook(name: "Study", sheets: [sheet]), sheetID: 1)
            let tables = try XCTUnwrap(result.reports.first?.minitabTables)
            let test = try XCTUnwrap(tables.first { $0.title == "Проверка гипотез" }?.rows.first)
            let plot = try XCTUnwrap(tables.first { $0.section == OneSampleEquivalence.plotSection }?.rows.first)
            XCTAssertEqual(try XCTUnwrap(test[3].number), p, accuracy: 1e-14)
            XCTAssertEqual(try XCTUnwrap(plot[1].number), low, accuracy: 2 * low.ulp)
        }
    }

    func testRatioAndCarryoverWithLargeCommonOrigin() throws {
        let data: [[Double]] = [[-16, 12, -16, 2], [-18, 6, 12, 0], [10, 16, 4, -14], [-18, 0, -18, 10]]
        let columns = data.enumerated().map { index, values in
            Column(id: "C\(index + 1)", name: "X\(index + 1)", kind: .numeric, values: values.map { .number(1e16 + $0) })
        }
        let sheet = Worksheet(id: 0, name: "Study", rowCount: 4, columns: columns)
        let result = try SessionCommands.execute("TOST C1 C2 C3 C4 2;\nRATIO;\nLLIMIT 1.",
                                                 workbook: Workbook(name: "Study", sheets: [sheet]), sheetID: 0)
        let tables = try XCTUnwrap(result.reports.first?.minitabTables)
        let decision = try XCTUnwrap(tables.first { $0.title == "Решение" }?.rows.first)
        XCTAssertEqual(try XCTUnwrap(decision[2].number), 0.8348913128567119, accuracy: 1e-12)
        let carryover = try XCTUnwrap(tables.flatMap(\.rows).first { $0.first?.text == "Перенос" })
        XCTAssertEqual(carryover[1].number, -2)
        XCTAssertEqual(try XCTUnwrap(carryover[2].number), 12.668859459319927, accuracy: 1e-12)
    }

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
