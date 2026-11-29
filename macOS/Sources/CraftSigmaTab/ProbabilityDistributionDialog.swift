import SwiftUI

struct ProbabilityDistributionDialog: View {
    let workspace: Workspace
    let uniform: Bool
    private var windowID: String { uniform ? "uniform-distribution" : "normal-distribution" }
    private var title: String { uniform ? "Равномерное распределение" : "Нормальное распределение" }
    @Environment(\.dismissWindow) private var dismissWindow
    @State private var operation = "CDF"
    @State private var firstParameter = "0"
    @State private var secondParameter = "1"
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
            TextField(uniform ? "Нижняя граница" : "Среднее", text: $firstParameter)
            TextField(uniform ? "Верхняя граница" : "Стандартное отклонение", text: $secondParameter)
            TextField(operation == "INVCDF" ? "Вероятность или столбец" : "Значение или столбец", text: $input)
            TextField("Сохранить результат в", text: $output, prompt: Text("Оставьте пустым для вывода в отчёт"))
            if submitted, let issue = workspace.sessionIssue { Text(issue).foregroundStyle(.red) }
            HStack {
                Spacer()
                Button("Закрыть", role: .cancel) { dismissWindow(id: windowID) }
                Button("Вычислить") {
                    submitted = true
                    workspace.runSession("\(operation) \(input) \(output);\n\(uniform ? "UNIFORM" : "NORMAL") \(firstParameter) \(secondParameter).", action: title)
                }.keyboardShortcut(.defaultAction)
                    .disabled(input.isEmpty || firstParameter.isEmpty || secondParameter.isEmpty || workspace.loading || workspace.sessionTask != nil ||
                              [input, output, firstParameter, secondParameter].contains { $0.contains(where: \.isNewline) || $0.contains(";") || $0.contains("#") })
            }
        }.padding(20).frame(width: 540)
        .onAppear { submitted = false }
        .onChange(of: workspace.sessionTask == nil) {
            if submitted, workspace.sessionTask == nil, workspace.sessionIssue == nil { dismissWindow(id: windowID) }
        }
        .onChange(of: workspace.projectID) { dismissWindow(id: windowID) }
        .onChange(of: workspace.activeSheet?.id) { dismissWindow(id: windowID) }
    }
}
