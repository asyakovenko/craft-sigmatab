import AppKit
import Charts
import SigmaCore
import SwiftUI
import UniformTypeIdentifiers

struct AttributeAgreementFields: View {
    struct Form {
        var stacked = true
        var sampleID: String?
        var appraiserID: String?
        var responseID: String?
        var standardID: String?
        var nextResponseID: String?
        var responses: [String] = []
        var appraisers = "2", trials = "2", names = ""
        var confidence = "95", categoryOrder = ""
        var date = "", author = "", product = "", notes = ""
        var options = AttributeAgreement.Options()

        func study(in sheet: Worksheet) throws -> (AttributeAgreement.Input, Column?, AttributeAgreement.Options) {
            let input: AttributeAgreement.Input
            let columnToOrder: Column
            let standard = sheet.columns.first { $0.id == standardID }
            if stacked {
                guard let sample = sheet.columns.first(where: { $0.id == sampleID }),
                      let appraiser = sheet.columns.first(where: { $0.id == appraiserID }),
                      let response = sheet.columns.first(where: { $0.id == responseID }) else {
                    throw SigmaError.invalid("Выберите столбцы образцов, экспертов и оценок.")
                }
                input = .stacked(samples: sample, appraisers: appraiser, response: response)
                columnToOrder = response
            } else {
                guard let expertCount = Int(appraisers), let trialCount = Int(trials) else {
                    throw SigmaError.invalid("Укажите целое число экспертов и повторов.")
                }
                let selected = responses.compactMap { id in sheet.columns.first { $0.id == id } }
                guard let first = selected.first, selected.count == responses.count else {
                    throw SigmaError.invalid("Укажите столбцы оценок в порядке экспертов и повторов.")
                }
                let labels = lines(names)
                input = .wide(responses: selected, appraisers: expertCount, trials: trialCount,
                              names: labels.isEmpty ? nil : labels.map(Cell.text))
                columnToOrder = first
            }
            guard let percent = Double(confidence.replacingOccurrences(of: ",", with: ".")) else {
                throw SigmaError.invalid("Укажите доверительный уровень в процентах.")
            }
            var selectedOptions = options
            selectedOptions.confidence = percent / 100
            selectedOptions.disagreement = selectedOptions.disagreement && standard != nil
            let categories = lines(categoryOrder)
            if options.ordinal && !categories.isEmpty {
                selectedOptions.order = try categories.map {
                    if columnToOrder.kind == .text { return .text($0) }
                    guard let value = Double($0.replacingOccurrences(of: ",", with: ".")), value.isFinite else {
                        throw SigmaError.invalid("Используйте числа для порядка числовых категорий.")
                    }
                    return .number(value)
                }
            }
            selectedOptions.notes = ["DATE": date, "USER": author, "PRODUCT": product, "MISC": notes]
                .filter { !$0.value.isEmpty }
            return (input, standard, selectedOptions)
        }

        private func lines(_ text: String) -> [String] {
            text.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        }
    }

    @Binding var form: Form
    let columns: [Column]

    private var labels: [Column] { columns.filter { $0.kind != .dateSerial } }

    var body: some View {
        Picker("Формат данных", selection: $form.stacked) {
            Text("Один столбец оценок").tag(true)
            Text("Несколько столбцов оценок").tag(false)
        }
        if form.stacked {
            field("Образцы", selection: $form.sampleID, candidates: labels)
            field("Эксперты", selection: $form.appraiserID, candidates: labels)
            field("Оценки", selection: $form.responseID, candidates: labels)
        } else {
            wideFields
        }
        field("Эталон", selection: $form.standardID, candidates: labels, placeholder: "Без эталона")
        Toggle("Порядковые оценки", isOn: $form.options.ordinal)
        if form.options.ordinal {
            Text("Порядок категорий").font(.callout)
            TextField("От низшей к высшей, по одной на строку", text: $form.categoryOrder, axis: .vertical)
                .lineLimit(2...6)
                .help("Пустое поле использует порядок столбца или естественный порядок значений.")
        }
        DisclosureGroup("Параметры и вывод") {
            TextField("Доверительный уровень, %", text: $form.confidence)
            Toggle("Каппа Коэна, если применима", isOn: $form.options.cohen)
            Toggle("Таблица расхождений для двух категорий", isOn: $form.options.disagreement)
                .disabled(form.standardID == nil)
            Picker("Таблицы", selection: $form.options.brief) {
                Text("С коэффициентами").tag(2)
                Text("Только доли совпадений").tag(1)
                Text("Без таблиц").tag(0)
            }
            Toggle("График повторяемости", isOn: $form.options.withinGraph)
            Toggle("График совпадений с эталоном", isOn: $form.options.standardGraph)
            Toggle("Графики рядом при достаточной ширине", isOn: $form.options.together)
        }
        DisclosureGroup("Сведения об исследовании") {
            TextField("Дата", text: $form.date)
            TextField("Автор", text: $form.author)
            TextField("Изделие", text: $form.product)
            TextField("Примечание", text: $form.notes)
        }
    }

