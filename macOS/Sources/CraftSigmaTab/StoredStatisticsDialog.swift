import SigmaCore
import SwiftUI

struct StoredStatisticsDialog: View {
    static let title = "Сохранить описательную статистику"
    static let displayTitle = "Показать описательную статистику"
    private let choices = [("MEAN","Среднее"),("STDEV","Стандартное отклонение"),("N","Число наблюдений"),
        ("SEMEAN","Стандартная ошибка среднего"),("VARIANCE","Дисперсия"),("CVARIATION","Коэффициент вариации"),
        ("Q1","Первый квартиль"),("MEDIAN","Медиана"),("Q3","Третий квартиль"),("IQR","Межквартильный размах"),("TRMEAN","Усечённое среднее"),("SUMS","Сумма"),("MIN","Минимум"),("MAX","Максимум"),
        ("RANGE","Размах"),("SSQ","Сумма квадратов"),("SKEWNESS","Асимметрия"),("KURTOSIS","Эксцесс"),
        ("MSSD","Половина среднего квадрата последовательных разностей"),("NMISS","Число пропусков"),
        ("COUNT","Всего наблюдений"),("CUMN","Накопленная частота"),("PERCENT","Процент"),("CUMPERCENT","Накопленный процент")]
    @Bindable var workspace: Workspace
    var displaysResults = false
    @Environment(\.dismiss) private var dismiss
    @State private var variables = Set<String>()
    @State private var groups = Set<String>()
    @State private var metrics: Set<String>
    @State private var graphs = Set<DescriptiveStatistics.Graph>()
    @State private var expand = false
    @State private var omitEmpty = false
    @State private var missing = false
    @State private var submitted = false

    init(workspace: Workspace, displaysResults: Bool = false) {
        self.workspace = workspace
        self.displaysResults = displaysResults
        _metrics = State(initialValue: displaysResults
            ? Set(DescriptiveStatistics.defaults.map { metric in
                switch metric {
                case .lowerQuartile: "Q1"
                case .upperQuartile: "Q3"
                default: metric.rawValue
                }
            })
            : ["MEAN", "N"])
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
                            Toggle(col.name, isOn: selected(col.id, $variables))
                        }
                        DisclosureGroup("Группировка") {
                            ForEach(sheet.columns) { col in Toggle(col.name, isOn: selected(col.id, $groups)) }
                            Toggle("Включать группы с пропусками", isOn: $missing)
                            if !displaysResults { Toggle("Пропускать пустые группы", isOn: $omitEmpty) }
                        }
                        DisclosureGroup("Показатели") {
                            ForEach(choices, id: \.0) { key, label in Toggle(label, isOn: selected(key, $metrics)) }
                            if displaysResults { Toggle("Мода", isOn: selected("MODE", $metrics)) }
                        }
                        if displaysResults {
                            DisclosureGroup("Графики") {
                                ForEach(DescriptiveStatistics.Graph.allCases, id: \.self) { graph in
                                    Toggle(graph.label, isOn: Binding(get: { graphs.contains(graph) }, set: {
                                        if $0 { graphs.insert(graph) } else { graphs.remove(graph) }
                                    }))
                                }
                            }
                        } else {
                            Toggle("Записать результат для каждой исходной строки", isOn: $expand)
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }
                if submitted, let issue = workspace.sessionIssue ?? workspace.error { Text(issue).foregroundStyle(.red) }
                HStack {
                    Spacer()
                    Button("Отмена") { dismiss() }
                    Button(displaysResults ? "Показать" : "Сохранить в лист") { run(sheet) }.keyboardShortcut(.defaultAction)
                        .disabled(variables.isEmpty || metrics.isEmpty || workspace.sessionTask != nil || workspace.loading)
                }
            }
        }.padding(18)
        .onChange(of: workspace.sessionTask == nil) { _, finished in
            if submitted && finished && workspace.sessionIssue == nil && workspace.error == nil { dismiss() }
        }
    }

    private func run(_ sheet: Worksheet) {
        let vars = sheet.columns.filter { variables.contains($0.id) }.map(\.id)
        let by = sheet.columns.filter { groups.contains($0.id) }.map(\.id)
        if displaysResults {
            var lines = ["DESCRIBE " + vars.joined(separator: " ")]
            if !by.isEmpty {
                lines.append("BY " + by.joined(separator: " "))
                if missing { lines.append("MISSING") }
            }
            lines += choices.map(\.0).filter(metrics.contains)
            if metrics.contains("MODE") { lines.append("MODE") }
            lines += DescriptiveStatistics.Graph.allCases.filter(graphs.contains).map(\.rawValue)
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
            if omitEmpty { lines.append("NOEMPTY") }
            if missing { lines.append("MISSINGS") }
        }
        if expand { lines.append("EXPAND") }
        for (key, _) in choices where metrics.contains(key) {
            let names = ["STDEV":"StDev","SEMEAN":"SEMean","CVARIATION":"CoefVar","TRMEAN":"TrMean","SUMS":"Sum",
                         "NMISS":"NMiss","CUMN":"CumN","CUMPERCENT":"CumPct","IQR":"IQR","MSSD":"MSSD","SSQ":"SSQ"]
            let prefix = names[key] ?? key.capitalized
            lines.append(key + " " + vars.map { _ in destination(prefix) }.joined(separator: " "))
        }
        workspace.runSession(lines.joined(separator: ";\n") + ".", action: Self.title)
        submitted = true
    }
}
