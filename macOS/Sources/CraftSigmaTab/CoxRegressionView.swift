import AppKit
import Charts
import SigmaCore
import SwiftUI

struct CoxRegressionFields: View {
    struct Form: Sendable {
        var response: String?, entry: String?, censor: String?, subject: String?, cluster: String?
        var arjas: String?, martingale: String?
        var censorValue: Cell?
        var continuous: [String] = [], categorical: [String] = [], strata: [String] = []
        var references: [String: Cell] = [:]
        var profileSources: [String: String] = [:]
        var interactions = "", confidence = "95", iterations = "25"
        var alphaEnter = "", alphaRemove = ""
        var options = CoxRegression.Options()

        func result(in sheet: Worksheet, cancellation: () throws -> Void) throws -> CoxRegression.Result {
            func find(_ id: String?) -> Column? { sheet.columns.first { $0.id == id } }
            guard let response = find(response), !options.countingProcess || find(entry) != nil,
                  let maximum = Int(iterations.trimmingCharacters(in: .whitespaces)) else {
                throw SigmaError.invalid("Выберите столбцы времени и укажите предел итераций.")
            }
            let continuousColumns = continuous.compactMap(find), categoricalColumns = categorical.compactMap(find)
            let predictors = continuousColumns + categoricalColumns
            guard predictors.count == continuous.count + categorical.count, !predictors.isEmpty else {
                throw SigmaError.invalid("Выберите предикторы для модели Кокса.")
            }
            let parser = ReliabilityDistributionIDFields.Form()
            var settings = options
            settings.confidence = try (parser.number(confidence) ?? 95) / 100
            settings.iterations = maximum
            if var selection = settings.selection {
                selection.alphaEnter = try parser.number(alphaEnter)
                selection.alphaRemove = try parser.number(alphaRemove)
                settings.selection = selection
            }
            if settings.countingProcess {
                settings.survivalPlot = false
                settings.tables.remove(.survival)
                settings.profiles = []
            } else if settings.survivalPlot && !profileSources.isEmpty {
                let profiles = predictors.map { find(profileSources[$0.id]) }
                let count = profiles.compactMap { source in source?.values.lastIndex { $0 != .missing }.map { $0 + 1 } }.max() ?? 0
                guard count <= 100 else { throw SigmaError.invalid("Выберите до 100 строк с профилями.") }
                settings.profiles = (0..<count).map { i in profiles.map { $0.flatMap { i < $0.values.count ? $0.values[i] : nil } ?? .missing } }
            }
            var terms = predictors.map { RegressionTerm([$0.id]) }
            let ids = Set(predictors.map(\.id))
            for term in interactions.uppercased().split(whereSeparator: { $0.isWhitespace || $0 == ";" }) {
                let elements = term.split(separator: "*", omittingEmptySubsequences: false).map(String.init)
                guard elements.count >= 2, elements.allSatisfy(ids.contains) else {
                    throw SigmaError.invalid("Укажите взаимодействия или степени через номера предикторов, например C2*C4.")
                }
                terms.append(RegressionTerm(elements))
            }
            let input = CoxRegression.Input(response: response, entry: find(entry), censor: find(censor), censorValue: censorValue,
                                            continuous: continuousColumns, categorical: categoricalColumns, strata: strata.compactMap(find),
                                            subject: settings.countingProcess ? find(subject) : nil,
                                            cluster: settings.robust ? find(cluster) : nil,
                                            arjas: [find(arjas)].compactMap { $0 }, variables: [find(martingale)].compactMap { $0 },
                                            references: settings.coding == .reference ? references : [:], terms: terms)
            return try CoxRegression.fit(input, options: settings, cancellation: cancellation)
        }
    }

    let sheet: Worksheet
    @Binding var form: Form

