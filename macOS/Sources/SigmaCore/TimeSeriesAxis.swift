import Foundation

public enum TimeSeriesAxis: Codable, Equatable, Sendable {
    case calendar(CalendarScale)
    case stamps([Column])

    public struct Settings: Codable, Equatable, Sendable {
        public var start: Int
        public var increment: Int
        public var scale: TimeSeriesAxis?

        public init(start: Int = 1, increment: Int = 1, scale: TimeSeriesAxis? = nil) {
            self.start = start
            self.increment = increment
            self.scale = scale
        }

        public func index(for period: Int) -> Int { start + (period - 1) * increment }

        func reportColumns(series: String, residuals: [String]) -> [String] {
            let stamps: [String] = if case .stamps(let columns) = scale { columns.map(\.id) } else { [] }
            var seen = Set<String>()
            return ([series] + stamps + residuals).filter { seen.insert($0).inserted }
        }

        func validIndex(through period: Int) -> Bool {
            guard period > 0, increment > 0 else { return false }
            let (delta, overflow) = (period - 1).multipliedReportingOverflow(by: increment)
            return !overflow && !start.addingReportingOverflow(delta).overflow
        }

        func snapshot(observations: Int, through period: Int) throws -> Self {
            guard validIndex(through: period) else { throw SigmaError.invalid("Проверьте индексную шкалу.") }
            return Settings(start: start, increment: increment,
                            scale: try scale?.snapshot(observations: observations, through: period))
        }

        func isValid(observations: Int, through period: Int) -> Bool {
            validIndex(through: period) && (scale?.isValid(observations: observations, through: period) ?? true)
        }
    }

    public enum Unit: String, CaseIterable, Codable, Sendable {
        case day = "DAY", month = "MONTH", quarter = "QUARTER", year = "YEAR"
        case hour = "HOUR", minute = "MINUTE", second = "SECOND"

        public var title: String {
            switch self {
            case .day: "День"
            case .month: "Месяц"
            case .quarter: "Квартал"
            case .year: "Год"
            case .hour: "Час"
            case .minute: "Минута"
            case .second: "Секунда"
            }
        }

        var bounds: ClosedRange<Int> {
            switch self {
            case .day: 1...31
            case .month: 1...12
            case .quarter: 1...4
            case .year: 1000...4000
            case .hour: 0...23
            case .minute, .second: 0...59
            }
        }

        var seconds: Int? {
            switch self {
            case .hour: 3_600
            case .minute: 60
            case .second: 1
            default: nil
            }
        }

        var months: Int? {
            switch self {
            case .month: 1
            case .quarter: 3
            case .year: 12
            default: nil
            }
        }

        public static let calendarCombinations: [[Self]] = [
            [.day], [.month], [.quarter], [.year], [.day, .month], [.day, .month, .year],
            [.month, .quarter], [.month, .year], [.month, .quarter, .year], [.quarter, .year]
        ]

        public static let clockCombinations: [[Self]] = [
            [.hour], [.minute], [.second], [.day, .hour], [.hour, .minute], [.minute, .second],
            [.day, .hour, .minute], [.hour, .minute, .second]
        ]

        static func supports(_ units: [Self]) -> Bool {
            if calendarCombinations.contains(units) || clockCombinations.contains(units) { return true }
            guard units.first == .day, (2...3).contains(units.count) else { return false }
            let clock = [Self.hour, .minute, .second]
            return units.dropFirst().map { $0 } == clock.filter(units.contains)
        }
    }

    public struct CalendarScale: Codable, Equatable, Sendable {
        public let units: [Unit]
        public let increment: Int
        private let day: Int
        private let monthsInYear: [Int]?
        private let second: Int

        public init(units: [Unit], start: [Int]? = nil, increment: Int = 1, today: Date = .now) throws {
            try self.init(units: units, overrides: start.map { $0.map(Optional.some) }, increment: increment, today: today)
        }

