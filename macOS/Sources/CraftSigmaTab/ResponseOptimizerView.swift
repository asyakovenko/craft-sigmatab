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
                let defaults = design.flatMap { family in
                    try? ResponseOptimizer.factorialSettings(models: active, in: worksheet, family: family)
                }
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
            let defaults = try design.map { family in
                try ResponseOptimizer.factorialSettings(models: active, in: worksheet, family: family)
            }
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
                let mixed = (family == nil || family?.isResponseDesign == true) && !continuous.isEmpty && !probabilities.isEmpty
                let models = mixed ? (binary ? probabilities : continuous) : available
                if let first = models.first {
                    if mixed {
                        Picker("Тип отклика", selection: $binary) {
                            Text("Числовой").tag(false)
                            Text("Бинарный").tag(true)
                        }
                    }
                    let design: OverlaidContour.Family? = family == nil ? .factorial
                        : family == .definitiveScreening ? .definitiveScreening
                        : family == .responseSurface ? .responseSurface : nil
                    ResponseOptimizerForm(models: models, includeAll: true, selected: first.responseIdentity.name,
                                          worksheet: sheet, design: design) { report in
                        guard workspace.commitEditing(), workspace.activeSheet?.dataRevision == sheet.dataRevision else { return }
                        workspace.addResult(report)
                        dismissWindow(id: windowID)
                    }
                    .id(binary)
                } else {
                    Text(family == .generalLinear ? "Подгоните общую линейную модель без вложенных факторов на активном листе."
                         : family == .responseSurface ? "Выполните анализ поверхности отклика на активном листе."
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
        if family == .responseSurface {
            return ResponseOptimizer.responseSurfaceModels(in: workspace.project?.runs ?? [], sheet: sheet)
        }
        var seen = Set<String>()
        return (workspace.project?.runs ?? []).reversed().compactMap { run in
            let model = if family == .definitiveScreening {
                OverlaidContour.responseDesignModel(in: run, sheet: sheet, family: .definitiveScreening)
            } else {
                family == nil ? run.factorialGraphModel : family?.model(in: run)
            }
            guard run.worksheetID == sheet.id, run.worksheetRevision == sheet.dataRevision,
                  let fit = model,
                  family != .linear || OverlaidContour.family(of: fit, from: run) == .linear,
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
            OptimizerProfileChart(factor: factor, setting: current[factorIndex], points: points, measure: measure)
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

private struct OptimizerProfileChart: View {
    let factor: ResponseOptimizer.Factor
    let setting: Cell
    let points: [(Cell, Double?)]
    let measure: ResponseOptimizer.ProfileMeasure
    var moveSetting: ((Double) -> Void)? = nil
    var onEditingChanged: ((Bool) -> Void)? = nil
    var compact = false
    var reference: Double? = nil
    var sharedDomain: ClosedRange<Double>? = nil

    var body: some View {
        let fitted = if case .fitted = measure { true } else { false }
        let label = fitted ? "Прогноз" : "Желательность"
        let values = points.compactMap(\.1)
        let low = values.min() ?? 0
        let high = values.max() ?? 1
        let padding = low == high ? max(1, abs(low) * 0.05) : 0
        let domain = fitted ? (low - padding)...(high + padding) : 0...1
        let chart = Chart {
            if let reference {
                RuleMark(y: .value(label, reference)).foregroundStyle(.secondary)
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
            }
            switch factor.domain {
            case .range:
                ForEach(points.indices, id: \.self) { index in
                    if let number = points[index].0.number, let value = points[index].1 {
                        if points.count == 1 {
                            PointMark(x: .value(factor.name, number), y: .value(label, value))
                        } else {
                            LineMark(x: .value(factor.name, number), y: .value(label, value))
                        }
                    }
                }
                if let number = setting.number {
                    RuleMark(x: .value(factor.name, number)).foregroundStyle(.secondary)
                }
            case .levels:
                ForEach(points.indices, id: \.self) { index in
                    if let value = points[index].1 {
                        if fitted {
                            PointMark(x: .value(factor.name, points[index].0.text), y: .value(label, value))
                                .opacity(points[index].0 == setting ? 1 : 0.55)
                        } else {
                            BarMark(x: .value(factor.name, points[index].0.text), y: .value(label, value))
                                .opacity(points[index].0 == setting ? 1 : 0.55)
                        }
                    }
                }
            }
        }
        .chartYScale(domain: sharedDomain ?? domain)
        .chartXAxis(compact ? .hidden : .automatic)
        .chartYAxis(compact ? .hidden : .automatic)
        .chartYAxisLabel(compact ? "" : label)
        .frame(height: compact ? 76 : 180)
        if case .range(let low, let high) = factor.domain, low < high {
            chart.chartXScale(domain: low...high)
                .chartOverlay { proxy in
                    if setting.number != nil, let moveSetting {
                        GeometryReader { geometry in
                            if let anchor = proxy.plotFrame {
                                let plot = geometry[anchor]
                                OptimizerPlotDrag(onEditingChanged: onEditingChanged) { x in
                                    guard let number = proxy.value(atX: x, as: Double.self) else { return }
                                    moveSetting(min(max(number, low), high))
                                }
                                    .frame(width: plot.width, height: plot.height)
                                    .position(x: plot.midX, y: plot.midY)
                                    .accessibilityHidden(true)
                            }
                        }
                    }
                }
        } else {
            chart
        }
    }
}

private struct OptimizerPlotDrag: NSViewRepresentable {
    let onEditingChanged: ((Bool) -> Void)?
    let move: (Double) -> Void

    func makeNSView(context: Context) -> DragView { DragView() }

    func updateNSView(_ view: DragView, context: Context) {
        view.onEditingChanged = onEditingChanged
        view.move = move
    }

    final class DragView: NSView {
        var onEditingChanged: ((Bool) -> Void)?
        var move: ((Double) -> Void)?
        private var startX: CGFloat?
        private var dragging = false

        override func resetCursorRects() {
            addCursorRect(bounds, cursor: .resizeLeftRight)
        }

        override func mouseDown(with event: NSEvent) {
            startX = convert(event.locationInWindow, from: nil).x
        }

        override func mouseDragged(with event: NSEvent) {
            guard let startX else { return }
            let x = convert(event.locationInWindow, from: nil).x
            if !dragging {
                guard abs(x - startX) >= 3 else { return }
                dragging = true
                onEditingChanged?(true)
            }
            move?(min(max(x, bounds.minX), bounds.maxX))
        }

        override func mouseUp(with event: NSEvent) {
            if dragging {
                mouseDragged(with: event)
                onEditingChanged?(false)
            }
            dragging = false
            startX = nil
        }
    }
}

struct PredictiveOptimizationProfileView: View {
    struct GraphOptions {
        var showComposite = true
        var showIndividual = true
        var hiddenResponses: Set<Int> = []
        var notifyOfImprovement = true
        var saveImprovements = true
    }

    private struct Query: Equatable {
        let index: Int
        let fixedSettings: [Cell]
    }

    let profile: PredictiveResponseOptimizer.Profile
    let score: ([Cell]) throws -> ResponseOptimizer.Solution
    let saveSettings: (([Cell], Bool) throws -> Int?)?
    let presentation: PredictiveResponseOptimizer.Profile.Presentation?
    let predictSettings: (([Cell]) throws -> Void)?

    @State private var showOverview = false
    @State private var options: GraphOptions
    @State private var solutionIndex = 0
    @State private var saveIssue: String?
    @State private var improvementMessage: String?
    @State private var sliding = false
    @State private var pendingEdit = false
    @State private var pendingSave: Task<Void, Never>?
    @FocusState private var numericFocus: Bool
    @State private var settings: [Cell]
    @State private var factorIndex: Int
    @State private var measure: ResponseOptimizer.ProfileMeasure = .composite
    @State private var curve: (query: Query, values: [(Cell, ResponseOptimizer.Solution?)])?

    init(profile: PredictiveResponseOptimizer.Profile, score: @escaping ([Cell]) throws -> ResponseOptimizer.Solution,
         saveSettings: (([Cell], Bool) throws -> Int?)? = nil,
         presentation: PredictiveResponseOptimizer.Profile.Presentation? = nil,
         predictSettings: (([Cell]) throws -> Void)? = nil,
         initialGraphOptions: GraphOptions = .init()) {
        self.profile = profile
        self.score = score
        self.saveSettings = saveSettings
        self.presentation = presentation
        self.predictSettings = predictSettings
        _options = State(initialValue: initialGraphOptions)
        _measure = State(initialValue: initialGraphOptions.showComposite ? .composite : .fitted(0))
        _settings = State(initialValue: profile.solutions[0])
        _factorIndex = State(initialValue: profile.factors.firstIndex(where: \.allowsMissing) ?? profile.factors.firstIndex {
            switch $0.domain {
            case .range(let low, let high): low < high
            case .levels(let values): values.count > 1
            }
        } ?? 0)
    }

    private var activeSolution: Int { min(solutionIndex, profile.solutions.count - 1) }

    var body: some View {
        let factor = profile.factors[factorIndex]
        let setting = Binding(get: { settings[factorIndex] }, set: { editSetting($0, at: factorIndex) })
        let query = Query(index: factorIndex, fixedSettings: settings.enumerated().map { $0.offset == factorIndex ? .missing : $0.element })
        let current = try? score(settings)
        VStack(alignment: .leading, spacing: 12) {
            Text("Профиль прогнозных откликов").font(.headline)
            if profile.solutionTable == nil, profile.solutions.count > 1 {
                Picker("Найденное решение", selection: Binding(get: { activeSolution }, set: { selectSolution($0) })) {
                    ForEach(profile.solutions.indices, id: \.self) { Text("Решение \($0 + 1)").tag($0) }
                }
            }
            Picker("Предиктор в профиле", selection: $factorIndex) {
                ForEach(profile.factors.indices, id: \.self) { Text(profile.factors[$0].name).tag($0) }
            }
            if factor.allowsMissing, case .range(let low, _) = factor.domain {
                Toggle("Пропуск", isOn: Binding(get: { setting.wrappedValue == .missing }, set: {
                    setting.wrappedValue = $0 ? .missing : .number(low)
                }))
            }
            switch factor.domain {
            case .range(let low, let high) where low < high && setting.wrappedValue != .missing:
                HStack {
                    Slider(value: Binding(get: { setting.wrappedValue.number ?? low }, set: { setting.wrappedValue = .number($0) }),
                           in: low...high, onEditingChanged: setSliding) { Text(factor.name) }
                    TextField(factor.name, value: Binding(get: { setting.wrappedValue.number ?? low }, set: {
                        if $0.isFinite { setting.wrappedValue = .number(min(high, max(low, $0))) }
                    }), format: .number.grouping(.never).precision(.significantDigits(1...8)))
                    .labelsHidden()
                    .focused($numericFocus)
                    .onSubmit { numericFocus = false }
                    .accessibilityLabel("Значение " + factor.name)
                    .multilineTextAlignment(.trailing)
                    .monospacedDigit()
                    .frame(width: 100)
                }
            case .levels(let levels) where levels.count > 1 || factor.allowsMissing:
                Picker(factor.name, selection: setting) {
                    ForEach(factor.allowsMissing ? levels + [.missing] : levels, id: \.self) {
                        Text($0 == .missing ? "Пропуск" : $0.text).tag($0)
                    }
                }
            default:
                LabeledContent(factor.name, value: setting.wrappedValue == .missing ? "Пропуск" : setting.wrappedValue.text)
            }
            if settings != profile.solutions[activeSolution] {
                Button("Вернуть настройки решения") { selectSolution(activeSolution) }
            }
            if let current {
                LabeledContent("Совокупная желательность", value: format(current.desirability))
                    .font(.headline).monospacedDigit()
                AnalysisResultsTable(header: ["Отклик", "Прогноз / вероятность цели", "Желательность"],
                                     rows: current.responses.map { [$0.name, format($0.value), format($0.desirability)] })
            } else {
                Text("Для этих настроек невозможно вычислить все отклики.").foregroundStyle(.secondary)
            }
            DisclosureGroup("Текущие значения предикторов") {
                ForEach(profile.factors.indices, id: \.self) { index in
                    LabeledContent(profile.factors[index].name, value: settings[index].text)
                }
            }
            if presentation != nil {
                Picker("Вид профиля", selection: $showOverview) {
                    Text("Один график").tag(false)
                    Text("Все кривые").tag(true)
                }
                .pickerStyle(.segmented)
            }
            graphOptions
            if showOverview, let presentation {
                PredictiveProfileOverview(profile: profile, presentation: presentation, settings: settings,
                                          current: current, sliding: sliding, showComposite: options.showComposite,
                                          showIndividual: options.showIndividual, hiddenResponses: options.hiddenResponses,
                                          chooseFactor: { factorIndex = $0 }, editSetting: editSetting, setSliding: setSliding)
            } else {
                Picker("Показатель профиля", selection: $measure) {
                    if options.showComposite { Text("Совокупная желательность").tag(ResponseOptimizer.ProfileMeasure.composite) }
                    ForEach(profile.responses.indices, id: \.self) { index in
                        Text("Прогноз · " + profile.responses[index]).tag(ResponseOptimizer.ProfileMeasure.fitted(index))
                        Text("Желательность · " + profile.responses[index]).tag(ResponseOptimizer.ProfileMeasure.individual(index))
                    }
                }
                if let curve, curve.query == query {
                    OptimizerProfileChart(factor: factor, setting: setting.wrappedValue, points: curve.values.map { ($0.0, $0.1?.profileValue(for: measure)) },
                                          measure: measure, moveSetting: { setting.wrappedValue = .number($0) },
                                          onEditingChanged: setSliding)
                    if factor.allowsMissing, case .range = factor.domain,
                       let point = curve.values.first(where: { $0.0 == .missing }), let prediction = point.1?.profileValue(for: measure) {
                        LabeledContent("Показатель при пропуске", value: format(prediction))
                            .monospacedDigit()
                    }
                } else {
                    ProgressView("Расчёт профиля").frame(height: 180)
                }
            }
            if profile.solutionTable != nil || saveSettings != nil {
                HStack {
                    Text("Решения профиля").font(.headline)
                    Spacer()
                    if let predictSettings {
                        Button("Прогноз") {
                            numericFocus = false
                            Task { @MainActor in
                                await Task.yield()
                                do { try predictSettings(settings) }
                                catch { saveIssue = error.localizedDescription }
                            }
                        }
                        .disabled(current == nil)
                    }
                    if saveSettings != nil {
                        Button("Сохранить настройки", systemImage: "plus") {
                            cancelPendingSave()
                            saveCurrentSettings(onlyIfBetter: false)
                        }
                        .disabled(profile.solutions.contains(settings))
                    }
                }
            }
            if let saveIssue {
                Text(saveIssue).foregroundStyle(.red)
            } else if let improvementMessage {
                Text(improvementMessage).font(.caption).foregroundStyle(.secondary)
            }
            if let table = profile.solutionTable {
                DisplayedDataTable(table: table, selection: Binding(get: { activeSolution }, set: { selectSolution($0) }))
            }
        }
        .onChange(of: numericFocus) { _, focused in
            if !focused { scheduleImprovementSave() }
        }
        .onChange(of: profile.solutions) { _, solutions in
            cancelPendingSave()
            if !solutions.contains(settings) { improvementMessage = nil }
        }
        .onChange(of: options.notifyOfImprovement) { _, enabled in
            if !enabled { improvementMessage = nil }
        }
        .onChange(of: options.showComposite) { _, enabled in
            if !enabled && measure == .composite { measure = .fitted(0) }
        }
        .onChange(of: showOverview) { _, _ in setSliding(false) }
        .onDisappear { cancelPendingSave() }
        .task(id: showOverview ? nil : query) {
            guard !showOverview, curve?.query != query else { return }
            var values: [(Cell, ResponseOptimizer.Solution?)] = []
            for sample in factor.profileSamples {
                guard !Task.isCancelled else { return }
                var candidate = query.fixedSettings
                candidate[query.index] = sample
                values.append((sample, try? score(candidate)))
                await Task.yield()
            }
            guard !Task.isCancelled else { return }
            curve = (query, values)
        }
    }

    private func setSliding(_ editing: Bool) {
        guard editing != sliding else { return }
        sliding = editing
        if editing { pendingSave?.cancel() }
        else { scheduleImprovementSave() }
    }

    private func editSetting(_ value: Cell, at index: Int) {
        guard settings[index] != value else { return }
        pendingSave?.cancel()
        settings[index] = value
        pendingEdit = true
        improvementMessage = nil
        saveIssue = nil
        scheduleImprovementSave()
    }

    private func scheduleImprovementSave() {
        guard pendingEdit, !sliding, !numericFocus, options.saveImprovements || options.notifyOfImprovement else { return }
        pendingEdit = false
        pendingSave?.cancel()
        let candidate = settings
        pendingSave = Task { @MainActor in
            // Coalesce a keyboard or slider gesture into one saved solution and one undo action.
            do { try await Task.sleep(for: .milliseconds(200)) }
            catch { return }
            guard !Task.isCancelled, settings == candidate else { return }
            guard !sliding, !numericFocus else {
                pendingEdit = true
                return
            }
            if options.saveImprovements, saveSettings != nil {
                saveCurrentSettings(onlyIfBetter: true)
            } else if options.notifyOfImprovement, let result = try? score(candidate),
                      (try? profile.isImprovement(result, score: score)) == true {
                improvementMessage = "Найдено новое лучшее решение"
            }
        }
    }

    private func cancelPendingSave() {
        pendingSave?.cancel()
        pendingSave = nil
        pendingEdit = false
    }

    private func saveCurrentSettings(onlyIfBetter: Bool) {
        saveIssue = nil
        do {
            if let index = try saveSettings?(settings, onlyIfBetter) {
                solutionIndex = index
                improvementMessage = onlyIfBetter && options.notifyOfImprovement ? "Улучшенное решение сохранено" : nil
            }
        } catch {
            saveIssue = error.localizedDescription
        }
    }

    private func selectSolution(_ index: Int) {
        cancelPendingSave()
        improvementMessage = nil
        solutionIndex = index
        settings = profile.solutions[index]
        saveIssue = nil
    }

    private func format(_ value: Double) -> String {
        value.formatted(.number.precision(.significantDigits(1...8)))
    }

    private var graphOptions: some View {
        Menu("Настройки графика", systemImage: "slider.horizontal.3") {
            Toggle("Графики совокупной желательности", isOn: $options.showComposite)
            Toggle("Уведомлять о новом лучшем решении", isOn: $options.notifyOfImprovement)
            if saveSettings != nil {
                Toggle("Сохранять новые лучшие решения автоматически", isOn: $options.saveImprovements)
            }
            if showOverview {
                Divider()
                Toggle("Индивидуальная желательность", isOn: $options.showIndividual)
                ForEach(profile.responses.indices, id: \.self) { index in
                    Toggle(profile.responses[index], isOn: Binding(get: { !options.hiddenResponses.contains(index) }, set: { visible in
                        if visible { options.hiddenResponses.remove(index) }
                        else { options.hiddenResponses.insert(index) }
                    }))
                }
            }
        }
        .fixedSize()
    }
}

private extension ResponseOptimizer.Solution {
    func profileValue(for measure: ResponseOptimizer.ProfileMeasure) -> Double {
        switch measure {
        case .composite: desirability
        case .fitted(let index): responses[index].value
        case .individual(let index): responses[index].desirability
        }
    }
}

private extension ResponseOptimizer.Factor {
    var profileSamples: [Cell] {
        let samples: [Cell]
        switch domain {
        case .range(let low, let high):
            samples = low == high ? [.number(low)] : (0...24).map { index in
                .number(index == 24 ? high : low + (high - low) * (Double(index) / 24))
            }
        case .levels(let levels): samples = levels
        }
        return allowsMissing ? samples + [.missing] : samples
    }
}

private struct PredictiveProfileOverview: View {
    private typealias Measure = ResponseOptimizer.ProfileMeasure

    private struct Curve {
        let fixedSettings: [Cell]
        let points: [(setting: Cell, composite: Double?, responses: [ResponseOptimizer.Response])]

        func values(for measure: Measure) -> [(Cell, Double?)] {
            points.map { point in
                let value: Double?
                switch measure {
                case .composite: value = point.composite
                case .fitted(let index): value = point.responses.indices.contains(index) ? point.responses[index].value : nil
                case .individual(let index): value = point.responses.indices.contains(index) ? point.responses[index].desirability : nil
                }
                return (point.setting, value)
            }
        }
    }

    let profile: PredictiveResponseOptimizer.Profile
    let presentation: PredictiveResponseOptimizer.Profile.Presentation
    let settings: [Cell]
    let current: ResponseOptimizer.Solution?
    let sliding: Bool
    let showComposite: Bool
    let showIndividual: Bool
    let hiddenResponses: Set<Int>
    let chooseFactor: (Int) -> Void
    let editSetting: (Cell, Int) -> Void
    let setSliding: (Bool) -> Void

    @State private var curves: [Int: Curve] = [:]
    private var measures: [Measure] {
        (showComposite ? [.composite] : []) + profile.responses.indices.filter { !hiddenResponses.contains($0) }.flatMap { index in
            showIndividual ? [.individual(index), .fitted(index)] : [.fitted(index)]
        }
    }

    var body: some View {
        let rows = measures
        let domains = Dictionary(uniqueKeysWithValues: rows.compactMap { measure in
            predictionDomain(for: measure).map { (measure, $0) }
        })
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 8) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Показатель").font(.caption.weight(.semibold))
                        .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
                    ForEach(rows, id: \.self) { measure in
                        VStack(alignment: .leading, spacing: 3) {
                            Text(title(for: measure)).font(.caption.weight(.semibold)).lineLimit(3)
                            if let value = current?.profileValue(for: measure) {
                                Text(value.formatted(.number.precision(.significantDigits(1...8))))
                                    .font(.caption).monospacedDigit().foregroundStyle(.secondary)
                            }
                        }
                        .frame(maxWidth: .infinity, minHeight: 76, maxHeight: 76, alignment: .leading)
                    }
                }
                .frame(width: 156)
                ScrollView(.horizontal) {
                    LazyHStack(alignment: .top, spacing: 6) {
                        ForEach(presentation.factorOrder, id: \.self) { index in
                            VStack(spacing: 6) {
                                factorHeader(index)
                                ForEach(rows, id: \.self) { measure in
                                    cell(index, measure: measure, domain: domains[measure])
                                }
                            }
                            .frame(width: 158)
                        }
                    }
                }
                .defaultScrollAnchor(.leading)
            }
        }
        .task(id: sliding ? nil : settings) {
            guard !sliding else { return }
            await refreshCurves()
        }
    }

    private func factorHeader(_ index: Int) -> some View {
        let factor = profile.factors[index]
        return Button { chooseFactor(index) } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text(factor.name).font(.caption.weight(.semibold)).lineLimit(1)
                Text(settings[index] == .missing ? "Пропуск" : settings[index].text)
                    .font(.caption).monospacedDigit().lineLimit(1)
                if case .range(let low, let high) = factor.domain, low < high {
                    Text("\(low.formatted(.number.precision(.significantDigits(1...5)))) … \(high.formatted(.number.precision(.significantDigits(1...5))))")
                        .font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Выбрать предиктор «\(factor.name)» для редактирования")
    }

    @ViewBuilder
    private func cell(_ index: Int, measure: Measure, domain: ClosedRange<Double>?) -> some View {
        if !usesFactor(index, in: measure) {
            Text("—").foregroundStyle(.tertiary)
                .frame(maxWidth: .infinity, minHeight: 76, maxHeight: 76)
                .background(.quaternary.opacity(0.2), in: RoundedRectangle(cornerRadius: 6))
                .accessibilityLabel("\(title(for: measure)). \(profile.factors[index].name) не входит в модель")
                .help("Предиктор не входит в модель этого отклика")
        } else if let curve = curves[index] {
            OptimizerProfileChart(factor: profile.factors[index], setting: settings[index], points: curve.values(for: measure),
                                  measure: measure, moveSetting: { editSetting(.number($0), index) },
                                  onEditingChanged: setSliding, compact: true, reference: current?.profileValue(for: measure),
                                  sharedDomain: domain)
                .padding(.horizontal, 4)
                .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 6))
                .accessibilityLabel("\(title(for: measure)) · \(profile.factors[index].name)")
        } else {
            ProgressView().controlSize(.small)
                .frame(maxWidth: .infinity, minHeight: 76, maxHeight: 76)
        }
    }

    private func title(for measure: Measure) -> String {
        switch measure {
        case .composite: "Совокупная желательность"
        case .individual(let index): profile.responses[index] + " · желательность"
        case .fitted(let index): profile.responses[index] + " · прогноз"
        }
    }

    private func usesFactor(_ index: Int, in measure: Measure) -> Bool {
        switch measure {
        case .composite: true
        case .individual(let response), .fitted(let response): presentation.responseFactors[response].contains(index)
        }
    }

    private func predictionDomain(for measure: Measure) -> ClosedRange<Double>? {
        guard case .fitted = measure else { return nil }
        var values = profile.factors.indices.filter { usesFactor($0, in: measure) }
            .flatMap { curves[$0]?.values(for: measure).compactMap(\.1) ?? [] }
        if let value = current?.profileValue(for: measure) { values.append(value) }
        guard let low = values.min(), let high = values.max() else { return nil }
        let padding = low == high ? max(1, abs(low) * 0.05) : 0
        return (low - padding)...(high + padding)
    }

    private func refreshCurves() async {
        for index in presentation.factorOrder {
            var fixed = settings
            fixed[index] = .missing
            guard curves[index]?.fixedSettings != fixed else { continue }
            var points: [(Cell, Double?, [ResponseOptimizer.Response])] = []
            for sample in profile.factors[index].profileSamples {
                guard !Task.isCancelled else { return }
                var candidate = fixed
                candidate[index] = sample
                let result = try? presentation.score(candidate)
                points.append((sample, result?.desirability, result?.responses ?? []))
                await Task.yield()
            }
            guard !Task.isCancelled else { return }
            curves[index] = Curve(fixedSettings: fixed, points: points)
        }
    }
}
