import AppKit
import SigmaCore
import SwiftUI
import UniformTypeIdentifiers

struct TrendAnalysisView: View {
    let result: TrendAnalysis.Result
    let store: (([Column]) -> Void)?
    let brushing: GraphBrushing?
    @State private var brushingEnabled = false
    @State private var forecastPage = 0
    @State private var valuesPage = 0
    @State private var exportError: String?
    private let pageSize = 35

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if result.options.showPlot || store != nil {
                HStack {
                    Spacer()
                    if let store {
                        Menu("Записать на лист") {
                            ForEach(TrendAnalysis.Output.allCases.filter { $0 != .forecast || !result.forecasts.isEmpty },
                                    id: \.self) { choice in
                                Button(choice.label) { store([result.output(choice)]) }
                            }
                            Button("Все результаты") {
                                let choices = TrendAnalysis.Output.allCases.filter { $0 != .forecast || !result.forecasts.isEmpty }
                                let rows = max(result.actual.count, result.forecasts.count)
                                store(choices.map { result.output($0, rows: rows) })
                            }
                        }
                    }
                    if result.options.showPlot { Button("Сохранить PNG", action: save) }
                }
            }
            Text(equation).font(.headline).textSelection(.enabled)
            let comparison = result.previous != nil
            if comparison, let previous = result.previous, let blended = result.blended {
                let names = (0..<result.options.model.coefficientCount).map { "b\($0)" }
                AnalysisResultsTable(header: ["Оценка"] + names + ["MAPE (%)", "MAD", "MSD"],
                                     rows: [statistics("Текущая", result.current), statistics("Предыдущая", previous),
                                            statistics("Взвешенная", blended)])
            }
            if result.options.model == .sCurve {
                let p = result.current.coefficients
                let numerator = result.current.numerator
                let intercept = p[0] + p[1] > 0 ? numerator / (p[0] + p[1]) : nil
                let asymptote = p[2] > 1 ? 0 : (p[0] > 0 ? numerator / p[0] : nil)
                AnalysisResultsTable(header: ["При t = 0", "Асимптота", "Основание степени"],
                                     rows: [[format(intercept), format(asymptote), format(p[2])]])
            }
            if result.options.showPlot {
                if let brushing {
                    let rows = IndexSet(result.actual.indices.lazy.filter { result.actual[$0] != nil }.map { $0 + 1 })
                    GraphBrushControls(brushing: brushing, sourceRows: rows, active: $brushingEnabled)
                }
                TrendAnalysisPlot(result: result, comparison: false, brushing: brushing,
                                  brushingEnabled: brushingEnabled).frame(height: brushing == nil ? 310 : 270)
                if comparison {
                    Text("Сравнение трендов").font(.headline)
                    TrendAnalysisPlot(result: result, comparison: true).frame(height: 310)
                }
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
            if let diagnostics = result.diagnostics {
                SeriesResidualPlots(diagnostics: diagnostics, fits: result.current.values.map(Optional.some),
                                    residuals: result.residuals)
            }
            if result.options.showValues {
                Text("Наблюдения и остатки").font(.headline)
                SeriesResultPages(count: result.actual.count, page: $valuesPage, pageSize: pageSize)
                let first = valuesPage * pageSize
                AnalysisResultsTable(header: periodHeaders + ["Наблюдение", "Тренд", "Остаток"],
                                     rows: (first..<min(result.actual.count, first + pageSize)).map { row in
                    periodCells(row + 1) + [format(result.actual[row]), format(result.current.values[row]),
                                            format(result.residuals[row])]
                })
            }
        }
    }

    private var equation: String {
        let p = result.current.coefficients
        func term(_ coefficient: Double, times suffix: String) -> String {
            (coefficient < 0 ? " − " : " + ") + format(abs(coefficient)) + suffix
        }
        switch result.options.model {
        case .linear: return "ŷ(t) = " + format(p[0]) + term(p[1], times: "·t")
        case .quadratic: return "ŷ(t) = " + format(p[0]) + term(p[1], times: "·t") + term(p[2], times: "·t²")
        case .growth: return "ŷ(t) = \(format(p[0]))·\(format(p[1]))ᵗ"
        case .sCurve: return "ŷ(t) = " + format(result.current.numerator) + " / ("
            + format(p[0]) + term(p[1], times: "·" + format(p[2]) + "ᵗ") + ")"
        }
    }

    private func statistics(_ title: String, _ curve: TrendAnalysis.Curve) -> [String] {
        [title] + curve.coefficients.map { format($0) }
            + [format(curve.accuracy.mape), format(curve.accuracy.mad), format(curve.accuracy.msd)]
    }

    private var periodHeaders: [String] { ["Период"] + (result.options.timeAxis.scale?.titles ?? []) }

    private func periodCells(_ row: Int) -> [String] {
        let axis = result.options.timeAxis
        return [String(axis.index(for: row))] + (axis.scale?.labels(for: row).map { $0 ?? "—" } ?? [])
    }

    private func format(_ value: Double?) -> String {
        value?.formatted(.number.grouping(.never).precision(.significantDigits(1...9))) ?? "—"
    }

    @MainActor private func save() {
        guard let data = TrendAnalysisPlot(result: result, comparison: false).pngData() else {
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

struct TrendAnalysisPlot: View {
    let result: TrendAnalysis.Result
    let comparison: Bool
    var brushing: GraphBrushing? = nil
    var brushingEnabled = false

    var body: some View {
        SeriesLineChart(traces: traces, settings: result.options.timeAxis,
                        domainReference: comparison ? result.actual : [],
                        label: comparison ? "Сравнение трендов" : "График тренда",
                        observations: comparison ? [] : result.actual, brushing: brushing, brushingEnabled: brushingEnabled)
            .accessibilityValue("\(result.variable), \(result.actual.count) периодов, \(result.forecasts.count) прогнозов")
    }

    private var traces: [SeriesLineChart.Trace] {
        let current = SeriesLineChart.Trace(title: comparison ? "Текущий тренд" : "Тренд",
                                            values: result.current.values.map(Optional.some), color: .purple)
        if comparison {
            var traces = [current]
            if let previous = result.previous {
                traces.append(.init(title: "Предыдущий тренд", values: previous.values.map(Optional.some),
                                    color: .teal, stroke: .init(lineWidth: 2, dash: [5, 3])))
            }
            if let blended = result.blended {
                traces.append(.init(title: "Взвешенный тренд", values: blended.values.map(Optional.some),
                                    color: .orange, stroke: .init(lineWidth: 2, dash: [2, 3])))
            }
            return traces
        }

        var traces: [SeriesLineChart.Trace] = [
            .init(title: "Наблюдения", values: result.actual, color: .blue, stroke: .init(lineWidth: 1.4)),
            current
        ]
        if let first = result.forecasts.first {
            traces.append(.init(title: "Прогноз", values: result.forecasts.map { $0.value }, color: .orange,
                                first: first.period, stroke: .init(lineWidth: 2, dash: [5, 3])))
        }
        return traces
    }

    @MainActor func pngData() -> Data? {
        let content = VStack(alignment: .leading, spacing: 8) {
            Text(comparison ? "Сравнение трендов" : result.options.title).font(.title2.weight(.semibold))
            Text(result.variable).foregroundStyle(.secondary)
            self
        }
        .padding(18).frame(width: 1000, height: 470)
        .background(.white).environment(\.colorScheme, .light)
        let renderer = ImageRenderer(content: content)
        renderer.scale = 2
        return renderer.cgImage.flatMap { NSBitmapImageRep(cgImage: $0).representation(using: .png, properties: [:]) }
    }
}

struct SeriesLineChart: View {
    struct Trace {
        let title: String
        let values: [Double?]
        let color: Color
        var first = 1
        var stroke = StrokeStyle(lineWidth: 2)
    }

    let traces: [Trace]
    let settings: TimeSeriesAxis.Settings
    var domainReference: [Double?] = []
    var showLegend = true
    let label: String
    var observations: [Double?] = []
    var brushing: GraphBrushing? = nil
    var brushingEnabled = false

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            Canvas { context, size in draw(context, size: size) }
                .overlay {
                    if brushingEnabled, let brushing {
                        GeometryReader { proxy in
                            if let plot = coordinates(in: proxy.size) {
                                GraphBrushOverlay(frame: plot.frame, points: {
                                    plot.observationPoints(observations)
                                }, update: brushing.update)
                            }
                        }
                    }
                }
            if showLegend {
                HStack(spacing: 16) {
                    ForEach(traces.indices, id: \.self) { index in
                        HStack(spacing: 5) {
                            Capsule().fill(traces[index].color).frame(width: 15, height: 3)
                            Text(traces[index].title)
                        }
                    }
                }.font(.caption)
            }
        }
        .padding(13)
        .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 10))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
    }

    private func coordinates(in size: CGSize) -> SeriesPlotCoordinates? {
        let lastPeriod = traces.map { $0.values.count + $0.first - 1 }.max() ?? 1
        let timeAxis = TimeAxisDrawing(settings: settings, length: lastPeriod)
        let frame = CGRect(x: 65, y: 9, width: max(1, size.width - 85),
                           height: max(1, size.height - timeAxis.margin - 9))
        let values = traces.lazy.flatMap(\.values).compactMap { $0 }
        let reference = domainReference.lazy.compactMap { $0 }
        let low = min(values.min() ?? .infinity, reference.min() ?? .infinity)
        let high = max(values.max() ?? -.infinity, reference.max() ?? -.infinity)
        guard low.isFinite, high.isFinite else { return nil }
        let magnitude = max(abs(low), abs(high), Double.leastNormalMagnitude)
        return SeriesPlotCoordinates(frame: frame, timeAxis: timeAxis, lastPeriod: lastPeriod,
                               magnitude: magnitude, bottom: low / magnitude, top: high / magnitude)
    }

    private func draw(_ context: GraphicsContext, size: CGSize) {
        guard let plot = coordinates(in: size) else { return }
        let frame = plot.frame, bottom = plot.bottom, top = plot.top
        for index in 0...(top == bottom ? 0 : 4) {
            let amount = (bottom + (top - bottom) * Double(index) / 4) * plot.magnitude
            let vertical = plot.y(amount)
            var line = Path()
            line.move(to: CGPoint(x: frame.minX, y: vertical))
            line.addLine(to: CGPoint(x: frame.maxX, y: vertical))
            context.stroke(line, with: .color(.secondary.opacity(0.23)), lineWidth: 1)
            let label = amount.formatted(.number.grouping(.never).precision(.significantDigits(1...5)))
            context.draw(Text(label).font(.caption2).foregroundStyle(.secondary),
                         at: CGPoint(x: frame.minX - 7, y: vertical), anchor: .trailing)
        }
        plot.timeAxis.draw(context, frame: frame, availableWidth: size.width, x: plot.x)

        for trace in traces {
            var line = Path(), markers = Path()
            var connected = false
            for (row, value) in trace.values.enumerated() {
                guard let value else { connected = false; continue }
                let point = plot.point(period: row + trace.first, value: value)
                if connected { line.addLine(to: point) } else { line.move(to: point) }
                if !connected && (row + 1 == trace.values.count || trace.values[row + 1] == nil) {
                    markers.addEllipse(in: CGRect(x: point.x - 2.5, y: point.y - 2.5, width: 5, height: 5))
                }
                connected = true
            }
            context.stroke(line, with: .color(trace.color), style: trace.stroke)
            context.fill(markers, with: .color(trace.color))
        }
        if let brushing, brushingEnabled || !brushing.rows.isEmpty {
            plot.drawObservations(observations, in: context, selectedRows: brushing.rows, showAll: brushingEnabled)
        }
    }
}

