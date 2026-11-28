import AppKit
import Charts
import SigmaCore
import SwiftUI
import UniformTypeIdentifiers

struct AttributeGageFields: View {
    enum Input: String, CaseIterable, Identifiable {
        case count = "Общее число испытаний"
        case column = "Число испытаний в столбце"
        case binary = "Отдельные результаты"
        var id: Self { self }
    }

    struct Form {
        var input = Input.count
        var trials = "20"
        var partsID: String?
        var referenceID: String?
        var responseID: String?
        var trialsID: String?
        var useUpper = false
        var regressionTest = false
        var attribute = "", lower = "", upper = "", title = ""
        var gage = "", date = "", user = "", tolerance = "", notes = ""

        func options(response: Column) throws -> AttributeGage.Options {
            func number(_ source: String) throws -> Double? {
                let text = source.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: ",", with: ".")
                guard !text.isEmpty else { return nil }
                guard let value = Double(text), value.isFinite else { throw SigmaError.invalid("Предел допуска должен быть числом.") }
                return value
            }
            var result = AttributeGage.Options()
            result.lower = try number(lower)
            result.upper = try number(upper)
            result.useUpper = useUpper
            result.regressionTest = regressionTest
            if !attribute.isEmpty {
                if input == .binary && response.kind == .numeric {
                    result.attribute = try number(attribute).map(Cell.number)
                } else {
                    result.attribute = .text(attribute)
                }
            }
            result.title = title.isEmpty ? nil : title
            result.notes = ["GAGE": gage, "DATE": date, "USER": user, "GTOL": tolerance, "MISC": notes]
                .filter { !$0.value.isEmpty }
            return result
        }

        func trialSource(in sheet: Worksheet) throws -> AttributeGage.Trials {
            switch input {
            case .binary: return .binary
            case .count:
                guard let count = Int(trials.trimmingCharacters(in: .whitespacesAndNewlines)) else {
                    throw SigmaError.invalid("Укажите целое число испытаний.")
                }
                return .count(count)
            case .column:
                guard let column = sheet.columns.first(where: { $0.id == trialsID }) else {
                    throw SigmaError.invalid("Выберите столбец с числом испытаний.")
                }
                return .column(column)
            }
        }
    }

    @Binding var form: Form
    let columns: [Column]

    var body: some View {
        Picker("Входные данные", selection: $form.input) {
            ForEach(Input.allCases) { Text($0.rawValue).tag($0) }
        }
        let numeric = columns.filter { $0.kind == .numeric }
        let labels = columns.filter { $0.kind != .dateSerial }
        field("Детали", selection: $form.partsID, columns: labels)
        field("Эталоны", selection: $form.referenceID, columns: numeric)
        field(form.input == .binary ? "Результаты испытаний" : "Число приёмок", selection: $form.responseID,
              columns: form.input == .binary ? labels : numeric)
        switch form.input {
        case .count: TextField("Испытаний на деталь", text: $form.trials)
        case .column: field("Число испытаний", selection: $form.trialsID, columns: numeric)
        case .binary: EmptyView()
        }
        TextField(form.input == .binary ? "Значение приёмки" : "Название атрибута", text: $form.attribute,
                  prompt: Text(form.input == .binary ? "Например, Годен" : "Приёмка"))
        Picker("Предел для расчёта", selection: $form.useUpper) {
            Text("Нижний").tag(false)
            Text("Верхний").tag(true)
        }
        TextField("Нижний предел", text: $form.lower)
        TextField("Верхний предел", text: $form.upper)
        Picker("Проверка смещения", selection: $form.regressionTest) {
            Text("Метод AIAG").tag(false)
            Text("Регрессионный метод").tag(true)
        }
        DisclosureGroup("Сведения об измерениях") {
            TextField("Название отчёта", text: $form.title)
            TextField("Средство измерения", text: $form.gage)
            TextField("Дата", text: $form.date)
            TextField("Автор", text: $form.user)
            TextField("Допуск прибора", text: $form.tolerance)
            TextField("Примечание", text: $form.notes)
        }
    }

    private func field(_ title: String, selection: Binding<String?>, columns: [Column]) -> some View {
        Picker(title, selection: selection) {
            Text("Выберите столбец").tag(String?.none)
            ForEach(columns) { Text("\($0.id)  \($0.name)").tag(Optional($0.id)) }
        }
    }
}

struct AttributeGageView: View {
    let result: AttributeGage.Result
    let accent: Color
    var store: (([Column]) -> Void)?
    @State private var issue: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Spacer()
                if let store {
                    Button("На лист") { store([result.storageColumn]) }
                        .help("Сохранить показатели в столбец листа")
                }
                Button("Сохранить PNG", action: save)
            }
            if let issue { Text(issue).font(.callout).foregroundStyle(.red) }
            AttributeGageReport(result: result, accent: accent)
        }
    }

    @MainActor static func render(_ result: AttributeGage.Result) throws -> Data {
        let report = AttributeGageReport(result: result, accent: .blue, forExport: true)
            .padding(22).frame(width: 900).background(.white).environment(\.colorScheme, .light)
        guard let data = SessionGraphFile.raster(report, format: .png, dpi: nil) else {
            throw SigmaError.invalid("Не удалось сохранить отчёт атрибутивного исследования.")
        }
        return data
    }

    @MainActor private func save() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        panel.nameFieldStringValue = "AttributeGage.png"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try Self.render(result).write(to: url, options: .atomic)
            issue = nil
        } catch { issue = error.localizedDescription }
    }
}

private struct AttributeGageReport: View {
    let result: AttributeGage.Result
    let accent: Color
    var forExport = false

    private struct CurvePoint: Identifiable {
        let id: Int
        let reference: Double
    }

