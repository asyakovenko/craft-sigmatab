import AppKit
import SigmaCore
import SwiftUI
import UniformTypeIdentifiers

struct DistributionIdentificationFields: View {
    typealias Model = DistributionIdentification.Model

    struct Form {
        var input = NormalCapabilityFields.Input.size
        var size = "", identifier: String?
        var columns: Set<String> = []
        var all = true
        var selected: Set<Model> = [.normal, .weibull, .boxCox, .johnson]
        var lambda = "", criterion = "", confidence = "", percentiles = ""
        var separate = false, intervals = true, descriptive = true, fitTests = true, estimates = true, showPercentiles = false

        var models: [Model] { Model.allCases.filter { all || selected.contains($0) } }

        func options() throws -> DistributionIdentification.Options {
            func number(_ raw: String, _ label: String) throws -> Double? {
                let text = raw.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: ",", with: ".")
                if text.isEmpty { return nil }
                guard let value = Double(text), value.isFinite else { throw SigmaError.invalid("Проверьте поле «\(label)».") }
                return value
            }
            var result = DistributionIdentification.Options()
            result.models = models
            if models.contains(.boxCox) { result.lambda = try number(lambda, "λ Бокса — Кокса") }
            if models.contains(.johnson) { result.johnsonCriterion = try number(criterion, "Порог p Джонсона") ?? result.johnsonCriterion }
            if intervals || showPercentiles {
                result.confidence = try (number(confidence, "Уровень доверия") ?? 95) / 100
            }
            result.showIntervals = intervals
            result.separate = separate
            result.descriptive = descriptive
            result.fitTests = fitTests
            result.estimates = estimates
            if showPercentiles {
                let values = try percentiles.split(whereSeparator: { $0.isWhitespace || $0 == ";" }).compactMap {
                    try number(String($0), "Процентили")
                }
                result.percentiles = values.isEmpty ? DistributionIdentification.defaultPercentiles : values
            }
            return result
        }
    }

    @Binding var form: Form

    var body: some View {
        Toggle("Все распределения и преобразования", isOn: $form.all)
        if !form.all {
            DisclosureGroup("Выбранные модели · \(form.selected.count) из 4") {
                ForEach(Model.allCases) { model in
                    Toggle(model.name, isOn: Binding(get: { form.selected.contains(model) }, set: { include in
                        if include { form.selected.insert(model) }
                        else { form.selected.remove(model) }
                    })).disabled(form.selected.count >= 4 && !form.selected.contains(model))
                }
            }
        }
        if form.models.contains(.boxCox) {
            TextField("λ Бокса — Кокса", text: $form.lambda, prompt: Text("Подобрать"))
        }
        if form.models.contains(.johnson) {
            TextField("Порог p Джонсона", text: $form.criterion, prompt: Text("0,01"))
        }
        DisclosureGroup("Отчёт") {
            Toggle("Описательные статистики", isOn: $form.descriptive)
            Toggle("Критерии согласия", isOn: $form.fitTests)
            Toggle("Оценки параметров", isOn: $form.estimates)
            Toggle("Процентили", isOn: $form.showPercentiles)
            if form.showPercentiles {
                TextField("Процентили через пробел", text: $form.percentiles, prompt: Text("Стандартный набор"))
            }
            Toggle("Доверительные полосы", isOn: $form.intervals)
            if form.intervals || form.showPercentiles {
                TextField("Уровень доверия, %", text: $form.confidence, prompt: Text("95"))
            }
            Toggle("Графики по одному в ряду", isOn: $form.separate)
        }
    }
}

struct DistributionIdentificationView: View {
    let result: DistributionIdentification.Result
    let accent: Color
    let transformed: ((DistributionIdentification.Model) throws -> Void)?
    @State private var exportIssue: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Согласие распределений с данными").font(.headline)
                Spacer()
                if transformed != nil, result.lambda != nil { Button("Записать Бокс — Кокс") { store(.boxCox) } }
                if transformed != nil, result.johnson != nil { Button("Записать Джонсон") { store(.johnson) } }
                Button("Сохранить PNG", action: save)
            }
            if let exportIssue { Text(exportIssue).font(.callout).foregroundStyle(.red) }
            DistributionIdentificationReport(result: result, accent: accent)
        }
    }

    private func store(_ model: DistributionIdentification.Model) {
        do {
            try transformed?(model)
            exportIssue = nil
        } catch { exportIssue = error.localizedDescription }
    }

    @MainActor private func save() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        panel.nameFieldStringValue = "DCAPA.png"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try Self.render(result).write(to: url, options: .atomic)
            exportIssue = nil
        } catch { exportIssue = error.localizedDescription }
    }

    @MainActor static func render(_ result: DistributionIdentification.Result) throws -> Data {
        let figure = VStack(alignment: .leading, spacing: 14) {
            Text(DistributionIdentification.title).font(.title.bold())
            Text(result.inputs.joined(separator: " · ")).font(.callout).foregroundStyle(.secondary)
            DistributionIdentificationReport(result: result, accent: .blue, forExport: true)
        }.padding(22).frame(width: result.options.separate ? 760 : 1160)
            .background(.white).environment(\.colorScheme, .light)
        guard let output = SessionGraphFile.raster(figure, format: .png, dpi: 144) else {
            throw SigmaError.invalid("Не удалось сформировать PNG отчёта.")
        }
        return output
    }
}

