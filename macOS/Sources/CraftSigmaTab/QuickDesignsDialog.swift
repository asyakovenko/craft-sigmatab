import SigmaCore
import SwiftUI

struct QuickDesignsDialog: View {
    static let title = "Быстрый план эксперимента"

    private struct Selection: Equatable {
        let count: Int
        let continuous: Int
        let kind: QuickDesigns.Kind
    }

    private struct FactorInput {
        var name: String
        var continuous: Bool
        var low = "-1"
        var high = "1"
        var levels = "1\n2\n3"

        func factor(multilevel: Bool) throws -> QuickDesigns.Factor {
            let values: [Cell]
            if continuous {
                let parser = ReliabilityDistributionIDFields.Form()
                guard let low = try parser.number(low), let high = try parser.number(high) else {
                    throw SigmaError.invalid("Укажите числовые уровни для «\(name)».")
                }
                values = [.number(low), .number(high)]
            } else {
                values = (multilevel ? levels.components(separatedBy: .newlines) : [low, high])
                    .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                    .filter { !$0.isEmpty }.map(Cell.text)
            }
            return .init(name, levels: values, continuous: continuous)
        }
    }

    @Bindable var workspace: Workspace
    @Environment(\.dismiss) private var dismiss
    @State private var count = 3
    @State private var screeningCount = 7
    @State private var continuous = 3
    @State private var kind = QuickDesigns.Kind.twoLevel
    @State private var lastSelection: Selection?
    @State private var editing = false
    @State private var response = ""
    @State private var replicates = 1
    @State private var inputs: [FactorInput] = []
    @State private var issue: String?

    private var choices: [QuickDesigns.Kind] { QuickDesigns.Kind.choices(factors: count, continuous: min(continuous, count)) }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if editing, let selection = lastSelection {
                Text(selection.kind.title).font(.headline)
                    .accessibilityAddTraits(.isHeader)
                Form {
                    TextField("Имя отклика", text: $response)
                        .accessibilityLabel("Имя отклика")
                    Stepper("Повторы: \(replicates)", value: $replicates, in: 1...50)
                    Section("Факторы и уровни") {
                        ForEach(inputs.indices, id: \.self) { index in
                            factorFields(index, kind: selection.kind)
                        }
                    }
                }.formStyle(.grouped)
            } else {
                Text("Подбор плана").font(.headline)
                    .accessibilityAddTraits(.isHeader)
                Form {
                    Picker("Число факторов", selection: $count) {
                        ForEach(2...6, id: \.self) { Text(String($0)).tag($0) }
                        Text("От 7 до 48").tag(7)
                    }.accessibilityLabel("Число факторов")
                    if count == 7 {
                        Picker("Факторы отсеивающего плана", selection: $screeningCount) {
                            ForEach(7...48, id: \.self) { Text(String($0)).tag($0) }
                        }.accessibilityLabel("Факторы отсеивающего плана")
                    } else {
                        Picker("Непрерывные факторы", selection: $continuous) {
                            ForEach(0...count, id: \.self) { Text(String($0)).tag($0) }
                        }.accessibilityLabel("Непрерывные факторы")
                    }
                    if choices.count > 1 {
                        Picker("Что оценить", selection: $kind) {
                            ForEach(choices, id: \.self) { choice in
                                Text(purpose(choice)).tag(choice)
                            }
                        }.accessibilityLabel("Что оценить")
                    } else if let choice = choices.first {
                        LabeledContent("План", value: choice.title)
                    }
                }.formStyle(.grouped)
            }
            if let issue { Text(issue).foregroundStyle(.red) }
            HStack {
                if editing {
                    Button("Назад") { editing = false; issue = nil }
                }
                Spacer()
                Button("Отмена") { dismiss() }.keyboardShortcut(.cancelAction)
                if editing {
                    Button("Создать план", action: create).keyboardShortcut(.defaultAction)
                        .disabled(response.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                  || workspace.activeSheet == nil || workspace.loading || workspace.sessionTask != nil)
                } else {
                    Button("Далее", action: configure).keyboardShortcut(.defaultAction)
                }
            }
        }
        .padding(18)
        .frame(width: 580, height: editing ? 590 : 315)
        .onChange(of: count) { _, newCount in continuous = min(continuous, newCount) }
        .onChange(of: choices) { _, newChoices in
            if let first = newChoices.first, !newChoices.contains(kind) { kind = first }
        }
    }

    private func purpose(_ kind: QuickDesigns.Kind) -> String {
        switch kind {
        case .twoLevel: "Главные эффекты и взаимодействия, два уровня"
        case .generalFactorial: "Главные эффекты и взаимодействия, больше двух уровней"
        case .responseSurface: "Главные эффекты, взаимодействия и кривизна"
        case .screening: "Отбор значимых факторов"
        }
    }

    private func factorFields(_ index: Int, kind: QuickDesigns.Kind) -> some View {
        let letter = DefinitiveScreeningDesign.factorNames[index]
        let factor = $inputs[index]
        return DisclosureGroup("Фактор \(inputs[index].name)") {
            TextField("Имя фактора", text: factor.name).accessibilityLabel("Имя фактора \(letter)")
            if kind == .screening {
                Picker("Тип фактора", selection: factor.continuous) {
                    Text("Непрерывный").tag(true)
                    Text("Категориальный").tag(false)
                }.accessibilityLabel("Тип фактора \(letter)")
            }
            if kind == .generalFactorial {
                TextField("Уровни по одному на строку", text: factor.levels, axis: .vertical).lineLimit(2...7)
                    .accessibilityLabel("Уровни фактора \(letter)")
            } else {
                TextField("Нижний уровень", text: factor.low).accessibilityLabel("Нижний уровень \(letter)")
                TextField("Верхний уровень", text: factor.high).accessibilityLabel("Верхний уровень \(letter)")
            }
        }
    }

    private func configure() {
        guard let first = choices.first else { return }
        let selected = choices.contains(kind) ? kind : first
        let next = Selection(count: selected == .screening ? screeningCount : count,
                             continuous: selected == .screening ? screeningCount : min(continuous, count), kind: selected)
        if lastSelection != next {
            inputs = DefinitiveScreeningDesign.factorNames.prefix(next.count).enumerated().map { index, name in
                FactorInput(name: name, continuous: index < next.continuous)
            }
            lastSelection = next
        }
        editing = true
    }

    private func create() {
        guard let selection = lastSelection, !workspace.loading, workspace.sessionTask == nil, workspace.commitEditing(),
              let sheetID = workspace.activeSheet?.id, let workbook = workspace.project?.workbook else { return }
        do {
            let factors = try inputs.map { try $0.factor(multilevel: selection.kind == .generalFactorial) }
            let design = try QuickDesigns.create(selection.kind, factors: factors, response: response,
                                                 replicates: replicates, in: workbook, sourceID: sheetID)
            workspace.changeWorkbook(Self.title) { book in
                book = design.workbook
                return design.report.worksheetID
            }
            workspace.addResult(design.report)
            dismiss()
        } catch { issue = error.localizedDescription }
    }
}
