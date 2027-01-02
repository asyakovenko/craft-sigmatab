import Foundation
import XCTest
@testable import SigmaCore

final class AssistantHypothesisTests: XCTestCase {
    func testStackedAssistantUsesRecordedGroupOrderAndKeepsMissingMeasurements() throws {
        // For B − A = 6, SciPy's one-sided Welch test gives p = 0.008344992157915737.
        // For SD(B)/SD(A) = 16, inversion of Bonett's limits gives p = 5.19458269570558e-8.
        for (verb, a, b, expected) in [
            ("XTTWO", [-9.0, -7, -5, -3], [3.0, 1, -1, -3], 0.008344992157915737),
            ("XVTWO", [-5.0, -4, -1, 0, 1, 1, 2, 2, 3, 7], [-80.0, -64, -16, 0, 16, 16, 32, 32, 48, 112], 5.19458269570558e-8)
        ] {
            let group = Array(repeating: Cell.text("B"), count: b.count + 1)
                + Array(repeating: .text("A"), count: a.count) + [.missing, .missing]
            let data = b.map(Cell.number) + [.missing] + a.map(Cell.number) + [.number(33), .missing]
            let columns = [Column(id: "C1", name: "Y", kind: .numeric, values: data),
                           Column(id: "C2", name: "G", kind: .text, values: group)]
            let book = Workbook(name: "T", sheets: [Worksheet(id: 1, name: "Data", rowCount: data.count, columns: columns)])
            for order in ["ALPHABETICAL", "WORKSHEET", "VALUES \"B\" \"A\""] {
                let setup = try SessionCommands.execute("VORDER C2;\n\(order).", workbook: book, sheetID: 1)
                XCTAssertNil(setup.issue)
                let input = try SigmaProject.decode(SigmaProject(workbook: setup.workbook, runs: []).encode())
                let output = try SessionCommands.execute("\(verb);\nSTACKED C1 C2;\nALTERNATIVE 1.",
                                                         workbook: input.workbook, sheetID: 1)
                XCTAssertNil(output.issue, "\(verb) \(order)")
                guard output.issue == nil else { continue }
                let saved = try SigmaProject.decode(SigmaProject(workbook: output.workbook, runs: output.reports).encode())
                let run = try XCTUnwrap(saved.runs.first)
                let flipped = order != "ALPHABETICAL"
                XCTAssertEqual(run.inputs, flipped ? ["B", "A"] : ["A", "B"])
                let summary = try XCTUnwrap(run.minitabTables?.first?.rows.first)
                XCTAssertEqual(try XCTUnwrap(summary[1].number), flipped ? expected : 1 - expected, accuracy: 1e-13)
                XCTAssertEqual(summary[2].text == "Нулевая гипотеза отклонена", flipped)
                let card = try XCTUnwrap(run.minitabTables?.first { $0.title == "Карта проверки" })
                let missing = card.rows.filter { $0[1].text == "Пропуски" }
                XCTAssertEqual(missing.map { $0[0].text }, run.inputs)
                XCTAssertEqual(missing.compactMap { $0[2].number }, flipped ? [1, 0] : [0, 1])
                if verb == "XTTWO" {
                    XCTAssertEqual(run.metrics[1].value, 1)
                    XCTAssertEqual(run.metrics[2].value, flipped ? 6 : -6)
                }
            }
        }
    }

    func testAssistantDeviationCountsUseRecordedColumnLengths() throws {
        let v = [-5.0, -4, -1, 0, 1, 1, 2, 2, 3, 7]
        let columns = [1.0, 16].enumerated().map { index, scale in
            Column(id: "C\(index+1)", name: "X\(index+1)", kind: .numeric,
                   values: v.map { .number($0 * scale) } + [.missing, .missing, .missing], storedRowCount: 10 + index)
        }
        let book = Workbook(name: "T", sheets: [Worksheet(id: 1, name: "T", rowCount: 13, columns: columns)])
        let output = try SessionCommands.execute("XVONE C1;\nTEST 1.\nXVTWO;\nUNSTACKED C1 C2.", workbook: book, sheetID: 1)
        XCTAssertNil(output.issue)
        XCTAssertEqual(output.reports.count, 2)
        for (i, run) in output.reports.enumerated() {
            let card = try XCTUnwrap(run.minitabTables?.first { $0.title == "Карта проверки" })
            let missing = card.rows.filter { $0[1].text == "Пропуски" }
            XCTAssertEqual(missing.compactMap { $0[2].number }, i == 0 ? [0] : [0, 1])
        }
    }

