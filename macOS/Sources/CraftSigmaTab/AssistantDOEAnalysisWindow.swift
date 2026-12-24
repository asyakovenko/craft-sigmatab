import SigmaCore
import SwiftUI

struct AssistantDOEAnalysisWindow: View {
    let workspace: Workspace
    @Environment(\.dismiss) private var dismiss
    @State private var action = AssistantDOEAnalysis.Kind.linear
    @State private var response: String?
    @State private var submitted = false

    private var actions: [AssistantDOEAnalysis.Kind] {
        workspace.activeSheet.map(AssistantDOEAnalysis.actions(in:)) ?? []
    }
    private var responses: [Column] {
        workspace.activeSheet.map(AssistantDOEAnalysis.responses(in:)) ?? []
    }
    private var busy: Bool { workspace.loading || workspace.sessionTask != nil }
    private var canRun: Bool {
        !busy && Self.command(action: action, response: response, in: workspace.activeSheet) != nil
    }

    static func command(action: AssistantDOEAnalysis.Kind, response: String?, in sheet: Worksheet?) -> String? {
        guard let sheet, AssistantDOEAnalysis.actions(in: sheet).contains(action) else { return nil }
        if action == .augment { return action.rawValue + "." }
        let responses = AssistantDOEAnalysis.responses(in: sheet)
        guard let response, responses.contains(where: { $0.id == response }) else { return nil }
        return action.rawValue + ";\n  Response " + response + "."
    }

    static func defaultSelection(in sheet: Worksheet?) -> (action: AssistantDOEAnalysis.Kind, response: String?) {
        guard let sheet else { return (.linear, nil) }
        return (AssistantDOEAnalysis.actions(in: sheet).first ?? .linear,
                AssistantDOEAnalysis.defaultResponse(in: AssistantDOEAnalysis.responses(in: sheet))?.id)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            if actions.isEmpty {
                Text("Откройте лист с отсеивающим, двухуровневым или центральным композиционным планом.")
                    .foregroundStyle(.secondary)
            } else {
                Picker("Действие", selection: $action) {
                    ForEach(actions) { Text($0.title).tag($0) }
                }
                .disabled(busy)
                if action == .augment {
                    Text("Опыты для оценки кривизны будут добавлены в новый блок. Введённые значения отклика сохранятся.")
                        .foregroundStyle(.secondary)
                } else {
                    Picker("Отклик", selection: $response) {
                        Text("Выберите столбец").tag(nil as String?)
                        ForEach(responses) { Text("\($0.id) · \($0.name)").tag(Optional($0.id)) }
                    }
                    .disabled(busy)
                }
            }
            if submitted, let issue = workspace.sessionIssue {
                Text(issue).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                if busy { ProgressView().controlSize(.small) }
                Spacer()
                Button("Отмена") { dismiss() }.keyboardShortcut(.cancelAction)
                Button(action == .augment ? "Добавить опыты" : "Рассчитать", action: run)
                    .keyboardShortcut(.defaultAction)
                    .disabled(!canRun)
            }
        }
        .padding(20)
        .frame(width: 520)
        .onAppear(perform: reset)
        .onChange(of: workspace.projectID) { reset() }
        .onChange(of: workspace.activeSheetID) { reset() }
        .onChange(of: actions) { refreshSelection() }
        .onChange(of: responses.map(\.id)) { _, ids in
            if let response, !ids.contains(response) { self.response = nil }
        }
        .onChange(of: workspace.sessionTask == nil) { _, finished in
            if submitted, finished, workspace.sessionIssue == nil { dismiss() }
        }
    }

    private func refreshSelection() {
        let next = Self.defaultSelection(in: workspace.activeSheet)
        action = next.action
        response = next.response
    }

    private func reset() {
        refreshSelection()
        submitted = false
    }

    private func run() {
        guard !busy, let command = Self.command(action: action, response: response, in: workspace.activeSheet) else { return }
        if workspace.paneMode == .outputOnly || workspace.paneMode == .dataOnly { workspace.paneMode = .dataAndOutput }
        submitted = true
        workspace.runSession(command, action: AssistantDOEAnalysis.title)
    }
}
