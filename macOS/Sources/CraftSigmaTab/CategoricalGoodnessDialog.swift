import SigmaCore
import SwiftUI

struct CategoricalGoodnessDialog: View {
    @Bindable var workspace: Workspace
    @Environment(\.dismiss) private var dismiss
    @State private var rawData = false
    @State private var data = ""
    @State private var labels = ""
    @State private var expected = ""
    @State private var reference = ""
    @State private var values = ""
    @State private var bars = true
    @State private var contributions = true
    @State private var ordered = true
    @State private var submitted = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let sheet = workspace.activeSheet {
                let numeric = sheet.columns.filter { $0.kind == .numeric }
                Picker("Данные", selection: $rawData) {
                    Text("Наблюдаемые частоты").tag(false)
                    Text("Исходные категории").tag(true)
                }.pickerStyle(.segmented)
                picker(rawData ? "Категории" : "Наблюдаемые частоты", $data, rawData ? sheet.columns : numeric, "Выберите столбец")
                if !rawData { picker("Названия категорий", $labels, sheet.columns, "По номеру строки") }
                Picker("Проверяемые доли", selection: $expected) {
                    Text("Равные доли").tag("")
                    Text("Заданные доли").tag("PROPORTIONS")
                    Text("Исторические частоты").tag("COUNTS")
                }
                if !expected.isEmpty {
                    picker("Источник значений", $reference, numeric, "Ввести значения")
                    if reference.isEmpty { TextField("Значения через пробел", text: $values) }
                }
                Toggle("График наблюдаемых и ожидаемых частот", isOn: $bars)
                Toggle("График вкладов в χ²", isOn: $contributions)
                if contributions { Toggle("По убыванию вклада", isOn: $ordered) }
                if submitted, let issue = workspace.sessionIssue ?? workspace.error { Text(issue).foregroundStyle(.red) }
                HStack {
                    Spacer()
                    Button("Отмена") { dismiss() }
                    Button("Рассчитать") {
                        var lines = [rawData ? "TCHISQUARE " + data : "TCHISQUARE"]
                        if !rawData {
                            lines.append("OBSERVED " + data)
                            if !labels.isEmpty { lines.append("LEVELS " + labels) }
                        }
                        if !expected.isEmpty {
                            let args = reference.isEmpty ? (numericArguments ?? "") : reference
                            lines.append(expected + " " + args)
                        }
                        lines.append("RTABLE")
                        if bars { lines.append("GBAR") }
                        if contributions {
                            lines.append("GCHISQ")
                            if ordered { lines.append("PARETO") }
                        }
                        workspace.runSession(lines.joined(separator: ";\n") + ".", action: CategoricalGoodness.title)
                        submitted = true
                    }.keyboardShortcut(.defaultAction)
                    .disabled(data.isEmpty || (!expected.isEmpty && reference.isEmpty && numericArguments == nil)
                              || workspace.loading || workspace.sessionTask != nil)
                }
                .onChange(of: rawData) { _, raw in
                    if !raw && !numeric.contains(where: { $0.id == data }) { data = "" }
                }
            }
        }
        .padding(18).frame(minWidth: 440)
        .onChange(of: workspace.sessionTask == nil) { _, finished in
            if submitted && finished && workspace.sessionIssue == nil && workspace.error == nil { dismiss() }
        }
    }

    private var numericArguments: String? {
        let parts = values.split(whereSeparator: \.isWhitespace)
        let numbers = parts.compactMap { Double($0.replacingOccurrences(of: ",", with: ".")) }
        guard !parts.isEmpty, numbers.count == parts.count, numbers.allSatisfy(\.isFinite) else { return nil }
        return numbers.map { String($0) }.joined(separator: " ")
    }

    private func picker(_ title: String, _ selection: Binding<String>, _ columns: [Column], _ placeholder: String) -> some View {
        Picker(title, selection: selection) {
            Text(placeholder).tag("")
            ForEach(columns) { Text($0.name).tag($0.id) }
        }
    }
}
