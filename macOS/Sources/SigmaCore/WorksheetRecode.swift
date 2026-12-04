import Foundation

enum WorksheetRecode {
    typealias Token = SessionSyntax.Token

    enum Frequency {
        case count(Double)
        case percent(Double)
    }

    enum Match: Equatable {
        case value(Cell)
        case interval(Double, Double)
    }

    struct Rule {
        let matches: [Match]
        let replacement: Cell
    }

    static func extractRules(_ tokens: inout ArraySlice<Token>) throws -> [([Token], Token)] {
        var rules: [([Token], Token)] = []
        while tokens.first == Token(value: "(") {
            tokens.removeFirst()
            guard let closing = tokens.firstIndex(of: Token(value: ")")), closing != tokens.startIndex else {
                throw SigmaError.invalid("В CODE заключите исходные значения в круглые скобки.")
            }
            let keys = Array(tokens[..<closing])
            tokens = tokens[tokens.index(after: closing)...]
            guard let replacement = tokens.popFirst() else {
                throw SigmaError.invalid("После группы исходных значений укажите новое значение.")
            }
            rules.append((keys, replacement))
        }
        return rules
    }

    static func defaultKind(_ replacements: [Token], source: Column.Kind, sheet: Worksheet) throws -> Column.Kind {
        let values = try replacements.compactMap { token -> Token? in
            if token.quoted, token.value.isEmpty { return nil }
            if token.value == "*", !token.quotedTextValue { return nil }
            if let id = try SessionCalculator.constantID(token), let value = sheet.resolvedConstant(id) {
                if let number = value.value { return Token(value: String(number)) }
                if let text = value.text { return Token(value: text, quoted: true, quotedTextValue: true) }
            }
            return token
        }
        if values.isEmpty {
            if replacements.contains(where: { $0.quotedTextValue && $0.value.isEmpty }) { return .text }
            if replacements.contains(where: { !$0.quotedTextValue && $0.value == "*" }) { return .numeric }
            return source
        }
        if values.allSatisfy({ !$0.quoted }) { return .numeric }
        if values.contains(where: { $0.value != "*" }),
           values.allSatisfy({ $0.quoted && ($0.value == "*" || WorksheetDates.parse($0.value) != nil) }) {
            return .dateSerial
        }
        return .text
    }

    static func value(_ token: Token, kind: Column.Kind, sheet: Worksheet) throws -> Cell {
        if token.quoted && token.value.isEmpty || token.value == "*" && (!token.quotedTextValue || kind != .text) {
            return .missing
        }
        let resolved: Token
        if let id = try SessionCalculator.constantID(token), let constant = sheet.resolvedConstant(id) {
            if let number = constant.value { resolved = Token(value: String(number)) }
            else if let text = constant.text { resolved = Token(value: text, quoted: true, quotedTextValue: true) }
            else { return .missing }
        } else { resolved = token }
        switch kind {
        case .text:
            guard resolved.quoted else {
                throw SigmaError.invalid("Для текстового значения CODE используйте кавычки.")
            }
            return .text(resolved.value)
        case .numeric:
            if let number = resolved.number, number.isFinite { return .number(number) }
        case .dateSerial:
            if let serial = WorksheetDates.editedSerial(resolved.value, display: .dateTime) { return .number(serial) }
            if let partial = resolved.value.wholeMatch(of: #/([a-zA-Z]{3,9})(?: +([0-9]{1,2}))?/#) {
                let year = Calendar(identifier: .gregorian).component(.year, from: Date())
                if let serial = WorksheetDates.parse("\(partial.1) \(partial.2 ?? "1"), \(year)") {
                    return .number(serial)
                }
            }
        }
        throw SigmaError.invalid("Значение \(token.text) не соответствует типу столбца CODE.")
    }

