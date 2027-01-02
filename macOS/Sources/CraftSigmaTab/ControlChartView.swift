import Charts
import SigmaCore
import SwiftUI

struct ControlChartView: View {
    let series: ControlChartSeries
    let accent: Color
    var interactive = true
    var subgroupMeans = false
    var standardized = false
    var stacked = false
    var showsLimits = false
    var segment: Range<Int>? = nil
    var lineStyles = ControlLineStyles()
    @State private var selectedIndex: Int?
    @State private var page = 0
    @State private var showsSignals = false

    private var visiblePoints: ArraySlice<ControlChartPoint> {
        let visible = series.visiblePoints
        return segment.map { visible[$0] } ?? visible
    }
    private static let pointsPerPage = 100
    private var pageSize: Int { interactive ? Self.pointsPerPage : max(1, visiblePoints.count) }
    private var currentPage: Int { min(page, max(0, (visiblePoints.count - 1) / pageSize)) }
    private var start: Int { visiblePoints.startIndex + currentPage * pageSize }
    private var end: Int { min(visiblePoints.endIndex, start + pageSize) }
    private var points: ArraySlice<ControlChartPoint> { visiblePoints[start..<end] }
    private var selected: ControlChartPoint? { points.first { $0.index == selectedIndex } }
    private var hasSubgroups: Bool { subgroupMeans || series.kind == .mean || series.kind == .range || series.kind == .standardDeviation }
    private var attributeChart: Bool { series.kind.attributeCommand != nil }
    private var lastLimitedPoint: ControlChartPoint? { points.last { $0.limits != nil } }
    var borderLabels: [Double: String] {
        if series.rareEventLabelsInside == true { return [:] }
        if series.kind == .t || series.rareEventDisplayLines != nil,
           let point = lastLimitedPoint, let limits = point.limits {
            let lines = (series.rareEventDisplayLines ?? []).filter { $0.start <= point.index && point.index <= $0.end }
            return rareEventBorderLabels(limits, lines: lines)
        }
        guard let limits = lastLimitedPoint?.limits else { return [:] }
        let centerLabel: String
        if stacked { centerLabel = "CL" }
        else {
            switch series.kind {
            case .individuals: centerLabel = standardized ? "Z̄" : "X̄"
            case .movingRange: centerLabel = "MR̅"
            case .mean: centerLabel = "X̿"
            case .range: centerLabel = "R̅"
            case .standardDeviation: centerLabel = "S̅"
            default:
                guard let symbol = series.kind.attributeSymbol else { return [:] }
                centerLabel = symbol
            }
        }
        let showLimits = lineStyles.limits?.showLabel != false
        var lines: [(String, Double)] = []
        if showLimits { lines.append(("LCL", limits.lower)) }
        if lineStyles.center?.showLabel != false { lines.append((centerLabel, limits.center)) }
        if showLimits { lines.append(("UCL", limits.upper)) }
        return Dictionary(grouping: lines, by: { $0.1 }).mapValues { lines in
            lines.map { $0.0 }.joined(separator: "/") + " " + format(lines[0].1, limits: limits)
        }
    }

    private var timeLimitLabels: [Double: String] {
        guard series.kind == .t, series.rareEventLabelsInside != true,
              let point = lastLimitedPoint, let limits = point.limits else { return [:] }
        let bounds = (series.rareEventDisplayLines ?? []).filter {
            $0.kind != .percentile && $0.start <= point.index && point.index <= $0.end
        }
        return rareEventBorderLabels(limits, lines: bounds)
    }

    private func rareEventBorderLabels(_ limits: ControlLimits, lines: [RareEventDisplayLine]) -> [Double: String] {
        Dictionary(grouping: rareEventBands(limits, lines), by: { $0.1 }).mapValues { group in
            let names = group.map { $0.0 }.joined(separator: "/")
            return series.kind == .t ? names + " " + bandValue(group[0].1) : names
        }
    }
    private var stampedTicks: [Int] {
        let count = min(points.count, 8)
        guard count > 1 else { return points.map(\.index) }
        let intervals = count - 1
        return (0..<count).map { start + 1 + ($0 * (points.count - 1) + intervals / 2) / intervals }
    }
    private var horizontalAxisLabel: String {
        if let name = series.axisLabel { return name }
        if !hasSubgroups, points.contains(where: { $0.label != nil }) { return "Метка наблюдения" }
        return switch series.kind {
        case .individuals, .movingRange: subgroupMeans ? "Подгруппа" : "Строка"
        case .mean, .range, .standardDeviation: "Подгруппа"
        case .g, .t: "Наблюдение"
        default: "Выборка"
        }
    }

