import SigmaCore
import SwiftUI

struct ARIMAFields: View {
    struct Form {
        var p = "1", d = "0", q = "0"
        var seasonal = false
        var seasonalP = "0", seasonalD = "0", seasonalQ = "1", period = "12"
        var constant: Bool?
        var startingColumn: String?
        var horizon = "", origin = ""
        var showPlot = true, showACF = false, showPACF = false
        var brief = 2
        var plots = Set<MovingAverage.ResidualPlot>()
        var residualColumns = Set<String>()

        func options(in sheet: Worksheet) throws -> ARIMA.Options {
            func integer(_ field: String, fallback: Int? = nil) throws -> Int {
                let text = field.trimmingCharacters(in: .whitespacesAndNewlines)
                if text.isEmpty, let fallback { return fallback }
                guard let value = Int(text) else { throw SigmaError.invalid("Введите целые порядки и номера периодов.") }
                return value
            }
            var order = try ARIMA.Orders(ar: integer(p), difference: integer(d), ma: integer(q))
            if seasonal {
                order.seasonalAR = try integer(seasonalP)
                order.seasonalDifference = try integer(seasonalD)
                order.seasonalMA = try integer(seasonalQ)
                order.period = try integer(period)
            }
            var settings = ARIMA.Options(orders: order)
            settings.constant = constant
            settings.horizon = try integer(horizon, fallback: 0)
            if settings.horizon > 0, !origin.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                settings.origin = try integer(origin)
            }
            if let startingColumn {
                guard let column = sheet.columns.first(where: { $0.id == startingColumn }), column.kind == .numeric else {
                    throw SigmaError.invalid("Выберите числовой столбец начальных коэффициентов.")
                }
                let numbers = column.sampleNumbers.compactMap { $0 }
                guard numbers.count == column.sampleNumbers.count else {
                    throw SigmaError.invalid("Начальные коэффициенты должны быть заданы без пропусков.")
                }
                settings.starting = numbers
            }
            settings.brief = brief
            settings.showPlot = showPlot
            settings.showACF = showACF
            settings.showPACF = showPACF
            return settings
        }
    }

    let sheet: Worksheet
    @Binding var form: Form

    var body: some View {
        orders("Несезонные порядки", labels: ["p", "d", "q"], values: [$form.p, $form.d, $form.q])
        Toggle("Сезонная модель", isOn: $form.seasonal)
        if form.seasonal {
            TextField("Длина сезона", text: $form.period)
            orders("Сезонные порядки", labels: ["P", "D", "Q"], values: [$form.seasonalP, $form.seasonalD, $form.seasonalQ])
        }
        Picker("Константа", selection: $form.constant) {
            Text("Автоматически").tag(Bool?.none)
            Text("Включить").tag(Bool?.some(true))
            Text("Исключить").tag(Bool?.some(false))
        }
        TextField("Периоды прогноза", text: $form.horizon, prompt: Text("0"))
        if Int(form.horizon.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0 > 0 {
            TextField("Последний период истории", text: $form.origin, prompt: Text("До конца ряда"))
        }
        DisclosureGroup("Подгонка и вывод") {
            Picker("Начальные коэффициенты", selection: $form.startingColumn) {
                Text("Автоматически").tag(String?.none)
                ForEach(sheet.columns.filter { $0.kind == .numeric }) { column in
                    Text(column.name).tag(Optional(column.id))
                }
            }
            Picker("Таблицы отчёта", selection: $form.brief) {
                Text("Итоговые оценки").tag(1)
                Text("Итоговые оценки и итерации").tag(2)
                Text("Также корреляции оценок").tag(3)
                Text("Также остатки обратного прогноза").tag(4)
            }
            Toggle("График ряда и прогноза", isOn: $form.showPlot)
            Toggle("Автокорреляция остатков", isOn: $form.showACF)
            Toggle("Частичная автокорреляция остатков", isOn: $form.showPACF)
        }
        SeriesResidualFields(sheet: sheet, plots: $form.plots, columns: $form.residualColumns)
    }

    private func orders(_ title: String, labels: [String], values: [Binding<String>]) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title).font(.callout.weight(.medium))
            HStack(spacing: 8) {
                ForEach(labels.indices, id: \.self) { index in
                    HStack(spacing: 4) {
                        Text(labels[index]).font(.callout.monospaced())
                        TextField(labels[index], text: values[index])
                            .labelsHidden()
                            .accessibilityLabel("\(title) \(labels[index])")
                    }
                }
            }
        }
    }
}
