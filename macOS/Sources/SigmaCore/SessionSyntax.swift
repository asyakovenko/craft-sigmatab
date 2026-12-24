import Foundation

enum SessionSyntax {
    struct Token: Codable, Equatable, Sendable {
        var value: String
        var quoted = false
        var quotedTextValue = false

        var number: Double? { quoted ? nil : Double(value) }
        var text: String {
            if quotedTextValue { return "\"" + value.replacingOccurrences(of: "\"", with: "\"\"") + "\"" }
            return quoted ? "'\(value.replacingOccurrences(of: "'", with: "''"))'" : value }
    }

    enum Ending: String { case newline = "", subcommand = ";", period = "." }

    struct Line {
        let number: Int
        let tokens: [Token]
        let ending: Ending
        var assignment: String? = nil

        var text: String {
            if let assignment { return "\(verb) \(assignment)" + ending.rawValue }
            return tokens.map(\.text).joined(separator: " ") + ending.rawValue
        }
        var verb: String { tokens.first?.value.uppercased() ?? "" }
    }

    struct Command {
        let main: Line
        var subcommands: [Line] = []
        // Session defaults do not become explicit subcommands in replay text.
        var sessionBrief: Int?

        var text: String { ([main] + subcommands).map(\.text).joined(separator: "\n") }
    }

