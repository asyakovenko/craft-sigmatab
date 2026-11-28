import SigmaCore
import SwiftUI

struct IntervalReliabilityOverviewFields: View {
    typealias Overview = ReliabilityDistributionOverview

    struct Form: Sendable {
        enum Kind: String, CaseIterable, Sendable {
            case parametric = "С распределением"
            case turnbull = "Тёрнбулл"
            case actuarial = "Таблица дожития"
        }

        var input = IntervalReliabilityFields.Form()
        var kind = Kind.parametric
        var model = Overview.Analysis.Model.weibull

        func mode() -> Overview.Mode {
            switch kind {
            case .parametric: .parametric(model)
            case .turnbull: .turnbull
            case .actuarial: .intervalActuarial
            }
        }

        func result(in sheet: Worksheet, cancellation: () throws -> Void) throws -> Overview.Result {
            let (samples, group, options) = try input.request(in: sheet)
            return try Overview.runIntervals(samples, by: group, mode: mode(), options: options, cancellation: cancellation)
        }
    }

    let sheet: Worksheet
    @Binding var form: Form
    var showFailureModes = false

    var body: some View {
        Picker("Тип анализа", selection: $form.kind) {
            ForEach(Form.Kind.allCases, id: \.self) { Text($0.rawValue).tag($0) }
        }
        IntervalReliabilityFields(sheet: sheet, form: $form.input, showModels: false,
                                  showFailureModes: showFailureModes && form.kind == .parametric)
        if form.kind == .parametric {
            Picker("Распределение", selection: $form.model) {
                ForEach(Overview.Analysis.models) { Text($0.name).tag($0) }
            }
            Picker("Оценка параметров", selection: $form.input.settings.options.method) {
                ForEach(Overview.Analysis.Method.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
        }
        DisclosureGroup("Параметры графиков") {
            if form.kind != .parametric {
                TextField("Доверие, %", text: $form.input.settings.confidence, prompt: Text("95"))
                Picker("Доверительный интервал", selection: $form.input.settings.options.confidenceSide) {
                    ForEach(Overview.Analysis.ConfidenceSide.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
            }
            Toggle("Раздельные графики выборок", isOn: $form.input.settings.options.separate)
            TextField("Минимум оси времени", text: $form.input.settings.xMinimum)
            TextField("Максимум оси времени", text: $form.input.settings.xMaximum)
        }
    }
}
