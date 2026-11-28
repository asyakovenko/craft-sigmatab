import AppKit
import Charts
import SigmaCore
import SwiftUI

struct ExpandedGageFields: View {
    struct Form {
        var formula = "", partTerms = ""
        var fixed = Set<String>()
        var chartFactors = Set<String>(), mainFactors = Set<String>(), interactionFactors = Set<String>()
        var settings = GageRRFields.Form()
        var sections = ExpandedGage.Options().sections

        func analysis(in sheet: Worksheet, response: Column, part: String, operatorID: String?) throws -> AnalysisRun {
            let fallback = [part, operatorID].compactMap { $0 }.joined(separator: " | ")
            let input = formula.trimmingCharacters(in: .whitespacesAndNewlines)
            let (factors, model) = try ExpandedGage.worksheetModel(input.isEmpty ? fallback : input, in: sheet,
                                                                 fixed: fixed, partVariation: partTerms)
            var options = ExpandedGage.Options()
            options.gage = try settings.options(columns: sheet.columns.filter { $0.kind == .numeric })
            options.sections = sections
            if options.gage.measureRisk == true { options.sections.insert(.risk) }
            let ids = factors.map(\.id)
            if !chartFactors.isEmpty { options.chartFactors = ids.filter { chartFactors.contains($0) && $0 != part } }
            if !mainFactors.isEmpty { options.mainEffects = ids.filter { mainFactors.contains($0) } }
            if !interactionFactors.isEmpty { options.interactions = ids.filter { interactionFactors.contains($0) } }
            return try ExpandedGage.fit(response: response, factors: factors, partID: part, operatorID: operatorID,
                                        model: model, options: options, cancellation: Task.checkCancellation).report(in: sheet)
        }
    }

    @Binding var form: Form
    let factors: [Column]
    let numeric: [Column]
    let partID: String?

    var body: some View {
        TextField("Члены модели", text: $form.formula, prompt: Text("Детали и операторы"))
        Text("Например, C1|C2|C3 - C1*C2*C3. Для вложения используйте C2(C1).")
            .font(.caption).foregroundStyle(.secondary)
        DisclosureGroup("Факторы и компоненты") {
            TextField("Дополнительные члены вариации деталей", text: $form.partTerms, prompt: Text("Например, C3"))
            factorSelection("Фиксированные факторы", selection: $form.fixed)
        }
        GageRRFields(form: $form.settings, expanded: true, columns: numeric)
        DisclosureGroup("Таблицы") {
            ForEach(ExpandedGage.Section.allCases.filter { $0 != .risk }) { section in
                Toggle(section.title, isOn: Binding(get: { form.sections.contains(section) }, set: { selected in
                    if selected { form.sections.insert(section) }
                    else { form.sections.remove(section) }
                }))
            }
        }
        DisclosureGroup("Факторы графиков") {
            factorSelection("Карты X̄ и R", selection: $form.chartFactors, excluded: partID, maximum: 2)
            factorSelection("Измерения по факторам", selection: $form.mainFactors)
            factorSelection("Парные взаимодействия", selection: $form.interactionFactors)
        }
    }

    private func factorSelection(_ title: String, selection: Binding<Set<String>>, excluded: String? = nil,
                                 maximum: Int = .max) -> some View {
        DisclosureGroup(title) {
            ForEach(factors.filter { $0.id != excluded }) { factor in
                Toggle("\(factor.id)  \(factor.name)", isOn: Binding(
                    get: { selection.wrappedValue.contains(factor.id) },
                    set: { checked in
                        if checked { selection.wrappedValue.insert(factor.id) }
                        else { selection.wrappedValue.remove(factor.id) }
                    }))
                    .disabled(selection.wrappedValue.count >= maximum && !selection.wrappedValue.contains(factor.id))
            }
        }
    }
}

