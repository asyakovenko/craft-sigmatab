import AppKit
import Charts
import SigmaCore
import SwiftUI
import UniformTypeIdentifiers

struct NonparametricCapabilityView: View {
    let result: NonparametricCapability.Result
    let accent: Color
    let store: (([Column]) -> Void)?
    @State private var exportIssue: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Показатели пригодности").font(.headline)
                Spacer()
                if let store {
                    Button("Записать на лист") {
                        store(NonparametricCapability.Output.allCases.flatMap { $0.columns(for: result) })
                    }
                }
                if result.options.showGraph {
                    Button("Сохранить PNG", action: save)
                }
            }
            if let exportIssue { Text(exportIssue).font(.callout).foregroundStyle(.red) }
            NonparametricCapabilityReport(result: result, accent: accent)
        }
    }

    @MainActor private func save() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        panel.nameFieldStringValue = "NPCAPA.png"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            guard let image = Self.render(result, format: .png, dpi: nil) else {
                throw SigmaError.invalid("Не удалось сформировать отчёт.")
            }
            try image.write(to: url, options: .atomic)
            exportIssue = nil
        } catch { exportIssue = error.localizedDescription }
    }

    @MainActor static func save(_ export: SessionCommands.GraphExport, beside project: URL?) throws {
        guard case .nonparametricCapability(let result, let format, let dpi) = export.plot else {
            throw SigmaError.invalid("GSAVE не получил отчёт о непараметрической пригодности.")
        }
        let url = SessionGraphFile.url(for: export.path, beside: project, fileExtension: format.fileExtension)
        try SessionGraphFile.write(to: [url]) { _ in render(result, format: format, dpi: dpi) }
    }

    @MainActor private static func render(
        _ result: NonparametricCapability.Result, format: SessionCommands.GraphExport.RasterFormat, dpi: Double?
    ) -> Data? {
        let figure = VStack(alignment: .leading, spacing: 14) {
            Text(result.options.windowTitle ?? NonparametricCapability.title).font(.title.bold())
            Text(result.inputs.joined(separator: " · ")).font(.callout).foregroundStyle(.secondary)
            NonparametricCapabilityReport(result: result, accent: .blue, forExport: true)
        }.padding(22).frame(width: 760).background(.white).environment(\.colorScheme, .light)
        return SessionGraphFile.raster(figure, format: format, dpi: dpi)
    }
}

struct NonparametricCapabilityReport: View {
    let result: NonparametricCapability.Result
    let accent: Color
    var forExport = false

    private var options: NonparametricCapability.Options { result.options }
    private var references: [Reference] { [
        options.lower.map { Reference(name: "LSL", value: $0, color: .orange) },
        options.upper.map { Reference(name: "USL", value: $0, color: .orange) },
        options.target.map { Reference(name: "Цель", value: $0, color: .teal) }
    ].compactMap { $0 } }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .top, spacing: 14) {
                    measurements.fixedSize(horizontal: true, vertical: false)
                    indices.fixedSize(horizontal: true, vertical: false)
                }
                VStack(alignment: .leading, spacing: 14) { measurements; indices }
            }
            VStack(alignment: .leading, spacing: 7) {
                Text("Наблюдения вне допуска").font(.headline)
                AnalysisResultsTable(header: performanceHeaders, rows: [
                    performanceRow("Ниже LSL", result.below),
                    performanceRow("Выше USL", result.above),
                    performanceRow("Всего", result.outside)
                ], scrolls: !forExport)
            }
            if options.showGraph { histogram }
        }
    }

    private var measurements: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text("Данные процесса").font(.headline)
            AnalysisResultsTable(header: ["Показатель", "Значение"], rows: [
                ["Наблюдения", result.count.formatted()], ["Пропуски", result.missing.formatted()],
                ["Среднее", number(result.mean)], ["Медиана", number(result.median)],
                ["Станд. отклонение", number(result.stdev)], ["LSL", number(options.lower)],
                ["USL", number(options.upper)], ["Цель", number(options.target)]
            ], scrolls: !forExport)
        }
    }

    private var indices: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text("Общая пригодность").font(.headline)
            AnalysisResultsTable(header: ["Индекс", "Оценка"], rows: zip(options.naming.indexNames,
                [result.cnp, result.cnpl, result.cnpu, result.cnpk]).map { [$0, number($1)] }, scrolls: !forExport)
            Text("Допуск \(number(options.tolerance)) σ · эмпирические процентили")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private var performanceHeaders: [String] {
        var headers = ["Группа", "Число", options.units]
        let confidence = (options.confidence * 100).formatted(.number.precision(.fractionLength(0...2)))
        if options.interval == .twoSided { headers.append("Нижняя \(confidence)%") }
        if options.interval != .none { headers.append("Верхняя \(confidence)%") }
        return headers
    }

    private func performanceRow(_ title: String, _ performance: NonparametricCapability.Performance?) -> [String] {
        let scale = options.performanceScale
        var row = [title, performance?.count.formatted() ?? "—", number(performance.map { $0.proportion * scale })]
        if options.interval == .twoSided { row.append(number(performance?.lower.map { $0 * scale })) }
        if options.interval != .none { row.append(number(performance?.upper.map { $0 * scale })) }
        return row
    }

    private var histogram: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(options.graphTitle ?? "Распределение измерений").font(.headline)
            Chart {
                ForEach(result.bins) { bin in
                    RectangleMark(xStart: .value("От", bin.lower), xEnd: .value("До", bin.upper),
                                  yStart: .value("Начало", 0), yEnd: .value("Частота", bin.count))
                        .foregroundStyle(accent.opacity(0.72))
                }
                ForEach(references) { reference in
                    RuleMark(x: .value(reference.name, reference.value))
                        .foregroundStyle(reference.color)
                        .lineStyle(StrokeStyle(lineWidth: 2, dash: reference.name == "Цель" ? [] : [5, 4]))
                }
            }
            .chartXScale(domain: graphDomain)
            .chartXAxisLabel(result.inputs.count == 1 ? result.inputs[0] : "Измерение")
            .chartYAxisLabel("Частота")
            .frame(height: 250)
            .accessibilityLabel("Гистограмма со спецификациями")
            HStack {
                ForEach(references) { reference in
                    Label("\(reference.name) \(number(reference.value))", systemImage: "line.horizontal.3")
                        .foregroundStyle(reference.color)
                }
            }
            .font(.caption)
        }
        .padding(12)
        .background(.quaternary.opacity(0.32), in: RoundedRectangle(cornerRadius: 10))
    }

    private var graphDomain: ClosedRange<Double> {
        let limits = references.map(\.value)
        let observedLow = result.bins[0].lower
        let observedHigh = result.bins[result.bins.count - 1].upper
        let low = min(limits.min() ?? observedLow, observedLow)
        let high = max(limits.max() ?? observedHigh, observedHigh)
        let margin = (high - low) * 0.03
        guard margin.isFinite else { return observedLow...observedHigh }
        return ((low - margin).isFinite ? low - margin : low)...((high + margin).isFinite ? high + margin : high)
    }

    private func number(_ value: Double?) -> String {
        value?.formatted(.number.precision(.fractionLength(0...5))) ?? "—"
    }

    private struct Reference: Identifiable {
        let name: String
        let value: Double
        let color: Color
        var id: String { name }
    }
}