    private var limit: Double { result.options.limit ?? 0 }
    private var referenceMin: Double { min(result.parts.first?.reference ?? limit, limit) }
    private var referenceMax: Double { max(result.parts.last?.reference ?? limit, limit) }
    private var curve: [CurvePoint] {
        (0...90).map { step in
            let fraction = Double(step) / 90
            return CurvePoint(id: step, reference: referenceMin * (1 - fraction) + referenceMax * fraction)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let title = result.options.title ?? (forExport ? AttributeGage.title : nil) {
                Text(title).font(forExport ? .title.bold() : .headline)
            }
            Text("Атрибут «\(result.attribute)» · В расчёте \(result.parts.count) деталей")
                .font(.callout).foregroundStyle(.secondary)
            if result.excludedParts > 0 || result.omittedRows > 0 {
                Text("За границами расчёта · \(result.excludedParts) деталей   Пропущено строк · \(result.omittedRows)")
                    .font(.callout).foregroundStyle(.secondary)
            }
            facts
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 280), spacing: 16, alignment: .top)], spacing: 16) {
                normalPlot
                probabilityPlot
            }
        }
    }

    private var facts: some View {
        VStack(alignment: .leading, spacing: 6) {
            LabeledContent("Смещение", value: number(result.bias))
            LabeledContent("Повторяемость до поправки", value: number(result.unadjustedRepeatability))
            LabeledContent("Повторяемость", value: number(result.repeatability))
            LabeledContent("Подогнанная прямая", value: "\(number(result.intercept)) + (\(number(result.slope))) × эталон")
            LabeledContent("R² подогнанной прямой", value: result.rSquared.formatted(.percent.precision(.fractionLength(4))))
            if result.rSquared < 0.5 {
                Text("Подогнанная прямая объясняет менее половины вариации пробитов.").foregroundStyle(.secondary)
            }
            Divider()
            Text(result.options.regressionTest ? "Регрессионная проверка смещения" : "Проверка смещения по AIAG")
                .font(.headline)
            if let test = result.test {
                LabeledContent("t", value: number(test.t))
                LabeledContent("Степени свободы", value: test.degreesOfFreedom.formatted())
                LabeledContent("p", value: number(test.p))
            } else if result.options.regressionTest {
                Text("Проверка недоступна при нулевой остаточной вариации.").foregroundStyle(.secondary)
            } else {
                Text("Для проверки по AIAG нужно восемь деталей по 20 испытаний в диапазоне расчёта.")
                    .foregroundStyle(.secondary)
            }
            ForEach([("GAGE", "Средство измерения"), ("DATE", "Дата"), ("USER", "Автор"),
                     ("GTOL", "Допуск"), ("MISC", "Примечание")], id: \.0) { key, label in
                if let value = result.options.notes[key] { LabeledContent(label, value: value) }
            }
        }
        .font(.callout.monospacedDigit())
    }

    private var normalPlot: some View {
        let ticks = [0.01, 0.05, 0.20, 0.50, 0.80, 0.95, 0.99].map(Statistics.normalQuantile)
        return VStack(alignment: .leading, spacing: 8) {
            Text("Приёмка на вероятностной шкале").font(.headline)
            Chart {
                ForEach(curve) { point in
                    LineMark(x: .value("Эталон", point.reference),
                             y: .value("Пробит", result.intercept + result.slope * point.reference))
                        .foregroundStyle(accent.opacity(0.65))
                }
                ForEach(result.parts) { part in
                    PointMark(x: .value("Эталон", part.reference),
                              y: .value("Пробит", Statistics.normalQuantile(part.plottingProbability)))
                        .foregroundStyle(accent)
                        .accessibilityLabel("Деталь \(part.id.text)")
                        .accessibilityValue(part.plottingProbability.formatted(.percent))
                }
            }
            .chartYScale(domain: -3.0...3.0)
            .chartPlotStyle { $0.clipped() }
            .chartXAxisLabel("Эталон")
            .chartYAxis {
                AxisMarks(position: .leading, values: ticks) { tick in
                    AxisGridLine()
                    if let z = tick.as(Double.self) {
                        AxisValueLabel { Text((erfc(-z / sqrt(2)) / 2).formatted(.percent.precision(.fractionLength(0)))) }
                    }
                }
            }
            .frame(height: 235)
        }
    }

    private var probabilityPlot: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Подогнанная вероятность приёмки").font(.headline)
            Chart {
                if let lower = result.options.lower {
                    RuleMark(x: .value("Нижний предел", lower))
                        .lineStyle(.init(lineWidth: 1, dash: [4, 3])).foregroundStyle(.orange)
                }
                if let upper = result.options.upper {
                    RuleMark(x: .value("Верхний предел", upper))
                        .lineStyle(.init(lineWidth: 1, dash: [4, 3])).foregroundStyle(.orange)
                }
                ForEach(result.performanceCurve) { point in
                    LineMark(x: .value("Эталон", point.reference), y: .value("Вероятность", point.probability))
                        .foregroundStyle(accent)
                }
            }
            .chartYScale(domain: 0...1)
            .chartXAxisLabel("Эталон")
            .chartYAxis {
                AxisMarks(position: .leading, values: [0.0, 0.25, 0.5, 0.75, 1.0]) { tick in
                    AxisGridLine()
                    if let probability = tick.as(Double.self) {
                        AxisValueLabel { Text(probability.formatted(.percent.precision(.fractionLength(0)))) }
                    }
                }
            }
            .frame(height: 235)
            HStack {
                if let lower = result.options.lower { Text("Нижний предел · \(number(lower))") }
                if let upper = result.options.upper { Text("Верхний предел · \(number(upper))") }
            }
            .font(.caption).foregroundStyle(.secondary)
        }
    }

    private func number(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(0...9)))
    }
}
