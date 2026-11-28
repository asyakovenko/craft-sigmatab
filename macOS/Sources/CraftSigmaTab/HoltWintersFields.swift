import SigmaCore
import SwiftUI

struct HoltWintersFields: View {
    struct Form {
        var length = "12"
        var first = "1"
        var model = SeasonalDecomposition.Model.multiplicative
        var alpha = "0,2"
        var gamma = "0,2"
        var delta = "0,2"
        var report = SingleExponentialFields.Form()

        func options(in sheet: Worksheet) throws -> HoltWinters.Options {
            let length = Int(length.trimmingCharacters(in: .whitespacesAndNewlines))
            let first = Int(first.trimmingCharacters(in: .whitespacesAndNewlines))
            guard let length, length >= 2, let first, (1...length).contains(first) else {
                throw SigmaError.invalid("Введите целую длину сезона от 2 и начальную фазу в пределах сезона.")
            }
            let weights = [alpha, gamma, delta].compactMap {
                Double($0.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: ",", with: "."))
            }
            guard weights.count == 3, weights.allSatisfy({ (0...1).contains($0) }) else {
                throw SigmaError.invalid("Введите три веса от 0 до 1.")
            }
            let common = try report.options(in: sheet)
            var options = HoltWinters.Options(length: length)
            options.first = first
            options.model = model
            options.weights = .init(level: weights[0], trend: weights[1], seasonal: weights[2])
            options.horizon = common.horizon
            options.origin = common.origin
            options.timeAxis = common.timeAxis
            options.plotSmoothed = common.plotSmoothed
            options.showPlot = common.showPlot
            options.showValues = common.showValues
            let title = report.title.trimmingCharacters(in: .whitespacesAndNewlines)
            if !title.isEmpty { options.title = title }
            return options
        }
    }

    let sheet: Worksheet
    @Binding var form: Form

    var body: some View {
        TextField("Длина сезона", text: $form.length)
        Picker("Модель", selection: $form.model) {
            ForEach(SeasonalDecomposition.Model.allCases, id: \.self) { Text($0.label).tag($0) }
        }
        TextField("Начальная фаза", text: $form.first)
        TextField("Вес уровня α", text: $form.alpha)
        TextField("Вес тренда γ", text: $form.gamma)
        TextField("Вес сезонности δ", text: $form.delta)
        SmoothingReportFields(sheet: sheet, form: $form.report)
    }
}
