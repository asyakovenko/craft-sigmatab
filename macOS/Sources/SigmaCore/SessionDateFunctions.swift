import Foundation

enum SessionDateFunctions {
    private typealias Value = SessionCalculator.Value
    private typealias Display = Column.DateDisplay

    static func evaluate(_ name: String, _ inputs: [SessionCalculator.Value], now: Date,
                         cancellation: () throws -> Void) throws -> SessionCalculator.Value? {
        switch name {
        case "NOW", "TODAY", "CTIME":
            try requireCount(0...0, name, inputs)
            let serial = WorksheetDates.serial(local: now)
            let display: Display = name == "NOW" ? .dateTime : (name == "TODAY" ? .date : .time)
            return Value(cells: [.number(component(serial, display))], kind: .dateSerial, isScalar: true, dateDisplay: display)
        case "WHEN", "DATE", "TIME":
            try requireCount(1...1, name, inputs)
            let display: Display = name == "WHEN" ? .dateTime : (name == "DATE" ? .date : .time)
            return try Value.rows(inputs, kind: .dateSerial, dateDisplay: display, cancellation: cancellation) { row in
                Value.number(serial(row[0]).map { component($0, display) })
            }
        case "ELAPSED":
            try requireCount(1...1, name, inputs)
            try Value.requireNumeric(inputs)
            let values = inputs[0].cells.map { cell in
                Value.number(cell.number.flatMap { abs($0) <= WorksheetDates.maximumDuration ? $0 : nil })
            }
            let hasHour = values.contains { $0.number.map { (abs($0) * Double(WorksheetDates.dayMilliseconds)).rounded() >= 3_600_000 } == true }
            return Value(cells: values, kind: .dateSerial, isScalar: inputs[0].isScalar,
                         dateDisplay: hasHour ? .elapsedHours : .elapsedMinutes)
        case "NETWORKDAYS", "WDAYS", "WDAY", "WORKDAYS":
            try requireCount(2...3, name, inputs)
            let days = Array(inputs.prefix(2))
            let holidays = WorkCalendar(holidays: inputs.count == 3 ? inputs[2].cells : [])
            if name == "NETWORKDAYS" {
                return try Value.rows(days, kind: .numeric, cancellation: cancellation) { row in
                    guard let start = serial(row[0]), let end = serial(row[1]) else { return .missing }
                    let count = holidays.count(from: Int(min(start, end)), through: Int(max(start, end)))
                    return .number(Double(start <= end ? count : -count))
                }
            }
            try Value.require([inputs[1]])
            return try Value.rows(days, kind: .dateSerial, dateDisplay: .date, cancellation: cancellation) { row in
                guard let start = day(row[0]), let offset = row[1].number,
                      let amount = Int(exactly: offset.rounded(.awayFromZero)),
                      let result = holidays.offset(start, by: amount) else { return .missing }
                return .number(Double(result))
            }
        default:
            return nil
        }
    }

    private static func serial(_ cell: Cell) -> Double? {
        let value: Double?
        switch cell {
        case .number(let number): value = number
        case .text(let text): value = WorksheetDates.parse(text)
        case .missing: value = nil
        }
        return value.flatMap { WorksheetDates.contains($0) ? $0 : nil }
    }

    private static func day(_ cell: Cell) -> Int? { serial(cell).map { Int(floor($0)) } }

    private static func component(_ serial: Double, _ display: Display) -> Double {
        switch display {
        case .date: floor(serial)
        case .time: WorksheetDates.timePart(serial)
        default: serial
        }
    }

    private static func requireCount(_ accepted: ClosedRange<Int>, _ name: String, _ inputs: [Value]) throws {
        guard accepted.contains(inputs.count) else {
            throw SigmaError.invalid("Проверьте количество аргументов функции \(name).")
        }
    }

    private struct WorkCalendar {
        let holidays: [Int]

        init(holidays: [Cell]) {
            self.holidays = Set(holidays.compactMap(SessionDateFunctions.day).filter(Self.workday)).sorted()
        }

        func count(from lower: Int, through upper: Int) -> Int {
            guard lower <= upper else { return 0 }
            let days = upper - lower + 1
            let weeks = days / 7
            let extra = (0..<(days % 7)).filter { Self.workday(lower + weeks * 7 + $0) }.count
            return weeks * 5 + extra - (insertionPoint(upper + 1) - insertionPoint(lower))
        }

        func offset(_ start: Int, by amount: Int) -> Int? {
            if amount == 0 { return start }
            let limit = amount > 0 ? WorksheetDates.maximumDay - start : start - WorksheetDates.minimumDay
            guard (-limit...limit).contains(amount) else { return nil }
            let target = abs(amount)
            func workdays(_ distance: Int) -> Int {
                amount > 0 ? count(from: start + 1, through: start + distance)
                           : count(from: start - distance, through: start - 1)
            }
            guard workdays(limit) >= target else { return nil }
            var low = 1
            var high = limit
            while low < high {
                let mid = (low + high) / 2
                if workdays(mid) < target { low = mid + 1 } else { high = mid }
            }
            return amount > 0 ? start + low : start - low
        }

        private static func workday(_ day: Int) -> Bool {
            // Serial day zero was a Saturday.
            ((day + 5) % 7 + 7) % 7 < 5
        }

        private func insertionPoint(_ day: Int) -> Int {
            var low = 0
            var high = holidays.count
            while low < high {
                let mid = (low + high) / 2
                if holidays[mid] < day { low = mid + 1 } else { high = mid }
            }
            return low
        }
    }
}
