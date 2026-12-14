import XCTest
@testable import SigmaCore

final class FactorialCubePlotTests: XCTestCase {
    func testImportedCubeMatchesPublishedFittedMeansAndReopens() throws {
        guard let root = ProcessInfo.processInfo.environment["MINITAB_STORED_FACTORIAL_SAMPLES"] else { throw XCTSkip("MINITAB_STORED_FACTORIAL_SAMPLES is not set") }
        let input = try WorkbookReading.openProject(URL(fileURLWithPath: root).appendingPathComponent("InsulationProperties_model.MWX"))
        let sheet = try XCTUnwrap(input.workbook.sheets.first)
        let result = try SessionCommands.execute("""
        MFFCUBE C10;
          FACTORS C5-C8;
          TITLE "Insulation";
          GSAVE "insulation.png".
        """, workbook: input.workbook, sheetID: sheet.id, availableModels: input.runs)
        XCTAssertNil(result.issue)
        XCTAssertEqual(result.workbook, input.workbook)
        XCTAssertEqual(result.graphExports.count, 1)
        let table = try XCTUnwrap(result.reports.first?.minitabTables?.first)
        let plot = try XCTUnwrap(FactorialCubePlot(table: table))
        XCTAssertEqual(plot.title, "Insulation")
        XCTAssertEqual(plot.vertices.count, 16)
        let published = [
            13.4349, 20.3298, 16.0565, 22.9649, 13.1416, 20.5795, 16.7998, 24.2511,
            15.7869, 20.0665, 18.7380, 23.0311, 19.5320, 24.3546, 23.5197, 28.3558
        ]
        for (vertex, expected) in zip(plot.vertices, published) {
            XCTAssertEqual(try XCTUnwrap(vertex.mean), expected, accuracy: 0.00005)
        }
        XCTAssertEqual(plot.vertices.last?.levels, [.text("Formula2"), .number(150), .number(100), .number(45)])
        XCTAssertEqual(try XCTUnwrap(plot.vertices.last?.mean), 28.3558, accuracy: 0.00005)
        XCTAssertEqual(plot.vertices.last?.mean, plot.vertices.compactMap(\.mean).max())
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".MPX")
        defer { try? FileManager.default.removeItem(at: file) }
        let saved = SigmaProject(workbook: result.workbook, runs: input.runs + result.reports)
        try MinitabProjectWriting.encode(saved).write(to: file)
        let reopened = try WorkbookReading.openProject(file)
        XCTAssertEqual(reopened.runs.last?.minitabTables?.first, table)

