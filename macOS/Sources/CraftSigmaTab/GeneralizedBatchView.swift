import SigmaCore
import SwiftUI

struct GeneralizedBatchView: View {
    let fit: PredictionFit
    let model: AnalysisRun
    let sheet: Worksheet
    let addResult: (AnalysisRun) -> Void
    let store: (GeneralizedPredictionBatch, Set<GeneralizedPredictionBatch.Statistic>) -> Void
    @State private var mappings: [String: String] = [:]
    @State private var report: GeneralizedPredictionBatch?
    @State private var issue: String?
    @State private var calculation: Task<Void, Never>?
    @State private var confidenceText = ""
    @State private var selectedInterval: PredictionIntervalKind?
    private var interval: PredictionIntervalKind { selectedInterval ?? fit.intervalKind }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(fit.predictors) { predictor in
                let columns = sheet.columns.filter { predictor.acceptsPredictionColumn($0) }
                let defaultID = columns.first(where: { $0.id == predictor.id })?.id ?? ""
                Picker(predictor.name, selection: Binding(get: {
                    let id = mappings[predictor.id] ?? defaultID
                    return columns.contains { $0.id == id } ? id : ""
                }, set: {
                    mappings[predictor.id] = $0
                    report = nil
                    issue = nil
                })) {
                    Text("Выберите столбец").tag("")
                    ForEach(columns) { column in Text("\(column.id)  \(column.name)").tag(column.id) }
                }
                .accessibilityLabel("Столбец прогноза · \(predictor.name)")
                .disabled(calculation != nil)
            }
            PredictionIntervalControls(defaultConfidence: fit.confidence, confidence: $confidenceText, kind: Binding(get: { interval }, set: { selectedInterval = $0 }),
                                       accessibilityContext: " по столбцам")
                .disabled(calculation != nil)
            if let calculation {
                Button("Отменить прогноз по столбцам", action: calculation.cancel)
            } else {
                Button("Рассчитать по столбцам", action: calculate).buttonStyle(.borderedProminent)
            }
            if let issue { Text(issue).font(.callout).foregroundStyle(.red) }
            if let report {
                GeneralizedBatchResultView(report: report, store: store)
                Button("Добавить прогноз в результаты") { addResult(report.report(in: sheet, model: model)) }
            }
        }
        .padding(.vertical, 8)
        .onChange(of: sheet.dataRevision) { _, _ in
            calculation?.cancel()
            report = nil
            issue = nil
        }
        .onChange(of: confidenceText) { _, _ in clearForecast() }
        .onChange(of: interval) { _, _ in clearForecast() }
        .onDisappear { calculation?.cancel() }
    }

    private func clearForecast() {
        report = nil
        issue = nil
    }

    private func calculate() {
        let inputs = fit.predictors.map { predictor -> String in
            if let mapped = mappings[predictor.id] { return mapped }
            return sheet.columns.first(where: {
                $0.id == predictor.id && predictor.acceptsPredictionColumn($0)
            })?.id ?? ""
        }
        clearForecast()
        let confidence: Double
        do { confidence = try predictionConfidence(confidenceText, default: fit.confidence) }
        catch {
            issue = error.localizedDescription
            return
        }
        let fittedModel = fit
        let inputSheet = sheet
        let intervalKind = interval
        let worker = Task.detached(priority: .userInitiated) {
            try fittedModel.predict(in: inputSheet, columns: inputs, confidence: confidence, interval: intervalKind,
                                    cancellation: { try Task.checkCancellation() })
        }
        calculation = Task {
            defer { calculation = nil }
            do {
                let result = try await withTaskCancellationHandler { try await worker.value } onCancel: { worker.cancel() }
                try Task.checkCancellation()
                report = result
            } catch is CancellationError {
            } catch { issue = error.localizedDescription }
        }
    }
}

struct GeneralizedBatchResultView: View {
    let report: GeneralizedPredictionBatch
    let store: ((GeneralizedPredictionBatch, Set<GeneralizedPredictionBatch.Statistic>) -> Void)?
    @State private var statistics = Set(GeneralizedPredictionBatch.Statistic.allCases)
    @State private var page = 0
    private let pageSize = 12

    var body: some View {
        let start = page * pageSize
        let end = min(start + pageSize, report.rows.count)
        VStack(alignment: .leading, spacing: 9) {
            Text("\(report.fitLabel) · Рассчитано строк: \(report.fittedCount) из \(report.rows.count)")
                .font(.callout).foregroundStyle(.secondary)
            let predictionHeader = report.hasPredictionIntervals ? ["ПИ наблюдения"] : []
            AnalysisResultsTable(header: ["Строка", "Оценка", "SE", report.intervalKind.heading] + predictionHeader + ["Состояние"],
                rows: report.rows.indices.dropFirst(start).prefix(pageSize).map { row in
                    switch report.rows[row] {
                    case .fitted(let value):
                        let prediction = report.hasPredictionIntervals
                            ? [forecastBounds(lower: value.predictionLower, upper: value.predictionUpper)] : []
                        return [String(row + 1), forecastNumber(value.fit), forecastNumber(value.standardError),
                                forecastBounds(lower: value.lower, upper: value.upper)] + prediction + [""]
                    case .skipped(let reason):
                        return [String(row + 1), "—", "—", "—"] + (report.hasPredictionIntervals ? ["—"] : []) + [reason.rawValue]
                    }
                })
            if let settings = report.constantInputs, settings.count == report.rows.count, settings.count > 1 {
                DisclosureGroup("Введённые условия") {
                    let weights = report.constantWeights.flatMap { $0.count == settings.count ? $0 : nil }
                    AnalysisResultsTable(header: ["Строка"] + report.inputs + (weights == nil ? [] : ["Вес"]),
                        rows: (start..<end).map { row in
                            let weight = weights.map { [forecastNumber($0[row])] } ?? []
                            return [String(row + 1)] + settings[row].map(\.text) + weight
                        })
                }
            }
            if report.rows.count > pageSize {
                HStack {
                    Button { page -= 1 } label: { Image(systemName: "chevron.left") }
                        .disabled(page == 0).accessibilityLabel("Предыдущие прогнозы")
                    Text("\(start + 1)–\(end) из \(report.rows.count)").monospacedDigit()
                    Button { page += 1 } label: { Image(systemName: "chevron.right") }
                        .disabled(end >= report.rows.count).accessibilityLabel("Следующие прогнозы")
                }
            }
            if let store {
                HStack {
                    ForEach(report.displayStatistics, id: \.self) { statistic in
                        let label = statistic == .confidence && report.intervalKind != .twoSided
                            ? report.intervalKind.heading : statistic.rawValue
                        Toggle(label, isOn: Binding(get: { statistics.contains(statistic) }, set: {
                            if $0 { statistics.insert(statistic) } else { statistics.remove(statistic) }
                        }))
                    }
                }
                let selected = statistics.intersection(report.displayStatistics)
                Button("Записать прогноз на лист") { store(report, selected) }
                    .disabled(selected.isEmpty)
            }
        }
    }
}
