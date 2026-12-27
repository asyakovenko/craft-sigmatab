import AppKit
import Charts
import SigmaCore
import SwiftUI
import UniformTypeIdentifiers

struct ProbitFields: View {
    struct Form: Sendable {
        var response: String?, counts: String?, stress: String?, factor: String?, start: String?
        var event: Cell?, reference: Cell?
        var confidence = "95", natural = "0", percents = "", stresses = "", iterations = "20", hosmer = "10"
        var options = Probit.Options()

        func result(in sheet: Worksheet, cancellation: () throws -> Void) throws -> Probit.Result {
            func find(_ id: String?) -> Column? { sheet.columns.first { $0.id == id } }
            guard let response = find(response), let stress = find(stress) else {
                throw SigmaError.invalid("Выберите отклик и столбец нагрузки.")
            }
            let parser = ReliabilityDistributionIDFields.Form()
            var request = options
            request.confidence = try (parser.number(confidence) ?? 95) / 100
            request.natural = try parser.number(natural) ?? 0
            request.event = request.format == .frequency ? event : nil
            request.reference = find(factor) == nil ? nil : reference
            request.additionalPercents = try numbers(percents, parser: parser)
            request.stresses = try numbers(stresses, parser: parser)
            guard let iterations = Int(iterations.trimmingCharacters(in: .whitespaces)),
                  let hosmer = Int(hosmer.trimmingCharacters(in: .whitespaces)) else {
                throw SigmaError.invalid("Укажите целое число итераций и групп.")
            }
            request.iterations = iterations
            request.hosmerGroups = hosmer
            if let values = find(start) {
                guard values.sampleNumbers.allSatisfy({ $0 != nil }) else {
                    throw SigmaError.invalid("В столбце начальных оценок есть пропуски.")
                }
                request.start = values.sampleNumbers.compactMap { $0 }
            }
            return try Probit.run(.init(response: response, counts: find(counts), stress: stress, factor: find(factor)),
                                  options: request, cancellation: cancellation)
        }

        private func numbers(_ input: String, parser: ReliabilityDistributionIDFields.Form) throws -> [Double] {
            try input.split(whereSeparator: { $0.isWhitespace || $0 == ";" }).compactMap { try parser.number(String($0)) }
        }
    }

    let sheet: Worksheet
    @Binding var form: Form

