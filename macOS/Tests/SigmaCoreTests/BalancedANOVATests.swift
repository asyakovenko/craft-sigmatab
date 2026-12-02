import XCTest
@testable import SigmaCore

final class BalancedANOVATests: XCTestCase {
    func testCrossedStorageCustomDenominatorAndMissingCells() throws {
        var book = Workbook(name: "Crossed", sheets: [])
        let id = try book.addSheet(name: "Sheet", columns: [
            Column(id: "C1", name: "Y", kind: .numeric, values: [3,5,9,11,7,9,9,11].map(Cell.number)),
            Column(id: "C2", name: "A", kind: .text, values: ["x","x","x","x","y","y","y","y"].map(Cell.text)),
            Column(id: "C3", name: "B", kind: .numeric, values: [1,1,2,2,1,1,2,2].map(Cell.number))
        ])
        let output = try SessionCommands.execute("""
            ANOVA Y=A|B;
              TEST A/A*B;
              EMS;
              FITS C4;
              RESIDUALS C5;
              GFOURPACK.
            """, workbook: book, sheetID: id)
        XCTAssertNil(output.issue)
        let run = try XCTUnwrap(output.reports.first)
        let rows = try XCTUnwrap(run.minitabTables?.first { $0.title == BalancedANOVA.tableTitle }?.rows)
        XCTAssertEqual(rows[0][4].number, 1)
        XCTAssertEqual(output.worksheet.columns[3].values.compactMap(\.number), [4,4,10,10,8,8,10,10])
        XCTAssertEqual(output.worksheet.columns[4].values.compactMap(\.number), [-1,1,-1,1,-1,1,-1,1])
        let table = try XCTUnwrap(run.minitabTables?.first { $0.section == BalancedANOVA.residualSection })
        let plots = try XCTUnwrap(BalancedANOVA.residualPlots(table))
        XCTAssertEqual(plots.0.normal?.count, 8)
        XCTAssertTrue(plots.0.showFits && plots.0.showOrder)
        book.sheets[0].columns[0].values[0] = .missing
        let invalid = try SessionCommands.execute("ANOVA Y=A|B;\nFITS C4.", workbook: book, sheetID: id)
        XCTAssertNotNil(invalid.issue)
        XCTAssertEqual(invalid.workbook, book)
        let one = try SessionCommands.execute("ANOVA Y=A.", workbook: book, sheetID: id)
        XCTAssertNil(one.issue)
    }

    func testRepeatedNestedLevelLabelsAndNegativeVarianceComponent() throws {
        var book = Workbook(name: "Nested", sheets: [])
        let id = try book.addSheet(name: "Sheet", columns: [
            Column(id: "C1", name: "Y", kind: .numeric, values: [2,4,2,4,7,9,7,9].map(Cell.number)),
            Column(id: "C2", name: "Plant", kind: .numeric, values: [1,1,1,1,2,2,2,2].map(Cell.number)),
            Column(id: "C3", name: "Line", kind: .numeric, values: [1,1,2,2,1,1,2,2].map(Cell.number))
        ])
        let out = try SessionCommands.execute("ANOVA Y = Plant Line(Plant);\nRANDOM Line;\nEMS;\nMEANS Line(Plant).", workbook: book, sheetID: id)
        XCTAssertNil(out.issue)
        let tables = try XCTUnwrap(out.reports.first?.minitabTables)
        let ems = try XCTUnwrap(tables.first { $0.title == "Ожидаемые средние квадраты" })
        XCTAssertEqual(ems.rows[1][1].number, -1)
        XCTAssertEqual(tables.last?.rows.count, 4)
    }
}
