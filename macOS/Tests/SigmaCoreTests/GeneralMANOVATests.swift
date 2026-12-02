import XCTest
@testable import SigmaCore

final class GeneralMANOVATests: XCTestCase {
    func testTwoResponsesAcrossTwoGroups() throws {
        var book = Workbook(name: "MANOVA", sheets: [])
        let id = try book.addSheet(name: "Data", columns: [
            Column(id: "C1", name: "Y", kind: .numeric, values: [0,2,0,2,2,4,2,4].map(Cell.number)),
            Column(id: "C2", name: "Z", kind: .numeric, values: [0,0,2,2,0,0,2,2].map(Cell.number)),
            Column(id: "C3", name: "A", kind: .text, values: ["a","a","a","a","b","b","b","b"].map(Cell.text))
        ])
        let command = "MANOVA C1-C2 = A;\nSSCP;\nPARTIAL;\nEIGEN;\nNOUNIVARIATE."
        let out = try SessionCommands.execute(command, workbook: book, sheetID: id)
        XCTAssertNil(out.issue)
        let tables = try XCTUnwrap(out.reports.first?.minitabTables)
        let rows = try XCTUnwrap(tables.first?.rows)
        for (row, expected) in zip(rows, [0.5,1,0.5,1]) {
            XCTAssertEqual(try XCTUnwrap(row[1].number), expected, accuracy: 1e-12)
        }
        XCTAssertEqual(try XCTUnwrap(rows[0][2].number), 2.5, accuracy: 1e-12)
        XCTAssertEqual(rows[3][2], .missing)
        XCTAssertFalse(tables.contains { $0.title?.hasPrefix("Дисперсионный анализ для") == true })
        XCTAssertEqual(tables.last?.rows[0][2].number ?? -1, 0, accuracy: 1e-12)
        let stored = try SessionCommands.execute("""
            MANOVA C1-C2 = A;
              FITS C4-C5;
              RESIDUALS C6-C7;
              HI C8;
              COEFFICIENTS C9-C10;
              XMATRIX M1;
              GFOURPACK;
              RTYPE 2.
            """, workbook: book, sheetID: id)
        XCTAssertNil(stored.issue)
        let columns = stored.worksheet.columns
        let matrix = try stored.worksheet.matrixColumns(1)
        for i in 0..<8 {
            let fit = try XCTUnwrap(columns[3].values[i].number)
            let coefficient = try XCTUnwrap(columns[8].values[1].number)
            let intercept = try XCTUnwrap(columns[8].values[0].number)
            XCTAssertEqual(fit, intercept + coefficient * (try XCTUnwrap(matrix[1].values[i].number)), accuracy: 1e-12)
            XCTAssertEqual(try XCTUnwrap(columns[7].values[i].number), 0.25, accuracy: 1e-12)
        }
        let graphs = try XCTUnwrap(stored.reports.first?.minitabTables?.filter { $0.section == BalancedANOVA.residualSection })
        XCTAssertEqual(graphs.map { $0.headers[0] }, ["Y","Z"])
        let diagnostic = try XCTUnwrap(BalancedANOVA.residualPlots(graphs[0]))
        XCTAssertEqual(diagnostic.0.normal?.count, 8)
        XCTAssertEqual(try XCTUnwrap(diagnostic.2[0]), -1, accuracy: 1e-12)
        let balanced = try SessionCommands.execute("ANOVA C1-C2 = A;\nMANOVA;\nNOUNIVARIATE.", workbook: book, sheetID: id)
        XCTAssertNil(balanced.issue)
        let result = try XCTUnwrap(balanced.reports.first?.minitabTables?.first)
        XCTAssertEqual(try XCTUnwrap(result.rows[0][1].number), 0.5, accuracy: 1e-12)
        book.sheets[0].columns[1].values = book.sheets[0].columns[0].values
        let bad = try SessionCommands.execute(command, workbook: book, sheetID: id)
        XCTAssertNotNil(bad.issue)
        XCTAssertEqual(bad.workbook, book)
    }
}
