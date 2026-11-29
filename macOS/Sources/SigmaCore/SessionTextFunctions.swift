import Foundation

enum SessionTextFunctions {
    private typealias Value = SessionCalculator.Value
    private static let locale = Locale(identifier: "en_US_POSIX")
    private enum PatternUnit { case literal(Character), single, many }

    static func evaluate(_ name: String, _ inputs: [SessionCalculator.Value],
                         cancellation: () throws -> Void) throws -> SessionCalculator.Value? {
        switch name {
        case "CONCATENATE":
            try requireCount(2...64, name, inputs)
            return try concatenate(inputs, cancellation: cancellation)
        case "TEXT":
            try requireCount(1...1, name, inputs)
            try Value.requireNumeric(inputs)
            return try Value.rows(inputs, kind: .text, cancellation: cancellation) { Value.text(renderText($0[0], source: inputs[0])) }
        case "VALUE", "LEN", "HTOD", "CLEAN", "LOWER", "UPPER", "PROPER", "TRIM":
            try requireCount(1...1, name, inputs)
            try Value.require(inputs, kind: .text)
            let numeric = ["VALUE", "LEN", "HTOD"].contains(name)
            return try Value.rows(inputs, kind: numeric ? .numeric : .text, cancellation: cancellation) {
                singleArgument(name, text: renderText($0[0]))
            }
        case "LEFT", "RIGHT", "MID", "PAD", "REPT":
            try requireCount(name == "MID" ? 2...3 : 2...2, name, inputs)
            try Value.require([inputs[0]], kind: .text)
            try Value.require(Array(inputs.dropFirst()))
            return try Value.rows(inputs, kind: .text, cancellation: cancellation) { row in
                try slice(name, row)
            }
        case "ITEM", "WORD":
            try requireCount(2...3, name, inputs)
            try Value.require([inputs[0]], kind: .text)
            try Value.require([inputs[1]])
            if inputs.count == 3 { try Value.require([inputs[2]], kind: .text) }
            return try Value.rows(inputs, kind: .text, cancellation: cancellation) { row in
                guard case .text(let text) = row[0], let index = integer(row[1]), index >= 1 else { return .missing }
                let delimiters = row.count == 3 ? Set(renderText(row[2])) : [" "]
                let words = text.split(maxSplits: min(index, text.count), omittingEmptySubsequences: name == "WORD") { delimiters.contains($0) }
                return index <= words.count ? Value.text(String(words[index - 1])) : .missing
            }
        case "FIND", "SEARCH":
            try requireCount(2...3, name, inputs)
            try Value.require(Array(inputs.prefix(2)), kind: .text)
            if inputs.count == 3 { try Value.require([inputs[2]]) }
            return try Value.rows(inputs, kind: .numeric, cancellation: cancellation) { row in
                guard case .text(let pattern) = row[0], case .text(let text) = row[1] else { return .missing }
                let start = row.count == 3 ? integer(row[2]) : 1
                guard let start, start >= 1 else { return .missing }
                let location = try search(pattern, in: text, from: start, ignoreCase: name == "SEARCH",
                                          cancellation: cancellation)
                return Value.number(location.map(Double.init))
            }
        case "REPLACE":
            try requireCount(4...4, name, inputs)
            try Value.require([inputs[0], inputs[3]], kind: .text)
            try Value.require([inputs[1], inputs[2]])
            return try Value.rows(inputs, kind: .text, cancellation: cancellation) { row in
                guard case .text(let original) = row[0], let start = integer(row[1]), start >= 1,
                      let count = integer(row[2]), count >= 0,
                      let lower = original.index(original.startIndex, offsetBy: start - 1, limitedBy: original.endIndex) else {
                    return .missing
                }
                let upper = original.index(lower, offsetBy: count, limitedBy: original.endIndex) ?? original.endIndex
                let replacement = renderText(row[3])
                try checkTextSize(original.utf8.count - original[lower..<upper].utf8.count + replacement.utf8.count)
                return Value.text(original.replacingCharacters(in: lower..<upper, with: replacement))
            }
        case "SUBSTITUTE":
            try requireCount(3...4, name, inputs)
            try Value.require(Array(inputs.prefix(3)), kind: .text)
            if inputs.count == 4 { try Value.require([inputs[3]]) }
            return try Value.rows(inputs, kind: .text, cancellation: cancellation) { row in
                guard case .text(let original) = row[0], case .text(let find) = row[1] else { return .missing }
                let instance = row.count == 4 ? integer(row[3]) : 0
                guard let instance, instance >= 0, row.count == 3 || instance > 0 else { return .missing }
                return Value.text(try substitute(original, find: find, replacement: renderText(row[2]),
                                                instance: instance, cancellation: cancellation))
            }
        case "FIXED":
            try requireCount(1...3, name, inputs)
            try Value.require(inputs)
            return try Value.rows(inputs, kind: .text, cancellation: cancellation) { row in
                let decimals = row.count > 1 ? integer(row[1]) : 2
                guard let value = row[0].number, let decimals, (-308...308).contains(decimals) else { return .missing }
                let noGrouping = row.count == 3 && row[2].number == 1
                let unit = decimals < 0 ? pow(10, Double(-decimals)) : 1
                let number = decimals < 0 ? (value / unit).rounded() * unit : value
                guard number.isFinite else { return .missing }
                let formatted = number.formatted(.number.locale(locale).grouping(noGrouping ? .never : .automatic)
                    .precision(.fractionLength(max(0, decimals))))
                return Value.text(formatted)
            }
        case "LAG":
            try requireCount(1...2, name, inputs)
            let source = inputs[0]
            guard !source.isScalar else { throw SigmaError.invalid("Укажите входной столбец для LAG.") }
            let lag = inputs.count == 2 ? inputs[1] : .scalar(1)
            try Value.require([lag])
            guard let cell = lag.scalarCell, let count = integer(cell), count >= 0 else {
                throw SigmaError.invalid("Сдвиг LAG должен быть целым неотрицательным числом.")
            }
            let padding = min(count, source.cells.count)
            let values = Array(repeating: Cell.missing, count: padding) + source.cells.prefix(source.cells.count - padding)
            return Value(cells: values, kind: source.kind, isScalar: false, dateDisplay: source.dateDisplay)
        default:
            return nil
        }
    }

