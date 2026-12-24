import SigmaCore
import SwiftUI

struct AssistantDOEPlanWindow: View {
    let workspace: Workspace
    @Environment(\.dismiss) private var dismiss

    struct Factor {
        var name: String
        var categorical = false
        var low = "-1"
        var high = "1"
    }

    @State private var kind = AssistantDOEPlan.Kind.screening
    @State private var count = 6
    @State private var factors = (1...15).map { Factor(name: "Фактор \($0)") }
    @State private var response = "Отклик"
    @State private var folded = false
    @State private var replicates = 2
    @State private var goal = AssistantDOEPlan.Goal.none
    @State private var target = ""
    @State private var submitted = false
    @State private var error: String?

    private var categorical: Int { factors.prefix(count).count(where: \.categorical) }
    private var choices: [Int] { AssistantDOEPlan.replicates(factors: count, categorical: categorical) }
    private var busy: Bool { workspace.loading || workspace.sessionTask != nil }
    private var size: (base: Int, blocks: Int, centers: Int, total: Int) {
        AssistantDOEPlan.size(kind: kind, factors: count, categorical: categorical,
                              replicates: replicates, folded: folded && count <= 9)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Picker("Тип плана", selection: $kind) {
                ForEach(AssistantDOEPlan.Kind.allCases) { Text($0.title).tag($0) }
            }
            .disabled(busy)
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    TextField("Название отклика", text: $response)
                    Stepper("Факторов: \(count)", value: $count, in: kind.factors)
                    Grid(alignment: .leading, horizontalSpacing: 9) {
                        GridRow {
                            Text("Фактор")
                            Text("Тип")
                            Text("Нижний уровень")
                            Text("Верхний уровень")
                        }
                        ForEach(0..<count, id: \.self) { index in
                            GridRow {
                                TextField("Фактор \(index + 1)", text: $factors[index].name)
                                Picker("Тип фактора \(index + 1)", selection: $factors[index].categorical) {
                                    Text("Числовой").tag(false)
                                    Text("Категориальный").tag(true)
                                }
                                .labelsHidden()
                                TextField("Нижний уровень \(index + 1)", text: $factors[index].low)
                                TextField("Верхний уровень \(index + 1)", text: $factors[index].high)
                            }
                        }
                    }
                    if kind == .screening && count <= 9 {
                        Toggle("Добавить свёртку с противоположными уровнями", isOn: $folded)
                    }
                    if kind == .modeling {
                        Picker("Число повторов", selection: $replicates) {
                            ForEach(choices, id: \.self) { value in Text(String(value)).tag(value) }
                        }
                        Picker("Цель отклика", selection: $goal) {
                            ForEach(AssistantDOEPlan.Goal.allCases) { Text($0.title).tag($0) }
                        }
                        if goal == .target { TextField("Целевое значение", text: $target) }
                    }
                }
                .disabled(busy)
            }
            Text("Опытов: \(size.total) · Центральных: \(size.centers) · Блоков: \(size.blocks)")
                .font(.callout.monospacedDigit())
            if let issue = error ?? (submitted ? workspace.sessionIssue : nil) {
                Text(issue).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                if busy { ProgressView().controlSize(.small) }
                Spacer()
                Button("Отмена") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Создать план", action: create).keyboardShortcut(.defaultAction)
                    .disabled(busy || workspace.activeSheet == nil)
            }
        }
        .padding(20)
        .frame(width: 665, height: 455)
        .onChange(of: kind) {
            count = kind.factors.lowerBound
            folded = false
            replicates = choices[0]
            error = nil
        }
        .onChange(of: choices) {
            if !choices.contains(replicates) { replicates = choices[0] }
        }
        .onChange(of: workspace.sessionTask == nil) { _, finished in
            if submitted, finished, workspace.sessionIssue == nil { dismiss() }
        }
    }

    static func command(kind: AssistantDOEPlan.Kind, count: Int, factors: [Factor], response: String,
                        folded: Bool, replicates: Int, goal: AssistantDOEPlan.Goal, target: String) throws -> String {
        guard kind.factors.contains(count) else {
            throw SigmaError.invalid("Укажите допустимое число факторов.")
        }
        let active = Array(factors.prefix(count))
        guard active.count == count else {
            throw SigmaError.invalid("Укажите допустимое число факторов.")
        }
        let names = try active.map { try quoted($0.name, label: "Фактор") }
        let levels = try active.flatMap { factor -> [String] in
            if factor.categorical {
                let low = try quoted(factor.low, label: factor.name)
                let high = try quoted(factor.high, label: factor.name)
                guard low != high else {
                    throw SigmaError.invalid("Укажите два различных уровня одного типа для «\(factor.name)».")
                }
                return [low, high]
            }
            let low = try number(factor.low, label: factor.name)
            let high = try number(factor.high, label: factor.name)
            guard low < high else {
                throw SigmaError.invalid("Нижний уровень фактора «\(factor.name)» должен быть меньше верхнего.")
            }
            return [String(low), String(high)]
        }
        var clauses = [kind.rawValue + " " + String(count), "FNames " + names.joined(separator: " "),
                       "Levels " + levels.joined(separator: " "), "RName " + (try quoted(response, label: "Отклик"))]
        if kind == .screening && count <= 9 && folded { clauses.append("Fold") }
        if kind == .modeling {
            clauses.append("Reps " + String(replicates))
            if goal != .none { clauses.append("Goal " + String(goal.rawValue)) }
            if goal == .target { clauses.append("Target " + String(try number(target, label: "Целевое значение"))) }
        }
        return clauses.joined(separator: ";\n  ") + "."
    }

    private static func quoted(_ source: String, label: String) throws -> String {
        let text = source.components(separatedBy: .newlines).joined(separator: " ").trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { throw SigmaError.invalid("Заполните поле «\(label)».") }
        return "'" + text.replacingOccurrences(of: "'", with: "''") + "'"
    }

    private static func number(_ source: String, label: String) throws -> Double {
        let text = source.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: ",", with: ".")
        guard let value = Double(text), value.isFinite else { throw SigmaError.invalid("Введите число в поле «\(label)».") }
        return value
    }

    private func create() {
        error = nil
        do {
            let command = try Self.command(kind: kind, count: count, factors: factors, response: response,
                                           folded: folded, replicates: replicates, goal: goal, target: target)
            if workspace.paneMode == .dataOnly { workspace.paneMode = .dataAndOutput }
            submitted = true
            workspace.runSession(command, action: AssistantDOEPlan.title)
        } catch {
            self.error = error.localizedDescription
        }
    }
}
