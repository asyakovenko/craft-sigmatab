import AppKit
import Charts
import SigmaCore
import SwiftUI
import UniformTypeIdentifiers

struct GageRRFields: View {
    struct Form {
        var method = GageRR.Method.anova
        var alpha = "", multiplier = "", historical = ""
        var tolerance = "", lower = "", upper = ""
        var useSpecLimits = false
        var measureRisk = false
        var useStudyVariation = false
        var separate = false
        var contribution = true, percentStudy = true
        var gage = "", notes = ""
        var showsVDA5 = false
        var resolution = "", calibration = "", linearity = "", repeatability = "", bias = "", otherFactors = ""
        var factorsColumnID: String?

        func options(nested: Bool = false, columns: [Column] = []) throws -> GageRR.Options {
            func number(_ raw: String, _ label: String) throws -> Double? {
                let text = raw.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: ",", with: ".")
                if text.isEmpty { return nil }
                guard let value = Double(text), value.isFinite else {
                    throw SigmaError.invalid("Проверьте поле «\(label)».")
                }
                return value
            }
            var option = GageRR.Options()
            if nested { option.design = .nested }
            option.method = nested ? .anova : method
            if !nested && method == .anova {
                option.alpha = try number(alpha, "Порог исключения взаимодействия") ?? 0.05
            }
            option.multiplier = try number(multiplier, "Множитель σ") ?? 6
            option.historicalSigma = try number(historical, "Историческое σ")
            option.useStudyVariation = useStudyVariation
            if useSpecLimits {
                option.lowerSpec = try number(lower, "LSL")
                option.upperSpec = try number(upper, "USL")
                if option.method == .anova, measureRisk, option.lowerSpec != nil || option.upperSpec != nil {
                    option.measureRisk = true
                }
            } else {
                option.tolerance = try number(tolerance, "Ширина допуска")
            }
            option.separateCharts = separate
            option.showContribution = contribution
            option.showStudyPercent = percentStudy
            if !gage.isEmpty { option.notes["GAGE"] = gage }
            if !notes.isEmpty { option.notes["MISC"] = notes }
            if showsVDA5 {
                var uncertainty = GageVDA5.Options()
                uncertainty.resolution = try number(resolution, "Разрешение")
                uncertainty.calibration = try number(calibration, "Калибровка")
                uncertainty.linearity = try number(linearity, "Линейность")
                uncertainty.referenceRepeatability = try number(repeatability, "Повторяемость на эталоне")
                uncertainty.bias = try number(bias, "Смещение")
                if let factorsColumnID {
                    guard let column = columns.first(where: { $0.id == factorsColumnID }) else {
                        throw SigmaError.invalid("Выберите столбец для uREST.")
                    }
                    uncertainty.otherFactors = try GageVDA5.factors(in: column)
                } else {
                    uncertainty.otherFactors = try otherFactors.split(whereSeparator: \.isWhitespace).compactMap {
                        try number(String($0), "Другие факторы")
                    }
                }
                option.vda5 = uncertainty
            }
            return option
        }
    }

    @Binding var form: Form
    var nested = false
    var expanded = false
    var columns: [Column] = []

    var body: some View {
        if !nested && !expanded {
            Picker("Метод оценки", selection: $form.method) {
                ForEach(GageRR.Method.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
        }
        Picker("Допуск", selection: $form.useSpecLimits) {
            Text("Ширина").tag(false)
            Text("Пределы").tag(true)
        }
        if form.useSpecLimits {
            TextField("Нижний предел LSL", text: $form.lower)
            TextField("Верхний предел USL", text: $form.upper)
            if (nested || form.method == .anova) && (!form.lower.isEmpty || !form.upper.isEmpty) {
                Toggle("Оценить ошибки классификации", isOn: $form.measureRisk)
            }
        } else {
            TextField("Ширина допуска", text: $form.tolerance, prompt: Text("Не задана"))
        }
        DisclosureGroup("Параметры исследования") {
            if !nested && form.method == .anova {
                TextField("Порог исключения взаимодействия", text: $form.alpha, prompt: Text("0,05"))
            }
            TextField("Множитель σ", text: $form.multiplier, prompt: Text("6"))
            TextField("Историческое σ", text: $form.historical)
            if !form.historical.isEmpty {
                Toggle("Оценивать общую вариацию по деталям", isOn: $form.useStudyVariation)
            }
            TextField("Средство измерения", text: $form.gage)
            TextField("Примечание", text: $form.notes)
            Toggle("Показывать графики по отдельности", isOn: $form.separate)
            Toggle("Показывать % вклада", isOn: $form.contribution)
            Toggle("Показывать % вариации исследования", isOn: $form.percentStudy)
        }
        DisclosureGroup("Неопределённость измерений · VDA 5") {
            Toggle("Рассчитать показатели VDA 5", isOn: $form.showsVDA5)
            if form.showsVDA5 {
                TextField("Разрешение прибора", text: $form.resolution)
                TextField("Калибровка uCAL", text: $form.calibration)
                TextField("Линейность uLIN", text: $form.linearity)
                TextField("Повторяемость на эталоне uEVR", text: $form.repeatability)
                TextField("Смещение uBI", text: $form.bias)
                Picker("Другие факторы uREST", selection: $form.factorsColumnID) {
                    Text("Ввести значения").tag(String?.none)
                    ForEach(columns) { column in
                        Text(column.name).tag(Optional(column.id))
                    }
                }
                if form.factorsColumnID == nil {
                    TextField("Значения через пробел", text: $form.otherFactors, prompt: Text("До 100 значений"))
                }
            }
        }
    }
}

struct GageRRView: View {
    let result: GageRR.Result
    let accent: Color
    @State private var issue: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Оценка измерительной системы").font(.headline)
                Spacer()
                Button("Сохранить PNG", action: save)
            }
            if let issue { Text(issue).foregroundStyle(.red).font(.callout) }
            GageRRReport(result: result, accent: accent)
        }
    }

    @MainActor static func render(_ result: GageRR.Result) throws -> Data {
        let figure = VStack(alignment: .leading, spacing: 14) {
            Text(result.title).font(.title.bold())
            GageRRReport(result: result, accent: .blue, forExport: true)
        }.padding(22).frame(width: 1000).background(.white).environment(\.colorScheme, .light)
        guard let image = SessionGraphFile.raster(figure, format: .png, dpi: nil) else {
            throw SigmaError.invalid("Не удалось сохранить отчёт Gage R&R.")
        }
        return image
    }

    @MainActor private func save() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        panel.nameFieldStringValue = "GageRR.png"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try Self.render(result).write(to: url, options: .atomic)
            issue = nil
        } catch { issue = error.localizedDescription }
    }
}