    static func matches(_ tokens: [Token], kind: Column.Kind, sheet: Worksheet) throws -> [Match] {
        var tokens = tokens[...]
        var result: [Match] = []
        while let first = tokens.popFirst() {
            let lower = try value(first, kind: kind, sheet: sheet)
            if tokens.first == Token(value: ":") {
                tokens.removeFirst()
                guard kind != .text, let low = lower.number, let next = tokens.popFirst(),
                      let high = try value(next, kind: kind, sheet: sheet).number, low <= high else {
                    throw SigmaError.invalid("В диапазоне CODE укажите допустимые нижнюю и верхнюю границы.")
                }
                result.append(.interval(low, high))
            } else { result.append(.value(lower)) }
        }
        return result
    }

    static func apply(_ source: Column, kind: Column.Kind, rules: [Rule], endpoints: Int,
                      frequency: (Frequency, Cell)?, withSummary: Bool, cancellation: () throws -> Void)
        throws -> (Column, MinitabProjectTable?) {
        let input = source.values.prefix(source.dataRowCount)
        var lookup: [Cell: Cell] = [:]
        var intervals: [(Double, Double, Cell)] = []
        for rule in rules {
            try cancellation()
            for match in rule.matches {
                switch match {
                case .value(let cell):
                    if lookup[cell] == nil { lookup[cell] = rule.replacement }
                case .interval(let low, let high): intervals.append((low, high, rule.replacement))
                }
            }
        }
        if let (mode, replacement) = frequency {
            var counts: [Cell: Double] = [:]
            for (index, cell) in input.enumerated() {
                if index.isMultiple(of: 1024) { try cancellation() }
                if cell != .missing { counts[cell, default: 0] += 1 }
            }
            switch mode {
            case .count(let limit):
                for (cell, count) in counts where count < limit { lookup[cell] = replacement }
            case .percent(let limit):
                let ranked = ParetoAnalysis.ranked(counts.keys, using: counts)
                let keep = ParetoAnalysis.displayedCount(ranked, using: counts, cutoff: limit)
                for cell in ranked.dropFirst(keep) { lookup[cell] = replacement }
            }
        }
        let lowerInclusive = endpoints == 1 || endpoints == 3
        let upperInclusive = endpoints == 2 || endpoints == 3
        var changed: [Cell: Cell] = [:]
        let values = try input.enumerated().map { row, current -> Cell in
            if row.isMultiple(of: 1024) { try cancellation() }
            var value = lookup[current]
            if value == nil, let number = current.number {
                value = intervals.first(where: { low, high, _ in
                    (number > low || lowerInclusive && number == low) &&
                        (number < high || upperInclusive && number == high)
                })?.2
            }
            let result = value ?? (source.kind == kind ? current : .missing)
            if withSummary, result != current || kind != source.kind { changed[current] = result }
            return result
        }
        var display: Column.DateDisplay?
        if kind == .dateSerial {
            let numbers = values.lazy.compactMap(\.number)
            if source.kind == .dateSerial { display = source.dateDisplay }
            if display != .elapsedHours, display != .elapsedMinutes {
                if !numbers.isEmpty && numbers.allSatisfy({ (0..<1).contains($0) }) { display = .time }
                else if numbers.contains(where: { WorksheetDates.timePart($0) != 0 }) { display = .dateTime }
                else { display = .date }
            }
        }
        let output = Column(id: "", name: source.name, kind: kind, values: values, storedRowCount: input.count, dateDisplay: display)
        guard withSummary, !changed.isEmpty else { return (output, nil) }
        let table = MinitabProjectTable(section: nil, title: source.name, headers: ["Текущее значение", "Новое значение"],
                                       rows: changed.keys.sorted(by: Cell.levelPrecedes).map { key in
            let result = changed[key] ?? .missing
            return [(source.kind == .dateSerial && key != .missing) ? .text(source.editingText(for: key)) : key,
                    (kind == .dateSerial && result != .missing) ? .text(output.editingText(for: result)) : result]
        })
        return (output, table)
    }
}
