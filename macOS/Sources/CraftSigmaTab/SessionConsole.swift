import SigmaCore
import SwiftUI

struct SessionConsole: View {
    @Bindable var workspace: Workspace
    @FocusState private var editorFocused: Bool

    var body: some View {
        HSplitView {
            editor.frame(minWidth: 420, maxWidth: .infinity, maxHeight: .infinity)
            history.frame(minWidth: 205, idealWidth: 255, maxWidth: 330, maxHeight: .infinity)
        }
        .background(.background)
        .onAppear { editorFocused = true }
    }

    private var editor: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Команды сессии").font(.headline)
                if let sheet = workspace.activeSheet {
                    Text(sheet.name).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 10)
                Button(workspace.sessionTask == nil ? "Выполнить команды" : "Остановить", action: workspace.runSession)
                    .keyboardShortcut(.return, modifiers: .command)
                    .buttonStyle(.borderedProminent)
                    .disabled(workspace.loading || workspace.sessionInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            TextEditor(text: $workspace.sessionInput)
                .font(.system(.body, design: .monospaced))
                .focused($editorFocused)
                .accessibilityLabel("Текст команд")
                .padding(4)
                .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 6))
                .disabled(workspace.sessionTask != nil)
                .overlay(alignment: .topLeading) {
                    if workspace.sessionInput.isEmpty {
                        Text("RUNS C1")
                            .font(.system(.body, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 7)
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                    }
                }
            if let summary = workspace.sessionSummary {
                Text(summary).font(.callout).foregroundStyle(.secondary)
            }
            if let issue = workspace.sessionIssue {
                Text(issue).font(.callout).foregroundStyle(.red).textSelection(.enabled)
            }
        }
        .padding(12)
    }

    private var history: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("История команд").font(.headline)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 4) {
                    ForEach((workspace.project?.sessionHistory ?? []).reversed()) { record in
                        Button {
                            insert(record.text)
                        } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(record.text).font(.system(.callout, design: .monospaced))
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                Text(record.worksheet).font(.caption).foregroundStyle(.secondary)
                                if let origin = record.agentOrigin {
                                    Text("MCP · " + origin.completedAt.formatted(date: .abbreviated, time: .shortened))
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                            }
                            .padding(6)
                        }
                        .buttonStyle(.plain)
                        .help("Добавить команду в редактор")
                        .disabled(workspace.sessionTask != nil)
                    }
                    if let actions = workspace.project?.agentOperations, !actions.isEmpty {
                        Text("Действия агентов").font(.subheadline.weight(.semibold)).padding(.top, 5)
                        ForEach(actions.reversed(), id: \.resultId) { action in
                            Text(action.method == "update_cells" ? "Правка ячеек" : "Экспорт копии").font(.callout)
                            Text(action.completedAt.formatted(date: .abbreviated, time: .shortened))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    if let imported = workspace.project?.workbook.minitabHistory, !imported.isEmpty {
                        Text("История Minitab").font(.subheadline.weight(.semibold)).padding(.top, 5)
                        ForEach(imported.indices, id: \.self) { index in
                            Button {
                                insert(imported[index])
                            } label: {
                                Text(imported[index].prefix(while: { !$0.isNewline }))
                                    .font(.system(.callout, design: .monospaced))
                                    .lineLimit(2)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(6)
                            }
                            .buttonStyle(.plain)
                            .help("Скопировать запись Minitab в редактор")
                            .disabled(workspace.sessionTask != nil)
                        }
                    }
                }
            }
        }
        .padding(12)
    }

    private func insert(_ text: String) {
        if !workspace.sessionInput.isEmpty && !workspace.sessionInput.hasSuffix("\n") {
            workspace.sessionInput += "\n"
        }
        workspace.sessionInput += text + "\n"
        editorFocused = true
    }
}
