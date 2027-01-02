import Charts
import SigmaCore
import SwiftUI

struct TwoVarianceSummaryView: View {
    let summary: TwoVarianceSummary
    @Environment(\.workspacePrintLayout) private var isPrinting

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Сводный график сравнения")
                .font(isPrinting ? .custom("Helvetica", size: 13).weight(.semibold) : .headline)
            Text("Доверительный уровень \(summary.confidence.formatted(.percent))")
                .font(.caption).foregroundStyle(.secondary)
            intervalChart(summary.ratios, axis: "Отношение \(summary.statistic)", reference: summary.reference)
            HStack(spacing: 20) {
                ForEach(summary.ratios.indices, id: \.self) { index in
                    let row = summary.ratios[index]
                    if let p = row.p {
                        let value = summary.probabilityText(p)
                        let sign = value.hasPrefix("<") || value.hasPrefix(">") ? "" : "= "
                        Text("\(row.label) · p \(sign)\(value)")
                            .font(isPrinting ? .custom("Helvetica", size: 11) : .caption).monospacedDigit()
                    }
                }
            }
            intervalChart(summary.samples, axis: "Выборочное \(summary.statistic)", reference: nil)
        }
    }

    private func intervalChart(_ rows: [TwoVarianceSummary.Interval], axis: String, reference: Double?) -> some View {
        let values = rows.flatMap { [$0.estimate, $0.lower, $0.upper].compactMap { $0 } } + [reference].compactMap { $0 }
        let low = values.min() ?? 0
        let high = values.max() ?? 1
        let margin = (high - low) * 0.08
        let start = max(0, low - margin)
        let end = high + min(margin, Double.greatestFiniteMagnitude - high)
        let domain = start < end ? start...end : 0...max(1, high)
        return Chart {
            if let reference {
                RuleMark(x: .value("H₀", reference))
                    .foregroundStyle(.secondary)
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 3]))
                    .accessibilityLabel("Отношение при H₀")
                    .accessibilityValue(reference.formatted())
            }
            ForEach(rows.indices, id: \.self) { index in
                let row = rows[index]
                if row.lower != nil || row.upper != nil {
                    RuleMark(xStart: .value("Нижняя граница", row.lower ?? domain.lowerBound),
                             xEnd: .value("Верхняя граница", row.upper ?? domain.upperBound),
                             y: .value("Строка", index))
                        .foregroundStyle(Color.accentColor)
                        .lineStyle(StrokeStyle(lineWidth: 2, dash: row.lower == nil || row.upper == nil ? [4, 3] : []))
                        .accessibilityLabel(row.label)
                        .accessibilityValue("\(row.lower?.formatted() ?? "—") – \(row.upper?.formatted() ?? "—")")
                }
                PointMark(x: .value("Оценка", row.estimate), y: .value("Строка", index))
                    .foregroundStyle(Color.accentColor)
                    .accessibilityLabel(row.label)
                    .accessibilityValue(row.estimate.formatted())
            }
        }
        .chartXScale(domain: domain)
        .chartYScale(domain: -0.5...(Double(rows.count) - 0.5))
        .chartYAxis {
            AxisMarks(position: .leading, values: Array(rows.indices)) { value in
                if let index = value.as(Int.self), rows.indices.contains(index) {
                    AxisValueLabel { Text(rows[index].label).font(isPrinting ? .custom("Helvetica", size: 10) : nil) }
                }
            }
        }
        .chartXAxisLabel(axis)
        .frame(height: 132)
    }
}
