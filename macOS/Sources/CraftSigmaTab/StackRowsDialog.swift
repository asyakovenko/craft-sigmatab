import SwiftUI
import SigmaCore

struct StackRowsDialog: View {
    let workspace: Workspace
    @Environment(\.dismissWindow) private var dismissWindow
    @State private var inputs = ""
    @State private var target = ""
    @State private var rowIndex = ""
    @State private var colIndex = ""
    @State private var expand = ""
    @State private var expandedTargets = ""
    @State private var submitted = false

    private func destination(_ field: String) -> String {
        let value = field.trimmingCharacters(in: .whitespaces)
        if value.isEmpty || value.range(of: #"^[Cc][0-9]+$"#, options: .regularExpression) != nil { return value }
        if value.hasPrefix("'"), value.hasSuffix("'") { return value }
        return "'" + value.replacingOccurrences(of: "'", with: "''") + "'"
    }

    var body: some View {
        Form {
            TextField("Исходные столбцы", text: $inputs, prompt: Text("C2-C4"))
                .help("Введите диапазон или список столбцов. Названия с пробелами заключите в одинарные кавычки.")
            TextField("Сохранить значения в", text: $target, prompt: Text("C6"))
            TextField("Сохранить номера строк в", text: $rowIndex)
            TextField("Сохранить названия столбцов в", text: $colIndex)
            TextField("Повторять значения столбцов", text: $expand)
            TextField("Сохранить повторённые значения в", text: $expandedTargets)
            if submitted, let issue = workspace.sessionIssue { Text(issue).foregroundStyle(.red) }
            HStack {
                Spacer()
                Button("Закрыть", role: .cancel) { dismissWindow(id: "stack-rows") }
                Button("Уложить") {
                    var lines = ["ROWTOC " + inputs + " " + destination(target)]
                    for (keyword, field) in [("SUBSCRIPTS", destination(rowIndex)), ("CSUBS", destination(colIndex)), ("EXPAND", expand), ("EXSTORE", expandedTargets)] where !field.isEmpty {
                        lines.append(keyword + " " + field)
                    }
                    submitted = true
                    workspace.runSession(lines.joined(separator: ";\n") + ".", action: "Уложить строки")
                }.keyboardShortcut(.defaultAction)
                .disabled(inputs.isEmpty || target.isEmpty || expand.isEmpty != expandedTargets.isEmpty ||
                          [inputs, target, rowIndex, colIndex, expand, expandedTargets].contains { $0.contains(where: \.isNewline) } ||
                          workspace.loading || workspace.sessionTask != nil)
            }
        }.padding(20).frame(width: 500)
        .onAppear { submitted = false }
        .onChange(of: workspace.sessionTask == nil) {
            if submitted, workspace.sessionTask == nil, workspace.sessionIssue == nil { dismissWindow(id: "stack-rows") }
        }
        .onChange(of: workspace.projectID) { dismissWindow(id: "stack-rows") }
        .onChange(of: workspace.activeSheet?.id) { dismissWindow(id: "stack-rows") }
    }
}