    static func read(_ raw: Substring, number: Int, modelOperators: String? = nil) throws -> Line {
        var input = raw.trimmingCharacters(in: .whitespaces)
        for prompt in ["MTB >", "SUBC >"] where input.uppercased().hasPrefix(prompt) {
            input = String(input.dropFirst(prompt.count)).trimmingCharacters(in: .whitespaces)
            break
        }
        if input.uppercased().hasPrefix("FORMAT(") { input.insert(" ", at: input.index(input.startIndex, offsetBy: 6)) }
        if let verb = ["LPLOT", "LPLO", "CONTOURPLOT", "CONT", "PLTX", "SURFACEPLOT", "SURF"].first(where: { input.uppercased().hasPrefix($0 + "(") }) {
            input.insert(" ", at: input.index(input.startIndex, offsetBy: verb.count))
        }
        let wordLength = input.prefix { !$0.isWhitespace }.count
        let command = input.prefix(wordLength).uppercased()
        let recode = command == "CODE"
        let takesCommas = recode || ["OPTDES", "OPTD", "SORT", "BY", "DESCENDING", "INDICATOR", "DISCRIMINANT", "DISC", "CA", "MCA", "AXES", "REFERENCE", "REFE", "LEVELS", "NAMES", "NESTED", "NEST", "LAYOUT", "LAYO", "INTERACTIONS", "INTE"].contains(command)
        let formulaTerms = ["MGAGE", "MGAG", "VARPART", "VARP", "ANOVA", "ANOV"].contains(command)
        let isMarginal = ["MARGPLOT", "MARG"].contains(command)
        // Preserve previously accepted unquoted column names containing '*'.
        let separatedMarginal = modelOperators == nil && isMarginal && {
            guard let line = try? read(raw, number: number, modelOperators: ""), line.tokens.count == 4 else { return false }
            return !line.tokens[2].quoted && line.tokens[2].value == "*"
        }()
        let modelCharacters = modelOperators ?? (["MANOVA", "MANO"].contains(command) ? "=*()|!-/" : ["CENTER", "CENT"].contains(command) ? "," : formulaTerms ? "=*()|!-" : ["MEANS", "MEAN"].contains(command) ? "*()" : ["TERMS", "TERM", "MIXMODEL", "MIXM", "FACMODEL", "FACM", "RESMODEL", "RESM"].contains(command) ? "*"
            : ["NESTED", "NEST"].contains(command) ? "=()"
            : ["STACK", "STAC", "UNSTACK", "UNST"].contains(command) ? "()"
            : recode ? "():"
            : command == "TEST" ? "*/"
            : ["ROBUST", "ROBU", "OAPREDICT", "OAPR", "MIXREG", "MIXR", "LREGRESSION", "LREG", "PLS", "OLOGISTIC", "OLOG", "NLOGISTIC", "NLOG"].contains(command) ? "=*"
            : isMarginal && !separatedMarginal ? "*"
            : ["PLOT", "NPLOT", "NPLO", "BUBBLEPLOT", "BUBB", "WAFERPLOT", "WAFE", "WAFER", "LPLOT", "LPLO", "CONTOURPLOT", "CONT", "PLTX", "SURFACEPLOT", "SURF", "CHART", "INTPLOT", "INTP", "BOXPLOT", "BOXP", "INDPLOT", "INDP", "MATRIXPLOT", "MATR", "PIECHART", "PIEC", "DOTPLOT", "DOTP"].contains(command) ? "*()"
            : ["PROBIT", "PROB"].contains(command) ? "=" : "")
        if ["LET", "FORM", "FORMULA", "EXPECTATION", "EXPE"].contains(command), input.count > wordLength {
            var quote: Character?
            var body = input.dropFirst(wordLength).prefix { character in
                if character == quote { quote = nil }
                else if quote == nil, character == "'" || character == "\"" { quote = character }
                return quote != nil || character != "#"
            }.trimmingCharacters(in: .whitespaces)
            let ending = body.last.flatMap { Ending(rawValue: String($0)) } ?? .newline
            if ending != .newline {
                body.removeLast()
                body = body.trimmingCharacters(in: .whitespaces)
            }
            return Line(number: number, tokens: [Token(value: command)], ending: ending, assignment: body)
        }
        var tokens: [Token] = []
        var word = ""
        var position = input.startIndex
        while position < input.endIndex {
            let char = input[position]
            if char == "#" { break }
            if modelCharacters.contains(char) {
                if !word.isEmpty { tokens.append(Token(value: word)); word = "" }
                tokens.append(Token(value: String(char)))
                input.formIndex(after: &position)
                continue
            }
            if char.isWhitespace || (takesCommas && char == ",") {
                if !word.isEmpty {
                    tokens.append(Token(value: word))
                    word = ""
                }
                input.formIndex(after: &position)
                continue
            }
            if char == "'" || char == "\"" {
                if command == "NAME", !word.isEmpty { tokens.append(Token(value: word)); word = "" }
                guard word.isEmpty else { throw SigmaError.invalid("Перед именем в кавычках нужен пробел.") }
                var name = ""
                var closed = false
                input.formIndex(after: &position)
                while position < input.endIndex {
                    let current = input[position]
                    input.formIndex(after: &position)
                    if current == char {
                        if position < input.endIndex, input[position] == char {
                            name.append(char)
                            input.formIndex(after: &position)
                        } else {
                            closed = true
                            break
                        }
                    } else {
                        name.append(current)
                    }
                }
                guard closed else { throw SigmaError.invalid("Закройте кавычки в имени столбца.") }
                let allowed = (takesCommas ? "#.;," : "#.;") + modelCharacters
                if position < input.endIndex, !input[position].isWhitespace, !allowed.contains(input[position]) {
                    throw SigmaError.invalid("После имени в кавычках нужен пробел или знак окончания команды.")
                }
                let textLiteral = recode || ["LFVALUE", "LFVA", "LFPERCENT", "LFPE", "PCATEGORICAL", "PCAT", "VALUES", "VALU", "NOVALUES", "SYMBOL", "SYMB", "BRANCH", "BRAN", "SUBBRANCH", "SUBB", "WHERE", "AXLABEL", "AXLA"].contains(command)
                tokens.append(Token(value: name, quoted: true, quotedTextValue: textLiteral && char == "\""))
                continue
            }
            word.append(char)
            input.formIndex(after: &position)
        }
        if !word.isEmpty { tokens.append(Token(value: word)) }
        var ending = Ending.newline
        if var last = tokens.last, !last.quoted, let final = last.value.last,
           !(command == "CD" && tokens.count == 2 && (last.value == "." || last.value == "..")),
           let period = Ending(rawValue: String(final)) {
            tokens.removeLast()
            last.value.removeLast()
            if !last.value.isEmpty { tokens.append(last) }
            ending = period
        }
        if tokens.contains(where: { !$0.quoted && $0.value.contains(";") }) {
            throw SigmaError.invalid("Каждая команда или подкоманда занимает отдельную строку.")
        }
        return Line(number: number, tokens: tokens, ending: ending)
    }
}
