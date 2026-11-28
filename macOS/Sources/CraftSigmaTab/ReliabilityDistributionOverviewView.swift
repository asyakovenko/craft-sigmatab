import AppKit
import Charts
import SigmaCore
import SwiftUI
import UniformTypeIdentifiers

struct ReliabilityDistributionOverviewFields: View {
    typealias Overview = ReliabilityDistributionOverview
    typealias Analysis = Overview.Analysis

    struct Form: Sendable {
        enum Kind: String, CaseIterable, Sendable {
            case parametric = "С распределением"
            case kaplanMeier = "Каплан — Мейер"
            case actuarial = "Таблица дожития"
        }

        var input = ReliabilityDistributionIDFields.Form()
        var kind = Kind.parametric
        var model = Analysis.Model.weibull
        var end = "", step = "", endpoints = ""
        var customEndpoints = false
        var showCensored = false

        func mode() throws -> Overview.Mode {
            switch kind {
            case .parametric: return .parametric(model)
            case .kaplanMeier: return .kaplanMeier
            case .actuarial:
                if customEndpoints {
                    let values = try endpoints.split { $0.isWhitespace || $0 == ";" }
                        .compactMap { try input.number(String($0)) }
                    return .actuarial(.endpoints(values))
                } else {
                    guard let end = try input.number(end), let step = try input.number(step) else {
                        throw SigmaError.invalid("Укажите конец и шаг интервалов.")
                    }
                    return .actuarial(.regular(end: end, step: step))
                }
            }
        }

        func result(in sheet: Worksheet, cancellation: () throws -> Void) throws -> Overview.Result {
            let (samples, by, options) = try input.request(in: sheet)
            return try Overview.run(samples, by: by, mode: mode(), options: options,
                                    showCensored: showCensored, cancellation: cancellation)
        }
    }

    let sheet: Worksheet
    @Binding var form: Form

