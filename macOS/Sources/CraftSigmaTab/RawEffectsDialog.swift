import SwiftUI
import SigmaCore

struct RawEffectsDialog: View {
    let interaction: Bool
    @Bindable var workspace: Workspace
    @Environment(\.dismiss) private var dismiss
    @State private var response = ""
    @State private var factors = [String]()
    @State private var full = false
    @State private var lower = ""
    @State private var upper = ""
    @State private var title = ""
    @State private var submitted = false
    @State private var issue: String?

    var body: some View {
        let columns = workspace.activeSheet?.columns ?? []
        Form {
            Picker("Отклик", selection: $response) {
                Text("Выберите столбец").tag("")
                ForEach(columns.filter { $0.kind == .numeric }) { Text($0.name).tag($0.id) }
            }.onChange(of: response) { _, value in factors.removeAll { $0 == value } }
            Text("Факторы в порядке построения")
            ScrollView {
                VStack(alignment: .leading) {
                    ForEach(columns.filter { $0.id != response }) { column in
                        Toggle(isOn: Binding(get: { factors.contains(column.id) }, set: { enabled in
                            if enabled { factors.append(column.id) } else { factors.removeAll { $0 == column.id } }
                        })) {
                            Text(factors.firstIndex(of: column.id).map { "\($0 + 1). \(column.name)" } ?? column.name)
                        }
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }.frame(height: 125)
            if interaction { Toggle("Полная матрица взаимодействий", isOn: $full).disabled(factors.count <= 2) }
            TextField("Заголовок графика", text: $title)
            HStack { TextField("Минимум Y", text: $lower); TextField("Максимум Y", text: $upper) }
            if let message = issue ?? (submitted ? workspace.sessionIssue ?? workspace.error : nil) {
                Text(message).foregroundStyle(.red)
            }
            HStack {
                Spacer()
                Button("Отмена") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Выполнить") { run() }.keyboardShortcut(.defaultAction)
                    .disabled(response.isEmpty || factors.count < (interaction ? 2 : 1) || workspace.loading || workspace.sessionTask != nil)
            }
        }.padding(18).frame(width: 470)
            .onChange(of: workspace.sessionTask == nil) { _, finished in
                if submitted && finished && workspace.sessionIssue == nil && workspace.error == nil { dismiss() }
            }
    }

    private func run() {
        var lines = [(interaction ? "INTERACT " : "MAIN ") + factors.joined(separator: " "), "RESPONSE " + response]
        if interaction && full && factors.count > 2 { lines.append("FULL") }
        for (key, text) in [("YMIN", lower), ("YMAX", upper)] where !text.isEmpty {
            guard let value = Double(text.replacingOccurrences(of: ",", with: ".")), value.isFinite else {
                issue = "Проверьте числовые границы оси Y."
                return
            }
            lines.append("\(key) \(value)")
        }
        if !title.isEmpty { lines.append("TITLE \"" + title.replacingOccurrences(of: "\"", with: "\"\"") + "\"") }
        issue = nil
        submitted = true
        workspace.runSession(lines.joined(separator: ";\n") + ".", action: interaction ? RawEffectsPlot.interactionTitle : RawEffectsPlot.mainTitle)
    }
}
