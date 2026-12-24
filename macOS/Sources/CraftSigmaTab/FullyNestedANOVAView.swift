import SigmaCore
import SwiftUI

struct FullyNestedANOVAView: View {
    private enum Section: String, CaseIterable, Identifiable {
        case anova = "Таблица ANOVA"
        case variance = "Компоненты дисперсии"
        case expected = "Ожидаемые MS"
        var id: Self { self }
    }

    let result: FullyNestedANOVA.Result
    @Environment(\.workspacePrintLayout) private var isPrinting
    @State private var section: Section = .anova

    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            if isPrinting {
                ForEach(Section.allCases) { item in
                    printedSection(item)
                }
            } else {
                Picker("Раздел вложенной ANOVA", selection: $section) {
                    ForEach(Section.allCases) { section in Text(section.rawValue).tag(section) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .accessibilityLabel("Раздел вложенной ANOVA")
                table(section)
            }
        }
    }

    private func printedSection(_ item: Section) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(item.rawValue).font(.headline)
            table(item)
        }
    }

    var printParts: [WorkspacePrinting.ReportPart] {
        Section.allCases.map { .view(AnyView(printedSection($0)), keepTogether: false) }
    }

    @ViewBuilder
    private func table(_ item: Section) -> some View {
        switch item {
        case .anova: anovaTable
        case .variance: varianceTable
        case .expected: expectedTable
        }
    }

    private var anovaTable: some View {
        VStack(alignment: .leading, spacing: 8) {
            AnalysisResultsTable(header: ["Источник", "DF", "SS", "MS", "F", "p"], rows: result.rows.map {
                [$0.source, String($0.df), show($0.sumSquares), show($0.meanSquare), show($0.f), show($0.p)]
            } + [["Всего", String(result.observations - 1), show(result.totalSS), "—", "—", "—"]])
            if !result.balanced {
                Text("Несбалансированный дизайн. F и p рассчитываются для сбалансированных данных.")
                    .font(.caption).foregroundStyle(.secondary)
            } else if result.rows.dropLast().contains(where: { $0.f == nil }) {
                Text("Для отдельных эффектов F и p не определены.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private var varianceTable: some View {
        VStack(alignment: .leading, spacing: 8) {
            AnalysisResultsTable(header: ["Источник", "Компонент дисперсии", "Доля", "Ст. откл."], rows: result.rows.map {
                let percent = $0.share.map { $0.formatted(.percent.precision(.fractionLength(2))) } ?? "—"
                return [$0.source, show($0.varianceComponent), percent, show($0.standardDeviation)]
            } + [["Всего", show(result.totalVariance), "—", show(sqrt(result.totalVariance))]])
            if result.rows.contains(where: { $0.varianceComponent < 0 }) {
                Text("Доли и итог рассчитаны по положительным компонентам.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private var expectedTable: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Коэффициенты при компонентах дисперсии").font(.callout)
            AnalysisResultsTable(header: ["Источник"] + result.rows.map(\.source), rows: result.rows.map { row in
                [row.source] + row.expectedMeanSquare.map { $0 == 0 ? "—" : show($0) }
            })
        }
    }

    private func show(_ value: Double?) -> String {
        guard let value else { return "—" }
        let format = FloatingPointFormatStyle<Double>.number.precision(.significantDigits(1...7))
        return value.formatted(value != 0 && abs(value) < 0.0001 ? format.notation(.scientific) : format)
    }
}
