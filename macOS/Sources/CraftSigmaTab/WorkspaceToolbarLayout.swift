import SwiftUI

enum WorkspaceToolbarCommand: String {
    case find, findNext
    case open, save, reopen, analysis, session
    case printProject, cut, copy, paste, undo, redo, stopSession, help, clearCells
    case previousBrushed, nextBrushed
    case insertColumn, moveColumns
    case insertCells, goToCell, appendRow, insertRows, deleteRows, addColumn

    // Graph brushing uses 1-based row numbers. The table uses 0-based indexes.
    func brushedRow(in rows: IndexSet, selection: IndexSet) -> Int? {
        let number: Int?
        switch self {
        case .previousBrushed:
            number = selection.first.flatMap { rows.integerLessThan($0 + 1) } ?? rows.last
        case .nextBrushed:
            number = selection.last.flatMap { rows.integerGreaterThan($0 + 1) } ?? rows.first
        default: return nil
        }
        return number.map { $0 - 1 }
    }

    var title: String {
        switch self {
        case .previousBrushed: "Предыдущая строка, выделенная на графике"
        case .nextBrushed: "Следующая строка, выделенная на графике"
        case .open: "Открыть…"
        case .printProject: "Печать…"
        case .cut: "Вырезать"
        case .copy: "Копировать"
        case .paste: "Вставить"
        case .undo: "Отменить правку листа"
        case .redo: "Повторить правку листа"
        case .stopSession: "Остановить выполнение команд"
        case .help: "Справка"
        case .clearCells: "Очистить ячейки"
        case .find: "Найти на листе…"
        case .findNext: "Найти далее"
        case .save: "Сохранить"
        case .reopen: "Изменить последний диалог"
        case .analysis: "Анализ"
        case .session: "Команды сессии"
        case .insertCells: "Вставить пустые ячейки со сдвигом вниз"
        case .goToCell: "Перейти к ячейке…"
        case .appendRow: "Добавить строку"
        case .insertRows: "Вставить строки"
        case .deleteRows: "Удалить строки"
        case .insertColumn: "Вставить столбец…"
        case .moveColumns: "Переместить столбцы…"
        case .addColumn: "Добавить столбец…"
        }
    }

    var symbol: String {
        switch self {
        case .previousBrushed: "arrow.up.circle"
        case .nextBrushed: "arrow.down.circle"
        case .find: "magnifyingglass"
        case .findNext: "arrow.right.circle"
        case .open: "folder"
        case .printProject: "printer"
        case .cut: "scissors"
        case .copy: "doc.on.doc"
        case .paste: "doc.on.clipboard"
        case .undo: "arrow.uturn.backward"
        case .redo: "arrow.uturn.forward"
        case .stopSession: "stop.circle"
        case .help: "questionmark.circle"
        case .clearCells: "eraser"
        case .save: "square.and.arrow.down"
        case .reopen: "rectangle.and.pencil.and.ellipsis"
        case .analysis: "sidebar.right"
        case .session: "terminal"
        case .insertCells: "arrow.down.square"
        case .goToCell: "scope"
        case .appendRow: "plus.rectangle"
        case .insertRows: "rectangle.split.1x2"
        case .deleteRows: "minus.rectangle"
        case .insertColumn: "plus.rectangle.on.rectangle"
        case .moveColumns: "arrow.left.and.right"
        case .addColumn: "rectangle.split.2x1"
        }
    }
}

struct WorkspaceToolbarItems: Codable, Equatable {
    var commandIDs: [String] = []
    var showsLabels = true

    var actions: [WorkspaceToolbar.Action] {
        var seen: Set<String> = []
        return commandIDs.compactMap { id in
            seen.insert(id).inserted ? WorkspaceToolbar.actionsByID[id] : nil
        }
    }

    mutating func move(_ id: String, by offset: Int) {
        let visible = actions
        guard let origin = visible.firstIndex(where: { $0.id == id }),
              offset == -1 || offset == 1, visible.indices.contains(origin + offset) else { return }
        move(fromOffsets: IndexSet(integer: origin), toOffset: offset < 0 ? origin - 1 : origin + 2)
    }

    mutating func move(fromOffsets offsets: IndexSet, toOffset destination: Int) {
        var visible = actions.map(\.id)
        guard let last = offsets.last, last < visible.count, (0...visible.count).contains(destination) else { return }
        visible.move(fromOffsets: offsets, toOffset: destination)
        // Keep unavailable commands in their original slots when editing an older layout.
        var seen = Set<String>()
        commandIDs = commandIDs.filter { seen.insert($0).inserted }
        var next = visible.makeIterator()
        for index in commandIDs.indices where WorkspaceToolbar.actionsByID[commandIDs[index]] != nil {
            if let id = next.next() { commandIDs[index] = id }
        }
    }
}

struct WorkspaceToolbarGroup: Identifiable, Codable, Equatable {
    var id = UUID()
    var name: String
    var items = WorkspaceToolbarItems()
    var isVisible = true
}

struct WorkspaceToolbarLayout: Codable, Equatable {
    static let storageKey = "sigma.workspaceToolbarLayout.v1"
    // macOS uses Command-Option-H/M/Q/W for application and window commands.
    static let shortcutKeys = "abcdefghijklmnopqrstuvwxyz0123456789".filter { !"hmqw".contains($0) }.map(String.init)

    var overrides: [Int: WorkspaceToolbarItems] = [:]
    var customPanels: [WorkspaceToolbarGroup] = []
    var customMenus: [WorkspaceToolbarGroup] = []
    var shortcuts: [String: String] = [:]

    static func load(_ data: Data) -> Self {
        (try? JSONDecoder().decode(Self.self, from: data)) ?? Self()
    }

    func items(for toolbar: WorkspaceToolbar) -> WorkspaceToolbarItems {
        overrides[toolbar.rawValue] ?? WorkspaceToolbarItems(
            commandIDs: toolbar.actions.map(\.id), showsLabels: toolbar != .standard
        )
    }

    func shortcutConflict(_ key: String, excluding id: String) -> String? {
        shortcuts.keys.filter { $0 != id && shortcuts[$0] == key }.min()
    }

    func activeShortcut(for id: String) -> String? {
        guard let key = shortcuts[id], Self.shortcutKeys.contains(key),
              WorkspaceToolbar.actionsByID[id] != nil, shortcutConflict(key, excluding: id) == nil else { return nil }
        return key
    }

    @discardableResult
    mutating func assignShortcut(_ input: String, to id: String) -> Bool {
        let key = input.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard WorkspaceToolbar.actionsByID[id] != nil || (key.isEmpty && shortcuts[id] != nil) else { return false }
        if key.isEmpty {
            shortcuts.removeValue(forKey: id)
            return true
        }
        guard Self.shortcutKeys.contains(key),
              shortcutConflict(key, excluding: id) == nil else { return false }
        shortcuts[id] = key
        return true
    }
}

struct WorkspaceWorksheetToolbarRequest: Equatable {
    let id = UUID()
    let projectID: UUID
    let sheetID: Int
    let command: WorkspaceToolbarCommand
}
