import Foundation
import XCTest
@testable import SigmaCore

final class ExcelPasteLinkTests: XCTestCase {
    func testReadsUnicodeSourceAndRangeFromExcelPasteboardData() throws {
        let path = "/tmp/Замеры 01.xlsx"
        let sheet = "Калибровка ! 2"
        let range = "R2C1:R3C2"
        let link = Data("Excel\0/tmp/[Measurements.xlsx]Sheet\0\(range)\0\0".utf8)
        let descriptor = objectDescriptor("\(sheet)!\(range)")
        let source = moniker(path)
        let decoded = try ExcelPasteLink(link: link, source: source, descriptor: descriptor)
        XCTAssertEqual(decoded.file, URL(fileURLWithPath: path))
        XCTAssertEqual(decoded.worksheet, sheet)
        XCTAssertEqual(decoded.range, range)

        XCTAssertThrowsError(try ExcelPasteLink(link: link, source: source.dropLast(1), descriptor: descriptor))
        XCTAssertThrowsError(try ExcelPasteLink(link: link, source: source, descriptor: objectDescriptor("Sheet!R1C1")))
        XCTAssertThrowsError(try ExcelPasteLink(link: link, source: moniker("https://example.invalid/Book.xlsx"), descriptor: descriptor))
    }

    func testRejectsMalformedNativePathBeforeValidPath() throws {
        let link = Data("Excel\0/tmp/[Book.xlsx]Sheet\0R1C1\0\0".utf8)
        var source = moniker("/tmp/Book.xlsx")
        // Turn the Windows record into a second native path with an unpaired surrogate.
        let record = try XCTUnwrap(source.range(of: Data([3, 0, 92, 0, 116, 0])))
        source.replaceSubrange(record.lowerBound..<(record.lowerBound + 4), with: [7, 0, 0, 216])
        XCTAssertThrowsError(try ExcelPasteLink(link: link, source: source,
                                                descriptor: objectDescriptor("Sheet!R1C1")))
    }

    func testPasteLinkChecksExcelGridBeforeReadingSource() throws {
        func decode(_ range: String) throws -> ExcelPasteLink {
            let link = Data("Excel\0/tmp/[Book.xlsx]Sheet\0\(range)\0\0".utf8)
            return try ExcelPasteLink(link: link, source: moniker("/tmp/Book.xlsx"),
                                      descriptor: objectDescriptor("Sheet!\(range)"))
        }

        for range in ["R1048576C16384", "C16384", "R1048575C16383:R1048576C16384"] {
            XCTAssertEqual(try decode(range).range, range)
        }
        for range in ["R1048577C1", "C16385", "R1C1:R1048577C2", "C1:C16385"] {
            XCTAssertThrowsError(try decode(range), range)
        }
    }

    func testRejectsInvalidRangeShapes() throws {
        let source = moniker("/tmp/Замеры 01.xlsx")
        for range in ["C999999999999999999999999", "R2C1:C2", "C1:R2C2", "R3C1:R2C1", "R1C3:R1C2"] {
            let link = Data("Excel\0/tmp/[Measurements.xlsx]Sheet\0\(range)\0\0".utf8)
            XCTAssertThrowsError(try ExcelPasteLink(link: link, source: source,
                                                    descriptor: objectDescriptor("Sheet!\(range)")), range)
        }
    }

    func testRejectsSymlinkWhoseTargetIsNotXLSX() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let target = directory.appendingPathComponent("book.sigmatab")
        try Data("not a workbook".utf8).write(to: target)
        let alias = directory.appendingPathComponent("alias.xlsx")
        try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: target)
        let range = "R1C1"
        let link = Data("Excel\0/tmp/[Book.xlsx]Sheet\0\(range)\0\0".utf8)
        XCTAssertThrowsError(try ExcelPasteLink(link: link, source: moniker(alias.path),
                                                descriptor: objectDescriptor("Sheet!\(range)")))
    }

    private func objectDescriptor(_ name: String) -> Data {
        let encoded = Data((name + "\0").utf16.flatMap { [UInt8(truncatingIfNeeded: $0), UInt8($0 >> 8)] })
        return le(52 + encoded.count) + Data(repeating: 0, count: 44) + le(52) + encoded
    }

    private func moniker(_ path: String) -> Data {
        let header = Data([9,3,0,0,0,0,0,0,192,0,0,0,0,0,0,70,2,0,0,0,
                           3,3,0,0,0,0,0,0,192,0,0,0,0,0,0,70,0,0])
        let ansi = Data("\\tmp\\Measurements.xlsx\0".utf8)
        func record(_ string: String, key: UInt8) -> Data {
            let bytes = Data(string.utf16.flatMap { [UInt8(truncatingIfNeeded: $0), UInt8($0 >> 8)] })
            return le(bytes.count) + Data([key, 0]) + bytes
        }
        let unicode = record(path.replacingOccurrences(of: "/", with: "\\"), key: 3) + record(path, key: 7)
        return header + le(ansi.count) + ansi + Data([255,255,173,222]) +
               Data(repeating: 0, count: 20) + le(unicode.count) + unicode
    }

    private func le(_ value: Int) -> Data {
        let word = UInt32(value)
        return Data([0, 8, 16, 24].map { UInt8(truncatingIfNeeded: word >> $0) })
    }
}
