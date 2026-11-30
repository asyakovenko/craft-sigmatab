import Charts
import SigmaCore
import SwiftUI

struct OneWayANOVAView: View {
    private enum Section: String, CaseIterable, Identifiable {
        case groups = "Группы"
        case anova = "Таблица ANOVA"
        case pairs = "Сравнения"
        var id: Self { self }
    }

    let result: OneWayANOVA.Result
    let accent: Color
    @State private var section: Section = .groups
    @State private var groupPage = 0
    @State private var pairPage = 0
    private let pageSize = 10
    private var showsPairs: Bool {
        !result.pairs.isEmpty && (result.shows(.pairTable) || result.shows(.pairIntervals))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            summary
            Picker("Раздел ANOVA", selection: $section) {
                ForEach(Section.allCases.filter { $0 != .pairs || showsPairs }) { value in
                    Text(value.rawValue).tag(value)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .accessibilityLabel("Раздел ANOVA")
            switch section {
            case .groups: groupResults
            case .anova: anovaTable
            case .pairs: pairResults
            }
        }
    }

    private var summary: some View {
        HStack(spacing: 25) {
            value("F", show(result.f))
            value("p", show(result.p))
            value("Степени свободы", "\(result.dfBetween) / \(show(result.dfWithin))")
            if let sums = result.sumsOfSquares {
                value("R²", sums.rSquared.formatted(.percent.precision(.fractionLength(2))))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(.quaternary.opacity(0.32), in: RoundedRectangle(cornerRadius: 10))
    }

    private func value(_ label: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(text).font(.headline).monospacedDigit().textSelection(.enabled)
            Text(label).font(.caption).foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
    }

    private var groupResults: some View {
        let page = Array(result.groups.dropFirst(groupPage * pageSize).prefix(pageSize))
        let chart = page.map { IntervalRow(id: $0.id, label: $0.name, value: $0.mean, lower: $0.lower, upper: $0.upper, highlighted: false) }
        return VStack(alignment: .leading, spacing: 10) {
            if result.shows(.meanIntervals) {
                intervalPlot("Средние и доверительные интервалы групп", rows: chart, showZero: false)
            }
            let grouping = result.shows(.grouping) && result.groups.contains { !$0.letters.isEmpty }
            table(["Группа", "N", "Среднее", "Ст. откл.", "ДИ среднего"] + (grouping ? ["Буквы"] : []), page.map {
                [$0.name, String($0.count), show($0.mean), show($0.sd), bounds($0.lower, $0.upper)]
                    + (grouping ? [$0.letters.joined(separator: " ")] : [])
            })
            if grouping {
                Text("Группы без общей буквы различаются по выбранному методу сравнений.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            pageControls(count: result.groups.count, page: $groupPage)
        }
    }

    private var anovaTable: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let sums = result.sumsOfSquares {
                table(["Источник", "DF", "SS", "MS", "F", "p"], [
                    ["Группы", String(result.dfBetween), show(sums.factor), show(sums.factor / Double(result.dfBetween)), show(result.f), show(result.p)],
                    ["Ошибка", show(result.dfWithin), show(sums.error), show(sums.error / result.dfWithin), "—", "—"],
                    ["Всего", String(result.observations - 1), show(sums.total), "—", "—", "—"]
                ])
                Text("S \(show(sums.pooledSD))  ·  Скорр. R² \(sums.adjustedRSquared.formatted(.percent.precision(.fractionLength(2))))  ·  Прогнозный R² \(sums.predictedRSquared?.formatted(.percent.precision(.fractionLength(2))) ?? "—")")
                    .font(.callout).textSelection(.enabled)
            } else {
                table(["Метод", "DF числителя", "DF знаменателя", "F", "p"], [
                    ["Уэлч", String(result.dfBetween), show(result.dfWithin), show(result.f), show(result.p)]
                ])
            }
        }
    }

    private var pairResults: some View {
        let page = Array(result.pairs.dropFirst(pairPage * pageSize).prefix(pageSize))
        let names = Dictionary(result.groups.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
        let data = page.enumerated().map { index, pair in
            IntervalRow(id: index, label: "\(names[pair.first] ?? "—") − \(names[pair.second] ?? "—")", value: pair.difference,
                        lower: pair.lower, upper: pair.upper, highlighted: pair.significant)
        }
        let method: String = switch result.comparison {
        case .none: ""
        case .tukey: "Тьюки"
        case .fisher: "Фишер"
        case .gamesHowell: "Геймс–Хауэлл"
        }
        let label = result.comparison == .fisher ? "Индивидуальные интервалы" : "Одновременные интервалы"
        let confidence = (result.comparisonConfidence ?? result.confidence).formatted(.percent)
        return VStack(alignment: .leading, spacing: 10) {
            if result.shows(.pairIntervals) {
                intervalPlot("\(label) \(confidence) · \(method)", rows: data, showZero: true)
            }
            if result.shows(.pairTable) {
                table(["Пара", "Разность", "SE", "DF", "ДИ разности \(confidence)", "p"], zip(data, page).map { row, pair in
                    [row.label, show(pair.difference), show(pair.standardError), show(pair.df), bounds(pair.lower, pair.upper), show(pair.p)]
                })
            }
            pageControls(count: result.pairs.count, page: $pairPage)
        }
    }

    private struct IntervalRow: Identifiable {
        let id: Int
        let label: String
        let value: Double
        let lower: Double
        let upper: Double
        let highlighted: Bool
    }

    private func intervalPlot(_ title: String, rows: [IntervalRow], showZero: Bool) -> some View {
        let ordered = rows.reversed().enumerated().map { index, row in
            IntervalRow(id: index, label: row.label, value: row.value,
                        lower: row.lower, upper: row.upper, highlighted: row.highlighted)
        }
        let labels = Dictionary(uniqueKeysWithValues: ordered.map { ($0.id, $0.label) })
        return VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.headline)
            Chart {
                if showZero {
                    RuleMark(x: .value("Ноль", 0)).foregroundStyle(Color.secondary)
                        .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))
                }
                ForEach(ordered) { row in
                    RuleMark(xStart: .value("Нижняя граница", row.lower), xEnd: .value("Верхняя граница", row.upper),
                             y: .value("Сравнение", row.id))
                        .foregroundStyle(row.highlighted ? accent : Color.secondary)
                        .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round))
                    PointMark(x: .value("Оценка", row.value), y: .value("Сравнение", row.id))
                        .foregroundStyle(accent)
                        .symbolSize(38)
                }
            }
            .chartYAxis {
                AxisMarks(position: .leading, values: ordered.map(\.id)) { value in
                    AxisValueLabel { if let id = value.as(Int.self), let label = labels[id] { Text(label) } }
                }
            }
            .chartXScale(domain: .automatic(includesZero: showZero))
            .accessibilityLabel(title)
            .frame(height: CGFloat(max(125, rows.count * 24 + 25)))
        }
        .padding(12)
        .background(.quaternary.opacity(0.32), in: RoundedRectangle(cornerRadius: 10))
    }

    private func pageControls(count: Int, page: Binding<Int>) -> some View {
        let start = page.wrappedValue * pageSize
        return Group {
            if count > pageSize {
                HStack {
                    Button { page.wrappedValue -= 1 } label: { Image(systemName: "chevron.left") }
                        .disabled(start == 0).accessibilityLabel("Предыдущие строки")
                    Text("\(start + 1)–\(min(start + pageSize, count)) из \(count)").monospacedDigit()
                    Button { page.wrappedValue += 1 } label: { Image(systemName: "chevron.right") }
                        .disabled(start + pageSize >= count).accessibilityLabel("Следующие строки")
                }
                .controlSize(.small)
            }
        }
    }

    private func table(_ header: [String], _ rows: [[String]]) -> some View {
        AnalysisResultsTable(header: header, rows: rows)
    }

    private func show(_ value: Double?) -> String {
        guard let value else { return "—" }
        let format = FloatingPointFormatStyle<Double>.number.precision(.significantDigits(1...7))
        return value.formatted(value != 0 && abs(value) < 0.0001 ? format.notation(.scientific) : format)
    }

    private func bounds(_ lower: Double, _ upper: Double) -> String { "[\(show(lower)); \(show(upper))]" }
}
