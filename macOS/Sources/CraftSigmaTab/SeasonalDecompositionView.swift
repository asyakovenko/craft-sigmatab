import AppKit
import Charts
import SigmaCore
import SwiftUI
import UniformTypeIdentifiers

struct SeasonalDecompositionView: View {
    let result: SeasonalDecomposition.Result
    let store: (([Column]) -> Void)?
    let brushing: GraphBrushing?
    @State private var brushingEnabled = false
    @State private var forecastPage = 0
    @State private var phasePage = 0
    @State private var valuesPage = 0
    @State private var exportError: String?
    private let pageSize = 35
    private let phasesPerPage = 16

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            toolbar
            if result.options.withTrend {
                Text("Тренд  ŷ(t) = \(format(result.intercept)) \(result.slope < 0 ? "−" : "+") \(format(abs(result.slope)))·t")
                    .font(.headline).textSelection(.enabled)
            } else {
                Text("Средний уровень  \(format(result.intercept))").font(.headline).textSelection(.enabled)
            }
            if let brushing {
                let rows = IndexSet(result.actual.indices.lazy.filter { result.actual[$0] != nil }.map { $0 + 1 })
                GraphBrushControls(brushing: brushing, sourceRows: rows, active: $brushingEnabled)
            }
            if result.options.showPlot {
                SeasonalDecompositionPlot(result: result, brushing: brushing, brushingEnabled: brushingEnabled)
                    .frame(height: brushing == nil ? 300 : 270)
            }
            if let exportError { Text(exportError).foregroundStyle(.red).font(.callout) }
            if !result.forecasts.isEmpty {
                Text("Прогноз").font(.headline)
                SeriesResultPages(count: result.forecasts.count, page: $forecastPage, pageSize: pageSize)
                AnalysisResultsTable(header: periodHeaders + ["Прогноз"],
                                     rows: result.forecasts.dropFirst(forecastPage * pageSize).prefix(pageSize).map {
                    periodCells($0.period) + [format($0.value)]
                })
            }
            SeasonalComponentPlots(result: result, brushing: brushing, brushingEnabled: brushingEnabled)
            Text("Сезонные индексы и разброс").font(.headline)
            SeriesResultPages(count: result.seasons.count, page: $phasePage, pageSize: phasesPerPage)
            let seasons = Array(result.seasons.dropFirst(phasePage * phasesPerPage).prefix(phasesPerPage))
            SeasonalPhasePlots(seasons: seasons, neutral: result.options.model == .additive ? 0 : 1)
            AnalysisResultsTable(header: ["Фаза", "Индекс", "Доля разброса, %"], rows: seasons.map {
                [String($0.id), format($0.index), format($0.variation)]
            })
            if let diagnostics = result.diagnostics {
                Text("Диагностика остатков").font(.headline)
                SeriesResidualPlots(diagnostics: diagnostics, fits: result.fits.map(Optional.some),
                                    residuals: result.residuals)
            }
            if result.options.showValues {
                detail
            }
        }
    }

    @ViewBuilder private var toolbar: some View {
        if result.options.showPlot || store != nil {
            HStack {
                Spacer()
                if let store {
                    Menu("Записать на лист") {
                        ForEach(SeasonalDecomposition.Output.allCases.filter { $0 != .forecast || !result.forecasts.isEmpty },
                                id: \.self) { output in
                            Button(output.label) { store([result.output(output)]) }
                        }
                    }
                }
                if result.options.showPlot { Button("Сохранить PNG", action: save) }
            }
        }
    }

    private var detail: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Наблюдения и компоненты").font(.headline)
            SeriesResultPages(count: result.actual.count, page: $valuesPage, pageSize: pageSize)
            let first = valuesPage * pageSize
            AnalysisResultsTable(header: periodHeaders + ["Наблюдение", "Тренд", "Сезон", "Расчёт", "Остаток"],
                                 rows: (first..<min(first + pageSize, result.actual.count)).map { row in
                let phase = result.options.phase(for: row + 1)
                return periodCells(row + 1) + [
                    format(result.actual[row]), format(result.trend[row]), format(result.seasons[phase - 1].index),
                    format(result.fits[row]), format(result.residuals[row])
                ]
            })
        }
    }

    private var periodHeaders: [String] { ["Период"] + (result.options.timeAxis.scale?.titles ?? []) }

    private func periodCells(_ period: Int) -> [String] {
        let axis = result.options.timeAxis
        return [String(axis.index(for: period))] + (axis.scale?.labels(for: period).map { $0 ?? "—" } ?? [])
    }

    private func format(_ value: Double?) -> String {
        value?.formatted(.number.grouping(.never).precision(.significantDigits(1...9))) ?? "—"
    }

    @MainActor private func save() {
        guard let data = SeasonalDecompositionPlot(result: result).pngData() else {
            exportError = "Не удалось сформировать график."
            return
        }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        panel.nameFieldStringValue = result.options.title + ".png"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try data.write(to: url, options: .atomic)
            exportError = nil
        } catch {
            exportError = error.localizedDescription
        }
    }
}

struct SeasonalDecompositionPlot: View {
    let result: SeasonalDecomposition.Result
    var brushing: GraphBrushing? = nil
    var brushingEnabled = false

