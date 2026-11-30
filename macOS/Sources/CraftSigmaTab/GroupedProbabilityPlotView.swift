import Charts
import SigmaCore
import SwiftUI

struct GroupedProbabilityPlotView: View {
    let plot: GroupedProbabilityPlot

    var body: some View {
        let ticks = [0.01, 0.05, 0.10, 0.25, 0.50, 0.75, 0.90, 0.95, 0.99]
        let labels = Dictionary(uniqueKeysWithValues: ticks.map { (Statistics.normalQuantile($0), $0) })
        let lower = min(labels.keys.min()!, plot.groups.compactMap { $0.fit.points.first?.quantile }.min()!,
                        plot.percentileLines.map(\.score).min() ?? 0)
        let upper = max(labels.keys.max()!, plot.groups.compactMap { $0.fit.points.last?.quantile }.max()!,
                        plot.percentileLines.map(\.score).max() ?? 0)
        let multiplier = plot.confidence.map { -Statistics.normalQuantile((1 - $0) / 2) }
        let measurementLines = plot.percentileLines.filter { $0.labels == .both || $0.labels == .measurement }
        let probabilityLines = plot.percentileLines.filter { $0.labels == .both || $0.labels == .probability }
        VStack(alignment: .leading, spacing: 10) {
            Text(plot.title).font(.headline)
            let level = plot.confidence.map { " · " + $0.formatted(.percent) + " ДИ" } ?? ""
            Text(plot.distribution.title + level).font(.caption).foregroundStyle(.secondary)
            Chart {
                percentileMarks(lower: lower, multiplier: multiplier ?? 0)
                ForEach(plot.groups.indices, id: \.self) { index in
                    let group = plot.groups[index]
                    let fit = group.fit
                    ForEach(0...32, id: \.self) { step in
                        let score = lower + (upper - lower) * Double(step) / 32
                        let measurement = fit.mean + score * fit.sigma
                        let error = fit.sigma * sqrt((1 + score * score / 2) / Double(group.count))
                        if let multiplier {
                            LineMark(x: .value(plot.axis, measurement - multiplier * error), y: .value(plot.scale.label, score),
                                     series: .value("Кривая", index * 3 + 1))
                                .foregroundStyle(by: .value("Группа", group.label))
                                .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
                            LineMark(x: .value(plot.axis, measurement + multiplier * error), y: .value(plot.scale.label, score),
                                     series: .value("Кривая", index * 3 + 2))
                                .foregroundStyle(by: .value("Группа", group.label))
                                .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
                        }
                        LineMark(x: .value(plot.axis, measurement), y: .value(plot.scale.label, score),
                                 series: .value("Кривая", index * 3))
                            .foregroundStyle(by: .value("Группа", group.label))
                    }
                    ForEach(fit.points) { point in
                        PointMark(x: .value(plot.axis, point.value), y: .value(plot.scale.label, point.quantile))
                            .foregroundStyle(by: .value("Группа", group.label)).symbolSize(19)
                    }
                }
            }
            .chartXScale(domain: .automatic(includesZero: false))
            .chartYScale(domain: lower...upper)
            .chartXAxisLabel(plot.axis)
            .chartYAxisLabel(plot.scale.label)
            .chartXAxis {
                if plot.groups.count == 1, !measurementLines.isEmpty {
                    AxisMarks(values: Set(measurementLines.map { axisPosition($0.measurement) }).sorted()) { value in
                        measurementMark(value)
                    }
                } else {
                    AxisMarks(values: .automatic(desiredCount: 6)) { value in measurementMark(value) }
                }
            }
            .chartYAxis {
                AxisMarks(position: .leading, values: labels.keys.sorted()) { value in
                    AxisGridLine()
                    AxisTick()
                    AxisValueLabel {
                        if let z = value.as(Double.self), let probability = labels[z] {
                            switch plot.scale {
                            case .percent: Text(probability.formatted(.percent))
                            case .probability: Text(display(probability))
                            case .scores: Text(display(z))
                            }
                        }
                    }
                }
            }
            .chartLegend(plot.groups.count > 1 ? .visible : .hidden)
            .frame(height: 275)
            AnalysisResultsTable(header: ["Группа", "N", "Расположение", "Масштаб", "AD", "p"],
                                 rows: plot.groups.map { group in
                let fit = group.fit
                let pValue = fit.test.pValue < 0.005 ? "< " + display(0.005) : display(fit.test.pValue)
                return [group.label, String(group.count), display(fit.mean), display(fit.sigma),
                        display(fit.test.statistic), pValue]
            })
            if plot.groups.count > 1, !measurementLines.isEmpty || !probabilityLines.isEmpty {
                let headers = ["Группа"] + (probabilityLines.isEmpty ? [] : [plot.scale.label])
                    + (measurementLines.isEmpty ? [] : [plot.axis])
                let rows = plot.percentileLines.compactMap { line -> [String]? in
                    guard line.labels != .hidden else { return nil }
                    let probability = line.labels == .measurement ? "" : percentileLabel(line.score)
                    let measurement = line.labels == .probability ? "" : display(line.measurement)
                    return [plot.groups[line.group].label] + (probabilityLines.isEmpty ? [] : [probability])
                        + (measurementLines.isEmpty ? [] : [measurement])
                }
                AnalysisResultsTable(header: headers, rows: rows)
            }
        }
    }

