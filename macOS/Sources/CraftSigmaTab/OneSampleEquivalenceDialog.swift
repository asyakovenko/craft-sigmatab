import Charts
import SigmaCore
import SwiftUI

struct OneSampleEquivalenceDialog: View {
    @Bindable var workspace: Workspace
    @Environment(\.dismiss) private var dismiss
    @State private var summarized = false
    @State private var selection = ""
    @State private var target = ""
    @State private var count = ""
    @State private var mean = ""
    @State private var deviation = ""
    @State private var hypothesis = Hypothesis.between
    @State private var lower = ""
    @State private var upper = ""
    @State private var relative = false
    @State private var alpha = "0,05"
    @State private var alternate = false
    @State private var interval = true
    @State private var histogram = false
    @State private var individual = false
    @State private var boxplot = false
    @State private var method = true
    @State private var descriptive = true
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

    private var columns: [Column] { workspace.activeSheet?.columns.filter { $0.kind == .numeric } ?? [] }

    var body: some View {
        Form {
            Picker("Данные", selection: $summarized) {
                Text("Выборка в столбце").tag(false)
                Text("Сводные данные").tag(true)
            }
            if summarized {
                TextField("Объём выборки", text: $count).accessibilityLabel("Объём выборки")
                TextField("Среднее", text: $mean).accessibilityLabel("Среднее")
                TextField("Стандартное отклонение", text: $deviation).accessibilityLabel("Стандартное отклонение")
            } else {
                Picker("Выборка", selection: $selection) {
                    Text("Выберите столбец").tag("")
                    ForEach(columns) { column in Text("\(column.id) \(column.name)").tag(column.id) }
                }
            }
            TextField("Целевое значение", text: $target).accessibilityLabel("Целевое значение")
            Picker("Альтернативная гипотеза", selection: $hypothesis) {
                ForEach(Hypothesis.allCases, id: \.self) { value in Text(value.rawValue).tag(value) }
            }
            if hypothesis.usesLower { TextField("Нижняя граница", text: $lower).accessibilityLabel("Нижняя граница") }
            if hypothesis.usesUpper { TextField("Верхняя граница", text: $upper).accessibilityLabel("Верхняя граница") }
            if hypothesis.usesLower || hypothesis.usesUpper { Toggle("Умножить границы на целевое значение", isOn: $relative) }
            DisclosureGroup("Параметры") {
                TextField("Уровень значимости α", text: $alpha).accessibilityLabel("Уровень значимости α")
                if hypothesis == .between {
                    Toggle("Доверительный интервал (1 − 2α) × 100%", isOn: $alternate)
                }
            }
            DisclosureGroup("Графики") {
                Toggle("Интервал эквивалентности", isOn: $interval)
                Group {
                    Toggle(TTestPlots.Kind.histogram.title, isOn: $histogram)
                    Toggle(TTestPlots.Kind.individual.title, isOn: $individual)
                    Toggle(TTestPlots.Kind.boxplot.title, isOn: $boxplot)
                }.disabled(summarized)
            }
            DisclosureGroup("Показать в отчёте") {
                Toggle("Метод", isOn: $method)
                Toggle("Описательная статистика", isOn: $descriptive)
                Toggle("Разность среднего и цели", isOn: $difference)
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
        .onAppear { selection = columns.first?.id ?? "" }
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
        do {
            let destination = try number(target, label: "Целевое значение")
            let sample: String
            if summarized {
                guard let size = Int(count.trimmingCharacters(in: .whitespaces)), size >= 2 else {
                    throw SigmaError.invalid("Укажите целый объём выборки не меньше двух.")
                }
                sample = try "\(size) \(number(mean, label: "Среднее")) \(number(deviation, label: "Стандартное отклонение"))"
            } else {
                sample = selection
            }
            let outputs = [(method, "TMETHOD"), (descriptive, "TDSTATISTICS"), (difference, "TDMEAN"), (test, "TTEST"),
                           (interval, "GINTERVAL"), (!summarized && histogram, "GHISTOGRAM"),
                           (!summarized && individual, "GINDPLOT"), (!summarized && boxplot, "GBOXPLOT")]
                .compactMap { $0.0 ? $0.1 : nil }
            guard !outputs.isEmpty else { throw SigmaError.invalid("Выберите хотя бы один график или таблицу отчёта.") }
            var lines = ["TOST \(sample) \(destination)"]
            if hypothesis.usesLower { lines.append("LLIMIT \(try number(lower, label: "Нижняя граница"))") }
            if hypothesis.usesUpper { lines.append("ULIMIT \(try number(upper, label: "Верхняя граница"))") }
            if hypothesis == .greater { lines.append("LLIMIT 0") }
            if hypothesis == .less { lines.append("ULIMIT 0") }
            if relative && (hypothesis.usesLower || hypothesis.usesUpper) { lines.append("RMEAN") }
            lines.append("ALPHA \(try number(alpha, label: "Уровень значимости"))")
            if hypothesis == .between && alternate { lines.append("CIALT") }
            issue = nil
            submitted = true
            workspace.runSession((lines + outputs).joined(separator: ";\n") + ".", action: OneSampleEquivalence.title)
        } catch {
            issue = error.localizedDescription
        }
    }
}

struct EquivalenceIntervalView: View {
    let plot: OneSampleEquivalence.Plot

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
                        .annotation(position: .top) { Text(format(limit)).font(.caption2).foregroundStyle(.secondary) }
                }
                RuleMark(xStart: .value("Нижняя граница", plot.lower ?? range.lowerBound),
                         xEnd: .value("Верхняя граница", plot.upper ?? range.upperBound), y: .value("Интервал", 0.5))
                    .lineStyle(.init(lineWidth: 2)).foregroundStyle(Color.accentColor)
                PointMark(x: .value("Разность", plot.difference), y: .value("Интервал", 0.5)).symbol(.diamond)
                    .foregroundStyle(Color.accentColor)
            }
            .chartXScale(domain: range).chartYScale(domain: 0...1)
            .chartYAxis(.hidden).chartXAxisLabel("Среднее − цель").frame(height: 140).padding(.top, 12)
            .accessibilityLabel("Разность \(format(plot.difference)); интервал \(level) \(bound)")
            Text("\(level) ДИ  \(bound) · \(plot.decision)").font(.callout).textSelection(.enabled)
        }
        .frame(maxWidth: 570, alignment: .leading)
    }

    private func format(_ value: Double) -> String { value.formatted(.number.precision(.significantDigits(1...7))) }
}
