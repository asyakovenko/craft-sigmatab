import Foundation
import XCTest
@testable import SigmaCore

final class TwoSampleEquivalenceTests: XCTestCase {
    func testShiftedPairedAndCrossoverTOSTUseOriginalRows() throws {
        for origin in [0.0, -0x1p24, 0x1p49, -0x1p51, 0x1p52] {
            for paired in [true,false] {
                let args = paired ? "C1 C2;\nPAIRED;" : "C1 C2 C3 C4 2;"
                let boundary = paired ? 1.6858544608470492 : 0.8703228060487352
                for step in [-1,0,1,2] {
                    let x = step == 2 ? Array(repeating: origin, count: 3) : [origin-1, origin, origin+1]
                    let magnitude = step < 0 ? boundary.nextDown : step == 0 ? boundary : boundary.nextUp
                    let y = step == 2 ? [-0.125,-0.25,-0.375] : Array(repeating: -magnitude, count: 3)
                    let cols = [x,y,y,x].enumerated().map { i,r in
                        Column(id: "C\(i+1)", name: "X\(i+1)", kind: .numeric, values: r.map(Cell.number))
                    }
                    let book = Workbook(name: "TOST", sheets: [Worksheet(id: 1, name: "Data", rowCount: 3, columns: cols)])
                    let cmd = "TOST \(args)\nLLIMIT \(origin);\nTTEST;\nGINTERVAL."
                    let out = try SessionCommands.execute(cmd, workbook: book, sheetID: 1)
                    XCTAssertNil(out.issue, cmd)
                    let saved = try SigmaProject.decode(SigmaProject(workbook: out.workbook, runs: out.reports).encode())
                    let tables = try XCTUnwrap(saved.runs.first?.minitabTables)
                    let decision = try XCTUnwrap(tables.first { $0.title == "Решение" }?.rows.first)
                    let p = try XCTUnwrap(decision[2].number)
                    XCTAssertEqual(p <= 0.05, paired ? step >= 0 : step > 0, "\(args) \(origin) \(step)")
                    if step == 2 {
                        XCTAssertEqual(p, paired ? 0.03708995011372427 : 0.00402494655041886, accuracy: 1e-14)
                    }
                }
            }
        }
    }

    func testWelchDegreesAtAndImmediatelyBelowIntegerMaximum() throws {
        for high in [3.0, 3.0.nextUp] {
            let columns = [[-5.0,-3,-1,1], [high,1,-1,-3]].enumerated().map { i, values in
                Column(id: "C\(i+1)", name: "X\(i+1)", kind: .numeric, values: values.map(Cell.number))
            }
            let book = Workbook(name: "TOST", sheets: [Worksheet(id: 1, name: "Data", rowCount: 4, columns: columns)])
            let run = try SessionCommands.execute("TOST C1 C2;\nUEVARIANCE;\nLLIMIT -5.55;\nULIMIT 5.55;\nTTEST;\nGINTERVAL.",
                                                  workbook: book, sheetID: 1)
            XCTAssertNil(run.issue)
            let saved = try SigmaProject.decode(SigmaProject(workbook: run.workbook, runs: run.reports).encode())
            let tables = try XCTUnwrap(saved.runs.first?.minitabTables)
            let rows = try XCTUnwrap(tables.first { $0.title == "Проверка гипотез" }?.rows)
            XCTAssertEqual(rows.compactMap { $0[1].number }, high == 3 ? [6,6] : [5,5])
            let decision = try XCTUnwrap(tables.first { $0.title == "Решение" }?.rows.first)
            XCTAssertEqual(try XCTUnwrap(decision[2].number), high == 3 ? 0.04991447525623927 : 0.05472506994442532,
                           accuracy: 1e-14)
            XCTAssertEqual(decision[3].text, high == 3 ? "Эквивалентность подтверждена" : "Эквивалентность не подтверждена")
        }
    }

