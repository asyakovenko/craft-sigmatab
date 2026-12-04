import SigmaCore
import SwiftUI

struct WorksheetConversionDialog: View {
    let workspace: Workspace
    @Environment(\.dismiss) private var dismiss
    @State private var source = ""
    @State private var keys = ""
    @State private var values = ""
    @State private var append = true
    @State private var destination = ""
    @State private var showSummary = true
    @State private var submitting = false

    var body: some View {
        let columns = workspace.activeSheet?.columns.filter { !$0.isHidden } ?? []
        let command = command(columns: columns)
        VStack(alignment: .leading, spacing: 16) {
            Form {
                columnPicker("Исходный столбец", selection: $source, columns: columns)
                Section("Столбцы таблицы соответствий") {
                    columnPicker("Текущие значения", selection: $keys, columns: columns)
                    columnPicker("Новые значения", selection: $values, columns: columns)
                }
                Picker("Сохранить результат", selection: $append) {
                    Text("В конце текущего листа").tag(true)
                    Text("В указанный столбец").tag(false)
                }
                if !append {
                    TextField("Выходной столбец", text: $destination, prompt: Text("C5 или имя столбца"))
                }
                Toggle("Показать сводную таблицу", isOn: $showSummary)
            }
            if submitting, let issue = workspace.sessionIssue {
                Text(issue).foregroundStyle(.red)
            }
            HStack {
                Spacer()
                Button("Закрыть", role: .cancel) { dismiss() }
                Button("Перекодировать") {
                    guard let command, workspace.sessionTask == nil else { return }
                    submitting = true
                    workspace.runSession(command, action: "Перекодировать по таблице")
                }
                .keyboardShortcut(.defaultAction)
                .disabled(command == nil || workspace.loading || workspace.sessionTask != nil)
            }
        }
        .padding(20)
        .frame(width: 460)
        .onChange(of: workspace.sessionTask == nil) {
            if submitting, workspace.sessionTask == nil, workspace.sessionIssue == nil { dismiss() }
        }
    }

    private func columnPicker(_ label: String, selection: Binding<String>, columns: [Column]) -> some View {
        Picker(label, selection: selection) {
            Text("Выберите столбец").tag("")
            ForEach(columns) { column in
                Text(column.id == column.name ? column.id : "\(column.id) · \(column.name)").tag(column.id)
            }
        }
    }

    private func command(columns: [Column]) -> String? {
        guard let input = columns.first(where: { $0.id == source }),
              [keys, values].allSatisfy({ id in columns.contains { $0.id == id } }) else { return nil }
        let name: String
        if append {
            let used = Set(workspace.activeSheet?.columns.map { $0.name.lowercased() } ?? [])
            let label = "Код " + input.name
            var candidate = label
            var number = 2
            while used.contains(candidate.lowercased()) {
                candidate = label + " " + String(number)
                number += 1
            }
            name = candidate
        } else {
            name = destination.trimmingCharacters(in: .whitespaces)
        }
        guard !name.isEmpty, !name.contains(where: \.isNewline) else { return nil }
        let upper = name.uppercased()
        let match = !append && upper.first == "C" && !upper.dropFirst().isEmpty &&
            upper.dropFirst().allSatisfy { $0.isNumber && $0.isASCII }
        let output = match ? upper : "\"" + name.replacingOccurrences(of: "\"", with: "\"\"") + "\""
        return "CONVERT \(keys) \(values) \(source) \(output)" + (showSummary ? "." : ";\n  NODEFAULT.")
    }
}
