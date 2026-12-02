import Charts
import SigmaCore
import SwiftUI

struct TestPowerForm {
    var sigma = ""
    var baseline = ""
    var sizes = ""
    var effects = ""
    var targets = "0,8"
    var alpha = "0,05"
    var alternative = Alternative.twoSided
    var curve = true

    func commands(for method: TestPower.Method, number: (String, String) throws -> Double) throws -> [String] {
        let fractions = method == .proportions
        let reference = try number(fractions ? baseline : sigma, method.referenceLabel)
        let risk = try number(alpha, "Уровень значимости")
        let direction = alternative == .less ? -1 : (alternative == .greater ? 1 : 0)
        var lines = ["POWER", method.rawValue, "\(fractions ? "PBASELINE" : "SIGMA") \(reference)",
                     "ALPHA \(risk)", "ALTERNATIVE \(direction)"]
        let fields = [("SAMPLE", sizes, "Объём выборки"), (fractions ? "PCOMPARE" : "DIFFERENCE", effects, method.effectLabel),
                      ("POWER", targets, "Целевая мощность")]
        for (keyword, text, label) in fields {
            let parts = text.split(whereSeparator: \.isWhitespace).map(String.init)
            if !parts.isEmpty {
                let values = try ToleranceSampleSize.expandList(parts) { try number($0, label) }
                lines.append(keyword + " " + values.map { String($0) }.joined(separator: " "))
            }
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
        field(method.sizeLabel, hint: "10:50/10", value: $form.sizes)
        field(method.effectLabel, hint: method == .proportions ? "0,55" : "1", value: $form.effects)
        field("Целевая мощность", hint: "0,8 0,9 0,95", value: $form.targets)
        Divider()
        field(method.referenceLabel, hint: method == .proportions ? "0,45" : "3",
              value: method == .proportions ? $form.baseline : $form.sigma)
        field("Уровень значимости", hint: "0,05", value: $form.alpha)
        Picker("Альтернатива", selection: $form.alternative) {
            Text("Не равно").tag(Alternative.twoSided)
            Text("Меньше").tag(Alternative.less)
            Text("Больше").tag(Alternative.greater)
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