    private var title: String {
        switch series.kind {
        case .individuals where standardized: "Z · Стандартизованные значения"
        case .individuals: subgroupMeans ? "I · Средние подгрупп" : "I · Индивидуальные значения"
        case .movingRange: subgroupMeans ? "MR · Размах средних" : "MR · Скользящий размах"
        case .mean: "X̄ · Средние подгрупп"
        case .range: "R · Размах подгрупп"
        case .standardDeviation: "S · Стандартные отклонения подгрупп"
        case .p, .laneyP: "Доля дефектных изделий"
        case .np: "Число дефектных изделий"
        case .c: "Число дефектов"
        case .cusumUpper: "CUSUM · Верхняя сумма"
        case .cusumLower: "CUSUM · Нижняя сумма"
        case .vMask: "Накопленная сумма и V-маска"
        case .ewma: "Экспоненциально взвешенное скользящее среднее"
        case .movingAverage: "Скользящее среднее подгрупп"
        case .zone: "Зоны и накопленные баллы"
        case .generalizedVariance: "Определители ковариационных матриц"
        case .hotelling: "Статистика T² Хотеллинга"
        case .mewma: "Статистика MEWMA"
        case .u, .laneyU: "Дефекты на единицу"
        case .g: series.unit == .opportunities ? "Возможности между событиями" : "Дни между событиями"
        case .t: series.unit == .hours ? "Часы между событиями" : "Дни между событиями"
        }
    }

    var body: some View {
        let ranges = segment == nil && series.rareEventSplit != nil ? series.visibleSegments : []
        if ranges.count > 1 {
            if interactive {
                LazyVStack(alignment: .leading, spacing: 8) { segmentCharts(ranges) }
            } else {
                VStack(alignment: .leading, spacing: 8) { segmentCharts(ranges) }
            }
        } else {
            chartBody
        }
    }

    private func segmentCharts(_ ranges: [Range<Int>]) -> some View {
        ForEach(ranges, id: \.lowerBound) { range in
            ControlChartView(series: series, accent: accent, interactive: interactive, subgroupMeans: subgroupMeans,
                             standardized: standardized, stacked: stacked, showsLimits: showsLimits, segment: range, lineStyles: lineStyles)
        }
    }

    var printParts: [WorkspacePrinting.ReportPart] {
        var parts: [WorkspacePrinting.ReportPart] = []
        // Preserve DISPLAY and SPLIT. Paper has neither the page buttons nor the disclosure for signals.
        for range in series.visibleSegments {
            for start in stride(from: range.lowerBound, to: range.upperBound, by: Self.pointsPerPage) {
                let slice = start..<min(range.upperBound, start + Self.pointsPerPage)
                var view = self
                view.interactive = false
                view.showsLimits = !stacked && !attributeChart
                if slice != series.points.indices { view.segment = slice }
                parts.append(.view(AnyView(view), keepTogether: true))
                let signals = series.points[slice].filter(\.isSignal)
                if !signals.isEmpty {
                    let rows = signals.map { point in
                        let phase = point.stage.map { " · Стадия \($0)" } ?? ""
                        let value = point.value.map { Cell.number($0).text } ?? "—"
                        return [pointName(point), "\(value) · \(testNames(point))\(phase)"]
                    }
                    parts.append(.textRows(title: "\(view.heading) · Сигнальные точки",
                                           headers: ["Точка", "Значение и проверка"], rows: rows))
                }
            }
        }
        return parts
    }

    private var heading: String {
        segment.map { "\(title) · \($0.lowerBound + 1)–\($0.upperBound)" } ?? title
    }

