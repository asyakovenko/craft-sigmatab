import SigmaCore
import SwiftUI

struct EstimationSampleSizeDialog: View {
    @Bindable var workspace: Workspace
    @Environment(\.dismiss) private var dismiss
    @State private var parameter = EstimationParameter.mean
    @State private var planning = ""
    @State private var sampleSizes = false
    @State private var inputs = ""
    @State private var options = Options()
    @State private var draft = Options()
    @State private var editingOptions = false
    @State private var submitted = false
    @State private var issue: String?

    private struct Options {
        var confidence = "95"
        var side = 0
        var known = false
        var length = "1"
    }

    var body: some View {
        Form {
            Picker("Параметр", selection: $parameter) {
                ForEach(EstimationParameter.allCases, id: \.self) { Text($0.label).tag($0) }
            }
            TextField("Плановое значение · " + parameter.planningLabel, text: $planning)
            Picker("Рассчитать", selection: $sampleSizes) {
                Text("Объём выборки").tag(false)
                Text("Погрешность").tag(true)
            }.pickerStyle(.radioGroup)
            TextField(sampleSizes ? "Объёмы выборки" : "Допустимые погрешности", text: $inputs)
            Button("Параметры…") { draft = options; editingOptions = true }
            if let message = issue ?? (submitted ? workspace.sessionIssue ?? workspace.error : nil) {
                Text(message).foregroundStyle(.red)
            }
            HStack {
                Link("Справка", destination: URL(string: "https://support.minitab.com/en-us/minitab/help-and-how-to/statistics/power-and-sample-size/how-to/sample-size/sample-size-for-estimation/before-you-start/overview/")!)
                Spacer()
                Button("Отмена") { dismiss() }
                Button("Выполнить", action: calculate).keyboardShortcut(.defaultAction)
                    .disabled(workspace.loading || workspace.sessionTask != nil || workspace.activeSheet == nil)
            }
        }.padding(18).frame(width: 490)
            .sheet(isPresented: $editingOptions) {
                Form {
                    TextField("Доверительная вероятность (%)", text: $draft.confidence)
                    Picker("Доверительный интервал", selection: $draft.side) {
                        Text("Двусторонний").tag(0)
                        Text("Нижняя граница").tag(-1)
                        Text("Верхняя граница").tag(1)
                    }
                    if parameter == .mean { Toggle("Стандартное отклонение совокупности известно", isOn: $draft.known) }
                    if parameter == .rate { TextField("Период наблюдения", text: $draft.length) }
                    HStack {
                        Spacer()
                        Button("Отмена") { editingOptions = false }.keyboardShortcut(.cancelAction)
                        Button("OK") { options = draft; editingOptions = false }.keyboardShortcut(.defaultAction)
                    }
                }.padding(18).frame(width: 420)
            }
            .onChange(of: workspace.sessionTask == nil) { _, finished in
                if submitted && finished && workspace.sessionIssue == nil && workspace.error == nil { dismiss() }
            }
    }

    private func calculate() {
        func number(_ input: String) throws -> Double {
            let token = input.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")
            guard let value = Double(token), value.isFinite else { throw SigmaError.invalid("Введите числовое значение.") }
            return value
        }
        do {
            let value = try number(planning)
            var lines = ["SSCI", parameter.rawValue]
            if parameter == .mean { lines.append("SIGMA \(value) " + (options.known ? "1" : "0")) }
            else { lines[1] += " \(value)" }
            if parameter == .rate { lines.append("LENGTH \(try number(options.length))") }
            lines.append("CONFIDENCE \(try number(options.confidence))")
            lines.append("ITYPE \(options.side)")
            let list = try ToleranceSampleSize.expandList(inputs.split(whereSeparator: \.isWhitespace).map(String.init), number: number)
            if sampleSizes && !list.allSatisfy({ Int(exactly: $0) != nil && $0 >= 2 }) {
                throw SigmaError.invalid("Введите целые объёмы выборки от 2.")
            }
            lines.append((sampleSizes ? "SAMPLE " : "MERROR ") + list.map { String($0) }.joined(separator: " "))
            issue = nil
            submitted = true
            workspace.runSession(lines.joined(separator: ";\n") + ".", action: "Объём выборки для оценивания")
        } catch { issue = error.localizedDescription }
    }
}
