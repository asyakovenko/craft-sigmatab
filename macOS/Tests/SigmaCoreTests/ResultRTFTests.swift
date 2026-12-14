import AppKit
import XCTest
@testable import SigmaCore

final class ResultRTFTests: XCTestCase {
    func testHeadedWideTableRepeatsRealHeadersAndRetainsRows() throws {
        let headers = (0..<10).map { "Header\($0)" }
        let rows = (0..<80).map { row in (0..<10).map { "Value\(row)_\($0)" } }
        let data = try ResultRTF.encode([.headedTable(headers: headers, rows: rows)])
        if let path = ProcessInfo.processInfo.environment["SIGMATAB_RTF_HEADED_SAMPLE"] {
            try data.write(to: URL(fileURLWithPath: path), options: .atomic)
        }
        let rtf = try XCTUnwrap(String(data: data, encoding: .ascii))
        XCTAssertEqual(rtf.components(separatedBy: "\\trhdr").count - 1, 2)
        XCTAssertEqual(rtf.components(separatedBy: "Header0\\cell").count - 1, 2)
        for header in headers.dropFirst() {
            XCTAssertEqual(rtf.components(separatedBy: header + "\\cell").count - 1, 1, header)
        }
        for row in rows {
            for (column, value) in row.enumerated() {
                XCTAssertEqual(rtf.components(separatedBy: value + "\\cell").count - 1, column == 0 ? 2 : 1, value)
            }
        }
        XCTAssertThrowsError(try ResultRTF.encode([.headedTable(headers: ["A", "B"], rows: [["x"]])]))
    }

    func testHeadedTableHandlesHeaderOnlyAndCountsRepeatedHeadersInBudget() throws {
        let data = try ResultRTF.encode([.headedTable(headers: ["Название"], rows: [])])
        let plain = try NSAttributedString(data: data, options: [.documentType: NSAttributedString.DocumentType.rtf], documentAttributes: nil).string
        XCTAssertTrue(plain.contains("Название"))
        let longHeader = String(repeating: "я", count: 1_000_000)
        XCTAssertThrowsError(try ResultRTF.encode([.headedTable(headers: [longHeader] + Array(repeating: "", count: 29), rows: [])])) {
            XCTAssertTrue($0.localizedDescription.contains("Результат слишком велик"))
        }
    }

    private let png = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAABQAAAAUCAYAAACNiR0NAAAAAXNSR0IArs4c6QAAADhlWElmTU0AKgAAAAgAAYdpAAQAAAABAAAAGgAAAAAAAqACAAQAAAABAAAAFKADAAQAAAABAAAAFAAAAACRFdLHAAAALElEQVQ4EWP8z8AARNQDTNQzCmLSqIGUh+hoGI6GIRkhMJpsyAg0NC0jMAwBHAQCJp9eQMQAAAAASUVORK5CYII=")!

    func testTextTableAndImageSurviveRTFEncoding() throws {
        let data = try ResultRTF.encode([
            .text("До {графика} \\ путь 😀\nВторая строка"),
            .table([["Имя", "Значение"], ["Проба", "12,5"], ["", "Конец"]]),
            .image(png), .text("После графика")
        ])
        if let path = ProcessInfo.processInfo.environment["SIGMATAB_RTF_SAMPLE"] {
            try data.write(to: URL(fileURLWithPath: path), options: .atomic)
        }
        let text = try NSAttributedString(data: data, options: [.documentType: NSAttributedString.DocumentType.rtf], documentAttributes: nil).string
        for expected in ["До {графика} \\ путь 😀", "Вторая строка", "Имя", "Значение", "Проба", "12,5", "Конец", "После графика"] {
            XCTAssertTrue(text.contains(expected), "Missing \(expected)")
        }
        let rtf = try XCTUnwrap(String(data: data, encoding: .ascii))
        XCTAssertTrue(rtf.contains("\\trowd"))
        XCTAssertTrue(rtf.contains("\\pngblip"))
        XCTAssertTrue(rtf.contains(png.map { String(format: "%02x", $0) }.joined()))
        XCTAssertLessThan(try XCTUnwrap(rtf.range(of: "\\pngblip")?.lowerBound),
                          try XCTUnwrap(rtf.range(of: "\\u1055?\\u1086?\\u1089?\\u1083?\\u1077?")?.lowerBound))
    }

    func testRejectsInvalidImagesAndMalformedTables() throws {
        XCTAssertThrowsError(try ResultRTF.encode([.image(Data([0x89, 0x50, 0x4e, 0x47]))]))
        XCTAssertThrowsError(try ResultRTF.encode([.table([["one", "two"], ["one"]])]))
    }

