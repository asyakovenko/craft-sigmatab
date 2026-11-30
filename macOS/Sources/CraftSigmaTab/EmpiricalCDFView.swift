import Charts
import SigmaCore
import SwiftUI

struct EmpiricalCDFView: View {
    let plot: EmpiricalCDF

    private struct Curve: Identifiable {
        let id: Int
        let name: String
        let step: [EmpiricalCDF.Point]
        let fit: [EmpiricalCDF.Point]
    }

    private var curves: [Curve] {
        let low = plot.series.compactMap { $0.points.first?.x }.min() ?? 0
        let high = plot.series.compactMap { $0.points.last?.x }.max() ?? 0
        let padding = high > low ? (high / 25 - low / 25) : max(abs(low) / 25, 0.04)
        let minimum = (low - padding).isFinite ? low - padding : low
        let maximum = (high + padding).isFinite ? high + padding : high
        return plot.series.enumerated().map { index, series in
            var step: [EmpiricalCDF.Point] = [.init(x: minimum, probability: 0)]
            var previous = 0.0
            for point in series.points {
                step.append(.init(x: point.x, probability: previous))
                step.append(point)
                previous = point.probability
            }
            step.append(.init(x: maximum, probability: 1))
            return .init(id: index, name: series.name, step: step, fit: series.fit)
        }
    }

    var body: some View {
        let displayed = curves
        let minimum = displayed.first?.step.first?.x ?? 0
        let maximum = displayed.first?.step.last?.x ?? 1
        let factor = plot.scale == .percent ? 100.0 : 1.0
        let title = plot.scale == .percent ? "Накопленный процент" : "Накопленная вероятность"
        VStack(alignment: .leading, spacing: 10) {
            Chart {
                ForEach(displayed) { curve in
                    ForEach(curve.step.indices, id: \.self) { index in
                        LineMark(x: .value("Значение", curve.step[index].x),
                                 y: .value(title, curve.step[index].probability * factor),
                                 series: .value("Линия", "ECDF \(curve.id)"))
                            .foregroundStyle(by: .value("Ряд", curve.name))
                    }
                    ForEach(curve.fit.indices, id: \.self) { index in
                        LineMark(x: .value("Значение", curve.fit[index].x),
                                 y: .value(title, curve.fit[index].probability * factor),
                                 series: .value("Линия", "CDF \(curve.id)"))
                            .foregroundStyle(by: .value("Ряд", curve.name))
                            .lineStyle(StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
                    }
                }
            }
            .chartXScale(domain: minimum...maximum)
            .chartYScale(domain: 0...factor)
            .chartXAxisLabel("Значение")
            .chartYAxisLabel(title)
            .chartLegend(position: .bottom)
            .frame(height: 280)
            .accessibilityLabel("График эмпирической функции распределения")
            if plot.series.contains(where: { !$0.fit.isEmpty }) {
                Text("Пунктиром показана теоретическая функция распределения.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}
