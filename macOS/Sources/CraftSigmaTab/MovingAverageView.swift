import AppKit
import Charts
import SigmaCore
import SwiftUI
import UniformTypeIdentifiers

protocol SmoothingResultDisplay {
    var variable: String { get }
    var title: String { get }
    var actual: [Double?] { get }
    var smoothed: [Double?] { get }
    var fits: [Double?] { get }
    var residuals: [Double?] { get }
    var diagnosticResiduals: [Double?] { get }
    var forecasts: [MovingAverage.Forecast] { get }
    var intervalConfidence: Double { get }
    var diagnostics: MovingAverage.Diagnostics? { get }
    var timeAxis: TimeSeriesAxis.Settings { get }
    var showPlot: Bool { get }
    var showValues: Bool { get }
    var plotSmoothed: Bool { get }
    var smoothedTitle: String { get }
    var smoothedColumnTitle: String { get }
    var chartLabel: String { get }
    var exportName: String { get }
    func output(_ choice: MovingAverage.Output, rows: Int?) -> Column
}

extension SmoothingResultDisplay {
    var diagnosticResiduals: [Double?] { residuals }
    var intervalConfidence: Double { 0.95 }
    var intervalPercent: String { intervalConfidence.formatted(.percent.precision(.fractionLength(0...2))) }
}

extension MovingAverage.Result: SmoothingResultDisplay {
    var title: String { options.title }
    var timeAxis: TimeSeriesAxis.Settings { options.timeAxis }
    var showPlot: Bool { options.showPlot }
    var showValues: Bool { options.showValues }
    var plotSmoothed: Bool { options.plotSmoothed }
    var smoothedTitle: String { "Скользящее среднее" }
    var smoothedColumnTitle: String { "Среднее" }
    var chartLabel: String { "График скользящего среднего" }
    var exportName: String { "Moving Average.png" }
}

extension SingleExponential.Result: SmoothingResultDisplay {
    var title: String { options.title }
    var timeAxis: TimeSeriesAxis.Settings { options.timeAxis }
    var showPlot: Bool { options.showPlot }
    var showValues: Bool { options.showValues }
    var plotSmoothed: Bool { options.plotSmoothed }
    var smoothedTitle: String { "Сглаженные значения" }
    var smoothedColumnTitle: String { "Сглаживание" }
    var chartLabel: String { title }
    var exportName: String { "Single Exponential Smoothing.png" }
}

extension DoubleExponential.Result: SmoothingResultDisplay {
    var title: String { options.title }
    var timeAxis: TimeSeriesAxis.Settings { options.timeAxis }
    var showPlot: Bool { options.showPlot }
    var showValues: Bool { options.showValues }
    var plotSmoothed: Bool { options.plotSmoothed }
    var smoothedTitle: String { "Сглаженный уровень" }
    var smoothedColumnTitle: String { "Уровень" }
    var chartLabel: String { title }
    var exportName: String { "Double Exponential Smoothing.png" }
}

extension HoltWinters.Result: SmoothingResultDisplay {
    var title: String { options.title }
    var timeAxis: TimeSeriesAxis.Settings { options.timeAxis }
    var showPlot: Bool { options.showPlot }
    var showValues: Bool { options.showValues }
    var plotSmoothed: Bool { options.plotSmoothed }
    var smoothedTitle: String { "Сглаженные значения" }
    var smoothedColumnTitle: String { "Сглаживание" }
    var chartLabel: String { title }
    var exportName: String { "Holt-Winters.png" }
}

typealias MovingAverageView = SmoothingResultView<MovingAverage.Result>
typealias MovingAveragePlot = SmoothingForecastPlot<MovingAverage.Result>