    var body: some View {
        Picker("Тип анализа", selection: $form.kind) {
            ForEach(Form.Kind.allCases, id: \.self) { Text($0.rawValue).tag($0) }
        }
        ReliabilityDistributionIDFields(sheet: sheet, form: $form.input, showModels: false)
        if form.kind == .parametric {
            Picker("Распределение", selection: $form.model) {
                ForEach(Analysis.models) { Text($0.name).tag($0) }
            }
            Picker("Оценка параметров", selection: $form.input.options.method) {
                ForEach(Analysis.Method.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
        }
        if form.kind == .actuarial {
            Picker("Интервалы", selection: $form.customEndpoints) {
                Text("Равные").tag(false)
                Text("По границам").tag(true)
            }
            if form.customEndpoints {
                TextField("Границы через пробел", text: $form.endpoints, prompt: Text("0 20 50 100"))
            } else {
                TextField("Конец интервалов", text: $form.end, prompt: Text("100"))
                TextField("Шаг интервалов", text: $form.step, prompt: Text("20"))
            }
        }
        DisclosureGroup("Параметры графиков") {
            if form.kind == .parametric {
                Picker("Позиции точек", selection: $form.input.options.position) {
                    ForEach(Analysis.Position.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                Picker("Одинаковые времена отказа", selection: $form.input.options.ties) {
                    ForEach(Analysis.Ties.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                Toggle("Показывать цензурирование", isOn: $form.showCensored)
            } else {
                TextField("Доверие, %", text: $form.input.confidence, prompt: Text("95"))
                Picker("Доверительный интервал", selection: $form.input.options.confidenceSide) {
                    ForEach(Analysis.ConfidenceSide.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
            }
            Toggle("Раздельные графики выборок", isOn: $form.input.options.separate)
            TextField("Минимум оси времени", text: $form.input.xMinimum)
            TextField("Максимум оси времени", text: $form.input.xMaximum)
        }
    }
}

struct ReliabilityDistributionOverviewView: View {
    typealias Overview = ReliabilityDistributionOverview
    let result: Overview.Result
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(result.options.title ?? result.mode.name).font(.headline)
                Spacer()
                Button("Сохранить PNG", action: save)
            }
            if let error { Text(error).foregroundStyle(.red) }
            OverviewReport(result: result)
        }
    }

    @MainActor static func render(_ result: Overview.Result) throws -> Data {
        let figure = VStack(alignment: .leading, spacing: 14) {
            Text(result.options.title ?? result.reportTitle).font(.title.bold())
            OverviewReport(result: result, export: true)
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
        panel.nameFieldStringValue = result.samples.first?.intervalCounts == nil ? "RDOVIEW.png" : "IDOVIEW.png"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try Self.render(result).write(to: url, options: .atomic)
            error = nil
        } catch { self.error = error.localizedDescription }
    }
}

private struct OverviewReport: View {
    typealias Overview = ReliabilityDistributionOverview
    let result: Overview.Result
    var export = false

    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            summary
            let sets = result.options.separate ? result.samples.map { [$0] } : [result.samples]
            ForEach(sets.indices, id: \.self) { id in
                let samples = sets[id]
                if result.options.separate, let name = samples.first?.name {
                    Text(name).font(.headline)
                }
                panels(samples)
            }
            ForEach(result.samples.indices, id: \.self) { i in
                let sample = result.samples[i]
                if let table = sample.turnbullTable {
                    if export {
                        if table.count <= 60 {
                            Text("Оценки Тёрнбулла · \(sample.name)").font(.subheadline.weight(.semibold))
                            turnbullTable(table)
                        }
                    } else {
                        DisclosureGroup("Оценки Тёрнбулла · \(sample.name)") { turnbullTable(table) }
                    }
                } else if !sample.riskTable.isEmpty {
                    if export {
                        if result.mode == .intervalActuarial, sample.riskTable.count <= 60 {
                            Text("Таблица дожития · \(sample.name)").font(.subheadline.weight(.semibold))
                            riskTable(sample)
                        }
                    } else {
                        DisclosureGroup("Таблица дожития · \(sample.name)") { riskTable(sample) }
                    }
                }
            }
        }
    }

    private var summary: some View {
        let isInterval = result.samples.first?.intervalCounts != nil
        var columns = isInterval ? ["Выборка", "Точные", "Справа", "Слева", "В интервале", "Исключено"]
            : ["Выборка", "Отказы", "Цензурировано", "Пропуски"]
        var rows = result.samples.map { sample -> [String] in
            if let counts = sample.intervalCounts {
                return [sample.name] + [counts.exact, counts.right, counts.left, counts.interval, sample.missing].map(String.init)
            }
            return [sample.name, String(sample.failures), String(sample.censored), String(sample.missing)]
        }
        if case .parametric(let model) = result.mode {
            let parameters = model == .normal ? ["Положение", "Масштаб"]
                : CapabilityDistribution(rawValue: model.rawValue)?.parameters.map(\.rawValue) ?? []
            let correlation = result.options.method == .leastSquares
            columns += parameters + ["Андерсон — Дарлинг (скорр.)"] + (correlation ? ["Корреляция Пирсона"] : [])
            for (i, sample) in result.samples.enumerated() {
                let fit = sample.fit?.candidates.first
                rows[i] += parameters.indices.map { index in
                    number(fit.flatMap { $0.parameters.indices.contains(index) ? $0.parameters[index] : nil })
                }
                rows[i].append(number(fit?.statistic))
                if correlation { rows[i].append(number(fit?.correlation)) }
            }
        }
        return AnalysisResultsTable(header: columns, rows: rows, scrolls: !export)
    }

    @ViewBuilder private func panels(_ samples: [Overview.Sample]) -> some View {
        switch result.mode {
        case .parametric(let model):
            let fits = samples.compactMap(\.fit)
            let censored = Dictionary(samples.compactMap { sample in sample.censoredPoints.map { (sample.name, $0) } },
                                      uniquingKeysWith: { first, _ in first })
            if export {
                VStack(spacing: 12) {
                    HStack(alignment: .top, spacing: 12) {
                        plot(.density, samples: samples)
                        ReliabilityProbabilityChart(model: model, samples: fits, options: result.options, censoredPoints: censored)
                    }
                    HStack(alignment: .top, spacing: 12) {
                        plot(.survival, samples: samples)
                        plot(.hazard, samples: samples)
                    }
                }
            } else {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 274), alignment: .top)], spacing: 12) {
                    plot(.density, samples: samples)
                    ReliabilityProbabilityChart(model: model, samples: fits, options: result.options, censoredPoints: censored)
                    plot(.survival, samples: samples)
                    plot(.hazard, samples: samples)
                }
            }
            ForEach(samples.indices, id: \.self) { i in
                if let error = samples[i].fit?.candidates.first?.issue {
                    Text("\(samples[i].name) · \(error)").foregroundStyle(.secondary)
                }
            }
        case .turnbull:
            plot(.survival, samples: samples)
        case .kaplanMeier, .actuarial, .intervalActuarial:
            HStack(alignment: .top, spacing: 12) {
                plot(.survival, samples: samples)
                plot(.hazard, samples: samples)
            }
        }
    }

    private func plot(_ kind: OverviewPlot.Quantity, samples: [Overview.Sample]) -> some View {
        OverviewPlot(quantity: kind, samples: samples, mode: result.mode, options: result.options)
    }

    private func riskTable(_ sample: Overview.Sample) -> some View {
        let interval = result.mode == .intervalActuarial
        let columns = ["Начало", "Конец", "Под риском", "Отказы", "Цензурировано"]
            + (interval ? ["Условная вероятность отказа"] : [])
            + ["Выживаемость", "Ст. ошибка", "Нижняя грань", "Верхняя грань", "Интенсивность"]
        return AnalysisResultsTable(header: columns, rows: sample.riskTable.map { row in
            let counts = [number(row.start), number(row.end), String(row.atRisk), String(row.failures), String(row.withdrawn)]
            let conditional = interval ? [percent(Double(row.failures) / (Double(row.atRisk) - Double(row.withdrawn) / 2))] : []
            return counts + conditional + [percent(row.survival), percent(row.standardError), percent(row.lower),
                                           percent(row.upper), number(row.hazard)]
        }, scrolls: !export)
    }

    private func turnbullTable(_ table: [Overview.TurnbullRow]) -> some View {
        let columns = ["Начало", "Конец", "Вероятность отказа", "Ошибка вероятности", "Выживаемость",
                       "Ошибка выживаемости", "Нижняя грань", "Верхняя грань"]
        return AnalysisResultsTable(header: columns, rows: table.map { row in
            [number(row.start), number(row.end), percent(row.probability), percent(row.probabilityError),
             row.end == nil ? "—" : percent(row.survival), percent(row.standardError), percent(row.lower), percent(row.upper)]
        }, scrolls: !export)
    }

    private func number(_ value: Double?) -> String {
        guard let value else { return "—" }
        let format = FloatingPointFormatStyle<Double>.number.precision(.significantDigits(1...7))
        return value.formatted(value != 0 && abs(value) < 0.001 ? format.notation(.scientific) : format)
    }

    private func percent(_ value: Double?) -> String {
        value?.formatted(.percent.precision(.fractionLength(0...3))) ?? "—"
    }
}

