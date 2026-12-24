import AppKit
import SigmaCore
import SwiftUI

struct WorksheetEditor: View {
    let workspace: Workspace
    let sheet: Worksheet
    let unhandled: [String]

    @Environment(\.openWindow) private var presentWindow
    @AppStorage(WorkspaceToolbar.visibilityKey) private var toolbarVisibility = WorkspaceToolbar.defaultVisibility
    @AppStorage(WorkspaceToolbarLayout.storageKey) private var toolbarData = Data()
    @State private var findQuery = ""
    @State private var findRequest: WorkspaceWorksheetToolbarRequest?
    @State private var showsDestination = false
    @State private var destinationRow = ""
    @State private var destinationColumn = ""
    @State private var pendingCell: SheetTable.Destination?
    @State private var revealCell: SheetTable.Destination?
    @State private var selectedRows = IndexSet()
    @State private var form: NameForm?
    @State private var name = ""
    @State private var describesSheet = false
    @State private var describedColumn: Column?
    @State private var highlightColumn: Column?
    @State private var highlightText = ""
    @State private var formatColumn: Column?
    @State private var orderColumn: Column?
    @State private var beforeColumn: String?
    @State private var movingColumns = Set<String>()
    @State private var showsMoveColumns = false
    @State private var kind = Column.Kind.numeric

    private enum NameForm: Identifiable {
        case addColumn, renameColumn(Column), newSheet, renameSheet(Int)

        var id: String {
            switch self {
            case .addColumn: "addColumn"
            case .renameColumn(let column): column.id
            case .newSheet: "newSheet"
            case .renameSheet(let id): "renameSheet-\(id)"
            }
        }

        var title: String {
            switch self {
            case .addColumn: "Новый столбец"
            case .renameColumn: "Переименовать столбец"
            case .newSheet: "Новый лист"
            case .renameSheet: "Переименовать лист"
            }
        }
    }

    var body: some View {
        let brushed = workspace.brushedRows(for: sheet)
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .firstTextBaseline) {
                    Text(sheet.name).font(.system(size: 26, weight: .semibold))
                        .accessibilityAddTraits(.isHeader)
                    Spacer()
                    sheetMenu
                        .controlSize(.small)
                        .disabled(workspace.loading)
                }
                HStack(spacing: 8) {
                    Text("Строк: \(sheet.rowCount.formatted()) · Столбцов: \(sheet.columns.count.formatted())")
                    if !validSelection.isEmpty {
                        Text("· Выбрано строк: \(validSelection.count.formatted())")
                    }
                    if !brushed.isEmpty {
                        Text("· Выделено на графике: \(brushed.count.formatted())")
                    }
                }
                .font(.callout)
                .foregroundStyle(.secondary)

