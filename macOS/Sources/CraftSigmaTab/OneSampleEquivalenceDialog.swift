import Charts
import SigmaCore
import SwiftUI

struct OneSampleEquivalenceDialog: View {
    @Bindable var workspace: Workspace
    var independent = false
    var paired = false
    var crossover = false
    @Environment(\.dismiss) private var dismiss
    @State private var layout = Layout.columns
    @State private var selection = ""
    @State private var second = ""
    @State private var third = ""
    @State private var fourth = ""
    @State private var grouping = ""
    @State private var treatmentOrder = 1
    @State private var crossoverReferenceName = ""
    @State private var crossoverTestName = ""
    @State private var referenceLevel: Cell?
    @State private var target = ""
    @State private var count = ""
    @State private var mean = ""
    @State private var deviation = ""
    @State private var referenceCount = ""
    @State private var referenceMean = ""
    @State private var referenceDeviation = ""
    @State private var scale = Scale.difference
    @State private var equalVariances = false
    @State private var hypothesis = Hypothesis.between
    @State private var lower = ""
    @State private var upper = ""
    @State private var relative = false
    @State private var alpha = "0,05"
    @State private var alternate = false
    @State private var interval = true
    @State private var histogram = false
    @State private var individual = false
    @State private var profile = false
    @State private var period = false
    @State private var means = false
    @State private var boxplot = false
    @State private var method = true
    @State private var descriptive = true
    @State private var effects = true
    @State private var difference = true
    @State private var test = true
    @State private var issue: String?
    @State private var submitted = false

    private enum Hypothesis: String, CaseIterable {
        case between = "Разность между границами"
        case greater = "Среднее выше цели"
        case less = "Среднее ниже цели"
        case above = "Разность выше нижней границы"
        case below = "Разность ниже верхней границы"

        var usesLower: Bool { self == .between || self == .above }
        var usesUpper: Bool { self == .between || self == .below }
    }

    private enum Layout { case columns, stacked, summary }
    private enum Scale: String { case difference = "Разность средних", ratio = "Отношение средних", logarithmic = "Отношение через логарифмы" }

    private var allColumns: [Column] { workspace.activeSheet?.columns ?? [] }
    private var columns: [Column] { allColumns.filter { $0.kind == .numeric } }
    private var summarized: Bool { layout == .summary }
    private var twoSamples: Bool { independent || paired || crossover }
    private var title: String {
        if crossover { return CrossoverEquivalence.title }
        if paired { return TwoSampleEquivalence.pairedTitle }
        return independent ? TwoSampleEquivalence.title : OneSampleEquivalence.title
    }
    private var levels: [Cell] {
        guard layout == .stacked, let column = allColumns.first(where: { $0.id == grouping }) else { return [] }
        var distinct = Set<Cell>()
        for value in column.values where value != .missing && value != .text("") {
            distinct.insert(value)
            if distinct.count > 2 { return [] }
        }
        return distinct.sorted { lhs, rhs in
            if let a = lhs.number, let b = rhs.number { return a < b }
            return lhs.text.localizedStandardCompare(rhs.text) == .orderedAscending
        }
    }

    @ViewBuilder private var dataFields: some View {
        if crossover {
            Picker("Данные", selection: $layout) {
                Text("Последовательности в разных столбцах").tag(Layout.columns)
                Text("Общий столбец последовательности").tag(Layout.stacked)
            }
            Picker("Порядок первой последовательности", selection: $treatmentOrder) {
                Text("Эталон → Тест").tag(1)
                Text("Тест → Эталон").tag(2)
            }
            if layout == .stacked {
                Picker("Последовательность", selection: $grouping) {
                    Text("Выберите столбец").tag("")
                    ForEach(allColumns) { column in Text("\(column.id) \(column.name)").tag(column.id) }
                }
                periodPicker("Период 1", selection: $selection)
                periodPicker("Период 2", selection: $second)
            } else {
                periodPicker("Последовательность 1 · Период 1", selection: $selection)
                periodPicker("Последовательность 1 · Период 2", selection: $second)
                periodPicker("Последовательность 2 · Период 1", selection: $third)
                periodPicker("Последовательность 2 · Период 2", selection: $fourth)
            }
        } else {
            sampleFields
        }
        if twoSamples {
            Picker("Сравнение", selection: $scale) {
                Text(Scale.difference.rawValue).tag(Scale.difference)
                Text(Scale.ratio.rawValue).tag(Scale.ratio)
                if !summarized { Text(Scale.logarithmic.rawValue).tag(Scale.logarithmic) }
            }
        } else {
            TextField("Целевое значение", text: $target).accessibilityLabel("Целевое значение")
        }
    }

