import Foundation

extension Column {
    public func displayText(for cell: Cell) -> String {
        if kind == .numeric, let currencyFormat, let value = cell.number {
            return currencyFormat.display(value) ?? cell.text
        }
        if kind == .numeric, let places = fixedDecimalPlaces, (0...16).contains(places), let number = cell.number {
            if numericNotation == .percentage {
                return number.formatted(.percent.precision(.fractionLength(places)))
            }
            if numericNotation == .exponential {
                let value = String(format: "%.*E", places, number)
                return value.replacingOccurrences(of: ".", with: Locale.current.decimalSeparator ?? ".")
            }
            return number.formatted(.number.grouping(.never).precision(.fractionLength(places)))
        }
        guard kind == .dateSerial, let serial = cell.number else { return cell.text }
        if dateDisplay == .date, let format = importedDateFormat,
           let rendered = WorksheetDates.calendarDate(serial, format: format.modern) {
            return rendered
        }
        if dateDisplay == .dateTime, let format = importedDateFormat,
           let rendered = WorksheetDates.importedDateTime(serial, format: format.modern) {
            return rendered
        }
        if dateDisplay == .time, let format = importedDateFormat,
           let rendered = WorksheetDates.importedClock(serial, format: format.modern) {
            return rendered
        }
        if let display = dateDisplay, let format = importedDateFormat,
           let rendered = WorksheetDates.importedDuration(serial, display: display, format: format.modern) {
            return rendered
        }
        return WorksheetDates.format(serial, as: dateDisplay ?? .dateTime) ?? cell.text
    }

    public func editingText(for cell: Cell) -> String {
        guard kind == .dateSerial, let serial = cell.number else { return cell.editingText }
        let display = dateDisplay ?? .dateTime
        let editable = display == .date && WorksheetDates.timePart(serial) != 0 ? .dateTime : display
        return WorksheetDates.format(serial, as: editable) ?? cell.editingText
    }
}

enum WorksheetDates {
    static let dayMilliseconds = 86_400_000
    static let minimumDay = ordinal(1000, 1, 1) - origin
    static let maximumDay = ordinal(4000, 12, 31) - origin
    static let maximumDuration = Double(maximumDay - minimumDay + 1)
    private static let monthOffsets = [0, 31, 59, 90, 120, 151, 181, 212, 243, 273, 304, 334]
    private static let origin = ordinal(1899, 12, 30)

    static func contains(_ serial: Double) -> Bool {
        serial >= Double(minimumDay) && serial < Double(maximumDay + 1)
    }

    static func timePart(_ serial: Double) -> Double { serial - floor(serial) }

    static func formatUnits(_ packed: [UInt32]?) -> [UInt32]? {
        guard let packed, packed.count >= 5 else { return nil }
        let first = packed[0]
        let count = Int(first & 0xf)
        let parts: [(word: Int, shift: Int)] = [(0, 4), (0, 16), (1, 0), (1, 12), (1, 24), (2, 4), (2, 16)]
        guard (1...parts.count).contains(count) else { return nil }
        // Minitab's UnpackFormat stores a field ID and width for each component.
        let units = parts.prefix(count).map { (packed[$0.word] >> $0.shift) & 0xff }
        guard units.allSatisfy({ $0 <= 17 }) else { return nil }
        return units
    }

    static func importedDisplay(_ packed: [UInt32]?) -> Column.DateDisplay? {
        guard let packed, let units = formatUnits(packed) else { return nil }
        let hasDate = units.contains { $0 < 12 }
        let hasTime = units.contains { $0 >= 12 }
        if packed[2] & (1 << 29) != 0 { return hasDate || units.contains(12) ? .elapsedHours : .elapsedMinutes }
        if !hasDate { return .time }
        return hasTime ? .dateTime : .date
    }

