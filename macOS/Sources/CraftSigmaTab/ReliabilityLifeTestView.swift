import AppKit
import SigmaCore
import SwiftUI
import UniformTypeIdentifiers

struct ReliabilityLifeTestFields: View {
    struct Form: Sendable {
        var overview = ReliabilityDistributionOverviewFields.Form()
        var times = ""
        var failureProbability = false
        var showHazard = false

        func result(in sheet: Worksheet, cancellation: () throws -> Void) throws -> ReliabilityLifeTest.Result {
            let (samples, by, provided) = try overview.input.request(in: sheet)
            let mode = try overview.mode()
            var options = provided
            let percentiles = overview.input.percentiles.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? [] : provided.percentiles
            options.percentiles = Set(ReliabilityLifeTest.defaultPercentiles + percentiles).sorted()
            let times = try times.split { $0.isWhitespace || $0 == ";" }
                .compactMap { try overview.input.number(String($0)) }
            let plots: Set<ReliabilityLifeTest.Plot>? = if overview.kind == .parametric && showHazard {
                [.probability, failureProbability ? .failure : .survival, .hazard]
            } else { nil }
            return try ReliabilityLifeTest.run(samples, by: by, mode: mode, options: options, times: times,
                                               failureProbability: failureProbability, plots: plots,
                                               showCensored: overview.showCensored, cancellation: cancellation)
        }
    }

    let sheet: Worksheet
    @Binding var form: Form

    var body: some View {
        ReliabilityDistributionOverviewFields(sheet: sheet, form: $form.overview)
        TextField("Время для оценки вероятности", text: $form.times, prompt: Text("30 50 70"))
        Picker("Вероятность", selection: $form.failureProbability) {
            Text("Выживаемость").tag(false)
            Text("Накопленная вероятность отказа").tag(true)
        }
        if form.overview.kind == .parametric {
            TextField("Дополнительные процентили", text: $form.overview.input.percentiles, prompt: Text("0,1 2,5"))
            TextField("Доверие, %", text: $form.overview.input.confidence, prompt: Text("95"))
            Picker("Доверительный интервал", selection: $form.overview.input.options.confidenceSide) {
                ForEach(ReliabilityDistributionID.ConfidenceSide.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            Toggle("График интенсивности отказов", isOn: $form.showHazard)
        }
    }
}

struct ReliabilityLifeTestView: View {
    typealias Analysis = ReliabilityDistributionID
    typealias Test = ReliabilityLifeTest
    let result: Test.Result
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(result.overview.options.title ?? (result.systemPercentiles == nil ? result.overview.mode.name : "Общий ресурс системы")).font(.headline)
                Spacer()
                Button("Сохранить PNG", action: save)
            }
            if let error { Text(error).foregroundStyle(.red) }
            ReliabilityLifeTestReport(result: result)
        }
    }

    @MainActor static func render(_ result: Test.Result) throws -> Data {
        let figure = VStack(alignment: .leading, spacing: 15) {
            Text(result.overview.options.title ?? result.reportTitle).font(.title.bold())
            ReliabilityLifeTestReport(result: result, export: true)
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
        panel.nameFieldStringValue = result.overview.samples.first?.intervalCounts == nil ? "LTEST.png" : "LTABLE.png"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try Self.render(result).write(to: url, options: .atomic)
            error = nil
        } catch { self.error = error.localizedDescription }
    }
}

private struct ReliabilityLifeTestReport: View {
    typealias Test = ReliabilityLifeTest
    typealias Sample = Test.Overview.Sample
    typealias Estimate = Test.Analysis.Estimate
    let result: Test.Result
    var export = false

    var body: some View {
        let overview = result.overview
        let samples = overview.samples
        let tests = [("Логранговый", result.logRank), ("Уилкоксона", result.wilcoxon)]
        VStack(alignment: .leading, spacing: 16) {
            if result.tables.contains(.method) {
                let method: String = if result.systemPercentiles != nil {
                    "Несколько причин отказа · " + overview.options.method.rawValue
                } else if case .parametric = overview.mode {
                    "\(overview.mode.name) · \(overview.options.method.rawValue)"
                } else { overview.mode.name }
                Text("\(method) · Доверие \(overview.options.confidence.formatted(.percent))")
                    .foregroundStyle(.secondary)
            }
            if result.tables.contains(.censoring) { censoring(samples) }
            if result.tables.contains(.comparison), tests.contains(where: { $0.1 != nil }) {
                table("Сравнение кривых выживаемости", ["Критерий", "χ²", "Степени свободы", "p"], tests.compactMap { title, test in
                    test.map { [title, number($0.statistic), String($0.degreesOfFreedom), number($0.p)] }
                })
            }
            let sets = overview.options.separate ? samples.map { [$0] } : [samples]
            let plots = Test.Plot.allCases.filter(result.plots.contains)
            ForEach(sets.indices, id: \.self) { index in
                if !plots.isEmpty {
                    if overview.options.separate, let sample = sets[index].first {
                        Text(sample.name).font(.headline)
                    }
                    ForEach(Array(stride(from: 0, to: plots.count, by: 2)), id: \.self) { offset in
                        HStack(alignment: .top, spacing: 12) {
                            ForEach(plots[offset..<min(plots.count, offset + 2)], id: \.self) { item in
                                plot(item, samples: sets[index])
                            }
                        }
                    }
                }
            }
            if result.tables.contains(.characteristics) { characteristics(samples) }
            comparisonDetails(result.logRank, score: .logRank, matrix: .logRankCovariance, title: "Логранговый критерий")
            comparisonDetails(result.wilcoxon, score: .wilcoxon, matrix: .wilcoxonCovariance, title: "Критерий Уилкоксона")
            ForEach(samples.indices, id: \.self) { index in sampleDetails(samples[index], index: index) }
        }
    }

