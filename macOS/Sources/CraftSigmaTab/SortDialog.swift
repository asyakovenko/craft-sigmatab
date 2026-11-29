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
    @State private var specified = false
    @State private var selected = Set<String>()
    @State private var destinations: [String: String] = [:]
    @State private var newSheetName = ""
    @State private var targetSheetID: Int?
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
            Toggle("Сортировать только выбранные столбцы", isOn: $specified)
                .onChange(of: specified) {
                    if !specified && storage == "COLUMNS" { storage = "NEWWS" }
                }
            if specified {
                ScrollView {
                    VStack(alignment: .leading) {
                        ForEach(columns) { col in
                            HStack {
                                Toggle(col.id == col.name ? col.id : col.id + " · " + col.name, isOn: Binding(
                                    get: { selected.contains(col.id) },
                                    set: { if $0 { selected.insert(col.id) } else { selected.remove(col.id) } }
                                ))
                                if storage == "COLUMNS", selected.contains(col.id) {
                                    TextField("Куда записать " + col.id, text: Binding(
                                        get: { destinations[col.id] ?? "" }, set: { destinations[col.id] = $0 }
                                    ))
                                }
                            }
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }.frame(height: min(140, CGFloat(columns.count) * 32))
            }
            Picker("Сохранить результат", selection: $storage) {
                Text("В новый лист").tag("NEWWS")
                Text("В конец текущего листа").tag("AFTER")
                Text("В исходных столбцах").tag("ORIGINAL")
                if specified { Text("В указанных столбцах").tag("COLUMNS") }
                Text("В конец выбранного листа").tag("SHEET")
            }
            if storage == "NEWWS" {
                TextField("Имя нового листа (необязательно)", text: $newSheetName)
            } else if storage == "SHEET" {
                Picker("Лист", selection: $targetSheetID) {
                    ForEach(workspace.project?.workbook.sheets ?? []) { sheet in
                        Text(sheet.name).tag(Optional(sheet.id))
                    }
                }
            }
            Toggle("Дополнить короткие столбцы пропусками", isOn: $unequal)
            if submitted, let issue = workspace.sessionIssue { Text(issue).foregroundStyle(.red) }
            HStack {
                Spacer()
                Button("Закрыть", role: .cancel) { dismissWindow(id: "sort-data") }
                Button("Сортировать") {
                    var arguments = specified ? columns.map(\.id).filter(selected.contains) : []
                    if storage == "COLUMNS" {
                        arguments += arguments.map { id in
                            let value = (destinations[id] ?? "").trimmingCharacters(in: .whitespaces)
                            return value.range(of: #"^[Cc][0-9]+$"#, options: .regularExpression) == nil ? quoted(value) : value
                        }
                    }
                    var lines = [(["SORT"] + arguments).joined(separator: " "), "BY " + keys.map(\.column).joined(separator: " ")]
                    let desc = keys.filter(\.descending).map(\.column)
                    if !desc.isEmpty { lines.append("DESCENDING " + desc.joined(separator: " ")) }
                    if unequal { lines.append("UNEQUAL") }
                    switch storage {
                    case "NEWWS": lines.append(newSheetName.isEmpty ? storage : storage + " " + quoted(newSheetName))
                    case "SHEET":
                        guard let sheet = workspace.project?.workbook.sheets.first(where: { $0.id == targetSheetID }) else { return }
                        lines.append("AFTER " + quoted(sheet.name))
                    case "COLUMNS": break
                    default: lines.append(storage)
                    }
                    submitted = true
                    workspace.runSession(lines.joined(separator: ";\n") + ".", action: "Сортировать лист")
                }.keyboardShortcut(.defaultAction)
                .disabled((specified && selected.isEmpty) ||
                          (storage == "COLUMNS" && selected.contains { (destinations[$0] ?? "").trimmingCharacters(in: .whitespaces).isEmpty }) ||
                          keys.isEmpty || Set(keys.map(\.column)).count != keys.count || workspace.sessionTask != nil || workspace.loading)
            }
        }
        .padding(20).frame(width: 470)
        .onAppear {
            keys = columns.first.map { [Key(column: $0.id)] } ?? []
            targetSheetID = workspace.activeSheet?.id
            selected = selected.intersection(columns.map(\.id))
            submitted = false
        }
        .onChange(of: workspace.sessionTask == nil) {
            if submitted, workspace.sessionTask == nil, workspace.sessionIssue == nil { dismissWindow(id: "sort-data") }
        }
        .onChange(of: workspace.projectID) { dismissWindow(id: "sort-data") }
        .onChange(of: workspace.activeSheet?.id) { dismissWindow(id: "sort-data") }
    }

    private func quoted(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "''") + "'"
    }
}
