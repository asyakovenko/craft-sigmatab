import Charts
import SigmaCore
import SwiftUI

struct ProcessRunChartView: View {
    let result: ProcessRunChart.Result
    let accent: Color

    var body: some View {
        let showIndividuals = result.points.contains { $0.observations.count > 1 }
        Chart {
            RuleMark(y: .value("Медиана", result.median))
                .foregroundStyle(.secondary)
                .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))
                .accessibilityLabel("Медиана")
                .accessibilityValue(result.median.formatted())
            ForEach(result.points) { point in
                if showIndividuals {
                    ForEach(point.observations.indices, id: \.self) { index in
                        PointMark(x: .value("Подгруппа", point.id), y: .value("Наблюдение", point.observations[index]))
                            .foregroundStyle(.secondary.opacity(0.6))
                            .symbolSize(15)
                    }
                }
                if let value = point.value {
                    if showIndividuals {
                        LineMark(x: .value("Подгруппа", point.id), y: .value(result.summary.label, value))
                            .foregroundStyle(accent)
                    }
                    PointMark(x: .value("Подгруппа", point.id), y: .value(result.summary.label, value))
                        .foregroundStyle(accent)
                        .symbolSize(30)
                        .accessibilityLabel(point.label ?? "Подгруппа \(point.id)")
                        .accessibilityValue(value.formatted())
                }
            }
        }
        .chartXAxisLabel("Подгруппа")
        .chartYAxis { AxisMarks(position: .leading) }
        .chartYScale(domain: .automatic(includesZero: false))
        .frame(minHeight: 240)
    }
}
