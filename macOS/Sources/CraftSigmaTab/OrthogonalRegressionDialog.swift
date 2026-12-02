import Charts
import SigmaCore
import SwiftUI

struct OrthogonalRegressionDialog: View {
    @Bindable var workspace: Workspace
    @Environment(\.dismiss) private var dismiss
    @State private var response = ""
    @State private var predictor = ""
    @State private var ratio = "1"
    @State private var confidence = "95"
    @State private var predict = ""
    @State private var graphVariables = ""
    @State private var output = [String:String]()
    @State private var line = true
    @State private var leastSquares = false
    @State private var standardized = false
    @State private var submitted = false
    @State private var plots = Set<MovingAverage.ResidualPlot>()
    @State private var results: Set<String> = ["REVARRATIO","REQUATION","RCOEFFICIENT","RVARCOMP"]
    @State private var issue: String?
    private let displays = [("REVARRATIO","Отношение дисперсий"),("REQUATION","Уравнение регрессии"),
                            ("RCOEFFICIENT","Коэффициенты"),("RVARCOMP","Дисперсии ошибок"),("RFITRESID","Подогнанные значения и остатки")]
    private let stores = [("SCOEFFICIENT","Коэффициенты"),("SVARIANCE","Дисперсии ошибок"),("SXFIT","Подогнанные X"),("SYFIT","Подогнанные Y"),
                          ("SRESIDUALS","Остатки"),("SSRESIDUALS","Стандартизованные остатки"),("SPREDICT","Прогнозы Y"),("SSTDEV","Стандартные отклонения прогнозов")]

    var body: some View {
        Form {
            columnPicker("Отклик (Y)", $response)
            columnPicker("Предиктор (X)", $predictor)
            TextField("Отношение дисперсий ошибок (Y/X)", text: $ratio)
            DisclosureGroup("Параметры") {
                TextField("Доверительный уровень, %", text: $confidence)
                TextField("Новые значения X для прогноза", text: $predict)
            }
            DisclosureGroup("Графики") {
                Toggle("Данные и линия ортогональной регрессии", isOn: $line)
                Toggle("Наложить линию наименьших квадратов", isOn: $leastSquares).disabled(!line)
                Toggle("Стандартизованные остатки", isOn: $standardized)
                ForEach(MovingAverage.ResidualPlot.allCases, id: \.self) { plot in
                    Toggle(plot == .fits ? "Остатки по подогнанным X" : plot.label, isOn: Binding(get: { plots.contains(plot) }, set: {
                        if $0 { plots.insert(plot) } else { plots.remove(plot) }
                    }))
                }
                TextField("Остатки по переменным", text: $graphVariables)
            }
            DisclosureGroup("Результаты") {
                ForEach(displays, id: \.0) { key,label in
                    Toggle(label,isOn: Binding(get: { results.contains(key) },set: {
                        if $0 { results.insert(key) } else { results.remove(key) }
                    }))
                }
            }
            DisclosureGroup("Сохранение в лист") {
                ForEach(stores,id: \.0) { key,label in
                    TextField(label,text: Binding(get: { output[key] ?? "" },set: { output[key] = $0 }))
                }
            }
            if let message = issue ?? (submitted ? workspace.sessionIssue ?? workspace.error : nil) { Text(message).foregroundStyle(.red) }
            HStack {
                Spacer()
                Button("Отмена") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Выполнить",action: run).keyboardShortcut(.defaultAction)
                    .disabled(response.isEmpty || predictor.isEmpty || response == predictor || results.isEmpty || workspace.sessionTask != nil)
            }
        }.padding(18).frame(width: 470)
            .onChange(of: workspace.sessionTask == nil) { _, finished in
                if submitted && finished && workspace.sessionIssue == nil && workspace.error == nil { dismiss() }
            }
    }

    private func columnPicker(_ label: String, _ selected: Binding<String>) -> some View {
        Picker(label,selection:selected) {
            Text("Выберите столбец").tag("")
            ForEach(workspace.activeSheet?.columns.filter { $0.kind == .numeric } ?? []) { col in
                Text("\(col.id)  \(col.name)").tag(col.id)
            }
        }
    }

    private func run() {
        let fields = [ratio,confidence,predict,graphVariables] + Array(output.values)
        guard fields.allSatisfy({ !$0.contains(where: { $0.isNewline || ";#".contains($0) }) }) else {
            issue = "Проверьте введённые значения и имена столбцов."; return
        }
        var lines = ["OREG " + response + " " + predictor, "VARRATIO " + ratio.replacingOccurrences(of:",",with:"."),
                     "CONFIDENCE " + confidence.replacingOccurrences(of:",",with:".")]
        if !predict.isEmpty { lines.append("PREDICT " + predict) }
        if line { lines.append("GFLINE"); if leastSquares { lines.append("LSFIT") } }
        if standardized { lines.append("RTYPE 2") }
        lines += plots.map(\.rawValue).sorted() + results.sorted()
        if !graphVariables.isEmpty { lines.append("GVARIABLE " + graphVariables) }
        for (key,_) in stores { if let value = output[key], !value.isEmpty { lines.append(key + " " + value) } }
        issue = nil
        submitted = true
        workspace.runSession(lines.joined(separator:";\n") + ".",action:OrthogonalRegression.title)
    }
}

struct OrthogonalRegressionPlot: View {
    let table: MinitabProjectTable

    var body: some View {
        if (3...4).contains(table.headers.count) {
            let rows = table.rows.filter { $0.count == table.headers.count && $0.allSatisfy { $0.number != nil } }
            let step = max(1, (rows.count + 3999) / 4000)
            let displayed = Array(stride(from: 0, to: rows.count, by: step))
            let endpoints = [rows.min { $0[0].number! < $1[0].number! },rows.max { $0[0].number! < $1[0].number! }].compactMap { $0 }
            VStack(alignment:.leading) {
                Text("Линия регрессии").font(.headline)
                Chart {
                    ForEach(displayed, id: \.self) { i in
                        PointMark(x:.value("X",rows[i][0].number!),y:.value("Y",rows[i][1].number!)).opacity(0.6)
                    }
                    ForEach(2..<table.headers.count,id: \.self) { j in
                        ForEach(endpoints.indices,id: \.self) { i in
                            LineMark(x:.value("X",endpoints[i][0].number!),y:.value("Y",endpoints[i][j].number!),
                                     series:.value("Метод",table.headers[j])).foregroundStyle(by:.value("Метод",table.headers[j]))
                        }
                    }
                }.chartXAxisLabel(table.headers[0]).chartYAxisLabel(table.headers[1]).frame(height:260)
                if endpoints.count == 2, let x0 = endpoints[0][0].number, let x1 = endpoints[1][0].number, x1 > x0 {
                    ForEach(2..<table.headers.count,id: \.self) { j in
                        let b = (endpoints[1][j].number! - endpoints[0][j].number!)/(x1-x0)
                        let a = endpoints[0][j].number! - b*x0
                        Text(table.headers[j] + "   " + table.headers[1] + " = " + a.formatted(.number.precision(.significantDigits(4))) +
                             (b < 0 ? " − " : " + ") + abs(b).formatted(.number.precision(.significantDigits(4))) + " × " + table.headers[0]).font(.caption)
                    }
                }
            }
        }
    }
}
