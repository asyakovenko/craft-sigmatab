import SwiftUI
import SigmaCore

enum PatternForm: String, CaseIterable {
    case simple = "numeric-pattern"
    case numbers = "arbitrary-numbers"
    case calendar = "calendar-pattern"
    case dates = "date-list-pattern"
    case text = "text-pattern"

    var title: String {
        switch self {
        case .simple: "Простой числовой ряд"
        case .numbers: "Произвольный числовой ряд"
        case .calendar: "Простой ряд дат и времени"
        case .dates: "Произвольный ряд дат и времени"
        case .text: "Текстовые значения"
        }
    }
}

struct PatternDialog: View {
    let form: PatternForm
    let workspace: Workspace
    @Environment(\.dismissWindow) private var dismissWindow
    @State private var destination = ""
    @State private var first = "1"
    @State private var last = ""
    @State private var sequence = ""
    @State private var step = "1"
    @State private var unit = DatePatternUnit.day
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
        guard let items = argument(each, repeatCount: true), let groups = argument(cycles, repeatCount: true) else { return nil }
        let pattern: String
        switch form {
        case .simple:
            guard let a = argument(first), let b = argument(last), let d = argument(step), Double(d) != 0 else { return nil }
            pattern = "\(a):\(b)/\(d)"
        case .calendar:
            func bound(_ raw: String) -> String? {
                let value = raw.trimmingCharacters(in: .whitespaces)
                guard !value.isEmpty, !value.contains(where: \.isNewline) else { return nil }
                if value.uppercased().wholeMatch(of: #/K[0-9]+/#) != nil { return value }
                return "\"" + value.replacingOccurrences(of: "\"", with: "\"\"") + "\""
            }
            guard let a = bound(first), let b = bound(last), let d = argument(step, repeatCount: true) else { return nil }
            return "DSET \(target);\nDSTART \(a);\nDEND \(b);\n\(unit.rawValue) \(d);\nRVALUE \(items);\nRLIST \(groups)."
        case .numbers:
            guard !sequence.trimmingCharacters(in: .whitespaces).isEmpty,
                  sequence.allSatisfy({ "0123456789kKeE+-.:/,* \t".contains($0) }) else { return nil }
            pattern = sequence.replacingOccurrences(of: ",", with: ".")
        case .text, .dates:
            var input = sequence.trimmingCharacters(in: .whitespaces)[...]
            guard !input.isEmpty, !input.contains(where: \.isNewline) else { return nil }
            var values: [String] = []
            while !input.isEmpty {
                guard let match = input.prefixMatch(of: #/("(?:[^"]|"")*"|[^"\s]+)(?:\s+|$)/#) else { return nil }
                let token = match.1
                values.append(token.first == "\"" ? String(token) : "\"" + token + "\"")
                input = input[match.range.upperBound...]
            }
            pattern = values.joined(separator: " ")
            if form == .dates {
                return "DSET \(target);\nLIST \(pattern);\nRVALUE \(items);\nRLIST \(groups)."
            }
        }
        return "\(form == .text ? "TSET" : "SET") \(target)\n\(groups)(\(pattern))\(items)\nEND"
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
                if form == .simple || form == .calendar {
                    field("Первое значение", $first)
                    field("Последнее значение", $last)
                    field("Шаг", $step)
                    if form == .calendar {
                        GridRow {
                            Text("Единица шага")
                            Picker("Единица шага", selection: $unit) {
                                ForEach(DatePatternUnit.allCases, id: \.self) { Text($0.title).tag($0) }
                            }.labelsHidden()
                        }
                    }
                } else if form == .numbers {
                    field("Числа через пробел", $sequence)
                } else if form == .dates {
                    field("Даты и время через пробел", $sequence)
                        .help("Значения с пробелами заключайте в двойные кавычки")
                } else {
                    field("Метки через пробел", $sequence)
                        .help("Метки с пробелами заключайте в двойные кавычки")
                }
                field("Число повторов каждого значения", $each)
                field("Число повторов всего ряда", $cycles)
            }
            if submitted, let issue = workspace.sessionIssue { Text(issue).foregroundStyle(.red) }
            HStack {
                Spacer()
                Button("Закрыть", role: .cancel) { dismissWindow(id: form.rawValue) }
                Button("Создать") {
                    guard let command else { return }
                    submitted = true
                    workspace.runSession(command, action: form.title)
                }
                .keyboardShortcut(.defaultAction)
                .disabled(command == nil || workspace.activeSheet == nil || workspace.loading || workspace.sessionTask != nil)
            }
        }
        .padding(20)
        .frame(width: 450)
        .onAppear {
            if form == .calendar { first = "" }
            let used = Set(workspace.activeSheet?.columns.map(\.id) ?? [])
            destination = (1...2048).map { "C" + String($0) }.first { !used.contains($0) } ?? ""
            submitted = false
        }
        .onChange(of: workspace.sessionTask == nil) {
            if submitted, workspace.sessionTask == nil, workspace.sessionIssue == nil { dismissWindow(id: form.rawValue) }
        }
        .onChange(of: workspace.projectID) { dismissWindow(id: form.rawValue) }
        .onChange(of: workspace.activeSheet?.id) { dismissWindow(id: form.rawValue) }
    }
}
