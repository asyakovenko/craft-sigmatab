import Charts
import SigmaCore
import SwiftUI

struct GraphicalSummaryView: View {
    let histogram: FittedHistogram
    let statistics: MinitabProjectTable
    let box: MinitabProjectTable
    let intervals: MinitabProjectTable

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .top, spacing: 18) {
                charts.frame(minWidth: 265)
                numbers.frame(minWidth: 310, alignment: .leading)
            }
            VStack(alignment: .leading, spacing: 12) {
                charts
                numbers
            }
        }
    }

    private var numbers: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(0..<2, id: \.self) { i in
                let table = i == 0 ? statistics : intervals
                Text(i == 0 ? "Описательная статистика" : "Доверительные интервалы · " + (table.title ?? "")).font(.headline)
                AnalysisResultsTable(header: table.headers, rows: table.rows.map { row in
                    row.map { cell in
                        cell.number?.formatted(.number.grouping(.never).precision(.significantDigits(1...7))) ?? cell.text
                    }
                }, scrolls: false)
            }
        }
    }

    @ViewBuilder private var charts: some View {
        VStack(alignment: .leading, spacing: 5) {
            FittedHistogramView(plot: histogram, compact: true)
            boxAndIntervals
        }
    }

    @ViewBuilder private var boxAndIntervals: some View {
        if let first = box.rows.first, first.count == 6,
           let low = first[0].number, let q1 = first[1].number, let median = first[2].number,
           let q3 = first[3].number, let high = first[4].number {
            Text("Диаграмма размаха").font(.headline)
            Chart {
                RuleMark(xStart: .value("Нижний ус", low), xEnd: .value("Верхний ус", high), y: .value("Ряд", 0))
                BarMark(xStart: .value("Q1", q1), xEnd: .value("Q3", q3), y: .value("Ряд", 0), height: 16)
                    .foregroundStyle(Color.accentColor.opacity(0.65))
                ForEach(Array([low, median, high].enumerated()), id: \.offset) { _, value in
                    PointMark(x: .value("Значение", value), y: .value("Ряд", 0))
                        .symbol { Rectangle().frame(width: 1, height: 16) }
                }
                ForEach(Array(box.rows.dropFirst().enumerated()), id: \.offset) { _, row in
                    if let value = row.last?.number {
                        PointMark(x: .value("Выброс", value), y: .value("Ряд", 0))
                    }
                }
            }
            .chartYAxis(.hidden)
            .chartXScale(domain: histogram.range)
            .frame(height: 68)
            Text("Доверительные интервалы · " + (intervals.title ?? "")).font(.headline)
            Chart {
                ForEach(Array(intervals.rows.prefix(2).enumerated()), id: \.offset) { _, row in
                    if row.count == 4, let center = row[1].number, let lower = row[2].number, let upper = row[3].number {
                        RuleMark(xStart: .value("Нижняя граница", lower), xEnd: .value("Верхняя граница", upper),
                                 y: .value("Показатель", row[0].text))
                        PointMark(x: .value("Оценка", center), y: .value("Показатель", row[0].text))
                    }
                }
            }
            .chartXScale(domain: .automatic(includesZero: false))
            .frame(height: 90)
        }
    }
}

struct GraphicalSummaryDialog: View {
    @Bindable var workspace: Workspace
    @Environment(\.dismiss) private var dismiss
    @State private var variables = Set<String>()
    @State private var groups = Set<String>()
    @State private var confidence = 95.0
    @State private var submitted = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let sheet = workspace.activeSheet {
                Text(sheet.name).font(.subheadline)
                ScrollView {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Переменные").font(.headline)
                        ForEach(sheet.columns.filter { $0.kind == .numeric }) { col in
                            Toggle(col.name, isOn: selection(col.id, in: $variables)).disabled(groups.contains(col.id))
                        }
                        DisclosureGroup("Группировка") {
                            ForEach(sheet.columns) { col in
                                Toggle(col.name, isOn: selection(col.id, in: $groups)).disabled(variables.contains(col.id))
                            }
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }
                TextField("Уровень доверия, %", value: $confidence, format: .number)
                if submitted, let issue = workspace.sessionIssue ?? workspace.error {
                    Text(issue).foregroundStyle(.red)
                }
                HStack {
                    Spacer()
                    Button("Отмена") { dismiss() }
                    Button("Построить") {
                        func ids(_ selected: Set<String>) -> String {
                            sheet.columns.filter { selected.contains($0.id) }.map(\.id).joined(separator: " ")
                        }
                        var lines = ["GSUMMARY " + ids(variables)]
                        if !groups.isEmpty { lines.append("BY " + ids(groups)) }
                        lines.append("CONFIDENCE " + String(confidence))
                        workspace.runSession(lines.joined(separator: ";\n") + ".", action: GraphicalSummary.title)
                        submitted = true
                    }.keyboardShortcut(.defaultAction)
                    .disabled(variables.isEmpty || confidence <= 0 || confidence >= 100 || workspace.sessionTask != nil || workspace.loading)
                }
            }
        }
        .padding(18)
        .frame(minWidth: 370, minHeight: 320)
        .onChange(of: workspace.sessionTask == nil) { _, finished in
            if submitted && finished && workspace.sessionIssue == nil && workspace.error == nil { dismiss() }
        }
    }

    private func selection(_ id: String, in values: Binding<Set<String>>) -> Binding<Bool> {
        Binding(get: { values.wrappedValue.contains(id) }, set: { enabled in
            if enabled { values.wrappedValue.insert(id) } else { values.wrappedValue.remove(id) }
        })
    }
}
