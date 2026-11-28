import SigmaCore
import SwiftUI

struct OneSampleNonparametricView: View {
    let report: OneSampleNonparametrics.Report

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            switch report {
            case .median(let result): median(result)
            case .runs(let result): runs(result)
            }
        }
    }

    @ViewBuilder
    private func median(_ result: OneSampleNonparametrics.MedianResult) -> some View {
        Text("Выборка").font(.headline)
        AnalysisResultsTable(header: ["N", result.method == .sign ? "Медиана" : "Оценка медианы Уолша"],
                             rows: [[String(result.count), number(result.estimate)]])
        switch result.outcome {
        case .sign(let statistics):
            Text("Проверка гипотезы").font(.headline)
            AnalysisResultsTable(header: ["Ниже H₀", "Равно H₀", "Выше H₀", "p-value"],
                                 rows: [[String(statistics.below), String(statistics.equal),
                                         String(statistics.above), number(statistics.p)]])
            note(statistics.exact ? "Точный биномиальный тест" : "Нормальное приближение с поправкой на непрерывность")
        case .signedRanks(let statistics):
            Text("Проверка гипотезы").font(.headline)
            AnalysisResultsTable(header: ["N для теста", "W", "p-value"],
                                 rows: [[String(statistics.count), number(statistics.statistic), number(statistics.p)]])
            if statistics.p == nil { note("Все наблюдения равны проверяемой медиане.") }
        case .intervals(let intervals):
            Text("Доверительный интервал").font(.headline)
            AnalysisResultsTable(header: ["Нижняя граница", "Верхняя граница", "Достигнутое доверие", "Позиции"],
                                 rows: intervals.map { interval in
                let bounds = interval.bounds
                let positions = [interval.lowerRank, interval.upperRank].compactMap { $0 }
                return [number(bounds.lower), number(bounds.upper),
                        bounds.confidence.formatted(.percent.precision(.fractionLength(0...2))),
                        positions.isEmpty ? "—" : positions.map(String.init).joined(separator: " и ")]
            })
        }
        if result.missing > 0 { note("Пропущено наблюдений \(result.missing)") }
    }

    @ViewBuilder
    private func runs(_ result: OneSampleNonparametrics.RunsResult) -> some View {
        Text("Разбиение наблюдений").font(.headline)
        AnalysisResultsTable(header: ["N", "Порог K", "N ≤ K", "N > K"],
                             rows: [[String(result.above + result.atOrBelow), number(result.cutoff),
                                     String(result.atOrBelow), String(result.above)]])
        note(result.usesMean ? "Порог равен среднему выборки." : "Порог задан в настройках анализа.")
        Text("Проверка гипотезы").font(.headline)
        AnalysisResultsTable(header: ["Наблюдаемые серии", "Ожидаемые серии", "p-value"],
                             rows: [[String(result.observed), number(result.expected), number(result.p)]])
        if result.smallGroups {
            note("Для нормального приближения нужно не менее 11 наблюдений с каждой стороны порога.")
        }
        if result.p == nil { note("Разброс числа серий равен нулю.") }
    }

    private func note(_ text: String) -> some View {
        Text(text).font(.callout).foregroundStyle(.secondary)
    }

    private func number(_ value: Double?) -> String {
        guard let value else { return "—" }
        let format = FloatingPointFormatStyle<Double>.number.precision(.significantDigits(1...7))
        return value.formatted(value != 0 && abs(value) < 0.0001 ? format.notation(.scientific) : format)
    }
}
