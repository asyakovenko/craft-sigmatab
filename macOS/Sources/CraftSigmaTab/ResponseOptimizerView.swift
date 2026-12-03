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

    let models: [PredictionFit]
    var includeAll = false
    let selected: String
    let worksheet: Worksheet
    var design: OverlaidContour.Family? = nil
    var optimizeMixture: (([ResponseOptimizer.Target]) throws -> Void)? = nil
    var busy = false
    let addResult: (AnalysisRun) -> Void

    @State private var objectives: [String: Objective] = [:]
    @State private var limits: [String: Limits] = [:]
    @State private var confidence = "95"
    @State private var predictionInterval = PredictionIntervalKind.twoSided
    @State private var error: String?

    private var active: [PredictionFit] {
        models.filter { objectives[$0.responseIdentity.name]?.included ?? (includeAll || $0.responseIdentity.name == selected) }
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
                ForEach(Array(models.enumerated()), id: \.offset) { _, model in
                    objectiveRow(model)
                }
            }
            if optimizeMixture == nil && !predictors.isEmpty {
                let defaults = design == nil ? nil : try? ResponseOptimizer.factorialSettings(
                    models: active, in: worksheet, screening: design == .definitiveScreening)
                Grid(alignment: .leading, horizontalSpacing: 9, verticalSpacing: 8) {
                    GridRow {
                        Text("Фактор").font(.caption)
                        Text("От").font(.caption)
                        Text("До").font(.caption)
                    }
                    ForEach(predictors) { factor in
                        factorRow(factor, domain: defaults?.factors.first(where: { $0.id == factor.id })?.domain,
                                  covariate: defaults?.covariates.contains(factor.id) == true)
                    }
                }
                Text("Чтобы зафиксировать непрерывный фактор, задайте одинаковые границы.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if design == .definitiveScreening {
                DisclosureGroup("Интервалы прогноза") {
                    HStack {
                        TextField("Доверительный уровень, %", text: $confidence).frame(maxWidth: 220)
                        Picker("Тип интервала", selection: $predictionInterval) {
                            Text("Двусторонний").tag(PredictionIntervalKind.twoSided)
                            Text("Нижняя граница").tag(PredictionIntervalKind.lower)
                            Text("Верхняя граница").tag(PredictionIntervalKind.upper)
                        }
                    }
                }
            }
            Button("Найти решение", action: optimize).buttonStyle(.borderedProminent)
                .disabled(active.isEmpty || busy)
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

    private func defaultObjective(_ model: PredictionFit) -> Objective {
        let name = model.responseIdentity.name
        let included = includeAll || name == selected
        if case .generalized(.binary) = model { return Objective(included: included, low: "0", target: "1", high: "1") }
        var (low, high) = observed(worksheet.columns.first { $0.name == name }) ?? (0, 1)
        if low == high {
            let margin = max(1, abs(low) * 0.05)
            low -= margin
            high += margin
        }
        return Objective(included: included, low: String(low), target: String(high), high: String(high))
    }

    private func objectiveRow(_ model: PredictionFit) -> some View {
        let id = model.responseIdentity.name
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

    private func defaultLimits(_ id: String, domain: ResponseOptimizer.Factor.Domain?) -> Limits {
        if case .range(let low, let high) = domain { return Limits(low: String(low), high: String(high)) }
        let pair = observed(worksheet.columns.first { $0.id == id })
        return Limits(low: pair.map { String($0.0) } ?? "", high: pair.map { String($0.1) } ?? "")
    }

    private func availableLevels(_ factor: RegressionPredictor) -> [Cell] {
        let peers = active.flatMap(\.predictors).filter { $0.id == factor.id }
        return factor.levels.filter { value in peers.allSatisfy { $0.levels.contains(value) } }
    }

    private func factorRow(_ factor: RegressionPredictor, domain: ResponseOptimizer.Factor.Domain?, covariate: Bool) -> some View {
        let settings = Binding(get: { limits[factor.id] ?? defaultLimits(factor.id, domain: domain) }, set: { limits[factor.id] = $0 })
        return GridRow {
            Text(factor.name)
            if factor.isCategorical {
                Picker(factor.name, selection: settings.level) {
                    Text("Все уровни").tag(Cell.missing)
                    ForEach(availableLevels(factor), id: \.self) { Text($0.text).tag($0) }
                }
                .labelsHidden()
                .gridCellColumns(2)
            } else if covariate {
                field("Фиксированное значение · \(factor.name)", settings.low)
                Text("Ковариата").font(.caption).foregroundStyle(.secondary)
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
                let name = model.responseIdentity.name
                let row = objectives[name] ?? defaultObjective(model)
                return try ResponseOptimizer.Target(model: model, goal: row.goal,
                    lower: row.goal == .minimize ? nil : number(row.low, "Нижняя · \(name)"),
                    target: number(row.target, "Цель · \(name)"),
                    upper: row.goal == .maximize ? nil : number(row.high, "Верхняя · \(name)"),
                    weight: number(row.weight, "Вес · \(name)"), importance: number(row.importance, "Важность · \(name)"))
            }
            if let optimizeMixture {
                try optimizeMixture(targets)
                error = nil
                return
            }
            let defaults = design == nil ? nil : try ResponseOptimizer.factorialSettings(
                models: active, in: worksheet, screening: design == .definitiveScreening)
            let factors = try predictors.map { factor in
                let original = defaults?.factors.first { $0.id == factor.id }?.domain
                let row = limits[factor.id] ?? defaultLimits(factor.id, domain: original)
                let domain: ResponseOptimizer.Factor.Domain
                if factor.isCategorical {
                    domain = .levels(row.level == .missing ? availableLevels(factor) : [row.level])
                } else {
                    let low = try number(row.low, "От · \(factor.name)")
                    let high = try defaults?.covariates.contains(factor.id) == true ? low : number(row.high, "До · \(factor.name)")
                    domain = .range(low, high)
                }
                return ResponseOptimizer.Factor(id: factor.id, name: factor.name, domain: domain)
            }
            let level = design == .definitiveScreening ? try number(confidence, "Доверительный уровень") / 100
                : (design == .factorial ? 0.95 : nil)
            let result = try ResponseOptimizer.optimize(targets: targets, factors: factors, confidence: level,
                interval: design == .definitiveScreening ? predictionInterval : nil, factorial: design == .factorial)
            error = nil
            addResult(result.report(in: worksheet))
        } catch {
            self.error = error.localizedDescription
        }
    }
}

struct RegressionOptimizerWindow: View {
    @Bindable var workspace: Workspace
    var family: FactorialEffectsPlot.RegressionFamily? = nil
    let windowID: String
    @Environment(\.dismissWindow) private var dismissWindow
    @State private var binary = false

    var body: some View {
        ScrollView {
            if let sheet = workspace.activeSheet {
                let available = candidates(sheet)
                let continuous = available.filter { if case .linear = $0 { true } else { false } }
                let probabilities = available.filter { if case .generalized(.binary) = $0 { true } else { false } }
                let mixed = (family == nil || family == .definitiveScreening) && !continuous.isEmpty && !probabilities.isEmpty
                let models = mixed ? (binary ? probabilities : continuous) : available
                if let first = models.first {
                    if mixed {
                        Picker("Тип отклика", selection: $binary) {
                            Text("Числовой").tag(false)
                            Text("Бинарный").tag(true)
                        }
                    }
                    let design: OverlaidContour.Family? = family == nil ? .factorial
                        : family == .definitiveScreening ? .definitiveScreening : nil
                    ResponseOptimizerForm(models: models, includeAll: true, selected: first.responseIdentity.name,
                                          worksheet: sheet, design: design) { report in
                        guard workspace.commitEditing(), workspace.activeSheet?.dataRevision == sheet.dataRevision else { return }
                        workspace.addResult(report)
                        dismissWindow(id: windowID)
                    }
                    .id(binary)
                } else {
                    Text(family == .generalLinear ? "Подгоните общую линейную модель без вложенных факторов на активном листе."
                         : family == nil ? "Выполните анализ факторного плана на активном листе."
                         : family == .definitiveScreening ? "Подгоните модель отсеивающего плана на активном листе."
                         : "Подгоните модель выбранного типа на активном листе.")
                }
            }
        }
        .padding(18)
        .frame(minWidth: 690, minHeight: 330)
    }

    private func candidates(_ sheet: Worksheet) -> [PredictionFit] {
        var seen = Set<String>()
        return (workspace.project?.runs ?? []).reversed().compactMap { run in
            let model = if family == .definitiveScreening {
                OverlaidContour.responseDesignModel(in: run, sheet: sheet, family: .definitiveScreening)
            } else {
                family == nil ? run.factorialGraphModel : family?.model(in: run)
            }
            guard run.worksheetID == sheet.id, run.worksheetRevision == sheet.dataRevision,
                  let fit = model,
                  seen.insert(fit.responseIdentity.id ?? fit.responseIdentity.name).inserted,
                  fit.predictors.allSatisfy({ $0.nested == nil }) else { return nil }
            return fit
        }
    }
}

struct MixtureOptimizerWindow: View {
    @Bindable var workspace: Workspace
    @Environment(\.dismiss) private var dismiss
    @State private var total = ""
    @State private var storeIn = ""
    @State private var submitted = false

    var body: some View {
        ScrollView {
            if let sheet = workspace.activeSheet {
                let fits = MixtureTrace.available(in: workspace.project?.runs ?? [], sheet: sheet)
                if let first = fits.first {
                    VStack(alignment: .leading, spacing: 12) {
                        if fits.contains(where: { $0.amountID != nil }) {
                            TextField("Количество смеси", text: $total, prompt: Text("По плану"))
                        }
                        TextField("Сохранить желательность в столбец", text: $storeIn, prompt: Text("Например C12"))
                        ResponseOptimizerForm(models: fits.map { .linear($0.model, errorDF: nil) },
                                              includeAll: fits.count <= 10, selected: first.model.response, worksheet: sheet,
                                              optimizeMixture: { try run($0) }, busy: workspace.sessionTask != nil,
                                              addResult: workspace.addResult)
                        if submitted, let message = workspace.sessionIssue ?? workspace.error {
                            Text(message).foregroundStyle(.red)
                        }
                    }
                } else {
                    Text("Сначала выполните анализ смеси на этом листе.")
                }
            }
        }
        .padding(18)
        .frame(minWidth: 700, minHeight: 350)
        .onChange(of: workspace.sessionTask == nil) { _, finished in
            if submitted && finished && workspace.sessionIssue == nil && workspace.error == nil { dismiss() }
        }
    }

    private func run(_ targets: [ResponseOptimizer.Target]) throws {
        guard workspace.commitEditing(), !targets.isEmpty else { return }
        let ids = targets.compactMap(\.model.responseIdentity.id)
        guard ids.count == targets.count, ids.count <= 10 else {
            throw SigmaError.invalid("Выберите от одного до десяти откликов смеси.")
        }
        let goals = targets.map { target in
            switch target.goal {
            case .minimize: "1"
            case .target: "2"
            case .maximize: "3"
            }
        }
        func arguments(_ list: [Double]) -> String { list.map { String($0) }.joined(separator: " ") }
        var lines = ["MROPT " + ids.joined(separator: " "), "GOAL " + goals.joined(separator: " "),
                     "MINACCEPT " + arguments(targets.map { $0.lower ?? $0.target }),
                     "MAXACCEPT " + arguments(targets.map { $0.upper ?? $0.target }),
                     "TARGET " + arguments(targets.map(\.target)), "UTWEIGHTS " + arguments(targets.map(\.weight)),
                     "IMPORTANCE " + arguments(targets.map(\.importance)), "OPTIPLOT"]
        let merged = total.trimmingCharacters(in: .whitespacesAndNewlines)
        if !merged.isEmpty {
            let amounts = merged.split(whereSeparator: \.isWhitespace).compactMap { Double($0.replacingOccurrences(of: ",", with: ".")) }
            guard amounts.count == merged.split(whereSeparator: \.isWhitespace).count,
                  amounts.allSatisfy({ $0.isFinite && $0 > 0 }) else {
                throw SigmaError.invalid("Укажите положительное количество смеси.")
            }
            lines.append("TOTAL " + arguments(amounts))
        }
        let destination = storeIn.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        if !destination.isEmpty {
            guard destination.first == "C", let number = Int(destination.dropFirst()), (1...2_048).contains(number) else {
                throw SigmaError.invalid("Укажите столбец от C1 до C2048.")
            }
            lines.append("DSTORE C" + String(number))
        }
        submitted = true
        workspace.runSession(lines.joined(separator: ";\n") + ".", action: "Оптимизация откликов смеси")
    }
}

struct ResponseOptimizerResultView: View {
    let result: ResponseOptimizer.Result
    @State private var settings: [Cell] = []
    @State private var factorIndex: Int
    @State private var measure: ResponseOptimizer.ProfileMeasure = .composite

    init(result: ResponseOptimizer.Result) {
        self.result = result
        let firstVariable = result.factors.firstIndex { factor in
            switch factor.domain {
            case .range(let low, let high): low < high
            case .levels(let values): values.count > 1
            }
        }
        _factorIndex = State(initialValue: firstVariable ?? 0)
    }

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
                    if let coordinated = result.adjustedSettings(index, to: newValue, from: current) {
                        settings = coordinated
                    }
                })
                switch result.discreteFactorLevels(index).map(ResponseOptimizer.Factor.Domain.levels) ?? factor.domain {
                case .range(let low, let high) where low < high:
                    HStack {
                        Slider(value: Binding(get: { value.number ?? low }, set: { selection.wrappedValue = .number($0) }),
                               in: low...high) {
                            Text(factor.name)
                        }
                        .accessibilityLabel(factor.name)
                        TextField(factor.name, value: Binding(
                            get: { rangeSetting(value.number ?? low, low: low, high: high) },
                            set: { if $0.isFinite { selection.wrappedValue = .number(min(high, max(low, $0))) } }
                        ), format: .number.grouping(.never).precision(.significantDigits(1...8)))
                        .labelsHidden()
                        .accessibilityLabel("Значение " + factor.name)
                        .multilineTextAlignment(.trailing)
                        .monospacedDigit().frame(width: 96)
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
                Text("Совокупная желательность " + format(solution.desirability))
                    .font(.headline).monospacedDigit()
                if solution.desirability == 0 {
                    Text("В этой точке хотя бы один отклик выходит за заданные пределы.")
                        .foregroundStyle(.secondary)
                }
                predictions(solution)
            } else {
                Text("Для этих настроек невозможно вычислить все отклики.").foregroundStyle(.secondary)
            }
            DisclosureGroup("Параметры откликов") {
                AnalysisResultsTable(header: ["Отклик", "Задача", "Нижняя", "Цель", "Верхняя", "Вес", "Важность"],
                                     rows: result.targets.map { row in
                    [row.response, row.goal.rawValue, row.lower.map(format) ?? "—", format(row.target),
                     row.upper.map(format) ?? "—", format(row.weight), format(row.importance)]
                })
            }
            if result.factors.indices.contains(factorIndex) {
                profile
            }
        }
    }

    private func predictions(_ solution: ResponseOptimizer.Solution) -> some View {
        let hasPredictionIntervals = solution.responses.contains {
            $0.interval != nil || $0.estimate?.predictionLower != nil || $0.estimate?.predictionUpper != nil
        }
        var header = ["Отклик", "Прогноз", "Желательность", "SE прогноза", "ДИ среднего"]
        if hasPredictionIntervals { header.append("ПИ наблюдения") }
        let rows = solution.responses.map { response in
            var row = [response.name, format(response.value), format(response.desirability),
                       (response.estimate?.standardError ?? response.interval?.standardError).map(format) ?? "—",
                       interval(response.estimate?.lower ?? response.interval?.meanLower,
                                response.estimate?.upper ?? response.interval?.meanUpper)]
            if hasPredictionIntervals {
                row.append(interval(response.estimate?.predictionLower ?? response.interval?.predictionLower,
                                    response.estimate?.predictionUpper ?? response.interval?.predictionUpper))
            }
            return row
        }
        return AnalysisResultsTable(header: header, rows: rows)
    }

    private func rangeSetting(_ value: Double, low: Double, high: Double) -> Double {
        let tolerance = max(1, abs(low), abs(high)) * 4 * Double.ulpOfOne
        return [low, high].first { abs(value - $0) <= tolerance } ?? value
    }

    private var profile: some View {
        let factor = result.factors[factorIndex]
        let points = result.profile(for: factorIndex, at: current, measure: measure)
        let label: String
        let domain: ClosedRange<Double>
        if case .fitted = measure {
            label = "Прогноз"
            let values = points.compactMap(\.1)
            let low = values.min() ?? 0, high = values.max() ?? 1
            let padding = low == high ? max(1, abs(low) * 0.05) : 0
            domain = (low - padding)...(high + padding)
        } else {
            label = "Желательность"
            domain = 0...1
        }
        let chart = Chart {
            switch factor.domain {
            case .range:
                ForEach(points.indices, id: \.self) { index in
                    if let number = points[index].0.number, let value = points[index].1 {
                        LineMark(x: .value(factor.name, number), y: .value(label, value))
                    }
                }
                if let number = current[factorIndex].number {
                    RuleMark(x: .value(factor.name, number)).foregroundStyle(.secondary)
                }
            case .levels:
                ForEach(points.indices, id: \.self) { index in
                    if let value = points[index].1 {
                        if case .fitted = measure {
                            PointMark(x: .value(factor.name, points[index].0.text), y: .value(label, value))
                                .opacity(points[index].0 == current[factorIndex] ? 1 : 0.55)
                        } else {
                            BarMark(x: .value(factor.name, points[index].0.text), y: .value(label, value))
                                .opacity(points[index].0 == current[factorIndex] ? 1 : 0.55)
                        }
                    }
                }
            }
        }
        .chartYScale(domain: domain)
        .chartYAxisLabel(label)
        .frame(height: 180)
        return VStack(alignment: .leading) {
            Picker("Фактор в профиле", selection: $factorIndex) {
                ForEach(result.factors.indices, id: \.self) { Text(result.factors[$0].name).tag($0) }
            }
            Picker("Показатель профиля", selection: $measure) {
                Text("Совокупная желательность").tag(ResponseOptimizer.ProfileMeasure.composite)
                ForEach(result.targets.indices, id: \.self) { index in
                    let name = result.targets[index].response
                    Text("Прогноз · " + name).tag(ResponseOptimizer.ProfileMeasure.fitted(index))
                    Text("Желательность · " + name).tag(ResponseOptimizer.ProfileMeasure.individual(index))
                }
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

    private func interval(_ low: Double?, _ high: Double?) -> String {
        if let low, let high { return "\(format(low)) … \(format(high))" }
        if let low { return "≥ " + format(low) }
        if let high { return "≤ " + format(high) }
        return "—"
    }
}