    private func periodPicker(_ label: String, selection: Binding<String>) -> some View {
        Picker(label, selection: selection) {
            Text("Выберите столбец").tag("")
            ForEach(columns) { column in Text("\(column.id) \(column.name)").tag(column.id) }
        }.accessibilityLabel(label)
    }

    @ViewBuilder private var sampleFields: some View {
        if !paired {
            Picker("Данные", selection: $layout) {
                Text(independent ? "Выборки в разных столбцах" : "Выборка в столбце").tag(Layout.columns)
                if independent { Text("Выборки в одном столбце").tag(Layout.stacked) }
                Text("Сводные данные").tag(Layout.summary)
            }
        }
        if summarized {
            if independent { Text("Тестовая выборка").font(.headline) }
            TextField("Объём выборки", text: $count).accessibilityLabel("Объём выборки")
            TextField("Среднее", text: $mean).accessibilityLabel("Среднее")
            TextField("Стандартное отклонение", text: $deviation).accessibilityLabel("Стандартное отклонение")
            if independent {
                Text("Эталонная выборка").font(.headline)
                TextField("Объём эталонной выборки", text: $referenceCount).accessibilityLabel("Объём эталонной выборки")
                TextField("Среднее эталонной выборки", text: $referenceMean).accessibilityLabel("Среднее эталонной выборки")
                TextField("Стандартное отклонение эталона", text: $referenceDeviation).accessibilityLabel("Стандартное отклонение эталона")
            }
        } else {
            Picker(twoSamples && layout == .columns ? "Тестовая выборка" : "Выборка", selection: $selection) {
                Text("Выберите столбец").tag("")
                ForEach(columns) { column in Text("\(column.id) \(column.name)").tag(column.id) }
            }
            if twoSamples && layout == .columns {
                Picker("Эталонная выборка", selection: $second) {
                    Text("Выберите столбец").tag("")
                    ForEach(columns) { column in Text("\(column.id) \(column.name)").tag(column.id) }
                }
            }
            if layout == .stacked {
                Picker("Столбец групп", selection: $grouping) {
                    Text("Выберите столбец").tag("")
                    ForEach(allColumns) { column in Text("\(column.id) \(column.name)").tag(column.id) }
                }
                Picker("Эталонный уровень", selection: $referenceLevel) {
                    Text("По порядку уровней").tag(nil as Cell?)
                    ForEach(levels, id: \.self) { value in Text(value.text).tag(Optional(value)) }
                }.disabled(levels.count != 2)
            }
        }
    }

    private func hypothesisLabel(_ value: Hypothesis) -> String {
        if scale != .difference { return value.rawValue.replacingOccurrences(of: "Разность", with: "Отношение") }
        return twoSamples ? value.rawValue.replacingOccurrences(of: "цели", with: "эталона") : value.rawValue
    }

