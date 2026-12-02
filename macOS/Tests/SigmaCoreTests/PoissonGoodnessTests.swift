import XCTest
@testable import SigmaCore

final class PoissonGoodnessTests: XCTestCase {
    func testTelevisionDefectsAndFixedMean() throws {
        let book = try DelimitedWorkbook.read(Data("Defects,Observed\n0,213\n1,41\n2,18\n3,28".utf8), name: "Defects")
        for fixed in [false, true] {
            let command = "PGOODNESS C1;\nFREQ C2;\nGBAR;\nGCHISQ;\nPARETO" + (fixed ? ";\nMEAN 0.5366666666666666." : ".")
            let output = try SessionCommands.execute(command, workbook: book, sheetID: book.sheets[0].id)
            XCTAssertNil(output.issue)
            let report = try XCTUnwrap(output.reports.first)
            let tables = try XCTUnwrap(report.minitabTables)
            XCTAssertEqual(tables[1].rows.map { $0[0].text }, ["0","1","2","≥3"])
            XCTAssertEqual(tables[1].rows.map { $0[2].number }, [213,41,18,28])
            for (row, expected) in zip(tables[1].rows,[175.408,94.136,25.260,5.196]) {
                XCTAssertEqual(try XCTUnwrap(row[3].number), expected, accuracy: 0.0005)
            }
            XCTAssertEqual(tables[2].rows[0][0].number, fixed ? 3 : 2)
            XCTAssertEqual(try XCTUnwrap(tables[2].rows[0][1].number), 140.208, accuracy: 0.0005)
            let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
            defer { try? FileManager.default.removeItem(at: url) }
            try MinitabProjectWriting.encode(SigmaProject(workbook: book, runs: [report])).write(to: url)
            let restored = try WorkbookReading.openProject(url)
            XCTAssertEqual(restored.runs.first?.minitabTables, tables)
            XCTAssertTrue(restored.runs.first?.minitabCommandLines?.joined().contains("GCHISQ") == true)
        }
    }

    func testPublishedMethodsExampleAndInvalidCounts() throws {
        let values = [0,0] + Array(repeating: 1, count: 6) + Array(repeating: 2, count: 10)
            + Array(repeating: 3, count: 10) + Array(repeating: 4, count: 7)
        let book = try DelimitedWorkbook.read(Data((["X"] + values.map(String.init)).joined(separator: "\n").utf8), name: "Sample")
        let output = try SessionCommands.execute("PGOO C1.", workbook: book, sheetID: book.sheets[0].id)
        let result = try XCTUnwrap(output.reports.first?.minitabTables?.last?.rows.first)
        XCTAssertEqual(try XCTUnwrap(result[1].number), 1.91622, accuracy: 0.00001)
        XCTAssertEqual(try XCTUnwrap(result[2].number), 0.590, accuracy: 0.0005)
        let bad = try DelimitedWorkbook.read(Data("Data\n0\n2.5\n5".utf8), name: "Invalid")
        XCTAssertNotNil(try SessionCommands.execute("PGOO C1.", workbook: bad, sheetID: bad.sheets[0].id).issue)
    }
}
