import XCTest
@testable import SigmaCore

final class GageWorksheetTests: XCTestCase {
    func testSeededOrdersViaSession() throws {
        var book = Workbook(name: "Study", sheets: [])
        let sheetID = try book.addSheet(name: "Data")
        let cases: [(String, [Int])] = [
            ("", Array(1...24)),
            ("RANDOMIZE 1;\n", [3, 11, 14, 12, 6, 21, 8, 24, 23, 9, 15, 18, 4, 10, 20, 19, 7, 2, 5, 1, 17, 16, 22, 13]),
            ("WRANDOMIZE 1;\n", [3, 1, 2, 4, 8, 5, 7, 6, 9, 12, 10, 11, 13, 16, 14, 15, 17, 20, 19, 18, 21, 24, 23, 22]),
            ("WRANDOMIZE 1;\nRSOPERATOR;\n", [7, 5, 6, 8, 24, 21, 23, 22, 13, 16, 14, 15, 1, 4, 2, 3, 9, 12, 11, 10, 17, 20, 19, 18])
        ]
        for (subcommands, expected) in cases {
            let outcome = try SessionCommands.execute("""
                GAWORKSHEET 4 3 2;
                \(subcommands)RORDER C1;
                SORDER C2;
                XMATRIX C3 C4;
                RTABLE.
                """, workbook: book, sheetID: sheetID)
            XCTAssertNil(outcome.issue)
            let columns = outcome.worksheet.columns
            XCTAssertEqual(columns.first { $0.id == "C1" }?.values, (1...24).map { .number(Double($0)) })
            XCTAssertEqual(columns.first { $0.id == "C2" }?.values, expected.map { .number(Double($0)) })
            XCTAssertEqual(columns.first { $0.id == "C3" }?.values, expected.map { .text(String(($0 - 1) % 4 + 1)) })
            XCTAssertEqual(columns.first { $0.id == "C4" }?.values, expected.map { .text(String(($0 - 1) / 4 % 3 + 1)) })
            XCTAssertEqual(outcome.reports.count, 1)
        }
    }

    func testNumericStandardsFollowReorderedPartsAndPersistReferenceOrder() throws {
        var book = Workbook(name: "Reference", sheets: [])
        let sheetID = try book.addSheet(name: "Input", columns: [
            Column(id: "C1", name: "Samples", kind: .text, values: ["Bolt B", "Bolt A", "Bolt C", "Bolt D"].map(Cell.text)),
            Column(id: "C2", name: "Known", kind: .numeric, values: [0, 1, 0, 1].map(Cell.number))
        ])
        let command = """
            GAWORKSHEET 4 3 2;
              PARTS C1;
              OPERATORS 'Anna' 2 'Yuri';
              NSTANDARD C2;
                REFERENCE 1;
              WRANDOMIZE 2026;
                RSOPERATOR;
              SORDER C3;
              XMATRIX C4 C5 C6.
            """
        let result = try SessionCommands.execute(command, workbook: book, sheetID: sheetID)
        XCTAssertNil(result.issue)
        XCTAssertTrue(result.reports.isEmpty)
        let expected = [1, 2, 3, 4, 19, 17, 20, 18, 5, 6, 7, 8, 10, 9, 12, 11, 21, 23, 22, 24, 13, 14, 16, 15]
        let columns = result.worksheet.columns
        XCTAssertEqual(columns[0].values.prefix(4), book.sheets[0].columns[0].values.prefix(4))
        XCTAssertEqual(columns[2].values, expected.map { .number(Double($0)) })
        XCTAssertEqual(columns[5].values, expected.map { columns[1].values[($0 - 1) % 4] })
        XCTAssertEqual(columns[4].levelOrder, ["Anna", "2", "Yuri"].map(Cell.text))
        XCTAssertEqual(columns[5].levelOrder, [.number(1), .number(0)])
        let reopened = try SigmaProject.decode(SigmaProject(workbook: result.workbook, runs: []).encode())
        XCTAssertEqual(reopened.workbook.sheets[0].columns[5].levelOrder, [.number(1), .number(0)])

        let conflicting = command.replacingOccurrences(of: "XMATRIX C4 C5 C6", with: "XMATRIX C3 C5 C6")
        let rejected = try SessionCommands.execute(conflicting, workbook: book, sheetID: sheetID)
        XCTAssertNotNil(rejected.issue)
        XCTAssertEqual(rejected.workbook, book)
    }

    func testNativeWorksheetCarriesOrderedTextStandardsIntoAttributeAgreement() throws {
        var options = GageWorksheet.Options()
        options.study = .attribute
        options.partCount = 4
        options.operatorCount = 3
        options.operatorNames = ["B", "A", "C"]
        options.standards = ["Pass", "Fail", "Fail", "Pass"].map(Cell.text)
        options.reference = .text("Pass")
        options.base = 2026
        options.storeStandardOrder = true
        let plan = try GageWorksheet.make(options)
        var columns = try plan.worksheetColumns()
        XCTAssertEqual(columns.count, 6)
        XCTAssertEqual(columns[3].kind, .text)
        XCTAssertEqual(columns[4].kind, .text)
        XCTAssertEqual(columns[3].levelOrder, [.text("Pass"), .text("Fail")])
        XCTAssertTrue(columns[3].values.allSatisfy { $0 == .missing })
        columns[3].values = columns[4].values
        var analysisOptions = AttributeAgreement.Options()
        analysisOptions.ordinal = true
        let agreement = try AttributeAgreement.fit(.stacked(samples: columns[1], appraisers: columns[2], response: columns[3]),
                                                    standard: columns[4], options: analysisOptions)
        XCTAssertEqual(agreement.levels, [.text("Pass"), .text("Fail")])
        XCTAssertEqual(agreement.appraisers.count, 3)
        XCTAssertEqual(agreement.samples, 4)
        XCTAssertEqual(agreement.trials, 2)
        XCTAssertEqual(agreement.allAgainstStandard?.agreement.matched, 4)
    }

}
