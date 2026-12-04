import Charts
import SigmaCore
import SwiftUI

struct PoissonGoodnessView: View {
    let table: MinitabProjectTable
    let command: [String]

    var body: some View {
        let flags = Set(command.flatMap { $0.components(separatedBy: .newlines) }.map {
            $0.trimmingCharacters(in: .whitespaces).prefix(while: \.isLetter).uppercased()
        })
        let rows = table.rows.filter { $0.count == 5 }
        if flags.contains("GBAR") {
            Text(PoissonGoodness.countsTitle).font(.headline)
            Chart {
                ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                    ForEach(2...3, id: \.self) { index in
                        if let value = row[index].number {
                            BarMark(x: .value("Категория", row[0].text), y: .value("Частота", value))
                                .foregroundStyle(by: .value("Ряд", table.headers[index]))
                                .position(by: .value("Ряд", table.headers[index]))
                        }
                    }
                }
            }.frame(height: 185)
        }
        if flags.contains("GCHISQ") || flags.contains("GCHI") {
            let ordered = flags.contains("PARETO") || flags.contains("PARE")
                ? rows.sorted { ($0[4].number ?? 0) > ($1[4].number ?? 0) } : rows
            Text("Вклад категорий в χ²").font(.headline)
            Chart {
                ForEach(Array(ordered.enumerated()), id: \.offset) { _, row in
                    if let value = row[4].number {
                        BarMark(x: .value("Категория", row[0].text), y: .value("Вклад в χ²", value))
                    }
                }
            }.frame(height: 185)
        }
    }
}

struct PoissonGoodnessDialog: View {
    @Bindable var workspace: Workspace
    @Environment(\.dismiss) private var dismiss
    private struct Form: Codable, Equatable {
        var variable = ""
        var frequency = ""
        var fixedMean = false
        var mean = 1.0
        var showCounts = true
        var showContributions = true
        var ordered = true
    }
    @State private var form = Form()
    @State private var submitted = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let sheet = workspace.activeSheet {
                let numbers = sheet.columns.filter { $0.kind == .numeric }
                Picker("Переменная", selection: $form.variable) {
                    Text("Выберите столбец").tag("")
                    ForEach(numbers) { Text($0.name).tag($0.id) }
                }
                Picker("Столбец частот", selection: $form.frequency) {
                    Text("Каждая строка — одно наблюдение").tag("")
                    ForEach(numbers) { Text($0.name).tag($0.id) }
                }
                Toggle("Задать среднее распределения", isOn: $form.fixedMean)
                if form.fixedMean { TextField("Среднее", value: $form.mean, format: .number) }
                Toggle("График наблюдаемых и ожидаемых частот", isOn: $form.showCounts)
                Toggle("График вкладов в χ²", isOn: $form.showContributions)
                if form.showContributions { Toggle("По убыванию вклада", isOn: $form.ordered) }
                if submitted, let issue = workspace.sessionIssue ?? workspace.error { Text(issue).foregroundStyle(.red) }
                HStack {
                    Spacer()
                    Button("Отмена") { dismiss() }
                    Button("Рассчитать") {
                        var lines = ["PGOODNESS " + form.variable, "RTABLE"]
                        if !form.frequency.isEmpty { lines.append("FREQUENCY " + form.frequency) }
                        if form.fixedMean { lines.append("MEAN " + String(form.mean)) }
                        if form.showCounts { lines.append("GBAR") }
                        if form.showContributions {
                            lines.append("GCHISQ")
                            if form.ordered { lines.append("PARETO") }
                        }
                        workspace.runSession(lines.joined(separator: ";\n") + ".", action: PoissonGoodness.title)
                        submitted = true
                    }.keyboardShortcut(.defaultAction)
                    .disabled(form.variable.isEmpty || (form.fixedMean && form.mean <= 0) || workspace.loading || workspace.sessionTask != nil)
                }
            }
        }
        .padding(18)
        .frame(minWidth: 420)
        .rememberDialog("poisson-goodness", workspace: workspace, form: $form) { form, sheet in
            let numbers = sheet.columns.filter { $0.kind == .numeric }.map(\.id)
            if !numbers.contains(form.variable) { form.variable = numbers.first ?? "" }
            if !numbers.contains(form.frequency) { form.frequency = "" }
        }
        .onChange(of: workspace.sessionTask == nil) { _, finished in
            if submitted && finished && workspace.sessionIssue == nil && workspace.error == nil { dismiss() }
        }
    }
}
