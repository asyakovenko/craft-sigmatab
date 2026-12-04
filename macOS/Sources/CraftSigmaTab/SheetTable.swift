import AppKit
import SigmaCore
import SwiftUI

struct SheetTable: NSViewRepresentable {
    struct Destination: Equatable {
        let sheetID: Int
        let row: Int
        let columnID: String
        let request = UUID()
    }

    enum Boundary {
        case first, lastUsed, columnFirst, columnLastUsed

        func destination(in sheet: Worksheet, columnID: String? = nil) -> Destination? {
            let visible = sheet.visibleColumns
            guard sheet.rowCount > 0, let first = visible.first else { return nil }
            if self == .columnFirst || self == .columnLastUsed {
                guard let column = visible.first(where: { $0.id == columnID }) else { return nil }
                let row = self == .columnFirst ? 0 : column.values.lastIndex(where: { $0 != .missing }) ?? 0
                return Destination(sheetID: sheet.id, row: row, columnID: column.id)
            }
            if self == .lastUsed {
                var lastRow = -1
                var lastColumn = first.id
                for column in visible.reversed() {
                    // Rightmost column wins when several values lie on the last occupied row.
                    if let row = column.values.dropFirst(lastRow + 1).lastIndex(where: { $0 != .missing }) {
                        lastRow = row
                        lastColumn = column.id
                        if row == sheet.rowCount - 1 { break }
                    }
                }
                return Destination(sheetID: sheet.id, row: max(0, lastRow), columnID: lastColumn)
            }
            return Destination(sheetID: sheet.id, row: 0, columnID: first.id)
        }
    }

    let sheet: Worksheet
    var models: [AnalysisRun] = []
    let revealColumnID: String?
    var destination: Destination? = nil
    var onGoTo: (() -> Void)? = nil
    let onEdit: (Int, String, String) -> Void
    let onRename: (Column) -> Void
    let onResize: (String, Double) -> Void
    let onSelection: (IndexSet) -> Void
    let onValueOrder: (Column) -> Void
    let onDescription: (Column) -> Void
    let onSheetDescription: () -> Void
    let onClearConditionalFormatting: (String) -> Void
    let onManageConditionalFormatting: (String) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSScrollView {
        let table = WorksheetTableView()
        table.selectionText = { [weak coordinator = context.coordinator] rows in
            coordinator?.selectionText(rows)
        }
        let header = WorksheetTableHeader(frame: NSRect(x: 0, y: 0, width: 0, height: 42))
        header.renameColumn = { [weak coordinator = context.coordinator] id in
            guard let input = coordinator?.input, let column = input.sheet.columns.first(where: { $0.id == id }) else { return }
            input.onRename(column)
        }
        header.didResize = { [weak coordinator = context.coordinator] column in
            let characters = (column.width - 16) / WorksheetTableHeader.digitWidth
            coordinator?.input.onResize(column.identifier.rawValue, min(80, max(1, characters)))
        }
        table.headerView = header
        table.dataSource = context.coordinator
        table.delegate = context.coordinator
        table.menu = NSMenu()
        table.menu?.delegate = context.coordinator
        table.target = context.coordinator
        table.doubleAction = #selector(Coordinator.beginEditing(_:))
        table.usesAlternatingRowBackgroundColors = true
        table.rowHeight = 24
        table.allowsColumnReordering = false
        table.allowsColumnResizing = true
        table.allowsMultipleSelection = true
        table.columnAutoresizingStyle = .noColumnAutoresizing
        table.style = .plain
        table.setAccessibilityLabel("Лист данных")
        context.coordinator.installColumns(in: table)
        context.coordinator.table = table
        let scroll = WorksheetScrollView()
        scroll.onBoundary = { [weak coordinator = context.coordinator] boundary, field in
            guard let coordinator, let target = boundary.destination(in: coordinator.input.sheet, columnID: field?.columnID) else { return false }
            if field?.row != target.row || field?.columnID != target.columnID { coordinator.go(to: target) }
            return true
        }
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = true
        scroll.autohidesScrollers = true
        scroll.documentView = table
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        let coordinator = context.coordinator
        let previous = coordinator.input
        coordinator.input = self
        guard let table = scroll.documentView as? NSTableView else { return }
        if previous.sheet != sheet || previous.models != models {
            coordinator.refreshColumnDisplay()
            let oldColumns = previous.sheet.columns
            let headerChanged = oldColumns.count != sheet.columns.count || zip(oldColumns, sheet.columns)
                .contains { old, next in old.id != next.id || old.name != next.name || old.kind != next.kind || old.isHidden != next.isHidden || old.displayedWidthInCharacters != next.displayedWidthInCharacters }
            coordinator.isReloading = true
            if headerChanged { coordinator.installColumns(in: table) }
            else if previous.sheet.formulas != sheet.formulas || zip(oldColumns, sheet.columns)
                .contains(where: { $0.dateDisplay != $1.dateDisplay || $0.columnDescription != $1.columnDescription }) {
                for (item, column) in zip(table.tableColumns.dropFirst(), sheet.columns) {
                    coordinator.updateHeader(item, for: column)
                }
            }
            if previous.sheet.sheetDescription != sheet.sheetDescription, let index = table.tableColumns.first {
                coordinator.updateRowHeader(index)
            }
            table.reloadData()
            coordinator.isReloading = false
        }
        if let revealColumnID, previous.revealColumnID != revealColumnID || previous.sheet != sheet,
           let column = table.tableColumns.firstIndex(where: { $0.identifier.rawValue == revealColumnID && !$0.isHidden }) {
            table.scrollColumnToVisible(column)
        }
        if let destination, previous.destination != destination {
            // Leave the representable update before table selection publishes SwiftUI state.
            DispatchQueue.main.async {
                guard coordinator.input.destination == destination else { return }
                coordinator.go(to: destination)
            }
        }
    }