                if !unhandled.isEmpty {
                    DisclosureGroup("Объекты, пропущенные при импорте") {
                        ScrollView {
                            VStack(alignment: .leading, spacing: 4) {
                                ForEach(Array(unhandled.enumerated()), id: \.offset) { item in Text(item.element) }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.top, 6)
                        }
                        .frame(maxHeight: 88)
                    }
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .padding(.top, 4)
                }
            }
            .padding(.horizontal, 23)
            .padding(.vertical, 16)
            if WorkspaceToolbar.worksheet.isVisible(in: toolbarVisibility),
               !WorkspaceToolbarLayout.load(toolbarData).items(for: .worksheet).actions.isEmpty {
                worksheetToolbar
            }
            if findRequest != nil {
                WorksheetFindBar(workspace: workspace, sheet: sheet, query: $findQuery, request: $findRequest) { position in
                    revealCell = .init(sheetID: sheet.id, row: position.row, columnID: position.columnID, focusesCell: false)
                }
            }
            Divider()
            SheetTable(sheet: sheet, clipboardMissing: workspace.preferences.clipboardMissing ?? "*", models: workspace.project?.runs ?? [], brushedRows: brushed,
                       revealColumnID: workspace.columnToReveal?.sheetID == sheet.id ? workspace.columnToReveal?.columnID : nil,
                       destination: revealCell, onGoTo: showDestination,
                       zoom: workspace.zoom(for: .sheet(sheet.id)),
                       onZoom: { percent in
                           if workspace.commitEditing() { workspace.setZoom(percent, for: .sheet(sheet.id)) }
                       },
                       canEdit: !workspace.loading && workspace.sessionTask == nil,
                       onTableReady: { [projectID = workspace.projectID] table in
                           workspace.registerWorksheetLinkTable(table, projectID: projectID, sheetID: sheet.id)
                       },
                       onBlockEdit: editBlock,
                       onEnter: { destination in
                           if workspace.error == nil { revealCell = destination }
                       },
                       onEdit: editCell, onRename: { show(.renameColumn($0), name: $0.name) }, onResize: resizeColumn, onSelection: { selectedRows = $0 }, onValueOrder: { orderColumn = $0 },
                       onDescription: { describedColumn = $0 }, onSheetDescription: { describesSheet = true },
                       onClearConditionalFormatting: { clearFormatting($0) },
                       onManageConditionalFormatting: { manageFormatting($0) })
            Divider()
            worksheetTabs
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .onChange(of: workspace.worksheetToolbarRequest, initial: true) { _, request in
            guard let request, request.sheetID == sheet.id, request.projectID == workspace.projectID else { return }
            workspace.worksheetToolbarRequest = nil
            performWorksheetToolbarCommand(request.command)
        }
        .sheet(isPresented: $showsDestination, onDismiss: {
            if let pendingCell { revealCell = pendingCell }
            pendingCell = nil
        }) {
            Form {
                Text("Перейти к ячейке").font(.headline)
                TextField("Строка (1–\(sheet.rowCount))", text: $destinationRow)
                Picker("Столбец", selection: $destinationColumn) {
                    ForEach(sheet.visibleColumns) { column in Text(columnTitle(column)).tag(column.id) }
                }
                HStack {
                    Spacer()
                    Button("Отменить") { showsDestination = false }.keyboardShortcut(.cancelAction)
                    Button("Перейти") {
                        guard let row = validDestinationRow else { return }
                        pendingCell = .init(sheetID: sheet.id, row: row, columnID: destinationColumn)
                        showsDestination = false
                    }.keyboardShortcut(.defaultAction).disabled(validDestinationRow == nil)
                }
            }.padding(19).frame(width: 360)
        }
        .sheet(isPresented: $describesSheet) {
            DescriptionForm.worksheet(sheet, projectURL: workspace.projectURL) { [projectID = workspace.projectID] description in
                guard workspace.projectID == projectID else { return }
                workspace.editSheet(sheet.id, action: "Описание листа") { $0.sheetDescription = description }
            }
        }
        .sheet(item: $describedColumn) { column in
            ColumnDescriptionForm(column: column) { text in
                workspace.editSheet(sheet.id, action: "Описание столбца") { draft in
                    guard let i = draft.columns.firstIndex(where: { $0.id == column.id }) else { return }
                    draft.columns[i].columnDescription = text.isEmpty ? nil : text
                }
            }
        }
        .sheet(item: $orderColumn) { column in
            ValueOrderForm(column: column, workspace: workspace)
        }
        .sheet(item: $highlightColumn) { column in
            Form {
                Text("Светло-зелёная подсветка · " + column.name).font(.headline)
                TextField("Значение больше", text: $highlightText)
                HStack {
                    Spacer()
                    Button("Отменить") { highlightColumn = nil }.keyboardShortcut(.cancelAction)
                    Button("Применить") {
                        guard let threshold = highlightThreshold else { return }
                        workspace.editSheet(sheet.id, action: "Изменить порог подсветки") { draft in
                            guard let index = draft.columns.firstIndex(where: { $0.id == column.id }) else { return }
                            try draft.columns[index].setLightGreenHighlightThreshold(threshold)
                        }
                        highlightColumn = nil
                    }.keyboardShortcut(.defaultAction).disabled(highlightThreshold == nil)
                }
            }.padding(19).frame(width: 380)
        }
        .sheet(item: $formatColumn) { column in
            NumericFormatForm(column: column) { currency, places, notation in
                workspace.editSheet(sheet.id, action: "Формат чисел") { draft in
                    guard let index = draft.columns.firstIndex(where: { $0.id == column.id && $0.kind == .numeric }) else { return }
                    draft.columns[index].currencyFormat = currency
                    draft.columns[index].numericNotation = notation
                    draft.columns[index].fixedDecimalPlaces = places
                }
            }
        }
        .sheet(isPresented: $showsMoveColumns) {
            VStack(alignment: .leading, spacing: 14) {
                Text("Переместить столбцы").font(.headline)
                Text("Выберите один или несколько столбцов. Номера и ссылки в формулах сохранятся.")
                List(sheet.columns, selection: $movingColumns) { column in
                    Text(columnTitle(column)).tag(column.id)
                }
                .accessibilityLabel("Перемещаемые столбцы")
                .frame(height: 210)
                .onChange(of: movingColumns) { _, ids in
                    if let beforeColumn, ids.contains(beforeColumn) { self.beforeColumn = nil }
                }
                positionPicker(excluding: movingColumns)
                HStack {
                    Spacer()
                    Button("Отменить") { showsMoveColumns = false }.keyboardShortcut(.cancelAction)
                    Button("Переместить") {
                        workspace.editSheet(sheet.id, action: "Переместить столбцы") {
                            try $0.moveColumns(movingColumns, before: beforeColumn)
                        }
                        showsMoveColumns = false
                    }
                    .keyboardShortcut(.defaultAction)
                    .disabled(movingColumns.isEmpty || movingColumns.count == sheet.columns.count
                              || workspace.loading || workspace.sessionTask != nil)
                }
            }
            .padding(19)
            .frame(width: 420)
        }
        .sheet(item: $form) { item in
            VStack(alignment: .leading, spacing: 14) {
                Text(item.title).font(.headline)
                TextField("Название", text: $name).textFieldStyle(.roundedBorder)
                if case .addColumn = item {
                    positionPicker(excluding: [])
                    Picker("Тип данных", selection: $kind) {
                        Text("Число").tag(Column.Kind.numeric)
                        Text("Текст").tag(Column.Kind.text)
                        Text("Дата и время").tag(Column.Kind.dateSerial)
                    }
                }
                HStack {
                    Spacer()
                    Button("Отменить") { form = nil }.keyboardShortcut(.cancelAction)
                    Button("Готово") { submit(item) }
                        .keyboardShortcut(.defaultAction)
                        .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .padding(19)
            .frame(width: 340)
        }
    }

    private func positionPicker(excluding ids: Set<String>) -> some View {
        Picker("Поместить перед", selection: $beforeColumn) {
            ForEach(sheet.columns.filter { !ids.contains($0.id) }) { column in
                Text(columnTitle(column)).tag(Optional(column.id))
            }
            Text("В конец листа").tag(nil as String?)
        }
    }

    private var validSelection: IndexSet { IndexSet(selectedRows.filter { $0 < sheet.rowCount }) }

    private var validDestinationRow: Int? {
        guard let number = Int(destinationRow.trimmingCharacters(in: .whitespacesAndNewlines)),
              number > 0, number <= sheet.rowCount,
              sheet.visibleColumns.contains(where: { $0.id == destinationColumn }) else { return nil }
        return number - 1
    }

    private func showDestination() {
        guard let first = sheet.visibleColumns.first, sheet.rowCount > 0 else { return }
        destinationRow = String((validSelection.first ?? 0) + 1)
        if !sheet.visibleColumns.contains(where: { $0.id == destinationColumn }) { destinationColumn = first.id }
        showsDestination = true
    }

    private var worksheetToolbar: some View {
        let items = WorkspaceToolbarLayout.load(toolbarData).items(for: .worksheet)
        let router = WorkspaceToolbarRouter(workspace: workspace, openWindow: presentWindow)
        return ScrollView(.horizontal) {
            HStack(spacing: 8) {
                ForEach(items.actions) { action in
                    WorkspaceToolbarButton(action: action, showsLabels: items.showsLabels, router: router)
                        .disabled((action == .command(.insertRows) || action == .command(.deleteRows)
                                   || action == .command(.insertCells) || action == .command(.clearCells))
                                  && validSelection.isEmpty)
                        .disabled(action == .command(.goToCell) && (sheet.rowCount == 0 || sheet.visibleColumns.isEmpty))
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 6)
            .controlSize(.small)
        }
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityLabel("Панель листа")
        .background(.bar)
        .disabled(workspace.loading || workspace.sessionTask != nil)
    }

    private func performWorksheetToolbarCommand(_ command: WorkspaceToolbarCommand) {
        switch command {
        case .find, .findNext:
            findRequest = .init(projectID: workspace.projectID, sheetID: sheet.id, command: command)
        case .previousBrushed, .nextBrushed:
            guard let row = command.brushedRow(in: workspace.brushedRows(for: sheet), selection: validSelection),
                  let first = sheet.visibleColumns.first else { return }
            let column = workspace.worksheetLinkTable?.linkDestination
            let target = sheet.visibleColumns.first { $0.id == column } ?? first
            revealCell = .init(sheetID: sheet.id, row: row, columnID: target.id)
        case .goToCell: showDestination()
        case .appendRow: appendRow()
        case .insertRows: insertSelectedRows()
        case .deleteRows: deleteSelectedRows()
        case .insertColumn:
            show(.addColumn, name: "")
            beforeColumn = workspace.worksheetLinkTable?.linkDestination ?? sheet.columns.first?.id
        case .moveColumns:
            movingColumns = Set(workspace.worksheetLinkTable?.selectedColumnIDs ?? [])
            beforeColumn = nil
            showsMoveColumns = true
        case .addColumn: show(.addColumn, name: "")
        case .open, .save, .reopen, .analysis, .session, .printProject, .cut, .copy, .paste,
             .undo, .redo, .stopSession, .help, .insertCells, .clearCells: break
        }
    }

    private func appendRow() {
        workspace.editSheet(sheet.id, action: "Добавить строку") {
            try $0.insertRows(count: 1, at: $0.rowCount)
        }
    }

    private func insertSelectedRows() {
        guard let first = validSelection.first else { return }
        let count = validSelection.count
        workspace.editSheet(sheet.id, action: "Вставить строки") {
            try $0.insertRows(count: count, at: first)
        }
    }

    private func deleteSelectedRows() {
        let selection = validSelection
        guard !selection.isEmpty else { return }
        workspace.editSheet(sheet.id, action: "Удалить строки") { try $0.deleteRows(selection) }
    }

    private var sheetMenu: some View {
        Menu {
            Button("Перейти к ячейке…", action: showDestination)
                .disabled(sheet.rowCount == 0 || sheet.visibleColumns.isEmpty)
            Button("К первой ячейке") { revealCell = SheetTable.Boundary.first.destination(in: sheet) }
                .disabled(sheet.rowCount == 0 || sheet.visibleColumns.isEmpty)
            Button("К последней заполненной ячейке") { revealCell = SheetTable.Boundary.lastUsed.destination(in: sheet) }
                .disabled(sheet.rowCount == 0 || sheet.visibleColumns.isEmpty)
            Divider()
            Button("Добавить строку в конец", action: appendRow)
            Button("Вставить строки перед выделением", action: insertSelectedRows)
            .disabled(validSelection.isEmpty)
            Button("Удалить выделенные строки", role: .destructive, action: deleteSelectedRows)
            .disabled(validSelection.isEmpty)

            Menu("Удалить ячейки со сдвигом вверх") {
                ForEach(sheet.columns) { column in
                    Button(columnTitle(column), role: .destructive) {
                        let rows = validSelection
                        workspace.editSheet(sheet.id, action: "Удалить ячейки") {
                            try $0.deleteRows(rows, in: [column.id])
                        }
                    }.disabled(sheet.formulas?[column.id] != nil)
                }
            }.disabled(validSelection.isEmpty || sheet.columns.isEmpty)

            Divider()
            Button("Вставить столбец…") {
                if workspace.commitEditing() { performWorksheetToolbarCommand(.insertColumn) }
            }
            Button("Переместить столбцы…") {
                if workspace.commitEditing() { performWorksheetToolbarCommand(.moveColumns) }
            }
                .disabled(sheet.columns.count < 2)
            Button("Добавить столбец…") { show(.addColumn, name: "") }
            Menu("Видимые столбцы") {
                ForEach(sheet.columns) { column in
                    Toggle(columnTitle(column), isOn: Binding(get: { !column.isHidden }, set: { visible in
                        workspace.editSheet(sheet.id, action: visible ? "Показать столбец" : "Скрыть столбец") { sheet in
                            guard let index = sheet.columns.firstIndex(where: { $0.id == column.id }) else { return }
                            sheet.columns[index].isHidden = !visible
                        }
                    }))
                }
            }.disabled(sheet.columns.isEmpty)
            Menu("Переименовать столбец") {
                ForEach(sheet.columns) { column in
                    Button(columnTitle(column)) { show(.renameColumn(column), name: column.name) }
                }
            }
            .disabled(sheet.columns.isEmpty)
            Menu("Описание столбца") {
                ForEach(sheet.columns) { column in
                    Button(columnTitle(column)) { describedColumn = column }
                }
            }.disabled(sheet.columns.isEmpty)
            Menu("Порядок значений") {
                ForEach(sheet.columns.filter { $0.kind == .text }) { column in
                    Button(columnTitle(column)) { orderColumn = column }
                }
            }.disabled(!sheet.columns.contains { $0.kind == .text })
            Menu("Выделить значения больше…") {
                ForEach(sheet.columns.filter { $0.kind == .numeric }) { column in
                    Button(columnTitle(column)) {
                        highlightText = String(column.lightGreenHighlightThreshold ?? 0)
                        highlightColumn = column
                    }.disabled(column.hasConditionalFormatting && column.lightGreenHighlightThreshold == nil)
                }
            }.disabled(!sheet.columns.contains { $0.kind == .numeric })
            Button("Управление правилами подсветки…") { manageFormatting(nil) }
                .disabled(!sheet.columns.contains(where: \.hasConditionalFormatting))
            Menu("Удалить правила условного форматирования") {
                ForEach(sheet.columns.filter(\.hasConditionalFormatting)) { column in
                    Button(columnTitle(column)) { clearFormatting(column.id) }
                }
                Divider()
                Button("Со всего листа") { clearFormatting(nil) }
            }.disabled(!sheet.columns.contains(where: \.hasConditionalFormatting))
            Menu("Формат чисел") {
                ForEach(sheet.columns.filter { $0.kind == .numeric }) { column in
                    Button(columnTitle(column)) { formatColumn = column }
                }
            }
            .disabled(!sheet.columns.contains { $0.kind == .numeric })
            Menu("Удалить столбец") {
                ForEach(sheet.columns) { column in
                    Button(columnTitle(column), role: .destructive) {
                        workspace.editSheet(sheet.id, action: "Удалить столбец") {
                            try $0.deleteColumn(id: column.id)
                        }
                    }
                }
            }
            .disabled(sheet.columns.isEmpty)
            if let formulas = sheet.formulas, !formulas.isEmpty {
                Menu("Снять формулу") {
                    ForEach(formulas.keys.sorted(), id: \.self) { id in
                        Button(id) { workspace.runSession("RFORMULA \(id)", action: "Снять формулу") }
                    }
                }
                .disabled(workspace.sessionTask != nil)
            }
            Menu("Сортировать весь лист") {
                sortMenu("По возрастанию", ascending: true)
                sortMenu("По убыванию", ascending: false)
            }
            .disabled(sheet.rowCount < 2 || sheet.columns.isEmpty)

            Divider()
            worksheetInfoButton(sheet.id)
            Button("Описание листа…") { describesSheet = true }
            Button("Новый лист…") { show(.newSheet, name: "Новый лист") }
            Button("Переименовать текущий лист…") { show(.renameSheet(sheet.id), name: sheet.name) }
            Button("Дублировать текущий лист") {
                workspace.changeWorkbook("Дублировать лист") { try $0.duplicateSheet(id: sheet.id) }
            }
            Button("Удалить текущий лист", role: .destructive) {
                workspace.changeWorkbook("Удалить лист") {
                    try $0.deleteSheet(id: sheet.id)
                    return $0.sheets.first?.id
                }
            }
            .disabled((workspace.project?.workbook.sheets.count ?? 0) <= 1)
        } label: {
            Label("Правка листа", systemImage: "tablecells.badge.ellipsis")
        }
        .accessibilityLabel("Правка листа")
    }

    private var worksheetTabs: some View {
        ScrollViewReader { reader in
            ScrollView(.horizontal) {
                HStack(spacing: 2) {
                    ForEach(workspace.project?.workbook.sheets ?? []) { tab in
                        Text(tab.name)
                            .lineLimit(1)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(tab.id == sheet.id ? Color.accentColor.opacity(0.15) : .clear)
                            .contentShape(Rectangle())
                            .gesture(TapGesture(count: 2).exclusively(before: TapGesture()).onEnded { tap in
                                guard workspace.commitEditing() else { return }
                                switch tap {
                                case .first: show(.renameSheet(tab.id), name: tab.name)
                                case .second: workspace.selection = .sheet(tab.id)
                                }
                            })
                            .accessibilityAddTraits(tab.id == sheet.id ? [.isButton, .isSelected] : .isButton)
                            .accessibilityAction {
                                if workspace.commitEditing() { workspace.selection = .sheet(tab.id) }
                            }
                            .contextMenu {
                                worksheetInfoButton(tab.id)
                                Button("Переименовать лист…") {
                                    if workspace.commitEditing() { show(.renameSheet(tab.id), name: tab.name) }
                                }
                            }
                            .id(tab.id)
                    }
                }
            }
            .onAppear { reader.scrollTo(sheet.id) }
        }
        .fixedSize(horizontal: false, vertical: true)
        .disabled(workspace.loading)
    }

    private func worksheetInfoButton(_ id: Int) -> some View {
        Button("Сведения о рабочем листе") {
            guard workspace.sessionTask == nil, workspace.commitEditing() else { return }
            workspace.activeSheetID = id
            workspace.selection = .sheet(id)
            workspace.runSession("INFO.", action: "Сведения о рабочем листе")
        }
        .disabled(workspace.sessionTask != nil)
    }

    private func sortMenu(_ title: String, ascending: Bool) -> some View {
        Menu(title) {
            ForEach(sheet.columns) { column in
                Button(columnTitle(column)) {
                    workspace.editSheet(sheet.id, action: "Сортировка") {
                        try $0.sortRows(by: column.id, ascending: ascending)
                    }
                }
            }
        }
    }

    private var highlightThreshold: Double? {
        let text = highlightText.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: ",", with: ".")
        guard let value = Double(text), value.isFinite else { return nil }
        return value
    }

    private func manageFormatting(_ columnID: String?) {
        guard workspace.commitEditing(), workspace.sessionTask == nil else { return }
        WorkspaceDialogLauncher(action: presentWindow, workspace: workspace)(
            id: "conditional-format-manage",
            value: ManageConditionalFormatsDialog.Request(projectID: workspace.projectID, sheetID: sheet.id, columnID: columnID))
    }

    private func clearFormatting(_ columnID: String?) {
        workspace.editSheet(sheet.id, action: "Удалить правила условного форматирования") {
            $0.clearConditionalFormatting(columnID: columnID)
        }
    }

    private func resizeColumn(_ id: String, _ characters: Double) {
        workspace.editSheet(sheet.id, action: "Ширина столбца") { draft in
            guard let index = draft.columns.firstIndex(where: { $0.id == id }) else { return }
            try draft.columns[index].setDisplayWidth(characters: characters)
        }
    }

    private func editBlock(_ change: SheetTable.BlockEdit) {
        guard workspace.sessionTask == nil else { return }
        switch change {
        case let .insert(rows, columns):
            workspace.editSheet(sheet.id, action: "Вставить пустые ячейки") { try $0.insertCells(rows: rows, columns: columns) }
        case let .clear(rows, columns):
            workspace.editSheet(sheet.id, action: "Очистить ячейки") { try $0.clearCells(rows: rows, columns: columns) }
        case let .delete(rows, columns, action):
            workspace.editSheet(sheet.id, action: action) { try $0.deleteRows(rows, in: columns) }
        case let .paste(text, rows, columns, kinds, dates):
            workspace.editSheet(sheet.id, action: "Вставить из буфера") {
                try $0.pasteCells(text, rows: rows, columns: columns, sourceKinds: kinds, dateClipboardData: dates)
            }
        }
    }

    private func editCell(row: Int, column: String, text: String) {
        workspace.editSheet(sheet.id, action: "Изменить ячейку") {
            try $0.editCell(row: row, columnID: column, text: text)
        }
    }

    private func columnTitle(_ column: Column) -> String {
        column.name == column.id ? column.id : "\(column.id) · \(column.name)"
    }

    private func show(_ requestedForm: NameForm, name: String) {
        self.name = name
        beforeColumn = nil
        kind = .numeric
        form = requestedForm
    }

    private func submit(_ submittedForm: NameForm) {
        let title = name
        switch submittedForm {
        case .addColumn:
            workspace.editSheet(sheet.id, action: "Добавить столбец") {
                try $0.addColumn(name: title, kind: kind)
                if let beforeColumn, let id = $0.columns.last?.id {
                    try $0.moveColumns([id], before: beforeColumn)
                }
            }
        case .renameColumn(let column):
            workspace.editSheet(sheet.id, action: "Переименовать столбец") {
                try $0.renameColumn(id: column.id, name: title)
            }
        case .newSheet:
            workspace.changeWorkbook("Новый лист") { try $0.addSheet(name: title, enterAcross: workspace.preferences.enterAcross ?? false, columnWidth: workspace.preferences.newColumnWidth ?? 8) }
        case .renameSheet(let id):
            workspace.changeWorkbook("Переименовать лист") {
                try $0.renameSheet(id: id, name: title)
                return id
            }
        }
        form = nil
    }
}