    static func serial(local date: Date) -> Double {
        let fields = Calendar(identifier: .gregorian).dateComponents(in: .current, from: date)
        let day = ordinal(fields.year ?? 1970, fields.month ?? 1, fields.day ?? 1) - origin
        let seconds = (fields.hour ?? 0) * 3_600 + (fields.minute ?? 0) * 60 + (fields.second ?? 0)
        let milliseconds = seconds * 1_000 + (fields.nanosecond ?? 0) / 1_000_000
        return Double(day) + Double(milliseconds) / Double(dayMilliseconds)
    }

    // Minitab packs the first two calendar fields at bit 4 and 16, then continues in the next word.
    static func calendarDate(_ serial: Double, format: [UInt32]) -> String? {
        guard contains(serial), format.count == 5, format[2] & (1 << 29) == 0 else { return nil }
        let count = Int(format[0] & 15)
        guard (1...3).contains(count) else { return nil }
        let fields = [format[0] >> 4, format[0] >> 16, format[1]]
        let date = dateParts(Int(floor(serial)))
        var values: [String] = []
        for field in fields.prefix(count) {
            let unit = field & 255, width = Int((field >> 8) & 15)
            if unit == 6, width == 4 {
                values.append(displayMonths[date.month - 1])
                continue
            }
            let value: Int
            switch (unit, width) {
            case (1, 4): value = date.year
            case (1, 2): value = date.year % 100
            case (4, 1...2): value = date.month
            case (9, 1...2): value = date.day
            default: return nil
            }
            values.append(String(format: "%0*d", width, value))
        }
        guard let separator = UnicodeScalar(format[4] & 0xffff), "/-. ".unicodeScalars.contains(separator) else { return nil }
        return values.joined(separator: String(separator))
    }

    // Minitab's M/d H:mm mask, found in NeedleSticks.MWX and its published example.
    static func importedDateTime(_ serial: Double, format: [UInt32]) -> String? {
        guard contains(serial) else { return nil }
        let fullSeconds: [UInt32] = [0x42044016, 0x0d20c209, 0x20e2, 0, 0x3a002d]
        let fullMilliseconds: [UInt32] = [0x72044017, 0x0d20c209, 0x20f20e2, 0, 0x3a002d]
        let oldMilliseconds: [UInt32] = [0x42044017, 0x0d20c209, 0x31120e2, 0, 0x3a002d]
        if format == fullSeconds || format == fullMilliseconds || format == oldMilliseconds {
            let fractional = format != fullSeconds
            var day = Int(floor(serial))
            let offset = fractional ? 0.0 : 500.0
            var milliseconds = Int((timePart(serial) * Double(dayMilliseconds) + offset).rounded())
            if milliseconds >= dayMilliseconds { day += 1; milliseconds -= dayMilliseconds }
            guard day <= maximumDay else { return nil }
            let seconds = milliseconds / 1_000
            let time = String(format: "%02d:%02d:%02d", seconds / 3_600, seconds / 60 % 60, seconds % 60)
            let fraction = fractional ? (Locale.current.decimalSeparator ?? ".") + String(format: "%03d", milliseconds % 1_000) : ""
            return dateString(day) + " " + time + fraction
        }
        let monthDay12 = format.count == 5 && format[0] == 0x01091044 && format[1] == 0x20d10c
            && format[2] == 0 && format[3] == 0 && format[4] & 0x00ffffff == 0x3a002f && format[4] >> 24 <= 7
        guard format == [1_091_113_028, 2_150_668, 0, 0, 3_801_135] || monthDay12 else { return nil }
        var day = Int(floor(serial))
        var milliseconds = Int((timePart(serial) * Double(dayMilliseconds) + 500).rounded())
        if milliseconds >= dayMilliseconds { day += 1; milliseconds -= dayMilliseconds }
        guard day <= maximumDay else { return nil }
        let date = dateParts(day)
        if monthDay12 {
            let clockFormat: [UInt32] = [0x020d10c2, 0, 0, 0, 0x3a0000 | (format[4] & 0xff000000)]
            guard let clock = importedClock(serial, format: clockFormat) else { return nil }
            return "\(date.month)/\(date.day) " + clock
        }
        let seconds = milliseconds / 1_000
        return "\(date.month)/\(date.day) \(seconds / 3_600):" + String(format: "%02d", seconds / 60 % 60)
    }