    var body: some View {
        Form {
            dataFields
            Picker("Альтернативная гипотеза", selection: $hypothesis) {
                ForEach(Hypothesis.allCases, id: \.self) { value in
                    if scale == .difference || (value != .greater && value != .less) {
                        Text(hypothesisLabel(value)).tag(value)
                    }
                }
            }
            if hypothesis.usesLower { TextField("Нижняя граница", text: $lower).accessibilityLabel("Нижняя граница") }
            if hypothesis.usesUpper { TextField("Верхняя граница", text: $upper).accessibilityLabel("Верхняя граница") }
            if scale == .difference && (hypothesis.usesLower || hypothesis.usesUpper) {
                Toggle(twoSamples ? "Умножить границы на среднее эталона" : "Умножить границы на целевое значение", isOn: $relative)
            }
            DisclosureGroup("Параметры") {
                if independent { Toggle("Предположить равные дисперсии", isOn: $equalVariances) }
                if crossover {
                    TextField("Название эталона", text: $crossoverReferenceName).accessibilityLabel("Название эталона")
                    TextField("Название тестового воздействия", text: $crossoverTestName).accessibilityLabel("Название тестового воздействия")
                }
                TextField("Уровень значимости α", text: $alpha).accessibilityLabel("Уровень значимости α")
                if hypothesis == .between {
                    Toggle("Доверительный интервал (1 − 2α) × 100%", isOn: $alternate)
                }
            }
            DisclosureGroup("Графики") {
                Toggle("Интервал эквивалентности", isOn: $interval)
                if crossover {
                    Toggle("Профили пар", isOn: $profile)
                    Toggle("График периодов", isOn: $period)
                    Toggle("Средние по периодам", isOn: $means)
                } else {
                    Group {
                        Toggle(TTestPlots.Kind.histogram.title, isOn: $histogram)
                        if paired { Toggle("Профили пар", isOn: $profile) }
                        else { Toggle(TTestPlots.Kind.individual.title, isOn: $individual) }
                        Toggle(TTestPlots.Kind.boxplot.title, isOn: $boxplot)
                    }.disabled(summarized)
                }
            }
            DisclosureGroup("Показать в отчёте") {
                Toggle("Метод", isOn: $method)
                Toggle("Описательная статистика", isOn: $descriptive)
                if crossover { Toggle("Эффекты", isOn: $effects) }
                Toggle(scale != .difference ? "Отношение средних" : twoSamples ? "Разность средних" : "Разность среднего и цели", isOn: $difference)
                Toggle("Проверка гипотез", isOn: $test)
            }
            if let message = issue ?? (submitted ? workspace.sessionIssue ?? workspace.error : nil) {
                Text(message).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Spacer()
                Button("Отмена") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Выполнить", action: calculate).keyboardShortcut(.defaultAction)
                    .disabled(workspace.activeSheet == nil || workspace.loading || workspace.sessionTask != nil || (!summarized && selection.isEmpty))
            }
        }
        .padding(20).frame(width: 500)
        .onAppear {
            selection = columns.first?.id ?? ""
            second = columns.dropFirst().first?.id ?? ""
            if crossover {
                third = columns.dropFirst(2).first?.id ?? ""
                fourth = columns.dropFirst(3).first?.id ?? ""
            }
        }
        .onChange(of: layout) { _, layout in
            if layout == .summary && scale == .logarithmic { scale = .difference }
        }
        .onChange(of: scale) { _, scale in
            if scale != .difference && (hypothesis == .greater || hypothesis == .less) { hypothesis = .between }
        }
        .onChange(of: grouping) { _, _ in referenceLevel = nil }
        .onChange(of: workspace.sessionTask == nil) { _, finished in
            if submitted && finished && workspace.sessionIssue == nil && workspace.error == nil { dismiss() }
        }
    }

    private func calculate() {
        func number(_ input: String, label: String) throws -> Double {
            let token = input.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")
            guard let value = Double(token), value.isFinite else {
                throw SigmaError.invalid("Введите числовое значение в поле «\(label)».")
            }
            return value
        }
        func summary(_ count: String, _ mean: String, _ deviation: String) throws -> String {
            guard let size = Int(count.trimmingCharacters(in: .whitespaces)), size >= 2 else {
                throw SigmaError.invalid("Укажите целый объём выборки не меньше двух.")
            }
            return try "\(size) \(number(mean, label: "Среднее")) \(number(deviation, label: "Стандартное отклонение"))"
        }
        do {
            let input: String
            if crossover {
                let columns = layout == .stacked ? [grouping, selection, second] : [selection, second, third, fourth]
                guard columns.allSatisfy({ !$0.isEmpty }), Set(columns).count == columns.count else {
                    throw SigmaError.invalid("Выберите отдельные столбцы для всех периодов и последовательностей.")
                }
                input = (columns + [String(treatmentOrder)]).joined(separator: " ")
            } else {
                let sample = summarized ? try summary(count, mean, deviation) : selection
                let reference: String
                if !twoSamples { reference = try String(number(target, label: "Целевое значение")) }
                else if summarized { reference = try summary(referenceCount, referenceMean, referenceDeviation) }
                else if layout == .stacked { reference = grouping }
                else { reference = second }
                guard !reference.isEmpty else { throw SigmaError.invalid("Выберите второй столбец.") }
                input = "\(sample) \(reference)"
            }
            let outputs = [(method, "TMETHOD"), (descriptive, "TDSTATISTICS"), (difference, "TDMEAN"), (test, "TTEST"),
                           (interval, "GINTERVAL"), (!crossover && !summarized && histogram, "GHISTOGRAM"),
                           (!crossover && !summarized && individual, "GINDPLOT"), (!crossover && !summarized && boxplot, "GBOXPLOT"),
                           ((paired || crossover) && profile, "GPROFILE"), (crossover && period, "GPERIOD"),
                           (crossover && means, "GMEAN"), (crossover && effects, "TEFFECTS")]
                .compactMap { $0.0 ? $0.1 : nil }
            guard !outputs.isEmpty else { throw SigmaError.invalid("Выберите хотя бы один график или таблицу отчёта.") }
            var lines = ["TOST \(input)"]
            if crossover {
                func label(_ value: String, fallback: String) -> String {
                    let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
                    return "\"" + (trimmed.isEmpty ? fallback : trimmed).replacingOccurrences(of: "\"", with: "\"\"") + "\""
                }
                lines.append("TLABEL \(label(crossoverReferenceName, fallback: "Эталон")) \(label(crossoverTestName, fallback: "Тест"))")
            } else if layout == .stacked {
                lines.append("STACKED")
                if let value = referenceLevel {
                    let token = value.number.map { String($0) } ?? "\"" + value.text.replacingOccurrences(of: "\"", with: "\"\"") + "\""
                    lines.append("REFERENCE " + token)
                }
            }
            if independent && !equalVariances { lines.append("UEVARIANCE") }
            if paired { lines.append("PAIRED") }
            if scale == .ratio { lines.append("RATIO") }
            if scale == .logarithmic { lines.append("LOG") }
            if hypothesis.usesLower { lines.append("LLIMIT \(try number(lower, label: "Нижняя граница"))") }
            if hypothesis.usesUpper { lines.append("ULIMIT \(try number(upper, label: "Верхняя граница"))") }
            if hypothesis == .greater { lines.append("LLIMIT 0") }
            if hypothesis == .less { lines.append("ULIMIT 0") }
            if relative && scale == .difference && (hypothesis.usesLower || hypothesis.usesUpper) { lines.append("RMEAN") }
            lines.append("ALPHA \(try number(alpha, label: "Уровень значимости"))")
            if hypothesis == .between && alternate { lines.append("CIALT") }
            issue = nil
            submitted = true
            workspace.runSession((lines + outputs).joined(separator: ";\n") + ".", action: title)
        } catch {
            issue = error.localizedDescription
        }
    }
}