    var body: some View {
        let numeric = sheet.columns.filter { $0.kind == .numeric }
        Picker("Формат отклика", selection: $form.options.format) {
            ForEach(Probit.Format.allCases, id: \.self) { Text($0.rawValue).tag($0) }
        }
        .onChange(of: form.options.format) { _, _ in
            form.event = nil
            form.response = nil
            form.counts = nil
        }
        column(responseLabel, $form.response, form.options.format == .frequency ? sheet.columns : numeric)
        column(countLabel, $form.counts, numeric, optional: form.options.format == .frequency)
        column("Нагрузка", $form.stress, numeric)
        column("Фактор", $form.factor, sheet.columns, optional: true)
        if form.options.format == .frequency, let response = sheet.columns.first(where: { $0.id == form.response }) {
            levels("Код события", $form.event, BinaryLogistic.levels(in: response))
        }
        if let factor = sheet.columns.first(where: { $0.id == form.factor }) {
            let distinct = Set(factor.values.lazy.filter { $0 != .missing && $0 != .text("") })
            let ordered = distinct.sorted {
                if let first = $0.number, let second = $1.number { return first < second }
                return $0.text.localizedStandardCompare($1.text) == .orderedAscending
            }
            levels("Опорный уровень", $form.reference, Array(ordered.prefix(50)))
        }
        Picker("Распределение", selection: $form.options.distribution) {
            ForEach(Probit.Distribution.allCases, id: \.self) { Text($0.rawValue).tag($0) }
        }
        DisclosureGroup("Оценки и интервалы") {
            TextField("Дополнительные процентили, %", text: $form.percents, prompt: Text("Через пробел"))
            TextField("Нагрузка для оценок вероятности", text: $form.stresses, prompt: Text("Через пробел"))
            Toggle("Вероятность события в таблице", isOn: $form.options.failureProbabilities)
            TextField("Уровень доверия, %", text: $form.confidence)
            Picker("Доверительные границы", selection: $form.options.side) {
                ForEach(Probit.Side.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            Toggle("Нормальная аппроксимация интервала", isOn: $form.options.normalApproximation)
        }
        DisclosureGroup("Модель и вывод") {
            Toggle("Оценить фоновую вероятность", isOn: $form.options.estimateNatural)
            TextField(form.options.estimateNatural ? "Начальная фоновая вероятность" : "Фоновая вероятность", text: $form.natural)
            column("Начальные коэффициенты", $form.start, numeric, optional: true)
            TextField("Максимум итераций", text: $form.iterations)
            Toggle("Ход вычислений", isOn: $form.options.showSteps)
            Picker("Таблицы", selection: $form.options.brief) {
                Text("Скрыть").tag(0)
                Text("Коэффициенты и критерии").tag(1)
                Text("Оценки и процентили").tag(2)
                Text("Все результаты").tag(3)
            }
            if form.options.brief == 3 { TextField("Групп Хосмера — Лемешоу", text: $form.hosmer) }
        }
        DisclosureGroup("Графики") {
            ForEach(Probit.Graph.allCases, id: \.self) { graph in
                Toggle(graph.rawValue, isOn: Binding(
                    get: { form.options.graphs.contains(graph) },
                    set: { if $0 { form.options.graphs.insert(graph) } else { form.options.graphs.remove(graph) } }))
            }
            Toggle("Доверительные границы", isOn: $form.options.graphConfidence)
            Picker("Отображение групп", selection: $form.options.layout) {
                ForEach(Probit.Layout.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
        }
        .onChange(of: form.response) { _, _ in form.event = nil }
        .onChange(of: form.factor) { _, _ in form.reference = nil }
    }

    private var responseLabel: String {
        switch form.options.format {
        case .frequency: "Отклик"
        case .eventsTrials, .eventsOther: "События"
        case .otherTrials: "Несобытия"
        }
    }

    private var countLabel: String {
        switch form.options.format {
        case .frequency: "Частота"
        case .eventsTrials, .otherTrials: "Испытания"
        case .eventsOther: "Несобытия"
        }
    }

    private func column(_ title: String, _ binding: Binding<String?>, _ columns: [Column], optional: Bool = false) -> some View {
        Picker(title, selection: binding) {
            Text(optional ? "Нет" : "Выберите столбец").tag(String?.none)
            ForEach(columns) { Text($0.name).tag(Optional($0.id)) }
        }
    }

    private func levels(_ title: String, _ binding: Binding<Cell?>, _ choices: [Cell]) -> some View {
        Picker(title, selection: binding) {
            Text("По умолчанию").tag(Cell?.none)
            ForEach(choices, id: \.self) { Text($0.text).tag(Optional($0)) }
        }
    }
}

struct ProbitView: View {
    let result: Probit.Result
    var store: (([Column]) -> Void)?
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Button("Сохранить PNG", action: save)
                if let store {
                    Menu("Записать на лист") {
                        ForEach(Probit.Output.allCases, id: \.self) { output in
                            Button(label(output)) {
                                do {
                                    store(try result.columns(for: output))
                                    error = nil
                                } catch { self.error = error.localizedDescription }
                            }
                        }
                        Button("Матрица ковариации") {
                            do { store(try result.covarianceColumns()) }
                            catch { self.error = error.localizedDescription }
                        }
                    }
                }
            }
            if let error { Text(error).foregroundStyle(.red) }
            ProbitReport(result: result)
        }
    }

    private func label(_ output: Probit.Output) -> String {
        switch output {
        case .pearson: "Остатки Пирсона"
        case .deviance: "Остатки девианса"
        case .event: "Вероятность события по строкам"
        case .percent: "Проценты для процентилей"
        case .percentile: "Процентили"
        case .percentileErrors: "Ошибки процентилей"
        case .percentileLimits: "Границы процентилей"
        case .stress: "Уровни нагрузки"
        case .survival: "Вероятность выживания"
        case .failure: "Вероятность события"
        case .survivalLimits: "Границы вероятности выживания"
        case .failureLimits: "Границы вероятности события"
        case .coefficients: "Коэффициенты"
        case .coefficientErrors: "Ошибки коэффициентов"
        }
    }

    @MainActor static func render(_ result: Probit.Result) throws -> Data {
        let figure = VStack(alignment: .leading, spacing: 16) {
            Text(Probit.title).font(.title.bold())
            ProbitReport(result: result, export: true)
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
        panel.nameFieldStringValue = "PROBIT.png"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try Self.render(result).write(to: url, options: .atomic)
            error = nil
        } catch { self.error = error.localizedDescription }
    }
}

private struct ProbitReport: View {
    let result: Probit.Result
    var export = false
    @State private var pages: [String: Int] = [:]

