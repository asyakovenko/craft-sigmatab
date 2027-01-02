import AppKit
import Charts
import SigmaCore
import SwiftUI
import UniformTypeIdentifiers

struct NormalCapabilityFields: View {
    enum Input: String, CaseIterable {
        case size = "Размер подгруппы", identifiers = "Метки подгрупп", acrossRows = "Подгруппы по строкам"
    }

    enum Transformation: String, CaseIterable {
        case none = "Без преобразования", boxCox = "Бокс — Кокс", johnson = "Джонсон"
    }

    struct Form {
        var input = Input.size
        var size = "5", identifier: String?
        var columns: Set<String> = []
        var lower = "", upper = "", target = "", historicalMean = "", historicalSigma = ""
        var historicalBetween = ""
        var span = "", tolerance = "", confidenceLevel = "", lambda = "", criterion = "", title = ""
        var lowerBoundary = false, upperBoundary = false
        var estimator = NormalCapability.Estimator.automatic
        var betweenEstimator = NormalCapability.Estimator.averageMovingRange
        var sixpackOptions = CapabilitySixpack.Options()
        var chartTestList = "1"
        var breakout = ""
        var method = NonnormalCapability.Method.zScore
        var naming = NonparametricCapability.Naming.sixSigma
        var scope = NormalCapability.Scope.both
        var confidence = NormalCapability.Confidence.none
        var withinCorrection = true, overallCorrection = false
        var percent = false, benchmark = false, showGraph = true
        var transformation = Transformation.none

