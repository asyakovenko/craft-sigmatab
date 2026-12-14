import AppKit
import SigmaCore
import XCTest
@testable import CraftSigmaTab

@MainActor
final class DateClipboardTests: XCTestCase {
    private final class Rows: NSObject, NSTableViewDataSource {
        func numberOfRows(in tableView: NSTableView) -> Int { 1 }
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
