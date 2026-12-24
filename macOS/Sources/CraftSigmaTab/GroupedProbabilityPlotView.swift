import Charts
import SigmaCore
import SwiftUI

struct GroupedProbabilityPlotView: View {
    let plot: GroupedProbabilityPlot
    let brushing: GraphBrushing?
    let printedResultTitle: String?
    @State private var brushingEnabled = false

    var body: some View {
        let ticks = [0.01, 0.05, 0.10, 0.25, 0.50, 0.75, 0.90, 0.95, 0.99]
        let shape = plot.groups.first?.fit.firstParameter ?? 1
        let labels = ticks.reduce(into: [Double: Double]()) { labels, probability in
            let score = plot.distribution.score(probability, shape: shape)
            if score.isFinite { labels[score] = probability }
        }
        let firstScore = plot.groups.compactMap { $0.fit.points.first?.score }.min()!
        let lastScore = plot.groups.compactMap { $0.fit.points.last?.score }.max()!
        let lower = min(labels.keys.min() ?? firstScore, firstScore, plot.percentileLines.map(\.score).min() ?? firstScore)
        let upper = max(labels.keys.max() ?? lastScore, lastScore, plot.percentileLines.map(\.score).max() ?? lastScore)
        let curves = plot.groups.map { plot.curve(for: $0, scores: lower...upper) }
        let measurementLines = plot.percentileLines.filter { $0.labels == .both || $0.labels == .measurement }
        let probabilityLines = plot.percentileLines.filter { $0.labels == .both || $0.labels == .probability }
        let sourceRows = IndexSet(plot.groups.flatMap { $0.sourceRows.values })
        let activeBrush = sourceRows.isEmpty ? nil : brushing
        let dense = plot.groups.reduce(0) { $0 + $1.fit.points.count } > 600
        VStack(alignment: .leading, spacing: 10) {
            if printedResultTitle != plot.title { Text(plot.title).font(.headline) }
            let level = plot.confidence.map { " · " + $0.formatted(.percent) + " ДИ" } ?? ""
            let position = plot.position == .medianRank ? "" : " · " + plot.position.rawValue
            Text(plot.distribution.title + level + position).font(.caption).foregroundStyle(.secondary)
            if let activeBrush {
                GraphBrushControls(brushing: activeBrush, sourceRows: sourceRows, active: $brushingEnabled)
            }
            Chart {
                percentileMarks(lower: lower, curves: curves)
                ForEach(plot.groups.indices, id: \.self) { index in
                    let group = plot.groups[index]
                    ForEach(curves[index]) { point in
                        if let lower = point.lower {
                            LineMark(x: .value(plot.axis, lower), y: .value(plot.scale.label, point.score),
                                     series: .value("Кривая", index * 3 + 1))
                                .foregroundStyle(by: .value("Группа", group.label))
                                .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
                        }
                        if let upper = point.upper {
                            LineMark(x: .value(plot.axis, upper), y: .value(plot.scale.label, point.score),
                                     series: .value("Кривая", index * 3 + 2))
                                .foregroundStyle(by: .value("Группа", group.label))
                                .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
                        }
                        LineMark(x: .value(plot.axis, point.value), y: .value(plot.scale.label, point.score),
                                 series: .value("Кривая", index * 3))
                            .foregroundStyle(by: .value("Группа", group.label))
                    }
                    if dense {
                        if let first = group.fit.points.first, let last = group.fit.points.last {
                            PointMark(x: .value(plot.axis, first.value), y: .value(plot.scale.label, first.score)).opacity(0)
                            PointMark(x: .value(plot.axis, last.value), y: .value(plot.scale.label, last.score)).opacity(0)
                        }
                    } else {
                        ForEach(group.fit.points) { point in
                            PointMark(x: .value(plot.axis, point.value), y: .value(plot.scale.label, point.score))
                                .foregroundStyle(by: .value("Группа", group.label)).symbolSize(19)
                            if let activeBrush, let row = group.sourceRows[point.id], activeBrush.rows.contains(row) {
                                PointMark(x: .value(plot.axis, point.value), y: .value(plot.scale.label, point.score))
                                    .foregroundStyle(Color.orange).symbolSize(45)
                            }
                        }
                    }
                }
            }
            .chartXScale(domain: .automatic(includesZero: false))
            .chartYScale(domain: lower...upper)
            .chartXAxisLabel(plot.distribution.hasThreshold && !plot.unadjustedX ? plot.axis + " − порог" : plot.axis)
            .chartYAxisLabel(plot.scale.label)
            .chartXAxis {
                if plot.groups.count == 1, !measurementLines.isEmpty {
                    AxisMarks(values: Set(measurementLines.map(axisPosition)).sorted()) { value in
                        measurementMark(value)
                    }
                } else {
                    AxisMarks(values: .automatic(desiredCount: 6)) { value in measurementMark(value) }
                }
            }
            .chartYAxis {
                AxisMarks(position: .leading, values: labels.keys.sorted()) { value in
                    AxisGridLine()
                    AxisTick()
                    AxisValueLabel {
                        if let z = value.as(Double.self), let probability = labels[z] {
                            switch plot.scale {
                            case .percent: Text(probability.formatted(.percent))
                            case .probability: Text(display(probability))
                            case .scores: Text(display(z))
                            }
                        }
                    }
                }
            }
            .chartLegend(plot.groups.count > 1 ? .visible : .hidden)
            .chartOverlay { proxy in
                GeometryReader { geometry in
                    if let anchor = proxy.plotFrame {
                        let frame = geometry[anchor]
                        if dense {
                            denseMarks(proxy: proxy, frame: frame, selected: activeBrush?.rows ?? [])
                        }
                        if brushingEnabled, let activeBrush {
                            GraphBrushOverlay(frame: frame, points: {
                                plot.groups.flatMap { group in
                                    group.fit.points.compactMap { point -> (Int, CGPoint)? in
                                        guard let row = group.sourceRows[point.id],
                                              let position = proxy.position(for: (x: point.value, y: point.score)) else { return nil }
                                        return (row, CGPoint(x: frame.minX + position.x, y: frame.minY + position.y))
                                    }
                                }
                            }, update: activeBrush.update)
                        } else {
                            FittedLineHover(plot: plot, curves: curves, proxy: proxy)
                        }
                    }
                }
            }
            .frame(height: printedResultTitle == nil ? 275 : 235)
            AnalysisResultsTable(header: ["Группа", "N"] + plot.distribution.parameterHeaders + ["AD", "p"],
                                 rows: plot.groups.map { group in
                let fit = group.fit
                let pValue = fit.pValue.map { value in
                    if let bound = fit.pBound { return bound.rawValue + " " + display(value) }
                    if !plot.distribution.hasNonnormalFit, value < 0.005 { return "< " + display(0.005) }
                    return display(value)
                }
                let parameters = fit.parameters.map { display($0) }
                return [group.label, String(group.count)] + parameters
                    + [fit.statistic.map { display($0) } ?? "—", pValue ?? "—"]
            })
            if plot.groups.count > 1, !measurementLines.isEmpty || !probabilityLines.isEmpty {
                let headers = ["Группа"] + (probabilityLines.isEmpty ? [] : [plot.scale.label])
                    + (measurementLines.isEmpty ? [] : [plot.axis])
                let rows = plot.percentileLines.compactMap { line -> [String]? in
                    guard line.labels != .hidden else { return nil }
                    let probability = line.labels == .measurement ? "" : percentileLabel(line)
                    let measurement = line.labels == .probability ? "" : display(line.measurement)
                    return [plot.groups[line.group].label] + (probabilityLines.isEmpty ? [] : [probability])
                        + (measurementLines.isEmpty ? [] : [measurement])
                }
                AnalysisResultsTable(header: headers, rows: rows)
            }
        }
    }