struct DescriptionForm: View {
    let title: String
    let projectLocation: String
    private let helpSubject: String
    private let save: (Worksheet.Description) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var description: Worksheet.Description
    @State private var showsHelp = false

    private init(title: String, description: Worksheet.Description, projectURL: URL?, helpSubject: String,
                 save: @escaping (Worksheet.Description) -> Void) {
        self.title = title
        self.projectLocation = projectURL?.deletingLastPathComponent().path ?? "Проект ещё не сохранён"
        self.helpSubject = helpSubject
        self.save = save
        _description = State(initialValue: description)
    }

    static func project(_ book: Workbook, projectURL: URL?, save: @escaping (Worksheet.Description) -> Void) -> Self {
        Self(title: "Описание проекта · " + book.name, description: book.projectDescription ?? .init(),
             projectURL: projectURL, helpSubject: "проектом", save: save)
    }

    static func worksheet(_ sheet: Worksheet, projectURL: URL?, save: @escaping (Worksheet.Description) -> Void) -> Self {
        Self(title: "Описание · " + sheet.name, description: sheet.sheetDescription,
             projectURL: projectURL, helpSubject: "листом", save: save)
    }

    var body: some View {
        Form {
            Text(title).font(.headline)
            LabeledContent("Расположение") {
                Text(verbatim: projectLocation).lineLimit(2).truncationMode(.middle).textSelection(.enabled)
            }
            TextField("Автор", text: $description.creator)
            TextField("Дата", text: $description.date)
            Text("Комментарии")
            TextEditor(text: $description.comments).accessibilityLabel("Комментарии").frame(height: 100)
            HStack {
                Button("Справка") { showsHelp = true }
                    .popover(isPresented: $showsHelp, arrowEdge: .bottom) {
                        VStack(alignment: .leading, spacing: 8) {
                            Text(title).font(.headline)
                            Text("Автор, дата и комментарии сохраняются вместе с \(helpSubject). Например, дату можно ввести как 18.12.2026.")
                            Text("В поле «Расположение» указана папка файла проекта.")
                        }
                        .padding().frame(width: 310)
                    }
                Spacer()
                Button("Отменить") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Готово") { save(description); dismiss() }.keyboardShortcut(.defaultAction)
            }
        }.padding(19).frame(width: 420)
    }
}

