import AppKit
import SigmaCore
import XCTest
@testable import CraftSigmaTab

@MainActor
final class DateClipboardTests: XCTestCase {
    private final class Rows: NSObject, NSTableViewDataSource {
        func numberOfRows(in tableView: NSTableView) -> Int { 1 }
    }

    func testPaneSwitchRestoresCellOnlyInSameProject() async throws {
        _ = NSApplication.shared
        let workspace = Workspace()
        workspace.openDemo()
        let sheet = try XCTUnwrap(workspace.activeSheet)
        let rows = Rows()
        defer { withExtendedLifetime(rows) {} }
        func mount() -> WorksheetTableView {
            let table = WorksheetTableView()
            table.dataSource = rows
            for id in ["row", "C1", "C2"] { table.addTableColumn(NSTableColumn(identifier: .init(id))) }
            table.reloadData()
            workspace.registerWorksheetLinkTable(table, projectID: workspace.projectID, sheetID: sheet.id)
            return table
        }
        func waitForRestoration() async {
            await withCheckedContinuation { continuation in
                DispatchQueue.main.async { continuation.resume() }
            }
        }
        let first = mount()
        first.selectCell(row: 0, column: 2)
        workspace.changePaneMode(.outputOnly)
        workspace.changePaneMode(.dataOnly)
        let temporary = mount()
        let second = mount()
        await waitForRestoration()
        XCTAssertTrue(temporary.selectedRowIndexes.isEmpty)
        XCTAssertEqual(second.selectedRowIndexes, IndexSet(integer: 0))
        XCTAssertEqual(second.selectedColumnIDs, ["C2"])
        second.resetColumnSelection()
        second.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
        workspace.changePaneMode(.dataAndOutput)
        let third = mount()
        await waitForRestoration()
        XCTAssertEqual(third.selectedRowIndexes, IndexSet(integer: 0))
        XCTAssertTrue(third.selectedColumnIDs.isEmpty)
        workspace.changePaneMode(.outputOnly)
        workspace.openDemo()
        let other = mount()
        await waitForRestoration()
        XCTAssertTrue(other.selectedRowIndexes.isEmpty)
    }

    func testEnterMovesAfterEditAndSkipsHiddenColumns() throws {
        var book = Workbook(name: "Entry", sheets: [])
        _ = try book.addSheet(name: "Down")
        _ = try book.addSheet(name: "Across", enterAcross: true)
        try book.sheets[1].addColumn(name: "Hidden", kind: .numeric)
        try book.sheets[1].addColumn(name: "Next", kind: .numeric)
        book.sheets[1].columns[1].isHidden = true
        var events: [String] = []
        func input(_ sheet: Worksheet) -> SheetTable {
            SheetTable(sheet: sheet, revealColumnID: nil, onBlockEdit: { _ in },
                               onEnter: { events.append("\($0.columnID):\($0.row)") },
                               onEdit: { _, _, value in events.append(value) }, onRename: { _ in }, onResize: { _, _ in },
                               onSelection: { _ in }, onValueOrder: { _ in }, onDescription: { _ in },
                               onSheetDescription: {}, onClearConditionalFormatting: { _ in },
                               onManageConditionalFormatting: { _ in })
        }
        let coordinator = input(book.sheets[0]).makeCoordinator()
        func end(_ movement: NSTextMovement, _ row: Int, _ column: String, _ text: String = "") {
            let field = SheetTable.CellField(displayValue: "", editValue: "", row: row, columnID: column)
            field.stringValue = text
            coordinator.controlTextDidEndEditing(Notification(name: NSControl.textDidEndEditingNotification, object: field,
                                                               userInfo: [NSText.movementUserInfoKey: movement.rawValue]))
        }
        end(.return, 0, "C1", "42")
        end(.return, book.sheets[0].rowCount - 1, "C1")
        coordinator.input = input(book.sheets[1])
        end(.return, 1, "C1")
        end(.return, 1, "C3")
        end(.cancel, 1, "C1", "ignored")
        end(.tab, 1, "C1", "7")
        XCTAssertEqual(events, ["42", "C1:1", "C1:\(book.sheets[0].rowCount - 1)", "C3:1", "C3:1", "7"])
    }

