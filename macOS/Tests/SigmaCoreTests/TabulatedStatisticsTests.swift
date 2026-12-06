import XCTest
@testable import SigmaCore

final class TabulatedStatisticsTests: XCTestCase {
    func testAssociatedPercentagesUsePercentUnitsAndExcludeMissingValues() throws {
        let data = "Group,Response\nA,1\nA,2\nA,4\nA,*"
        let book = try DelimitedWorkbook.read(Data(data.utf8), name: "Associated percentages")
        let command = "TABLE C1;\nLAYOUT 1 0;\nPERCENTILE 25 C2;\nPBETWEEN 1 2 C2;\nPEQUAL 4 C2."
        let result = try SessionCommands.execute(command, workbook: book, sheetID: book.sheets[0].id)
        XCTAssertNil(result.issue)
        let measures = try XCTUnwrap(result.reports.first?.minitabTables)
        XCTAssertEqual(measures[0].rows.first?[1], .number(1))
        XCTAssertEqual(try XCTUnwrap(measures[1].rows.first?[1].number), 200 / 3.0, accuracy: 1e-12)
        XCTAssertEqual(try XCTUnwrap(measures[2].rows.first?[1].number), 100 / 3.0, accuracy: 1e-12)
    }

    func testDisplayedMissingCategoryAndPercentagesWithHiddenMargins() throws {
        let book = try DelimitedWorkbook.read(Data("Group,Shift,Height\nA,Day,1\nA,Night,3\nA,,5\nB,Day,7".utf8), name: "Table")
        let sheet = book.sheets[0]
        for includeMissing in [false, true] {
            let command = "TABLES C1 C2;\nLAYOUT 1 1;\nCOUNTS;\nROWPERCENTS;\nMEANS C3;\nNOALL;\nDMISSING C2"
                + (includeMissing ? ";\nCMISSING C2." : ".")
            let result = try SessionCommands.execute(command, workbook: book, sheetID: sheet.id)
            XCTAssertNil(result.issue)
            let tables = try XCTUnwrap(result.reports.first?.minitabTables)
            let day = try XCTUnwrap(tables[0].headers.firstIndex(of: "Day"))
            let missing = try XCTUnwrap(tables[0].headers.firstIndex(of: Cell.missing.text))
            XCTAssertFalse(tables[0].headers.contains("Всего"))
            XCTAssertEqual(tables[0].rows[0][missing], .number(1))
            XCTAssertEqual(tables[1].rows[0][day].number!, includeMissing ? 100 / 3.0 : 50, accuracy: 1e-10)
            XCTAssertEqual(tables[1].rows[0][missing].number != nil, includeMissing)
            XCTAssertEqual(tables[2].rows[0][day], .number(1))
        }
    }

    func testFrequencyColumnReproducesExpandedRows() throws {
        let header = "Category,Shift,Response,Frequency\n"
        let compact = ["A,D,2,3", "A,D,8,2", "A,N,,2", "B,N,4,1", "X,D,77,-1", "Y,N,99,", "Z,N,0,0"]
        let expanded = Array(repeating: compact[0], count: 3) + [compact[1], compact[1], compact[2], compact[2], compact[3]]
        let commands = ["COUNTS", "ROWPERCENTS", "COLPERCENTS", "TOTPERCENTS", "STATS C3", "NMISSING C3",
                        "MEDIANS C3", "MINIMUMS C3", "MAXIMUMS C3", "SUMS C3", "PERCENTILE 60 C3", "PBETWEEN 2 4 C3", "PEQUAL 8 C3"]
        func tables(_ rows: [String], weighted: Bool) throws -> [MinitabProjectTable] {
            let csv = header + rows.joined(separator: "\n")
            let book = try DelimitedWorkbook.read(Data(csv.utf8), name: "Weights")
            let command = (["TABLE C1 C2"] + (weighted ? ["FREQUENCIES C4"] : []) + commands).joined(separator: ";\n") + "."
            let result = try SessionCommands.execute(command, workbook: book, sheetID: book.sheets[0].id)
            XCTAssertNil(result.issue)
            return try XCTUnwrap(result.reports.first?.minitabTables)
        }
        let actual = try tables(compact, weighted: true), reference = try tables(expanded, weighted: false)
        XCTAssertEqual(actual.count, reference.count)
        for (left, right) in zip(actual, reference) {
            XCTAssertEqual(left.title, right.title)
            XCTAssertEqual(left.headers, right.headers)
            XCTAssertEqual(left.rows.count, right.rows.count)
            for (a, b) in zip(left.rows.flatMap { $0 }, right.rows.flatMap { $0 }) {
                if let x = a.number, let y = b.number { XCTAssertEqual(x, y, accuracy: 1e-12) }
                else { XCTAssertEqual(a, b) }
            }
        }
    }

    func testFrequencyAndLayerFromMinitabDataEntryExample() throws {
        let source = """
        Gender,Smokes,Activity,Count
        Male,No,Moderate,12
        Female,No,Moderate,15
        Male,Yes,Moderate,4
        Female,Yes,Moderate,5
        """
        let book = try DelimitedWorkbook.read(Data(source.utf8), name: "Moderate")
        let sheet = book.sheets[0]
        var input = GraphBuilder.Input()
        input.columns = [.secondCategory: ["C1"], .category: ["C2"]]
        input.tableLayers = ["C3"]
        input.tableFrequency = "C4"
        input.tableDisplayMissing = true
        let command = try XCTUnwrap(input.command(for: .tabulated, in: sheet))
        let result = try SessionCommands.execute(command, workbook: book, sheetID: sheet.id)
        XCTAssertNil(result.issue)
        let table = try XCTUnwrap(result.reports.first?.minitabTables?.first)
        XCTAssertEqual(table.section, "Activity = Moderate")
        XCTAssertEqual(table.headers, ["Gender", "No", "Yes", "Всего"])
        XCTAssertEqual(table.rows, [[.text("Female"), .number(15), .number(5), .number(20)],
                                    [.text("Male"), .number(12), .number(4), .number(16)],
                                    [.text("Всего"), .number(27), .number(9), .number(36)]])
    }
}