        public init(units: [Unit], overrides: [Int?]?, increment: Int, monthsInYear: [Int]? = nil, today: Date = .now) throws {
            guard Unit.supports(units), increment > 0, (overrides?.count ?? units.count) == units.count else {
                throw SigmaError.invalid("Проверьте единицы времени, начальные значения и шаг.")
            }
            if let monthsInYear {
                guard units.first == .month, (1...12).contains(monthsInYear.count),
                      monthsInYear.allSatisfy({ (1...12).contains($0) }),
                      zip(monthsInYear, monthsInYear.dropFirst()).allSatisfy(<) else {
                    throw SigmaError.invalid("Укажите месяцы от 1 до 12 по возрастанию без повторов.")
                }
            }
            let fields = Calendar(identifier: .gregorian).dateComponents(in: .current, from: today)
            let currentMonth = fields.month ?? 1
            let defaults: [Unit: Int] = [.day: fields.day ?? 1, .month: monthsInYear?.first ?? currentMonth,
                                         .quarter: (currentMonth - 1) / 3 + 1, .year: fields.year ?? 2000]
            var values: [Unit: Int] = [:]
            for (offset, unit) in units.enumerated() {
                let defaultValue = unit == .quarter && values[.month] != nil
                    ? values[.month].map { ($0 - 1) / 3 + 1 } : defaults[unit]
                let value = overrides?[offset] ?? defaultValue ?? 0
                guard unit.bounds.contains(value) else {
                    throw SigmaError.invalid("Недопустимое начальное значение для единицы «\(unit.title)».")
                }
                values[unit] = value
            }
            let clock = units.first(where: { $0.seconds != nil }) != nil
            let year = values[.year] ?? (clock && values[.day] == nil ? 2000 : fields.year ?? 2000)
            let quarter = values[.quarter]
            let month = values[.month] ?? quarter.map { ($0 - 1) * 3 + 1 }
                ?? (values[.day] == nil ? 1 : currentMonth)
            guard quarter == nil || quarter == (month - 1) / 3 + 1,
                  let day = WorksheetDates.dayIndex(year: year, month: month, day: values[.day] ?? 1) else {
                throw SigmaError.invalid("Начальные значения задают несогласованную дату.")
            }
            if let monthsInYear, !monthsInYear.contains(month) {
                throw SigmaError.invalid("Начальный месяц должен входить в выбранные месяцы наблюдений.")
            }
            self.monthsInYear = monthsInYear
            self.units = units
            self.increment = increment
            self.day = day
            self.second = (values[.hour] ?? 0) * 3_600 + (values[.minute] ?? 0) * 60 + (values[.second] ?? 0)
        }

        private func coordinate(for period: Int) -> (day: Int, second: Int)? {
            guard period > 0, let unit = units.last(where: { $0.seconds != nil }) ?? units.first else { return nil }
            let (offset, overflow) = (period - 1).multipliedReportingOverflow(by: increment)
            guard !overflow, offset >= 0 else { return nil }
            if let seconds = unit.seconds {
                let span = (WorksheetDates.maximumDay - day + 1) * 86_400 - second - 1
                guard offset <= span / seconds else { return nil }
                let elapsed = second + offset * seconds
                return (day + elapsed / 86_400, elapsed % 86_400)
            }
            if let monthsInYear {
                let date = WorksheetDates.dateParts(day)
                guard unit == .month, (1...12).contains(monthsInYear.count),
                      monthsInYear.allSatisfy({ (1...12).contains($0) }),
                      zip(monthsInYear, monthsInYear.dropFirst()).allSatisfy(<),
                      let start = monthsInYear.firstIndex(of: date.month) else { return nil }
                let (index, overflow) = start.addingReportingOverflow(offset)
                guard !overflow, index / monthsInYear.count <= 4000 - date.year,
                      let result = WorksheetDates.dayIndex(year: date.year + index / monthsInYear.count,
                                                          month: monthsInYear[index % monthsInYear.count], day: 1) else { return nil }
                return (result, 0)
            }
            if let months = unit.months {
                let date = WorksheetDates.dateParts(day)
                let start = date.year * 12 + date.month - 1
                guard offset <= (4000 * 12 + 11 - start) / months else { return nil }
                let finish = start + offset * months
                guard let result = WorksheetDates.dayIndex(year: finish / 12, month: finish % 12 + 1, day: 1) else { return nil }
                return (result, 0)
            }
            guard offset <= WorksheetDates.maximumDay - day else { return nil }
            return (day + offset, 0)
        }

