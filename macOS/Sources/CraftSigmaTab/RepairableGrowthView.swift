import AppKit
import Charts
import SigmaCore
import SwiftUI
import UniformTypeIdentifiers

struct RepairableGrowthFields: View {
    typealias Growth = RepairableGrowth

    struct Form: Sendable {
        enum Format: String, CaseIterable, Sendable {
            case exact = "Точное время"
            case intervals = "Начало и конец интервала"
            case grouped = "Интервалы с числом систем под риском"
        }

        struct Sample: Sendable {
            var start: String?
            var end: String?
            var system: String?
            var risk: String?
            var retirement: String?
            var cost: String?
        }

        var rows = [Sample()]
        var group: String?
        var format = Format.exact
        var options = Growth.Options()
        var confidence = "95"
        var retirementValue = ""
        var xMinimum = "", xMaximum = "", xLabel = ""

        func result(in sheet: Worksheet, cancellation: () throws -> Void) throws -> Growth.Result {
            let (inputs, group, request) = try self.request(in: sheet)
            return try Growth.run(inputs, by: group, options: request, cancellation: cancellation)
        }

        func request(in sheet: Worksheet) throws -> ([Growth.Input], Column?, Growth.Options) {
            let parsing = ReliabilityDistributionIDFields.Form()
            func find(_ id: String?) throws -> Column? {
                guard let id else { return nil }
                guard let column = sheet.columns.first(where: { $0.id == id }) else {
                    throw SigmaError.invalid("Выбранный столбец отсутствует на листе.")
                }
                return column
            }
            let inputs = try rows.map { sample -> Growth.Input in
                guard let start = try find(sample.start) else { throw SigmaError.invalid("Выберите столбец времени.") }
                let end = try format == .exact ? nil : find(sample.end)
                let risk = try format == .grouped ? find(sample.risk) : nil
                let cost = try find(sample.cost)
                guard format == .exact || end != nil, format != .grouped || (risk != nil && cost != nil) else {
                    throw SigmaError.invalid("Для интервалов укажите конец, а для сводных данных — число систем и частоты или затраты.")
                }
                return try .init(start: start, end: end, system: format == .grouped ? nil : find(sample.system),
                                 systemsAtRisk: risk, retirement: format == .exact ? find(sample.retirement) : nil, cost: cost)
            }
            var request = options
            request.confidence = try (parsing.number(confidence) ?? 95) / 100
            request.xMinimum = try parsing.number(xMinimum)
            request.xMaximum = try parsing.number(xMaximum)
            request.xLabel = xLabel.isEmpty ? nil : xLabel
            request.timeTruncated = format == .exact && inputs.allSatisfy { $0.retirement == nil } && options.timeTruncated
            let value = retirementValue.trimmingCharacters(in: .whitespaces)
            if !value.isEmpty, format == .exact, inputs.allSatisfy({ $0.retirement != nil }) {
                if inputs.first?.retirement?.kind == .text { request.retirementValue = .text(value) }
                else if let number = try parsing.number(value) { request.retirementValue = .number(number) }
            }
            return try (inputs, rows.count == 1 ? find(group) : nil, request)
        }
    }

    let sheet: Worksheet
    @Binding var form: Form
    var parametric = false

