import Foundation

enum WorkspaceToolbarCommand: String {
    case open, save, reopen, analysis, session
    case goToCell, appendRow, insertRows, deleteRows, addColumn

    var title: String {
        switch self {
        case .open: "Открыть…"
        case .save: "Сохранить"
        case .reopen: "Изменить последний диалог"
        case .analysis: "Анализ"
        case .session: "Команды сессии"
        case .goToCell: "Перейти к ячейке…"
        case .appendRow: "Добавить строку"
        case .insertRows: "Вставить строки"
        case .deleteRows: "Удалить строки"
        case .addColumn: "Добавить столбец…"
        }
    }

    var symbol: String {
        switch self {
        case .open: "folder"
        case .save: "square.and.arrow.down"
        case .reopen: "rectangle.and.pencil.and.ellipsis"
        case .analysis: "sidebar.right"
        case .session: "terminal"
        case .goToCell: "scope"
        case .appendRow: "plus.rectangle"
        case .insertRows: "rectangle.split.1x2"
        case .deleteRows: "minus.rectangle"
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
        guard let origin = commandIDs.firstIndex(of: id) else { return }
        let destination = origin + offset
        guard commandIDs.indices.contains(destination) else { return }
        commandIDs.swapAt(origin, destination)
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
    static let shortcutKeys = "abcdefghijklmnopqrstuvwxyz0123456789".map(String.init)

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

    @discardableResult
    mutating func assignShortcut(_ input: String, to id: String) -> Bool {
        let key = input.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard WorkspaceToolbar.actionsByID[id] != nil else { return false }
        if key.isEmpty {
            shortcuts.removeValue(forKey: id)
            return true
        }
        guard Self.shortcutKeys.contains(key),
              !shortcuts.contains(where: { $0.key != id && $0.value == key }) else { return false }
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