    func testEquivalenceReportsKeepAdjacentLimitsAndPValuesAfterReopening() throws {
        let columns = [[-1.0, 1], [1.0, -1], [1.0, -1], [-1.0, 1]].enumerated().map { i, values in
            Column(id: "C\(i+1)", name: "X\(i+1)", kind: .numeric, values: values.map(Cell.number))
        }
        let book = Workbook(name: "TOST", sheets: [Worksheet(id: 1, name: "Data", rowCount: 2, columns: columns)])
        let first = 6.313751514675043.nextUp, second = 4.129483209670112
        // Rounded endpoints and first accepted limits need not be the same Double.
        // For df=1 use cot(pi/20). For df=2 the critical value is sqrt(162/19).
        for (args, cutoff, endpoint) in [
            ("C1 0;", first, first.nextDown), ("C1 C2;\nPAIRED;", 2 * first, 2 * first.nextDown),
            ("C1 C2;", second, second), ("C1 C2;\nUEVARIANCE;", second, second),
            ("C1 C2 C3 C4 2;", second, second),
            // Rounded summary s exceeds sqrt(2), moving the df=2 crossing by one ulp.
            ("2 0 1.4142135623730951 0;", first, first),
            ("2 0 1.4142135623730951 2 0 1.4142135623730951;", second.nextUp, second),
            ("2 0 1.4142135623730951 2 0 1.4142135623730951;\nUEVARIANCE;", second.nextUp, second)
        ] {
            for method in ["", "TMETHOD;\n"] {
                for limit in [cutoff.nextDown, cutoff] {
                    let command = "TOST \(args)\nLLIMIT -\(limit);\nULIMIT \(limit);\nCIALT;\n\(method)TDMEAN;\nTTEST;\nGINTERVAL."
                    let result = try SessionCommands.execute(command, workbook: book, sheetID: 1)
                    XCTAssertNil(result.issue, command)
                    let saved = try SigmaProject.decode(SigmaProject(workbook: book, runs: result.reports).encode())
                    let run = try XCTUnwrap(saved.runs.first)
                    let tables = try XCTUnwrap(run.minitabTables)
                    let graph = try XCTUnwrap(tables.compactMap(OneSampleEquivalence.Plot.init(table:)).first)
                    XCTAssertEqual(graph.lower, -endpoint, command)
                    XCTAssertEqual(graph.upper, endpoint, command)
                    let interval = try XCTUnwrap(tables.first { $0.title?.hasPrefix("Разность") == true })
                    let displayed = run.inferenceDisplayTable(interval)
                    for (name, value) in [("Нижняя граница ДИ", -endpoint), ("Верхняя граница ДИ", endpoint)] {
                        let j = try XCTUnwrap(interval.headers.firstIndex { $0.hasPrefix(name) })
                        XCTAssertEqual(interval.rows[0][j].number, value, command)
                        XCTAssertEqual(displayed.rows[0][j].text, AnalysisMetric.reportText(value, precise: true), command)
                    }
                    if args == "C1 0;", !method.isEmpty {
                        let settings = try XCTUnwrap(tables.first { $0.title == "Метод" })
                        let row = try XCTUnwrap(run.inferenceDisplayTable(settings).rows.first { $0[0].text == "Верхняя граница" })
                        XCTAssertEqual(row[1].text, AnalysisMetric.reportText(limit, precise: true))
                    }
                    for title in ["Решение", "Проверка гипотез"] {
                        let table = try XCTUnwrap(run.minitabTables?.first { $0.title == title })
                        let display = run.inferenceDisplayTable(table)
                        let index = try XCTUnwrap(table.headers.firstIndex(of: "p"))
                        for (row, shown) in zip(table.rows, display.rows) {
                            let p = try XCTUnwrap(row[index].number)
                            let expected = method.isEmpty ? AnalysisMetric.reportText(p, precise: true)
                                : reportedPValue(p, alpha: 0.05)
                            XCTAssertEqual(shown[index].text, expected, command)
                            XCTAssertTrue(shown[0].text.contains(AnalysisMetric.reportText(limit, precise: true)), command)
                            XCTAssertEqual(p <= 0.05, limit == cutoff, command)
                        }
                    }
                    XCTAssertEqual(saved.runs, result.reports)
                }
            }
        }
    }

    func testEquivalenceUsesInclusiveTailBeforeRounding() throws {
        let columns = [[-1.0,1], [1.0,-1], [1.0,-1], [-1.0,1]].enumerated().map { i, values in
            Column(id: "C\(i+1)", name: "X\(i+1)", kind: .numeric, values: values.map(Cell.number))
        }
        let book = Workbook(name: "TOST", sheets: [Worksheet(id: 1, name: "Data", rowCount: 2, columns: columns)])
        // df=1: the nearest Double to cot(pi/20) is just below the true cutoff.
        // df=2, SE=sqrt(2): pass iff 19 * bound² >= 324.
        let first = 6.313751514675043.nextUp, second = 4.129483209670112
        for (args, cutoff) in [("C1 0;",first), ("C1 C2;\nPAIRED;",2*first), ("C1 C2;",second),
                               ("C1 C2;\nUEVARIANCE;",second), ("C1 C2 C3 C4 2;",second)] {
            for limit in [cutoff.nextDown,cutoff,cutoff.nextUp] {
                let cmd = "TOST \(args)\nLLIMIT -\(limit);\nULIMIT \(limit);\nCIALT;\nTTEST;\nGINTERVAL."
                let run = try SessionCommands.execute(cmd, workbook: book, sheetID: 1)
                XCTAssertNil(run.issue, cmd)
                let tables = try XCTUnwrap(run.reports.first?.minitabTables, cmd)
                let row = try XCTUnwrap(tables.first { $0.title == "Решение" }?.rows.first, cmd)
                let plot = try XCTUnwrap(tables.first { $0.section == OneSampleEquivalence.plotSection }?.rows.first, cmd)
                XCTAssertEqual(row[3], plot[6])
                XCTAssertEqual(try XCTUnwrap(row[2].number) <= 0.05, limit >= cutoff, "\(args) \(limit)")
                XCTAssertEqual(row[3].text, limit >= cutoff ? "Эквивалентность подтверждена" : "Эквивалентность не подтверждена", args)
            }
        }
    }

