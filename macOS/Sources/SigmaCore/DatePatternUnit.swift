import Foundation

public enum DatePatternUnit: String, CaseIterable, Sendable {
    case day = "DAY", workday = "WDAY", week = "WEEK", month = "MONTH", quarter = "QUARTER", year = "YEAR"
    case hour = "HOUR", minute = "MINUTE", second = "SECOND", hundredth = "HUNDREDTH", millisecond = "THOUSANDTHS"

    public var title: String {
        switch self {
        case .day: "День"
        case .workday: "Рабочий день"
        case .week: "Неделя"
        case .month: "Месяц"
        case .quarter: "Квартал"
        case .year: "Год"
        case .hour: "Час"
        case .minute: "Минута"
        case .second: "Секунда"
        case .hundredth: "Сотая секунды"
        case .millisecond: "Миллисекунда"
        }
    }

    func series(from start: Double, through end: Double, step: Int, limit: Int, cancellation: () throws -> Void) throws -> [Cell] {
        guard start <= end else { throw SigmaError.invalid("Конец ряда должен быть не раньше начала.") }
        let scale = WorksheetDates.dayMilliseconds
        let firstDay = Int(floor(start))
        let fraction = WorksheetDates.timePart(start)
        let calendar = SessionDateFunctions.WorkCalendar(holidays: [])
        var current = start
        if self == .workday, calendar.count(from: firstDay, through: firstDay) == 0 {
            guard let day = calendar.offset(firstDay, by: 1) else { return [] }
            current = Double(day) + fraction
        }
        let original = WorksheetDates.dateParts(firstDay)
        let endpoint = Int((end * Double(scale)).rounded())
        var ticks = Int((current * Double(scale)).rounded())
        var values: [Cell] = []
        while ticks <= endpoint {
            try cancellation()
            guard values.count < limit else { throw SigmaError.invalid("Превышен допустимый размер ряда DSET.") }
            values.append(.number(Double(ticks) / Double(scale)))
            if ticks == endpoint { break }
            switch self {
            case .month, .quarter, .year:
                let months = self == .month ? 1 : (self == .year ? 12 : 3)
                let available = (4000 - original.year) * 12 + 12 - original.month
                guard step <= available / months / values.count else { return values }
                let offset = original.month - 1 + values.count * months * step
                let year = original.year + offset / 12, month = offset % 12 + 1
                guard let target = (1...original.day).reversed().lazy.compactMap({
                    WorksheetDates.dayIndex(year: year, month: month, day: $0)
                }).first else { return values }
                ticks = target * scale + Int((fraction * Double(scale)).rounded())
            case .workday:
                guard let next = calendar.offset(Int(floor(current)), by: step) else { return values }
                current = Double(next) + fraction
                ticks = Int((current * Double(scale)).rounded())
            default:
                let duration: Int
                switch self {
                case .day: duration = scale
                case .week: duration = 7 * scale
                case .hour: duration = 3_600_000
                case .minute: duration = 60_000
                case .second: duration = 1000
                case .hundredth: duration = 10
                default: duration = 1
                }
                guard step <= (endpoint - ticks) / duration else { return values }
                ticks += duration * step
            }
        }
        return values
    }
}
