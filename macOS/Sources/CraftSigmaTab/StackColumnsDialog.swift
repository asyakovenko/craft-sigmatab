import SwiftUI

struct StackColumnsDialog: View {
    let workspace: Workspace
    let blocks: Bool
    @Environment(\.dismissWindow) private var dismissWindow
    @State private var inputs = ""
    @State private var targets = ""
    @State private var newSheet = true
    @State private var name = ""
    @State private var subscripts = ""
    @State private var useNames = true
    @State private var submitted = false

    private var windowID: String { blocks ? "stack-blocks" : "stack-columns" }
    private var inputLines: [String] {
        inputs.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    var body: some View {
        Form {
            if blocks {
                TextField("Блоки по порядку, каждый с новой строки", text: $inputs, axis: .vertical)
                    .lineLimit(3...8)
            } else {
                TextField("Столбцы по порядку", text: $inputs, prompt: Text("C1-C3"))
            }
            Picker("Сохранить в", selection: $newSheet) {
                Text("Новый лист").tag(true)
                Text("Столбцы текущего листа").tag(false)
            }
            if newSheet {
                TextField("Название листа", text: $name)
            } else {
                TextField("Столбцы для результата", text: $targets)
                    .help("Введите номера или названия столбцов. Названия с пробелами заключите в одинарные кавычки.")
                TextField("Сохранить индексы в", text: $subscripts)
            }
            Toggle("Использовать названия столбцов для индексов", isOn: $useNames)
                .disabled(!newSheet && subscripts.isEmpty)
            if submitted, let issue = workspace.sessionIssue { Text(issue).foregroundStyle(.red) }
            HStack {
                Spacer()
                Button("Закрыть", role: .cancel) { dismissWindow(id: windowID) }
                Button("Уложить") {
                    var main = "STACK " + (blocks ? inputLines.map { "(" + $0 + ")" }.joined(separator: " ") : inputs)
                    var clauses: [String] = []
                    if newSheet {
                        clauses.append(name.isEmpty ? "NEWWS" : "NEWWS '" + name.replacingOccurrences(of: "'", with: "''") + "'")
                    } else {
                        main += " " + (blocks ? "(" + targets + ")" : targets)
                        if !subscripts.isEmpty { clauses.append("SUBSCRIPTS " + subscripts) }
                    }
                    if useNames && (newSheet || !subscripts.isEmpty) { clauses.append("USENAMES") }
                    submitted = true
                    workspace.runSession(([main] + clauses).joined(separator: ";\n") + ".", action: "Укладка столбцов")
                }.keyboardShortcut(.defaultAction)
                    .disabled(inputLines.count < (blocks ? 2 : 1) || (!blocks && inputLines.count != 1) ||
                              (!newSheet && targets.isEmpty) || [targets, subscripts, name].contains { $0.contains(where: \.isNewline) } ||
                              workspace.loading || workspace.sessionTask != nil)
            }
        }.padding(20).frame(width: 520)
        .onAppear { submitted = false }
        .onChange(of: workspace.sessionTask == nil) {
            if submitted, workspace.sessionTask == nil, workspace.sessionIssue == nil { dismissWindow(id: windowID) }
        }
        .onChange(of: workspace.projectID) { dismissWindow(id: windowID) }
        .onChange(of: workspace.activeSheet?.id) { dismissWindow(id: windowID) }
    }
}
