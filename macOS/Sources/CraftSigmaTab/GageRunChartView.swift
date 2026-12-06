import AppKit
import Charts
import SigmaCore
import SwiftUI
import UniformTypeIdentifiers

struct GageRunChartFields: View {
    struct Form {
        var center = "", title = "", gage = "", date = "", user = "", tolerance = "", notes = ""

        func options() throws -> GageRunChart.Options {
            var options = GageRunChart.Options()
            let value = center.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: ",", with: ".")
            if !value.isEmpty {
                guard let number = Double(value), number.isFinite else {
                    throw SigmaError.invalid("Укажите число для опорной линии.")
                }
                options.historicalMean = number
            }
            options.graphTitle = title.isEmpty ? nil : title
            options.notes = ["GAGE": gage, "DATE": date, "USER": user, "GTOL": tolerance, "MISC": notes]
                .filter { !$0.value.isEmpty }
            return options
        }
    }

    @Binding var form: Form

    var body: some View {
        TextField("Опорная линия", text: $form.center, prompt: Text("По данным"))
        DisclosureGroup("Сведения об измерениях") {
            TextField("Название графика", text: $form.title)
            TextField("Средство измерения", text: $form.gage)
            TextField("Дата", text: $form.date)
            TextField("Автор", text: $form.user)
            TextField("Допуск прибора", text: $form.tolerance)
            TextField("Примечание", text: $form.notes)
        }
    }
}

struct GageRunChartView: View {
    let result: GageRunChart.Result
    let accent: Color
    let brushing: GraphBrushing?
    @State private var page = 0
    @State private var issue: String?
    @State private var brushingEnabled = false
    private static let pageSize = 12

    private var visible: ArraySlice<GageRunChart.Panel> {
        let start = page * Self.pageSize
        return result.panels[start..<min(start + Self.pageSize, result.panels.count)]
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                if result.panels.count > Self.pageSize {
                    Button("Назад", systemImage: "chevron.left") { page -= 1 }.disabled(page == 0)
                    Text("\(visible.startIndex + 1)–\(visible.endIndex) из \(result.panels.count)")
                        .font(.callout.monospacedDigit()).foregroundStyle(.secondary)
                    Button("Далее", systemImage: "chevron.right") { page += 1 }
                        .disabled(visible.endIndex == result.panels.count)
                }
                Spacer()
                Button("Сохранить PNG", action: save)
            }
            if let brushing {
                let sourceRows = IndexSet(visible.flatMap(\.series).flatMap(\.points).map(\.id))
                GraphBrushControls(brushing: brushing, sourceRows: sourceRows, active: $brushingEnabled)
            }
            if let issue { Text(issue).foregroundStyle(.red).font(.callout) }
            GageRunChartReport(result: result, panels: visible, accent: accent, brushing: brushing, brushingEnabled: brushingEnabled)
        }
    }

    @MainActor static func render(_ result: GageRunChart.Result,
                                  visible: ArraySlice<GageRunChart.Panel>? = nil) throws -> Data {
        let report = GageRunChartReport(result: result, panels: visible ?? result.panels.prefix(pageSize),
                                       accent: .blue, forExport: true)
            .padding(22).frame(width: 960).background(.white).environment(\.colorScheme, .light)
        guard let data = SessionGraphFile.raster(report, format: .png, dpi: nil) else {
            throw SigmaError.invalid("Не удалось сохранить график повторных измерений.")
        }
        return data
    }

    @MainActor private func save() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        panel.nameFieldStringValue = "GageRunChart.png"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try Self.render(result, visible: visible).write(to: url, options: .atomic)
            issue = nil
        } catch { issue = error.localizedDescription }
    }
}

private struct GageRunChartReport: View {
    let result: GageRunChart.Result
    let panels: ArraySlice<GageRunChart.Panel>
    let accent: Color
    var forExport = false
    var brushing: GraphBrushing? = nil
    var brushingEnabled = false

    private var colors: [Color] {
        let palette: [Color] = [accent, .orange, .teal, .purple, .pink, .indigo, .brown]
        return result.operators.indices.map { palette[$0 % palette.count] }
    }

