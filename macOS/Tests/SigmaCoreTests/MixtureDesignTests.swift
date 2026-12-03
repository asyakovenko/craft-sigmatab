import XCTest
@testable import SigmaCore

final class MixtureDesignTests: XCTestCase {
    func testAcceptanceQuickDesignAndProjectRoundTrip() throws {
        var book = Workbook(name: "Acceptance", sheets: [])
        let id = try book.addSheet(name: "Ingredients", columns: [
            Column(id: "C1", name: "Sample", kind: .numeric, values: [.number(1)])
        ])
        let factors = ["Neroli", "Rose", "Tangerine"].map {
            QuickDesigns.Factor($0, levels: [.number(0), .number(1)], continuous: true)
        }
        let result = try QuickDesigns.create(.mixture, factors: factors, response: "Acceptance",
                                             in: book, sourceID: id, randomize: false)
        XCTAssertEqual(result.workbook.sheets.first, book.sheets.first)
        let sheet = try XCTUnwrap(result.workbook.sheets.last)
        XCTAssertEqual(sheet.rowCount, 15)
        XCTAssertEqual(sheet.columns.last?.name, "Acceptance")
        XCTAssertEqual(sheet.columns.last?.values, Array(repeating: .missing, count: 15))
        XCTAssertEqual(sheet.columns[4...6].map(\.name), factors.map(\.name))
        let settings = (0..<sheet.rowCount).map { row in sheet.columns[4...6].compactMap { $0.values[row].number } }
        XCTAssertEqual(Set(settings).count, 15)
        for setting in settings { XCTAssertEqual(setting.reduce(0, +), 1, accuracy: 1e-10) }
        let project = SigmaProject(workbook: result.workbook, runs: [result.report])
        XCTAssertEqual(try SigmaProject.decode(project.encode()), project)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: url) }
        try MinitabProjectWriting.encode(project).write(to: url)
        let reopened = try XCTUnwrap(WorkbookReading.openProject(url).workbook.sheets.last)
        XCTAssertEqual(reopened.mixturePlan, sheet.mixturePlan)
        XCTAssertEqual(reopened.columns.map(\.values), sheet.columns.map(\.values))
    }

    func testCommandsRespectUnitsConstraintsAndStorage() throws {
        var book = Workbook(name: "Mixtures", sheets: [])
        let id = try book.addSheet(name: "Mixture")
        let centroid = try SessionCommands.execute("""
            SCDESIGN 2;
              TOTAL 50;
              LOWER 20 0;
              PSEUDO;
              AXIAL;
              DESIGN;
              BRIEF 3.
            """, workbook: book, sheetID: id)
        XCTAssertNil(centroid.issue)
        XCTAssertEqual(centroid.worksheet.rowCount, 5)
        XCTAssertEqual(centroid.worksheet.columns[2].values, [1, 1, 0, -1, -1].map(Cell.number))
        let pseudo = centroid.worksheet.columns[4].values.compactMap(\.number)
        XCTAssertEqual(pseudo.count, 5)
        for (observed, expected) in zip(pseudo, [1.0, 0, 0.5, 0.75, 0.25]) {
            XCTAssertEqual(observed, expected, accuracy: 1e-10)
        }
        let lattice = try SessionCommands.execute("""
            SLDESIGN 3 2;
              TOTAL 3 5;
              LOWER 1 0 0;
              PROPORTIONS;
              CENTER;
              DESIGN.
            """, workbook: book, sheetID: id)
        XCTAssertNil(lattice.issue)
        XCTAssertEqual(lattice.worksheet.rowCount, 14)
        XCTAssertEqual(lattice.worksheet.mixturePlan?.amount, "C8")
        let stores = try SessionCommands.execute("""
            EVDESIGN 3;
              UPPER 0.6 0.4 1;
              LINEAR * 1 2 0 0.9;
              SLOWER C10;
              SLINEAR C11;
              BRIEF 0.
            """, workbook: book, sheetID: id)
        XCTAssertNil(stores.issue)
        XCTAssertEqual(stores.worksheet.columns.first { $0.id == "C11" }?.values.prefix(5),
                       [.missing, .number(1), .number(2), .number(0), .number(0.9)])
        XCTAssertTrue(stores.reports.isEmpty)
        let invalid = try SessionCommands.execute("""
            EVDESIGN 3;
              UPPER 0.15 0.2 0.3;
              DESIGN.
            """, workbook: book, sheetID: id)
        XCTAssertNotNil(invalid.issue)
        XCTAssertEqual(invalid.workbook, book)
    }

    func testOriginalFondueExtremeVerticesAndProcessVariable() throws {
        guard let directory = ProcessInfo.processInfo.environment["MINITAB_MIXTURE_SAMPLES"] else {
            throw XCTSkip("MINITAB_MIXTURE_SAMPLES is not set")
        }
        let url = URL(fileURLWithPath: directory).appendingPathComponent("FondueRecipe.MWX")
        let expected = try XCTUnwrap(WorkbookReading.read(url).sheets.first)
        let layout = try XCTUnwrap(expected.mixturePlan)
        XCTAssertEqual(layout.kind, .extremeVertices)
        XCTAssertEqual(layout.processLevels, [[.number(80), .number(90)]])
        XCTAssertEqual(layout.constraints, [.init(lower: 0, coefficients: [1, -1, 0])])
        XCTAssertEqual(layout.lower, [0.2, 0, 0.4])
        XCTAssertEqual(layout.upper, [0.6, 0.3, 0.6])
        XCTAssertEqual(layout.total, [1])
        var book = Workbook(name: "Fondue", sheets: [])
        let id = try book.addSheet(name: "Recipe")
        let result = try SessionCommands.execute("""
            EVDESIGN 3;
              LOWER 0.2 0 0.4;
              UPPER 0.6 0.3 0.6;
              LINEAR 0 1 -1 0 *;
              CENTER;
              AXIAL;
              PROC 1;
              LEVELS 80 90;
              DESIGN;
              NAMES "Emmenthaler" "Gruyere" "Broth";
              PNAMES "Temperature";
              BRIEF 3.
            """, workbook: book, sheetID: id)
        XCTAssertNil(result.issue)
        XCTAssertEqual(result.worksheet.mixturePlan, layout)
        XCTAssertEqual(result.worksheet.rowCount, expected.rowCount)
        XCTAssertEqual(expected.rowCount, 18)
        func rows(_ sheet: Worksheet) -> Set<[Int]> {
            let indices = [2, 4, 5, 6, 7]
            return Set((0..<sheet.rowCount).map { row in
                indices.compactMap { sheet.columns[$0].values[row].number.map { Int(($0 * 1_000_000).rounded()) } }
            })
        }
        XCTAssertEqual(rows(result.worksheet), rows(expected))
        let exported = try MinitabWorksheetWriting.encode(expected)
        let imported = try XCTUnwrap(WorkbookReading.readMinitab(exported, isProject: false).sheets.first)
        XCTAssertEqual(imported.mixturePlan, layout)
        XCTAssertEqual(imported.columns.map(\.values), expected.columns.map(\.values))
    }
}
