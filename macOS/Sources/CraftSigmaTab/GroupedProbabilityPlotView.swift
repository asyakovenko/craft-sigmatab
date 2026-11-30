import Charts
import SigmaCore
import SwiftUI

struct GroupedProbabilityPlotView: View {
    let plot: GroupedProbabilityPlot

    var body: some View {
        let ticks = [0.01, 0.05, 0.10, 0.25, 0.50, 0.75, 0.90, 0.95, 0.99]
        let labels = Dictionary(uniqueKeysWithValues: ticks.map { (Statistics.normalQuantile($0), $0) })
        let lower = min(labels.keys.min()!, plot.groups.compactMap { $0.fit.points.first?.quantile }.min()!)
        let upper = max(labels.keys.max()!, plot.groups.compactMap { $0.fit.points.last?.quantile }.max()!)
        let multiplier = plot.confidence.map { -Statistics.normalQuantile((1 - $0) / 2) }
        VStack(alignment: .leading, spacing: 10) {
            Text(plot.title).font(.headline)
            let level = plot.confidence.map { " · " + $0.formatted(.percent) + " ДИ" } ?? ""
            Text(plot.distribution.title + level).font(.caption).foregroundStyle(.secondary)
            Chart {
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
                AxisMarks(values: .automatic(desiredCount: 6)) { value in
                    AxisGridLine()
                    AxisTick()
                    AxisValueLabel {
                        if let x = value.as(Double.self) {
                            Text(display(plot.distribution == .lognormal ? exp(x) : x, digits: 4))
                        }
                    }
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
        }
    }

    private func display(_ value: Double, digits: Int = 4) -> String {
        value.formatted(.number.precision(.significantDigits(1...digits)))
    }
}
