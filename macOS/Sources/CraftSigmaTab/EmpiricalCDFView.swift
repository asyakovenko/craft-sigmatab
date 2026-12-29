import Charts
import SigmaCore
import SwiftUI

struct ChartXAxisTransform {
    let domain: ClosedRange<Double>
    let scale: Double

    init(domain: ClosedRange<Double>) {
        self.domain = domain
        scale = (domain.upperBound - domain.lowerBound).isFinite ? 1 : Double(sign: .plus, exponent: 1023, significand: 1)
    }

    var isScaled: Bool { scale != 1 }
    func coordinate(_ value: Double) -> Double { isScaled ? value / scale : value }
    func value(_ coordinate: Double) -> Double {
        guard isScaled else { return coordinate }
        let bounded = min(max(coordinate, self.coordinate(domain.lowerBound)), self.coordinate(domain.upperBound))
        return bounded * scale
    }
}

struct EmpiricalCDFView: View {
    let plot: EmpiricalCDF
    let inputs: [String]
    let brushing: GraphBrushing?
    @Environment(\.workspacePrintLayout) private var isPrinting
    var chartHeight: CGFloat = 280
    var sourceRowCount: Int? = nil
    var source: Worksheet? = nil
    var run: AnalysisRun? = nil
    var xAxisTitle: String { plot.xAxisLabel ?? (inputs.count == 1 && !inputs[0].isEmpty ? inputs[0] : "Значение") }
    var hasCompleteSourceRows: Bool {
        guard plot.sourceMetadataValid, plot.series.allSatisfy({ $0.hasCompleteSourceRows(maxRow: sourceRowCount) }) else { return false }
        if inputs.count == 1 {
            var seen = Set<Int>()
            for series in plot.series {
                for point in series.points {
                    for row in point.sourceRows where !seen.insert(row).inserted { return false }
                }
            }
        }
        if let source, let run {
            guard plot.matchesSourceValues(run: run, sheet: source) == true else { return false }
        } else if brushing != nil { return false }
        return true
    }
    var legendRange: Range<Int>? = nil
    var showAnnotations = true
    var showReferenceList = true
    private static let exportColors: [Color] = [.blue, .red, .purple, .green, .pink, .brown, .cyan, .indigo]
    @State private var brushingEnabled = false

    private func summaryNumber(_ value: Double) -> String {
        let scientific = value != 0 && (abs(value) < 1e-6 || abs(value) >= 1e9)
        return scientific
            ? value.formatted(.number.notation(.scientific).precision(.significantDigits(1...4)))
            : value.formatted(.number.precision(.significantDigits(1...4)))
    }

    private var usesTwoGroupLineStyles: Bool {
        inputs.count == 1 && plot.series.count == 2 && plot.series.allSatisfy { $0.summary != nil }
    }

    private var hasNormalSubtitle: Bool {
        plot.subtitles.contains { ["Normal", "Нормальное распределение"].contains($0.trimmingCharacters(in: .whitespaces)) }
    }

    static func nearestObservation(series: [EmpiricalCDF.Series], xRange: ClosedRange<Double>, pointer: CGPoint,
                                   frame: CGRect, position: (EmpiricalCDF.Point) -> CGPoint?)
        -> (series: Int, point: EmpiricalCDF.Point, position: CGPoint)? {
        guard (frame.minX...frame.maxX).contains(pointer.x),
              (frame.minY...frame.maxY).contains(pointer.y) else { return nil }
        var distance: CGFloat = 8
        var result: (series: Int, point: EmpiricalCDF.Point, position: CGPoint)?
        for (index, curve) in series.enumerated() {
            let points = curve.points
            var lower = 0, upper = points.count
            while lower < upper {
                let middle = lower + (upper - lower) / 2
                if points[middle].x < xRange.lowerBound { lower = middle + 1 } else { upper = middle }
            }
            while lower < points.count, points[lower].x <= xRange.upperBound {
                let point = points[lower]
                if let location = position(point), (frame.minX...frame.maxX).contains(location.x),
                   (frame.minY...frame.maxY).contains(location.y) {
                    let candidate = hypot(location.x - pointer.x, location.y - pointer.y)
                    if candidate < distance {
                        distance = candidate
                        result = (index, point, location)
                    }
                }
                lower += 1
            }
        }
        return result
    }

    private func majorTicks(_ values: [Double]?, count: Int?, domain: ClosedRange<Double>) -> [Double]? {
        if let values { return values }
        guard let count else { return nil }
        return (0..<count).map { index in
            let fraction = Double(index) / Double(count - 1)
            return domain.lowerBound * (1 - fraction) + domain.upperBound * fraction
        }
    }

    private func automaticDateTicks() -> [Double] {
        var seen = Set<String>()
        return MarginalPlotView.automaticTicks(in: plot.xDomain).filter { seen.insert(plot.dateText($0) ?? "").inserted }
    }

    private func minorTicks(_ major: [Double]?, count: Int?, domain: ClosedRange<Double>) -> [Double] {
        let positions = Array(Set((major ?? []).filter(domain.contains))).sorted()
        let count = count ?? 1
        guard count > 0 else { return [] }
        return zip(positions, positions.dropFirst()).flatMap { low, high in
            (1...count).map { index in
                let fraction = Double(index) / Double(count + 1)
                return low * (1 - fraction) + high * fraction
            }
        }
    }