    private func censoring(_ samples: [Sample]) -> some View {
        let interval = samples.first?.intervalCounts != nil
        let headings = interval ? ["Выборка", "Точные отказы", "Справа", "Слева", "В интервале", "Исключено"]
            : ["Выборка", "Отказы", "Цензурировано", "Пропуски"]
        let rows = samples.map { sample -> [String] in
            if let counts = sample.intervalCounts {
                return [sample.name] + [counts.exact, counts.right, counts.left, counts.interval, sample.missing].map(String.init)
            }
            return [sample.name, String(sample.failures), String(sample.censored), String(sample.missing)]
        }
        return table("Цензурирование", headings, rows)
    }

    @ViewBuilder private func characteristics(_ samples: [Sample]) -> some View {
        if result.overview.mode == .intervalActuarial {
            table("Характеристики ресурса", ["Выборка", "Медиана", "Ст. ошибка", "Нижняя", "Верхняя"],
                  zip(samples, result.characteristics).map { [$0.name] + estimate($1.actuarialMedian) })
        } else if result.systemPercentiles != nil {
            table("Характеристики ресурса системы", ["Выборка", "Q1", "Медиана", "Q3"],
                  zip(samples, result.characteristics).map { [$0.name, number($1.firstQuartile), number($1.median), number($1.thirdQuartile)] })
        } else {
            table("Характеристики ресурса", ["Выборка", "Среднее", "Ст. ошибка", "Нижняя", "Верхняя", "Q1", "Медиана", "Q3", "IQR"],
                  zip(samples, result.characteristics).map { sample, details in
                      let range = details.thirdQuartile.flatMap { upper in details.firstQuartile.map { upper - $0 } }
                      return [sample.name] + estimate(details.mean) +
                          [number(details.firstQuartile), number(details.median), number(details.thirdQuartile), number(range)]
                  })
        }
    }

    @ViewBuilder private func sampleDetails(_ sample: Sample, index: Int) -> some View {
        if let fit = sample.fit?.candidates.first { parametric(sample.name, fit: fit) }
        if let estimates = result.systemPercentiles?[index], result.tables.contains(.percentiles) {
            percentileTable("Процентили системы · \(sample.name)", values: estimates)
        }
        let rows = result.probabilities[index]
        if result.tables.contains(.probability), !rows.isEmpty {
            let heading = result.failureProbability ? "Вероятность отказа" : "Выживаемость"
            if export && result.times.isEmpty && (sample.intervalCounts == nil || rows.count > 60) {
                Text("Подробная таблица вероятностей доступна в отчёте проекта.").font(.caption)
            } else {
                let atRisk = rows.contains { $0.atRisk != nil }
                table("\(heading) · \(sample.name)",
                      ["Время"] + (atRisk ? ["Под риском", "Отказы"] : []) + ["Оценка", "Ст. ошибка", "Нижняя", "Верхняя"],
                      rows.map { row in
                          [number(row.time)] + (atRisk ? [row.atRisk.map(String.init) ?? "—", row.failures.map(String.init) ?? "—"] : [])
                              + estimate(result.failureProbability ? row.failure : row.survival)
                      })
            }
        }
        if let rows = sample.turnbullTable, result.tables.contains(.turnbull), !export || rows.count <= 60 {
            table("Массы интервалов Тёрнбулла · \(sample.name)", ["Начало", "Конец", "Вероятность отказа", "Ст. ошибка"], rows.map {
                [number($0.start), number($0.end), number($0.probability), number($0.probabilityError)]
            })
        }
        if !sample.riskTable.isEmpty, !export || (sample.intervalCounts != nil && sample.riskTable.count <= 60),
           result.tables.contains(.actuarial) || result.tables.contains(.hazard) {
            riskDetails(sample)
        }
        if let rows = result.additionalTimes?[index], !rows.isEmpty, !export || rows.count <= 60 {
            table("Время до отказа половины работающих изделий · \(sample.name)",
                  ["Начальный момент", "Выживаемость", "Доп. время", "Ст. ошибка", "Нижняя", "Верхняя"],
                  rows.map { [number($0.start), number($0.survival)] + estimate($0.medianRemaining) })
        }
        if result.showComponents == true, let fits = sample.competingFits {
            ForEach(fits.indices, id: \.self) { i in
                let cause = fits[i]
                if let estimate = cause.candidates.first { parametric("\(sample.name) · \(cause.name)", fit: estimate) }
            }
        }
    }

