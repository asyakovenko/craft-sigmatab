import SwiftUI

struct UnstackDialog: View {
    let workspace: Workspace
    @Environment(\.dismissWindow) private var dismissWindow
    @State private var inputs = ""
    @State private var keys = ""
    @State private var missings = false
    @State private var newSheet = true
    @State private var name = ""
    @State private var named = true
    @State private var submitted = false

    var body: some View {
        Form {
            TextField("Разложить значения из", text: $inputs, prompt: Text("C1"))
            TextField("Столбцы группировки", text: $keys, prompt: Text("C2"))
            Toggle("Включить пропуски как отдельную группу", isOn: $missings)
            Picker("Сохранить в", selection: $newSheet) {
                Text("Новый лист").tag(true)
                Text("После последнего столбца").tag(false)
            }
            if newSheet { TextField("Название листа", text: $name) }
            Toggle("Назвать столбцы по исходным данным и группам", isOn: $named)
            if submitted, let issue = workspace.sessionIssue { Text(issue).foregroundStyle(.red) }
            HStack {
                Spacer()
                Button("Закрыть", role: .cancel) { dismissWindow(id: "unstack") }
                Button("Разложить") {
                    var clauses = ["UNSTACK (" + inputs + ")", "SUBSCRIPTS " + keys]
                    if missings { clauses.append("MISSINGS") }
                    clauses.append(newSheet ? (name.isEmpty ? "NEWWS" : "NEWWS '" + name.replacingOccurrences(of: "'", with: "''") + "'") : "AFTER")
                    if named { clauses.append("VARNAMES") }
                    submitted = true
                    workspace.runSession(clauses.joined(separator: ";\n") + ".", action: "Разложить по столбцам")
                }.keyboardShortcut(.defaultAction)
                    .disabled(inputs.isEmpty || keys.isEmpty || [inputs, keys, name].contains { $0.contains(where: \.isNewline) } ||
                              workspace.loading || workspace.sessionTask != nil)
            }
        }.padding(20).frame(width: 490)
        .onAppear { submitted = false }
        .onChange(of: workspace.sessionTask == nil) {
            if submitted, workspace.sessionTask == nil, workspace.sessionIssue == nil { dismissWindow(id: "unstack") }
        }
        .onChange(of: workspace.projectID) { dismissWindow(id: "unstack") }
        .onChange(of: workspace.activeSheet?.id) { dismissWindow(id: "unstack") }
    }
}
