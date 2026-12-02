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
    @State private var selectedIndex: Int?
    @State private var page = 0
    @State private var showsSignals = false

    private var pageSize: Int { interactive ? 100 : max(1, series.points.count) }
    private var start: Int { page * pageSize }
    private var end: Int { min(series.points.count, start + pageSize) }
    private var points: ArraySlice<ControlChartPoint> { series.points[start..<end] }
    private var selected: ControlChartPoint? { points.first { $0.index == selectedIndex } }
    private var hasSubgroups: Bool { subgroupMeans || series.kind == .mean || series.kind == .range || series.kind == .standardDeviation }
    private var attributeChart: Bool { series.kind.attributeCommand != nil }
    private var borderLabels: [Double: String] {
        guard attributeChart || stacked, let limits = points.last(where: { $0.limits != nil })?.limits else { return [:] }
        let centerLabel = stacked ? "CL" : (series.kind.attributeSymbol ?? series.kind.rawValue.uppercased())
        let lines = [("LCL", limits.lower), (centerLabel, limits.center), ("UCL", limits.upper)]
        return Dictionary(grouping: lines, by: { $0.1 }).mapValues { lines in
            lines.map { $0.0 }.joined(separator: "/") + " " + format(lines[0].1)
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
        let signals = series.signals
        VStack(alignment: .leading, spacing: stacked ? 2 : 10) {
            HStack(alignment: .firstTextBaseline) {
                Text(title)
                    .font(stacked ? .caption.bold() : .headline)
                    .accessibilityLabel(([title] + borderLabels.sorted { $0.key < $1.key }.map(\.value)).joined(separator: ", "))
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                Text("Сигналы: \(signals.count)").font(stacked ? .caption : .callout)
                    .foregroundStyle(signals.isEmpty ? Color.secondary : Color.orange)
                    .monospacedDigit()
            }
            if points.contains(where: { $0.value != nil }) {
                plot.padding(.top, points.first?.stage == nil ? 0 : 9)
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
            if series.points.count > pageSize {
                HStack {
                    Button { setPage(page - 1) } label: { Image(systemName: "chevron.left") }
                        .disabled(page == 0).accessibilityLabel("Предыдущие точки")
                    Text("\(start + 1)–\(end) из \(series.points.count)")
                        .monospacedDigit()
                    Button { setPage(page + 1) } label: { Image(systemName: "chevron.right") }
                        .disabled(end == series.points.count).accessibilityLabel("Следующие точки")
                }
                .controlSize(.small)
            }
            if interactive, !signals.isEmpty {
                DisclosureGroup("Сигнальные точки", isExpanded: $showsSignals) {
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 7) {
                            ForEach(signals) { point in
                                Button {
                                    setPage((point.index - 1) / pageSize)
                                    selectedIndex = point.index
                                } label: {
                                    HStack {
                                        Text(pointName(point))
                                        if let value = point.value { Text(format(value)).monospacedDigit() }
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
                    AxisValueLabel {
                        if let index = value.as(Int.self) {
                            let label = !hasSubgroups && series.points.indices.contains(index - 1) ? series.points[index - 1].label : nil
                            Text(label ?? index.formatted(.number.grouping(.never))).lineLimit(1)
                        }
                    }
                }
            }
        }
        .chartYAxis {
            AxisMarks(position: .leading)
            let labels = borderLabels
            if !labels.isEmpty {
                AxisMarks(position: .trailing, values: labels.keys.sorted()) { value in
                    if let coordinate = value.as(Double.self), let label = labels[coordinate] {
                        AxisValueLabel {
                            Text(verbatim: label).font(.caption2.monospacedDigit()).fixedSize()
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
        if series.kind == .vMask {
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
                .foregroundStyle(stacked ? Color.red : Color.orange.opacity(0.8)).lineStyle(StrokeStyle(lineWidth: 1, dash: stacked ? [] : [5, 4]))
            RuleMark(y: .value("LCL", limits.lower))
                .foregroundStyle(stacked ? Color.red : Color.orange.opacity(0.8)).lineStyle(StrokeStyle(lineWidth: 1, dash: stacked ? [] : [5, 4]))
            RuleMark(y: .value("Центр", limits.center))
                .foregroundStyle(stacked ? Color.green : Color.secondary).lineStyle(StrokeStyle(lineWidth: 1, dash: stacked ? [] : [2, 3]))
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
                            } else if attributeChart || [.mean, .individuals, .movingRange, .range, .standardDeviation].contains(series.kind),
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

    @ChartContentBuilder
    private func limitLine(_ name: String, _ value: Double, _ point: ControlChartPoint,
                           segment: ArraySlice<ControlChartPoint>) -> some ChartContent {
        let color = name == "CL" ? (stacked ? Color.green : Color.secondary) : (stacked ? Color.red : Color.orange.opacity(0.8))
        let style = StrokeStyle(lineWidth: 1, dash: stacked ? [] : (name == "CL" ? [2, 3] : [5, 4]))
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
                Text("\(pointName(point))  ·  \(point.value.map(format) ?? "Пропуск")\(size)\(signal)\(phase)")
            }
            if let score = point.zoneScore {
                Text("Накопленный балл \(format(score))")
            }
            if let limits = point.limits {
                if series.kind == .mewma {
                    Text("UCL \(format(limits.upper))")
                } else {
                    Text("LCL \(format(limits.lower))   ·   CL \(format(limits.center))   ·   UCL \(format(limits.upper))")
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

    private func testNames(_ point: ControlChartPoint) -> String {
        let prefix = point.tests.count == 1 ? "Правило" : "Правила"
        var names = point.tests.isEmpty ? [] : ["\(prefix) \(point.tests.map(String.init).joined(separator: ", "))"]
        if point.benneyan == true { names.append("Тест Benneyan") }
        return names.joined(separator: " · ")
    }

    private func format(_ value: Double) -> String {
        value.formatted(.number.precision(.significantDigits(1...9)))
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
