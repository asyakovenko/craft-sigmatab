import Charts
import GameplayKit
import SigmaCore
import SwiftUI

struct TTestPlotsView: View {
    let plots: TTestPlots
    let accent: Color
    var showsInference = true

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            ForEach(plots.kinds, id: \.self) { kind in
                VStack(alignment: .leading, spacing: 6) {
                    Text(kind.title).font(.headline)
                    if kind == .histogram {
                        ForEach(plots.samples.indices, id: \.self) { index in
                            histogram(plots.samples[index]).frame(height: 200)
                        }
                    } else {
                        comparison(kind).frame(height: 245)
                    }
                }
            }
            if showsInference {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(plots.samples.indices, id: \.self) { index in
                        sampleNote(plots.samples[index])
                    }
                    if let reference = plots.reference { Text("Значение при H₀  \(format(reference))").foregroundStyle(.orange) }
                }
                .font(.caption)
                .textSelection(.enabled)
            }
        }
    }

    private func histogram(_ sample: TTestPlots.Sample) -> some View {
        let bins = sample.bins ?? []
        let frequency = Double(bins.map(\.count).max() ?? 1)
        let scale = domain(adding: [bins.first?.lower, bins.last?.upper].compactMap { $0 })
        return Chart {
            ForEach(bins) { bin in
                RectangleMark(xStart: .value("От", bin.lower), xEnd: .value("До", bin.upper),
                              yStart: .value("Частота", 0), yEnd: .value("Частота", bin.count))
                    .foregroundStyle(accent.opacity(0.35))
            }
            if let reference = plots.reference {
                RuleMark(x: .value("H₀", reference)).foregroundStyle(Color.orange)
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 3]))
            }
            if showsInference {
                RuleMark(xStart: .value("Граница ДИ", sample.lower ?? scale.lowerBound),
                         xEnd: .value("Граница ДИ", sample.upper ?? scale.upperBound),
                         y: .value("Частота", frequency * 1.08))
                    .foregroundStyle(accent)
                    .lineStyle(StrokeStyle(lineWidth: 2))
                PointMark(x: .value("Среднее", sample.mean), y: .value("Частота", frequency * 1.08))
                    .foregroundStyle(accent)
                    .symbol(.diamond)
            }
        }
        .chartXScale(domain: scale)
        .chartYScale(domain: 0...(frequency * 1.21))
        .chartXAxisLabel(sample.label)
        .chartYAxisLabel("Частота")
        .accessibilityLabel("Гистограмма, \(sample.label)")
    }

    private func comparison(_ kind: TTestPlots.Kind) -> some View {
        let scale = domain(adding: [])
        return Chart {
            ForEach(plots.samples.indices, id: \.self) { index in
                let sample = plots.samples[index], x = Double(index)
                if kind == .boxplot, let box = sample.box { BoxPlotMarks(summary: box, x: x, accent: accent) }
                if showsInference { intervalMarks(sample, x: x + 0.25, scale: scale) }
            }
            if let reference = plots.reference {
                RuleMark(y: .value("H₀", reference)).foregroundStyle(Color.orange)
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 3]))
            }
        }
        .chartXScale(domain: -0.55...(Double(plots.samples.count) - 0.45))
        .chartYScale(domain: scale)
        .chartXAxis {
            AxisMarks(values: plots.samples.indices.map(Double.init)) { value in
                if let x = value.as(Double.self), let index = Int(exactly: x), plots.samples.indices.contains(index) {
                    AxisValueLabel { Text(plots.samples[index].label) }
                }
            }
        }
        .chartOverlay { proxy in
            ComparisonPlotPoints(groups: plots.samples.map { kind == .individual ? $0.values : $0.box?.outliers ?? [] },
                                 scale: scale, accent: accent, spread: kind == .individual, proxy: proxy)
        }
        .accessibilityLabel(kind.title)
    }

    @ChartContentBuilder
    private func intervalMarks(_ sample: TTestPlots.Sample, x: Double, scale: ClosedRange<Double>) -> some ChartContent {
        RuleMark(x: .value("Выборка", x), yStart: .value("Граница ДИ", sample.lower ?? scale.lowerBound),
                 yEnd: .value("Граница ДИ", sample.upper ?? scale.upperBound))
            .foregroundStyle(accent)
            .lineStyle(StrokeStyle(lineWidth: 2))
        PointMark(x: .value("Выборка", x), y: .value("Среднее", sample.mean))
            .foregroundStyle(accent)
            .symbol(.diamond)
    }

    private func domain(adding edges: [Double]) -> ClosedRange<Double> {
        var values = edges
        if let reference = plots.reference { values.append(reference) }
        for sample in plots.samples {
            values += [sample.values.min(), sample.values.max()].compactMap { $0 }
            if showsInference { values += [sample.mean, sample.lower, sample.upper].compactMap { $0 } }
        }
        let lo = values.min() ?? 0, hi = values.max() ?? 1
        let padding = max((hi - lo) * 0.04, max(lo.ulp, hi.ulp) * 4)
        if ((hi + padding) - (lo - padding)).isFinite, padding > 0 { return (lo - padding)...(hi + padding) }
        return lo...hi
    }

    private func sampleNote(_ sample: TTestPlots.Sample) -> some View {
        let confidence = plots.confidence.formatted(.percent)
        let interval: String
        switch (sample.lower, sample.upper) {
        case (.some(let lower), .some(let upper)): interval = "[\(format(lower)); \(format(upper))]"
        case (.some(let lower), nil): interval = "≥ \(format(lower))"
        case (nil, .some(let upper)): interval = "≤ \(format(upper))"
        default: interval = "—"
        }
        return Text("\(sample.label) · N = \(sample.values.count) · Среднее \(format(sample.mean)) · \(confidence) ДИ \(interval)")
            .foregroundStyle(.secondary)
    }

    private func format(_ value: Double) -> String {
        value.formatted(.number.precision(.significantDigits(1...8)))
    }
}

