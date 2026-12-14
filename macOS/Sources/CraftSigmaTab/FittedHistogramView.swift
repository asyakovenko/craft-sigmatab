import Charts
import SigmaCore
import SwiftUI

struct FittedHistogramView: View {
    let plot: FittedHistogram
    let compact: Bool
    @State private var localBars: Bool
    private let savedBars: Binding<Bool>?
    private let legendRange: Range<Int>?
    private static let exportColors: [Color] = [.blue, .orange, .purple, .green, .pink, .brown, .cyan, .indigo]
    private var bars: Binding<Bool> { savedBars ?? $localBars }

    init(plot: FittedHistogram, compact: Bool = false, bars: Binding<Bool>? = nil, legendRange: Range<Int>? = nil) {
        self.compact = compact
        self.plot = plot
        self.savedBars = bars
        self.legendRange = legendRange
        _localBars = State(initialValue: plot.showsBars)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if !compact && legendRange == nil { Toggle("Показывать столбцы", isOn: bars) }
            let chart = Chart {
                if bars.wrappedValue {
                    ForEach(plot.groups.indices, id: \.self) { index in
                        let group = plot.groups[index]
                        ForEach(group.bins) { bin in
                            RectangleMark(xStart: .value(plot.axis, bin.lower), xEnd: .value(plot.axis, bin.upper),
                                          yStart: .value("Плотность", 0.0), yEnd: .value("Плотность", group.density(in: bin)))
                                .foregroundStyle(by: .value("Группа", group.label)).opacity(0.24)
                        }
                    }
                }
                ForEach(plot.groups.indices, id: \.self) { index in
                    let group = plot.groups[index]
                    if let deviation = group.deviation, deviation > 0 {
                        ForEach(curvePositions(mean: group.mean, deviation: deviation), id: \.self) { x in
                            LineMark(x: .value(plot.axis, x), y: .value("Плотность", group.normalDensity(at: x)),
                                     series: .value("Ряд", index))
                                .foregroundStyle(by: .value("Группа", group.label))
                        }
                    }
                }
            }
            .chartXScale(domain: plot.range)
            .chartXAxisLabel(plot.axis)
            .chartYAxisLabel("Плотность")
            .chartYAxis { AxisMarks(position: .leading) }
            .frame(minHeight: compact ? 130 : 270)
            if let legendRange {
                chart.chartLegend(.hidden)
                    .chartForegroundStyleScale(domain: plot.groups.map(\.label), range: plot.groups.indices.map { Self.exportColors[$0 % Self.exportColors.count] })
                if plot.groups.count > 1 {
                    VStack(alignment: .leading, spacing: 4) {
                        if legendRange.count < plot.groups.count {
                            Text("Легенда: \(legendRange.lowerBound + 1)–\(legendRange.upperBound) из \(plot.groups.count)").foregroundStyle(.secondary)
                        }
                        ForEach(legendRange, id: \.self) { index in
                            Label(plot.groups[index].label, systemImage: "circle.fill")
                                .foregroundStyle(Self.exportColors[index % Self.exportColors.count])
                        }
                    }.font(.caption)
                }
            } else {
                chart.chartLegend(plot.groups.count > 1 ? .visible : .hidden)
            }
            if !compact && legendRange == nil {
                AnalysisResultsTable(header: ["Группа", "N", "Среднее", "Ст. откл."],
                                 rows: plot.groups.map { group in
                [group.label, String(group.count), group.mean.formatted(.number.precision(.significantDigits(1...7))),
                 group.deviation?.formatted(.number.precision(.significantDigits(1...7))) ?? "—"]
                })
            }
            if legendRange == nil && plot.groups.contains(where: { ($0.deviation ?? 0) <= 0 }) {
                Text("Для нормальной кривой нужно положительное стандартное отклонение.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private func curvePositions(mean: Double, deviation: Double) -> [Double] {
        let low = plot.range.lowerBound, high = plot.range.upperBound
        let range = high - low
        var positions = Set((0...80).map { low + range * (Double($0) / 80) })
        for step in -24...24 {
            let x = mean + (Double(step) / 6) * deviation
            if plot.range.contains(x) { positions.insert(x) }
        }
        return positions.sorted()
    }
}
