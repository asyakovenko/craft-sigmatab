import AppKit
import Charts
import SigmaCore
import SwiftUI

struct LifeRegressionFields: View {
    struct Form: Sendable {
        var response: String?, end: String?, censor: String?, frequency: String?, start: String?
        var censorValue: Cell?
        var interval = false
        var predictors: [String] = []
        var factors: Set<String> = []
        var references: [String: Cell] = [:]
        var profiles: [String: String] = [:]
        var interactions = ""
        var confidence = "95", percents = "", times = "", fixed = "", iterations = "20"
        var options = LifeRegression.Options()
        let accelerated: Bool
        var primaryStress: String?, secondaryStress: String?
        var secondaryFactor = false, includeInteraction = false
        var secondaryRelationship = LifeRegression.Relationship.linear
        var stress = LifeRegression.Acceleration()
        var designValues: [String: String] = [:]
        var relationPercents = ""

        init(accelerated: Bool = false) {
            self.accelerated = accelerated
            if accelerated {
                options.graphs = []
                stress.specializedAnalysis = true
                stress.graphs = [.relation, .fitted]
            }
        }

        var selectedPredictors: [String] {
            accelerated ? [primaryStress, secondaryStress].compactMap { $0 } : predictors
        }

        var selectedFactors: Set<String> {
            if !accelerated { return factors }
            return secondaryFactor ? Set([secondaryStress].compactMap { $0 }) : []
        }

        func result(in sheet: Worksheet, cancellation: () throws -> Void) throws -> LifeRegression.Result {
            func find(_ id: String?) -> Column? { sheet.columns.first { $0.id == id } }
            let ids = selectedPredictors
            guard let response = find(response), !interval || find(end) != nil,
                  !ids.isEmpty, ids.allSatisfy({ find($0) != nil }),
                  !accelerated || primaryStress != nil,
                  let iterations = Int(iterations.trimmingCharacters(in: .whitespaces)) else {
                throw SigmaError.invalid("Выберите отклик и предикторы, проверьте предел итераций.")
            }
            let sources = ids.compactMap(find)
            let parser = ReliabilityDistributionIDFields.Form()
            func values(_ input: String) throws -> [Double] {
                try input.split(whereSeparator: { $0.isWhitespace || $0 == ";" }).compactMap { try parser.number(String($0)) }
            }
            var request = options
            request.iterations = iterations
            request.confidence = try (parser.number(confidence) ?? 95) / 100
            if request.distribution != .exponential { request.fixedShapeOrScale = try parser.number(fixed) }
            request.percents = try values(percents)
            request.times = try values(times)
            if accelerated {
                var setting = stress
                let percents = try values(relationPercents)
                if !percents.isEmpty { setting.relationPercents = percents }
                if let secondaryStress, !secondaryFactor { setting.relationships[secondaryStress] = secondaryRelationship }
                for id in ids where !selectedFactors.contains(id) {
                    if let input = designValues[id], let value = try parser.number(input) { setting.design[id] = value }
                }
                request.acceleration = setting
            }
            if let start = find(start) {
                guard start.sampleNumbers.allSatisfy({ $0 != nil }) else {
                    throw SigmaError.invalid("В начальных значениях есть пропуски.")
                }
                request.start = start.sampleNumbers.compactMap { $0 }
            }
            if request.predictObserved && request.percents.isEmpty && request.times.isEmpty { request.percents = [50] }
            let profileColumns = sources.compactMap { find(profiles[$0.id]) }
            if !request.predictObserved && !profileColumns.isEmpty {
                guard profileColumns.count == sources.count else {
                    throw SigmaError.invalid("Выберите столбец профиля для каждого предиктора.")
                }
                let count = profileColumns.map { $0.values.count }.min() ?? 0
                request.profiles = (0..<count).compactMap { i in
                    let row = profileColumns.map { $0.values[i] }
                    return row.contains(.missing) ? nil : row
                }
                guard !request.profiles.isEmpty else { throw SigmaError.invalid("Столбцы профиля не содержат полных строк.") }
                if request.percents.isEmpty && request.times.isEmpty { request.percents = [50] }
            }
            var terms = sources.map { RegressionTerm([$0.id]) }
            if accelerated && includeInteraction && ids.count == 2 { terms.append(RegressionTerm(ids)) }
            for interaction in (accelerated ? "" : interactions).uppercased().split(whereSeparator: { $0.isWhitespace || $0 == ";" }) {
                let ids = interaction.split(separator: "*", omittingEmptySubsequences: false).map(String.init)
                guard ids.count >= 2, ids.allSatisfy(selectedPredictors.contains) else {
                    throw SigmaError.invalid("Укажите взаимодействия через номера выбранных столбцов, например C3*C4.")
                }
                terms.append(RegressionTerm(ids))
            }
            return try LifeRegression.run(.init(response: response, end: interval ? find(end) : nil,
                                                censor: interval ? nil : find(censor), censorValue: censorValue,
                                                frequency: find(frequency), predictors: sources, factors: selectedFactors,
                                                references: references.filter { selectedFactors.contains($0.key) }, terms: terms),
                                          options: request, cancellation: cancellation)
        }
    }