private struct DistributionIdentificationReport: View {
    typealias Model = DistributionIdentification.Model
    let result: DistributionIdentification.Result
    let accent: Color
    var forExport = false
    @State private var percentileModel: Model?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if result.options.descriptive { description }
            if result.options.fitTests && result.options.estimates {
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .top, spacing: 18) {
                        fitTests.fixedSize(horizontal: true, vertical: false)
                        parameterTable.fixedSize(horizontal: true, vertical: false)
                    }
                    VStack(alignment: .leading, spacing: 14) { fitTests; parameterTable }
                }
            } else {
                if result.options.fitTests { fitTests }
                if result.options.estimates { parameterTable }
            }
            if let lambda = result.lambda { Text("Бокс — Кокс · λ \(number(lambda))").font(.callout) }
            if let transform = result.johnson {
                let values = transform.parameters
                Text("Джонсон · \(values.family.rawValue) · γ \(number(values.gamma)) · η \(number(values.eta)) · ε \(number(values.epsilon)) · λ \(number(values.lambda))")
                    .font(.callout)
            }
            LazyVGrid(columns: result.options.separate ? [GridItem(.flexible())]
                      : [GridItem(.adaptive(minimum: 260), spacing: 12, alignment: .top)], spacing: 12) {
                ForEach(result.candidates) { row in
                    switch row.fit {
                    case .normal(let plot):
                        NormalProbabilityPlotView(plot: plot, count: result.sample.count, title: row.model.name, accent: accent,
                            showsTest: true, confidence: result.options.showIntervals ? result.options.confidence : nil)
                    case .flexible(let model, let plot):
                        NonnormalProbabilityPlotView(plot: plot, model: model, accent: accent, title: row.model.name)
                    case .unavailable(let reason):
                        VStack(alignment: .leading, spacing: 8) {
                            Text(row.model.name).font(.headline)
                            Text(reason).font(.callout).foregroundStyle(.secondary)
                        }.frame(maxWidth: .infinity, alignment: .leading).padding(12)
                            .background(.quaternary.opacity(0.32), in: RoundedRectangle(cornerRadius: 10))
                    }
                }
            }
            if !result.options.percentiles.isEmpty { percentileTable }
        }
    }

    private var description: some View {
        let sample = result.sample
        let rows = [[sample.count.formatted(), sample.missing.formatted(), number(sample.mean), number(sample.sigma),
                     number(sample.median), number(sample.minimum), number(sample.maximum),
                     number(sample.skewness), number(sample.kurtosis)]]
        return VStack(alignment: .leading, spacing: 7) {
            Text("Описательные статистики").font(.headline)
            AnalysisResultsTable(header: ["N", "Пропуски", "Среднее", "Ст. откл.", "Медиана", "Мин.", "Макс.", "Асимметрия", "Эксцесс"],
                                 rows: rows, scrolls: !forExport)
        }
    }

    private var fitTests: some View {
        let rows = result.candidates.map { row in
            [row.model.name, number(row.statistic, digits: 3),
             (row.pBound.map { $0.rawValue + " " } ?? "") + number(row.pValue, digits: 3), number(row.likelihoodRatioP, digits: 3)]
        }
        return VStack(alignment: .leading, spacing: 7) {
            Text("Критерии согласия").font(.headline)
            AnalysisResultsTable(header: ["Распределение", "AD", "p", "p отношения правдоподобий"], rows: rows, scrolls: !forExport)
        }
    }

    private var parameterTable: some View {
        let rows = result.candidates.compactMap { row -> [String]? in
            switch row.fit {
            case .normal(let plot): return [row.model.name, number(plot.mean), "—", number(plot.sigma), "—"]
            case .flexible(let model, _):
                return [row.model.name, number(model[.location]), number(model[.shape]), number(model[.scale]), number(model[.threshold])]
            case .unavailable: return nil
            }
        }
        return VStack(alignment: .leading, spacing: 7) {
            Text("Оценки параметров").font(.headline)
            AnalysisResultsTable(header: ["Распределение", "Положение", "Форма", "Масштаб", "Порог"], rows: rows, scrolls: !forExport)
        }
    }

    private var percentileTable: some View {
        let available = result.candidates.filter { !$0.percentiles.isEmpty }
        let active = available.first { $0.model == percentileModel } ?? available.first
        return VStack(alignment: .leading, spacing: 7) {
            Text("Процентили").font(.headline)
            if !forExport && !available.isEmpty {
                Picker("Распределение", selection: Binding(get: { active?.model }, set: { percentileModel = $0 })) {
                    ForEach(available) { model in Text(model.model.name).tag(Optional(model.model)) }
                }
            }
            if forExport && !result.options.separate && available.count > 1 {
                let half = (available.count + 1) / 2
                HStack(alignment: .top, spacing: 18) {
                    percentileRows(Array(available.prefix(half)))
                    percentileRows(Array(available.dropFirst(half)))
                }
            } else {
                percentileRows(forExport ? available : [active].compactMap { $0 })
            }
        }
    }

    private func percentileRows(_ models: [DistributionIdentification.Candidate]) -> some View {
        let rows = models.flatMap { candidate in
            candidate.percentiles.map { [candidate.model.name, number($0.percent), number($0.value),
                                          number($0.standardError), number($0.lower), number($0.upper)] }
        }
        return AnalysisResultsTable(header: ["Распределение", "%", "Оценка", "Ст. ошибка", "Нижняя", "Верхняя"],
                                    rows: rows, scrolls: !forExport)
    }

    private func number(_ value: Double?, digits: Int = 6) -> String {
        guard let value else { return "—" }
        if value != 0 && abs(value) < 1e-5 { return value.formatted(.number.notation(.scientific).precision(.significantDigits(1...5))) }
        return value.formatted(.number.precision(.fractionLength(0...digits)))
    }
}
