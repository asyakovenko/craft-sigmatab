import XCTest
@testable import SigmaCore

final class TwoLevelFactorialTests: XCTestCase {
    func testPublishedFoldUsesYatesOrderAndCreatesDistinctSheet() throws {
        var book = Workbook(name: "DOE", sheets: [])
        let source = try book.addSheet(name: "Data", columns: [
            Column(id: "C1", name: "Previous", kind: .numeric, values: [.number(7)])
        ])
        let result = try SessionCommands.execute("""
            FFDESIGN 3 4;
              FOLD A;
              DESIGN;
                NAMES "Time" "Temperature" "Speed";
              BRIEF 3.
            """, workbook: book, sheetID: source)
        XCTAssertNil(result.issue)
        XCTAssertEqual(result.workbook.sheets.count, 2)
        XCTAssertEqual(result.workbook.sheets[0], book.sheets[0])
        guard let design = result.workbook.sheets.dropFirst().first else { return }
        XCTAssertEqual(design.columns.map(\.name), ["StdOrder", "RunOrder", "CenterPt", "Blocks", "Time", "Temperature", "Speed"])
        let expected: [[Double]] = [
            [-1, 1, -1, 1, 1, -1, 1, -1],
            [-1, -1, 1, 1, -1, -1, 1, 1],
            [1, -1, -1, 1, 1, -1, -1, 1]
        ]
        XCTAssertEqual(design.columns.suffix(3).map { $0.sampleNumbers.compactMap { $0 } }, expected)
        XCTAssertEqual(result.reports.count, 1)
        let project = SigmaProject(workbook: result.workbook, runs: result.reports)
        XCTAssertEqual(try SigmaProject.decode(project.encode()), project)
    }

    func testPublishedSeedNineOrderAndSubsequentCommandsUseDesignSheet() throws {
        var book = Workbook(name: "DOE", sheets: [])
        let source = try book.addSheet(name: "Input", columns: [
            Column(id: "C1", name: "Previous", kind: .numeric, values: [.number(7)])
        ])
        let result = try SessionCommands.execute("""
            FFDESIGN 2 4;
              REPS 3;
              LEVELS "New" "Current", "A" "B";
              RANDOMIZE 9;
              DESIGN;
              BRIEF 0.
            LET C7 = C2 * 10
            """, workbook: book, sheetID: source)
        XCTAssertNil(result.issue)
        XCTAssertEqual(result.worksheet.id, result.workbook.sheets.last?.id)
        let columns = result.worksheet.columns
        guard columns.count == 7 else { return XCTFail("Недостаёт столбца результатов.") }
        let order = [2, 11, 4, 3, 1, 12, 10, 7, 6, 8, 5, 9]
        XCTAssertEqual(columns[0].values, order.map { .number(Double($0)) })
        XCTAssertEqual(columns[1].values, (1...12).map { .number(Double($0)) })
        XCTAssertEqual(columns[4].values, order.map { .text($0.isMultiple(of: 2) ? "Current" : "New") })
        XCTAssertEqual(columns[5].values, order.map { .text(($0 - 1) % 4 >= 2 ? "B" : "A") })
        XCTAssertEqual(columns[6].values, (1...12).map { .number(Double(10 * $0)) })
        XCTAssertEqual(result.workbook.sheets.first, book.sheets.first)
        XCTAssertTrue(result.reports.isEmpty)
    }

    func testNativeBlockOrderingAndDesignOutputWithoutStorage() throws {
        var book = Workbook(name: "DOE", sheets: [])
        let id = try book.addSheet(name: "Input")
        let result = try SessionCommands.execute("""
            FFDESIGN 4 8;
              BLOCKS 4;
              RANDOMIZE 1;
              BRIEF 4.
            """, workbook: book, sheetID: id)
        XCTAssertNil(result.issue)
        XCTAssertEqual(result.workbook, book)
        let report = try XCTUnwrap(result.reports.first?.twoLevelFactorial)
        let columns = try XCTUnwrap(report.matrix)
        XCTAssertEqual(report.generators, ["D = ABC"])
        XCTAssertEqual(report.blockGenerators, ["AB", "AC"])
        XCTAssertEqual(report.definingRelation, ["I", "+ ABCD"])
        XCTAssertEqual(columns[0].values, [3, 4, 8, 7, 5, 6, 1, 2].map(Cell.number))
        XCTAssertEqual(columns[3].values, [2, 2, 4, 4, 3, 3, 1, 1].map(Cell.number))
        XCTAssertEqual(columns[4].values, [1, -1, 1, -1, -1, 1, 1, -1].map(Cell.number))
        XCTAssertEqual(columns[5].values, [1, -1, 1, -1, 1, -1, -1, 1].map(Cell.number))
        XCTAssertEqual(columns[6].values, [-1, 1, 1, -1, -1, 1, -1, 1].map(Cell.number))
    }