    let sheet: Worksheet
    @Binding var form: Form

    var body: some View {
        let numeric = sheet.columns.filter { $0.kind == .numeric }
        Picker("Формат времени", selection: $form.interval) {
            Text("Время и индикатор").tag(false)
            Text("Начало и конец интервала").tag(true)
        }
        column(form.interval ? "Начало" : "Время", $form.response, numeric, optional: false)
        if form.interval {
            column("Конец", $form.end, numeric.filter { $0.id != form.response }, optional: false)
        } else {
            column("Индикатор цензурирования", $form.censor, sheet.columns)
            if let censor = sheet.columns.first(where: { $0.id == form.censor }) {
                level("Код цензурирования", $form.censorValue, censor)
            }
        }
        column("Частота", $form.frequency, numeric)
        Picker("Распределение", selection: $form.options.distribution) {
            ForEach(LifeRegression.Distribution.allCases, id: \.self) { Text($0.title).tag($0) }
        }
        if form.accelerated {
            acceleratedPredictors(numeric)
        } else {
            generalPredictors
        }
        DisclosureGroup("Прогноз и доверительные интервалы") {
            Toggle("Использовать исходные профили", isOn: $form.options.predictObserved)
            if !form.options.predictObserved {
                ForEach(form.selectedPredictors, id: \.self) { id in
                    if let source = sheet.columns.first(where: { $0.id == id }) {
                        column("Профиль · " + source.name, Binding(get: { form.profiles[id] }, set: { form.profiles[id] = $0 }),
                               sheet.columns.filter { $0.kind == source.kind })
                    }
                }
            }
            TextField("Процентили, %", text: $form.percents, prompt: Text("1 5 50"))
            TextField("Время для вероятностей", text: $form.times)
            Toggle("Вероятность отказа в таблице", isOn: $form.options.failureProbabilities)
            TextField("Уровень доверия, %", text: $form.confidence)
            Picker("Доверительные границы", selection: $form.options.side) {
                ForEach(LifeRegression.Side.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
        }
        DisclosureGroup("Модель и графики") {
            if !form.accelerated {
                TextField("Взаимодействия", text: $form.interactions, prompt: Text("C3*C4"))
                relationship("Зависимость от нагрузки", selection: $form.options.relationship)
            }
            if form.options.distribution != .exponential {
                TextField(form.options.distribution == .weibull ? "Фиксированная форма" : "Фиксированный масштаб", text: $form.fixed)
            }
            column("Начальные значения", $form.start, numeric)
            TextField("Максимум итераций", text: $form.iterations)
            Toggle("Ход вычислений", isOn: $form.options.showSteps)
            Toggle("Доверительные границы на графиках", isOn: $form.options.graphConfidence)
            Picker("Таблицы", selection: $form.options.brief) {
                Text("Скрыть").tag(0)
                Text("Коэффициенты и диагностика").tag(1)
                Text("Коэффициенты и прогноз").tag(2)
                Text("Все результаты").tag(3)
            }
            ForEach(LifeRegression.Graph.allCases, id: \.self) { graph in
                Toggle(graph.title, isOn: Binding(get: { form.options.graphs.contains(graph) }, set: { selected in
                    if selected { form.options.graphs.insert(graph) } else { form.options.graphs.remove(graph) }
                }))
            }
        }
        .onChange(of: form.censor) { _, _ in form.censorValue = nil }
    }

    private var generalPredictors: some View {
        DisclosureGroup("Предикторы и факторы", isExpanded: $showPredictors) {
            ForEach(sheet.columns) { source in
                Toggle("\(source.id)  \(source.name)", isOn: selection(source))
                if form.predictors.contains(source.id) {
                    if source.kind == .numeric {
                        Toggle("Категориальный фактор", isOn: factor(source.id)).padding(.leading)
                    }
                    if form.factors.contains(source.id) {
                        level("Опорный уровень", Binding(
                            get: { form.references[source.id] },
                            set: { form.references[source.id] = $0 }), source).padding(.leading)
                    }
                }
            }
        }
    }

    @ViewBuilder private func acceleratedPredictors(_ numeric: [Column]) -> some View {
        let candidates = numeric.filter { $0.id != form.response && $0.id != form.end && $0.id != form.frequency }
        column("Фактор нагрузки", $form.primaryStress, candidates, optional: false)
        relationship("Связь с первой нагрузкой", selection: $form.options.relationship)
        DisclosureGroup("Вторая переменная") {
            Picker("Роль", selection: $form.secondaryFactor) {
                Text("Числовая нагрузка").tag(false)
                Text("Категориальный фактор").tag(true)
            }
            let available = form.secondaryFactor ? sheet.columns : candidates
            column("Столбец", $form.secondaryStress, available.filter { $0.id != form.primaryStress && $0.id != form.response && $0.id != form.end })
            if let id = form.secondaryStress, let source = sheet.columns.first(where: { $0.id == id }) {
                if form.secondaryFactor {
                    level("Опорный уровень", Binding(get: { form.references[id] }, set: { form.references[id] = $0 }), source)
                } else {
                    relationship("Связь со второй нагрузкой", selection: $form.secondaryRelationship)
                }
                Toggle("Включить взаимодействие", isOn: $form.includeInteraction)
            }
        }
        .onChange(of: form.secondaryFactor) { _, _ in form.secondaryStress = nil }
        .onChange(of: form.primaryStress) { _, value in
            if value == form.secondaryStress { form.secondaryStress = nil }
        }
        DisclosureGroup("Графики ускоренных испытаний") {
            ForEach(LifeRegression.StressGraph.allCases, id: \.self) { graph in
                Toggle(graph.title, isOn: Binding(get: { form.stress.graphs.contains(graph) }, set: { shown in
                    if shown { form.stress.graphs.insert(graph) }
                    else { form.stress.graphs.remove(graph) }
                }))
            }
            if form.stress.graphs.contains(.relation) || form.stress.graphs.contains(.fitted) {
                ForEach(form.selectedPredictors.filter { !form.selectedFactors.contains($0) }, id: \.self) { id in
                    let name = sheet.columns.first { $0.id == id }?.name ?? id
                    TextField("Проектное значение · " + name,
                              text: Binding(get: { form.designValues[id, default: ""] }, set: { form.designValues[id] = $0 }))
                }
            }
            if form.stress.graphs.contains(.relation) {
                TextField("Процентили для графика, %", text: $form.relationPercents, prompt: Text("10 50 90"))
                intervals("Границы процентилей", $form.stress.relationIntervals, selected: "Средний процентиль")
                Toggle("Показывать отказы", isOn: $form.stress.showFailures)
            }
            if form.stress.graphs.contains(.fitted) {
                intervals("Границы кривых", $form.stress.fittedIntervals, selected: "Проектная нагрузка")
            }
        }
    }

    private func relationship(_ title: String, selection: Binding<LifeRegression.Relationship>) -> some View {
        Picker(title, selection: selection) {
            ForEach(LifeRegression.Relationship.allCases, id: \.self) { Text($0.title).tag($0) }
        }
    }

    private func intervals(_ title: String, _ selection: Binding<LifeRegression.GraphIntervals>, selected: String) -> some View {
        Picker(title, selection: selection) {
            Text("Без границ").tag(LifeRegression.GraphIntervals.none)
            Text(selected).tag(LifeRegression.GraphIntervals.selected)
            Text("Все кривые").tag(LifeRegression.GraphIntervals.all)
        }
    }

    @State private var showPredictors = true

    private func column(_ title: String, _ selection: Binding<String?>, _ columns: [Column], optional: Bool = true) -> some View {
        Picker(title, selection: selection) {
            Text(optional ? "Нет" : "Выберите столбец").tag(String?.none)
            ForEach(columns) { Text($0.name).tag(Optional($0.id)) }
        }
    }

    private func level(_ title: String, _ selection: Binding<Cell?>, _ column: Column) -> some View {
        Picker(title, selection: selection) {
            Text("По умолчанию").tag(Cell?.none)
            ForEach(BinaryLogistic.levels(in: column), id: \.self) { Text($0.text).tag(Optional($0)) }
        }
    }

    private func selection(_ source: Column) -> Binding<Bool> {
        Binding(get: { form.predictors.contains(source.id) }, set: { selected in
            if selected {
                form.predictors.append(source.id)
                if source.kind != .numeric { form.factors.insert(source.id) }
            } else {
                form.predictors.removeAll { $0 == source.id }
                form.factors.remove(source.id)
                form.references[source.id] = nil
                form.profiles[source.id] = nil
            }
        })
    }

    private func factor(_ id: String) -> Binding<Bool> {
        Binding(get: { form.factors.contains(id) }, set: { selected in
            if selected { form.factors.insert(id) }
            else {
                form.factors.remove(id)
                form.references[id] = nil
            }
        })
    }
}

struct LifeRegressionView: View {
    let result: LifeRegression.Result
    var store: (([Column]) -> Void)?
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Button("Сохранить PNG", action: save)
                if store != nil {
                    Menu("Записать на лист") {
                        ForEach(LifeRegression.Output.allCases, id: \.self) { output in
                            Button(label(output)) { write { try result.columns(for: output) } }
                        }
                        Button("Матрица ковариации") { write { try result.covarianceColumns() } }
                    }
                }
            }
            if let error { Text(error).foregroundStyle(.red) }
            LifeRegressionReport(result: result)
        }
    }

    private func label(_ output: LifeRegression.Output) -> String {
        switch output {
        case .residual: "Обычные остатки"
        case .standardized: "Стандартизованные остатки"
        case .coxSnell: "Остатки Кокса — Снелла"
        case .percentile: "Процентили"
        case .percentileError: "Ошибки процентилей"
        case .percentileLimits: "Границы процентилей"
        case .survival: "Вероятности выживания"
        case .survivalLimits: "Границы вероятностей выживания"
        case .failure: "Вероятности отказа"
        case .failureLimits: "Границы вероятностей отказа"
        case .coefficient: "Коэффициенты"
        case .coefficientError: "Ошибки коэффициентов"
        case .coefficientLimits: "Границы коэффициентов"
        }
    }

    private func write(_ columns: () throws -> [Column]) {
        do { store?(try columns()); error = nil }
        catch { self.error = error.localizedDescription }
    }

    @MainActor static func render(_ result: LifeRegression.Result) throws -> Data {
        let figure = VStack(alignment: .leading, spacing: 16) {
            Text(result.options.acceleration?.specializedAnalysis == true ? LifeRegression.acceleratedTitle : LifeRegression.title)
                .font(.title.bold())
            LifeRegressionReport(result: result, export: true)
        }
        .padding(24).frame(width: 1100).background(.white).environment(\.colorScheme, .light)
        guard let image = SessionGraphFile.raster(figure, format: .png, dpi: 144) else {
            throw SigmaError.invalid("Не удалось сформировать отчёт PNG.")
        }
        return image
    }

    @MainActor private func save() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        panel.nameFieldStringValue = "LREGRESSION.png"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { try Self.render(result).write(to: url, options: .atomic); error = nil }
        catch { self.error = error.localizedDescription }
    }
}

