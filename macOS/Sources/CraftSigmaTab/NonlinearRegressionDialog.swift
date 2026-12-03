import Charts
import SigmaCore
import SwiftUI

struct NonlinearRegressionDialog: View {
    @Bindable var workspace: Workspace
    @Environment(\.dismiss) private var dismiss
    @State private var response = ""
    @State private var predictors = ""
    @State private var expression = ""
    @State private var names = [""]
    @State private var starts = [""]
    @State private var weight = ""
    @State private var newValues = ""
    @State private var residualPlots = false
    @State private var marquardt = false
    @State private var submitted = false
    @State private var error: String?

    var body: some View {
        Form {
            Picker("Отклик",selection:$response) {
                Text("Выберите столбец").tag("")
                ForEach(workspace.activeSheet?.columns.filter { $0.kind != .text } ?? []) { c in Text(c.id + "  " + c.name).tag(c.id) }
            }
            TextField("Предикторы",text:$predictors,prompt:Text("C2"))
            TextField("Функция ожидания",text:$expression,prompt:Text("a*EXP(-b*C2)"))
            Section("Параметры и начальные значения") {
                ForEach(names.indices,id:\.self) { i in
                    HStack {
                        TextField("Параметр",text:$names[i])
                        TextField("Значения",text:$starts[i])
                    }
                }
                HStack {
                    Button("Добавить параметр") { names.append(""); starts.append("") }
                    if names.count > 1 { Button("Удалить последний") { names.removeLast(); starts.removeLast() } }
                }
            }
            DisclosureGroup("Параметры расчёта") {
                TextField("Столбец весов",text:$weight)
                TextField("Предикторы для прогноза",text:$newValues)
                Toggle("Четыре графика остатков",isOn:$residualPlots)
                Toggle("Метод Левенберга — Марквардта",isOn:$marquardt)
            }
            if let message = error ?? (submitted ? workspace.sessionIssue ?? workspace.error : nil) { Text(message).foregroundStyle(.red) }
            HStack {
                Spacer()
                Button("Отмена") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Выполнить") { submit() }.keyboardShortcut(.defaultAction)
                    .disabled(response.isEmpty || predictors.isEmpty || expression.isEmpty || names.contains("") || starts.contains("") || workspace.sessionTask != nil)
            }
        }.padding(18).frame(width:540).onChange(of: workspace.sessionTask == nil) { _,done in
            if done && submitted && workspace.sessionIssue == nil && workspace.error == nil { dismiss() }
        }
    }

    private func submit() {
        guard ([predictors,expression,weight,newValues] + starts + names).allSatisfy({ !$0.contains(where: { $0.isNewline || ";#".contains($0) }) }) else {
            error = "Введите каждый параметр в отдельное поле."; return
        }
        var lines = ["NLINEAR","RESPONSE " + response,"CONTINUOUS " + predictors,"EXPECTATION " + expression]
        for (name,values) in zip(names,starts) {
            lines.append("PARAMETER '" + name.replacingOccurrences(of:"'",with:"''") + "' " + values)
        }
        if !weight.isEmpty { lines.append("WEIGHT " + weight) }
        if !newValues.isEmpty { lines.append("PCONTINUOUS " + newValues) }
        if residualPlots { lines.append("GFOURPACK") }
        if marquardt { lines.append("MARQUARDT") }
        submitted = true
        error = nil
        workspace.runSession(lines.joined(separator:";\n") + ".",action:NonlinearRegression.title)
    }
}

struct NonlinearFitPlot: View {
    let table: MinitabProjectTable
    var body: some View {
        VStack(alignment:.leading) {
            Text("Подобранная кривая").font(.headline)
            Chart {
                ForEach(table.rows.indices,id:\.self) { i in
                    if table.rows[i].count == 3, let x = table.rows[i][0].number, let y = table.rows[i][1].number, let f = table.rows[i][2].number {
                        PointMark(x:.value("X",x),y:.value("Y",y)).foregroundStyle(by:.value("Ряд","Наблюдения"))
                        LineMark(x:.value("X",x),y:.value("Y",f)).foregroundStyle(by:.value("Ряд","Модель"))
                    }
                }
            }.chartXAxisLabel(table.headers.first ?? "X").chartYAxisLabel(table.title ?? "Y").frame(height:240)
        }
    }
}
