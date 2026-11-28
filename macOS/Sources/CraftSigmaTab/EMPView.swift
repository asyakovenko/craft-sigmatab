import AppKit
import Charts
import SigmaCore
import SwiftUI

struct EMPFields: View {
    struct Form {
        var options = EMP.Options()
        var alpha = "", increment = "", lower = "", upper = "", historical = ""

        func settings() throws -> EMP.Options {
            func number(_ input: String, _ label: String) throws -> Double? {
                let text = input.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: ",", with: ".")
                if text.isEmpty { return nil }
                guard let value = Double(text), value.isFinite else {
                    throw SigmaError.invalid("Проверьте поле «\(label)».")
                }
                return value
            }
            var settings = options
            settings.decisionAlpha = try number(alpha, "Уровень значимости графиков") ?? 0.05
            settings.increment = try number(increment, "Шаг измерений")
            if settings.method == .anova {
                settings.lowerSpec = try number(lower, "Нижний предел LSL")
                settings.upperSpec = try number(upper, "Верхний предел USL")
                settings.historicalSigma = try number(historical, "Историческое σ")
            }
            return settings
        }
    }

    @Binding var form: Form
    let hasOperators: Bool

    var body: some View {
        Picker("Метод оценки", selection: $form.options.method) {
            ForEach(GageRR.Method.allCases, id: \.self) { Text($0.rawValue).tag($0) }
        }
        DisclosureGroup("Параметры EMP") {
            if hasOperators { TextField("Уровень значимости графиков", text: $form.alpha, prompt: Text("0,05")) }
            TextField("Шаг измерений", text: $form.increment, prompt: Text("По данным"))
            if form.options.method == .anova {
                TextField("Нижний предел LSL", text: $form.lower)
                TextField("Верхний предел USL", text: $form.upper)
                if !form.lower.isEmpty || !form.upper.isEmpty {
                    TextField("Историческое σ", text: $form.historical)
                }
            }
        }
        DisclosureGroup("Таблицы и графики") {
            ForEach(EMP.Section.allCases.filter(available)) { section in
                Toggle(section.title, isOn: Binding(
                    get: { form.options.sections.contains(section) },
                    set: { shown in
                        if shown { form.options.sections.insert(section) }
                        else { form.options.sections.remove(section) }
                    }))
            }
        }
    }

    private func available(_ section: EMP.Section) -> Bool {
        switch section {
        case .parallelism, .mainEffects, .operatorDispersion: hasOperators
        case .risk: form.options.method == .anova && (!form.lower.isEmpty || !form.upper.isEmpty)
        default: true
        }
    }
}

struct EMPView: View {
    let result: EMP.Result
    let accent: Color
    var store: (([Column]) -> Void)?
    @State private var issue: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Spacer()
                if let store {
                    Menu("На лист") {
                        ForEach(EMP.Storage.allCases) { statistic in
                            Button(statistic.title) { store([result.storageColumn(statistic)]) }
                        }
                    }
                }
                Button("Сохранить PNG", action: save)
            }
            if let issue { Text(issue).foregroundStyle(.red).font(.callout) }
            EMPReport(result: result, accent: accent)
        }
    }

    @MainActor static func render(_ result: EMP.Result) throws -> Data {
        let figure = VStack(alignment: .leading, spacing: 12) {
            Text(EMP.title).font(.title.bold())
            EMPReport(result: result, accent: .blue, forExport: true)
        }.padding(22).frame(width: 1000).background(.white).environment(\.colorScheme, .light)
        guard let png = SessionGraphFile.raster(figure, format: .png, dpi: nil) else {
            throw SigmaError.invalid("Не удалось сохранить отчёт EMP.")
        }
        return png
    }

    @MainActor private func save() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        panel.nameFieldStringValue = "EMP.png"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try Self.render(result).write(to: url, options: .atomic)
            issue = nil
        } catch { issue = error.localizedDescription }
    }
}

