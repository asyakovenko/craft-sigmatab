import AppKit
import SigmaCore
import XCTest
@testable import CraftSigmaTab

@MainActor
final class DateClipboardTests: XCTestCase {
    private final class Rows: NSObject, NSTableViewDataSource {
        func numberOfRows(in tableView: NSTableView) -> Int { 1 }
    }

    func testCutOnlyDeletesAfterLosslessTransferAndRejectsPartialTypeMetadata() throws {
        _ = NSApplication.shared
        let table = WorksheetTableView()
        let rows = Rows()
        table.dataSource = rows
        for id in ["row", "C1", "C2"] { table.addTableColumn(NSTableColumn(identifier: .init(id))) }
        table.reloadData()
        table.selectCell(row: 0, column: 2)
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        board.setString("original", forType: .string)
        var changes: [SheetTable.BlockEdit] = []
        table.applyEdit = { changes.append($0) }
        table.canChange = { _ in true }
        table.selectionText = { _, _ in ("01.01.2025", ["dateSerial"], nil) }
        XCTAssertFalse(table.cutSelection(to: board))
        table.selectionText = { _, _ in (String(repeating: "a", count: WorkbookReading.maxFile + 1), ["text"], nil) }
        XCTAssertFalse(table.cutSelection(to: board))
        table.selectionText = { _, _ in ("value", ["text"], nil) }
        table.canChange = { _ in false }
        XCTAssertFalse(table.cutSelection(to: board))
        XCTAssertEqual(board.string(forType: .string), "original")
        XCTAssertTrue(changes.isEmpty)
        table.canChange = { _ in true }
        XCTAssertTrue(table.cutSelection(to: board))
        XCTAssertEqual(board.string(forType: .tabularText), "value")
        XCTAssertEqual(board.string(forType: .string), "value")
        XCTAssertEqual(changes.count, 1)
        guard case let .delete(selected, ids, _) = try XCTUnwrap(changes.first) else { return XCTFail("Expected cut") }
        XCTAssertEqual(selected, [0])
        XCTAssertEqual(ids, ["C2"])
        board.clearContents()
        board.setString("1\t2", forType: .string)
        XCTAssertTrue(board.setPropertyList(["numeric", "unknown", "text"], forType: .init("com.craft.sigmatab.column-kinds")))
        table.paste(from: board)
        guard case let .paste(text, _, _, kinds, _) = try XCTUnwrap(changes.last) else { return XCTFail("Expected paste") }
        XCTAssertEqual(text, "1\t2")
        XCTAssertNil(kinds)
    }

    func testCutMovesOnlySelectedColumnAndPreservesItsStoredMissingRow() throws {
        _ = NSApplication.shared
        let untouched = Column(id: "C1", name: "A", kind: .numeric, values: [.number(1), .number(2), .number(3)])
        let target = Column(id: "C2", name: "B", kind: .text, values: [.text("first"), .text("second"), .missing],
                            storedRowCount: 3)
        var sheet = Worksheet(id: 0, name: "Cut", rowCount: 3, columns: [untouched, target])
        let table = WorksheetTableView()
        let rows = Rows()
        table.dataSource = rows
        for id in ["row", "C1", "C2"] { table.addTableColumn(NSTableColumn(identifier: .init(id))) }
        table.reloadData()
        table.selectCell(row: 0, column: 2)
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        table.canChange = { _ in true }
        table.selectionText = { selected, ids in
            guard let row = selected.first, let column = sheet.columns.first(where: { $0.id == ids.first }) else { return nil }
            return (column.values[row].text, [column.kind.rawValue], nil)
        }
        table.applyEdit = { edit in
            guard case let .delete(selected, ids, _) = edit else { return XCTFail("Expected cut") }
            XCTAssertEqual(board.string(forType: .string), "first")
            do { try sheet.deleteRows(selected, in: ids) } catch { XCTFail(String(describing: error)) }
        }
        XCTAssertTrue(table.cutSelection(to: board))
        XCTAssertEqual(sheet.rowCount, 3)
        XCTAssertEqual(sheet.columns[0], untouched)
        XCTAssertEqual(sheet.columns[1].values, [.text("second"), .missing, .missing])
        XCTAssertEqual(sheet.columns[1].storedRowCount, 2)
    }

