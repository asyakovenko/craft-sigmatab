import AppKit
import SigmaCore
import SwiftUI
import UniformTypeIdentifiers

struct AutomatedCapabilityFields: View {
    typealias Method = AutomatedCapability.Method

    struct Form {
        var input = NormalCapabilityFields.Input.size
        var size = "", identifier: String?
        var columns: Set<String> = []
        var lower = "", upper = "", target = "", alpha = "", tolerance = "", confidenceLevel = "", title = ""
        var preferred: Method?
        var compare = true
        var calculation = NonnormalCapability.Method.zScore
        var naming = NonparametricCapability.Naming.sixSigma
        var confidence = NormalCapability.Confidence.none
        var percent = false
        var showGraph = true

        func options() throws -> AutomatedCapability.Options {
            func number(_ raw: String, _ label: String) throws -> Double? {
                let value = raw.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: ",", with: ".")
                if value.isEmpty { return nil }
                guard let number = Double(value), number.isFinite else { throw SigmaError.invalid("Проверьте поле «\(label)».") }
                return number
            }
            var settings = AutomatedCapability.Options(lower: try number(lower, "LSL"), upper: try number(upper, "USL"))
            settings.preferred = preferred
            settings.automatic = preferred == nil || compare
            settings.target = try number(target, "Цель")
            settings.alpha = try number(alpha, "Уровень значимости") ?? 0.05
            settings.tolerance = try number(tolerance, "Допуск") ?? 6
            settings.method = calculation
            settings.naming = naming
            settings.confidence = confidence
            if confidence != .none { settings.confidenceLevel = try (number(confidenceLevel, "Уровень доверия") ?? 95) / 100 }
            settings.percent = percent
            settings.showGraph = showGraph
            let name = title.trimmingCharacters(in: .whitespacesAndNewlines)
            settings.graphTitle = name.isEmpty ? nil : name
            return settings
        }
    }

    @Binding var form: Form

    var body: some View {
        AnalysisTextField.labeled("Нижняя граница (LSL)", text: $form.lower, hint: "Не задана")
        AnalysisTextField.labeled("Верхняя граница (USL)", text: $form.upper, hint: "Не задана")
        Picker("Метод пригодности", selection: $form.preferred) {
            Text("Автоматически").tag(nil as Method?)
            ForEach(Method.ordered) { method in Text(method.name).tag(Optional(method)) }
        }
        if form.preferred != nil { Toggle("Сравнить с другими методами", isOn: $form.compare) }
        DisclosureGroup("Настройки пригодности") {
            AnalysisTextField.labeled("Цель", text: $form.target, hint: "Не задана")
            if form.preferred == nil || form.compare {
                AnalysisTextField.labeled("Уровень значимости α", text: $form.alpha, hint: "0,05")
            }
            AnalysisTextField.labeled("Допуск, σ", text: $form.tolerance, hint: "6")
            Picker("Индексы", selection: $form.naming) {
                ForEach(NonparametricCapability.Naming.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            Picker("Метод расчёта индексов", selection: $form.calculation) {
                ForEach(NonnormalCapability.Method.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            Picker("Доли вне допуска", selection: $form.percent) {
                Text("PPM").tag(false)
                Text("Проценты").tag(true)
            }
            Picker("Доверительные интервалы", selection: $form.confidence) {
                ForEach(NormalCapability.Confidence.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            if form.confidence != .none {
                AnalysisTextField.labeled("Уровень доверия, %", text: $form.confidenceLevel, hint: "95")
            }
            Toggle("Гистограмма пригодности", isOn: $form.showGraph)
            if form.showGraph { AnalysisTextField.labeled("Заголовок графика", text: $form.title) }
        }
    }
}

struct AutomatedCapabilityView: View {
    typealias Method = AutomatedCapability.Method
    let result: AutomatedCapability.Result
    let accent: Color
    let source: Worksheet?
    let outdated: Bool
    let addResult: (AnalysisRun) -> Void
    @State private var alternative: Method?
    @State private var problem: String?
    @State private var work: Task<Void, Never>?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Результат оценки пригодности").font(.headline)
                Spacer()
                if result.options.showGraph { Button("Сохранить PNG", action: save) }
            }
            if let source {
                let requested = alternative ?? result.selected
                let available = result.options.automatic ? result.evaluations.filter { $0.failure == nil }.map(\.method) : Method.ordered
                HStack {
                    Picker("Другой метод", selection: Binding(get: { requested }, set: { alternative = $0 })) {
                        ForEach(available) { method in Text(method.name).tag(method) }
                    }.fixedSize()
                    if let work {
                        Button("Отменить расчёт") { work.cancel() }
                    } else {
                        Button(requested == result.selected ? "Пересчитать метод" : "Рассчитать") { rerun(requested, in: source) }
                            .disabled(!outdated && requested == result.selected)
                    }
                }
            }
            if let problem { Text(problem).font(.callout).foregroundStyle(.red) }
            AutomatedCapabilityReport(result: result, accent: accent)
        }.onDisappear { work?.cancel() }
    }

    private func rerun(_ method: Method, in source: Worksheet) {
        let previous = result
        problem = nil
        let worker = Task.detached(priority: .userInitiated) {
            try previous.rerun(method, in: source, cancellation: Task.checkCancellation).report(in: source)
        }
        work = Task {
            defer { work = nil }
            do {
                let updated = try await withTaskCancellationHandler {
                    try await worker.value
                } onCancel: {
                    worker.cancel()
                }
                try Task.checkCancellation()
                addResult(updated)
            } catch is CancellationError {
            } catch { problem = error.localizedDescription }
        }
    }

    @MainActor private func save() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        panel.nameFieldStringValue = "ATCAPA.png"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try Self.render(result, format: .png, dpi: nil).write(to: url, options: .atomic)
            problem = nil
        } catch { problem = error.localizedDescription }
    }

    @MainActor static func save(_ request: SessionCommands.GraphExport, beside project: URL?) throws {
        guard case .automatedCapability(let result, let format, let dpi) = request.plot else {
            throw SigmaError.invalid("GSAVE не получил отчёт автоматической пригодности.")
        }
        let url = SessionGraphFile.url(for: request.path, beside: project, fileExtension: format.fileExtension)
        try SessionGraphFile.write(to: [url]) { _ in try? render(result, format: format, dpi: dpi) }
    }

    @MainActor static func render(_ result: AutomatedCapability.Result,
                                  format: SessionCommands.GraphExport.RasterFormat, dpi: Double?) throws -> Data {
        let figure = VStack(alignment: .leading, spacing: 14) {
            Text(result.options.windowTitle ?? AutomatedCapability.title).font(.title.bold())
            Text(result.inputs.joined(separator: " · ")).font(.callout).foregroundStyle(.secondary)
            AutomatedCapabilityReport(result: result, accent: .blue, forExport: true)
        }.padding(22).frame(width: 1080).background(.white).environment(\.colorScheme, .light)
        guard let data = SessionGraphFile.raster(figure, format: format, dpi: dpi) else {
            throw SigmaError.invalid("Не удалось сформировать отчёт.")
        }
        return data
    }
}

