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
        let axis = ChartXAxisTransform(domain: domain(adding: [bins.first?.lower, bins.last?.upper].compactMap { $0 }))
        return Chart {
            ForEach(bins) { bin in
                RectangleMark(xStart: .value("От", axis.coordinate(bin.lower)), xEnd: .value("До", axis.coordinate(bin.upper)),
                              yStart: .value("Частота", 0), yEnd: .value("Частота", bin.count))
                    .foregroundStyle(accent.opacity(0.35))
            }
            if let reference = plots.reference {
                RuleMark(x: .value("H₀", axis.coordinate(reference))).foregroundStyle(Color.orange)
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 3]))
            }
            if showsInference {
                RuleMark(xStart: .value("Граница ДИ", axis.coordinate(sample.lower ?? axis.domain.lowerBound)),
                         xEnd: .value("Граница ДИ", axis.coordinate(sample.upper ?? axis.domain.upperBound)),
                         y: .value("Частота", frequency * 1.08))
                    .foregroundStyle(accent)
                    .lineStyle(StrokeStyle(lineWidth: 2))
                PointMark(x: .value("Среднее", axis.coordinate(sample.mean)), y: .value("Частота", frequency * 1.08))
                    .foregroundStyle(accent)
                    .symbol(.diamond)
            }
        }
        .chartXScale(domain: axis.coordinate(axis.domain.lowerBound)...axis.coordinate(axis.domain.upperBound))
        .chartXAxis { labels(axis, horizontal: true) }
        .chartYScale(domain: 0...(frequency * 1.21))
        .chartXAxisLabel(sample.label)
        .chartYAxisLabel("Частота")
        .accessibilityLabel("Гистограмма, \(sample.label)")
    }

    private func comparison(_ kind: TTestPlots.Kind) -> some View {
        let axis = ChartXAxisTransform(domain: domain(adding: []))
        let scale = axis.coordinate(axis.domain.lowerBound)...axis.coordinate(axis.domain.upperBound)
        return Chart {
            ForEach(plots.samples.indices, id: \.self) { index in
                let sample = plots.samples[index], x = Double(index)
                if kind == .boxplot, let box = sample.box { BoxPlotMarks(summary: box, x: x, accent: accent, divisor: axis.scale) }
                if showsInference { intervalMarks(sample, x: x + 0.25, axis: axis) }
            }
            if let reference = plots.reference {
                RuleMark(y: .value("H₀", axis.coordinate(reference))).foregroundStyle(Color.orange)
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 3]))
            }
        }
        .chartXScale(domain: -0.55...(Double(plots.samples.count) - 0.45))
        .chartYScale(domain: scale)
        .chartYAxis { labels(axis, horizontal: false) }
        .chartXAxis {
            AxisMarks(values: plots.samples.indices.map(Double.init)) { value in
                if let x = value.as(Double.self), let index = Int(exactly: x), plots.samples.indices.contains(index) {
                    AxisValueLabel { Text(plots.samples[index].label) }
                }
            }
        }
        .chartOverlay { proxy in
            ComparisonPlotPoints(groups: plots.samples.map { kind == .individual ? $0.values : $0.box?.outliers ?? [] },
                                 scale: scale, accent: accent, spread: kind == .individual, proxy: proxy, divisor: axis.scale)
        }
        .accessibilityLabel(kind.title)
    }

    @ChartContentBuilder
    private func intervalMarks(_ sample: TTestPlots.Sample, x: Double, axis: ChartXAxisTransform) -> some ChartContent {
        RuleMark(x: .value("Выборка", x), yStart: .value("Граница ДИ", axis.coordinate(sample.lower ?? axis.domain.lowerBound)),
                 yEnd: .value("Граница ДИ", axis.coordinate(sample.upper ?? axis.domain.upperBound)))
            .foregroundStyle(accent)
            .lineStyle(StrokeStyle(lineWidth: 2))
        PointMark(x: .value("Выборка", x), y: .value("Среднее", axis.coordinate(sample.mean)))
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
        let padding = max(hi * 0.04 - lo * 0.04, max(lo.ulp, hi.ulp) * 4)
        let lower = max(-Double.greatestFiniteMagnitude, lo - padding)
        let upper = min(Double.greatestFiniteMagnitude, hi + padding)
        return lower...upper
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

    @AxisContentBuilder
    private func labels(_ axis: ChartXAxisTransform, horizontal: Bool) -> some AxisContent {
        if axis.isScaled {
            AxisMarks(values: .automatic(desiredCount: 5)) { tick in
                AxisGridLine()
                AxisTick()
                if let x = tick.as(Double.self) {
                    AxisValueLabel(anchor: horizontal ? .top : .leading, collisionResolution: .greedy) {
                        Text(format(axis.value(x))).fixedSize()
                    }
                }
            }
        } else {
            AxisMarks()
        }
    }

    private func format(_ value: Double) -> String {
        if abs(value) >= 1e12 || (value != 0 && abs(value) < 1e-6) {
            return value.formatted(.number.notation(.scientific).precision(.significantDigits(1...5)))
        }
        return value.formatted(.number.precision(.significantDigits(1...8)))
    }
}

