import SigmaCore
import SwiftUI

struct TrendAnalysisFields: View {
    struct Form {
        var model = TrendAnalysis.Model.linear
        var horizon = ""
        var firstForecast = ""
        var title = ""
        var priors = ""
        var weights = ""
        var axis = TimeSeriesAxisFields.Form()
        var plots = Set<MovingAverage.ResidualPlot>()
        var residualColumns = Set<String>()
        var showPlot = true
        var showValues = false

        func options(in sheet: Worksheet) throws -> TrendAnalysis.Options {
            var settings = TrendAnalysis.Options()
            settings.model = model
            let periods = horizon.trimmingCharacters(in: .whitespaces)
            if !periods.isEmpty {
                guard let count = Int(periods), count >= 0 else {
                    throw SigmaError.invalid("Укажите целое число периодов прогноза.")
                }
                settings.horizon = count
            }
            let origin = firstForecast.trimmingCharacters(in: .whitespaces)
            if settings.horizon > 0, !origin.isEmpty {
                guard let period = Int(origin), period > 1 else {
                    throw SigmaError.invalid("Первый период прогноза должен быть больше 1.")
                }
                settings.origin = period - 1
            }
            let customTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
            if !customTitle.isEmpty { settings.title = customTitle }
            settings.priors = try values(priors, field: "Предыдущие коэффициенты")
            settings.weights = try values(weights, field: "Веса новых коэффициентов")
            settings.timeAxis = try axis.axis(in: sheet)
            settings.showPlot = showPlot
            settings.showValues = showValues
            return settings
        }

        private func values(_ text: String, field: String) throws -> [Double]? {
            let tokens = text.split(whereSeparator: \.isWhitespace)
            if tokens.isEmpty { return nil }
            return try tokens.map { token in
                guard let value = Double(token.replacingOccurrences(of: ",", with: ".")), value.isFinite else {
                    throw SigmaError.invalid("Введите числа через пробел в поле «\(field)».")
                }
                return value
            }
        }
    }

    let sheet: Worksheet
    @Binding var form: Form

    var body: some View {
        Picker("Модель тренда", selection: $form.model) {
            ForEach(TrendAnalysis.Model.allCases, id: \.self) { model in
                Text(model.label).tag(model)
            }
        }
        TextField("Периоды прогноза", text: $form.horizon, prompt: Text("0"))
        if !(form.horizon.isEmpty || form.horizon == "0") {
            TextField("Первый период прогноза", text: $form.firstForecast, prompt: Text("После последней строки"))
        }
        TimeSeriesAxisFields(sheet: sheet, form: $form.axis)
        DisclosureGroup("Параметры тренда") {
            TextField("Название графика", text: $form.title)
            TextField("Предыдущие коэффициенты", text: $form.priors)
            if !form.priors.isEmpty {
                TextField("Веса новых коэффициентов", text: $form.weights, prompt: Text("По 0,2"))
            }
            Toggle("Показать график тренда", isOn: $form.showPlot)
            Toggle("Показать наблюдения и остатки", isOn: $form.showValues)
        }
        SeriesResidualFields(sheet: sheet, plots: $form.plots, columns: $form.residualColumns)
    }
}

struct SeriesResidualFields: View {
    let sheet: Worksheet
    @Binding var plots: Set<MovingAverage.ResidualPlot>
    @Binding var columns: Set<String>
    var fourPack: Binding<Bool>? = nil

    var body: some View {
        DisclosureGroup("Графики остатков") {
            if let fourPack {
                Toggle("Четыре в одном", isOn: fourPack)
            } else {
                Toggle("Все четыре графика", isOn: Binding(
                    get: { plots.count == MovingAverage.ResidualPlot.allCases.count },
                    set: { enabled in plots = enabled ? Set(MovingAverage.ResidualPlot.allCases) : [] }
                ))
            }
            if fourPack?.wrappedValue != true {
                ForEach(MovingAverage.ResidualPlot.allCases, id: \.self) { plot in
                    Toggle(plot.label, isOn: inclusion(of: plot, in: $plots))
                }
            }
            Menu("Переменные для сравнения") {
                ForEach(sheet.columns.filter { $0.kind != .text }) { column in
                    Toggle(column.name, isOn: inclusion(of: column.id, in: $columns))
                }
            }
        }
    }

    private func inclusion<Value: Hashable>(of value: Value, in elements: Binding<Set<Value>>) -> Binding<Bool> {
        Binding(get: { elements.wrappedValue.contains(value) }, set: { enabled in
            if enabled { elements.wrappedValue.insert(value) }
            else { elements.wrappedValue.remove(value) }
        })
    }
}