    private func xLabelAnchor(_ value: Double?, domain: ClosedRange<Double>, top: Bool) -> UnitPoint {
        guard let value else { return top ? .bottom : .top }
        if value < domain.lowerBound * 0.85 + domain.upperBound * 0.15 { return top ? .bottomLeading : .topLeading }
        if value > domain.lowerBound * 0.15 + domain.upperBound * 0.85 { return top ? .bottomTrailing : .topTrailing }
        return top ? .bottom : .top
    }

    private struct Curve: Identifiable {
        let id: Int
        let name: String
        let observations: [EmpiricalCDF.Point]
        let step: [EmpiricalCDF.Point]
        let fit: [EmpiricalCDF.Point]
        let references: [EmpiricalCDF.Reference]
    }

    private var curves: [Curve] {
        let low = plot.series.compactMap { $0.points.first?.x }.min() ?? plot.xDomain.lowerBound
        let high = plot.series.compactMap { $0.points.last?.x }.max() ?? plot.xDomain.upperBound
        let minimum = min(plot.xDomain.lowerBound, low)
        let maximum = max(plot.xDomain.upperBound, high)
        return plot.series.enumerated().map { index, series in
            var step: [EmpiricalCDF.Point] = [.init(x: series.stepDomain?.lowerBound ?? minimum, probability: 0)]
            var previous = 0.0
            for point in series.points {
                step.append(.init(x: point.x, probability: previous))
                step.append(point)
                previous = point.probability
            }
            step.append(.init(x: series.stepDomain?.upperBound ?? maximum, probability: 1))
            return .init(id: index, name: series.name, observations: series.points.filter { !$0.sourceRows.isEmpty },
                         step: step, fit: series.fit, references: series.references)
        }
    }

