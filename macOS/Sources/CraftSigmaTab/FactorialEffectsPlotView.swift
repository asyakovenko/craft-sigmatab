import Charts
import SigmaCore
import SwiftUI

struct FactorialEffectsPlotView: View {
    let tables: [MinitabProjectTable]

    var body: some View {
        let values = tables.flatMap { $0.rows.compactMap { $0[2].number } }
        let lower = values.min() ?? 0, upper = values.max() ?? 1
        let padding = lower == upper ? max(1, abs(lower) * 0.05) : 0
        let domain = (lower - padding)...(upper + padding)
        VStack(alignment: .leading, spacing: 20) {
            ForEach(tables.indices, id: \.self) { index in
                panel(tables[index], domain: domain)
            }
        }
    }

    private func panel(_ table: MinitabProjectTable, domain: ClosedRange<Double>) -> some View {
        let axis = table.headers[0], legend = table.headers[1], measure = table.headers[2]
        var seen = Set<String>()
        let levels = table.rows.map { $0[0].text }.filter { seen.insert($0).inserted }
        let grouped = !legend.isEmpty
        return VStack(alignment: .leading, spacing: 6) {
            Text(table.title ?? axis).font(.headline)
            if let section = table.section {
                Text(section.replacingOccurrences(of: "FACPLOT · ", with: ""))
                    .font(.caption).foregroundStyle(.secondary)
            }
            Chart {
                ForEach(table.rows.indices, id: \.self) { index in
                    if let mean = table.rows[index][2].number {
                        let level = table.rows[index][0].text, series = table.rows[index][1].text
                        LineMark(x: .value(axis, level), y: .value(measure, mean), series: .value(legend, series))
                            .foregroundStyle(by: .value(legend, series))
                        PointMark(x: .value(axis, level), y: .value(measure, mean))
                            .foregroundStyle(by: .value(legend, series))
                    }
                }
            }
            .chartXScale(domain: levels)
            .chartYScale(domain: domain, range: .plotDimension(padding: 10))
            .chartXAxisLabel(axis)
            .chartYAxisLabel(measure)
            .chartLegend(grouped ? .visible : .hidden)
            .frame(height: 205)
            .accessibilityLabel(table.title ?? axis)
        }
    }
}
