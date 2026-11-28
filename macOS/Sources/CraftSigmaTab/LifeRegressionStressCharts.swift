import Charts
import SigmaCore
import SwiftUI

struct LifeRegressionStressCharts: View {
    let result: LifeRegression.Result
    let plots: LifeRegression.AccelerationPlots
    var exporting = false

    private var logarithmic: Bool { LifeRegression.logTime(result.options.distribution) }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            ForEach(plots.relation.indices, id: \.self) { i in
                relation(plots.relation[i])
            }
            if !plots.fitted.isEmpty { probability(.fitted, series: plots.fitted) }
            if !plots.individual.isEmpty { probability(.individual, series: plots.individual) }
        }
    }

    private func relation(_ plot: LifeRegression.RelationPlot) -> some View {
        let axis = result.predictors[plot.axis].name
        let details = profileLabel(plot.profile)
        let values = plot.curves.flatMap(\.points)
        let xs = values.map(\.at) + plot.failures.map(\.stress)
        let ys = values.flatMap { times($0.estimate) } + plot.failures.map { time($0.time) }
        return VStack(alignment: .leading, spacing: 8) {
            Text(LifeRegression.StressGraph.relation.title + " · " + axis).font(.subheadline.weight(.semibold))
            if !details.isEmpty { Text(details).font(.callout).foregroundStyle(.secondary) }
            Chart {
                if let design = plot.design {
                    RuleMark(x: .value("Проектная нагрузка", design))
                        .foregroundStyle(.secondary)
                        .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 3]))
                        .accessibilityLabel("Проектная нагрузка \(number(design))")
                }
                ForEach(plot.curves.indices, id: \.self) { i in
                    relationCurve(plot.curves[i], axis: axis)
                }
                ForEach(plot.failures.indices, id: \.self) { i in
                    let event = plot.failures[i]
                    PointMark(x: .value(axis, event.stress), y: .value("Время отказа", time(event.time)))
                        .foregroundStyle(Color.primary.opacity(0.72))
                        .accessibilityLabel("Отказ, \(number(event.time)), наблюдений \(event.frequency)")
                }
            }
            .chartXScale(domain: domain(xs))
            .chartYScale(domain: domain(ys))
            .chartYAxis {
                AxisMarks(values: .automatic(desiredCount: 6)) { tick in
                    AxisGridLine()
                    AxisTick()
                    AxisValueLabel {
                        if let value = tick.as(Double.self) { Text(number(unscale(value))) }
                    }
                }
            }
            .chartXAxisLabel(axis)
            .chartYAxisLabel("Срок службы")
            .chartLegend(position: .bottom, alignment: .leading)
            .frame(height: 300)
        }
    }

    @ChartContentBuilder private func relationCurve(_ curve: LifeRegression.RelationCurve, axis: String) -> some ChartContent {
        let label = "P" + number(curve.percent)
        ForEach(curve.points.indices, id: \.self) { i in
            let point = curve.points[i]
            if let lower = point.estimate.lower, let upper = point.estimate.upper,
               !logarithmic || lower > 0 && upper > 0 {
                AreaMark(x: .value(axis, point.at), yStart: .value("Нижняя", time(lower)),
                         yEnd: .value("Верхняя", time(upper)), series: .value("Ряд", label))
                    .foregroundStyle(Color.accentColor.opacity(0.13))
            } else {
                if let lower = point.estimate.lower, !logarithmic || lower > 0 {
                    LineMark(x: .value(axis, point.at), y: .value("Нижняя", time(lower)), series: .value("Ряд", label + " нижняя"))
                        .foregroundStyle(Color.accentColor.opacity(0.40))
                        .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 3]))
                }
                if let upper = point.estimate.upper, !logarithmic || upper > 0 {
                    LineMark(x: .value(axis, point.at), y: .value("Верхняя", time(upper)), series: .value("Ряд", label + " верхняя"))
                        .foregroundStyle(Color.accentColor.opacity(0.40))
                        .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 3]))
                }
            }
            LineMark(x: .value(axis, point.at), y: .value("Срок службы", time(point.estimate.value)), series: .value("Ряд", label))
                .foregroundStyle(by: .value("Процентиль", label))
                .lineStyle(StrokeStyle(lineWidth: 2))
        }
    }

    private func probability(_ graph: LifeRegression.StressGraph, series: [LifeRegression.ProbabilitySeries]) -> some View {
        let ticks = [0.01, 0.02, 0.05, 0.10, 0.20, 0.35, 0.50, 0.70, 0.90, 0.99]
        let plotted = ticks.map(probability)
        let xs = series.flatMap { $0.curve.flatMap { times($0.estimate) } + $0.observed.map { time($0.time) } }
        let yDomain = domain(plotted + series.flatMap { $0.observed.map { probability($0.probability) } })
        return VStack(alignment: .leading, spacing: 8) {
            Text(graph.title).font(.subheadline.weight(.semibold))
            Chart {
                ForEach(series.indices, id: \.self) { i in
                    probabilityCurve(series[i])
                }
            }
            .chartXScale(domain: domain(xs))
            .chartYScale(domain: yDomain)
            .chartXAxis {
                AxisMarks(values: .automatic(desiredCount: 6)) { tick in
                    AxisGridLine()
                    AxisTick()
                    AxisValueLabel {
                        if let value = tick.as(Double.self) { Text(number(unscale(value))) }
                    }
                }
            }
            .chartYAxis {
                AxisMarks(values: plotted) { tick in
                    AxisGridLine()
                    AxisTick()
                    AxisValueLabel {
                        if let value = tick.as(Double.self), let i = plotted.firstIndex(of: value) {
                            Text(ticks[i].formatted(.percent))
                        }
                    }
                }
            }
            .chartXAxisLabel("Время до отказа")
            .chartYAxisLabel("Доля отказавших")
            .chartLegend(position: .bottom, alignment: .leading)
            .frame(height: 330)
            if result.options.brief > 0 { parameters(series) }
            ForEach(series.indices, id: \.self) { i in
                if let issue = series[i].issue {
                    Text(profileLabel(series[i].profile) + " · " + issue)
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }

    @ChartContentBuilder private func probabilityCurve(_ series: LifeRegression.ProbabilitySeries) -> some ChartContent {
        let caption = profileLabel(series.profile)
        let label = series.atDesign ? "Проект · " + caption : caption
        ForEach(series.curve.indices, id: \.self) { i in
            let point = series.curve[i]
            let y = probability(point.at)
            if let lower = point.estimate.lower, !logarithmic || lower > 0 {
                LineMark(x: .value("Нижняя", time(lower)), y: .value("Доля отказавших", y), series: .value("Ряд", label + " нижняя"))
                    .foregroundStyle(by: .value("Нагрузка", label))
                    .lineStyle(StrokeStyle(lineWidth: 0.8, dash: [2, 3]))
            }
            if let upper = point.estimate.upper, !logarithmic || upper > 0 {
                LineMark(x: .value("Верхняя", time(upper)), y: .value("Доля отказавших", y), series: .value("Ряд", label + " верхняя"))
                    .foregroundStyle(by: .value("Нагрузка", label))
                    .lineStyle(StrokeStyle(lineWidth: 0.8, dash: [2, 3]))
            }
            LineMark(x: .value("Время до отказа", time(point.estimate.value)), y: .value("Доля отказавших", y),
                     series: .value("Ряд", label))
                .foregroundStyle(by: .value("Нагрузка", label))
                .lineStyle(StrokeStyle(lineWidth: 1.6, dash: series.atDesign ? [7, 3] : []))
        }
        ForEach(series.observed.indices, id: \.self) { i in
            let point = series.observed[i]
            PointMark(x: .value("Время до отказа", time(point.time)), y: .value("Доля отказавших", probability(point.probability)))
                .foregroundStyle(by: .value("Нагрузка", label))
                .symbolSize(24)
                .accessibilityLabel("\(label), время \(number(point.time)), \(point.probability.formatted(.percent))")
        }
    }

    private func parameters(_ series: [LifeRegression.ProbabilitySeries]) -> some View {
        let distribution = result.options.distribution
        let first = distribution == .weibull || distribution == .exponential ? "Масштаб" : "Положение"
        let second = distribution == .weibull ? "Форма" : "Масштаб"
        let rows = series.map { item in
            let location = item.location.map { distribution == .weibull || distribution == .exponential ? exp($0) : $0 }
            let scale = item.scale.map { distribution == .weibull ? 1 / $0 : $0 }
            let prefix = item.atDesign ? "Проект · " : ""
            let label = [prefix + profileLabel(item.profile), number(location)]
            return label + (distribution == .exponential ? [] : [number(scale)]) + [number(item.statistic)]
        }
        let headers = ["Уровень нагрузки", first] + (distribution == .exponential ? [] : [second]) + ["Андерсон — Дарлинг"]
        return AnalysisResultsTable(header: headers, rows: rows, scrolls: !exporting)
    }

    private func profileLabel(_ values: [Cell]) -> String {
        zip(result.predictors, values).compactMap { predictor, value in
            value == .missing ? nil : predictor.name + " = " + value.text
        }.joined(separator: " · ")
    }

    private func time(_ value: Double) -> Double { logarithmic ? log10(value) : value }
    private func unscale(_ value: Double) -> Double { logarithmic ? pow(10, value) : value }

    private func times(_ estimate: LifeRegression.Estimate) -> [Double] {
        [estimate.value, estimate.lower, estimate.upper].compactMap { $0 }
            .filter { $0.isFinite && (!logarithmic || $0 > 0) }.map(time)
    }

    private func probability(_ value: Double) -> Double {
        LifeRegression.probabilityCoordinate(value, distribution: result.options.distribution)
    }

    private func domain(_ values: [Double]) -> ClosedRange<Double> {
        let lower = values.min() ?? 0, upper = values.max() ?? 1
        let padding = max(1e-8, (upper - lower) * 0.04)
        return (lower - padding)...(upper + padding)
    }

    private func number(_ value: Double?) -> String {
        guard let value, value.isFinite else { return "—" }
        return value.formatted(.number.precision(.significantDigits(1...7)))
    }
}
