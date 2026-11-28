import Charts
import SigmaCore
import SwiftUI

struct CapabilityHistogram: View {
    let result: NormalCapability.Result
    let accent: Color
    var height: CGFloat = 260
    private var options: NormalCapability.Options { result.options }
    private var subgroupCurve: String { options.betweenWithin == nil ? "Внутригрупповая" : "Между и внутри" }

    var body: some View {
        let references = [result.plotLower.map { ("LSL", $0) }, result.plotUpper.map { ("USL", $0) },
                          result.plotTarget.map { ("Цель", $0) }].compactMap { $0 }
        let width = result.bins[0].upper - result.bins[0].lower
        let sampleLow = result.bins[0].lower, sampleHigh = result.bins[result.bins.count - 1].upper
        let minX = min(references.map(\.1).min() ?? sampleLow, sampleLow)
        let maxX = max(references.map(\.1).max() ?? sampleHigh, sampleHigh)
        let pad = (maxX - minX) * 0.04
        let low = result.histogramScale?.minimum ?? (pad.isFinite && (minX - pad).isFinite ? minX - pad : sampleLow)
        let high = result.histogramScale?.maximum ?? (pad.isFinite && (maxX + pad).isFinite ? maxX + pad : sampleHigh)
        let curves = [(result.within, subgroupCurve), (result.overall, "Общая")]
        let visibleCurves = curves.filter { $0.0 != nil }.map(\.1)
        let colors: [Color] = visibleCurves.map { $0 == "Общая" ? .pink : .indigo }
        let outside = [options.lower != nil && result.plotLower == nil ? "LSL" : nil,
                       options.upper != nil && result.plotUpper == nil ? "USL" : nil,
                       options.target != nil && result.plotTarget == nil ? "Цель" : nil].compactMap { $0 }
        let referenceText = references.map { "\($0.0) \(number($0.1))" }.joined(separator: " · ")
        let distance = high - low
        return VStack(alignment: .leading, spacing: 8) {
            Text(result.sixpack == nil ? options.graphTitle ?? "Гистограмма и нормальные кривые" : "Гистограмма пригодности").font(.headline)
            Chart {
                ForEach(result.bins.filter { $0.upper > low && $0.lower < high }) { bin in
                    RectangleMark(xStart: .value("От", max(low, bin.lower)), xEnd: .value("До", min(high, bin.upper)),
                                  yStart: .value("Начало", 0), yEnd: .value("Частота", bin.count))
                        .foregroundStyle(accent.opacity(0.6))
                }
                ForEach(curves.indices, id: \.self) { index in
                    if let model = curves[index].0 {
                        ForEach(0...180, id: \.self) { i in
                            let x = low + distance * (Double(i) / 180)
                            let z = (x - result.mean) / model.sigma
                            let height = exp(-z * z / 2) * (width / model.sigma) * Double(result.count) / sqrt(2 * .pi)
                            if height.isFinite && x.isFinite {
                                LineMark(x: .value("Измерение", x), y: .value("Ожидаемая частота", height),
                                         series: .value("Вариация", curves[index].1))
                                    .foregroundStyle(by: .value("Вариация", curves[index].1))
                                    .lineStyle(StrokeStyle(lineWidth: 2, dash: index == 0 ? [4, 3] : []))
                            }
                        }
                    }
                }
                ForEach(references.indices, id: \.self) { i in
                    if (low...high).contains(references[i].1) {
                        RuleMark(x: .value(references[i].0, references[i].1))
                            .foregroundStyle(references[i].0 == "Цель" ? Color.teal : Color.orange)
                            .lineStyle(StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
                    }
                }
            }
            .chartXScale(domain: low...high)
            .chartForegroundStyleScale(domain: visibleCurves, range: colors)
            .chartXAxisLabel(result.johnsonParameters != nil ? "Измерение после Джонсона"
                            : result.lambda != nil ? "Измерение после Бокса — Кокса" : "Измерение")
            .chartYAxisLabel("Частота")
            .frame(height: height)
            .accessibilityLabel("Гистограмма с нормальными кривыми")
            if !referenceText.isEmpty { Text(referenceText).font(.caption) }
            if !outside.isEmpty { Text("За областью преобразования · \(outside.joined(separator: ", "))").font(.caption) }
        }
        .padding(12)
        .background(.quaternary.opacity(0.32), in: RoundedRectangle(cornerRadius: 10))
    }

    private func number(_ value: Double?) -> String {
        value?.formatted(.number.precision(.fractionLength(0...7))) ?? "—"
    }
}
