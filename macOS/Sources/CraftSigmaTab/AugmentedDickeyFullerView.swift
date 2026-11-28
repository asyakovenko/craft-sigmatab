import SigmaCore
import SwiftUI

struct AugmentedDickeyFullerFields: View {
    struct Form {
        var maximumLag = ""
        var criterion = AugmentedDickeyFuller.Criterion.aic
        var terms = AugmentedDickeyFuller.Terms.constant
        var significance = "5"
        var original = true
        var differenced = true

        func options() throws -> AugmentedDickeyFuller.Options {
            let lag = maximumLag.trimmingCharacters(in: .whitespacesAndNewlines)
            guard lag.isEmpty || Int(lag) != nil else { throw SigmaError.invalid("Введите целое число лагов.") }
            let level = significance.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: ",", with: ".")
            guard let alpha = Double(level), alpha > 0.0001, alpha < 99.9999 else {
                throw SigmaError.invalid("Уровень значимости должен быть строго между 0,0001 и 99,9999%.")
            }
            let plots = [original ? AugmentedDickeyFuller.PlotSeries.original : nil, differenced ? .differenced : nil]
            return .init(maximumLag: Int(lag), criterion: criterion, terms: terms, significance: alpha / 100,
                         plots: Set(plots.compactMap { $0 }))
        }
    }

    @Binding var form: Form

    var body: some View {
        TextField("Максимальный лаг", text: $form.maximumLag, prompt: Text("Автоматически"))
        Picker("Выбор лага", selection: $form.criterion) {
            ForEach(AugmentedDickeyFuller.Criterion.allCases) { Text($0.title).tag($0) }
        }
        Picker("Члены модели", selection: $form.terms) {
            ForEach(AugmentedDickeyFuller.Terms.allCases) { Text($0.title).tag($0) }
        }
        TextField("Значимость, %", text: $form.significance)
        DisclosureGroup("Графики ряда, ACF и PACF") {
            Toggle("Исходный ряд", isOn: $form.original)
            Toggle("Первые разности", isOn: $form.differenced)
        }
    }
}

struct AugmentedDickeyFullerView: View {
    typealias Diagnostic = AugmentedDickeyFuller.Diagnostic
    let result: AugmentedDickeyFuller.Result
    @State private var selectedSeries = AugmentedDickeyFuller.PlotSeries.original

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            if result.options.showMethod { method }
            if result.options.showTest { test }
            if !result.plots.isEmpty {
                if result.plots.count > 1 {
                    Picker("Диагностика", selection: $selectedSeries) {
                        ForEach(result.plots) { Text($0.series.title).tag($0.series) }
                    }.pickerStyle(.segmented).fixedSize()
                }
                if let plot = result.plots.first(where: { $0.series == selectedSeries }) ?? result.plots.first {
                    diagnostics(plot).id(plot.id)
                }
            }
        }
    }

    private var method: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Метод").font(.headline)
            AnalysisResultsTable(header: ["Параметр", "Значение"], rows: [
                ["Максимальный лаг", String(result.maximumLag)],
                ["Критерий выбора", result.options.criterion.title],
                ["Дополнительные члены", result.options.terms.title],
                ["Выбранный лаг", String(result.selectedLag)],
                ["Наблюдений в ряду", String(result.sampleCount)],
                ["Строк в регрессии", String(result.regressionRows)],
            ])
        }
    }

    private var test: some View {
        let trend = result.options.terms == .linear || result.options.terms == .quadratic
        return VStack(alignment: .leading, spacing: 6) {
            Text("Проверка единичного корня").font(.headline)
            Text("H₀ В ряду есть единичный корень.")
            Text(trend ? "H₁ Ряд стационарен относительно тренда." : "H₁ Среднее ряда стационарно.")
            let alpha = result.options.significance.formatted(.percent.precision(.fractionLength(0...6)))
            let statistic = result.statistic.formatted(.number.precision(.fractionLength(5)))
            let probability = result.pValue < 0.001
                ? "< " + 0.001.formatted(.number) : result.pValue.formatted(.number.precision(.fractionLength(3)))
            let critical = result.criticalValue?.formatted(.number.precision(.fractionLength(5)))
            AnalysisResultsTable(header: ["Статистика", "p-значение", "Значимость"] + (critical == nil ? [] : ["Критическое значение"]),
                                 rows: [[statistic, probability, alpha] + (critical.map { [$0] } ?? [])])
            Group {
                if result.rejectUnitRoot {
                    Text("H₀ отклоняется. Рассмотрите модель без взятия разностей.")
                } else {
                    Text("Данных для отклонения H₀ недостаточно. Проверьте, приводит ли взятие первых разностей к стационарности.")
                }
            }.font(.callout).textSelection(.enabled)
        }
    }

    private func diagnostics(_ diagnostic: Diagnostic) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(diagnostic.series.title).font(.headline)
            TimeSeriesPlotView(result: diagnostic.seriesPlot)
            if let acf = diagnostic.autocorrelation, let pacf = diagnostic.partialAutocorrelation {
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .top, spacing: 20) {
                        correlation(acf).frame(minWidth: 375)
                        correlation(pacf).frame(minWidth: 375)
                    }
                    VStack(alignment: .leading, spacing: 16) {
                        correlation(acf)
                        correlation(pacf)
                    }
                }
            } else {
                Text("Для ACF и PACF нужна вариация в ряду.").font(.callout).foregroundStyle(.secondary)
            }
        }
    }

    private func correlation(_ correlation: SeriesCorrelations.Result) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(correlation.method.title).font(.headline)
            SeriesCorrelationsView(result: correlation, store: nil)
        }
    }
}