struct OverviewPlot: View {
    typealias Overview = ReliabilityDistributionOverview

    enum Quantity: String {
        case density = "Плотность вероятности"
        case survival = "Выживаемость"
        case failure = "Накопленная вероятность отказа"

        var isProbability: Bool { self == .survival || self == .failure }
        case hazard = "Интенсивность отказов"
    }

    struct Dot: Identifiable {
        let id: Int
        let time: Double
        let value: Double
        let sample: String
        var lower: Double? = nil
        var upper: Double? = nil
    }

    let quantity: Quantity
    let samples: [Overview.Sample]
    let mode: Overview.Mode
    let options: Overview.Analysis.Options
    @State private var selectedTime: Double? = nil

    var body: some View {
        let plot = points
        let domain = timeDomain(plot)
        VStack(alignment: .leading, spacing: 8) {
            Text(quantity.rawValue).font(.subheadline.weight(.semibold))
            if let domain, !plot.isEmpty {
                chart(plot, domain: domain)
                if let focus = selectedTime.flatMap({ x in plot.min(by: { abs($0.time - x) < abs($1.time - x) }) }) {
                    let formatted = quantity.isProbability ? focus.value.formatted(.percent.precision(.fractionLength(0...2)))
                        : rate(focus.value)
                    Text("\(focus.sample) · \(focus.time.formatted(.number.precision(.significantDigits(1...6)))) · \(formatted)")
                        .font(.caption.monospacedDigit())
                }
            } else {
                Text("Нет значений для выбранного диапазона.").font(.callout).foregroundStyle(.secondary)
                    .frame(height: 208, alignment: .topLeading)
            }
        }
        .padding(12).frame(maxWidth: .infinity, alignment: .leading)
        .background(.quaternary.opacity(0.28), in: RoundedRectangle(cornerRadius: 10))
    }