    var body: some View {
        let options = result.options
        let distribution = options.distribution == .weibull ? "Распределение Вейбулла" : options.distribution.rawValue + " распределение"
        VStack(alignment: .leading, spacing: 15) {
            Text(distribution + " · \(options.confidence.formatted(.percent))")
                .foregroundStyle(.secondary)
            if options.brief > 0 {
                AnalysisResultsTable(header: ["Испытания", "События", "Несобытия", "Пропуски", "Фоновая вероятность", "Логарифм правдоподобия"],
                                     rows: [[number(result.trials), number(result.events), number(result.trials - result.events),
                                             result.omitted.formatted(), number(result.natural.value), number(result.logLikelihood)]], scrolls: !export)
                table("Коэффициенты", ["Параметр", "Оценка", "Ст. ошибка", "z", "p"], result.coefficients.map {
                    [$0.term, number($0.estimate), number($0.standardError), number($0.z), pValue($0.p)]
                })
                if !result.tests.isEmpty {
                    table("Критерии", ["Критерий", "χ²", "Ст. свободы", "p"], result.tests.map {
                        [$0.name, number($0.statistic), $0.df.formatted(), pValue($0.p)]
                    })
                }
            }
            ForEach(Probit.Graph.allCases.filter { options.graphs.contains($0) }, id: \.self) { graph in
                plots(graph)
            }
            if options.brief >= 2 {
                ForEach(result.groups.indices, id: \.self) { index in groupTables(index) }
            }
            if options.showSteps && !result.steps.isEmpty {
                table("Итерации", ["Итерация", "Логарифм правдоподобия"], result.steps.enumerated().map {
                    [$0.offset.formatted(), number($0.element)]
                })
            }
        }
    }

    private func groupTables(_ index: Int) -> some View {
        let group = result.groups[index]
        let suffix = result.groups.count > 1 ? " · " + group.label : ""
        let limits = ["Оценка", "Ст. ошибка", "Нижняя", "Верхняя"]
        return VStack(alignment: .leading, spacing: 10) {
            if !group.parameters.isEmpty {
                table("Параметры" + suffix, ["Параметр"] + limits, group.parameters.map { [$0.name] + estimate($0.estimate) })
            }
            if let potency = group.potency {
                table("Относительная чувствительность", ["Группы"] + limits,
                      [[result.groups[0].label + " и " + group.label] + estimate(potency)])
            }
            if !group.characteristics.isEmpty {
                table("Характеристики" + suffix, ["Параметр", "Оценка"], group.characteristics.map { [$0.name, number($0.estimate.value)] })
            }
            table("Процентили" + suffix, ["Процент"] + limits, group.percentiles.map { [number($0.percent)] + estimate($0.estimate) })
            if !group.probabilities.isEmpty {
                let failure = result.options.failureProbabilities
                table((failure ? "Вероятность события" : "Вероятность выживания") + suffix, ["Нагрузка"] + limits,
                      group.probabilities.map { [number($0.stress)] + estimate(failure ? $0.failure : $0.survival) })
            }
        }
    }