    private var scale: ClosedRange<Double> {
        let lower = min(result.minimum, result.center)
        let upper = max(result.maximum, result.center)
        let pad = lower == upper ? max(abs(lower) * 0.05, 0.000001) : upper * 0.07 - lower * 0.07
        return max(-Double.greatestFiniteMagnitude, lower - pad)...min(Double.greatestFiniteMagnitude, upper + pad)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let title = result.options.graphTitle ?? (forExport ? GageRunChart.title : nil) {
                Text(title).font(forExport ? .title.bold() : .headline)
            }
            Text("Детали · \(result.panels.count)   Операторы · \(result.operators.count)   Измерения · \(result.count)")
                .font(.callout).foregroundStyle(.secondary)
            LabeledContent(result.options.historicalMean == nil ? "Опорная линия по данным" : "Заданная опорная линия",
                           value: number(result.center))
                .font(.callout.monospacedDigit())
            if result.omittedRows > 0 {
                LabeledContent("Строки с пропусками", value: result.omittedRows.formatted()).font(.callout)
            }
            if forExport && result.panels.count > panels.count {
                Text("Детали \(panels.startIndex + 1)–\(panels.endIndex) из \(result.panels.count)")
                    .font(.callout).foregroundStyle(.secondary)
            }
            ForEach([("GAGE", "Средство измерения"), ("DATE", "Дата"), ("USER", "Автор"),
                     ("GTOL", "Допуск"), ("MISC", "Примечание")], id: \.0) { key, label in
                if let note = result.options.notes[key] { LabeledContent(label, value: note).font(.callout) }
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 216), spacing: 10, alignment: .top)],
                      alignment: .leading, spacing: 10) {
                ForEach(panels) { panel in chart(panel) }
            }
        }
    }

    private func chart(_ panel: GageRunChart.Panel) -> some View {
        let indexes = Array(result.operators.indices)
        // Swift Charts needs categorical values for the operator symbol scale.
        let seriesKeys = indexes.map { String($0) }
        let tickStep = max(1, (indexes.count + 5) / 6)
        let ticks = stride(from: 0, to: indexes.count, by: tickStep).map { Double($0) + 0.5 }
        return VStack(alignment: .leading, spacing: 7) {
            Text("Деталь \(panel.id.text)").font(.headline)
            Chart {
                RuleMark(y: .value("Опорная линия", result.center))
                    .foregroundStyle(.secondary).lineStyle(.init(lineWidth: 1, dash: [4, 3]))
                ForEach(panel.series) { series in
                    ForEach(Array(series.points.enumerated()), id: \.element.id) { index, point in
                        let x = trialPosition(operatorID: series.id, index: index)
                        LineMark(x: .value("Повтор", x), y: .value("Измерение", point.value),
                                 series: .value("Оператор", seriesKeys[series.id]))
                            .foregroundStyle(by: .value("Оператор", seriesKeys[series.id]))
                        PointMark(x: .value("Повтор", x), y: .value("Измерение", point.value))
                            .foregroundStyle(by: .value("Оператор", seriesKeys[series.id]))
                            .symbol(by: .value("Оператор", seriesKeys[series.id]))
                            .symbolSize(22)
                            .accessibilityLabel("Оператор \(result.operators[series.id].text), повтор \(number(point.trial)), строка \(point.id)")
                        if brushing?.rows.contains(point.id) == true {
                            PointMark(x: .value("Повтор", x), y: .value("Измерение", point.value))
                                .symbol { Circle().strokeBorder(Color.orange, lineWidth: 2).frame(width: 12, height: 12) }
                                .accessibilityHidden(true)
                        }
                    }
                }
            }
            .chartForegroundStyleScale(domain: seriesKeys, range: colors)
            .chartLegend(.hidden)
            .chartXScale(domain: 0...Double(result.operators.count))
            .chartYScale(domain: scale)
            .chartXAxis {
                AxisMarks(values: ticks) { tick in
                    if let value = tick.as(Double.self) {
                        AxisTick()
                        AxisValueLabel(centered: false, anchor: .top, collisionResolution: .disabled) {
                            Text(result.operators[Int(value)].text).lineLimit(1).font(.caption)
                        }
                    }
                }
            }
            .chartYAxis { AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) }
            .chartOverlay { proxy in
                if brushingEnabled, let brushing {
                    GeometryReader { geometry in
                        if let anchor = proxy.plotFrame {
                            let frame = geometry[anchor]
                            GraphBrushOverlay(frame: frame, points: {
                                panel.series.flatMap { series in
                                    series.points.enumerated().compactMap { index, point -> (Int, CGPoint)? in
                                        let x = trialPosition(operatorID: series.id, index: index)
                                        guard let position = proxy.position(for: (x: x, y: point.value)) else { return nil }
                                        return (point.id, CGPoint(x: frame.minX + position.x, y: frame.minY + position.y))
                                    }
                                }
                            }, update: brushing.update)
                        }
                    }
                }
            }
            .frame(height: 134)
            .accessibilityLabel("Измерения по операторам для детали \(panel.id.text)")
        }
        .padding(10).background(.quaternary.opacity(0.28), in: RoundedRectangle(cornerRadius: 10))
    }

    private func trialPosition(operatorID: Int, index: Int) -> Double {
        Double(operatorID) + 0.09 + 0.82 * (Double(index) + 0.5) / Double(result.maxTrials)
    }

    private func number(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(0...9)))
    }
}
