import SwiftUI
import SigmaCore

struct SortDialog: View {
    private struct Key: Identifiable {
        let id = UUID()
        var column: String
        var descending = false
    }
    let workspace: Workspace
    @Environment(\.dismissWindow) private var dismissWindow
    @State private var keys: [Key] = []
    @State private var storage = "NEWWS"
    @State private var unequal = false
    @State private var submitted = false

    private var columns: [Column] { workspace.activeSheet?.columns ?? [] }
    private var next: String? { columns.first { !keys.map(\.column).contains($0.id) }?.id }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Ключи сортировки").font(.headline)
            ScrollView {
                VStack {
                    ForEach($keys) { $key in
                        HStack {
                            Picker("Столбец", selection: $key.column) {
                                ForEach(columns) { col in Text(col.name == col.id ? col.id : col.id + " · " + col.name).tag(col.id) }
                            }.labelsHidden()
                            Toggle("По убыванию", isOn: $key.descending)
                            Button { keys.removeAll { $0.id == key.id } } label: { Image(systemName: "minus") }
                                .accessibilityLabel("Удалить ключ").disabled(keys.count == 1)
                        }
                    }
                }
            }.frame(height: min(240, CGFloat(keys.count) * 34))
            Button("Добавить ключ") { if let next { keys.append(Key(column: next)) } }.disabled(next == nil)
            Picker("Сохранить результат", selection: $storage) {
                Text("В новый лист").tag("NEWWS")
                Text("В конец текущего листа").tag("AFTER")
                Text("В исходных столбцах").tag("ORIGINAL")
            }
            Toggle("Дополнить короткие столбцы пропусками", isOn: $unequal)
            if submitted, let issue = workspace.sessionIssue { Text(issue).foregroundStyle(.red) }
            HStack {
                Spacer()
                Button("Закрыть", role: .cancel) { dismissWindow(id: "sort-data") }
                Button("Сортировать") {
                    var lines = ["SORT", "BY " + keys.map(\.column).joined(separator: " ")]
                    let desc = keys.filter(\.descending).map(\.column)
                    if !desc.isEmpty { lines.append("DESCENDING " + desc.joined(separator: " ")) }
                    if unequal { lines.append("UNEQUAL") }
                    lines.append(storage)
                    submitted = true
                    workspace.runSession(lines.joined(separator: ";\n") + ".", action: "Сортировать лист")
                }.keyboardShortcut(.defaultAction)
                .disabled(keys.isEmpty || Set(keys.map(\.column)).count != keys.count || workspace.sessionTask != nil || workspace.loading)
            }
        }
        .padding(20).frame(width: 470)
        .onAppear { keys = columns.first.map { [Key(column: $0.id)] } ?? []; submitted = false }
        .onChange(of: workspace.sessionTask == nil) {
            if submitted, workspace.sessionTask == nil, workspace.sessionIssue == nil { dismissWindow(id: "sort-data") }
        }
        .onChange(of: workspace.projectID) { dismissWindow(id: "sort-data") }
        .onChange(of: workspace.activeSheet?.id) { dismissWindow(id: "sort-data") }
    }
}