    func testCopyDistinguishesStoredMissingValuesFromUnusedRows() throws {
        let source = Worksheet(id: 0, name: "Source", rowCount: 3, columns: [
            Column(id: "C1", name: "Number", kind: .numeric, values: [.number(1), .missing, .missing], storedRowCount: 2),
            Column(id: "C2", name: "Date", kind: .dateSerial, values: [.number(45_659), .missing, .missing], storedRowCount: 2, dateDisplay: .date),
            Column(id: "C3", name: "Text", kind: .text, values: [.text("a"), .missing, .missing], storedRowCount: 2),
        ])
        let input = SheetTable(sheet: source, revealColumnID: nil, onBlockEdit: { _ in },
                               onEdit: { _, _, _ in }, onRename: { _ in }, onResize: { _, _ in },
                               onSelection: { _ in }, onValueOrder: { _ in }, onDescription: { _ in },
                               onSheetDescription: {}, onClearConditionalFormatting: { _ in },
                               onManageConditionalFormatting: { _ in })
        let coordinator = input.makeCoordinator()
        let ids = ["C1", "C2", "C3"]
        let (text, _, payload) = try XCTUnwrap(coordinator.selectionText(IndexSet(integersIn: 1..<3), ids: ids))
        XCTAssertEqual(text, "*\t*\t\"\"\n\"\"\t\"\"\t\"\"")
        var target = Worksheet(id: 1, name: "Target", rowCount: 2, columns: [
            Column(id: "C1", name: "Number", kind: .numeric, values: [.missing, .missing]),
            Column(id: "C2", name: "Date", kind: .numeric, values: [.missing, .missing]),
            Column(id: "C3", name: "Text", kind: .text, values: [.missing, .missing]),
        ])
        try target.pasteCells(text, rows: IndexSet(integer: 0), columns: ["C1"],
                              sourceKinds: [.numeric, .dateSerial, .text], dateClipboardData: payload)
        XCTAssertEqual(target.columns.map(\.dataRowCount), [1, 1, 0])
        let project = SigmaProject(workbook: Workbook(name: "Target", sheets: [target]))
        let restored = try SigmaProject.decode(project.encode())
        XCTAssertEqual(restored.workbook.sheets[0].columns.map(\.dataRowCount), [1, 1, 0])
        for (data, isProject) in [(try MinitabWorksheetWriting.encode(target), false),
                                  (try MinitabProjectWriting.encode(project), true)] {
            let workbook = try WorkbookReading.readMinitab(data, isProject: isProject)
            XCTAssertEqual(workbook.sheets[0].columns.prefix(3).map(\.dataRowCount), [1, 1, 0])
        }
        var textTarget = Worksheet(id: 2, name: "Text", rowCount: 2, columns: [
            Column(id: "C1", name: "Text", kind: .text, values: [.text("old"), .missing]),
        ])
        try textTarget.pasteCells("*", rows: IndexSet(integer: 0), columns: ["C1"], sourceKinds: [.numeric])
        XCTAssertEqual(textTarget.columns[0].values[0], .missing)
        try textTarget.pasteCells("*", rows: IndexSet(integer: 0), columns: ["C1"], sourceKinds: [.text])
        XCTAssertEqual(textTarget.columns[0].values[0], .text("*"))
    }

    func testCopyPasteUsesPrivateDatePayloadAndSupportsUndo() throws {
        _ = NSApplication.shared
        let value = 45_659.123_456_789_123
        let sourceColumn = Column(id: "C1", name: "Date", kind: .dateSerial, values: [.number(value)], dateDisplay: .dateTime)
        let source = Worksheet(id: 0, name: "Source", rowCount: 1, columns: [sourceColumn])
        let input = SheetTable(sheet: source, revealColumnID: nil, onBlockEdit: { _ in },
                               onEdit: { _, _, _ in }, onRename: { _ in }, onResize: { _, _ in },
                               onSelection: { _ in }, onValueOrder: { _ in }, onDescription: { _ in },
                               onSheetDescription: {}, onClearConditionalFormatting: { _ in },
                               onManageConditionalFormatting: { _ in })
        let coordinator = input.makeCoordinator()
        let table = WorksheetTableView()
        let rows = Rows()
        table.dataSource = rows
        table.addTableColumn(NSTableColumn(identifier: .init("row")))
        table.addTableColumn(NSTableColumn(identifier: .init("C1")))
        table.reloadData()
        table.canChange = { _ in true }
        table.selectionText = { rows, columns in coordinator.selectionText(rows, ids: columns) }
        table.selectCell(row: 0, column: 1)
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        XCTAssertTrue(table.copySelection(to: pasteboard))
        XCTAssertEqual(pasteboard.string(forType: .string), sourceColumn.editingText(for: .number(value)))
        var copied: SheetTable.BlockEdit?
        table.applyEdit = { copied = $0 }
        table.paste(from: pasteboard)
        guard case let .paste(text, selectedRows, columns, kinds, dates) = try XCTUnwrap(copied) else {
            return XCTFail("Expected paste edit")
        }
        XCTAssertNotNil(dates)
        let targetColumn = Column(id: "C1", name: "Target", kind: .numeric, values: [.missing])
        let target = Worksheet(id: 0, name: "Target", rowCount: 1, columns: [targetColumn])
        let workspace = Workspace()
        workspace.openDemo()
        workspace.project = SigmaProject(workbook: Workbook(name: "Target", sheets: [target]))
        workspace.activeSheetID = target.id
        workspace.editSheet(target.id, action: "Вставка") {
            try $0.pasteCells(text, rows: selectedRows, columns: columns, sourceKinds: kinds, dateClipboardData: dates)
        }
        XCTAssertNil(workspace.error)
        XCTAssertEqual(workspace.activeSheet?.columns[0].values[0], .number(value))
        XCTAssertEqual(workspace.activeSheet?.columns[0].dateDisplay, .dateTime)
        workspace.undo()
        XCTAssertEqual(workspace.activeSheet?.columns[0].values[0], .missing)
        XCTAssertEqual(workspace.activeSheet?.columns[0].kind, .numeric)
        workspace.redo()
        XCTAssertEqual(workspace.activeSheet?.columns[0].values[0], .number(value))
        XCTAssertEqual(workspace.activeSheet?.columns[0].dateDisplay, .dateTime)
    }
}
