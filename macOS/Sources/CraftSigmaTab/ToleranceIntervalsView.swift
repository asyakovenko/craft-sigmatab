import AppKit
import Charts
import SigmaCore
import SwiftUI
import UniformTypeIdentifiers

struct ToleranceForm: Sendable {
    enum Input: String, CaseIterable, Identifiable, Sendable {
        case one = "Один столбец", many = "Несколько столбцов", summary = "Сводные данные"
        var id: Self { self }
    }

    var input = Input.one
    var columns: Set<String> = []
    var sampleSize = "", mean = "", sigma = ""
    var coverage = "", confidence = ""
    var side = ToleranceIntervals.Side.both
    var distribution: CapabilityDistribution? = .weibull
    var plot = true

    func options(nonnormal: Bool) throws -> ToleranceIntervals.Options {
        var options = ToleranceIntervals.Options()
        options.side = side
        options.coverage = try (number(coverage, "Покрытие", default: 95) / 100)
        options.confidence = try (number(confidence, "Уровень доверия", default: 95) / 100)
        options.distribution = nonnormal ? distribution : nil
        options.distributionFreeOnly = nonnormal && distribution == nil
        options.plot = plot
        return options
    }

    func summary() throws -> (count: Int, mean: Double, sigma: Double) {
        guard let count = Int(sampleSize.trimmingCharacters(in: .whitespacesAndNewlines)), count >= 2 else {
            throw SigmaError.invalid("Укажите целый размер выборки от двух наблюдений.")
        }
        return (count, try number(mean, "Среднее"), try number(sigma, "Стандартное отклонение"))
    }

    private func number(_ input: String, _ label: String, default fallback: Double? = nil) throws -> Double {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: ",", with: ".")
        if text.isEmpty, let fallback { return fallback }
        guard let value = Double(text), value.isFinite else { throw SigmaError.invalid("Проверьте поле «\(label)».") }
        return value
    }
}

struct ToleranceIntervalsView: View {
    let result: ToleranceIntervals.Result
    let accent: Color
    @State private var exportIssue: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Button("Сохранить PNG", action: save)
                .frame(maxWidth: .infinity, alignment: .trailing)
            if let exportIssue { Text(exportIssue).font(.callout).foregroundStyle(.red) }
            ToleranceIntervalsReport(result: result, accent: accent)
        }
    }

    private func save() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        panel.nameFieldStringValue = "ToleranceIntervals.png"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let report = VStack(alignment: .leading, spacing: 14) {
                Text(ToleranceIntervals.title).font(.title.bold())
                Text(result.label).font(.headline)
                ToleranceIntervalsReport(result: result, accent: .blue)
            }
            .padding(22).frame(width: 740).background(.white).environment(\.colorScheme, .light)
            guard let image = SessionGraphFile.raster(report, format: .png, dpi: 144) else {
                throw SigmaError.invalid("Не удалось сформировать PNG отчёта.")
            }
            try image.write(to: url, options: .atomic)
            exportIssue = nil
        } catch { exportIssue = error.localizedDescription }
    }
}