    // Absolute h:mm or hh:mm, optionally with seconds and fractional seconds.
    static func importedClock(_ serial: Double, format: [UInt32]) -> String? {
        guard contains(serial), format.count == 5, format[2] == 0, format[3] == 0,
              format[4] & 0x00ffffff == 0x3a0000 else { return nil }
        let is24Hour = format[0] & 0x40000000 != 0
        let ampmStyle = format[4] >> 24
        guard is24Hour || ampmStyle <= 7 else { return nil }
        let count = format[0] & 15
        let hourWidth = (format[0] >> 12) & 15
        let rawWidth = (format[1] >> 20) & 15
        let tag = (format[0] >> 28) & 3
        let legacyFraction = count == 4 && (1...3).contains(rawWidth)
            && format[1] == (0x20e | ((rawWidth << 8 | 0x11) << 12)) && tag == 0
        let fractionWidth: UInt32 = legacyFraction ? rawWidth : (tag == 0 ? 2 : tag)
        guard (2...4).contains(count), (hourWidth == 1 || hourWidth == 2),
              format[0] == ((is24Hour ? 0x40000000 : 0) | (tag << 28) | (0x20d << 16) | ((hourWidth << 8 | 0x0c) << 4) | count) else { return nil }
        if count == 4 {
            guard legacyFraction || ((tag == 0 || tag == 1 || tag == 3) && format[1] == 0x20f20e) else { return nil }
        } else if tag != 0 || format[1] != (count == 3 ? 0x20e : 0) { return nil }
        let offset = count == 4 ? (fractionWidth == 1 ? 50.0 : fractionWidth == 2 ? 5.0 : 0.0) : 500.0
        let milliseconds = Int((timePart(serial) * Double(dayMilliseconds) + offset).rounded()) % dayMilliseconds
        let seconds = milliseconds / 1_000
        let hour24 = seconds / 3_600
        let hourValue = is24Hour ? hour24 : (hour24 + 11) % 12 + 1
        let hour = String(format: "%0*d", Int(hourWidth), hourValue)
        let minute = String(format: ":%02d", seconds / 60 % 60)
        let second = count >= 3 ? String(format: ":%02d", seconds % 60) : ""
        let fraction = count == 4 ? (Locale.current.decimalSeparator ?? ".") + String(String(format: "%03d", milliseconds % 1_000).prefix(Int(fractionWidth))) : ""
        let suffixes = [(" AM", " PM"), (" am", " pm"), ("AM", "PM"), ("am", "pm"),
                        (" A", " P"), (" a", " p"), ("A", "P"), ("a", "p")]
        let suffix = is24Hour ? "" : (hour24 < 12 ? suffixes[Int(ampmStyle)].0 : suffixes[Int(ampmStyle)].1)
        return hour + minute + second + fraction + suffix
    }

