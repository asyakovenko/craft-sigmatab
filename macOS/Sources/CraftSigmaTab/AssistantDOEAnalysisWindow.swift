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
                    .disabled(busy || !actions.contains(action) || (action != .augment && response == nil))
            }
        }
        .padding(20)
        .frame(width: 520)
        .onAppear(perform: reset)
        .onChange(of: workspace.projectID) { reset() }
        .onChange(of: workspace.activeSheetID) { reset() }
        .onChange(of: workspace.sessionTask == nil) { _, finished in
            if submitted, finished, workspace.sessionIssue == nil { dismiss() }
        }
    }

    private func reset() {
        action = actions.first ?? .linear
        response = responses.last { $0.values.contains(where: { $0.number != nil }) }?.id ?? responses.last?.id
        submitted = false
    }

    private func run() {
        guard actions.contains(action), action == .augment || response != nil else { return }
        let command = action == .augment ? action.rawValue + "." : action.rawValue + ";\n  Response " + (response ?? "") + "."
        if workspace.paneMode == .outputOnly || workspace.paneMode == .dataOnly { workspace.paneMode = .dataAndOutput }
        submitted = true
        workspace.runSession(command, action: AssistantDOEAnalysis.title)
    }
}
