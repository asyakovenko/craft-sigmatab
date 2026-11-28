import SwiftUI

struct CalculatorDialog: View {
    let workspace: Workspace
    @Environment(\.dismissWindow) private var dismissWindow
    @State private var destination = ""
    @State private var expression = ""
    @State private var submitted = false
    @State private var assignFormula = false
    @FocusState private var destinationFocused: Bool

    private var running: Bool { workspace.sessionTask != nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            if let sheet = workspace.activeSheet {
                Text(sheet.name).font(.headline)
            }
            Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 10) {
                GridRow {
                    Text("Куда сохранить")
                    TextField("C3, C3[2] или K1", text: $destination)
                        .accessibilityLabel("Куда сохранить")
                        .focused($destinationFocused)
                }
                GridRow {
                    Text("Выражение")
                    TextField("Например, C1 - MEAN(C1)", text: $expression)
                        .accessibilityLabel("Выражение")
                        .help("Заключайте текст в двойные кавычки, а имена столбцов с пробелами — в одинарные")
                        .font(.body.monospaced())
                }
            }
            .disabled(running)
            Toggle("Назначить формулу", isOn: $assignFormula)
                .help("Пересчитывать столбец или константу при изменении входных данных")
                .disabled(running)
            if running {
                ProgressView("Вычисление…").controlSize(.small)
            } else if submitted, let issue = workspace.sessionIssue {
                Label(issue, systemImage: "exclamationmark.circle").foregroundStyle(.red)
            } else if submitted, let summary = workspace.sessionSummary {
                Text(summary)
                    .foregroundStyle(.secondary)
            }
            HStack {
                Spacer()
                Button("Закрыть", role: .cancel) { dismissWindow(id: "calculator") }
                Button(assignFormula ? "Назначить" : "Вычислить") {
                    submitted = true
                    let command = assignFormula ? "FORMULA" : "LET"
                    workspace.runSession("\(command) \(destination) = \(expression)", action: "Калькулятор")
                }
                .keyboardShortcut(.defaultAction)
                .disabled(running || workspace.loading || workspace.activeSheet == nil || !valid(destination) || !valid(expression))
            }
        }
        .padding(22)
        .frame(width: 520)
        .onAppear { destinationFocused = true }
        .onChange(of: workspace.projectID) { dismissWindow(id: "calculator") }
    }

    private func valid(_ input: String) -> Bool {
        !input.trimmingCharacters(in: .whitespaces).isEmpty && !input.contains(where: \.isNewline)
    }
}
