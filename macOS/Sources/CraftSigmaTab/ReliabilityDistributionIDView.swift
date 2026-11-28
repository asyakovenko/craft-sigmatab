import AppKit
import Charts
import SigmaCore
import SwiftUI
import UniformTypeIdentifiers

extension ReliabilityDistributionID.Model {
    var reliabilityParameterLabels: [String] {
        switch self {
        case .weibull: ["Форма", "Масштаб"]
        case .shiftedWeibull: ["Форма", "Масштаб", "Порог"]
        case .exponential: ["Масштаб"]
        case .shiftedExponential: ["Масштаб", "Порог"]
        case .shiftedLognormal, .shiftedLoglogistic: ["Положение", "Масштаб", "Порог"]
        default: ["Положение", "Масштаб"]
        }
    }
}

struct ReliabilityDistributionIDFields: View {
    typealias Analysis = ReliabilityDistributionID

    struct Form: Sendable {
        enum Scheme: String, CaseIterable, Sendable {
            case none = "Без цензурирования"
            case indicator = "По столбцу"
            case time = "По времени"
            case rank = "По номеру отказа"
        }

        var selected: Set<String> = []
        var scheme = Scheme.indicator
        var indicator: [String: String] = [:]
        var frequency: [String: String] = [:]
        var group: String?
        var censorValue = ""
        var stop = ""
        var percentiles = ""
        var confidence = ""
        var xMinimum = "", xMaximum = ""
        var options = Analysis.Options()

        func inputs(in sheet: Worksheet) -> [Column] {
            let numeric = sheet.columns.filter { $0.kind == .numeric }
            return selected.isEmpty ? Array(numeric.prefix(1)) : numeric.filter { selected.contains($0.id) }
        }

        func number(_ text: String) throws -> Double? {
            let value = text.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")
            if value.isEmpty { return nil }
            guard let number = Double(value), number.isFinite else { throw SigmaError.invalid("Проверьте числовые поля.") }
            return number
        }

        func configuredOptions() throws -> Analysis.Options {
            var options = self.options
            options.confidence = try (number(confidence) ?? 95) / 100
            options.xMinimum = try number(xMinimum)
            options.xMaximum = try number(xMaximum)
            let p = try percentiles.split { $0.isWhitespace || $0 == ";" }.compactMap { try number(String($0)) }
            if !p.isEmpty { options.percentiles = p }
            return options
        }

        func request(in sheet: Worksheet) throws -> ([Analysis.Input], Column?, Analysis.Options) {
            func column(_ id: String?) -> Column? { sheet.columns.first { $0.id == id } }
            let options = try configuredOptions()
            let columns = inputs(in: sheet)
            let limits = try (scheme == .rank || scheme == .time ? stop : "").split { $0.isWhitespace || $0 == ";" }
                .compactMap { try number(String($0)) }
            if scheme == .rank || scheme == .time {
                guard limits.count == 1 || limits.count == columns.count else {
                    throw SigmaError.invalid("Укажите один предел или по одному пределу на столбец.")
                }
            }
            let inputs: [Analysis.Input] = try columns.enumerated().map { i, values in
                let censoring: Analysis.Censoring
                switch scheme {
                case .none: censoring = .none
                case .indicator:
                    guard let status = column(indicator[values.id]) else {
                        throw SigmaError.invalid("Выберите индикатор цензурирования для «\(values.name)».")
                    }
                    let raw = censorValue.trimmingCharacters(in: .whitespaces)
                    let flag: Cell? = raw.isEmpty ? nil : (status.kind == .numeric ? try number(raw).map(Cell.number) : .text(raw))
                    censoring = .indicator(status, value: flag)
                case .time: censoring = .time(limits[limits.count == 1 ? 0 : i])
                case .rank:
                    guard let rank = Int(exactly: limits[limits.count == 1 ? 0 : i]) else {
                        throw SigmaError.invalid("Номер отказа должен быть целым.")
                    }
                    censoring = .failureRank(rank)
                }
                return Analysis.Input(time: values, frequency: column(frequency[values.id]), censoring: censoring)
            }
            return (inputs, columns.count == 1 ? column(group) : nil, options)
        }

