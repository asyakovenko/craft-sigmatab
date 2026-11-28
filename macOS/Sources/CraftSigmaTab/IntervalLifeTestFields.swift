import SigmaCore
import SwiftUI

struct IntervalLifeTestFields: View {
    typealias Test = ReliabilityLifeTest

    struct Form: Sendable {
        var overview = IntervalReliabilityOverviewFields.Form()
        var times = ""
        var failureProbability = false
        var additionalTimes = false
        var showHazard = false
        var failureModes = Test.FailureModes()

        func result(in sheet: Worksheet, cancellation: () throws -> Void) throws -> Test.Result {
            let mode = overview.mode()
            let (inputs, group, provided) = try overview.input.request(in: sheet, includeFailureModes: overview.kind == .parametric)
            var options = provided
            let defaults = Test.defaultPercentiles
            options.percentiles = Set(defaults + provided.percentiles).sorted()
            let times = try times.split { $0.isWhitespace || $0 == ";" }
                .compactMap { try overview.input.settings.number(String($0)) }
            let plots: Set<Test.Plot>? = if overview.kind == .parametric && showHazard {
                [.probability, failureProbability ? .failure : .survival, .hazard]
            } else { nil }
            let tables: Set<Test.Table>? = if overview.kind == .actuarial && additionalTimes {
                [.method, .censoring, .characteristics, .probability, .actuarial, .hazard, .additionalTimes]
            } else { nil }
            return try Test.runIntervals(inputs, by: group, mode: mode, options: options, times: times,
                                         failureProbability: failureProbability, tables: tables, plots: plots,
                                         failureModes: failureModes, cancellation: cancellation)
        }
    }

    let sheet: Worksheet
    @Binding var form: Form

    var body: some View {
        IntervalReliabilityOverviewFields(sheet: sheet, form: $form.overview, showFailureModes: true)
        TextField("Время для оценки вероятности", text: $form.times, prompt: Text("30000 50000 90000"))
        Picker("Вероятность", selection: $form.failureProbability) {
            Text("Выживаемость").tag(false)
            Text("Накопленная вероятность отказа").tag(true)
        }
        if form.overview.kind == .parametric {
            TextField("Дополнительные процентили", text: $form.overview.input.settings.percentiles, prompt: Text("0,1 2,5"))
            TextField("Доверие, %", text: $form.overview.input.settings.confidence, prompt: Text("95"))
            Picker("Доверительный интервал", selection: $form.overview.input.settings.options.confidenceSide) {
                ForEach(Test.Analysis.ConfidenceSide.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            if !form.overview.input.warranty && form.overview.input.rows.contains(where: { $0.failureMode != nil }) {
                Picker("Цензурирование по другим причинам", selection: $form.failureModes.endpoint) {
                    ForEach(Test.CompetingEndpoint.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                Toggle("Отчёт по каждой причине", isOn: $form.failureModes.showComponents)
            }
            Toggle("График интенсивности отказов", isOn: $form.showHazard)
        } else if form.overview.kind == .actuarial {
            Toggle("Время до отказа половины работающих изделий", isOn: $form.additionalTimes)
        }
    }
}