    private var wideFields: some View {
        VStack(alignment: .leading, spacing: 7) {
            TextField("Число экспертов", text: $form.appraisers)
            TextField("Повторов на эксперта", text: $form.trials)
            TextField("Имена экспертов, по одному на строку", text: $form.names, axis: .vertical)
                .lineLimit(2...6)
            field("Очередной столбец оценок", selection: $form.nextResponseID,
                  candidates: labels.filter { !form.responses.contains($0.id) })
            Button("Добавить столбец") {
                if let id = form.nextResponseID, !form.responses.contains(id) { form.responses.append(id) }
                form.nextResponseID = nil
            }
            .disabled(form.nextResponseID == nil)
            ForEach(form.responses.indices, id: \.self) { index in
                let id = form.responses[index]
                HStack {
                    Text(columns.first { $0.id == id }.map { "\($0.id)  \($0.name)" } ?? id)
                    Spacer()
                    Button("Выше", systemImage: "chevron.up") {
                        form.responses.swapAt(index, index - 1)
                    }.labelStyle(.iconOnly).disabled(index == 0)
                    Button("Убрать", systemImage: "minus.circle") {
                        form.responses.remove(at: index)
                    }.labelStyle(.iconOnly)
                }
            }
        }
    }

    private func field(_ title: String, selection: Binding<String?>, candidates: [Column],
                       placeholder: String = "Выберите столбец") -> some View {
        Picker(title, selection: selection) {
            Text(placeholder).tag(String?.none)
            ForEach(candidates) { Text("\($0.id)  \($0.name)").tag(Optional($0.id)) }
        }
    }
}

struct AttributeAgreementView: View {
    let result: AttributeAgreement.Result
    let accent: Color
    @State private var issue: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Spacer()
                Button("Сохранить PNG", action: save)
            }
            if let issue { Text(issue).font(.callout).foregroundStyle(.red) }
            AttributeAgreementReport(result: result, accent: accent)
        }
    }

    @MainActor static func render(_ result: AttributeAgreement.Result) throws -> Data {
        let report = AttributeAgreementReport(result: result, accent: .blue, forExport: true)
            .padding(22).frame(width: 950).background(.white).environment(\.colorScheme, .light)
        guard let data = SessionGraphFile.raster(report, format: .png, dpi: nil) else {
            throw SigmaError.invalid("Не удалось сохранить отчёт согласованности.")
        }
        return data
    }

    @MainActor private func save() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        panel.nameFieldStringValue = "AttributeAgreement.png"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try Self.render(result).write(to: url, options: .atomic)
            issue = nil
        } catch { issue = error.localizedDescription }
    }
}

private struct AttributeAgreementReport: View {
    typealias Comparison = AttributeAgreement.Comparison
    typealias Kappa = AttributeAgreement.Kappa

    let result: AttributeAgreement.Result
    let accent: Color
    var forExport = false

    private struct NamedComparison: Identifiable {
        let id: Int
        let name: String
        let value: Comparison
    }