    private static func singleArgument(_ name: String, text: String) -> Cell {
        switch name {
        case "VALUE": return Value.number(DelimitedWorkbook.number(text))
        case "LEN": return .number(Double(text.count))
        case "HTOD": return Value.number(UInt64(text, radix: 16).map { Double($0) })
        case "CLEAN":
            return Value.text(String(text.unicodeScalars.filter { !CharacterSet.controlCharacters.contains($0) }))
        case "LOWER": return Value.text(text.lowercased())
        case "UPPER": return Value.text(text.uppercased())
        case "PROPER": return Value.text(text.capitalized(with: locale))
        case "TRIM": return Value.text(text.split(separator: " ").joined(separator: " "))
        default: return .missing
        }
    }

    private static func slice(_ name: String, _ row: [Cell]) throws -> Cell {
        guard case .text(let text) = row[0], let position = integer(row[1]), position >= 0 else { return .missing }
        switch name {
        case "LEFT": return Value.text(String(text.prefix(position)))
        case "RIGHT": return Value.text(String(text.suffix(position)))
        case "PAD":
            let count = max(0, position - text.count)
            guard count <= WorkbookReading.maxFile - text.utf8.count else {
                throw SigmaError.invalid("Текстовый результат калькулятора превышает 32 МиБ.")
            }
            return Value.text(text + String(repeating: " ", count: count))
        case "REPT":
            guard position <= WorkbookReading.maxFile / max(1, text.utf8.count) else {
                throw SigmaError.invalid("Текстовый результат калькулятора превышает 32 МиБ.")
            }
            return Value.text(String(repeating: text, count: position))
        case "MID":
            guard position >= 1 else { return .missing }
            let suffix = text.dropFirst(position - 1)
            guard row.count == 3 else { return Value.text(String(suffix)) }
            guard let count = integer(row[2]), count >= 0 else { return .missing }
            return Value.text(String(suffix.prefix(count)))
        default: return .missing
        }
    }

    private static func substitute(_ text: String, find: String, replacement: String, instance: Int,
                                   cancellation: () throws -> Void) throws -> String {
        guard !find.isEmpty else { return text }
        var start = text.startIndex
        var result = ""
        var bytes = 0
        var matches = 0
        while let range = text.range(of: find, options: .literal, range: start..<text.endIndex) {
            if matches.isMultiple(of: 1024) { try cancellation() }
            matches += 1
            let prefix = text[start..<range.lowerBound]
            let replacing = instance == 0 || instance == matches
            bytes += prefix.utf8.count + (replacing ? replacement.utf8.count : text[range].utf8.count)
            try checkTextSize(bytes)
            result += prefix
            if replacing { result += replacement }
            else { result += text[range] }
            start = range.upperBound
            if instance == matches { break }
        }
        try checkTextSize(bytes + text[start...].utf8.count)
        return result + text[start...]
    }

