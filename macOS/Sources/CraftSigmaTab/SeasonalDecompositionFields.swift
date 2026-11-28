import SigmaCore
import SwiftUI

struct SeasonalDecompositionFields: View {
    struct Form {
        var length = "12"
        var model = SeasonalDecomposition.Model.multiplicative
        var withTrend = true
        var first = "1"
        var horizon = ""
        var firstForecast = ""
        var title = ""
        var axis = TimeSeriesAxisFields.Form()
        var plots = Set<MovingAverage.ResidualPlot>()
        var residualColumns = Set<String>()
        var showPlot = true
        var showValues = false

        func options(in sheet: Worksheet) throws -> SeasonalDecomposition.Options {
            var options = SeasonalDecomposition.Options(length: try integer(length, field: "Длина цикла"))
            options.model = model
            options.withTrend = withTrend
            options.first = try integer(first, field: "Первый сезонный период")
            if !horizon.trimmingCharacters(in: .whitespaces).isEmpty {
                options.horizon = try integer(horizon, field: "Периоды прогноза")
            }
            if options.horizon > 0, !firstForecast.trimmingCharacters(in: .whitespaces).isEmpty {
                let period = try integer(firstForecast, field: "Первый период прогноза")
                guard period > 1 else { throw SigmaError.invalid("Первый период прогноза должен быть больше 1.") }
                options.origin = period - 1
            }
            let customTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
            if !customTitle.isEmpty { options.title = customTitle }
            options.timeAxis = try axis.axis(in: sheet)
            options.showPlot = showPlot
            options.showValues = showValues
            return options
        }

        private func integer(_ text: String, field: String) throws -> Int {
            guard let value = Int(text.trimmingCharacters(in: .whitespaces)) else {
                throw SigmaError.invalid("Введите целое число в поле «\(field)».")
            }
            return value
        }
    }

    let sheet: Worksheet
    @Binding var form: Form

    var body: some View {
        TextField("Длина сезонного цикла", text: $form.length, prompt: Text("12"))
        Picker("Модель", selection: $form.model) {
            ForEach(SeasonalDecomposition.Model.allCases, id: \.self) { Text($0.label).tag($0) }
        }
        Picker("Компоненты", selection: $form.withTrend) {
            Text("Тренд и сезонность").tag(true)
            Text("Только сезонность").tag(false)
        }
        TextField("Периоды прогноза", text: $form.horizon, prompt: Text("0"))
        if !(form.horizon.isEmpty || form.horizon == "0") {
            TextField("Первый период прогноза", text: $form.firstForecast, prompt: Text("После последней строки"))
        }
        TimeSeriesAxisFields(sheet: sheet, form: $form.axis)
        DisclosureGroup("Параметры и график") {
            TextField("Первый сезонный период", text: $form.first, prompt: Text("1"))
            TextField("Название графика", text: $form.title)
            Toggle("Показать общий график", isOn: $form.showPlot)
            Toggle("Показать значения компонентов", isOn: $form.showValues)
        }
        SeriesResidualFields(sheet: sheet, plots: $form.plots, columns: $form.residualColumns)
    }
}
