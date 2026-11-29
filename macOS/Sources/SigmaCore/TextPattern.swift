import Foundation

enum TextPattern {
    static func values(_ rows: ArraySlice<Substring>, sheet: Worksheet, cancellation: () throws -> Void) throws -> [Cell] {
        let invalid = SigmaError.invalid("Проверьте текст в двойных кавычках, константы и повторы команды TSET.")
        var output: [Cell] = []
        for raw in rows {
            try cancellation()
            var input = raw
            func skipSpaces() { input = input.drop(while: { $0.isWhitespace }) }
            func word() -> Substring {
                input.prefix { $0.isASCII && ($0.isLetter || $0.isNumber) }
            }
            func factor(_ token: Substring) throws -> Int {
                let value: Int?
                if let id = try SessionCalculator.constantID(.init(value: String(token))) {
                    value = sheet.constants?[id]?.value.flatMap(Int.init(exactly:))
                } else { value = Int(token) }
                guard let value, (1...WorkbookReading.maxCells).contains(value) else { throw invalid }
                return value
            }
            func cell() throws -> Cell {
                if input.first == "\"" {
                    input.removeFirst()
                    var text = ""
                    while let mark = input.firstIndex(of: "\"") {
                        text += input[..<mark]
                        input = input[input.index(after: mark)...]
                        if input.first != "\"" { return text.isEmpty ? .missing : .text(text) }
                        text.append(input.removeFirst())
                    }
                    throw invalid
                }
                let token = word()
                guard let id = try SessionCalculator.constantID(.init(value: String(token))),
                      let constant = sheet.constants?[id], constant.text != nil else { throw invalid }
                input = input.dropFirst(token.count)
                return constant.cell
            }
            skipSpaces()
            if input.trimmingCharacters(in: .whitespaces).uppercased() == "END" ||
                input.trimmingCharacters(in: .whitespaces).uppercased() == "END." { break }
            while !input.isEmpty, input.first != "#" {
                try cancellation()
                let token = word()
                let rest = input.dropFirst(token.count)
                if rest.first == "(" {
                    let cycles = try token.isEmpty ? 1 : factor(token)
                    input = rest.dropFirst()
                    var group: [Cell] = []
                    skipSpaces()
                    while !input.isEmpty, input.first != ")" {
                        guard group.count < WorkbookReading.maxCells else { throw invalid }
                        group.append(try cell())
                        skipSpaces()
                    }
                    guard !group.isEmpty, input.first == ")" else { throw invalid }
                    input.removeFirst()
                    let suffix = word()
                    let each = try suffix.isEmpty ? 1 : factor(suffix)
                    input = input.dropFirst(suffix.count)
                    guard group.count <= (WorkbookReading.maxCells - output.count) / cycles / each else { throw invalid }
                    for _ in 0..<cycles {
                        try cancellation()
                        for value in group { output.append(contentsOf: repeatElement(value, count: each)) }
                    }
                } else {
                    guard output.count < WorkbookReading.maxCells else { throw invalid }
                    output.append(try cell())
                }
                skipSpaces()
            }
        }
        return output
    }
}
