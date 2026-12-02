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
    @State private var variable = ""
    @State private var frequency = ""
    @State private var fixedMean = false
    @State private var mean = 1.0
    @State private var showCounts = false
    @State private var showContributions = false
    @State private var ordered = false
    @State private var submitted = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let sheet = workspace.activeSheet {
                let numbers = sheet.columns.filter { $0.kind == .numeric }
                Picker("Переменная", selection: $variable) {
                    Text("Выберите столбец").tag("")
                    ForEach(numbers) { Text($0.name).tag($0.id) }
                }
                Picker("Столбец частот", selection: $frequency) {
                    Text("Каждая строка — одно наблюдение").tag("")
                    ForEach(numbers) { Text($0.name).tag($0.id) }
                }
                Toggle("Задать среднее распределения", isOn: $fixedMean)
                if fixedMean { TextField("Среднее", value: $mean, format: .number) }
                Toggle("График наблюдаемых и ожидаемых частот", isOn: $showCounts)
                Toggle("График вкладов в χ²", isOn: $showContributions)
                if showContributions { Toggle("По убыванию вклада", isOn: $ordered) }
                if submitted, let issue = workspace.sessionIssue ?? workspace.error { Text(issue).foregroundStyle(.red) }
                HStack {
                    Spacer()
                    Button("Отмена") { dismiss() }
                    Button("Рассчитать") {
                        var lines = ["PGOODNESS " + variable, "RTABLE"]
                        if !frequency.isEmpty { lines.append("FREQUENCY " + frequency) }
                        if fixedMean { lines.append("MEAN " + String(mean)) }
                        if showCounts { lines.append("GBAR") }
                        if showContributions {
                            lines.append("GCHISQ")
                            if ordered { lines.append("PARETO") }
                        }
                        workspace.runSession(lines.joined(separator: ";\n") + ".", action: PoissonGoodness.title)
                        submitted = true
                    }.keyboardShortcut(.defaultAction)
                    .disabled(variable.isEmpty || (fixedMean && mean <= 0) || workspace.loading || workspace.sessionTask != nil)
                }
                .onAppear { if variable.isEmpty { variable = numbers.first?.id ?? "" } }
            }
        }
        .padding(18)
        .frame(minWidth: 420)
        .onChange(of: workspace.sessionTask == nil) { _, finished in
            if submitted && finished && workspace.sessionIssue == nil && workspace.error == nil { dismiss() }
        }
    }
}