struct BoxPlotMarks: ChartContent {
    let summary: BoxPlotSummary
    let x: Double
    let accent: Color

    var divisor: Double = 1

    var body: some ChartContent {
        RuleMark(x: .value("Выборка", x), yStart: .value("Нижний ус", min(summary.low / divisor, summary.lowerQuartile / divisor)),
                 yEnd: .value("Первый квартиль", max(summary.low / divisor, summary.lowerQuartile / divisor))).foregroundStyle(accent)
        RuleMark(x: .value("Выборка", x), yStart: .value("Третий квартиль", min(summary.high / divisor, summary.upperQuartile / divisor)),
                 yEnd: .value("Верхний ус", max(summary.high / divisor, summary.upperQuartile / divisor))).foregroundStyle(accent)
        RuleMark(xStart: .value("Выборка", x - 0.07), xEnd: .value("Выборка", x + 0.07), y: .value("Нижний ус", summary.low / divisor))
            .foregroundStyle(accent)
        RuleMark(xStart: .value("Выборка", x - 0.07), xEnd: .value("Выборка", x + 0.07), y: .value("Верхний ус", summary.high / divisor))
            .foregroundStyle(accent)
        RectangleMark(xStart: .value("Выборка", x - 0.14), xEnd: .value("Выборка", x + 0.14),
                      yStart: .value("Первый квартиль", summary.lowerQuartile / divisor),
                      yEnd: .value("Третий квартиль", summary.upperQuartile / divisor))
            .foregroundStyle(accent.opacity(0.35))
        RuleMark(xStart: .value("Выборка", x - 0.14), xEnd: .value("Выборка", x + 0.14), y: .value("Медиана", summary.median / divisor))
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
    var sourceRows: [[Int]?]? = nil
    var brushing: GraphBrushing? = nil
    var brushingEnabled = false
    var divisor: Double = 1

    var body: some View {
        GeometryReader { geometry in
            if let anchor = proxy.plotFrame {
                let frame = geometry[anchor]
                let centers = groups.indices.map { proxy.position(forX: Double($0)) ?? 0 }
                let top = proxy.position(forY: scale.upperBound) ?? 0
                let bottom = proxy.position(forY: scale.lowerBound) ?? frame.height
                let selected = brushing?.rows ?? []
                ZStack(alignment: .topLeading) {
                    Canvas { context, size in
                        var marks = groups.map { _ in Path() }
                        var highlights = Path()
                        forEachPoint(size: size, centers: centers, top: top, bottom: bottom) { group, index, point in
                            let radius = groups[group].count > 500 ? 1.0 : 2.4
                            let mark = CGRect(x: point.x - radius, y: point.y - radius,
                                              width: radius * 2, height: radius * 2)
                            marks[group].addEllipse(in: mark)
                            if let row = sourceRows?[group]?[index], selected.contains(row) {
                                highlights.addEllipse(in: mark.insetBy(dx: -1, dy: -1))
                            }
                        }
                        for group in marks { context.fill(group, with: .color(accent.opacity(0.65))) }
                        context.fill(highlights, with: .color(.orange))
                    }
                    .allowsHitTesting(false)
                    if brushingEnabled, let brushing, let sourceRows, sourceRows.contains(where: { $0?.isEmpty == false }) {
                        GraphBrushOverlay(frame: CGRect(origin: .zero, size: frame.size), points: {
                            var points: [(row: Int, position: CGPoint)] = []
                            forEachPoint(size: frame.size, centers: centers, top: top, bottom: bottom) { group, index, point in
                                if let row = sourceRows[group]?[index] { points.append((row, point)) }
                            }
                            return points
                        }, update: brushing.update)
                    }
                }
                .clipped()
                .frame(width: frame.width, height: frame.height)
                .position(x: frame.midX, y: frame.midY)
                .allowsHitTesting(brushingEnabled && brushing != nil)
                .accessibilityHidden(true)
            }
        }
    }

    private func forEachPoint(size: CGSize, centers: [CGFloat], top: CGFloat, bottom: CGFloat,
                              _ visit: (Int, Int, CGPoint) -> Void) {
        let random = GKLinearCongruentialRandomSource(seed: 1)
        let width = jitter.map { size.width * $0.x } ?? min(size.width / CGFloat(max(1, groups.count)) * 0.13, 24)
        let height = size.height * (jitter?.y ?? 0)
        let span = scale.upperBound - scale.lowerBound
        for (group, values) in groups.enumerated() {
            for (index, value) in values.enumerated() {
                let offsetX = spread && width > 0 ? (Double(random.nextUniform()) * 2 - 1) * width : 0
                let offsetY = height > 0 ? (Double(random.nextUniform()) * 2 - 1) * height : 0
                let fraction = span > 0 ? (value / divisor - scale.lowerBound) / span : 0.5
                visit(group, index, CGPoint(x: centers[group] + offsetX, y: bottom + (top - bottom) * fraction + offsetY))
            }
        }
    }
}