    var body: some View {
        let numeric = sheet.columns.filter { $0.kind == .numeric }
        Picker("Данные", selection: $form.options.countingProcess) {
            Text("Постоянные предикторы").tag(false)
            Text("Интервалы наблюдения").tag(true)
        }
        column(form.options.countingProcess ? "Конец интервала" : "Время наблюдения", $form.response, numeric, optional: false)
        column(form.options.countingProcess ? "Начало интервала" : "Время входа", $form.entry,
               numeric.filter { $0.id != form.response }, optional: !form.options.countingProcess)
        column("Индикатор цензурирования", $form.censor, sheet.columns)
        if let censor = sheet.columns.first(where: { $0.id == form.censor }) {
            level("Код цензурирования", $form.censorValue, censor)
        }
        if form.options.countingProcess { column("Идентификатор субъекта", $form.subject, sheet.columns) }
        DisclosureGroup("Предикторы", isExpanded: $showPredictors) {
            ForEach(sheet.columns) { source in
                Picker("\(source.id)  \(source.name)", selection: role(source.id)) {
                    Text("Исключить").tag(0)
                    if source.kind != .text { Text("Числовой").tag(1) }
                    Text("Фактор").tag(2)
                }
                if form.categorical.contains(source.id), form.options.coding == .reference {
                    level("Опорный уровень", Binding(get: { form.references[source.id] }, set: { form.references[source.id] = $0 }), source)
                        .padding(.leading)
                }
            }
            TextField("Взаимодействия и степени", text: $form.interactions, prompt: Text("C2*C4 C3*C3"))
        }
        DisclosureGroup("Модель и интервалы") {
            Picker("Совпавшие времена событий", selection: $form.options.ties) {
                ForEach(CoxRegression.Ties.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            Picker("Кодирование факторов", selection: $form.options.coding) {
                Text("Опорный уровень (1, 0)").tag(RegressionFactorCoding.reference)
                Text("Эффекты (−1, 0, +1)").tag(RegressionFactorCoding.effects)
            }
            column("Первая страта", stratum(0), sheet.columns)
            if !form.strata.isEmpty { column("Вторая страта", stratum(1), sheet.columns.filter { $0.id != form.strata.first }) }
            Toggle("Робастная ковариация", isOn: $form.options.robust)
            if form.options.robust { column("Идентификатор кластера", $form.cluster, sheet.columns) }
            Picker("Критерий для членов модели", selection: $form.options.termTest) {
                ForEach(CoxRegression.TermTest.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }.disabled(form.options.robust)
            TextField("Уровень доверия, %", text: $form.confidence)
            Picker("Доверительные границы", selection: $form.options.side) {
                ForEach(CoxRegression.Side.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            TextField("Максимум итераций", text: $form.iterations)
        }
        DisclosureGroup("Отбор предикторов") {
            Picker("Метод", selection: Binding(get: { form.options.selection?.method }, set: { method in
                form.options.selection = method.map { CoxRegression.Selection(method: $0) }
                if method == nil { form.options.tables.remove(.selection) }
                else { form.options.tables.insert(.selection) }
            })) {
                Text("Все члены модели").tag(CoxRegression.Selection.Method?.none)
                ForEach(CoxRegression.Selection.Method.allCases.filter { $0 != .validation }, id: \.self) {
                    Text($0.title).tag(Optional($0))
                }
            }
            if let method = form.options.selection?.method {
                if method == .forward || method == .stepwise { TextField("α для включения", text: $form.alphaEnter) }
                if method == .backward || method == .stepwise { TextField("α для исключения", text: $form.alphaRemove) }
                Toggle("Показывать коэффициенты по шагам", isOn: Binding(get: { form.options.selection?.showDetails ?? false },
                                                                         set: { form.options.selection?.showDetails = $0 }))
                if method == .information {
                    Toggle("Использовать BIC", isOn: Binding(get: { form.options.selection?.useBIC ?? false },
                                                           set: { form.options.selection?.useBIC = $0 }))
                }
                Toggle("Сохранять иерархию на каждом шаге", isOn: Binding(get: { form.options.selection?.hierarchy == .always },
                                                                         set: { form.options.selection?.hierarchy = $0 ? .always : .none }))
            }
        }
        DisclosureGroup("Графики и таблицы") {
            if !form.options.countingProcess {
                Toggle("Кривые выживания", isOn: $form.options.survivalPlot)
                Toggle("Таблица выживания", isOn: selectedTable(.survival))
                if form.options.survivalPlot || form.options.tables.contains(.survival) {
                    Toggle("Интервалы через log–log", isOn: $form.options.complementaryLogLog)
                }
                if form.options.survivalPlot {
                    ForEach(form.continuous + form.categorical, id: \.self) { id in
                        if let source = sheet.columns.first(where: { $0.id == id }) {
                            column("Профиль · " + source.name, Binding(get: { form.profileSources[id] }, set: { form.profileSources[id] = $0 }),
                                   sheet.columns.filter { $0.kind == source.kind })
                        }
                    }
                }
            }
            Toggle("Девианс-остатки и риск", isOn: $form.options.deviancePlot)
            column("Группы для графика Арьяса", $form.arjas, sheet.columns)
            column("Столбец для мартингальных остатков", $form.martingale, sheet.columns.filter { $0.kind != .text })
            if !form.strata.isEmpty { Toggle("График Андерсена", isOn: $form.options.andersenPlot) }
            Toggle("Проверка пропорциональности рисков", isOn: selectedTable(.proportion))
            if form.options.tables.contains(.proportion) {
                Picker("Преобразование времени", selection: $form.options.timeTransform) {
                    ForEach(CoxRegression.TimeTransform.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
            }
            Toggle("Уровни факторов", isOn: selectedTable(.levels))
            Toggle("Ход вычислений", isOn: selectedTable(.iterations))
        }
        .onChange(of: form.censor) { _, _ in form.censorValue = nil }
        .onChange(of: form.response) { _, value in
            if value == form.entry { form.entry = nil }
        }
    }

    @State private var showPredictors = true

    private func column(_ name: String, _ selection: Binding<String?>, _ columns: [Column], optional: Bool = true) -> some View {
        Picker(name, selection: selection) {
            Text(optional ? "Нет" : "Выберите столбец").tag(String?.none)
            ForEach(columns) { Text($0.name).tag(Optional($0.id)) }
        }
    }

    private func level(_ name: String, _ selection: Binding<Cell?>, _ column: Column) -> some View {
        Picker(name, selection: selection) {
            Text("По умолчанию").tag(Cell?.none)
            ForEach(BinaryLogistic.levels(in: column), id: \.self) { Text($0.text).tag(Optional($0)) }
        }
    }

    private func role(_ id: String) -> Binding<Int> {
        Binding(get: { form.continuous.contains(id) ? 1 : form.categorical.contains(id) ? 2 : 0 }, set: { role in
            form.continuous.removeAll { $0 == id }
            form.categorical.removeAll { $0 == id }
            if role == 1 { form.continuous.append(id) }
            if role == 2 { form.categorical.append(id) }
            if role != 2 { form.references[id] = nil }
            if role == 0 { form.profileSources[id] = nil }
        })
    }

    private func stratum(_ position: Int) -> Binding<String?> {
        Binding(get: { position < form.strata.count ? form.strata[position] : nil }, set: { value in
            if position < form.strata.count { form.strata.remove(at: position) }
            if let value { form.strata.insert(value, at: position) }
        })
    }

    private func selectedTable(_ table: CoxRegression.Table) -> Binding<Bool> {
        Binding(get: { form.options.tables.contains(table) }, set: { shown in
            if shown { form.options.tables.insert(table) }
            else { form.options.tables.remove(table) }
        })
    }
}

struct CoxRegressionView: View {
    let result: CoxRegression.Result
    var store: (([Column]) -> Void)?
    @State private var issue: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Button("Сохранить PNG", action: save)
                if store != nil {
                    Menu("Записать на лист") {
                        ForEach(CoxRegression.Output.allCases, id: \.self) { output in
                            Button(label(output)) { write { try result.columns(for: output) } }
                        }
                        Button("Матрица ковариации") { write { try result.columns(for: .covariance) } }
                        Button("Матрица корреляций") { write { try result.columns(for: .correlation) } }
                    }
                }
            }
            if let issue { Text(issue).foregroundStyle(.red) }
            CoxReport(result: result)
        }
    }

    private func label(_ output: CoxRegression.Output) -> String {
        switch output {
        case .coefficient: "Коэффициенты"
        case .error: "Стандартные ошибки"
        case .z: "Значения z"
        case .p: "Значения p"
        case .logLikelihood: "Логарифм правдоподобия"
        case .eventTime: "Преобразованное время событий"
        case .martingale: "Мартингальные остатки"
        case .deviance: "Девианс-остатки"
        case .schoenfeld: "Остатки Шёнфельда"
        case .scaledSchoenfeld: "Масштабированные остатки Шёнфельда"
        case .score: "Вклады в функцию счёта"
        case .dfbeta: "DFBeta"
        }
    }

    private func write(_ data: () throws -> [Column]) {
        do { store?(try data()); issue = nil }
        catch { issue = error.localizedDescription }
    }

    @MainActor static func render(_ result: CoxRegression.Result) throws -> Data {
        let figure = VStack(alignment: .leading, spacing: 16) {
            Text(CoxRegression.title).font(.title.bold())
            CoxReport(result: result, exporting: true)
        }
        .padding(24).frame(width: 1100).background(.white).environment(\.colorScheme, .light)
        guard let png = SessionGraphFile.raster(figure, format: .png, dpi: 144) else {
            throw SigmaError.invalid("Не удалось сформировать отчёт PNG.")
        }
        return png
    }

    @MainActor private func save() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        panel.nameFieldStringValue = "COXREGRESSION.png"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { try Self.render(result).write(to: url, options: .atomic); issue = nil }
        catch { issue = error.localizedDescription }
    }
}

private struct CoxReport: View {
    let result: CoxRegression.Result
    var exporting = false
    @State private var pages: [String: Int] = [:]

    var body: some View {
        let options = result.options
        VStack(alignment: .leading, spacing: 16) {
            if options.tables.contains(.method) {
                let format = options.countingProcess ? "Интервалы наблюдения" : "Постоянные предикторы"
                Text("\(format) · \(options.ties.rawValue) · \(options.confidence.formatted(.percent))")
                    .foregroundStyle(.secondary)
                if options.robust { Text("Робастные стандартные ошибки").font(.callout) }
            }
            if options.tables.contains(.censoring) { censoring }
            if options.tables.contains(.coefficients) { coefficients }
            if options.tables.contains(.summary) { summary }
            if options.tables.contains(.equation) {
                let terms = result.coefficients.map { coefficient in
                    let name = coefficient.name.contains(" = ") ? "[" + coefficient.name + "]" : coefficient.name
                    return "\(number(coefficient.value)) × \(name)"
                }
                Text("Логарифм относительного риска = " + (terms.isEmpty ? "0" : terms.joined(separator: " + ").replacingOccurrences(of: " + −", with: " − ")))
                    .font(.callout).textSelection(.enabled)
            }
            if options.tables.contains(.goodness) { tests("Согласие модели", result.goodness) }
            if options.tables.contains(.terms) { tests("Вклад членов модели", result.tests) }
            if options.tables.contains(.risks), !result.risks.isEmpty {
                table("Относительные риски", ["Предиктор", "Сравнение", "Отношение рисков", "Нижняя", "Верхняя"],
                      result.risks.map { [$0.predictor, $0.difference, number($0.ratio), number($0.lower), number($0.upper)] })
            }
            if options.tables.contains(.levels) {
                table("Уровни факторов", ["Фактор", "Опорный уровень", "Уровни"], result.predictors.filter(\.isCategorical).map {
                    [$0.name, $0.referenceLevel?.text ?? "—", $0.levels.map(\.text).joined(separator: ", ")]
                })
            }
            if options.tables.contains(.selection), let selection = options.selection {
                table(selection.method.title, ["Шаг", "Изменение", "p", "Лог. правдоподобия", "Критерий", "Модель"],
                      result.selectionSteps.enumerated().map { i, step in
                          [String(i), step.change ?? "Начальная модель", number(step.p), number(step.logLikelihood),
                           number(step.criterion), step.selected ? "Выбрана" : ""]
                      })
                if selection.showDetails {
                    let details = result.selectionSteps.enumerated().flatMap { index, step in
                        let coefficients = step.coefficients ?? []
                        return coefficients.map { [String(index), $0.name, number($0.value)] }
                    }
                    if !details.isEmpty { table("Коэффициенты по шагам", ["Шаг", "Член модели", "Оценка"], details) }
                }
            }
            if options.tables.contains(.iterations) {
                table("Итерации", ["Шаг", "Лог. правдоподобия"], result.steps.enumerated().map { [String($0.offset), number($0.element)] })
            }
            if options.survivalPlot, !result.survival.isEmpty { survivalChart }
            if options.tables.contains(.survival) { survivalTables }
            if options.tables.contains(.proportion), !result.proportionalHazards.isEmpty {
                table("Пропорциональность рисков · " + options.timeTransform.rawValue,
                      ["Член модели", "Ст. свободы", "Корреляция", "χ²", "p"],
                      result.proportionalHazards.map {
                          [$0.test.name, String($0.test.df), number($0.correlation), number($0.test.statistic), number($0.test.p)]
                      })
            }
            if options.deviancePlot { devianceChart }
            if !result.andersen.isEmpty { andersenChart }
            ForEach(result.diagnosticPlots.indices, id: \.self) { i in diagnosticChart(result.diagnosticPlots[i]) }
        }
    }

    private var censoring: some View {
        var rows = result.censoring.map {
            [$0.stratum.isEmpty ? "Все наблюдения" : $0.stratum.map(\.text).joined(separator: " · "),
             String($0.events), String($0.censored)]
        }
        if rows.count > 1 { rows.append(["Всего", String(result.events), String(result.censored)]) }
        let header = ["Страта", "События", "Цензурировано"]
        return VStack(alignment: .leading, spacing: 6) {
            table("Наблюдения", header, rows)
            if let censor = result.censorValue { Text("Код цензурирования · " + censor.text).font(.callout).foregroundStyle(.secondary) }
            if result.omitted > 0 { Text("Исключено строк · \(result.omitted)").font(.callout).foregroundStyle(.secondary) }
        }
    }

    private var coefficients: some View {
        let columns = ["Член модели", "Оценка", "Ст. ошибка", "z", "p", "Нижняя", "Верхняя"]
        return table("Коэффициенты", columns, result.coefficients.map {
            [$0.name, number($0.value), number($0.error), number($0.z), number($0.p), number($0.lower), number($0.upper)]
        })
    }

    private var summary: some View {
        let n = -2 * result.nullLogLikelihood
        return table("Сводка модели", ["Модель", "Лог. правдоподобия", "R²", "AIC", "AICc", "BIC"],
            [["Без предикторов", number(result.nullLogLikelihood), "—", number(n), number(n), number(n)],
             ["С предикторами", number(result.logLikelihood), result.pseudoRSquared?.formatted(.percent.precision(.fractionLength(2))) ?? "—",
              number(result.aic), number(result.correctedAIC), number(result.bic)]])
    }

    private func tests(_ title: String, _ tests: [RegressionChiSquareTest]) -> some View {
        table(title, ["Критерий", "Ст. свободы", "χ²", "p"], tests.map { [$0.name, String($0.df), number($0.statistic), number($0.p)] })
    }

    private func label(_ series: CoxRegression.Survival) -> String {
        let values = zip(result.predictors, series.profile).map { "\($0.name) = \($1.text)" }
        return (series.stratum.map(\.text) + values).joined(separator: " · ")
    }

    @ViewBuilder private var survivalTables: some View {
        ForEach(result.survival.indices, id: \.self) { i in
            let series = result.survival[i]
            table("Выживание · " + label(series), ["Время", "Под риском", "События", "Вероятность", "Нижняя", "Верхняя"],
                  series.points.map { [number($0.time), String($0.atRisk), String($0.events), number($0.value), number($0.lower), number($0.upper)] })
        }
    }

    private var survivalChart: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Кривые выживания").font(.subheadline.weight(.semibold))
            Chart {
                ForEach(result.survival.indices, id: \.self) { i in
                    let series = result.survival[i], name = label(series)
                    if let first = series.points.first, first.time > 0 {
                        LineMark(x: .value("Время", 0), y: .value("Выживание", 1), series: .value("Профиль", name))
                            .interpolationMethod(.stepEnd).foregroundStyle(by: .value("Профиль", name))
                    }
                    ForEach(series.points.indices, id: \.self) { j in
                        let point = series.points[j]
                        if result.survival.count == 1, let lower = point.lower, let upper = point.upper {
                            AreaMark(x: .value("Время", point.time), yStart: .value("Нижняя", lower), yEnd: .value("Верхняя", upper))
                                .interpolationMethod(.stepEnd).foregroundStyle(Color.accentColor.opacity(0.13))
                        }
                        LineMark(x: .value("Время", point.time), y: .value("Выживание", point.value), series: .value("Профиль", name))
                            .interpolationMethod(.stepEnd).foregroundStyle(by: .value("Профиль", name))
                    }
                }
            }
            .chartYScale(domain: 0.0...1.0)
            .chartYAxis {
                AxisMarks(values: [0.0, 0.25, 0.5, 0.75, 1.0]) {
                    AxisGridLine()
                    AxisValueLabel(format: FloatingPointFormatStyle<Double>.Percent())
                }
            }
            .chartXAxisLabel("Время наблюдения")
            .chartYAxisLabel("Вероятность выживания")
            .frame(height: 280)
        }
    }

    private var andersenChart: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("График Андерсена").font(.subheadline.weight(.semibold))
            Chart {
                ForEach(result.andersen.indices, id: \.self) { i in
                    let series = result.andersen[i]
                    ForEach(series.points.indices, id: \.self) { j in
                        let point = series.points[j]
                        LineMark(x: .value("Первая страта", point.x), y: .value("Другая страта", point.y),
                                 series: .value("Страты", series.name))
                            .foregroundStyle(by: .value("Страты", series.name))
                    }
                }
            }
            .chartXAxisLabel("Накопленный базовый риск первой страты")
            .chartYAxisLabel("Накопленный базовый риск сравниваемой страты")
            .frame(height: 260)
        }
    }

    private func diagnosticChart(_ plot: CoxRegression.DiagnosticPlot) -> some View {
        let arjas = plot.kind == .arjas
        let xLabel = arjas ? "Наблюдаемые события" : plot.column
        let yLabel = arjas ? "Ожидаемые события" : "Мартингальный остаток"
        let title = (arjas ? "График Арьяса" : "Мартингальные остатки") + " · " + plot.column
        let extent = plot.series.flatMap(\.points).map { max($0.x, $0.y) }.max() ?? 0
        return VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.subheadline.weight(.semibold))
            Chart {
                if arjas {
                    ForEach([0.0, extent], id: \.self) { edge in
                        LineMark(x: .value(xLabel, edge), y: .value(yLabel, edge), series: .value("Ряд", "45°"))
                            .foregroundStyle(.secondary.opacity(0.6)).lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 3]))
                    }
                } else { RuleMark(y: .value("Ноль", 0)).foregroundStyle(.secondary) }
                ForEach(plot.series.indices, id: \.self) { i in
                    let series = plot.series[i]
                    ForEach(series.points.indices, id: \.self) { j in
                        let point = series.points[j]
                        if arjas {
                            LineMark(x: .value(xLabel, point.x), y: .value(yLabel, point.y), series: .value("Уровень", series.name))
                                .foregroundStyle(by: .value("Уровень", series.name))
                        } else {
                            PointMark(x: .value(xLabel, point.x), y: .value(yLabel, point.y)).foregroundStyle(Color.accentColor)
                        }
                    }
                }
            }
            .chartXAxisLabel(xLabel)
            .chartYAxisLabel(yLabel)
            .frame(height: 260)
        }
    }

    private var devianceChart: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Девианс-остатки").font(.subheadline.weight(.semibold))
            Chart {
                RuleMark(y: .value("Ноль", 0)).foregroundStyle(.secondary)
                ForEach(result.diagnostics.indices, id: \.self) { i in
                    let row = result.diagnostics[i]
                    if let value = row.deviance {
                        PointMark(x: .value("Логарифм риска", row.riskScore), y: .value("Девианс", value))
                            .foregroundStyle(Color.accentColor)
                    }
                }
            }
            .chartXAxisLabel("Логарифм относительного риска")
            .chartYAxisLabel("Остаток")
            .frame(height: 260)
        }
    }

    private func table(_ name: String, _ header: [String], _ rows: [[String]]) -> some View {
        let size = exporting ? 100 : 36
        let last = max(0, (rows.count - 1) / size)
        let page = Binding(get: { min(pages[name, default: 0], last) }, set: { pages[name] = $0 })
        return VStack(alignment: .leading, spacing: 6) {
            Text(name).font(.subheadline.weight(.semibold))
            AnalysisResultsTable(header: header, rows: Array(rows.dropFirst(page.wrappedValue * size).prefix(size)), scrolls: !exporting)
            if last > 0 {
                if exporting { Text("Первые \(size) из \(rows.count) строк").font(.caption) }
                else { Stepper("Страница \(page.wrappedValue + 1) из \(last + 1)", value: page, in: 0...last) }
            }
        }
    }

    private func number(_ value: Double?) -> String {
        guard let value else { return "—" }
        if value != 0, abs(value) < 0.00001 { return value.formatted(.number.notation(.scientific).precision(.significantDigits(1...4))) }
        return value.formatted(.number.precision(.significantDigits(1...7)))
    }
}
