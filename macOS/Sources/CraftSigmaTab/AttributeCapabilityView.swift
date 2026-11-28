import AppKit
import Charts
import SigmaCore
import SwiftUI
import UniformTypeIdentifiers

struct AttributeCapabilityView: View {
    let result: AttributeCapability.Result
    let accent: Color
    let store: (([Column]) -> Void)?
    @State private var exportIssue: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Показатели пригодности").font(.headline)
                Spacer()
                if let store {
                    Menu("Записать на лист") {
                        Button("Все показатели") { store(outputs.map { $0.column([result]) }) }
                        Divider()
                        ForEach(outputs, id: \.rawValue) { output in
                            Button(output.title) { store([output.column([result])]) }
                        }
                    }.fixedSize()
                }
                if result.options.showGraphs { Button("Сохранить PNG", action: save) }
            }
            AttributeCapabilitySummary(result: result)
            if let exportIssue { Text(exportIssue).font(.callout).foregroundStyle(.red) }
            if result.options.showGraphs {
                if let title = result.options.graphTitle { Text(title).font(.headline) }
                AttributeCapabilityPlots(result: result, accent: accent)
            }
        }
    }

    private var outputs: [AttributeCapability.Output] { AttributeCapability.Output.available(for: result.model) }

    @MainActor private func save() {
        guard let data = Self.png(result, dpi: nil) else { exportIssue = "Не удалось сформировать отчёт."; return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        panel.nameFieldStringValue = "\(result.model.rawValue).png"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { try data.write(to: url, options: .atomic); exportIssue = nil }
        catch { exportIssue = error.localizedDescription }
    }

    @MainActor static func save(_ export: SessionCommands.GraphExport, beside project: URL?) throws -> Int {
        guard case .attributeCapability(let results, let dpi) = export.plot else {
            throw SigmaError.invalid("GSAVE не получил отчёт о пригодности.")
        }
        let destination = SessionGraphFile.url(for: export.path, beside: project)
        let base = destination.deletingPathExtension().lastPathComponent.prefix(5)
        let destinations = results.count == 1 ? [destination] : results.indices.map { index in
            destination.deletingLastPathComponent().appendingPathComponent(base + String(format: "%03d", index + 1) + ".png")
        }
        try SessionGraphFile.write(to: destinations) { png(results[$0], dpi: dpi) }
        return results.count
    }

    @MainActor static func png(_ result: AttributeCapability.Result, dpi: Double?) -> Data? {
        let figure = VStack(alignment: .leading, spacing: 11) {
            Text(result.options.graphTitle ?? result.model.title).font(.title.bold())
            Text("\(result.series) · \(result.sizes)").font(.callout).foregroundStyle(.secondary)
            AttributeCapabilitySummary(result: result, forExport: true)
            AttributeCapabilityPlots(result: result, accent: .blue, forExport: true)
        }.padding(22).frame(width: 860).background(.white).environment(\.colorScheme, .light)
        let renderer = ImageRenderer(content: figure)
        renderer.scale = dpi.map { $0 / 72 } ?? 2
        guard let image = renderer.cgImage else { return nil }
        let bitmap = NSBitmapImageRep(cgImage: image)
        bitmap.size = NSSize(width: CGFloat(image.width) / renderer.scale, height: CGFloat(image.height) / renderer.scale)
        return bitmap.representation(using: .png, properties: [:])
    }
}

private struct AttributeCapabilitySummary: View {
    let result: AttributeCapability.Result
    var forExport = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("\(result.points.count.formatted()) выборок · \(result.totalDefects.formatted()) дефектов · объём \(result.totalExposure.formatted())")
                .font(.callout).foregroundStyle(.secondary)
            if result.missing > 0 {
                Text("Строк с пропусками · \(result.missing.formatted())").font(.caption).foregroundStyle(.secondary)
            }
            if forExport {
                Grid(alignment: .leading, horizontalSpacing: 22, verticalSpacing: 7) {
                    GridRow { ForEach(headers, id: \.self) { Text($0).font(.caption.bold()) } }
                    ForEach(terms.indices, id: \.self) { index in
                        GridRow { ForEach(terms[index].indices, id: \.self) { Text(terms[index][$0]).font(.callout).monospacedDigit() } }
                    }
                }.padding(10)
            } else {
                AnalysisResultsTable(header: headers, rows: terms)
            }
        }
    }

    private let headers = ["Показатель", "Оценка", "Нижняя 95%", "Верхняя 95%"]

    private var terms: [[String]] {
        let rate = result.rate
        var rows: [[String]]
        if result.model == .binomial {
            rows = [line(result.model.rateLabel, rate, factor: 100, digits: 2),
                    line("PPM", rate, factor: 1_000_000, digits: 0)]
            if let z = result.processZ {
                rows.append(["Z процесса", number(z.estimate, 3), number(z.lower, 3), number(z.upper, 3)])
            }
        } else {
            rows = [line(result.model.rateLabel, rate, factor: 1, digits: 6)]
            if let mean = result.meanDefects { rows.append(line("Среднее число дефектов", mean, factor: 1, digits: 4)) }
            rows += [["Минимум DPU", number(result.points.lazy.map(\.rate).min(), 6), "—", "—"],
                     ["Максимум DPU", number(result.points.lazy.map(\.rate).max(), 6), "—", "—"]]
        }
        rows.append(["Цель", number(result.options.target, result.model == .binomial ? 2 : 6), "—", "—"])
        return rows
    }

    private func line(_ label: String, _ interval: AttributeCapability.Interval, factor: Double, digits: Int) -> [String] {
        [label, number(interval.estimate * factor, digits), number(interval.lower * factor, digits), number(interval.upper * factor, digits)]
    }

    private func number(_ value: Double?, _ digits: Int) -> String {
        value?.formatted(.number.precision(.fractionLength(digits))) ?? "—"
    }
}

