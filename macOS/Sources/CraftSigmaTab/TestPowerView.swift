import Charts
import SigmaCore
import SwiftUI

struct TestPowerForm {
    var observationLengths = ""
    var standardDeviation = true
    var useFTest = false
    var levelCount = ""
    var sigma = ""
    var baseline = ""
    var sizes = ""
    var effects = ""
    var targets = "0,8"
    var alpha = "0,05"
    var alternative = Alternative.twoSided
    var curve = true

    func commands(for method: TestPower.Method, number: (String, String) throws -> Double) throws -> [String] {
        let comparison = method.usesProportions || method.usesRates
        let risk = try number(alpha, "Уровень значимости")
        let direction = alternative == .less ? -1 : (alternative == .greater ? 1 : 0)
        var subcommand = method.rawValue
        if method == .oneWay {
            let count = try number(levelCount, "Число уровней")
            guard let levels = Int(exactly: count), levels >= 2 else { throw SigmaError.invalid("Число уровней должно быть целым и не меньше 2.") }
            subcommand += " " + String(levels)
        }
        var lines = ["POWER", subcommand, "ALPHA \(risk)"]
        if method != .oneWay { lines.append("ALTERNATIVE \(direction)") }
        if method.usesRatios {
            if standardDeviation { lines.append("STDEVIATION") }
            if method == .twoVariances { lines.append(useFTest ? "FTEST" : "LEVENE") }
        } else {
            let reference = try number(comparison ? baseline : sigma, method.referenceLabel)
            lines.append("\(method.referenceKey) \(reference)")
        }
        let fields = [("SAMPLE", sizes, "Объём выборки"), (method.effectKey, effects, method.effectLabel),
                      ("POWER", targets, "Целевая мощность")]
        for (keyword, text, label) in fields {
            let parts = text.split(whereSeparator: \.isWhitespace).map(String.init)
            if !parts.isEmpty {
                let values = try ToleranceSampleSize.expandList(parts) { try number($0, label) }
                lines.append(keyword + " " + values.map { String($0) }.joined(separator: " "))
            }
        }
        if method.usesRates {
            let periods = try observationLengths.split(whereSeparator: \.isWhitespace).map { try number(String($0), "Период наблюдения") }
            if !periods.isEmpty { lines.append("LENGTH " + periods.map { String($0) }.joined(separator: " ")) }
        }
        if curve { lines.append("GPCURVE") }
        return lines
    }
}

struct TestPowerFields: View {
    let method: TestPower.Method
    @Binding var form: TestPowerForm

    var body: some View {
        Text("Заполните два поля. Пустое поле будет рассчитано.")
            .font(.caption)
            .foregroundStyle(.secondary)
        if method.usesRatios {
            Picker("Отношение", selection: $form.standardDeviation) {
                Text("Стандартных отклонений").tag(true)
                Text("Дисперсий").tag(false)
            }
        }
        if method == .oneWay {
            field("Число уровней", hint: "4", value: $form.levelCount)
        }
        field(method.sizeLabel, hint: "10:50/10", value: $form.sizes)
        field(method.effectLabel, hint: method.usesProportions ? "0,55" : "1", value: $form.effects)
        field("Целевая мощность", hint: "0,8 0,9 0,95", value: $form.targets)
        Divider()
        if method == .twoVariances {
            Picker("Метод", selection: $form.useFTest) {
                Text("Критерий Левена").tag(false)
                Text("F-тест").tag(true)
            }
        }
        if !method.usesRatios {
            field(method.referenceLabel, hint: method.usesProportions ? "0,45" : "3",
              value: method.usesProportions || method.usesRates ? $form.baseline : $form.sigma)
        }
        if method.usesRates {
            field(method == .twoRates ? "Периоды наблюдения групп" : "Период наблюдения",
                  hint: method == .twoRates ? "1 1" : "1", value: $form.observationLengths)
        }
        field("Уровень значимости", hint: "0,05", value: $form.alpha)
        if method != .oneWay {
            Picker("Альтернатива", selection: $form.alternative) {
                Text("Не равно").tag(Alternative.twoSided)
                Text("Меньше").tag(Alternative.less)
                Text("Больше").tag(Alternative.greater)
            }
        }
        Toggle("Кривые мощности", isOn: $form.curve)
    }

    private func field(_ title: String, hint: String, value: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title).font(.callout)
            TextField(title, text: value, prompt: Text(hint))
                .textFieldStyle(.roundedBorder)
        }
    }
}

