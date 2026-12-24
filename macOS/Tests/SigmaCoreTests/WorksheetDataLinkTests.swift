import Foundation
import XCTest
import SigmaCore

final class WorksheetDataLinkTests: XCTestCase {
    private let fileURL = URL(fileURLWithPath: "/nonexistent/worksheet.xlsx")

    func testDefaults() {
        let link = WorksheetDataLink(source: fileURL)

        XCTAssertEqual(link.anchor, 1)
        XCTAssertEqual(link.priority, 16)
        XCTAssertTrue(link.hasValidDestination)
    }

    func testAnchorsAndPrioritiesAtAndOutsideBounds() {
        let cases: [(anchor: Int, priority: Int, expected: Bool)] = [
            (1, 16, true), (2048, 16, true),
            (0, 16, false), (2049, 16, false),
            (1, 1, true), (1, 32, true),
            (1, 0, false), (1, 33, false),
        ]

        for item in cases {
            let link = WorksheetDataLink(source: fileURL, anchor: item.anchor, priority: item.priority)
            XCTAssertEqual(
                link.hasValidDestination,
                item.expected,
                "anchor \(item.anchor), priority \(item.priority)"
            )
        }
    }

    func testActiveExcelLinkMustFitSourceAndDestination() {
        var link = WorksheetDataLink(source: fileURL, anchor: 2048)
        for range in ["", " c16384 ", "R1048576C1", "C1:C1"] {
            link.range = range
            XCTAssertTrue(link.hasValidDestination, range)
        }
        for range in ["R1048577C1", "C16385", "C1:C2", "R1C1:C2"] {
            link.range = range
            XCTAssertFalse(link.hasValidDestination, range)
        }
        link.enabled = false
        XCTAssertTrue(link.hasValidDestination)
        link.enabled = true
        link.anchor = 2047
        link.range = "C1:C2"
        XCTAssertTrue(link.hasValidDestination)
    }

    func testNonFileURLWithValidNumbersIsRejected() throws {
        let remoteURL = try XCTUnwrap(URL(string: "https://example.com/worksheet.xlsx"))
        let link = WorksheetDataLink(source: remoteURL, anchor: 1, priority: 32)

        XCTAssertFalse(link.hasValidDestination)
    }

    func testNonlocalFileURLWithHostIsRejected() throws {
        let remote = try XCTUnwrap(URL(string: "file://example.invalid/worksheet.xlsx"))
        XCTAssertFalse(WorksheetDataLink(source: remote, anchor: 1, priority: 32).hasValidDestination)
        let local = try XCTUnwrap(URL(string: "file://localhost/nonexistent/worksheet.xlsx"))
        XCTAssertTrue(WorksheetDataLink(source: local, anchor: 1, priority: 32).hasValidDestination)
    }
}