    func testStackedAssistantSkipsBlankLabelsButRejectsThreeGroups() throws {
        for label in ["", "C"] {
            let group = ["B", "B", "A", "A", label, "A", "B"].map(Cell.text)
            let data = [1.0, 3, -7, -5, 42, -3, -1].map(Cell.number)
            let columns = [Column(id: "C1", name: "Y", kind: .numeric, values: data),
                           Column(id: "C2", name: "G", kind: .text, values: group)]
            let book = Workbook(name: "T", sheets: [Worksheet(id: 1, name: "Data", rowCount: data.count, columns: columns)])
            let run = try SessionCommands.execute("XTTWO;\nSTACKED C1 C2.", workbook: book, sheetID: 1)
            if label.isEmpty {
                XCTAssertNil(run.issue)
                XCTAssertEqual(run.reports.first?.metrics.first?.value, 6)
            } else {
                XCTAssertNotNil(run.issue)
                XCTAssertTrue(run.reports.isEmpty)
            }
        }
    }

    func testTTestsCountInputRowsAndKeepExplicitMissingPairs() throws {
        for last in [0, 1] {
            for extra in [0, 2] {
                let x: [Cell] = [.number(-1), .missing, .number(0), .number(1)]
                var y: [Cell] = [.number(-2), .number(4), .number(-2), .number(-2)]
                y += Array(repeating: .number(1), count: extra)
                y += Array(repeating: .missing, count: last)
                let columns = [x, y].enumerated().map { i, values in
                    Column(id: "C\(i+1)", name: "X\(i+1)", kind: .numeric,
                           values: values + Array(repeating: .missing, count: 12 - values.count), storedRowCount: values.count)
                }
                let book = Workbook(name: "T", sheets: [Worksheet(id: 1, name: "Data", rowCount: 12, columns: columns)])
                for (command, n, missing) in [
                    ("XTONE C1;\nTEST 0.", 3, 1),
                    ("PAIR C1 C2;\nTEST 0;\nGINDPLOT.", 3, 1 + extra + last),
                    ("XPAIR C2 C1.", 3, 1 + extra + last),
                    ("XTTWO;\nUNSTACKED C1 C2.", 7 + extra, 1 + last)
                ] {
                    let output = try SessionCommands.execute(command, workbook: book, sheetID: 1)
                    XCTAssertNil(output.issue, command)
                    let saved = try SigmaProject.decode(SigmaProject(workbook: output.workbook, runs: output.reports).encode())
                    let report = try XCTUnwrap(saved.runs.first)
                    XCTAssertEqual(report.metrics[0].value, Double(n), command)
                    XCTAssertEqual(report.metrics[1].value, Double(missing), command)
                    if command.hasPrefix("X") {
                        let checks = try XCTUnwrap(report.minitabTables?.first { $0.title == "Карта проверки" })
                        let counts = checks.rows.filter { $0[1].text == "Пропуски" }.compactMap { $0[2].number }
                        XCTAssertEqual(counts.reduce(0, +), Double(missing), command)
                    }
                    if command.hasPrefix("PAIR") { XCTAssertEqual(report.tTestPlots?.samples.first?.values, [1, 2, 3]) }
                }
            }
        }
    }

    func testOneSampleDecisionUsesStrictThresholdAfterRoundingAndReopen() throws {
        let column = Column(id: "C1", name: "Values", kind: .numeric, values: [-5.0,0,5].map(Cell.number))
        let sheet = Worksheet(id: 1, name: "Study", rowCount: 3, columns: [column])
        let book = Workbook(name: sheet.name, sheets: [sheet])
        // For df = 2 the first probability is 0.05000000000000000343…
        // The second is strictly below 0.05.
        let cutoff = 12.420688558751655
        for mu in [cutoff, cutoff.nextUp] {
            let output = try SessionCommands.execute("XTONE C1;\nTEST \(mu);\nALPHA 0.05.", workbook: book, sheetID: 1)
            XCTAssertNil(output.issue)
            let saved = try SigmaProject.decode(SigmaProject(workbook: book, runs: output.reports).encode())
            let result = try XCTUnwrap(saved.runs.first?.minitabTables?.first?.rows.first)
            let probability = try XCTUnwrap(result[1].number)
            if mu == cutoff { XCTAssertEqual(probability, 0.05) }
            XCTAssertEqual(probability < 0.05, mu > cutoff)
            XCTAssertEqual(result[2], .text(mu > cutoff ? "Нулевая гипотеза отклонена"
                                                        : "Недостаточно данных для отклонения нулевой гипотезы"))
        }
    }

