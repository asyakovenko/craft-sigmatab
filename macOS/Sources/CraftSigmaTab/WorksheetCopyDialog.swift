import SigmaCore
import SwiftUI

struct WorksheetCopyDialog: View {
    enum Operation: String, CaseIterable, Codable, Hashable, Identifiable {
        case columns = "Столбцы в столбцы"
        case constants = "Константы в константы"
        case columnToConstants = "Столбец в константы"
        case constantsToColumn = "Константы в столбец"

        var id: Self { self }
        var fromConstants: Bool { self == .constants || self == .constantsToColumn }
        var toConstants: Bool { self == .constants || self == .columnToConstants }
        var allowsOtherSheet: Bool { fromConstants == toConstants }
        var inputExample: String {
            if fromConstants { return "K1-K3" }
            return self == .columnToConstants ? "C1" : "C1 C2"
        }
        var outputExample: String {
            if toConstants { return self == .constants ? "K8-K10" : "K1-K20" }
            return self == .constantsToColumn ? "C5" : "C5 C6"
        }
    }

    private enum Destination: String, CaseIterable {
        case current = "В переменные текущего листа"
        case append = "После последней переменной на листе"
        case new = "В новый лист"
    }

    private enum Filter: String, CaseIterable {
        case all = "Все строки"
        case rows = "Номера строк"
        case condition = "Условие"
    }

    let workspace: Workspace
    let operation: Operation
    @Environment(\.dismiss) private var dismiss
    @State private var source = ""
    @State private var target = ""
    @State private var destination = Destination.current
    @State private var targetSheet: Int?
    @State private var newSheet = ""
    @State private var filter = Filter.all
    @State private var include = true
    @State private var query = ""
    @State private var names = false
    @State private var submitting = false
    @State private var existingSheets: Set<Int> = []

    var body: some View {
        let worksheets = workspace.project?.workbook.sheets ?? []
        let variables = workspace.activeSheet?.displayVariables.filter {
            $0.id.hasPrefix(operation.fromConstants ? "K" : "C")
        } ?? []
        VStack(alignment: .leading, spacing: 14) {
            Text(operation.rawValue).font(.headline)
            HStack {
                TextField("Источник", text: $source, prompt: Text(operation.inputExample))
                Menu("Переменные листа") {
                    ForEach(variables, id: \.id) { variable in
                        Button(variable.id == variable.name ? variable.id : "\(variable.id) · \(variable.name)") {
                            if operation == .columnToConstants { source = variable.id }
                            else { source = [source, variable.id].filter { !$0.isEmpty }.joined(separator: " ") }
                        }
                    }
                }.disabled(variables.isEmpty)
            }
            if operation.allowsOtherSheet {
                Picker("Назначение", selection: $destination) {
                    ForEach(Destination.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
            }
            switch destination {
            case .current:
                TextField(operation.toConstants ? "Выходные константы" : "Выходные столбцы",
                          text: $target, prompt: Text(operation.outputExample))
            case .append:
                Picker("Лист назначения", selection: $targetSheet) {
                    Text("Текущий лист").tag(Int?.none)
                    ForEach(worksheets.filter { $0.id != workspace.activeSheetID }) {
                        Text($0.name).tag(Optional($0.id))
                    }
                }
            case .new:
                TextField("Название листа", text: $newSheet, prompt: Text("Автоматически"))
            }
            if !operation.fromConstants {
                Picker("Строки", selection: $filter) {
                    ForEach(Filter.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                if filter != .all {
                    Picker("Действие", selection: $include) {
                        Text("Включить совпадения").tag(true)
                        Text("Исключить совпадения").tag(false)
                    }
                    TextField(filter.rawValue, text: $query, prompt: Text(filter == .rows ? "1 3:10/2" : "C1 > 20"))
                }
            }
            Toggle("Копировать имена", isOn: $names)
            if submitting, let issue = workspace.sessionIssue {
                Text(issue).foregroundStyle(.red)
            }
            HStack {
                Spacer()
                Button("Закрыть", role: .cancel) { dismiss() }
                Button("Копировать") {
                    guard let command = command(in: worksheets), workspace.sessionTask == nil else { return }
                    existingSheets = Set(worksheets.map(\.id))
                    submitting = true
                    workspace.runSession(command, action: "Копировать данные")
                }
                .keyboardShortcut(.defaultAction)
                .disabled(workspace.loading || workspace.sessionTask != nil || command(in: worksheets) == nil)
            }
        }
        .padding(20)
        .frame(width: 495)
        .navigationTitle(operation.rawValue)
        .onChange(of: workspace.sessionTask == nil) {
            guard submitting, workspace.sessionTask == nil, workspace.sessionIssue == nil else { return }
            let sheet: Int? = if destination == .new {
                workspace.project?.workbook.sheets.first { !existingSheets.contains($0.id) }?.id
            } else if destination == .append { targetSheet }
            else { nil }
            if let sheet {
                workspace.activeSheetID = sheet
                workspace.selection = .sheet(sheet)
            }
            dismiss()
        }
    }

    private func references(_ value: String, constants: Bool) -> String? {
        let family = constants ? "K" : "C"
        let fields = value.uppercased().split { $0 == " " || $0 == "," }
        guard !fields.isEmpty, fields.allSatisfy({ field in
            let ids = field.split(separator: "-", omittingEmptySubsequences: false)
            return (1...2).contains(ids.count) && ids.allSatisfy { id in
                id.hasPrefix(family) && id.count > 1 && id.dropFirst().allSatisfy { $0.isASCII && $0.isNumber }
            }
        }) else { return nil }
        return fields.joined(separator: " ")
    }

    private func command(in worksheets: [Worksheet]) -> String? {
        guard let source = references(source, constants: operation.fromConstants) else { return nil }
        var lines = ["COPY " + source]
        switch destination {
        case .current:
            guard let target = references(target, constants: operation.toConstants) else { return nil }
            lines[0] += " " + target
        case .append:
            if let targetSheet {
                guard let name = worksheets.first(where: { $0.id == targetSheet })?.name,
                      !name.contains(where: \.isNewline) else { return nil }
                lines.append("AFTER " + quote(name))
            } else { lines.append("AFTER") }
        case .new:
            let name = newSheet.trimmingCharacters(in: .whitespaces)
            guard !name.contains(where: \.isNewline) else { return nil }
            lines.append(name.isEmpty ? "NEWWS" : "NEWWS " + quote(name))
        }
        if !operation.fromConstants, filter != .all {
            guard !query.trimmingCharacters(in: .whitespaces).isEmpty, !query.contains(where: \.isNewline) else { return nil }
            lines.append(include ? "INCLUDE" : "EXCLUDE")
            if filter == .rows {
                guard query.allSatisfy({ $0.isASCII && ($0.isNumber || " ,:/".contains($0)) }) else { return nil }
                lines.append("ROWS " + query.replacingOccurrences(of: ",", with: " "))
            } else { lines.append("WHERE " + quote(query)) }
        }
        if names { lines.append("VARNAMES") }
        return lines.joined(separator: ";\n") + "."
    }

    private func quote(_ value: String) -> String {
        "\"" + value.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }
}
