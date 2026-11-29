import SwiftUI
import SigmaCore

struct NumericPatternDialog: View {
    let workspace: Workspace
    @Environment(\.dismissWindow) private var dismissWindow
    @State private var destination = ""
    @State private var first = "1"
    @State private var last = ""
    @State private var step = "1"
    @State private var each = "1"
    @State private var cycles = "1"
    @State private var submitted = false

    private var command: String? {
        let column = destination.trimmingCharacters(in: .whitespaces)
        guard !column.isEmpty, !column.contains(where: \.isNewline) else { return nil }
        let target = column.uppercased().wholeMatch(of: #/C[0-9]+/#) != nil ? column
            : "'" + column.replacingOccurrences(of: "'", with: "''") + "'"
        func argument(_ raw: String, repeatCount: Bool = false) -> String? {
            let value = raw.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")
            if value.uppercased().wholeMatch(of: #/K[0-9]+/#) != nil { return value }
            if repeatCount { return Int(value).flatMap { $0 > 0 ? String($0) : nil } }
            return Double(value)?.isFinite == true ? value : nil
        }
        guard let a = argument(first), let b = argument(last), let d = argument(step), Double(d) != 0,
              let items = argument(each, repeatCount: true), let groups = argument(cycles, repeatCount: true) else { return nil }
        return "SET \(target)\n\(groups)(\(a):\(b)/\(d))\(items)\nEND"
    }

    private func field(_ label: String, _ value: Binding<String>) -> some View {
        GridRow {
            Text(label)
            TextField("", text: value).accessibilityLabel(label)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 9) {
                field("Сохранить в столбец", $destination)
                field("Первое значение", $first)
                field("Последнее значение", $last)
                field("Шаг", $step)
                field("Число повторов каждого значения", $each)
                field("Число повторов всего ряда", $cycles)
            }
            if submitted, let issue = workspace.sessionIssue { Text(issue).foregroundStyle(.red) }
            HStack {
                Spacer()
                Button("Закрыть", role: .cancel) { dismissWindow(id: "numeric-pattern") }
                Button("Создать") {
                    guard let command else { return }
                    submitted = true
                    workspace.runSession(command, action: "Простой числовой ряд")
                }
                .keyboardShortcut(.defaultAction)
                .disabled(command == nil || workspace.activeSheet == nil || workspace.loading || workspace.sessionTask != nil)
            }
        }
        .padding(20)
        .frame(width: 450)
        .onAppear {
            let used = Set(workspace.activeSheet?.columns.map(\.id) ?? [])
            destination = (1...2048).map { "C" + String($0) }.first { !used.contains($0) } ?? ""
            submitted = false
        }
        .onChange(of: workspace.sessionTask == nil) {
            if submitted, workspace.sessionTask == nil, workspace.sessionIssue == nil { dismissWindow(id: "numeric-pattern") }
        }
        .onChange(of: workspace.projectID) { dismissWindow(id: "numeric-pattern") }
        .onChange(of: workspace.activeSheet?.id) { dismissWindow(id: "numeric-pattern") }
    }
}
