import SwiftUI

struct StackWorksheetsDialog: View {
    let workspace: Workspace
    var sideBySide = false
    private var windowID: String { sideBySide ? "side-by-side" : "stack-sheets" }
    @Environment(\.dismissWindow) private var dismissWindow
    @State private var selected: [Int] = []
    @State private var append = false
    @State private var name = ""
    @State private var updateSource = false
    @State private var source = ""
    @State private var summary = true
    @State private var submitted = false

    private func quoted(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "''") + "'"
    }

    var body: some View {
        let sheets = workspace.project?.workbook.sheets ?? []
        let chosen = selected.compactMap { id in sheets.first { $0.id == id } }
        Form {
            if !sideBySide {
                Picker("Объединить", selection: $append) {
                    Text("На новом листе").tag(false)
                    Text("Добавить в первый выбранный лист").tag(true)
                }
            }
            HStack(alignment: .top) {
                VStack(alignment: .leading) {
                    Text("Доступные листы")
                    ScrollView {
                        ForEach(sheets.filter { !selected.contains($0.id) }) { sheet in
                            Button(sheet.name + " →") { selected.append(sheet.id) }
                        }
                    }
                }
                VStack(alignment: .leading) {
                    Text("Листы по порядку")
                    ScrollView {
                        ForEach(chosen) { sheet in
                            HStack {
                                Text(sheet.name)
                                Spacer()
                                Button("↑") {
                                    if let i = selected.firstIndex(of: sheet.id), i > 0 { selected.swapAt(i, i - 1) }
                                }.disabled(selected.first == sheet.id).accessibilityLabel("Поднять " + sheet.name)
                                Button("↓") {
                                    if let i = selected.firstIndex(of: sheet.id), i + 1 < selected.count { selected.swapAt(i, i + 1) }
                                }.disabled(selected.last == sheet.id).accessibilityLabel("Опустить " + sheet.name)
                                Button("×") { selected.removeAll { $0 == sheet.id } }.accessibilityLabel("Убрать " + sheet.name)
                            }
                        }
                    }
                }
            }.frame(height: 150)
            if append {
                Toggle("Записать источник добавленных строк", isOn: $updateSource)
                if updateSource {
                    Picker("Столбец источника", selection: $source) {
                        Text("Создать новый").tag("")
                        ForEach(chosen.first?.columns.filter { $0.kind == .text } ?? []) { col in Text(col.name).tag(col.name) }
                    }
                }
            } else { TextField("Название нового листа", text: $name) }
            if !sideBySide { Toggle("Показать сводку", isOn: $summary) }
            if submitted, let issue = workspace.sessionIssue { Text(issue).foregroundStyle(.red) }
            HStack {
                Spacer()
                Button("Закрыть", role: .cancel) { dismissWindow(id: windowID) }
                Button("Объединить") {
                    var lines = [(sideBySide ? "RMERGE " : "WSTACK ") + chosen.map { quoted($0.name) }.joined(separator: " ")]
                    if append {
                        lines.append("APPEND")
                        if updateSource { lines.append(source.isEmpty ? "SOURCE" : "SOURCE " + quoted(source)) }
                    } else if !name.isEmpty { lines.append((sideBySide ? "NAME " : "NEWWS ") + quoted(name)) }
                    if !sideBySide && !summary { lines.append("NODEFAULT") }
                    submitted = true
                    workspace.runSession(lines.joined(separator: ";\n") + ".", action: sideBySide ? "Расположить листы рядом" : "Объединить листы по строкам")
                }.keyboardShortcut(.defaultAction)
                    .disabled(chosen.count < 2 || name.contains(where: \.isNewline) || workspace.loading || workspace.sessionTask != nil)
            }
        }.padding(20).frame(width: 570)
        .onAppear { submitted = false }
        .onChange(of: selected.first) { source = "" }
        .onChange(of: workspace.projectID) { dismissWindow(id: windowID) }
        .onChange(of: workspace.sessionTask == nil) {
            if submitted, workspace.sessionTask == nil, workspace.sessionIssue == nil { dismissWindow(id: windowID) }
        }
    }
}