    final class Coordinator: NSObject, NSTableViewDataSource, NSTableViewDelegate, NSTextFieldDelegate, NSMenuDelegate {
        weak var table: NSTableView?
        var input: SheetTable
        func selectionText(_ rows: IndexSet) -> String? {
            let columns = input.sheet.visibleColumns
            guard !columns.isEmpty, !rows.isEmpty else { return nil }
            var result = ""
            for row in rows {
                guard row < input.sheet.rowCount else { return nil }
                if row != rows.first { result += "\n" }
                for (index, column) in columns.enumerated() {
                    if index > 0 { result += "\t" }
                    let cell = column.values[row]
                    let value = cell == .missing ? (row < (storedEnds[column.id] ?? 0) ? "*" : "") : column.editingText(for: cell)
                    if value.contains(where: { $0 == "\"" || $0 == "\t" || $0.isNewline }) {
                        result += "\"" + value.replacingOccurrences(of: "\"", with: "\"\"") + "\""
                    } else {
                        result += value
                    }
                }
            }
            return result
        }

        @MainActor func menuNeedsUpdate(_ menu: NSMenu) {
            menu.removeAllItems()
            if let table, !table.selectedRowIndexes.isEmpty, !input.sheet.visibleColumns.isEmpty {
                menu.addItem(withTitle: "Скопировать выделенные строки", action: #selector(WorksheetTableView.copy(_:)), keyEquivalent: "").target = table
            }
            if input.onGoTo != nil && input.sheet.rowCount > 0 && !input.sheet.visibleColumns.isEmpty {
                menu.addItem(withTitle: "Перейти к ячейке…", action: #selector(chooseDestination), keyEquivalent: "").target = self
                menu.addItem(withTitle: "К первой ячейке", action: #selector(goToFirstCell), keyEquivalent: "").target = self
                menu.addItem(withTitle: "К последней заполненной ячейке", action: #selector(goToLastCell), keyEquivalent: "").target = self
                menu.addItem(.separator())
            }
            let propertiesOfSheet = NSMenuItem(title: "Свойства листа", action: nil, keyEquivalent: "")
            let sheetMenu = NSMenu()
            sheetMenu.addItem(withTitle: "Описание…", action: #selector(openSheetDescription), keyEquivalent: "").target = self
            propertiesOfSheet.submenu = sheetMenu
            menu.addItem(propertiesOfSheet)
            guard let table, table.tableColumns.indices.contains(table.clickedColumn),
                  let column = input.sheet.columns.first(where: { $0.id == table.tableColumns[table.clickedColumn].identifier.rawValue }) else { return }
            let properties = NSMenuItem(title: "Свойства столбца", action: nil, keyEquivalent: "")
            let submenu = NSMenu()
            let description = submenu.addItem(withTitle: "Описание…", action: #selector(openDescription(_:)), keyEquivalent: "")
            description.target = self
            description.representedObject = column.id
            if column.kind == .text {
                let item = submenu.addItem(withTitle: "Порядок значений…", action: #selector(openValueOrder(_:)), keyEquivalent: "")
                item.target = self
                item.representedObject = column.id
            }
            if column.hasConditionalFormatting {
                let clear = submenu.addItem(withTitle: "Удалить правила условного форматирования",
                                            action: #selector(clearFormatting(_:)), keyEquivalent: "")
                clear.target = self
                clear.representedObject = column.id
            }
            properties.submenu = submenu
            menu.addItem(properties)
            if column.hasConditionalFormatting {
                let formatting = NSMenuItem(title: "Условное форматирование", action: nil, keyEquivalent: "")
                let rules = NSMenu()
                let manage = rules.addItem(withTitle: "Управление правилами…",
                                           action: #selector(manageFormatting(_:)), keyEquivalent: "")
                manage.target = self
                manage.representedObject = column.id
                formatting.submenu = rules
                menu.addItem(formatting)
            }
        }

        @MainActor @objc private func manageFormatting(_ item: NSMenuItem) {
            if let id = item.representedObject as? String { input.onManageConditionalFormatting(id) }
        }

        @MainActor @objc private func clearFormatting(_ item: NSMenuItem) {
            if let id = item.representedObject as? String { input.onClearConditionalFormatting(id) }
        }

        @MainActor @objc private func chooseDestination() { input.onGoTo?() }

        @MainActor @objc private func goToFirstCell() {
            if let target = Boundary.first.destination(in: input.sheet) { go(to: target) }
        }

        @MainActor @objc private func goToLastCell() {
            if let target = Boundary.lastUsed.destination(in: input.sheet) { go(to: target) }
        }

        @MainActor func go(to destination: Destination) {
            guard destination.sheetID == input.sheet.id, let table,
                  (0..<table.numberOfRows).contains(destination.row),
                  let column = table.tableColumns.firstIndex(where: { $0.identifier.rawValue == destination.columnID && !$0.isHidden }) else { return }
            table.scrollRowToVisible(destination.row)
            table.scrollColumnToVisible(column)
            table.selectRowIndexes(IndexSet(integer: destination.row), byExtendingSelection: false)
            if let cell = table.view(atColumn: column, row: destination.row, makeIfNecessary: true) as? NSTableCellView,
               let field = cell.textField, table.window?.makeFirstResponder(field) == true {
                field.currentEditor()?.selectAll(nil)
            }
        }

        @MainActor @objc private func openSheetDescription() { input.onSheetDescription() }

        @MainActor @objc private func openDescription(_ sender: NSMenuItem) {
            if let id = sender.representedObject as? String, let column = input.sheet.columns.first(where: { $0.id == id }) {
                input.onDescription(column)
            }
        }

        @MainActor @objc private func openValueOrder(_ sender: NSMenuItem) {
            if let id = sender.representedObject as? String, let column = input.sheet.columns.first(where: { $0.id == id }) {
                input.onValueOrder(column)
            }
        }

        var isReloading = false

        private var storedEnds: [String: Int] = [:]
        private var conditionalStyles: [String: [Int: WorksheetConditionalFormat]] = [:]

        init(_ input: SheetTable) {
            self.input = input
            super.init()
            refreshColumnDisplay()
        }

        func refreshColumnDisplay() {
            storedEnds.removeAll(keepingCapacity: true)
            conditionalStyles.removeAll(keepingCapacity: true)
            for column in input.sheet.columns {
                if column.kind != .text { storedEnds[column.id] = column.dataRowCount }
                if column.hasConditionalFormatting {
                    let diagnostics = input.sheet.conditionalFormattingDiagnostics(for: column, models: input.models, cancellation: {})
                    conditionalStyles[column.id] = column.conditionalFormatting(diagnostics: diagnostics, cancellation: {})
                }
            }
        }

        @MainActor
        func installColumns(in table: NSTableView) {
            for column in table.tableColumns { table.removeTableColumn(column) }
            let index = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("row"))
            index.headerCell = DescriptionHeaderCell(textCell: "")
            updateRowHeader(index)
            index.width = 54
            index.minWidth = 44
            table.addTableColumn(index)
            let digitWidth = WorksheetTableHeader.digitWidth
            for column in input.sheet.columns {
                let item = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(column.id))
                item.headerCell = DescriptionHeaderCell(textCell: "")
                updateHeader(item, for: column)
                item.minWidth = ceil(digitWidth) + 16
                item.maxWidth = ceil(80 * digitWidth) + 16
                if let characters = column.displayedWidthInCharacters {
                    let width = ceil(characters * digitWidth) + 16
                    item.width = width
                } else {
                    let minWidth: Double = column.kind == .dateSerial && (column.dateDisplay ?? .dateTime) == .dateTime ? 190 : 130
                    item.width = max(minWidth, min(275, Double(item.title.count) * 7.0 + 18))
                }
                item.isHidden = column.isHidden
                table.addTableColumn(item)
            }
        }

        @MainActor
        func updateRowHeader(_ item: NSTableColumn) {
            let description = input.sheet.sheetDescription
            let details = [description.creator, description.date, description.comments].filter { !$0.isEmpty }
            item.title = "№"
            item.headerToolTip = details.isEmpty ? nil : details.joined(separator: "\n")
            (item.headerCell as? DescriptionHeaderCell)?.hasDescription = !details.isEmpty
            item.tableView?.headerView?.needsDisplay = true
        }

        @MainActor
        func updateHeader(_ item: NSTableColumn, for column: Column) {
            let suffix: String = switch column.kind {
            case .numeric: ""
            case .text: "-T"
            case .dateSerial: "-D"
            }
            let formula = input.sheet.formulas?[column.id]
            let marker = formula.map { $0.stale == true ? "  ƒ ◷" : "  ƒ" } ?? ""
            let identifier = column.id + suffix + marker
            item.title = identifier + "\n" + (column.name == column.id ? " " : column.name)
            item.headerCell.usesSingleLineMode = false
            item.headerCell.wraps = true
            var detail = item.title.trimmingCharacters(in: .whitespacesAndNewlines)
            if column.kind == .dateSerial {
                switch column.dateDisplay ?? .dateTime {
                case .date: detail += " · Дата"
                case .dateTime: detail += " · Дата и время"
                case .time: detail += " · Время"
                case .elapsedMinutes, .elapsedHours: detail += " · Длительность"
                }
            }
            if let formula {
                detail += " = " + formula.expression
                if formula.stale == true { detail += "\nОжидает пересчёта" }
            }
            item.headerToolTip = detail
            let description = column.columnDescription ?? ""
            (item.headerCell as? DescriptionHeaderCell)?.hasDescription = !description.isEmpty
            if !description.isEmpty { item.headerToolTip = description + "\n" + detail }
            item.tableView?.headerView?.needsDisplay = true
        }

        func numberOfRows(in tableView: NSTableView) -> Int { input.sheet.rowCount }

        func tableViewSelectionDidChange(_ notification: Notification) {
            guard !isReloading, let table = notification.object as? NSTableView else { return }
            input.onSelection(table.selectedRowIndexes)
        }

        @MainActor
        @objc func beginEditing(_ table: NSTableView) {
            guard table.clickedRow >= 0, table.clickedColumn > 0,
                  let cell = table.view(atColumn: table.clickedColumn, row: table.clickedRow,
                                        makeIfNecessary: true) as? NSTableCellView,
                  let field = cell.textField as? CellField, field.isEditable else { return }
            if table.window?.makeFirstResponder(field) == true { field.currentEditor()?.selectAll(nil) }
        }

        func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
            guard let id = tableColumn?.identifier.rawValue else { return nil }
            if id == "row" {
                let label = NSTextField(labelWithString: String(row + 1))
                label.alignment = .right
                label.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
                label.textColor = .secondaryLabelColor
                return makeCell(with: label)
            }
            guard let column = input.sheet.columns.first(where: { $0.id == id }) else { return nil }
            let value = column.values[row]
            let display = value == .missing ? (row < (storedEnds[id] ?? 0) ? "*" : "") : column.displayText(for: value)
            let field = CellField(displayValue: display, editValue: column.editingText(for: value),
                                  row: row, columnID: id)
            field.delegate = self
            field.isEditable = input.sheet.formulas?[id] == nil
            field.isSelectable = true
            field.isBordered = false
            field.drawsBackground = false
            field.cell?.wraps = false
            field.setAccessibilityLabel("\(column.name), строка \(row + 1)")
            field.alignment = column.kind == .text ? .left : .right
            field.font = .monospacedDigitSystemFont(ofSize: 12, weight: .regular)
            field.textColor = value == .missing ? .tertiaryLabelColor : .labelColor
            field.stringValue = field.displayValue
            field.toolTip = field.displayValue
            let cell = makeCell(with: field)
            if let rule = conditionalStyles[id]?[row] {
                func color(_ index: Int?) -> NSColor? {
                    guard let index, let rgb = ConditionalFormatPalette.rgb(for: index) else { return nil }
                    return NSColor(srgbRed: CGFloat((rgb >> 16) & 255) / 255, green: CGFloat((rgb >> 8) & 255) / 255,
                                   blue: CGFloat(rgb & 255) / 255, alpha: 1)
                }
                if let fill = color(rule.style.fill) {
                    cell.wantsLayer = true
                    cell.layer?.backgroundColor = fill.cgColor
                }
                if let text = color(rule.style.text) { field.textColor = text }
                let font = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: rule.style.bold == true ? .bold : .regular)
                field.font = rule.style.italic == true ? NSFontManager.shared.convert(font, toHaveTrait: .italicFontMask) : font
                if rule.style.underline == true {
                    let paragraph = NSMutableParagraphStyle()
                    paragraph.alignment = field.alignment
                    field.attributedStringValue = NSAttributedString(string: display, attributes: [
                        .underlineStyle: NSUnderlineStyle.single.rawValue, .font: field.font ?? font,
                        .foregroundColor: field.textColor ?? NSColor.labelColor, .paragraphStyle: paragraph
                    ])
                }
                let hint: String
                if rule.criterion == .greater, let threshold = rule.values.first?.number { hint = "Значение больше " + String(threshold) }
                else { hint = rule.criterion.title }
                field.toolTip = field.displayValue + " · " + hint
                field.setAccessibilityHelp(hint)
            }
            return cell
        }

        func controlTextDidEndEditing(_ notification: Notification) {
            guard let field = notification.object as? CellField else { return }
            let value = field.stringValue
            let movement = notification.userInfo?[NSText.movementUserInfoKey] as? Int
            field.stringValue = field.displayValue
            guard !isReloading, movement != NSTextMovement.cancel.rawValue,
                  value != field.editValue else { return }
            input.onEdit(field.row, field.columnID, value)
        }

        @MainActor
        private func makeCell(with field: NSTextField) -> NSTableCellView {
            let cell = NSTableCellView()
            field.translatesAutoresizingMaskIntoConstraints = false
            field.lineBreakMode = .byTruncatingTail
            cell.addSubview(field)
            cell.textField = field
            NSLayoutConstraint.activate([
                field.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 8),
                field.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -8),
                field.centerYAnchor.constraint(equalTo: cell.centerYAnchor)
            ])
            return cell
        }
    }

    final class CellField: NSTextField {
        let displayValue: String
        let editValue: String
        let row: Int
        let columnID: String

        init(displayValue: String, editValue: String, row: Int, columnID: String) {
            self.displayValue = displayValue
            self.editValue = editValue
            self.row = row
            self.columnID = columnID
            super.init(frame: .zero)
        }

        override func becomeFirstResponder() -> Bool {
            let focused = super.becomeFirstResponder()
            if focused, isEditable, let editor = currentEditor() {
                editor.string = editValue
            }
            return focused
        }

        required init?(coder: NSCoder) { nil }
    }
}

final class WorksheetTableView: NSTableView {
    var selectionText: ((IndexSet) -> String?)?

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if window?.firstResponder === self,
           event.modifierFlags.intersection([.command, .control, .option, .shift]) == .command,
           event.charactersIgnoringModifiers == "c" {
            copy(nil)
            return true
        }
        return super.performKeyEquivalent(with: event)
    }

    @objc func copy(_ sender: Any?) {
        copySelection(to: .general)
    }

    func copySelection(to pasteboard: NSPasteboard) {
        guard let text = selectionText?(selectedRowIndexes) else { return }
        let item = NSPasteboardItem()
        item.setString(text, forType: .tabularText)
        item.setString(text, forType: .string)
        pasteboard.clearContents()
        pasteboard.writeObjects([item])
    }
}

private final class WorksheetTableHeader: NSTableHeaderView {
    static let digitWidth = ("0" as NSString).size(withAttributes: [.font: NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .regular)]).width
    var renameColumn: ((String) -> Void)?
    var didResize: ((NSTableColumn) -> Void)?

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        let index = column(at: point)
        if event.clickCount == 2, index > 0, let tableView,
           headerRect(ofColumn: index).insetBy(dx: 5, dy: 0).contains(point) {
            renameColumn?(tableView.tableColumns[index].identifier.rawValue)
            return
        }
        let columns = tableView?.tableColumns.dropFirst() ?? []
        let widths = columns.map(\.width)
        super.mouseDown(with: event)
        // Commit after AppKit finishes tracking so a drag produces one undo step.
        for (column, original) in zip(columns, widths) where column.width != original {
            didResize?(column)
        }
    }
}