private struct AttributeCapabilityPlots: View {
    let result: AttributeCapability.Result
    let accent: Color
    var forExport = false

    private var factor: Double { result.model.displayScale }
    private var countLabel: String { result.model == .binomial ? "Число дефектных изделий" : "Число дефектов" }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ControlChartView(series: result.chart, accent: accent, interactive: !forExport)
            panel(result.model == .binomial ? "Накопленная доля дефектных изделий" : "Накопленные дефекты на единицу") { cumulative }
            panel(result.equalSizes ? "Ожидаемые и наблюдаемые частоты" : "Частота и размер выборки") { fitCheck }
            panel("Распределение частоты по выборкам") { histogram }
        }
    }

    private func panel<C: View>(_ title: String, @ViewBuilder chart: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.headline)
            chart().frame(height: 180).accessibilityLabel(title)
        }.padding(15).background(.quaternary.opacity(0.32), in: RoundedRectangle(cornerRadius: 12))
    }

    private var cumulative: some View {
        Chart {
            ForEach(Array(result.points.enumerated()), id: \.element.id) { index, point in
                LineMark(x: .value("Выборка", index + 1), y: .value(result.model.rateLabel, factor * point.cumulative))
                    .foregroundStyle(accent)
            }
            RuleMark(y: .value("Среднее", result.rate.estimate * factor)).foregroundStyle(.secondary)
            ForEach([result.rate.lower, result.rate.upper], id: \.self) { bound in
                RuleMark(y: .value("Доверительная граница", bound * factor))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [5, 4])).foregroundStyle(.orange)
            }
        }.chartXAxisLabel("Заполненные выборки по порядку").chartYAxisLabel(result.model.rateLabel)
    }

    private var fitCheck: some View {
        Group {
            if result.equalSizes {
                let maximum = max(1, result.distribution.lazy.map { max($0.expected, $0.observed) }.max() ?? 1)
                Chart {
                    LineMark(x: .value("Ожидалось", 0), y: .value("Наблюдалось", 0)).foregroundStyle(.secondary)
                    LineMark(x: .value("Ожидалось", maximum), y: .value("Наблюдалось", maximum)).foregroundStyle(.secondary)
                    ForEach(result.distribution) { point in
                        PointMark(x: .value("Ожидалось", point.expected), y: .value("Наблюдалось", point.observed)).foregroundStyle(accent)
                    }
                }.chartXScale(domain: 0...maximum).chartYScale(domain: 0...maximum)
                    .chartXAxisLabel("Ожидаемое количество").chartYAxisLabel(countLabel)
            } else {
                Chart {
                    ForEach(result.points) { point in
                        PointMark(x: .value("Размер выборки", point.exposure), y: .value(result.model.rateLabel, factor * point.rate))
                            .foregroundStyle(accent)
                    }
                    RuleMark(y: .value("Среднее", result.rate.estimate * factor)).foregroundStyle(.secondary)
                }.chartXAxisLabel("Размер выборки").chartYAxisLabel(result.model.rateLabel)
            }
        }
    }

    private var histogram: some View {
        Chart {
            ForEach(result.bins) { bin in
                RectangleMark(xStart: .value("От", bin.lower), xEnd: .value("До", bin.upper),
                              yStart: .value("Выборки", 0), yEnd: .value("Выборки", bin.count))
                    .foregroundStyle(accent.opacity(0.65))
            }
            RuleMark(x: .value("Цель", result.options.target)).foregroundStyle(.orange)
                .annotation(position: .top, alignment: .leading) { Text("Цель").font(.caption2) }
        }.chartXAxisLabel(result.model.rateLabel).chartYAxisLabel("Число выборок")
    }
}