    static func importedDuration(_ serial: Double, display: Column.DateDisplay, format: [UInt32]) -> String? {
        guard serial.isFinite, abs(serial) <= maximumDuration,
              display == .elapsedHours || display == .elapsedMinutes,
              format.count == 5, format[2] == 0x20000000, format[3] == 0,
              format[4] & 0x00ffffff == 0x3a0000 else { return nil }
        let hours = display == .elapsedHours
        let count = format[0] & 15
        let width = (format[0] >> 12) & 15
        let tag = (format[0] >> 28) & 3
        let fractional = count == (hours ? 4 : 3)
        let secondsShown = !hours || count >= 3
        guard (hours ? (2...4).contains(count) : (2...3).contains(count)),
              (width == 1 || width == 2), (tag == 0 || (fractional && (tag == 1 || tag == 3))) else { return nil }
        let major: UInt32 = hours ? 0x0c : 0x0d
        let next: UInt32 = hours ? 0x20d : 0x20e
        guard format[0] == (0x40000000 | (tag << 28) | (next << 16) | ((width << 8 | major) << 4) | count) else { return nil }
        let extra: UInt32 = hours ? (fractional ? 0x20f20e : secondsShown ? 0x20e : 0) : (fractional ? 0x20f : 0)
        guard format[1] == extra else { return nil }
        let fractionWidth: UInt32 = tag == 0 ? 2 : tag
        let offset = fractional ? (fractionWidth == 1 ? 50.0 : fractionWidth == 2 ? 5.0 : 0.0) : 500.0
        let milliseconds = Int64((abs(serial) * Double(dayMilliseconds) + offset).rounded())
        let seconds = milliseconds / 1_000
        let leading = hours ? seconds / 3_600 : seconds / 60
        let trailing = hours ? seconds / 60 % 60 : seconds % 60
        let sign = serial < 0 ? "-" : ""
        let first = String(format: "%0*lld:%02lld", Int(width), leading, trailing)
        let second = hours && secondsShown ? String(format: ":%02lld", seconds % 60) : ""
        let fraction = fractional ? (Locale.current.decimalSeparator ?? ".") + String(String(format: "%03lld", milliseconds % 1_000).prefix(Int(fractionWidth))) : ""
        return sign + first + second + fraction
    }

