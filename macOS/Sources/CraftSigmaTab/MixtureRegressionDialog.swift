import SigmaCore
import SwiftUI

struct MixtureRegressionDialog: View {
    @Bindable var workspace: Workspace
    @Environment(\.dismiss) private var dismiss
    @State private var responses = Set<String>()
    @State private var modelOrder = MixtureRegression.Order.quadratic
    @State private var useProcess = false
    @State private var useAmount = false
    @State private var useBlocks = false
    @State private var pseudo = false
    @State private var useCustomTerms = false
    @State private var customTerms = ""
    @State private var diagnostics = false
    @State private var issue: String?
    @State private var submitted = false

    private var sheet: Worksheet? { workspace.activeSheet }
    private var layout: MixtureDesign.Layout? { sheet?.mixturePlan }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let sheet, let layout {
                let reserved = Set(layout.components + layout.process + [layout.amount].compactMap { $0 }
                                   + [layout.standardOrder, layout.runOrder, layout.pointType, layout.block]
                                   + (layout.parameterColumns?.ids ?? []))
                let eligible = sheet.columns.filter { $0.kind == .numeric && !reserved.contains($0.id) }
                Form {
                    Section("Компоненты") {
                        Text(layout.components.compactMap { id in sheet.columns.first { $0.id == id }?.name }
                            .joined(separator: ", "))
                    }
                    Section("Отклики") {
                        ScrollView {
                            VStack(alignment: .leading) {
                                ForEach(eligible) { column in
                                    Toggle(column.name, isOn: Binding(get: { responses.contains(column.id) }, set: { enabled in
                                        if enabled { responses.insert(column.id) }
                                        else { responses.remove(column.id) }
                                    }))
                                }
                            }.frame(maxWidth: .infinity, alignment: .leading)
                        }.frame(maxHeight: 125)
                    }
                    if !layout.process.isEmpty {
                        Toggle("Учесть процессные переменные", isOn: $useProcess).disabled(useAmount)
                            .accessibilityLabel("Учесть процессные переменные")
                    }
                    if layout.amount != nil {
                        Toggle("Учесть количество смеси", isOn: $useAmount).disabled(useProcess)
                    }
                    if let blocks = sheet.columns.first(where: { $0.id == layout.block }),
                       Set(blocks.values.filter { $0 != .missing }).count > 1 {
                        Toggle("Учесть блоки", isOn: $useBlocks)
                    }
                    Picker("Единицы анализа", selection: $pseudo) {
                        Text("Доли").tag(false)
                        Text("Псевдокомпоненты").tag(true)
                    }
                    Toggle("Указать члены модели вручную", isOn: $useCustomTerms)
                        .accessibilityLabel("Указать члены модели вручную")
                    if useCustomTerms {
                        TextField("Взаимодействия через пробел", text: $customTerms)
                            .accessibilityLabel("Взаимодействия через пробел")
                            .accessibilityHint("Укажите идентификаторы столбцов, например C5*C6.")
                    } else {
                        Picker("Модель", selection: $modelOrder) {
                            ForEach(MixtureRegression.Order.allCases, id: \.self) { order in
                                Text(order.title).tag(order)
                            }
                        }
                    }
                    Toggle("Четыре графика остатков", isOn: $diagnostics)
                        .accessibilityLabel("Четыре графика остатков")
                }.formStyle(.grouped)
            } else {
                Text("Откройте или создайте лист с планом смеси.").padding()
            }
            if let message = issue ?? (submitted ? workspace.sessionIssue ?? workspace.error : nil) {
                Text(message).foregroundStyle(.red)
            }
            HStack {
                Spacer()
                Button("Отмена") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Выполнить", action: run).keyboardShortcut(.defaultAction)
                    .disabled(layout == nil || responses.isEmpty || workspace.loading || workspace.sessionTask != nil)
            }
        }
        .padding(18)
        .frame(width: 570, height: 540)
        .onChange(of: workspace.sessionTask == nil) { _, finished in
            if submitted && finished && workspace.sessionIssue == nil && workspace.error == nil { dismiss() }
        }
    }

    private func run() {
        guard workspace.commitEditing(), let sheet, let layout else { return }
        let selected = sheet.columns.map(\.id).filter(responses.contains)
        let process = useProcess ? layout.process : []
        let amount = useAmount ? layout.amount : nil
        let legal = Set(layout.components + process + [amount].compactMap { $0 })
        let extra = customTerms.uppercased().split(whereSeparator: \.isWhitespace)
        if useCustomTerms {
            guard !extra.isEmpty, extra.allSatisfy({ term in
                let ids = term.split(separator: "*", omittingEmptySubsequences: false).map(String.init)
                return (2...4).contains(ids.count) && ids.allSatisfy(legal.contains)
            }) else {
                issue = "Укажите произведения столбцов компонентов и выбранных переменных, например C5*C6."
                return
            }
        }
        let terms = layout.components + (useCustomTerms ? extra.map(String.init) : [])
        let unit = switch layout.unit {
        case .pseudo: 0
        case .proportion: 1
        case .amount: 2
        }
        var lines = ["MIXREG " + selected.joined(separator: " ") + " = " + terms.joined(separator: " "), "INUNIT \(unit)", "DESIGN"]
        if !process.isEmpty { lines.append("PROC " + process.joined(separator: " ")) }
        if let amount { lines.append("AMOUNT " + amount) }
        if useBlocks { lines.append("BLOCKS " + layout.block) }
        if !useCustomTerms { lines.append(modelOrder.rawValue) }
        if pseudo { lines.append("PSEUDO") }
        if diagnostics { lines.append("GFOURPACK") }
        issue = nil
        submitted = true
        workspace.runSession(lines.joined(separator: ";\n") + ".", action: MixtureRegression.title)
    }
}
