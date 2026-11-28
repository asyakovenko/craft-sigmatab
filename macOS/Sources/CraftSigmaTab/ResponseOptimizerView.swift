import Charts
import SwiftUI
import SigmaCore

struct ResponseOptimizerForm: View {
    private struct Objective {
        var included: Bool
        var goal = ResponseOptimizer.Goal.maximize
        var low: String
        var target: String
        var high: String
        var weight = "1"
        var importance = "1"
    }

    private struct Limits {
        var low: String
        var high: String
        var level: Cell = .missing
    }

    let models: [LinearRegressionModel]
    let selected: String
    let worksheet: Worksheet
    let addResult: (AnalysisRun) -> Void

    @State private var objectives: [String: Objective] = [:]
    @State private var limits: [String: Limits] = [:]
    @State private var error: String?

    private var active: [LinearRegressionModel] {
        models.filter { objectives[$0.response]?.included ?? ($0.response == selected) }
    }

    private var predictors: [RegressionPredictor] {
        var seen = Set<String>()
        return active.flatMap(\.predictors).filter { seen.insert($0.id).inserted }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Grid(alignment: .leading, horizontalSpacing: 9, verticalSpacing: 8) {
                GridRow {
                    ForEach(["Отклик", "Задача", "Нижняя", "Цель", "Верхняя", "Вес", "Важность"], id: \.self) {
                        Text($0).font(.caption)
                    }
                }
                ForEach(models, id: \.response) { model in
                    objectiveRow(model)
                }
            }
            if !predictors.isEmpty {
                Grid(alignment: .leading, horizontalSpacing: 9, verticalSpacing: 8) {
                    GridRow {
                        Text("Фактор").font(.caption)
                        Text("От").font(.caption)
                        Text("До").font(.caption)
                    }
                    ForEach(predictors) { factor in factorRow(factor) }
                }
                Text("Чтобы зафиксировать непрерывный фактор, задайте одинаковые границы.")
                    .font(.caption).foregroundStyle(.secondary)
                Button("Найти решение", action: optimize).buttonStyle(.borderedProminent)
            }
            if let error { Text(error).foregroundStyle(.red).font(.callout) }
        }
        .padding(12)
        .background(.quaternary.opacity(0.32), in: RoundedRectangle(cornerRadius: 10))
    }

    private func observed(_ column: Column?) -> (Double, Double)? {
        let values = column?.values.compactMap(\.number).filter(\.isFinite) ?? []
        guard let min = values.min(), let max = values.max() else { return nil }
        return (min, max)
    }

    private func defaultObjective(_ model: LinearRegressionModel) -> Objective {
        var (low, high) = observed(worksheet.columns.first { $0.name == model.response }) ?? (0, 1)
        if low == high {
            let margin = max(1, abs(low) * 0.05)
            low -= margin
            high += margin
        }
        return Objective(included: model.response == selected, low: String(low), target: String(high), high: String(high))
    }

    private func objectiveRow(_ model: LinearRegressionModel) -> some View {
        let id = model.response
        let settings = Binding(get: { objectives[id] ?? defaultObjective(model) }, set: { objectives[id] = $0 })
        return GridRow {
            Toggle(id, isOn: settings.included).fixedSize()
            Group {
                Picker("Задача · \(id)", selection: settings.goal) {
                    ForEach(ResponseOptimizer.Goal.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                .labelsHidden()
                .fixedSize()
                .onChange(of: settings.wrappedValue.goal) { _, goal in
                    let initial = defaultObjective(model)
                    let center = (Double(initial.low) ?? 0) / 2 + (Double(initial.high) ?? 1) / 2
                    settings.target.wrappedValue = goal == .minimize ? initial.low : goal == .maximize ? initial.high : String(center)
                }
                field("Нижняя · \(id)", settings.low).disabled(settings.wrappedValue.goal == .minimize)
                field("Цель · \(id)", settings.target)
                field("Верхняя · \(id)", settings.high).disabled(settings.wrappedValue.goal == .maximize)
                field("Вес · \(id)", settings.weight)
                field("Важность · \(id)", settings.importance)
            }
            .disabled(!settings.wrappedValue.included)
        }
    }

    private func field(_ label: String, _ text: Binding<String>) -> some View {
        TextField(label, text: text)
            .labelsHidden()
            .accessibilityLabel(label)
            .frame(minWidth: 40, maxWidth: 90)
    }

    private func defaultLimits(_ id: String) -> Limits {
        let pair = observed(worksheet.columns.first { $0.id == id })
        return Limits(low: pair.map { String($0.0) } ?? "", high: pair.map { String($0.1) } ?? "")
    }

    private func availableLevels(_ factor: RegressionPredictor) -> [Cell] {
        let peers = active.flatMap(\.predictors).filter { $0.id == factor.id }
        return factor.levels.filter { value in peers.allSatisfy { $0.levels.contains(value) } }
    }

    private func factorRow(_ factor: RegressionPredictor) -> some View {
        let settings = Binding(get: { limits[factor.id] ?? defaultLimits(factor.id) }, set: { limits[factor.id] = $0 })
        return GridRow {
            Text(factor.name)
            if factor.isCategorical {
                Picker(factor.name, selection: settings.level) {
                    Text("Все уровни").tag(Cell.missing)
                    ForEach(availableLevels(factor), id: \.self) { Text($0.text).tag($0) }
                }
                .labelsHidden()
                .gridCellColumns(2)
            } else {
                field("От · \(factor.name)", settings.low)
                field("До · \(factor.name)", settings.high)
            }
        }
    }

    private func optimize() {
        do {
            func number(_ value: String, _ label: String) throws -> Double {
                let text = value.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: ",", with: ".")
                guard let result = Double(text), result.isFinite else {
                    throw SigmaError.invalid("Укажите число для «\(label)».")
                }
                return result
            }
            let targets = try active.map { model in
                let row = objectives[model.response] ?? defaultObjective(model)
                let name = model.response
                return try ResponseOptimizer.Target(model: model, goal: row.goal,
                    lower: row.goal == .minimize ? nil : number(row.low, "Нижняя · \(name)"),
                    target: number(row.target, "Цель · \(name)"),
                    upper: row.goal == .maximize ? nil : number(row.high, "Верхняя · \(name)"),
                    weight: number(row.weight, "Вес · \(name)"), importance: number(row.importance, "Важность · \(name)"))
            }
            let factors = try predictors.map { factor in
                let row = limits[factor.id] ?? defaultLimits(factor.id)
                let domain: ResponseOptimizer.Factor.Domain
                if factor.isCategorical {
                    domain = .levels(row.level == .missing ? availableLevels(factor) : [row.level])
                } else {
                    domain = try .range(number(row.low, "От · \(factor.name)"), number(row.high, "До · \(factor.name)"))
                }
                return ResponseOptimizer.Factor(id: factor.id, name: factor.name, domain: domain)
            }
            let result = try ResponseOptimizer.optimize(targets: targets, factors: factors)
            error = nil
            addResult(result.report(in: worksheet))
        } catch {
            self.error = error.localizedDescription
        }
    }
}