    private func table(_ title: String, _ columns: [String], _ rows: [[String]]) -> some View {
        let pageSize = export ? 100 : 40, count = max(1, (rows.count + (export ? 99 : 39)) / (export ? 100 : 40))
        let selection = Binding(get: { min(pages[title, default: 0], count - 1) }, set: { pages[title] = $0 })
        let offset = selection.wrappedValue * pageSize
        return VStack(alignment: .leading, spacing: 5) {
            Text(title).font(.subheadline.weight(.semibold))
            AnalysisResultsTable(header: columns, rows: Array(rows[offset..<min(offset + pageSize, rows.count)]), scrolls: !export)
            if count > 1 {
                if export { Text("Первые \(pageSize) из \(rows.count) строк").font(.caption) }
                else { Stepper("Страница \(selection.wrappedValue + 1) из \(count)", value: selection, in: 0...(count - 1)) }
            }
        }
    }

    @ViewBuilder private func plots(_ graph: Probit.Graph) -> some View {
        let all = Array(result.groups.indices)
        switch result.options.layout {
        case .overlay: plot(graph, groups: all)
        case .panels:
            ForEach(Array(stride(from: 0, to: all.count, by: 2)), id: \.self) { index in
                HStack(alignment: .top, spacing: 12) {
                    ForEach(index..<min(index + 2, all.count), id: \.self) { sub in plot(graph, groups: [sub]) }
                }
            }
        case .separate:
            ForEach(all, id: \.self) { index in plot(graph, groups: [index]) }
        }
    }

    private func plot(_ graph: Probit.Graph, groups: [Int]) -> some View {
        let residual = graph == .pearson || graph == .deviance
        let scale = graph == .probability
        let timeLabel = residual ? "Вероятность события" : "Нагрузка"
        let vertical = residual ? "Остаток" : graph == .survival ? "Выживание, %" : "Событие, %"
        let title = graph.rawValue + (groups.count == 1 && result.groups.count > 1 ? " · " + result.groups[groups[0]].label : "")
        let ticks = [1, 5, 10, 25, 50, 75, 90, 99].map(Double.init)
        let coordinates = ticks.compactMap { tick in coordinate(tick / 100, graph: graph).map { ($0, tick) } }
        let byGroup = Dictionary(grouping: result.observations, by: \.group)
        let stresses = Set(groups.flatMap { group in (byGroup[group] ?? []).map(\.stress) }).sorted()
        let logarithmic = !residual && result.options.distribution.usesLogStress
        let domain = residual ? 0...1 : stressDomain(stresses, logarithmic: logarithmic)
        let tickIndices = stresses.count <= 6 ? Array(stresses.indices) : (0...5).map { $0 * (stresses.count - 1) / 5 }
        let xTicks = residual ? [0, 0.25, 0.5, 0.75, 1] : tickIndices.map { stresses[$0] }
        return VStack(alignment: .leading, spacing: 7) {
            Text(title).font(.subheadline.weight(.semibold))
            Chart {
                if residual { RuleMark(y: .value("Ноль", 0)).foregroundStyle(Color.secondary) }
                ForEach(groups, id: \.self) { index in
                    let data = byGroup[index] ?? []
                    if !residual { fitMarks(graph, group: index, horizontal: timeLabel, vertical: vertical) }
                    pointMarks(graph, group: index, data: data, horizontal: timeLabel, vertical: vertical)
                }
            }
            .chartXAxisLabel(timeLabel)
            .chartYAxisLabel(vertical)
            .chartXScale(domain: domain, range: .plotDimension(padding: 5), type: logarithmic ? .log : .linear)
            .chartXAxis {
                AxisMarks(values: xTicks) {
                    AxisGridLine()
                    AxisTick()
                    AxisValueLabel()
                }
            }
            .chartYAxis {
                if scale {
                    AxisMarks(values: coordinates.map { $0.0 }) { value in
                        AxisGridLine()
                        AxisTick()
                        AxisValueLabel {
                            if let y = value.as(Double.self), let item = coordinates.first(where: { abs($0.0 - y) < 1e-8 }) {
                                Text(item.1.formatted())
                            }
                        }
                    }
                } else { AxisMarks() }
            }
            .chartLegend(groups.count > 1 ? .visible : .hidden)
            .chartPlotStyle { $0.clipped() }
            .frame(height: 220)
            .accessibilityLabel(title)
        }
        .padding(12).background(.quaternary.opacity(0.32), in: RoundedRectangle(cornerRadius: 10))
    }

