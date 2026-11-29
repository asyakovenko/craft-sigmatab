import SwiftUI
import SigmaCore

struct RankDialog: View {
    let workspace: Workspace
    @Environment(\.dismissWindow) private var dismissWindow
    @State private var source = ""
    @State private var target = ""
    @State private var submitted = false

    private var columns: [Column] { workspace.activeSheet?.columns.filter { $0.kind == .numeric } ?? [] }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Picker("Исходный столбец", selection: $source) {
                ForEach(columns) { column in
                    Text(column.name == column.id ? column.id : column.id + " · " + column.name).tag(column.id)
                }
            }
            TextField("Сохранить ранги в столбец", text: $target)
            if submitted, let issue = workspace.sessionIssue { Text(issue).foregroundStyle(.red) }
            HStack {
                Spacer()
                Button("Закрыть", role: .cancel) { dismissWindow(id: "rank-data") }
                Button("Ранжировать") {
                    let name = target.trimmingCharacters(in: .whitespaces)
                    let token = name.uppercased().wholeMatch(of: #/C[0-9]+/#) != nil ? name : "'" + name.replacingOccurrences(of: "'", with: "''") + "'"
                    submitted = true
                    workspace.runSession("RANK " + source + " " + token + ".", action: "Ранжировать")
                }
                .keyboardShortcut(.defaultAction)
                .disabled(source.isEmpty || target.trimmingCharacters(in: .whitespaces).isEmpty || target.contains(where: \.isNewline) || workspace.loading || workspace.sessionTask != nil)
            }
        }
        .padding(20).frame(width: 410)
        .onAppear {
            source = columns.first?.id ?? ""
            let used = Set(workspace.activeSheet?.columns.map(\.id) ?? [])
            target = (1...2048).lazy.map { "C" + String($0) }.first { !used.contains($0) } ?? ""
            submitted = false
        }
        .onChange(of: workspace.sessionTask == nil) {
            if submitted, workspace.sessionTask == nil, workspace.sessionIssue == nil { dismissWindow(id: "rank-data") }
        }
        .onChange(of: workspace.projectID) { dismissWindow(id: "rank-data") }
        .onChange(of: workspace.activeSheet?.id) { dismissWindow(id: "rank-data") }
    }
}
