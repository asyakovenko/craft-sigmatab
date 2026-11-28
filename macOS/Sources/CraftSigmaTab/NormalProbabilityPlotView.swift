import Charts
import SigmaCore
import SwiftUI

struct NormalProbabilityPlotView: View {
    let plot: NormalProbabilityPlot
    let count: Int
    let title: String
    let accent: Color
    var showsTest = false
    var confidence: Double? = 0.95

    var body: some View {
        let axis = [-2.326347874, -1.281551566, -0.67448975, 0, 0.67448975, 1.281551566, 2.326347874]
        let low = min(plot.points[0].quantile, axis[0]), high = max(plot.points[plot.points.count - 1].quantile, axis[6])
        let multiplier = confidence.map { Statistics.normalQuantile((1 + $0) / 2) } ?? 0
        let fitted = (0...40).map { index in
            let score = low + (high - low) * Double(index) / 40
            let estimate = plot.mean + score * plot.sigma
            let margin = multiplier * plot.sigma * sqrt((1 + score * score / 2) / Double(count))
            return (score: score, value: estimate, lower: estimate - margin, upper: estimate + margin)
        }
        let minValue = min(plot.points[0].value, fitted[0].lower)
        let maxValue = max(plot.points[plot.points.count - 1].value, fitted[40].upper)
        let padding = (maxValue - minValue) * 0.06
        return VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.headline)
            if showsTest {
                let ad = plot.test.statistic.formatted(.number.precision(.fractionLength(3)))
                let p = plot.test.pValue.formatted(.number.precision(.fractionLength(3)))
                Text("AD \(ad)  ·  p \(p)").font(.caption).monospacedDigit().foregroundStyle(.secondary)
            }
            Chart {
                ForEach(fitted.indices, id: \.self) { index in
                    let point = fitted[index]
                    if confidence != nil {
                        AreaMark(xStart: .value("Нижняя граница", point.lower), xEnd: .value("Верхняя граница", point.upper),
                                 y: .value("Квантиль", point.score))
                            .foregroundStyle(accent.opacity(0.13))
                    }
                    LineMark(x: .value("Измерение", point.value), y: .value("Квантиль", point.score))
                        .foregroundStyle(.secondary)
                }
                ForEach(plot.points) { point in
                    PointMark(x: .value("Измерение", point.value), y: .value("Квантиль", point.quantile))
                        .foregroundStyle(accent)
                        .symbolSize(22)
                }
            }
            .chartXScale(domain: (minValue - padding)...(maxValue + padding))
            .chartYScale(domain: low...high)
            .chartYAxis {
                AxisMarks(values: axis) { mark in
                    AxisGridLine()
                    AxisValueLabel {
                        if let score = mark.as(Double.self) {
                            Text((erfc(-score / sqrt(2)) / 2).formatted(.percent.precision(.fractionLength(0))))
                        }
                    }
                }
            }
            .chartXAxisLabel("Измерение")
            .chartYAxisLabel("Накопленная доля")
            .frame(minWidth: 250, minHeight: 220)
            .accessibilityLabel("Нормальный вероятностный график. \(title)")
        }
        .padding(12)
        .background(.quaternary.opacity(0.32), in: RoundedRectangle(cornerRadius: 10))
    }
}
