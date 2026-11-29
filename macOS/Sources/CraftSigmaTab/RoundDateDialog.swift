import SwiftUI
import SigmaCore

struct RoundDateDialog: View {
    let workspace: Workspace
    @Environment(\.dismissWindow) private var dismissWindow
    @State private var source = ""
    @State private var target = ""
    @State private var unit = DateRounding.Unit.day
    @State private var method = DateRounding.Method.down
    @State private var submitted = false

    private var columns: [Column] { workspace.activeSheet?.columns.filter { $0.kind == .dateSerial && $0.dateDisplay != .elapsedHours && $0.dateDisplay != .elapsedMinutes } ?? [] }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Picker("Исходный столбец", selection: $source) {
                ForEach(columns) { column in
                    Text(column.name == column.id ? column.id : column.id + " · " + column.name).tag(column.id)
                }
            }
            TextField("Сохранить результат в столбец", text: $target)
            Picker("Округлить до", selection: $unit) {
                ForEach(DateRounding.Unit.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            Picker("Метод", selection: $method) {
                Text("Вниз").tag(DateRounding.Method.down)
                Text("Вверх").tag(DateRounding.Method.up)
                Text("До ближайшего").tag(DateRounding.Method.nearest)
            }
            if submitted, let issue = workspace.sessionIssue { Text(issue).foregroundStyle(.red) }
            HStack {
                Spacer()
                Button("Закрыть", role: .cancel) { dismissWindow(id: "round-date") }
                Button("Округлить") {
                    let name = target.trimmingCharacters(in: .whitespaces)
                    let token = name.uppercased().wholeMatch(of: #/C[0-9]+/#) != nil ? name : "'" + name.replacingOccurrences(of: "'", with: "''") + "'"
                    submitted = true
                    var clauses = ["DROUND " + source + " " + token, unit.rawValue]
                    if method != .down { clauses.append(method.rawValue) }
                    workspace.runSession(clauses.joined(separator: ";\n") + ".", action: "Округлить дату и время")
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
            if submitted, workspace.sessionTask == nil, workspace.sessionIssue == nil { dismissWindow(id: "round-date") }
        }
        .onChange(of: workspace.projectID) { dismissWindow(id: "round-date") }
        .onChange(of: workspace.activeSheet?.id) { dismissWindow(id: "round-date") }
    }
}
