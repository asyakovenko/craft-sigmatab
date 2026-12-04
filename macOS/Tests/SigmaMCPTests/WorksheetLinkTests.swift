import AppKit
import SigmaCore
import SwiftUI
import XCTest
@testable import CraftSigmaTab

@MainActor
final class WorksheetLinkTests: XCTestCase {
    func testPasteLinkUsesSelectedColumnWhenTheWorksheetIsNotFirstResponder() async throws {
        guard let fixture = ProcessInfo.processInfo.environment["SIGMATAB_EXCEL_CLIPBOARD_FIXTURE"] else {
            throw XCTSkip("Set SIGMATAB_EXCEL_CLIPBOARD_FIXTURE to the captured Excel clipboard directory.")
        }
        let directory = URL(fileURLWithPath: fixture, isDirectory: true)
        struct CapturedType: Decodable {
            let sample: String
            let type: String
        }
        let formats = try JSONDecoder().decode([CapturedType].self, from: Data(contentsOf:
            directory.appendingPathComponent("excel-clipboard.types.json")))
        let item = NSPasteboardItem()
        for format in formats where ["com.microsoft.Link", "com.microsoft.Link-Source",
                                     "com.microsoft.Link-Source-Descriptor"].contains(format.type) {
            item.setData(try Data(contentsOf: directory.appendingPathComponent(format.sample)),
                         forType: .init(format.type))
        }
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        XCTAssertTrue(pasteboard.writeObjects([item]))

        _ = NSApplication.shared
        let workspace = Workspace()
        workspace.openDemo()
        let sheet = try XCTUnwrap(workspace.activeSheet)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 640, height: 500),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer {
            workspace.stopWorksheetLinks()
            window.close()
        }
        let view = NSHostingView(rootView: WorksheetEditor(workspace: workspace, sheet: sheet, unhandled: []))
        window.contentView = view
        view.layoutSubtreeIfNeeded()

        let table = try XCTUnwrap(workspace.worksheetLinkTable)
        table.selectCell(row: 2, column: 2)
        XCTAssertTrue(window.makeFirstResponder(view))
        XCTAssertFalse(window.firstResponder === table)
        await workspace.pasteWorksheetLink(from: pasteboard)

        XCTAssertNil(workspace.error)
        let updated = try XCTUnwrap(workspace.activeSheet)
        XCTAssertEqual(updated.columns[0], sheet.columns[0])
        XCTAssertEqual(Array(updated.columns[1].values.prefix(3)), [.number(501), .number(502), .missing])
        XCTAssertEqual(Array(updated.columns[2].values.prefix(3)), [.text("north"), .text("south"), .missing])
        let link = try XCTUnwrap(updated.externalLinks.first)
        XCTAssertEqual(link.anchor, 2)
        XCTAssertEqual(link.sourceSheet, "Замеры ! 1")
        XCTAssertEqual(link.range, "R2C1:R3C2")
        XCTAssertNotNil(link.lastDigest)
        XCTAssertTrue(workspace.canUndo)
        workspace.undo()
        XCTAssertEqual(workspace.activeSheet, sheet)
    }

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
