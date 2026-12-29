import Foundation

public enum DelimitedWorkbook {
    public struct Options: Codable, Equatable, Sendable {
        public enum Qualifier: String, CaseIterable, Codable, Sendable {
            case double, single, none
            var character: Character? {
                switch self {
                case .double: "\""
                case .single: "'"
                case .none: nil
                }
            }
        }

        public enum Decimal: String, CaseIterable, Codable, Sendable {
            case automatic, regional, dot, comma
            var separator: String? {
                switch self {
                case .automatic: nil
                case .regional: Locale.current.decimalSeparator ?? "."
                case .dot: "."
                case .comma: ","
                }
            }
        }

        public var windows1251WithoutBOM: Bool?
        public var minitabText: Bool?
        public var hasHeaders: Bool?
        public var field: String?
        public var qualifier: Qualifier?
        public var decimal: Decimal?
        public var numericMissing: String?
        public var textMissing: String?
        public var skipBlankRows: Bool?
        public var padShortRows: Bool?
        public var cleanText: Bool?
        public var normalizeTextCase: Bool?

        public init() {}

        mutating func apply(_ options: Self) {
            windows1251WithoutBOM = options.windows1251WithoutBOM ?? windows1251WithoutBOM
            minitabText = options.minitabText ?? minitabText
            hasHeaders = options.hasHeaders ?? hasHeaders
            field = options.field ?? field
            qualifier = options.qualifier ?? qualifier
            decimal = options.decimal ?? decimal
            numericMissing = options.numericMissing ?? numericMissing
            textMissing = options.textMissing ?? textMissing
            skipBlankRows = options.skipBlankRows ?? skipBlankRows
            padShortRows = options.padShortRows ?? padShortRows
            cleanText = options.cleanText ?? cleanText
            normalizeTextCase = options.normalizeTextCase ?? normalizeTextCase
        }

        func validate() throws {
            if let field, !field.isEmpty {
                guard field.count == 1, !field.contains(where: \.isNewline), !field.utf8.contains(0),
                      field.first != (qualifier ?? .double).character else {
                    throw SigmaError.invalid("Укажите один разделитель полей, отличный от кавычек и перевода строки.")
                }
            }
        }
    }

