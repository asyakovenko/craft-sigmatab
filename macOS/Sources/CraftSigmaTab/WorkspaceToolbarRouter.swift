import SwiftUI
import SigmaCore

@MainActor
struct WorkspaceToolbarRouter {
    let workspace: Workspace
    let openWindow: OpenWindowAction

    func canRun(_ action: WorkspaceToolbar.Action) -> Bool {
        guard !workspace.loading else { return false }
        switch action {
        case .command(.open), .command(.help): return true
        case .command(.printProject): return workspace.sessionTask == nil && !workspace.printTargets.isEmpty
        case .command(.cut), .command(.paste): return workspace.project != nil && workspace.sessionTask == nil
        case .command(.copy): return workspace.project != nil
        case .command(.undo): return workspace.canUndo
        case .command(.redo): return workspace.canRedo
        case .command(.stopSession): return workspace.sessionTask != nil
        case .command(.save): return workspace.project != nil
        case .command(.reopen): return workspace.canReopenDialog
        case .command(.analysis), .command(.session): return workspace.activeSheet != nil
        case .command(.previousBrushed), .command(.nextBrushed):
            guard let sheet = workspace.activeSheet, workspace.paneMode != .outputOnly,
                  workspace.sessionTask == nil, !sheet.visibleColumns.isEmpty else { return false }
            return !workspace.brushedRows(for: sheet).isEmpty
        case .command(.moveColumns):
            return (workspace.activeSheet?.columns.count ?? 0) > 1 && workspace.paneMode != .outputOnly && workspace.sessionTask == nil
        case .command(.find), .command(.findNext), .command(.insertColumn), .command(.insertCells), .command(.clearCells), .command(.goToCell), .command(.appendRow), .command(.insertRows), .command(.deleteRows), .command(.addColumn):
            return workspace.activeSheet != nil && workspace.paneMode != .outputOnly && workspace.sessionTask == nil
        case .analysis, .dialog: return workspace.activeSheet != nil && workspace.sessionTask == nil
        }
    }

    func run(_ action: WorkspaceToolbar.Action) {
        guard canRun(action) else { return }
        let launcher = WorkspaceDialogLauncher(action: openWindow, workspace: workspace)
        switch action {
        case .command(.open): workspace.chooseFile()
        case .command(.save): _ = workspace.save()
        case .command(.printProject):
            if workspace.commitEditing() { workspace.showsPrint = true }
        case .command(.cut): NSApp.sendAction(#selector(NSText.cut(_:)), to: nil, from: nil)
        case .command(.copy): NSApp.sendAction(#selector(NSText.copy(_:)), to: nil, from: nil)
        case .command(.paste): NSApp.sendAction(#selector(NSText.paste(_:)), to: nil, from: nil)
        case .command(.undo): workspace.undo()
        case .command(.redo): workspace.redo()
        case .command(.stopSession): workspace.sessionTask?.cancel()
        case .command(.help): openWindow(id: "craft-help")
        case .command(.insertCells), .command(.clearCells):
            guard workspace.commitEditing(), let owner = workspace.worksheetLinkTableOwner,
                  owner.projectID == workspace.projectID, owner.sheetID == workspace.activeSheetID,
                  let table = workspace.worksheetLinkTable, table.window?.isKeyWindow == true,
                  !table.isHiddenOrHasHiddenAncestor else { return }
            if action == .command(.insertCells) { table.insertCells(nil) } else { table.clearCells(nil) }
        case .command(.reopen): launcher.reopen()
        case .command(.analysis): workspace.analysisVisible.toggle()
        case .command(.session): workspace.sessionVisible.toggle()
        case .command(let command):
            guard let sheetID = workspace.activeSheetID, workspace.commitEditing() else { return }
            workspace.worksheetToolbarRequest = .init(projectID: workspace.projectID, sheetID: sheetID, command: command)
        case .analysis(let method):
            guard let sheetID = workspace.activeSheetID, workspace.commitEditing() else { return }
            if let parameters = try? JSONEncoder().encode(method.rawValue) {
                let dialog = SigmaProject.Dialog(identifier: "analysis-inspector", worksheetID: sheetID, parameters: parameters)
                if workspace.project?.lastDialog != dialog {
                    workspace.project?.lastDialog = dialog
                    workspace.dirty = true
                }
            }
            workspace.analysisRequest = .init(sheetID: sheetID, method: method)
            workspace.analysisVisible = true
        case .dialog(let identifier, _):
            if workspace.commitEditing() { launcher(id: identifier) }
        }
    }

    func help(for action: WorkspaceToolbar.Action) -> String {
        switch action {
        case .command(.open): "Открыть данные"
        case .command(.save): "Сохранить проект"
        case .command(.analysis): workspace.analysisVisible ? "Скрыть настройки анализа" : "Показать настройки анализа"
        default: action.title
        }
    }
}

struct WorkspaceToolbarButton: View {
    let action: WorkspaceToolbar.Action
    let showsLabels: Bool
    let router: WorkspaceToolbarRouter

    var body: some View {
        Button { router.run(action) } label: {
            if showsLabels {
                Text(action.title)
            } else {
                Label(action.title, systemImage: action.symbol).labelStyle(.iconOnly)
            }
        }
        .accessibilityLabel(action.title)
        .help(router.help(for: action))
        .disabled(!router.canRun(action))
    }
}
