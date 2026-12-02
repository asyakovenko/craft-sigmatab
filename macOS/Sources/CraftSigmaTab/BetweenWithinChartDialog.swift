import SwiftUI
import SigmaCore

struct BetweenWithinChartDialog: View {
    static let title = "Карта I-MR-R/S"
    @Bindable var workspace: Workspace
    @Environment(\.dismiss) private var dismiss
    @State private var selected = Set<String>()
    @State private var across = false
    @State private var indicator = ""
    @State private var size = ""
    @State private var tests: Set<Int> = [1]
    @State private var submitted = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let sheet = workspace.activeSheet {
                Picker("Наблюдения", selection: $across) {
                    Text("Все наблюдения в одном столбце").tag(false)
                    Text("Подгруппы по строкам").tag(true)
                }
                Text("Переменные").font(.headline)
                ScrollView {
                    VStack(alignment: .leading) {
                        ForEach(sheet.columns.filter { $0.kind == .numeric }) { column in
                            Toggle(column.name, isOn: Binding(get: { selected.contains(column.id) }, set: { on in
                                if on { selected.insert(column.id) } else { selected.remove(column.id) }
                            }))
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }
                if !across {
                    Picker("Подгруппы", selection: $indicator) {
                        Text("Постоянный размер").tag("")
                        ForEach(sheet.columns) { c in Text(c.name).tag(c.id) }
                    }
                    if indicator.isEmpty { TextField("Размер подгруппы", text: $size) }
                }
                HStack {
                    Text("Тесты")
                    ForEach(1...8, id: \.self) { i in
                        Toggle(String(i), isOn: Binding(get: { tests.contains(i) }, set: { on in
                            if on { tests.insert(i) } else { tests.remove(i) }
                        }))
                    }
                }
                if submitted, let issue = workspace.sessionIssue ?? workspace.error { Text(issue).foregroundStyle(.red) }
                HStack {
                    Spacer()
                    Button("Отмена") { dismiss() }
                    Button("Построить") {
                        let columns = sheet.columns.filter { selected.contains($0.id) }.map(\.id).joined(separator: " ")
                        let group = indicator.isEmpty ? size : indicator
                        let main = across ? "BWCHART;\nRSUB " + columns : "BWCHART " + columns + " " + group
                        let rules = tests.isEmpty ? "0" : tests.sorted().map(String.init).joined(separator: " ")
                        submitted = true
                        workspace.runSession(main + ";\nTEST " + rules + ".", action: Self.title)
                    }.keyboardShortcut(.defaultAction)
                        .disabled(selected.isEmpty || (across ? selected.count < 2 : indicator.isEmpty && (Int(size) ?? 0) < 2)
                                  || workspace.loading || workspace.sessionTask != nil)
                }
            }
        }.padding(18).onChange(of: workspace.sessionTask == nil) { _, finished in
            if submitted && finished && workspace.sessionIssue == nil && workspace.error == nil { dismiss() }
        }
    }
}
