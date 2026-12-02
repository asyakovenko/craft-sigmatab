import SigmaCore
import SwiftUI

struct BalancedANOVADialog: View {
    @Bindable var workspace: Workspace
    var general = false
    @State private var covariates = ""
    @State private var weights = ""
    @State private var storage = [String: String]()
    @State private var terms = ""
    @State private var sscp = false
    @State private var eigen = false
    @State private var partial = false
    @State private var enableMANOVA = false
    @State private var multivariateOnly = false
    @Environment(\.dismiss) private var dismiss
    @State private var responses = Set<String>()
    @State private var model = ""
    @State private var random = ""
    @State private var means = ""
    @State private var ems = false
    @State private var restricted = false
    @State private var tests = ""
    @State private var residualType = 1
    @State private var orderColumn = ""
    @State private var plots = Set<MovingAverage.ResidualPlot>()
    @State private var plotVariables = ""
    @State private var fits = ""
    @State private var residuals = ""
    @State private var submitted = false
    @State private var issue: String?

    var body: some View {
        Form {
            Text("Отклики")
            ScrollView {
                VStack(alignment: .leading) {
                    ForEach(workspace.activeSheet?.columns.filter { $0.kind == .numeric } ?? []) { col in
                        Toggle("\(col.id)  \(col.name)", isOn: Binding(get: { responses.contains(col.id) }, set: { selected in
                            if selected { responses.insert(col.id) } else { responses.remove(col.id) }
                        }))
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }.frame(maxHeight: 110)
            TextField("Модель", text: $model, prompt: Text("C2 C3 C2*C3"))
            if general {
                TextField("Ковариаты", text: $covariates)
                TextField("Веса", text: $weights)
                DisclosureGroup("Сохранение") {
                    ForEach(["FITS", "RESIDUALS", "SRESIDUALS", "TRESIDUALS", "HI", "COOKD", "DFITS", "XMATRIX", "COEFFICIENTS"], id: \.self) { key in
                        TextField(Self.storageLabels[key] ?? key, text: Binding(get: { storage[key] ?? "" }, set: { storage[key] = $0 }))
                    }
                }
            } else {
                TextField("Случайные факторы", text: $random)
                DisclosureGroup("Результаты") {
                    Toggle("Ожидаемые средние квадраты и компоненты дисперсии", isOn: $ems)
                    Toggle("Ограниченная смешанная модель", isOn: $restricted)
                    TextField("Средние для членов модели", text: $means)
                    TextField("Проверки F", text: $tests, prompt: Text("C2 / C2*C3"))
                }
                DisclosureGroup("Сохранение в лист") {
                    TextField("Подогнанные значения", text: $fits)
                    TextField("Остатки", text: $residuals)
                }
            }
            DisclosureGroup("Графики остатков") {
                if general {
                    Picker("Остатки", selection: $residualType) {
                        Text("Обычные").tag(1)
                        Text("Стандартизованные").tag(2)
                        Text("Удалённые стьюдентизированные").tag(3)
                    }
                    TextField("Столбец порядка", text: $orderColumn)
                }
                ForEach(MovingAverage.ResidualPlot.allCases, id: \.self) { plot in
                    Toggle(plot.label, isOn: Binding(get: { plots.contains(plot) }, set: { enabled in
                        if enabled { plots.insert(plot) } else { plots.remove(plot) }
                    }))
                }
                TextField("Графики по переменным", text: $plotVariables)
            }
            if !general { Toggle("Многомерный анализ", isOn: $enableMANOVA) }
            if general || enableMANOVA {
                DisclosureGroup("Результаты MANOVA") {
                    TextField("Члены для проверки", text: $terms, prompt: Text("C3 C4 или C3 / C3*C4"))
                    Toggle("Матрицы гипотез и ошибок", isOn: $sscp)
                    Toggle("Собственные значения и векторы", isOn: $eigen)
                    Toggle("Частные корреляции", isOn: $partial)
                    Toggle("Только многомерные результаты", isOn: $multivariateOnly)
                }
            }
            if let message = issue ?? (submitted ? workspace.sessionIssue ?? workspace.error : nil) { Text(message).foregroundStyle(.red) }
            HStack {
                Spacer()
                Button("Отмена") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Выполнить", action: run).keyboardShortcut(.defaultAction)
                    .disabled(responses.isEmpty || model.isEmpty || workspace.loading || workspace.sessionTask != nil)
            }
        }.padding(18).frame(width: 490)
            .onChange(of: workspace.sessionTask == nil) { _, finished in
                if submitted && finished && workspace.sessionIssue == nil && workspace.error == nil { dismiss() }
            }
    }

    private static let storageLabels = [
        "FITS": "Подогнанные значения", "RESIDUALS": "Остатки", "SRESIDUALS": "Стандартизованные остатки",
        "TRESIDUALS": "Удалённые стьюдентизированные остатки", "HI": "Рычаги", "COOKD": "Расстояния Кука",
        "DFITS": "DFITS", "XMATRIX": "Матрица плана", "COEFFICIENTS": "Коэффициенты"
    ]

    private func run() {
        let fields = [model, random, means, fits, residuals, tests, plotVariables, covariates, weights, terms, orderColumn] + Array(storage.values)
        guard fields.allSatisfy({ !$0.contains(where: { $0.isNewline || ";#".contains($0) }) }) else {
            issue = "Введите только выражение модели или список столбцов."
            return
        }
        let ids = workspace.activeSheet?.columns.map(\.id).filter(responses.contains) ?? []
        var lines = [(general ? "MANOVA " : "ANOVA ") + ids.joined(separator: " ") + " = " + model]
        if general {
            for (key, value) in [("COVARIATES",covariates), ("WEIGHTS",weights), ("MANOVA",terms)] where !value.isEmpty {
                lines.append(key + " " + value)
            }
        } else {
            for (key, field) in [("RANDOM",random), ("MEANS",means), ("FITS",fits), ("RESIDUALS",residuals), ("TEST",tests)] where !field.isEmpty {
                lines.append(key + " " + field)
            }
            if ems { lines.append("EMS") }
            if restricted { lines.append("RESTRICT") }
        }
        for plot in plots.sorted(by: { $0.rawValue < $1.rawValue }) where plot != .order || !general || orderColumn.isEmpty {
            lines.append(plot.rawValue)
        }
        if general && !orderColumn.isEmpty { lines.append("GORDER " + orderColumn) }
        if !plotVariables.isEmpty { lines.append("GVARIABLE " + plotVariables) }
        if general && residualType != 1 { lines.append("RTYPE " + String(residualType)) }
        if general || enableMANOVA {
            if general {
                for key in storage.keys.sorted() {
                    if let value = storage[key], !value.isEmpty { lines.append(key + " " + value) }
                }
            }
            if !general { lines.append(terms.isEmpty ? "MANOVA" : "MANOVA " + terms) }
            if sscp { lines.append("SSCP") }
            if eigen { lines.append("EIGEN") }
            if partial { lines.append("PARTIAL") }
            if multivariateOnly { lines.append("NOUNIVARIATE") }
        }
        issue = nil
        submitted = true
        workspace.runSession(lines.joined(separator: ";\n") + ".", action: general ? GeneralMANOVA.title : BalancedANOVA.title)
    }
}
