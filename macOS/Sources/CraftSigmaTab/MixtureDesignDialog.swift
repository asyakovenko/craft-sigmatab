import SigmaCore
import SwiftUI

struct MixtureDesignDialog: View {
    var workspace: Workspace
    @Environment(\.dismiss) private var dismiss
    @State private var kind = MixtureDesign.Kind.centroid
    @State private var degree = 1
    @State private var names = "A\nB\nC"
    @State private var totals = "1"
    @State private var lower = ""
    @State private var upper = ""
    @State private var constraints = ""
    @State private var process = ""
    @State private var processLevels = ""
    @State private var unit = MixtureDesign.Unit.amount
    @State private var center = true
    @State private var axial = true
    @State private var random = true
    @State private var replicates = 1

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Form {
                Picker("Тип плана", selection: $kind) {
                    ForEach(MixtureDesign.Kind.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                if kind != .centroid {
                    Stepper("Степень: \(degree)", value: $degree, in: 1...10)
                }
                TextField("Компоненты, по одному на строку", text: $names, axis: .vertical).lineLimit(3...5)
                TextField("Суммы смеси через пробел", text: $totals)
                TextField("Нижние границы через пробел", text: $lower)
                TextField("Верхние границы через пробел", text: $upper)
                Picker("Единицы компонентов", selection: $unit) {
                    Text("Количество").tag(MixtureDesign.Unit.amount)
                    Text("Доли").tag(MixtureDesign.Unit.proportion)
                    Text("Псевдокомпоненты").tag(MixtureDesign.Unit.pseudo)
                }
                if kind == .extremeVertices {
                    TextField("Линейные ограничения", text: $constraints, axis: .vertical).lineLimit(2...4)
                    Text("По одному ограничению на строку. Укажите нижнюю границу, коэффициенты компонентов и верхнюю границу. Пропущенная граница обозначается *.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                TextField("Процессные переменные, по одной на строку", text: $process, axis: .vertical).lineLimit(1...4)
                if !entries(process).isEmpty {
                    TextField("Два уровня на переменную через пробел", text: $processLevels)
                }
                if kind != .centroid { Toggle("Добавить центр", isOn: $center) }
                Toggle("Добавить осевые точки", isOn: $axial)
                Toggle("Случайный порядок опытов", isOn: $random)
                Stepper("Повторы: \(replicates)", value: $replicates, in: 1...50)
            }.formStyle(.grouped)
            HStack {
                Spacer()
                Button("Отмена") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Создать план", action: create).keyboardShortcut(.defaultAction)
                    .disabled(entries(names).count < 2 || workspace.loading || workspace.sessionTask != nil
                              || workspace.activeSheet == nil)
            }
        }
        .padding(18)
        .frame(width: 610, height: 635)
        .onChange(of: kind) { _, selected in
            degree = 1
            center = selected == .lattice
            axial = selected != .extremeVertices
        }
    }

    private func entries(_ text: String) -> [String] {
        text.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    private func quoted(_ text: String) -> String {
        "\"" + text.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }

    private func create() {
        let components = entries(names), processes = entries(process)
        let command: String
        switch kind {
        case .centroid: command = "SCDESIGN"
        case .lattice: command = "SLDESIGN"
        case .extremeVertices: command = "EVDESIGN"
        }
        var clauses = ["\(command) \(components.count)"]
        if kind != .centroid { clauses.append("DEGREE \(degree)") }
        if kind != .centroid && center { clauses.append("CENTER") }
        if axial { clauses.append("AXIAL") }
        if random { clauses.append("RANDOMIZE") }
        if unit != .amount { clauses.append(unit == .pseudo ? "PSEUDO" : "PROPORTIONS") }
        if replicates > 1 { clauses.append("ALLREP \(replicates)") }
        for (key, value) in [("TOTAL", totals), ("LOWER", lower), ("UPPER", upper)] {
            if let line = entries(value).first { clauses.append(key + " " + line) }
        }
        if kind == .extremeVertices { clauses += entries(constraints).map { "LINEAR " + $0 } }
        if !processes.isEmpty {
            clauses.append("PROC \(processes.count)")
            if let line = entries(processLevels).first { clauses.append("LEVELS " + line) }
        }
        clauses += ["DESIGN", "NAMES " + components.map(quoted).joined(separator: " ")]
        if !processes.isEmpty { clauses.append("PNAMES " + processes.map(quoted).joined(separator: " ")) }
        clauses.append("BRIEF 3")
        workspace.runSession(clauses.joined(separator: ";\n") + ".", action: MixtureDesign.title)
        dismiss()
    }
}
