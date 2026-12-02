import SwiftUI
import SigmaCore

struct VariabilityChartFields: View {
    let columns: [Column]
    @Binding var responses: [String]
    @Binding var factors: [String]
    @Binding var by: [String]
    @Binding var settings: VariabilityChart.Settings

    var multiVari = false
    var body: some View {
        let chosen = Set(responses + factors + by)
        let remaining = columns.filter { !chosen.contains($0.id) }
        list("Отклики", ids: $responses, candidates: remaining.filter { $0.kind == .numeric })
        list("Факторы", ids: $factors, candidates: factors.count < (multiVari ? 4 : 8) ? remaining : [], ordered: true)
        Group {
            if multiVari {
                Toggle("Отдельные наблюдения", isOn: $settings.points)
                ForEach(Array(factors.prefix(3).enumerated()), id: \.element) { index, id in
                    Toggle("Соединить средние · " + (columns.first { $0.id == id }?.name ?? id),
                           isOn: Binding(get: { settings.factorMeans.contains(index) }, set: { enabled in
                        if enabled { settings.factorMeans.insert(index) } else { settings.factorMeans.remove(index) }
                    }))
                }
            } else {
                list("Группировка", ids: $by, candidates: remaining)
                VariabilityChartSettingsFields(settings: $settings, factorNames: factors.compactMap { id in
                    columns.first(where: { $0.id == id })?.name
                }, groupCount: by.count, fromBuilder: false)
            }
        }.onChange(of: columns.map(\.id)) { _, ids in
            let allowed = Set(ids)
            responses.removeAll { !allowed.contains($0) }
            factors.removeAll { !allowed.contains($0) }
            by.removeAll { !allowed.contains($0) }
        }
    }