struct SmoothingResultView<Report: SmoothingResultDisplay>: View {
    let result: Report
    let store: (([Column]) -> Void)?
    var brushing: GraphBrushing? = nil
    var componentOutputs: [(label: String, column: () -> Column)] = []
    var availableOutputs = MovingAverage.Output.allCases
    var showForecastTable = true
    @State private var forecastPage = 0
    @State private var valuesPage = 0
    @State private var exportError: String?
    @State private var brushingEnabled = false
    private let pageSize = 35

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if result.showPlot || store != nil {
                HStack {
                    Spacer()
                    if let store {
                        Menu("Записать на лист") {
                            ForEach(availableOutputs.filter { !$0.needsForecast || !result.forecasts.isEmpty },
                                    id: \.self) { output in
                                Button(output == .smoothed ? result.smoothedTitle : output.label) {
                                    store([result.output(output, rows: nil)])
                                }
                            }
                            ForEach(componentOutputs.indices, id: \.self) { index in
                                Button(componentOutputs[index].label) { store([componentOutputs[index].column()]) }
                            }
                        }.fixedSize()
                    }
                    if result.showPlot {
                        Button("Сохранить PNG", action: save)
                    }
                }
            }
            if result.showPlot {
                if let brushing {
                    let rows = IndexSet(result.actual.indices.lazy.filter { result.actual[$0] != nil }.map { $0 + 1 })
                    GraphBrushControls(brushing: brushing, sourceRows: rows, active: $brushingEnabled)
                }
                SmoothingForecastPlot(result: result, brushing: brushing, brushingEnabled: brushingEnabled)
                    .frame(height: brushing == nil ? 310 : 270)
            }
            if let exportError { Text(exportError).foregroundStyle(.red).font(.callout) }
            if showForecastTable && !result.forecasts.isEmpty {
                Text("Прогноз").font(.headline)
                SeriesResultPages(count: result.forecasts.count, page: $forecastPage, pageSize: pageSize)
                AnalysisResultsTable(header: periodHeaders + ["Прогноз", "Нижняя \(result.intervalPercent)", "Верхняя \(result.intervalPercent)"],
                                     rows: result.forecasts.dropFirst(forecastPage * pageSize).prefix(pageSize).map {
                    periodCells($0.period) + [format($0.value), format($0.lower), format($0.upper)]
                })
            }
            if let diagnostics = result.diagnostics {
                SeriesResidualPlots(diagnostics: diagnostics, fits: result.fits, residuals: result.diagnosticResiduals)
            }
            if result.showValues {
                Text("Наблюдения и расчётные значения").font(.headline)
                SeriesResultPages(count: result.actual.count, page: $valuesPage, pageSize: pageSize)
                let first = valuesPage * pageSize
                AnalysisResultsTable(header: periodHeaders + ["Наблюдение", result.smoothedColumnTitle, "Расчёт", "Остаток"],
                                     rows: (first..<min(result.actual.count, first + pageSize)).map { row in
                    periodCells(row + 1) + [format(result.actual[row]), format(result.smoothed[row]),
                     format(result.fits[row]), format(result.residuals[row])]
                })
            }
        }
    }

    private var periodHeaders: [String] { ["Период"] + (result.timeAxis.scale?.titles ?? []) }

    private func periodCells(_ row: Int) -> [String] {
        [String(result.timeAxis.index(for: row))] + (result.timeAxis.scale?.labels(for: row).map { $0 ?? "—" } ?? [])
    }

    private func format(_ value: Double?) -> String {
        value?.formatted(.number.grouping(.never).precision(.significantDigits(1...9))) ?? "—"
    }

    @MainActor private func save() {
        guard let data = SmoothingForecastPlot(result: result).pngData() else {
            exportError = "Не удалось сформировать график."
            return
        }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        panel.nameFieldStringValue = result.exportName
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try data.write(to: url, options: .atomic)
            exportError = nil
        } catch {
            exportError = error.localizedDescription
        }
    }
}

struct SeriesResultPages: View {
    let count: Int
    @Binding var page: Int
    let pageSize: Int

    @ViewBuilder var body: some View {
        if count > pageSize {
            HStack {
                Button("Назад") { page -= 1 }.disabled(page == 0)
                Text("Строки \(page * pageSize + 1)…\(min(count, (page + 1) * pageSize))").monospacedDigit()
                Button("Далее") { page += 1 }.disabled((page + 1) * pageSize >= count)
            }.font(.callout)
        }
    }

}

struct SeriesResidualPlots: View {
    let diagnostics: MovingAverage.Diagnostics
    let fits: [Double?]
    let residuals: [Double?]
    var fourPack = false
    var orderAxis: Column? = nil
    var connectsOrder = false

    @ScaledMetric(relativeTo: .callout) private var groupedTitleHeight = 30.0
    private let columns = [GridItem(.adaptive(minimum: 245), spacing: 12)]

