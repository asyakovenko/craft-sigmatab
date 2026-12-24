import SigmaCore
import SwiftUI

@MainActor
struct WorkspaceDialogLauncher {
    let action: OpenWindowAction
    let workspace: Workspace

    func callAsFunction(id: String) {
        remember(id)
        action(id: id)
    }

    func callAsFunction<Value: Codable & Hashable>(id: String, value: Value) {
        if let parameters = try? JSONEncoder().encode(value) { remember(id, parameters: parameters) }
        action(id: id, value: value)
    }

    func reopen() {
        guard workspace.canReopenDialog, let dialog = workspace.project?.lastDialog, workspace.commitEditing() else { return }
        if dialog.identifier == "analysis-inspector" {
            guard let parameters = dialog.parameters,
                  let name = try? JSONDecoder().decode(String.self, from: parameters),
                  WorkspaceAnalysisMethod(rawValue: name) != nil else { return }
        }
        if workspace.activeSheetID != dialog.worksheetID {
            workspace.selection = .sheet(dialog.worksheetID)
            workspace.activeSheetID = dialog.worksheetID
        }
        guard let parameters = dialog.parameters else {
            action(id: dialog.identifier)
            return
        }
        switch dialog.identifier {
        case "analysis-inspector":
            guard let name = try? JSONDecoder().decode(String.self, from: parameters),
                  let method = WorkspaceAnalysisMethod(rawValue: name) else { return }
            workspace.analysisRequest = .init(sheetID: dialog.worksheetID, method: method)
            workspace.analysisVisible = true
        case "graph-by-kind": openValue(GraphBuilder.Kind.self, dialog.identifier, parameters)
        case "reliability-distribution": openValue(ReliabilityDataDefinition.Procedure.self, dialog.identifier, parameters)
        case "worksheet-copy": openValue(WorksheetCopyDialog.Operation.self, dialog.identifier, parameters)
        case "conditional-format": openValue(ConditionalFormatDialog.Operation.self, dialog.identifier, parameters)
        case "random-data": openValue(RandomDataDialog.Mode.self, dialog.identifier, parameters)
        case "resampling": openValue(ResamplingMethod.self, dialog.identifier, parameters)
        case "worksheet-recode": openValue(WorksheetRecodeDialog.Output.self, dialog.identifier, parameters)
        case "conditional-format-manage":
            if let request = try? JSONDecoder().decode(ManageConditionalFormatsDialog.Request.self, from: parameters) {
                let updated = ManageConditionalFormatsDialog.Request(projectID: workspace.projectID,
                    sheetID: dialog.worksheetID, columnID: request.columnID)
                action(id: dialog.identifier, value: updated)
            }
        default: return
        }
    }

    private func openValue<Value: Codable & Hashable>(_ type: Value.Type, _ id: String, _ parameters: Data) {
        if let value = try? JSONDecoder().decode(type, from: parameters) { action(id: id, value: value) }
    }

    // Navigation is included in the next save, but opening a dialog alone is not an edit.
    func remember(_ id: String, parameters: Data? = nil) {
        guard id != "workspace", let sheet = workspace.activeSheet else { return }
        let dialog = SigmaProject.Dialog(identifier: id, worksheetID: sheet.id, parameters: parameters)
        guard workspace.project?.lastDialog != dialog else { return }
        workspace.project?.lastDialog = dialog
    }
}

extension Workspace {
    var canReopenDialog: Bool {
        guard !loading, sessionTask == nil, let project, let dialog = project.lastDialog, dialog.identifier != "workspace" else {
            return false
        }
        return project.workbook.sheets.contains { $0.id == dialog.worksheetID }
    }
}

private struct RememberedDialog<Form: Codable & Equatable>: ViewModifier {
    private struct Origin {
        let projectID: UUID
        let sheetID: Int
        let key: String
    }

    let workspace: Workspace
    let identifier: String
    @Binding var form: Form
    let sanitize: (inout Form, Worksheet) -> Void
    @State private var origin: Origin?

    func body(content: Content) -> some View {
        content
            .onAppear {
                guard let sheet = workspace.activeSheet else { return }
                let key = "\(identifier)/\(sheet.id)"
                let current = Origin(projectID: workspace.projectID, sheetID: sheet.id, key: key)
                origin = current
                var previous: Form?
                if let data = workspace.project?.dialogSettings?[key],
                   let saved = try? JSONDecoder().decode(Form.self, from: data) {
                    previous = saved
                    form = saved
                }
                sanitize(&form, sheet)
                if let previous, previous != form { persist(form, origin: current) }
            }
            .onChange(of: form) { _, value in
                if let origin { persist(value, origin: origin) }
            }
    }

    private func persist(_ value: Form, origin: Origin) {
        guard workspace.projectID == origin.projectID, workspace.activeSheetID == origin.sheetID,
              let data = try? JSONEncoder().encode(value), var project = workspace.project else { return }
        var saved = project.dialogSettings ?? [:]
        if let existing = saved[origin.key],
           let previous = try? JSONDecoder().decode(Form.self, from: existing), previous == value { return }
        saved[origin.key] = data
        project.dialogSettings = saved
        workspace.project = project
        workspace.dirty = true
    }
}

extension View {
    func rememberDialog<Form: Codable & Equatable>(
        _ identifier: String, workspace: Workspace, form: Binding<Form>,
        sanitize: @escaping (inout Form, Worksheet) -> Void = { _, _ in }
    ) -> some View {
        modifier(RememberedDialog(workspace: workspace, identifier: identifier, form: form, sanitize: sanitize))
    }
}