    private var within: [NamedComparison] { appraiserComparisons(\.within) }
    private var against: [NamedComparison] { appraiserComparisons(\.againstStandard) }
    private var summary: [NamedComparison] {
        [result.between.map { NamedComparison(id: 0, name: "Между экспертами", value: $0) },
         result.allAgainstStandard.map { NamedComparison(id: 1, name: "Все эксперты и эталон", value: $0) }].compactMap { $0 }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            if forExport { Text(AttributeAgreement.title).font(.title.bold()) }
            Text("Образцы · \(result.samples)   Эксперты · \(result.appraisers.count)   Повторы · \(result.trials)")
                .font(.callout).foregroundStyle(.secondary)
            if result.omittedRows > 0 {
                Text("Строк без образца или эксперта · \(result.omittedRows)").font(.callout).foregroundStyle(.secondary)
            }
            metadata
            if result.options.brief > 0, !summary.isEmpty {
                agreementTable("Сводка", comparisons: summary)
            }
            graphs
            if result.options.brief > 0 {
                if !within.isEmpty { agreementTable("Внутри экспертов", comparisons: within) }
                if !against.isEmpty { agreementTable("Эксперты и эталон", comparisons: against) }
                if result.options.disagreement, result.levels.count == 2 { disagreementTable }
                if result.options.brief == 2, !forExport {
                    DisclosureGroup("Коэффициенты по категориям и проверки значимости") {
                        VStack(alignment: .leading, spacing: 14) {
                            coefficientTables(summary)
                            coefficientTables(within, suffix: " · повторы")
                            coefficientTables(against, suffix: " · с эталоном")
                        }
                    }
                }
            }
        }
    }

    private var metadata: some View {
        VStack(alignment: .leading, spacing: 5) {
            ForEach([("DATE", "Дата"), ("USER", "Автор"), ("PRODUCT", "Изделие"), ("MISC", "Примечание")],
                    id: \.0) { key, label in
                if let value = result.options.notes[key] { LabeledContent(label, value: value).font(.callout) }
            }
            if result.options.withinGraph && within.isEmpty {
                Text("График повторяемости требует нескольких испытаний.").font(.callout).foregroundStyle(.secondary)
            }
            if result.options.standardGraph && against.isEmpty {
                Text("Для графика совпадений нужен эталон.").font(.callout).foregroundStyle(.secondary)
            }
            if result.options.disagreement && result.levels.count != 2 {
                Text("Таблица расхождений доступна для двух категорий.").font(.callout).foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder private var graphs: some View {
        let panels = result.options.together ? [GridItem(.adaptive(minimum: 310), spacing: 16, alignment: .top)]
            : [GridItem(.flexible())]
        if result.options.withinGraph && !within.isEmpty || result.options.standardGraph && !against.isEmpty {
            LazyVGrid(columns: panels, spacing: 16) {
                if result.options.withinGraph && !within.isEmpty { chart(AttributeAgreement.withinChartTitle, comparisons: within) }
                if result.options.standardGraph && !against.isEmpty { chart(AttributeAgreement.standardChartTitle, comparisons: against) }
            }
        }
    }

    private func chart(_ title: String, comparisons: [NamedComparison]) -> some View {
        let lowest = (within + against).map { $0.value.agreement.lower }.min() ?? 0
        let left = max(0, min(0.9, (lowest * 10).rounded(.down) / 10))
        let ticks = stride(from: 0, to: comparisons.count, by: max(1, (comparisons.count + 15) / 16)).map(Double.init)
        return VStack(alignment: .leading, spacing: 7) {
            Text(title).font(.headline)
            Chart(comparisons) { item in
                let y = Double(comparisons.count - 1 - item.id)
                let value = item.value.agreement
                RuleMark(xStart: .value("Нижняя граница", value.lower), xEnd: .value("Верхняя граница", value.upper),
                         y: .value("Эксперт", y))
                    .foregroundStyle(accent.opacity(0.55)).lineStyle(.init(lineWidth: 2))
                PointMark(x: .value("Совпадения", value.proportion), y: .value("Эксперт", y))
                    .foregroundStyle(accent)
                    .accessibilityLabel(item.name).accessibilityValue(percent(value.proportion))
            }
            .chartXScale(domain: left...1.05)
            .chartYScale(domain: -0.65...(Double(comparisons.count) - 0.35))
            .chartXAxis {
                AxisMarks(values: .automatic(desiredCount: 5)) { tick in
                    if let proportion = tick.as(Double.self), proportion <= 1 {
                        AxisGridLine()
                        AxisValueLabel(centered: false, anchor: .top, collisionResolution: .disabled) {
                            Text(proportion.formatted(.percent.precision(.fractionLength(0)))).fixedSize()
                        }
                    }
                }
            }
            .chartYAxis {
                AxisMarks(position: .leading, values: ticks) { tick in
                    if let index = tick.as(Double.self) {
                        AxisValueLabel { Text(comparisons[comparisons.count - 1 - Int(index)].name).lineLimit(1) }
                    }
                }
            }
            .frame(height: max(155, min(450, CGFloat(comparisons.count) * 29 + 38)))
            Text("Совпадения и \(result.options.confidence.formatted(.percent)) ДИ")
                .font(.caption).foregroundStyle(.secondary)
        }
        .padding(12).background(.quaternary.opacity(0.22), in: RoundedRectangle(cornerRadius: 10))
    }

    private func agreementTable(_ title: String, comparisons: [NamedComparison]) -> some View {
        let coefficients = result.options.brief == 2
        let headers = ["Сравнение", "Совпало", "Доля", "Доверительный интервал"] + (coefficients ? ["Каппа Флейса", "Кендалл"] : [])
        let rows = comparisons.map { item in
            let stats = item.value.agreement
            let values = [item.name, "\(stats.matched) / \(stats.inspected)", percent(stats.proportion),
                          "\(percent(stats.lower)) – \(percent(stats.upper))"]
            if !coefficients { return values }
            let mark = item.value.rank?.degreesOfFreedom == nil ? "τ-b" : "W"
            let rank = item.value.rank.map { "\(mark) \(number($0.estimate))" } ?? "—"
            return values + [number(item.value.fleiss.last?.estimate), rank]
        }
        return VStack(alignment: .leading, spacing: 7) {
            Text(title).font(.headline)
            AnalysisResultsTable(header: headers, rows: rows, scrolls: !forExport)
        }
    }

    private var disagreementTable: some View {
        let first = result.levels[0].text, second = result.levels[1].text
        let rows: [[String]] = result.appraisers.compactMap { expert in
            guard let row = expert.disagreement else { return nil }
            return [expert.id.text, "\(row.firstAsSecond) / \(row.secondStandard)",
                    "\(row.secondAsFirst) / \(row.firstStandard)", "\(row.mixed) / \(result.samples)"]
        }
        return VStack(alignment: .leading, spacing: 7) {
            Text("Расхождения с эталоном").font(.headline)
            AnalysisResultsTable(header: ["Эксперт", "\(first) вместо \(second)", "\(second) вместо \(first)", "Разные оценки"],
                                 rows: rows, scrolls: !forExport)
        }
    }

    private func coefficientTables(_ comparisons: [NamedComparison], suffix: String = "") -> some View {
        ForEach(comparisons) { item in
            VStack(alignment: .leading, spacing: 7) {
                Text(item.name + suffix).font(.headline)
                kappaTable("Каппа Флейса", values: item.value.fleiss)
                kappaTable("Каппа Коэна", values: item.value.cohen)
                if let rank = item.value.rank {
                    if let df = rank.degreesOfFreedom {
                        Text("W \(number(rank.estimate)) · χ² \(number(rank.statistic)) · df \(df) · p \(number(rank.p))")
                    } else {
                        Text("τ-b \(number(rank.estimate)) · SE \(number(rank.standardError)) · Z \(number(rank.statistic)) · p \(number(rank.p))")
                    }
                }
            }
            .font(.callout.monospacedDigit())
        }
    }

    @ViewBuilder private func kappaTable(_ title: String, values: [Kappa]) -> some View {
        if !values.isEmpty {
            Text(title).font(.subheadline.weight(.semibold))
            AnalysisResultsTable(header: ["Категория", "Каппа", "SE", "Z", "p"], rows: values.map {
                [$0.category?.text ?? "Всего", number($0.estimate), number($0.standardError), number($0.z), number($0.p)]
            })
        }
    }

    private func appraiserComparisons(_ path: KeyPath<AttributeAgreement.Appraiser, Comparison?>) -> [NamedComparison] {
        result.appraisers.compactMap { expert in expert[keyPath: path].map { (expert.id.text, $0) } }
            .enumerated().map { NamedComparison(id: $0.offset, name: $0.element.0, value: $0.element.1) }
    }

    private func percent(_ value: Double) -> String { value.formatted(.percent.precision(.fractionLength(0...2))) }
    private func number(_ value: Double?) -> String {
        guard let value else { return "—" }
        return value != 0 && abs(value) < 0.00001
            ? value.formatted(.number.notation(.scientific).precision(.significantDigits(4)))
            : value.formatted(.number.precision(.fractionLength(0...8)))
    }
}
