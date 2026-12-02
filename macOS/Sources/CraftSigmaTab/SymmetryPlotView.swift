import Charts
import SigmaCore
import SwiftUI

struct SymmetryPlotView: View {
    let distances: MinitabProjectTable
    let histogram: MinitabProjectTable

    var body: some View {
        let points = distances.rows.compactMap { row -> (Double, Double)? in
            guard row.count == 2, let x = row[0].number, let y = row[1].number else { return nil }
            return (x, y)
        }
        let maxDistance = points.reduce(0.0) { max($0, $1.0, $1.1) }
        let upper = maxDistance > 0 ? maxDistance : 1.0
        HStack(alignment: .top, spacing: 12) {
            Chart {
                ForEach([0.0, upper], id: \.self) { value in
                    LineMark(x: .value("Выше медианы", value), y: .value("Ниже медианы", value))
                        .foregroundStyle(Color(red: 0.50, green: 0.12, blue: 0.15)).lineStyle(StrokeStyle(lineWidth: 1.6))
                }
                ForEach(points.indices, id: \.self) { i in
                    PointMark(x: .value("Выше медианы", points[i].0), y: .value("Ниже медианы", points[i].1))
                        .symbolSize(16)
                }
            }
            .chartXScale(domain: 0...upper).chartYScale(domain: 0...upper)
            .chartXAxisLabel("Расстояние выше медианы")
            .chartYAxis { AxisMarks(position: .leading) }
            .chartYAxisLabel("Расстояние ниже медианы", position: .leading)
            .aspectRatio(1.27, contentMode: .fit)
            VStack(alignment: .leading) {
                Text("Гистограмма").font(.caption)
                Chart {
                    ForEach(histogram.rows.indices, id: \.self) { i in
                        let row = histogram.rows[i]
                        if row.count == 3, let lo = row[0].number, let hi = row[1].number, let n = row[2].number {
                            RectangleMark(xStart: .value("От", lo), xEnd: .value("До", hi),
                                          yStart: .value("Основание", 0), yEnd: .value("Частота", n))
                                .foregroundStyle(Color.accentColor.opacity(0.65))
                        }
                    }
                }
                .chartXScale(domain: .automatic(includesZero: false))
                .frame(height: 90)
            }.frame(width: 145)
        }.frame(maxWidth: .infinity, maxHeight: 280, alignment: .leading)
    }
}

struct SymmetryPlotDialog: View {
    @Bindable var workspace: Workspace
    @Environment(\.dismiss) private var dismiss
    @State private var columns = Set<String>()
    @State private var title = ""
    @State private var submitted = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let sheet = workspace.activeSheet {
                Text("Переменные").font(.headline)
                ScrollView {
                    VStack(alignment: .leading) {
                        ForEach(sheet.columns.filter { $0.kind == .numeric }) { column in
                            Toggle(column.name, isOn: Binding(get: { columns.contains(column.id) }, set: { selected in
                                if selected { columns.insert(column.id) } else { columns.remove(column.id) }
                            }))
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }
                TextField("Заголовок графика", text: $title)
                if submitted, let issue = workspace.sessionIssue ?? workspace.error { Text(issue).foregroundStyle(.red) }
                HStack {
                    Spacer()
                    Button("Отмена") { dismiss() }
                    Button("Построить") {
                        let ids = sheet.columns.filter { columns.contains($0.id) }.map(\.id)
                        var command = "SYMPLOT " + ids.joined(separator: " ")
                        if !title.isEmpty { command += ";\nTITLE \"" + title.replacingOccurrences(of: "\"", with: "\"\"") + "\"" }
                        workspace.runSession(command + ".", action: SymmetryPlot.title)
                        submitted = true
                    }.keyboardShortcut(.defaultAction)
                    .disabled(columns.isEmpty || workspace.loading || workspace.sessionTask != nil)
                }
            }
        }.padding(18)
        .onChange(of: workspace.sessionTask == nil) { _, finished in
            if submitted && finished && workspace.sessionIssue == nil && workspace.error == nil { dismiss() }
        }
    }
}
