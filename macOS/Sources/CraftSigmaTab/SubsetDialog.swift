import SwiftUI
import SigmaCore

struct SubsetDialog: View {
    private enum Mode: String, CaseIterable {
        case rows = "Номера строк"
        case categories = "Категории столбца"
        case formula = "Формула"
        case formatting = "Подсветка ячеек"
    }
    let workspace: Workspace
    @Environment(\.dismissWindow) private var dismissWindow
    @State private var mode = Mode.rows
    @State private var include = true
    @State private var query = ""
    @State private var name = ""
    @State private var columnID: String?
    @State private var selected: Set<String> = []
    @State private var existingSheetIDs: Set<Int> = []
    @State private var submitted = false

    var body: some View {
        let columns = (workspace.activeSheet?.columns ?? []).filter {
            mode == .formatting ? $0.lightGreenHighlightThreshold != nil : $0.kind == .text
        }
        let column = columns.first { $0.id == columnID }
        let levels = Set(column?.values.compactMap { cell -> String? in
            guard case .text(let value) = cell, !value.isEmpty, !value.contains(where: \.isNewline) else { return nil }
            return value
        } ?? []).sorted()
        VStack(alignment: .leading, spacing: 12) {
            Picker("Отбирать по", selection: $mode) {
                ForEach(Mode.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            Picker("Действие", selection: $include) {
                Text("Включить подходящие строки").tag(true)
                Text("Исключить подходящие строки").tag(false)
            }
            if mode == .categories || mode == .formatting {
                Picker("Столбец", selection: $columnID) {
                    Text(mode == .formatting ? "Выберите столбец с подсветкой" : "Выберите текстовый столбец").tag(String?.none)
                    ForEach(columns) { Text("\($0.id) · \($0.name)").tag(Optional($0.id)) }
                }
                if mode == .formatting && columns.isEmpty {
                    Text("На листе нет столбцов со светло-зелёной подсветкой по числовому порогу.")
                        .foregroundStyle(.secondary)
                }
                if mode == .categories && !levels.isEmpty {
                    ScrollView {
                        LazyVStack(alignment: .leading) {
                            ForEach(levels, id: \.self) { level in
                                Toggle(level, isOn: Binding(get: { selected.contains(level) }, set: { enabled in
                                    if enabled { selected.insert(level) } else { selected.remove(level) }
                                }))
                            }
                        }.frame(maxWidth: .infinity, alignment: .leading)
                    }.frame(height: min(170, CGFloat(levels.count) * 25))
                }
            } else {
                TextField(mode.rawValue, text: $query,
                          prompt: Text(mode == .rows ? "1:4 15 20:22" : "C1 > 5 And C1 <= 10"))
            }
            TextField("Название нового листа", text: $name, prompt: Text("Как у исходного листа с пометкой «Выборка»"))
            if submitted, let issue = workspace.sessionIssue { Text(issue).foregroundStyle(.red) }
            HStack {
                Spacer()
                Button("Закрыть", role: .cancel) { dismissWindow(id: "subset-data") }
                Button("Создать лист") {
                    let clause: String
                    switch mode {
                    case .rows: clause = "ROWS " + query.replacingOccurrences(of: ",", with: " ")
                    case .formula: clause = "WHERE " + quoted(query, using: "\"")
                    case .formatting:
                        guard let column else { return }
                        clause = "CFORMAT " + column.id
                    case .categories:
                        guard let columnID else { return }
                        clause = "ANY " + columnID + " " + levels.filter(selected.contains).map { quoted($0, using: "'") }.joined(separator: " ")
                    }
                    var lines = ["SUBSET", include ? "INCLUDE" : "EXCLUDE", clause]
                    if !name.trimmingCharacters(in: .whitespaces).isEmpty { lines.append("NAME " + quoted(name, using: "\"")) }
                    existingSheetIDs = Set(workspace.project?.workbook.sheets.map(\.id) ?? [])
                    submitted = true
                    workspace.runSession(lines.joined(separator: ";\n") + ".", action: "Отобрать строки")
                }
                .keyboardShortcut(.defaultAction)
                .disabled(workspace.loading || workspace.sessionTask != nil || name.contains(where: \.isNewline)
                          || !canCreate(column: column, levels: levels))
            }
        }
        .padding(20)
        .frame(width: 480)
        .onChange(of: mode) { _, _ in
            query = ""
            columnID = nil
        }
        .onChange(of: columnID) { _, _ in selected = [] }
        .onChange(of: workspace.projectID) { dismissWindow(id: "subset-data") }
        .onChange(of: workspace.activeSheet?.id) { dismissWindow(id: "subset-data") }
        .onChange(of: workspace.sessionTask == nil) {
            if submitted, workspace.sessionTask == nil, workspace.sessionIssue == nil,
               let newSheet = workspace.project?.workbook.sheets.first(where: { !existingSheetIDs.contains($0.id) }) {
                workspace.selection = .sheet(newSheet.id)
                workspace.activeSheetID = newSheet.id
                dismissWindow(id: "subset-data")
            }
        }
    }

    private func canCreate(column: Column?, levels: [String]) -> Bool {
        switch mode {
        case .formatting: return column != nil
        case .categories: return column != nil && levels.contains(where: selected.contains)
        case .rows, .formula: break
        }
        return !query.trimmingCharacters(in: .whitespaces).isEmpty && !query.contains(where: \.isNewline)
            && (mode != .rows || query.allSatisfy { $0.isASCII && ($0.isNumber || " ,:/".contains($0)) })
    }

    private func quoted(_ value: String, using quote: String) -> String {
        quote + value.replacingOccurrences(of: quote, with: quote + quote) + quote
    }
}