    var body: some View {
        let displayed = curves
        let referenceLabels = ECDFReferenceLabels.visible(in: plot)
        let useReferenceList = referenceLabels.count > 1
        let minimum = plot.xDomain.lowerBound
        let maximum = plot.xDomain.upperBound
        let xTransform = ChartXAxisTransform(domain: plot.xDomain)
        let factor = plot.scale == .percent ? 100.0 : 1.0
        let xMinorEnabled = !plot.noFrame && (plot.xMinorGrid || plot.xLowDisplay?.minorTicks == true || plot.xHighDisplay?.minorTicks == true)
        let yMinorEnabled = !plot.noFrame && (plot.yMinorGrid || plot.yLowDisplay?.minorTicks == true || plot.yHighDisplay?.minorTicks == true)
        let xTicks = majorTicks(plot.xTicks, count: plot.xMajorTickCount, domain: plot.xDomain)
            ?? (plot.xDateDisplay == nil ? nil : automaticDateTicks())
            ?? (xMinorEnabled && plot.xMinorTickCount != 0
                ? MarginalPlotView.automaticTicks(in: xTransform.coordinate(minimum)...xTransform.coordinate(maximum)).map(xTransform.value) : nil)
        let defaultPercentTicks: [Double]? = plot.scale == .percent && plot.yDomain == 0...100
            ? [0, 20, 40, 60, 80, 100] : nil
        let yTicks = majorTicks(plot.yTicks, count: plot.yMajorTickCount, domain: plot.yDomain)
            ?? defaultPercentTicks
            ?? (yMinorEnabled && plot.yMinorTickCount != 0 ? MarginalPlotView.automaticTicks(in: plot.yDomain) : nil)
        let xMinor = xMinorEnabled ? minorTicks(xTicks, count: plot.xMinorTickCount, domain: plot.xDomain) : []
        let yMinor = yMinorEnabled ? minorTicks(yTicks, count: plot.yMinorTickCount, domain: plot.yDomain) : []
        let topAxisSpace: CGFloat = plot.xHighDisplay?.majorLabels == true ? 16 : (plot.xHighDisplay?.majorTicks == true ? 7 : 0)
        let rightAxisSpace: CGFloat = plot.yHighDisplay?.majorLabels == true
            ? CGFloat((yTicks ?? MarginalPlotView.automaticTicks(in: plot.yDomain)).map { Cell.number($0).text.count }.max() ?? 0) * 7 + 8
            : (plot.yHighDisplay?.majorTicks == true ? 7 : 0)
        let title = plot.yAxisLabel ?? (plot.scale == .percent ? "Накопленный процент" : "Накопленная вероятность")
        let canBrush = brushing != nil && hasCompleteSourceRows
        let activeBrush = canBrush ? brushing : nil
        VStack(alignment: .leading, spacing: 10) {
            if let activeBrush {
                let sourceRows = IndexSet(displayed.flatMap(\.observations).flatMap(\.sourceRows))
                GraphBrushControls(brushing: activeBrush, sourceRows: sourceRows, active: $brushingEnabled)
            } else if brushing != nil && !canBrush {
                Text("Выделение строк недоступно: связь графика с листом отсутствует, неполна или повреждена.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if showAnnotations { ECDFPanelHeader(plot: plot) }
            if showAnnotations, !hasNormalSubtitle, plot.series.count > 1, plot.series.allSatisfy({ $0.summary != nil }) {
                Text("Нормальное распределение").font(isPrinting ? .custom("Helvetica", size: 11) : .caption)
                    .foregroundStyle(.secondary).frame(maxWidth: .infinity)
            }
            let chart = Chart {
                if !plot.noFrame {
                    ForEach(plot.xReferenceLines.indices, id: \.self) { index in
                        RuleMark(x: .value("Опорная линия X", xTransform.coordinate(plot.xReferenceLines[index])))
                            .foregroundStyle(.secondary).lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 3]))
                    }
                    ForEach(plot.yReferenceLines.indices, id: \.self) { index in
                        RuleMark(y: .value("Опорная линия Y", plot.yReferenceLines[index]))
                            .foregroundStyle(.secondary).lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 3]))
                    }
                }
                ForEach(displayed) { curve in
                    ForEach(curve.step.indices, id: \.self) { index in
                        if usesTwoGroupLineStyles {
                            LineMark(x: .value("Значение", xTransform.coordinate(curve.step[index].x)),
                                     y: .value(title, curve.step[index].probability * factor),
                                     series: .value("Линия", "ECDF \(curve.id)"))
                                .foregroundStyle(by: .value("Ряд", curve.name))
                                .lineStyle(StrokeStyle(lineWidth: 1.5, dash: curve.id == 0 ? [] : [5, 4]))
                        } else {
                            LineMark(x: .value("Значение", xTransform.coordinate(curve.step[index].x)),
                                     y: .value(title, curve.step[index].probability * factor),
                                     series: .value("Линия", "ECDF \(curve.id)"))
                                .foregroundStyle(by: .value("Ряд", curve.name))
                        }
                    }
                    ForEach(curve.fit.indices, id: \.self) { index in
                        if displayed.count == 1 {
                            LineMark(x: .value("Значение", xTransform.coordinate(curve.fit[index].x)),
                                     y: .value(title, curve.fit[index].probability * factor),
                                     series: .value("Линия", "CDF \(curve.id)"))
                                .foregroundStyle(.red)
                                .lineStyle(StrokeStyle(lineWidth: 1.5))
                        } else if usesTwoGroupLineStyles {
                            LineMark(x: .value("Значение", xTransform.coordinate(curve.fit[index].x)),
                                     y: .value(title, curve.fit[index].probability * factor),
                                     series: .value("Линия", "CDF \(curve.id)"))
                                .foregroundStyle(by: .value("Ряд", curve.name))
                                .lineStyle(StrokeStyle(lineWidth: 1.5, dash: curve.id == 0 ? [] : [5, 4]))
                        } else {
                            LineMark(x: .value("Значение", xTransform.coordinate(curve.fit[index].x)),
                                     y: .value(title, curve.fit[index].probability * factor),
                                     series: .value("Линия", "CDF \(curve.id)"))
                                .foregroundStyle(by: .value("Ряд", curve.name))
                                .lineStyle(StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
                        }
                    }
                    if !plot.noFrame {
                        ForEach(curve.references.indices, id: \.self) { index in
                            let reference = curve.references[index]
                            let x = xTransform.coordinate(reference.point.x)
                            let y = reference.point.probability * factor
                            RuleMark(xStart: .value("Значение", x), xEnd: .value("Граница", xTransform.coordinate(maximum)), y: .value(title, y))
                                .foregroundStyle(by: .value("Ряд", curve.name)).opacity(0.55)
                                .lineStyle(StrokeStyle(lineWidth: 1, dash: [2, 3]))
                            RuleMark(x: .value("Значение", x), yStart: .value("Начало", 0), yEnd: .value(title, y))
                                .foregroundStyle(by: .value("Ряд", curve.name)).opacity(0.55)
                                .lineStyle(StrokeStyle(lineWidth: 1, dash: [2, 3]))
                            PointMark(x: .value("Значение", x), y: .value(title, y))
                                .foregroundStyle(by: .value("Ряд", curve.name))
                                .symbolSize(20)
                        }
                    }
                    if let activeBrush {
                        ForEach(curve.observations.indices, id: \.self) { index in
                            let point = curve.observations[index]
                            let selected = point.sourceRows.contains(where: activeBrush.rows.contains)
                            if selected || brushingEnabled {
                                PointMark(x: .value("Значение", xTransform.coordinate(point.x)), y: .value(title, point.probability * factor))
                                    .foregroundStyle(selected ? Color.orange : Color.primary.opacity(0.6))
                                    .symbolSize(selected ? 45 : 18)
                            }
                        }
                    }
                }
            }
            .chartXScale(domain: xTransform.coordinate(minimum)...xTransform.coordinate(maximum))
            .chartYScale(domain: plot.yDomain)
            .chartPlotStyle { content in
                content.clipped().overlay {
                    Canvas { context, size in
                        var path = Path()
                        if !plot.noFrame && plot.xLowDisplay?.line == true { path.move(to: CGPoint(x: 0, y: size.height)); path.addLine(to: CGPoint(x: size.width, y: size.height)) }
                        if !plot.noFrame && plot.xHighDisplay?.line == true { path.move(to: .zero); path.addLine(to: CGPoint(x: size.width, y: 0)) }
                        if !plot.noFrame && plot.yLowDisplay?.line == true { path.move(to: .zero); path.addLine(to: CGPoint(x: 0, y: size.height)) }
                        if !plot.noFrame && plot.yHighDisplay?.line == true { path.move(to: CGPoint(x: size.width, y: 0)); path.addLine(to: CGPoint(x: size.width, y: size.height)) }
                        context.stroke(path, with: .color(.secondary), lineWidth: 1)
                    }.allowsHitTesting(false)
                }
            }
            .chartXAxis {
                if !plot.noFrame {
                    if let xTicks {
                        AxisMarks(values: xTicks.map(xTransform.coordinate)) { value in
                            if plot.majorGrid { AxisGridLine() }
                            if plot.xLowDisplay?.majorTicks ?? true { AxisTick() }
                            if plot.xLowDisplay?.majorLabels ?? true {
                                if xTransform.isScaled, let x = value.as(Double.self) {
                                    let original = xTransform.value(x)
                                    AxisValueLabel(anchor: xLabelAnchor(original, domain: plot.xDomain, top: false), collisionResolution: .greedy) { Text(summaryNumber(original)) }
                                } else if plot.xDateDisplay != nil, let x = value.as(Double.self) {
                                    AxisValueLabel(anchor: xLabelAnchor(x, domain: plot.xDomain, top: false), collisionResolution: .greedy) { Text(plot.dateText(x) ?? "") }
                                } else { AxisValueLabel(anchor: xLabelAnchor(value.as(Double.self), domain: plot.xDomain, top: false)) }
                            }
                        }
                    } else if let display = plot.xLowDisplay {
                        AxisMarks { value in
                            if plot.majorGrid { AxisGridLine() }
                            if display.majorTicks { AxisTick() }
                            if display.majorLabels {
                                if xTransform.isScaled, let x = value.as(Double.self) {
                                    let original = xTransform.value(x)
                                    AxisValueLabel(anchor: xLabelAnchor(original, domain: plot.xDomain, top: false), collisionResolution: .greedy) { Text(summaryNumber(original)) }
                                } else if plot.xDateDisplay != nil, let x = value.as(Double.self) {
                                    AxisValueLabel(anchor: xLabelAnchor(x, domain: plot.xDomain, top: false), collisionResolution: .greedy) { Text(plot.dateText(x) ?? "") }
                                } else { AxisValueLabel(anchor: xLabelAnchor(value.as(Double.self), domain: plot.xDomain, top: false)) }
                            }
                        }
                    } else {
                        AxisMarks { value in
                            if plot.majorGrid { AxisGridLine() }
                            AxisTick()
                            if xTransform.isScaled, let x = value.as(Double.self) {
                                let original = xTransform.value(x)
                                AxisValueLabel(anchor: xLabelAnchor(original, domain: plot.xDomain, top: false), collisionResolution: .greedy) { Text(summaryNumber(original)) }
                            } else if plot.xDateDisplay != nil, let x = value.as(Double.self) {
                                AxisValueLabel(anchor: xLabelAnchor(x, domain: plot.xDomain, top: false), collisionResolution: .greedy) { Text(plot.dateText(x) ?? "") }
                            } else { AxisValueLabel(anchor: xLabelAnchor(value.as(Double.self), domain: plot.xDomain, top: false)) }
                        }
                    }
                    if let display = plot.xHighDisplay {
                        if let xTicks {
                            AxisMarks(position: .top, values: xTicks.map(xTransform.coordinate)) { value in
                                if display.majorTicks { AxisTick() }
                                if display.majorLabels {
                                    if xTransform.isScaled, let x = value.as(Double.self) {
                                        let original = xTransform.value(x)
                                        AxisValueLabel(anchor: xLabelAnchor(original, domain: plot.xDomain, top: true), collisionResolution: .greedy) { Text(summaryNumber(original)) }
                                    } else if plot.xDateDisplay != nil, let x = value.as(Double.self) {
                                        AxisValueLabel(anchor: xLabelAnchor(x, domain: plot.xDomain, top: true), collisionResolution: .greedy) { Text(plot.dateText(x) ?? "") }
                                    } else { AxisValueLabel(anchor: xLabelAnchor(value.as(Double.self), domain: plot.xDomain, top: true)) }
                                }
                            }
                        } else {
                            AxisMarks(position: .top) { value in
                                if display.majorTicks { AxisTick() }
                                if display.majorLabels {
                                    if xTransform.isScaled, let x = value.as(Double.self) {
                                        let original = xTransform.value(x)
                                        AxisValueLabel(anchor: xLabelAnchor(original, domain: plot.xDomain, top: true), collisionResolution: .greedy) { Text(summaryNumber(original)) }
                                    } else if plot.xDateDisplay != nil, let x = value.as(Double.self) {
                                        AxisValueLabel(anchor: xLabelAnchor(x, domain: plot.xDomain, top: true), collisionResolution: .greedy) { Text(plot.dateText(x) ?? "") }
                                    } else { AxisValueLabel(anchor: xLabelAnchor(value.as(Double.self), domain: plot.xDomain, top: true)) }
                                }
                            }
                        }
                    }
                    if !xMinor.isEmpty && (plot.xMinorGrid || plot.xLowDisplay?.minorTicks == true) {
                        AxisMarks(values: xMinor.map(xTransform.coordinate)) { _ in
                            if plot.xMinorGrid { AxisGridLine().foregroundStyle(.secondary.opacity(0.35)) }
                            if plot.xLowDisplay?.minorTicks == true { AxisTick(length: 3) }
                        }
                    }
                    if !xMinor.isEmpty && plot.xHighDisplay?.minorTicks == true {
                        AxisMarks(position: .top, values: xMinor.map(xTransform.coordinate)) { _ in AxisTick(length: 3) }
                    }
                }
            }
            .chartYAxis {
                if !plot.noFrame {
                    if let yTicks {
                        AxisMarks(position: .leading, values: yTicks) { _ in
                            if plot.majorGrid { AxisGridLine() }
                            if plot.yLowDisplay?.majorTicks ?? true { AxisTick() }
                            if plot.yLowDisplay?.majorLabels ?? true { AxisValueLabel() }
                        }
                    } else if let display = plot.yLowDisplay {
                        AxisMarks(position: .leading) { _ in
                            if plot.majorGrid { AxisGridLine() }
                            if display.majorTicks { AxisTick() }
                            if display.majorLabels { AxisValueLabel() }
                        }
                    } else if plot.majorGrid { AxisMarks(position: .leading) }
                    else { AxisMarks(position: .leading) { _ in AxisTick(); AxisValueLabel() } }
                    if let display = plot.yHighDisplay {
                        if let yTicks {
                            AxisMarks(position: .trailing, values: yTicks) { _ in
                                if display.majorTicks { AxisTick() }
                                if display.majorLabels { AxisValueLabel() }
                            }
                        } else {
                            AxisMarks(position: .trailing) { _ in
                                if display.majorTicks { AxisTick() }
                                if display.majorLabels { AxisValueLabel() }
                            }
                        }
                    }
                    if !yMinor.isEmpty && (plot.yMinorGrid || plot.yLowDisplay?.minorTicks == true) {
                        AxisMarks(position: .leading, values: yMinor) { _ in
                            if plot.yMinorGrid { AxisGridLine().foregroundStyle(.secondary.opacity(0.35)) }
                            if plot.yLowDisplay?.minorTicks == true { AxisTick(length: 3) }
                        }
                    }
                    if !yMinor.isEmpty && plot.yHighDisplay?.minorTicks == true {
                        AxisMarks(position: .trailing, values: yMinor) { _ in AxisTick(length: 3) }
                    }
                }
            }
            .chartXAxisLabel(position: .bottom, alignment: .center) {
                Text(plot.noFrame ? "" : xAxisTitle).font(isPrinting ? .custom("Helvetica", size: 11) : nil)
            }
            .chartYAxisLabel(position: .leading, alignment: .center) {
                Text(plot.noFrame ? "" : title).font(isPrinting ? .custom("Helvetica", size: 11) : nil)
            }
            .chartOverlay { proxy in
                GeometryReader { geometry in
                    if let anchor = proxy.plotFrame {
                        let frame = geometry[anchor]
                        ZStack(alignment: .topLeading) {
                            if !plot.noFrame {
                                ForEach(plot.xReferenceLines.indices, id: \.self) { index in
                                    if let x = proxy.position(forX: xTransform.coordinate(plot.xReferenceLines[index])), (0...frame.width).contains(x) {
                                        Text(verbatim: plot.dateText(plot.xReferenceLines[index]) ?? (xTransform.isScaled
                                            ? plot.xReferenceLines[index].formatted(.number.notation(.scientific).precision(.significantDigits(1...15)))
                                            : Cell.number(plot.xReferenceLines[index]).text))
                                            .font(.caption2).foregroundStyle(.secondary)
                                            .position(x: frame.minX + x, y: frame.minY - 7 - topAxisSpace).allowsHitTesting(false)
                                    }
                                }
                                ForEach(plot.yReferenceLines.indices, id: \.self) { index in
                                    if let y = proxy.position(forY: plot.yReferenceLines[index]), (0...frame.height).contains(y) {
                                        Text(verbatim: Cell.number(plot.yReferenceLines[index]).text)
                                            .font(.caption2).foregroundStyle(.secondary).fixedSize()
                                            .offset(x: frame.maxX + 4 + rightAxisSpace, y: frame.minY + y - 6).allowsHitTesting(false)
                                    }
                                }
                                if !useReferenceList {
                                    ForEach(displayed) { curve in
                                        ForEach(curve.references.indices, id: \.self) { index in
                                            let reference = curve.references[index]
                                            if let label = ECDFReferenceLabels.label(reference, plot: plot), let x = proxy.position(forX: xTransform.coordinate(reference.point.x)),
                                               let y = proxy.position(forY: reference.point.probability * factor),
                                               (0...frame.width).contains(x), (0...frame.height).contains(y) {
                                                ECDFClampedLabel(position: CGPoint(x: frame.minX + x, y: frame.minY + y - 10), area: frame) {
                                                    Text(verbatim: label).font(.caption2).monospacedDigit()
                                                        .fixedSize(horizontal: false, vertical: true)
                                                }.frame(width: geometry.size.width, height: geometry.size.height)
                                                    .allowsHitTesting(false)
                                            }
                                        }
                                    }
                                }
                            }
                            if brushingEnabled, let activeBrush {
                                GraphBrushOverlay(frame: frame, points: {
                                    displayed.flatMap(\.observations).flatMap { point -> [(Int, CGPoint)] in
                                        guard let x = proxy.position(forX: xTransform.coordinate(point.x)),
                                              let y = proxy.position(forY: point.probability * factor) else { return [] }
                                        let position = CGPoint(x: frame.minX + x, y: frame.minY + y)
                                        return point.sourceRows.map { ($0, position) }
                                    }
                                }, update: activeBrush.update)
                            } else {
                                ECDFObservationHover(plot: plot, proxy: proxy, xAxisTitle: xAxisTitle, xTransform: xTransform)
                            }
                        }
                        .frame(width: geometry.size.width, height: geometry.size.height, alignment: .topLeading)
                    }
                }
            }
            .padding(.top, plot.noFrame || plot.xReferenceLines.isEmpty ? 0 : 14 + topAxisSpace)
            .padding(.trailing, plot.noFrame || plot.yReferenceLines.isEmpty ? 0 : CGFloat(plot.yReferenceLines.map { Cell.number($0).text.count }.max() ?? 0) * 7 + rightAxisSpace)
            .frame(height: chartHeight)
            .padding(.top, 8)
            .accessibilityLabel("График эмпирической функции распределения")
            .accessibilityHint(plot.series.count == 1 && !plot.series[0].fit.isEmpty
                ? "Теоретическая кривая показана красным." : "")
            if plot.series.count == 1, let summary = plot.series.first?.summary {
                if !showAnnotations || !hasNormalSubtitle {
                    Text("Нормальное распределение").font(isPrinting ? .custom("Helvetica", size: 11) : .caption).foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity)
                }
                let summaryView = VStack(alignment: .leading, spacing: 2) {
                        Text("Среднее: " + (plot.dateText(summary.mean)
                            ?? summaryNumber(summary.mean)))
                        Text((plot.xDateDisplay == nil ? "Ст. откл.: " : "Ст. откл. (дни): ")
                            + summaryNumber(summary.standardDeviation))
                        Text("N: \(summary.count)")
                }.font(isPrinting ? .custom("Helvetica", size: 11) : .caption).monospacedDigit().fixedSize()
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .top, spacing: 8) {
                        chart.chartLegend(.hidden).frame(minWidth: 300, maxWidth: .infinity)
                        summaryView
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        chart.chartLegend(.hidden)
                        summaryView
                    }
                }
            } else if plot.series.count == 1 {
                chart.chartLegend(.hidden)
            } else if plot.series.contains(where: { $0.summary != nil }) {
                let groupedChart = chart.chartLegend(.hidden)
                    .chartForegroundStyleScale(domain: plot.series.map(\.name), range: plot.series.indices.map { Self.exportColors[$0 % Self.exportColors.count] })
                let range = legendRange ?? 0..<plot.series.count
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .top, spacing: 12) {
                        groupedChart.frame(minWidth: 300, maxWidth: .infinity)
                        groupSummary(range).fixedSize(horizontal: true, vertical: false)
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        groupedChart
                        groupSummary(range)
                    }
                }
            } else if let legendRange {
                chart.chartLegend(.hidden)
                    .chartForegroundStyleScale(domain: plot.series.map(\.name), range: plot.series.indices.map { Self.exportColors[$0 % Self.exportColors.count] })
                VStack(alignment: .leading, spacing: 4) {
                    if legendRange.count < plot.series.count {
                        Text("Легенда: \(legendRange.lowerBound + 1)–\(legendRange.upperBound) из \(plot.series.count)")
                            .foregroundStyle(.secondary)
                    }
                    ForEach(legendRange, id: \.self) { index in
                        Label(plot.series[index].name, systemImage: "circle.fill")
                            .foregroundStyle(Self.exportColors[index % Self.exportColors.count])
                    }
                }.font(isPrinting ? .custom("Helvetica", size: 11) : .caption)
            } else if isPrinting {
                chart.chartLegend(.hidden)
                    .chartForegroundStyleScale(domain: plot.series.map(\.name), range: plot.series.indices.map { Self.exportColors[$0 % Self.exportColors.count] })
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 12) {
                        ForEach(plot.series.indices, id: \.self) { index in
                            Label(plot.series[index].name, systemImage: "circle.fill")
                                .foregroundStyle(Self.exportColors[index % Self.exportColors.count])
                        }
                    }.fixedSize(horizontal: true, vertical: false)
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(plot.series.indices, id: \.self) { index in
                            Label(plot.series[index].name, systemImage: "circle.fill")
                                .foregroundStyle(Self.exportColors[index % Self.exportColors.count])
                        }
                    }
                }.font(.custom("Helvetica", size: 11))
            } else {
                chart.chartLegend(position: .bottom)
                    .chartForegroundStyleScale(domain: plot.series.map(\.name), range: plot.series.indices.map { Self.exportColors[$0 % Self.exportColors.count] })
            }
            if !usesTwoGroupLineStyles && plot.series.count > 1 && plot.series.contains(where: { !$0.fit.isEmpty }) {
                Text("Пунктиром показана теоретическая функция распределения.")
                    .font(isPrinting ? .custom("Helvetica", size: 11) : .caption).foregroundStyle(.secondary)
            }
            if useReferenceList && showReferenceList {
                let rows = referenceLabels.filter { legendRange?.contains($0.series) ?? true }
                if !rows.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Процентильные линии").fontWeight(.semibold)
                        ForEach(rows) { row in
                            HStack(alignment: .top, spacing: 12) {
                                if plot.series.count > 1 {
                                    Text(verbatim: row.name).frame(width: 160, alignment: .leading)
                                }
                                Text(verbatim: row.text).frame(maxWidth: .infinity, alignment: .leading)
                            }.fixedSize(horizontal: false, vertical: true)
                        }
                    }.font(isPrinting ? .custom("Helvetica", size: 11) : .caption)
                }
            }
            if showAnnotations { ECDFPanelFootnotes(plot: plot) }
        }
    }
    private func groupSummary(_ range: Range<Int>) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            if range.count < plot.series.count {
                Text("Ряды \(range.lowerBound + 1)–\(range.upperBound) из \(plot.series.count)")
                    .foregroundStyle(.secondary)
            }
            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 3) {
                GridRow {
                    Text("Ряд")
                    Text("Среднее")
                    Text(plot.xDateDisplay == nil ? "Ст. откл." : "Ст. откл. (дни)")
                    Text("N")
                }.fontWeight(.semibold)
                ForEach(Array(range), id: \.self) { index in
                    let summary = plot.series[index].summary
                    GridRow {
                        if usesTwoGroupLineStyles {
                            HStack(spacing: 6) {
                                Canvas { context, size in
                                    var path = Path()
                                    path.move(to: CGPoint(x: 0, y: size.height / 2))
                                    path.addLine(to: CGPoint(x: size.width, y: size.height / 2))
                                    context.stroke(path, with: .color(Self.exportColors[index]),
                                                   style: StrokeStyle(lineWidth: 1.5, dash: index == 0 ? [] : [5, 4]))
                                }.frame(width: 22, height: 10).accessibilityHidden(true)
                                Text(plot.series[index].name)
                                    .frame(minWidth: 90, maxWidth: 180, alignment: .leading)
                                    .fixedSize(horizontal: false, vertical: true)
                                    .accessibilityLabel(plot.series[index].name + (index == 0 ? ", сплошная линия" : ", пунктирная линия"))
                            }.foregroundStyle(Self.exportColors[index])
                        } else {
                            Label(plot.series[index].name, systemImage: "circle.fill")
                                .frame(minWidth: 118, maxWidth: 208, alignment: .leading)
                                .fixedSize(horizontal: false, vertical: true)
                                .foregroundStyle(Self.exportColors[index % Self.exportColors.count])
                        }
                        Text(verbatim: summary.map { plot.dateText($0.mean)
                            ?? summaryNumber($0.mean) } ?? "—")
                        Text(verbatim: summary.map { summaryNumber($0.standardDeviation) } ?? "—")
                        Text(verbatim: summary.map { String($0.count) } ?? "—")
                    }
                }
            }
        }.font(isPrinting ? .custom("Helvetica", size: 11) : .caption)
    }
}

