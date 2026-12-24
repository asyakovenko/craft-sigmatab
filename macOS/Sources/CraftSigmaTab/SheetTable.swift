import AppKit
import SigmaCore
import SwiftUI

struct SheetTable: NSViewRepresentable {
    struct Destination: Equatable {
        let sheetID: Int
        let row: Int
        let columnID: String
        let request = UUID()
        var focusesCell = true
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

    enum BlockEdit {
        case insert(IndexSet, [String])
        case clear(IndexSet, [String])
        case delete(IndexSet, [String], action: String)
        case paste(String, IndexSet, [String], [Column.Kind]?, Data?)
    }

    let sheet: Worksheet
    var clipboardMissing = "*"
    var models: [AnalysisRun] = []
    var brushedRows = IndexSet()
    let revealColumnID: String?
    var destination: Destination? = nil
    var onGoTo: (() -> Void)? = nil
    var zoom = 100
    var onZoom: ((Int) -> Void)? = nil
    private var scale: CGFloat { CGFloat(zoom) / 100 }
    var canEdit = true
    var onTableReady: ((WorksheetTableView) -> Void)? = nil
    let onBlockEdit: (BlockEdit) -> Void
    var onEnter: ((Destination) -> Void)? = nil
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
        table.selectionText = { [weak coordinator = context.coordinator] rows, ids in
            coordinator?.selectionText(rows, ids: ids)
        }
        table.applyEdit = { [weak coordinator = context.coordinator] edit in
            coordinator?.input.onBlockEdit(edit)
        }
        table.canChange = { [weak coordinator = context.coordinator] ids in
            guard let input = coordinator?.input, input.canEdit else { return false }
            return ids.allSatisfy { input.sheet.formulas?[$0] == nil }
        }
        table.editCell = { [weak coordinator = context.coordinator] position in
            coordinator?.beginEditing(row: position.row, column: position.column)
        }
        let header = WorksheetTableHeader(frame: NSRect(x: 0, y: 0, width: 0, height: 42))
        header.renameColumn = { [weak coordinator = context.coordinator] id in
            guard let input = coordinator?.input, let column = input.sheet.columns.first(where: { $0.id == id }) else { return }
            input.onRename(column)
        }
        header.didResize = { [weak coordinator = context.coordinator] column in
            guard let coordinator else { return }
            let characters = (column.width / coordinator.input.scale - 16) / WorksheetTableHeader.digitWidth
            coordinator.input.onResize(column.identifier.rawValue, min(80, max(1, characters)))
        }
        table.headerView = header
        table.dataSource = context.coordinator
        table.delegate = context.coordinator
        table.menu = NSMenu()
        table.menu?.delegate = context.coordinator
        table.selectionHighlightStyle = .none
        table.usesAlternatingRowBackgroundColors = true
        table.rowHeight = 24 * scale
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
        scroll.onZoom = { [weak coordinator = context.coordinator] factor in
            guard let input = coordinator?.input else { return }
            let percent = Int(min(400, max(50, CGFloat(input.zoom) * factor)).rounded())
            if percent != input.zoom { input.onZoom?(percent) }
        }
        onTableReady?(table)
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        let coordinator = context.coordinator
        let previous = coordinator.input
        coordinator.input = self
        guard let table = scroll.documentView as? WorksheetTableView else { return }
        let zoomChanged = previous.zoom != zoom
        if zoomChanged {
            table.rowHeight = 24 * scale
        }
        if zoomChanged || previous.sheet != sheet || previous.models != models {
            if previous.sheet != sheet || previous.models != models { coordinator.refreshColumnDisplay() }
            let oldColumns = previous.sheet.columns
            let headerChanged = previous.sheet.defaultColumnWidth != sheet.defaultColumnWidth || oldColumns.count != sheet.columns.count || zip(oldColumns, sheet.columns)
                .contains { old, next in
                    old.id != next.id || old.name != next.name || old.kind != next.kind ||
                        old.dateDisplay != next.dateDisplay || old.isHidden != next.isHidden ||
                        old.displayedWidthInCharacters != next.displayedWidthInCharacters ||
                        old.allowsAutomaticWidening != next.allowsAutomaticWidening
                }
            coordinator.isReloading = true
            if headerChanged && !sheet.columns.starts(with: oldColumns, by: { $0.id == $1.id }) {
                table.resetColumnSelection()
                DispatchQueue.main.async { [weak table] in
                    if let table { coordinator.input.onSelection(table.selectedRowIndexes) }
                }
            }
            if zoomChanged || headerChanged { coordinator.installColumns(in: table) }
            else if previous.sheet.formulas != sheet.formulas || zip(oldColumns, sheet.columns)
                .contains(where: { $0.columnDescription != $1.columnDescription }) {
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
        if previous.brushedRows != brushedRows {
            table.enumerateAvailableRowViews { coordinator.updateBrush($0, row: $1) }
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
        weak var table: WorksheetTableView?
        var input: SheetTable
        func selectionText(_ rows: IndexSet, ids: [String]) -> (String, [String], Data?)? {
            let columns = input.sheet.visibleColumns.filter { ids.contains($0.id) }
            guard !columns.isEmpty, !rows.isEmpty else { return nil }
            let storedEnds = columns.map { $0.kind == .text ? 0 : $0.dataRowCount }
            var result = ""
            var needsEmptyText = false
            var customMarker: String?
            for row in rows {
                guard row < input.sheet.rowCount else { return nil }
                if row != rows.first { result += "\n" }
                for (index, column) in columns.enumerated() {
                    if index > 0 { result += "\t" }
                    let cell = column.values[row]
                    if cell == .text("") { needsEmptyText = true }
                    let isStoredMissing = cell == .missing && row < storedEnds[index]
                    if isStoredMissing && input.clipboardMissing != "*" { customMarker = input.clipboardMissing }
                    let value = isStoredMissing ? input.clipboardMissing : column.editingText(for: cell)
                    // NSPasteboard strips an initial U+FEFF as a byte order mark.
                    let leadingMark = result.isEmpty && value.unicodeScalars.first == "\u{FEFF}"
                    if leadingMark || value.isEmpty || value.unicodeScalars.contains(where: { $0 == "\"" || $0 == "\t" || CharacterSet.newlines.contains($0) }) {
                        result += "\"" + value.replacingOccurrences(of: "\"", with: "\"\"", options: .literal) + "\""
                    } else {
                        result += value
                    }
                }
            }
            let dates = try? input.sheet.dateClipboardData(rows: rows, columns: columns.map(\.id), text: result, missingMarker: customMarker)
            guard (!needsEmptyText && customMarker == nil) || dates != nil else { return nil }
            return (result, columns.map(\.kind.rawValue), dates)
        }

        @MainActor func menuNeedsUpdate(_ menu: NSMenu) {
            menu.removeAllItems()
            if let table {
                menu.addItem(withTitle: "Скопировать ячейки", action: #selector(WorksheetTableView.copy(_:)), keyEquivalent: "").target = table
                menu.addItem(withTitle: "Вырезать ячейки", action: #selector(WorksheetTableView.cut(_:)), keyEquivalent: "").target = table
                menu.addItem(withTitle: "Вставить пустые ячейки со сдвигом вниз", action: #selector(WorksheetTableView.insertCells(_:)), keyEquivalent: "").target = table
                menu.addItem(withTitle: "Вставить из буфера", action: #selector(WorksheetTableView.paste(_:)), keyEquivalent: "").target = table
                menu.addItem(withTitle: "Очистить ячейки", action: #selector(WorksheetTableView.clearCells(_:)), keyEquivalent: "").target = table
                menu.addItem(withTitle: "Удалить ячейки", action: #selector(WorksheetTableView.deleteCells(_:)), keyEquivalent: "").target = table
                menu.addItem(withTitle: "Выделить все ячейки", action: #selector(WorksheetTableView.selectAll(_:)), keyEquivalent: "").target = table
                menu.addItem(.separator())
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
            table.selectCell(row: destination.row, column: column)
            guard destination.focusesCell else { return }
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
            index.minWidth = 44 * input.scale
            index.maxWidth = 60 * input.scale
            index.width = 54 * input.scale
            table.addTableColumn(index)
            let digitWidth = WorksheetTableHeader.digitWidth
            for column in input.sheet.columns {
                let item = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(column.id))
                item.headerCell = DescriptionHeaderCell(textCell: "")
                updateHeader(item, for: column)
                item.minWidth = (ceil(digitWidth) + 16) * input.scale
                item.maxWidth = (ceil(80 * digitWidth) + 16) * input.scale
                if let characters = column.displayedWidthInCharacters ?? input.sheet.defaultColumnWidth.map({ Double($0) }),
                   characters > 0, characters <= 80 {
                    item.width = (ceil(characters * digitWidth) + 16) * input.scale
                } else {
                    item.width = max(130, min(275, Double(item.title.count) * 7.0 + 18)) * input.scale
                }
                if column.kind == .dateSerial && column.allowsAutomaticWidening {
                    let contentWidth: CGFloat = switch column.dateDisplay ?? .dateTime {
                    case .dateTime: 174
                    case .elapsedHours, .elapsedMinutes: 146
                    case .date: 130
                    case .time: 114
                    }
                    // Cell insets stay at eight points per side at every zoom.
                    item.width = max(item.width, contentWidth * input.scale + 16)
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
            item.headerCell.font = .systemFont(ofSize: 11 * min(1, input.scale))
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
            item.headerCell.font = .systemFont(ofSize: 11 * min(1, input.scale))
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
            (table as? WorksheetTableView)?.refreshSelection()
        }

        @MainActor
        func beginEditing(row: Int, column: Int) {
            guard let table, let cell = table.view(atColumn: column, row: row, makeIfNecessary: true) as? NSTableCellView,
                  let field = cell.textField as? CellField, field.isEditable else { return }
            if table.window?.makeFirstResponder(field) == true { field.currentEditor()?.selectAll(nil) }
        }

        func tableView(_ tableView: NSTableView, didAdd rowView: NSTableRowView, forRow row: Int) {
            updateBrush(rowView, row: row)
        }

        @MainActor func updateBrush(_ view: NSTableRowView, row: Int) {
            view.backgroundColor = input.brushedRows.contains(row + 1) ? .systemOrange.withAlphaComponent(0.18) : .clear
        }

        func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
            guard let id = tableColumn?.identifier.rawValue else { return nil }
            if id == "row" {
                let label = NSTextField(labelWithString: String(row + 1))
                label.alignment = .right
                label.font = .monospacedDigitSystemFont(ofSize: 11 * input.scale, weight: .regular)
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
            field.font = .monospacedDigitSystemFont(ofSize: 12 * input.scale, weight: .regular)
            field.textColor = value == .missing ? .tertiaryLabelColor : .labelColor
            field.stringValue = field.displayValue
            field.toolTip = field.displayValue
            let cell = makeCell(with: field)
            if let grid = tableView as? WorksheetTableView,
               let index = tableView.tableColumns.firstIndex(where: { $0.identifier.rawValue == id }) {
                cell.highlight(grid.containsCell(row: row, column: index))
            }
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
                let font = NSFont.monospacedDigitSystemFont(ofSize: 12 * input.scale, weight: rule.style.bold == true ? .bold : .regular)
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
            guard !isReloading, movement != NSTextMovement.cancel.rawValue else { return }
            if value != field.editValue { input.onEdit(field.row, field.columnID, value) }
            guard movement == NSTextMovement.return.rawValue else { return }
            let sheet = input.sheet
            var row = field.row
            var columnID = field.columnID
            if sheet.enterAcross == true {
                let visible = sheet.visibleColumns
                guard let index = visible.firstIndex(where: { $0.id == columnID }) else { return }
                if index + 1 < visible.count { columnID = visible[index + 1].id }
            } else if row + 1 < sheet.rowCount {
                row += 1
            }
            input.onEnter?(.init(sheetID: sheet.id, row: row, columnID: columnID))
        }

        @MainActor
        private func makeCell(with field: NSTextField) -> WorksheetCellView {
            let cell = WorksheetCellView()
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
    struct Position: Equatable {
        let row: Int
        let column: Int
    }

    var selectionText: ((IndexSet, [String]) -> (String, [String], Data?)?)?
    var applyEdit: ((SheetTable.BlockEdit) -> Void)?
    var canChange: (([String]) -> Bool)?
    var editCell: ((Position) -> Void)?
    private var anchor: Position?
    private var end: Position?

    private static let kindsType = NSPasteboard.PasteboardType("com.craft.sigmatab.column-kinds")
    private static let datesType = NSPasteboard.PasteboardType("com.craft.sigmatab.date-values.v1")

    private var visibleIndexes: [Int] {
        tableColumns.indices.filter { $0 > 0 && !tableColumns[$0].isHidden }
    }

    private var targetColumns: [String] {
        let range = selectedColumns
        return visibleIndexes.filter { range?.contains($0) != false }.map { tableColumns[$0].identifier.rawValue }
    }

    private var selectedColumns: ClosedRange<Int>? {
        guard let anchor, let end else { return nil }
        return min(anchor.column, end.column)...max(anchor.column, end.column)
    }

    var hasSelection: Bool { !selectedRowIndexes.isEmpty && !targetColumns.isEmpty }
    var findPosition: WorksheetFind.Position? {
        guard let end, selectedRowIndexes.contains(end.row), visibleIndexes.contains(end.column) else { return nil }
        return .init(row: end.row, columnID: tableColumns[end.column].identifier.rawValue)
    }

    var selectedColumnIDs: [String] { selectedColumns == nil ? [] : targetColumns }
    var linkDestination: String? { targetColumns.first }

    func containsCell(row: Int, column: Int) -> Bool {
        selectedRowIndexes.contains(row) && selectedColumns?.contains(column) != false
    }

    struct PaneSelection {
        let rows: IndexSet
        let anchor: Position?
        let end: Position?
        let columns: [NSUserInterfaceItemIdentifier]
        let focused: Bool
    }

    var paneSelection: PaneSelection? {
        guard !selectedRowIndexes.isEmpty else { return nil }
        return PaneSelection(rows: selectedRowIndexes, anchor: anchor, end: end,
                             columns: tableColumns.map(\.identifier), focused: window?.firstResponder === self)
    }

    func restorePaneSelection(_ saved: PaneSelection) {
        guard let last = saved.rows.last, last < numberOfRows,
              saved.columns == tableColumns.map(\.identifier) else { return }
        anchor = saved.anchor
        end = saved.end
        selectRowIndexes(saved.rows, byExtendingSelection: false)
        scrollRowToVisible(last)
        if saved.focused {
            DispatchQueue.main.async { [weak self] in
                guard let self, let window = self.window, !self.isHiddenOrHasHiddenAncestor,
                      window.firstResponder === window || window.firstResponder == nil else { return }
                window.makeFirstResponder(self)
            }
        }
        refreshSelection()
    }

    func resetColumnSelection() {
        anchor = nil
        end = nil
        deselectAll(nil)
    }

    func selectCell(row: Int, column: Int) {
        let position = Position(row: row, column: column)
        setSelection(from: position, to: position)
    }

    func selectColumn(_ column: Int, extending: Bool) {
        guard numberOfRows > 0, visibleIndexes.contains(column), window?.makeFirstResponder(self) == true else { return }
        let start = Position(row: 0, column: extending ? anchor?.column ?? column : column)
        setSelection(from: start, to: Position(row: numberOfRows - 1, column: column))
    }

    override func selectAll(_ sender: Any?) {
        guard numberOfRows > 0, let first = visibleIndexes.first, let last = visibleIndexes.last else { return }
        setSelection(from: Position(row: 0, column: first), to: Position(row: numberOfRows - 1, column: last))
    }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        let row = self.row(at: point), column = self.column(at: point)
        guard row >= 0, column > 0 else {
            anchor = nil
            end = nil
            super.mouseDown(with: event)
            refreshSelection()
            return
        }
        guard let window, window.makeFirstResponder(self) else { return }
        let active = Position(row: row, column: column)
        let start = event.modifierFlags.contains(.shift) ? anchor ?? active : active
        setSelection(from: start, to: active)
        if event.clickCount == 2 {
            editCell?(active)
            return
        }
        while let next = window.nextEvent(matching: [.leftMouseDragged, .leftMouseUp], until: .distantFuture,
                                          inMode: .eventTracking, dequeue: true), next.type == .leftMouseDragged {
            _ = autoscroll(with: next)
            let location = convert(next.locationInWindow, from: nil)
            let nextRow = self.row(at: location), nextColumn = self.column(at: location)
            if nextRow >= 0, nextColumn > 0 {
                setSelection(from: start, to: Position(row: nextRow, column: nextColumn))
            }
        }
    }

    override func keyDown(with event: NSEvent) {
        if event.specialKey == .delete || event.charactersIgnoringModifiers == "\u{f728}" {
            clearCells(nil)
            return
        }
        if let end {
            switch event.specialKey {
            case .f2, .enter, .carriageReturn:
                editCell?(end)
                return
            case .upArrow, .downArrow, .leftArrow, .rightArrow:
                let visible = visibleIndexes
                if let offset = visible.firstIndex(of: end.column), numberOfRows > 0 {
                    let row = end.row + (event.specialKey == .upArrow ? -1 : event.specialKey == .downArrow ? 1 : 0)
                    let column = offset + (event.specialKey == .leftArrow ? -1 : event.specialKey == .rightArrow ? 1 : 0)
                    let next = Position(row: min(numberOfRows - 1, max(0, row)),
                                        column: visible[min(visible.count - 1, max(0, column))])
                    setSelection(from: event.modifierFlags.contains(.shift) ? anchor ?? next : next, to: next)
                    scrollRowToVisible(next.row)
                    scrollColumnToVisible(next.column)
                    return
                }
            default: break
            }
        }
        super.keyDown(with: event)
        refreshSelection()
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if window?.firstResponder === self,
           event.modifierFlags.intersection([.command, .control, .option, .shift]) == .command {
            // Command switches some layouts (including Russian) to Latin shortcuts.
            switch event.characters?.lowercased() {
            case "a": selectAll(nil); return true
            case "c": copy(nil); return true
            case "x": cut(nil); return true
            case "v": paste(nil); return true
            default: break
            }
        }
        return super.performKeyEquivalent(with: event)
    }

    override func validateUserInterfaceItem(_ item: NSValidatedUserInterfaceItem) -> Bool {
        switch item.action {
        case #selector(insertCells(_:)), #selector(cut(_:)), #selector(clearCells(_:)), #selector(deleteCells(_:)):
            return hasSelection && canChange?(targetColumns) == true
        case #selector(copy(_:)): return hasSelection
        case #selector(paste(_:)):
            return canChange?([]) == true && (NSPasteboard.general.availableType(from: [.tabularText, .string]) != nil)
        case #selector(selectAll(_:)): return numberOfRows > 0 && !visibleIndexes.isEmpty
        default: return super.validateUserInterfaceItem(item)
        }
    }

    @objc func copy(_ sender: Any?) { _ = copySelection(to: .general) }

    @objc func cut(_ sender: Any?) {
        if !cutSelection(to: .general) { NSSound.beep() }
    }

    @discardableResult
    func cutSelection(to pasteboard: NSPasteboard) -> Bool {
        let rows = selectedRowIndexes
        let ids = targetColumns
        guard !rows.isEmpty, !ids.isEmpty, let applyEdit, canChange?(ids) == true,
              copySelection(to: pasteboard, forCut: true) else { return false }
        applyEdit(.delete(rows, ids, action: "Вырезать ячейки"))
        return true
    }

    @objc func insertCells(_ sender: Any?) {
        let ids = targetColumns
        guard hasSelection, canChange?(ids) == true else { return }
        applyEdit?(.insert(selectedRowIndexes, ids))
    }

    @objc func clearCells(_ sender: Any?) {
        let ids = targetColumns
        guard hasSelection, canChange?(ids) == true else { return }
        applyEdit?(.clear(selectedRowIndexes, ids))
    }

    @objc func deleteCells(_ sender: Any?) {
        let ids = targetColumns
        guard hasSelection, canChange?(ids) == true else { return }
        applyEdit?(.delete(selectedRowIndexes, ids, action: "Удалить ячейки"))
    }

    @objc func paste(_ sender: Any?) { paste(from: .general) }

    func paste(from pasteboard: NSPasteboard) {
        guard canChange?([]) == true else { return }
        guard let text = pasteboard.string(forType: .tabularText) ?? pasteboard.string(forType: .string) else { return }
        let kinds = (pasteboard.propertyList(forType: Self.kindsType) as? [String]).flatMap { raw -> [Column.Kind]? in
            let parsed = raw.compactMap(Column.Kind.init(rawValue:))
            return parsed.count == raw.count ? parsed : nil
        }
        let ids = selectedRowIndexes.isEmpty ? [] : targetColumns
        let dates = pasteboard.data(forType: Self.datesType)
        applyEdit?(.paste(text, selectedRowIndexes, ids, kinds, dates))
    }

    func copySelection(to pasteboard: NSPasteboard, forCut: Bool = false) -> Bool {
        let ids = targetColumns
        guard let (text, kinds, dates) = selectionText?(selectedRowIndexes, ids) else { return false }
        // A cut must be pasteable without rounding dates to their displayed text.
        if forCut {
            guard text.utf8.count <= WorkbookReading.maxFile, kinds.count == ids.count,
                  dates != nil || !kinds.contains(Column.Kind.dateSerial.rawValue) else { return false }
        }
        let item = NSPasteboardItem()
        guard item.setString(text, forType: .tabularText),
              item.setString(text, forType: .string),
              item.setPropertyList(kinds, forType: Self.kindsType) else { return false }
        if let dates, !item.setData(dates, forType: Self.datesType) { return false }
        pasteboard.clearContents()
        return pasteboard.writeObjects([item])
    }

    private func setSelection(from anchor: Position, to end: Position) {
        guard self.anchor != anchor || self.end != end
                || selectedRowIndexes != IndexSet(integersIn: min(anchor.row, end.row)...max(anchor.row, end.row)) else { return }
        self.anchor = anchor
        self.end = end
        selectRowIndexes(IndexSet(integersIn: min(anchor.row, end.row)...max(anchor.row, end.row)), byExtendingSelection: false)
        refreshSelection()
    }

    func refreshSelection() {
        let indexes = columnIndexes(in: visibleRect)
        enumerateAvailableRowViews { _, row in
            for column in indexes where column > 0 {
                if let cell = self.view(atColumn: column, row: row, makeIfNecessary: false) as? WorksheetCellView {
                    cell.highlight(self.containsCell(row: row, column: column))
                }
            }
        }
    }
}

private final class WorksheetCellView: NSTableCellView {
    override func hitTest(_ point: NSPoint) -> NSView? {
        // Start editing only through the worksheet's double-click or keyboard action.
        textField?.currentEditor() == nil ? nil : super.hitTest(point)
    }

    func highlight(_ selected: Bool) {
        wantsLayer = true
        layer?.borderColor = NSColor.controlAccentColor.cgColor
        layer?.borderWidth = selected ? 1.25 : 0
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
        if index > 0, headerRect(ofColumn: index).insetBy(dx: 5, dy: 0).contains(point),
           let table = tableView as? WorksheetTableView {
            table.selectColumn(index, extending: event.modifierFlags.contains(.shift))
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
    var onZoom: ((CGFloat) -> Void)?

    override func magnify(with event: NSEvent) {
        onZoom?(1 + event.magnification)
    }

    override func scrollWheel(with event: NSEvent) {
        guard event.modifierFlags.contains(.control), event.scrollingDeltaY != 0 else {
            super.scrollWheel(with: event)
            return
        }
        onZoom?(pow(1.03, event.scrollingDeltaY))
    }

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
