import SigmaCore
import SwiftUI

struct FriedmanResultView: View {
    let result: FriedmanTest.Result

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Воздействия").font(.headline)
            AnalysisResultsTable(header: ["Воздействие", "N", "Оценка медианы", "Эффект", "Сумма рангов"],
                                 rows: result.treatments.map { group in
                                     [group.name, String(group.count), number(group.median),
                                      number(group.effect), number(group.rankSum)]
                                 } + [["Всего", String(result.blocks * result.treatments.count),
                                       number(result.overallMedian), "—", "—"]])
            Text("Проверка гипотезы").font(.headline)
            AnalysisResultsTable(header: ["Метод", "DF", "S (χ²)", "p-value"], rows: testRows)
        }
    }

    private var testRows: [[String]] {
        let title = result.adjusted == nil ? "Фридман" : "Без поправки на совпадения"
        var rows = [[title, String(result.df), number(result.test.statistic), number(result.test.p)]]
        if let adjusted = result.adjusted {
            rows.append(["С поправкой на совпадения", String(result.df), number(adjusted.statistic), number(adjusted.p)])
        }
        return rows
    }
}

struct MoodMedianResultView: View {
    let result: MoodMedianTest.Result

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Выборки").font(.headline)
            AnalysisResultsTable(header: ["Группа", "Медиана", result.tiesAbove ? "N <" : "N ≤",
                                         result.tiesAbove ? "N ≥" : "N >", "Q₃ − Q₁", "Интервал медианы", "Доверие"],
                                 rows: groupRows)
            if result.tiesAbove {
                Text("Значения, равные общей медиане, включены в верхнюю категорию.")
                    .font(.callout).foregroundStyle(.secondary)
            }
            if result.groups.contains(where: { !$0.included }) {
                Text("Одиночные группы исключены из проверки гипотезы.").font(.callout).foregroundStyle(.secondary)
            }
            if let difference = result.difference {
                Text("Разность медиан").font(.headline)
                AnalysisResultsTable(header: ["Разность", "Доверительные границы", "Доверие"],
                                     rows: [[number(result.groups[0].median - result.groups[1].median),
                                             intervalBounds(difference), percentage(difference.confidence)]])
            }
            Text("Проверка гипотезы").font(.headline)
            AnalysisResultsTable(header: ["DF", "χ²", "p-value"],
                                 rows: [[String(result.df), number(result.test.statistic), number(result.test.p)]])
            if result.missing > 0 {
                Text("Пропущено наблюдений \(result.missing)").font(.callout).foregroundStyle(.secondary)
            }
        }
    }

    private var groupRows: [[String]] {
        result.groups.map { group in
            [group.name, number(group.median), String(group.below), String(group.above),
             number(group.iqr), intervalBounds(group.interval), percentage(group.interval.confidence)]
        } + [["Общая медиана", number(result.overallMedian), "—", "—", "—", "—", "—"]]
    }
}

private func intervalBounds(_ interval: MedianInterval) -> String {
    "\(number(interval.lower)) … \(number(interval.upper))"
}

private func percentage(_ confidence: Double) -> String {
    confidence.formatted(.percent.precision(.fractionLength(0...2)))
}

private func number(_ value: Double) -> String {
    let format = FloatingPointFormatStyle<Double>.number.precision(.significantDigits(1...7))
    return value.formatted(value != 0 && abs(value) < 0.0001 ? format.notation(.scientific) : format)
}