    var body: some View {
        if !residuals.contains(where: { $0 != nil }) {
            Text("Нет доступных остатков для построения графиков.").foregroundStyle(.secondary)
        } else if fourPack {
            VStack(alignment: .leading, spacing: 12) {
                Text("Графики остатков · Четыре в одном").font(.headline)
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12, alignment: .topLeading), count: 2), spacing: 12) {
                    standardPanels
                }
            }
            .padding(12)
            .background(.quaternary.opacity(0.22), in: RoundedRectangle(cornerRadius: 12))
            .accessibilityElement(children: .contain)
            if !diagnostics.variables.isEmpty {
                LazyVGrid(columns: columns, spacing: 12) { variablePanels }
            }
        } else {
            LazyVGrid(columns: columns, spacing: 12) {
                standardPanels
                variablePanels
            }
        }
    }

    @ViewBuilder private var standardPanels: some View {
        if let histogram = diagnostics.histogram {
            chartCard(MovingAverage.ResidualPlot.histogram.label) {
                Chart(histogram) { bin in
                    RectangleMark(xStart: .value("Нижняя граница", bin.lower), xEnd: .value("Верхняя граница", bin.upper),
                                  yStart: .value("Ноль", 0), yEnd: .value("Частота", bin.count)).foregroundStyle(.purple)
                }
                .chartXAxisLabel("Остаток")
                .chartYAxisLabel("Частота")
            }
        }
        if let normal = diagnostics.normal {
            chartCard(MovingAverage.ResidualPlot.normal.label) {
                Chart(normal) { point in
                    PointMark(x: .value("Нормальный квантиль", point.quantile), y: .value("Остаток", point.residual))
                        .foregroundStyle(.purple).symbolSize(12)
                }
                .chartXAxisLabel("Нормальный квантиль")
            }
        }
        if diagnostics.showFits {
            scatter(MovingAverage.ResidualPlot.fits.label, axis: "Расчётное значение") { fits[$0] }
        }
        if diagnostics.showOrder {
            if let axis = orderAxis {
                scatter(MovingAverage.ResidualPlot.order.label, axis: axis.name,
                        dateAxis: axis.kind == .dateSerial ? axis : nil, connectsPoints: connectsOrder) {
                    axis.values[$0].number
                }
            } else {
                scatter(MovingAverage.ResidualPlot.order.label, axis: "Строка") { Double($0 + 1) }
            }
        }
    }

    private var variablePanels: some View {
        ForEach(diagnostics.variables) { variable in
            scatter("Остатки и \(variable.name)", axis: variable.name) { variable.values[$0] }
        }
    }

    private func scatter(_ title: String, axis: String, dateAxis: Column? = nil, connectsPoints: Bool = false,
                         x: @escaping (Int) -> Double?) -> some View {
        var rows = residuals.indices.filter { residuals[$0] != nil && x($0) != nil }
        if connectsPoints { rows.sort { (x($0) ?? 0) < (x($1) ?? 0) } }
        let step = max(1, (rows.count + 3_999) / 4_000)
        let displayed = stride(from: 0, to: rows.count, by: step).map { rows[$0] }
        let tickStep = max(1, (rows.count + 6) / 8)
        let orderTicks = stride(from: 1, through: rows.count, by: tickStep).map(Double.init)
        return chartCard(title) {
            Chart {
                RuleMark(y: .value("Ноль", 0)).foregroundStyle(.secondary)
                ForEach(displayed, id: \.self) { row in
                    if let horizontal = x(row), let residual = residuals[row] {
                        if connectsPoints {
                            LineMark(x: .value(axis, horizontal), y: .value("Остаток", residual)).foregroundStyle(.purple)
                        }
                        PointMark(x: .value(axis, horizontal), y: .value("Остаток", residual))
                            .foregroundStyle(.purple).symbolSize(12)
                    }
                }
            }
            .chartXScale(domain: .automatic(includesZero: false), range: .plotDimension(padding: connectsPoints ? 8 : 0))
            .chartXAxisLabel(axis)
            .chartXAxis {
                if let dateAxis {
                    AxisMarks(values: .automatic(desiredCount: 3)) { tick in
                        AxisGridLine()
                        AxisTick()
                        AxisValueLabel {
                            if let serial = tick.as(Double.self) { Text(dateAxis.displayText(for: .number(serial))) }
                        }
                    }
                } else if connectsPoints {
                    AxisMarks(values: orderTicks)
                } else {
                    AxisMarks()
                }
            }
        }
    }

    private func chartCard<Plot: View>(_ title: String, @ViewBuilder plot: () -> Plot) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.callout.weight(.semibold))
                .frame(minHeight: fourPack ? groupedTitleHeight : nil, alignment: .topLeading)
            plot().frame(height: 145).accessibilityLabel(title)
        }
        .padding(12)
        .background(.quaternary.opacity(0.32), in: RoundedRectangle(cornerRadius: 10))
    }

}

struct SmoothingForecastPlot<Report: SmoothingResultDisplay>: View {
    let result: Report
    var brushing: GraphBrushing? = nil
    var brushingEnabled = false