    public static func read(_ data: Data, name: String, tabSeparated: Bool = false,
                            options: Options = .init()) throws -> Workbook {
        guard data.count <= WorkbookReading.maxFile else { throw SigmaError.invalid("Файл превышает 32 МиБ.") }
        let hasUTF16BOM = data.starts(with: [0xFF, 0xFE]) || data.starts(with: [0xFE, 0xFF])
        let hasUTF8BOM = data.starts(with: [0xEF, 0xBB, 0xBF])
        let legacy = options.windows1251WithoutBOM == true && !hasUTF8BOM && !hasUTF16BOM
        let encoding: String.Encoding = hasUTF16BOM ? .utf16 : (legacy ? .windowsCP1251 : .utf8)
        guard var text = String(data: data, encoding: encoding), !text.isEmpty else {
            throw SigmaError.invalid("Не удалось прочитать текст. Проверьте, что файл не пуст. Кодировку файлов без метки можно выбрать в разделе «Параметры → Импорт текста».")
        }
        if hasUTF8BOM, text.first == "\u{FEFF}" { text.removeFirst() }
        try options.validate()
        let qualifier = (options.qualifier ?? .double).character
        let separator = options.field?.first ?? (tabSeparated ? "\t" : detectDelimiter(
            text, qualifier: qualifier, skipBlankRows: options.skipBlankRows == true,
            decimalComma: options.hasHeaders == false && options.decimal?.separator == ","))
        guard separator != qualifier else { throw SigmaError.invalid("Разделитель полей совпадает с кавычками.") }
        let minitab = options.minitabText == true
        let firstDataRow = options.hasHeaders == false ? 0 : 1
        var (records, textColumns) = try parse(text, delimiter: separator, qualifier: qualifier,
            skipBlankRows: options.skipBlankRows ?? false, padShortRows: options.padShortRows == true,
            legacy: legacy || minitab, wsaveDataStart: minitab ? firstDataRow : nil)
        guard let first = records.first else { throw SigmaError.invalid("В файле нет записей.") }
        let header = options.hasHeaders == false ? Array(repeating: "", count: first.count) : records.removeFirst()
        let decimal = options.decimal?.separator
        func missingNumber(_ value: String) -> Bool {
            isMissingNumber(value) || value.trimmingCharacters(in: .whitespacesAndNewlines) == options.numericMissing
        }
        func clean(_ value: String) -> String {
            guard options.cleanText == true else { return value }
            let visible = value.unicodeScalars.filter {
                !CharacterSet.controlCharacters.contains($0) || CharacterSet.whitespacesAndNewlines.contains($0)
            }
            let text = String(String.UnicodeScalarView(visible))
            return text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        }
        let columns = header.enumerated().map { index, title -> Column in
            let id = "C\(index + 1)"
            let fields = records.map { clean($0[index]) }
            let numeric = fields.map { token in
                missingNumber(token) ? nil : inferredNumber(token, decimal: decimal)
            }
            let forcedText = textColumns.contains(index)
            let isNumeric = !forcedText && zip(fields, numeric).allSatisfy { field, value in missingNumber(field) || value != nil }
            let explicitEnd = fields.lastIndex { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            let storedRows = options.padShortRows == true ? fields.count : explicitEnd.map { $0 + 1 }
            if !isNumeric, !forcedText, minitab {
                // WSAVE uses ISO dates for date-only columns without an imported display mask.
                let iso = fields.first { !missingNumber($0) }?.contains("-") == true
                let pattern = iso ? #/[0-9]{4}-[0-9]{2}-[0-9]{2}/# : #/[0-9]{2}\.[0-9]{2}\.[0-9]{4}/#
                var dates: [Cell] = []
                for field in fields {
                    if missingNumber(field) { dates.append(.missing); continue }
                    guard field.wholeMatch(of: pattern) != nil,
                          let serial = WorksheetDates.parse(field) else { break }
                    dates.append(.number(serial))
                }
                if dates.count == fields.count {
                    var column = Column(id: id, name: title.isEmpty ? id : title, kind: .dateSerial,
                                        values: dates, storedRowCount: storedRows, dateDisplay: .date)
                    if !iso {
                        column.importedDateFormat = .init(modern: [0x02042093, 0x401, 0, 0, 0x2e], legacy14: nil, legacy17: nil)
                    }
                    return column
                }
            }
            var spelling: [String: String] = [:]
            let values = isNumeric ? numeric.map { $0.map(Cell.number) ?? .missing } : fields.map { value -> Cell in
                guard !value.isEmpty, value != options.textMissing else { return .missing }
                if options.normalizeTextCase == true {
                    let key = value.lowercased()
                    if let first = spelling[key] { return .text(first) }
                    spelling[key] = value
                }
                return .text(value)
            }
            var column = Column(id: id, name: title.isEmpty ? id : title, kind: isNumeric ? .numeric : .text,
                                values: values, storedRowCount: storedRows)
            if isNumeric, let first = fields.first(where: { !missingNumber($0) }),
               first.trimmingCharacters(in: .whitespacesAndNewlines).last == "%" {
                column.numericNotation = .percentage
                column.fixedDecimalPlaces = 2
            }
            return column
        }
        return Workbook(name: name, sheets: [Worksheet(id: 0, name: name, rowCount: records.count, columns: columns)])
    }

    public static func encode(_ sheet: Worksheet, tabSeparated: Bool = false) throws -> Data {
        try encode(sheet, options: WriteOptions(separator: tabSeparated ? "\t" : ","))
    }

    struct WriteOptions {
        var separator: Character
        var qualifier: Character? = "\""
        var includesHeaders = true
        var decimalComma = false
        var encoding: String.Encoding = .utf8
        var minitabWorksheet = false
        var missingNumeric: String? = nil
        var missingText: String? = nil
    }

    static func encode(_ sheet: Worksheet, options: WriteOptions, cancellation: () throws -> Void = {}) throws -> Data {
        guard !sheet.columns.isEmpty else { throw SigmaError.invalid("В листе нет столбцов для экспорта.") }
        try Workbook.checkDimensions([sheet])
        let separator = options.separator
        let separatorText = String(separator)
        let qualifier = options.qualifier
        guard !separator.isNewline, !separatorText.utf8.contains(0), separator != qualifier, separator != "\u{FEFF}" else {
            throw SigmaError.invalid("Выберите разделитель полей, отличный от кавычек, перевода строки и метки кодировки.")
        }
        if let qualifier, qualifier.isNewline || String(qualifier).utf8.contains(0) || qualifier == "\u{FEFF}" {
            throw SigmaError.invalid("Недопустимый символ кавычек.")
        }
        let legacy = options.encoding == .windowsCP1251
        if legacy {
            guard separatorText.canBeConverted(to: .windowsCP1251),
                  qualifier.map({ String($0).canBeConverted(to: .windowsCP1251) }) ?? true else {
                throw SigmaError.invalid("Разделитель и кавычки должны быть доступны в Windows-1251.")
            }
        }
        let utf16 = options.encoding == .utf16LittleEndian
        var output = utf16 ? Data([0xFF, 0xFE]) : (options.minitabWorksheet && !legacy ? Data([0xEF, 0xBB, 0xBF]) : Data())
        func append(_ field: String) throws {
            if legacy {
                guard let bytes = field.data(using: .windowsCP1251, allowLossyConversion: true) else {
                    throw SigmaError.invalid("Не удалось закодировать поле WSAVE.")
                }
                guard bytes.count <= WorkbookReading.maxFile - output.count else {
                    throw SigmaError.invalid("Файл превышает 32 МиБ.")
                }
                output.append(bytes)
                return
            }
            let size = utf16 ? field.utf16.count * 2 : field.utf8.count
            guard size <= WorkbookReading.maxFile - output.count else {
                throw SigmaError.invalid("Файл превышает 32 МиБ.")
            }
            if utf16 {
                for unit in field.utf16 {
                    output.append(UInt8(truncatingIfNeeded: unit))
                    output.append(UInt8(unit >> 8))
                }
            } else {
                output.append(contentsOf: field.utf8)
            }
        }
        func field(_ value: String, quoteOtherDelimiters: Bool = true, forceQuotes: Bool = false) throws {
            if legacy && (separator == "?" || qualifier == "?") && !value.canBeConverted(to: .windowsCP1251) {
                throw SigmaError.invalid("Знак вопроса совпадает с заменой неподдерживаемых символов. Выберите другой разделитель или кавычки.")
            }
            let leadingMark = output.isEmpty && !legacy && value.unicodeScalars.first == "\u{FEFF}"
            let requiresQuotes = leadingMark || value.range(of: separatorText, options: .literal) != nil ||
                value.unicodeScalars.contains { $0 == "\n" || $0 == "\r" }
            guard let qualifier else {
                guard !requiresQuotes else {
                    throw SigmaError.invalid("Поле содержит разделитель, перевод строки или начальную метку кодировки. Укажите кавычки через TDELIMITER.")
                }
                return try append(value)
            }
            // Quoting other separators in headers and text preserves delimiter detection on import.
            let hasOtherDelimiter = quoteOtherDelimiters && value.unicodeScalars.contains { $0 == "," || $0 == ";" || $0 == "\t" }
            let quote = String(qualifier)
            guard forceQuotes || requiresQuotes || hasOtherDelimiter || value.range(of: quote, options: .literal) != nil else {
                return try append(value)
            }
            try append(quote)
            try append(value.replacingOccurrences(of: quote, with: quote + quote, options: .literal))
            try append(quote)
        }
        for row in (options.includesHeaders ? -1 : 0)..<sheet.rowCount {
            try cancellation()
            for (index, column) in sheet.columns.enumerated() {
                if index > 0 { try append(separatorText) }
                if row < 0 {
                    try field(column.name, forceQuotes: options.minitabWorksheet)
                    continue
                }
                let cell = column.values[row]
                switch cell {
                case .missing where column.kind == .text:
                    break
                case .missing:
                    let replacement = options.missingNumeric ?? (options.minitabWorksheet ? "*" : "")
                    try field(options.decimalComma ? replacement.replacingOccurrences(of: ".", with: ",") : replacement,
                              quoteOtherDelimiters: false)
                case .text(let value):
                    let rendered = value == " " ? (options.missingText ?? value) : value
                    try field(rendered, forceQuotes: options.minitabWorksheet && !rendered.isEmpty)
                case .number where column.kind == .dateSerial && options.minitabWorksheet:
                    try field(column.displayText(for: cell))
                case .number(let number):
                    if options.minitabWorksheet || options.decimalComma {
                        var value = String(number)
                        if options.minitabWorksheet, value.hasSuffix(".0") { value.removeLast(2) }
                        try field(options.decimalComma ? value.replacingOccurrences(of: ".", with: ",") : value,
                                  quoteOtherDelimiters: false)
                    } else {
                        try field(cell.editingText)
                    }
                }
            }
            try append("\r\n")
        }
        return output
    }

    static func number(_ text: String) -> Double? {
        let token = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !token.contains("x"), !token.contains("X"),
              let value = Double(token.replacingOccurrences(of: ",", with: ".")), value.isFinite else { return nil }
        return value
    }

    static func percentage(_ text: String) -> Double? {
        let token = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard token.last == "%" else { return nil }
        var amount = token.dropLast().trimmingCharacters(in: .whitespaces)
            .replacingOccurrences(of: "−", with: "-")
        // Percentage labels in French and Russian use spaces between groups of three digits.
        if amount.wholeMatch(of: #/[+-]?[0-9]{1,3}(?:[ \u{00A0}\u{202F}][0-9]{3})+(?:[.,][0-9]+)?/#) != nil {
            amount.removeAll(where: \.isWhitespace)
        }
        return number(amount).map { $0 / 100 }
    }

    static func isMissingNumber(_ text: String) -> Bool {
        let token = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return token.isEmpty || token == "*"
    }

    static func clipboardRows(_ text: String) throws -> [[String]] {
        guard text.utf8.count <= WorkbookReading.maxFile else { throw SigmaError.invalid("Буфер обмена превышает 32 МиБ.") }
        return try parse(text, delimiter: "\t").records
    }

    static func clipboardKind(_ fields: [String]) -> Column.Kind {
        fields.allSatisfy { isMissingNumber($0) || inferredNumber($0) != nil } ? .numeric : .text
    }

    private static func inferredNumber(_ text: String, decimal: String? = nil) -> Double? {
        let token = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if let decimal, token.contains(decimal == "." ? "," : ".") { return nil }
        let unsigned = token.drop(while: { $0 == "-" || $0 == "+" })
        // Keep zero-padded identifiers as text when importing.
        if unsigned.first == "0", unsigned.dropFirst().first?.isASCII == true,
           unsigned.dropFirst().first?.isNumber == true, unsigned.allSatisfy(\.isNumber) { return nil }
        return token.last == "%" ? percentage(token) : number(token)
    }

    // A combining mark belongs to the field even when Swift groups it with the preceding separator.
    private static func nextToken(_ text: String, at index: inout String.Index, composite: Character? = nil) -> Character {
        let scalars = text.unicodeScalars
        let first = scalars[index]
        if let composite, scalars[index...].starts(with: composite.unicodeScalars) {
            scalars.formIndex(&index, offsetBy: composite.unicodeScalars.count)
            return composite
        }
        if first == "\r" {
            let token = text[index]
            index = text.index(after: index)
            return token
        }
        index = scalars.index(after: index)
        return Character(first)
    }

    private static func detectDelimiter(_ text: String, qualifier: Character?, skipBlankRows: Bool,
                                        decimalComma: Bool) -> Character {
        let candidates: [Character] = [",", ";", "\t"]
        var counts: [Character: Int] = [:]
        var quoted = false
        var hasContent = false
        var quoteCount = 0
        var fieldStart = text.startIndex
        var fieldEnd = text.endIndex
        // A decimal comma competes with separators only when another delimiter is present.
        func discountDecimal(in field: Substring) {
            if field.contains(","), inferredNumber(String(field), decimal: ",") != nil {
                counts[",", default: 0] -= 1
            }
        }
        var cursor = text.startIndex
        while cursor < text.endIndex {
            let index = cursor
            let character = nextToken(text, at: &cursor)
            if !quoted && isRecordBreak(character) {
                // A single quoted whitespace field is blank. Escaped quotes carry text.
                if !skipBlankRows || hasContent || quoteCount > 2 {
                    fieldEnd = index
                    break
                }
                fieldStart = cursor
                quoteCount = 0
                counts.removeAll(keepingCapacity: true)
                continue
            }
            if character == qualifier {
                quoteCount += 1
                quoted.toggle()
                continue
            }
            if !character.isWhitespace { hasContent = true }
            if !quoted && candidates.contains(character) {
                counts[character, default: 0] += 1
                if decimalComma, character != "," {
                    discountDecimal(in: text[fieldStart..<index])
                    fieldStart = cursor
                }
            }
        }
        if decimalComma, counts[";"] != nil || counts["\t"] != nil {
            discountDecimal(in: text[fieldStart..<fieldEnd])
        }
        return candidates.max(by: { counts[$0, default: 0] < counts[$1, default: 0] }) ?? ","
    }

    private enum FieldState { case start, plain, quoted, afterQuote, legacyQuote, legacyEnd }

    private static func parse(_ text: String, delimiter: Character, qualifier: Character? = "\"",
                              skipBlankRows: Bool? = nil, padShortRows: Bool = false, legacy: Bool = false,
                              wsaveDataStart: Int? = nil) throws -> (records: [[String]], textColumns: Set<Int>) {
        var records: [[String]] = []
        var textColumns = Set<Int>(), quotedFields = [Int]()
        var row: [String] = []
        var field = ""
        var state = FieldState.start

        func endField() throws {
            guard row.count < (records.first?.count ?? 2_048) else {
                throw SigmaError.invalid("В записи \(records.count + 1) слишком много столбцов.")
            }
            // WSAVE quotes text, but also numbers containing the field separator (e.g. "1,5").
            if let wsaveDataStart, records.count >= wsaveDataStart, state == .afterQuote,
               !field.isEmpty, !textColumns.contains(row.count), !field.contains(delimiter) {
                quotedFields.append(row.count)
            }
            row.append(field)
            field = ""
            state = .start
        }

        func endRecord() throws {
            try endField()
            func isBlank() -> Bool { row.allSatisfy { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty } }
            defer { quotedFields.removeAll(keepingCapacity: true) }
            if skipBlankRows == true && isBlank() { row = []; return }
            textColumns.formUnion(quotedFields)
            if let width = records.first?.count, row.count < width, padShortRows || (skipBlankRows == false && isBlank()) {
                row.append(contentsOf: repeatElement("", count: width - row.count))
            }
            guard row.count == (records.first?.count ?? row.count) else {
                throw SigmaError.invalid("Число столбцов в записи \(records.count + 1) отличается от заголовка.")
            }
            guard records.count <= WorkbookReading.maxCells / row.count else {
                throw SigmaError.invalid("Число ячеек превышает лимит импорта.")
            }
            records.append(row)
            row = []
        }

        let composite = delimiter.unicodeScalars.count > 1 ? delimiter : nil
        var cursor = text.startIndex
        while cursor < text.endIndex {
            let character = nextToken(text, at: &cursor, composite: composite)
            if state == .quoted {
                if character == qualifier { state = .afterQuote }
                else { field.append(character) }
            } else if state == .legacyQuote || state == .legacyEnd {
                // Russian Minitab WSAVE can end a quoted field with an unescaped quoted word.
                guard character != delimiter, !isRecordBreak(character),
                      state != .legacyEnd || character == qualifier else {
                    throw SigmaError.invalid("Некорректные кавычки в записи \(records.count + 1).")
                }
                if state == .legacyEnd { state = .afterQuote }
                else {
                    field.append(character)
                    if character == qualifier { state = .legacyEnd }
                }
            } else if character == delimiter {
                try endField()
            } else if isRecordBreak(character) {
                try endRecord()
            } else if character == qualifier {
                switch state {
                case .start: state = .quoted
                case .afterQuote:
                    field.append(character)
                    state = .quoted
                default:
                    throw SigmaError.invalid("Кавычка внутри поля без кавычек в записи \(records.count + 1).")
                }
            } else {
                if legacy, state == .afterQuote, qualifier == "\"", field.last?.isWhitespace == true {
                    field.append("\"")
                    field.append(character)
                    state = .legacyQuote
                    continue
                }
                guard state != .afterQuote else {
                    throw SigmaError.invalid("Лишний символ после закрывающей кавычки в записи \(records.count + 1).")
                }
                field.append(character)
                state = .plain
            }
        }
        guard state != .quoted, state != .legacyQuote, state != .legacyEnd else { throw SigmaError.invalid("В текстовом файле не закрыта кавычка.") }
        if !row.isEmpty || !field.isEmpty || state != .start { try endRecord() }
        return (records, textColumns)
    }

    private static func isRecordBreak(_ character: Character) -> Bool {
        character == "\n" || character == "\r" || character == "\r\n"
    }
}
