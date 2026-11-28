import Charts
import SigmaCore
import SwiftUI

struct ParetoChartView: View {
    let result: ParetoAnalysis.Result

    var body: some View {
        let inGrid = result.panels.count > 1 && result.layout == .combined
        let upper = result.panels.map { panel in
            result.showCumulative ? panel.total : panel.entries.map(\.frequency).max() ?? 1
        }.max() ?? 1
        if inGrid {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 300), spacing: 18)], spacing: 20) {
                panels(upper: upper, inGrid: true)
            }
        } else {
            VStack(alignment: .leading, spacing: 18) { panels(upper: upper, inGrid: false) }
        }
    }

    private func panels(upper: Double, inGrid: Bool) -> some View {
        ForEach(result.panels.indices, id: \.self) { index in
            let panel = result.panels[index]
            VStack(alignment: .leading, spacing: 7) {
                if let label = panel.label {
                    Text(label).font(.subheadline.weight(.semibold)).textSelection(.enabled)
                }
                let width = Double(panel.entries.count) * (inGrid ? 64 : 112)
                ViewThatFits(in: .horizontal) {
                    chart(panel, upper: upper, showPercentAxis: result.showCumulative && !inGrid)
                        .frame(minWidth: width)
                    ScrollView(.horizontal) {
                        chart(panel, upper: upper, showPercentAxis: result.showCumulative && !inGrid)
                            .frame(width: width)
                    }
                    .scrollBounceBehavior(.basedOnSize)
                }
            }
        }
    }

    private func chart(_ panel: ParetoAnalysis.Result.Panel, upper: Double, showPercentAxis: Bool) -> some View {
        let categories = panel.entries.indices.map(String.init)
        return Chart {
            ForEach(panel.entries.indices, id: \.self) { index in
                let entry = panel.entries[index]
                BarMark(x: .value(result.xLabel, categories[index]), y: .value(result.yLabel, entry.frequency))
                    .foregroundStyle(Color.accentColor.opacity(0.55))
                    .accessibilityLabel(entry.label)
                    .accessibilityValue(entry.frequency.formatted())
                if result.showCumulative {
                    let height = entry.cumulative / 100 * panel.total
                    LineMark(x: .value(result.xLabel, categories[index]), y: .value("Накопленная доля", height))
                        .foregroundStyle(Color.accentColor)
                    PointMark(x: .value(result.xLabel, categories[index]), y: .value("Накопленная доля", height))
                        .foregroundStyle(Color.accentColor)
                        .accessibilityLabel(entry.label)
                        .accessibilityValue((entry.cumulative / 100).formatted(.percent))
                }
            }
        }
        .chartXScale(domain: categories)
        .chartYScale(domain: 0...upper)
        .chartXAxis {
            AxisMarks(values: categories) { value in
                if let tag = value.as(String.self), let index = Int(tag), panel.entries.indices.contains(index) {
                    AxisTick()
                    AxisValueLabel(centered: true) {
                        Text(panel.entries[index].label).lineLimit(2).multilineTextAlignment(.center)
                    }
                }
            }
        }
        .chartYAxis {
            AxisMarks(position: .leading)
            if showPercentAxis {
                AxisMarks(position: .trailing, values: (0...5).map { Double($0) / 5 * panel.total }) { value in
                    AxisTick()
                    AxisValueLabel {
                        if let count = value.as(Double.self) { Text((count / panel.total).formatted(.percent)) }
                    }
                }
            }
        }
        .chartXAxisLabel(result.xLabel)
        .chartYAxisLabel(position: .leading) { Text(result.yLabel) }
        .padding(.vertical, 8)
        .frame(height: 255)
    }
}