    func testAllAssistantTestsAndOriginalCommandArguments() throws {
        let first: [Double] = [12, 13, 15, 14, 16, 11, 13, 15]
        let second: [Double] = [10, 12, 14, 11, 13, 10, 11, 13]
        let third: [Double] = [8, 8, 12, 10, 11, 9, 8, 13]
        let sheet = Worksheet(id: 1, name: "Hypotheses", rowCount: 16,
            columns: [first, second, third, first + second].enumerated().map { index, values in
                Column(id: "C\(index + 1)", name: "Sample \(index + 1)", kind: .numeric,
                       values: values.map(Cell.number) + Array(repeating: .missing, count: 16 - values.count))
            } + [.init(id: "C5", name: "Group", kind: .text,
                       values: (Array(repeating: "A", count: 8) + Array(repeating: "B", count: 8)).map(Cell.text))])
        let workbook = Workbook(name: sheet.name, sheets: [sheet])
        let result = try SessionCommands.execute("""
            XTOne C1;
              Test 12;
              Alternative 1;
              Alpha 0.05;
              Difference 2.
            XVOne C1;
              Test 2;
              Alpha 0.05.
            XPOne 100 12;
              YName 'Batch 1';
              Test 10.
            XTChiSquare;
              ONames 'Red' 'Green' 'Blue';
              Expected 33.3333333333 33.3333333333 33.3333333334;
              CObserved 10 20 30.
            XTTwo;
              Stacked C4 C5;
              Alpha 0.05.
            XPair C1 C2;
              Alternative 0.
            XVTwo;
              Unstacked C1 C2.
            XPTwo 100 12 100 23;
              YNames 'Batch 1' 'Batch 2'.
            XAChiSquare 30 55 70 45;
              NXValues 2;
              NYValues 2;
              XLabels 'First' 'Second';
              YLabels 'Pass' 'Fail'.
            XOneWay;
              Response C1 C2 C3.
            XVarTest;
              Response C1 C2 C3.
            XPCS 100 10 100 15 100 18;
              SNames 'A' 'B' 'C';
              PDifference 10.
            """, workbook: workbook, sheetID: sheet.id)
        XCTAssertNil(result.issue)
        XCTAssertEqual(result.workbook, workbook)
        XCTAssertEqual(result.reports.count, 12)
        let firstReport = try XCTUnwrap(result.reports.first)
        let t = try Statistics.oneSample(first.map(Optional.some), null: 12, alternative: .greater)
        let calculated = firstReport.metrics.first { $0.name == "p-value" }?.value
        XCTAssertEqual(try XCTUnwrap(calculated), t.p, accuracy: 1e-12)
        XCTAssertNotNil(firstReport.minitabTables?.first { $0.title == "Мощность для практически значимого эффекта" })
        let oneProportion = try XCTUnwrap(result.reports[2].minitabTables?.first?.rows.first?[1].number)
        XCTAssertEqual(oneProportion, 0.6178407880740874, accuracy: 1e-10)
        let goodness = try XCTUnwrap(result.reports.dropFirst(3).first?.minitabTables?.first { $0.title == "Критерий χ²" })
        XCTAssertEqual(try XCTUnwrap(goodness.rows[0][2].number), 10, accuracy: 1e-9)
        let association = try XCTUnwrap(result.reports.dropFirst(8).first?.minitabTables?.first { $0.title == "Проверка гипотезы о независимости" })
        XCTAssertEqual(try XCTUnwrap(association.rows[0][1].number), 12.78772378516624, accuracy: 1e-9)
        XCTAssertEqual(result.reports.compactMap(\.oneWayANOVA).first?.method, .welch)
        let anova = try XCTUnwrap(result.reports[9].oneWayANOVA)
        let intervals = try XCTUnwrap(result.reports[9].minitabTables?.first { $0.title == "Интервалы сравнения средних" })
        XCTAssertEqual(intervals.rows.count, 3)
        for pair in anova.pairs {
            let radius = (pair.upper - pair.lower) / 2
            let groupRadii = try [pair.first, pair.second].map { index in
                (try XCTUnwrap(intervals.rows[index][3].number) - XCTUnwrap(intervals.rows[index][2].number)) / 2
            }
            XCTAssertEqual(groupRadii.reduce(0, +), radius, accuracy: 1e-10)
        }
        XCTAssertTrue(result.reports.allSatisfy { $0.minitabTables?.contains { $0.title == "Карта проверки" } == true })
        let project = SigmaProject(workbook: workbook, runs: result.reports)
        XCTAssertEqual(try SigmaProject.decode(project.encode()), project)
        let file = FileManager.default.temporaryDirectory.appending(path: "\(UUID()).MPX")
        try MinitabProjectWriting.encode(project).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        let restored = try WorkbookReading.openProject(file)
        let restoredTest = try XCTUnwrap(restored.runs.first { $0.tTestPlots != nil })
        XCTAssertEqual(restoredTest.tTestPlots, firstReport.tTestPlots)
        XCTAssertEqual(restoredTest.metrics, firstReport.metrics)
        XCTAssertTrue(restored.runs.compactMap(\.minitabTables).flatMap { $0 }.contains(intervals))
        let variance = try XCTUnwrap(result.reports[6].minitabGraphs)
        XCTAssertFalse(variance.isEmpty)
        let archivedTitles = Set(restored.runs.flatMap { $0.minitabGraphs ?? [] }.map(\.title))
        XCTAssertTrue(Set(variance.map(\.title)).isSubset(of: archivedTitles), "\(archivedTitles)")
    }
}
