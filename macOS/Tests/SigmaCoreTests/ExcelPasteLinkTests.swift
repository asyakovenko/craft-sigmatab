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