struct ResponseOptimizerResultView: View {
    let result: ResponseOptimizer.Result
    @State private var settings: [Cell] = []
    @State private var factorIndex = 0

    private var current: [Cell] { settings.isEmpty ? result.optimum.settings : settings }
    private var solution: ResponseOptimizer.Solution? {
        if current == result.optimum.settings { return result.optimum }
        return try? result.evaluate(current)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Сочетание факторов").font(.headline)
            ForEach(result.factors.indices, id: \.self) { index in
                let factor = result.factors[index]
                let value = current[index]
                let selection = Binding(get: { current[index] }, set: { newValue in
                    settings = current
                    settings[index] = newValue
                })
                switch factor.domain {
                case .range(let low, let high) where low < high:
                    HStack {
                        Slider(value: Binding(get: { value.number ?? low }, set: { selection.wrappedValue = .number($0) }),
                               in: low...high) {
                            Text(factor.name)
                        }
                        .accessibilityLabel(factor.name)
                        Text(value.text).monospacedDigit().frame(minWidth: 80, alignment: .trailing)
                    }
                case .levels(let levels) where levels.count > 1:
                    Picker(factor.name, selection: selection) {
                        ForEach(levels, id: \.self) { Text($0.text).tag($0) }
                    }
                default:
                    LabeledContent(factor.name, value: value.text)
                }
            }
            if current != result.optimum.settings {
                Button("Вернуть найденное решение") { settings = [] }
            }
            if let solution {
                LabeledContent("Совокупная желательность", value: format(solution.desirability))
                    .font(.headline).monospacedDigit()
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("Совокупная желательность")
                    .accessibilityValue(format(solution.desirability))
                if solution.desirability == 0 {
                    Text("В этой точке хотя бы один отклик выходит за заданные пределы.")
                        .foregroundStyle(.secondary)
                }
                AnalysisResultsTable(header: ["Отклик", "Прогноз", "Желательность", "ДИ среднего", "ПИ наблюдения"],
                                     rows: solution.responses.map { row in
                    [row.name, format(row.value), format(row.desirability),
                     row.interval.map { interval($0.meanLower, $0.meanUpper) } ?? "—",
                     row.interval.map { interval($0.predictionLower, $0.predictionUpper) } ?? "—"]
                })
            } else {
                Text("Для этих настроек невозможно вычислить все отклики.").foregroundStyle(.secondary)
            }
            DisclosureGroup("Параметры откликов") {
                AnalysisResultsTable(header: ["Отклик", "Задача", "Нижняя", "Цель", "Верхняя", "Вес", "Важность"],
                                     rows: result.targets.map { row in
                    [row.model.response, row.goal.rawValue, row.lower.map(format) ?? "—", format(row.target),
                     row.upper.map(format) ?? "—", format(row.weight), format(row.importance)]
                })
            }
            if result.factors.indices.contains(factorIndex) {
                profile
            }
        }
    }

    private var profile: some View {
        let factor = result.factors[factorIndex]
        let points = result.profile(for: factorIndex, at: current)
        let chart = Chart {
            switch factor.domain {
            case .range:
                ForEach(points.indices, id: \.self) { index in
                    if let number = points[index].0.number, let value = points[index].1 {
                        LineMark(x: .value(factor.name, number), y: .value("Желательность", value))
                    }
                }
                if let number = current[factorIndex].number {
                    RuleMark(x: .value(factor.name, number)).foregroundStyle(.secondary)
                }
            case .levels:
                ForEach(points.indices, id: \.self) { index in
                    if let value = points[index].1 {
                        BarMark(x: .value(factor.name, points[index].0.text), y: .value("Желательность", value))
                            .opacity(points[index].0 == current[factorIndex] ? 1 : 0.55)
                    }
                }
            }
        }
        .chartYScale(domain: 0...1)
        .chartYAxisLabel("Желательность")
        .frame(height: 180)
        return VStack(alignment: .leading) {
            Picker("Профиль желательности", selection: $factorIndex) {
                ForEach(result.factors.indices, id: \.self) { Text(result.factors[$0].name).tag($0) }
            }
            if case .range(let low, let high) = factor.domain, low < high {
                chart.chartXScale(domain: low...high)
            } else {
                chart
            }
        }
    }

    private func format(_ value: Double) -> String {
        value.formatted(.number.precision(.significantDigits(1...8)))
    }

    private func interval(_ low: Double, _ high: Double) -> String {
        "\(format(low)) … \(format(high))"
    }
}
