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
        let domain = result.histogramScale?.range ?? CapabilityHistogramScale.padded(minX...maxX)
        let low = domain.lowerBound, high = domain.upperBound
        let axis = ChartXAxisTransform(domain: domain)
        let start = axis.coordinate(low), end = axis.coordinate(high)
        let curves = [(result.within, subgroupCurve), (result.overall, "Общая")]
        let visibleCurves = curves.filter { $0.0 != nil }.map(\.1)
        let colors: [Color] = visibleCurves.map { $0 == "Общая" ? .pink : .indigo }
        let outside = [options.lower != nil && result.plotLower == nil ? "LSL" : nil,
                       options.upper != nil && result.plotUpper == nil ? "USL" : nil,
                       options.target != nil && result.plotTarget == nil ? "Цель" : nil].compactMap { $0 }
        let referenceText = references.map { "\($0.0) \(number($0.1))" }.joined(separator: " · ")
        let distance = end - start
        return VStack(alignment: .leading, spacing: 8) {
            Text(result.sixpack == nil ? options.graphTitle ?? "Гистограмма и нормальные кривые" : "Гистограмма пригодности").font(.headline)
            Chart {
                ForEach(result.bins.filter { $0.upper > low && $0.lower < high }) { bin in
                    RectangleMark(xStart: .value("От", axis.coordinate(max(low, bin.lower))),
                                  xEnd: .value("До", axis.coordinate(min(high, bin.upper))),
                                  yStart: .value("Начало", 0), yEnd: .value("Частота", bin.count))
                        .foregroundStyle(accent.opacity(0.6))
                }
                ForEach(curves.indices, id: \.self) { index in
                    if let model = curves[index].0 {
                        ForEach(0...180, id: \.self) { i in
                            let x = start + distance * (Double(i) / 180)
                            let z = standardized(axis.value(x), sigma: model.sigma)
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
                        RuleMark(x: .value(references[i].0, axis.coordinate(references[i].1)))
                            .foregroundStyle(references[i].0 == "Цель" ? Color.teal : Color.orange)
                            .lineStyle(StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
                    }
                }
            }
            .chartXScale(domain: start...end)
            .chartXAxis { Self.labels(start, end, measurement: axis.value) }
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

    static func labels(_ first: Double, _ last: Double,
                       measurement: @escaping (Double) -> Double = { $0 }) -> some AxisContent {
        let low = measurement(first), high = measurement(last)
        let narrow = abs(high - low) < max(abs(low), abs(high)) * 1e-4
        return AxisMarks(values: .automatic(desiredCount: narrow ? 3 : 5)) { tick in
            AxisGridLine()
            AxisTick()
            if let x = tick.as(Double.self) {
                let value = measurement(x)
                let anchor: UnitPoint = tick.index == 0 ? .topLeading : tick.index == tick.count - 1 ? .topTrailing : .top
                AxisValueLabel(anchor: anchor, collisionResolution: .greedy) {
                    let scientific = value != 0 && (abs(value) < 1e-4 || abs(value) >= 1e17)
                    let digits = narrow ? 17 : 6
                    Text(value.formatted(.number.grouping(.never)
                        .notation(scientific ? .scientific : .automatic)
                        .precision(.significantDigits(1...digits)))).fixedSize()
                }
            }
        }
    }

    private func standardized(_ x: Double, sigma: Double) -> Double {
        let delta = x - result.mean
        return delta.isFinite ? delta / sigma : ((x / 2 - result.mean / 2) / sigma) * 2
    }

    private func number(_ value: Double) -> String {
        AnalysisMetric.reportText(value, precise: true)
    }
}
