import AppKit
import Charts
import SigmaCore
import SwiftUI
import UniformTypeIdentifiers

struct NonnormalCapabilityFields: View {
    struct Form {
        var distribution = CapabilityDistribution.weibull
        var lower = "", upper = "", target = "", tolerance = "", fixed = "", threshold = "", title = ""
        var lowerBoundary = false, upperBoundary = false
        var historical = false
        var parameters: [CapabilityDistribution.Parameter: String] = [:]
        var method = NonnormalCapability.Method.zScore
        var naming = NonparametricCapability.Naming.sixSigma
        var percent = false, benchmark = false, showGraph = true
        var input = NormalCapabilityFields.Input.size
        var size = "", identifier: String?
        var columns: Set<String> = []
        var diagnostics = NonnormalCapability.SixpackOptions()
        var breakout = "", rangeSpan = ""

        func options(sixpack: Bool = false) throws -> NonnormalCapability.Options {
            func number(_ raw: String, _ name: String, required: Bool = false) throws -> Double? {
                let text = raw.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: ",", with: ".")
                if text.isEmpty && !required { return nil }
                guard let value = Double(text), value.isFinite else { throw SigmaError.invalid("Проверьте поле «\(name)».") }
                return value
            }
            var result = NonnormalCapability.Options(lower: try number(lower, "LSL"), upper: try number(upper, "USL"))
            result.distribution = distribution
            result.lowerBoundary = !sixpack && lowerBoundary && result.lower != nil
            result.upperBoundary = !sixpack && upperBoundary && result.upper != nil
            if !sixpack { result.target = try number(target, "Цель") }
            result.tolerance = try number(tolerance, "Допуск") ?? 6
            result.method = method
            result.naming = naming
            result.percent = !sixpack && percent
            result.benchmark = benchmark
            result.showGraph = sixpack || showGraph
            let heading = title.trimmingCharacters(in: .whitespacesAndNewlines)
            result.graphTitle = heading.isEmpty ? nil : heading
            if historical {
                result.historical = try distribution.parameters.compactMap {
                    try number(parameters[$0] ?? "", $0.rawValue, required: true)
                }
            } else {
                result.fixed = try number(fixed, distribution.adjustedParameter.rawValue)
                if distribution.shifted { result.threshold = try number(threshold, "Порог") }
            }
            if sixpack {
                var chart = diagnostics
                if let raw = try number(breakout, "Последние группы или строки") {
                    guard let count = Int(exactly: raw), count > 0 else {
                        throw SigmaError.invalid("Укажите положительное число групп или строк.")
                    }
                    chart.charts.breakout = count
                }
                if let raw = try number(rangeSpan, "Длина скользящего размаха") {
                    guard let span = Int(exactly: raw), (2...100).contains(span) else {
                        throw SigmaError.invalid("Укажите длину скользящего размаха от 2 до 100.")
                    }
                    chart.span = span
                }
                result.sixpack = chart
            }
            return result
        }
    }

    @Binding var form: Form
    var sixpack = false

    var body: some View {
        Picker("Распределение", selection: $form.distribution) {
            ForEach(CapabilityDistribution.allCases, id: \.self) { Text($0.title).tag($0) }
        }
        .onChange(of: form.distribution) { _, _ in form.fixed = ""; form.threshold = "" }
        TextField("Нижняя граница (LSL)", text: $form.lower, prompt: Text("Не задана"))
        if !sixpack && !form.lower.isEmpty { Toggle("LSL — физическая граница", isOn: $form.lowerBoundary) }
        TextField("Верхняя граница (USL)", text: $form.upper, prompt: Text("Не задана"))
        if !sixpack && !form.upper.isEmpty { Toggle("USL — физическая граница", isOn: $form.upperBoundary) }
        DisclosureGroup("Оценка параметров") {
            Toggle("Исторические параметры", isOn: $form.historical)
            if form.historical {
                ForEach(form.distribution.parameters, id: \.self) { parameter in
                    TextField(parameter.rawValue, text: Binding(
                        get: { form.parameters[parameter] ?? "" },
                        set: { form.parameters[parameter] = $0 }
                    ))
                }
            } else {
                TextField(form.distribution.adjustedParameter.rawValue, text: $form.fixed, prompt: Text("Оценить"))
                if form.distribution.shifted { TextField("Порог", text: $form.threshold, prompt: Text("Оценить")) }
            }
        }
        if sixpack {
            DisclosureGroup("Контрольные карты") {
                Picker("Карта разброса", selection: $form.diagnostics.charts.dispersion) {
                    Text("Автоматически").tag(nil as CapabilitySixpack.Dispersion?)
                    ForEach(CapabilitySixpack.Dispersion.allCases, id: \.self) { Text($0.rawValue).tag(Optional($0)) }
                }
                Picker("Одиночные измерения", selection: $form.diagnostics.charts.movingRange) {
                    Text("Средний скользящий размах").tag(NormalCapability.Estimator.averageMovingRange)
                    Text("Медианный скользящий размах").tag(NormalCapability.Estimator.medianMovingRange)
                }
                TextField("Длина скользящего размаха", text: $form.rangeSpan, prompt: Text("2"))
                Picker("Размер подгрупп 2–8", selection: $form.diagnostics.charts.smallSubgroups) {
                    Text("Средний размах").tag(NormalCapability.Estimator.ranges)
                    Text("Среднее стандартное отклонение").tag(NormalCapability.Estimator.deviations)
                    Text("Объединённая оценка").tag(NormalCapability.Estimator.pooled)
                }
                Picker("Размер подгрупп от 9", selection: $form.diagnostics.charts.largeSubgroups) {
                    Text("Среднее стандартное отклонение").tag(NormalCapability.Estimator.deviations)
                    Text("Объединённая оценка").tag(NormalCapability.Estimator.pooled)
                }
                Toggle("Поправка на смещение", isOn: $form.diagnostics.withinCorrection)
                TextField("Последние группы или строки", text: $form.breakout, prompt: Text("25"))
            }
        }
        DisclosureGroup("Отчёт") {
            if !sixpack { TextField("Цель", text: $form.target, prompt: Text("Не задана")) }
            TextField("Допуск, σ", text: $form.tolerance, prompt: Text("6"))
            Picker("Метод", selection: $form.method) {
                ForEach(NonnormalCapability.Method.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            Picker("Индексы", selection: $form.naming) {
                ForEach(NonparametricCapability.Naming.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            if !sixpack {
                Picker("Доли вне допуска", selection: $form.percent) {
                    Text("PPM").tag(false)
                    Text("Проценты").tag(true)
                }
                Toggle("Показать гистограмму", isOn: $form.showGraph)
            }
            Toggle("Показать Z.Bench", isOn: $form.benchmark)
            if sixpack || form.showGraph { TextField("Заголовок графика", text: $form.title) }
        }
    }
}

struct NonnormalCapabilityView: View {
    let result: NonnormalCapability.Result
    let accent: Color
    let store: (([Column]) -> Void)?
    @State private var exportIssue: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text(result.sixpack == nil ? "Показатели пригодности" : "Графики диагностики").font(.headline)
                Spacer()
                if let store, result.sixpack == nil {
                    Button("Записать на лист") {
                        store(NonnormalCapability.Output.allCases.map { $0.column(for: [result]) })
                    }
                }
                if result.options.showGraph { Button("Сохранить PNG", action: save) }
            }
            if let exportIssue { Text(exportIssue).font(.callout).foregroundStyle(.red) }
            NonnormalCapabilityReport(result: result, accent: accent)
        }
    }

    @MainActor private func save() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        panel.nameFieldStringValue = result.sixpack == nil ? "NNCAPA.png" : "NNSIXPACK.png"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            guard let image = Self.render(result, format: .png, dpi: nil) else {
                throw SigmaError.invalid("Не удалось сформировать отчёт.")
            }
            try image.write(to: url, options: .atomic)
            exportIssue = nil
        } catch { exportIssue = error.localizedDescription }
    }

    @MainActor static func save(_ export: SessionCommands.GraphExport, beside project: URL?) throws -> Int {
        guard case .nonnormalCapability(let results, let format, let dpi) = export.plot else {
            throw SigmaError.invalid("GSAVE не получил отчёт о пригодности.")
        }
        let destination = SessionGraphFile.url(for: export.path, beside: project, fileExtension: format.fileExtension)
        let base = destination.deletingPathExtension().lastPathComponent.prefix(5)
        let paths = results.count == 1 ? [destination] : results.indices.map {
            destination.deletingLastPathComponent()
                .appendingPathComponent(base + String(format: "%03d", $0 + 1)).appendingPathExtension(format.fileExtension)
        }
        try SessionGraphFile.write(to: paths) { render(results[$0], format: format, dpi: dpi) }
        return results.count
    }

    @MainActor private static func render(
        _ result: NonnormalCapability.Result, format: SessionCommands.GraphExport.RasterFormat, dpi: Double?
    ) -> Data? {
        let figure = VStack(alignment: .leading, spacing: 14) {
            Text(result.title).font(.title.bold())
            Text(result.inputs.joined(separator: " · ")).font(.callout).foregroundStyle(.secondary)
            NonnormalCapabilityReport(result: result, accent: .blue, forExport: true)
        }.padding(22).frame(width: result.sixpack == nil ? 820 : 1080).background(.white).environment(\.colorScheme, .light)
        return SessionGraphFile.raster(figure, format: format, dpi: dpi)
    }
}

