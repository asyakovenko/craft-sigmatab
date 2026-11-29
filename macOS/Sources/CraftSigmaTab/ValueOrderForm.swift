import SwiftUI
import SigmaCore

struct ValueOrderForm: View {
    let column: Column
    let workspace: Workspace
    @Environment(\.dismiss) private var dismiss
    @State private var mode = "ALPHABETICAL"
    @State private var list = ""
    @State private var submitted = false

    var body: some View {
        let levels = list.components(separatedBy: .newlines).filter { !$0.isEmpty }
        Form {
            Text("Порядок значений · " + column.name).font(.headline)
            Picker("Порядок", selection: $mode) {
                Text("Алфавитный").tag("ALPHABETICAL")
                Text("По первому появлению на листе").tag("WORKSHEET")
                Text("Заданный пользователем").tag("VALUES")
            }
            if mode == "VALUES" {
                Text("Значения по порядку, каждое с новой строки")
                TextEditor(text: $list).frame(minHeight: 140)
                if Set(levels).count != levels.count { Text("Удалите повторяющиеся значения.").foregroundStyle(.red) }
            }
            if submitted, let issue = workspace.sessionIssue { Text(issue).foregroundStyle(.red) }
            HStack {
                Spacer()
                Button("Отменить") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Готово") {
                    let args = levels.map { "\"" + $0.replacingOccurrences(of: "\"", with: "\"\"") + "\"" }
                    let clause = mode == "VALUES" ? "VALUES " + args.joined(separator: " ") : mode
                    submitted = true
                    workspace.runSession("VORDER " + column.id + ";\n" + clause + ".", action: "Порядок значений")
                }.keyboardShortcut(.defaultAction)
                    .disabled(workspace.loading || workspace.sessionTask != nil || (mode == "VALUES" && (levels.isEmpty || Set(levels).count != levels.count)))
            }
        }.padding(20).frame(width: 430)
        .onAppear {
            mode = column.worksheetLevelOrder == true ? "WORKSHEET" : (column.levelOrder == nil ? "ALPHABETICAL" : "VALUES")
            var seen = Set<Cell>()
            list = ((column.levelOrder ?? []) + column.values).compactMap { cell in
                guard case .text(let value) = cell, seen.insert(cell).inserted else { return nil }
                return value
            }.joined(separator: "\n")
        }
        .onChange(of: workspace.sessionTask == nil) {
            if submitted, workspace.sessionTask == nil, workspace.sessionIssue == nil { dismiss() }
        }
    }
}
