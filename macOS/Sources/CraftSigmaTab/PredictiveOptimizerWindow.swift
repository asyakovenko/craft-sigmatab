import SigmaCore
import SwiftUI

struct PredictiveOptimizerWindow: View {
    @Bindable var workspace: Workspace
    @Environment(\.dismiss) private var dismiss
    @State private var choices: [PredictiveModelDiagram.Choice] = []
    @State private var selected: [String: String] = [:]
    @State private var excluded: Set<String> = []
    @State private var issue: String?

    private struct Context: Equatable {
        let projectID: UUID
        let sheetID: Int?
        let revision: UUID?
        let models: [UUID]
    }

    var body: some View {
        let sheet = workspace.activeSheet
        let context = Context(projectID: workspace.projectID, sheetID: sheet?.id, revision: sheet?.dataRevision,
                              models: workspace.project?.runs.filter { $0.worksheetID == sheet?.id }.map(\.id) ?? [])
        let groups = Dictionary(grouping: choices, by: \.responseID)
        let responses = sheet?.columns.map(\.id).filter { groups[$0] != nil } ?? []
        VStack(alignment: .leading, spacing: 16) {
            if let sheet { Text(sheet.name).foregroundStyle(.secondary) }
            if choices.isEmpty {
                ContentUnavailableView("Нет подходящих моделей", systemImage: "chart.xyaxis.line",
                                       description: Text("Сохраните прогнозную модель на активном листе."))
            } else {
                ScrollView {
                    Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 10) {
                        GridRow {
                            Text("Отклик").font(.caption.weight(.semibold))
                            Text("Сохранённая модель").font(.caption.weight(.semibold))
                        }
                        ForEach(responses, id: \.self) { id in
                            if let available = groups[id], let first = available.first {
                                GridRow {
                                    Toggle(first.response, isOn: Binding(get: { !excluded.contains(id) }, set: {
                                        if $0 { excluded.remove(id) } else { excluded.insert(id) }
                                    }))
                                    Picker(first.response + " · модель", selection: Binding(get: { selected[id] ?? first.id }, set: { selected[id] = $0 })) {
                                        ForEach(available) { model in Text(model.modelTitle + " · " + model.id).tag(model.id) }
                                    }
                                    .labelsHidden()
                                    .disabled(excluded.contains(id))
                                }
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: 340)
            }
            if let issue { Text(issue).foregroundStyle(.red) }
            HStack {
                Spacer()
                Button("Отмена") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Построить диаграмму") { makeDiagram(responses, groups: groups, context: context) }
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.borderedProminent)
                    .disabled(responses.allSatisfy(excluded.contains) || workspace.loading || workspace.sessionTask != nil)
            }
        }
        .padding(20)
        .frame(minWidth: 610, minHeight: 240)
        .task(id: context) {
            issue = nil
            selected = [:]
            excluded = []
            if let project = workspace.project, let sheetID = context.sheetID {
                choices = PredictiveModelDiagram.choices(in: project, sheetID: sheetID)
            } else { choices = [] }
        }
    }

    private func makeDiagram(_ responses: [String], groups: [String: [PredictiveModelDiagram.Choice]], context: Context) {
        guard workspace.commitEditing(), let project = workspace.project, let sheet = workspace.activeSheet,
              workspace.projectID == context.projectID, sheet.id == context.sheetID, sheet.dataRevision == context.revision,
              !workspace.loading, workspace.sessionTask == nil else {
            issue = "Исходный лист изменился. Повторите выбор моделей."
            return
        }
        let ids = responses.filter { !excluded.contains($0) }.compactMap { selected[$0] ?? groups[$0]?.first?.id }
        let current = Set(PredictiveModelDiagram.choices(in: project, sheetID: sheet.id).map(\.id))
        guard !ids.isEmpty, Set(ids).isSubset(of: current) else {
            issue = "Сохранённые модели изменились. Повторите выбор моделей."
            return
        }
        let arguments = ids.map { "\"\($0)\"" }.joined(separator: " ")
        workspace.runSession("MDIAGRAM \(arguments).", action: PredictiveModelDiagram.title)
        dismiss()
    }
}

struct PredictiveOptimizerAction: View {
    var title = "Оптимизировать отклики…"
    let prepare: () throws -> PredictiveResponseOptimizer.Form
    let run: (String) throws -> Void
    @State private var form: PredictiveResponseOptimizer.Form?
    @State private var issue: String?

