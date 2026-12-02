import SigmaCore
import SwiftUI

struct StoredStatisticsDialog: View {
    static let title = "Сохранить описательную статистику"
    private let choices = [("MEAN","Среднее"),("STDEV","Стандартное отклонение"),("N","Число наблюдений"),
        ("SEMEAN","Стандартная ошибка среднего"),("VARIANCE","Дисперсия"),("CVARIATION","Коэффициент вариации"),
        ("Q1","Первый квартиль"),("MEDIAN","Медиана"),("Q3","Третий квартиль"),("IQR","Межквартильный размах"),("TRMEAN","Усечённое среднее"),("SUMS","Сумма"),("MIN","Минимум"),("MAX","Максимум"),
        ("RANGE","Размах"),("SSQ","Сумма квадратов"),("SKEWNESS","Асимметрия"),("KURTOSIS","Эксцесс"),
        ("MSSD","Половина среднего квадрата последовательных разностей"),("NMISS","Число пропусков"),
        ("COUNT","Всего наблюдений"),("CUMN","Накопленная частота"),("PERCENT","Процент"),("CUMPERCENT","Накопленный процент")]
    @Bindable var workspace: Workspace
    @Environment(\.dismiss) private var dismiss
    @State private var variables = Set<String>()
    @State private var groups = Set<String>()
    @State private var metrics: Set<String> = ["MEAN","N"]
    @State private var expand = false
    @State private var omitEmpty = false
    @State private var missing = false
    @State private var submitted = false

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
                            Toggle("Пропускать пустые группы", isOn: $omitEmpty)
                        }
                        DisclosureGroup("Показатели") {
                            ForEach(choices, id: \.0) { key, label in Toggle(label, isOn: selected(key, $metrics)) }
                        }
                        Toggle("Записать результат для каждой исходной строки", isOn: $expand)
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }
                if submitted, let issue = workspace.sessionIssue ?? workspace.error { Text(issue).foregroundStyle(.red) }
                HStack {
                    Spacer()
                    Button("Отмена") { dismiss() }
                    Button("Сохранить в лист") { run(sheet) }.keyboardShortcut(.defaultAction)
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
