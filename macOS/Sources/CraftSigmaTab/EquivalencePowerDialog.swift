import SigmaCore
import SwiftUI

struct EquivalencePowerDialog: View {
    let design: EquivalencePowerDesign
    @Bindable var workspace: Workspace
    @Environment(\.dismiss) private var dismiss
    @State private var ratio = false
    @State private var hypothesis = 0
    @State private var lower = ""
    @State private var upper = ""
    @State private var sizes = ""
    @State private var effects = ""
    @State private var targets = ""
    @State private var scale = ""
    @State private var alpha = "0,05"
    @State private var extraSizes = ""
    @State private var graph = true
    @State private var detail: Detail?
    @State private var draftText = ""
    @State private var draftGraph = true
    @State private var issue: String?
    @State private var submitted = false

    private enum Detail: String, Identifiable {
        case options = "Параметры", graph = "График"
        var id: Self { self }
    }

    private var helpURL: URL {
        let topic: String
        switch design {
        case .one: topic = "1-sample-equivalence-test"
        case .two: topic = "2-sample-equivalence-test"
        case .paired: topic = "equivalence-test-with-paired-data"
        case .crossover: topic = "2x2-crossover-design-equivalence-test"
        }
        return URL(string: "https://support.minitab.com/en-us/minitab/help-and-how-to/statistics/power-and-sample-size/how-to/equivalence-tests/power-and-sample-size-for-" + topic + "/before-you-start/overview/")!
    }

    var body: some View {
        Form {
            if design != .one {
                Picker("Проверяемый параметр", selection: $ratio) {
                    Text("Разность средних").tag(false)
                    Text("Отношение средних (логарифмическое преобразование)").tag(true)
                }.onChange(of: ratio) { _, _ in hypothesis = 0 }
            }
            Picker("Альтернативная гипотеза", selection: $hypothesis) {
                Text("Между нижней и верхней границами").tag(0)
                if !ratio {
                    Text("Среднее выше эталона").tag(1)
                    Text("Среднее ниже эталона").tag(2)
                }
                Text("Выше нижней границы").tag(3)
                Text("Ниже верхней границы").tag(4)
            }
            if hypothesis == 0 || hypothesis == 3 { TextField("Нижняя граница", text: $lower) }
            if hypothesis == 0 || hypothesis == 4 { TextField("Верхняя граница", text: $upper) }
            Text("Заполните два поля из трёх.").font(.caption)
            TextField(design.sizeLabel, text: $sizes)
            TextField(ratio ? "Отношения" : "Разности", text: $effects)
            TextField("Целевая мощность", text: $targets)
            TextField(design.scaleLabel(ratio: ratio), text: $scale)
            HStack {
                Button("Параметры…") { draftText = alpha; detail = .options }
                Button("График…") { draftGraph = graph; draftText = extraSizes; detail = .graph }
            }
            if let message = issue ?? (submitted ? workspace.sessionIssue ?? workspace.error : nil) {
                Text(message).foregroundStyle(.red)
            }
            HStack {
                Link("Справка", destination: helpURL)
                Spacer()
                Button("Отмена") { dismiss() }
                Button("Выполнить", action: calculate).keyboardShortcut(.defaultAction)
                    .disabled(workspace.activeSheet == nil || workspace.loading || workspace.sessionTask != nil)
            }
        }.padding(18).frame(width: 495)
            .sheet(item: $detail) { item in
                Form {
                    if item == .options { TextField("Уровень значимости", text: $draftText) }
                    else {
                        Toggle("Показывать кривые мощности", isOn: $draftGraph)
                        TextField("Объёмы для дополнительных кривых", text: $draftText).disabled(!draftGraph)
                    }
                    HStack {
                        Spacer()
                        Button("Отмена") { detail = nil }.keyboardShortcut(.cancelAction)
                        Button("OK") {
                            if item == .options { alpha = draftText }
                            else { graph = draftGraph; extraSizes = draftText }
                            detail = nil
                        }.keyboardShortcut(.defaultAction)
                    }
                }.padding(18).frame(width: 390)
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
            var lines = ["POWER", design.command, "SIGMA \(try number(scale))", "ALPHA \(try number(alpha))"]
            if design == .crossover { lines.append("CROSSOVER") }
            if ratio { lines.append("RATIO") }
            if hypothesis == 0 || hypothesis == 3 { lines.append("LLIMIT \(try number(lower))") }
            if hypothesis == 0 || hypothesis == 4 { lines.append("ULIMIT \(try number(upper))") }
            if hypothesis == 1 { lines.append("LLIMIT 0") }
            if hypothesis == 2 { lines.append("ULIMIT 0") }
            for (key, input) in [("SAMPLE",sizes),("DIFFERENCE",effects),("POWER",targets),("NSIZE",graph ? extraSizes : "")] {
                let tokens = input.split(whereSeparator: \.isWhitespace).map(String.init)
                if !tokens.isEmpty {
                    let values = try ToleranceSampleSize.expandList(tokens, number: number)
                    lines.append(key + " " + values.map { String($0) }.joined(separator: " "))
                }
            }
            if graph { lines.append("GPCURVE") }
            issue = nil
            submitted = true
            workspace.runSession(lines.joined(separator: ";\n") + ".", action: "Мощность теста эквивалентности · " + design.label)
        } catch { issue = error.localizedDescription }
    }
}