    static func parse(_ text: String) -> Double? {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if let match = value.wholeMatch(of: #/([a-zA-Zа-яА-ЯёЁ]{3,9}) +([0-9]{4})/#), let month = month(named: match.1) {
            return make(year: match.2, month: Substring(String(month)), day: "1", time: nil)
        }
        if let match = value.wholeMatch(of: #/([0-9]{1,2})\/([0-9]{4})/#) {
            return make(year: match.2, month: match.1, day: "1", time: nil)
        }
        if let match = value.wholeMatch(of: #/([0-9]{4})-([0-9]{1,2})-([0-9]{1,2})(?:[ T]+(.+))?/#) {
            return make(year: match.1, month: match.2, day: match.3, time: match.4)
        }
        if let match = value.wholeMatch(of: #/([0-9]{1,2})\/([0-9]{1,2})\/([0-9]{2}|[0-9]{4})(?: +(.+))?/#) {
            return make(year: match.3, month: match.1, day: match.2, time: match.4)
        }
        if let match = value.wholeMatch(of: #/([0-9]{1,2})\.([0-9]{1,2})\.([0-9]{2}|[0-9]{4})(?: +(.+))?/#) {
            return make(year: match.3, month: match.2, day: match.1, time: match.4)
        }
        if let match = value.wholeMatch(of: #/([0-9]{1,2})[- ]([a-zA-Zа-яА-ЯёЁ]{3,9})[- ]([0-9]{2}|[0-9]{4})(?: +(.+))?/#),
           let month = month(named: match.2) {
            return make(year: match.3, month: Substring(String(month)), day: match.1, time: match.4)
        }
        if let match = value.wholeMatch(of: #/([a-zA-Zа-яА-ЯёЁ]{3,9})[- ]([0-9]{1,2})[,]?[- ]+([0-9]{2}|[0-9]{4})(?: +(.+))?/#),
           let month = month(named: match.1) {
            return make(year: match.3, month: Substring(String(month)), day: match.2, time: match.4)
        }
        if let match = value.wholeMatch(of: #/([0-9]{1,2})[- ]([a-zA-Zа-яА-ЯёЁ]{3,9})(?: +([0-9]{1,2}:.+))?/#),
           let month = month(named: match.2) {
            let year = Calendar(identifier: .gregorian).component(.year, from: Date())
            return make(year: Substring(String(year)), month: Substring(String(month)), day: match.1, time: match.3)
        }
        return parseClock(Substring(value))
    }

    static func editedSerial(_ text: String, display: Column.DateDisplay) -> Double? {
        if display == .elapsedMinutes || display == .elapsedHours {
            return (DelimitedWorkbook.number(text) ?? parseDuration(text, minutesOnly: display == .elapsedMinutes))
                .flatMap { normalized($0, as: display) }
        }
        return (DelimitedWorkbook.number(text) ?? parse(text)).flatMap { normalized($0, as: display) }
    }

    static func normalized(_ serial: Double, as display: Column.DateDisplay) -> Double? {
        if display == .elapsedMinutes || display == .elapsedHours { return abs(serial) <= maximumDuration ? serial : nil }
        guard contains(serial) else { return nil }
        return display == .time ? timePart(serial) : serial
    }

    static func format(_ serial: Double, as display: Column.DateDisplay) -> String? {
        if display == .elapsedMinutes || display == .elapsedHours {
            guard serial.isFinite, abs(serial) <= maximumDuration else { return nil }
            let ticks = Int64((serial * Double(dayMilliseconds)).rounded())
            let sign = ticks < 0 ? "-" : ""
            return sign + clock(abs(ticks), minutesOnly: display == .elapsedMinutes,
                                decimal: Locale.current.decimalSeparator ?? ".")
        }
        guard contains(serial) else { return nil }
        var day = Int(floor(serial))
        let ticks = Int64((timePart(serial) * Double(dayMilliseconds)).rounded())
        if display == .time { return clock(ticks % Int64(dayMilliseconds)) }
        if display == .date { return dateString(day) }
        if ticks == dayMilliseconds {
            day += 1
            guard day <= maximumDay else { return nil }
        }
        return dateString(day) + " " + clock(ticks % Int64(dayMilliseconds))
    }

    private static func make(year yearText: Substring, month monthText: Substring, day dayText: Substring,
                             time: Substring?) -> Double? {
        guard var year = Int(yearText), let month = Int(monthText), let day = Int(dayText), (1...12).contains(month) else {
            return nil
        }
        if yearText.count == 2 { year += year <= 29 ? 2000 : 1900 }
        guard let date = dayIndex(year: year, month: month, day: day) else { return nil }
        let fraction: Double
        if let time {
            guard let parsed = parseClock(time) else { return nil }
            fraction = parsed
        } else { fraction = 0 }
        return Double(date) + fraction
    }

    private static func parseClock(_ time: Substring) -> Double? {
        guard let match = time.wholeMatch(of: #/([0-9]{1,2}):([0-9]{2})(?::([0-9]{2})(?:[.,]([0-9]{1,3}))?)?[ ]*((?i:AM|PM))?/#),
              var hours = Int(match.1), let minutes = Int(match.2), minutes < 60 else { return nil }
        let seconds = match.3.flatMap { Int($0) } ?? 0
        guard seconds < 60 else { return nil }
        if let suffix = match.5 {
            guard (1...12).contains(hours) else { return nil }
            hours = hours % 12 + (suffix.uppercased() == "PM" ? 12 : 0)
        }
        guard hours < 24 else { return nil }
        let fraction = match.4.flatMap { Double("0." + $0) } ?? 0
        return (Double(hours * 3_600 + minutes * 60 + seconds) + fraction) / 86_400
    }

    private static func parseDuration(_ input: String, minutesOnly: Bool) -> Double? {
        let value = input.trimmingCharacters(in: .whitespacesAndNewlines)
        let unsigned = value.first == "-" || value.first == "+" ? value.dropFirst() : value[...]
        let fields = unsigned.split(separator: ":", omittingEmptySubsequences: false)
        guard (2...3).contains(fields.count), let high = Int(fields[0]), high >= 0,
              Double(high) <= maximumDuration * 1_440 else { return nil }
        let seconds: Double
        if fields.count == 2 && minutesOnly {
            guard let low = DelimitedWorkbook.number(String(fields[1])), (0..<60).contains(low) else { return nil }
            seconds = Double(high * 60) + low
        } else {
            guard let minutes = Int(fields[1]), (0..<60).contains(minutes) else { return nil }
            let remaining = fields.count == 3 ? DelimitedWorkbook.number(String(fields[2])) : 0
            guard let remaining, (0..<60).contains(remaining) else { return nil }
            seconds = Double(high * 3_600 + minutes * 60) + remaining
        }
        return (value.first == "-" ? -seconds : seconds) / 86_400
    }

    private static let monthNames = ["January", "February", "March", "April", "May", "June",
                                     "July", "August", "September", "October", "November", "December"]

    // Minitab uses standalone month names even between the day and year.
    private static let russianMonths = ["Январь", "Февраль", "Март", "Апрель", "Май", "Июнь",
                                        "Июль", "Август", "Сентябрь", "Октябрь", "Ноябрь", "Декабрь"]
    private static let displayMonths = Locale.current.language.languageCode?.identifier == "ru" ? russianMonths : monthNames

    private static func month(named text: Substring) -> Int? {
        let name = text.lowercased()
        if let index = russianMonths.firstIndex(where: { $0.lowercased() == name }) { return index + 1 }
        return monthNames.firstIndex {
            let full = $0.lowercased()
            return full == name || full.prefix(3) == name
        }.map { $0 + 1 }
    }

    private static func ordinal(_ year: Int, _ month: Int, _ day: Int) -> Int {
        let years = year - 1
        return years * 365 + years / 4 - years / 100 + years / 400 + offset(year, month) + day - 1
    }

    private static func offset(_ year: Int, _ month: Int) -> Int {
        monthOffsets[month - 1] + (month > 2 && daysInYear(year) == 366 ? 1 : 0)
    }

    private static func daysInYear(_ year: Int) -> Int {
        year.isMultiple(of: 4) && (!year.isMultiple(of: 100) || year.isMultiple(of: 400)) ? 366 : 365
    }

    static func firstDay(ofMonthIndex index: Int) -> Int {
        ordinal(index / 12, index % 12 + 1, 1) - origin
    }

    static func dayIndex(year: Int, month: Int, day: Int) -> Int? {
        guard (1000...4000).contains(year), (1...12).contains(month), (1...31).contains(day) else { return nil }
        let date = ordinal(year, month, day)
        let nextMonth = month < 12 ? ordinal(year, month + 1, 1) : ordinal(year + 1, 1, 1)
        return date < nextMonth ? date - origin : nil
    }

    static func dateParts(_ day: Int) -> (year: Int, month: Int, day: Int) {
        let ordinalDay = origin + day
        var lo = 1000
        var hi = 4001
        while lo + 1 < hi {
            let mid = (lo + hi) / 2
            if ordinal(mid, 1, 1) <= ordinalDay { lo = mid } else { hi = mid }
        }
        let dayOfYear = ordinalDay - ordinal(lo, 1, 1)
        var month = 12
        while dayOfYear < offset(lo, month) { month -= 1 }
        return (lo, month, dayOfYear - offset(lo, month) + 1)
    }

    private static func twoDigits(_ value: Int64) -> String {
        value < 10 ? "0" + String(value) : String(value)
    }

    private static func dateString(_ day: Int) -> String {
        let date = dateParts(day)
        return "\(date.year)-\(twoDigits(Int64(date.month)))-\(twoDigits(Int64(date.day)))"
    }

    private static func clock(_ ticks: Int64, minutesOnly: Bool = false, decimal: String = ".") -> String {
        let seconds = ticks / 1_000
        let minutes = seconds / 60
        let prefix = minutesOnly ? twoDigits(minutes) : twoDigits(minutes / 60) + ":" + twoDigits(minutes % 60)
        let time = prefix + ":" + twoDigits(seconds % 60)
        let fraction = ticks % 1_000
        guard fraction != 0 else { return time }
        return time + decimal + (fraction < 100 ? "0" : "") + twoDigits(fraction)
    }
}
