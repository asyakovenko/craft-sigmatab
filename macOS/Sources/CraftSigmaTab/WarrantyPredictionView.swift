import AppKit
import Charts
import SigmaCore
import SwiftUI
import UniformTypeIdentifiers

struct WarrantyPredictionFields: View {
    typealias Prediction = WarrantyPrediction

    struct Form: Sendable {
        var start: String?, end: String?, frequency: String?, estimates: String?, production: String?
        var fixedEstimates = false
        var options = Prediction.Options()
        var periods = "5"
        var schedule = ""
        var length = ""
        var cost = ""
        var confidence = "95"

        func result(in sheet: Worksheet, cancellation: () throws -> Void) throws -> Prediction.Result {
            let parsing = ReliabilityDistributionIDFields.Form()
            func column(_ id: String) throws -> Column {
                guard let column = sheet.columns.first(where: { $0.id == id && $0.kind == .numeric }) else {
                    throw SigmaError.invalid("Проверьте выбранные числовые столбцы.")
                }
                return column
            }
            func values(_ id: String) throws -> [Double] {
                let numbers = try column(id).sampleNumbers
                guard !numbers.isEmpty, numbers.allSatisfy({ $0 != nil }) else {
                    throw SigmaError.invalid("Заполните все строки выбранного столбца.")
                }
                return numbers.compactMap { $0 }
            }
            guard let start, let end, let count = try parsing.number(periods).flatMap(Int.init(exactly:)) else {
                throw SigmaError.invalid("Выберите столбцы начала и конца и укажите целое число периодов.")
            }
            var request = options
            request.periods = count
            request.warrantyLength = try parsing.number(length)
            request.unitCost = try parsing.number(cost)
            request.confidence = try (parsing.number(confidence) ?? 95) / 100
            if fixedEstimates {
                guard let estimates else { throw SigmaError.invalid("Выберите столбец параметров распределения.") }
                request.estimates = try values(estimates)
            }
            let quantities = try production.map(values) ?? schedule.split { $0.isWhitespace || $0 == ";" }
                .compactMap { try parsing.number(String($0)) }
            request.production = try quantities.map {
                guard let units = Int(exactly: $0) else { throw SigmaError.invalid("Укажите целые объёмы выпуска.") }
                return units
            }
            let data = try IntervalReliability.Input(lower: column(start), upper: column(end), frequency: frequency.map(column))
            return try Prediction.run(data, options: request, cancellation: cancellation)
        }
    }

    let sheet: Worksheet
    @Binding var form: Form

    var body: some View {
        column("Начало интервала", selection: $form.start)
        column("Конец интервала", selection: $form.end)
        column("Частота", selection: $form.frequency)
        Picker("Распределение", selection: $form.options.model) {
            ForEach(Prediction.Analysis.models, id: \.self) { Text($0.name).tag($0) }
        }
        Picker("Параметры", selection: $form.fixedEstimates) {
            Text("Оценить по данным").tag(false)
            Text("Взять из столбца").tag(true)
        }
        if form.fixedEstimates {
            column("Оценки параметров", selection: $form.estimates)
        } else {
            Picker("Метод оценки", selection: $form.options.method) {
                ForEach(Prediction.Analysis.Method.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
        }
        TextField("Периоды прогноза", text: $form.periods)
        column("Столбец объёмов выпуска", selection: $form.production)
        if form.production == nil {
            TextField("Выпуск по периодам", text: $form.schedule, prompt: Text("1000 1200 900"))
        }
        TextField("Срок гарантии", text: $form.length, prompt: Text("Без ограничения"))
        TextField("Стоимость одного отказа", text: $form.cost)
        TextField("Доверие, %", text: $form.confidence)
        Picker("Доверительный интервал", selection: $form.options.confidenceSide) {
            ForEach(Prediction.Analysis.ConfidenceSide.allCases, id: \.self) { Text($0.rawValue).tag($0) }
        }
        Toggle("График отказов", isOn: $form.options.plotFailures)
        if !form.cost.isEmpty { Toggle("График затрат", isOn: $form.options.plotCost) }
        Toggle("Доверительные границы на графиках", isOn: $form.options.plotConfidence)
    }

    private func column(_ title: String, selection: Binding<String?>) -> some View {
        Picker(title, selection: selection) {
            Text("—").tag(nil as String?)
            ForEach(sheet.columns.filter { $0.kind == .numeric }) { column in
                Text("\(column.id) \(column.name)").tag(Optional(column.id))
            }
        }
    }
}

struct WarrantyPredictionView: View {
    let result: WarrantyPrediction.Result
    let accent: Color
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Button("Сохранить PNG", action: save)
            if let error { Text(error).foregroundStyle(.red) }
            WarrantyReport(result: result, accent: accent)
        }
    }

