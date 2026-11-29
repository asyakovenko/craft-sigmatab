import SigmaCore
import SwiftUI

struct IndicatorDialog: View {
    let workspace: Workspace
    @Environment(\.dismissWindow) private var dismissWindow
    @State private var source = ""
    @State private var labels: [String] = []
    @State private var targets: [String] = []
    @State private var issue: String?
    @State private var submitted = false

    private func populate() {
        labels = []
        targets = []
        issue = nil
        submitted = false
        guard let column = workspace.activeSheet?.columns.first(where: { $0.id == source }) else { return }
        do {
            labels = try column.indicatorLevels().map { column.displayText(for: $0) }
            targets = labels.map { column.name + "_" + $0 }
        } catch { issue = error.localizedDescription }
    }

    private var command: String? {
        var names: [String] = []
        for target in targets {
            let value = target.trimmingCharacters(in: .whitespaces)
            guard !value.isEmpty, !value.contains(where: \.isNewline) else { return nil }
            names.append(value.uppercased().wholeMatch(of: #/C[0-9]+/#) != nil ? value : "'" + value.replacingOccurrences(of: "'", with: "''") + "'")
        }
        guard !names.isEmpty else { return nil }
        return "INDICATOR " + source + " " + names.joined(separator: " ") + "."
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Picker("Исходный столбец", selection: $source) {
                ForEach(workspace.activeSheet?.columns ?? []) { column in
                    Text(column.name == column.id ? column.id : column.id + " · " + column.name).tag(column.id)
                }
            }
            if !labels.isEmpty {
                ScrollView {
                    Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 6) {
                        GridRow { Text("Значение"); Text("Выходной столбец") }
                        ForEach(targets.indices, id: \.self) { index in
                            GridRow {
                                Text(labels[index])
                                TextField("", text: $targets[index]).accessibilityLabel("Индикатор для " + labels[index])
                            }
                        }
                    }.padding(2)
                }.frame(height: min(290, CGFloat(labels.count + 1) * 32))
            }
            if let message = issue ?? (submitted ? workspace.sessionIssue : nil) { Text(message).foregroundStyle(.red) }
            HStack {
                Spacer()
                Button("Закрыть", role: .cancel) { dismissWindow(id: "indicator-variables") }
                Button("Создать") {
                    guard let command else { return }
                    submitted = true
                    workspace.runSession(command, action: "Создать индикаторные переменные")
                }.keyboardShortcut(.defaultAction)
                .disabled(command == nil || workspace.loading || workspace.sessionTask != nil)
            }
        }
        .padding(20).frame(width: 460)
        .onAppear { source = workspace.activeSheet?.columns.first?.id ?? ""; populate() }
        .onChange(of: source) { populate() }
        .onChange(of: workspace.sessionTask == nil) {
            if submitted, workspace.sessionTask == nil, workspace.sessionIssue == nil { dismissWindow(id: "indicator-variables") }
        }
        .onChange(of: workspace.projectID) { dismissWindow(id: "indicator-variables") }
        .onChange(of: workspace.activeSheet?.id) { dismissWindow(id: "indicator-variables") }
    }
}
