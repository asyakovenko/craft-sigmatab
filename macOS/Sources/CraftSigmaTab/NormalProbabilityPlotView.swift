import Charts
import SigmaCore
import SwiftUI

extension NormalityTest {
    var interpretationNote: String? {
        var notes = [String]()
        if method == .ryanJoiner && count > 1000 && !usesCraftThresholds {
            notes.append("Результат сохранён с прежними порогами. Повторите проверку на исходных данных.")
        }
        if count == 3 {
            notes.append("Для оценки нормальности трёх наблюдений мало. Соберите больше данных.")
        }
        if hasRepeatedValues {
            notes.append("Значения повторяются. Если вы округляли данные, повторите проверку на исходных измерениях.")
        }
        return notes.isEmpty ? nil : notes.joined(separator: " ")
    }
}

struct NormalProbabilityPlotView: View {
    let plot: NormalProbabilityPlot
    let count: Int
    let title: String
    let accent: Color
    var showsTest = false
    var confidence: Double? = 0.95
    var normality: NormalityTest?
    var variableLabel: String?
    var minimumHeight: CGFloat = 220

    var body: some View {
        let axis = [-2.326347874, -1.281551566, -0.67448975, 0, 0.67448975, 1.281551566, 2.326347874]
        let references = (normality?.references ?? []).map { ($0, Statistics.normalQuantile($0.probability)) }
        let low = min(plot.points[0].quantile, axis[0], references.map(\.1).min() ?? 0)
        let high = max(plot.points[plot.points.count - 1].quantile, axis[6], references.map(\.1).max() ?? 0)
        let multiplier = confidence.map { Statistics.normalQuantile((1 + $0) / 2) } ?? 0
        let fitted = (0...40).map { index in
            let score = low + (high - low) * Double(index) / 40
            let estimate = plot.mean + score * plot.sigma
            let margin = multiplier * plot.sigma * sqrt((1 + score * score / 2) / Double(count))
            return (score: score, value: estimate, lower: estimate - margin, upper: estimate + margin)
        }
        let minValue = min(plot.points[0].value, fitted[0].lower)
        let maxValue = max(plot.points[plot.points.count - 1].value, fitted[40].upper)
        let padding = (maxValue - minValue) * 0.06
        return VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.headline)
            if let normality {
                let statistic = plot.test.statistic.formatted(.number.precision(.fractionLength(3)))
                let label = normality.usesCraftThresholds ? normality.methodLabel + "  ·  R =" : normality.methodLabel
                Text("\(label) \(statistic)  ·  p \(normality.displayPValue)  ·  N \(count)")
                    .font(.caption).monospacedDigit().foregroundStyle(.secondary)
                if let note = normality.interpretationNote {
                    Text(note).font(.caption).fixedSize(horizontal: false, vertical: true)
                }
            } else if showsTest {
                let ad = plot.test.statistic.formatted(.number.precision(.fractionLength(3)))
                let p = NormalityTest.probabilityLabel(plot.test.pValue)
                Text("AD \(ad)  ·  p \(p)").font(.caption).monospacedDigit().foregroundStyle(.secondary)
            }
            Chart {
                ForEach(fitted.indices, id: \.self) { index in
                    let point = fitted[index]
                    if confidence != nil {
                        AreaMark(xStart: .value("Нижняя граница", point.lower), xEnd: .value("Верхняя граница", point.upper),
                                 y: .value("Квантиль", point.score))
                            .foregroundStyle(accent.opacity(0.13))
                    }
                    LineMark(x: .value("Измерение", point.value), y: .value("Квантиль", point.score))
                        .foregroundStyle(.secondary)
                }
                ForEach(plot.points) { point in
                    PointMark(x: .value("Измерение", point.value), y: .value("Квантиль", point.quantile))
                        .foregroundStyle(accent)
                        .symbolSize(22)
                }
                ForEach(references.indices, id: \.self) { index in
                    let (reference, score) = references[index]
                    RuleMark(xStart: .value("Минимум", minValue), xEnd: .value("Оценка", reference.value),
                             y: .value("Квантиль", score))
                        .foregroundStyle(accent.opacity(0.65)).lineStyle(.init(lineWidth: 1, dash: [4, 3]))
                    RuleMark(x: .value("Оценка", reference.value), yStart: .value("Минимум", low), yEnd: .value("Квантиль", score))
                        .foregroundStyle(accent.opacity(0.65)).lineStyle(.init(lineWidth: 1, dash: [4, 3]))
                }
            }
            .chartXScale(domain: (minValue - padding)...(maxValue + padding))
            .chartYScale(domain: low...high)
            .chartXAxis {
                if normality?.labelsReferenceValues == true {
                    AxisMarks(values: references.map { $0.0.value }) { mark in
                        AxisTick()
                        if let value = mark.as(Double.self), let reference = references.first(where: { $0.0.value == value })?.0 {
                            AxisValueLabel {
                                Text(reference.probability.formatted(.percent.precision(.fractionLength(0...2))))
                            }
                        }
                    }
                } else {
                    CapabilityHistogram.labels(minValue, maxValue)
                }
            }
            .chartYAxis {
                AxisMarks(values: axis) { mark in
                    AxisGridLine()
                    AxisValueLabel {
                        if let score = mark.as(Double.self) {
                            let probability = erfc(-score / sqrt(2)) / 2
                            switch normality?.scale ?? .percent {
                            case .percent:
                                Text(probability.formatted(.percent.precision(.fractionLength(0))))
                            case .probability:
                                Text(probability.formatted(.number.precision(.fractionLength(0...2))))
                            case .scores:
                                Text(score.formatted(.number.precision(.fractionLength(0...2))))
                            }
                        }
                    }
                }
            }
            .chartXAxisLabel(variableLabel ?? normality?.column ?? "Измерение")
            .chartYAxisLabel(normality?.scale.label ?? "Накопленная доля")
            .frame(minWidth: 250, minHeight: minimumHeight)
            .accessibilityLabel("Нормальный вероятностный график. \(title)")
        }
        .padding(12)
        .background(.quaternary.opacity(0.32), in: RoundedRectangle(cornerRadius: 10))
    }
}