private struct ToleranceIntervalsReport: View {
    let result: ToleranceIntervals.Result
    let accent: Color
    private var options: ToleranceIntervals.Options { result.options }
    private var series: [(name: String, limits: ToleranceIntervals.Limits)] {
        var rows: [(String, ToleranceIntervals.Limits)] = []
        if let limits = result.parametric { rows.append((options.modelName, limits)) }
        if let limits = result.nonparametric { rows.append(("Непараметрический", limits)) }
        return rows
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if options.sections.contains(.method) {
                AnalysisResultsTable(header: ["Покрытие", "Доверие", "Тип интервала"],
                                     rows: [[percent(options.coverage), percent(options.confidence), options.side.title]])
            }
            if options.sections.contains(.statistics) {
                AnalysisResultsTable(header: ["N", "Пропусков", "Среднее", "Станд. отклонение"],
                                     rows: [[result.count.formatted(), result.missing.formatted(),
                                             number(result.mean), number(result.sigma)]])
            }
            if options.sections.contains(.estimates), let model = result.distribution {
                AnalysisResultsTable(header: model.distribution.parameters.map(\.rawValue),
                                     rows: [model.distribution.parameters.map { number(model[$0]) }])
            }
            if options.sections.contains(.interval) { intervalTable }
            if options.plot, !result.histogram.isEmpty { charts }
        }
    }

    private var intervalTable: some View {
        let headers = ["Метод"] + (options.side == .upper ? [] : ["Нижняя граница"])
            + (options.side == .lower ? [] : ["Верхняя граница"]) + ["Достигнутое доверие"]
        return VStack(alignment: .leading, spacing: 8) {
            Text("Границы толерантного интервала").font(.headline)
            AnalysisResultsTable(header: headers, rows: series.map { row in
                [row.name] + (options.side == .upper ? [] : [number(row.limits.lower)])
                    + (options.side == .lower ? [] : [number(row.limits.upper)])
                    + [row.limits.achievedConfidence.map(percent) ?? "—"]
            })
            if let achieved = result.nonparametric?.achievedConfidence, achieved + 1e-12 < options.confidence {
                Label("Размер выборки даёт \(percent(achieved)) доверия для непараметрического интервала.",
                      systemImage: "info.circle").font(.callout).foregroundStyle(.secondary)
            }
        }
    }

    private var charts: some View {
        let bounds = series.flatMap { [$0.limits.lower, $0.limits.upper].compactMap { $0 } }
            + result.histogram.flatMap { [$0.lower, $0.upper] }
        let low = bounds.min() ?? 0, high = bounds.max() ?? 1
        return VStack(alignment: .leading, spacing: 8) {
            Text("Распределение и интервалы").font(.headline)
            Chart(result.histogram) { bin in
                RectangleMark(xStart: .value("От", bin.lower), xEnd: .value("До", bin.upper),
                              yStart: .value("Начало", 0), yEnd: .value("Частота", bin.count))
                    .foregroundStyle(accent.opacity(0.76))
            }
            .chartXScale(domain: low...high)
            .chartYAxisLabel("Частота")
            .frame(height: 145)
            .accessibilityLabel("Гистограмма · \(result.label)")
            Chart {
                ForEach(series.indices, id: \.self) { index in
                    let row = series[index]
                    RuleMark(xStart: .value("От", row.limits.lower ?? low), xEnd: .value("До", row.limits.upper ?? high),
                             y: .value("Метод", row.name))
                        .foregroundStyle(index == 0 ? accent : .secondary)
                        .lineStyle(StrokeStyle(lineWidth: 2))
                    PointMark(x: .value("Среднее", result.mean), y: .value("Метод", row.name))
                        .foregroundStyle(index == 0 ? accent : .secondary)
                    if let lower = row.limits.lower {
                        PointMark(x: .value("Нижняя граница", lower), y: .value("Метод", row.name))
                            .symbol(.square).foregroundStyle(.secondary)
                    } else {
                        PointMark(x: .value("Продолжение влево", low), y: .value("Метод", row.name))
                            .symbol { Image(systemName: "arrow.left").font(.caption2) }
                    }
                    if let upper = row.limits.upper {
                        PointMark(x: .value("Верхняя граница", upper), y: .value("Метод", row.name))
                            .symbol(.square).foregroundStyle(.secondary)
                    } else {
                        PointMark(x: .value("Продолжение вправо", high), y: .value("Метод", row.name))
                            .symbol { Image(systemName: "arrow.right").font(.caption2) }
                    }
                }
            }
            .chartXScale(domain: low...high)
            .chartXAxisLabel(result.label)
            .frame(height: 94)
            .accessibilityLabel("Толерантные интервалы · \(result.label)")
            if let plot = result.normalPlot {
                NormalProbabilityPlotView(plot: plot, count: result.count, title: "Нормальный вероятностный график",
                                          accent: accent, showsTest: true, confidence: nil)
            }
            if let plot = result.nonnormalPlot, let model = result.distribution {
                NonnormalProbabilityPlotView(plot: plot, model: model, accent: accent)
            }
        }
    }

    private func number(_ value: Double?) -> String {
        value?.formatted(.number.precision(.significantDigits(1...8))) ?? "—"
    }

    private func percent(_ value: Double) -> String {
        value.formatted(.percent.precision(.fractionLength(0...2)))
    }
}