        func result(in sheet: Worksheet, cancellation: () throws -> Void) throws -> Analysis.Result {
            let (inputs, group, options) = try request(in: sheet)
            return try Analysis.run(inputs, by: group, options: options, cancellation: cancellation)
        }
    }

    let sheet: Worksheet
    @Binding var form: Form
    var showModels = true
    var intervalPositions = false

    var body: some View {
        dataFields
        if showModels { modelFields }
    }

    @ViewBuilder private var dataFields: some View {
        let inputs = form.inputs(in: sheet)
        DisclosureGroup("Столбцы времени до отказа") {
            ForEach(sheet.columns.filter { $0.kind == .numeric }) { column in
                Toggle(column.name, isOn: Binding(get: { inputs.contains { $0.id == column.id } }, set: { checked in
                    form.selected = Set(inputs.map(\.id))
                    if checked { form.selected.insert(column.id) }
                    else { form.selected.remove(column.id) }
                }))
            }
        }
        if !inputs.isEmpty {
            Text(inputs.map(\.name).joined(separator: " · ")).font(.caption).foregroundStyle(.secondary)
        }
        Picker("Цензурирование", selection: $form.scheme) {
            ForEach(Form.Scheme.allCases, id: \.self) { Text($0.rawValue).tag($0) }
        }
        if form.scheme == .indicator || !inputs.isEmpty {
            ForEach(inputs) { input in
                if form.scheme == .indicator {
                    Picker("Индикатор · \(input.name)", selection: selection($form.indicator, id: input.id)) {
                        Text("Выберите столбец").tag(String?.none)
                        ForEach(sheet.columns.filter { $0.id != input.id && $0.kind != .dateSerial }) {
                            Text($0.name).tag(Optional($0.id))
                        }
                    }
                }
                Picker("Частота · \(input.name)", selection: selection($form.frequency, id: input.id)) {
                    Text("Нет").tag(String?.none)
                    ForEach(sheet.columns.filter { $0.id != input.id && $0.kind == .numeric }) {
                        Text($0.name).tag(Optional($0.id))
                    }
                }
            }
        }
        if form.scheme == .indicator {
            TextField("Значение цензурирования", text: $form.censorValue, prompt: Text("Минимальное"))
        } else if form.scheme == .time || form.scheme == .rank {
            TextField(form.scheme == .time ? "Время остановки" : "Номер отказа", text: $form.stop,
                      prompt: Text("Одно значение или список"))
        }
        if inputs.count == 1 {
            Picker("Разбить по группам", selection: $form.group) {
                Text("Нет").tag(String?.none)
                ForEach(sheet.columns.filter { $0.id != inputs.first?.id }) { Text($0.name).tag(Optional($0.id)) }
            }
        }
    }