    @AxisMarkBuilder
    private func measurementMark(_ value: AxisValue) -> some AxisMark {
        AxisGridLine()
        AxisTick()
        AxisValueLabel {
            if let x = value.as(Double.self) {
                Text(display(plot.distribution == .lognormal ? exp(x) : x))
            }
        }
    }

    private func axisPosition(_ measurement: Double) -> Double {
        plot.distribution == .lognormal ? log(measurement) : measurement
    }

    @ChartContentBuilder
    private func percentileMarks(lower: Double, multiplier: Double) -> some ChartContent {
        if !plot.percentileLines.isEmpty {
            let positions = plot.percentileLines.map { axisPosition($0.measurement) }
            let left = plot.groups.reduce(positions.min()!) { left, group in
                let fit = group.fit
                let estimate = fit.mean + lower * fit.sigma
                let error = fit.sigma * sqrt((1 + lower * lower / 2) / Double(group.count))
                return min(left, fit.points[0].value, estimate - multiplier * error)
            }
            ForEach(plot.percentileLines.indices, id: \.self) { index in
                let line = plot.percentileLines[index]
                let x = positions[index]
                let group = plot.groups[line.group].label
                let style = StrokeStyle(lineWidth: 1, dash: [3, 3])
                RuleMark(xStart: .value(plot.axis, left), xEnd: .value(plot.axis, x),
                         y: .value(plot.scale.label, line.score))
                    .foregroundStyle(by: .value("Группа", group)).lineStyle(style)
                    .annotation(position: .topLeading) {
                        if plot.groups.count == 1, line.labels == .both || line.labels == .probability {
                            Text(percentileLabel(line.score)).font(.caption2).foregroundStyle(.secondary)
                        }
                    }
                RuleMark(x: .value(plot.axis, x), yStart: .value(plot.scale.label, lower),
                         yEnd: .value(plot.scale.label, line.score))
                    .foregroundStyle(by: .value("Группа", group)).lineStyle(style)
            }
        }
    }

    private func percentileLabel(_ score: Double) -> String {
        let probability = erfc(-score / sqrt(2)) / 2
        return switch plot.scale {
        case .percent: probability.formatted(.percent.precision(.fractionLength(0...2)))
        case .probability: display(probability)
        case .scores: display(score)
        }
    }

    private func display(_ value: Double, digits: Int = 4) -> String {
        value.formatted(.number.precision(.significantDigits(1...digits)))
    }
}