private final class WorksheetScrollView: NSScrollView {
    var onBoundary: ((SheetTable.Boundary, SheetTable.CellField?) -> Bool)?

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let modifiers = event.modifierFlags.intersection([.control, .command, .option, .shift])
        if (modifiers == .control || modifiers.isEmpty), let responder = window?.firstResponder as? NSView,
           responder.isDescendant(of: self) {
            let field = (responder as? SheetTable.CellField) ?? ((responder as? NSTextView)?.delegate as? SheetTable.CellField)
            switch event.specialKey {
            case .home: return onBoundary?(modifiers.isEmpty ? .columnFirst : .first, field) == true
            case .end: return onBoundary?(modifiers.isEmpty ? .columnLastUsed : .lastUsed, field) == true
            default: break
            }
        }
        return super.performKeyEquivalent(with: event)
    }
}

private final class DescriptionHeaderCell: NSTableHeaderCell {
    var hasDescription = false

    override func draw(withFrame frame: NSRect, in view: NSView) {
        super.draw(withFrame: frame, in: view)
        guard hasDescription, let header = view as? NSTableHeaderView,
              header.column(at: NSPoint(x: frame.midX, y: frame.midY)) >= 0 else { return }
        let top = view.isFlipped ? frame.minY : frame.maxY
        let mark = NSBezierPath()
        mark.move(to: NSPoint(x: frame.maxX - 8, y: top))
        mark.line(to: NSPoint(x: frame.maxX - 1, y: top))
        mark.line(to: NSPoint(x: frame.maxX - 1, y: top + (view.isFlipped ? 7 : -7)))
        mark.close()
        NSColor.systemRed.setFill()
        mark.fill()
    }
}
