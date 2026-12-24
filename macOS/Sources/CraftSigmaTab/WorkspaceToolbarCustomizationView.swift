import SwiftUI

struct WorkspaceToolbarCustomizationView: View {
    private enum Page: String, CaseIterable {
        case toolbars = "Панели"
        case menus = "Меню"
        case keys = "Клавиши"
    }

    private enum Selection: Hashable {
        case builtIn(WorkspaceToolbar)
        case panel(UUID)
        case menu(UUID)
    }

    @Environment(\.dismiss) private var dismiss
    @State private var draft: WorkspaceToolbarLayout
    @State private var page = Page.toolbars
    @State private var selection: Selection? = .builtIn(.standard)
    @State private var search = ""
    @State private var shortcutCommand = WorkspaceToolbar.Action.command(.open).id
    @State private var shortcutKey = ""
    let save: (WorkspaceToolbarLayout) -> Void

    init(layout: WorkspaceToolbarLayout, save: @escaping (WorkspaceToolbarLayout) -> Void) {
        _draft = State(initialValue: layout)
        self.save = save
    }

    private static let catalog = WorkspaceToolbar.actionsByID.values.sorted {
        let result = $0.title.localizedStandardCompare($1.title)
        return result == .orderedSame ? $0.id < $1.id : result == .orderedAscending
    }
    private static let duplicatedTitles = Set(Dictionary(grouping: catalog, by: \.title).filter { $0.value.count > 1 }.keys)

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Настройка рабочего пространства").font(.headline)
            Picker("Раздел", selection: $page) {
                ForEach(Page.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .onChange(of: page) { _, current in
                selection = current == .toolbars ? .builtIn(.standard) : draft.customMenus.first.map { .menu($0.id) }
                search = ""
            }

            if page == .keys {
                keyboardEditor
            } else {
                HStack(spacing: 16) {
                    groups
                    Divider()
                    if let selection {
                        itemEditor(selection)
                    } else {
                        ContentUnavailableView(page == .toolbars ? "Выберите панель" : "Создайте меню",
                                               systemImage: "rectangle.3.group")
                    }
                }
            }

            Divider()
            HStack {
                if !validNames { Text("Введите разные непустые названия.").foregroundStyle(.secondary) }
                Spacer()
                Button("Отменить", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Применить") {
                    save(draft)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(!validNames)
            }
        }
        .padding(20)
        .frame(width: 730, height: 500)
    }

    private var groups: some View {
        VStack(alignment: .leading, spacing: 8) {
            List(selection: $selection) {
                if page == .toolbars {
                    Section("Встроенные панели") {
                        ForEach(WorkspaceToolbar.allCases) { toolbar in
                            Text(toolbar.title).tag(Selection.builtIn(toolbar))
                        }
                    }
                    Section("Свои панели") {
                        ForEach(draft.customPanels) { panel in
                            Text(panel.name).tag(Selection.panel(panel.id))
                        }
                    }
                } else {
                    ForEach(draft.customMenus) { menu in
                        Text(menu.name).tag(Selection.menu(menu.id))
                    }
                }
            }
            .listStyle(.sidebar)
            Button(page == .toolbars ? "Создать панель" : "Создать меню", action: addGroup)
        }
        .frame(width: 205)
    }

    private func itemEditor(_ selection: Selection) -> some View {
        let content = items(for: selection)
        return VStack(alignment: .leading, spacing: 10) {
            if let group = group(for: selection) {
                TextField("Название", text: Binding(get: { self.group(for: selection)?.name ?? group.name }, set: { title in
                    updateGroup(selection) { $0.name = title }
                }))
                .accessibilityLabel("Название")
            }
            if page == .toolbars {
                Toggle("Подписи кнопок", isOn: Binding(get: { items(for: selection).showsLabels }, set: { visible in
                    changeItems(selection) { $0.showsLabels = visible }
                }))
            }

            let actions = content.actions
            List {
                ForEach(Array(actions.enumerated()), id: \.element.id) { index, action in
                    HStack {
                        Image(systemName: "line.3.horizontal").foregroundStyle(.secondary).accessibilityHidden(true)
                        Text(action.title).lineLimit(1)
                        Spacer()
                        Button { changeItems(selection) { $0.move(action.id, by: -1) } } label: {
                            Image(systemName: "chevron.up")
                        }
                        .accessibilityLabel("Выше: \(action.title)")
                        .disabled(index == 0)
                        Button { changeItems(selection) { $0.move(action.id, by: 1) } } label: {
                            Image(systemName: "chevron.down")
                        }
                        .accessibilityLabel("Ниже: \(action.title)")
                        .disabled(index == actions.count - 1)
                        Button {
                            changeItems(selection) { $0.commandIDs.removeAll { $0 == action.id } }
                        } label: { Image(systemName: "minus.circle") }
                        .accessibilityLabel("Удалить: \(action.title)")
                    }
                    .buttonStyle(.borderless)
                    .padding(.vertical, 3)
                }
                .onMove { offsets, destination in
                    changeItems(selection) { $0.move(fromOffsets: offsets, toOffset: destination) }
                }
            }
            .listStyle(.plain)
            .accessibilityLabel("Порядок команд")
            .help("Перетащите команду или используйте стрелки, чтобы изменить порядок.")
            Divider()
            TextField("Поиск команды", text: $search)
            let available = filteredCatalog.filter { !content.commandIDs.contains($0.id) }
            HStack {
                Menu("Добавить команду") {
                    ForEach(available) { action in
                        Button(catalogTitle(action)) { changeItems(selection) { $0.commandIDs.append(action.id) } }
                    }
                }.disabled(available.isEmpty)
                Spacer()
                switch selection {
                case .builtIn(let toolbar):
                    Button("Сбросить панель") { draft.overrides.removeValue(forKey: toolbar.rawValue) }
                        .disabled(draft.overrides[toolbar.rawValue] == nil)
                case .panel, .menu:
                    Button(page == .toolbars ? "Удалить панель" : "Удалить меню", role: .destructive) {
                        removeGroup(selection)
                    }
                }
            }
            .padding(.vertical, 4)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var keyboardEditor: some View {
        let conflict = draft.shortcutConflict(shortcutKey, excluding: shortcutCommand)
        return VStack(alignment: .leading, spacing: 12) {
            TextField("Поиск команды", text: $search)
            Picker("Команда", selection: $shortcutCommand) {
                ForEach(filteredCatalog.filter { $0.id != shortcutCommand }) {
                    Text(catalogTitle($0)).tag($0.id)
                }
                if let action = WorkspaceToolbar.actionsByID[shortcutCommand] {
                    Text(catalogTitle(action)).tag(action.id)
                }
            }
            .onChange(of: shortcutCommand, initial: true) { _, command in
                shortcutKey = draft.activeShortcut(for: command) ?? ""
            }
            HStack {
                Text("⌘⌥")
                Picker("Клавиша", selection: $shortcutKey) {
                    Text("Выберите клавишу").tag("")
                    ForEach(WorkspaceToolbarLayout.shortcutKeys, id: \.self) { key in
                        Text(key.uppercased()).tag(key)
                    }
                }
                .labelsHidden()
                .frame(width: 145)
                Button("Назначить") { draft.assignShortcut(shortcutKey, to: shortcutCommand) }
                    .disabled(shortcutKey.isEmpty || conflict != nil)
                Button("Удалить сочетание") {
                    draft.assignShortcut("", to: shortcutCommand)
                    shortcutKey = ""
                }.disabled(draft.shortcuts[shortcutCommand] == nil)
            }
            if let conflict, !shortcutKey.isEmpty {
                let owner = WorkspaceToolbar.actionsByID[conflict].map(catalogTitle) ?? "Недоступная команда"
                Text("Сочетание ⌘⌥\(shortcutKey.uppercased()) занято командой «\(owner)». Выберите другую клавишу или удалите назначение.")
                    .foregroundStyle(.secondary)
            }
            List {
                ForEach(draft.shortcuts.keys.sorted(), id: \.self) { id in
                    if let key = draft.shortcuts[id] {
                        HStack {
                            if let action = WorkspaceToolbar.actionsByID[id] {
                                Text(catalogTitle(action))
                                if draft.activeShortcut(for: id) == nil {
                                    Text("Выберите другую клавишу").foregroundStyle(.secondary)
                                }
                            } else {
                                Text("Недоступная команда").help(id)
                                Button("Удалить сочетание") { draft.assignShortcut("", to: id) }
                                    .buttonStyle(.borderless)
                                    .accessibilityLabel("Удалить сочетание ⌘⌥\(key.uppercased())")
                            }
                            Spacer()
                            Text("⌘⌥\(key.uppercased())").monospaced()
                        }
                    }
                }
            }
            Button("Сбросить сочетания") {
                draft.shortcuts.removeAll()
                shortcutKey = ""
            }.disabled(draft.shortcuts.isEmpty)
        }
    }

    private var filteredCatalog: [WorkspaceToolbar.Action] {
        search.isEmpty ? Self.catalog : Self.catalog.filter { catalogTitle($0).localizedStandardContains(search) }
    }

    private func catalogTitle(_ action: WorkspaceToolbar.Action) -> String {
        guard Self.duplicatedTitles.contains(action.title),
              let group = WorkspaceToolbar.allCases.first(where: { $0.actions.contains(action) }) else {
            return action.title
        }
        return "\(action.title) · \(group.title)"
    }

    private func items(for selection: Selection) -> WorkspaceToolbarItems {
        if case .builtIn(let toolbar) = selection { return draft.items(for: toolbar) }
        return group(for: selection)?.items ?? WorkspaceToolbarItems()
    }

    private func changeItems(_ selection: Selection, _ update: (inout WorkspaceToolbarItems) -> Void) {
        var value = items(for: selection)
        update(&value)
        if case .builtIn(let toolbar) = selection {
            draft.overrides[toolbar.rawValue] = value
        } else {
            updateGroup(selection) { $0.items = value }
        }
    }

    private func group(for selection: Selection) -> WorkspaceToolbarGroup? {
        switch selection {
        case .panel(let id): draft.customPanels.first { $0.id == id }
        case .menu(let id): draft.customMenus.first { $0.id == id }
        case .builtIn: nil
        }
    }

    private func updateGroup(_ selection: Selection, _ update: (inout WorkspaceToolbarGroup) -> Void) {
        switch selection {
        case .panel(let id):
            if let index = draft.customPanels.firstIndex(where: { $0.id == id }) { update(&draft.customPanels[index]) }
        case .menu(let id):
            if let index = draft.customMenus.firstIndex(where: { $0.id == id }) { update(&draft.customMenus[index]) }
        case .builtIn: break
        }
    }

    private func addGroup() {
        let isPanel = page == .toolbars
        let names = isPanel ? draft.customPanels.map(\.name) : draft.customMenus.map(\.name)
        let prefix = isPanel ? "Панель" : "Меню"
        let normalized = Set(names.map(normalize))
        let used = (1...).first { !normalized.contains(normalize("\(prefix) \($0)")) } ?? 1
        let group = WorkspaceToolbarGroup(name: "\(prefix) \(used)")
        if isPanel {
            draft.customPanels.append(group)
            selection = .panel(group.id)
        } else {
            draft.customMenus.append(group)
            selection = .menu(group.id)
        }
        search = ""
    }

    private func removeGroup(_ target: Selection) {
        switch target {
        case .panel(let id):
            draft.customPanels.removeAll { $0.id == id }
            selection = .builtIn(.standard)
        case .menu(let id):
            draft.customMenus.removeAll { $0.id == id }
            selection = draft.customMenus.first.map { .menu($0.id) }
        case .builtIn: break
        }
    }

    private var validNames: Bool {
        let panes = (WorkspaceToolbar.allCases.map(\.title) + draft.customPanels.map(\.name)).map(normalize)
        let menus = draft.customMenus.map { normalize($0.name) }
        return !panes.contains("") && !menus.contains("") && Set(panes).count == panes.count && Set(menus).count == menus.count
    }

    private func normalize(_ title: String) -> String {
        title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }
}
