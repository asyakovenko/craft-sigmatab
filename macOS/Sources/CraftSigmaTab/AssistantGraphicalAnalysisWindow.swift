import SigmaCore
import SwiftUI

struct AssistantGraphicalAnalysisWindow: View {
    let workspace: Workspace
    @Environment(\.dismiss) private var dismiss

    private enum Order: String, CaseIterable, Identifiable {
        case original = "По умолчанию", increasing = "По возрастанию", decreasing = "По убыванию"
        var id: Self { self }
    }

    @State private var kind = AssistantGraphicalAnalysis.Kind.histogram
    @State private var response: String?
    @State private var selected = Set<String>()
    @State private var group: String?
    @State private var subgroup: String?
    @State private var names: String?
    @State private var multiple = false
    @State private var summarized = false
    @State private var consecutive = false
    @State private var order = Order.original
    @State private var combine = ""
    @State private var noOthers = false
    @State private var normalCurve = false
    @State private var percent = false
    @State private var cumulative = true
    @State private var submitted = false
    @State private var inputError: String?

    private var columns: [Column] { workspace.activeSheet?.columns ?? [] }
    private var numeric: [Column] { columns.filter { $0.kind == .numeric } }
    static func valueColumns(_ numeric: [Column], kind: AssistantGraphicalAnalysis.Kind,
                             response: String?, names: String?, summarized: Bool) -> [Column] {
        if kind.relationship { return numeric.filter { $0.id != response } }
        if kind.categorical && summarized { return numeric.filter { $0.id != names } }
        return numeric
    }

