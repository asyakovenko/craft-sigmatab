import SigmaCore
import SwiftUI

struct TimeSeriesAxisFields: View {
    private typealias Unit = TimeSeriesAxis.Unit

    struct Form: Codable, Equatable {
        enum Mode: String, CaseIterable, Codable {
            case index = "Индекс"
            case calendar = "Календарь"
            case clock = "Часы"
            case stamps = "Метки из столбцов"
        }

        var mode = Mode.index
        var calendarUnits: [TimeSeriesAxis.Unit] = [.day, .month, .year]
        var clockUnits: [TimeSeriesAxis.Unit] = [.hour, .minute, .second]
        var starts: [TimeSeriesAxis.Unit: String] = [:]
        var observationMonths = ""
        var indexStart = ""
        var increment = ""
        var stamps = [String?](repeating: nil, count: 3)

        func apply(to options: inout MovingAverage.Options, in sheet: Worksheet) throws {
            options.timeAxis = try axis(in: sheet)
        }

        func axis(in sheet: Worksheet) throws -> TimeSeriesAxis.Settings {
            if mode == .stamps {
                let selected = stamps.compactMap { $0 }
                let columns = selected.compactMap { id in sheet.columns.first { $0.id == id } }
                guard !columns.isEmpty, columns.count == selected.count, Set(selected).count == selected.count else {
                    throw SigmaError.invalid("Выберите от одного до трёх разных столбцов меток.")
                }
                return .init(scale: .stamps(columns))
            }

            let step = try number(increment, field: "Шаг") ?? 1
            guard step > 0 else { throw SigmaError.invalid("Шаг должен быть положительным.") }
            if mode == .index {
                return .init(start: try number(indexStart, field: "Первый индекс") ?? 1, increment: step)
            }
            let units = mode == .calendar ? calendarUnits : clockUnits
            let values = try units.map { try number(starts[$0, default: ""], field: $0.title) }
            var months: [Int]?
            if units.first == .month, !observationMonths.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                let fields = observationMonths.split(separator: ",", omittingEmptySubsequences: false)
                months = try fields.map { field in
                    guard let value = Int(field.trimmingCharacters(in: .whitespacesAndNewlines)) else {
                        throw SigmaError.invalid("Введите номера месяцев через запятую, например 3, 5, 7.")
                    }
                    return value
                }
            }
            return .init(scale: .calendar(try .init(units: units, overrides: values, increment: step, monthsInYear: months)))
        }

        mutating func sanitize(for sheet: Worksheet) {
            let columns = Set(sheet.columns.map(\.id))
            var seen = Set<String>()
            stamps = stamps.map { value -> String? in
                guard let id = value, columns.contains(id), seen.insert(id).inserted else { return nil }
                return id
            }
        }

        private func number(_ text: String, field: String) throws -> Int? {
            let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if value.isEmpty { return nil }
            guard let number = Int(value) else { throw SigmaError.invalid("Введите целое число в поле «\(field)».") }
            return number
        }
    }

    let sheet: Worksheet
    @Binding var form: Form

    var body: some View {
        DisclosureGroup("Шкала времени") {
            VStack(alignment: .leading, spacing: 7) {
                Picker("Тип шкалы", selection: $form.mode) {
                    ForEach(Form.Mode.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                switch form.mode {
                case .index:
                    input("Первый индекс", text: $form.indexStart, placeholder: "1")
                case .calendar:
                    units(Unit.calendarCombinations, selection: $form.calendarUnits)
                    if form.calendarUnits.first == .month {
                        input("Месяцы наблюдений", text: $form.observationMonths, placeholder: "Все месяцы")
                            .help("Введите номера месяцев через запятую, например 3, 5, 7.")
                    }
                case .clock:
                    units(Unit.clockCombinations, selection: $form.clockUnits)
                case .stamps:
                    ForEach(form.stamps.indices, id: \.self) { index in
                        Picker("Метки \(index + 1)", selection: $form.stamps[index]) {
                            Text("Выберите столбец").tag(String?.none)
                            ForEach(sheet.columns.filter { column in
                                !form.stamps.indices.contains { other in
                                    other != index && form.stamps[other] == column.id
                                }
                            }) { column in
                                Text("\(column.id)  \(column.name)").tag(Optional(column.id))
                            }
                        }
                    }
                }
                if form.mode != .stamps {
                    input("Шаг", text: $form.increment, placeholder: "1")
                }
            }.textFieldStyle(.roundedBorder).padding(.top, 5)
        }
    }

    private func units(_ choices: [[Unit]], selection: Binding<[Unit]>) -> some View {
        Group {
            Picker("Единицы", selection: selection) {
                ForEach(choices, id: \.self) { choice in
                    Text(choice.map(\.title).joined(separator: ", ")).tag(choice)
                }
            }
            ForEach(selection.wrappedValue, id: \.self) { unit in
                input(unit.title, text: Binding(
                    get: { form.starts[unit, default: ""] },
                    set: { form.starts[unit] = $0 }
                ), placeholder: defaultStart(for: unit))
            }
        }
    }

    private func input(_ title: String, text: Binding<String>, placeholder: String) -> some View {
        HStack {
            Text(title).frame(width: 90, alignment: .leading)
            TextField(title, text: text, prompt: Text(placeholder)).labelsHidden()
        }
    }

    private func defaultStart(for unit: Unit) -> String {
        switch unit {
        case .month where form.calendarUnits.first == .month && !form.observationMonths.isEmpty:
            "Первый выбранный месяц"
        case .quarter where form.calendarUnits.first == .month:
            "По начальному месяцу"
        case .hour, .minute, .second: "0"
        default: "Текущее значение"
        }
    }
}