private struct EMPReport: View {
    let result: EMP.Result
    let accent: Color
    var forExport = false
    private var sections: Set<EMP.Section> { result.sections }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("\(result.options.method.rawValue) · деталей \(result.study.partCount) · повторов \(result.study.repetitions)")
                .font(.callout).foregroundStyle(.secondary)
            if result.study.omittedRows > 0 {
                Text("Строки с пропусками · \(result.study.omittedRows)").font(.callout).foregroundStyle(.secondary)
            }
            if forExport {
                HStack(alignment: .top, spacing: 24) {
                    VStack(alignment: .leading, spacing: 16) {
                        variation
                        if sections.contains(.resolution) { resolution }
                    }
                    VStack(alignment: .leading, spacing: 16) {
                        if sections.contains(.statistics) { statistics }
                        risk
                    }
                }
            } else {
                variation
                if sections.contains(.statistics) { statistics }
                if sections.contains(.resolution) { resolution }
                risk
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 295), spacing: 14, alignment: .top)], spacing: 14) {
                if sections.contains(.variancePlot) { variancePlot }
                if sections.contains(.repeatability), let series = result.study.charts.last {
                    subgroupChart(series, title: EMP.Section.repeatability.title)
                }
                if sections.contains(.signal), let series = result.study.charts.first {
                    subgroupChart(series, title: EMP.Section.signal.title)
                }
                if sections.contains(.parallelism) { parallelism }
                if sections.contains(.mainEffects), let series = result.mainEffects {
                    decisionChart(series, title: EMP.Section.mainEffects.title)
                }
                if sections.contains(.operatorDispersion), let series = result.operatorDispersion {
                    let kind = series.kind == .range ? "ANOMR" : "ANOMS"
                    decisionChart(series, title: "\(EMP.Section.operatorDispersion.title) (\(kind))")
                }
            }
        }
    }

    @ViewBuilder private var variation: some View {
        if sections.contains(.variation) {
            table(EMP.Section.variation.title, columns: ["Источник", "Дисперсия", "% общей", "Ст. отклонение"],
                  rows: result.components.map {
                      [$0.source.rawValue, number($0.variance), number(result.contribution($0)), number($0.sigma)]
                  })
        }
    }

    @ViewBuilder private var risk: some View {
        if sections.contains(.risk), let risk = result.risk {
            table(EMP.Section.risk.title, columns: ["Решение", "Совместная вероятность", "Условная вероятность"],
                  rows: [
                      ["Принять негодную деталь", number(risk.jointFalseAccept), number(risk.falseAcceptGivenBad)],
                      ["Отклонить годную деталь", number(risk.jointFalseReject), number(risk.falseRejectGivenGood)]
                  ])
        }
    }

    private var statistics: some View {
        let baseline = ["Ошибка повторного измерения", number(result.testRetest), ""]
        let df = ["Степени свободы", number(result.degreesOfFreedom), ""]
        let error = ["Вероятная ошибка", number(result.probableError), ""]
        var rows = [baseline, df, error, icc("Внутриклассовая корреляция (ICC) без смещения", result.iccWithoutBias)]
        if result.study.operatorCount != nil {
            rows += [icc("ICC со смещением", result.iccWithBias), ["Влияние смещения", number(result.biasImpact), ""]]
        }
        if result.components.contains(where: { $0.source == .interaction }) {
            rows += [icc("ICC со смещением и взаимодействием", result.iccWithInteraction),
                     ["Влияние смещения и взаимодействия", number(result.interactionImpact), ""]]
        }
        return VStack(alignment: .leading, spacing: 10) {
            table("Статистики EMP", columns: ["Статистика", "Значение", "Класс"], rows: rows)
            table("Классификация измерительной системы",
                  columns: ["Класс", "ICC", "Затухание сигнала", "Тест 1", "Тесты 1, 5, 6, 8"],
                  rows: zip(EMP.Classification.allCases, [
                      ["0,80–1", "< 11%", "0,99–1", "1"],
                      ["0,50–0,80", "11–29%", "0,88–0,99", "1"],
                      ["0,20–0,50", "29–55%", "0,40–0,88", "0,92–1"],
                      ["0–0,20", "> 55%", "0,03–0,40", "0,08–0,92"]
                  ]).map { [$0.title] + $1 })
            Text("Тесты оценивают вероятность обнаружить сдвиг на 3σ в пределах 10 подгрупп.")
                .foregroundStyle(.secondary).font(.caption)
        }
    }

    private var resolution: some View {
        VStack(alignment: .leading, spacing: 6) {
            table(EMP.Section.resolution.title, columns: ["Показатель", "Значение"], rows: [
                ["Вероятная ошибка", number(result.probableError)],
                ["Нижняя граница шага", number(result.resolution.lowerBound)],
                ["Наименьший эффективный шаг", number(result.resolution.smallest)],
                ["Текущий шаг измерений", number(result.resolution.current)],
                ["Наибольший эффективный шаг", number(result.resolution.largest)]
            ])
            Text(result.resolution.guidance).font(.callout)
        }
    }

    private var variancePlot: some View {
        let plotted = result.components.filter { $0.source != .total }
        return chartCard(EMP.Section.variancePlot.title) {
            Chart(plotted) { component in
                if let contribution = result.contribution(component) {
                    BarMark(x: .value("Доля, %", contribution), y: .value("Источник", component.source.rawValue))
                        .foregroundStyle(accent)
                }
            }.chartXScale(domain: 0...100).chartXAxisLabel("Доля общей вариации, %")
        }
    }

    private var parallelism: some View {
        let groups = result.study.groups
        let p = result.study.partCount
        let parts = groups.prefix(p).map(\.part)
        return chartCard(EMP.Section.parallelism.title) {
            Chart(groups) { group in
                let name = group.operatorName ?? ""
                LineMark(x: .value("Деталь", group.id % p + 1), y: .value("Среднее", group.mean),
                         series: .value("Оператор", name))
                    .foregroundStyle(by: .value("Оператор", name))
                if p <= 30 {
                    PointMark(x: .value("Деталь", group.id % p + 1), y: .value("Среднее", group.mean))
                        .foregroundStyle(by: .value("Оператор", name))
                        .symbolSize(12)
                }
            }
            .chartXAxis {
                AxisMarks(values: .automatic(desiredCount: 5)) { value in
                    AxisGridLine()
                    AxisTick()
                    if let position = value.as(Int.self), parts.indices.contains(position - 1) {
                        AxisValueLabel { Text(parts[position - 1]) }
                    }
                }
            }
            .chartXAxisLabel("Деталь")
        }
    }

    private func subgroupChart(_ series: ControlChartSeries, title: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.headline)
            ControlChartView(series: series, accent: accent, interactive: !forExport, showsLimits: true)
        }
    }

    private func decisionChart(_ series: ControlChartSeries, title: String) -> some View {
        let labels = series.points.compactMap(\.label)
        let limits = series.points.first?.limits
        let center = limits?.center ?? (series.points.compactMap(\.value).reduce(0, +) / Double(max(1, labels.count)))
        let signals = series.points.filter { !$0.tests.isEmpty }.compactMap(\.label)
        return VStack(alignment: .leading, spacing: 6) {
            chartCard(title) {
                Chart {
                    RuleMark(y: .value("Среднее", center)).foregroundStyle(.secondary)
                    if let limits {
                        RuleMark(y: .value("Нижняя граница", limits.lower))
                            .foregroundStyle(.orange).lineStyle(StrokeStyle(dash: [5, 3]))
                        RuleMark(y: .value("Верхняя граница", limits.upper))
                            .foregroundStyle(.orange).lineStyle(StrokeStyle(dash: [5, 3]))
                    }
                    ForEach(series.points) { point in
                        if let value = point.value {
                            PointMark(x: .value("Оператор", point.index), y: .value("Значение", value))
                                .foregroundStyle(point.tests.isEmpty ? accent : .red)
                                .symbolSize(46)
                                .accessibilityLabel(point.label ?? "")
                        }
                    }
                }
                .chartXAxis {
                    AxisMarks(values: Array(stride(from: 1, through: labels.count, by: max(1, (labels.count + 6) / 7)))) { value in
                        AxisTick()
                        if let index = value.as(Int.self), labels.indices.contains(index - 1) {
                            AxisValueLabel(collisionResolution: .disabled) { Text(labels[index - 1]).lineLimit(1).truncationMode(.tail) }
                        }
                    }
                }
                .chartXScale(domain: 0.5...(Double(labels.count) + 0.5))
                .chartYScale(domain: .automatic(includesZero: false))
                .chartXAxisLabel("Оператор")
            }
            if let limits {
                Text("Нижняя \(number(limits.lower)) · среднее \(number(limits.center)) · верхняя \(number(limits.upper))")
                    .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            }
            if !signals.isEmpty {
                Text("За границами · \(signals.joined(separator: ", "))").font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private func chartCard<Content: View>(_ title: String, @ViewBuilder chart: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(title).font(.headline)
            chart().frame(height: 168)
        }
        .padding(9).background(.secondary.opacity(0.055), in: RoundedRectangle(cornerRadius: 8))
    }

    private func table(_ title: String, columns: [String], rows: [[String]]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.headline)
            AnalysisResultsTable(header: columns, rows: rows, scrolls: !forExport)
        }
    }

    private func icc(_ title: String, _ value: Double?) -> [String] {
        [title, number(value), value.map { EMP.Classification(icc: $0).title } ?? ""]
    }

    private func number(_ value: Double?) -> String {
        value?.formatted(.number.precision(.significantDigits(1...8))) ?? "—"
    }
}