    private var stepCurve: Bool {
        switch mode {
        case .parametric: false
        case .kaplanMeier, .turnbull: true
        case .actuarial, .intervalActuarial: quantity.isProbability
        }
    }

    private func chart(_ points: [Dot], domain: ClosedRange<Double>) -> some View {
        let maximum = points.map(\.value).max() ?? 0
        let top = maximum > 0 ? maximum + min(0.08 * maximum, Double.greatestFiniteMagnitude - maximum) : 1
        return Chart(points) { point in
            if quantity.isProbability, point.lower != nil || point.upper != nil {
                AreaMark(x: .value("Время", point.time), yStart: .value("Нижняя граница", point.lower ?? point.value),
                         yEnd: .value("Верхняя граница", point.upper ?? point.value), series: .value("Выборка", point.sample))
                    .foregroundStyle(by: .value("Выборка", point.sample)).opacity(0.13)
                    .interpolationMethod(stepCurve ? .stepEnd : .linear)
            }
            LineMark(x: .value("Время", point.time), y: .value(quantity.rawValue, point.value),
                     series: .value("Выборка", point.sample))
                .foregroundStyle(by: .value("Выборка", point.sample))
                .interpolationMethod(stepCurve ? .stepEnd : .linear)
            if quantity == .hazard, point.value > 0 && !stepCurve && modeIsEmpirical {
                PointMark(x: .value("Время", point.time), y: .value(quantity.rawValue, point.value))
                    .foregroundStyle(by: .value("Выборка", point.sample)).symbolSize(20)
            }
        }
        .chartXScale(domain: domain, range: .plotDimension(startPadding: 3, endPadding: 8))
        .chartYScale(domain: 0...(quantity.isProbability ? 1 : top))
        .chartXAxisLabel(options.xLabel ?? "Время")
        .chartXAxis {
            AxisMarks(values: .automatic(desiredCount: 4)) { axis in
                AxisGridLine(); AxisTick()
                AxisValueLabel {
                    if let time = axis.as(Double.self) {
                        Text(time.formatted(.number.precision(.significantDigits(1...5)))).fixedSize()
                    }
                }
            }
        }
        .chartYAxis {
            if quantity.isProbability {
                AxisMarks(values: [0.0, 0.25, 0.5, 0.75, 1.0]) { axis in
                    AxisGridLine(); AxisTick()
                    AxisValueLabel {
                        if let fraction = axis.as(Double.self) { Text(fraction.formatted(.percent)) }
                    }
                }
            } else {
                AxisMarks(values: .automatic(desiredCount: 4)) { axis in
                    AxisGridLine(); AxisTick()
                    AxisValueLabel {
                        if let value = axis.as(Double.self) { Text(rate(value)).fixedSize() }
                    }
                }
            }
        }
        .chartXSelection(value: $selectedTime)
        .chartLegend(samples.count > 1 ? .visible : .hidden)
        .chartPlotStyle { $0.clipped() }
        .frame(height: 208)
        .accessibilityLabel(quantity.rawValue)
    }

