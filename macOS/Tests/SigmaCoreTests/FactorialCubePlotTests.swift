import XCTest
@testable import SigmaCore

final class FactorialCubePlotTests: XCTestCase {
    func testMixtureObservedEffectsAndCubeReopenWithProcessLevels() throws {
        var sheet = Worksheet(id: 1, name: "Blend", rowCount: 6, columns: [
            Column(id: "C1", name: "A", kind: .numeric, values: [0.3, 0.5, 0.4, 0.3, 0.5, 0.4].map(Cell.number)),
            Column(id: "C2", name: "B", kind: .numeric, values: [0.7, 0.5, 0.6, 0.7, 0.5, 0.6].map(Cell.number)),
            Column(id: "C3", name: "Temperature", kind: .numeric, values: [80, 80, 80, 90, 90, 90].map(Cell.number)),
            Column(id: "C4", name: "Speed", kind: .text, values: ["Fast", "Fast", "Slow", "Fast", "Slow", "Slow"].map(Cell.text)),
            Column(id: "C5", name: "Flavor", kind: .numeric, values: [.number(2), .number(4), .number(8), .number(10), .missing, .number(14)])
        ])
        var mixture = MixtureDesign.Existing(components: ["C1", "C2"])
        mixture.process = ["C3", "C4"]
        sheet = try MixtureDesign.define(in: sheet, options: mixture)
        let input = Workbook(name: "Mixtures", sheets: [sheet])
        let output = try SessionCommands.execute("""
        MAIN C3 C4;
          RESPONSE C5.
        INTERACT C3 C4;
          RESPONSE C5.
        FFCUBE C3 C4;
          MIXTURE;
          INUNIT 1;
          LEVELS 80 90 "Fast" "Slow";
          RESPONSE C5;
          TITLE "Observed cube".
        FFCUBE C3 C4;
          MIXTURE;
          INUNIT 1;
          LEVELS 80 90 "Fast" "Slow".
        """, workbook: input, sheetID: sheet.id)
        XCTAssertNil(output.issue)
        XCTAssertEqual(output.workbook, input)
        XCTAssertEqual(output.reports.count, 4)
        guard output.reports.count == 4 else { return }
        XCTAssertEqual(output.reports[0].minitabTables?[1].rows.compactMap { $0.last?.number }, [14.0 / 3, 12])
        XCTAssertEqual(output.reports[1].minitabTables?[1].rows.compactMap { $0.last?.number }, [3, 10, 8, 14])
        let cube = try XCTUnwrap(output.reports[2].minitabTables?.first)
        XCTAssertEqual(cube.title, "Observed cube")
        XCTAssertEqual(cube.headers, ["Temperature", "Speed", "Опыты", "Flavor"])
        XCTAssertEqual(cube.rows, [
            [.number(80), .text("Fast"), .number(2), .number(3)],
            [.number(90), .text("Fast"), .number(1), .number(10)],
            [.number(80), .text("Slow"), .number(1), .number(8)],
            [.number(90), .text("Slow"), .number(1), .number(14)]
        ])
        let design = try XCTUnwrap(output.reports[3].minitabTables?.first)
        XCTAssertEqual(design.rows.compactMap { $0[2].number }, [2, 1, 1, 2])
        XCTAssertTrue(design.rows.allSatisfy { $0.last == .missing })

        let project = SigmaProject(workbook: output.workbook, runs: output.reports)
        XCTAssertEqual(try SigmaProject.decode(project.encode()), project)
        let path = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".MPX")
        defer { try? FileManager.default.removeItem(at: path) }
        try MinitabProjectWriting.encode(project).write(to: path)
        let reopened = try WorkbookReading.openProject(path)
        XCTAssertEqual(reopened.runs.compactMap { $0.minitabTables?.first?.title }.count, 4)
        XCTAssertEqual(reopened.runs.first { $0.minitabTables?.first?.title == "Observed cube" }?.minitabTables?.first, cube)
        XCTAssertEqual(reopened.runs.first { $0.minitabTables?.first == cube }?.inputs, ["Temperature", "Speed", "Flavor"])
    }

    func testCodedCubeUsesDisplayedLevelsAndCenterPoint() throws {
        let definitions: [(String, [Double])] = [
            ("Bake", [-1, 1, 0, 1]),
            ("Mix", [-1, -1, 0, 1]),
            ("Center", [1, 1, 0, 1]),
            ("Score", [2, 5, 11, 17])
        ]
        let columns = definitions.enumerated().map { index, input in
            Column(id: "C\(index + 1)", name: input.0, kind: .numeric, values: input.1.map(Cell.number))
        }
        let sheet = Worksheet(id: 1, name: "Factorial", rowCount: 4, columns: columns)
        let book = Workbook(name: "Factorial", sheets: [sheet])
        let result = try SessionCommands.execute("""
        FFCUBE C1 C2;
          CTPT C3;
          INUNIT 0;
          LEVELS 160 180 5 15;
          RESPONSE C4;
          GSAVE "cube.png".
        """, workbook: book, sheetID: sheet.id)
        XCTAssertNil(result.issue)
        XCTAssertEqual(result.graphExports.count, 1)
        let rows = try XCTUnwrap(result.reports.first?.minitabTables?.first?.rows)
        XCTAssertEqual(rows[2], [.number(160), .number(15), .number(0), .missing])
        XCTAssertEqual(rows.last, [.number(170), .number(10), .number(1), .number(11)])
    }
}