struct NonnormalCapabilityReport: View {
    let result: NonnormalCapability.Result
    let accent: Color
    var forExport = false
    var compactSummary = false
    private var options: NonnormalCapability.Options { result.options }
    private var references: [Reference] { [
        options.lower.map { Reference(name: options.lowerBoundary ? "LSL · граница" : "LSL", value: $0, color: .orange) },
        options.upper.map { Reference(name: options.upperBoundary ? "USL · граница" : "USL", value: $0, color: .orange) },
        options.target.map { Reference(name: "Цель", value: $0, color: .teal) }
    ].compactMap { $0 } }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let sixpack = result.sixpack {
                if let title = options.graphTitle { Text(title).font(.headline) }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 280), spacing: 12, alignment: .top)], spacing: 12) {
                    ForEach(sixpack.charts) { chart in
                        ControlChartView(series: chart, accent: accent, interactive: !forExport, showsLimits: true)
                    }
                    RecentCapabilityPlot(groups: sixpack.recent, mean: result.mean, accent: accent,
                                         individuals: sixpack.charts.first?.kind == .individuals)
                    histogram(height: 190, title: "Гистограмма пригодности")
                    NonnormalProbabilityPlotView(plot: sixpack.probability, model: result.distribution, accent: accent)
                    specificationPlot
                }
            }
            if result.sixpack != nil || compactSummary {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 240), spacing: 14, alignment: .topLeading)], spacing: 14) {
                    model
                    indices
                    outsideSpecification
                }
            } else {
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .top, spacing: 14) {
                        model.fixedSize(horizontal: true, vertical: false)
                        indices.fixedSize(horizontal: true, vertical: false)
                    }
                    VStack(alignment: .leading, spacing: 14) { model; indices }
                }
                outsideSpecification
            }
            if options.showGraph && result.sixpack == nil {
                histogram(height: 260, title: options.graphTitle ?? "Гистограмма и модель")
            }
            if let probability = result.probability {
                NonnormalProbabilityPlotView(plot: probability, model: result.distribution, accent: accent)
            }
        }
    }

    private var model: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(options.distribution.title).font(.headline)
            AnalysisResultsTable(header: ["Показатель", "Значение"], rows: [
                ["Наблюдения", result.count.formatted()], ["Пропуски", result.missing.formatted()], ["Среднее", number(result.mean)]
            ] + options.distribution.parameters.map { [$0.rawValue, number(result.distribution[$0])] }
                + [["LSL", number(options.lower)], ["USL", number(options.upper)]]
                + (result.sixpack == nil ? [["Цель", number(options.target)]] : []),
                scrolls: !forExport)
        }
    }

    private var indices: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text("Общая пригодность").font(.headline)
            AnalysisResultsTable(header: ["Индекс", "Оценка"],
                                 rows: zip(options.indexLabels, result.indices).map { [$0, number($1)] },
                                 scrolls: !forExport)
            if !options.benchmark {
                Text("\(options.method.rawValue) · допуск \(number(options.tolerance)) σ").font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private var outsideSpecification: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text("Изделия вне допуска · \(options.units)").font(.headline)
            AnalysisResultsTable(header: ["Группа", "Наблюдаемые", "Ожидаемые"], rows: [
                performance("Ниже LSL", result.observed.lower, result.expected.lower),
                performance("Выше USL", result.observed.upper, result.expected.upper),
                performance("Всего", result.observed.total, result.expected.total)
            ], scrolls: !forExport)
        }
    }

    private func histogram(height: CGFloat, title: String) -> some View {
        let domain = result.histogramScale?.range ?? graphDomain
        let step = (domain.upperBound - domain.lowerBound) / 240
        let width = result.bins[0].upper - result.bins[0].lower
        return VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.headline)
            Chart {
                ForEach(result.bins.filter { $0.upper > domain.lowerBound && $0.lower < domain.upperBound }) { bin in
                    RectangleMark(xStart: .value("От", max(domain.lowerBound, bin.lower)),
                                  xEnd: .value("До", min(domain.upperBound, bin.upper)),
                                  yStart: .value("Начало", 0), yEnd: .value("Частота", bin.count))
                        .foregroundStyle(accent.opacity(0.65))
                }
                ForEach(0...240, id: \.self) { i in
                    let x = domain.lowerBound + step * Double(i)
                    let height = result.distribution.density(x) * width * Double(result.count)
                    if height.isFinite {
                        LineMark(x: .value("Измерение", x), y: .value("Ожидаемая частота", height))
                            .foregroundStyle(.pink)
                    }
                }
                ForEach(references.filter { domain.contains($0.value) }) { reference in
                    RuleMark(x: .value(reference.name, reference.value)).foregroundStyle(reference.color)
                        .lineStyle(StrokeStyle(lineWidth: 2, dash: reference.name == "Цель" ? [] : [5, 4]))
                }
            }
            .chartXScale(domain: domain)
            .chartXAxisLabel(result.histogramScale == nil && result.inputs.count == 1 ? result.inputs[0] : "Измерение")
            .chartYAxisLabel("Частота")
            .frame(height: height)
            .accessibilityLabel("Гистограмма с кривой \(options.distribution.title)")
            HStack {
                Label("Подогнанная модель", systemImage: "waveform").foregroundStyle(.pink)
                ForEach(references) { reference in
                    Label("\(reference.name) \(number(reference.value))", systemImage: "line.horizontal.3")
                        .foregroundStyle(reference.color)
                }
            }.font(.caption)
        }
        .padding(12)
        .background(.quaternary.opacity(0.32), in: RoundedRectangle(cornerRadius: 10))
    }

    private var specificationPlot: some View {
        let lower = result.zLower.map { -$0 }, upper = result.zUpper
        let half = options.tolerance / 2
        let left = min(-half, lower ?? -half, upper ?? -half)
        let right = max(half, lower ?? half, upper ?? half)
        return VStack(alignment: .leading, spacing: 8) {
            Text("Разброс и допуск").font(.headline)
            Chart {
                RuleMark(xStart: .value("От", -half), xEnd: .value("До", half), y: .value("Интервал", "Общий разброс"))
                    .foregroundStyle(.pink).lineStyle(StrokeStyle(lineWidth: 3))
                ForEach([-half, 0, half], id: \.self) { x in
                    PointMark(x: .value("Z", x), y: .value("Интервал", "Общий разброс"))
                        .foregroundStyle(.pink).symbol(x == 0 ? .diamond : .square)
                }
                if lower != nil || upper != nil {
                    RuleMark(xStart: .value("От", lower ?? left), xEnd: .value("До", upper ?? right), y: .value("Интервал", "Допуск"))
                        .foregroundStyle(.teal).lineStyle(StrokeStyle(lineWidth: 3))
                    ForEach([lower, upper].compactMap { $0 }, id: \.self) { x in
                        PointMark(x: .value("Z", x), y: .value("Интервал", "Допуск")).foregroundStyle(.teal).symbol(.square)
                    }
                }
            }
            .chartYScale(domain: ["Допуск", "Общий разброс"])
            .chartXScale(domain: left...right)
            .chartYAxis { AxisMarks(position: .leading) }
            .chartXAxisLabel("Шкала Z")
            .frame(height: 190)
            .accessibilityLabel("Сравнение общего разброса и допуска на шкале Z")
        }
        .padding(12)
        .background(.quaternary.opacity(0.32), in: RoundedRectangle(cornerRadius: 10))
    }

    private var graphDomain: ClosedRange<Double> {
        let values = references.map(\.value)
        let first = result.bins[0].lower, last = result.bins[result.bins.count - 1].upper
        let low = min(values.min() ?? first, first), high = max(values.max() ?? last, last)
        let margin = (high - low) * 0.03
        guard margin.isFinite else { return first...last }
        return ((low - margin).isFinite ? low - margin : low)...((high + margin).isFinite ? high + margin : high)
    }

    private func performance(_ name: String, _ observed: Double?, _ expected: Double?) -> [String] {
        [name, number(observed.map { $0 * options.multiplier }), number(expected.map { $0 * options.multiplier })]
    }

    private func number(_ value: Double?) -> String {
        value?.formatted(.number.precision(.fractionLength(0...5))) ?? "—"
    }

    private struct Reference: Identifiable {
        let name: String
        let value: Double
        let color: Color
        var id: String { name }
    }
}