struct AutomatedCapabilityReport: View {
    let result: AutomatedCapability.Result
    let accent: Color
    var forExport = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 6) {
                Text(result.selected.name).font(.title3.bold())
                if result.options.preferred == nil {
                    if result.selected == .nonparametric {
                        Text("Среди оценённых моделей ни одна не прошла порог α = \(number(result.options.alpha)).")
                            .font(.callout).foregroundStyle(.secondary)
                    } else {
                        Text("Первый подходящий метод при α = \(number(result.options.alpha)).")
                            .font(.callout).foregroundStyle(.secondary)
                    }
                }
            }
            AnalysisResultsTable(header: ["Наблюдения", "Пропуски", "Медиана", "Среднее (исх.)", "Общее σ (исх.)"], rows: [
                [result.sample.count.formatted(), result.sample.missing.formatted(), number(result.sample.median),
                 number(result.sample.mean), number(result.sample.sigma)]
            ], scrolls: !forExport)
            switch result.analysis {
            case .normal(let report): NormalCapabilityReport(result: report, accent: accent, forExport: forExport)
            case .nonnormal(let report):
                NonnormalCapabilityReport(result: report, accent: accent, forExport: forExport, compactSummary: true)
            case .nonparametric(let report): NonparametricCapabilityReport(result: report, accent: accent, forExport: forExport)
            }
            if result.options.automatic { comparison }
        }
    }

    private var comparison: some View {
        let rows = result.evaluations.map { entry in
            let name = entry.method.name + (entry.method == result.selected ? " · выбран" : "")
            let p = (entry.pBound.map { $0.rawValue + " " } ?? "") + number(entry.pValue)
            return [name, p, number(entry.ppk), number(entry.cpk), number(entry.location), number(entry.scale),
                    number(entry.threshold), number(entry.shape)]
        }
        return VStack(alignment: .leading, spacing: 7) {
            Text("Сравнение методов").font(.headline)
            if result.options.preferred == nil {
                ForEach(result.evaluations) { entry in
                    if entry.failure == nil, entry.pBound == nil, let p = entry.pValue,
                       number(p) == number(result.options.alpha) {
                        let sign = p == result.options.alpha ? "=" : p < result.options.alpha ? "<" : ">"
                        Text("\(entry.method.name) до округления  ·  p \(sign) α  ·  \(AnalysisMetric.reportText(p, precise: true)) \(sign) \(AnalysisMetric.reportText(result.options.alpha, precise: true))")
                            .font(.callout.monospacedDigit())
                    }
                }
            }
            AnalysisResultsTable(header: ["Метод", "p", "Ppk / Cnpk", "Cpk", "Положение", "Масштаб", "Порог", "Форма"],
                                 rows: rows, scrolls: !forExport)
            let unavailable = result.evaluations.filter { $0.failure != nil }
            if !unavailable.isEmpty {
                ForEach(unavailable) { entry in
                    Text("\(entry.method.name) · \(entry.failure ?? "")").font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }

    private func number(_ value: Double?) -> String {
        NormalCapabilityReport.display(value, digits: 6)
    }
}