    private func denseMarks(proxy: ChartProxy, frame: CGRect, selected: IndexSet) -> some View {
        Canvas { context, _ in
            var highlighted = Path()
            for group in plot.groups {
                var points = Path()
                for point in group.fit.points {
                    guard let position = proxy.position(for: (x: point.value, y: point.score)) else { continue }
                    let x = frame.minX + position.x
                    let y = frame.minY + position.y
                    points.addEllipse(in: CGRect(x: x - 2.5, y: y - 2.5, width: 5, height: 5))
                    if let row = group.sourceRows[point.id], selected.contains(row) {
                        highlighted.addEllipse(in: CGRect(x: x - 4, y: y - 4, width: 8, height: 8))
                    }
                }
                let style = proxy.foregroundStyle(for: group.label) ?? AnyShapeStyle(Color.accentColor)
                context.fill(points, with: .style(style))
            }
            context.fill(highlighted, with: .color(.orange))
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    @AxisMarkBuilder
    private func measurementMark(_ value: AxisValue) -> some AxisMark {
        AxisGridLine()
        AxisTick()
        AxisValueLabel {
            if let x = value.as(Double.self) {
                Text(display(plot.logarithmicX ? exp(x) : x))
            }
        }
    }

    private func axisPosition(_ line: GroupedProbabilityPlot.PercentileLine) -> Double {
        let threshold = plot.unadjustedX ? 0 : (plot.groups[line.group].fit.threshold ?? 0)
        return plot.logarithmicX ? log(line.measurement - threshold) : line.measurement
    }

    @ChartContentBuilder
    private func percentileMarks(lower: Double, curves: [[NonnormalProbabilityPlot.Quantile]]) -> some ChartContent {
        if !plot.percentileLines.isEmpty {
            let positions = plot.percentileLines.map(axisPosition)
            let firstPoint = plot.groups.compactMap { $0.fit.points.first?.value }.min()!
            let left = min(positions.min()!, firstPoint, curves.joined().map { $0.lower ?? $0.value }.min() ?? firstPoint)
            ForEach(plot.percentileLines.indices, id: \.self) { index in
                let line = plot.percentileLines[index]
                let x = positions[index]
                let group = plot.groups[line.group].label
                let style = StrokeStyle(lineWidth: 1, dash: [3, 3])
                RuleMark(xStart: .value(plot.axis, left), xEnd: .value(plot.axis, x),
                         y: .value(plot.scale.label, line.score))
                    .foregroundStyle(by: .value("Группа", group)).lineStyle(style)
                    .annotation(position: .topLeading) {
                        if plot.groups.count == 1, line.labels == .both || line.labels == .probability {
                            Text(percentileLabel(line)).font(.caption2).foregroundStyle(.secondary)
                        }
                    }
                RuleMark(x: .value(plot.axis, x), yStart: .value(plot.scale.label, lower),
                         yEnd: .value(plot.scale.label, line.score))
                    .foregroundStyle(by: .value("Группа", group)).lineStyle(style)
            }
        }
    }

    private func percentileLabel(_ line: GroupedProbabilityPlot.PercentileLine) -> String {
        let shape = plot.groups[line.group].fit.firstParameter ?? 1
        let probability = plot.distribution.probability(line.score, shape: shape)
        return switch plot.scale {
        case .percent: probability.formatted(.percent.precision(.fractionLength(0...2)))
        case .probability: display(probability)
        case .scores: display(line.score)
        }
    }

    private func display(_ value: Double, digits: Int = 4) -> String {
        value.formatted(.number.precision(.significantDigits(1...digits)))
    }
}

private struct FittedLineHover: View {
    private struct Hit {
        let group: Int
        let value: GroupedProbabilityPlot.FittedPercentile
        let point: CGPoint
    }

    let plot: GroupedProbabilityPlot
    let curves: [[NonnormalProbabilityPlot.Quantile]]
    let proxy: ChartProxy
    @State private var hover: Hit?

    var body: some View {
        GeometryReader { geometry in
            if let plotFrame = proxy.plotFrame {
                let frame = geometry[plotFrame]
                Rectangle().fill(.clear).contentShape(Rectangle())
                    .onContinuousHover { phase in
                        switch phase {
                        case .active(let pointer): inspect(pointer, in: frame)
                        case .ended: hover = nil
                        }
                    }
                if let hover {
                    Circle().fill(.primary).frame(width: 6, height: 6)
                        .position(hover.point)
                        .allowsHitTesting(false).accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(plot.groups[hover.group].label).fontWeight(.semibold)
                        Text("Вероятность: " + hover.value.probability.formatted(.percent.precision(.fractionLength(0...2))))
                        Text(plot.axis + ": " + number(hover.value.measurement))
                        if let bounds = hover.value.interval, let confidence = plot.confidence {
                            Text(confidence.formatted(.percent) + " ДИ: " + number(bounds.lowerBound) + " – " + number(bounds.upperBound))
                        }
                    }
                    .font(.caption).monospacedDigit()
                    .padding(8)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 6))
                    .frame(maxWidth: .infinity, maxHeight: .infinity,
                           alignment: hover.point.x < frame.midX ? .topTrailing : .topLeading)
                    .allowsHitTesting(false)
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }

    private func inspect(_ pointer: CGPoint, in frame: CGRect) {
        guard frame.contains(pointer), let score = proxy.value(atY: pointer.y - frame.minY, as: Double.self) else {
            hover = nil
            return
        }
        var nearest: CGFloat = 8
        var hit: Hit?
        for index in plot.groups.indices {
            guard let value = plot.fittedPercentile(at: score, in: plot.groups[index], along: curves[index]),
                  let x = proxy.position(forX: value.position) else { continue }
            let position = frame.minX + x
            let distance = abs(position - pointer.x)
            guard distance < nearest else { continue }
            nearest = distance
            hit = Hit(group: index, value: value, point: CGPoint(x: position, y: pointer.y))
        }
        hover = hit
    }

    private func number(_ value: Double) -> String {
        value.formatted(.number.precision(.significantDigits(1...6)))
    }
}
