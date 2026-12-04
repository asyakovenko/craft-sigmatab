import SigmaCore
import SwiftUI

struct StoredStatisticsDialog: View {
    static let title = "Сохранить описательную статистику"
    static let displayTitle = "Показать описательную статистику"
    static let choices = [("MEAN","Среднее"),("STDEV","Стандартное отклонение"),("N","Число наблюдений"),
        ("SEMEAN","Стандартная ошибка среднего"),("VARIANCE","Дисперсия"),("CVARIATION","Коэффициент вариации"),
        ("Q1","Первый квартиль"),("MEDIAN","Медиана"),("Q3","Третий квартиль"),("IQR","Межквартильный размах"),("TRMEAN","Усечённое среднее"),("SUMS","Сумма"),("MIN","Минимум"),("MAX","Максимум"),
        ("RANGE","Размах"),("SSQ","Сумма квадратов"),("SKEWNESS","Асимметрия"),("KURTOSIS","Эксцесс"),
        ("MSSD","Половина среднего квадрата последовательных разностей"),("NMISS","Число пропусков"),
        ("COUNT","Всего наблюдений"),("CUMN","Накопленная частота"),("PERCENT","Процент"),("CUMPERCENT","Накопленный процент")]
    @Bindable var workspace: Workspace
    var displaysResults = false
    @Environment(\.dismiss) private var dismiss
    private struct Form: Codable, Equatable {
        var variables = Set<String>()
        var groups = Set<String>()
        var metrics: Set<String>
        var graphs = Set<DescriptiveStatistics.Graph>()
        var expand = false
        var omitEmpty = false
        var missing = false
    }
    @State private var form: Form
    @State private var submitted = false

    init(workspace: Workspace, displaysResults: Bool = false) {
        self.workspace = workspace
        self.displaysResults = displaysResults
        let defaults = workspace.preferences.descriptiveMetrics ?? DescriptiveStatistics.defaults
        let metrics: Set<String> = displaysResults ? Set(defaults.map(Self.optionKey)) : ["MEAN", "N"]
        _form = State(initialValue: .init(metrics: metrics))
    }

    static func optionKey(_ metric: DescriptiveStatistics.Metric) -> String {
        switch metric {
        case .lowerQuartile: "Q1"
        case .upperQuartile: "Q3"
        case .interquartileRange: "IQR"
        default: metric.rawValue
        }
    }

    private func selected(_ id: String, _ set: Binding<Set<String>>) -> Binding<Bool> {
        Binding(get: { set.wrappedValue.contains(id) }, set: { enabled in
            if enabled { set.wrappedValue.insert(id) } else { set.wrappedValue.remove(id) }
        })
    }

    var body: some View {
        VStack(alignment: .leading) {
            if let sheet = workspace.activeSheet {
                ScrollView {
                    VStack(alignment: .leading) {
                        Text("Переменные").font(.headline)
                        ForEach(sheet.columns.filter { $0.kind == .numeric }) { col in
                            Toggle(col.name, isOn: selected(col.id, $form.variables))
                        }
                        DisclosureGroup("Группировка") {
                            ForEach(sheet.columns) { col in Toggle(col.name, isOn: selected(col.id, $form.groups)) }
                            Toggle("Включать группы с пропусками", isOn: $form.missing)
                            if !displaysResults { Toggle("Пропускать пустые группы", isOn: $form.omitEmpty) }
                        }
                        DisclosureGroup("Показатели") {
                            ForEach(Self.choices, id: \.0) { key, label in Toggle(label, isOn: selected(key, $form.metrics)) }
                            if displaysResults { Toggle("Мода", isOn: selected("MODE", $form.metrics)) }
                        }
                        if displaysResults {
                            DisclosureGroup("Графики") {
                                ForEach(DescriptiveStatistics.Graph.allCases, id: \.self) { graph in
                                    Toggle(graph.label, isOn: Binding(get: { form.graphs.contains(graph) }, set: {
                                        if $0 { form.graphs.insert(graph) } else { form.graphs.remove(graph) }
                                    }))
                                }
                            }
                        } else {
                            Toggle("Записать результат для каждой исходной строки", isOn: $form.expand)
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }
                if submitted, let issue = workspace.sessionIssue ?? workspace.error { Text(issue).foregroundStyle(.red) }
                HStack {
                    Spacer()
                    Button("Отмена") { dismiss() }
                    Button(displaysResults ? "Показать" : "Сохранить в лист") { run(sheet) }.keyboardShortcut(.defaultAction)
                        .disabled(form.variables.isEmpty || form.metrics.isEmpty || workspace.sessionTask != nil || workspace.loading)
                }
            }
        }.padding(18)
        .rememberDialog(displaysResults ? "display-statistics" : "store-statistics", workspace: workspace, form: $form) { form, sheet in
            form.variables.formIntersection(sheet.columns.filter { $0.kind == .numeric }.map(\.id))
            form.groups.formIntersection(sheet.columns.map(\.id))
        }
        .onChange(of: workspace.sessionTask == nil) { _, finished in
            if submitted && finished && workspace.sessionIssue == nil && workspace.error == nil { dismiss() }
        }
    }

    private func run(_ sheet: Worksheet) {
        let vars = sheet.columns.filter { form.variables.contains($0.id) }.map(\.id)
        let by = sheet.columns.filter { form.groups.contains($0.id) }.map(\.id)
        if displaysResults {
            var lines = ["DESCRIBE " + vars.joined(separator: " ")]
            if !by.isEmpty {
                lines.append("BY " + by.joined(separator: " "))
                if form.missing { lines.append("MISSING") }
            }
            lines += Self.choices.map(\.0).filter(form.metrics.contains)
            if form.metrics.contains("MODE") { lines.append("MODE") }
            lines += DescriptiveStatistics.Graph.allCases.filter(form.graphs.contains).map(\.rawValue)
            workspace.runSession(lines.joined(separator: ";\n") + ".", action: DescriptiveStatistics.title)
            submitted = true
            return
        }
        var names = Set(sheet.displayVariables.map { $0.name.lowercased() })
        func destination(_ name: String) -> String {
            var suffix = 1
            while !names.insert((name + String(suffix)).lowercased()).inserted { suffix += 1 }
            let candidate = name + String(suffix)
            return "'" + candidate + "'"
        }
        var lines = ["STATS " + vars.joined(separator: " ")]
        if !by.isEmpty {
            lines.append("BY " + by.joined(separator: " "))
            lines.append("GVALUES " + by.map { _ in destination("ByVar") }.joined(separator: " "))
            if form.omitEmpty { lines.append("NOEMPTY") }
            if form.missing { lines.append("MISSINGS") }
        }
        if form.expand { lines.append("EXPAND") }
        for (key, _) in Self.choices where form.metrics.contains(key) {
            let names = ["STDEV":"StDev","SEMEAN":"SEMean","CVARIATION":"CoefVar","TRMEAN":"TrMean","SUMS":"Sum",
                         "NMISS":"NMiss","CUMN":"CumN","CUMPERCENT":"CumPct","IQR":"IQR","MSSD":"MSSD","SSQ":"SSQ"]
            let prefix = names[key] ?? key.capitalized
            lines.append(key + " " + vars.map { _ in destination(prefix) }.joined(separator: " "))
        }
        workspace.runSession(lines.joined(separator: ";\n") + ".", action: Self.title)
        submitted = true
    }
}