    func testLogIntervalKeepsSmallMarginBelowQuarter() throws {
        let base = 0x1p52
        let a = [5.0, 20, -9, 5, 15, 13, 0].map { (base + $0) / 4 }
        let b = [13.0, 11, 12, 8, 6, -16, 14].map { base + $0 }
        let columns = [a, b].enumerated().map { index, values in
            Column(id: "C\(index+1)", name: "X\(index+1)", kind: .numeric, values: values.map(Cell.number))
        }
        let sheet = Worksheet(id: 1, name: "Study", rowCount: a.count, columns: columns)
        let result = try SessionCommands.execute("TOST C1 C2;\nPAIRED;\nLOG;\nLLIMIT 0.25;\nGINTERVAL.",
            workbook: Workbook(name: "Study", sheets: [sheet]), sheetID: 1)
        let row = try XCTUnwrap(result.reports.first?.minitabTables?.first { $0.section == OneSampleEquivalence.plotSection }?.rows.first)
        let expected = 0.2499999999999993
        XCTAssertEqual(try XCTUnwrap(row[1].number), expected, accuracy: 2 * expected.ulp)
    }

    func testLogTOSTDoesNotInventSpreadForProportionalPairs() throws {
        for (x, y) in [([404.0, 606], [402.0, 603]), ([3655.0, 4085], [1819.0, 2033])] {
            let columns = [x, y, y, x].enumerated().map { index, values in
                Column(id: "C\(index+1)", name: "X\(index+1)", kind: .numeric, values: values.map(Cell.number))
            }
            let sheet = Worksheet(id: 1, name: "Study", rowCount: 2, columns: columns)
            for args in ["C1 C2;\nPAIRED;", "C1 C2 C3 C4 2;"] {
                let cmd = "TOST \(args)\nLOG;\nLLIMIT 1."
                let result = try SessionCommands.execute(cmd, workbook: Workbook(name: "Study", sheets: [sheet]), sheetID: 1)
                XCTAssertTrue(result.issue?.contains("ненулев") == true, cmd)
                XCTAssertTrue(result.reports.isEmpty)
            }
        }
    }

    func testLogTOSTResolvesSmallChangesNearNonUnitRatio() throws {
        for exponent in [-510, 0, 510] {
            let origin = Double(sign: .plus, exponent: exponent + 52, significand: 1)
            let base = Array(repeating: Cell.number(origin), count: 6)
            let test = (1...6).map { Cell.number(2 * (origin + Double(2 * $0) * origin.ulp)) }
            let columns = [test, base, base, test].enumerated().map { index, values in
                Column(id: "C\(index+1)", name: "X\(index+1)", kind: .numeric, values: values)
            }
            let sheet = Worksheet(id: 1, name: "Study", rowCount: 6, columns: columns)
            let book = Workbook(name: "Study", sheets: [sheet])
            for (args, limit, expected) in [
                ("C1 C2;", "LLIMIT 2", 0.0005033216717068292),
                ("C1 C2;\nUEVARIANCE;", "LLIMIT 2", 0.002966772258796122),
                ("C1 C2;\nPAIRED;", "LLIMIT 2", 0.002966772258796122),
                ("C2 C1;\nPAIRED;", "ULIMIT 0.5", 0.002966772258796122),
                ("C1 C2 C3 C4 2;", "LLIMIT 2", 0.0000353301164585521)
            ] {
                let cmd = "TOST \(args)\nLOG;\n\(limit);\nTTEST."
                let result = try SessionCommands.execute(cmd, workbook: book, sheetID: 1)
                XCTAssertNil(result.issue, cmd)
                let decision = result.reports.first?.minitabTables?.first { $0.title == "Решение" }?.rows.first
                if let p = decision?[2].number {
                    XCTAssertEqual(p, expected, accuracy: 1e-14, cmd)
                } else {
                    XCTFail("Missing TOST decision: \(cmd)")
                }
            }
        }
    }

