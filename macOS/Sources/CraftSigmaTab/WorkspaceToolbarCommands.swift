import SwiftUI

struct WorkspaceToolbarCommands: Commands {
    @AppStorage(WorkspaceToolbar.visibilityKey) private var toolbarVisibility = WorkspaceToolbar.defaultVisibility
    @AppStorage(WorkspaceToolbarLayout.storageKey) private var toolbarData = Data()
    let workspace: Workspace
    let openWindow: OpenWindowAction

    private var layout: WorkspaceToolbarLayout { .load(toolbarData) }
    private var router: WorkspaceToolbarRouter { .init(workspace: workspace, openWindow: openWindow) }

    var body: some Commands {
        CommandGroup(after: .pasteboard) {
            Button("Найти на листе…") { router.run(.command(.find)) }
                .keyboardShortcut("f")
                .disabled(!router.canRun(.command(.find)))
            Button("Найти далее") { router.run(.command(.findNext)) }
                .keyboardShortcut("g")
                .disabled(!router.canRun(.command(.findNext)))
        }
        CommandGroup(after: .sidebar) {
            Menu("Панели инструментов") {
                ForEach(WorkspaceToolbar.allCases) { toolbar in
                    Toggle(toolbar.title, isOn: Binding(
                        get: { toolbar.isVisible(in: toolbarVisibility) },
                        set: { toolbar.setVisible($0, in: &toolbarVisibility) }
                    ))
                }
                if !layout.customPanels.isEmpty {
                    Divider()
                    ForEach(layout.customPanels) { panel in
                        Toggle(panel.name, isOn: Binding(
                            get: { layout.customPanels.first { $0.id == panel.id }?.isVisible ?? false },
                            set: { setVisible($0, panelID: panel.id) }
                        ))
                    }
                }
            }
            Button("Настроить…") {
                if workspace.commitEditing() { workspace.showsToolbarCustomization = true }
            }
        }
        if !layout.customMenus.isEmpty || !layout.shortcuts.isEmpty {
            CommandMenu("Мои команды") {
                ForEach(layout.customMenus) { menu in
                    Menu(menu.name) {
                        ForEach(menu.items.actions) { action in
                            Button(action.title) { router.run(action) }
                                .disabled(!router.canRun(action))
                        }
                    }
                }
                if !layout.customMenus.isEmpty && !layout.shortcuts.isEmpty { Divider() }
                ForEach(layout.shortcuts.keys.sorted(), id: \.self) { id in
                    if let action = WorkspaceToolbar.actionsByID[id] {
                        Button(action.title) { router.run(action) }
                            .keyboardShortcut(layout.activeShortcut(for: id)?.first.map {
                                KeyboardShortcut(KeyEquivalent($0), modifiers: [.command, .option])
                            })
                            .disabled(!router.canRun(action))
                    }
                }
            }
        }
    }

    private func setVisible(_ visible: Bool, panelID: UUID) {
        var updated = layout
        guard let index = updated.customPanels.firstIndex(where: { $0.id == panelID }) else { return }
        updated.customPanels[index].isVisible = visible
        do { toolbarData = try JSONEncoder().encode(updated) }
        catch { workspace.error = error.localizedDescription }
    }
}
