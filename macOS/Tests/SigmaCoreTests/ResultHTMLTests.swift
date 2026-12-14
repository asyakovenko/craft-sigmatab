import AppKit
import XCTest
@testable import SigmaCore

final class ResultHTMLTests: XCTestCase {
    func testWideTablesKeepValuesAcrossReadableBands() throws {
        let headers = (0..<10).map { "Header\($0)" }
        let rows = (0..<2).map { row in (0..<10).map { "Value\(row)_\($0)" } }
        let data = try ResultHTML.encode([.headedTable(headers: headers, rows: rows)])
        let html = try XCTUnwrap(String(data: data, encoding: .utf8))
        XCTAssertEqual(html.components(separatedBy: "<table>").count - 1, 3)
        XCTAssertEqual(html.components(separatedBy: ">Header0</th>").count - 1, 3)
        for header in headers.dropFirst() {
            XCTAssertEqual(html.components(separatedBy: ">" + header + "</th>").count - 1, 1, header)
        }
        for row in rows {
            for (column, value) in row.enumerated() {
                XCTAssertEqual(html.components(separatedBy: ">" + value + "</td>").count - 1, column == 0 ? 3 : 1, value)
            }
        }
        XCTAssertTrue(html.contains("Строка 1"))
        XCTAssertTrue(html.contains("Часть 3 из 3"))
    }

    func testBandBoundariesPreserveUnheadedRows() throws {
        for width in [1, 4, 5, 7, 8] {
            let rows = (0..<2).map { row in (0..<width).map { "W\(width)R\(row)C\($0)" } }
            let html = try XCTUnwrap(String(data: ResultHTML.encode([.table(rows)]), encoding: .utf8))
            let bands = width <= 4 ? 1 : (width - 2) / 3 + 1
            XCTAssertEqual(html.components(separatedBy: "<table>").count - 1, bands)
            for row in rows {
                for (column, value) in row.enumerated() {
                    XCTAssertEqual(html.components(separatedBy: ">" + value + "</td>").count - 1,
                                   column == 0 ? bands : 1, value)
                }
            }
        }
    }

    func testHeadedTableUsesSemanticHeadersAndEscapesThem() throws {
        let data = try ResultHTML.encode([.headedTable(headers: ["Имя <X>", "Значение"], rows: [["a", "12"]])])
        let html = try XCTUnwrap(String(data: data, encoding: .utf8))
        XCTAssertTrue(html.contains("<th scope=\"col\" style=\"white-space:pre-wrap\">Имя &lt;X&gt;</th>"))
        XCTAssertTrue(html.contains("<td style=\"white-space:pre-wrap\">12</td>"))
        XCTAssertThrowsError(try ResultHTML.encode([.headedTable(headers: [], rows: [])]))
        XCTAssertThrowsError(try ResultHTML.encode([.headedTable(headers: ["A"], rows: [["x", "y"]])]))
    }

    func testEscapedLengthCountsUTF8AndRejectsOverflow() throws {
        XCTAssertEqual(try ResultHTML.escapedUTF8Length("я<&\"'😀", limit: 26), 26)
        XCTAssertThrowsError(try ResultHTML.escapedUTF8Length("я<&\"'😀", limit: 25))
        XCTAssertEqual(try ResultHTML.escapedUTF8Length("", limit: 0), 0)
    }

    func testTextAndTableAreEscapedAndKeepTheirOrder() throws {
        let html = try ResultHTML.encode([
            .text("До <графика> & текста\nстрока"),
            .table([["Имя", "Значение"], ["<script>", "12 & 5"]]),
            .text("После")
        ])
        let text = try XCTUnwrap(String(data: html, encoding: .utf8))
        XCTAssertTrue(text.contains("До &lt;графика&gt; &amp; текста"))
        XCTAssertTrue(text.contains("&lt;script&gt;"))
        XCTAssertFalse(text.contains("<script>"))
        XCTAssertLessThan(try XCTUnwrap(text.range(of: "<table")?.lowerBound),
                          try XCTUnwrap(text.range(of: "После")?.lowerBound))
        let imported = try NSAttributedString(data: html, options: [.documentType: NSAttributedString.DocumentType.html],
                                              documentAttributes: nil).string
        for value in ["До <графика> & текста", "строка", "Имя", "Значение", "<script>", "12 & 5", "После"] {
            XCTAssertTrue(imported.contains(value), value)
        }
    }

    func testMalformedTableAndImageAreRejected() {
        XCTAssertThrowsError(try ResultHTML.encode([.table([["a"], ["b", "c"]])]))
        XCTAssertThrowsError(try ResultHTML.encode([.image(Data([0x89, 0x50, 0x4e, 0x47]))]))
    }

    func testPNGIsEmbeddedAndOutputIsBounded() throws {
        let png = try XCTUnwrap(Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAABQAAAAUCAYAAACNiR0NAAAAAXNSR0IArs4c6QAAADhlWElmTU0AKgAAAAgAAYdpAAQAAAABAAAAGgAAAAAAAqACAAQAAAABAAAAFKADAAQAAAABAAAAFAAAAACRFdLHAAAALElEQVQ4EWP8z8AARNQDTNQzCmLSqIGUh+hoGI6GIRkhMJpsyAg0NC0jMAwBHAQCJp9eQMQAAAAASUVORK5CYII="))
        let html = try XCTUnwrap(String(data: ResultHTML.encode([.image(png)]), encoding: .utf8))
        XCTAssertTrue(html.contains("data:image/png;base64," + png.base64EncodedString()))
        XCTAssertThrowsError(try ResultHTML.encode([.text(String(repeating: "x", count: 32 * 1024 * 1024))]))
    }
}