struct NonnormalProbabilityPlotView: View {
    let plot: NonnormalProbabilityPlot
    let model: CapabilityDistribution.Fit
    let accent: Color
    var title: String?

    var body: some View {
        let probabilities = [0.01, 0.99, 0.5, 0.10, 0.90, 0.25, 0.75]
        let span = (plot.quantiles.last?.score ?? 1) - (plot.quantiles.first?.score ?? 0)
        var axis: [(Double, Double)] = []
        for p in probabilities {
            if let score = try? NonnormalProbabilityPlot.score(p, model: model),
               axis.allSatisfy({ abs($0.0 - score) >= span * 0.075 }) {
                axis.append((score, p))
            }
        }
        let labels = Dictionary(axis, uniquingKeysWith: { first, _ in first })
        let ad = plot.statistic?.formatted(.number.precision(.fractionLength(3))) ?? "—"
        let p = plot.pValue?.formatted(.number.precision(.fractionLength(3))) ?? "—"
        return VStack(alignment: .leading, spacing: 8) {
            Text(title ?? "Вероятностный график · \(model.distribution.title)").font(.headline)
            Text("AD \(ad)  ·  p \(plot.pBound.map { $0.rawValue + " " } ?? "")\(p)")
                .font(.caption).monospacedDigit().foregroundStyle(.secondary)
            if plot.thresholdFixedForIntervals == true {
                Text("Порог зафиксирован для интервалов").font(.caption).foregroundStyle(.secondary)
            }
            Chart {
                ForEach(plot.quantiles) { point in
                    if let lower = point.lower, let upper = point.upper {
                        AreaMark(xStart: .value("Нижняя граница", lower), xEnd: .value("Верхняя граница", upper),
                                 y: .value("Квантиль", point.score))
                            .foregroundStyle(accent.opacity(0.14))
                    }
                    LineMark(x: .value("Измерение", point.value), y: .value("Квантиль", point.score))
                        .foregroundStyle(.secondary)
                }
                ForEach(plot.points) { point in
                    PointMark(x: .value("Измерение", point.value), y: .value("Квантиль", point.score))
                        .foregroundStyle(accent).symbolSize(19)
                }
            }
            .chartXScale(domain: .automatic(includesZero: false))
            .chartYScale(domain: .automatic(includesZero: false))
            .chartXAxis {
                AxisMarks(values: .automatic(desiredCount: 5)) { value in
                    AxisGridLine()
                    AxisTick()
                    AxisValueLabel {
                        if let x = value.as(Double.self) {
                            let measurement = plot.logOrigin.map { $0 + exp(x) } ?? x
                            Text(measurement.formatted(.number.precision(.significantDigits(1...3))))
                        }
                    }
                }
            }
            .chartYAxis {
                AxisMarks(position: .trailing, values: labels.keys.sorted()) { value in
                    AxisGridLine()
                    AxisTick()
                    AxisValueLabel {
                        if let score = value.as(Double.self), let fraction = labels[score] {
                            Text(fraction.formatted(.percent.precision(.fractionLength(0))))
                        }
                    }
                }
            }
            .chartXAxisLabel("Измерение")
            .chartYAxisLabel("Накопленная доля")
            .frame(height: 190)
            .accessibilityLabel("Вероятностный график · \(model.distribution.title)")
        }
        .padding(12)
        .background(.quaternary.opacity(0.32), in: RoundedRectangle(cornerRadius: 10))
    }
}
