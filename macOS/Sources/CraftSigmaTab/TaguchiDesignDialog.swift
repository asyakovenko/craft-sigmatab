import SigmaCore
import SwiftUI

struct TaguchiDesignDialog: View {
    private struct FactorInput {
        var name: String
        var levels = "1 2"
        var column = ""

        init(_ index: Int) {
            name = TaguchiDesign.factorLabel(index)
        }
    }

    var workspace: Workspace
    @Environment(\.dismiss) private var dismiss
    @State private var count = 4
    @State private var inputs = (0..<4).map(FactorInput.init)
    @State private var selection = 0
    @State private var interactions = ""
    @State private var dynamic = false
    @State private var signalName = "Signal"
    @State private var signalLevels = "1 3 5"
    @State private var save = true
    @State private var issue: String?

    private var profiles: [TaguchiDesign.Profile] {
        let levels = inputs.compactMap { try? TaguchiDesign.Factor.parseLevels($0.levels).count }
        return levels.count == inputs.count ? TaguchiDesign.profiles(for: levels) : []
    }

    var body: some View {
        VStack(spacing: 12) {
            Form {
                Stepper("Управляемые факторы: \(count)", value: $count, in: 2...31)
                if !profiles.isEmpty {
                    Picker("Массив", selection: $selection) {
                        ForEach(profiles.indices, id: \.self) { index in
                            Text(profiles[index].label).tag(index)
                        }
                    }
                } else {
                    Text("Для этого сочетания уровней нет массива в каталоге.")
                }
                Section("Факторы") {
                    ForEach(inputs.indices, id: \.self) { index in
                        DisclosureGroup("Фактор " + inputs[index].name) {
                            TextField("Имя", text: $inputs[index].name)
                            TextField("Уровни через пробел", text: $inputs[index].levels)
                            TextField("Столбец массива", text: $inputs[index].column)
                        }
                    }
                }
                TextField("Взаимодействия, например A B, A C", text: $interactions)
                Toggle("Динамический план", isOn: $dynamic)
                if dynamic {
                    TextField("Имя сигнального фактора", text: $signalName)
                    TextField("Числовые уровни сигнала", text: $signalLevels)
                }
                Toggle("Сохранить план на листе", isOn: $save)
            }
            .formStyle(.grouped)
            if let issue { Text(issue).foregroundStyle(.red) }
            HStack {
                Spacer()
                Button("Отмена") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Создать план", action: create).keyboardShortcut(.defaultAction)
                    .disabled(!profiles.indices.contains(selection) || workspace.loading || workspace.sessionTask != nil
                              || workspace.activeSheet == nil)
            }
        }
        .padding(18)
        .frame(width: 590, height: 610)
        .onChange(of: count) { _, newCount in
            if newCount < inputs.count {
                inputs.removeLast(inputs.count - newCount)
            } else {
                inputs += (inputs.count..<newCount).map(FactorInput.init)
            }
        }
        .onChange(of: profiles) { _, _ in selection = 0 }
    }

    private func create() {
        guard profiles.indices.contains(selection), workspace.commitEditing(),
              let source = workspace.activeSheet, let workbook = workspace.project?.workbook else { return }
        do {
            let factors = try inputs.map { TaguchiDesign.Factor($0.name, levels: try TaguchiDesign.Factor.parseLevels($0.levels)) }
            var options = TaguchiDesign.Options(profile: profiles[selection], factors: factors)
            if inputs.contains(where: { !$0.column.isEmpty }) {
                let positions = inputs.compactMap { Int($0.column.trimmingCharacters(in: .whitespaces)) }
                guard positions.count == inputs.count else {
                    throw SigmaError.invalid("Укажите номер столбца массива для каждого фактора.")
                }
                options.columns = positions
            }
            let pairs = interactions.split { $0.isWhitespace || $0 == "," }
            let letters = inputs.indices.map(TaguchiDesign.factorLabel)
            let indexes = pairs.compactMap { letters.firstIndex(of: $0.uppercased()) }
            guard pairs.count == indexes.count, indexes.count.isMultiple(of: 2) else {
                throw SigmaError.invalid("Укажите взаимодействия парами обозначений факторов.")
            }
            options.interactions = stride(from: 0, to: indexes.count, by: 2).map {
                .init(indexes[$0], indexes[$0 + 1])
            }
            if dynamic {
                let levels = try TaguchiDesign.Factor.parseLevels(signalLevels)
                options.signalLevels = levels.compactMap(\.number)
                guard options.signalLevels.count >= 2, options.signalLevels.count == levels.count else {
                    throw SigmaError.invalid("Укажите как минимум два числовых уровня сигнального фактора.")
                }
                options.signalName = signalName
            }
            let plan = try TaguchiDesign.make(options)
            if save {
                var updated = workbook
                let id = try plan.store(in: &updated, worksheetID: source.id)
                guard let sheet = updated.sheets.first(where: { $0.id == id }) else { return }
                workspace.changeWorkbook(TaguchiDesign.title) { book in
                    book = updated
                    return id
                }
                workspace.addResult(plan.report(in: sheet))
            } else {
                workspace.addResult(plan.report(in: source))
            }
            dismiss()
        } catch { issue = error.localizedDescription }
    }
}