struct BoxPlotMarks: ChartContent {
    let summary: BoxPlotSummary
    let x: Double
    let accent: Color

    var body: some ChartContent {
        RuleMark(x: .value("Выборка", x), yStart: .value("Нижний ус", min(summary.low, summary.lowerQuartile)),
                 yEnd: .value("Первый квартиль", max(summary.low, summary.lowerQuartile))).foregroundStyle(accent)
        RuleMark(x: .value("Выборка", x), yStart: .value("Третий квартиль", min(summary.high, summary.upperQuartile)),
                 yEnd: .value("Верхний ус", max(summary.high, summary.upperQuartile))).foregroundStyle(accent)
        RuleMark(xStart: .value("Выборка", x - 0.07), xEnd: .value("Выборка", x + 0.07), y: .value("Нижний ус", summary.low))
            .foregroundStyle(accent)
        RuleMark(xStart: .value("Выборка", x - 0.07), xEnd: .value("Выборка", x + 0.07), y: .value("Верхний ус", summary.high))
            .foregroundStyle(accent)
        RectangleMark(xStart: .value("Выборка", x - 0.14), xEnd: .value("Выборка", x + 0.14),
                      yStart: .value("Первый квартиль", summary.lowerQuartile),
                      yEnd: .value("Третий квартиль", summary.upperQuartile))
            .foregroundStyle(accent.opacity(0.35))
        RuleMark(xStart: .value("Выборка", x - 0.14), xEnd: .value("Выборка", x + 0.14), y: .value("Медиана", summary.median))
            .foregroundStyle(accent)
            .lineStyle(StrokeStyle(lineWidth: 2))
    }
}

struct ComparisonPlotPoints: View {
    let groups: [[Double]]
    let scale: ClosedRange<Double>
    let accent: Color
    let spread: Bool
    var jitter: MinitabProjectGraph.IndividualValuePlot.Jitter? = nil
    let proxy: ChartProxy

    var body: some View {
        GeometryReader { geometry in
            if let anchor = proxy.plotFrame {
                let frame = geometry[anchor]
                let centers = groups.indices.map { proxy.position(forX: Double($0)) ?? 0 }
                let top = proxy.position(forY: scale.upperBound) ?? 0
                let bottom = proxy.position(forY: scale.lowerBound) ?? frame.height
                Canvas { context, size in
                    let random = GKLinearCongruentialRandomSource(seed: 1)
                    for (index, values) in groups.enumerated() {
                        var marks = Path()
                        let radius = values.count > 500 ? 1.0 : 2.4
                        let width = jitter.map { size.width * $0.x } ?? min(size.width / CGFloat(groups.count) * 0.13, 24)
                        let height = size.height * (jitter?.y ?? 0)
                        let span = scale.upperBound - scale.lowerBound
                        for value in values {
                            let offsetX = spread && width > 0 ? (Double(random.nextUniform()) * 2 - 1) * width : 0
                            let offsetY = height > 0 ? (Double(random.nextUniform()) * 2 - 1) * height : 0
                            let x = centers[index] + offsetX
                            let fraction = span > 0 ? (value - scale.lowerBound) / span : 0.5
                            let y = bottom + (top - bottom) * fraction + offsetY
                            marks.addEllipse(in: CGRect(x: x - radius, y: y - radius,
                                                        width: radius * 2, height: radius * 2))
                        }
                        context.fill(marks, with: .color(accent.opacity(0.65)))
                    }
                }
                .clipped()
                .frame(width: frame.width, height: frame.height)
                .position(x: frame.midX, y: frame.midY)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
        }
    }
}
