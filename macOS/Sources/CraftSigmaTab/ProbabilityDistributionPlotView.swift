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
        let padding = minimum == maximum ? max(abs(minimum) / 20, 0.5) : (maximum - minimum) / 40
        let low = (minimum - padding).isFinite ? minimum - padding : minimum
        let high = (maximum + padding).isFinite ? maximum + padding : maximum
        Chart {
            ForEach(plot.series.indices, id: \.self) { index in
                let series = plot.series[index]
                let label = labels[index]
                if series.discrete {
                    ForEach(series.points.indices, id: \.self) { i in
                        let point = series.points[i]
                        BarMark(x: .value("X", point.x), y: .value("Высота", point.height), width: .fixed(5), stacking: .unstacked)
                            .foregroundStyle(by: .value("Распределение", label))
                            .opacity(point.shadedRegion == 0 ? 0.35 : 0.9)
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
    }

    private var yLabel: String {
        if plot.series.allSatisfy(\.discrete) { return "Вероятность" }
        if plot.series.contains(where: \.discrete) { return "Плотность / вероятность" }
        return "Плотность"
    }
}
