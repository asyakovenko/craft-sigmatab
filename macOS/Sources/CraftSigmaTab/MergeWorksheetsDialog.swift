import SwiftUI
import SigmaCore

struct MergeWorksheetsDialog: View {
    let workspace: Workspace
    @Environment(\.dismissWindow) private var dismissWindow
    @State private var other: Int?
    @State private var name = "Merge Worksheet"
    @State private var keys = ["",""]
    @State private var include = ["",""]
    @State private var multiples = [true,true]
    @State private var unmatched = [true,true]
    @State private var missings = false
    @State private var submitted = false

    private func quote(_ text: String) -> String { "'" + text.replacingOccurrences(of: "'", with: "''") + "'" }

    var body: some View {
        let active = workspace.activeSheet
        let available = (workspace.project?.workbook.sheets ?? []).filter { $0.id != active?.id }
        let second = available.first { $0.id == other }
        Form {
            Text("Исходный лист: " + (active?.name ?? ""))
            Picker("Объединить с", selection: $other) {
                ForEach(available) { sheet in Text(sheet.name).tag(Optional(sheet.id)) }
            }
            TextField("Название результата", text: $name)
            ForEach(0..<2, id: \.self) { i in
                Section((i == 0 ? active : second)?.name ?? "") {
                    TextField("Ключевые столбцы", text: $keys[i], prompt: Text("Например, C1 C2"))
                    TextField("Включить столбцы", text: $include[i], prompt: Text("Все столбцы"))
                    Toggle("Включить повторные наблюдения", isOn: $multiples[i]).disabled(keys[i].isEmpty)
                    Toggle("Включить строки без пары", isOn: $unmatched[i]).disabled(keys[i].isEmpty)
                }
            }
            Toggle("Сопоставлять пропуски в ключах", isOn: $missings).disabled(keys[0].isEmpty)
            if submitted, let issue = workspace.sessionIssue { Text(issue).foregroundStyle(.red) }
            HStack {
                Spacer()
                Button("Закрыть", role: .cancel) { dismissWindow(id: "merge-sheets") }
                Button("Объединить") {
                    guard let active, let second else { return }
                    var lines = ["MERGE"]
                    if !name.isEmpty { lines.append("NAME " + quote(name)) }
                    for (i, sheet) in [active, second].enumerated() {
                        lines.append("WORKSHEET " + quote(sheet.name))
                        if !keys[i].isEmpty {
                            lines.append("BY " + keys[i])
                            if !multiples[i] { lines.append("NOMULTIPLES") }
                            if !unmatched[i] { lines.append("NOUNMATCHED") }
                        }
                        if !include[i].isEmpty { lines.append("INCLUDE " + include[i]) }
                    }
                    if missings && !keys[0].isEmpty { lines.append("MISSINGS") }
                    submitted = true
                    workspace.runSession(lines.joined(separator: ";\n") + ".", action: "Объединить листы по столбцам")
                }.keyboardShortcut(.defaultAction)
                    .disabled(second == nil || keys[0].isEmpty != keys[1].isEmpty ||
                              (keys + include + [name]).contains { $0.contains(where: \.isNewline) } || workspace.loading || workspace.sessionTask != nil)
            }
        }.padding(20).frame(width: 530)
        .onAppear { other = available.first?.id; submitted = false }
        .onChange(of: workspace.projectID) { dismissWindow(id: "merge-sheets") }
        .onChange(of: workspace.activeSheet?.id) { dismissWindow(id: "merge-sheets") }
        .onChange(of: workspace.sessionTask == nil) {
            if submitted, workspace.sessionTask == nil, workspace.sessionIssue == nil { dismissWindow(id: "merge-sheets") }
        }
    }
}