        func isValid(through period: Int) -> Bool {
            Unit.supports(units) && increment > 0 && (0..<86_400).contains(second)
                && (WorksheetDates.minimumDay...WorksheetDates.maximumDay).contains(day) && coordinate(for: period) != nil
        }

        func labels(for period: Int) -> [String?] {
            guard let point = coordinate(for: period) else { return units.map { _ in nil } }
            let date = WorksheetDates.dateParts(point.day)
            return units.map {
                switch $0 {
                case .day: String(date.day)
                case .month: String(date.month)
                case .quarter: String((date.month - 1) / 3 + 1)
                case .year: String(date.year)
                case .hour: String(format: "%02d", point.second / 3_600)
                case .minute: String(format: "%02d", point.second / 60 % 60)
                case .second: String(format: "%02d", point.second % 60)
                }
            }
        }
    }

    public var titles: [String] {
        switch self {
        case .calendar(let scale): scale.units.map(\.title)
        case .stamps(let columns): columns.map(\.name)
        }
    }

    public func labels(for period: Int) -> [String?] {
        switch self {
        case .calendar(let scale): return scale.labels(for: period)
        case .stamps(let columns):
            return columns.map { column in
                guard period > 0, period <= column.values.count, column.values[period - 1] != .missing else { return nil }
                return column.displayText(for: column.values[period - 1])
            }
        }
    }

    func snapshot(observations: Int, through lastPeriod: Int) throws -> Self {
        switch self {
        case .calendar:
            guard isValid(observations: observations, through: lastPeriod) else {
                throw SigmaError.invalid("Шкала времени выходит за границы 1000–4000 годов.")
            }
            return self
        case .stamps(let columns):
            guard (1...3).contains(columns.count), let length = columns.first?.dataRowCount,
                  length >= observations, columns.allSatisfy({ $0.dataRowCount == length }),
                  Set(columns.map(\.id)).count == columns.count else {
                throw SigmaError.invalid("Выберите от одного до трёх разных столбцов меток одинаковой длины, покрывающих весь ряд.")
            }
            let copied = columns.map { source in
                var column = Column(id: source.id, name: source.name, kind: source.kind,
                                    values: Array(source.values.prefix(min(length, lastPeriod))), dateDisplay: source.dateDisplay)
                column.importedDateFormat = source.importedDateFormat
                return column
            }
            let snapshot = Self.stamps(copied)
            guard snapshot.isValid(observations: observations, through: lastPeriod) else {
                throw SigmaError.invalid("Некорректные данные в столбцах меток.")
            }
            return snapshot
        }
    }

    func isValid(observations: Int, through lastPeriod: Int) -> Bool {
        switch self {
        case .calendar(let scale):
            return scale.isValid(through: lastPeriod)
        case .stamps(let columns):
            guard (1...3).contains(columns.count), let length = columns.first?.values.count,
                  (observations...lastPeriod).contains(length), Set(columns.map(\.id)).count == columns.count else { return false }
            return columns.allSatisfy { column in
                column.values.count == length && (column.dateDisplay == nil || column.kind == .dateSerial)
                    && column.values.allSatisfy {
                        switch $0 {
                        case .number(let value): column.kind != .text && value.isFinite
                        case .text: column.kind == .text
                        case .missing: true
                        }
                    }
            }
        }
    }
}