private struct GageRRReport: View {
    let result: GageRR.Result
    let accent: Color
    var forExport = false

    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            Text("\(result.options.method.rawValue) · \(result.partCount) деталей · \(result.repetitions) повторений")
                .font(.callout).foregroundStyle(.secondary)
            if result.omittedRows > 0 {
                Text("Строки с пропусками · \(result.omittedRows)").font(.callout).foregroundStyle(.secondary)
            }
            ForEach(result.options.notes.keys.sorted(), id: \.self) { key in
                if let note = result.options.notes[key] { Text(note).font(.callout) }
            }
            if !result.full.isEmpty {
                let title = result.isNested ? "Вложенная ANOVA"
                    : result.operatorCount == nil ? "Однофакторная ANOVA" : "ANOVA с взаимодействием"
                anova(result.full, title: title)
            }
            if let reduced = result.reduced { anova(reduced, title: "ANOVA без взаимодействия") }
            evaluation
            if let ndc = result.distinctCategories {
                LabeledContent("Число различимых категорий", value: ndc.formatted())
                    .font(.callout.weight(.semibold))
            }
            if let risk = result.risk { riskTable(risk) }
            if let uncertainty = result.vda5 { GageVDA5Table(result: uncertainty, scrolls: !forExport) }
            if let title = result.options.graphTitle { Text(title).font(.headline) }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: result.options.separateCharts ? 620 : 280), spacing: 12, alignment: .top)],
                      alignment: .leading, spacing: 12) {
                variation
                ForEach(result.charts.reversed()) { chart in
                    ControlChartView(series: chart, accent: accent, interactive: !forExport, showsLimits: true)
                }
                byFactor(byOperator: false)
                if result.operatorCount != nil {
                    byFactor(byOperator: true)
                    if !result.isNested { interaction }
                }
            }
        }
    }

    private func anova(_ rows: [GageRR.AnovaRow], title: String) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(title).font(.headline)
            AnalysisResultsTable(header: ["Источник", "Степени свободы", "SS", "MS", "F", "p"],
                                 rows: rows.map { [$0.source.rawValue, $0.df.formatted(), number($0.sumSquares),
                                                  number($0.meanSquare), number($0.f), number($0.p)] },
                                 scrolls: !forExport)
        }
    }

    private var evaluation: some View {
        let contribution = result.options.showContribution
        let study = result.options.showStudyPercent
        let tolerance = result.components.contains { $0.tolerancePercent != nil }
        let process = result.components.contains { $0.processPercent != nil }
        let columns: [(title: String, included: Bool, value: (GageRR.Component) -> Double?)] = [
            ("Дисперсия", true, { $0.variance }), ("% вклада", contribution, { $0.contribution }),
            ("SD", true, { $0.sigma }), ("Вариация", true, { $0.studyVariation }),
            ("% исследования", study, { $0.studyPercent }), ("% допуска", tolerance, { $0.tolerancePercent }),
            ("% процесса", process, { $0.processPercent })
        ]
        let visible = columns.filter(\.included)
        let header = ["Источник"] + visible.map(\.title)
        let rows = result.components.map { component in
            [component.source.rawValue] + visible.map { number($0.value(component)) }
        }
        return VStack(alignment: .leading, spacing: 7) {
            Text("Компоненты вариации").font(.headline)
            AnalysisResultsTable(header: header, rows: rows, scrolls: !forExport)
        }
    }

    private func riskTable(_ risk: GageMisclassification) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Text("Вероятности ошибок классификации").font(.headline)
            AnalysisResultsTable(header: ["Решение", "От всех изделий, %", "При известном состоянии, %"], rows: [
                ["Принять негодную деталь", number(risk.jointFalseAccept * 100), number(risk.falseAcceptGivenBad.map { $0 * 100 })],
                ["Отклонить годную деталь", number(risk.jointFalseReject * 100), number(risk.falseRejectGivenGood.map { $0 * 100 })]
            ], scrolls: !forExport)
        }
    }

    private var variation: some View {
        let components = result.components.filter { [.gage, .repeatability, .reproducibility, .partToPart].contains($0.source) }
        return card("Вклад источников вариации") {
            Chart {
                ForEach(components) { source in
                    if result.options.showContribution, let value = source.contribution {
                        bar(source, series: "Вклад", value: value)
                    }
                    if result.options.showStudyPercent, let value = source.studyPercent {
                        bar(source, series: "Исследование", value: value)
                    }
                    if let value = source.tolerancePercent { bar(source, series: "Допуск", value: value) }
                    if let value = source.processPercent { bar(source, series: "Процесс", value: value) }
                }
            }
            .chartXAxisLabel("%")
        }
    }

    private func bar(_ source: GageRR.Component, series: String, value: Double) -> some ChartContent {
        BarMark(x: .value("%", value), y: .value("Источник", source.source.rawValue))
            .foregroundStyle(by: .value("Показатель", series)).position(by: .value("Показатель", series))
    }

    private func byFactor(byOperator: Bool) -> some View {
        let factor: (GageRR.MeasurementGroup) -> String = { byOperator ? $0.operatorName ?? "" : $0.part }
        var seen = Set<String>()
        let levels = result.groups.map(factor).filter { seen.insert($0).inserted }
        let values = Dictionary(grouping: result.groups, by: factor)
        let boxes = values.compactMapValues { groups in
            groups.count * result.repetitions > 9 ? BoxPlotSummary.fit(groups.flatMap(\.measurements)) : nil
        }
        return card(byOperator ? "Измерения по операторам" : "Измерения по деталям") {
            Chart {
                ForEach(levels, id: \.self) { label in
                    if let groups = values[label] {
                        if let box = boxes[label] {
                            boxMarks(label: label, box: box)
                        } else {
                            ForEach(groups) { group in
                                ForEach(group.measurements.indices, id: \.self) { index in
                                    PointMark(x: .value("Группа", label), y: .value("Измерение", group.measurements[index]))
                                        .foregroundStyle(accent.opacity(0.5)).symbolSize(20)
                                }
                            }
                        }
                        let mean = groups.reduce(0.0) { $0 + $1.mean / Double(groups.count) }
                        LineMark(x: .value("Группа", label), y: .value("Среднее", mean))
                            .foregroundStyle(accent).symbol(.diamond)
                    }
                }
            }
            .chartXScale(domain: levels)
            .chartXAxis { factorAxis(axisLabels(levels)) }
            .chartYScale(domain: .automatic(includesZero: false))
        }
    }

    @ChartContentBuilder private func boxMarks(label: String, box: BoxPlotSummary) -> some ChartContent {
        RuleMark(x: .value("Группа", label), yStart: .value("Нижний ус", box.low), yEnd: .value("Верхний ус", box.high))
            .foregroundStyle(.secondary)
        RectangleMark(x: .value("Группа", label), yStart: .value("Первый квартиль", box.lowerQuartile),
                      yEnd: .value("Третий квартиль", box.upperQuartile), width: .fixed(22))
            .foregroundStyle(accent.opacity(0.3))
        PointMark(x: .value("Группа", label), y: .value("Медиана", box.median))
            .symbol { Rectangle().fill(.secondary).frame(width: 22, height: 1.5) }
        let step = max(1, (box.outliers.count + 124) / 125)
        ForEach(Array(stride(from: 0, to: box.outliers.count, by: step)), id: \.self) { index in
            PointMark(x: .value("Группа", label), y: .value("Выброс", box.outliers[index]))
                .foregroundStyle(accent).symbolSize(16)
        }
    }

    private var interaction: some View {
        card("Взаимодействие детали и оператора") {
            Chart(result.groups) { group in
                LineMark(x: .value("Деталь", group.part), y: .value("Среднее", group.mean))
                    .foregroundStyle(by: .value("Оператор", group.operatorName ?? ""))
                    .symbol(by: .value("Оператор", group.operatorName ?? ""))
            }
            .chartXAxis { factorAxis(axisLabels(result.groups.prefix(result.partCount).map(\.part))) }
            .chartYScale(domain: .automatic(includesZero: false))
        }
    }

    private func factorAxis(_ labels: [String]) -> some AxisContent {
        AxisMarks(values: labels) { value in
            AxisGridLine()
            AxisTick()
            if let label = value.as(String.self) {
                AxisValueLabel { Text(label).fixedSize() }
            }
        }
    }

    private func axisLabels(_ levels: [String]) -> [String] {
        let step = max(1, (levels.count + 6) / 7)
        return stride(from: 0, to: levels.count, by: step).map { levels[$0] }
    }

    private func card(_ heading: String, @ViewBuilder chart: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(heading).font(.headline)
            chart().frame(height: 190).accessibilityLabel(heading)
        }
        .padding(12)
        .background(.quaternary.opacity(0.32), in: RoundedRectangle(cornerRadius: 10))
    }

    private func number(_ value: Double?) -> String {
        value?.formatted(.number.precision(.fractionLength(0...5))) ?? "—"
    }
}
