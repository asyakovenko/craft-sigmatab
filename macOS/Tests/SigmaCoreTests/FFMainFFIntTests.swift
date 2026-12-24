import XCTest
@testable import SigmaCore

final class FFMainFFIntTests: XCTestCase {
    private func analysisSheet() -> Worksheet {
        Worksheet(id: 1, name: "Analysis", rowCount: 10, columns: [
            Column(id: "C1", name: "A", kind: .text,
                   values: ["z", "a", "z", "z", "a", "z", "a", "z", "a", "z"].map(Cell.text)),
            Column(id: "C2", name: "B", kind: .numeric,
                   values: [20, 10, 10, 20, 10, 10, 20, 20, 10, 10].map(Cell.number)),
            Column(id: "C3", name: "C", kind: .numeric,
                   values: [200, 100, 100, 200, 200, 200, 100, 100, 100, 100].map(Cell.number)),
            Column(id: "C4", name: "Y", kind: .numeric,
                   values: [.number(2), .number(4), .number(8), .number(6), .missing,
                            .number(10), .number(14), .number(12), .number(4), .number(14)]),
            Column(id: "C5", name: "Comp1", kind: .numeric,
                   values: [2, 3, 2, 3, 2, 3, 2, 3, 2, 3].map(Cell.number)),
            Column(id: "C6", name: "Comp2", kind: .numeric,
                   values: [3, 2, 3, 2, 3, 2, 3, 2, 3, 2].map(Cell.number))
        ])
    }

    private func mixtureSheet() throws -> Worksheet {
        var options = MixtureDesign.Existing(components: ["C5", "C6"])
        options.process = ["C1", "C2", "C3"]
        return try MixtureDesign.define(in: analysisSheet(), options: options)
    }

    private func assertMeans(_ table: MinitabProjectTable, _ expected: [Double]) {
        XCTAssertEqual(table.rows.count, expected.count)
        for (row, mean) in zip(table.rows, expected) {
            XCTAssertEqual(row[2].number ?? Double.nan, mean, accuracy: 1e-12)
        }
    }

    func testUnbalancedThreeFactorMainAndInteractionWithFullMatrixReopen() throws {
        let sheet = try mixtureSheet()
        let book = Workbook(name: "MixtureAnalysis", sheets: [sheet])
        let result = try SessionCommands.execute("""
            FFMAIN C1 C2 C3;
              RESPONSE C4;
              MIXTURE;
              INUNIT 1;
              LEVELS "z" "a" 10 20 100 200;
              TITLE "Unbalanced means";
              YMIN 0;
              YMAX 20.
            FFINT C1 C2 C3;
              RESPONSE C4;
              MIXTURE;
              INUNIT 1;
              LEVELS "z" "a" 10 20 100 200.
            FFINT C1 C2 C3;
              RESPONSE C4;
              MIXTURE;
              INUNIT 1;
              LEVELS "z" "a" 10 20 100 200;
              TITLE "Full matrix";
              FULL.
            """, workbook: book, sheetID: 1)
        XCTAssertNil(result.issue)
        XCTAssertEqual(result.workbook, book)
        XCTAssertEqual(result.reports.count, 3)
        guard result.reports.count == 3 else { return }
        XCTAssertEqual(result.reports.map(\.title), [
            RawEffectsPlot.mainTitle, RawEffectsPlot.interactionTitle, RawEffectsPlot.interactionTitle
        ])
        let main = try XCTUnwrap(result.reports[0].minitabTables)
        let half = try XCTUnwrap(result.reports[1].minitabTables)
        let full = try XCTUnwrap(result.reports[2].minitabTables)
        XCTAssertEqual(main.count, 4)
        XCTAssertEqual(half.count, 4)
        XCTAssertEqual(full.count, 7)
        guard main.count == 4, half.count == 4, full.count == 7 else { return }
        for report in result.reports {
            XCTAssertEqual(report.inputs, ["Y", "A", "B", "C"])
            XCTAssertEqual(report.minitabSourceColumns, ["C4", "C1", "C2", "C3"])
        }
        let options = main[0]
        for row in options.rows {
            XCTAssertEqual(try XCTUnwrap(row[2].number), 74.0 / 9.0, accuracy: 1e-12)
            XCTAssertEqual(row[3], .number(0))
            XCTAssertEqual(row[4], .number(20))
            XCTAssertEqual(row[5], .number(0))
        }
        XCTAssertEqual(main.dropFirst().map(\.title), ["A", "B", "C"])
        XCTAssertEqual(main[1].headers, ["A", "", "Y"])
        XCTAssertEqual(main[1].rows.map { $0[0].text }, ["z", "a"])
        XCTAssertEqual(main[1].rows.map { $0[1].text }, ["Среднее", "Среднее"])
        assertMeans(main[1], [26.0 / 3.0, 22.0 / 3.0])
        XCTAssertEqual(main[2].rows.map { $0[0].number }, [10, 20])
        assertMeans(main[2], [8, 8.5])
        XCTAssertEqual(main[3].rows.map { $0[0].number }, [100, 200])
        assertMeans(main[3], [28.0 / 3.0, 6])

        XCTAssertEqual(half.dropFirst().map(\.title), ["B × A", "C × A", "C × B"])
        XCTAssertEqual(half.dropFirst().map(\.headers), [
            ["B", "A", "Y"], ["C", "A", "Y"], ["C", "B", "Y"]
        ])
        XCTAssertEqual(half[1].rows.map { $0[0].number }, [10, 10, 20, 20])
        XCTAssertEqual(half[1].rows.map { $0[1].text }, ["z", "a", "z", "a"])
        assertMeans(half[1], [32.0 / 3.0, 4, 20.0 / 3.0, 14])
        XCTAssertEqual(half[2].rows.map { $0[0].number }, [100, 100, 200])
        XCTAssertEqual(half[2].rows.map { $0[1].text }, ["z", "a", "z"])
        assertMeans(half[2], [34.0 / 3.0, 22.0 / 3.0, 6])
        XCTAssertEqual(half[3].rows.map { $0[0].number }, [100, 100, 200, 200])
        XCTAssertEqual(half[3].rows.map { $0[1].number }, [10, 20, 10, 20])
        assertMeans(half[3], [7.5, 13, 10, 4])

        XCTAssertEqual(full[0].title, "Full matrix")
        XCTAssertEqual(full[0].rows.map { $0[5].number }, [1, 1, 1])
        XCTAssertEqual(full.dropFirst().map(\.title), [
            "B × A", "C × A", "A × B", "C × B", "A × C", "B × C"
        ])
        XCTAssertEqual(full[1], half[1])
        XCTAssertEqual(full[2], half[2])
        XCTAssertEqual(full[4], half[3])
        XCTAssertEqual(full[3].headers, ["A", "B", "Y"])
        XCTAssertEqual(full[3].rows.map { $0[0].text }, ["z", "z", "a", "a"])
        XCTAssertEqual(full[3].rows.map { $0[1].number }, [10, 20, 10, 20])
        assertMeans(full[3], [32.0 / 3.0, 20.0 / 3.0, 4, 14])
        let reopened = try SigmaProject.decode(SigmaProject(workbook: book, runs: result.reports).encode())
        XCTAssertEqual(reopened.runs.last?.minitabTables, full)
    }
}
