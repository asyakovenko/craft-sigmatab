import Foundation
import XCTest
@testable import SigmaCore

final class AssistantHypothesisTests: XCTestCase {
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
