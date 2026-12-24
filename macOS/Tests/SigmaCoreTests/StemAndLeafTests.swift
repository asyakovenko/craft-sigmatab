import XCTest
import ZIPFoundation
@testable import SigmaCore

final class StemAndLeafTests: XCTestCase {
    func testNativeStemTableSurvivesProjectReopen() throws {
        guard let root = ProcessInfo.processInfo.environment["MINITAB_SAMPLES"] else {
            throw XCTSkip("MINITAB_SAMPLES is not set")
        }
        let file = URL(fileURLWithPath: root).appendingPathComponent(
            "releases/20261218_D60_D63_ACCEPTANCE/D60-D63-Graph-1218.MPX")
        let archive = try Archive(url: file, accessMode: .read)
        let entry = try XCTUnwrap(archive.first { $0.path.hasSuffix("commands/5/groups/6/group.json") })
        var data = Data()
        _ = try archive.extract(entry) { data.append($0) }
        let output = try MinitabProjectOutput.decode(data)
        var budget = 26
        XCTAssertTrue(output.results(budget: &budget) { _ in nil }.tables.isEmpty)
        XCTAssertEqual(budget, 26)
        budget = 27
        XCTAssertEqual(output.results(budget: &budget) { _ in nil }.tables.first?.rows.count, 9)
        XCTAssertEqual(budget, 0)
        let project = try WorkbookReading.openProject(file)
        for saved in [project, try SigmaProject.decode(project.encode())] {
            XCTAssertEqual(saved.runs.count, 3)
            let table = try XCTUnwrap(saved.runs.dropFirst().first?.minitabTables?.first)
            XCTAssertEqual(table.headers, ["Глубина", "Стебель", "Листья"])
            XCTAssertTrue(table.title?.contains("C1") == true)
            XCTAssertTrue(table.title?.contains("N = 24") == true)
            XCTAssertTrue(table.title?.contains("0.1") == true)
            XCTAssertEqual(table.rows.map { $0[0] }, ["1", "4", "7", "(6)", "11", "7", "4", "3", "2"].map(Cell.text))
            XCTAssertEqual(table.rows.map { $0[1] }, ["11", "11", "11", "11", "11", "12", "12", "12", "12"].map(Cell.text))
            XCTAssertEqual(table.rows.map { $0[2] }, ["0", "223", "445", "666777", "8899", "011", "2", "4", "67"].map(Cell.text))
        }
    }

    func testPublishedFatContentExample() throws {
        let values = [15.2, 12.4, 15.4, 16.5, 15.9, 17.1, 16.9, 14.3, 19.1, 18.2,
                      18.5, 16.3, 20, 19.2, 12.3, 12.8, 17.9, 16.3, 18.7, 16.2]
        let column = Column(id: "C1", name: "Percent Fat", kind: .numeric, values: values.map(Cell.number))
        let result = try StemAndLeaf.tables(column: column, by: nil, trim: false, increment: nil) {}
        XCTAssertEqual(result.first?.rows.map { $0[2] }, [.text("348"), .missing, .text("3"), .text("249"),
                                                         .text("23359"), .text("19"), .text("257"), .text("12"), .text("0")])
        XCTAssertEqual(result.first?.rows.map { $0[0] }, ["3", "3", "4", "7", "(5)", "8", "6", "3", "1"].map(Cell.text))
    }

    func testGroupedDecimalIncrementSharesLeafUnitAndOmitsMissingRows() throws {
        let csv = "Value,Group\n2.8,2\n1.4,1\n2.5,2\n1.1,1\n,1\n9.9,\n"
        let book = try DelimitedWorkbook.read(Data(csv.utf8), name: "D62")
        let result = try SessionCommands.execute("STEM C1;\nBY C2;\nINCREMENT 0.5.", workbook: book, sheetID: book.sheets[0].id)
        XCTAssertNil(result.issue)
        let tables = try XCTUnwrap(result.reports.first?.minitabTables)
        XCTAssertEqual(tables.map(\.section), ["Value · Group = 1", "Value · Group = 2"])
        XCTAssertEqual(tables.map(\.title), Array(repeating: "N = 2 · Единица листа = 0.1", count: 2))
        XCTAssertEqual(tables.map { $0.rows.map { Array($0.dropFirst()) } },
                       [[[.text("1"), .text("14")]], [[.text("2"), .text("58")]]])
        for option in ["BY C2;\nTRIM", "TRIM;\nBY C2", "INCREMENT 0.3"] {
            let rejected = try SessionCommands.execute("STEM C1;\n" + option + ".", workbook: book, sheetID: book.sheets[0].id)
            XCTAssertNotNil(rejected.issue, option)
            XCTAssertTrue(rejected.reports.isEmpty, option)
        }
    }

    func testSplitNegativeStemsAndTrim() throws {
        let column = Column(id: "C1", name: "Value", kind: .numeric,
                            values: [-100, -9, -6, -4, -2, 0, 3, 7, 100].map { .number(Double($0)) })
        let sheet = Worksheet(id: 1, name: "Data", rowCount: 9, columns: [column])
        let book = Workbook(name: sheet.name, sheets: [sheet])
        let result = try SessionCommands.execute("STEM-AND-LEAF C1;\nTRIM;\nINCREMENT 5.", workbook: book, sheetID: 1)
        XCTAssertNil(result.issue)
        let rows = try XCTUnwrap(result.reports.first?.minitabTables?.first?.rows)
        XCTAssertEqual(rows.map { $0[1] }, ["LO", "-0", "-0", "0", "0", "HI"].map(Cell.text))
        XCTAssertEqual(rows[1][2], .text("96"))
        XCTAssertEqual(rows[2][2], .text("42"))
    }
}
