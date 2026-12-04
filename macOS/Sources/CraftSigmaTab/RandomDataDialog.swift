import SigmaCore
import SwiftUI

struct RandomDataDialog: View {
    enum Mode: Codable, Hashable {
        case base, sample, generate(RandomDataDistribution)

        var title: String {
            switch self {
            case .base: "Начальное число генератора"
            case .sample: "Выборка из столбцов"
            case .generate(let distribution): distribution.title
            }
        }
    }

    let workspace: Workspace
    let mode: Mode
    @Environment(\.dismiss) private var dismiss
    @State private var base = "1"
    @State private var count = "10"
    @State private var sources = ""
    @State private var destinations = ""
    @State private var replacement = false
    @State private var totalTrials = true
    @State private var arguments: [String]
    @State private var submitting = false

    init(workspace: Workspace, mode: Mode) {
        self.workspace = workspace
        self.mode = mode
        if case .generate(let distribution) = mode {
            _arguments = State(initialValue: distribution.usesWorksheetParameters
                ? Array(repeating: "", count: distribution.parameterLabels.count)
                : distribution.defaults.map { Cell.number($0).text })
        } else {
            _arguments = State(initialValue: [])
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            Text(mode.title).font(.headline)
            Form {
                if mode == .base {
                    TextField("Начальное число", text: $base)
                } else {
                    TextField("Число строк", text: $count)
                    if mode == .sample {
                        HStack {
                            TextField("Исходные столбцы", text: $sources, prompt: Text("C1 C2"))
                            Menu("Добавить столбец") {
                                ForEach(workspace.activeSheet?.visibleColumns ?? []) { column in
                                    Button(column.name == column.id ? column.id : "\(column.id) · \(column.name)") {
                                        sources = [sources, column.id].filter { !$0.isEmpty }.joined(separator: " ")
                                    }
                                }
                            }
                        }
                    }
                    TextField("Выходные столбцы", text: $destinations, prompt: Text("C3 C4"))
                    if mode == .sample {
                        Toggle("Выборка с возвращением", isOn: $replacement)
                    } else if case .generate(let distribution) = mode {
                        ForEach(Array(distribution.parameterLabels.enumerated()), id: \.offset) { index, label in
                            TextField(label, text: $arguments[index])
                        }
                        if distribution.hasTrialCountMode {
                            Toggle("Считать все испытания", isOn: $totalTrials)
                        }
                    }
                }
            }
            if submitting, let issue = workspace.sessionIssue { Text(issue).foregroundStyle(.red) }
            HStack {
                Spacer()
                Button("Отменить", role: .cancel) { dismiss() }
                Button("Выполнить") {
                    guard let command, workspace.sessionTask == nil else { return }
                    submitting = true
                    workspace.runSession(command, action: mode.title)
                }
                .keyboardShortcut(.defaultAction)
                .disabled(command == nil || workspace.loading || workspace.sessionTask != nil)
            }
        }
        .padding(20)
        .frame(width: 465)
        .onChange(of: workspace.sessionTask == nil) {
            if submitting, workspace.sessionTask == nil, workspace.sessionIssue == nil { dismiss() }
        }
    }

    private var command: String? {
        if mode == .base {
            guard let value = Double(base.trimmingCharacters(in: .whitespacesAndNewlines)),
                  value.isFinite, value.rounded(.towardZero) == value else { return nil }
            return "BASE \(value)"
        }
        guard let count = Int(count.trimmingCharacters(in: .whitespacesAndNewlines)), count > 0,
              let destinations = columnList(destinations) else { return nil }
        switch mode {
        case .base:
            return nil
        case .sample:
            guard let sources = columnList(sources) else { return nil }
            return "SAMPLE \(count) \(sources) \(destinations);\n  \(replacement ? "REPLACE" : "NOREPLACE")."
        case .generate(let distribution):
            if distribution.usesWorksheetParameters {
                let references = arguments.compactMap(columnList)
                guard references.count == arguments.count else { return nil }
                return "RANDOM \(count) \(destinations);\n  \(distribution.rawValue) \(references.joined(separator: " "))."
            }
            let values = arguments.compactMap { argument -> Double? in
                guard let value = Double(argument.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")),
                      value.isFinite else { return nil }
                return value
            }
            guard values.count == arguments.count else { return nil }
            let parameters = values.map { String($0) }.joined(separator: " ")
            let mode = distribution.hasTrialCountMode ? ";\n  " + (totalTrials ? "TOTAL" : "NONEVENT") : ""
            return "RANDOM \(count) \(destinations);\n  \(distribution.rawValue) \(parameters)\(mode)."
        }
    }

    private func columnList(_ input: String) -> String? {
        let list = input.trimmingCharacters(in: .whitespaces)
        return list.isEmpty || list.contains(where: \.isNewline) ? nil : list
    }
}
