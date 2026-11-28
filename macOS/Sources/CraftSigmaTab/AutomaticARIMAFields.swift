import SigmaCore
import SwiftUI

struct AutomaticARIMAFields: View {
    struct Form {
        var d = "0", pMin = "0", pMax = "2", qMin = "0", qMax = "2"
        var seasonal = false
        var period = "12", seasonalD = "0", seasonalPMin = "0", seasonalPMax = "1", seasonalQMin = "0", seasonalQMax = "1"
        var constant = true
        var criterion = AutomaticARIMA.Criterion.aicc
        var horizon = "", origin = "", confidence = "95"
        var transformation = Transform.none
        var lambda = "0", lowerLambda = "-1", upperLambda = "2"
        var plot = true, acf = true, pacf = true, standardized = true
        var stamp: String?
        var storeModel = true
        var tables = AutomaticARIMA.Table.defaults
        var residualPlots = Set<MovingAverage.ResidualPlot>()
        var residualVariables = Set<String>()

        func options(in sheet: Worksheet) throws -> AutomaticARIMA.Options {
            func integer(_ text: String, default fallback: Int? = nil) throws -> Int {
                let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
                if value.isEmpty, let fallback { return fallback }
                guard let parsed = Int(value) else { throw SigmaError.invalid("Для порядков и периодов нужны целые числа.") }
                return parsed
            }
            func number(_ text: String) throws -> Double {
                guard let value = Double(text.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: ",", with: ".")), value.isFinite else {
                    throw SigmaError.invalid("Укажите числовой уровень вероятности или значение λ.")
                }
                return value
            }
            var settings = AutomaticARIMA.Options()
            settings.difference = try integer(d)
            settings.ar = try .init(integer(pMin), integer(pMax))
            settings.ma = try .init(integer(qMin), integer(qMax))
            if seasonal {
                settings.season = try .init(period: integer(period), difference: integer(seasonalD),
                                            ar: .init(integer(seasonalPMin), integer(seasonalPMax)),
                                            ma: .init(integer(seasonalQMin), integer(seasonalQMax)))
            }
            settings.constant = constant
            settings.criterion = criterion
            settings.horizon = try integer(horizon, default: 0)
            if settings.horizon > 0 && !origin.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                settings.origin = try integer(origin)
            }
            settings.confidence = try number(confidence) / 100
            switch transformation {
            case .none: break
            case .fixed: settings.transformation = try .fixed(number(lambda))
            case .optimal: settings.transformation = try .optimal(lower: number(lowerLambda), upper: number(upperLambda))
            }
            if let stamp, let column = sheet.columns.first(where: { $0.id == stamp }) {
                settings.timeAxis = .init(scale: .stamps([column]))
            }
            settings.showPlot = plot
            settings.showACF = acf
            settings.showPACF = pacf
            settings.standardizedResiduals = standardized
            settings.storeModel = storeModel
            settings.tables = tables
            return settings
        }
    }

    enum Transform: String, CaseIterable {
        case none = "Исходный ряд", fixed = "Заданное λ", optimal = "Подобрать λ"
    }

    let sheet: Worksheet
    @Binding var form: Form

    var body: some View {
        TextField("Порядок разностей d", text: $form.d)
        bounds("Порядок AR (p)", lower: $form.pMin, upper: $form.pMax)
        bounds("Порядок MA (q)", lower: $form.qMin, upper: $form.qMax)
        Toggle("Сезонные модели", isOn: $form.seasonal)
        if form.seasonal {
            TextField("Длина сезона", text: $form.period)
            TextField("Порядок сезонных разностей D", text: $form.seasonalD)
            bounds("Порядок SAR (P)", lower: $form.seasonalPMin, upper: $form.seasonalPMax)
            bounds("Порядок SMA (Q)", lower: $form.seasonalQMin, upper: $form.seasonalQMax)
        }
        Toggle("Включить константу", isOn: $form.constant)
        Picker("Критерий", selection: $form.criterion) {
            ForEach(AutomaticARIMA.Criterion.allCases, id: \.self) { Text($0.label).tag($0) }
        }
        TextField("Горизонт прогноза", text: $form.horizon, prompt: Text("0"))
        if Int(form.horizon.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0 > 0 {
            TextField("Последний период истории", text: $form.origin, prompt: Text("До конца ряда"))
            TextField("Вероятность интервала, %", text: $form.confidence)
        }
        DisclosureGroup("Преобразование Бокса — Кокса") {
            Picker("Преобразование", selection: $form.transformation) {
                ForEach(Transform.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            if form.transformation == .fixed { TextField("λ", text: $form.lambda) }
            if form.transformation == .optimal { bounds("Диапазон λ", lower: $form.lowerLambda, upper: $form.upperLambda) }
        }
        DisclosureGroup("Вывод") {
            Toggle("Сохранить альтернативные модели", isOn: $form.storeModel)
            Toggle("График ряда и прогноза", isOn: $form.plot)
            if form.plot {
                Picker("Столбец меток", selection: $form.stamp) {
                    Text("Индексы наблюдений").tag(String?.none)
                    ForEach(sheet.columns) { column in Text(column.name).tag(Optional(column.id)) }
                }
            }
            Toggle("Автокорреляция остатков", isOn: $form.acf)
            Toggle("Частичная автокорреляция остатков", isOn: $form.pacf)
            Toggle("Стандартизировать остатки на графиках", isOn: $form.standardized)
            ForEach(AutomaticARIMA.Table.allCases, id: \.self) { item in
                Toggle(tableLabel(item), isOn: Binding(get: { form.tables.contains(item) }, set: {
                    if $0 { form.tables.insert(item) } else { form.tables.remove(item) }
                }))
            }
        }
        SeriesResidualFields(sheet: sheet, plots: $form.residualPlots, columns: $form.residualVariables)
    }

    private func bounds(_ title: String, lower: Binding<String>, upper: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title).font(.callout.weight(.medium))
            HStack(spacing: 8) {
                TextField("Мин.", text: lower).accessibilityLabel("\(title), минимум")
                TextField("Макс.", text: upper).accessibilityLabel("\(title), максимум")
            }
        }
    }

    private func tableLabel(_ table: AutomaticARIMA.Table) -> String {
        switch table {
        case .method: "Параметры подбора"
        case .selection: "Таблица моделей"
        case .iterations: "Итерации подгонки"
        case .backcast: "Обратные прогнозы"
        case .backcastResiduals: "Остатки обратного прогноза"
        case .parameters: "Оценки коэффициентов"
        case .correlations: "Корреляции оценок"
        case .summary: "Сводка модели"
        case .chiSquare: "Тест Льюнга — Бокса"
        case .forecasts: "Таблица прогноза"
        }
    }
}