    func testPooledTOSTDoesNotFalselyConfirmEquivalenceAtTinyScales() throws {
        // Independent t tails at df 22. The upper endpoint exceeds 6 by 0.002116.
        let x = [1.0, 1, 6, -2, 6, -8, 2, 6, -1, 6, -7, 5]
        let y = [-4.0, -7, 6, -7, -4, -2, -8, -5, 5, 8, 4, 2]
        for scale in [1.0, 0x1p-536, 0x1p-562, 0x1p511] {
            let sheet = Worksheet(id: 0, name: "Study", rowCount: x.count, columns: [
                Column(id: "C1", name: "X", kind: .numeric, values: x.map { .number($0 * scale) }),
                Column(id: "C2", name: "Y", kind: .numeric, values: y.map { .number($0 * scale) })
            ])
            let command = "TOST C1 C2;\nLLIMIT \(-6 * scale);\nULIMIT \(6 * scale)."
            let output = try SessionCommands.execute(command, workbook: Workbook(name: "Study", sheets: [sheet]), sheetID: 0)
            XCTAssertNil(output.issue)
            guard let tables = output.reports.first?.minitabTables else { XCTFail("No report at \(scale)"); continue }
            let row = try XCTUnwrap(tables.first { $0.title == "Решение" }?.rows.first)
            XCTAssertEqual(try XCTUnwrap(row[2].number), 0.05008999484969783, accuracy: 1e-12)
            XCTAssertEqual(row[3].text, "Эквивалентность не подтверждена")
        }
    }

    func testShiftedMeansKeepPooledAndWelchDecisions() throws {
        let x: [Double] = [16, 2, 0, 10, -2, -2, 10, 0, 2, 16, 8, 12, -6, -12, -6]
        let y: [Double] = [10, -14, -18, -2, -4, 14, 14, -4, -2, -18, -14, 10, 16, 4, 12]
        let sheet = Worksheet(id: 0, name: "Study", rowCount: x.count, columns: [
            Column(id: "C1", name: "X", kind: .numeric, values: x.map { .number(1e16 + $0) }),
            Column(id: "C2", name: "Y", kind: .numeric, values: y.map { .number(1e16 + $0) })
        ])
        for (flag, expected) in [("", 0.037922756117103905), ("UEVARIANCE;\n", 0.03881010050670722)] {
            let output = try SessionCommands.execute("TOST C1 C2;\n\(flag)LLIMIT -10;\nULIMIT 10.",
                                                     workbook: Workbook(name: "Study", sheets: [sheet]), sheetID: 0)
            let tables = try XCTUnwrap(output.reports.first?.minitabTables)
            let row = try XCTUnwrap(tables.first { $0.title == "Решение" }?.rows.first)
            XCTAssertEqual(try XCTUnwrap(row[2].number), expected, accuracy: 1e-12)
            XCTAssertEqual(row[3].text, "Эквивалентность подтверждена")
        }
    }

    func testLogEquivalenceKeepsSmallRelativeChangesAcrossDifferentPairScales() throws {
        let offsets: [[Double]] = [
            [12, 16, -2, -8, -2, 16, 12], [0, 4, -10, -4, -16, -8, -18],
            [8, -6, 0, -12, -4, -14, 4], [-4, -10, -4, 14, 10, 10, 14]
        ]
        for (args, expected) in [("C1 C2;", 0.007563879350521261),
                                 ("C1 C2;\nPAIRED;", 0.008158505009101336),
                                 ("C1 C2 C3 C4 2;", 0.00475468079165802)] {
            let columns = offsets.enumerated().map { index, values in
                let cells: [Cell] = values.enumerated().map { row, value in
                    let exponent = args == "C1 C2;" ? 0 : (row % 5 - 2) * 200
                    return .number((1e16 + value) * Double(sign: .plus, exponent: exponent, significand: 1))
                }
                return Column(id: "C\(index + 1)", name: "X\(index + 1)", kind: .numeric, values: cells)
            }
            let sheet = Worksheet(id: 0, name: "Study", rowCount: 7, columns: columns)
            let output = try SessionCommands.execute("TOST \(args)\nLOG;\nLLIMIT 1.",
                                                     workbook: Workbook(name: "Study", sheets: [sheet]), sheetID: 0)
            XCTAssertNil(output.issue)
            let tables = try XCTUnwrap(output.reports.first?.minitabTables)
            let row = try XCTUnwrap(tables.first { $0.title == "Решение" }?.rows.first)
            XCTAssertEqual(try XCTUnwrap(row[2].number), expected, accuracy: 1e-12, args)
        }
    }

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