    private func rate(_ value: Double) -> String {
        let format = FloatingPointFormatStyle<Double>.number.precision(.significantDigits(1...4))
        return value.formatted(value > 0 && value < 0.001 ? format.notation(.scientific) : format)
    }

    private var modeIsEmpirical: Bool {
        if case .parametric = mode { return false }
        return true
    }

    private var points: [Dot] {
        var output: [Dot] = []
        for sample in samples {
            if !modeIsEmpirical {
                for row in sample.curve {
                    let value = switch quantity {
                    case .survival: row.survival
                    case .failure: 1 - row.survival
                    case .density: row.density
                    case .hazard: row.hazard
                    }
                    if let value, value.isFinite {
                        output.append(Dot(id: output.count, time: row.time, value: value, sample: sample.name))
                    }
                }
                continue
            }
            if let table = sample.turnbullTable, quantity.isProbability {
                let initial = quantity == .failure ? 0.0 : 1.0
                output.append(Dot(id: output.count, time: min(0, sample.range.lowerBound), value: initial, sample: sample.name,
                                  lower: initial, upper: initial))
                for row in table {
                    guard let time = row.end else { continue }
                    let cumulative = quantity == .failure
                    output.append(Dot(id: output.count, time: time, value: cumulative ? 1 - row.survival : row.survival,
                                      sample: sample.name, lower: cumulative ? row.upper.map { 1 - $0 } : row.lower,
                                      upper: cumulative ? row.lower.map { 1 - $0 } : row.upper))
                }
                if let last = output.last, last.time < sample.range.upperBound {
                    output.append(Dot(id: output.count, time: sample.range.upperBound, value: last.value, sample: sample.name,
                                      lower: last.lower, upper: last.upper))
                }
                continue
            }
            let rows = sample.riskTable
            guard let first = rows.first?.start else { continue }
            if quantity.isProbability {
                let initial = quantity == .failure ? 0.0 : 1.0
                output.append(Dot(id: output.count, time: min(0, first), value: initial, sample: sample.name,
                                  lower: initial, upper: initial))
            } else if case .kaplanMeier = mode {
                output.append(Dot(id: output.count, time: min(0, first), value: 0, sample: sample.name))
            }
            for row in rows {
                guard let end = row.end else { continue }
                if quantity.isProbability {
                    let cumulative = quantity == .failure
                    output.append(Dot(id: output.count, time: end, value: cumulative ? 1 - row.survival : row.survival,
                                      sample: sample.name, lower: cumulative ? row.upper.map { 1 - $0 } : row.lower,
                                      upper: cumulative ? row.lower.map { 1 - $0 } : row.upper))
                } else if let value = row.hazard {
                    let time = row.start + (end - row.start) / 2
                    output.append(Dot(id: output.count, time: time, value: value, sample: sample.name))
                }
            }
        }
        return output
    }

    private func timeDomain(_ plot: [Dot]) -> ClosedRange<Double>? {
        guard let first = plot.map(\.time).min(), let last = plot.map(\.time).max() else { return nil }
        let low = options.xMinimum ?? first
        let raw = options.xMaximum ?? last
        let high = raw == low && options.xMaximum == nil ? low + 1 : raw
        return low < high ? low...high : nil
    }
}
