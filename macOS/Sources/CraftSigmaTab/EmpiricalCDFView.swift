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
        let references: [EmpiricalCDF.Reference]
    }

    private var curves: [Curve] {
        let low = plot.series.flatMap { [$0.points.first?.x, $0.fit.first?.x].compactMap { $0 } }.min() ?? 0
        let high = plot.series.flatMap { [$0.points.last?.x, $0.fit.last?.x].compactMap { $0 } }.max() ?? 0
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
            return .init(id: index, name: series.name, step: step, fit: series.fit, references: series.references)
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
                    ForEach(curve.references.indices, id: \.self) { index in
                        let reference = curve.references[index]
                        let x = reference.point.x
                        let y = reference.point.probability * factor
                        RuleMark(xStart: .value("Значение", x), xEnd: .value("Граница", maximum), y: .value(title, y))
                            .foregroundStyle(by: .value("Ряд", curve.name)).opacity(0.55)
                            .lineStyle(StrokeStyle(lineWidth: 1, dash: [2, 3]))
                        RuleMark(x: .value("Значение", x), yStart: .value("Начало", 0), yEnd: .value(title, y))
                            .foregroundStyle(by: .value("Ряд", curve.name)).opacity(0.55)
                            .lineStyle(StrokeStyle(lineWidth: 1, dash: [2, 3]))
                        PointMark(x: .value("Значение", x), y: .value(title, y))
                            .foregroundStyle(by: .value("Ряд", curve.name))
                            .symbolSize(20)
                            .annotation(position: .top) {
                                if let label = label(reference) { Text(label).font(.caption2).monospacedDigit() }
                            }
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
    private func label(_ reference: EmpiricalCDF.Reference) -> String? {
        let value = reference.point.x.formatted(.number.precision(.fractionLength(0...3)))
        let probability = plot.scale == .percent
            ? reference.point.probability.formatted(.percent.precision(.fractionLength(0...2)))
            : reference.point.probability.formatted(.number.precision(.fractionLength(0...4)))
        switch reference.labels {
        case .hidden: return nil
        case .both: return value + " · " + probability
        case .value: return value
        case .probability: return probability
        }
    }

}
