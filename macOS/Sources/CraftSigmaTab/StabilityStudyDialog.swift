import Charts
import SigmaCore
import SwiftUI

struct StabilityStudyDialog: View {
    @Bindable var workspace: Workspace
    @Environment(\.dismiss) private var dismiss
    @State private var response = ""
    @State private var time = ""
    @State private var batch = ""
    @State private var lower = ""
    @State private var upper = ""
    @State private var confidence = "95"
    @State private var alpha = "0.25"
    @State private var random = false
    @State private var percent = "95"
    @State private var residuals = false
    @State private var marginal = false
    @State private var oneSpec = false
    @State private var graph = true
    @State private var submitted = false
    @State private var issue: String?

    var body: some View {
        Form {
            column("Отклик", selection: $response)
            column("Срок", selection: $time)
            column("Партия", selection: $batch, optional: true)
            if !batch.isEmpty {
                Toggle("Партия — случайный фактор", isOn: $random)
                if random {
                    TextField("Доля продукции в пределах спецификации, %", text: $percent)
                    Toggle("Четыре графика остатков", isOn: $residuals)
                    if residuals { Toggle("Маргинальные остатки", isOn: $marginal) }
                }
            }
            TextField("Нижняя граница спецификации", text: $lower)
            TextField("Верхняя граница спецификации", text: $upper)
            Toggle("График срока годности", isOn: $graph)
            DisclosureGroup("Параметры") {
                TextField("Доверительный уровень, %", text: $confidence)
                TextField("Уровень значимости для объединения партий", text: $alpha)
                Toggle("Использовать односторонний уровень при двух границах", isOn: $oneSpec)
            }
            if let error = issue ?? (submitted ? workspace.sessionIssue ?? workspace.error : nil) { Text(error).foregroundStyle(.red) }
            HStack {
                Spacer()
                Button("Отмена") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Выполнить", action: run).keyboardShortcut(.defaultAction)
                    .disabled(workspace.sessionTask != nil || time.isEmpty || response.isEmpty || time == response || (upper.isEmpty && lower.isEmpty))
            }
        }.padding(18).frame(width: 480)
        .onChange(of: workspace.sessionTask == nil) { _, done in
            if submitted && done && workspace.sessionIssue == nil && workspace.error == nil { dismiss() }
        }
    }

    private func column(_ title: String, selection: Binding<String>, optional: Bool = false) -> some View {
        Picker(title, selection: selection) {
            Text(optional ? "Без фактора партии" : "Выберите столбец").tag("")
            ForEach(workspace.activeSheet?.columns.filter { optional || $0.kind == .numeric } ?? []) {
                Text("\($0.id)  \($0.name)").tag($0.id)
            }
        }
    }

    private func run() {
        var lines = ["SHELFLIFE", "RESPONSE " + response, "TIME " + time]
        if !batch.isEmpty { lines.append("BATCH " + batch) }
        if !batch.isEmpty && random {
            guard let p = Double(percent.replacingOccurrences(of: ",", with: ".")), p > 0, p < 100 else {
                issue = "Введите долю продукции между 0 и 100%."
                return
            }
            lines += ["RANDOM","BPERCENT " + String(p)]
            if residuals {
                lines.append("GFOURPACK")
                if marginal { lines += ["RTYPE 1","MARGINAL"] }
            }
        }
        for (key, raw) in [("LSPEC",lower),("USPEC",upper),("CONFIDENCE",confidence),("PVALUE",alpha)] {
            if raw.isEmpty && (key == "LSPEC" || key == "USPEC") { continue }
            guard let n = Double(raw.replacingOccurrences(of: ",", with: ".")), n.isFinite else {
                issue = "Введите числовое значение для " + key
                return
            }
            lines.append(key + " " + String(n))
        }
        if graph { lines.append("GSHELFLIFE") }
        if oneSpec { lines.append("ONESPEC") }
        issue = nil
        submitted = true
        workspace.runSession(lines.joined(separator: ";\n") + ".", action: "Исследование стабильности")
    }
}

struct StabilityShelfLifePlot: View {
    let table: MinitabProjectTable

    var body: some View {
        if table.headers.count == 9 {
            let rows = table.rows.filter { $0.count == 9 }
            let curves = rows.filter { $0[3].number != nil }
            let life = curves.allSatisfy { $0[8].number != nil } ? curves.compactMap { $0[8].number }.min() : nil
            VStack(alignment: .leading) {
                Text("График срока годности").font(.headline)
                Chart {
                    ForEach(rows.indices, id: \.self) { i in
                        let row = rows[i]
                        if let x = row[1].number {
                            if let y = row[2].number {
                                PointMark(x: .value("Срок",x), y: .value("Отклик",y)).foregroundStyle(by: .value("Партия",row[0].text))
                            }
                            ForEach(3...5, id: \.self) { j in
                                if let y = row[j].number {
                                    LineMark(x: .value("Срок",x), y: .value("Отклик",y), series: .value("Линия",row[0].text + "_" + String(j)))
                                        .foregroundStyle(by: .value("Партия",row[0].text))
                                        .lineStyle(StrokeStyle(lineWidth: j == 3 ? 2 : 1, dash: j == 3 ? [] : [4,3]))
                                }
                            }
                        }
                    }
                    ForEach(6...7, id: \.self) { i in
                        if let y = curves.first?[i].number {
                            RuleMark(y: .value("Спецификация", y)).foregroundStyle(.red)
                                .annotation(position: .top, alignment: .leading) { Text(table.headers[i]).font(.caption) }
                        }
                    }
                    if let life {
                        RuleMark(x: .value("Срок годности", life)).lineStyle(StrokeStyle(dash: [3,3]))
                            .annotation(position: .top) { Text(life.formatted(.number.precision(.fractionLength(2)))).font(.caption) }
                    }
                }
                .chartXAxisLabel(table.headers[1]).chartYAxisLabel(table.headers[2])
                .chartYScale(domain: .automatic(includesZero: false))
                .frame(minHeight: 260)
            }
        }
    }
}