    private func riskDetails(_ sample: Sample) -> some View {
        let rows = sample.riskTable.enumerated().map { index, row in
            let effective = Double(row.atRisk) - (row.start == row.end ? 0 : Double(row.withdrawn) / 2)
            let previous = index == 0 ? 1 : sample.riskTable[index - 1].survival
            let density = row.end.flatMap { $0 > row.start ? (previous - row.survival) / ($0 - row.start) : nil }
            let counts = [number(row.start), number(row.end), String(row.atRisk), String(row.failures), String(row.withdrawn)]
            return counts + [number(Double(row.failures) / effective), number(row.hazard), number(density)]
        }
        return table("Интервалы и интенсивность · \(sample.name)", ["Начало", "Конец", "Под риском", "Отказы", "Цензурировано",
                                                                  "Условная вероятность отказа", "Интенсивность", "Плотность"], rows)
    }

    @ViewBuilder private func parametric(_ name: String, fit: Test.Analysis.Candidate) -> some View {
        if let issue = fit.issue {
            Text("\(name) · \(issue)").foregroundStyle(.secondary)
        } else {
            if result.tables.contains(.parameters), let inference = fit.inference {
                let labels = fit.model.reliabilityParameterLabels
                table("Параметры · \(name) · \(fit.model.name)", ["Параметр", "Оценка", "Ст. ошибка", "Нижняя", "Верхняя"],
                      inference.parameters.enumerated().map { i, value in
                          [labels.indices.contains(i) ? labels[i] : "Параметр \(i + 1)"] + estimate(value)
                      })
            }
            if result.tables.contains(.goodness) {
                table("Согласие с распределением · \(name)", ["Андерсон — Дарлинг (скорр.)", "Корреляция", "Лог-правдоподобие"],
                      [[number(fit.statistic), number(fit.correlation), number(fit.inference?.logLikelihood)]])
            }
            if result.tables.contains(.percentiles) {
                percentileTable("Процентили · \(name)", values: fit.percentiles)
            }
        }
    }

    @ViewBuilder private func percentileTable(_ title: String, values: [Estimate?]) -> some View {
        let rows = zip(result.overview.options.percentiles, values).map { [number($0)] + estimate($1) }
        let headers = ["Процент", "Время", "Ст. ошибка", "Нижняя", "Верхняя"]
        if export { table(title, headers, rows) }
        else {
            DisclosureGroup(title) { AnalysisResultsTable(header: headers, rows: rows) }
        }
    }

    @ViewBuilder private func comparisonDetails(_ test: Test.Comparison?, score: Test.Table, matrix: Test.Table, title: String) -> some View {
        if let test {
            let names = result.overview.samples.map(\.name)
            if result.tables.contains(score) {
                table(title, ["Выборка", "Наблюдаемое", "Ожидаемое", "Разность"], names.indices.map { i in
                    [names[i], number(test.observed[i]), number(test.expected[i]), number(test.observed[i] - test.expected[i])]
                })
            }
            if result.tables.contains(matrix) {
                table("\(title) · Ковариация", ["Выборка"] + names, names.indices.map { i in
                    [names[i]] + test.covariance[i].map { number($0) }
                })
            }
        }
    }

    @ViewBuilder private func plot(_ kind: Test.Plot, samples: [Sample]) -> some View {
        let overview = result.overview
        if kind == .probability, case .parametric(let model) = overview.mode {
            if result.systemPercentiles != nil {
                VStack(spacing: 12) {
                    ForEach(samples.indices, id: \.self) { index in
                        let parts = samples[index].competingFits ?? []
                        let models = Test.Analysis.models.filter { candidate in parts.contains { $0.candidates.first?.model == candidate } }
                        ForEach(models) { model in
                            ReliabilityProbabilityChart(model: model, samples: parts.filter { $0.candidates.first?.model == model },
                                                        options: overview.options)
                        }
                    }
                }
            } else {
                let censored = Dictionary(samples.compactMap { sample in sample.censoredPoints.map { (sample.name, $0) } },
                                          uniquingKeysWith: { first, _ in first })
                ReliabilityProbabilityChart(model: model, samples: samples.compactMap(\.fit), options: overview.options, censoredPoints: censored)
            }
        } else if kind != .probability {
            let quantity: OverviewPlot.Quantity = switch kind {
            case .failure: .failure
            case .hazard: .hazard
            default: .survival
            }
            OverviewPlot(quantity: quantity, samples: samples, mode: overview.mode, options: overview.options)
        }
    }

    private func table(_ title: String, _ headers: [String], _ rows: [[String]]) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title).font(.subheadline.weight(.semibold))
            AnalysisResultsTable(header: headers, rows: rows, scrolls: !export)
        }
    }

    private func number(_ value: Double?) -> String {
        value?.formatted(.number.precision(.significantDigits(1...7))) ?? "—"
    }

    private func estimate(_ value: Estimate?) -> [String] {
        [value?.value, value?.standardError, value?.lower, value?.upper].map(number)
    }
}