    func testRejectsOversizedDocumentBeforeDecodingImages() {
        let image = ResultRTF.Block.image(Data(repeating: 0, count: 9 * 1024 * 1024))
        XCTAssertThrowsError(try ResultRTF.encode([image, image])) {
            XCTAssertTrue($0.localizedDescription.contains("Результат слишком велик"))
        }
    }

    func testRejectsTooManyDecodedImagePixels() throws {
        let bitmap = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 1000, pixelsHigh: 1000,
                                                   bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                                                   isPlanar: false, colorSpaceName: .deviceRGB,
                                                   bytesPerRow: 4000, bitsPerPixel: 32))
        let pixels = try XCTUnwrap(bitmap.bitmapData)
        pixels.initialize(repeating: 0, count: 4_000_000)
        let data = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
        XCTAssertThrowsError(try ResultRTF.encode(Array(repeating: .image(data), count: 33))) {
            XCTAssertTrue($0.localizedDescription.contains("Общий размер графиков слишком велик"))
        }
    }

    func testWideTableKeepsEveryColumnAcrossReadableBands() throws {
        let rows = (0..<3).map { row in (0..<18).map { column in "R\(row)C\(column)" } }
        let data = try ResultRTF.encode([.table(rows)])
        if let path = ProcessInfo.processInfo.environment["SIGMATAB_RTF_WIDE_SAMPLE"] {
            try data.write(to: URL(fileURLWithPath: path), options: .atomic)
        }
        let rtf = try XCTUnwrap(String(data: data, encoding: .ascii))
        XCTAssertEqual(rtf.components(separatedBy: "\\trowd").count - 1, 12)
        XCTAssertEqual(rtf.components(separatedBy: "\\page").count - 1, 2)
        let plain = try NSAttributedString(data: data, options: [.documentType: NSAttributedString.DocumentType.rtf], documentAttributes: nil).string
        for marker in ["Часть 1 из 3", "Часть 2 из 3", "Часть 3 из 3", "Строка 1", "Строка 2", "Строка 3"] {
            XCTAssertTrue(plain.contains(marker), marker)
        }
        for row in 0..<3 {
            for column in 0..<18 {
                let count = rtf.components(separatedBy: "R\(row)C\(column)\\cell").count - 1
                XCTAssertEqual(count, column == 0 ? 3 : 1, "row \(row), column \(column)")
            }
        }
    }

    func testTableBandBoundariesPreserveEmptyAndRepeatedFirstValues() throws {
        for width in [1, 8, 9, 15, 16] {
            let rows = (0..<2).map { row in (0..<width).map { column in column == 0 ? "" : "W\(width)R\(row)C\(column)" } }
            let rtf = try XCTUnwrap(String(data: ResultRTF.encode([.table(rows)]), encoding: .ascii))
            let expectedParts = width <= 8 ? 1 : (width - 2) / 7 + 1
            XCTAssertEqual(rtf.components(separatedBy: "\\page").count - 1, expectedParts - 1)
            for row in 0..<2 {
                for column in 1..<width {
                    XCTAssertEqual(rtf.components(separatedBy: "W\(width)R\(row)C\(column)\\cell").count - 1, 1)
                }
            }
        }
    }

    func testBudgetIncludesRepeatedFirstColumnInWideTable() {
        let label = String(repeating: "я", count: 2_000_000)
        let row = [label] + Array(repeating: "", count: 15)
        XCTAssertThrowsError(try ResultRTF.encode([.table([row])])) {
            XCTAssertTrue($0.localizedDescription.contains("Результат слишком велик"))
        }
    }

    func testLongWideTableRetainsValuesAndMultilineCell() throws {
        var rows = (0..<75).map { row in (0..<10).map { column in String(format: "r%03dc%02d", row, column) } }
        rows[0][1] = (0..<100).map { String(format: "long%03d", $0) }.joined(separator: "\n")
        let data = try ResultRTF.encode([.table(rows)])
        if let path = ProcessInfo.processInfo.environment["SIGMATAB_RTF_LONG_SAMPLE"] {
            try data.write(to: URL(fileURLWithPath: path), options: .atomic)
        }
        let rtf = try XCTUnwrap(String(data: data, encoding: .ascii))
        XCTAssertEqual(rtf.components(separatedBy: "\\trhdr").count - 1, 2)
        let plain = try NSAttributedString(data: data, options: [.documentType: NSAttributedString.DocumentType.rtf], documentAttributes: nil).string
        for row in rows {
            for value in row {
                for line in value.split(separator: "\n") { XCTAssertTrue(plain.contains(line), String(line)) }
            }
        }
    }
}
