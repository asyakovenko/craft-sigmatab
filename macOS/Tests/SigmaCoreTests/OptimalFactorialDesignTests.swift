import XCTest
@testable import SigmaCore

final class OptimalFactorialDesignTests: XCTestCase {
    func testFactorialSelectionEvaluationAndStorage() throws {
        var source = Workbook(name: "DOE", sheets: [])
        let sheetID = try source.addSheet(name: "Candidates")
        let planned = try SessionCommands.execute("""
            FDESIGN 3 2;
              DESIGN;
                NAMES "Temperature" "Feed".
            """, workbook: source, sheetID: sheetID)
        XCTAssertNil(planned.issue, planned.issue ?? "")
        let book = planned.workbook, sheet = planned.worksheet
        let selected = try SessionCommands.execute("""
            OPTDES 4;
              FACMODEL C5 C6;
              INDICATOR C7;
              DESIGN;
              BRIEF 3.
            """, workbook: book, sheetID: sheet.id)
        XCTAssertNil(selected.issue, selected.issue ?? "")
        let report = try XCTUnwrap(selected.reports.first)
        let points = try XCTUnwrap(report.minitabTables?.first { $0.title == "Матрица плана" })
        XCTAssertEqual(points.rows.count, 4)
        XCTAssertEqual(points.headers.count, 6)
        XCTAssertEqual(Array(selected.worksheet.columns.prefix(6)), sheet.columns)
        let indicator = try XCTUnwrap(selected.worksheet.columns.last)
        XCTAssertEqual(indicator.values.compactMap(\.number).reduce(0, +), 4)
        let copy = try XCTUnwrap(selected.workbook.sheets.last)
        XCTAssertEqual(copy.factorialLayout, sheet.factorialLayout)
        XCTAssertEqual(copy.rowCount, 4)

        let evaluated = try SessionCommands.execute("""
            OPTDES 0;
              FACMODEL C5 C6;
              EVALUATE C7.
            """, workbook: selected.workbook, sheetID: sheet.id)
        XCTAssertNil(evaluated.issue, evaluated.issue ?? "")
        XCTAssertEqual(evaluated.workbook, selected.workbook)
        XCTAssertEqual(try metric("D-оптимальность", evaluated), try metric("D-оптимальность", selected), accuracy: 1e-10)

        let augmented = try SessionCommands.execute("""
            OPTDES 5;
              FACMODEL C5 C6;
              AUGMENT C7;
              FEDOROV;
              INDICATOR C8.
            """, workbook: selected.workbook, sheetID: sheet.id)
        XCTAssertNil(augmented.issue, augmented.issue ?? "")
        XCTAssertEqual(augmented.worksheet.columns.last?.values.compactMap(\.number).reduce(0, +), 5)
        let invalid = try SessionCommands.execute("""
            OPTDES 4;
              FACMODEL C5 C6;
              INDICATOR C5;
              DESIGN.
            """, workbook: book, sheetID: sheet.id)
        XCTAssertNotNil(invalid.issue)
        XCTAssertEqual(invalid.workbook, book)
    }

    func testCandidateDistanceStartsFarthestFromOrigin() throws {
        let columns = [
            Column(id: "C1", name: "A", kind: .numeric, values: [0, 1, 3, 0].map { .number(Double($0)) }),
            Column(id: "C2", name: "B", kind: .numeric, values: [-3, 1, 0, 0].map { .number(Double($0)) })
        ]
        let sheet = Worksheet(id: 1, name: "Candidates", rowCount: 4, columns: columns)
        let result = try SessionCommands.execute("OPTDES 2 C1 C2.", workbook: Workbook(name: "DOE", sheets: [sheet]), sheetID: 1)
        XCTAssertNil(result.issue, result.issue ?? "")
        let chosen = try XCTUnwrap(result.reports.first?.minitabTables?.first { $0.title == "Выбранные опыты" })
        XCTAssertEqual(chosen.rows, [[.number(1), .number(1)], [.number(2), .number(3)]])
    }

