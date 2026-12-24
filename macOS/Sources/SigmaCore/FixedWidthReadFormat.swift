import Foundation

struct FixedWidthReadFormat {
    private struct Field {
        var kind: Column.Kind?
        var width: Int
        var decimals: Int = 0
        var comma = false
        var descriptor: Substring = ""

        func number(_ text: String, decimalComma: Bool) -> Double? {
            var value = text[...]
            var sign = value.first == "-" || value.first == "+" ? String(value.removeFirst()) : ""
            if descriptor == "C" {
                if value.first?.unicodeScalars.first?.properties.generalCategory == .currencySymbol { value.removeFirst() }
                else if value.last?.unicodeScalars.first?.properties.generalCategory == .currencySymbol { value.removeLast() }
                value = value.trimmingCharacters(in: .whitespaces)[...]
                if sign.isEmpty, value.first == "-" || value.first == "+" { sign = String(value.removeFirst()) }
            }
            if descriptor == "I" {
                guard value.wholeMatch(of: #/[0-9]+/#) != nil else { return nil }
                return Double(sign + value)
            }
            let normalized = decimalComma || comma ? value.replacingOccurrences(of: ",", with: ".") : String(value)
            guard let parts = normalized.wholeMatch(of: #/([0-9]+(?:\.[0-9]*)?|\.[0-9]+)(?:[EeDd]([+-]?[0-9]+))?/#) else { return nil }
            var digits = String(parts.1)
            if !digits.contains("."), decimals > 0 {
                if digits.count < decimals {
                    digits = String(repeating: "0", count: decimals - digits.count) + digits
                }
                digits.insert(".", at: digits.index(digits.endIndex, offsetBy: -decimals))
            }
            let exponent = parts.2.map { "E" + $0 } ?? ""
            return Double(sign + digits + exponent)
        }
    }
    // A zero-width field advances to the next physical record.
    private var fields: [Field] = []
    var kinds: [Column.Kind] { fields.compactMap(\.kind) }

    func write(_ cells: [Cell]) throws -> String {
        let invalid = SigmaError.invalid("WRITE ожидает поля I, F, E, G или A подходящей ширины и типа для каждого значения.")
        guard kinds.count == cells.count, fields.reduce(0, { $0 + $1.width }) <= WorkbookReading.maxCells else { throw invalid }
        var line = ""
        var index = 0
        for field in fields {
            guard field.kind != nil else {
                line += field.width == 0 ? "\n" : String(repeating: " ", count: field.width)
                continue
            }
            let cell = cells[index]
            index += 1
            let value: String
            switch (field.descriptor, cell) {
            case ("A", .text(let text)) where !text.contains(where: \.isNewline): value = text
            case ("A", .missing): value = ""
            case ("I", .missing), ("F", .missing), ("E", .missing), ("G", .missing): value = "*"
            case ("I", .number(let number)), ("F", .number(let number)):
                guard number.isFinite else { throw invalid }
                value = String(format: "%.*f", locale: Locale(identifier: "en_US_POSIX"), field.decimals, number)
            case ("E", .number(let number)), ("G", .number(let number)):
                guard number.isFinite else { throw invalid }
                let sign = number.sign == .minus ? 1 : 0
                if field.descriptor == "E" {
                    let digits = field.decimals > 0 ? field.decimals : min(17, field.width - sign - 5)
                    guard digits > 0 else { throw invalid }
                    value = String(format: "%#.*E", digits - 1, number)
                } else {
                    var digits = field.decimals
                    if digits == 0 {
                        let zeros = number != 0 && abs(number) < 1 ? Int(ceil(-log10(abs(number)))) : 0
                        digits = min(17, field.width - sign - 1 - zeros)
                        if digits < 1 || abs(number) >= pow(10.0, Double(digits)) {
                            digits = min(17, field.width - sign - (abs(number) >= 1e100 || abs(number) < 1e-99 ? 6 : 5))
                        }
                    }
                    guard digits > 0 else { throw invalid }
                    value = String(format: "%#.*G", digits, number)
                    if field.decimals == 0, Double(value) != number { throw invalid }
                }
            default: throw invalid
            }
            let rendered = field.comma ? value.replacingOccurrences(of: ".", with: ",") : value
            guard value.count <= field.width, value.utf8.count <= WorkbookReading.maxFile else { throw invalid }
            let padding = String(repeating: " ", count: field.width - value.count)
            line += field.kind == .text ? rendered + padding : padding + rendered
            guard line.utf8.count <= WorkbookReading.maxFile else { throw invalid }
        }
        return line
    }

    init(_ specification: String) throws {
        let invalid = SigmaError.invalid("Проверьте поля FORMAT (A, C, D, E, F, G, I, X или DT с маской m/d/yy).")
        var input = specification.uppercased()[...]
        func item(depth: Int) throws -> [Field] {
            if let group = input.prefixMatch(of: #/([0-9]*)\(/#) {
                guard depth < 16, let repeats = Int(group.1.isEmpty ? "1" : String(group.1)),
                      (1...4096).contains(repeats) else { throw invalid }
                input = input[group.range.upperBound...]
                let inner = try sequence(depth: depth + 1)
                guard inner.count <= 4096 / repeats else { throw invalid }
                return (0..<repeats).flatMap { _ in inner }
            }
            guard let match = input.prefixMatch(of: #/([0-9]*)(DT|[ACDEFGIX])([0-9]*)(?:\.([0-9]+))?(M/D/YY)?/#),
                  let count = Int(match.1.isEmpty ? "1" : String(match.1)), (1...4096).contains(count) else { throw invalid }
            input = input[match.range.upperBound...]
            if match.2 == "X" {
                guard match.3.isEmpty, match.4 == nil, match.5 == nil else { throw invalid }
                return [Field(kind: nil, width: count)]
            }
            // A comma before a repeat count (e.g. F7,2I5) still separates fields.
            var precision = match.4
            if precision == nil, ["E", "F", "G"].contains(match.2),
               let suffix = input.prefixMatch(of: #/,([0-9]+)(?=[,)/])/#) {
                precision = suffix.1
                input = input[suffix.range.upperBound...]
            }
            guard let width = Int(match.3), (1...WorkbookReading.maxCells).contains(width),
                  match.2 != "A" || width <= 80,
                  (match.2 == "DT") == (match.5 != nil),
                  ["C", "D", "E", "F", "G"].contains(match.2) || match.4 == nil,
                  let decimals = Int(precision.map(String.init) ?? "0"), decimals <= 308 else { throw invalid }
            let kind: Column.Kind = match.2 == "A" ? .text : match.2 == "DT" ? .dateSerial : .numeric
            return Array(repeating: Field(kind: kind, width: width, decimals: decimals, comma: match.4 == nil && precision != nil, descriptor: match.2), count: count)
        }
        func sequence(depth: Int) throws -> [Field] {
            var fields: [Field] = []
            var needsItem = true
            while let char = input.first {
                switch char {
                case ")":
                    guard !needsItem else { throw invalid }
                    input.removeFirst()
                    return fields
                case ",":
                    guard !needsItem else { throw invalid }
                    input.removeFirst()
                    needsItem = true
                case "/":
                    guard fields.count < 4096 else { throw invalid }
                    input.removeFirst()
                    fields.append(Field(kind: nil, width: 0))
                    needsItem = true
                default:
                    guard needsItem else { throw invalid }
                    let more = try item(depth: depth)
                    guard more.count <= 4096 - fields.count else { throw invalid }
                    fields += more
                    needsItem = false
                }
            }
            throw invalid
        }
        guard input.first == "(" else { throw invalid }
        input.removeFirst()
        fields = try sequence(depth: 0)
        guard input.isEmpty else { throw invalid }
    }

    func read(_ raw: Substring, remaining: inout ArraySlice<Substring>, decimalComma: Bool, row: Int) throws -> [Cell] {
        var line = raw
        var cells: [Cell] = []
        for field in fields {
            if field.width == 0 {
                guard let next = remaining.popFirst() else { throw SigmaError.invalid("Незавершённое наблюдение READ: " + String(row) + ".") }
                line = next
                continue
            }
            let end = line.index(line.startIndex, offsetBy: field.width, limitedBy: line.endIndex) ?? line.endIndex
            let slice = line[..<end]
            line = line[end...]
            guard let kind = field.kind else { continue }
            let value = slice.trimmingCharacters(in: .whitespaces)
            let invalid = SigmaError.invalid("Проверьте поле \(cells.count + 1) в строке данных \(row).")
            if value.isEmpty || value == "*" { cells.append(.missing); continue }
            switch kind {
            case .text: cells.append(.text(value))
            case .numeric:
                guard let number = field.number(value, decimalComma: decimalComma), number.isFinite else { throw invalid }
                cells.append(.number(number))
            case .dateSerial:
                guard value.wholeMatch(of: #/[0-9]{1,2}\/[0-9]{1,2}\/[0-9]{2}/#) != nil,
                      let serial = WorksheetDates.parse(value) else { throw invalid }
                cells.append(.number(serial))
            }
        }
        return cells
    }
}