struct ExpandedGageView: View {
    let result: ExpandedGage.Result
    let accent: Color
    var store: (([Column]) -> Void)?
    @State private var issue: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Spacer()
                if let store {
                    Menu("На лист") {
                        ForEach(ExpandedGage.Statistic.allCases.filter { statistic in
                            result.storageColumn(statistic).values.contains { $0 != .missing }
                        }) { statistic in
                            Button(statistic.rawValue) { store([result.storageColumn(statistic)]) }
                        }
                    }
                }
                Button("Сохранить PNG", action: save)
            }
            if let issue { Text(issue).foregroundStyle(.red).font(.callout) }
            ExpandedGageReport(result: result, accent: accent)
        }
    }

    @MainActor static func render(_ result: ExpandedGage.Result) throws -> Data {
        let view = VStack(alignment: .leading, spacing: 12) {
            Text(ExpandedGage.title).font(.title.bold())
            ExpandedGageReport(result: result, accent: .blue, forExport: true)
        }.padding(22).frame(width: 1080).background(.white).environment(\.colorScheme, .light)
        guard let png = SessionGraphFile.raster(view, format: .png, dpi: nil) else {
            throw SigmaError.invalid("Не удалось сохранить расширенный отчёт Gage R&R.")
        }
        return png
    }

    @MainActor private func save() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        panel.nameFieldStringValue = "ExpandedGageRR.png"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try Self.render(result).write(to: url, options: .atomic)
            issue = nil
        } catch { issue = error.localizedDescription }
    }
}

private struct ExpandedGageReport: View {
    let result: ExpandedGage.Result
    let accent: Color
    var forExport = false
    private var sections: Set<ExpandedGage.Section> { result.options.sections }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Наблюдений \(result.observations.count) · факторов \(result.factors.count)")
                .font(.callout).foregroundStyle(.secondary)
            if result.omittedRows > 0 {
                Text("Строки с пропусками · \(result.omittedRows)").font(.callout).foregroundStyle(.secondary)
            }
            ForEach(result.options.gage.notes.keys.sorted(), id: \.self) { key in
                if let text = result.options.gage.notes[key] { Text(text).font(.callout) }
            }
            if sections.contains(.factors) { factorTable }
            if sections.contains(.anova) {
                anova(result.full, title: "ANOVA · все члены модели")
                if let reduced = result.reduced {
                    anova(reduced, title: "ANOVA · члены итоговой модели")
                    Text("Порог исключения взаимодействий · \(number(result.options.gage.alpha))")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            if forExport {
                HStack(alignment: .top, spacing: 22) { componentTables }
            } else {
                componentTables
            }
            if sections.contains(.distinct), let ndc = result.distinctCategories {
                LabeledContent(ExpandedGage.Section.distinct.title, value: ndc.formatted()).font(.callout.weight(.semibold))
            }
            if let risk = result.risk {
                table(ExpandedGage.Section.risk.title, headers: ["Решение", "Совместная", "Условная"], rows: [
                    ["Принять негодную деталь", number(risk.jointFalseAccept), number(risk.falseAcceptGivenBad)],
                    ["Отклонить годную деталь", number(risk.jointFalseReject), number(risk.falseRejectGivenGood)]
                ])
            }
            if let vda = result.vda5 { GageVDA5Table(result: vda, scrolls: !forExport) }
            if let title = result.options.gage.graphTitle { Text(title).font(.headline) }
            charts
        }
    }

    @ViewBuilder private var componentTables: some View {
        if sections.contains(.variance) { variance }
        if sections.contains(.study) { study }
    }

    private var factorTable: some View {
        table(ExpandedGage.Section.factors.title, headers: ["Фактор", "Эффект", "Уровни", "Значения"], rows: result.factors.map { factor in
            let context = factor.nestedIn.compactMap { id in result.factors.first(where: { $0.id == id })?.name }
            let name = context.isEmpty ? factor.name : "\(factor.name) (\(context.joined(separator: ", ")))"
            let first = factor.levels.prefix(8).map(\.text).joined(separator: ", ")
            let label = factor.levels.count > 8 ? "\(first), …" : first
            return [name, factor.fixed ? "Фиксированный" : "Случайный", factor.levels.count.formatted(), label]
        })
    }

