import AppKit
import SigmaCore
import XCTest
@testable import CraftSigmaTab

@MainActor
final class WorksheetLinkTests: XCTestCase {
    func testLiveLinkAppendsChangedRangeAndPersistsItsLastTransfer() async throws {
        _ = NSApplication.shared
        let workspace = Workspace()
        workspace.openDemo()
        let sheetID = try XCTUnwrap(workspace.activeSheetID)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".csv")
        defer {
            workspace.stopWorksheetLinks()
            try? FileManager.default.removeItem(at: url)
        }

        try Data("21\n22\n".utf8).write(to: url, options: .atomic)
        let link = WorksheetDataLink(source: url, range: "C1", anchor: 3, mode: .append)
        try workspace.storeWorksheetLink(link, sheetID: sheetID)

        func values() -> [Double]? {
            workspace.activeSheet?.columns.first(where: { $0.id == "C3" })?.values.compactMap(\.number)
        }
        try await wait { values() == [21, 22] }

        try Data("31\n32\n".utf8).write(to: url, options: .atomic)
        try await wait { values() == [21, 22, 31, 32] }

        // An atomic rewrite of identical input is a new file version, but no new range values.
        try Data("31\n32\n".utf8).write(to: url, options: .atomic)
        try await Task.sleep(for: .milliseconds(850))
        XCTAssertEqual(values(), [21, 22, 31, 32])

        let enabledProject = try XCTUnwrap(workspace.project)
        try workspace.setWorksheetLinkActive(false, id: link.id, sheetID: sheetID)
        try Data("99\n".utf8).write(to: url, options: .atomic)
        try await Task.sleep(for: .milliseconds(850))
        XCTAssertEqual(values(), [21, 22, 31, 32])

        let project = try XCTUnwrap(workspace.project)
        let saved = try SigmaProject.decode(project.encode())
        let stored = try XCTUnwrap(saved.workbook.sheets.first?.externalLinks.first)
        XCTAssertEqual(stored.source, url)
        XCTAssertEqual(stored.range, "C1")
        XCTAssertFalse(stored.enabled)
        XCTAssertNotNil(stored.lastDigest)

        let file = url.deletingPathExtension().appendingPathExtension("sigmatab")
        defer { try? FileManager.default.removeItem(at: file) }
        try enabledProject.encode().write(to: file, options: .atomic)
        let reopened = Workspace()
        defer { reopened.stopWorksheetLinks() }
        reopened.open(file)
        try await wait { reopened.project != nil && !reopened.loading }
        XCTAssertTrue(reopened.worksheetLinkStates.isEmpty)
        XCTAssertEqual(reopened.activeSheet?.columns.last?.values.compactMap(\.number), [21, 22, 31, 32])

        try reopened.setWorksheetLinkActive(true, id: link.id, sheetID: sheetID)
        try await wait {
            reopened.activeSheet?.columns.last?.values.compactMap(\.number) == [21, 22, 31, 32, 99]
        }
    }

    private func wait(_ predicate: () -> Bool) async throws {
        for _ in 0..<100 {
            if predicate() { return }
            try await Task.sleep(for: .milliseconds(40))
        }
        XCTFail("Внешняя связь не обновила диапазон.")
    }
}