struct TestPowerDialog: View {
    let method: TestPower.Method
    @Bindable var workspace: Workspace
    @Environment(\.dismiss) private var dismiss
    @State private var form = TestPowerForm(targets: "")
    @State private var errorText: String?
    @State private var submitted = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            TestPowerFields(method: method, form: $form)
            if let message = errorText ?? (submitted ? workspace.sessionIssue ?? workspace.error : nil) {
                Text(message).foregroundStyle(.red)
            }
            HStack {
                Spacer()
                Button("Отмена") { dismiss() }
                Button("Выполнить") {
                    do {
                        let lines = try form.commands(for: method) { input, label in
                            let token = input.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")
                            guard let value = Double(token), value.isFinite else {
                                throw SigmaError.invalid("Введите число в поле «\(label)».")
                            }
                            return value
                        }
                        errorText = nil
                        submitted = true
                        workspace.runSession(lines.joined(separator: ";\n") + ".", action: method.title)
                    } catch { errorText = error.localizedDescription }
                }.keyboardShortcut(.defaultAction)
                    .disabled(workspace.activeSheet == nil || workspace.loading || workspace.sessionTask != nil)
            }
        }.padding(18).frame(minWidth: 360)
            .onChange(of: workspace.sessionTask == nil) { _, finished in
                if submitted && finished && workspace.sessionIssue == nil && workspace.error == nil { dismiss() }
            }
    }
}

struct TestPowerChart: View {
    let curves: [TestPower.Curve]

    var body: some View {
        let title = curves.first?.effectLabel ?? "Эффект"
        let low = curves.compactMap { $0.points.first?.effect }.min() ?? 0
        let high = curves.compactMap { $0.points.last?.effect }.max() ?? 1
        if low < high, (high - low).isFinite {
            Chart {
                ForEach(curves.indices, id: \.self) { index in
                    let curve = curves[index]
                    ForEach(curve.points.indices, id: \.self) { item in
                        let point = curve.points[item]
                        LineMark(x: .value(title, point.effect), y: .value("Мощность", point.power),
                                 series: .value("Объём", curve.name))
                            .foregroundStyle(by: .value("Объём", curve.name))
                    }
                }
            }
            .chartXScale(domain: low...high)
            .chartYScale(domain: 0...1)
            .chartXAxisLabel(title)
            .chartYAxisLabel("Мощность")
            .chartLegend(position: .bottom)
            .frame(height: 265)
            .accessibilityLabel("Кривые мощности")
        }
    }
}

struct DesignPowerDialog: View {
    let design: PowerDesign
    @Bindable var workspace: Workspace
    @Environment(\.dismiss) private var dismiss
    @State private var fields = ["ALPHA": "0,05", "CPBLOCK": "0"]
    @State private var fitCenters = false
    @State private var fitBlocks = false
    @State private var curve = true
    @State private var submitted = false
    @State private var error: String?

    var body: some View {
        Form {
            field("FACTORS", "Число факторов")
            field("CORNERS", "Угловые точки на повтор")
            Text("Оставьте пустым поле, которое требуется рассчитать.").font(.caption)
            field("REPS", "Повторы")
            field("EFFECT", "Эффект")
            field("POWER", "Целевая мощность")
            field("CPBLOCK", "Центральные точки на блок")
            field("SIGMA", "Стандартное отклонение")
            field("ALPHA", "Уровень значимости")
            field("OMIT", "Число исключаемых членов модели")
            Toggle("Включить центральные точки в модель", isOn: $fitCenters)
            if design == .factorial {
                field("BLOCKS", "Число блоков")
                Toggle("Включить блоки в модель", isOn: $fitBlocks)
            }
            Toggle("Кривые мощности", isOn: $curve)
            if let message = error ?? (submitted ? workspace.sessionIssue ?? workspace.error : nil) {
                Text(message).foregroundStyle(.red)
            }
            HStack {
                Spacer()
                Button("Отмена") { dismiss() }
                Button("Выполнить", action: calculate).keyboardShortcut(.defaultAction)
                    .disabled(workspace.activeSheet == nil || workspace.loading || workspace.sessionTask != nil)
            }
        }.padding(18).frame(width: 475)
            .onChange(of: workspace.sessionTask == nil) { _, finished in
                if submitted && finished && workspace.sessionIssue == nil && workspace.error == nil { dismiss() }
            }
    }

    private func field(_ key: String, _ label: String) -> some View {
        TextField(label, text: Binding(get: { fields[key] ?? "" }, set: { fields[key] = $0 }))
    }

    private func calculate() {
        do {
            var values = [String: String]()
            for (key, input) in fields {
                let parts = input.replacingOccurrences(of: ",", with: ".").split(whereSeparator: \.isWhitespace).map(String.init)
                if parts.isEmpty { continue }
                let numbers = try ToleranceSampleSize.expandList(parts) {
                    guard let n = Double($0), n.isFinite else { throw SigmaError.invalid("Проверьте числовое значение поля " + key + ".") }
                    return n
                }
                values[key] = numbers.map { String($0) }.joined(separator: " ")
            }
            guard let factors = values.removeValue(forKey: "FACTORS"), let corners = values.removeValue(forKey: "CORNERS") else {
                throw SigmaError.invalid("Укажите число факторов и угловых точек.")
            }
            var lines = ["POWER", design.rawValue + " " + factors + " " + corners]
            for key in values.keys.sorted() { lines.append(key + " " + values[key]!) }
            if fitCenters { lines.append("FITC") }
            if fitBlocks { lines.append("FITB") }
            if curve { lines.append("GPCURVE") }
            error = nil
            submitted = true
            workspace.runSession(lines.joined(separator: ";\n") + ".", action: design.title)
        } catch { self.error = error.localizedDescription }
    }
}
