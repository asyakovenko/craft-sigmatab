import Foundation

public enum DelimitedWorkbook {
    public static func read(_ data: Data, name: String, tabSeparated: Bool = false) throws -> Workbook {
        guard data.count <= WorkbookReading.maxFile else { throw SigmaError.invalid("Файл превышает 32 МиБ.") }
        guard var text = String(data: data, encoding: .utf8), !text.isEmpty else {
            throw SigmaError.invalid("Ожидается непустой текстовый файл UTF-8.")
        }
        if text.first == "\u{FEFF}" { text.removeFirst() }
        let separator = tabSeparated ? "\t" : detectDelimiter(text)
        var records = try parse(text, delimiter: separator)
        guard !records.isEmpty else { throw SigmaError.invalid("В файле нет строки заголовков.") }
        let header = records.removeFirst()
        let columns = header.enumerated().map { index, title -> Column in
            let id = "C\(index + 1)"
            let fields = records.map { $0[index] }
            let numeric = fields.map(inferredNumber)
            let isNumeric = zip(fields, numeric).allSatisfy { field, value in isMissingNumber(field) || value != nil }
            let values = isNumeric ? numeric.map { $0.map(Cell.number) ?? .missing }
                : fields.map { $0.isEmpty ? .missing : .text($0) }
            let explicitEnd = fields.lastIndex { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            var column = Column(id: id, name: title.isEmpty ? id : title, kind: isNumeric ? .numeric : .text,
                                values: values, storedRowCount: explicitEnd.map { $0 + 1 })
            if isNumeric, let first = fields.first(where: { !isMissingNumber($0) }),
               first.trimmingCharacters(in: .whitespacesAndNewlines).last == "%" {
                column.numericNotation = .percentage
                column.fixedDecimalPlaces = 2
            }
            return column
        }
        return Workbook(name: name, sheets: [Worksheet(id: 0, name: name, rowCount: records.count, columns: columns)])
    }

    public static func encode(_ sheet: Worksheet, tabSeparated: Bool = false) throws -> Data {
        guard !sheet.columns.isEmpty else { throw SigmaError.invalid("В листе нет столбцов для экспорта.") }
        try Workbook.checkDimensions([sheet])
        let separator = tabSeparated ? "\t" : ","
        var output = Data()
        func append(_ field: String) throws {
            guard field.utf8.count <= WorkbookReading.maxFile - output.count else {
                throw SigmaError.invalid("Файл превышает 32 МиБ.")
            }
            output.append(contentsOf: field.utf8)
        }
        func field(_ value: String) throws {
            if value.contains(where: { $0 == "\"" || $0 == "," || $0 == ";" || $0 == "\t" || isRecordBreak($0) }) {
                try append("\"")
                try append(value.replacingOccurrences(of: "\"", with: "\"\""))
                try append("\"")
            } else {
                try append(value)
            }
        }
        for row in -1..<sheet.rowCount {
            for (index, column) in sheet.columns.enumerated() {
                if index > 0 { try append(separator) }
                try field(row < 0 ? column.name : column.values[row].editingText)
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
        return try parse(text, delimiter: "\t")
    }

    static func clipboardKind(_ fields: [String]) -> Column.Kind {
        fields.allSatisfy { isMissingNumber($0) || inferredNumber($0) != nil } ? .numeric : .text
    }

    private static func inferredNumber(_ text: String) -> Double? {
        let token = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let unsigned = token.drop(while: { $0 == "-" || $0 == "+" })
        // Keep zero-padded identifiers as text when importing.
        if unsigned.first == "0", unsigned.dropFirst().first?.isASCII == true,
           unsigned.dropFirst().first?.isNumber == true, unsigned.allSatisfy(\.isNumber) { return nil }
        return token.last == "%" ? percentage(token) : number(token)
    }

    private static func detectDelimiter(_ text: String) -> Character {
        let candidates: [Character] = [",", ";", "\t"]
        var counts: [Character: Int] = [:]
        var quoted = false
        for character in text {
            if character == "\"" { quoted.toggle() }
            else if !quoted && isRecordBreak(character) { break }
            else if !quoted && candidates.contains(character) { counts[character, default: 0] += 1 }
        }
        return candidates.max(by: { counts[$0, default: 0] < counts[$1, default: 0] }) ?? ","
    }

    private enum FieldState { case start, plain, quoted, afterQuote }

    private static func parse(_ text: String, delimiter: Character) throws -> [[String]] {
        var records: [[String]] = []
        var row: [String] = []
        var field = ""
        var state = FieldState.start

        func endField() throws {
            guard row.count < (records.first?.count ?? 2_048) else {
                throw SigmaError.invalid("В записи \(records.count + 1) слишком много столбцов.")
            }
            row.append(field)
            field = ""
            state = .start
        }

        func endRecord() throws {
            try endField()
            guard row.count == (records.first?.count ?? row.count) else {
                throw SigmaError.invalid("Число столбцов в записи \(records.count + 1) отличается от заголовка.")
            }
            guard records.count <= WorkbookReading.maxCells / row.count else {
                throw SigmaError.invalid("Число ячеек превышает лимит импорта.")
            }
            records.append(row)
            row = []
        }

        for character in text {
            if state == .quoted {
                if character == "\"" { state = .afterQuote }
                else { field.append(character) }
            } else if character == delimiter {
                try endField()
            } else if isRecordBreak(character) {
                try endRecord()
            } else if character == "\"" {
                switch state {
                case .start: state = .quoted
                case .afterQuote:
                    field.append(character)
                    state = .quoted
                default:
                    throw SigmaError.invalid("Кавычка внутри поля без кавычек в записи \(records.count + 1).")
                }
            } else {
                guard state != .afterQuote else {
                    throw SigmaError.invalid("Лишний символ после закрывающей кавычки в записи \(records.count + 1).")
                }
                field.append(character)
                state = .plain
            }
        }
        guard state != .quoted else { throw SigmaError.invalid("В текстовом файле не закрыта кавычка.") }
        if !row.isEmpty || !field.isEmpty || state != .start { try endRecord() }
        return records
    }

    private static func isRecordBreak(_ character: Character) -> Bool {
        character == "\n" || character == "\r" || character == "\r\n"
    }
}