    var body: some View {
        let numeric = sheet.columns.filter { $0.kind == .numeric }
        Picker("Данные", selection: $form.format) {
            ForEach(Form.Format.allCases.filter { !parametric || $0 != .grouped }, id: \.self) { Text($0.rawValue).tag($0) }
        }
        ForEach(form.rows.indices, id: \.self) { i in
            if form.rows.count > 1 { Text("Выборка \(i + 1)").font(.subheadline.weight(.semibold)) }
            picker(form.format == .exact ? "Время" : "Начало", $form.rows[i].start, numeric, optional: false)
            if form.format != .exact { picker("Конец", $form.rows[i].end, numeric, optional: false) }
            if form.format == .grouped {
                picker("Систем под риском", $form.rows[i].risk, numeric, optional: false)
            } else {
                picker("Идентификатор системы", $form.rows[i].system, sheet.columns)
            }
            if form.format == .exact { picker("Признак выбытия", $form.rows[i].retirement, sheet.columns) }
            picker(parametric ? "Частота отказов" : "Затраты или частота", $form.rows[i].cost, numeric, optional: form.format != .grouped)
            if i > 0 { Button("Удалить выборку") { form.rows.remove(at: i) } }
        }
        if form.rows.count < 50 { Button("Добавить выборку") { form.rows.append(.init()) } }
        if form.rows.count == 1 { picker("Группировка", $form.group, sheet.columns) }
        if form.format == .exact {
            if form.rows.allSatisfy({ $0.retirement == nil }) {
                Toggle("Последняя запись означает выбытие", isOn: $form.options.timeTruncated)
            } else if form.rows.allSatisfy({ $0.retirement != nil }) {
                TextField("Значение для выбытия", text: $form.retirementValue, prompt: Text("Наименьшее"))
            }
        } else if form.format == .intervals {
            Text("Пустой конец интервала обозначает выбытие в момент начала.")
                .font(.caption).foregroundStyle(.secondary)
        }
        TextField("Доверие, %", text: $form.confidence)
        Picker("Доверительный интервал", selection: $form.options.side) {
            ForEach(ReliabilityDistributionID.ConfidenceSide.allCases, id: \.self) { Text($0.rawValue).tag($0) }
        }
        DisclosureGroup("Графики") {
            Toggle("Накопленный средний", isOn: $form.options.curvePlot)
            if !parametric { Toggle("Разности кривых", isOn: $form.options.differencePlot) }
            if form.format != .grouped {
                Toggle("Отказы и выбытия", isOn: $form.options.eventPlot)
                if form.options.eventPlot { Toggle(parametric ? "Подписать частоты" : "Подписать затраты или частоты", isOn: $form.options.eventCosts) }
            }
            Toggle("Доверительные границы", isOn: $form.options.plotConfidence)
            Picker("Сравнение групп", selection: $form.options.layout) {
                ForEach(Growth.Layout.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            TextField("Минимум оси времени", text: $form.xMinimum)
            TextField("Максимум оси времени", text: $form.xMaximum)
            TextField("Подпись оси времени", text: $form.xLabel)
        }
    }

    private func picker(_ title: String, _ selection: Binding<String?>, _ columns: [Column], optional: Bool = true) -> some View {
        Picker(title, selection: selection) {
            Text(optional ? "Нет" : "Выберите столбец").tag(String?.none)
            ForEach(columns) { Text($0.name).tag(Optional($0.id)) }
        }
    }
}

struct RepairableGrowthView: View {
    let result: RepairableGrowth.Result
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Button("Сохранить PNG", action: save)
            if let error { Text(error).foregroundStyle(.red) }
            GrowthReport(result: result)
        }
    }

    @MainActor static func render(_ result: RepairableGrowth.Result) throws -> Data {
        let figure = VStack(alignment: .leading, spacing: 15) {
            Text(RepairableGrowth.title).font(.title.bold())
            GrowthReport(result: result, export: true)
        }
        .padding(24).frame(width: 1100).background(.white).environment(\.colorScheme, .light)
        guard let png = SessionGraphFile.raster(figure, format: .png, dpi: 144) else {
            throw SigmaError.invalid("Не удалось сформировать PNG отчёта.")
        }
        return png
    }

    @MainActor private func save() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        panel.nameFieldStringValue = "NGROWTH.png"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try Self.render(result).write(to: url, options: .atomic)
            error = nil
        } catch { self.error = error.localizedDescription }
    }
}

private struct GrowthReport: View {
    typealias Growth = RepairableGrowth
    let result: Growth.Result
    var export = false

    private var timeLabel: String { result.options.xLabel ?? "Время" }
    private var xDomain: ClosedRange<Double> {
        let maximum = result.curves.reduce(0) { max($0, $1.points.last?.time ?? 0, $1.events.last?.time ?? 0) }
        let lower = result.options.xMinimum ?? min(0, result.options.xMaximum.map { $0 - 1 } ?? 0)
        let upper = result.options.xMaximum ?? max(maximum, lower + 1)
        return lower...upper
    }

