import Charts
import SigmaCore
import SwiftUI

struct AnalysisOfMeansReportView: View {
    let tables: [MinitabProjectTable]
    let title: String

    var body: some View {
        if tables.count == 3 {
            VStack(spacing: 18) {
                VStack(spacing: 2) {
                    Text(AnalysisOfMeans.figureTitle(in: tables[0]) ?? title).font(.headline)
                    Text("α = " + tables[0].rows[0][6].text).font(.caption)
                }
                AnalysisOfMeansView(table: tables[0], showAlpha: false)
                ViewThatFits(in: .horizontal) {
                    HStack {
                        AnalysisOfMeansView(table: tables[1], showAlpha: false).frame(minWidth: 280)
                        AnalysisOfMeansView(table: tables[2], showAlpha: false).frame(minWidth: 280)
                    }
                    VStack {
                        AnalysisOfMeansView(table: tables[1], showAlpha: false)
                        AnalysisOfMeansView(table: tables[2], showAlpha: false)
                    }
                }
            }
        } else {
            ForEach(tables.indices, id: \.self) { AnalysisOfMeansView(table: tables[$0]) }
        }
    }
}

struct AnalysisOfMeansView: View {
    let table: MinitabProjectTable
    var showAlpha = true

    var body: some View {
        if let first = table.rows.first, AnalysisOfMeans.isPlotTable(table) {
            let center = first[2].number!, lower = first[3].number!, upper = first[4].number!
            let varies = table.rows.contains { $0[3] != first[3] || $0[4] != first[4] }
            let categorical = first[0].number == nil
            VStack(spacing: 3) {
                Text(table.title ?? AnalysisOfMeans.title).font(.headline)
                if showAlpha { Text("α = " + first[6].text).font(.caption) }
                Chart {
                    ForEach(table.rows.indices, id: \.self) { i in
                        let row = table.rows[i], x = Double(i + 1), y = row[1].number!
                        if varies {
                            ForEach([3, 4], id: \.self) { index in
                                LineMark(x: .value("Уровень", x), y: .value("Граница", row[index].number!),
                                         series: .value("Граница", index)).interpolationMethod(.stepCenter).foregroundStyle(.red)
                            }
                        }
                        RuleMark(x: .value("Выборка", x), yStart: .value("Средняя", center), yEnd: .value("Отклик", y))
                            .foregroundStyle(.blue).lineStyle(StrokeStyle(lineWidth: 1))
                        if row[5].number == 1 {
                            PointMark(x: .value("Выборка", x), y: .value("Отклик", y)).symbol(.square).foregroundStyle(.red)
                        } else {
                            PointMark(x: .value("Выборка", x), y: .value("Отклик", y)).foregroundStyle(.blue)
                        }
                    }
                    RuleMark(y: .value("Средняя", center)).foregroundStyle(.green)
                    if !varies {
                        RuleMark(y: .value("Верхняя граница", upper)).foregroundStyle(.red)
                        RuleMark(y: .value("Нижняя граница", lower)).foregroundStyle(.red)
                    }
                }
                .chartXScale(domain: 0.5...(Double(table.rows.count) + 0.5))
                .chartXAxis {
                    if categorical || table.rows.count <= 24 {
                        let step = categorical ? max(1, (table.rows.count + 11) / 12) : 1
                        AxisMarks(values: stride(from: 1, through: table.rows.count, by: step).map(Double.init)) { tick in
                            AxisGridLine()
                            if let value = tick.as(Double.self), let i = Int(exactly: value), table.rows.indices.contains(i - 1) {
                                AxisValueLabel { Text(table.rows[i - 1][0].text) }
                            }
                        }
                    } else { AxisMarks() }
                }
                .chartYAxis {
                    AxisMarks(position: .leading)
                    AxisMarks(position: .trailing, values: varies ? [center] : Array(Set([lower, center, upper])).sorted()) { value in
                        if let number = value.as(Double.self) {
                            AxisValueLabel { Text(number.formatted(.number.precision(.significantDigits(1...4)))) }
                        }
                    }
                }
                .chartYScale(domain: .automatic(includesZero: false), range: .plotDimension(padding: 10))
                .chartXAxisLabel(table.headers[0]).chartYAxisLabel(table.headers[1])
                .frame(minHeight: 240).padding(.top, 8)
            }
            .accessibilityElement(children: .contain)
        }
    }
}

struct AnalysisOfMeansDialog: View {
    @Bindable var workspace: Workspace
    @Environment(\.dismiss) private var dismiss
    @State private var response = ""
    @State private var distribution = "NORMAL"
    @State private var firstFactor = ""
    @State private var secondFactor = ""
    @State private var size = ""
    @State private var alpha = "0,05"
    @State private var submitted = false
    @State private var issue: String?

    var body: some View {
        Form {
            Picker("Отклик", selection: $response) {
                Text("Выберите столбец").tag("")
                ForEach(workspace.activeSheet?.columns.filter { $0.kind == .numeric } ?? []) { Text($0.name).tag($0.id) }
            }
            Picker("Распределение данных", selection: $distribution) {
                Text("Нормальное").tag("NORMAL")
                Text("Биномиальное").tag("BINOMIAL")
                Text("Пуассона").tag("POISSON")
            }
            if distribution == "NORMAL" {
                let factors = workspace.activeSheet?.columns.filter { $0.id != response } ?? []
                Picker("Первый фактор", selection: $firstFactor) {
                    Text("Выберите столбец").tag("")
                    ForEach(factors) { Text($0.name).tag($0.id) }
                }
                Picker("Второй фактор", selection: $secondFactor) {
                    Text("Без второго фактора").tag("")
                    ForEach(factors.filter { $0.id != firstFactor }) { Text($0.name).tag($0.id) }
                }
            }
            if distribution == "BINOMIAL" { TextField("Размер каждой выборки", text: $size) }
            TextField("Уровень значимости", text: $alpha)
            if let message = issue ?? (submitted ? workspace.sessionIssue ?? workspace.error : nil) {
                Text(message).foregroundStyle(.red)
            }
            HStack {
                Spacer()
                Button("Отмена") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Выполнить", action: run).keyboardShortcut(.defaultAction)
                    .disabled(response.isEmpty || (distribution == "NORMAL" && (firstFactor.isEmpty || firstFactor == response || secondFactor == response || firstFactor == secondFactor)) || workspace.loading || workspace.sessionTask != nil)
            }
        }.padding(18).frame(width: 450)
            .onChange(of: workspace.sessionTask == nil) { _, finished in
                if submitted && finished && workspace.sessionIssue == nil && workspace.error == nil { dismiss() }
            }
    }

    private func run() {
        let n = Int(size.trimmingCharacters(in: .whitespaces))
        if distribution == "BINOMIAL" && (n ?? 0) <= 0 { issue = "Укажите целый положительный размер выборки."; return }
        guard let level = Double(alpha.replacingOccurrences(of: ",", with: ".")), level > 0, level < 1 else {
            issue = "Уровень значимости должен быть между 0 и 1."
            return
        }
        var clause = distribution
        if distribution == "BINOMIAL", let n { clause += " " + String(n) }
        if distribution == "NORMAL" { clause += " " + [firstFactor, secondFactor].filter { !$0.isEmpty }.joined(separator: " ") }
        issue = nil
        submitted = true
        workspace.runSession("ANOM \(response);\n\(clause);\nALPHA \(level).", action: AnalysisOfMeans.title)
    }
}