private struct LifeRegressionReport: View {
    let result: LifeRegression.Result
    var export = false
    @State private var pages: [String: Int] = [:]
    private let headers = ["Оценка", "Ст. ошибка", "Нижняя", "Верхняя"]

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("\(result.options.distribution.title) · \(result.options.confidence.formatted(.percent))")
                .foregroundStyle(.secondary)
            if result.options.brief > 0 {
                counts
                table("Коэффициенты", ["Параметр"] + headers + ["z", "p"], result.coefficients.map {
                    [$0.name] + values($0.estimate) + [number($0.z), number($0.p)]
                })
                if let statistic = result.adjustedAndersonDarling {
                    LabeledContent("Андерсон — Дарлинг (уточнённый)", value: number(statistic))
                        .font(.callout)
                }
            }
            if let issue = result.diagnosticIssue {
                Text(issue).font(.callout).foregroundStyle(.secondary)
            }
            if result.options.brief >= 2 {
                predictions
            }
            if result.options.brief == 3 {
                let factors = result.predictors.filter(\.isCategorical)
                if !result.tests.isEmpty {
                    table("Критерии для членов модели", ["Член модели", "χ²", "Ст. свободы", "p"], result.tests.map {
                        [$0.name, number($0.statistic), $0.df.formatted(), number($0.p)]
                    })
                }
                if !factors.isEmpty {
                    table("Уровни факторов", ["Фактор", "Опорный уровень", "Все уровни"], factors.map {
                        [$0.name, $0.referenceLevel?.text ?? "—", $0.levels.map(\.text).joined(separator: ", ")]
                    })
                }
            }
            if let plots = result.accelerationPlots {
                LifeRegressionStressCharts(result: result, plots: plots, exporting: export)
            }
            ForEach(LifeRegression.Graph.allCases, id: \.self) { graph in
                if let points = result.graphs[graph], !points.isEmpty { plot(graph, points: points) }
            }
            if !result.steps.isEmpty {
                table("Итерации", ["Итерация", "Логарифм правдоподобия"], result.steps.enumerated().map {
                    [$0.offset.formatted(), number($0.element)]
                })
            }
        }
    }

    private var counts: some View {
        let counts = result.counts
        return AnalysisResultsTable(header: ["Точные отказы", "Правое", "Левое", "Интервальное", "Исключено", "Лог. правдоподобия"],
            rows: [[counts.exact.formatted(), counts.right.formatted(), counts.left.formatted(), counts.interval.formatted(),
                    result.excluded.formatted(), number(result.logLikelihood)]], scrolls: !export)
    }

    @ViewBuilder private var predictions: some View {
        let predictors = result.predictors.map(\.name)
        if !result.percentiles.isEmpty {
            table("Процентили срока службы", predictors + ["Процент"] + headers, result.percentiles.map {
                $0.profile.map(\.text) + [number($0.at)] + values($0.estimate)
            })
        }
        if !result.probabilities.isEmpty {
            let failure = result.options.failureProbabilities
            table(failure ? "Вероятность отказа" : "Вероятность выживания", predictors + ["Время"] + headers,
                  result.probabilities.map { $0.profile.map(\.text) + [number($0.at)] + values(failure ? $0.estimate : $0.survival) })
        }
    }

    private func table(_ name: String, _ header: [String], _ rows: [[String]]) -> some View {
        let size = export ? 100 : 40
        let lastPage = max(0, (rows.count - 1) / size)
        let page = Binding(get: { min(pages[name, default: 0], lastPage) }, set: { pages[name] = $0 })
        let offset = size * page.wrappedValue
        return VStack(alignment: .leading, spacing: 6) {
            Text(name).font(.subheadline.weight(.semibold))
            AnalysisResultsTable(header: header, rows: Array(rows.dropFirst(offset).prefix(size)), scrolls: !export)
            if lastPage > 0 {
                if export { Text("Первые \(size) из \(rows.count) строк").font(.caption) }
                else { Stepper("Страница \(page.wrappedValue + 1) из \(lastPage + 1)", value: page, in: 0...lastPage) }
            }
        }
    }

    private func plot(_ graph: LifeRegression.Graph, points: [LifeRegression.Point]) -> some View {
        let bands = result.confidenceBands[graph] ?? []
        func coordinate(_ value: Double) -> Double {
            graph == .coxSnell ? log(max(value, Double.leastNormalMagnitude)) : value
        }
        let limits = points.flatMap { [$0.value, $0.theoretical] }
            + bands.flatMap { [$0.lower, $0.upper, $0.theoretical].compactMap { $0 } }
        let coordinates = limits.map(coordinate)
        let first = coordinates.min() ?? 0, last = coordinates.max() ?? 1
        let padding = max((last - first) * 0.06, 1e-8)
        return VStack(alignment: .leading, spacing: 8) {
            Text(graph.title).font(.subheadline.weight(.semibold))
            Chart {
                ForEach([first, last], id: \.self) { endpoint in
                    LineMark(x: .value("Остаток", endpoint), y: .value("Квантиль", endpoint), series: .value("Ряд", "Модель"))
                        .foregroundStyle(.secondary.opacity(0.65))
                        .lineStyle(StrokeStyle(lineWidth: 1, dash: [5, 3]))
                }
                ForEach(bands.indices, id: \.self) { index in
                    let band = bands[index]
                    if let lower = band.lower {
                        LineMark(x: .value("Остаток", coordinate(lower)), y: .value("Квантиль", coordinate(band.theoretical)), series: .value("Ряд", "Нижняя"))
                            .foregroundStyle(Color.accentColor.opacity(0.38))
                    }
                    if let upper = band.upper {
                        LineMark(x: .value("Остаток", coordinate(upper)), y: .value("Квантиль", coordinate(band.theoretical)), series: .value("Ряд", "Верхняя"))
                            .foregroundStyle(Color.accentColor.opacity(0.38))
                    }
                }
                ForEach(points.indices, id: \.self) { index in
                    let point = points[index]
                    PointMark(x: .value("Остаток", coordinate(point.value)), y: .value("Квантиль", coordinate(point.theoretical)))
                        .foregroundStyle(Color.accentColor)
                        .accessibilityLabel("Вероятность \(point.probability.formatted(.percent))")
                }
            }
            .chartXScale(domain: (first - padding)...(last + padding))
            .chartYScale(domain: (first - padding)...(last + padding))
            .chartXAxisLabel(graph == .coxSnell ? "Логарифм наблюдаемого остатка" : "Наблюдаемый остаток")
            .chartYAxisLabel(graph == .coxSnell ? "Логарифм теоретического квантиля" : "Теоретический квантиль")
            .frame(height: 270)
            .accessibilityLabel(Text(graph.title))
        }
    }

    private func values(_ estimate: LifeRegression.Estimate?) -> [String] {
        [number(estimate?.value), number(estimate?.standardError), number(estimate?.lower), number(estimate?.upper)]
    }

    private func number(_ value: Double?) -> String {
        guard let value else { return "—" }
        if value != 0, abs(value) < 0.00001 { return value.formatted(.number.notation(.scientific).precision(.significantDigits(1...4))) }
        return value.formatted(.number.precision(.significantDigits(1...7)))
    }
}