        func settings(betweenWithin: Bool = false, sixpack: Bool = false) throws -> NormalCapability.Options {
            func number(_ raw: String, _ label: String) throws -> Double? {
                let text = raw.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: ",", with: ".")
                if text.isEmpty { return nil }
                guard let value = Double(text), value.isFinite else { throw SigmaError.invalid("Проверьте поле «\(label)».") }
                return value
            }
            var options = NormalCapability.Options(lower: try number(lower, "LSL"), upper: try number(upper, "USL"),
                                                   target: try number(target, "Цель"))
            options.lowerBoundary = lowerBoundary && options.lower != nil
            options.upperBoundary = upperBoundary && options.upper != nil
            options.boxCox = transformation == .boxCox
            options.lambda = options.boxCox ? try number(lambda, "λ") : nil
            if transformation == .johnson {
                options.johnsonCriterion = try number(criterion, "Порог p") ?? JohnsonTransformation.defaultCriterion
            } else if transformation == .none {
                options.historicalMean = try number(historicalMean, "Историческое среднее")
                options.historicalSigma = try number(historicalSigma, "Историческое σ")
            }
            options.estimator = transformation == .johnson ? .automatic : estimator
            if betweenWithin {
                var variation = BetweenWithinCapability.Options(historicalBetween: transformation == .none
                    ? try number(historicalBetween, "Историческое σ между подгруппами") : nil)
                variation.estimator = betweenEstimator
                options.betweenWithin = variation
            }
            let moving = betweenWithin ? betweenEstimator : options.estimator
            if sixpack || moving == .medianMovingRange || moving == .averageMovingRange {
                let length = try number(span, "Длина скользящего размаха") ?? 2
                guard let integer = Int(exactly: length) else { throw SigmaError.invalid("Размер окна должен быть целым.") }
                options.span = integer
            }
            options.withinCorrection = withinCorrection
            options.overallCorrection = overallCorrection
            options.tolerance = try number(tolerance, "Допуск") ?? 6
            options.naming = naming
            options.method = method
            options.scope = transformation == .johnson ? .overall : sixpack ? .both : scope
            options.confidence = sixpack ? .none : confidence
            options.confidenceLevel = (try number(confidenceLevel, "Уровень доверия") ?? 95) / 100
            options.percent = !sixpack && percent
            options.benchmark = benchmark
            options.showGraph = sixpack || showGraph
            if sixpack {
                var chart = sixpackOptions
                if !betweenWithin, let raw = try number(breakout, "Последние группы или строки") {
                    guard let count = Int(exactly: raw), count > 0 else { throw SigmaError.invalid("Укажите положительное целое число.") }
                    chart.breakout = count
                }
                chart.tests = try chartTestList.split(whereSeparator: { $0.isWhitespace || $0 == "," || $0 == ";" }).map {
                    guard let test = Int($0), (1...8).contains(test) else { throw SigmaError.invalid("Укажите номера тестов от 1 до 8.") }
                    return test
                }.sorted()
                options.sixpack = chart
            }
            let heading = title.trimmingCharacters(in: .whitespacesAndNewlines)
            options.graphTitle = heading.isEmpty ? nil : heading
            return options
        }
    }

    @Binding var form: Form
    var betweenWithin = false
    var sixpack = false

    var body: some View {
        AnalysisTextField.labeled("Нижняя граница (LSL)", text: $form.lower, hint: "Не задана")
        if !form.lower.isEmpty { Toggle("LSL — физическая граница", isOn: $form.lowerBoundary) }
        AnalysisTextField.labeled("Верхняя граница (USL)", text: $form.upper, hint: "Не задана")
        if !form.upper.isEmpty { Toggle("USL — физическая граница", isOn: $form.upperBoundary) }
        AnalysisTextField.labeled("Цель", text: $form.target, hint: "Не задана")
        Picker("Преобразование", selection: $form.transformation) {
            ForEach(Transformation.allCases.filter { !betweenWithin || $0 != .johnson }, id: \.self) { Text($0.rawValue).tag($0) }
        }
        if form.transformation == .boxCox {
            AnalysisTextField.labeled("λ", text: $form.lambda, hint: "Оценить")
        } else if form.transformation == .johnson {
            AnalysisTextField.labeled("Порог p", text: $form.criterion, hint: "0,10")
        }
        DisclosureGroup("Оценка вариации") {
            if form.transformation != .johnson {
                Picker("Внутригрупповое σ", selection: $form.estimator) {
                    Text("Авто").tag(NormalCapability.Estimator.automatic)
                    Text("Объединённое σ").tag(NormalCapability.Estimator.pooled)
                    Text("Средний размах").tag(NormalCapability.Estimator.ranges)
                    Text("Среднее стандартное отклонение").tag(NormalCapability.Estimator.deviations)
                    if !betweenWithin { movingMethods }
                }
                if betweenWithin { Picker("σ между подгруппами", selection: $form.betweenEstimator) { movingMethods } }
                let moving = betweenWithin ? form.betweenEstimator : form.estimator
                if sixpack || moving == .averageMovingRange || moving == .medianMovingRange {
                    AnalysisTextField.labeled("Длина скользящего размаха", text: $form.span, hint: "2")
                }
                Toggle(betweenWithin ? "Поправка для σ подгрупп" : "Поправка для внутригруппового σ", isOn: $form.withinCorrection)
            }
            Toggle("Поправка для общего σ", isOn: $form.overallCorrection)
            if form.transformation == .none {
                AnalysisTextField.labeled("Историческое среднее", text: $form.historicalMean, hint: "Оценить")
                AnalysisTextField.labeled("Историческое внутригрупповое σ", text: $form.historicalSigma, hint: "Оценить")
                if betweenWithin { AnalysisTextField.labeled("Историческое σ между подгруппами", text: $form.historicalBetween, hint: "Оценить") }
            }
        }
        if sixpack {
            DisclosureGroup("Контрольные карты") {
                if !betweenWithin {
                    Picker("Карта разброса подгрупп", selection: $form.sixpackOptions.dispersion) {
                        Text("По размеру подгруппы").tag(nil as CapabilitySixpack.Dispersion?)
                        ForEach(CapabilitySixpack.Dispersion.allCases, id: \.self) { Text($0.rawValue).tag(Optional($0)) }
                    }
                }
                if form.sixpackOptions.dispersion == nil {
                    Picker("σ внутри подгрупп до 8 точек", selection: $form.sixpackOptions.smallSubgroups) {
                        Text("Средний размах").tag(NormalCapability.Estimator.ranges)
                        deviationMethods
                    }
                }
                if form.sixpackOptions.dispersion != .range {
                    Picker(form.sixpackOptions.dispersion == .standardDeviation ? "Оценка σ для карты S" : "σ внутри подгрупп от 9 точек",
                           selection: $form.sixpackOptions.largeSubgroups) { deviationMethods }
                }
                Picker("Разброс средних подгрупп", selection: $form.sixpackOptions.movingRange) {
                    Text("Средний скользящий размах").tag(NormalCapability.Estimator.averageMovingRange)
                    Text("Медианный скользящий размах").tag(NormalCapability.Estimator.medianMovingRange)
                }
                AnalysisTextField.labeled("Номера тестов (1–8)", text: $form.chartTestList, hint: "1 2")
                if !betweenWithin {
                    AnalysisTextField.labeled("Последние группы или строки", text: $form.breakout, hint: "25")
                }
            }
        }
        DisclosureGroup("Отчёт") {
            if !sixpack && form.transformation == .johnson {
                LabeledContent("Вариация", value: "Общая")
            } else if !sixpack {
                Picker("Вариация", selection: $form.scope) {
                    ForEach(NormalCapability.Scope.allCases, id: \.self) { scope in
                        let name = betweenWithin && scope != .overall
                            ? (scope == .within ? "Между и внутри подгрупп" : "Общая и по подгруппам") : scope.rawValue
                        Text(name).tag(scope)
                    }
                }
            }
            AnalysisTextField.labeled("Допуск, σ", text: $form.tolerance, hint: "6")
            Picker("Индексы", selection: $form.naming) {
                ForEach(NonparametricCapability.Naming.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            if form.naming != .sixSigma {
                Picker("Метод", selection: $form.method) {
                    ForEach(NonnormalCapability.Method.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
            }
            Toggle("Показать Z.Bench", isOn: $form.benchmark)
            if !sixpack {
                Picker("Доли вне допуска", selection: $form.percent) {
                    Text("PPM").tag(false)
                    Text("Проценты").tag(true)
                }
                Picker("Доверительные интервалы", selection: $form.confidence) {
                    ForEach(NormalCapability.Confidence.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                if form.confidence != .none { AnalysisTextField.labeled("Уровень доверия, %", text: $form.confidenceLevel, hint: "95") }
                Toggle("Показать гистограмму", isOn: $form.showGraph)
            }
            if sixpack || form.showGraph { AnalysisTextField.labeled(sixpack ? "Заголовок отчёта" : "Заголовок графика", text: $form.title) }
        }
    }

    @ViewBuilder private var movingMethods: some View {
        Text("Средний скользящий размах").tag(NormalCapability.Estimator.averageMovingRange)
        Text("Медианный скользящий размах").tag(NormalCapability.Estimator.medianMovingRange)
        Text("Последовательные разности").tag(NormalCapability.Estimator.successive)
    }

    @ViewBuilder private var deviationMethods: some View {
        Text("Среднее стандартное отклонение").tag(NormalCapability.Estimator.deviations)
        Text("Объединённое σ").tag(NormalCapability.Estimator.pooled)
    }
}

struct NormalCapabilityView: View {
    let result: NormalCapability.Result
    let accent: Color
    let store: (([Column]) -> Void)?
    @State private var issue: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text(result.sixpack == nil ? "Показатели пригодности" : "Графики диагностики").font(.headline)
                Spacer()
                if let store {
                    Button("Записать на лист") {
                        store(NormalCapability.Output.allCases.filter { result.options.betweenWithin != nil || !$0.betweenWithinOnly }
                            .map { $0.column(for: [result]) })
                    }
                }
                if result.options.showGraph { Button("Сохранить PNG", action: save) }
            }
            if let issue { Text(issue).font(.callout).foregroundStyle(.red) }
            NormalCapabilityReport(result: result, accent: accent)
        }
    }

    @MainActor private func save() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        panel.nameFieldStringValue = result.sixpack != nil ? (result.options.betweenWithin == nil ? "SIXPACK.png" : "BWSIXPAC.png")
            : result.options.betweenWithin == nil ? "CAPA.png" : "BWCAPA.png"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            guard let data = Self.render(result, format: .png, dpi: nil) else {
                throw SigmaError.invalid("Не удалось сформировать отчёт.")
            }
            try data.write(to: url, options: .atomic)
            issue = nil
        } catch { issue = error.localizedDescription }
    }

    @MainActor static func save(_ export: SessionCommands.GraphExport, beside project: URL?) throws -> Int {
        guard case .normalCapability(let reports, let format, let dpi) = export.plot else {
            throw SigmaError.invalid("GSAVE не получил отчёт о нормальной пригодности.")
        }
        let destination = SessionGraphFile.url(for: export.path, beside: project, fileExtension: format.fileExtension)
        let base = destination.deletingPathExtension().lastPathComponent.prefix(5)
        let urls = reports.count == 1 ? [destination] : reports.indices.map {
            destination.deletingLastPathComponent()
                .appendingPathComponent(base + String(format: "%03d", $0 + 1)).appendingPathExtension(format.fileExtension)
        }
        try SessionGraphFile.write(to: urls) { render(reports[$0], format: format, dpi: dpi) }
        return reports.count
    }

    @MainActor private static func render(
        _ result: NormalCapability.Result, format: SessionCommands.GraphExport.RasterFormat, dpi: Double?
    ) -> Data? {
        let figure = VStack(alignment: .leading, spacing: 14) {
            Text(result.sixpack == nil ? result.options.windowTitle ?? result.analysisTitle
                 : result.options.graphTitle ?? result.options.windowTitle ?? result.analysisTitle).font(.title.bold())
            Text(result.inputs.joined(separator: " · ")).font(.callout).foregroundStyle(.secondary)
            NormalCapabilityReport(result: result, accent: .blue, forExport: true)
        }.padding(22).frame(width: result.sixpack == nil ? 860 : 1080).background(.white).environment(\.colorScheme, .light)
        return SessionGraphFile.raster(figure, format: format, dpi: dpi)
    }
}