    private func stressDomain(_ values: [Double], logarithmic: Bool) -> ClosedRange<Double> {
        guard let low = values.first, let high = values.last else { return 1...10 }
        if logarithmic {
            let lo = log(low), hi = log(high), padding = max(0.005, 0.06 * (hi - lo))
            return max(Double.leastNonzeroMagnitude, exp(lo - padding))...min(Double.greatestFiniteMagnitude, exp(hi + padding))
        }
        let padding = max(0.06 * (high - low), max(1, abs(low), abs(high)) * 1e-6)
        return max(-Double.greatestFiniteMagnitude, low - padding)...min(Double.greatestFiniteMagnitude, high + padding)
    }

    @ChartContentBuilder private func fitMarks(_ graph: Probit.Graph, group: Int, horizontal: String, vertical: String) -> some ChartContent {
        let series = result.groups[group]
        ForEach(series.graph.indices, id: \.self) { index in
            let row = series.graph[index]
            let estimate = graph == .survival ? row.survival : row.failure
            if let ordinate = coordinate(estimate.value, graph: graph) {
                if result.options.graphConfidence {
                    let low = result.options.side == .upper ? nil : estimate.lower.flatMap { coordinate($0, graph: graph) }
                    let high = result.options.side == .lower ? nil : estimate.upper.flatMap { coordinate($0, graph: graph) }
                    if low != nil || high != nil {
                        AreaMark(x: .value(horizontal, row.stress), yStart: .value("Нижняя", low ?? ordinate),
                                 yEnd: .value("Верхняя", high ?? ordinate))
                            .foregroundStyle(by: .value("Группа", series.label)).opacity(0.13)
                    }
                }
                LineMark(x: .value(horizontal, row.stress), y: .value(vertical, ordinate), series: .value("Группа", group))
                    .foregroundStyle(by: .value("Группа", series.label)).lineStyle(StrokeStyle(lineWidth: 2))
            }
        }
    }

    @ChartContentBuilder private func pointMarks(_ graph: Probit.Graph, group: Int, data: [Probit.Observation],
                                                  horizontal: String, vertical: String) -> some ChartContent {
        ForEach(growthSampleIndices(data.count), id: \.self) { index in
            let row = data[index], fitted = graph == .pearson || graph == .deviance
            let observed = row.events / row.trials
            let y = fitted ? (graph == .pearson ? row.pearson : row.deviance)
                : coordinate(graph == .survival ? 1 - observed : observed, graph: graph)
            if let y {
                PointMark(x: .value(horizontal, fitted ? row.probability : row.stress), y: .value(vertical, y))
                    .foregroundStyle(by: .value("Группа", result.groups[group].label)).symbolSize(29)
            }
        }
    }

    private func coordinate(_ probability: Double, graph: Probit.Graph) -> Double? {
        graph == .probability ? result.options.distribution.probabilityCoordinate(probability) : 100 * probability
    }

    private func estimate(_ value: Probit.Estimate?) -> [String] {
        [number(value?.value), number(value?.standardError),
         number(result.options.side == .upper ? nil : value?.lower), number(result.options.side == .lower ? nil : value?.upper)]
    }

    private func number(_ value: Double?) -> String {
        guard let value else { return "—" }
        if value != 0, abs(value) < 0.00001 {
            return value.formatted(.number.notation(.scientific).precision(.significantDigits(1...8)))
        }
        return value.formatted(.number.precision(.significantDigits(1...8)))
    }

    private func pValue(_ p: Double) -> String {
        if p > 0, p < 0.0001 { return p.formatted(.number.notation(.scientific).precision(.significantDigits(1...3))) }
        return number(p)
    }
}
