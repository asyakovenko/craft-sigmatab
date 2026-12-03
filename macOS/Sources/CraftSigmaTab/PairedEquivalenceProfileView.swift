import Charts
import SigmaCore
import SwiftUI

struct PairedEquivalenceProfileView: View {
    private let test: String
    private let reference: String
    private let observations: [(test: Double, reference: Double)]
    private let range: ClosedRange<Double>

    init?(table: MinitabProjectTable) {
        guard table.section == TwoSampleEquivalence.profileSection, table.headers.count == 3,
              table.headers[0] == "Строка", !table.headers[1].isEmpty, !table.headers[2].isEmpty else { return nil }
        let points = table.rows.compactMap { row -> (Double, Double)? in
            guard row.count == 3, let test = row[2].number, let reference = row[1].number,
                  test.isFinite, reference.isFinite else { return nil }
            return (test, reference)
        }
        guard points.count == table.rows.count, !points.isEmpty,
              let lo = points.lazy.map({ min($0.0, $0.1) }).min(),
              let hi = points.lazy.map({ max($0.0, $0.1) }).max(), (hi - lo).isFinite else { return nil }
        let pad = lo == hi ? max(abs(lo) * 0.04, 0.01)
            : max((hi - lo) * 0.08, max(lo.ulp, hi.ulp) * 4)
        let lower = lo - pad, upper = hi + pad
        guard lower.isFinite, upper.isFinite, (upper - lower).isFinite else { return nil }
        test = table.headers[2]
        reference = table.headers[1]
        observations = points
        range = lower...upper
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                Text("Профили пар").font(.headline)
                Text("Полных пар: \(observations.count)").font(.caption).foregroundStyle(.secondary)
            }
            Chart {
                ForEach([1.0, 2.0], id: \.self) { index in
                    RuleMark(x: .value("Выборка", index)).foregroundStyle(Color.secondary.opacity(0.2))
                }
            }
            .chartXScale(domain: 0.8...2.2)
            .chartYScale(domain: range)
            .chartXAxis {
                AxisMarks(values: [1.0, 2.0]) { value in
                    AxisValueLabel(anchor: .top, collisionResolution: .disabled) {
                        Text(value.as(Double.self) == 1 ? test : reference).fixedSize(horizontal: true, vertical: false)
                    }
                }
            }
            .chartOverlay { proxy in
                GeometryReader { geometry in
                    if let anchor = proxy.plotFrame, let lhs = proxy.position(forX: 1.0), let rhs = proxy.position(forX: 2.0) {
                        let frame = geometry[anchor]
                        Canvas { context, _ in
                            var lines = Path(), dots = Path()
                            let span = range.upperBound - range.lowerBound
                            for pair in observations {
                                let start = CGPoint(x: frame.minX + lhs, y: frame.maxY - (pair.test - range.lowerBound) / span * frame.height)
                                let end = CGPoint(x: frame.minX + rhs, y: frame.maxY - (pair.reference - range.lowerBound) / span * frame.height)
                                lines.move(to: start)
                                lines.addLine(to: end)
                                dots.addEllipse(in: CGRect(x: start.x - 2, y: start.y - 2, width: 4, height: 4))
                                dots.addEllipse(in: CGRect(x: end.x - 2, y: end.y - 2, width: 4, height: 4))
                            }
                            context.stroke(lines, with: .color(.accentColor.opacity(0.55)), lineWidth: 1)
                            context.fill(dots, with: .color(.accentColor.opacity(0.85)))
                        }
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                    }
                }
            }
            .frame(height: 240)
            .accessibilityLabel("Профили пар, \(test) и \(reference), \(observations.count) полных пар")
        }
        .frame(maxWidth: 570, alignment: .leading)
    }
}
