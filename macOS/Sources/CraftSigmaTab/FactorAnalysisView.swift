import Charts
import SigmaCore
import SwiftUI

struct FactorAnalysisView: View {
    private enum Section: String, Identifiable {
        case summary = "Итог"
        case initial = "До вращения"
        case coefficients = "Коэффициенты оценок"
        case iterations = "Итерации"
        case residual = "Остаточная матрица"
        case rotation = "Матрица вращения"
        case scree = "График осыпи"
        case scores = "График оценок"
        case loadings = "График нагрузок"
        case biplot = "Биплот"

        var id: Self { self }
    }

    let result: FactorAnalysis.Result
    let detail: Int
    let cutoff: Double?
    let store: (([Column]) -> Void)?
    @State private var section: Section
    @State private var sorted: Bool

    init(result: FactorAnalysis.Result, run: AnalysisRun, store: (([Column]) -> Void)?) {
        self.result = result
        self.store = store
        detail = run.factorDetail ?? 3
        cutoff = run.factorCutoff
        _sorted = State(initialValue: run.factorSorted ?? false)
        let pair = result.loadings.count > 1
        let hasScores = pair && !result.scores.isEmpty
        let selected: Section = switch run.factorPlot {
        case .scree where result.eigenvalues != nil: .scree
        case .scores where hasScores: .scores
        case .loadings where pair: .loadings
        case .biplot where hasScores: .biplot
        default: .summary
        }
        _section = State(initialValue: selected)
    }

    private var sections: [Section] {
        var sections: [Section] = [.summary]
        if result.rotationMatrix != nil { sections += [.initial, .rotation] }
        if detail >= 2, result.coefficients != nil { sections.append(.coefficients) }
        if detail >= 3, !result.iterations.isEmpty { sections.append(.iterations) }
        if result.residual != nil { sections.append(.residual) }
        if result.eigenvalues != nil { sections.append(.scree) }
        if result.loadings.count > 1 {
            sections.append(.loadings)
            if !result.scores.isEmpty { sections += [.scores, .biplot] }
        }
        return sections
    }

