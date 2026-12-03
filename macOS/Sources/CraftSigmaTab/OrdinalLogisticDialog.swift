import SigmaCore
import SwiftUI

struct OrdinalLogisticDialog: View {
    @Bindable var workspace: Workspace
    @Environment(\.dismiss) private var dismiss
    @State private var response = ""
    @State private var model = ""
    @State private var factors = ""
    @State private var frequency = ""
    @State private var order = ""
    @State private var link = BinaryLogistic.Link.logit
    @State private var storeProbabilities = ""
    @State private var submitted = false
    @State private var issue: String?

    var body: some View {
        Form {
            Picker("Отклик",selection:$response) {
                Text("Выберите столбец").tag("")
                ForEach(workspace.activeSheet?.columns ?? []) { c in Text(c.id + "  " + c.name).tag(c.id) }
            }
            TextField("Модель",text:$model,prompt:Text("C4 C4*C4"))
            TextField("Факторы",text:$factors)
            TextField("Частоты",text:$frequency)
            DisclosureGroup("Параметры") {
                Picker("Функция связи",selection:$link) {
                    ForEach(BinaryLogistic.Link.allCases,id:\.self) { Text($0.rawValue).tag($0) }
                }
                TextField("Порядок категорий",text:$order,prompt:Text("Уровни в кавычках или столбец"))
                TextField("Сохранить вероятности в столбцы",text:$storeProbabilities,prompt:Text("C5-C7"))
            }
            if let message = issue ?? (submitted ? workspace.sessionIssue ?? workspace.error : nil) { Text(message).foregroundStyle(.red) }
            HStack {
                Spacer()
                Button("Отмена") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Выполнить") { submit() }.keyboardShortcut(.defaultAction)
                    .disabled(response.isEmpty || model.isEmpty || workspace.sessionTask != nil)
            }
        }.padding(18).frame(width:520).onChange(of: workspace.sessionTask == nil) { _,done in
            if done && submitted && workspace.sessionIssue == nil && workspace.error == nil { dismiss() }
        }
    }

    private func submit() {
        let fields = [("FACTORS",factors),("FREQUENCY",frequency),("ORDER",order),("EPROBABILITY",storeProbabilities)]
        guard ([model] + fields.map(\.1)).allSatisfy({ !$0.contains(where: { $0.isNewline || ";#".contains($0) }) }) else {
            issue = "Введите каждое значение в одну строку."; return
        }
        var lines = ["OLOGISTIC " + response + " = " + model,link.rawValue.uppercased()]
        for (key,input) in fields where !input.isEmpty { lines.append(key + " " + input) }
        submitted = true
        issue = nil
        workspace.runSession(lines.joined(separator:";\n") + ".",action:OrdinalLogistic.title)
    }
}
