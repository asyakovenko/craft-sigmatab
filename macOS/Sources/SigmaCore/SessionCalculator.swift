import Foundation

enum SessionCalculator {
    typealias Token = SessionSyntax.Token

    private enum Lexeme: Equatable {
        case number(Double), string(String), name(Token), symbol(String), end

        var text: String {
            switch self {
            case .number(let value): String(value)
            case .string(let value): "\"\(value.replacingOccurrences(of: "\"", with: "\"\""))\""
            case .name(let token): token.text
            case .symbol(let value): value
            case .end: ""
            }
        }
    }

    struct Value {
        let cells: [Cell]
        let kind: Column.Kind
        let isScalar: Bool
        var dateDisplay: Column.DateDisplay? = nil
        var scalarCell: Cell? { isScalar ? cells.first : nil }
        var values: [Double?] { cells.map(\.number) }

        static func scalar(_ value: Double?) -> Value {
            Value(cells: [number(value)], kind: .numeric, isScalar: true)
        }

        static func scalarText(_ value: String) -> Value {
            Value(cells: [text(value)], kind: .text, isScalar: true)
        }

        static func require(_ inputs: [Value], kind: Column.Kind = .numeric) throws {
            guard inputs.allSatisfy({ $0.kind == kind }) else {
                throw SigmaError.invalid(kind == .text ? "Ожидаются текстовые аргументы." : "Ожидаются числовые аргументы.")
            }
        }

        static func requireNumeric(_ inputs: [Value]) throws {
            guard inputs.allSatisfy({ $0.kind != .text }) else {
                throw SigmaError.invalid("Ожидаются числа или значения даты и времени.")
            }
        }

        func element(at index: Int) -> Cell {
            let effective = isScalar ? 0 : index
            return effective < cells.count ? cells[effective] : .missing
        }

        func map(_ operation: (Double) -> Double) -> Value {
            let output = cells.map { Self.number($0.number.flatMap { Self.finite(operation($0)) }) }
            return Value(cells: output, kind: .numeric, isScalar: isScalar)
        }

        static func rows(_ inputs: [Value], kind: Column.Kind, dateDisplay: Column.DateDisplay? = nil,
                         cancellation: () throws -> Void,
                         _ operation: ([Cell]) throws -> Cell) throws -> Value {
            let shape = shape(of: inputs)
            var byteCount = 0
            var values: [Cell] = []
            values.reserveCapacity(shape.count)
            for index in 0..<shape.count {
                if index.isMultiple(of: 1024) { try cancellation() }
                let cell = try operation(inputs.map { $0.element(at: index) })
                if case .text(let text) = cell {
                    byteCount += text.utf8.count
                    guard byteCount <= WorkbookReading.maxFile else {
                        throw SigmaError.invalid("Текстовый результат калькулятора превышает 32 МиБ.")
                    }
                }
                values.append(cell)
            }
            return Value(cells: values, kind: kind, isScalar: shape.scalar, dateDisplay: dateDisplay)
        }

        static func shape(of inputs: [Value]) -> (count: Int, scalar: Bool) {
            let vectors = inputs.filter { !$0.isScalar }
            return vectors.isEmpty ? (1, true) : (vectors.map { $0.cells.count }.max() ?? 0, false)
        }

        static func text(_ value: String) -> Cell { value.isEmpty ? .missing : .text(value) }
        static func number(_ value: Double?) -> Cell { value.map(Cell.number) ?? .missing }
        static func finite(_ value: Double) -> Double? { value.isFinite ? value : nil }
    }

    struct Assignment {
        let destination: Token
        let row: Int?
        let value: Value
    }

    static func constantID(_ token: Token) throws -> Int? {
        let digits = token.value.dropFirst()
        guard !token.quoted, token.value.first?.uppercased() == "K", !digits.isEmpty,
              digits.allSatisfy({ $0.isASCII && $0.isNumber }) else { return nil }
        guard let id = Int(digits), (1...1_000).contains(id) else {
            throw SigmaError.invalid("Номер константы должен быть от K1 до K1000.")
        }
        return id
    }

    static func evaluate(_ assignment: String, in sheet: Worksheet, cancellation: () throws -> Void) throws -> Assignment {
        var parser = Parser(tokens: try tokenize(assignment), sheet: sheet)
        let name = try parser.name()
        let row = try parser.subscriptRow(cancellation)
        try parser.expect("=")
        let value = try parser.expression(cancellation)
        guard parser.current == .end else {
            throw SigmaError.invalid("Лишний ввод после выражения.")
        }
        return Assignment(destination: name, row: row, value: value)
    }

    static func formulaAssignment(_ assignment: String) throws -> (destination: Token, expression: String) {
        let tokens = try tokenize(assignment)
        guard tokens.count > 3, case .name(let name) = tokens[0], tokens[1] == .symbol("=") else {
            throw SigmaError.invalid("Укажите столбец или константу и формулу после знака равенства.")
        }
        return (name, tokens.dropFirst(2).dropLast().map(\.text).joined(separator: " "))
    }

    static func bind(_ expression: String, to sheet: Worksheet, references: [Int: String] = [:],
                     decimal: Character = ".", listSeparator: Character = ",",
                     destination: String? = nil) throws -> Worksheet.Formula {
        func identifier(for token: Token) throws -> String {
            if let key = try constantID(token) {
                guard sheet.resolvedConstant(key) != nil else {
                    throw SigmaError.invalid("На листе отсутствует константа K\(key).")
                }
                return "K\(key)"
            }
            return try SessionCommands.column(token, in: sheet).id
        }

        var dependencies = Set<String>()
        let tokens = try tokenize(expression, references: references, decimal: decimal, listSeparator: listSeparator)
        var start = 0
        if let destination, tokens.count > 3, case .name(let token) = tokens[0], tokens[1] == .symbol("="),
           try identifier(for: token) == destination {
            start = 2
        }
        let canonical = try tokens.indices.dropFirst(start).dropLast().map { index -> String in
            let lexeme = tokens[index]
            guard case .name(let token) = lexeme, !(token.quoted && token.value == "*"),
                  token.quoted || tokens[index + 1] != .symbol("(") else { return lexeme.text }
            let id = try identifier(for: token)
            dependencies.insert(id)
            return id
        }.joined(separator: " ")
        return Worksheet.Formula(expression: canonical, dependencies: dependencies.sorted())
    }

    static func archiveFormula(_ formula: Worksheet.Formula, destination: String, paths: [String: String]) throws -> [String: Any] {
        guard let target = paths[destination] else { throw WorkbookReading.archiveError }
        // Minitab leaves a space for each variable and records its UTF-16 insertion offset.
        var expression = "  ="
        var positions: [[String: Any]] = [["Key": 1, "Value": target]]
        var offset = expression.utf16.count
        let dependencies = Set(formula.dependencies)
        let tokens = try tokenize(formula.expression)
        for (index, token) in tokens.dropLast().enumerated() {
            if case .name(let name) = token, dependencies.contains(name.value), tokens[index + 1] != .symbol("(") {
                guard let path = paths[name.value] else { throw WorkbookReading.archiveError }
                expression += "  "
                offset += 2
                positions.append(["Key": offset, "Value": path])
            } else {
                let text = token.text
                expression += " " + text
                offset += 1 + text.utf16.count
            }
        }
        guard destination.utf8.count + formula.expression.utf8.count + positions.count + 3 <= 8_192 else { throw SigmaError.invalid("Формула слишком длинна для экспорта.") }
        return ["Formula": expression, "VarPos": positions, "ListSeparator": ",", "DecimalSymbol": "."]
    }

    // Bind the predictors once. Each optimizer evaluation substitutes only parameter values.
    static func expectation(_ expression: String, sheet: Worksheet, parameters: [String]) throws
        -> ([Double], () throws -> Void) throws -> [Double]? {
        let tokens = try tokenize(expression)
        let indices = Dictionary(uniqueKeysWithValues: parameters.enumerated().map { ($1.uppercased(),$0) })
        var positions = [(Int,Int)](), columns = Set<String>()
        for i in tokens.indices.dropLast() {
            guard case .name(let token) = tokens[i], token.quoted || tokens[i+1] != .symbol("(") else { continue }
            if let j = indices[token.value.uppercased()] { positions.append((i,j)) }
            else { columns.insert(try SessionCommands.column(token,in:sheet).id) }
        }
        guard Set(positions.map(\.1)).count == parameters.count, columns == Set(sheet.columns.map(\.id)) else {
            throw SigmaError.invalid("Функция ожидания должна включать каждый предиктор и параметр.")
        }
        return { values,cancellation in
            var bound = tokens
            for (i,j) in positions { bound[i] = .number(values[j]) }
            var parser = Parser(tokens:bound,sheet:sheet,assignedFormula:true)
            let result = try parser.expression(cancellation)
            guard parser.current == .end, result.kind != .text, result.cells.count == sheet.rowCount else {
                throw SigmaError.invalid("Функция ожидания должна возвращать число для каждой строки.")
            }
            let numbers = result.cells.compactMap(\.number)
            return numbers.count == sheet.rowCount && numbers.allSatisfy(\.isFinite) ? numbers : nil
        }
    }

    static func evaluateFormula(_ expression: String, in sheet: Worksheet, cancellation: () throws -> Void) throws -> Value {
        try evaluateFormulaWithSources(expression, in: sheet, cancellation: cancellation).value
    }

    static func evaluateFormulaWithSources(_ expression: String, in sheet: Worksheet,
                                           cancellation: () throws -> Void) throws -> (value: Value, columns: [String]) {
        var parser = Parser(tokens: try tokenize(expression), sheet: sheet, assignedFormula: true)
        let value = try parser.expression(cancellation)
        guard parser.current == .end else { throw SigmaError.invalid("Лишний ввод после выражения.") }
        return (value, parser.sourceColumns)
    }

    private static func tokenize(_ input: String, references: [Int: String] = [:], decimal: Character = ".",
                                 listSeparator: Character = ",") throws -> [Lexeme] {
        guard input.utf8.count <= 8_192 else { throw SigmaError.invalid("Выражение слишком длинное.") }
        let chars = Array(input)
        var pendingReferences = references
        var offsets: [Int] = []
        if !references.isEmpty {
            var offset = 0
            offsets = chars.map { character in
                let start = offset
                offset += String(character).utf16.count
                return start
            }
        }
        var tokens: [Lexeme] = []
        var index = 0
        func isDigit(_ position: Int) -> Bool {
            position < chars.count && chars[position].isASCII && chars[position].isNumber
        }
        func reference(at index: Int) -> Lexeme? {
            guard !offsets.isEmpty, let id = pendingReferences.removeValue(forKey: offsets[index]) else { return nil }
            return .name(Token(value: id))
        }
        while index < chars.count {
            let char = chars[index]
            let start = index
            index += 1
            if char.isWhitespace { continue }
            if char == "'" || char == "\"" {
                var name = ""
                var closed = false
                while index < chars.count {
                    let next = chars[index]
                    index += 1
                    if next == char {
                        if index == chars.count || chars[index] != char {
                            closed = true
                            break
                        }
                        index += 1
                    }
                    name.append(next)
                }
                guard closed else { throw SigmaError.invalid("Закройте кавычки в выражении.") }
                tokens.append(char == "'" ? (reference(at: start) ?? .name(Token(value: name, quoted: true))) : .string(name))
            } else if isDigit(start) || (char == decimal && isDigit(index)) {
                while isDigit(index) { index += 1 }
                if char != decimal, index < chars.count, chars[index] == decimal {
                    index += 1
                    while isDigit(index) { index += 1 }
                }
                if index < chars.count, chars[index] == "e" || chars[index] == "E" {
                    index += 1
                    if index < chars.count, chars[index] == "-" || chars[index] == "+" { index += 1 }
                    while isDigit(index) { index += 1 }
                }
                let literal = String(chars[start..<index]).replacingOccurrences(of: String(decimal), with: ".")
                guard let number = Double(literal), number.isFinite else {
                    throw SigmaError.invalid("Недопустимое число «\(literal)».")
                }
                tokens.append(.number(number))
            } else if char.isLetter || char == "_" {
                while index < chars.count, chars[index].isLetter || chars[index].isNumber || chars[index] == "_" {
                    index += 1
                }
                let word = String(chars[start..<index])
                if let resolved = reference(at: start) {
                    tokens.append(resolved)
                } else {
                    switch word.uppercased() {
                    case "AND": tokens.append(.symbol("&"))
                    case "OR": tokens.append(.symbol("|"))
                    case "NOT": tokens.append(.symbol("~"))
                    default: tokens.append(.name(Token(value: word)))
                    }
                }
            } else if char == listSeparator {
                tokens.append(.symbol(","))
            } else if "+-*/^=<>~&|()[]".contains(char) {
                let pair = index < chars.count ? String(chars[start...index]) : ""
                if ["<=", ">=", "<>", "**"].contains(pair) {
                    index += 1
                    tokens.append(.symbol(pair == "**" ? "^" : pair))
                } else {
                    tokens.append(.symbol(String(char)))
                }
            } else {
                throw SigmaError.invalid("Недопустимый символ «\(char)» в числовом выражении.")
            }
        }
        guard pendingReferences.isEmpty else {
            throw SigmaError.invalid("Позиции сохранённых ссылок не совпадают с выражением.")
        }
        return tokens + [.end]
    }

    static func rowStatistic(_ statistic: ColumnStatistic, _ inputs: [Value], cancellation: () throws -> Void) throws -> Value {
        try Value.requireNumeric(inputs)
        return try Value.rows(inputs, kind: .numeric, cancellation: cancellation) { cells in
            switch statistic {
            case .total: return .number(Double(cells.count))
            case .missing: return .number(Double(cells.filter { $0 == .missing }.count))
            case .present: return .number(Double(cells.filter { $0 != .missing }.count))
            default: return Value.number(try Self.statistic(statistic.rawValue, cells.map(\.number)))
            }
        }
    }

    private static func statistic(_ name: String, _ values: [Double?]) throws -> Double? {
        let present = values.compactMap { $0 }
        switch name {
        case "SUM": return Value.finite(Statistics.compensatedSum(present))
        case "MEAN": return try? Statistics.sampleCenter(present).mean
        case "MEDIAN": return present.isEmpty ? nil : RankTests.median(present.sorted())
        case "MIN", "MINIMUM": return present.min()
        case "MAX", "MAXIMUM": return present.max()
        case "RANGE":
            guard let low = present.min(), let high = present.max() else { return nil }
            return Value.finite(high - low)
        case "SSQ": return Value.finite(present.reduce(0) { $0 + $1 * $1 })
        case "STDEV", "VARIANCE":
            guard let (center, residual) = try? Statistics.sampleCenter(present),
                  let variance = try? Statistics.sampleVariance(present, center: center, residual: residual) else { return nil }
            return name == "STDEV" ? sqrt(variance) : variance
        default: throw SigmaError.invalid("Функция \(name) пока недоступна в калькуляторе.")
        }
    }

    private struct Parser {
        let tokens: [Lexeme]
        let sheet: Worksheet
        let assignedFormula: Bool
        private let now = Date()
        private var index = 0
        private var nesting = 0
        private(set) var sourceColumns: [String] = []

        init(tokens: [Lexeme], sheet: Worksheet, assignedFormula: Bool = false) {
            self.tokens = tokens
            self.sheet = sheet
            self.assignedFormula = assignedFormula
        }

        var current: Lexeme { tokens[index] }

        mutating func accept(_ symbol: String) -> Bool {
            guard current == .symbol(symbol) else { return false }
            index += 1
            return true
        }

        mutating func expect(_ symbol: String) throws {
            guard accept(symbol) else { throw SigmaError.invalid("Ожидается «\(symbol)».") }
        }

        mutating func name() throws -> Token {
            guard case .name(let token) = current, !token.value.isEmpty else {
                throw SigmaError.invalid("Укажите столбец или константу K.")
            }
            index += 1
            return token
        }

        mutating func subscriptRow(_ cancellation: () throws -> Void) throws -> Int? {
            guard accept("[") else { return nil }
            let value = try expression(cancellation)
            try expect("]")
            guard let number = value.scalarCell?.number, number >= 1, number <= Double(WorkbookReading.maxCells),
                  let row = Int(exactly: number) else {
                if assignedFormula, value.isScalar, value.kind == .numeric { return 0 }
                throw SigmaError.invalid("Номер строки должен быть положительным целым числом в пределах листа.")
            }
            return row
        }

        mutating func expression(_ cancellation: () throws -> Void, minimum: Int = 1) throws -> Value {
            guard nesting < 64 else { throw SigmaError.invalid("Слишком глубокая вложенность выражения.") }
            nesting += 1
            defer { nesting -= 1 }
            try cancellation()
            var value = try primary(cancellation)
            while case .symbol(let operation) = current, let priority = Self.priority[operation], priority >= minimum {
                index += 1
                let right = try expression(cancellation, minimum: priority + 1)
                value = try Self.binary(operation, value, right, cancellation: cancellation)
            }
            return value
        }

        private mutating func primary(_ cancellation: () throws -> Void) throws -> Value {
            if case .symbol(let operation) = current, ["+", "-", "~"].contains(operation) {
                index += 1
                let value = try expression(cancellation, minimum: 7)
                try Value.requireNumeric([value])
                return value.map { number in
                    switch operation {
                    case "-": -number
                    case "~": number == 0 ? 1 : 0
                    default: number
                    }
                }
            }
            if accept("(") {
                let value = try expression(cancellation)
                try expect(")")
                return value
            }
            if case .number(let value) = current {
                index += 1
                return .scalar(value)
            }
            if case .string(let value) = current {
                index += 1
                return .scalarText(value)
            }
            let token = try name()
            if !token.quoted, accept("(") {
                var arguments: [Value] = []
                if !accept(")") {
                    repeat {
                        guard arguments.count < 64 else {
                            throw SigmaError.invalid("Превышен лимит аргументов функции.")
                        }
                        arguments.append(try expression(cancellation))
                    } while accept(",")
                    try expect(")")
                }
                return try Self.function(token.value.uppercased(), arguments, assignedFormula: assignedFormula, now: now,
                                         cancellation: cancellation)
            }
            let row = try subscriptRow(cancellation)
            if token.quoted, token.value == "*", row == nil { return .scalar(nil) }
            if let id = try constantID(token) {
                guard row == nil, let constant = sheet.resolvedConstant(id) else {
                    throw SigmaError.invalid("Константа K\(id) отсутствует или указан её индекс.")
                }
                return Value(cells: [constant.cell], kind: constant.kind, isScalar: true)
            }
            let column = try SessionCommands.column(token, in: sheet)
            if !sourceColumns.contains(column.id) { sourceColumns.append(column.id) }
            func read(_ cell: Cell) -> Cell { cell == .text("") ? .missing : cell }
            if let row {
                let cell = row > 0 && row <= column.values.count ? column.values[row - 1] : .missing
                return Value(cells: [read(cell)], kind: column.kind, isScalar: true, dateDisplay: column.dateDisplay)
            }
            let cells = column.values.prefix(column.dataRowCount)
            return Value(cells: column.kind == .text ? cells.map(read) : Array(cells), kind: column.kind,
                         isScalar: false, dateDisplay: column.dateDisplay)
        }

        private static let priority = ["|": 1, "&": 2, "=": 3, "<>": 3, "<": 3, ">": 3, "<=": 3, ">=": 3,
                                       "+": 4, "-": 4, "*": 5, "/": 5, "^": 7]

        private static func binary(_ operation: String, _ left: Value, _ right: Value,
                                   cancellation: () throws -> Void) throws -> Value {
            let comparison = ["=", "<>", "<", ">", "<=", ">="].contains(operation)
            if comparison && (left.kind == .text || right.kind == .text) { try Value.require([left, right], kind: .text) }
            else { try Value.requireNumeric([left, right]) }
            return try Value.rows([left, right], kind: .numeric, cancellation: cancellation) { cells in
                let a = cells[0], b = cells[1]
                if operation == "=" { return .number(a == b ? 1 : 0) }
                if operation == "<>" { return .number(a != b ? 1 : 0) }
                if case .text(let x) = a, case .text(let y) = b {
                    switch operation {
                    case "<": return .number(x < y ? 1 : 0)
                    case ">": return .number(x > y ? 1 : 0)
                    case "<=": return .number(x <= y ? 1 : 0)
                    case ">=": return .number(x >= y ? 1 : 0)
                    default: return .missing
                    }
                }
                return Value.number(numericOperation(operation, a.number, b.number))
            }
        }

        private static func numericOperation(_ operation: String, _ left: Double?, _ right: Double?) -> Double? {
            guard let left, let right else { return nil }
            let result: Double
            switch operation {
            case "+": result = left + right
            case "-": result = left - right
            case "*": result = left * right
            case "/": result = left / right
            case "^": result = pow(left, right)
            case "<": result = left < right ? 1 : 0
            case ">": result = left > right ? 1 : 0
            case "<=": result = left <= right ? 1 : 0
            case ">=": result = left >= right ? 1 : 0
            case "&": result = left != 0 && right != 0 ? 1 : 0
            case "|": result = left != 0 || right != 0 ? 1 : 0
            default: return nil
            }
            return Value.finite(result)
        }

        private static func function(_ name: String, _ arguments: [Value], assignedFormula: Bool, now: Date,
                                     cancellation: () throws -> Void) throws -> Value {
            if arguments.isEmpty {
                switch name {
                case "PI": return .scalar(.pi)
                case "E": return .scalar(exp(1.0))
                case "MISS": return .scalar(nil)
                default: break
                }
            }
            if let date = try SessionDateFunctions.evaluate(name, arguments, now: now, cancellation: cancellation) { return date }
            guard let first = arguments.first else { throw SigmaError.invalid("У функции \(name) нет аргумента.") }
            if let statistic = ColumnStatistic.rowStatistic(name) {
                return try rowStatistic(statistic, arguments, cancellation: cancellation)
            }
            if name == "IF" || name == "ANY" {
                guard arguments.count >= 2 else { throw SigmaError.invalid("Укажите условия и значения для \(name).") }
                return try logical(name, arguments, cancellation: cancellation)
            }
            if let text = try SessionTextFunctions.evaluate(name, arguments, cancellation: cancellation) { return text }
            if ["PERC", "PERCENTILE", "GMEAN", "NSCORES", "NSCORE"].contains(name) {
                let percentile = name == "PERC" || name == "PERCENTILE"
                guard arguments.count == (percentile ? 2 : 1), !first.isScalar, first.kind == .numeric else {
                    throw SigmaError.invalid("Для \(name) укажите числовой столбец" + (percentile ? " и вероятность." : "."))
                }
                if name == "NSCORES" || name == "NSCORE" {
                    let ranks = try RankTests.worksheetRanks(first.cells[...], cancellation: cancellation)
                    let n = Double(ranks.reduce(0) { $0 + ($1 == .missing ? 0 : 1) })
                    return Value(cells: ranks, kind: .numeric, isScalar: false).map {
                        Statistics.normalQuantile(($0 - 0.375) / (n + 0.25))
                    }
                }
                let data = first.cells.compactMap(\.number)
                if percentile {
                    let probabilities = arguments[1]
                    try Value.require([probabilities])
                    let sorted = data.sorted()
                    return try Value.rows([probabilities], kind: .numeric, cancellation: cancellation) { row in
                        guard let p = row[0].number, !sorted.isEmpty else { return .missing }
                        guard (0...1).contains(p) else {
                            if assignedFormula { return .missing }
                            throw SigmaError.invalid("Вероятность должна быть в пределах от 0 до 1.")
                        }
                        return .number(Statistics.empiricalPercentile(p, in: sorted))
                    }
                }
                guard !data.isEmpty else { return .scalar(nil) }
                guard data.allSatisfy({ $0 > 0 }) else {
                    if assignedFormula { return .scalar(nil) }
                    throw SigmaError.invalid("Для геометрического среднего все значения должны быть положительными.")
                }
                return .scalar(Value.finite(exp(try Statistics.center(data.map(log)))))
            }
            if name == "PARS" || name == "PARP" {
                guard arguments.count == 1, !first.isScalar, first.kind == .numeric else {
                    throw SigmaError.invalid("Для \(name) укажите один числовой столбец.")
                }
                let product = name == "PARP"
                var accumulated: Double = product ? 1 : 0
                return try Value.rows(arguments, kind: .numeric, cancellation: cancellation) { row in
                    guard let value = row[0].number else { return .missing }
                    accumulated = product ? accumulated * value : accumulated + value
                    return Value.number(Value.finite(accumulated))
                }
            }
            if name == "LAG" || name == "DIFFERENCES" {
                let lag = arguments.count == 2 ? arguments[1] : .scalar(1)
                guard !first.isScalar, arguments.count <= 2, lag.kind == .numeric, lag.isScalar,
                      name == "LAG" || first.kind == .numeric else {
                    throw SigmaError.invalid("Для \(name) укажите ряд и, при необходимости, целый лаг.")
                }
                guard let number = lag.scalarCell?.number, let count = Int(exactly: number),
                      count > 0, count < first.cells.count else {
                    if assignedFormula {
                        return Value(cells: Array(repeating: .missing, count: first.cells.count), kind: first.kind,
                                     isScalar: false, dateDisplay: first.dateDisplay)
                    }
                    throw SigmaError.invalid("Лаг должен быть положительным и меньше длины ряда.")
                }
                let source = Column(id: "", name: "", kind: first.kind, values: first.cells,
                                    storedRowCount: first.cells.count, dateDisplay: first.dateDisplay)
                let result = try name == "LAG" ? SeriesTransforms.lag(source, by: count)
                    : SeriesTransforms.differences(source, by: count, cancellation: cancellation)
                return Value(cells: result.values, kind: result.kind, isScalar: false, dateDisplay: result.dateDisplay)
            }
            if ["COUNT", "N", "NMISS"].contains(name), arguments.count == 1 {
                let total = first.cells.count
                let present = first.cells.filter { $0 != .missing }.count
                return .scalar(Double(name == "COUNT" ? total : (name == "N" ? present : total - present)))
            }
            try Value.requireNumeric(arguments)
            if ["FACTORIAL", "COMBINATIONS", "PERMUTATIONS"].contains(name) {
                let factorial = name == "FACTORIAL", combinations = name == "COMBINATIONS"
                guard arguments.count == (factorial ? 1 : 2) else {
                    throw SigmaError.invalid("Проверьте число аргументов \(name).")
                }
                try Value.require(arguments)
                return try Value.rows(arguments, kind: .numeric, cancellation: cancellation) { cells in
                    guard let n = cells[0].number, let k = cells.last?.number,
                          n.rounded() == n, k.rounded() == k, n >= (factorial ? 0 : 1), k >= 0, k <= n else {
                        if assignedFormula { return .missing }
                        throw SigmaError.invalid("Для \(name) нужны целые числа без пропусков в допустимом диапазоне.")
                    }
                    let count = combinations ? min(k, n - k) : k
                    // For combinations each factor is at least 2 when count <= n/2.
                    // For ordered selections the product is at least count factorial.
                    guard count <= (combinations ? 1023 : 170) else { return .missing }
                    var result = 1.0
                    for index in 0..<Int(count) {
                        let numerator = n - Double(index)
                        let divisor = combinations ? Double(index + 1) : 1
                        if combinations, result <= 0x1p53, let factor = UInt64(exactly: numerator) {
                            let full = UInt64(result).multipliedFullWidth(by: factor)
                            let denominator = UInt64(index + 1)
                            if full.high < denominator {
                                result = Double(denominator.dividingFullWidth(full).quotient)
                                continue
                            }
                        }
                        let product = result * numerator
                        result = product.isFinite ? product / divisor : (result / divisor) * numerator
                        if !result.isFinite { return .missing }
                    }
                    return .number(result.rounded())
                }
            }
            if name == "IGAMMA" {
                guard arguments.count == 2 else { throw SigmaError.invalid("Укажите верхний предел и форму для IGAMMA.") }
                try Value.require(arguments)
                return try Value.rows(arguments, kind: .numeric, cancellation: cancellation) { cells in
                    guard let limit = cells[0].number, let shape = cells[1].number else { return .missing }
                    return Value.number(Value.finite(try ChiSquare.lowerIncompleteGamma(limit, shape: shape)))
                }
            }
            if name == "FTC" || name == "FTP" {
                guard arguments.count == (name == "FTC" ? 1 : 2) else {
                    throw SigmaError.invalid("Проверьте количество аргументов функции \(name).")
                }
                try Value.require(arguments)
                return try Value.rows(arguments, kind: .numeric, cancellation: cancellation) { cells in
                    guard let n = cells[0].number, n >= 0, n.rounded() == n else { return .missing }
                    if name == "FTC" { return .number((sqrt(n) + sqrt(n + 1)) / 2) }
                    guard let x = cells[1].number, n > 0, x >= 0, x <= n, x.rounded() == x else { return .missing }
                    let failures = n - x
                    let lower = atan2(sqrt(x), sqrt(failures + 1))
                    let upper = atan2(sqrt(x + 1), sqrt(failures))
                    return .number((lower + upper) / 2)
                }
            }
            if name == "MOD", arguments.count == 2 {
                return try Value.rows(arguments, kind: .numeric, cancellation: cancellation) { cells in
                    guard let left = cells[0].number, let right = cells[1].number, right != 0 else { return .missing }
                    return Value.number(Value.finite(left - right * floor(left / right)))
                }
            }
            if ["CEIL", "CEILING", "FLOOR", "ROUND"].contains(name) {
                guard arguments.count <= 2 else { throw SigmaError.invalid("Проверьте количество аргументов функции \(name).") }
                let precision = arguments.count == 2 ? arguments[1] : .scalar(0)
                guard let digits = precision.scalarCell?.number, (-308...308).contains(digits), Int(exactly: digits) != nil else {
                    if assignedFormula, precision.isScalar { return first.map { _ in .nan } }
                    throw SigmaError.invalid("Число разрядов должно быть целой константой от −308 до 308.")
                }
                let scale = pow(10, digits)
                return first.map { number in
                    let scaled = number * scale
                    guard scaled.isFinite else { return number }
                    switch name {
                    case "CEIL", "CEILING": return ceil(scaled) / scale
                    case "FLOOR": return floor(scaled) / scale
                    default: return scaled.rounded() / scale
                    }
                }
            }
            guard arguments.count == 1 else { throw SigmaError.invalid("Проверьте количество аргументов функции \(name).") }
            switch name {
            case "SORT":
                guard !first.isScalar, first.kind == .numeric else { throw SigmaError.invalid("Для SORT укажите числовой столбец.") }
                try cancellation()
                let sorted = first.cells.sorted { ($0.number ?? .infinity) < ($1.number ?? .infinity) }
                try cancellation()
                return Value(cells: sorted, kind: .numeric, isScalar: false)
            case "RANK":
                guard !first.isScalar, first.kind == .numeric else { throw SigmaError.invalid("Для RANK укажите числовой столбец.") }
                return Value(cells: try RankTests.worksheetRanks(first.cells[...], cancellation: cancellation), kind: .numeric, isScalar: false)
            case "ABS": return first.map(abs)
            case "GAMMA": return first.map(tgamma)
            case "LNGAMMA": return first.map { $0 > 0 ? lgamma($0) : .nan }
            case "SQRT": return first.map(sqrt)
            case "EXP": return first.map(exp)
            case "LN", "LOGE": return first.map(log)
            case "LOGTEN", "LOG10": return first.map(log10)
            case "ANTILOG": return first.map { pow(10, $0) }
            case "SIGN": return first.map { $0 == 0 ? 0 : ($0 < 0 ? -1 : 1) }
            case "ACOS": return first.map(acos)
            case "ACSH": return first.map(acosh)
            case "ASIN": return first.map(asin)
            case "ASNH": return first.map(asinh)
            case "ATAN": return first.map(atan)
            case "ATNH": return first.map(atanh)
            case "COSH": return first.map(cosh)
            case "DEGREES": return first.map { $0 * (180 / Double.pi) }
            case "RADIANS": return first.map { $0 * (Double.pi / 180) }
            case "SINH": return first.map(sinh)
            case "TANH": return first.map(tanh)
            case "SIN": return first.map(sin)
            case "COS": return first.map(cos)
            case "TAN": return first.map(tan)
            default: return .scalar(try statistic(name, first.values))
            }
        }

        private static func logical(_ name: String, _ arguments: [Value], cancellation: () throws -> Void) throws -> Value {
            if name == "ANY" {
                let first = arguments[0]
                let choices = arguments.dropFirst()
                try Value.require(arguments, kind: first.kind)
                guard choices.allSatisfy(\.isScalar) else {
                    throw SigmaError.invalid("В ANY после первого аргумента укажите отдельные значения.")
                }
                let matching = Set(choices.compactMap(\.scalarCell))
                return try Value.rows([first], kind: .numeric, cancellation: cancellation) { cells in
                    .number(matching.contains(cells[0]) ? 1 : 0)
                }
            }
            let tests = stride(from: 0, to: arguments.count - 1, by: 2)
            let kind = arguments[1].kind
            try Value.require(tests.map { arguments[$0] })
            try Value.require(tests.map { arguments[$0 + 1] }, kind: kind)
            let hasDefault = !arguments.count.isMultiple(of: 2)
            if hasDefault { try Value.require(Array(arguments.suffix(1)), kind: kind) }
            return try Value.rows(arguments, kind: kind, dateDisplay: arguments[1].dateDisplay, cancellation: cancellation) { cells in
                for index in tests where cells[index].number.map({ $0 != 0 }) == true {
                    return cells[index + 1]
                }
                return hasDefault ? cells[cells.count - 1] : .missing
            }
        }
    }
}
