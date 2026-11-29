import SigmaCore
import SwiftUI

struct ProbabilityDistributionDialog: View {
    let workspace: Workspace
    let distribution: ContinuousDistribution
    private var windowID: String { distribution.rawValue.lowercased() + "-distribution" }
    private var usesSecondParameter: Bool { distribution.labels.second != nil && !([.student, .chiSquare].contains(distribution) && operation == "PDF") }
    private var thirdLabel: String? { distribution == .fisher && operation == "PDF" ? nil : distribution.thirdLabel }
    private var title: String { distribution.fullTitle }

    init(workspace: Workspace, distribution: ContinuousDistribution) {
        self.workspace = workspace
        self.distribution = distribution
        _thirdParameter = State(initialValue: distribution == .hypergeometric ? "5" : (distribution == .triangular ? "1" : "0"))
        _firstParameter = State(initialValue: distribution == .discrete ? "" : String(distribution.defaults.first))
        _secondParameter = State(initialValue: distribution == .discrete ? "" : String(distribution.defaults.second))
    }

    @Environment(\.dismissWindow) private var dismissWindow
    @State private var countTrials = true
    @State private var operation = "CDF"
    @State private var firstParameter: String
    @State private var secondParameter: String
    @State private var thirdParameter: String
    @State private var input = ""
    @State private var output = ""
    @State private var submitted = false

    var body: some View {
        Form {
            Picker("Вычислить", selection: $operation) {
                Text(distribution.isDiscrete ? "Вероятность" : "Плотность вероятности").tag("PDF")
                Text("Накопленная вероятность").tag("CDF")
                Text("Обратная накопленная вероятность").tag("INVCDF")
            }
            if distribution.hasTrialCountMode {
                Picker("Подсчёт", selection: $countTrials) {
                    Text("Все испытания").tag(true)
                    Text("Только неудачи").tag(false)
                }
            }
            TextField(distribution.labels.first, text: $firstParameter)
            if usesSecondParameter, let label = distribution.labels.second { TextField(label, text: $secondParameter) }
            if let label = thirdLabel { TextField(label, text: $thirdParameter) }
            TextField(operation == "INVCDF" ? "Вероятность или столбец" : "Значение или столбец", text: $input)
            TextField("Сохранить результат в", text: $output, prompt: Text("Оставьте пустым для вывода в отчёт"))
            if submitted, let issue = workspace.sessionIssue { Text(issue).foregroundStyle(.red) }
            HStack {
                Spacer()
                Button("Закрыть", role: .cancel) { dismissWindow(id: windowID) }
                Button("Вычислить") {
                    submitted = true
                    let second = usesSecondParameter && !secondParameter.isEmpty ? " " + secondParameter : ""
                    let suffix = thirdLabel != nil && !thirdParameter.isEmpty ? " " + thirdParameter : ""
                    let countMode = distribution.hasTrialCountMode ? ";\n" + (countTrials ? "TOTAL" : "NONEVENT") : ""
                    workspace.runSession("\(operation) \(input) \(output);\n\(distribution.rawValue) \(firstParameter)\(second)\(suffix)\(countMode).", action: title)
                }.keyboardShortcut(.defaultAction)
                    .disabled(input.isEmpty || firstParameter.isEmpty || (usesSecondParameter && ![.student, .chiSquare].contains(distribution) && secondParameter.isEmpty) || ([.triangular, .hypergeometric].contains(distribution) && thirdParameter.isEmpty) || workspace.loading || workspace.sessionTask != nil ||
                              [input, output, firstParameter, secondParameter, thirdParameter].contains { $0.contains(where: \.isNewline) || $0.contains(";") || $0.contains("#") })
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
