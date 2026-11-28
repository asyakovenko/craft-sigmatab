import Charts
import SigmaCore
import SwiftUI

struct JohnsonTransformationView: View {
    let result: JohnsonTransformation.Result
    let accent: Color
    var source: Worksheet?
    var store: (([Column]) -> Void)?
    @State private var issue: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text("Нормальность данных").font(.headline)
                Spacer()
                if let best = result.best, let store, let source {
                    Button("Записать значения") {
                        do { store(try result.columns(from: source)); issue = nil }
                        catch { issue = error.localizedDescription }
                    }
                    Button("Записать параметры") { store([best.parameterColumn]) }
                }
            }
            if let issue { Text(issue).foregroundStyle(.red).font(.callout) }
            AnalysisResultsTable(header: ["Выборка", "N", "AD", "p"], rows: testRows, scrolls: false)
            if let best = result.best {
                let parameters = best.parameters
                AnalysisResultsTable(header: ["Семейство", "Z", "γ", "η", "ε", "λ"], rows: [[
                    parameters.family.rawValue, format(best.z), format(parameters.gamma), format(parameters.eta),
                    format(parameters.epsilon), parameters.lambda.map(format) ?? "—"
                ]], scrolls: false)
            } else {
                Text(result.original.test.pValue >= result.criterion
                     ? "Исходные данные прошли проверку нормальности."
                     : "Ни одно преобразование не достигло порога p = \(format(result.criterion)).")
                    .font(.callout).foregroundStyle(.secondary)
            }
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .top, spacing: 15) {
                    NormalProbabilityPlotView(plot: result.original, count: result.count, title: "Исходные данные", accent: accent)
                    if let transformed = result.transformed {
                        NormalProbabilityPlotView(plot: transformed, count: result.count, title: "После преобразования", accent: accent)
                    }
                }
                VStack(spacing: 15) {
                    NormalProbabilityPlotView(plot: result.original, count: result.count, title: "Исходные данные", accent: accent)
                    if let transformed = result.transformed {
                        NormalProbabilityPlotView(plot: transformed, count: result.count, title: "После преобразования", accent: accent)
                    }
                }
            }
            if !result.candidates.isEmpty { searchChart }
        }
    }

    private var testRows: [[String]] {
        func row(_ name: String, _ test: JohnsonTransformation.Test) -> [String] {
            [name, result.count.formatted(), format(test.statistic), format(test.pValue)]
        }
        var rows = [row("Исходная", result.original.test)]
        if let transformed = result.transformed { rows.append(row("После преобразования", transformed.test)) }
        return rows
    }

    private var searchChart: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Подбор преобразования").font(.headline)
            Chart {
                RuleMark(y: .value("Порог p", result.criterion))
                    .foregroundStyle(.secondary)
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 3]))
                if let best = result.best {
                    RuleMark(x: .value("Выбранное Z", best.z)).foregroundStyle(accent.opacity(0.5))
                }
                ForEach(result.candidates) { point in
                    PointMark(x: .value("Z", point.z), y: .value("p", point.pValue))
                        .foregroundStyle(by: .value("Семейство", point.family.rawValue))
                        .symbolSize(24)
                }
            }
            .chartXScale(domain: 0.25...1.25)
            .chartYScale(domain: 0...1)
            .chartXAxisLabel("Z")
            .chartYAxisLabel("p критерия Андерсона — Дарлинга")
            .frame(height: 210)
            .accessibilityLabel("Значимость проверки нормальности для каждого кандидата")
        }
        .padding(12)
        .background(.quaternary.opacity(0.32), in: RoundedRectangle(cornerRadius: 10))
    }

    private func format(_ value: Double) -> String { value.formatted(.number.precision(.fractionLength(0...6))) }
}