// Keep the whole single label in the chart's available area at either axis edge.
private struct ECDFClampedLabel: Layout {
    let position: CGPoint
    let area: CGRect

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        proposal.replacingUnspecifiedDimensions()
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard let label = subviews.first else { return }
        let ideal = label.sizeThatFits(.unspecified)
        let width = min(ideal.width, area.width)
        let size = label.sizeThatFits(ProposedViewSize(width: width, height: nil))
        let x = min(max(position.x, area.minX + width / 2), area.maxX - width / 2)
        let y = min(max(position.y, area.minY + size.height / 2), area.maxY - size.height / 2)
        label.place(at: CGPoint(x: bounds.minX + x, y: bounds.minY + y), anchor: .center,
                    proposal: ProposedViewSize(width: width, height: nil))
    }
}

// Labels that cannot be legibly overlaid together are listed with their source series.
enum ECDFReferenceLabels {
    struct Entry: Identifiable {
        let id: String
        let series: Int
        let name: String
        let text: String
    }

    static func visible(in plot: EmpiricalCDF) -> [Entry] {
        guard !plot.noFrame else { return [] }
        let factor = plot.scale == .percent ? 100.0 : 1.0
        return plot.series.enumerated().flatMap { index, series in
            series.references.enumerated().compactMap { offset, reference in
                guard plot.xDomain.contains(reference.point.x),
                      plot.yDomain.contains(reference.point.probability * factor),
                      let text = label(reference, plot: plot) else { return nil }
                return Entry(id: "\(index):\(offset)", series: index, name: series.name, text: text)
            }
        }
    }

