import SwiftUI
import SigmaCore

struct SplitDialog: View {
    let workspace: Workspace
    @Environment(\.dismissWindow) private var dismissWindow
    @State private var selected = Set<String>()
    @State private var missings = false
    @State private var submitted = false

    var body: some View {
        let columns = workspace.activeSheet?.columns ?? []
        VStack(alignment: .leading, spacing: 12) {
            Text("Столбцы группировки").font(.headline)
            ScrollView {
                VStack(alignment: .leading) {
                    ForEach(columns) { column in
                        Toggle(column.id == column.name ? column.id : column.id + " · " + column.name, isOn: Binding(
                            get: { selected.contains(column.id) },
                            set: { if $0 { selected.insert(column.id) } else { selected.remove(column.id) } }
                        ))
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }.frame(height: min(280, CGFloat(columns.count) * 26))
            Toggle("Включить пропуски как отдельную группу", isOn: $missings)
            if submitted, let issue = workspace.sessionIssue { Text(issue).foregroundStyle(.red) }
            HStack {
                Spacer()
                Button("Закрыть", role: .cancel) { dismissWindow(id: "split-data") }
                Button("Разделить") {
                    let keys = columns.map(\.id).filter(selected.contains)
                    submitted = true
                    workspace.runSession("SPLIT;\nBY " + keys.joined(separator: " ") + (missings ? ";\nMISSINGS." : "."), action: "Разделить лист")
                }.keyboardShortcut(.defaultAction)
                .disabled(selected.isEmpty || workspace.loading || workspace.sessionTask != nil)
            }
        }.padding(20).frame(width: 420)
        .onAppear { selected = []; submitted = false }
        .onChange(of: workspace.sessionTask == nil) {
            if submitted, workspace.sessionTask == nil, workspace.sessionIssue == nil { dismissWindow(id: "split-data") }
        }
        .onChange(of: workspace.projectID) { dismissWindow(id: "split-data") }
        .onChange(of: workspace.activeSheet?.id) { dismissWindow(id: "split-data") }
    }
}
