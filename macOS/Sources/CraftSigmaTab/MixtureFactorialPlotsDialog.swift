import SigmaCore
import SwiftUI

struct MixtureFactorialPlotsDialog: View {
    static let title = "Факторные графики смеси"

    private enum PlotKind: Int, CaseIterable, Identifiable {
        case main, interaction, cube

        var id: Self { self }
        var title: String {
            switch self {
            case .main: "Главные эффекты"
            case .interaction: "Взаимодействия"
            case .cube: "Кубический график"
            }
        }
        var command: String {
            switch self {
            case .main: "MAIN"
            case .interaction: "INTERACT"
            case .cube: "FFCUBE"
            }
        }
    }

    private struct Setup {
        var enabled: Bool
        var factors: [String] = []
        var responses: [String] = []
        var title = ""
        var full = false
    }

    @Bindable var workspace: Workspace
    @Environment(\.dismiss) private var dismiss
    @State private var selected = PlotKind.main
    @State private var setups = [Setup(enabled: true), Setup(enabled: false), Setup(enabled: false)]
    @State private var submitted = false
    @State private var issue: String?

    private var sheet: Worksheet? { workspace.activeSheet }
    private var factors: [Column] {
        guard let sheet, let plan = sheet.mixturePlan else { return [] }
        return plan.process.compactMap { id in sheet.columns.first { $0.id == id } }
    }
    private var responses: [Column] {
        guard let sheet, let plan = sheet.mixturePlan else { return [] }
        let reserved = Set(plan.components + plan.process + [plan.block, plan.runOrder, plan.standardOrder, plan.pointType]
                           + [plan.amount].compactMap { $0 } + (plan.parameterColumns?.ids ?? []))
        return sheet.columns.filter { $0.kind == .numeric && !reserved.contains($0.id) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if factors.isEmpty {
                ContentUnavailableView("Нет процессных переменных", systemImage: "chart.xyaxis.line",
                                       description: Text("Выберите лист с планом смеси и процессными переменными."))
            } else {
                Form {
                    Picker("График", selection: $selected) {
                        ForEach(PlotKind.allCases) { kind in Text(kind.title).tag(kind) }
                    }.pickerStyle(.segmented).accessibilityLabel("График")
                    let index = selected.rawValue
                    Toggle("Включить в расчёт", isOn: $setups[index].enabled)
                        .toggleStyle(.checkbox).accessibilityLabel("Включить в расчёт")
                    Section("Процессные переменные") {
                        columnPicker(factors, values: $setups[index].factors)
                    }
                    Section(selected == .cube ? "Отклики (необязательно)" : "Отклики") {
                        columnPicker(responses, values: $setups[index].responses)
                    }
                    if selected == .interaction && setups[index].factors.count > 2 {
                        Toggle("Полная матрица взаимодействий", isOn: $setups[index].full)
                            .toggleStyle(.checkbox).accessibilityLabel("Полная матрица взаимодействий")
                    }
                    TextField("Заголовок графика", text: $setups[index].title)
                }.formStyle(.grouped)
            }
            if let error = issue ?? (submitted ? workspace.sessionIssue ?? workspace.error : nil) {
                Text(error).foregroundStyle(.red).font(.callout)
            }
            HStack {
                Spacer()
                Button("Отмена") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Построить графики", action: run).keyboardShortcut(.defaultAction)
                    .disabled(factors.isEmpty || !setups.contains(where: \.enabled) || workspace.loading || workspace.sessionTask != nil)
            }
        }
        .padding(18)
        .frame(width: 575, height: 610)
        .onAppear { for i in setups.indices { setups[i].factors = factors.map(\.id) } }
        .onChange(of: workspace.sessionTask == nil) { _, done in
            if done && submitted && workspace.sessionIssue == nil && workspace.error == nil { dismiss() }
        }
    }

    private func columnPicker(_ columns: [Column], values: Binding<[String]>) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 5) {
                ForEach(columns) { column in
                    Toggle(column.name, isOn: Binding(
                        get: { values.wrappedValue.contains(column.id) },
                        set: { enabled in
                            if enabled { values.wrappedValue.append(column.id) }
                            else { values.wrappedValue.removeAll { $0 == column.id } }
                        }
                    )).toggleStyle(.checkbox)
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
        }.frame(maxHeight: 118)
    }

    private func run() {
        guard workspace.commitEditing() else { return }
        var commands: [String] = []
        for kind in PlotKind.allCases {
            let setup = setups[kind.rawValue]
            guard setup.enabled else { continue }
            let minimum = kind == .main ? 1 : 2
            guard setup.factors.count >= minimum else {
                issue = "Для графика «" + kind.title + "» выберите не менее \(minimum) процессных переменных."
                return
            }
            guard kind == .cube || !setup.responses.isEmpty else {
                issue = "Для графика «" + kind.title + "» выберите хотя бы один отклик."
                return
            }
            let title = setup.title.components(separatedBy: .newlines).joined(separator: " ")
                .trimmingCharacters(in: .whitespaces)
            let main = kind.command + " " + setup.factors.joined(separator: " ")
            let targets = kind == .cube ? [setup.responses] : setup.responses.map { [$0] }
            for response in targets {
                var lines = [main]
                if kind == .cube { lines += ["MIXTURE", "INUNIT 1"] }
                if !response.isEmpty { lines.append("RESPONSE " + response.joined(separator: " ")) }
                if kind == .interaction && setup.full { lines.append("FULL") }
                if !title.isEmpty { lines.append("TITLE \"" + title.replacingOccurrences(of: "\"", with: "\"\"") + "\"") }
                commands.append(lines.joined(separator: ";\n") + ".")
            }
        }
        issue = nil
        submitted = true
        workspace.runSession(commands.joined(separator: "\n"), action: Self.title)
    }
}