    static func label(_ reference: EmpiricalCDF.Reference, plot: EmpiricalCDF) -> String? {
        func scientific(_ number: Double) -> Bool {
            number != 0 && (abs(number) < 1e-6 || abs(number) >= 1e9)
        }
        let x = reference.point.x
        let p = reference.point.probability
        let value = plot.dateText(x) ?? (scientific(x)
            ? x.formatted(.number.notation(.scientific).precision(.significantDigits(1...15))) : Cell.number(x).text)
        let probability: String
        if plot.scale == .percent {
            probability = scientific(p * 100)
                ? p.formatted(.percent.notation(.scientific).precision(.significantDigits(1...15)))
                : p.formatted(.percent.precision(.significantDigits(1...15)))
        } else {
            probability = scientific(p)
                ? p.formatted(.number.notation(.scientific).precision(.significantDigits(1...15))) : Cell.number(p).text
        }
        switch reference.labels {
        case .hidden: return nil
        case .both: return value + " · " + probability
        case .value: return value
        case .probability: return probability
        }
    }

}

private struct ECDFObservationHover: View {
    let plot: EmpiricalCDF
    let proxy: ChartProxy
    let xAxisTitle: String
    let xTransform: ChartXAxisTransform
    @State private var hover: (series: Int, point: EmpiricalCDF.Point, position: CGPoint)?

