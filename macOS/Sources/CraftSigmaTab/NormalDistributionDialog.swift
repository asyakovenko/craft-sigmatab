import SwiftUI

struct NormalDistributionDialog: View {
    let workspace: Workspace
    @Environment(\.dismissWindow) private var dismissWindow
    @State private var operation = "CDF"
    @State private var mean = "0"
    @State private var deviation = "1"
    @State private var input = ""
    @State private var output = ""
    @State private var submitted = false

    var body: some View {
        Form {
            Picker("Вычислить", selection: $operation) {
                Text("Плотность вероятности").tag("PDF")
                Text("Накопленная вероятность").tag("CDF")
                Text("Обратная накопленная вероятность").tag("INVCDF")
            }
            TextField("Среднее", text: $mean)
            TextField("Стандартное отклонение", text: $deviation)
            TextField(operation == "INVCDF" ? "Вероятность или столбец" : "Значение или столбец", text: $input)
            TextField("Сохранить результат в", text: $output, prompt: Text("Оставьте пустым для вывода в отчёт"))
            if submitted, let issue = workspace.sessionIssue { Text(issue).foregroundStyle(.red) }
            HStack {
                Spacer()
                Button("Закрыть", role: .cancel) { dismissWindow(id: "normal-distribution") }
                Button("Вычислить") {
                    submitted = true
                    workspace.runSession("\(operation) \(input) \(output);\nNORMAL \(mean) \(deviation).", action: "Нормальное распределение")
                }.keyboardShortcut(.defaultAction)
                    .disabled(input.isEmpty || mean.isEmpty || deviation.isEmpty || workspace.loading || workspace.sessionTask != nil ||
                              [input, output, mean, deviation].contains { $0.contains(where: \.isNewline) || $0.contains(";") || $0.contains("#") })
            }
        }.padding(20).frame(width: 540)
        .onAppear { submitted = false }
        .onChange(of: workspace.sessionTask == nil) {
            if submitted, workspace.sessionTask == nil, workspace.sessionIssue == nil { dismissWindow(id: "normal-distribution") }
        }
        .onChange(of: workspace.projectID) { dismissWindow(id: "normal-distribution") }
        .onChange(of: workspace.activeSheet?.id) { dismissWindow(id: "normal-distribution") }
    }
}
