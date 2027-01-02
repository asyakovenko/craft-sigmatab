import Charts
import SigmaCore
import SwiftUI

struct CapabilitySixpackView: View {
    let result: NormalCapability.Result
    let diagnostics: CapabilitySixpack.Diagnostics
    let accent: Color
    var forExport = false

    private var options: NormalCapability.Options { result.options }
    private var withinLabel: String { options.betweenWithin == nil ? "Внутри подгрупп" : "Между и внутри" }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let title = options.graphTitle, !forExport { Text(title).font(.headline) }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 280), spacing: 12, alignment: .top)], spacing: 12) {
                ForEach(diagnostics.charts) { chart in
                    ControlChartView(series: chart, accent: accent, interactive: !forExport,
                                     subgroupMeans: options.betweenWithin != nil, showsLimits: true)
                }
                if let recent = diagnostics.recent {
                    RecentCapabilityPlot(groups: recent, mean: result.mean, accent: accent,
                                         individuals: diagnostics.charts.first?.kind == .individuals)
                }
                CapabilityHistogram(result: result, accent: accent, height: 190)
                NormalProbabilityPlotView(plot: diagnostics.probability, count: result.count,
                                          title: "Нормальный вероятностный график", accent: accent, showsTest: true)
                spreadPlot
            }
            summary
        }
    }

    private struct Interval: Identifiable {
        let name: String
        let lower: Double?
        let center: Double?
        let upper: Double?
        let color: Color
        var id: String { name }
    }

    private var spreadPlot: some View {
        let half = options.tolerance / 2
        let observed = [("Общая", result.overall, Color.pink), (withinLabel, result.within, Color.indigo)]
        let intervals = observed.compactMap { name, model, color -> Interval? in
            guard let model else { return nil }
            let margin = half * model.sigma
            return Interval(name: name, lower: finite(result.mean - margin), center: result.mean,
                            upper: finite(result.mean + margin), color: color)
        } + [Interval(name: "Допуск", lower: result.plotLower, center: result.plotTarget, upper: result.plotUpper, color: .teal)]
        return VStack(alignment: .leading, spacing: 8) {
            Text("Разброс и допуск").font(.headline)
            Chart(intervals) { interval in
                let y = PlottableValue.value("Интервал", interval.name)
                if let lower = interval.lower, let upper = interval.upper {
                    RuleMark(xStart: .value("Нижняя граница", lower), xEnd: .value("Верхняя граница", upper), y: y)
                        .lineStyle(StrokeStyle(lineWidth: 3)).foregroundStyle(interval.color)
                }
                ForEach([interval.lower, interval.upper].compactMap { $0 }, id: \.self) { point in
                    PointMark(x: .value("Граница", point), y: y).symbol(.square).symbolSize(24)
                        .foregroundStyle(interval.color)
                }
                if let center = interval.center {
                    PointMark(x: .value("Центр", center), y: y).symbol(.diamond).symbolSize(58)
                        .foregroundStyle(interval.color)
                }
            }
            .chartXScale(domain: .automatic(includesZero: false))
            .chartXAxis {
                CapabilityHistogram.labels(intervals.first?.lower ?? result.mean, intervals.first?.upper ?? result.mean)
            }
            .chartYScale(domain: Array(intervals.map(\.name).reversed()))
            .chartYAxis { AxisMarks(position: .leading) }
            .chartXAxisLabel(result.lambda == nil ? "Измерение" : "После Бокса — Кокса")
            .frame(height: 190)
            .accessibilityLabel("Сравнение допуска с общей вариацией и вариацией подгрупп")
        }
        .padding(12)
        .background(.quaternary.opacity(0.32), in: RoundedRectangle(cornerRadius: 10))
    }

    private var summary: some View {
        var process = [["Наблюдения", result.count.formatted()], ["Подгруппы", result.subgroups.formatted()],
                       ["Среднее", AnalysisMetric.reportText(result.mean, precise: true)], ["Общее σ", format(result.overall?.sigma)]]
        if let components = result.components {
            process += [["σ между подгруппами", format(components.between)], ["σ внутри подгрупп", format(components.within)],
                        ["Суммарное σ", format(components.combined)]]
        } else if let within = result.within {
            process.append(["Внутригрупповое σ", format(within.sigma)])
        }
        let models = [(true, result.within), (false, result.overall)]
        var indexRows: [[String]] = [], outside: [[String]] = []
        for (within, fit) in models {
            guard let fit else { continue }
            let labels = result.labels(within: within)
            if options.benchmark { indexRows.append([labels[0], format(fit.benchmark)]) }
            else { indexRows += [[labels[0], format(fit.spread?.estimate)], [labels[3], format(fit.centered?.estimate)]] }
            outside.append([within ? withinLabel : "Общие", format(fit.expected.total.map { $0 * options.multiplier })])
        }
        if !options.benchmark, let cpm = result.cpm { indexRows.append(["Cpm", format(cpm.estimate)]) }
        outside.append(["Наблюдаемые", format(result.observed.total.map { $0 * options.multiplier })])
        return LazyVGrid(columns: [GridItem(.adaptive(minimum: forExport ? 320 : 230), spacing: 12, alignment: .topLeading)], spacing: 12) {
            AnalysisResultsTable(header: ["Данные процесса", "Значение"], rows: process, scrolls: !forExport)
            AnalysisResultsTable(header: ["Индекс", "Оценка"], rows: indexRows, scrolls: !forExport)
            AnalysisResultsTable(header: ["Вне допуска", options.units], rows: outside, scrolls: !forExport)
        }
    }

    private func finite(_ value: Double) -> Double? { value.isFinite ? value : nil }
    private func format(_ value: Double?) -> String {
        NormalCapabilityReport.display(value, digits: 6)
    }
}

struct RecentCapabilityPlot: View {
    let groups: [CapabilitySixpack.RecentGroup]
    let mean: Double
    let accent: Color
    let individuals: Bool

    var body: some View {
        let title = individuals ? "Последние наблюдения" : "Последние подгруппы"
        let first = Double(groups.first?.index ?? 1), last = Double(groups.last?.index ?? 1)
        return VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.headline)
            Chart {
                RuleMark(y: .value("Среднее", mean))
                    .foregroundStyle(.secondary).lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 4]))
                ForEach(groups) { group in
                    ForEach(group.values.indices, id: \.self) { index in
                        PointMark(x: .value("Подгруппа", group.index), y: .value("Измерение", group.values[index]))
                            .foregroundStyle(accent).symbolSize(22)
                            .accessibilityLabel(group.label ?? String(group.index))
                    }
                }
            }
            .chartXScale(domain: (first - 0.5)...(last + 0.5))
            .chartYScale(domain: .automatic(includesZero: false))
            .chartYAxis {
                let narrow = groups.allSatisfy { group in
                    group.values.allSatisfy { abs($0 - mean) < abs(mean) * 1e-7 }
                }
                ControlChartView.measurementAxis(.trailing, center: mean, narrow: narrow)
            }
            .chartXAxis { AxisMarks(values: .automatic(minimumStride: 1, desiredCount: 6), content: controlChartIndexMarks) }
            .chartXAxisLabel(individuals ? "Строка" : "Подгруппа")
            .chartYAxisLabel("Измерение")
            .frame(height: 190)
            .accessibilityLabel(title)
        }
        .padding(12)
        .background(.quaternary.opacity(0.32), in: RoundedRectangle(cornerRadius: 10))
    }
}
