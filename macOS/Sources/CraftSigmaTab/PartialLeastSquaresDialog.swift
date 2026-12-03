import Charts
import SigmaCore
import SwiftUI

struct PartialLeastSquaresDialog: View {
    @Bindable var workspace: Workspace
    @Environment(\.dismiss) private var dismiss
    @State private var responses = ""
    @State private var model = ""
    @State private var factors = ""
    @State private var maximum = ""
    @State private var validation = ""
    @State private var continuous = ""
    @State private var categorical = ""
    @State private var actual = ""
    @State private var plot = false
    @State private var coefficients = false
    @State private var submitted = false
    @State private var error: String?

    var body: some View {
        Form {
            TextField("Отклики",text:$responses,prompt:Text("C1 C2"))
            TextField("Члены модели",text:$model,prompt:Text("C3-C8 C3*C4"))
            TextField("Категориальные предикторы",text:$factors)
            DisclosureGroup("Параметры модели") {
                TextField("Максимум компонент",text:$maximum,prompt:Text("До 10 по умолчанию"))
                TextField("Перекрёстная проверка",text:$validation,prompt:Text("Число исключаемых строк или столбец групп"))
                Toggle("График выбора модели",isOn:$plot)
                Toggle("Таблица коэффициентов",isOn:$coefficients)
            }
            DisclosureGroup("Прогноз для новых наблюдений") {
                TextField("Непрерывные предикторы",text:$continuous)
                TextField("Категориальные предикторы",text:$categorical)
                TextField("Измеренные отклики",text:$actual)
            }
            if let message = error ?? (submitted ? workspace.sessionIssue ?? workspace.error : nil) { Text(message).foregroundStyle(.red) }
            HStack {
                Spacer()
                Button("Отмена") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Выполнить") { submit() }.keyboardShortcut(.defaultAction)
                    .disabled(model.isEmpty || responses.isEmpty || workspace.sessionTask != nil)
            }
        }.padding(18).frame(width:540).onChange(of: workspace.sessionTask == nil) { _, done in
            if done && submitted && workspace.sessionIssue == nil && workspace.error == nil { dismiss() }
        }
    }

    private func submit() {
        let fields = [("CATEGORICAL",factors),("NCOMP",maximum),("XVALIDATION",validation),("PCONTINUOUS",continuous),
                      ("PCATEGORICAL",categorical),("RESPONSE",actual)]
        guard ([responses,model] + fields.map(\.1)).allSatisfy({ !$0.contains(where: { $0.isNewline || ";#".contains($0) }) }) else {
            error = "Введите имена или номера столбцов в одну строку."; return
        }
        var lines = ["PLS " + responses + " = " + model]
        for (key,value) in fields where !value.isEmpty { lines.append(key + " " + value) }
        if plot { lines.append("GSELECTIONPLOT") }
        if coefficients { lines.append("TCOEFFICIENTS") }
        submitted = true
        error = nil
        workspace.runSession(lines.joined(separator:";\n") + ".",action:PartialLeastSquares.title)
    }
}

struct PLSSelectionPlot: View {
    let table: MinitabProjectTable
    var body: some View {
        VStack(alignment:.leading) {
            Text("Выбор модели · " + (table.title ?? "")).font(.headline)
            Chart {
                ForEach([3,5],id:\.self) { j in
                    ForEach(table.rows.indices,id:\.self) { i in
                        if table.rows[i].indices.contains(j), let y = table.rows[i][j].number, let x = table.rows[i][0].number {
                            LineMark(x:.value("Компонента",x),y:.value("R²",y))
                                .foregroundStyle(by:.value("Ряд",j == 3 ? "R²" : "R² прогноза")).symbol(.circle)
                        }
                    }
                }
            }.chartXAxisLabel("Число компонент").frame(height:240)
        }
    }
}