    func testPublishedCrystalGrowthDesign() throws {
        guard let directory = ProcessInfo.processInfo.environment["MINITAB_SAMPLES"] else {
            throw XCTSkip("Укажите MINITAB_SAMPLES для сверки исходного CrystalGrowth.")
        }
        let url = URL(fileURLWithPath: directory)
            .appendingPathComponent("20261125-analysis-components/optimal-factorial-design/CrystalGrowth_optimal_design.MWX")
        let book = try WorkbookReading.openProject(url).workbook
        let sheet = try XCTUnwrap(book.sheets.first)
        let result = try SessionCommands.execute("""
            OPTDES 0;
              RESMODEL C5 C6 C7 C8 C5*C5 C6*C6 C7*C7 C8*C8 C5*C6 C5*C7 C5*C8 C6*C7 C6*C8 C7*C8;
              BLOCK C4;
              EVALUATE C9;
              BRIEF 3.
            """, workbook: book, sheetID: sheet.id)
        XCTAssertNil(result.issue, result.issue ?? "")
        XCTAssertEqual(result.workbook, book)
        XCTAssertEqual(try metric("Число обусловленности", result), 10.22920243055548, accuracy: 1e-10)
        XCTAssertEqual(try metric("D-оптимальность", result) / 1e18, 2.73818857344125, accuracy: 1e-10)
        XCTAssertEqual(try metric("A-оптимальность", result), 2.50390625, accuracy: 1e-10)
        XCTAssertEqual(try metric("G-оптимальность", result), 0.8, accuracy: 1e-10)
        XCTAssertEqual(try metric("V-оптимальность", result), 0.8, accuracy: 1e-10)
        XCTAssertEqual(try metric("Максимальный рычаг", result), 1, accuracy: 1e-10)
        let selection = try SessionCommands.execute("""
            OPTDES 20;
              RESMODEL C5 C6 C7 C8 C5*C5 C6*C6 C7*C7 C8*C8 C5*C6 C5*C7 C5*C8 C6*C7 C6*C8 C7*C8;
              BLOCK C4;
              INDICATOR C10;
              DESIGN;
              BRIEF 3.
            """, workbook: book, sheetID: sheet.id)
        XCTAssertNil(selection.issue, selection.issue ?? "")
        XCTAssertEqual(try metric("Число обусловленности", selection), 10.22920243055548, accuracy: 1e-10)
        XCTAssertEqual(try metric("D-оптимальность", selection) / 1e18, 2.73818857344125, accuracy: 1e-10)
        XCTAssertEqual(selection.workbook.sheets.last?.responseSurfacePlan, sheet.responseSurfacePlan)
        XCTAssertEqual(selection.workbook.sheets.last?.rowCount, 20)
        XCTAssertEqual(Array(selection.worksheet.columns.prefix(sheet.columns.count)), sheet.columns)
        let project = SigmaProject(workbook: selection.workbook, runs: selection.reports)
        XCTAssertEqual(try SigmaProject.decode(project.encode()), project)
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: file) }
        try MinitabProjectWriting.encode(project).write(to: file)
        let restored = try WorkbookReading.openProject(file)
        XCTAssertEqual(restored.workbook.sheets.map(\.responseSurfacePlan), selection.workbook.sheets.map(\.responseSurfacePlan))
        XCTAssertEqual(restored.runs.first?.minitabTables, selection.reports.first?.minitabTables)
    }

    private func metric(_ name: String, _ result: SessionCommands.Result) throws -> Double {
        let tables = try XCTUnwrap(result.reports.first?.minitabTables)
        let table = try XCTUnwrap(tables.first { $0.title == "Показатели оптимальности" })
        let row = try XCTUnwrap(table.rows.first { $0.first == .text(name) })
        return try XCTUnwrap(row.last?.number)
    }
}
