import Foundation

public enum DateRounding {
    public enum Unit: String, CaseIterable, Sendable {
        case year = "YEAR", quarter = "QUARTER", month = "MONTH", week = "WEEK", day = "DAY"
        case hour = "HOUR", minute = "MINUTE", second = "SECOND", tenth = "TENTH", hundredth = "HUNDREDTH", thousandth = "THOUSANDTH"

        public var title: String {
            switch self {
            case .year: "Год"
            case .quarter: "Квартал"
            case .month: "Месяц"
            case .week: "Неделя"
            case .day: "День"
            case .hour: "Час"
            case .minute: "Минута"
            case .second: "Секунда"
            case .tenth: "Десятая секунды"
            case .hundredth: "Сотая секунды"
            case .thousandth: "Тысячная секунды"
            }
        }
    }

    public enum Method: String, CaseIterable, Sendable { case down, up = "UP", nearest = "NEAREST" }

    static func round(_ serial: Double, unit: Unit, method: Method) throws -> Double {
        let outside = SigmaError.invalid("Дата после округления выходит за допустимый диапазон.")
        guard WorksheetDates.contains(serial) else { throw outside }
        let perDay = WorksheetDates.dayMilliseconds
        let ticks = Int((serial * Double(perDay)).rounded())
        let day = Int(floor(Double(ticks) / Double(perDay)))
        guard day <= WorksheetDates.maximumDay else { throw outside }
        let lower: Int, upper: Int, midpoint: Int
        switch unit {
        case .year, .quarter, .month:
            let date = WorksheetDates.dateParts(day)
            let months = unit == .year ? 12 : (unit == .quarter ? 3 : 1)
            let startMonth = (date.month - 1) / months * months + 1
            let next = startMonth - 1 + months
            guard let start = WorksheetDates.dayIndex(year: date.year, month: startMonth, day: 1),
                  let middle = WorksheetDates.dayIndex(year: date.year, month: startMonth + months / 2, day: unit == .year ? 1 : 16) else { throw outside }
            lower = start * perDay
            upper = (WorksheetDates.dayIndex(year: date.year + next / 12, month: next % 12 + 1, day: 1) ?? (WorksheetDates.maximumDay + 1)) * perDay
            midpoint = middle * perDay
        default:
            let step: Int
            switch unit {
            case .week: step = 7 * perDay
            case .day: step = perDay
            case .hour: step = 3_600_000
            case .minute: step = 60_000
            case .second: step = 1000
            case .tenth: step = 100
            case .hundredth: step = 10
            default: step = 1
            }
            // Serial day 1 is Sunday, the start of Minitab's default week.
            let origin = unit == .week ? perDay : 0
            let remainder = ((ticks - origin) % step + step) % step
            lower = ticks - remainder
            upper = lower + step
            midpoint = lower + (step + 1) / 2
        }
        let goesUp = ticks != lower && (method == .up || (method == .nearest && ticks >= midpoint))
        let result = Double(goesUp ? upper : lower) / Double(perDay)
        guard WorksheetDates.contains(result) else { throw outside }
        return result
    }
}