    func testCommandASelectsAllColumnsWithRussianInput() throws {
        _ = NSApplication.shared
        let table = WorksheetTableView()
        let rows = Rows()
        table.dataSource = rows
        for id in ["row", "C1", "C2"] { table.addTableColumn(NSTableColumn(identifier: .init(id))) }
        let window = NSWindow(contentRect: .zero, styleMask: .titled, backing: .buffered, defer: false)
        window.contentView = table
        table.reloadData()
        table.selectCell(row: 0, column: 2)
        XCTAssertTrue(window.makeFirstResponder(table))
        XCTAssertTrue(window.firstResponder === table)
        let event = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command,
            timestamp: 0, windowNumber: window.windowNumber, context: nil, characters: "a",
            charactersIgnoringModifiers: "ф", isARepeat: false, keyCode: 0))
        XCTAssertTrue(table.performKeyEquivalent(with: event))
        XCTAssertEqual(table.selectedColumnIDs, ["C1", "C2"])
    }

    func testClipboardPreservesLeadingByteOrderMarkInText() throws {
        _ = NSApplication.shared
        let value = "\u{FEFF}Код"
        let column = Column(id: "C1", name: "Label", kind: .text, values: [.text(value)])
        let source = Worksheet(id: 0, name: "Source", rowCount: 1, columns: [column])
        let input = SheetTable(sheet: source, revealColumnID: nil, onBlockEdit: { _ in },
                               onEdit: { _, _, _ in }, onRename: { _ in }, onResize: { _, _ in },
                               onSelection: { _ in }, onValueOrder: { _ in }, onDescription: { _ in },
                               onSheetDescription: {}, onClearConditionalFormatting: { _ in },
                               onManageConditionalFormatting: { _ in })
        let coordinator = input.makeCoordinator()
        let table = WorksheetTableView()
        table.dataSource = coordinator
        for id in ["row", "C1"] { table.addTableColumn(NSTableColumn(identifier: .init(id))) }
        table.reloadData()
        table.selectCell(row: 0, column: 1)
        table.selectionText = { coordinator.selectionText($0, ids: $1) }
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        XCTAssertTrue(table.copySelection(to: board))
        for type in [NSPasteboard.PasteboardType.tabularText, .string] {
            let text = try XCTUnwrap(board.string(forType: type))
            XCTAssertEqual(text, "\"\(value)\"")
            var target = source
            try target.pasteCells(text, rows: IndexSet(integer: 0), columns: ["C1"], sourceKinds: [.text])
            XCTAssertEqual(target.columns[0].values, [.text(value)])
        }
    }

    private func makeClipboardTable(_ source: Worksheet) -> WorksheetTableView {
        let input = SheetTable(sheet: source, revealColumnID: nil, onBlockEdit: { _ in },
                               onEdit: { _, _, _ in }, onRename: { _ in }, onResize: { _, _ in },
                               onSelection: { _ in }, onValueOrder: { _ in }, onDescription: { _ in },
                               onSheetDescription: {}, onClearConditionalFormatting: { _ in },
                               onManageConditionalFormatting: { _ in })
        let coordinator = input.makeCoordinator()
        let table = WorksheetTableView()
        table.allowsMultipleSelection = true
        table.dataSource = coordinator
        table.addTableColumn(NSTableColumn(identifier: .init("row")))
        for column in source.columns {
            let item = NSTableColumn(identifier: .init(column.id))
            item.isHidden = column.isHidden
            table.addTableColumn(item)
        }
        table.reloadData()
        table.selectionText = { coordinator.selectionText($0, ids: $1) }
        return table
    }

    func testCutThenUndoKeepsClipboardForAnotherColumn() throws {
        _ = NSApplication.shared
        let csv = """
        A,B,C,D,E,F,G
        7,70,7,70,7,70,
        8,80,8,80,8,80,
        ,,7,70,,,
        ,,8,80,,,
        """
        let book = try DelimitedWorkbook.read(Data(csv.utf8), name: "D24")
        let sheet = try XCTUnwrap(book.sheets.first)
        let workspace = Workspace()
        workspace.openDemo()
        workspace.project = SigmaProject(workbook: book)
        workspace.activeSheetID = sheet.id
        let table = makeClipboardTable(sheet)
        table.canChange = { _ in true }
        table.applyEdit = { edit in
            switch edit {
            case let .delete(rows, ids, action):
                workspace.editSheet(sheet.id, action: action) { try $0.deleteRows(rows, in: ids) }
            case let .paste(value, rows, ids, kinds, dates):
                workspace.editSheet(sheet.id, action: "Вставка") {
                    try $0.pasteCells(value, rows: rows, columns: ids, sourceKinds: kinds, dateClipboardData: dates)
                }
            default: XCTFail("Unexpected edit")
            }
        }
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        table.selectCell(row: 0, column: 3)
        table.selectRowIndexes(IndexSet(0..<3), byExtendingSelection: false)
        XCTAssertTrue(table.cutSelection(to: board))
        XCTAssertNil(workspace.error)
        let cut = try XCTUnwrap(workspace.activeSheet)
        XCTAssertEqual(cut.columns[2].numbers, [8, nil, nil, nil])
        XCTAssertEqual(cut.columns[3], sheet.columns[3])
        workspace.undo()
        XCTAssertEqual(workspace.activeSheet, sheet)
        table.selectCell(row: 0, column: 7)
        table.paste(from: board)
        XCTAssertNil(workspace.error)
        let pasted = try XCTUnwrap(workspace.activeSheet)
        XCTAssertEqual(pasted.columns.prefix(6), sheet.columns.prefix(6))
        XCTAssertEqual(pasted.columns[6].numbers, [7, 8, 7, nil])
        workspace.undo()
        XCTAssertEqual(workspace.activeSheet, sheet)
        workspace.redo()
        XCTAssertEqual(workspace.activeSheet, pasted)
    }

    func testPasteMatchesWholeMinitabBlocksAndRejectsPartialReplacement() throws {
        _ = NSApplication.shared
        let source = try DelimitedWorkbook.read(Data("A,B,C,D\n7,70,1,10\n8,80,2,20\n,,3,30\n,,4,40".utf8), name: "D25").sheets[0]
        let table = makeClipboardTable(source)
        let window = NSWindow(contentRect: .zero, styleMask: .titled, backing: .buffered, defer: false)
        window.contentView = table
        table.canChange = { _ in true }
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        table.selectCell(row: 0, column: 1)
        table.selectColumn(2, extending: true)
        table.selectRowIndexes(IndexSet(0..<2), byExtendingSelection: false)
        XCTAssertTrue(table.copySelection(to: board))

        var target = source
        var rejected = 0
        table.applyEdit = { edit in
            guard case let .paste(value, rows, ids, kinds, dates) = edit else { return XCTFail("Expected paste") }
            do { try target.pasteCells(value, rows: rows, columns: ids, sourceKinds: kinds, dateClipboardData: dates) }
            catch { rejected += 1 }
        }
        // Minitab 22.6 clips a 2×2 block or repeats only its first row. Keep the destination intact instead.
        table.selectCell(row: 0, column: 3)
        table.selectRowIndexes(IndexSet(0..<2), byExtendingSelection: false)
        table.paste(from: board)
        XCTAssertEqual(rejected, 1)
        XCTAssertEqual(target, source)
        table.selectColumn(4, extending: true)
        table.selectRowIndexes(IndexSet(0..<3), byExtendingSelection: false)
        table.paste(from: board)
        XCTAssertEqual(rejected, 2)
        XCTAssertEqual(target, source)

        table.selectRowIndexes(IndexSet(0..<4), byExtendingSelection: false)
        table.paste(from: board)
        XCTAssertEqual(target.columns[2].numbers, [7, 8, 7, 8])
        XCTAssertEqual(target.columns[3].numbers, [70, 80, 70, 80])
        target = source
        table.selectCell(row: 0, column: 3)
        table.paste(from: board)
        XCTAssertEqual(rejected, 2)
        XCTAssertEqual(target.columns[2].numbers, [7, 8, 3, 4])
        XCTAssertEqual(target.columns[3].numbers, [70, 80, 30, 40])
    }

    func testSelectAllCopiesOnlyVisibleCellsAndPreservesCombiningMarks() throws {
        _ = NSApplication.shared
        var hidden = Column(id: "C2", name: "Hidden", kind: .text, values: [.text("hidden"), .text("hidden")])
        hidden.isHidden = true
        let source = Worksheet(id: 0, name: "Visible", rowCount: 2, columns: [
            Column(id: "C1", name: "Number", kind: .numeric, values: [.number(1), .number(2)]),
            hidden,
            Column(id: "C3", name: "Text", kind: .text, values: [.text("А\"\u{301}Б"), .text("\u{301}В")])
        ])
        let table = makeClipboardTable(source)
        let menu = NSMenuItem(title: "", action: #selector(WorksheetTableView.selectAll(_:)), keyEquivalent: "")
        XCTAssertTrue(table.validateUserInterfaceItem(menu))
        table.selectCell(row: 1, column: 3)
        table.selectAll(nil)
        XCTAssertEqual(table.selectedColumnIDs, ["C1", "C3"])
        XCTAssertEqual(table.selectedRowIndexes, IndexSet(0..<2))
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        XCTAssertTrue(table.copySelection(to: board))
        let text = try XCTUnwrap(board.string(forType: .tabularText))
        XCTAssertEqual(text, "1.0\t\"А\"\"\u{301}Б\"\n2.0\t\u{301}В")
        var target = source
        table.canChange = { _ in true }
        table.applyEdit = { edit in
            guard case .delete(let rows, let ids, _) = edit else { return XCTFail("Expected cut") }
            do { try target.deleteRows(rows, in: ids) } catch { XCTFail(String(describing: error)) }
        }
        XCTAssertTrue(table.cutSelection(to: board))
        XCTAssertEqual(target.columns[1], hidden)
        XCTAssertNotEqual(target.columns[2].values, source.columns[2].values)
        let cut = try XCTUnwrap(board.string(forType: .tabularText))
        XCTAssertEqual(cut, text)
        table.applyEdit = { edit in
            guard case let .paste(value, rows, ids, kinds, dates) = edit else { return XCTFail("Expected paste") }
            XCTAssertEqual(kinds, [.numeric, .text])
            do { try target.pasteCells(value, rows: rows, columns: ids, sourceKinds: kinds, dateClipboardData: dates) }
            catch { XCTFail(String(describing: error)) }
        }
        table.paste(from: board)
        XCTAssertEqual(target.columns.map(\.values), source.columns.map(\.values))
        for item in table.tableColumns.dropFirst() { item.isHidden = true }
        XCTAssertFalse(table.validateUserInterfaceItem(menu))
        XCTAssertFalse(table.hasSelection)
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

    func testCustomClipboardMarkerKeepsLiteralTextAndStoredMissingValues() throws {
        let source = Worksheet(id: 0, name: "Source", rowCount: 2, columns: [
            Column(id: "C1", name: "Number", kind: .numeric, values: [.missing, .missing], storedRowCount: 1),
            Column(id: "C2", name: "Date", kind: .dateSerial, values: [.missing, .number(43245.5)], dateDisplay: .date),
            Column(id: "C3", name: "Text", kind: .text, values: [.text("NA"), .text("")])
        ])
        let input = SheetTable(sheet: source, clipboardMissing: "NA", revealColumnID: nil, onBlockEdit: { _ in },
                               onEdit: { _, _, _ in }, onRename: { _ in }, onResize: { _, _ in },
                               onSelection: { _ in }, onValueOrder: { _ in }, onDescription: { _ in },
                               onSheetDescription: {}, onClearConditionalFormatting: { _ in },
                               onManageConditionalFormatting: { _ in })
        let coordinator = input.makeCoordinator()
        let ids = source.columns.map(\.id)
        let (text, _, payload) = try XCTUnwrap(coordinator.selectionText(IndexSet(0..<2), ids: ids))
        XCTAssertTrue(text.hasPrefix("NA\tNA\tNA\n\"\"\t"))
        var target = Worksheet(id: 1, name: "Target", rowCount: 2, columns: [
            Column(id: "C1", name: "Target", kind: .numeric, values: [.number(7), .missing])
        ])
        try target.pasteCells(text, rows: IndexSet(integer: 0), columns: ["C1"],
                              sourceKinds: source.columns.map(\.kind), dateClipboardData: payload)
        XCTAssertEqual(target.columns.map(\.values), source.columns.map(\.values))
        XCTAssertEqual(target.columns.map(\.dataRowCount), [1, 2, 2])
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let table = WorksheetTableView()
        let rows = Rows()
        table.dataSource = rows
        for id in ["row", "C1"] { table.addTableColumn(NSTableColumn(identifier: .init(id))) }
        table.reloadData()
        table.selectCell(row: 0, column: 1)
        table.canChange = { _ in true }
        table.selectionText = { coordinator.selectionText($0, ids: $1) }
        var edit: SheetTable.BlockEdit?
        table.applyEdit = { edit = $0 }
        XCTAssertTrue(table.cutSelection(to: board))
        guard case .delete = edit else { return XCTFail("Expected cut after transfer") }
        XCTAssertEqual(board.string(forType: .string), "NA")
        XCTAssertEqual(board.string(forType: .tabularText), "NA")
        table.paste(from: board)
        guard case let .paste(value, selection, columns, kinds, data) = edit else { return XCTFail("Expected paste") }
        var numeric = Worksheet(id: 2, name: "Cut", rowCount: 1, columns: [
            Column(id: "C1", name: "X", kind: .numeric, values: [.number(7)])
        ])
        try numeric.pasteCells(value, rows: selection, columns: columns, sourceKinds: kinds, dateClipboardData: data)
        XCTAssertEqual(numeric.columns[0].values, [.missing])
        XCTAssertEqual(numeric.columns[0].dataRowCount, 1)
        let prior = target
        XCTAssertThrowsError(try target.pasteCells("NA", rows: IndexSet(integer: 0), columns: ["C1"],
                                                   sourceKinds: [.numeric], dateClipboardData: payload))
        XCTAssertEqual(target, prior)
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

    func testDateWidthAfterDuplicatingAndReopeningANarrowWorksheet() throws {
        _ = NSApplication.shared
        var book = Workbook(name: "Dates", sheets: [])
        let original = try book.addSheet(name: "Dates", enterAcross: true, columnWidth: 8)
        try book.sheets[0].editCell(row: 0, columnID: "C1", text: "2024-02-29 15:00:00.125")
        _ = try book.duplicateSheet(id: original)
        try book.sheets[1].columns[0].setDisplayWidth(characters: 6)
        let sheets = try SigmaProject.decode(SigmaProject(workbook: book).encode()).workbook.sheets
        XCTAssertEqual(sheets, book.sheets)
        XCTAssertEqual(sheets[1].enterAcross, true)
        XCTAssertEqual(sheets[0].columns[0].dateDisplay, .dateTime)
        XCTAssertEqual(try XCTUnwrap(sheets[0].columns[0].values[0].number), 45351.625 + 125.0 / 86_400_000, accuracy: 1e-10)
        for zoom in [50, 75, 100, 150, 400] {
            let scale = CGFloat(zoom) / 100
            func width(_ sheet: Worksheet) -> CGFloat {
                let input = SheetTable(sheet: sheet, revealColumnID: nil, zoom: zoom, onBlockEdit: { _ in },
                                       onEdit: { _, _, _ in }, onRename: { _ in }, onResize: { _, _ in },
                                       onSelection: { _ in }, onValueOrder: { _ in }, onDescription: { _ in },
                                       onSheetDescription: {}, onClearConditionalFormatting: { _ in },
                                       onManageConditionalFormatting: { _ in })
                let table = NSTableView()
                input.makeCoordinator().installColumns(in: table)
                return table.tableColumns[1].width
            }
            let column = sheets[0].columns[0]
            let text = column.displayText(for: column.values[0]) as NSString
            let font = NSFont.monospacedDigitSystemFont(ofSize: 12 * scale, weight: .regular)
            XCTAssertGreaterThanOrEqual(width(sheets[0]) - 16, text.size(withAttributes: [.font: font]).width)
            XCTAssertLessThan(width(sheets[1]), width(sheets[0]))
        }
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
