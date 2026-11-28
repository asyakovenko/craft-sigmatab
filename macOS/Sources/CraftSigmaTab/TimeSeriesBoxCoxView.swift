import SigmaCore
import SwiftUI

struct TimeSeriesBoxCoxFields: View {
    enum Selection: String, CaseIterable, Identifiable {
        case automatic = "Оптимальное λ"
        case logarithm = "Натуральный логарифм"
        case root = "Квадратный корень"
        case fixed = "Заданное λ"

        var id: Self { self }
    }

    enum Storage: Equatable, Hashable {
        case none, append, column(String)

        var replacement: [String]? {
            if case .column(let id) = self { return [id] }
            return nil
        }
    }

    struct Form {
        var period = ""
        var selection = Selection.automatic
        var fixedLambda = ""
        var lower = "-1"
        var upper = "2"
        var showPlots = true
        var stampID: String?
        var storage = Storage.none

        func settings(in sheet: Worksheet) throws -> (TimeSeriesBoxCox.Options, Column?) {
            let periodText = period.trimmingCharacters(in: .whitespacesAndNewlines)
            let interval = Int(periodText)
            guard periodText.isEmpty || interval != nil else { throw SigmaError.invalid("Введите целый сезонный период.") }
            func number(_ input: String) throws -> Double {
                let text = input.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: ",", with: ".")
                guard let value = Double(text), value.isFinite else { throw SigmaError.invalid("Введите числовое значение λ.") }
                return value
            }
            let mode: TimeSeriesBoxCox.Mode
            switch selection {
            case .automatic: mode = .automatic(lower: try number(lower), upper: try number(upper))
            case .logarithm: mode = .fixed(0)
            case .root: mode = .fixed(0.5)
            case .fixed: mode = .fixed(try number(fixedLambda))
            }
            let stamp = showPlots ? sheet.columns.first { $0.id == stampID } : nil
            guard !showPlots || stampID == nil || stamp != nil else { throw SigmaError.invalid("Выберите столбец меток.") }
            return (.init(period: interval, mode: mode, showPlots: showPlots), stamp)
        }
    }

    let sheet: Worksheet
    @Binding var form: Form

    var body: some View {
        TextField("Сезонный период", text: $form.period, prompt: Text("2"))
        Picker("Параметр λ", selection: $form.selection) {
            ForEach(Selection.allCases) { Text($0.rawValue).tag($0) }
        }
        if form.selection == .automatic {
            TextField("Нижняя граница λ", text: $form.lower)
            TextField("Верхняя граница λ", text: $form.upper)
        } else if form.selection == .fixed {
            TextField("Значение λ", text: $form.fixedLambda, prompt: Text("от −5 до 5"))
        }
        Toggle("Показать графики", isOn: $form.showPlots)
        if form.showPlots {
            Picker("Метки времени", selection: $form.stampID) {
                Text("Номера наблюдений").tag(String?.none)
                ForEach(sheet.columns) { column in
                    Text("\(column.id)  \(column.name)").tag(Optional(column.id))
                }
            }
        }
        Picker("Записать на лист", selection: $form.storage) {
            Text("Без записи").tag(Storage.none)
            Text("Новый столбец").tag(Storage.append)
            ForEach(sheet.columns) { column in
                Text("\(column.id)  \(column.name)").tag(Storage.column(column.id))
            }
        }
    }
}

struct TimeSeriesBoxCoxView: View {
    let result: TimeSeriesBoxCox.Result
    let store: (([Column]) -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if result.options.showMethod {
                Text("Метод").font(.headline)
                AnalysisResultsTable(header: ["Параметр", "Значение"], rows: methodRows)
            }
            if let output = result.transformed {
                if let store { Button("Записать преобразованный ряд на лист") { store([output]) } }
            } else {
                Text("При λ = 1 значения ряда сохраняются.").font(.callout).foregroundStyle(.secondary)
            }
            if let plot = result.plot { TimeSeriesPlotView(result: plot) }
        }
    }

    private var methodRows: [[String]] {
        var rows = [["Наблюдения", result.sampleCount.formatted()]]
        if let period = result.options.period ?? result.usedBlocks.map({ _ in 2 }) {
            rows.append(["Сезонный период", period.formatted()])
        }
        if case .automatic(let lower, let upper) = result.options.mode,
           let estimate = result.optimal, let blocks = result.usedBlocks {
            rows += [
                ["Полные блоки", blocks.formatted()],
                ["Интервал поиска λ", "[\(number(lower)) … \(number(upper))]"],
                ["Оптимальное λ", number(estimate)],
                ["Округлённое λ", number(result.lambda)],
            ]
        } else {
            rows.append(["Заданное λ", number(result.lambda)])
        }
        let lambda = result.lambda
        let expression = lambda == 0 ? "ln(x)" : lambda == 1 ? "x" : "\(lambda < 0 ? "−" : "")x^(\(number(lambda)))"
        rows.append(["Преобразование", expression])
        return rows
    }

    private func number(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(0...6)))
    }
}
