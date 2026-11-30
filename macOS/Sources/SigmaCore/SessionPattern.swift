import Foundation

enum SessionPattern {
    static func values(_ rows: ArraySlice<Substring>, sheet: Worksheet, text: Bool, decimalComma: Bool, limit: Int?, cancellation: () throws -> Void) throws -> [Cell] {
        let invalid = SigmaError.invalid(text ? "Проверьте текст в двойных кавычках, константы и повторы команды TSET."
                                             : "Проверьте числа, диапазон, шаг и повторы команды SET.")
        var output: [Cell] = []
        for raw in rows {
            try cancellation()
            var input = raw
            func skipSpaces() { input = input.drop(while: { $0.isWhitespace || (!text && !decimalComma && $0 == ",") }) }
            func word() -> Substring {
                input.prefix { $0.isASCII && ($0.isLetter || $0.isNumber) }
            }
            func factor(_ token: Substring) throws -> Int {
                let value: Int?
                if let id = try SessionCalculator.constantID(.init(value: String(token))) {
                    value = sheet.resolvedConstant(id)?.value.flatMap(Int.init(exactly:))
                } else { value = Int(token) }
                guard let value, (1...WorkbookReading.maxCells).contains(value) else { throw invalid }
                return value
            }
            func textCell() throws -> Cell {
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
                      let constant = sheet.resolvedConstant(id), constant.text != nil else { throw invalid }
                input = input.dropFirst(token.count)
                return constant.cell
            }
            func appendItem(to cells: inout [Cell]) throws {
                guard cells.count < WorkbookReading.maxCells else { throw invalid }
                if text { cells.append(try textCell()); return }
                let item = input.prefix { !$0.isWhitespace && $0 != ")" && $0 != "#" && (decimalComma || $0 != ",") }
                guard !item.isEmpty else { throw invalid }
                input = input.dropFirst(item.count)
                if item == "*" { cells.append(.missing); return }
                func number(_ token: Substring) throws -> Double {
                    if let id = try SessionCalculator.constantID(.init(value: String(token))) {
                        guard let value = sheet.resolvedConstant(id)?.value else { throw invalid }
                        return value
                    }
                    let normalized = decimalComma ? token.replacingOccurrences(of: ",", with: ".") : String(token)
                    guard let value = Double(normalized), value.isFinite else { throw invalid }
                    return value
                }
                if let span = item.uppercased().wholeMatch(of: #/(K[0-9]+)-(K[0-9]+)/#),
                   let first = try SessionCalculator.constantID(.init(value: String(span.1))),
                   let last = try SessionCalculator.constantID(.init(value: String(span.2))) {
                    for id in stride(from: first, through: last, by: first <= last ? 1 : -1) {
                        guard cells.count < WorkbookReading.maxCells, let value = sheet.resolvedConstant(id), value.text == nil else { throw invalid }
                        cells.append(value.cell)
                    }
                    return
                }
                let range = item.split(separator: ":", omittingEmptySubsequences: false)
                let first = try number(range[0])
                if range.count == 1 { cells.append(.number(first)); return }
                guard range.count == 2 else { throw invalid }
                let end = range[1].split(separator: "/", omittingEmptySubsequences: false)
                guard end.count <= 2 else { throw invalid }
                let last = try number(end[0])
                let step = try end.count == 2 ? number(end[1]) : (last >= first ? 1.0 : -1.0)
                guard step != 0 else { throw invalid }
                let distance = (last - first) / step
                let nearest = distance.rounded()
                let reachesEnd = abs(nearest - distance) <= 4 * distance.ulp && (nearest > 0 || first == last)
                guard distance >= 0, let steps = Int(exactly: reachesEnd ? nearest : floor(distance)),
                      steps < WorkbookReading.maxCells - cells.count else { throw invalid }
                for index in 0...steps {
                    if index.isMultiple(of: 1024) { try cancellation() }
                    cells.append(.number(reachesEnd && index == steps ? last : first.addingProduct(Double(index), step)))
                }
            }
            skipSpaces()
            if input.trimmingCharacters(in: .whitespaces).uppercased() == "END" ||
                input.trimmingCharacters(in: .whitespaces).uppercased() == "END." { break }
            while !input.isEmpty, input.first != "#" {
                if let limit, output.count >= limit { return Array(output.prefix(limit)) }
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
                        try appendItem(to: &group)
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
                    try appendItem(to: &output)
                }
                skipSpaces()
            }
        }
        return limit.map { Array(output.prefix($0)) } ?? output
    }
}
