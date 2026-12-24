import Charts
import SigmaCore
import SwiftUI

struct AttributeDispersionView: View {
    let result: AttributeDispersion
    let accent: Color
    @Environment(\.workspacePrintLayout) private var isPrinting

    private var chartTitle: String {
        result.model == .binomial ? "Биномиальный вероятностный график" : "Пуассоновский вероятностный график"
    }

    private var summary: (title: String, symbol: String, color: Color) {
        switch result.classification {
        case .underdispersed: ("Разброс ниже ожидаемого", "arrow.down.circle", .orange)
        case .withinLimits: ("Разброс в пределах диагностики", "checkmark.circle", accent)
        case .overdispersed: ("Разброс выше ожидаемого", "arrow.up.circle", .orange)
        }
    }

    private var recommendedChart: String {
        switch result.recommendedChart {
        case .p: "карта P"
        case .u: "карта U"
        case .laneyP: "карта Лейни P′"
        case .laneyU: "карта Лейни U′"
        default: "контрольная карта"
        }
    }

    private var probabilityDomain: ClosedRange<Double> {
        let first = result.points.first?.normalQuantile ?? 0
        let last = result.points.last?.normalQuantile ?? 0
        return min(-2.326, first - 0.1)...max(2.326, last + 0.1)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: isPrinting ? 7 : 13) {
            Label(summary.title, systemImage: summary.symbol)
                .font(.headline)
                .foregroundStyle(summary.color)
                .accessibilityAddTraits(.isHeader)
            Text("Рекомендуется \(recommendedChart)")
                .font(.callout)
                .foregroundStyle(.secondary)
            Grid(alignment: .leading, horizontalSpacing: 22, verticalSpacing: 7) {
                GridRow {
                    statistic("Наблюдаемый / ожидаемый", value: result.ratio, emphasis: true)
                    statistic("Нижняя граница", value: result.lower)
                    statistic("Верхняя граница 95%", value: result.upper)
                }
            }
            Divider()
            Text(chartTitle).font(.headline).accessibilityAddTraits(.isHeader)
            plot
            HStack(spacing: 16) {
                plotKey("Точки в регрессии", color: accent)
                plotKey("Остальные точки", color: .secondary.opacity(0.55))
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }
        .padding(15)
        .background(.quaternary.opacity(0.32), in: RoundedRectangle(cornerRadius: 12))
    }

    private func statistic(_ name: String, value: Double, emphasis: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(value.formatted(.percent.precision(.fractionLength(1))))
                .font(emphasis ? .title2.weight(.semibold) : .headline)
                .monospacedDigit()
                .textSelection(.enabled)
            Text(name)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
    }

    private var plot: some View {
        Chart {
            fitLine
            ForEach(result.points) { point in
                PointMark(x: .value("Преобразованный счётчик", point.transformed),
                          y: .value("Нормальный квантиль", point.normalQuantile))
                    .foregroundStyle(point.inFit ? accent : Color.secondary.opacity(0.55))
                    .symbolSize(21)
            }
        }
        .chartXAxisLabel("Преобразованный счётчик")
        .chartYAxisLabel("Накопленная вероятность")
        .chartXScale(domain: .automatic(includesZero: false))
        .chartYScale(domain: probabilityDomain)
        .chartXAxis { AxisMarks(values: .automatic(desiredCount: 5)) }
        .chartYAxis {
            AxisMarks(position: .leading, values: [-2.326, -1.645, -0.67449, 0, 0.67449, 1.645, 2.326]) { value in
                AxisGridLine()
                AxisValueLabel {
                    if let z = value.as(Double.self) {
                        let probability = erfc(-z / sqrt(2)) / 2
                        Text(probability.formatted(.percent.precision(.fractionLength(0))))
                    }
                }
            }
        }
        .accessibilityLabel(chartTitle)
        .frame(height: isPrinting ? 190 : 235)
    }

    @ChartContentBuilder
    private var fitLine: some ChartContent {
        if let first = result.points.first, let last = result.points.last, result.slope > 0 {
            let low = max(first.transformed, (probabilityDomain.lowerBound - result.intercept) / result.slope)
            let high = min(last.transformed, (probabilityDomain.upperBound - result.intercept) / result.slope)
            if low < high {
                ForEach([low, high], id: \.self) { x in
                    LineMark(x: .value("Преобразованный счётчик", x),
                             y: .value("Квантиль регрессии", result.slope * x + result.intercept))
                        .foregroundStyle(Color.secondary)
                        .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 3]))
                }
            }
        }
    }

    private func plotKey(_ label: String, color: Color) -> some View {
        Label { Text(label) } icon: { Circle().fill(color).frame(width: 7, height: 7) }
    }
}
