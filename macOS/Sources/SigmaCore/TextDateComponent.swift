import Foundation

public enum TextDateComponent: String, CaseIterable, Sendable {
    case weekday = "WKDAY", day = "DAY", week = "WEEK", month = "MONTH", quarter = "QUARTER", year = "YEAR"
    case hour = "HOUR", minute = "MINUTE", second = "SECOND", tenths = "TENTHS", hundredths = "HUNDREDTHS", thousandths = "THOUSANDTHS"

    static func extract(_ components: [Self], serial: Double, shortYear: Bool, numeric: Bool = false) throws -> String {
        guard WorksheetDates.contains(serial) else { throw SigmaError.invalid("Дата выходит за диапазон дат.") }
        let ticks = Int((WorksheetDates.timePart(serial) * Double(WorksheetDates.dayMilliseconds)).rounded())
        let day = Int(floor(serial)) + ticks / WorksheetDates.dayMilliseconds
        guard day <= WorksheetDates.maximumDay else { throw SigmaError.invalid("Дата выходит за диапазон дат.") }
        let date = WorksheetDates.dateParts(day)
        let clock = ticks % WorksheetDates.dayMilliseconds
        // Serial zero is Saturday, 30 December 1899. Sunday has index zero.
        func weekday(_ day: Int) -> Int { ((day + 6) % 7 + 7) % 7 }
        func padded(_ value: Int, _ length: Int = 2) -> String { String(format: "%0*d", length, value) }
        return components.map { component in
            switch component {
            case .weekday: return numeric ? String(weekday(day) + 1) : ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"][weekday(day)]
            case .day: return padded(date.day)
            case .week:
                guard let jan = WorksheetDates.dayIndex(year: date.year, month: 1, day: 1) else { return "" }
                return (numeric ? "" : "Wk") + padded(1 + (day - jan + weekday(jan)) / 7)
            case .month: return numeric ? padded(date.month) : ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"][date.month - 1]
            case .quarter: return (numeric ? "" : "Q") + String((date.month + 2) / 3)
            case .year: return shortYear ? padded(date.year % 100) : String(date.year)
            case .hour: return padded(clock / 3_600_000)
            case .minute: return padded(clock / 60_000 % 60)
            case .second: return padded(clock / 1000 % 60)
            case .tenths: return String(clock % 1000 / 100)
            case .hundredths: return padded(clock % 1000 / 10)
            case .thousandths: return padded(clock % 1000, 3)
            }
        }.joined()
    }
}