    var body: some View {
        SeriesLineChart(traces: traces, settings: result.options.timeAxis, label: result.options.title,
                        observations: result.actual, brushing: brushing, brushingEnabled: brushingEnabled)
    }

    private var traces: [SeriesLineChart.Trace] {
        var values: [SeriesLineChart.Trace] = [
            .init(title: "Наблюдения", values: result.actual, color: .blue, stroke: .init(lineWidth: 1.4)),
            .init(title: "Расчётные значения", values: result.fits.map(Optional.some), color: .purple)
        ]
        if result.options.withTrend {
            values.append(.init(title: "Тренд", values: result.trend.map(Optional.some), color: .teal,
                                stroke: .init(lineWidth: 1.8, dash: [3, 3])))
        }
        if let first = result.forecasts.first {
            values.append(.init(title: "Прогноз", values: result.forecasts.map(\.value), color: .orange,
                                first: first.period, stroke: .init(lineWidth: 2, dash: [5, 3])))
        }
        return values
    }

    @MainActor func pngData() -> Data? {
        let content = VStack(alignment: .leading, spacing: 8) {
            Text(result.options.title).font(.title2.weight(.semibold))
            Text(result.variable).foregroundStyle(.secondary)
            self
        }
        .padding(18).frame(width: 1_000, height: 470)
        .background(.white).environment(\.colorScheme, .light)
        let renderer = ImageRenderer(content: content)
        renderer.scale = 2
        return renderer.cgImage.flatMap { NSBitmapImageRep(cgImage: $0).representation(using: .png, properties: [:]) }
    }
}

struct SeasonalComponentPlots: View {
    let result: SeasonalDecomposition.Result
    var brushing: GraphBrushing? = nil
    var brushingEnabled = false

    var body: some View {
        Text("Компоненты ряда").font(.headline)
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible())], spacing: 12) {
            component("Исходный ряд", values: result.actual, color: .blue)
            component("Ряд без тренда", values: result.detrended, color: .teal)
            component("Ряд без сезонности", values: result.adjusted, color: .purple)
            component("Остатки", values: result.residuals, color: .orange)
        }
    }

    private func component(_ title: String, values: [Double?], color: Color) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.callout.weight(.semibold))
            SeriesLineChart(traces: [.init(title: title, values: values, color: color)],
                            settings: result.options.timeAxis, showLegend: false, label: title,
                            observations: values, brushing: brushing, brushingEnabled: brushingEnabled)
                .frame(height: 145)
        }
    }
}

struct SeasonalPhasePlots: View {
    let seasons: [SeasonalDecomposition.Season]
    let neutral: Double

    var body: some View {
        let categories = seasons.map { String($0.id) }
        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 12) {
            panel("Сезонные индексы") {
                Chart(seasons) { item in
                    BarMark(x: .value("Фаза", String(item.id)), yStart: .value("База", neutral),
                            yEnd: .value("Индекс", item.index)).foregroundStyle(.blue)
                }.chartXScale(domain: categories)
            }
            panel("Разброс по фазам, %") {
                Chart(seasons) { item in
                    BarMark(x: .value("Фаза", String(item.id)), y: .value("Разброс, %", item.variation))
                        .foregroundStyle(.teal)
                }.chartXScale(domain: categories)
            }
            panel("Ряд без тренда по фазам") { boxes(\.detrended, categories: categories) }
            panel("Остатки по фазам") { boxes(\.residuals, categories: categories) }
        }
    }

    private func boxes(_ key: KeyPath<SeasonalDecomposition.Season, SeasonalDecomposition.Box?>,
                       categories: [String]) -> some View {
        Chart(seasons) { phase in
            if let box = phase[keyPath: key] {
                let x = String(phase.id)
                RuleMark(x: .value("Фаза", x), yStart: .value("Минимум", box.low), yEnd: .value("Максимум", box.high))
                    .foregroundStyle(.secondary)
                RectangleMark(x: .value("Фаза", x), yStart: .value("Квартиль 1", box.lowerQuartile),
                              yEnd: .value("Квартиль 3", box.upperQuartile), width: .fixed(12))
                    .foregroundStyle(.purple.opacity(0.65))
                PointMark(x: .value("Фаза", x), y: .value("Медиана", box.median))
                    .symbol { Rectangle().fill(.primary).frame(width: 12, height: 1.5) }
                let step = max(1, (box.outliers.count + 124) / 125)
                ForEach(Array(stride(from: 0, to: box.outliers.count, by: step)), id: \.self) { index in
                    PointMark(x: .value("Фаза", x), y: .value("Выброс", box.outliers[index]))
                        .symbolSize(12).foregroundStyle(.purple)
                }
            }
        }
        .chartXScale(domain: categories)
        .chartYScale(domain: .automatic(includesZero: false))
    }

    private func panel<Plot: View>(_ title: String, @ViewBuilder plot: () -> Plot) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title).font(.callout.weight(.semibold))
            plot().frame(height: 130).accessibilityLabel(title)
        }
        .padding(12)
        .background(.quaternary.opacity(0.31), in: RoundedRectangle(cornerRadius: 10))
    }
}
