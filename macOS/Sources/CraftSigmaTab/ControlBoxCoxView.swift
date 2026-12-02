import SwiftUI
import Charts
import SigmaCore

struct ControlBoxCoxView: View {
    let table: MinitabProjectTable
    let summary: MinitabProjectTable

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            profile
            VStack(alignment: .leading, spacing: 6) {
                Text("Оценка параметра").font(.caption.bold())
                Grid(alignment: .leading, horizontalSpacing: 8, verticalSpacing: 4) {
                    ForEach(summary.rows.indices, id: \.self) { i in
                        let row = summary.rows[i]
                        if row.count == 2, case .text(let label) = row[0], let value = row[1].number {
                            GridRow {
                                Text(label)
                                Text(value.formatted(.number.precision(.fractionLength(2)))).monospacedDigit()
                            }
                        }
                    }
                }.font(.caption)
            }
        }
    }

    private var profile: some View {
        Chart {
            ForEach(table.rows.indices, id: \.self) { i in
                let row = table.rows[i]
                if row.count == 2, let x = row[0].number, let y = row[1].number {
                    LineMark(x: .value("λ", x), y: .value("σ", y))
                    PointMark(x: .value("λ", x), y: .value("σ", y)).symbolSize(12)
                }
            }
            ForEach(summary.rows.indices, id: \.self) { i in
                let row = summary.rows[i]
                if row.count == 2, case .text(let name) = row[0], let value = row[1].number {
                    if name == "Предел σ" {
                        RuleMark(y: .value("Предел", value)).foregroundStyle(.secondary).lineStyle(.init(dash: [4]))
                    } else if name.contains("граница") {
                        RuleMark(x: .value(name, value)).foregroundStyle(.secondary).lineStyle(.init(dash: [4]))
                    }
                }
            }
        }.chartYScale(domain: .automatic(includesZero: false)).chartYAxis { AxisMarks(position: .leading) }
            .chartXAxisLabel("λ").chartYAxisLabel("Стандартное отклонение").frame(height: 220)
    }
}

struct ControlBoxCoxDialog: View {
    @Bindable var workspace: Workspace
    @Environment(\.dismiss) private var dismiss
    @State private var selected = Set<String>()
    @State private var across = false
    @State private var subgroup = "1"
    @State private var lambda = ""
    @State private var storage = ""
    @State private var submitted = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let sheet = workspace.activeSheet {
                Picker("Наблюдения", selection: $across) {
                    Text("В столбцах").tag(false)
                    Text("Подгруппы по строкам").tag(true)
                }
                ScrollView {
                    VStack(alignment: .leading) {
                        ForEach(sheet.columns.filter { $0.kind == .numeric }) { c in
                            Toggle(c.name, isOn: Binding(get: { selected.contains(c.id) }, set: { on in
                                if on { selected.insert(c.id) } else { selected.remove(c.id) }
                            }))
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }
                if !across { TextField("Размер подгруппы или номер столбца (C1)", text: $subgroup) }
                TextField("Заданное λ (пусто для оценки)", text: $lambda)
                TextField("Сохранить в столбцы (например, C3 C4)", text: $storage)
                let ids = sheet.columns.filter { selected.contains($0.id) }.map(\.id)
                let targets = storage.uppercased().split(whereSeparator: \.isWhitespace).map(String.init)
                let validTargets = targets.allSatisfy { $0.range(of: "^C[1-9][0-9]*$", options: .regularExpression) != nil }
                let group = subgroup.uppercased()
                let validGroup = across || Int(group).map { $0 > 0 } == true || sheet.columns.contains { $0.id == group }
                let fixed = Double(lambda.replacingOccurrences(of: ",", with: "."))
                if submitted, let issue = workspace.sessionIssue ?? workspace.error { Text(issue).foregroundStyle(.red) }
                HStack {
                    Spacer()
                    Button("Отмена") { dismiss() }
                    Button("Построить") {
                        let vars = ids.joined(separator: " ")
                        var command = across ? "BOXCOX;\nRSUB " + vars : "BOXCOX " + vars + " " + group
                        if let fixed { command += ";\nLAMBDA " + String(fixed) }
                        if !targets.isEmpty { command += ";\nSTORE " + targets.joined(separator: " ") }
                        submitted = true
                        workspace.runSession(command + ".", action: ControlBoxCox.title)
                    }.keyboardShortcut(.defaultAction)
                        .disabled(ids.isEmpty || !validGroup || !validTargets || (!targets.isEmpty && targets.count != ids.count)
                                  || (!lambda.isEmpty && (fixed.map { (-5...5).contains($0) } != true || targets.isEmpty))
                                  || workspace.loading || workspace.sessionTask != nil)
                }
            }
        }.padding(18).onChange(of: workspace.sessionTask == nil) { _, finished in
            if submitted && finished && workspace.sessionIssue == nil && workspace.error == nil { dismiss() }
        }
    }
}
