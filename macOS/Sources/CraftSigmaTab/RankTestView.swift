import SigmaCore
import SwiftUI

struct RankTestView: View {
    let result: RankTests.Result

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Выборки").font(.headline)
            AnalysisResultsTable(header: groupHeader, rows: groupRows)
            if let shift = result.shift {
                Text("Оценка сдвига").font(.headline)
                AnalysisResultsTable(header: ["Оценка Ходжеса–Лемана", "Доверительные границы", "Достигнутое доверие"],
                                     rows: [[AnalysisMetric.reportText(shift.estimate, precise: true), bounds(shift),
                                             shift.achievedConfidence.formatted(.percent.precision(.fractionLength(2)))]])
            }
            Text("Проверка гипотезы").font(.headline)
            AnalysisResultsTable(header: testHeader, rows: testRows)
            if result.missing > 0 {
                Text("Пропущено наблюдений \(result.missing)").font(.callout).foregroundStyle(.secondary)
            }
            if result.df != nil, result.groups.contains(where: { $0.count < 5 }) {
                Text("При размере группы меньше 5 приближение χ² может быть неточным.")
                    .font(.callout).foregroundStyle(.secondary)
            }
        }
    }

    private var groupHeader: [String] {
        ["Группа", "N", "Медиана"] + (result.df == nil ? [] : ["Средний ранг", "Z"])
    }

    private var groupRows: [[String]] {
        var rows = result.groups.map { group in
            [group.name, String(group.count), AnalysisMetric.reportText(group.median, precise: true)] +
                (group.z.map { [number(group.averageRank), number($0)] } ?? [])
        }
        if result.df != nil {
            let count = result.groups.reduce(0) { $0 + $1.count }
            rows.append(["Всего", String(count), "—", number((Double(count) + 1) / 2), "—"])
        }
        return rows
    }

    private var testHeader: [String] {
        ["Метод"] + (result.df == nil ? ["W"] : ["DF", "H"]) + ["p-value"]
    }

    private var testRows: [[String]] {
        var rows = [testLine(result.test, title: "Без поправки на совпадения")]
        if let adjusted = result.adjusted { rows.append(testLine(adjusted, title: "С поправкой на совпадения")) }
        return rows
    }

    private func testLine(_ test: RankTests.Test, title: String) -> [String] {
        [title] + (result.df.map { [String($0)] } ?? []) + [number(test.statistic), number(test.p)]
    }

    private func bounds(_ shift: RankTests.Shift) -> String {
        func endpoint(_ value: Double) -> String { AnalysisMetric.reportText(value, precise: true) }
        if let lower = shift.lower, let upper = shift.upper { return "\(endpoint(lower)) … \(endpoint(upper))" }
        if let lower = shift.lower { return "Нижняя \(endpoint(lower))" }
        return shift.upper.map { "Верхняя \(endpoint($0))" } ?? "—"
    }

    private func number(_ value: Double) -> String {
        let format = FloatingPointFormatStyle<Double>.number.precision(.significantDigits(1...7))
        return value.formatted(value != 0 && abs(value) < 0.0001 ? format.notation(.scientific) : format)
    }
}
