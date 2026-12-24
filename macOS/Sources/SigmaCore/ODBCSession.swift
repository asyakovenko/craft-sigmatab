import Foundation

enum ODBCSession {
    enum Target {
        case named(String, user: String, password: String)
        case attributes([(String, String)], file: URL?, driver: String?)

        func validate() throws {
            let values: [String]
            switch self {
            case .named(let name, let user, let password): values = [name, user, password]
            case .attributes(let attributes, _, _): values = attributes.map(\.1)
            }
            guard values.allSatisfy({ !$0.utf8.contains(0) }) else {
                throw SigmaError.invalid("Недопустимый параметр соединения ODBC.")
            }
        }
    }

    struct Connection {
        let target: Target
        let replaySource: String

        init(_ text: String, relativeTo directory: URL?) throws {
            var attributes = try ODBCSession.attributes(text)
            let keys = attributes.map(\.0)
            guard Set(keys).count == keys.count, Set(keys).isDisjoint(with: ["SAVEFILE", "DRIVER64", "SETUP", "SETUP64"]) else {
                throw SigmaError.invalid("Проверьте повторяющиеся и недопустимые параметры CONNECT.")
            }
            let locators = ["DSN", "FILEDSN", "DRIVER"]
            guard keys.filter(locators.contains).count == 1,
                  let locator = attributes.first(where: { locators.contains($0.0) }), !locator.1.isEmpty else {
                throw SigmaError.invalid("В CONNECT укажите один источник DSN, FILEDSN или DRIVER.")
            }
            var replayValue = locator.1
            if locator.0 == "DSN", Set(keys).isSubset(of: ["DSN", "UID", "PWD"]) {
                target = .named(locator.1, user: attributes.first { $0.0 == "UID" }?.1 ?? "",
                                password: attributes.first { $0.0 == "PWD" }?.1 ?? "")
            } else if locator.0 == "FILEDSN" {
                let path = locator.1
                let base = directory.map { URL(fileURLWithPath: $0.path, isDirectory: true) }
                let url = URL(fileURLWithPath: path, relativeTo: base).standardizedFileURL
                guard url.pathExtension.lowercased() == "dsn",
                      try url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else {
                    throw SigmaError.invalid("В FILEDSN укажите обычный файл .dsn.")
                }
                replayValue = url.path
                attributes.removeAll { $0.0 == "FILEDSN" }
                attributes.insert(("FILEDSN", url.path), at: 0)
                target = .attributes(attributes, file: url, driver: nil)
            } else {
                target = .attributes(attributes, file: nil, driver: locator.0 == "DRIVER" ? locator.1 : nil)
            }
            replaySource = ODBCSession.connectionAttribute(locator.0, replayValue)
        }
    }

    static func connectionAttribute(_ key: String, _ value: String) -> String {
        if key == "FILEDSN" || value.contains(where: { ";{}".contains($0) })
            || value != value.trimmingCharacters(in: .whitespacesAndNewlines) {
            return "\(key)={\(value.replacingOccurrences(of: "}", with: "}}"))};"
        }
        return "\(key)=\(value);"
    }

    private static func attributes(_ text: String) throws -> [(String, String)] {
        let invalid = SigmaError.invalid("Проверьте запись параметров ODBC в CONNECT.")
        guard !text.utf8.contains(0) else { throw invalid }
        var rest = text[...]
        var output: [(String, String)] = []
        while !rest.isEmpty {
            rest = rest.drop(while: { $0 == ";" || $0.isWhitespace })
            guard !rest.isEmpty else { break }
            let key = rest.prefix { $0 != "=" && $0 != ";" }.trimmingCharacters(in: .whitespaces)
            rest = rest.drop(while: { $0 != "=" && $0 != ";" })
            guard rest.first == "=", key.wholeMatch(of: #/[A-Za-z][A-Za-z_0-9 ]*/#) != nil else { throw invalid }
            rest = rest.dropFirst().drop(while: { $0 == " " || $0 == "\t" })
            var value = ""
            if rest.first == "{" {
                rest = rest.dropFirst()
                var closed = false
                while let first = rest.popFirst() {
                    if first == "}" {
                        if rest.first == "}" { rest = rest.dropFirst() }
                        else { closed = true; break }
                    }
                    value.append(first)
                }
                rest = rest.drop(while: \.isWhitespace)
                guard closed, rest.first == ";" || rest.isEmpty else { throw invalid }
            } else {
                let plain = rest.prefix { $0 != ";" }
                value = plain.trimmingCharacters(in: .whitespacesAndNewlines)
                rest = rest.dropFirst(plain.count)
            }
            output.append((key.uppercased(), value))
        }
        return output
    }

    static func continuesQuotedAttribute(_ input: Substring) -> Bool {
        let trimmed = input.trimmingCharacters(in: .whitespaces)
        let line = trimmed.uppercased().hasPrefix("SUBC >")
            ? String(trimmed.dropFirst(6)).trimmingCharacters(in: .whitespaces) : trimmed
        let pieces = line.split(maxSplits: 1, whereSeparator: \.isWhitespace)
        guard pieces.count == 2, ["CONNECT", "CONN", "SQLSTRING", "SQLS"].contains(pieces[0].uppercased()),
              let quote = pieces[1].first, quote == "\"" || quote == "'" else { return false }
        let quoted = pieces[1].dropFirst()
        var index = quoted.startIndex
        while index < quoted.endIndex {
            let character = quoted[index]
            quoted.formIndex(after: &index)
            guard character == quote else { continue }
            if index < quoted.endIndex, quoted[index] == quote { quoted.formIndex(after: &index) }
            else { return false }
        }
        return true
    }

    static func validateQuery(_ query: String) throws {
        let invalid = SigmaError.invalid("В SQLSTRING укажите один запрос SELECT, при необходимости с WITH.")
        guard !query.utf8.contains(0), query.utf16.count <= 16_384 else { throw invalid }
        let syntax = try NSRegularExpression(pattern: #"--[^\r\n]*|/\*[\s\S]*?\*/|'(?:''|[^'])*'|"(?:""|[^"])*"|\x60(?:\x60\x60|[^\x60])*\x60|\[(?:\]\]|[^\]])*\]|[A-Za-z_][A-Za-z_0-9$]*|[^\s]"#)
        let tokens = syntax.matches(in: query, range: NSRange(query.startIndex..., in: query)).compactMap { match -> String? in
            guard let range = Range(match.range, in: query) else { return nil }
            let token = query[range]
            if token.hasPrefix("--") || (token.hasPrefix("/*") && !token.hasPrefix("/*!")) { return nil }
            return token.uppercased()
        }
        guard let first = tokens.first, first == "SELECT" || first == "WITH" else { throw invalid }
        let body = tokens.last == ";" ? tokens.dropLast() : tokens[...]
        let forbidden: Set<String> = [";", "'", "\"", String(UnicodeScalar(96)), "[", "INTO", "INSERT", "UPDATE", "DELETE",
                                      "MERGE", "CREATE", "ALTER", "DROP", "TRUNCATE", "EXEC", "EXECUTE", "CALL",
                                      "COPY", "ATTACH", "DETACH", "INSTALL", "LOAD"]
        guard body.contains("SELECT"), forbidden.isDisjoint(with: body),
              !body.contains(where: { $0.hasPrefix("/*!") }) else { throw invalid }
    }
}