    private var outputs: [FactorAnalysis.Output] {
        var outputs: [FactorAnalysis.Output] = [.loadings]
        if result.coefficients != nil { outputs.append(.coefficients) }
        if !result.scores.isEmpty { outputs.append(.scores) }
        if result.eigenvalues != nil { outputs += [.eigenvalues, .eigenvectors] }
        if result.residual != nil { outputs.append(.residual) }
        if result.rotationMatrix != nil { outputs.append(.rotation) }
        return outputs
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text("\(result.usedInitialLoadings ? "Начальные нагрузки" : result.extraction.rawValue) · \(result.rotation.rawValue)")
                if result.rowCount > 0 {
                    Text("\(result.matrix.title) матрица · Полных строк: \(result.completeRows.count) из \(result.rowCount)")
                }
                if !result.iterations.isEmpty {
                    if !result.converged { Text("Критерий сходимости не достигнут.").foregroundStyle(.orange) }
                    if !result.boundary.isEmpty {
                        Text("Нижняя граница уникальной дисперсии · \(result.boundary.map { result.variables[$0] }.joined(separator: ", "))")
                    }
                    if result.loadings.count > (result.variables.count - 1) / 2 {
                        Text("Число факторов может давать неоднозначное решение.")
                    }
                }
            }
            .font(.callout)
            .foregroundStyle(.secondary)
            HStack {
                Picker("Раздел результата", selection: $section) {
                    ForEach(sections) { item in Text(item.rawValue).tag(item) }
                }
                .accessibilityLabel("Раздел факторного анализа")
                .fixedSize()
                Spacer()
                if let store {
                    Menu("Записать на исходный лист") {
                        ForEach(outputs, id: \.self) { output in
                            Button(output.rawValue) { store(result.columns(output)) }
                        }
                    }
                    .fixedSize()
                }
            }
            switch section {
            case .summary:
                if let total = result.totalProportion {
                    Text("Объяснено вариации — \(percent(total))").font(.headline)
                }
                Toggle("Сортировать по наибольшей нагрузке", isOn: $sorted)
                loadingTable(result.loadings, sorted: sorted)
            case .initial: loadingTable(result.initial, sorted: false)
            case .coefficients:
                matrixTable(result.coefficients ?? [], names: result.variables, headings: factorNames(result.loadings.count))
            case .iterations: iterationTable
            case .residual: matrixTable(result.residual ?? [], names: result.variables, headings: result.variables)
            case .rotation:
                let names = factorNames(result.loadings.count)
                matrixTable(result.rotationMatrix ?? [], names: names, headings: names)
            case .scree: scree
            case .scores: plot(loading: false, scores: true)
            case .loadings: plot(loading: true, scores: false)
            case .biplot: plot(loading: true, scores: true)
            }
        }
    }

    private func loadingTable(_ columns: [[Double]], sorted: Bool) -> some View {
        let width = min(columns.count, 24)
        let order = result.variables.indices.map { row in
            let factor = columns.indices.max { abs(columns[$0][row]) < abs(columns[$1][row]) } ?? 0
            return (row: row, factor: factor, magnitude: abs(columns[factor][row]))
        }
        let ordered = sorted ? order.sorted {
            if $0.factor != $1.factor { return $0.factor < $1.factor }
            if $0.magnitude != $1.magnitude { return $0.magnitude > $1.magnitude }
            return $0.row < $1.row
        } : order
        let headers = ["Переменная"] + factorNames(width) + ["Общность"]
        var rows = ordered.map { entry in
            [result.variables[entry.row]] + columns.prefix(width).map { column in
                let value = column[entry.row]
                return number(abs(value) < (cutoff ?? 0) ? 0 : value)
            } + [number(result.communalities[entry.row])]
        }
        let variances = columns.prefix(width).map { $0.reduce(0) { $0 + $1 * $1 } }
        rows.append(["Дисперсия"] + variances.map(number) + [number(result.communalities.reduce(0, +))])
        if let total = result.totalProportion, total > 0 {
            let denominator = result.communalities.reduce(0, +) / total
            rows.append(["Доля вариации"] + variances.map { percent($0 / denominator) } + [percent(total)])
        }
        return VStack(alignment: .leading, spacing: 8) {
            AnalysisResultsTable(header: headers, rows: rows)
            if width < columns.count {
                Text("Показаны первые \(width) факторов. Полная таблица доступна при записи на лист.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private func matrixTable(_ columns: [[Double]], names: [String], headings: [String]) -> some View {
        let width = min(columns.count, 24)
        let rows = names.enumerated().map { row, name in
            [name] + columns.prefix(width).map { number($0[row]) }
        }
        return VStack(alignment: .leading, spacing: 8) {
            AnalysisResultsTable(header: [""] + headings.prefix(width), rows: rows)
            if width < columns.count {
                Text("Показаны первые \(width) столбцов. Полная матрица доступна при записи на лист.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private var iterationTable: some View {
        AnalysisResultsTable(header: ["Итерация", "Целевая функция", "Макс. изменение", "Делений шага", "Гессиан"],
                             rows: result.iterations.enumerated().map { index, iteration in
            [String(index + 1), number(iteration.objective), number(iteration.change),
             String(iteration.halvings), index == 0 ? "—" : (iteration.exact ? "Точный" : "Приближённый")]
        })
    }

    private var scree: some View {
        let values = result.eigenvalues ?? []
        return Chart(values.indices, id: \.self) { index in
            LineMark(x: .value("Компонента", index + 1), y: .value("Собственное значение", values[index]))
            PointMark(x: .value("Компонента", index + 1), y: .value("Собственное значение", values[index]))
        }
        .chartXAxisLabel("Номер компоненты")
        .chartYAxisLabel("Собственное значение")
        .accessibilityLabel("График осыпи факторного анализа")
        .frame(height: 330)
    }

    private func plot(loading: Bool, scores: Bool) -> some View {
        let step = max(1, (result.completeRows.count + 1999) / 2000)
        let points = scores ? Array(stride(from: 0, to: result.completeRows.count, by: step)) : []
        let labels = loading ? Array(result.variables.indices) : []
        let maximum = loading && scores ? points.reduce(0.0) { max($0, abs(result.scores[0][$1]), abs(result.scores[1][$1])) } : 0
        let scale = maximum > 0 ? maximum : 1
        return VStack(alignment: .leading, spacing: 8) {
            Chart {
                RuleMark(x: .value("Начало", 0.0)).foregroundStyle(.secondary.opacity(0.4))
                RuleMark(y: .value("Начало", 0.0)).foregroundStyle(.secondary.opacity(0.4))
                ForEach(points, id: \.self) { index in
                    PointMark(x: .value("Фактор 1", result.scores[0][index]), y: .value("Фактор 2", result.scores[1][index]))
                        .symbolSize(23)
                        .accessibilityLabel("Строка \(result.completeRows[index])")
                }
                ForEach(labels, id: \.self) { index in
                    let x = scale * result.loadings[0][index], y = scale * result.loadings[1][index]
                    LineMark(x: .value("Фактор 1", 0.0), y: .value("Фактор 2", 0.0), series: .value("Переменная", index))
                        .foregroundStyle(.orange)
                    LineMark(x: .value("Фактор 1", x), y: .value("Фактор 2", y), series: .value("Переменная", index))
                        .foregroundStyle(.orange)
                    PointMark(x: .value("Фактор 1", x), y: .value("Фактор 2", y))
                        .foregroundStyle(.orange)
                        .symbolSize(16)
                        .annotation(position: index.isMultiple(of: 2) ? .top : .bottom) {
                            if labels.count <= 20 { Text(result.variables[index]).font(.caption2) }
                        }
                        .accessibilityLabel(result.variables[index])
                }
            }
            .chartXAxisLabel("Фактор 1")
            .chartYAxisLabel("Фактор 2")
            .accessibilityLabel(section.rawValue)
            .frame(height: 330)
            if loading && scores {
                Text("Оранжевые нагрузки масштабированы для отображения на осях оценок.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if scores, points.count < result.completeRows.count {
                Text("Показано \(points.count) из \(result.completeRows.count) наблюдений.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private func factorNames(_ count: Int) -> [String] { (1...count).map { "Фактор \($0)" } }
    private func number(_ value: Double) -> String { value.formatted(.number.precision(.significantDigits(1...7))) }
    private func percent(_ value: Double) -> String { value.formatted(.percent.precision(.fractionLength(2))) }
}
