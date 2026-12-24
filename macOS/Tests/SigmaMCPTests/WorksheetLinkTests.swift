import AppKit
import SigmaCore
import SwiftUI
import XCTest
@testable import CraftSigmaTab

@MainActor
final class WorksheetLinkTests: XCTestCase {
    func testRemovingRunningLinkWhileProjectIsBusyPreservesLinkAndLiveState() async throws {
        _ = NSApplication.shared
        let workspace = Workspace()
        workspace.openDemo()
        let sheetID = try XCTUnwrap(workspace.activeSheetID)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".csv")
        defer {
            workspace.loading = false
            workspace.stopWorksheetLinks()
            try? FileManager.default.removeItem(at: url)
        }
        try Data("21\n22\n".utf8).write(to: url, options: .atomic)
        let link = WorksheetDataLink(source: url, range: "C1", anchor: 3, mode: .append)
        let address = WorksheetLinkAddress(sheetID: sheetID, linkID: link.id)
        try workspace.storeWorksheetLink(link, sheetID: sheetID)
        try await wait { workspace.worksheetLinkStates[address]?.message == "Актуальна" }
        let updated = try XCTUnwrap(workspace.activeSheet)
        let state = try XCTUnwrap(workspace.worksheetLinkStates[address])
        workspace.loading = true
        workspace.removeWorksheetLink(link.id, sheetID: sheetID)
        XCTAssertEqual(workspace.activeSheet, updated)
        XCTAssertEqual(workspace.worksheetLinkStates[address]?.activation, state.activation)
        XCTAssertNotNil(workspace.worksheetLinkTask)
        workspace.loading = false
        workspace.removeWorksheetLink(link.id, sheetID: sheetID)
        XCTAssertTrue(workspace.activeSheet?.externalLinks.isEmpty == true)
        XCTAssertEqual(workspace.activeSheet?.columns, updated.columns)
        XCTAssertNil(workspace.worksheetLinkStates[address])
        XCTAssertNil(workspace.worksheetLinkTask)
    }

    private func capturedExcelItem() throws -> NSPasteboardItem {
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
        return item
    }

    func testDeniedExternalSourceReportsReadFailureAndCanBeRetried() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".csv")
        try Data("1,Alpha\n2,Beta\n".utf8).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: file.path)
        try XCTSkipIf(FileManager.default.isReadableFile(atPath: file.path), "Process can read mode 000")
        XCTAssertThrowsError(try ExternalDataSource.read(file, options: .init())) { error in
            XCTAssertEqual(error.localizedDescription, "Нет разрешения на чтение файла «\(file.lastPathComponent)».")
        }
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
        let source = try ExternalDataSource.read(file, options: .init())
        let sheet = try XCTUnwrap(source.sheets.first)
        let result = try source.columns(sheetID: sheet.id, item: "R1C1:R2C2")
        XCTAssertEqual(result.map(\.values), [[.number(1), .number(2)], [.text("Alpha"), .text("Beta")]])
    }

    func testExcelLinkRefreshUsesOnlyCapturedRangeAndPreservesNeighbours() throws {
        let item = try capturedExcelItem()
        let source = try ExcelPasteLink(link: XCTUnwrap(item.data(forType: .init("com.microsoft.Link"))),
                                        source: XCTUnwrap(item.data(forType: .init("com.microsoft.Link-Source"))),
                                        descriptor: XCTUnwrap(item.data(forType: .init("com.microsoft.Link-Source-Descriptor"))))
        XCTAssertEqual(source.worksheet, "Замеры ! 1")
        XCTAssertEqual(source.range, "R2C1:R3C2")
        var link = WorksheetDataLink(source: source.file, sourceSheet: source.worksheet, range: source.range, anchor: 2)
        func read() throws -> WorksheetLinkRead {
            try WorksheetLinkRead(link, stamp: WorksheetLinkStamp(link.source), options: .init())
        }
        let captured = try read()
        XCTAssertEqual(captured.columns.map(\.values), [[.number(501), .number(502)], [.text("north"), .text("south")]])

        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".xlsx")
        defer { try? FileManager.default.removeItem(at: url) }
        link.source = url
        var sourceSheet = Worksheet(id: 0, name: source.worksheet, rowCount: 2, columns: captured.columns)
        func save() throws {
            try ExcelWorksheetWriting.encode([sourceSheet], includesHeaders: true).write(to: url, options: .atomic)
        }
        try save()
        let initial = try read()
        XCTAssertEqual(initial.digest, captured.digest)
        sourceSheet.columns[0].name = "Changed outside range"
        try save()
        XCTAssertEqual(try read().digest, initial.digest)
        sourceSheet.columns[0].values[1] = .number(503)
        try save()
        let changed = try read()
        XCTAssertNotEqual(changed.digest, initial.digest)

        let data = Data("Left,A,B,Right\n1,2,3,4\n5,6,7,8".utf8)
        let original = try XCTUnwrap(DelimitedWorkbook.read(data, name: "Target").sheets.first)
        var target = original
        try ExternalDataTransfer.apply(changed.columns, anchor: link.anchor, mode: link.mode, to: &target)
        XCTAssertEqual(target.columns.first, original.columns.first)
        XCTAssertEqual(target.columns.last, original.columns.last)
        XCTAssertEqual(target.columns.dropFirst().dropLast().map(\.values),
                       [[.number(501), .number(503)], [.text("north"), .text("south")]])

        sourceSheet.name = "Other"
        try save()
        XCTAssertThrowsError(try read())
        sourceSheet.name = source.worksheet
        try save()
        XCTAssertEqual(try read().digest, changed.digest)
    }

    func testPasteLinkUsesSelectedColumnWhenTheWorksheetIsNotFirstResponder() async throws {
        let item = try capturedExcelItem()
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
        table.selectCell(row: 2, column: 2)
        await workspace.pasteWorksheetLink(from: pasteboard)
        XCTAssertNil(workspace.error)
        XCTAssertEqual(workspace.activeSheet?.externalLinks, [link])
        XCTAssertEqual(workspace.worksheetLinkStates.count, 1)
        XCTAssertTrue(workspace.canUndo)
        workspace.undo()
        XCTAssertEqual(workspace.activeSheet, sheet)
    }

    func testRepeatPasteKeepsPausedLinkAndSeparateDestination() throws {
        _ = NSApplication.shared
        let workspace = Workspace()
        workspace.openDemo()
        let sheet = try XCTUnwrap(workspace.activeSheet)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".xlsx")
        defer {
            workspace.stopWorksheetLinks()
            try? FileManager.default.removeItem(at: url)
        }
        try ExcelWorksheetWriting.encode([sheet], includesHeaders: false).write(to: url)
        let paused = WorksheetDataLink(source: url, range: "r1c1:r1c1", anchor: 3, priority: 2, enabled: false)
        try workspace.storeWorksheetLink(paused, sheetID: sheet.id)
        for anchor in [3, 4] {
            let link = WorksheetDataLink(source: url, range: "R1C1", anchor: anchor)
            let loaded = try WorksheetLinkRead(link, stamp: WorksheetLinkStamp(url), options: .init())
            try workspace.finishPasteLink(link, loaded: loaded, destination: XCTUnwrap(workspace.activeSheet))
        }
        let updated = try XCTUnwrap(workspace.activeSheet)
        XCTAssertEqual(updated.externalLinks.map(\.anchor), [3, 4])
        let first = try XCTUnwrap(updated.externalLinks.first)
        XCTAssertEqual(first.id, paused.id)
        XCTAssertEqual(first.priority, 2)
        XCTAssertFalse(first.enabled)
        XCTAssertNotNil(first.lastDigest)
        XCTAssertEqual(workspace.worksheetLinkStates.keys.map(\.linkID), [updated.externalLinks[1].id])
        for column in updated.columns[2...3] {
            XCTAssertEqual(column.values.first, sheet.columns[0].values.first)
        }
    }

    func testExternalTransferRejectsAChangedDestinationBeforeReplacingCells() throws {
        _ = NSApplication.shared
        let workspace = Workspace()
        workspace.openDemo()
        let original = try XCTUnwrap(workspace.activeSheet)
        let projectID = workspace.projectID
        var edited = original
        try edited.editCell(row: 0, columnID: "C1", text: "777")
        try workspace.project?.workbook.replaceSheet(edited)
        let input = [original.columns[0]]
        for mode in [ExternalDataTransfer.Mode.replace, .append] {
            XCTAssertThrowsError(try workspace.transferExternalData(input, anchor: 1, mode: mode,
                                                                      destination: original, projectID: projectID))
            XCTAssertEqual(workspace.activeSheet, edited)
        }
        try workspace.transferExternalData(input, anchor: 1, mode: .replace,
                                           destination: edited, projectID: projectID)
        XCTAssertEqual(workspace.activeSheet?.columns[0].values, original.columns[0].values)
        workspace.undo()
        XCTAssertEqual(workspace.activeSheet, edited)
    }

    func testLiveLinkPausesOnlyForConflictingReplacement() throws {
        _ = NSApplication.shared
        let workspace = Workspace()
        workspace.openDemo()
        defer { workspace.stopWorksheetLinks() }
        let before = try XCTUnwrap(workspace.activeSheet)
        let source = FileManager.default.temporaryDirectory.appendingPathComponent("source.xlsx")
        let link = WorksheetDataLink(source: source, range: "C1:C2")
        let address = WorksheetLinkAddress(sheetID: before.id, linkID: link.id)
        workspace.worksheetLinkStates[address] = WorksheetLinkState(source: source)
        var edited = before
        try edited.insertRows(count: 1, at: before.rowCount)
        try edited.editCell(row: before.rowCount, columnID: "C2", text: "new")
        XCTAssertFalse(workspace.pauseConflictingReplacement(link, width: 1, before: before, after: edited))
        var append = link
        append.mode = .append
        XCTAssertFalse(workspace.pauseConflictingReplacement(append, width: 2, before: before, after: edited))
        XCTAssertNotNil(workspace.worksheetLinkStates[address])
        XCTAssertNil(workspace.error)
        XCTAssertTrue(workspace.pauseConflictingReplacement(link, width: 2, before: before, after: edited))
        XCTAssertNil(workspace.worksheetLinkStates[address])
        XCTAssertTrue(workspace.error?.contains("source.xlsx") == true)
    }

    func testLinkDetectsInPlaceRewriteWithRestoredModificationTime() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".csv")
        defer { try? FileManager.default.removeItem(at: url) }
        let fixed = Date(timeIntervalSince1970: 1_700_000_000)
        try Data("11\n12\n".utf8).write(to: url)
        try FileManager.default.setAttributes([.modificationDate: fixed], ofItemAtPath: url.path)
        let link = WorksheetDataLink(source: url, range: "C1")
        let original = try WorksheetLinkStamp(url)
        let first = try WorksheetLinkRead(link, stamp: original, options: .init())
        XCTAssertEqual(first.columns.first?.numbers, [11, 12])
        XCTAssertEqual(try WorksheetLinkStamp(url), original)

        let handle = try FileHandle(forWritingTo: url)
        try handle.write(contentsOf: Data("21\n22\n".utf8))
        try handle.close()
        try FileManager.default.setAttributes([.modificationDate: fixed], ofItemAtPath: url.path)
        let updated = try WorksheetLinkStamp(url)
        XCTAssertEqual(updated.fileNumber, original.fileNumber)
        XCTAssertEqual(updated.size, original.size)
        XCTAssertEqual(updated.modified, original.modified)
        XCTAssertNotEqual(updated, original)
        XCTAssertThrowsError(try WorksheetLinkRead(link, stamp: original, options: .init()))
        let second = try WorksheetLinkRead(link, stamp: updated, options: .init())
        XCTAssertEqual(second.columns.first?.numbers, [21, 22])
        XCTAssertNotEqual(second.digest, first.digest)
    }

    func testLinkRejectsFileReplacedDuringReadAndAcceptsStableRetry() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".xlsx")
        defer { try? FileManager.default.removeItem(at: url) }
        let first = try DelimitedWorkbook.read(Data("X\n11\n12".utf8), name: "Data")
        let second = try DelimitedWorkbook.read(Data("X\n21\n22".utf8), name: "Data")
        try ExcelWorksheetWriting.encode(first.sheets, includesHeaders: false).write(to: url, options: .atomic)
        let link = WorksheetDataLink(source: url, range: "R1C1:R2C1")
        let original = try WorksheetLinkStamp(url)
        try ExcelWorksheetWriting.encode(second.sheets, includesHeaders: false).write(to: url, options: .atomic)
        let replacement = try WorksheetLinkStamp(url)
        XCTAssertNotEqual(original, replacement)
        XCTAssertThrowsError(try WorksheetLinkRead(link, stamp: original, options: .init()))
        let retry = try WorksheetLinkRead(link, stamp: replacement, options: .init())
        XCTAssertEqual(retry.columns.first?.numbers, [21, 22])
    }

    func testPasteLinkPreservesEditsMadeWhileReadingSource() throws {
        _ = NSApplication.shared
        let workspace = Workspace()
        workspace.openDemo()
        let before = try XCTUnwrap(workspace.activeSheet)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".xlsx")
        defer {
            workspace.stopWorksheetLinks()
            try? FileManager.default.removeItem(at: url)
        }
        try ExcelWorksheetWriting.encode([before], includesHeaders: false).write(to: url)
        let link = WorksheetDataLink(source: url, range: "R1C1:R2C1")
        let loaded = try WorksheetLinkRead(link, stamp: WorksheetLinkStamp(url), options: .init())
        // Seed the intervening edit outside the retry's undo group.
        var edited = before
        try edited.editCell(row: 0, columnID: "C1", text: "777")
        try workspace.project?.workbook.replaceSheet(edited)
        XCTAssertEqual(edited.columns[0].values.first, .number(777))
        XCTAssertThrowsError(try workspace.finishPasteLink(link, loaded: loaded, destination: before)) {
            XCTAssertTrue($0.localizedDescription.contains("изменился"))
        }
        XCTAssertEqual(workspace.activeSheet, edited)
        XCTAssertTrue(workspace.worksheetLinkStates.isEmpty)
        try workspace.finishPasteLink(link, loaded: loaded, destination: edited)
        XCTAssertEqual(workspace.activeSheet?.columns[0].values.first, before.columns[0].values.first)
        XCTAssertEqual(workspace.activeSheet?.externalLinks.first?.id, link.id)
        workspace.undo()
        XCTAssertEqual(workspace.activeSheet, edited)
    }

    func testUndoAndRedoOfLinkCreationRequireExplicitRestart() throws {
        _ = NSApplication.shared
        let workspace = Workspace()
        workspace.openDemo()
        defer { workspace.stopWorksheetLinks() }
        let sheetID = try XCTUnwrap(workspace.activeSheetID)
        let source = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".xlsx")
        let link = WorksheetDataLink(source: source, range: "C1", mode: .append)
        let address = WorksheetLinkAddress(sheetID: sheetID, linkID: link.id)
        try workspace.storeWorksheetLink(link, sheetID: sheetID)
        XCTAssertNotNil(workspace.worksheetLinkStates[address])

        workspace.undo()
        XCTAssertNil(workspace.worksheetLinkStates[address])
        workspace.redo()
        XCTAssertEqual(workspace.activeSheet?.externalLinks.first, link)
        XCTAssertNil(workspace.worksheetLinkStates[address])
        try workspace.setWorksheetLinkActive(true, id: link.id, sheetID: sheetID)
        XCTAssertNotNil(workspace.worksheetLinkStates[address])
    }

    func testUndoAndRedoOfLiveLinkRefreshRequireExplicitRestart() async throws {
        _ = NSApplication.shared
        let workspace = Workspace()
        workspace.openDemo()
        let sheetID = try XCTUnwrap(workspace.activeSheetID)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".xlsx")
        defer {
            workspace.stopWorksheetLinks()
            try? FileManager.default.removeItem(at: url)
        }
        func save(_ values: [Double]) throws {
            let column = Column(id: "C1", name: "Value", kind: .numeric, values: values.map(Cell.number))
            let sheet = Worksheet(id: 1, name: "Source", rowCount: values.count, columns: [column])
            try ExcelWorksheetWriting.encode([sheet], includesHeaders: true).write(to: url, options: .atomic)
        }
        try save([11, 12])
        let link = WorksheetDataLink(source: url, range: "R2C1:R3C1", anchor: 3, mode: .replace)
        try workspace.storeWorksheetLink(link, sheetID: sheetID)
        let address = WorksheetLinkAddress(sheetID: sheetID, linkID: link.id)
        func values() -> [Double] {
            workspace.activeSheet?.columns.first(where: { $0.id == "C3" })?.values.compactMap(\.number) ?? []
        }
        try await wait {
            values() == [11, 12] && workspace.worksheetLinkStates[address]?.message == "Актуальна"
        }
        let first = try XCTUnwrap(workspace.activeSheet)
        try save([21, 22])
        try await wait {
            values() == [21, 22] && workspace.worksheetLinkStates[address]?.message == "Актуальна"
        }
        let refreshed = try XCTUnwrap(workspace.activeSheet)
        XCTAssertNotEqual(refreshed, first)

        workspace.undo()
        XCTAssertEqual(workspace.activeSheet, first)
        XCTAssertNil(workspace.worksheetLinkStates[address])
        XCTAssertTrue(workspace.activeSheet?.externalLinks.first?.enabled == true)

        workspace.redo()
        XCTAssertEqual(workspace.activeSheet, refreshed)
        XCTAssertNil(workspace.worksheetLinkStates[address])
        XCTAssertTrue(workspace.activeSheet?.externalLinks.first?.enabled == true)

        try save([31, 32])
        try workspace.setWorksheetLinkActive(true, id: link.id, sheetID: sheetID)
        try await wait {
            values() == [31, 32] && workspace.worksheetLinkStates[address]?.message == "Актуальна"
        }
    }

    func testSwitchExcelAppendSourceUndoRedoAndRestartWithoutDuplicates() async throws {
        _ = NSApplication.shared
        let workspace = Workspace()
        workspace.openDemo()
        let sheet = try XCTUnwrap(workspace.activeSheet)
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer {
            workspace.stopWorksheetLinks()
            try? FileManager.default.removeItem(at: directory)
        }
        func save(_ name: String, _ values: [Double]) throws -> URL {
            let url = directory.appendingPathComponent(name + ".xlsx")
            let column = Column(id: "C1", name: "Value", kind: .numeric, values: values.map(Cell.number))
            let source = Worksheet(id: 1, name: name, rowCount: values.count, columns: [column])
            try ExcelWorksheetWriting.encode([source], includesHeaders: true).write(to: url, options: .atomic)
            return url
        }
        let first = try save("First", [11, 12])
        let second = try save("Second", [21, 22])
        var link = WorksheetDataLink(source: first, range: "R2C1:R3C1", anchor: 3, mode: .append)
        let address = WorksheetLinkAddress(sheetID: sheet.id, linkID: link.id)
        let initial = try WorksheetLinkRead(link, stamp: WorksheetLinkStamp(first), options: .init())
        try workspace.finishPasteLink(link, loaded: initial, destination: sheet)
        try await wait { workspace.worksheetLinkStates[address]?.observed != nil }
        let original = try XCTUnwrap(workspace.activeSheet)
        XCTAssertEqual(original.columns.last?.sampleNumbers, [11, 12])

        link.source = second
        try workspace.storeWorksheetLink(link, sheetID: sheet.id)
        let changed = try XCTUnwrap(workspace.activeSheet)
        XCTAssertEqual(changed.externalLinks, [link])
        try await wait { workspace.worksheetLinkStates[address]?.observed != nil }
        let appended = try XCTUnwrap(workspace.activeSheet)
        XCTAssertEqual(appended.columns.last?.sampleNumbers, [11, 12, 21, 22])
        XCTAssertNotNil(appended.externalLinks.first?.lastDigest)

        workspace.undo()
        XCTAssertEqual(workspace.activeSheet, changed)
        workspace.undo()
        XCTAssertEqual(workspace.activeSheet, original)
        workspace.redo()
        XCTAssertEqual(workspace.activeSheet, changed)
        workspace.redo()
        XCTAssertEqual(workspace.activeSheet, appended)
        XCTAssertNil(workspace.worksheetLinkStates[address])

        try FileManager.default.removeItem(at: first)
        try workspace.setWorksheetLinkActive(true, id: link.id, sheetID: sheet.id)
        try await wait { workspace.worksheetLinkStates[address]?.observed != nil }
        XCTAssertEqual(workspace.activeSheet, appended)
        XCTAssertEqual(workspace.worksheetLinkStates[address]?.source, second)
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

        let digest = try XCTUnwrap(workspace.activeSheet?.externalLinks.first?.lastDigest)
        var edited = link
        edited.range = " c1:c1 "
        try workspace.storeWorksheetLink(edited, sheetID: sheetID)
        XCTAssertEqual(workspace.activeSheet?.externalLinks.first?.lastDigest, digest)
        try await wait { workspace.worksheetLinkStates.values.first?.observed != nil }
        XCTAssertEqual(values(), [21, 22])
        try workspace.storeWorksheetLink(link, sheetID: sheetID)
        XCTAssertEqual(workspace.activeSheet?.externalLinks.first?.lastDigest, digest)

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

    func testLiveLinkRetriesApplyFailureWhenDestinationChanges() async throws {
        _ = NSApplication.shared
        let workspace = Workspace()
        workspace.openDemo()
        let sheetID = try XCTUnwrap(workspace.activeSheetID)
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appendingPathComponent("source.csv")
        defer {
            workspace.stopWorksheetLinks()
            try? FileManager.default.removeItem(at: directory)
        }
        try Data("31\n32\n".utf8).write(to: url, options: .atomic)
        let originalColumns = try XCTUnwrap(workspace.activeSheet).columns
        let link = WorksheetDataLink(source: url, range: "C1", anchor: 2, mode: .append)
        try workspace.storeWorksheetLink(link, sheetID: sheetID)
        let address = WorksheetLinkAddress(sheetID: sheetID, linkID: link.id)
        try await wait {
            let message = workspace.worksheetLinkStates[address]?.message
            return message != nil && message != "Ожидает обновления"
        }
        XCTAssertNotEqual(workspace.worksheetLinkStates[address]?.message, "Актуальна")
        XCTAssertNil(workspace.worksheetLinkStates[address]?.observed)
        XCTAssertEqual(workspace.activeSheet?.columns, originalColumns)

        workspace.editSheet(sheetID, action: "Очистить столбец") { sheet in
            try sheet.clearCells(rows: IndexSet(integersIn: 0..<sheet.rowCount), columns: ["C2"])
        }
        try await wait { workspace.worksheetLinkStates[address]?.message == "Актуальна" }
        let updated = try XCTUnwrap(workspace.activeSheet?.columns.first { $0.id == "C2" })
        XCTAssertEqual(updated.dataRowCount, 2)
        XCTAssertEqual(Array(updated.values.prefix(2)), [.number(31), .number(32)])
        XCTAssertTrue(updated.values.dropFirst(2).allSatisfy { $0 == .missing })
    }

    func testLiveLinkClearsMissingFileErrorWhenSameFileReturns() async throws {
        _ = NSApplication.shared
        let workspace = Workspace()
        workspace.openDemo()
        let sheetID = try XCTUnwrap(workspace.activeSheetID)
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appendingPathComponent("source.csv")
        let moved = directory.appendingPathComponent("source.csv.moved")
        defer {
            workspace.stopWorksheetLinks()
            try? FileManager.default.removeItem(at: directory)
        }
        try Data("21\n22\n".utf8).write(to: url, options: .atomic)
        let link = WorksheetDataLink(source: url, range: "C1", anchor: 3, mode: .append)
        try workspace.storeWorksheetLink(link, sheetID: sheetID)
        let address = WorksheetLinkAddress(sheetID: sheetID, linkID: link.id)
        try await wait { workspace.worksheetLinkStates[address]?.message == "Актуальна" }

        try FileManager.default.moveItem(at: url, to: moved)
        try await wait { workspace.worksheetLinkStates[address]?.message != "Актуальна" }
        try FileManager.default.moveItem(at: moved, to: url)
        try await wait { workspace.worksheetLinkStates[address]?.message == "Актуальна" }
        XCTAssertEqual(workspace.activeSheet?.columns.last?.values.compactMap(\.number), [21, 22])
    }

    func testRejectsSourceSymlinkToOpenProject() async throws {
        _ = NSApplication.shared
        let source = Workspace()
        source.openDemo()
        let sheetID = try XCTUnwrap(source.activeSheetID)
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let file = directory.appendingPathComponent("project.sigmatab")
        let alias = directory.appendingPathComponent("alias.sigmatab")
        defer {
            source.stopWorksheetLinks()
            try? FileManager.default.removeItem(at: directory)
        }
        let saved = try XCTUnwrap(source.project)
        try saved.encode().write(to: file, options: .atomic)
        try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: file)

        let workspace = Workspace()
        defer { workspace.stopWorksheetLinks() }
        workspace.open(file)
        try await wait { workspace.project != nil && !workspace.loading }

        XCTAssertThrowsError(try workspace.storeWorksheetLink(
            WorksheetDataLink(source: alias, range: "C1"), sheetID: sheetID))
        XCTAssertTrue(workspace.project?.workbook.sheets.first(where: { $0.id == sheetID })?.externalLinks.isEmpty ?? true)
        XCTAssertTrue(workspace.worksheetLinkStates.isEmpty)
    }

    private func wait(_ predicate: () -> Bool) async throws {
        for _ in 0..<100 {
            if predicate() { return }
            try await Task.sleep(for: .milliseconds(40))
        }
        XCTFail("Внешняя связь не обновила диапазон.")
    }
}