struct NormalCapabilityReport: View {
    let result: NormalCapability.Result
    let accent: Color
    var forExport = false
    private var options: NormalCapability.Options { result.options }
    private var subgroupCurve: String { options.betweenWithin == nil ? "Внутригрупповая" : "Между и внутри" }

    var body: some View {
        if let sixpack = result.sixpack {
            CapabilitySixpackView(result: result, diagnostics: sixpack, accent: accent, forExport: forExport)
        } else {
            standardReport
        }
    }

    private var standardReport: some View {
        VStack(alignment: .leading, spacing: 14) {
            measurements
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .top, spacing: 14) {
                    if let within = result.within { indices(within, within: true).fixedSize(horizontal: true, vertical: false) }
                    if let overall = result.overall { indices(overall, within: false).fixedSize(horizontal: true, vertical: false) }
                }
                VStack(alignment: .leading, spacing: 14) {
                    if let within = result.within { indices(within, within: true) }
                    if let overall = result.overall { indices(overall, within: false) }
                }
            }
            Text("Изделия вне допуска · \(options.units)").font(.headline)
            let headers = ["Группа", "Наблюдаемые"] + (result.within == nil ? [] : [options.betweenWithin == nil ? "Внутригрупповые" : subgroupCurve])
                + (result.overall == nil ? [] : ["Общие"])
            AnalysisResultsTable(header: headers, rows: [
                performance("Ниже LSL", result.observed.below, result.within?.expected.below, result.overall?.expected.below),
                performance("Выше USL", result.observed.above, result.within?.expected.above, result.overall?.expected.above),
                performance("Всего", result.observed.total, result.within?.expected.total, result.overall?.expected.total)
            ], scrolls: !forExport)
            if options.showGraph { CapabilityHistogram(result: result, accent: accent) }
            if let probability = result.probability {
                NormalProbabilityPlotView(plot: probability, count: result.count,
                                          title: "Нормальный вероятностный график", accent: accent, showsTest: true)
            }
        }
    }

    private var measurements: some View {
        var rows = [["Наблюдения", result.count.formatted()], ["Подгруппы", result.subgroups.formatted()],
                    ["Пропуски", result.missing.formatted()], ["Среднее выборки", number(result.sampleMean)],
                    ["LSL", number(options.lower)], ["USL", number(options.upper)], ["Цель", number(options.target)]]
        if let components = result.components {
            rows += [["σ внутри подгрупп", number(components.within)], ["σ между подгруппами", number(components.between)],
                     ["Суммарное σ подгрупп", number(components.combined)]]
            if let used = components.groupsUsedBetween, let size = components.commonSize, used < result.subgroups {
                rows.append(["Подгруппы для оценки σ между", "\(used) из \(result.subgroups) · размер \(size)"])
            }
        } else if let within = result.within { rows.append(["Внутригрупповое σ", number(within.sigma)]) }
        if let overall = result.overall { rows.append(["Общее σ", number(overall.sigma)]) }
        if let lambda = result.lambda { rows.append(["λ Бокса — Кокса", number(lambda)]) }
        else if let parameters = result.johnsonParameters {
            rows += [["Среднее после преобразования", number(result.mean)],
                     ["Семейство Джонсона", parameters.family.rawValue], ["γ", number(parameters.gamma)],
                     ["η", number(parameters.eta)], ["ε", number(parameters.epsilon)]]
            if let johnson = result.johnson {
                rows += [["Z подбора", number(johnson.z)], ["p после преобразования", number(johnson.test.pValue)]]
            }
            if let lambda = parameters.lambda { rows.append(["λ Джонсона", number(lambda)]) }
        } else if options.johnsonCriterion != nil { rows.append(["Проверка Джонсона", "Исходные данные прошли проверку"]) }
        else if options.historicalMean != nil { rows.append(["Историческое среднее", number(result.mean)]) }
        return VStack(alignment: .leading, spacing: 7) {
            Text("Данные процесса").font(.headline)
            AnalysisResultsTable(header: ["Показатель", "Значение"], rows: rows, scrolls: !forExport)
        }
    }

    private func indices(_ model: NormalCapability.Model, within: Bool) -> some View {
        let width = options.tolerance / 2
        let names = result.labels(within: within)
        let bounds = options.benchmark ? NormalCapability.Confidence.none : options.confidence
        var headers = ["Индекс", "Оценка"]
        if bounds != .none { headers.append("Нижняя") }
        if bounds == .two { headers.append("Верхняя") }
        func row(_ name: String, _ estimate: Double?, _ limits: NormalCapability.Limits? = nil) -> [String] {
            var row = [name, number(estimate)]
            if bounds != .none { row.append(number(limits?.lower)) }
            if bounds == .two { row.append(number(limits?.upper)) }
            return row
        }
        let rows = options.benchmark ? [row(names[0], model.benchmark), row(names[1], model.lower.map { $0 * width }),
                                        row(names[2], model.upper.map { $0 * width })]
            : [row(names[0], model.spread?.estimate, model.spread), row(names[1], model.lower),
               row(names[2], model.upper), row(names[3], model.centered?.estimate, model.centered)]
                + (within || options.johnsonCriterion != nil || options.johnsonParameters != nil ? [] : [row("Cpm", result.cpm?.estimate, result.cpm)])
        return VStack(alignment: .leading, spacing: 7) {
            Text(within ? (options.betweenWithin == nil ? "Внутригрупповая пригодность" : "Между и внутри подгрупп")
                 : "Общая пригодность").font(.headline)
            AnalysisResultsTable(header: headers, rows: rows, scrolls: !forExport)
        }
    }

    private func performance(_ title: String, _ observed: Double?, _ within: Double?, _ overall: Double?) -> [String] {
        let values = [observed] + (result.within == nil ? [] : [within]) + (result.overall == nil ? [] : [overall])
        return [title] + values.map { number($0.map { $0 * options.multiplier }) }
    }

    private func number(_ value: Double?) -> String {
        Self.display(value, digits: 7)
    }

    static func display(_ value: Double?, digits: Int) -> String {
        guard let value, value.isFinite else { return "—" }
        if value == 0 { return 0.formatted() }
        if abs(value) >= 1e9 { return AnalysisMetric.reportText(value, precise: true) }
        if abs(value) < 1e-6 {
            return value.formatted(.number.notation(.scientific).precision(.significantDigits(1...8)))
        }
        return value.formatted(.number.precision(.fractionLength(0...digits)))
    }
}