    private static func search(_ pattern: String, in text: String, from start: Int, ignoreCase: Bool,
                               cancellation: () throws -> Void) throws -> Int? {
        guard let startIndex = text.index(text.startIndex, offsetBy: start - 1, limitedBy: text.endIndex) else { return nil }
        let options: String.CompareOptions = ignoreCase ? [.caseInsensitive, .literal] : .literal
        func findLiteral(_ needle: String) -> Int? {
            text.range(of: needle, options: options, range: startIndex..<text.endIndex, locale: locale)
                .map { text.distance(from: text.startIndex, to: $0.lowerBound) + 1 }
        }
        if !pattern.contains(where: { "*?~".contains($0) }) { return findLiteral(pattern) }
        var units: [PatternUnit] = []
        var cursor = pattern.startIndex
        var wildcard = false
        while cursor < pattern.endIndex {
            let character = pattern[cursor]
            pattern.formIndex(after: &cursor)
            if character == "~", cursor < pattern.endIndex, "*?~".contains(pattern[cursor]) {
                units.append(.literal(pattern[cursor]))
                pattern.formIndex(after: &cursor)
            } else if character == "*" {
                units.append(.many)
                wildcard = true
            } else if character == "?" {
                units.append(.single)
                wildcard = true
            } else {
                units.append(.literal(character))
            }
            guard units.count <= WorkbookReading.maxCells else {
                throw SigmaError.invalid("Шаблон поиска слишком длинный.")
            }
        }
        if !wildcard {
            let literal = String(units.compactMap { unit in
                if case .literal(let value) = unit { return value }
                return nil
            })
            return findLiteral(literal)
        }

        let count = text[startIndex...].count
        guard count <= WorkbookReading.maxCells * 64 / max(64, units.count) else {
            throw SigmaError.invalid("Шаблон поиска слишком сложен для текста такой длины.")
        }
        let characters = Array(text[startIndex...])
        var matches = Array(repeating: true, count: count + 1)
        for unit in units.reversed() {
            try cancellation()
            switch unit {
            case .many:
                var tailMatches = matches[count]
                matches[count] = false
                for index in characters.indices.reversed() {
                    let withoutWildcard = matches[index]
                    matches[index] = tailMatches || matches[index + 1]
                    tailMatches = withoutWildcard
                }
            case .single:
                for index in characters.indices { matches[index] = matches[index + 1] }
                matches[count] = false
            case .literal(let expected):
                let comparison = String(expected)
                for index in characters.indices {
                    matches[index] = matches[index + 1] && (ignoreCase
                        ? String(characters[index]).compare(comparison, options: options, locale: locale) == .orderedSame
                        : characters[index] == expected)
                }
                matches[count] = false
            }
        }
        return matches.firstIndex(of: true).map { $0 + start }
    }

    static func concatenate(_ inputs: [SessionCalculator.Value], cancellation: () throws -> Void) throws -> SessionCalculator.Value {
        return try Value.rows(inputs, kind: .text, cancellation: cancellation) { row in
            let parts = zip(row, inputs).map { renderText($0, source: $1) }
            try checkTextSize(parts.lazy.map { $0.utf8.count }.reduce(0, +))
            return Value.text(parts.joined())
        }
    }

    private static func renderText(_ cell: Cell, source: Value? = nil) -> String {
        switch cell {
        case .text(let text): return text
        case .number(let number):
            if source?.kind == .dateSerial,
               let rendered = WorksheetDates.format(number, as: source?.dateDisplay ?? .dateTime) { return rendered }
            return number.formatted(.number.locale(locale).grouping(.never).precision(.significantDigits(1...15)))
        case .missing: return ""
        }
    }

    private static func integer(_ cell: Cell) -> Int? { cell.number.flatMap { Int(exactly: $0) } }

    private static func requireCount(_ range: ClosedRange<Int>, _ name: String, _ arguments: [Value]) throws {
        guard range.contains(arguments.count) else {
            throw SigmaError.invalid("Проверьте количество аргументов функции \(name).")
        }
    }

    private static func checkTextSize(_ count: Int) throws {
        guard count <= WorkbookReading.maxFile else {
            throw SigmaError.invalid("Текстовый результат калькулятора превышает 32 МиБ.")
        }
    }
}