struct SeriesPlotCoordinates {
    let frame: CGRect
    let timeAxis: TimeAxisDrawing
    let lastPeriod: Int
    let magnitude: Double
    let bottom: Double
    let top: Double

    func x(_ period: Int) -> CGFloat {
        frame.minX + frame.width * CGFloat(period - 1) / CGFloat(max(1, lastPeriod - 1))
    }

    func y(_ value: Double) -> CGFloat {
        guard top > bottom else { return frame.midY }
        return frame.maxY - frame.height * (value / magnitude - bottom) / (top - bottom)
    }

    func point(period: Int, value: Double) -> CGPoint {
        CGPoint(x: x(period), y: y(value))
    }

    func observationPoints(_ observations: [Double?]) -> [(row: Int, position: CGPoint)] {
        observations.enumerated().compactMap { index, value in
            value.map { (row: index + 1, position: point(period: index + 1, value: $0)) }
        }
    }

    func drawObservations(_ observations: [Double?], in context: GraphicsContext, selectedRows: IndexSet, showAll: Bool) {
        var selectable = Path(), selected = Path()
        for (index, value) in observations.enumerated() {
            guard let value else { continue }
            let row = index + 1
            let location = point(period: row, value: value)
            if selectedRows.contains(row) {
                selected.addEllipse(in: CGRect(x: location.x - 4, y: location.y - 4, width: 8, height: 8))
            } else if showAll {
                selectable.addEllipse(in: CGRect(x: location.x - 2, y: location.y - 2, width: 4, height: 4))
            }
        }
        context.fill(selectable, with: .color(.blue))
        context.fill(selected, with: .color(.orange))
    }
}
