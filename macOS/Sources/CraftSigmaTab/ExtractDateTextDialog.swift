import SwiftUI
import SigmaCore

struct ExtractDateTextDialog: View {
    let workspace: Workspace
    @Environment(\.dismissWindow) private var dismissWindow
    @State private var source = ""
    @State private var target = ""
    @State private var selected: Set<TextDateComponent> = []
    @State private var shortYear = false
    @State private var submitted = false

    private var columns: [Column] { workspace.activeSheet?.columns.filter { $0.kind == .dateSerial && $0.dateDisplay != .elapsedHours && $0.dateDisplay != .elapsedMinutes } ?? [] }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Picker("Исходный столбец", selection: $source) {
                ForEach(columns) { column in
                    Text(column.name == column.id ? column.id : column.id + " · " + column.name).tag(column.id)
                }
            }
            TextField("Сохранить текст в столбец", text: $target)
            LazyVGrid(columns: [GridItem(.flexible(), alignment: .leading), GridItem(.flexible(), alignment: .leading)]) {
                ForEach(TextDateComponent.allCases, id: \.self) { part in
                    Toggle(part.label, isOn: Binding(get: { selected.contains(part) }, set: { enabled in
                        if enabled { selected.insert(part) } else { selected.remove(part) }
                    }))
                }
            }
            if selected.contains(.year) { Toggle("Две цифры года", isOn: $shortYear) }
            if submitted, let issue = workspace.sessionIssue { Text(issue).foregroundStyle(.red) }
            HStack {
                Spacer()
                Button("Закрыть", role: .cancel) { dismissWindow(id: "extract-date-text") }
                Button("Извлечь") {
                    let name = target.trimmingCharacters(in: .whitespaces)
                    let token = name.uppercased().wholeMatch(of: #/C[0-9]+/#) != nil ? name : "'" + name.replacingOccurrences(of: "'", with: "''") + "'"
                    submitted = true
                    var clauses = ["TEXT " + source + " " + token] + TextDateComponent.allCases.filter { selected.contains($0) }.map(\.rawValue)
                    if shortYear && selected.contains(.year) { clauses.append("TWODIGIT") }
                    workspace.runSession(clauses.joined(separator: ";\n") + ".", action: "Извлечь в текст")
                }
                .keyboardShortcut(.defaultAction)
                .disabled(selected.isEmpty || source.isEmpty || target.trimmingCharacters(in: .whitespaces).isEmpty || target.contains(where: \.isNewline) || workspace.loading || workspace.sessionTask != nil)
            }
        }
        .padding(20).frame(width: 410)
        .onAppear {
            source = columns.first?.id ?? ""
            let used = Set(workspace.activeSheet?.columns.map(\.id) ?? [])
            target = (1...2048).lazy.map { "C" + String($0) }.first { !used.contains($0) } ?? ""
            selected = []
            shortYear = false
            submitted = false
        }
        .onChange(of: workspace.sessionTask == nil) {
            if submitted, workspace.sessionTask == nil, workspace.sessionIssue == nil { dismissWindow(id: "extract-date-text") }
        }
        .onChange(of: workspace.projectID) { dismissWindow(id: "extract-date-text") }
        .onChange(of: workspace.activeSheet?.id) { dismissWindow(id: "extract-date-text") }
    }
}


private extension TextDateComponent {
    var label: String {
        switch self {
        case .weekday: "День недели"
        case .day: "День месяца"
        case .week: "Неделя"
        case .month: "Месяц"
        case .quarter: "Квартал"
        case .year: "Год"
        case .hour: "Час"
        case .minute: "Минута"
        case .second: "Секунда"
        case .tenths: "Десятые секунды"
        case .hundredths: "Сотые секунды"
        case .thousandths: "Тысячные секунды"
        }
    }
}