    private var fit: [Double?] { result.plotSmoothed ? result.smoothed : result.fits }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Canvas { context, size in
                draw(context, size: size)
            }
            .overlay {
                if brushingEnabled, let brushing {
                    GeometryReader { proxy in
                        let plot = coordinates(in: proxy.size)
                        GraphBrushOverlay(frame: plot.frame, points: {
                            plot.observationPoints(result.actual)
                        }, update: brushing.update)
                    }
                }
            }
            HStack(spacing: 16) {
                key(.blue, "Наблюдения")
                key(.purple, result.plotSmoothed ? result.smoothedTitle : "Расчётные значения")
                if !result.forecasts.isEmpty { key(.orange, "Прогноз и интервал \(result.intervalPercent)") }
            }.font(.caption)
        }
        .padding(13)
        .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 10))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(result.chartLabel)
        .accessibilityValue("\(result.variable), \(result.actual.count) периодов, \(result.forecasts.count) прогнозов")
    }

    private func key(_ color: Color, _ title: String) -> some View {
        HStack(spacing: 5) {
            Capsule().fill(color).frame(width: 15, height: 3)
            Text(title)
        }
    }

    private func coordinates(in size: CGSize) -> SeriesPlotCoordinates {
        let values = result.actual.lazy.compactMap { $0 }
        let fitted = fit.lazy.compactMap { $0 }
        let forecasts = result.forecasts
        let lower = min(values.min() ?? 0, fitted.min() ?? .infinity, forecasts.lazy.map(\.lower).min() ?? .infinity)
        let upper = max(values.max() ?? 0, fitted.max() ?? -.infinity, forecasts.lazy.map(\.upper).max() ?? -.infinity)
        let scale = max(abs(lower), abs(upper), Double.leastNormalMagnitude)
        let lastPeriod = max(result.actual.count, result.forecasts.last?.period ?? 0)
        let timeAxis = TimeAxisDrawing(settings: result.timeAxis, length: lastPeriod)
        let frame = CGRect(x: 66, y: 10, width: max(1, size.width - 85),
                           height: max(1, size.height - 10 - timeAxis.margin))
        return SeriesPlotCoordinates(frame: frame, timeAxis: timeAxis, lastPeriod: lastPeriod,
                                     magnitude: scale, bottom: lower / scale, top: upper / scale)
    }

    private func draw(_ context: GraphicsContext, size: CGSize) {
        let plot = coordinates(in: size)
        let frame = plot.frame, bottom = plot.bottom, top = plot.top
        let x = plot.x, y = plot.y
        for index in 0...(top == bottom ? 0 : 4) {
            let fraction = Double(index) / 4
            let value = (bottom + (top - bottom) * fraction) * plot.magnitude
            let vertical = y(value)
            var grid = Path()
            grid.move(to: CGPoint(x: frame.minX, y: vertical))
            grid.addLine(to: CGPoint(x: frame.maxX, y: vertical))
            context.stroke(grid, with: .color(.secondary.opacity(0.23)), lineWidth: 1)
            context.draw(Text(value.formatted(.number.grouping(.never).precision(.significantDigits(1...5))))
                .font(.caption2).foregroundStyle(.secondary), at: CGPoint(x: frame.minX - 7, y: vertical), anchor: .trailing)
        }
        plot.timeAxis.draw(context, frame: frame, availableWidth: size.width, x: x)
        let forecasts = result.forecasts
        if let first = forecasts.first {
            var line = Path()
            if forecasts.count == 1 {
                let main = x(first.period), top = y(first.upper)
                let band = CGRect(x: main - 2, y: top, width: 4, height: max(1, y(first.lower) - top))
                context.fill(Path(band), with: .color(.orange.opacity(0.19)))
                line.move(to: CGPoint(x: main - 2, y: y(first.value)))
                line.addLine(to: CGPoint(x: main + 2, y: y(first.value)))
            } else {
                var band = Path()
                band.move(to: CGPoint(x: x(first.period), y: y(first.upper)))
                line.move(to: CGPoint(x: x(first.period), y: y(first.value)))
                for forecast in forecasts.dropFirst() {
                    let horizontal = x(forecast.period)
                    band.addLine(to: CGPoint(x: horizontal, y: y(forecast.upper)))
                    line.addLine(to: CGPoint(x: horizontal, y: y(forecast.value)))
                }
                for forecast in forecasts.reversed() {
                    band.addLine(to: CGPoint(x: x(forecast.period), y: y(forecast.lower)))
                }
                band.closeSubpath()
                context.fill(band, with: .color(.orange.opacity(0.19)))
            }
            context.stroke(line, with: .color(.orange), style: StrokeStyle(lineWidth: 2, dash: [5, 3]))
        }
        func trace(_ observations: [Double?], color: Color) {
            var path = Path(), points = Path()
            var connected = false
            for (row, value) in observations.enumerated() {
                guard let value else { connected = false; continue }
                let point = CGPoint(x: x(row + 1), y: y(value))
                if connected { path.addLine(to: point) }
                else {
                    path.move(to: point)
                    if row + 1 == observations.count || observations[row + 1] == nil {
                        points.addEllipse(in: CGRect(x: point.x - 2, y: point.y - 2, width: 4, height: 4))
                    }
                }
                connected = true
            }
            context.stroke(path, with: .color(color), lineWidth: 1.5)
            context.fill(points, with: .color(color))
        }
        trace(result.actual, color: .blue)
        trace(fit, color: .purple)
        if let brushing, brushingEnabled || !brushing.rows.isEmpty {
            plot.drawObservations(result.actual, in: context, selectedRows: brushing.rows, showAll: brushingEnabled)
        }
    }

    @MainActor func pngData() -> Data? {
        let content = VStack(alignment: .leading, spacing: 8) {
            Text(result.title).font(.title2.weight(.semibold))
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


struct TimeAxisDrawing {
    let settings: TimeSeriesAxis.Settings
    let length: Int
    var sourcePeriod: (Int) -> Int = { $0 }

    var margin: CGFloat { 25 + CGFloat((settings.scale?.titles.count ?? 1) - 1) * 15 }

    func draw(_ context: GraphicsContext, frame: CGRect, availableWidth: CGFloat, x: (Int) -> CGFloat) {
        let axis = settings.scale
        let titles = axis?.titles ?? [""]
        let order: [Int]
        if case .calendar(let scale) = axis, let last = scale.units.last, [.hour, .minute, .second].contains(last) {
            order = Array(titles.indices.reversed())
        } else {
            order = Array(titles.indices)
        }
        func labels(at period: Int) -> [String?] {
            guard let axis else { return [String(settings.index(for: period))] }
            let values = axis.labels(for: sourcePeriod(period))
            return order.map { values[$0] }
        }
        let labelEnd: Int
        if case .stamps(let columns) = axis, sourcePeriod(length) == length {
            labelEnd = min(length, columns.first?.values.count ?? 0)
        } else { labelEnd = length }

        func positions(through count: Int, limit: Int) -> [Int] {
            let ticks = min(limit, count)
            return (0..<ticks).map { 1 + $0 * (count - 1) / max(1, ticks - 1) }
        }
        let visibleCount: Int
        if case .calendar = axis {
            // Clock digits fit closer together than full stamp values. Keep short runs unthinned.
            visibleCount = min(36, max(2, Int(frame.width / 27) + 1))
        } else {
            visibleCount = min(8, max(2, Int(frame.width / (axis == nil ? 100 : 108)) + 1))
        }
        let marks = positions(through: labelEnd, limit: visibleCount)
        let candidates = titles.count > 1 ? positions(through: labelEnd, limit: 512).map { ($0, labels(at: $0)) } : []

        for (level, column) in order.enumerated() {
            let title = titles[column]
            let line = frame.maxY + 14 + CGFloat(level) * 15
            if !title.isEmpty {
                let brief = title.count > 9 ? String(title.prefix(8)) + "…" : title
                context.draw(Text(brief).font(.caption2).foregroundStyle(.secondary),
                             at: CGPoint(x: frame.minX - 8, y: line), anchor: .trailing)
            }
            let ticks: [(Int, String)]
            if level == 0 {
                ticks = marks.compactMap { period in
                    labels(at: period).first.flatMap { $0 }.map { (period, $0) }
                }
            } else {
                var previous: [String?] = []
                ticks = candidates.compactMap { period, labels in
                    let group = Array(labels.dropFirst(level))
                    defer { previous = group }
                    guard group != previous, let label = group.first.flatMap({ $0 }) else { return nil }
                    return (period, label)
                }
            }
            var right = title.isEmpty ? CGFloat(0) : frame.minX
            for (period, label) in ticks {
                let labelWidth = min(23, max(7, Int(frame.width / 16)))
                let displayed = label.count > labelWidth ? String(label.prefix(labelWidth - 1)) + "…" : label
                let text = context.resolve(Text(displayed).font(.caption2).foregroundStyle(.secondary))
                let width = text.measure(in: CGSize(width: max(1, frame.width), height: 15)).width
                let minimum = title.isEmpty ? 0 : frame.minX
                let left = min(max(minimum, x(period) - width / 2), max(0, availableWidth - width - 1))
                guard left >= right, width <= availableWidth * 0.8 else { continue }
                context.draw(text, at: CGPoint(x: left, y: line), anchor: .leading)
                right = left + width + 10
            }
        }
    }
}