    @ViewBuilder var modelFields: some View {
        Picker("Метод оценки", selection: $form.options.method) {
            ForEach(Analysis.Method.allCases, id: \.self) { Text($0.rawValue).tag($0) }
        }
        DisclosureGroup("Распределения · \(form.options.models.count)") {
            ForEach(Analysis.models) { model in
                Toggle(model.name, isOn: Binding(get: { form.options.models.contains(model) }, set: { checked in
                    if checked { form.options.models.append(model) }
                    else { form.options.models.removeAll { $0 == model } }
                }))
            }
        }
        DisclosureGroup("Процентили и графики") {
            TextField("Процентили, %", text: $form.percentiles, prompt: Text("1 5 10 50"))
            TextField("Доверие, %", text: $form.confidence, prompt: Text("95"))
            Picker("Доверительный интервал", selection: $form.options.confidenceSide) {
                ForEach(Analysis.ConfidenceSide.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            if !intervalPositions {
                Picker("Позиции точек", selection: $form.options.position) {
                    ForEach(Analysis.Position.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                Picker("Одинаковые времена отказа", selection: $form.options.ties) {
                    ForEach(Analysis.Ties.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
            }
            Toggle("Раздельные графики выборок", isOn: $form.options.separate)
            TextField("Минимум оси времени", text: $form.xMinimum)
            TextField("Максимум оси времени", text: $form.xMaximum)
        }
    }

    private func selection(_ binding: Binding<[String: String]>, id: String) -> Binding<String?> {
        Binding(get: { binding.wrappedValue[id] }, set: { binding.wrappedValue[id] = $0 })
    }
}

struct ReliabilityDistributionIDView: View {
    typealias Analysis = ReliabilityDistributionID
    let result: Analysis.Result
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(result.options.title ?? "Вероятностные графики").font(.headline)
                Spacer()
                Button("Сохранить PNG", action: save)
            }
            if let error { Text(error).font(.callout).foregroundStyle(.red) }
            ReliabilityDistributionReport(result: result)
        }
    }

    @MainActor static func render(_ result: Analysis.Result) throws -> Data {
        let title = result.options.title ?? (result.samples.first?.intervalCounts == nil ? Analysis.title : IntervalReliability.title)
        let figure = VStack(alignment: .leading, spacing: 14) {
            Text(title).font(.title.bold())
            ReliabilityDistributionReport(result: result, exporting: true)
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
        panel.nameFieldStringValue = result.samples.first?.intervalCounts == nil ? "RDIDENTIFICATION.png" : "IDIDENTIFICATION.png"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try Self.render(result).write(to: url, options: .atomic)
            error = nil
        } catch { self.error = error.localizedDescription }
    }
}

private struct ReliabilityDistributionReport: View {
    typealias Analysis = ReliabilityDistributionID
    let result: Analysis.Result
    var exporting = false
    @State private var selectedModel: Analysis.Model?

    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            if result.samples.first?.intervalCounts != nil {
                AnalysisResultsTable(header: ["Выборка", "Точные отказы", "Справа", "Слева", "В интервале", "Исключено"],
                    rows: result.samples.compactMap { sample in
                        sample.intervalCounts.map { counts in
                            [sample.name] + [counts.exact, counts.right, counts.left, counts.interval, sample.missing].map(String.init)
                        }
                    }, scrolls: !exporting)
            } else {
                AnalysisResultsTable(header: ["Выборка", "Отказы", "Цензурировано", "Пропуски"],
                    rows: result.samples.map { [$0.name, String($0.failures), String($0.censored), String($0.missing)] }, scrolls: !exporting)
            }
            ForEach(result.samples.indices, id: \.self) { index in quality(result.samples[index]) }
            graphs
            Text("Процентили").font(.headline).accessibilityAddTraits(.isHeader)
            if !exporting {
                Picker("Распределение", selection: $selectedModel) {
                    Text("Все").tag(Analysis.Model?.none)
                    ForEach(result.options.models) { Text($0.name).tag(Optional($0)) }
                }
            }
            ForEach(result.samples.indices, id: \.self) { index in
                let sample = result.samples[index]
                if result.samples.count > 1 { Text(sample.name).font(.subheadline.weight(.semibold)) }
                percentileTable(sample)
                meanTable(sample)
            }
        }
    }

    @ViewBuilder private var graphs: some View {
        let groups = result.options.separate ? result.samples.map { [$0] } : [result.samples]
        let charts = result.options.models.flatMap { model in groups.map { (model: model, samples: $0) } }
        if exporting {
            VStack(alignment: .leading, spacing: 12) {
                ForEach(Array(stride(from: 0, to: charts.count, by: 2)), id: \.self) { i in
                    HStack(alignment: .top, spacing: 12) {
                        ForEach(i..<min(i + 2, charts.count), id: \.self) { j in
                            ReliabilityProbabilityChart(model: charts[j].model, samples: charts[j].samples, options: result.options)
                        }
                    }
                }
            }
        } else {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 270), alignment: .top)], alignment: .leading, spacing: 12) {
                ForEach(charts.indices, id: \.self) { i in
                    ReliabilityProbabilityChart(model: charts[i].model, samples: charts[i].samples, options: result.options)
                }
            }
        }
    }

    private func quality(_ sample: Analysis.Sample) -> some View {
        let correlation = result.options.method == .leastSquares
        let hasIssues = sample.candidates.contains { $0.issue != nil }
        let columns = ["Распределение", "Андерсон — Дарлинг (скорр.)"]
            + (correlation ? ["Корреляция Пирсона"] : []) + ["Параметры"] + (hasIssues ? ["Примечание"] : [])
        let rows = sample.candidates.map { fit in
            var values = [fit.model.name, number(fit.statistic)]
            if correlation { values.append(number(fit.correlation)) }
            let names = fit.model == .normal ? ["Положение", "Масштаб"]
                : (CapabilityDistribution(rawValue: fit.model.rawValue)?.parameters.map(\.rawValue) ?? [])
            values.append(zip(names, fit.parameters).map { "\($0) \(number($1))" }.joined(separator: " · "))
            if hasIssues { values.append(fit.issue ?? "") }
            return values
        }
        return VStack(alignment: .leading, spacing: 6) {
            Text(result.samples.count == 1 ? "Критерии согласия" : "Критерии согласия · \(sample.name)").font(.headline)
            AnalysisResultsTable(header: columns, rows: rows, scrolls: !exporting)
        }
    }

    private func percentileTable(_ sample: Analysis.Sample) -> some View {
        let candidates = sample.candidates.filter { $0.issue == nil && (selectedModel == nil || $0.model == selectedModel) }
        let rows = result.options.percentiles.enumerated().flatMap { i, percent in
            candidates.map { item in
                [item.model.name, number(percent) + " %"] + interval(item.percentiles[i])
            }
        }
        return AnalysisResultsTable(header: ["Распределение", "Процентиль", "Время", "Стандартная ошибка", "Нижняя граница", "Верхняя граница"],
                                    rows: rows, scrolls: !exporting)
    }

    private func meanTable(_ sample: Analysis.Sample) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Среднее время до отказа").font(.headline)
            AnalysisResultsTable(header: ["Распределение", "Среднее", "Стандартная ошибка", "Нижняя граница", "Верхняя граница"],
                rows: sample.candidates.filter { $0.issue == nil }.map { [$0.model.name] + interval($0.meanTime) }, scrolls: !exporting)
        }
    }

    private func interval(_ estimate: Analysis.Estimate?) -> [String] {
        [number(estimate?.value), number(estimate?.standardError), number(estimate?.lower), number(estimate?.upper)]
    }

    private func number(_ value: Double?) -> String {
        value?.formatted(.number.precision(.significantDigits(1...7))) ?? "—"
    }
}

