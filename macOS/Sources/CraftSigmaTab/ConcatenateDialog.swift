import SwiftUI
import SigmaCore

struct ConcatenateDialog: View {
    let workspace: Workspace
    @Environment(\.dismissWindow) private var dismissWindow
    @State private var inputs = ""
    @State private var target = ""
    @State private var submitted = false

    var body: some View {
        Form {
            HStack {
                TextField("Соединить столбцы", text: $inputs, prompt: Text("C1 C2"))
                Menu("Добавить столбец") {
                    ForEach(workspace.activeSheet?.columns.filter { $0.kind == .text } ?? []) { column in
                        Button(column.id + " · " + column.name) {
                            inputs += (inputs.isEmpty ? "" : " ") + column.id
                        }
                    }
                }
            }
            TextField("Сохранить результат в", text: $target)
            if submitted, let issue = workspace.sessionIssue { Text(issue).foregroundStyle(.red) }
            HStack {
                Spacer()
                Button("Отмена", role: .cancel) { dismissWindow(id: "concatenate-data") }
                Button("ОК") {
                    let name = target.trimmingCharacters(in: .whitespaces)
                    let token = name.uppercased().wholeMatch(of: #/C[0-9]+/#) != nil ? name : "'" + name.replacingOccurrences(of: "'", with: "''") + "'"
                    submitted = true
                    workspace.runSession("CONCATENATE " + inputs + " " + token + ".", action: "Соединить текстовые столбцы")
                }
                .keyboardShortcut(.defaultAction)
                .disabled(inputs.uppercased().wholeMatch(of: #/ *C[0-9]+(?:-C[0-9]+)?(?: +C[0-9]+(?:-C[0-9]+)?)* */#) == nil ||
                          target.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || target.contains(where: \.isNewline) ||
                          workspace.loading || workspace.sessionTask != nil)
            }
        }
        .padding(20).frame(width: 500)
        .onAppear {
            inputs = ""
            let used = Set(workspace.activeSheet?.columns.map(\.id) ?? [])
            target = (1...2048).lazy.map { "C" + String($0) }.first { !used.contains($0) } ?? ""
            submitted = false
        }
        .onChange(of: workspace.sessionTask == nil) {
            if submitted, workspace.sessionTask == nil, workspace.sessionIssue == nil { dismissWindow(id: "concatenate-data") }
        }
        .onChange(of: workspace.projectID) { dismissWindow(id: "concatenate-data") }
        .onChange(of: workspace.activeSheet?.id) { dismissWindow(id: "concatenate-data") }
    }
}
