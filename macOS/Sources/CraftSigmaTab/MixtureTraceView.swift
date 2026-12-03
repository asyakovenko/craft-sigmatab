import Charts
import SigmaCore
import SwiftUI

struct MixtureTraceView: View {
    let plot: MixtureTrace.Plot
    private let palette: [Color] = [.blue, .orange, .teal, .purple, .red, .green, .indigo, .pink,
                                    .brown, .cyan, .mint, .yellow]

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(plot.title).font(.headline)
            Chart {
                RuleMark(x: .value("Опорная смесь", 0.0))
                    .foregroundStyle(.secondary.opacity(0.6))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 3]))
                RuleMark(y: .value("Опорный отклик", plot.referenceY))
                    .foregroundStyle(.secondary.opacity(0.4))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 3]))
                ForEach(plot.curves) { curve in
                    ForEach(curve.points.indices, id: \.self) { index in
                        let point = curve.points[index]
                        if curve.points.count == 1 {
                            PointMark(x: .value(plot.xLabel, point.x), y: .value(plot.yLabel, point.y))
                                .foregroundStyle(by: .value("Компонент", curve.id))
                        } else {
                            LineMark(x: .value(plot.xLabel, point.x), y: .value(plot.yLabel, point.y),
                                     series: .value("Компонент", curve.id))
                                .foregroundStyle(by: .value("Компонент", curve.id))
                                .lineStyle(StrokeStyle(lineWidth: 1.8, dash: dash(curve.line)))
                        }
                    }
                }
            }
            .chartForegroundStyleScale(domain: plot.curves.map(\.id), range: plot.curves.enumerated().map { i, curve in
                let index = curve.color.map { max(1, $0) - 1 } ?? i
                return palette[index % palette.count]
            })
            .chartXScale(domain: plot.xDomain)
            .chartXAxis { xAxis }
            .chartYScale(domain: plot.yDomain)
            .chartXAxisLabel(plot.xLabel)
            .chartYAxisLabel(plot.yLabel)
            .chartLegend(position: .bottom)
            .frame(height: 295)
            .accessibilityLabel(MixtureTrace.title + " · " + plot.title)
        }
        .padding(.vertical, 4)
        .frame(maxWidth: 800, alignment: .leading)
    }

    private var xAxis: some AxisContent {
        let format: FloatingPointFormatStyle<Double> = .number.precision(.significantDigits(1...4))
        return AxisMarks(values: .automatic(desiredCount: 6)) {
            AxisGridLine()
            AxisTick()
            AxisValueLabel(format: format)
        }
    }

    private func dash(_ code: Int) -> [CGFloat] {
        switch code {
        case 2: [6, 3]
        case 3: [2, 3]
        case 4: [7, 3, 2, 3]
        case 5: [11, 4]
        case 6: [7, 3, 2, 3, 2, 3]
        default: []
        }
    }
}
