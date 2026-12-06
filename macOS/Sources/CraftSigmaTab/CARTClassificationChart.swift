import Charts
import SigmaCore
import SwiftUI

struct CARTClassificationChart: View {
    private struct Point: Identifiable {
        let id: Int
        let sample: String
        let x: Double
        let y: Double
    }

    private let kind: CARTClassificationCurve
    private let caption: String?
    private let points: [Point]

    init?(table: MinitabProjectTable) {
        guard let title = table.title, let kind = CARTClassificationCurve(rawValue: title) else { return nil }
        let points = table.rows.enumerated().compactMap { index, row -> Point? in
            guard row.count == 3, case .text(let sample) = row[0], let x = row[1].number, let y = row[2].number,
                  (0...1.000000001).contains(x), y.isFinite, y >= 0 else { return nil }
            return Point(id: index, sample: sample, x: min(1, x), y: y)
        }
        guard !points.isEmpty, points.count == table.rows.count else { return nil }
        self.kind = kind
        self.caption = table.section
        self.points = points
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(kind.rawValue).font(.headline)
            if let caption { Text(caption).font(.caption).foregroundStyle(.secondary) }
            Chart {
                if kind.usesProportionScale {
                    ForEach([0.0, 1.0], id: \.self) { value in
                        LineMark(x: .value(kind.xTitle, value), y: .value(kind.yTitle, value),
                                 series: .value("Выборка", "Случайный выбор"))
                            .foregroundStyle(.secondary)
                            .lineStyle(.init(lineWidth: 1, dash: [4, 4]))
                    }
                } else {
                    RuleMark(y: .value(kind.yTitle, 1))
                        .foregroundStyle(.secondary)
                        .lineStyle(.init(lineWidth: 1, dash: [4, 4]))
                }
                ForEach(points) { point in
                    LineMark(x: .value(kind.xTitle, point.x), y: .value(kind.yTitle, point.y),
                             series: .value("Выборка", point.sample))
                        .foregroundStyle(by: .value("Выборка", point.sample))
                }
            }
            .chartXScale(domain: 0...1)
            .chartYScale(domain: 0...(kind.usesProportionScale ? 1 : max(1.1, (points.map(\.y).max() ?? 1) * 1.05)))
            .chartXAxisLabel(kind.xTitle)
            .chartYAxisLabel(kind.yTitle)
            .accessibilityLabel([kind.rawValue, caption].compactMap { $0 }.joined(separator: " · "))
            .frame(height: 255)
        }
    }
}
