import SwiftUI
import SigmaCore

struct ShortRunChartDialog: View {
    @Bindable var workspace: Workspace
    @Environment(\.dismiss) private var dismiss
    @State private var variables = Set<String>()
    @State private var part = ""
    @State private var method = ShortRunChart.Pooling.runs
    @State private var median = false
    @State private var span = 2
    @State private var rules: Set<Int> = [1]
    @State private var storePoints = false
    @State private var submitted = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let sheet = workspace.activeSheet {
                Text("Переменные").font(.headline)
                ScrollView {
                    VStack(alignment: .leading) {
                        ForEach(sheet.columns.filter { $0.kind == .numeric }) { c in
                            Toggle(c.name, isOn: Binding(get: { variables.contains(c.id) }, set: { on in
                                if on { variables.insert(c.id) } else { variables.remove(c.id) }
                            }))
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }
                Picker("Идентификатор детали", selection: $part) {
                    Text("Выберите столбец").tag("")
                    ForEach(sheet.columns.filter { $0.kind != .dateSerial }) { c in Text(c.name).tag(c.id) }
                }
                Picker("Оценка σ", selection: $method) {
                    Text("По сериям").tag(ShortRunChart.Pooling.runs)
                    Text("По деталям").tag(ShortRunChart.Pooling.parts)
                    Text("Общая для всех наблюдений").tag(ShortRunChart.Pooling.common)
                    Text("Относительно размера (ln)").tag(ShortRunChart.Pooling.relative)
                }
                Toggle("Использовать медиану скользящих размахов", isOn: $median)
                Stepper("Длина скользящего окна: " + String(span), value: $span, in: 2...99)
                HStack {
                    Text("Тесты")
                    ForEach(1...8, id: \.self) { i in
                        Toggle(String(i), isOn: Binding(get: { rules.contains(i) }, set: { on in
                            if on { rules.insert(i) } else { rules.remove(i) }
                        }))
                    }
                }
                Toggle("Сохранить точки Z и MR в новые столбцы", isOn: $storePoints)
                if submitted, let issue = workspace.sessionIssue ?? workspace.error { Text(issue).foregroundStyle(.red) }
                HStack {
                    Spacer()
                    Button("Отмена") { dismiss() }
                    Button("Построить") {
                        let ids = sheet.columns.filter { variables.contains($0.id) }.map(\.id)
                        let tests = rules.isEmpty ? "0" : rules.sorted().map(String.init).joined(separator: " ")
                        var clauses = ["ZMRCHART " + (ids + [part]).joined(separator: " "), method.rawValue,
                                       median ? "MMR" : "AMR", "RSPAN " + String(span), "TEST " + tests]
                        if storePoints {
                            let last = sheet.columns.compactMap { Int($0.id.dropFirst()) }.max() ?? 0
                            let targets = (1...(2 * ids.count)).map { "C" + String(last + $0) }
                            clauses.append("PPOINTS " + targets.joined(separator: " "))
                        }
                        submitted = true
                        workspace.runSession(clauses.joined(separator: ";\n") + ".", action: ShortRunChart.title)
                    }.keyboardShortcut(.defaultAction)
                        .disabled(variables.isEmpty || part.isEmpty || workspace.loading || workspace.sessionTask != nil)
                }
            }
        }.padding(18).onChange(of: workspace.sessionTask == nil) { _, finished in
            if submitted && finished && workspace.sessionIssue == nil && workspace.error == nil { dismiss() }
        }
    }
}
