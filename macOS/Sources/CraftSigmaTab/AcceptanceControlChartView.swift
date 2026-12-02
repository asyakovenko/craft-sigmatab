import Charts
import SwiftUI
import SigmaCore

struct AcceptanceControlChartView: View {
    let table: MinitabProjectTable

    private struct Point: Identifiable {
        let id: Int, segment: Int
        let value: Double, lower: Double?, center: Double, upper: Double?, tests: String?
    }

    var body: some View {
        var segment = 0
        let points = table.rows.compactMap { row -> Point? in
            guard row.count == 7, let number = row[0].number, let index = Int(exactly: number),
                  let value = row[1].number, let center = row[3].number else { segment += 1; return nil }
            return Point(id: index, segment: segment, value: value, lower: row[2].number, center: center, upper: row[4].number,
                         tests: row[5] == .missing ? nil : row[5].text)
        }
        let signals = points.filter { $0.tests != nil }
        return VStack(alignment: .leading, spacing: 3) {
            Text(table.title ?? "").font(.headline)
            Chart {
                ForEach(points) { p in
                    if let lower = p.lower {
                        LineMark(x: .value("Номер",p.id), y: .value("LCL",lower), series: .value("Линия","LCL-\(p.segment)"))
                            .foregroundStyle(.red).lineStyle(.init(lineWidth: 1))
                    }
                    if let upper = p.upper {
                        LineMark(x: .value("Номер",p.id), y: .value("UCL",upper), series: .value("Линия","UCL-\(p.segment)"))
                            .foregroundStyle(.red).lineStyle(.init(lineWidth: 1))
                    }
                    LineMark(x: .value("Номер",p.id), y: .value("CL",p.center), series: .value("Линия","CL-\(p.segment)"))
                        .foregroundStyle(.green).lineStyle(.init(lineWidth: 1))
                    LineMark(x: .value("Номер",p.id), y: .value("Значение",p.value), series: .value("Линия","Данные-\(p.segment)"))
                        .foregroundStyle(.blue).lineStyle(.init(lineWidth: 1))
                    PointMark(x: .value("Номер",p.id), y: .value("Значение",p.value))
                        .foregroundStyle(p.tests == nil ? Color.blue : Color.red)
                        .symbol(p.tests == nil ? .circle : .square).symbolSize(p.tests == nil ? 12 : 26)
                }
            }
            .chartYScale(domain: .automatic(includesZero: false)).chartYAxis { AxisMarks(position: .leading) }
            .frame(height: 120)
            if let last = points.last {
                HStack {
                    if let l = last.lower { Text("LCL " + l.formatted(.number.precision(.fractionLength(0...5)))) }
                    Text("CL " + last.center.formatted(.number.precision(.fractionLength(0...5))))
                    if let u = last.upper { Text("UCL " + u.formatted(.number.precision(.fractionLength(0...5)))) }
                }.font(.caption).monospacedDigit()
            }
            if !signals.isEmpty {
                DisclosureGroup("Сигнальные точки (\(signals.count))") {
                    Text(signals.map { String($0.id) + " (" + ($0.tests ?? "") + ")" }.joined(separator: ", "))
                        .font(.caption).textSelection(.enabled)
                }
            }
        }
    }
}

struct AcceptanceControlChartDialog: View {
    let kind: AcceptanceControlChart.Kind
    @Bindable var workspace: Workspace
    @Environment(\.dismiss) private var dismiss
    @State private var selected = Set<String>()
    @State private var across = false
    @State private var indicator = ""
    @State private var size = ""
    @State private var lower = ""
    @State private var upper = ""
    @State private var percent = ""
    @State private var probability = "0,99"
    @State private var submitted = false

    private func number(_ value: String) -> Double? {
        Double(value.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: "."))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let sheet = workspace.activeSheet {
                if !kind.individual {
                    Picker("Наблюдения", selection: $across) {
                        Text("Все наблюдения в одном столбце").tag(false)
                        Text("Подгруппы по строкам").tag(true)
                    }
                }
                Text("Переменные").font(.headline)
                ScrollView {
                    VStack(alignment: .leading) {
                        ForEach(sheet.columns.filter { $0.kind == .numeric }) { c in
                            Toggle(c.name, isOn: Binding(get: { selected.contains(c.id) }, set: { on in
                                if on { selected.insert(c.id) } else { selected.remove(c.id) }
                            }))
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }
                if !kind.individual && !across {
                    Picker("Подгруппы", selection: $indicator) {
                        Text("Постоянный размер").tag("")
                        ForEach(sheet.columns) { c in Text(c.name).tag(c.id) }
                    }
                    if indicator.isEmpty { TextField("Размер подгруппы", text: $size) }
                }
                Grid(alignment: .leading) {
                    GridRow { Text("Нижний допуск"); TextField("Нижний допуск", text: $lower) }
                    GridRow { Text("Верхний допуск"); TextField("Верхний допуск", text: $upper) }
                    GridRow { Text("Допустимый процент за каждой границей"); TextField("Процент", text: $percent) }
                    GridRow { Text("Вероятность вмешательства"); TextField("Вероятность", text: $probability) }
                }
                if submitted, let issue = workspace.sessionIssue ?? workspace.error { Text(issue).foregroundStyle(.red) }
                let validLimits = (!lower.isEmpty || !upper.isEmpty) && (lower.isEmpty || number(lower)?.isFinite == true)
                    && (upper.isEmpty || number(upper)?.isFinite == true)
                HStack {
                    Spacer()
                    Button("Отмена") { dismiss() }
                    Button("Построить") {
                        let ids = sheet.columns.filter { selected.contains($0.id) }.map(\.id).joined(separator: " ")
                        var main = kind.rawValue + (across ? ";\nRSUB " : " ") + ids
                        if !kind.individual && !across { main += " " + (indicator.isEmpty ? size : indicator) }
                        var clauses = [main]
                        for (key,input) in [("LSPEC",lower),("USPEC",upper),("POSPEC",percent),("PAINTERVENTION",probability)] {
                            if let value = number(input) { clauses.append(key + " " + String(value)) }
                        }
                        submitted = true
                        workspace.runSession(clauses.joined(separator: ";\n") + ".", action: kind.title)
                    }.keyboardShortcut(.defaultAction)
                        .disabled(selected.isEmpty || !validLimits || number(percent)?.isFinite != true || number(probability)?.isFinite != true
                            || (!kind.individual && (across ? selected.count < 2 : indicator.isEmpty && (Int(size) ?? 0) < 2))
                            || workspace.loading || workspace.sessionTask != nil)
                }
            }
        }.padding(18).onChange(of: workspace.sessionTask == nil) { _, finished in
            if submitted && finished && workspace.sessionIssue == nil && workspace.error == nil { dismiss() }
        }
    }
}
