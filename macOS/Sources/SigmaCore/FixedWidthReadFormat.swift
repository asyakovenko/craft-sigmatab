import Foundation

struct FixedWidthReadFormat {
    private struct Field {
        var kind: Column.Kind?
        var width: Int
        var decimals: Int = 0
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
            let normalized = decimalComma ? value.replacingOccurrences(of: ",", with: ".") : String(value)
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
            guard let width = Int(match.3), (1...WorkbookReading.maxCells).contains(width),
                  match.2 != "A" || width <= 80,
                  (match.2 == "DT") == (match.5 != nil),
                  ["C", "D", "E", "F", "G"].contains(match.2) || match.4 == nil,
                  let decimals = Int(match.4.map(String.init) ?? "0"), decimals <= 308 else { throw invalid }
            let kind: Column.Kind = match.2 == "A" ? .text : match.2 == "DT" ? .dateSerial : .numeric
            return Array(repeating: Field(kind: kind, width: width, decimals: decimals, descriptor: match.2), count: count)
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
