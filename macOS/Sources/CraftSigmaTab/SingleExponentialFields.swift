import SigmaCore
import SwiftUI

struct SingleExponentialFields: View {
    struct Form {
        var automatic = true
        var weight = "0,3"
        var trendWeight = "0,2"
        var initial = ""
        var horizon = ""
        var firstForecast = ""
        var title = ""
        var axis = TimeSeriesAxisFields.Form()
        var plots = Set<MovingAverage.ResidualPlot>()
        var residualColumns = Set<String>()
        var plot: Plot = .fits
        var showValues = false

        func options(in sheet: Worksheet) throws -> SingleExponential.Options {
            var options = SingleExponential.Options()
            if !automatic {
                guard let alpha = weight.number, (0...2).contains(alpha) else {
                    throw SigmaError.invalid("Введите вес от 0 до 2.")
                }
                options.weight = alpha
                if !initial.trimmed.isEmpty {
                    guard let start = initial.number else {
                        throw SigmaError.invalid("Введите числовое начальное значение.")
                    }
                    options.initial = start
                }
            }
            if !horizon.trimmed.isEmpty {
                guard let total = Int(horizon.trimmed), total >= 0 else {
                    throw SigmaError.invalid("Введите целое число периодов прогноза.")
                }
                options.horizon = total
            }
            if options.horizon > 0, !firstForecast.trimmed.isEmpty {
                guard let first = Int(firstForecast.trimmed), first > 1 else {
                    throw SigmaError.invalid("Первый период прогноза должен быть больше 1.")
                }
                options.origin = first - 1
            }
            if !title.trimmed.isEmpty { options.title = title.trimmed }
            options.timeAxis = try axis.axis(in: sheet)
            options.plotSmoothed = plot == .smoothed
            options.showPlot = plot != .hidden
            options.showValues = showValues
            return options
        }
        func doubleOptions(in sheet: Worksheet) throws -> DoubleExponential.Options {
            let formOptions = try options(in: sheet)
            var options = DoubleExponential.Options()
            if let level = formOptions.weight {
                guard let trend = trendWeight.number, level > 0, level < 2,
                      (0...100).contains(trend), level * (2 + trend) < 4 else {
                    throw SigmaError.invalid("Укажите допустимые веса уровня и тренда.")
                }
                options.weights = .init(level: level, trend: trend)
            }
            options.horizon = formOptions.horizon
            options.origin = formOptions.origin
            if !title.trimmed.isEmpty { options.title = title.trimmed }
            options.timeAxis = formOptions.timeAxis
            options.plotSmoothed = formOptions.plotSmoothed
            options.showPlot = formOptions.showPlot
            options.showValues = formOptions.showValues
            return options
        }

    }

    enum Plot: String, CaseIterable {
        case fits = "Расчётные значения"
        case smoothed = "Сглаженные значения"
        case hidden = "Скрыть график"
    }

    let sheet: Worksheet
    @Binding var form: Form
    var double = false

    var body: some View {
        Picker(double ? "Веса сглаживания" : "Вес сглаживания", selection: $form.automatic) {
            Text(double ? "Автоматически, ARIMA(0,2,2)" : "Автоматически, ARIMA(0,1,1)").tag(true)
            Text(double ? "Указать веса" : "Указать вес").tag(false)
        }
        if !form.automatic {
            TextField(double ? "Вес уровня α" : "Вес α", text: $form.weight)
            if double {
                TextField("Вес тренда γ", text: $form.trendWeight)
            } else {
                TextField("Начальное значение", text: $form.initial, prompt: Text("Среднее первых наблюдений"))
            }
        }
        SmoothingReportFields(sheet: sheet, form: $form)
    }
}

struct SmoothingReportFields: View {
    let sheet: Worksheet
    @Binding var form: SingleExponentialFields.Form

    var body: some View {
        TextField("Периоды прогноза", text: $form.horizon, prompt: Text("0"))
        if !(form.horizon.trimmed.isEmpty || form.horizon.trimmed == "0") {
            TextField("Первый период прогноза", text: $form.firstForecast, prompt: Text("После последней строки"))
        }
        TimeSeriesAxisFields(sheet: sheet, form: $form.axis)
        DisclosureGroup("Отчёт и график") {
            TextField("Название графика", text: $form.title)
            Picker("На графике", selection: $form.plot) {
                ForEach(SingleExponentialFields.Plot.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            Toggle("Показать наблюдения и остатки", isOn: $form.showValues)
        }
        SeriesResidualFields(sheet: sheet, plots: $form.plots, columns: $form.residualColumns)
    }
}

private extension String {
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }

    var number: Double? {
        guard let value = Double(trimmed.replacingOccurrences(of: ",", with: ".")), value.isFinite else { return nil }
        return value
    }
}