    var body: some View {
        let curves = result.curves
        let series = curves.map { Series(name: $0.name, points: $0.points) }
        let comparisons = result.comparisons.map { comparison in
            Series(name: "\(curves[comparison.first].name) − \(curves[comparison.second].name)", points: comparison.points)
        }
        let means = curves.contains(where: \.usesCost) ? "Накопленное среднее" : "Среднее накопленное число отказов"
        VStack(alignment: .leading, spacing: 15) {
            Text("Доверие \(result.options.confidence.formatted(.percent)) · \(result.options.side.rawValue)")
                .foregroundStyle(.secondary)
            AnalysisResultsTable(header: ["Выборка", "Систем", "Исключено строк"],
                                 rows: curves.map { [$0.name, $0.systems.formatted(), $0.omittedRows.formatted()] }, scrolls: !export)
            if result.options.curvePlot { plots(means, series, difference: false) }
            if result.options.differencePlot, !comparisons.isEmpty { plots("Разность накопленных средних", comparisons, difference: true) }
            if result.options.eventPlot {
                ForEach(curves.indices, id: \.self) { i in
                    if !curves[i].events.isEmpty {
                        RepairableGrowthEventPlot(name: curves[i].name, events: curves[i].events,
                                                 timeLabel: timeLabel, xDomain: xDomain, showCosts: result.options.eventCosts)
                    }
                }
            }
            ForEach(curves.indices, id: \.self) { i in
                GrowthPointsTable(title: "Накопленное среднее · " + curves[i].name, points: curves[i].points,
                                  difference: false, export: export)
            }
            ForEach(comparisons.indices, id: \.self) { i in
                GrowthPointsTable(title: "Разность · " + comparisons[i].name, points: comparisons[i].points,
                                  difference: true, export: export)
            }
        }
    }

    private struct Series {
        let name: String
        let points: [Growth.Point]
    }

    @ViewBuilder private func plots(_ title: String, _ series: [Series], difference: Bool) -> some View {
        switch result.options.layout {
        case .overlay: plot(title, series, difference: difference)
        case .panels:
            ForEach(Array(stride(from: 0, to: series.count, by: 2)), id: \.self) { start in
                HStack(alignment: .top, spacing: 12) {
                    ForEach(start..<min(series.count, start + 2), id: \.self) { index in
                        plot(title + " · " + series[index].name, [series[index]], difference: difference)
                    }
                }
            }
        case .separate:
            ForEach(series.indices, id: \.self) { index in
                plot(title + " · " + series[index].name, [series[index]], difference: difference)
            }
        }
    }

    private func plot(_ title: String, _ series: [Series], difference: Bool) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.subheadline.weight(.semibold))
            Chart {
                if difference { RuleMark(y: .value("Ноль", 0)).foregroundStyle(.secondary) }
                ForEach(series.indices, id: \.self) { group in
                    let points = series[group].points
                    let label = series[group].name
                    let indices = growthSampleIndices(points.count)
                    if let first = points.first, first.time > 0 {
                        LineMark(x: .value(timeLabel, 0), y: .value("Оценка", 0), series: .value("Выборка", group))
                            .foregroundStyle(by: .value("Выборка", label)).interpolationMethod(.stepEnd)
                    }
                    ForEach(indices, id: \.self) { index in
                        let point = points[index], estimate = point.estimate
                        if result.options.plotConfidence, estimate.lower != nil || estimate.upper != nil {
                            AreaMark(x: .value(timeLabel, point.time), yStart: .value("Нижняя", estimate.lower ?? estimate.value),
                                     yEnd: .value("Верхняя", estimate.upper ?? estimate.value))
                                .foregroundStyle(by: .value("Выборка", label)).opacity(0.15).interpolationMethod(.stepEnd)
                        }
                        LineMark(x: .value(timeLabel, point.time), y: .value("Оценка", estimate.value),
                                 series: .value("Выборка", group))
                            .foregroundStyle(by: .value("Выборка", label)).interpolationMethod(.stepEnd)
                    }
                }
            }
            .chartXScale(domain: xDomain, range: .plotDimension(startPadding: 4, endPadding: 8))
            .chartXAxisLabel(timeLabel)
            .chartPlotStyle { $0.clipped() }
            .chartLegend(series.count > 1 ? .visible : .hidden)
            .frame(height: 190).accessibilityLabel(title)
        }
        .padding(12).background(.quaternary.opacity(0.32), in: RoundedRectangle(cornerRadius: 10))
    }

}