    func testMixedCentersFractionsAndDependentBlockRejection() throws {
        var book = Workbook(name: "DOE", sheets: [])
        let id = try book.addSheet(name: "Design")
        let mixed = try SessionCommands.execute("""
            FFDESIGN 3 8;
              LEVELS 0 10 "absent" "present" .2 .3;
              CPBLOCK 3;
              DESIGN.
            """, workbook: book, sheetID: id)
        XCTAssertNil(mixed.issue)
        XCTAssertEqual(mixed.workbook.sheets.count, 1)
        XCTAssertEqual(Array(mixed.worksheet.columns[2].values.suffix(6)), Array(repeating: .number(0), count: 6))
        XCTAssertEqual(Array(mixed.worksheet.columns[4].values.suffix(6)), Array(repeating: .number(5), count: 6))
        XCTAssertEqual(Array(mixed.worksheet.columns[5].values.suffix(6)), ["absent", "present", "absent", "present", "absent", "present"].map(Cell.text))
        XCTAssertEqual(Array(mixed.worksheet.columns[6].values.suffix(6)), Array(repeating: .number(0.25), count: 6))

        let fraction = try SessionCommands.execute("""
            FFDESIGN 5 8;
              FRACTION 3;
              DESIGN.
            """, workbook: book, sheetID: id)
        XCTAssertNil(fraction.issue)
        XCTAssertEqual(fraction.reports.first?.twoLevelFactorial?.generators, ["D = −AB", "E = AC"])
        XCTAssertEqual(fraction.worksheet.columns[7].values.first, .number(-1))
        XCTAssertEqual(fraction.worksheet.columns[8].values.first, .number(1))

        let rejected = try SessionCommands.execute("""
            FFDESIGN 4 8;
              BLOCKS AB CD;
              DESIGN.
            """, workbook: book, sheetID: id)
        XCTAssertNotNil(rejected.issue)
        XCTAssertEqual(rejected.workbook, book)
    }

    func testAllStockDesignsHaveCompleteOrthogonalFactorColumns() throws {
        var count = 0
        for factors in 2...15 {
            for runs in TwoLevelFactorial.runChoices(factors: factors) {
                let parameters = TwoLevelFactorial.letters.prefix(factors).map { TwoLevelFactorial.Factor($0) }
                let options = TwoLevelFactorial.Options(factors: parameters, runs: runs)
                let plan = try TwoLevelFactorial.make(options)
                XCTAssertEqual(plan.rowCount, runs)
                XCTAssertEqual(plan.columns.count, factors + 4)
                let columns = plan.columns.dropFirst(4).map { $0.sampleNumbers.compactMap { $0 } }
                for index in columns.indices {
                    XCTAssertEqual(columns[index].reduce(0, +), 0)
                    for compared in columns.indices.prefix(index) {
                        XCTAssertEqual(zip(columns[index], columns[compared]).reduce(0) { $0 + $1.0 * $1.1 }, 0)
                    }
                }
                count += 1
            }
        }
        XCTAssertEqual(count, 49)
    }

    func testPublishedCustomGeneratorsAndAliasTable() throws {
        var book = Workbook(name: "DOE", sheets: [])
        let id = try book.addSheet(name: "Design")
        let result = try SessionCommands.execute("""
            FFDESIGN 5 32;
              ADD F=ABCD G = ABCE H=ABDE J=CDE;
              ALIAS 2;
              BRIEF 4.
            """, workbook: book, sheetID: id)
        XCTAssertNil(result.issue)
        let run = try XCTUnwrap(result.reports.first)
        let report = try XCTUnwrap(run.twoLevelFactorial)
        XCTAssertEqual(run.metrics.first(where: { $0.name == "Разрешение" })?.value, 4)
        XCTAssertEqual(report.aliases.count, 32)
        XCTAssertEqual(report.aliases.prefix(10), ["I", "A", "B", "C", "D", "E", "F", "G", "H", "J"].prefix(10))
        XCTAssertEqual(Array(report.aliases.suffix(7)), ["CD + EJ + GH", "CE + DJ + FH", "CF + EH + GJ",
                                                        "CG + DH + FJ", "CH + DG + EF", "CJ + DE + FG", "DF + EG + HJ"])
        XCTAssertEqual(report.definingRelation, ["I", "+ ABCDF", "+ ABCEG", "+ ABDEH", "+ CDEJ", "+ DEFG",
                                                  "+ CEFH", "+ ABEFJ", "+ CDGH", "+ ABDGJ", "+ ABCHJ",
                                                  "+ ABFGH", "+ CFGJ", "+ DFHJ", "+ EGHJ", "+ ABCDEFGHJ"])
    }
}
