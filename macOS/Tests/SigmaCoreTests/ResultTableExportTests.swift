import AppKit
import XCTest
@testable import SigmaCore

final class ResultTableExportTests: XCTestCase {
    func testVisibleTableRetainsTitleHeadersValuesAndMissingCells() throws {
        let table = MinitabProjectTable(section: "Сводка", title: "Измерения <A>",
                                        headers: ["Образец", "Значение"],
                                        rows: [[.text("А&B"), .number(12.5)], [.text("Нет данных"), .missing]])
        let blocks = try ResultTableExport.blocks(for: table)
        let html = try ResultHTML.encode(blocks)
        let rtf = try ResultRTF.encode(blocks)
        for (data, type) in [(html, NSAttributedString.DocumentType.html), (rtf, .rtf)] {
            let text = try NSAttributedString(data: data, options: [.documentType: type], documentAttributes: nil).string
            for value in ["Сводка", "Измерения <A>", "Образец", "Значение", "А&B", Cell.number(12.5).text, "Нет данных", "—"] {
                XCTAssertTrue(text.contains(value), "Missing \(value) in \(type)")
            }
        }
    }

    func testDescribeResultTableExportsToBothFormats() throws {
        let workbook = try DelimitedWorkbook.read(Data("Измерение\n10\n12\n14\n".utf8), name: "Пример")
        let result = try SessionCommands.execute("DESCRIBE C1.", workbook: workbook, sheetID: workbook.sheets[0].id)
        XCTAssertNil(result.issue)
        let table = try XCTUnwrap(result.reports.first?.minitabTables?.first)
        let blocks = try ResultTableExport.blocks(for: table)
        for (data, type) in [(try ResultHTML.encode(blocks), NSAttributedString.DocumentType.html),
                             (try ResultRTF.encode(blocks), .rtf)] {
            let text = try NSAttributedString(data: data, options: [.documentType: type], documentAttributes: nil).string
            for value in table.headers where !value.isEmpty { XCTAssertTrue(text.contains(value), value) }
            for row in table.rows { for cell in row { XCTAssertTrue(text.contains(cell.text), cell.text) } }
        }
    }

    func testRejectsMalformedSourceTable() {
        let table = MinitabProjectTable(section: nil, title: nil, headers: ["A", "B"], rows: [[.text("x")]])
        XCTAssertThrowsError(try ResultTableExport.blocks(for: table))
    }
}