    private func list(_ title: String, ids: Binding<[String]>, candidates: [Column], ordered: Bool = false) -> some View {
        GroupBox(title) {
            VStack(alignment: .leading, spacing: 5) {
                ForEach(Array(ids.wrappedValue.enumerated()), id: \.element) { index, id in
                    HStack(spacing: 6) {
                        Text(columns.first(where: { $0.id == id })?.name ?? id)
                        Spacer()
                        if ordered {
                            Button {
                                ids.wrappedValue.swapAt(index - 1, index)
                            } label: { Image(systemName: "chevron.up") }
                            .accessibilityLabel("Выше · \(id)").disabled(index == 0)
                            Button {
                                ids.wrappedValue.swapAt(index, index + 1)
                            } label: { Image(systemName: "chevron.down") }
                            .accessibilityLabel("Ниже · \(id)").disabled(index == ids.wrappedValue.count - 1)
                        }
                        Button {
                            ids.wrappedValue.removeAll { $0 == id }
                        } label: { Image(systemName: "xmark") }
                        .accessibilityLabel("Убрать \(id)")
                    }
                    .buttonStyle(.borderless)
                }
                Menu("Добавить · \(title)") {
                    ForEach(candidates) { column in
                        Button("\(column.id)  \(column.name)") { ids.wrappedValue.append(column.id) }
                    }
                }
                .disabled(candidates.isEmpty)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

struct VariabilityChartSettingsFields: View {
    @Binding var settings: VariabilityChart.Settings
    let factorNames: [String]
    let groupCount: Int
    let fromBuilder: Bool

    var body: some View {
        if groupCount > 1 {
            Toggle("Все сочетания групп", isOn: $settings.allByCombinations)
        }
        DisclosureGroup("Представление данных") {
            VStack(alignment: .leading, spacing: 6) {
                Toggle("Отдельные наблюдения", isOn: $settings.points)
                if fromBuilder && settings.points {
                    Toggle("Разнести совпадающие точки", isOn: $settings.jitter)
                }
                if fromBuilder {
                    Picker("Разброс", selection: $settings.spread) {
                        ForEach(VariabilityChart.Spread.allCases, id: \.self) { Text($0.label).tag($0) }
                    }
                } else {
                    Toggle("Диапазон в каждой ячейке", isOn: Binding(get: { settings.spread == .range },
                              set: { settings.spread = $0 ? .range : .none }))
                }
                Toggle("Соединить средние ячеек", isOn: $settings.connect)
                Toggle("Общее среднее", isOn: $settings.overall)
                ForEach(Array(factorNames.dropLast().enumerated()), id: \.offset) { index, name in
                    Toggle("Средние · \(name)", isOn: Binding(get: { settings.factorMeans.contains(index) }, set: { included in
                        if included { settings.factorMeans.insert(index) } else { settings.factorMeans.remove(index) }
                    }))
                }
                if !fromBuilder {
                    Toggle("График стандартных отклонений", isOn: $settings.deviations)
                    if settings.deviations { Toggle("Среднее стандартных отклонений", isOn: $settings.deviationMean) }
                }
            }
        }
        if fromBuilder || groupCount > 0 {
            DisclosureGroup("Шкала") {
                if fromBuilder { Toggle("Логарифмическая шкала Y", isOn: $settings.logarithmic) }
                Toggle("Общая шкала Y", isOn: $settings.sameScale)
            }
        }
    }
}

struct VariabilityChartDialog: View {
    @Bindable var workspace: Workspace
    var multiVari = false
    @Environment(\.dismiss) private var dismiss
    @State private var responses: [String] = []
    @State private var factors: [String] = []
    @State private var by: [String] = []
    @State private var settings = VariabilityChart.Settings()
    @State private var submitted = false
    @State private var issue: String?
    @State private var title = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let sheet = workspace.activeSheet {
                Text(sheet.name).font(.subheadline).foregroundStyle(.secondary)
                ScrollView {
                    VariabilityChartFields(columns: sheet.columns, responses: $responses, factors: $factors,
                                           by: $by, settings: $settings, multiVari: multiVari)
                    if multiVari { TextField("Заголовок графика", text: $title) }
                }
                if let issue { Text(issue).font(.callout).foregroundStyle(.red) }
                Divider()
                HStack {
                    Spacer()
                    Button("Отмена", role: .cancel) { dismiss() }
                    Button("Построить") {
                        var lines: [String]
                        if multiVari {
                            lines = ["MVARCHART", "RESPONSE " + responses.joined(separator: " "), "FACTORS " + factors.joined(separator: " ")]
                            if settings.points { lines.append("DATAON") }
                            for (i, flag) in ["MUAON","MUBON","MUCON"].enumerated() where i < factors.count && settings.factorMeans.contains(i) {
                                lines.append(flag)
                            }
                            if !title.isEmpty { lines.append("TITLE \"" + title.replacingOccurrences(of: "\"", with: "\"\"") + "\"") }
                        } else {
                            lines = settings.commandLines(responses: responses, factors: factors, by: by, fromBuilder: false)
                        }
                        issue = nil
                        workspace.runSession(lines.joined(separator: ";\n") + ".", action: multiVari ? VariabilityChart.multiVariTitle : VariabilityChart.title)
                        submitted = workspace.sessionTask != nil
                    }
                    .keyboardShortcut(.defaultAction)
                    .disabled(responses.isEmpty || factors.isEmpty || workspace.loading || workspace.sessionTask != nil)
                }
            } else {
                ContentUnavailableView("Нет активного листа", systemImage: "tablecells")
            }
        }
        .onAppear {
            if multiVari && responses.isEmpty {
                settings.points = false
                settings.factorMeans = [0, 1, 2]
            }
        }
        .padding(18)
        .frame(minWidth: 420, minHeight: 415)
        .onChange(of: workspace.sessionTask == nil) { _, finished in
            guard submitted, finished else { return }
            submitted = false
            if let failure = workspace.sessionIssue ?? workspace.error {
                issue = failure
            } else {
                dismiss()
            }
        }
    }
}
