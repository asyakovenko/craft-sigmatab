import Charts
import SigmaCore
import SwiftUI

struct FittedLineView: View {
    let result: FittedLine.Result
    let tint: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            curve
            if !result.panels.isEmpty {
                Text(result.options.residual.title).font(.headline)
                let count = result.options.fourPack ? min(4, result.panels.count) : 0
                if count > 0 { panelGroup(Array(result.panels.prefix(count)), twoColumns: true) }
                if count < result.panels.count { panelGroup(Array(result.panels.dropFirst(count))) }
            }
        }
    }

    private var curve: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(result.graphTitle).font(.headline)
            Text(result.equation).font(.caption).textSelection(.enabled)
            Chart {
                if result.options.showPrediction {
                    ForEach(result.curve) { point in
                        boundary(point.x, point.prediction.predictionLower, series: "Нижняя ПИ", color: .orange)
                        boundary(point.x, point.prediction.predictionUpper, series: "Верхняя ПИ", color: .orange)
                    }
                }
                if result.options.showConfidence {
                    ForEach(result.curve) { point in
                        boundary(point.x, point.prediction.meanLower, series: "Нижняя ДИ", color: tint.opacity(0.7))
                        boundary(point.x, point.prediction.meanUpper, series: "Верхняя ДИ", color: tint.opacity(0.7))
                    }
                }
                ForEach(result.curve) { point in
                    LineMark(x: .value("Предиктор", point.x), y: .value("Подгонка", point.prediction.value), series: .value("Кривая", "Подгонка"))
                        .foregroundStyle(tint)
                }
                ForEach(result.observed) { point in
                    PointMark(x: .value("Предиктор", point.x), y: .value("Наблюдение", point.y))
                        .foregroundStyle(.primary.opacity(0.75)).symbolSize(22)
                }
            }
            .chartXScale(domain: .automatic(includesZero: false), type: result.options.logX && result.options.logXScale ? .log : .linear)
            .chartYScale(domain: .automatic(includesZero: false), type: result.options.logY && result.options.logYScale ? .log : .linear)
            .chartXAxisLabel(result.predictor)
            .chartYAxisLabel(result.response)
            .frame(minHeight: 295)
            HStack(spacing: 14) {
                key("Подгонка", color: tint)
                if result.options.showConfidence { key("Доверительная полоса", color: tint.opacity(0.7)) }
                if result.options.showPrediction { key("Предиктивная полоса", color: .orange) }
                Text("S \(result.fit.s.formatted(.number.precision(.fractionLength(4)))) · R² \(result.fit.rSquared.formatted(.percent.precision(.fractionLength(2))))")
            }
            .font(.caption)
        }
        .padding(12)
        .background(.quaternary.opacity(0.30), in: RoundedRectangle(cornerRadius: 10))
    }

    private func boundary(_ x: Double, _ y: Double, series: String, color: Color) -> some ChartContent {
        LineMark(x: .value("Предиктор", x), y: .value("Граница", y), series: .value("Кривая", series))
            .foregroundStyle(color)
            .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 3]))
    }

    private func key(_ title: String, color: Color) -> some View {
        HStack(spacing: 5) {
            RoundedRectangle(cornerRadius: 2).fill(color).frame(width: 13, height: 5)
            Text(title)
        }
    }

    private func panelGroup(_ panels: [FittedLine.Panel], twoColumns: Bool = false) -> some View {
        let columns = twoColumns ? Array(repeating: GridItem(.flexible(), spacing: 12), count: 2)
            : [GridItem(.adaptive(minimum: 240), spacing: 12)]
        return LazyVGrid(columns: columns, spacing: 12) {
            ForEach(Array(panels.enumerated()), id: \.offset) { _, panel in diagnostic(panel) }
        }
    }

    @ViewBuilder
    private func diagnostic(_ panel: FittedLine.Panel) -> some View {
        if panel.title == FittedLine.Diagnostic.normal.title {
            if let plot = NormalProbabilityPlot.residuals(panel.points.map(\.y)) {
                NormalProbabilityPlotView(plot: plot, count: panel.points.count, title: panel.title,
                                          accent: tint, confidence: nil, variableLabel: "Остаток", minimumHeight: 150)
            } else {
                Text("Для нормального вероятностного графика нужен ненулевой разброс остатков.")
                    .font(.callout).foregroundStyle(.secondary)
            }
        } else {
            residualChart(panel)
        }
    }

    private func residualChart(_ panel: FittedLine.Panel) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(panel.title).font(.subheadline.weight(.medium))
            Chart {
                if let histogram = panel.histogram {
                    ForEach(histogram) { bin in
                        RectangleMark(xStart: .value("Начало", bin.lower), xEnd: .value("Конец", bin.upper),
                                      yStart: .value("Ноль", 0), yEnd: .value("Частота", bin.count))
                            .foregroundStyle(tint)
                    }
                } else {
                    RuleMark(y: .value("Ноль", 0)).lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 3]))
                        .foregroundStyle(.secondary)
                    ForEach(panel.points) { point in
                        PointMark(x: .value("Значение", point.x), y: .value("Остаток", point.y))
                            .foregroundStyle(tint).symbolSize(15)
                        if panel.title == FittedLine.Diagnostic.order.title {
                            LineMark(x: .value("Строка", point.x), y: .value("Остаток", point.y))
                                .foregroundStyle(tint.opacity(0.8))
                                .lineStyle(StrokeStyle(lineWidth: 1))
                        }
                    }
                }
            }
            .chartXScale(domain: .automatic(includesZero: false))
            .chartXAxisLabel(panel.xLabel)
            .chartYAxisLabel(panel.histogram == nil ? "Остаток" : "Частота")
            .frame(minHeight: 175)
        }
        .padding(10)
        .background(.quaternary.opacity(0.30), in: RoundedRectangle(cornerRadius: 9))
    }

    @MainActor static func save(_ export: SessionCommands.GraphExport, beside project: URL?) throws -> Int {
        guard case .fittedLine(let result, let format, let dpi) = export.plot else {
            throw SigmaError.invalid("GSAVE не получил линию регрессии.")
        }
        let view = Self(result: result, tint: .indigo)
        let count = result.options.fourPack ? min(4, result.panels.count) : 0
        var figures = [AnyView(view.curve)]
        if count > 0 { figures.append(AnyView(view.panelGroup(Array(result.panels.prefix(count)), twoColumns: true))) }
        figures += result.panels.dropFirst(count).map { AnyView(view.diagnostic($0)) }
        let path = SessionGraphFile.url(for: export.path, beside: project, fileExtension: format.fileExtension)
        let base = path.deletingPathExtension().lastPathComponent.prefix(5)
        let paths = figures.count == 1 ? [path] : figures.indices.map {
            path.deletingLastPathComponent()
                .appendingPathComponent(base + String(format: "%03d", $0 + 1)).appendingPathExtension(format.fileExtension)
        }
        try SessionGraphFile.write(to: paths) { index in
            SessionGraphFile.raster(figures[index].padding(16).frame(width: 820, height: index == 0 ? 445 : 460)
                .background(.white).environment(\.colorScheme, .light), format: format, dpi: dpi)
        }
        return figures.count
    }
}
