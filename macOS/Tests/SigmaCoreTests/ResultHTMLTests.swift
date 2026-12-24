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

    func testHTMLAndRTFPreserveWhitespaceAndUnicodeInParagraphAndCell() throws {
        let value = "  А  Б\tВ\r\nГ\rД\n\nЕ 👩‍💻 𝄞 ± σ {α} \\ <&>  "
        let blocks: [ResultRTF.Block] = [.text(value), .headedTable(headers: ["Группа"], rows: [[value]])]
        let documents: [(NSAttributedString.DocumentType, Data)] = [
            (.html, try ResultHTML.encode(blocks)), (.rtf, try ResultRTF.encode(blocks))
        ]
        for (type, data) in documents {
            let text = try NSAttributedString(data: data, options: [.documentType: type], documentAttributes: nil).string
            let lines = text.trimmingCharacters(in: .newlines).split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).map(String.init)
            let expected = ["  А  Б\tВ", "Г", "Д", "", "Е 👩‍💻 𝄞 ± σ {α} \\ <&>  "]
            XCTAssertEqual(lines, expected + ["Группа"] + expected, type.rawValue)
        }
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

    func testWideGraphFitsPrintedHTMLWithoutResamplingPNG() throws {
        let bitmap = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 720, pixelsHigh: 360,
            bitsPerSample: 8, samplesPerPixel: 3, hasAlpha: false, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        memset(try XCTUnwrap(bitmap.bitmapData), 255, bitmap.bytesPerRow * bitmap.pixelsHigh)
        let png = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
        let html = String(decoding: try ResultHTML.encode([.image(png)]), as: UTF8.self)
        XCTAssertTrue(html.contains("width=\"624\""))
        XCTAssertTrue(html.contains("max-width:100%"))
        XCTAssertTrue(html.contains("aspect-ratio:720/360"))
        XCTAssertTrue(html.contains(png.base64EncodedString()))
    }

    func testPNGIsEmbeddedAndOutputIsBounded() throws {
        let png = try XCTUnwrap(Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAABQAAAAUCAYAAACNiR0NAAAAAXNSR0IArs4c6QAAADhlWElmTU0AKgAAAAgAAYdpAAQAAAABAAAAGgAAAAAAAqACAAQAAAABAAAAFKADAAQAAAABAAAAFAAAAACRFdLHAAAALElEQVQ4EWP8z8AARNQDTNQzCmLSqIGUh+hoGI6GIRkhMJpsyAg0NC0jMAwBHAQCJp9eQMQAAAAASUVORK5CYII="))
        let html = try XCTUnwrap(String(data: ResultHTML.encode([.image(png)]), encoding: .utf8))
        XCTAssertTrue(html.contains("data:image/png;base64," + png.base64EncodedString()))
        XCTAssertTrue(html.contains("width=\"20\""))
        XCTAssertThrowsError(try ResultHTML.encode([.text(String(repeating: "x", count: 32 * 1024 * 1024))]))
    }
}