    private func anova(_ rows: [ExpandedGage.ANOVARow], title: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            table(title, headers: ["Источник", "df", "Seq SS", "Adj SS", "Adj MS", "F", "p"], rows: rows.map { row in
                [row.source, row.df.formatted(), number(row.sequentialSS), number(row.adjustedSS),
                 number(row.meanSquare), number(row.f), probability(row.p) + (row.approximate ? " *" : "")]
            })
            if rows.contains(where: \.approximate) {
                Text("* Приближённый F-тест").font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private var variance: some View {
        let show = result.options.gage.showContribution
        return table(ExpandedGage.Section.variance.title, headers: ["Источник", "Дисперсия"] + (show ? ["% вклада"] : []),
                     rows: result.components.map { row in
            [label(row), number(row.variance)] + (show ? [number(row.contribution)] : [])
        })
    }

    private var study: some View {
        let study = result.options.gage.showStudyPercent
        let process = result.options.gage.useStudyVariation && result.components.contains { $0.percentProcess != nil }
        let tolerance = result.components.contains { $0.percentTolerance != nil }
        let headers = ["Источник", "SD", "Вариация"] + (study ? ["% исследования"] : [])
            + (process ? ["% процесса"] : []) + (tolerance ? ["% допуска"] : [])
        let rows = result.components.map { row -> [String] in
            var values = [label(row), number(row.sigma), number(row.studyVariation)]
            if study { values.append(number(row.percentStudy)) }
            if process { values.append(number(row.percentProcess)) }
            if tolerance { values.append(number(row.percentTolerance)) }
            return values
        }
        return table(ExpandedGage.Section.study.title, headers: headers, rows: rows)
    }

    private var charts: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: result.options.gage.separateCharts ? 580 : 296),
                                     spacing: 14, alignment: .top)], alignment: .leading, spacing: 14) {
            if sections.contains(.variation) { variation }
            ForEach(result.controlCharts.reversed()) { chart in
                ControlChartView(series: chart, accent: accent, interactive: !forExport, showsLimits: true)
            }
            ForEach(result.mainFactors, id: \.self) { id in
                if let index = result.factors.firstIndex(where: { $0.id == id }) { factorChart(index) }
            }
            ForEach(interactionPairs) { pair in interaction(pair.x, pair.series) }
        }
    }

    private var variation: some View {
        let options = result.options.gage
        let measures = [
            ("% вклада", options.showContribution, \ExpandedGage.Component.contribution),
            ("% исследования", options.showStudyPercent, \ExpandedGage.Component.percentStudy),
            ("% процесса", options.useStudyVariation, \ExpandedGage.Component.percentProcess),
            ("% допуска", true, \ExpandedGage.Component.percentTolerance)
        ]
        let plotted = result.components.filter { [.gage, .repeatability, .reproducibility, .part].contains($0.group) }
        let selected = measures.filter { _, shown, key in shown && plotted.contains { $0[keyPath: key] != nil } }
        return card("Компоненты вариации") {
            Chart(plotted) { component in
                ForEach(selected.map(\.0), id: \.self) { name in
                    if let item = selected.first(where: { $0.0 == name }), let value = component[keyPath: item.2] {
                        BarMark(x: .value("Доля", value), y: .value("Источник", component.name))
                            .foregroundStyle(by: .value("Показатель", name))
                            .position(by: .value("Показатель", name))
                    }
                }
            }.chartXAxisLabel("Доля, %")
        }
    }

    private struct Pair: Identifiable {
        let x: Int
        let series: Int
        var id: String { "\(x)-\(series)" }
    }

    private var interactionPairs: [Pair] {
        let indices = result.interactionFactors.compactMap { id in result.factors.firstIndex { $0.id == id } }
        return indices.indices.flatMap { i in indices.dropFirst(i + 1).map { Pair(x: indices[i], series: $0) } }
    }

    private struct Summary: Identifiable {
        let id: Int
        let level: String
        let by: String
        let mean: Double
        let low: Double
        let outliers: [Double]
        let q1: Double
        let median: Double
        let q3: Double
        let high: Double
        let values: [Double]
    }

    private func summaries(_ x: Int, _ by: Int? = nil) -> [Summary] {
        let groups = Dictionary(grouping: result.observations) { row in
            [row.levels[x]] + (by.map { [row.levels[$0]] } ?? [])
        }
        let factor = result.factors[x].levels
        let series = by.map { result.factors[$0].levels } ?? []
        let positions = Dictionary(uniqueKeysWithValues: factor.enumerated().map { ($0.element, $0.offset) })
        let layers = Dictionary(uniqueKeysWithValues: series.enumerated().map { ($0.element, $0.offset) })
        let keys = groups.keys.sorted { first, second in
            let firstLevel = positions[first[0]] ?? 0, secondLevel = positions[second[0]] ?? 0
            if firstLevel != secondLevel { return firstLevel < secondLevel }
            return (first.dropFirst().first.flatMap { layers[$0] } ?? 0) < (second.dropFirst().first.flatMap { layers[$0] } ?? 0)
        }
        return keys.enumerated().compactMap { index, key in
            guard let rows = groups[key], !rows.isEmpty else { return nil }
            let values = rows.map(\.value).sorted()
            let baseline = values[0]
            let mean = baseline + values.reduce(0.0) { $0 + ($1 - baseline) / Double(values.count) }
            func quantile(_ p: Double) -> Double {
                let rank = p * Double(values.count - 1)
                let index = Int(rank)
                return values[index] + (values[min(index + 1, values.count - 1)] - values[index]) * (rank - Double(index))
            }
            let q1 = quantile(0.25), q3 = quantile(0.75)
            let span = 1.5 * (q3 - q1)
            let low = values.first { $0 >= q1 - span } ?? baseline
            let high = values.last { $0 <= q3 + span } ?? values[values.count - 1]
            return Summary(id: index, level: key[0].text, by: key.dropFirst().first?.text ?? "",
                           mean: mean, low: low, outliers: values.filter { $0 < low || $0 > high },
                           q1: q1, median: quantile(0.5), q3: q3, high: high, values: values.count <= 9 ? values : [])
        }
    }

    private func factorChart(_ x: Int) -> some View {
        let values = summaries(x)
        return card("Измерения · \(result.factors[x].name)") {
            Chart(values) { value in
                if value.values.isEmpty {
                    RuleMark(x: .value("Уровень", value.level), yStart: .value("Минимум", value.low), yEnd: .value("Максимум", value.high))
                        .foregroundStyle(.secondary)
                    BarMark(x: .value("Уровень", value.level), yStart: .value("Q1", value.q1), yEnd: .value("Q3", value.q3), width: 10)
                        .foregroundStyle(accent.opacity(0.35))
                    PointMark(x: .value("Уровень", value.level), y: .value("Медиана", value.median))
                        .foregroundStyle(accent).symbolSize(21)
                    ForEach(value.outliers.indices, id: \.self) { index in
                        PointMark(x: .value("Уровень", value.level), y: .value("Выброс", value.outliers[index]))
                            .foregroundStyle(accent).symbol(.cross).symbolSize(25)
                    }
                } else {
                    ForEach(value.values.indices, id: \.self) { index in
                        PointMark(x: .value("Уровень", value.level), y: .value("Измерение", value.values[index]))
                            .foregroundStyle(accent.opacity(0.55)).symbolSize(12)
                    }
                }
                LineMark(x: .value("Уровень", value.level), y: .value("Среднее", value.mean))
                    .foregroundStyle(.primary)
            }
            .chartYScale(domain: .automatic(includesZero: false))
            .chartXAxis { AxisMarks(values: ticks(for: x)) }
        }
    }

    private func interaction(_ x: Int, _ series: Int) -> some View {
        let values = summaries(x, series)
        let name = result.factors[series].name
        return card("\(result.factors[x].name) × \(name)") {
            Chart(values) { value in
                LineMark(x: .value("Уровень", value.level), y: .value("Среднее", value.mean), series: .value(name, value.by))
                    .foregroundStyle(by: .value(name, value.by))
            }
            .chartYScale(domain: .automatic(includesZero: false))
            .chartXAxis { AxisMarks(values: ticks(for: x)) }
        }
    }

    private func ticks(for factor: Int) -> [String] {
        let levels = result.factors[factor].levels
        let step = max(1, (levels.count + 6) / 7)
        return stride(from: 0, to: levels.count, by: step).map { levels[$0].text }
    }

    private func card<Content: View>(_ title: String, @ViewBuilder chart: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.headline)
            chart().frame(height: 210)
        }.padding(10).background(.secondary.opacity(0.07), in: RoundedRectangle(cornerRadius: 10))
    }

    private func label(_ row: ExpandedGage.Component) -> String {
        row.group == .partTerm || row.group == .reproducibilityTerm ? "    " + row.name : row.name
    }

    private func table(_ title: String, headers: [String], rows: [[String]]) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(title).font(.headline)
            AnalysisResultsTable(header: headers, rows: rows, scrolls: !forExport)
        }
    }

    private func probability(_ value: Double?) -> String {
        guard let value, value > 0 && value < 0.0001 else { return number(value) }
        return String(format: "%.4g", value)
    }

    private func number(_ value: Double?) -> String { value?.formatted(.number.precision(.significantDigits(1...8))) ?? "—" }
}