        let stale = try SessionCommands.execute("""
        LET C10 = C10 + 1
        MFFCUBE C10;
          FACTORS C5-C8.
        """, workbook: input.workbook, sheetID: sheet.id, availableModels: input.runs)
        XCTAssertNotNil(stale.issue)
        XCTAssertTrue(stale.reports.isEmpty)
    }

    func testBinaryFactorialCubeMatchesPublishedMarginalProbabilities() throws {
        guard let root = ProcessInfo.processInfo.environment["MINITAB_BINARY_FACTORIAL_SAMPLES"] else { throw XCTSkip("MINITAB_BINARY_FACTORIAL_SAMPLES is not set") }
        let input = try WorkbookReading.openProject(URL(fileURLWithPath: root).appendingPathComponent("FoodSpoilage.MWX"))
        let sheet = try XCTUnwrap(input.workbook.sheets.first)
        let result = try SessionCommands.execute("""
        BFFACTORIAL;
          RESPONSE C9 C10;
          FACTOR C5-C8;
          TERMS C5 C6 C7 C8 C5*C6 C5*C7 C5*C8 C6*C7 C6*C8 C7*C8.
        MFFCUBE C9;
          FACTORS C7 C8.
        """, workbook: input.workbook, sheetID: sheet.id)
        XCTAssertNil(result.issue)
        XCTAssertEqual(result.reports.count, 2)
        let table = try XCTUnwrap(result.reports.last?.minitabTables?.first)
        let plot = try XCTUnwrap(FactorialCubePlot(table: table))
        XCTAssertEqual(plot.vertices.count, 4)
        for (actual, expected) in zip(plot.vertices, [0.06005, 0.06833, 0.04659, 0.07135]) {
            XCTAssertEqual(try XCTUnwrap(actual.mean), expected, accuracy: 0.000005)
        }
    }

    func testFittedCubeHandlesCurvatureAndSaturatedDesign() throws {
        for withCenter in [true, false] {
            let data: [[Double]] = [
                [-1, 1, -1, 1, 0, 0], [-1, -1, 1, 1, 0, 0],
                [11, 15, 5, 9, 20, 22], [1, 1, 1, 1, 0, 0]
            ]
            let count = withCenter ? 6 : 4
            let columns = data.enumerated().map { index, values in
                Column(id: "C\(index + 1)", name: ["A", "B", "Y", "Center"][index],
                       kind: .numeric, values: values.prefix(count).map(Cell.number))
            }
            var sheet = Worksheet(id: 1, name: "Factorial", rowCount: count, columns: columns)
            let pair: [Cell] = [.number(-1), .number(1)]
            sheet.factorialLayout = .init(factors: ["C1", "C2"], center: withCenter ? "C4" : nil, coded: false,
                                          levels: ["C1": pair, "C2": pair])
            let terms = withCenter ? "C1 C2 C4" : "C1 C2 C1*C2"
            let centerOption = withCenter ? "  CTPT C4;\n" : ""
            let optimizer = withCenter ? "MMOPT C3;\nGOAL 3;\nMINACCEPT 5;\nTARGET 25;\nMAXACCEPT 25.\n" : ""
            let result = try SessionCommands.execute("""
            FFACTORIAL;
              RESPONSE C3;
              FACTOR C1 C2;
            \(centerOption)  TERMS \(terms).
            \(optimizer)MFFCUBE C3;
              FACTORS C1 C2.
            """, workbook: Workbook(name: "Factorial", sheets: [sheet]), sheetID: sheet.id)
            XCTAssertNil(result.issue)
            let table = try XCTUnwrap(result.reports.last?.minitabTables?.first)
            let plot = try XCTUnwrap(FactorialCubePlot(table: table))
            for (vertex, expected) in zip(plot.vertices, data[2].prefix(4)) {
                XCTAssertEqual(try XCTUnwrap(vertex.mean), expected, accuracy: 1e-10)
            }
            if withCenter {
                XCTAssertEqual(try XCTUnwrap(plot.center?.mean), 21, accuracy: 1e-10)
                let optimization = try XCTUnwrap(result.reports.dropLast().last?.responseOptimization)
                XCTAssertEqual(optimization.optimum.settings, [.number(0), .number(0)])
                XCTAssertEqual(optimization.optimum.responses[0].value, 21, accuracy: 1e-10)
                XCTAssertThrowsError(try optimization.evaluate([.number(0), .number(1)]))
                XCTAssertEqual(optimization.adjustedSettings(0, to: .number(1), from: optimization.optimum.settings),
                               [.number(1), .number(1)])
                XCTAssertEqual(optimization.adjustedSettings(0, to: .number(0), from: [.number(1), .number(-1)]),
                               [.number(0), .number(0)])
            } else {
                XCTAssertNil(plot.center)
            }
        }
    }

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

        let supplied = try SessionCommands.execute("""
        SET C5
          2 5 7 17 8
        END
        FFCUBE C1 C2;
          CTPT C3;
          INUNIT 0;
          LEVELS 160 180 5 15;
          RESPONSE C4;
          FMEANS C5.
        """, workbook: book, sheetID: sheet.id)
        XCTAssertNil(supplied.issue)
        let fitted = try XCTUnwrap(supplied.reports.last?.minitabTables?.first)
        XCTAssertEqual(fitted.rows[2], [.number(160), .number(15), .number(0), .number(7)])
        XCTAssertEqual(fitted.rows.last, [.number(170), .number(10), .number(1), .number(8)])
    }
}
