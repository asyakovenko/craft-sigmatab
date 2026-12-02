import Charts
import SigmaCore
import SwiftUI

struct FittedHistogramView: View {
    let plot: FittedHistogram
    let compact: Bool
    @State private var showsBars: Bool

    init(plot: FittedHistogram, compact: Bool = false) {
        self.compact = compact
        self.plot = plot
        _showsBars = State(initialValue: plot.showsBars)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if !compact { Toggle("Показывать столбцы", isOn: $showsBars) }
            Chart {
                if showsBars {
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
            .chartLegend(plot.groups.count > 1 ? .visible : .hidden)
            .frame(minHeight: compact ? 130 : 270)
            if !compact {
                AnalysisResultsTable(header: ["Группа", "N", "Среднее", "Ст. откл."],
                                 rows: plot.groups.map { group in
                [group.label, String(group.count), group.mean.formatted(.number.precision(.significantDigits(1...7))),
                 group.deviation?.formatted(.number.precision(.significantDigits(1...7))) ?? "—"]
                })
            }
            if plot.groups.contains(where: { ($0.deviation ?? 0) <= 0 }) {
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
