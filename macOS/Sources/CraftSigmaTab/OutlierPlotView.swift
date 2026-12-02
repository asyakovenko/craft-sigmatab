import Charts
import SigmaCore
import SwiftUI

struct OutlierPlotView: View {
    let plot: OutlierTest.Plot
    let accent: Color

    var body: some View {
        let observed = plot.points.map(\.value)
        let minimum = observed.min() ?? 0, maximum = observed.max() ?? 1
        let scale = max(abs(minimum), abs(maximum), Double.leastNormalMagnitude)
        let low = minimum / scale
        let span = max(maximum / scale - low, Double.ulpOfOne)
        let rows = observed.reduce(into: [Double: Int]()) { $0[$1, default: 0] += 1 }
        let yRange = Double(rows.values.max() ?? 1) + 1
        VStack(alignment: .leading, spacing: 6) {
            Chart {
                RuleMark(y: .value("Линия наблюдений", 1.0))
                    .foregroundStyle(.secondary.opacity(0.3))
            }
            .chartXScale(domain: -0.05...1.05)
            .chartYScale(domain: 0...yRange)
            .chartYAxis(.hidden)
            .chartXAxis {
                AxisMarks(values: [0.0, 0.25, 0.5, 0.75, 1.0]) { tick in
                    AxisGridLine()
                    AxisTick()
                    AxisValueLabel {
                        if let x = tick.as(Double.self) {
                            let value = minimum * (1 - x) + maximum * x
                            Text(Cell.number(value).text)
                        }
                    }
                }
            }
            .chartXAxisLabel(plot.label)
            .chartOverlay { proxy in
                GeometryReader { geometry in
                    if let anchor = proxy.plotFrame {
                        let origin = geometry[anchor].origin
                        Canvas { context, _ in
                            var stacks: [Double: Double] = [:], regular = Path(), unusual = Path()
                            for observation in plot.points {
                                let level = stacks[observation.value, default: 1]
                                stacks[observation.value] = level + 1
                                guard let x = proxy.position(forX: (observation.value / scale - low) / span),
                                      let y = proxy.position(forY: level) else { continue }
                                let mark = CGRect(x: origin.x + x - 3, y: origin.y + y - 3, width: 6, height: 6)
                                if observation.outlier { unusual.addRect(mark.insetBy(dx: -1, dy: -1)) }
                                else { regular.addEllipse(in: mark) }
                            }
                            context.fill(regular, with: .color(accent))
                            context.fill(unusual, with: .color(.orange))
                        }.accessibilityHidden(true)
                    }
                }.allowsHitTesting(false)
            }
            .frame(height: 125)
            .accessibilityLabel("Наблюдения \(plot.label)")
            if let outlier = plot.points.first(where: \.outlier) {
                Label("Выброс, строка \(outlier.row), значение \(Cell.number(outlier.value).text)", systemImage: "square.fill")
                    .font(.caption).foregroundStyle(.orange)
            }
        }
    }
}