    private var candidates: [Column] {
        Self.valueColumns(numeric, kind: kind, response: response, names: names, summarized: summarized)
    }
    private var selectedColumns: [Column] { candidates.filter { selected.contains($0.id) } }
    private var showsConsecutive: Bool { kind == .timeSeries && (multiple || group != nil) }
    private var busy: Bool { workspace.loading || workspace.sessionTask != nil }
    private var canRun: Bool {
        guard !busy else { return false }
        if kind.relationship {
            return response != nil && (kind == .scatterplot ? selectedColumns.count == 1 : !selectedColumns.isEmpty)
        }
        if kind.categorical && summarized { return names != nil && !selectedColumns.isEmpty }
        if !kind.categorical && multiple { return !selectedColumns.isEmpty }
        return response != nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Picker("Тип графика", selection: $kind) {
                ForEach(AssistantGraphicalAnalysis.Kind.allCases) { Text($0.title).tag($0) }
            }
            .disabled(busy)
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if kind.relationship {
                        picker("Отклик Y", selection: $response, candidates: numeric, placeholder: "Выберите столбец")
                        if kind == .scatterplot {
                            let choice = Binding<String?>(
                                get: { selectedColumns.first?.id },
                                set: { value in selected = Set(value.map { [$0] } ?? []) }
                            )
                            picker("Предиктор X", selection: choice, candidates: candidates,
                                   placeholder: "Выберите столбец")
                        } else {
                            choices("Предикторы X", candidates: candidates)
                        }
                    } else if kind.categorical {
                        Picker("Данные", selection: $summarized) {
                            Text("Наблюдения по строкам").tag(false)
                            Text("Итоговые значения").tag(true)
                        }
                        if summarized {
                            picker("Названия категорий", selection: $names, candidates: columns, placeholder: "Выберите столбец")
                            choices(kind == .pareto ? "Столбцы частот" : "Столбцы значений", candidates: candidates)
                        } else {
                            picker(kind == .pareto ? "Виды дефектов" : "Категория", selection: $response,
                                   candidates: columns, placeholder: "Выберите столбец")
                        }
                    } else {
                        Picker("Расположение значений Y", selection: $multiple) {
                            Text("Один столбец").tag(false)
                            Text("Несколько столбцов").tag(true)
                        }
                        if multiple {
                            choices("Столбцы Y", candidates: numeric)
                        } else {
                            picker("Столбец Y", selection: $response, candidates: numeric, placeholder: "Выберите столбец")
                        }
                    }
                    if !(kind == .timeSeries && multiple) && !(kind == .pareto && summarized) {
                        picker("Группировка", selection: $group, candidates: columns.filter { $0.id != response || summarized },
                               placeholder: "Без группировки")
                        if kind.groupLimit == 2 && group != nil {
                            picker(kind == .scatterplot ? "Панели по столбцу" : "Вторая группировка", selection: $subgroup,
                                   candidates: columns.filter { $0.id != group && $0.id != response }, placeholder: "Без второй группировки")
                        }
                    }
                    if showsConsecutive {
                        Toggle("Построить ряды последовательно", isOn: $consecutive)
                    }
                    if kind == .bars || kind == .pie {
                        Picker("Порядок категорий", selection: $order) {
                            ForEach(Order.allCases) { Text($0.rawValue).tag($0) }
                        }
                    }
                    if kind == .histogram { Toggle("Добавить кривую нормального распределения", isOn: $normalCurve) }
                    if kind == .bars { Toggle("Показать проценты", isOn: $percent) }
                    if kind == .pareto {
                        Toggle("Показать все дефекты отдельно", isOn: $noOthers)
                        Toggle("Показать накопленную долю", isOn: $cumulative)
                    }
                    if kind == .pie || (kind == .pareto && !noOthers) {
                        TextField(kind == .pie ? "Объединить секторы не крупнее, %" : "Объединить оставшиеся дефекты после, %", text: $combine)
                    }
                }
                .disabled(busy)
            }
            if let error = inputError ?? (submitted ? workspace.sessionIssue : nil) {
                Text(error).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                if busy { ProgressView().controlSize(.small) }
                Spacer()
                Button("Отмена") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Построить", action: run).keyboardShortcut(.defaultAction).disabled(!canRun)
            }
        }
        .padding(20)
        .frame(width: 655, height: 425)
        .onAppear(perform: reset)
        .onChange(of: workspace.activeSheetID) { reset() }
        .onChange(of: workspace.projectID) { reset() }
        .onChange(of: kind) { reset() }
        .onChange(of: workspace.sessionTask == nil) { _, finished in
            if submitted, finished, workspace.sessionIssue == nil { dismiss() }
        }
    }

    private func picker(_ title: String, selection: Binding<String?>, candidates: [Column], placeholder: String) -> some View {
        Picker(title, selection: selection) {
            Text(placeholder).tag(nil as String?)
            ForEach(candidates) { Text("\($0.id) · \($0.name)").tag(Optional($0.id)) }
        }
    }

    private func choices(_ title: String, candidates: [Column]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
            ForEach(candidates) { column in
                Toggle("\(column.id) · \(column.name)", isOn: Binding(get: { selected.contains(column.id) }, set: { on in
                    if on { selected.insert(column.id) }
                    else { selected.remove(column.id) }
                }))
            }
        }
    }

    private func reset() {
        let categories = columns.first { $0.kind == .text }?.id ?? columns.first?.id
        response = kind.categorical ? categories : numeric.first?.id
        names = categories
        selected = Set((kind.relationship ? numeric.dropFirst() : numeric[...]).prefix(kind == .scatterplot ? 1 : 2).map(\.id))
        group = nil
        subgroup = nil
        combine = ""
        inputError = nil
        submitted = false
    }

    private func run() {
        inputError = nil
        var args: [String] = [], options: [String] = []
        if kind.relationship {
            args = [response].compactMap { $0 } + selectedColumns.map(\.id)
        } else if kind.categorical && summarized {
            guard let names else { return }
            if kind == .pareto {
                args = [names]
                options.append("Counts " + selectedColumns.map(\.id).joined(separator: " "))
            } else {
                args = selectedColumns.map(\.id)
                options.append("Names " + names)
            }
        } else {
            args = !kind.categorical && multiple ? selectedColumns.map(\.id) : [response].compactMap { $0 }
        }
        if let group, !(kind == .timeSeries && multiple), !(kind == .pareto && summarized) {
            let key = switch kind {
            case .histogram, .bars, .pie: "Panel"
            case .pareto: "By"
            default: "Group"
            }
            let ids = [group] + (kind.groupLimit == 2 ? [subgroup].compactMap { $0 } : [])
            options.append(key + " " + ids.joined(separator: " "))
        }
        if showsConsecutive && consecutive { options.append("Consecutive") }
        if kind == .bars || kind == .pie {
            if order == .increasing { options.append("Increasing") }
            if order == .decreasing { options.append("Decreasing") }
        }
        if kind == .histogram && normalCurve { options.append("Normal") }
        if kind == .bars && percent { options.append("Percent") }
        if kind == .pareto && !cumulative { options.append("NoCumulative") }
        if kind == .pareto && noOthers {
            options.append("NoOthers")
        } else if kind == .pareto || kind == .pie {
            let text = combine.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: ",", with: ".")
            if !text.isEmpty {
                guard let value = Double(text), (0...100).contains(value) else {
                    inputError = "Укажите процент от 0 до 100."
                    return
                }
                options.append((kind == .pie ? "Combine " : "Others ") + String(value))
            }
        }
        guard !args.isEmpty else { return }
        if workspace.paneMode == .dataOnly { workspace.paneMode = .dataAndOutput }
        submitted = true
        let text = ([kind.rawValue + " " + args.joined(separator: " ")] + options).joined(separator: ";\n  ") + "."
        workspace.runSession(text, action: AssistantGraphicalAnalysis.title)
    }
}
