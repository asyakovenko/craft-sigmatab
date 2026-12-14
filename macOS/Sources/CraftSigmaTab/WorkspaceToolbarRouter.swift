import SwiftUI
import SigmaCore

@MainActor
struct WorkspaceToolbarRouter {
    let workspace: Workspace
    let openWindow: OpenWindowAction

    func canRun(_ action: WorkspaceToolbar.Action) -> Bool {
        guard !workspace.loading else { return false }
        switch action {
        case .command(.open): return true
        case .command(.save): return workspace.project != nil
        case .command(.reopen): return workspace.canReopenDialog
        case .command(.analysis), .command(.session): return workspace.activeSheet != nil
        case .command(.goToCell), .command(.appendRow), .command(.insertRows), .command(.deleteRows), .command(.addColumn):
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