    var body: some View {
        Button(title) {
            do {
                form = try prepare()
                issue = nil
            } catch { issue = error.localizedDescription }
        }
        .sheet(item: $form) { form in
            PredictiveOptimizerOptions(form: form, run: run)
        }
        if let issue { Text(issue).foregroundStyle(.red) }
    }
}

private struct PredictiveOptimizerOptions: View {
    private enum SearchLimitMode: String, CaseIterable {
        case standard = "По умолчанию"
        case iterations = "По числу итераций"
        case minutes = "По времени"
    }

    @State var form: PredictiveResponseOptimizer.Form
    let run: (String) throws -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var issue: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(PredictiveResponseOptimizer.title).font(.headline)
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    DisclosureGroup("Параметры поиска") {
                        searchOptions.padding(.top, 8)
                    }
                    ForEach($form.objectives.indices, id: \.self) { index in
                        objective($form.objectives[index])
                    }
                    DisclosureGroup("Ограничения предикторов") {
                        VStack(alignment: .leading, spacing: 9) {
                            ForEach(form.factors) { factor in holdEditor(factor) }
                        }
                        .padding(.top, 8)
                    }
                    Stepper("Решений в отчёте: \(form.solutionCount)", value: $form.solutionCount, in: 1...100)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 1)
            }
            if let issue { Text(issue).foregroundStyle(.red) }
            HStack {
                Spacer()
                Button("Отмена") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Найти решение") {
                    do {
                        try run(form.command())
                        dismiss()
                    } catch { issue = error.localizedDescription }
                }
                .keyboardShortcut(.defaultAction)
                .buttonStyle(.borderedProminent)
            }
        }
        .padding(20)
        .frame(width: 690, height: 570)
    }

    private var searchOptions: some View {
        let eligible = form.factors.filter { $0.allowsMissing && form.holds[$0.id] == nil }
        return VStack(alignment: .leading, spacing: 12) {
            if !eligible.isEmpty || form.missingStrategy != nil {
                Picker("Поиск с пропусками", selection: $form.missingStrategy) {
                    Text("Не рассматривать").tag(nil as ResponseOptimizer.MissingStrategy?)
                    Text("Динамическая стратегия").tag(ResponseOptimizer.MissingStrategy.dynamic as ResponseOptimizer.MissingStrategy?)
                    Text("Эвристическая стратегия").tag(ResponseOptimizer.MissingStrategy.heuristic as ResponseOptimizer.MissingStrategy?)
                }
                if form.missingStrategy != nil, !eligible.isEmpty {
                    Menu("Предикторы с пропусками · \(eligible.filter { form.missingPredictors.contains($0.id) }.count)") {
                        ForEach(eligible) { factor in
                            Toggle(factor.name, isOn: Binding(get: { form.missingPredictors.contains(factor.id) }, set: {
                                if $0 { form.missingPredictors.insert(factor.id) }
                                else { form.missingPredictors.remove(factor.id) }
                            }))
                        }
                    }
                }
            }
            Picker("Остановка поиска", selection: searchLimitMode) {
                ForEach(SearchLimitMode.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            if let limit = form.searchLimit {
                switch limit {
                case .iterations(let count):
                    LabeledContent("Итераций") {
                        TextField("Итераций", value: Binding(get: { count }, set: { form.searchLimit = .iterations($0) }),
                                  format: .number.grouping(.never))
                    }
                case .minutes(let minutes):
                    LabeledContent("Минут") {
                        TextField("Минут", value: Binding(get: { minutes }, set: { form.searchLimit = .minutes($0) }),
                                  format: .number.grouping(.never))
                    }
                }
                Toggle("Остановиться при достижении порога желательности", isOn: Binding(
                    get: { form.minimumDesirability != nil }, set: { form.minimumDesirability = $0 ? 1 : nil }))
                if let desirability = form.minimumDesirability {
                    field("Порог желательности", Binding(get: { desirability }, set: { form.minimumDesirability = $0 }))
                }
            }
        }
    }

    private var searchLimitMode: Binding<SearchLimitMode> {
        Binding(get: {
            switch form.searchLimit {
            case .iterations?: .iterations
            case .minutes?: .minutes
            case nil: .standard
            }
        }, set: { mode in
            switch mode {
            case .standard:
                form.searchLimit = nil
                form.minimumDesirability = nil
            case .iterations: form.searchLimit = .iterations(240)
            case .minutes: form.searchLimit = .minutes(5)
            }
        })
    }

    private func objective(_ objective: Binding<PredictiveResponseOptimizer.Form.Objective>) -> some View {
        let current = objective.wrappedValue
        return VStack(alignment: .leading, spacing: 8) {
            Text(current.name).font(.subheadline.weight(.semibold))
            Picker("Цель · \(current.name)", selection: objective.goal) {
                ForEach(ResponseOptimizer.Goal.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            .onChange(of: current.goal) { old, goal in
                if old == .maximize { objective.upper.wrappedValue = max(current.upper, current.target) }
                if old == .minimize { objective.lower.wrappedValue = min(current.lower, current.target) }
                if goal == .minimize { objective.target.wrappedValue = current.lower }
                if goal == .maximize { objective.target.wrappedValue = current.upper }
                if goal == .target { objective.target.wrappedValue = current.lower / 2 + current.upper / 2 }
            }
            HStack(spacing: 10) {
                field("Нижняя", objective.lower).disabled(current.goal == .minimize)
                field("Цель", objective.target)
                field("Верхняя", objective.upper).disabled(current.goal == .maximize)
                field("Вес", objective.weight)
                field("Важность", objective.importance)
            }
            if current.levels.count == 2, let first = current.levels.first {
                Picker("Целевой класс", selection: Binding(get: { current.levels.first(where: current.selectedClasses.contains) ?? first },
                                                            set: { objective.selectedClasses.wrappedValue = [$0] })) {
                    ForEach(current.levels, id: \.self) { Text($0.text).tag($0) }
                }
            } else if !current.levels.isEmpty {
                Menu("Целевые классы · \(current.selectedClasses.count)") {
                    ForEach(current.levels, id: \.self) { level in
                        Toggle(level.text, isOn: Binding(get: { objective.selectedClasses.wrappedValue.contains(level) }, set: {
                            if $0 { objective.selectedClasses.wrappedValue.insert(level) }
                            else { objective.selectedClasses.wrappedValue.remove(level) }
                        }))
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 8))
    }

    @ViewBuilder
    private func holdEditor(_ factor: ResponseOptimizer.Factor) -> some View {
        let initial: [Cell] = switch factor.domain {
        case .range(let lower, let upper): [.number(lower), .number(upper)]
        case .levels(let levels): levels
        }
        let hold = form.holds[factor.id]
        VStack(alignment: .leading, spacing: 6) {
            Toggle(factor.name, isOn: Binding(get: { form.holds[factor.id] != nil }, set: {
                form.holds[factor.id] = $0 ? initial : nil
            }))
            if let hold {
                if factor.allowsMissing {
                    Toggle("Фиксированный пропуск · \(factor.name)", isOn: Binding(get: { form.holds[factor.id] == [.missing] }, set: {
                        form.holds[factor.id] = $0 ? [.missing] : initial
                    }))
                }
                if hold != [.missing] {
                    switch factor.domain {
                    case .range(let lower, let upper):
                        HStack {
                            field("От · \(factor.name)", bound(factor.id, index: 0, fallback: lower))
                            field("До · \(factor.name)", bound(factor.id, index: 1, fallback: upper))
                        }
                    case .levels(let levels):
                        Menu("Допустимые уровни · \(hold.count)") {
                            ForEach(levels, id: \.self) { level in
                                Toggle(level.text, isOn: Binding(get: { form.holds[factor.id]?.contains(level) == true }, set: { include in
                                    var selected = Set(form.holds[factor.id] ?? [])
                                    if include { selected.insert(level) } else if selected.count > 1 { selected.remove(level) }
                                    form.holds[factor.id] = levels.filter(selected.contains)
                                }))
                            }
                        }
                    }
                }
            }
        }
    }

    private func bound(_ id: String, index: Int, fallback: Double) -> Binding<Double> {
        Binding(get: {
            guard let values = form.holds[id], values.indices.contains(index) else { return fallback }
            return values[index].number ?? fallback
        }, set: { value in
            guard var values = form.holds[id], values.indices.contains(index) else { return }
            values[index] = .number(value)
            form.holds[id] = values
        })
    }

    private func field(_ label: String, _ value: Binding<Double>) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label).font(.caption).foregroundStyle(.secondary)
            TextField(label, value: value, format: .number.grouping(.never)).labelsHidden().accessibilityLabel(label)
        }
    }
}