private struct ColumnDescriptionForm: View {
    let column: Column
    let save: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var text: String

    init(column: Column, save: @escaping (String) -> Void) {
        self.column = column
        self.save = save
        _text = State(initialValue: column.columnDescription ?? "")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Описание · " + column.name).font(.headline)
            TextEditor(text: $text).accessibilityLabel("Описание столбца").frame(height: 100)
            HStack {
                Spacer()
                Button("Отменить") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Готово") { save(text); dismiss() }.keyboardShortcut(.defaultAction)
            }
        }.padding(19).frame(width: 340)
    }
}

private struct NumericFormatForm: View {
    let column: Column
    let save: (Column.CurrencyFormat?, Int?, Column.NumericNotation?) -> Void
    @Environment(\.dismiss) private var dismiss
    private enum Mode { case automatic, fixed, exponential, currency, percentage }
    @State private var mode: Mode
    @State private var places: Int
    @State private var format: Column.CurrencyFormat

    init(column: Column, save: @escaping (Column.CurrencyFormat?, Int?, Column.NumericNotation?) -> Void) {
        self.column = column
        self.save = save
        let initialMode: Mode = switch column.numericNotation {
        case .exponential: .exponential
        case .percentage: .percentage
        case nil: column.currencyFormat != nil ? .currency : (column.fixedDecimalPlaces == nil ? .automatic : .fixed)
        }
        _mode = State(initialValue: initialMode)
        _places = State(initialValue: column.fixedDecimalPlaces ?? 2)
        _format = State(initialValue: column.currencyFormat ?? Column.CurrencyFormat(locale: .current))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(column.name).font(.headline)
            Picker("Формат чисел", selection: $mode) {
                Text("Автоматический").tag(Mode.automatic)
                Text("Фиксированное число знаков").tag(Mode.fixed)
                Text("Экспоненциальный").tag(Mode.exponential)
                Text("Денежный").tag(Mode.currency)
                Text("Процентный").tag(Mode.percentage)
            }
            if mode == .fixed || mode == .exponential || mode == .percentage {
                Stepper("Десятичных знаков: " + String(places), value: $places, in: 0...16)
            }
            if mode == .currency {
                TextField("Символ валюты", text: $format.symbol)
                Stepper("Десятичных знаков: " + String(format.decimals), value: $format.decimals, in: 0...30)
                Picker("Положение символа", selection: $format.placement) {
                    Text("Перед числом").tag(0)
                    Text("После числа").tag(1)
                    Text("Перед числом с пробелом").tag(2)
                    Text("После числа с пробелом").tag(3)
                }
                Toggle("Минус перед отрицательной суммой", isOn: $format.negativeSign)
                if let sample = format.display(-1234.56) { Text(sample).monospacedDigit() }
            }
            HStack {
                Spacer()
                Button("Отменить") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Готово") {
                    save(mode == .currency ? format : nil, mode == .currency || mode == .automatic ? nil : places,
                         mode == .percentage ? .percentage : (mode == .exponential ? .exponential : nil))
                    dismiss()
                }.keyboardShortcut(.defaultAction)
            }
        }.padding(20).frame(width: 380)
    }
}
