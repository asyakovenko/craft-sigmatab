import SigmaCore
import SwiftUI

struct DiscriminantView: View {
    let result: DiscriminantAnalysis.Result
    let storeColumns: (([Column]) -> Void)?

    private enum Section: String, CaseIterable, Identifiable {
        case classification = "Классификация"
        case model = "Модель"
        case covariance = "Ковариации"
        case observations = "Наблюдения"
        case prediction = "Прогнозы"

        var id: Self { self }
    }

    @State private var section = Section.classification
    @State private var validated = false
    @State private var distribution = 0
    @State private var batch = 0
    @State private var page = 0
    private let pageSize = 20

    private var sections: [Section] {
        Section.allCases.filter {
            switch $0 {
            case .classification: true
            case .model, .observations: result.detail >= 2
            case .covariance: result.detail >= 3
            case .prediction: !result.predictions.isEmpty
            }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text(result.method == .linear ? "Линейная функция" : "Квадратичная функция")
                Text("Группы · \(result.grouping)")
            }
            .font(.callout)
            .foregroundStyle(.secondary)
            HStack {
                if sections.count > 1 {
                    Picker("Раздел результата", selection: $section) {
                        ForEach(sections) { Text($0.rawValue).tag($0) }
                    }.fixedSize()
                }
                Spacer()
                if let storeColumns {
                    Menu("Записать на исходный лист") {
                        Button("Предсказанные группы") { storeColumns([result.fitColumn()]) }
                        if result.crossValidation {
                            Button("Группы при перекрёстной проверке") { storeColumns([result.fitColumn(validated: true)]) }
                        }
                        if result.coefficients != nil {
                            Button("Коэффициенты линейной функции") { storeColumns(result.coefficientColumns()) }
                        }
                    }.fixedSize()
                }
            }
            switch section {
            case .classification:
                classification(validated: false)
                if result.crossValidation { classification(validated: true) }
            case .model: model
            case .covariance: covariance
            case .observations: observations
            case .prediction: predictions
            }
        }
        .onChange(of: section) { page = 0 }
        .onChange(of: validated) { page = 0 }
        .onChange(of: batch) { page = 0 }
    }

    private func classification(validated: Bool) -> some View {
        let counts = result.confusion(validated: validated)
        let total = counts.indices.map { column in counts.reduce(0) { $0 + $1[column] } }
        let correct = counts.indices.map { counts[$0][$0] }
        let sum = correct.reduce(0, +)
        let labels = result.groupLabels
        let header = ["Прогноз ↓ / факт →"] + labels
        var rows: [[String]] = counts.enumerated().map { [labels[$0]] + $1.map { String($0) } }
        rows.append(["Наблюдения"] + total.map { String($0) })
        rows.append(["Верно"] + correct.map { String($0) })
        rows.append(["Доля верных"] + counts.indices.map { percent(correct[$0], total[$0]) })
        return VStack(alignment: .leading, spacing: 8) {
            Text(validated ? "Перекрёстная проверка" : "Классификация обучающей выборки").font(.headline)
            Text("\(sum) из \(result.observations.count) · \(percent(sum, result.observations.count))")
                .font(.title3.weight(.semibold)).monospacedDigit()
            if !validated, result.rowCount > result.observations.count {
                Text("Исключено строк с пропусками · \(result.rowCount - result.observations.count)")
                    .font(.caption).foregroundStyle(.secondary)
            }
            AnalysisResultsTable(header: header, rows: rows)
        }
    }

    @ViewBuilder private var model: some View {
        let labels = result.groupLabels
        Text("Априорные вероятности").font(.headline)
        AnalysisResultsTable(header: labels, rows: [result.priors.map(number)])
        Text(result.method == .linear ? "Квадраты расстояний между центрами" : "Обобщённые квадраты расстояний").font(.headline)
        AnalysisResultsTable(header: ["Группа"] + labels,
                             rows: result.distances.enumerated().map { [labels[$0]] + $1.map(number) })
        if let coefficients = result.coefficients {
            Text("Линейная дискриминантная функция").font(.headline)
            let terms = ["Константа"] + result.predictors
            AnalysisResultsTable(header: ["Коэффициент"] + labels, rows: terms.indices.map { term in
                [terms[term]] + coefficients.map { number($0[term]) }
            })
        }
    }

    @ViewBuilder private var covariance: some View {
        let labels = ["Объединённая"] + result.groupLabels
        let summary = ([result.pooled] + result.distributions)[distribution]
        Picker("Выборка", selection: $distribution) {
            ForEach(labels.indices, id: \.self) { Text(labels[$0]).tag($0) }
        }.fixedSize()
        AnalysisResultsTable(header: ["Предиктор", "Среднее", "Ст. отклонение"], rows: result.predictors.indices.map { index in
            [result.predictors[index], number(summary.mean[index]), summary.deviations.map { number($0[index]) } ?? "—"]
        })
        if let values = summary.covariance {
            Text("Ковариационная матрица").font(.headline)
            AnalysisResultsTable(header: ["Предиктор"] + result.predictors,
                                 rows: values.enumerated().map { [result.predictors[$0]] + $1.map(number) })
        }
    }

    @ViewBuilder private var observations: some View {
        if result.crossValidation { Toggle("Перекрёстная проверка", isOn: $validated) }
        let labels = result.groupLabels
        let rows = result.observations.filter { row in
            let score = validated ? row.validated : row.fitted
            return result.detail == 4 || score?.group != row.actual
        }
        if rows.isEmpty {
            Text("Ошибок классификации нет.").foregroundStyle(.secondary)
        } else {
            AnalysisResultsTable(header: scoreHeader(["Строка", "Факт", "Прогноз"]), rows: pageRows(rows).map { row in
                let score = validated ? row.validated : row.fitted
                let marked = score?.group != row.actual ? " *" : ""
                return ["\(row.id)\(marked)", labels[row.actual]] + scoreValues(score, labels: labels)
            })
            pagination(rows.count)
        }
    }

    @ViewBuilder private var predictions: some View {
        let labels = result.groupLabels
        let rows = result.predictions[batch]
        if result.predictions.count > 1 {
            Picker("Набор", selection: $batch) {
                ForEach(result.predictions.indices, id: \.self) { Text("Набор \($0 + 1)").tag($0) }
            }.fixedSize()
        }
        AnalysisResultsTable(header: scoreHeader(["Строка", "Прогноз"]), rows: pageRows(rows).map {
            [String($0.id)] + scoreValues($0.score, labels: labels)
        })
        pagination(rows.count)
    }

    private func scoreHeader(_ prefix: [String]) -> [String] {
        let labels = result.groupLabels
        return prefix + labels.map { "d² · \($0)" } + labels.map { "P · \($0)" }
    }

    private func scoreValues(_ score: DiscriminantAnalysis.Score?, labels: [String]) -> [String] {
        guard let score else { return Array(repeating: "—", count: 1 + 2 * labels.count) }
        return [labels[score.group]] + score.distances.map(number) + score.probabilities.map(number)
    }

    private func pageRows<Row>(_ rows: [Row]) -> ArraySlice<Row> {
        rows.dropFirst(min(page * pageSize, rows.count)).prefix(pageSize)
    }

    @ViewBuilder private func pagination(_ count: Int) -> some View {
        if count > pageSize {
            HStack {
                Button("Назад") { page -= 1 }.disabled(page == 0)
                Text("\(page * pageSize + 1)–\(min((page + 1) * pageSize, count)) из \(count)")
                    .monospacedDigit().foregroundStyle(.secondary)
                Button("Далее") { page += 1 }.disabled((page + 1) * pageSize >= count)
            }
        }
    }

    private func percent(_ correct: Int, _ count: Int) -> String {
        (Double(correct) / Double(count)).formatted(.percent.precision(.fractionLength(1)))
    }

    private func number(_ value: Double) -> String {
        value.formatted(.number.grouping(.never).precision(.fractionLength(0...4)))
    }
}