    var body: some View {
        GeometryReader { geometry in
            if let anchor = proxy.plotFrame {
                let frame = geometry[anchor]
                Rectangle().fill(.clear).contentShape(Rectangle())
                    .onContinuousHover { phase in
                        switch phase {
                        case .ended: hover = nil
                        case .active(let pointer): inspect(pointer, frame: frame)
                        }
                    }
                if let hover {
                    Circle().fill(.primary).frame(width: 6, height: 6)
                        .position(hover.position).allowsHitTesting(false).accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(plot.series[hover.series].name).fontWeight(.semibold)
                        Text("Наблюдения")
                        Text(xAxisTitle + ": " + (plot.dateText(hover.point.x)
                            ?? (xTransform.isScaled
                                ? hover.point.x.formatted(.number.notation(.scientific).precision(.significantDigits(1...8)))
                                : hover.point.x.formatted(.number.precision(.significantDigits(1...8))))))
                        Text((plot.scale == .percent ? "Накопленный процент: " : "Накопленная вероятность: ")
                            + (plot.scale == .percent
                               ? hover.point.probability.formatted(.percent.precision(.significantDigits(1...8)))
                               : hover.point.probability.formatted(.number.precision(.significantDigits(1...8)))))
                    }
                    .font(.caption).monospacedDigit().padding(8)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 6))
                    .frame(maxWidth: .infinity, maxHeight: .infinity,
                           alignment: hover.position.x < frame.midX ? .topTrailing : .topLeading)
                    .allowsHitTesting(false).accessibilityElement(children: .combine)
                }
            }
        }
    }

    private func inspect(_ pointer: CGPoint, frame: CGRect) {
        guard (frame.minX...frame.maxX).contains(pointer.x),
              (frame.minY...frame.maxY).contains(pointer.y), frame.width > 0,
              let first = proxy.value(atX: max(0, pointer.x - frame.minX - 8), as: Double.self),
              let last = proxy.value(atX: min(frame.width, pointer.x - frame.minX + 8), as: Double.self) else {
            hover = nil
            return
        }
        let factor = plot.scale == .percent ? 100.0 : 1.0
        let firstValue = xTransform.value(first), lastValue = xTransform.value(last)
        hover = EmpiricalCDFView.nearestObservation(series: plot.series, xRange: min(firstValue, lastValue)...max(firstValue, lastValue),
            pointer: pointer, frame: frame) { point in
                guard let position = proxy.position(for: (x: xTransform.coordinate(point.x), y: point.probability * factor)) else { return nil }
                return CGPoint(x: frame.minX + position.x, y: frame.minY + position.y)
            }
    }
}

struct ECDFPanelHeader: View {
    let plot: EmpiricalCDF
    var showTitle = true
    @Environment(\.workspacePrintLayout) private var isPrinting
    var body: some View {
        if showTitle, let title = plot.graphTitle {
            Text(verbatim: title).font(isPrinting ? .custom("Helvetica", size: 13).weight(.semibold) : .headline)
                .frame(maxWidth: .infinity)
        }
        ForEach(Array(plot.subtitles.enumerated()), id: \.offset) { _, subtitle in
            Text(verbatim: subtitle).font(isPrinting ? .custom("Helvetica", size: 13) : .subheadline).frame(maxWidth: .infinity)
        }
    }
}

struct ECDFPanelFootnotes: View {
    let plot: EmpiricalCDF
    @Environment(\.workspacePrintLayout) private var isPrinting
    var body: some View {
        ForEach(Array(plot.footnotes.enumerated()), id: \.offset) { _, footnote in
            Text(verbatim: footnote).font(isPrinting ? .custom("Helvetica", size: 11) : .caption).frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}