    @MainActor static func render(_ result: WarrantyPrediction.Result) throws -> Data {
        let figure = VStack(alignment: .leading, spacing: 15) {
            Text(WarrantyPrediction.title).font(.title.bold())
            WarrantyReport(result: result, accent: .blue, export: true)
        }
        .padding(24).frame(width: 1100).background(.white).environment(\.colorScheme, .light)
        guard let png = SessionGraphFile.raster(figure, format: .png, dpi: 144) else {
            throw SigmaError.invalid("Не удалось сформировать PNG отчёта.")
        }
        return png
    }

    @MainActor private func save() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        panel.nameFieldStringValue = "WPREDICTIONS.png"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try Self.render(result).write(to: url, options: .atomic)
            error = nil
        } catch { self.error = error.localizedDescription }
    }
}

private struct WarrantyReport: View {
    typealias Estimate = WarrantyPrediction.Analysis.Estimate
    let result: WarrantyPrediction.Result
    let accent: Color
    var export = false

    var body: some View {
        let fitted = result.options.estimates == nil ? result.options.method.rawValue : "Заданные параметры"
        let level = result.options.confidence.formatted(.percent)
        let hasCost = result.options.unitCost != nil
        VStack(alignment: .leading, spacing: 16) {
            Text("\(fitted) · Доверие \(level) · \(result.options.confidenceSide.rawValue)")
                .foregroundStyle(.secondary)
            if result.omittedRows > 0 {
                Text("Строк в расчёте \(result.usedRows.formatted()) · Исключено \(result.omittedRows.formatted())")
                    .font(.callout).foregroundStyle(.secondary)
            }
            table("Распределение", ["Модель"] + result.options.model.reliabilityParameterLabels,
                  [[result.options.model.name] + result.parameters.map(number)])
            table("Текущие гарантийные обращения",
                  ["Отгружено", "Отказы", "Под риском", "Ожидалось"] + bounds,
                  [[result.shipped.formatted(), result.observed.formatted(), result.atRisk.formatted()] + values(result.current)])
            if result.options.plotFailures {
                chart("Накопленный прогноз отказов", estimate: { $0.failures })
            }
            if hasCost, result.options.plotCost {
                chart("Накопленный прогноз затрат", estimate: { $0.cost })
            }
            table("Прогноз отказов", ["Период", "Выпуск", "Под риском", "Ожидается"] + bounds,
                  result.forecast.map { [String($0.period), $0.production.formatted(), $0.potential.formatted()] + values($0.failures) })
            if hasCost {
                table("Прогноз затрат", ["Период", "Ожидается"] + bounds,
                      result.forecast.compactMap { row in row.cost.map { [String(row.period)] + values($0) } })
            }
        }
    }

    private var bounds: [String] {
        switch result.options.confidenceSide {
        case .twoSided: ["Нижняя", "Верхняя"]
        case .lower: ["Нижняя"]
        case .upper: ["Верхняя"]
        }
    }

    private func chart(_ title: String, estimate: @escaping (WarrantyPrediction.Forecast) -> Estimate?) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.subheadline.weight(.semibold))
            Chart {
                ForEach(result.forecast, id: \.period) { row in
                    if let value = estimate(row) {
                        if result.options.plotConfidence {
                            AreaMark(x: .value("Период", row.period),
                                     yStart: .value("Нижняя", value.lower ?? value.value),
                                     yEnd: .value("Верхняя", value.upper ?? value.value))
                                .foregroundStyle(accent.opacity(0.18))
                        }
                        LineMark(x: .value("Период", row.period), y: .value("Прогноз", value.value))
                            .foregroundStyle(accent)
                        PointMark(x: .value("Период", row.period), y: .value("Прогноз", value.value))
                            .foregroundStyle(accent).symbolSize(18)
                    }
                }
            }
            .chartXAxisLabel("Период")
            .chartXScale(domain: 0...max(result.options.periods, 1))
            .frame(height: 170)
            .accessibilityLabel(title)
        }
        .padding(12)
        .background(.quaternary.opacity(0.32), in: RoundedRectangle(cornerRadius: 10))
    }

    private func table(_ title: String, _ header: [String], _ rows: [[String]]) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title).font(.subheadline.weight(.semibold))
            AnalysisResultsTable(header: header, rows: rows, scrolls: !export)
        }
    }

    private func values(_ estimate: Estimate) -> [String] {
        [number(estimate.value)] + [estimate.lower, estimate.upper].compactMap { $0 }.map(number)
    }

    private func number(_ value: Double) -> String {
        value.formatted(.number.precision(.significantDigits(1...8)))
    }
}