func growthSampleIndices(_ count: Int) -> [Int] {
        guard count > 2_000 else { return Array(0..<count) }
    let step = (count + 1_998) / 1_999
    return Array(stride(from: 0, to: count - 1, by: step)) + [count - 1]
}

struct RepairableGrowthEventPlot: View {
    let name: String
    let events: [RepairableGrowth.Event]
    let timeLabel: String
    let xDomain: ClosedRange<Double>
    let showCosts: Bool

    var body: some View {
        let indices = growthSampleIndices(events.count)
        let endpoints = Dictionary(grouping: events, by: \.system).compactMapValues { $0.last?.time }
        let systems = endpoints.keys.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        let title = "Отказы и выбытия · " + name
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.subheadline.weight(.semibold))
            if events.contains(where: \.retired) {
                Text("Точка — отказ · Крест — выбытие").font(.caption).foregroundStyle(.secondary)
            }
            Chart {
                ForEach(systems, id: \.self) { system in
                    RuleMark(xStart: .value("Начало", 0), xEnd: .value("Конец", endpoints[system] ?? 0), y: .value("Система", system))
                        .foregroundStyle(Color.secondary.opacity(0.26))
                }
                ForEach(indices, id: \.self) { index in
                    let row = events[index]
                    if row.start < row.time, !row.retired {
                        RuleMark(xStart: .value("Начало", row.start), xEnd: .value("Конец", row.time), y: .value("Система", row.system))
                            .foregroundStyle(Color.accentColor.opacity(0.65))
                    }
                    PointMark(x: .value(timeLabel, row.time), y: .value("Система", row.system))
                        .symbol(row.retired ? .cross : .circle).symbolSize(24)
                        .foregroundStyle(row.retired ? Color.secondary : .accentColor)
                        .annotation(position: .top, spacing: 1) {
                            if showCosts, !row.retired { Text(row.cost.formatted()).font(.caption2) }
                        }
                }
            }
            .chartXScale(domain: xDomain, range: .plotDimension(startPadding: 4, endPadding: 8))
            .chartYScale(domain: systems, range: .plotDimension(padding: 8))
            .chartYAxis {
                AxisMarks(position: .leading) { _ in
                    AxisValueLabel()
                }
            }
            .chartXAxisLabel(timeLabel)
            .chartPlotStyle { $0.clipped() }
            .frame(height: max(140, min(440, CGFloat(systems.count) * 17 + 22))).accessibilityLabel(title)
        }
        .padding(12).background(.quaternary.opacity(0.32), in: RoundedRectangle(cornerRadius: 10))
    }
}

private struct GrowthPointsTable: View {
    let title: String
    let points: [RepairableGrowth.Point]
    let difference: Bool
    let export: Bool
    @State private var page = 0

    var body: some View {
        let pageSize = export ? 150 : 50
        let pages = max(1, (points.count + pageSize - 1) / pageSize)
        let start = min(page, pages - 1) * pageSize
        let visible = points[start..<min(points.count, start + pageSize)]
        VStack(alignment: .leading, spacing: 5) {
            Text(title).font(.subheadline.weight(.semibold))
            if points.isEmpty {
                Text("Отказов не зарегистрировано.").foregroundStyle(.secondary)
            } else {
                AnalysisResultsTable(header: (difference ? ["Время"] : ["Время", "Система", "Под риском"])
                                     + ["Оценка", "Ст. ошибка", "Нижняя", "Верхняя"],
                                     rows: visible.map { point in
                                         [number(point.time)] + (difference ? [] : [point.system ?? "—", point.atRisk?.formatted() ?? "—"])
                                         + [number(point.estimate.value), number(point.estimate.standardError),
                                            number(point.estimate.lower), number(point.estimate.upper)]
                                     }, scrolls: !export)
            }
            if export, pages > 1 { Text("Первые \(pageSize) из \(points.count) строк").font(.caption) }
            if !export, pages > 1 {
                Stepper("Страница \(start / pageSize + 1) из \(pages)", value: $page, in: 0...(pages - 1))
            }
        }
    }

    private func number(_ value: Double?) -> String {
        value?.formatted(.number.precision(.significantDigits(1...8))) ?? "—"
    }
}
