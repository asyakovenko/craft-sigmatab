import Charts
import SigmaCore
import SwiftUI

struct ProbabilityDistributionPlotView: View {
    let plot: ProbabilityDistributionPlot
    var shadeLabels: [MinitabDistributionPlot.ShadeLabel] = []

    var body: some View {
        let labels = plot.series.enumerated().map { index, series in
            plot.series.count > 1 ? "\(index + 1). \(series.name)" : series.name
        }
        let minimum = plot.series.compactMap { $0.points.first?.x }.min() ?? 0
        let maximum = plot.series.compactMap { $0.points.last?.x }.max() ?? 0
        let bars = plot.series.allSatisfy(\.discrete)
        let unitBins = bars && plot.series.allSatisfy { series in
            series.points.allSatisfy { $0.x.rounded() == $0.x && $0.x.ulp <= 0.5 }
                && zip(series.points, series.points.dropFirst()).allSatisfy { $1.x - $0.x == 1 }
        }
        let shaded = bars && plot.series.contains { $0.points.contains { $0.shadedRegion > 0 } }
        let padding = unitBins ? max(1, (maximum - minimum) / 20)
            : (minimum == maximum ? max(abs(minimum) / 20, 0.5) : (maximum - minimum) / 40)
        let low = (minimum - padding).isFinite ? minimum - padding : minimum
        let high = (maximum + padding).isFinite ? maximum + padding : maximum
        let chart = Chart {
            ForEach(plot.series.indices, id: \.self) { index in
                let series = plot.series[index]
                let label = labels[index]
                if series.discrete {
                    ForEach(series.points.indices, id: \.self) { i in
                        let point = series.points[i]
                        if unitBins {
                            RectangleMark(xStart: .value("X", point.x - 0.5), xEnd: .value("X", point.x + 0.5),
                                          yStart: .value("Начало", 0), yEnd: .value("Высота", point.height))
                                .foregroundStyle(by: .value("Распределение", label))
                                .opacity(shaded && point.shadedRegion == 0 ? 0.4 : 1)
                        } else {
                            BarMark(x: .value("X", point.x), y: .value("Высота", point.height), width: .fixed(5), stacking: .unstacked)
                                .foregroundStyle(by: .value("Распределение", label))
                                .opacity(point.shadedRegion == 0 ? 0.35 : 0.9)
                        }
                    }
                } else {
                    ForEach(series.points.indices, id: \.self) { i in
                        let point = series.points[i]
                        if point.shadedRegion > 0 {
                            AreaMark(x: .value("X", point.x), yStart: .value("Начало", 0), yEnd: .value("Высота", point.height),
                                     series: .value("Область", "\(index)-\(point.shadedRegion)"))
                                .foregroundStyle(by: .value("Распределение", label))
                                .opacity(0.25)
                        }
                        LineMark(x: .value("X", point.x), y: .value("Высота", point.height), series: .value("Ряд", label))
                            .foregroundStyle(by: .value("Распределение", label))
                    }
                }
            }
            ForEach(shadeLabels.indices, id: \.self) { index in
                let label = shadeLabels[index]
                PointMark(x: .value("X", label.x), y: .value("Высота", label.height ?? 0))
                    .foregroundStyle(Color.clear)
                    .annotation(position: label.height == nil ? .bottom : .top, spacing: 2) {
                        Text(label.text).font(.caption2).monospacedDigit()
                    }
            }
        }
        .chartXScale(domain: low...high)
        .chartXAxisLabel("X")
        .chartYAxisLabel(yLabel)
        .chartLegend(position: .bottom)
        .frame(height: 280)
        .accessibilityLabel(ProbabilityDistributionPlot.title)
        if bars {
            let peak = plot.series.lazy.flatMap(\.points).map(\.height).max() ?? 0
            let discreteChart = chart.chartYScale(domain: 0...(peak > 0 ? peak * 1.12 : 1))
                .chartYAxis { AxisMarks(position: .leading, values: .automatic(desiredCount: 6)) }
                .chartXAxis {
                    AxisMarks(values: .automatic(desiredCount: 7)) { tick in
                        AxisGridLine()
                        AxisTick()
                        if !shadeLabels.contains(where: { $0.height == nil && $0.x == tick.as(Double.self) }) {
                            AxisValueLabel(anchor: .top)
                        }
                    }
                }
            if plot.series.count <= 2 {
                discreteChart.chartForegroundStyleScale(range: [
                    Color(red: 0.45, green: 0.62, blue: 0.8), Color(red: 0.78, green: 0.23, blue: 0.22)
                ])
            } else {
                discreteChart
            }
        } else {
            chart
        }
    }

    private var yLabel: String {
        if plot.series.allSatisfy(\.discrete) { return "Вероятность" }
        if plot.series.contains(where: \.discrete) { return "Плотность / вероятность" }
        return "Плотность"
    }
}
