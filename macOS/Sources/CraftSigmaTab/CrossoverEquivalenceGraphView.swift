import Charts
import SigmaCore
import SwiftUI

struct CrossoverEquivalenceGraphView: View {
    let section: String
    private let title: String
    private let groups: [(label: String, values: [(first: Double, second: Double)])]
    private let range: ClosedRange<Double>
    private let means: Bool

    init?(table: MinitabProjectTable) {
        let means = table.section == CrossoverEquivalence.meansSection
        guard let section = table.section, means || section == CrossoverEquivalence.periodsSection,
              table.headers == (means ? ["Последовательность", "Период 1", "Период 2"]
                                      : ["Последовательность", "Строка", "Период 1", "Период 2"]) else { return nil }
        let points = table.rows.compactMap { row -> (String, Double, Double)? in
            guard row.count == table.headers.count, case .text(let label) = row[0], !label.isEmpty,
                  let a = row[means ? 1 : 2].number, let b = row[means ? 2 : 3].number,
                  a.isFinite, b.isFinite else { return nil }
            return (label, a, b)
        }
        let labels = Set(points.map(\.0)).sorted(by: { $0.localizedStandardCompare($1) == .orderedAscending })
        guard points.count == table.rows.count, labels.count == 2, !means || points.count == 2,
              let lower = points.lazy.map({ min($0.1, $0.2) }).min(),
              let upper = points.lazy.map({ max($0.1, $0.2) }).max(), (upper - lower).isFinite else { return nil }
        let pad = lower == upper ? max(abs(lower) * 0.04, 0.01)
            : max((upper - lower) * 0.08, max(lower.ulp, upper.ulp) * 4)
        guard ((upper + pad) - (lower - pad)).isFinite else { return nil }
        self.section = section
        self.means = means
        title = table.title ?? (means ? "Средние по периодам" : "График периодов")
        groups = labels.map { label in (label, points.filter { $0.0 == label }.map { ($0.1, $0.2) }) }
        range = (lower - pad)...(upper + pad)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(title).font(.headline)
            if means { meanChart } else { periodChart }
            HStack(spacing: 16) {
                ForEach(groups.indices, id: \.self) { index in
                    Label("Последовательность \(groups[index].label)", systemImage: index == 0 ? "circle.fill" : "square.fill")
                        .foregroundStyle(color(index)).font(.caption)
                }
            }
        }.frame(maxWidth: 570, alignment: .leading)
    }

    private var meanChart: some View {
        Chart {
            ForEach(groups.indices, id: \.self) { index in
                let group = groups[index]
                if let value = group.values.first {
                    LineMark(x: .value("Период", "Период 1"), y: .value("Среднее", value.first), series: .value("Последовательность", group.label))
                        .foregroundStyle(color(index))
                    LineMark(x: .value("Период", "Период 2"), y: .value("Среднее", value.second), series: .value("Последовательность", group.label))
                        .foregroundStyle(color(index))
                    PointMark(x: .value("Период", "Период 1"), y: .value("Среднее", value.first)).foregroundStyle(color(index))
                    PointMark(x: .value("Период", "Период 2"), y: .value("Среднее", value.second)).foregroundStyle(color(index))
                }
            }
        }
        .chartXScale(domain: ["Период 1", "Период 2"])
        .chartYScale(domain: range)
        .chartYAxisLabel("Средний отклик")
        .frame(height: 220)
        .accessibilityLabel(title)
    }

    private var periodChart: some View {
        Chart {
            ForEach([range.lowerBound, range.upperBound], id: \.self) { value in
                LineMark(x: .value("Период 1", value), y: .value("Период 2", value))
                    .lineStyle(.init(lineWidth: 1, dash: [4, 4])).foregroundStyle(Color.secondary)
            }
        }
        .chartXScale(domain: range).chartYScale(domain: range)
        .chartXAxisLabel("Период 1").chartYAxisLabel("Период 2")
        .chartOverlay { proxy in
            GeometryReader { geometry in
                if let anchor = proxy.plotFrame {
                    let frame = geometry[anchor]
                    Canvas { context, _ in
                        let span = range.upperBound - range.lowerBound
                        for (index, group) in groups.enumerated() {
                            var path = Path()
                            for value in group.values {
                                let x = frame.minX + (value.first - range.lowerBound) / span * frame.width
                                let y = frame.maxY - (value.second - range.lowerBound) / span * frame.height
                                let marker = CGRect(x: x - 2, y: y - 2, width: 4, height: 4)
                                if index == 0 { path.addEllipse(in: marker) } else { path.addRect(marker) }
                            }
                            context.fill(path, with: .color(color(index)))
                        }
                    }.allowsHitTesting(false).accessibilityHidden(true)
                }
            }
        }
        .frame(height: 250)
        .accessibilityLabel("Отклик второго периода по отклику первого, \(groups.reduce(0) { $0 + $1.values.count }) полных пар")
    }

    private func color(_ index: Int) -> Color { index == 0 ? .accentColor : .orange }
}