    private var chartBody: some View {
        let signals = visiblePoints.filter(\.isSignal)
        return VStack(alignment: .leading, spacing: stacked ? 2 : 10) {
            HStack(alignment: .firstTextBaseline) {
                Text(heading)
                    .font(stacked ? .caption.bold() : .headline)
                    .accessibilityLabel(([heading] + borderLabels.sorted { $0.key < $1.key }.map(\.value)).joined(separator: ", "))
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                Text("Сигналы: \(signals.count)").font(stacked ? .caption : .callout)
                    .foregroundStyle(signals.isEmpty ? Color.secondary : Color.orange)
                    .monospacedDigit()
            }
            if points.contains(where: { $0.value != nil }) {
                HStack(spacing: 8) {
                    plot
                    let labels = timeLimitLabels
                    if !labels.isEmpty {
                        VStack(alignment: .leading, spacing: 3) {
                            ForEach(labels.keys.sorted(by: >), id: \.self) { value in
                                if let label = labels[value] {
                                    Text(verbatim: label).font(.caption2.monospacedDigit())
                                }
                            }
                        }
                        .foregroundStyle(.secondary)
                        .fixedSize()
                    }
                }
                .padding(.top, points.first?.stage == nil ? 0 : 9)
            } else {
                Text("На этом участке нет значений.")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 80)
            }
            if let selected, interactive || showsLimits {
                details(selected)
            } else if !stacked, (interactive && !attributeChart || showsLimits), let point = points.first(where: { $0.limits != nil }) {
                details(point)
            }
            if visiblePoints.count > pageSize {
                HStack {
                    Button { setPage(currentPage - 1) } label: { Image(systemName: "chevron.left") }
                        .disabled(currentPage == 0).accessibilityLabel("Предыдущие точки")
                    Text("\(start + 1)–\(end) из \(series.points.count)")
                        .monospacedDigit()
                    Button { setPage(currentPage + 1) } label: { Image(systemName: "chevron.right") }
                        .disabled(end == visiblePoints.endIndex).accessibilityLabel("Следующие точки")
                }
                .controlSize(.small)
            }
            if interactive, !signals.isEmpty {
                DisclosureGroup("Сигнальные точки", isExpanded: $showsSignals) {
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 7) {
                            ForEach(signals) { point in
                                Button {
                                    setPage((point.index - 1 - visiblePoints.startIndex) / pageSize)
                                    selectedIndex = point.index
                                } label: {
                                    HStack {
                                        Text(pointName(point))
                                        if let value = point.value { Text(format(value, limits: point.limits)).monospacedDigit() }
                                        Spacer()
                                        Text(testNames(point)).foregroundStyle(.orange)
                                    }
                                }
                                .buttonStyle(.link)
                            }
                        }
                        .padding(.trailing, 8)
                    }
                    .frame(height: min(155, CGFloat(signals.count) * 24))
                    .padding(.top, 6)
                }
                .font(.callout)
            }
        }
        .padding(stacked ? 2 : 15)
        .background(.quaternary.opacity(stacked ? 0 : 0.32), in: RoundedRectangle(cornerRadius: 12))
    }

    private var plot: some View {
        Chart {
            limitMarks
            observationMarks
            ForEach(points.filter { $0.startsStage == true && $0.index > start + 1 }) { point in
                RuleMark(x: .value("Начало стадии", Double(point.index) - 0.5))
                    .foregroundStyle(Color.secondary.opacity(0.6))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
            }
            ForEach(segments(where: { $0.stage != nil }), id: \.startIndex) { segment in
                if let first = segment.first, let last = segment.last, let label = first.stage {
                    RuleMark(x: .value("Стадия", (Double(first.index) + Double(last.index)) / 2))
                        .foregroundStyle(.clear)
                        .annotation(position: .top, spacing: 3) {
                            Text(label).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                        }
                }
            }
            if let selected {
                RuleMark(x: .value("Выбранная точка", selected.index))
                    .foregroundStyle(Color.secondary.opacity(0.55))
            }
        }
        .chartXAxisLabel(horizontalAxisLabel)
        .chartXAxis {
            if series.axisLabel != nil {
                AxisMarks(values: stampedTicks) { value in
                    AxisGridLine()
                    AxisTick()
                    if let index = value.as(Int.self), series.points.indices.contains(index - 1) {
                        let anchor: UnitPoint = index == start + 1 ? .topLeading : index == end ? .topTrailing : .top
                        AxisValueLabel(anchor: anchor, collisionResolution: .greedy) {
                            Text(series.points[index - 1].label ?? index.formatted(.number.grouping(.never))).lineLimit(1)
                        }
                    }
                }
            } else {
                AxisMarks(values: .automatic(minimumStride: 1, desiredCount: 8)) { value in
                    AxisGridLine()
                    AxisTick()
                    if let index = value.as(Int.self) {
                        let anchor: UnitPoint = index == start + 1 ? .topLeading : index == end ? .topTrailing : .top
                        AxisValueLabel(anchor: anchor, collisionResolution: .greedy) {
                            let label = !hasSubgroups && series.points.indices.contains(index - 1) ? series.points[index - 1].label : nil
                            Text(label ?? index.formatted(.number.grouping(.never))).lineLimit(1)
                        }
                    }
                }
            }
        }
        .chartYAxis {
            let limits = lastLimitedPoint?.limits
            Self.measurementAxis(.leading, center: limits?.center ?? 0,
                                 narrow: limits.map { $0.upper - $0.lower < abs($0.center) * 1e-7 } ?? false)
            let summary = timeLimitLabels
            let labels = borderLabels.filter { summary[$0.key] != $0.value }
            if !labels.isEmpty {
                AxisMarks(position: .trailing, values: labels.keys.sorted()) { value in
                    if let coordinate = value.as(Double.self), let label = labels[coordinate] {
                        AxisValueLabel(collisionResolution: .greedy) {
                            let compact = showsLimits && label.count > 14 && series.rareEventDisplayLines == nil
                            Text(verbatim: compact ? String(label.prefix { $0 != " " }) : label)
                                .font(.caption2.monospacedDigit()).fixedSize()
                        }
                    }
                }
            }
        }
        .chartXScale(domain: (Double(start + 1) - 0.5)...(Double(max(start + 1, end)) + 0.5))
        .chartYScale(domain: .automatic(includesZero: false))
        .chartXSelection(value: $selectedIndex)
        .accessibilityLabel(title)
        .frame(height: stacked ? 92 : 190)
    }

    @ChartContentBuilder
    private var limitMarks: some ChartContent {
        if series.rareEventLabelsInside == true || series.rareEventDisplayLines != nil {
            rareEventLimitMarks(series.rareEventDisplayLines ?? [])
        } else if series.kind == .vMask {
            let end = series.points.last { $0.limits != nil }
            ForEach(points) { point in
                if let limits = point.limits {
                    LineMark(x: .value("Подгруппа", point.index), y: .value("Верхняя граница маски", limits.upper),
                             series: .value("Граница", "Верхняя"))
                        .foregroundStyle(Color.orange).lineStyle(StrokeStyle(lineWidth: 1))
                    LineMark(x: .value("Подгруппа", point.index), y: .value("Нижняя граница маски", limits.lower),
                             series: .value("Граница", "Нижняя"))
                        .foregroundStyle(Color.orange).lineStyle(StrokeStyle(lineWidth: 1))
                    if point.index == end?.index {
                        RuleMark(x: .value("Центр маски", point.index),
                                 yStart: .value("Нижняя граница маски", limits.lower),
                                 yEnd: .value("Верхняя граница маски", limits.upper))
                            .foregroundStyle(Color.orange).lineStyle(StrokeStyle(lineWidth: 1))
                    }
                }
            }
        } else if series.kind == .mewma, let limits = series.points.first(where: { $0.limits != nil })?.limits {
            RuleMark(y: .value("Верхняя граница", limits.upper))
                .foregroundStyle(Color.orange.opacity(0.8)).lineStyle(StrokeStyle(lineWidth: 1, dash: [5, 4]))
        } else if series.kind == .zone, let limits = points.first?.limits {
            let step = (limits.upper - limits.center) / 3
            ForEach(-3...3, id: \.self) { level in
                RuleMark(y: .value("Граница зоны", limits.center + Double(level) * step))
                    .foregroundStyle(level == 0 ? Color.secondary : Color.orange.opacity(0.72))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: level == 0 ? [2, 3] : [4, 4]))
            }
        } else if let limits = points.first?.limits, points.allSatisfy({ $0.limits == limits }) {
            RuleMark(y: .value("UCL", limits.upper))
                .foregroundStyle(limitColor(false)).lineStyle(limitStroke(false))
            RuleMark(y: .value("LCL", limits.lower))
                .foregroundStyle(limitColor(false)).lineStyle(limitStroke(false))
            RuleMark(y: .value("Центр", limits.center))
                .foregroundStyle(limitColor(true)).lineStyle(limitStroke(true))
        } else {
            ForEach(segments(where: { $0.limits != nil }), id: \.startIndex) { segment in
                ForEach(segment) { point in
                    if let limits = point.limits {
                        limitLine("UCL", limits.upper, point, segment: segment)
                        limitLine("LCL", limits.lower, point, segment: segment)
                        limitLine("CL", limits.center, point, segment: segment)
                    }
                }
            }
        }
    }

    @ChartContentBuilder
    private func rareEventLimitMarks(_ display: [RareEventDisplayLine]) -> some ChartContent {
        ForEach(segments(where: { $0.limits != nil }), id: \.startIndex) { segment in
            if let first = segment.first, let last = segment.last, let limits = first.limits {
                let lines = display.filter { $0.start <= last.index && first.index <= $0.end }
                let groups = Dictionary(grouping: rareEventBands(limits, lines), by: { $0.1 })
                ForEach(groups.keys.sorted(), id: \.self) { value in
                    let labels = groups[value]?.map { $0.0 } ?? []
                    let center = labels.contains("CL")
                    let bound = labels.contains { ["LB", "UB", "LCL", "UCL"].contains($0) }
                    let isLower = labels.contains("LCL") || labels.contains("LB")
                    RuleMark(xStart: .value("Начало", Double(first.index) - 0.45),
                             xEnd: .value("Конец", Double(last.index) + 0.45), y: .value("Граница", value))
                        .foregroundStyle(bound ? Color.orange : Color.secondary)
                        .lineStyle(StrokeStyle(lineWidth: 1, dash: center ? [2, 3] : [5, 4]))
                        .annotation(position: .top, alignment: isLower ? .leading : .trailing, spacing: 1,
                                    overflowResolution: .init(x: .fit(to: .plot), y: .fit(to: .plot))) {
                            if series.rareEventLabelsInside == true, bound || center {
                                Text(verbatim: labels.joined(separator: "/") + " " + bandValue(value))
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
                        }
                }
            }
        }
    }

    private func rareEventBands(_ limits: ControlLimits, _ lines: [RareEventDisplayLine]) -> [(String, Double)] {
        let lower = lines.first { $0.kind == .lower }
        let upper = lines.first { $0.kind == .upper }
        let bands = [(lower == nil ? "LCL" : "LB", lower?.value ?? limits.lower),
                     ("CL", limits.center), (upper == nil ? "UCL" : "UB", upper?.value ?? limits.upper)]
        return bands + lines.compactMap { line in line.percentile.map { ("\($0.formatted())% PL", line.value) } }
    }

    @ChartContentBuilder
    private var observationMarks: some ChartContent {
        ForEach(segments(where: { $0.value != nil }), id: \.startIndex) { segment in
            ForEach(segment) { point in
                if let value = plottedValue(point) {
                    LineMark(x: .value("Точка", point.index), y: .value("Значение", value),
                             series: .value("Линия", "Значения-\(segment.startIndex)"))
                        .foregroundStyle(stacked ? Color.blue : accent)
                    PointMark(x: .value("Точка", point.index), y: .value("Значение", value))
                        .foregroundStyle(point.isSignal ? (stacked ? Color.red : Color.orange) : (stacked ? Color.blue : accent))
                        .symbol((attributeChart || stacked) && point.isSignal ? .square : .circle)
                        .symbolSize(point.isSignal ? 64 : 16)
                        .annotation(position: .top, spacing: 3) {
                            if let score = point.zoneScore {
                                Text(score.formatted(.number.precision(.fractionLength(0))))
                                    .font(.caption2.monospacedDigit())
                            } else if showsTestNumber,
                                      let test = point.tests.first {
                                Text(test.formatted(.number.grouping(.never)))
                                    .font(.caption2.monospacedDigit().weight(.semibold))
                            }
                        }
                }
            }
        }
    }

    private func plottedValue(_ point: ControlChartPoint) -> Double? {
        guard let value = point.value else { return nil }
        guard series.kind == .zone, let limits = point.limits else { return value }
        let step = (limits.upper - limits.center) / 3
        guard step > 0, value != limits.center else { return value }
        let z = (value - limits.center) / step
        let distance = abs(z)
        let band = distance <= 1 ? 0.5 : distance <= 2 ? 1.5 : distance <= 3 ? 2.5 : 3.5
        return limits.center + (z < 0 ? -band : band) * step
    }

    private func limitColor(_ center: Bool) -> Color {
        let line = center ? lineStyles.center : lineStyles.limits
        if line?.type == 0 { return .clear }
        if let code = line?.color {
            let palette = [2: 25, 3: 53, 4: 74]
            if let color = GraphSessionColor.color(palette[code] ?? code) { return color }
        }
        return center ? (stacked ? .green : .secondary) : (stacked ? .red : .orange.opacity(0.8))
    }

    private func limitStroke(_ center: Bool) -> StrokeStyle {
        let line = center ? lineStyles.center : lineStyles.limits
        let dash: [CGFloat] = switch line?.type {
        case 2: [7, 4]
        case 3: [1, 3]
        case 4: [7, 3, 1, 3]
        case 5: [7, 3, 1, 3, 1, 3]
        case 6: [7, 3, 1, 3, 1, 3, 1, 3]
        case 7: [12, 4]
        default: stacked || line != nil ? [] : (center ? [2, 3] : [5, 4])
        }
        return StrokeStyle(lineWidth: min(64, line?.size ?? 1), dash: dash)
    }

    @ChartContentBuilder
    private func limitLine(_ name: String, _ value: Double, _ point: ControlChartPoint,
                           segment: ArraySlice<ControlChartPoint>) -> some ChartContent {
        let color = limitColor(name == "CL")
        let style = limitStroke(name == "CL")
        if segment.count == 1 {
            let x = Double(point.index)
            RuleMark(xStart: .value("Начало", x - 0.45), xEnd: .value("Конец", x + 0.45),
                     y: .value(name, value))
                .foregroundStyle(color)
                .lineStyle(style)
        } else {
            LineMark(x: .value("Точка", point.index), y: .value(name, value),
                     series: .value("Линия", "\(name)-\(segment.startIndex)"))
                .interpolationMethod(.stepCenter)
                .foregroundStyle(color)
                .lineStyle(style)
        }
    }

    private func segments(where include: (ControlChartPoint) -> Bool) -> [ArraySlice<ControlChartPoint>] {
        var result: [ArraySlice<ControlChartPoint>] = []
        var start: Int?
        for index in points.indices {
            let included = include(points[index])
            if let first = start, !included || points[index].startsStage == true {
                result.append(points[first..<index])
                start = nil
            }
            if included, start == nil { start = index }
        }
        if let start { result.append(points[start..<points.endIndex]) }
        return result
    }

    private func details(_ point: ControlChartPoint) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            if selected != nil || points.contains(where: { $0.limits != nil && $0.limits != point.limits }) {
                let size = point.exposure.map { "  ·  Размер \(format($0))" } ?? (hasSubgroups ? "  ·  n \(point.size)" : "")
                let signal = point.isSignal ? "  ·  \(testNames(point))" : ""
                let phase = point.stage.map { "  ·  Стадия \($0)" } ?? ""
                Text("\(pointName(point))  ·  \(point.value.map { format($0, limits: point.limits) } ?? "Пропуск")\(size)\(signal)\(phase)")
            }
            if let score = point.zoneScore {
                Text("Накопленный балл \(format(score))")
            }
            if let limits = point.limits {
                if let display = series.rareEventDisplayLines {
                    let lines = display.filter { $0.start <= point.index && point.index <= $0.end }
                    let lower = lines.first { $0.kind == .lower }
                    let upper = lines.first { $0.kind == .upper }
                    let lowerLabel = lower == nil ? "LCL" : "LB"
                    let upperLabel = upper == nil ? "UCL" : "UB"
                    Text("\(lowerLabel) \(format(lower?.value ?? limits.lower))   ·   CL \(format(limits.center))   ·   \(upperLabel) \(format(upper?.value ?? limits.upper))")
                    let percentiles = lines.compactMap { line in
                        line.percentile.map { "\($0.formatted())% PL \(format(line.value))" }
                    }
                    if !percentiles.isEmpty { Text(percentiles.joined(separator: "   ·   ")) }
                } else if series.kind == .mewma {
                    Text("UCL \(format(limits.upper))")
                } else {
                    Text("LCL \(format(limits.lower, limits: limits))   ·   CL \(format(limits.center, limits: limits))   ·   UCL \(format(limits.upper, limits: limits))")
                }
            }
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .monospacedDigit()
        .textSelection(.enabled)
    }

    private func setPage(_ newPage: Int) {
        page = newPage
        selectedIndex = nil
    }

    private func pointName(_ point: ControlChartPoint) -> String {
        let name = "Точка \(point.index)"
        guard let label = point.label, label != String(point.index) else { return name }
        return "\(name) · \(label)"
    }

    private var showsTestNumber: Bool {
        attributeChart || [.mean, .individuals, .movingRange, .range, .standardDeviation].contains(series.kind)
    }

    private func testNames(_ point: ControlChartPoint) -> String {
        let prefix = point.tests.count == 1 ? "Правило" : "Правила"
        var names = point.tests.isEmpty ? [] : ["\(prefix) \(point.tests.map(String.init).joined(separator: ", "))"]
        // Use the recorded signal. The plotted value can equal the limit even in binary64.
        if showsTestNumber, point.tests.contains(1), let value = point.value, let limits = point.limits {
            let shown = format(value, limits: limits)
            if shown == format(limits.lower, limits: limits) || shown == format(limits.upper, limits: limits) {
                names.append("за границей до округления")
            }
        }
        if point.benneyan == true { names.append("Тест Benneyan") }
        return names.joined(separator: " · ")
    }

    private func format(_ value: Double, limits: ControlLimits? = nil) -> String {
        if let limits, limits.upper - limits.lower < abs(limits.center) * 1e-7 {
            return AnalysisMetric.reportText(value, precise: true)
        }
        let style = FloatingPointFormatStyle<Double>.number.precision(.significantDigits(1...9))
        return value.formatted(abs(value) < 1e-6 && value != 0 || abs(value) >= 1e12 ? style.notation(.scientific) : style)
    }

    @AxisContentBuilder
    static func measurementAxis(_ position: AxisMarkPosition, center: Double, narrow: Bool) -> some AxisContent {
        if narrow {
            let style = FloatingPointFormatStyle<Double>.number.grouping(.never)
                .notation(abs(center) < 1e-4 || abs(center) >= 1e17 ? .scientific : .automatic)
                .precision(.significantDigits(1...17))
            AxisMarks(format: style, position: position)
        } else {
            AxisMarks(position: position)
        }
    }

    private func bandValue(_ value: Double) -> String {
        value.formatted(.number.precision(.significantDigits(1...5)))
    }
}

@AxisMarkBuilder
func controlChartIndexMarks(_ value: AxisValue) -> some AxisMark {
    AxisGridLine()
    AxisTick()
    AxisValueLabel {
        if let index = value.as(Int.self) {
            Text(index.formatted(.number.grouping(.never))).fixedSize()
        }
    }
}