struct ReliabilityProbabilityChart: View {
    typealias Analysis = ReliabilityDistributionID

    struct Dot: Identifiable {
        let id: Int
        let x: Double
        let y: Double
        let time: Double
        let p: Double
        let sample: String
        var censored = false
    }

    let model: Analysis.Model
    let samples: [Analysis.Sample]
    let options: Analysis.Options
    var censoredPoints: [String: [Analysis.Point]] = [:]
    @State private var selected: Double?
    private let ticks = [0.01, 0.05, 0.2, 0.5, 0.8, 0.95, 0.99]

    var body: some View {
        let graph = datasets
        let focus = selected.flatMap { x in graph.points.min(by: { abs($0.x - x) < abs($1.x - x) }) }
        VStack(alignment: .leading, spacing: 9) {
            Text(model.name).font(.subheadline.weight(.semibold))
            if options.separate, let sample = samples.first { Text(sample.name).font(.caption).foregroundStyle(.secondary) }
            if !graph.points.isEmpty, let domain = graph.domain {
                chart(graph.points, lines: graph.lines, domain: domain, threshold: graph.threshold)
                if let focus {
                    let duration = label(focus.time)
                    let percent = focus.p.formatted(.percent.precision(.fractionLength(0...2)))
                    Text("\(focus.sample) · \(duration) · \(percent)").font(.caption.monospacedDigit())
                }
            } else {
                Text("График недоступен для этих данных.").font(.callout).foregroundStyle(.secondary)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.quaternary.opacity(0.28), in: RoundedRectangle(cornerRadius: 10))
    }

    private func chart(_ points: [Dot], lines: [Dot], domain: ClosedRange<Double>, threshold: Double) -> some View {
        let pMin = min(0.005, points.map(\.p).min() ?? 0.005)
        let pMax = max(0.995, points.map(\.p).max() ?? 0.995)
        let yDomain = Analysis.probabilityCoordinate(pMin, model: model)...Analysis.probabilityCoordinate(pMax, model: model)
        let relative = samples.count > 1 && model.rawValue.hasPrefix("T")
        return Chart {
            ForEach(points) { dot in
                PointMark(x: .value("Время", dot.x), y: .value("Вероятность отказа", dot.y))
                    .foregroundStyle(by: .value("Выборка", dot.sample)).symbolSize(16)
                .symbol(dot.censored ? .cross : .circle)
            }
            ForEach(lines) { dot in
                LineMark(x: .value("Время", dot.x), y: .value("Вероятность отказа", dot.y), series: .value("Выборка", dot.sample))
                    .foregroundStyle(by: .value("Выборка", dot.sample))
                    .lineStyle(StrokeStyle(lineWidth: 1.3))
            }
        }
        .chartXScale(domain: domain)
        .chartXAxisLabel(options.xLabel ?? (relative ? "Время до отказа за вычетом порога" : "Время до отказа"))
        .chartYAxisLabel("Вероятность отказа, %")
        .chartXSelection(value: $selected)
        .chartLegend(samples.count > 1 ? .visible : .hidden)
        .chartXAxis {
            AxisMarks(values: .automatic(desiredCount: 4)) { item in
                AxisGridLine()
                AxisTick()
                AxisValueLabel {
                    if let x = item.as(Double.self) {
                        Text(label(isLogTime ? exp(x) + threshold : x))
                    }
                }
            }
        }
        .chartYAxis {
            AxisMarks(values: ticks.map { Analysis.probabilityCoordinate($0, model: model) }) { item in
                AxisGridLine()
                AxisTick()
                AxisValueLabel {
                    if ticks.indices.contains(item.index) { Text(label(100 * ticks[item.index])) }
                }
            }
        }
        .chartYScale(domain: yDomain)
        .chartPlotStyle { $0.clipped() }
        .frame(height: 208)
        .clipped()
        .accessibilityLabel(model.name)
    }

    private var isLogTime: Bool { Analysis.timeCoordinate(1, model: model, threshold: 0) == 0 }

    private var datasets: (points: [Dot], lines: [Dot], domain: ClosedRange<Double>?, threshold: Double) {
        var points: [Dot] = [], lines: [Dot] = []
        let fits = samples.compactMap { sample -> (Analysis.Sample, Analysis.Candidate)? in
            guard let fit = sample.candidates.first(where: { $0.model == model }), fit.issue == nil else { return nil }
            return (sample, fit)
        }
        let threshold = fits.count == 1 ? (fits.first?.1.threshold ?? 0) : 0
        func dot(_ p: Analysis.Point, fit: Analysis.Candidate, name: String, i: Int) -> Dot? {
            guard let x = Analysis.timeCoordinate(p.time, model: model, threshold: fit.threshold) else { return nil }
            return Dot(id: i, x: x, y: Analysis.probabilityCoordinate(p.probability, model: model),
                       time: p.time, p: p.probability, sample: name)
        }
        for (sample, fit) in fits {
            for p in sample.points {
                if let dot = dot(p, fit: fit, name: sample.name, i: points.count) { points.append(dot) }
            }
            for p in censoredPoints[sample.name] ?? [] {
                if var dot = dot(p, fit: fit, name: sample.name, i: points.count) {
                    dot.censored = true
                    points.append(dot)
                }
            }
            for p in fit.line {
                if let dot = dot(p, fit: fit, name: sample.name, i: lines.count) { lines.append(dot) }
            }
        }
        guard let minX = points.map(\.x).min(), let maxX = points.map(\.x).max() else {
            return (points, lines, nil, threshold)
        }
        let margin = max(0.05 * (maxX - minX), 0.02)
        let low = options.xMinimum.flatMap { Analysis.timeCoordinate($0, model: model, threshold: threshold) } ?? minX - margin
        let high = options.xMaximum.flatMap { Analysis.timeCoordinate($0, model: model, threshold: threshold) } ?? maxX + margin
        guard low < high else { return (points, lines, nil, threshold) }
        return (points, lines, low...high, threshold)
    }

    private func label(_ number: Double) -> String {
        number.formatted(.number.precision(.significantDigits(1...4)))
    }
}