struct EquivalenceIntervalView: View {
    let plot: OneSampleEquivalence.Plot
    let againstTarget: Bool

    private var domain: ClosedRange<Double> {
        let values = [plot.lower, plot.upper, plot.lowerLimit, plot.upperLimit].compactMap { $0 } + [plot.difference]
        let lo = values.min() ?? plot.difference, hi = values.max() ?? plot.difference
        let padding = lo == hi ? max(abs(lo) * 0.04, 0.01)
            : max((hi - lo) * 0.12, max(lo.ulp, hi.ulp) * 4)
        let left = lo - padding, right = hi + padding
        if left.isFinite, right.isFinite, (right - left).isFinite { return left...right }
        return lo...hi
    }

    var body: some View {
        let range = domain
        let level = plot.confidence.formatted(.percent.precision(.fractionLength(0...2)))
        let bound = [plot.lower.map(format) ?? "−∞", plot.upper.map(format) ?? "+∞"].joined(separator: " … ")
        VStack(alignment: .leading, spacing: 7) {
            Text("Интервал эквивалентности · \(plot.label)").font(.headline)
            Chart {
                ForEach(Array([plot.lowerLimit, plot.upperLimit].compactMap { $0 }.enumerated()), id: \.offset) { _, limit in
                    RuleMark(x: .value("Граница эквивалентности", limit))
                        .lineStyle(.init(lineWidth: 1.5, dash: [4, 4])).foregroundStyle(Color.orange)
                        .annotation(position: .top, alignment: limit == plot.lowerLimit ? .leading : .trailing) {
                            Text(format(limit)).font(.caption2).foregroundStyle(.secondary)
                        }
                }
                RuleMark(xStart: .value("Нижняя граница", plot.lower ?? range.lowerBound),
                         xEnd: .value("Верхняя граница", plot.upper ?? range.upperBound), y: .value("Интервал", 0.5))
                    .lineStyle(.init(lineWidth: 2)).foregroundStyle(Color.accentColor)
                PointMark(x: .value("Разность", plot.difference), y: .value("Интервал", 0.5)).symbol(.diamond)
                    .foregroundStyle(Color.accentColor)
            }
            .chartXScale(domain: range).chartYScale(domain: 0...1)
            .chartYAxis(.hidden).chartXAxisLabel(plot.isRatio ? "Отношение средних" : againstTarget ? "Среднее − цель" : "Разность средних")
            .frame(height: 140).padding(.top, 12)
            .accessibilityLabel("\(plot.isRatio ? "Отношение" : "Разность") \(format(plot.difference)); интервал \(level) \(bound)")
            Text("\(level) ДИ  \(bound) · \(plot.decision)").font(.callout).textSelection(.enabled)
            if (plot.lower != nil && plot.lower == plot.lowerLimit) || (plot.upper != nil && plot.upper == plot.upperLimit) {
                Text("При отображаемой точности граница ДИ совпадает с пределом. Решение принято по p до округления.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: 570, alignment: .leading)
    }

    private func format(_ value: Double) -> String { AnalysisMetric.reportText(value, precise: true) }
}
