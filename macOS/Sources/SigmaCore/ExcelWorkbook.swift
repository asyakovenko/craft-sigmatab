import Foundation

public struct ExcelWorkbook: Identifiable, Sendable {
    public struct Sheet: Identifiable, Sendable {
        public let id: Int
        public let name: String
        public let lastRow: Int
        public let columnCount: Int
        public let suggestsHeaders: Bool
    }

    public struct Selection: Identifiable, Sendable {
        public let id: Int
        public let name: String
        public var lastRow: Int
        public let columnCount: Int
        public var imported = true
        public var firstRow = 1
        public var hasHeaders: Bool
        public var omittedColumns: Set<Int> = []
        public var columnTypes: [Int: Column.Kind] = [:]

        public init(_ sheet: Sheet) {
            id = sheet.id
            name = sheet.name
            lastRow = sheet.lastRow
            columnCount = sheet.columnCount
            hasHeaders = sheet.suggestsHeaders
        }
    }

    private struct Address: Sendable {
        let row: Int
        let column: Int
    }

    private struct Source: Sendable {
        let sheet: Sheet
        let columns: [Int: [Int: Value]]
        let formulas: [Address]
        let uncached: [Address]
        let errors: [Address]
    }

    private enum Format: Equatable, Sendable {
        case number, percent, date(Column.DateDisplay), text
    }

    private enum Value: Sendable {
        case number(Double, Format), text(String), missing, storedBlank(Format)

        var text: String? {
            switch self {
            case .number(let value, .date(let display)): WorksheetDates.format(value, as: display) ?? String(value)
            case .number(let value, _): String(value)
            case .text(let value): value
            case .missing, .storedBlank: nil
            }
        }
    }

    private struct Relationship {
        let role: String
        let target: String
        let external: Bool
    }

    public let id = UUID()
    public let name: String
    private let sources: [Source]
    private let packageWarnings: [String]
    public var sheets: [Sheet] { sources.map(\.sheet) }

    public func columnName(sheetID: Int, row: Int, column: Int) -> String? {
        sources.first(where: { $0.sheet.id == sheetID })?.columns[column]?[row]?.text
    }

    private static let malformed = SigmaError.invalid("Повреждённая или неподдерживаемая книга Excel XLSX.")

    public init(data: Data, name: String) throws {
        self.name = name
        let zip = try WorkbookReading.Zip(data, malformed: Self.malformed)
        let package = try Self.relationships(zip.contents(at: "_rels/.rels"))
        guard let book = try Self.part("officeDocument", in: package, owner: "") else { throw Self.malformed }
        let file = book.split(separator: "/").last.map(String.init) ?? book
        let folder = book.dropLast(file.count)
        let relationships = try Self.relationships(zip.contents(at: folder + "_rels/" + file + ".rels"))
        let table = try Self.part("sharedStrings", in: relationships, owner: book)
            .map { try Self.strings(zip.contents(at: $0)) } ?? []
        let formats = try Self.part("styles", in: relationships, owner: book)
            .map { try Self.formats(zip.contents(at: $0)) } ?? []
        var date1904 = false
        var sheetParts: [(String, String)] = []
        try ExcelXML.read(zip.contents(at: book), root: "workbook", start: { path, attributes in
            if path == ["workbook", "workbookPr"] {
                date1904 = ["1", "true"].contains(attributes["date1904"] ?? "")
            } else if path == ["workbook", "sheets", "sheet"] {
                guard let name = attributes["name"], !name.isEmpty,
                      let key = attributes.first(where: { $0.key.hasSuffix(":id") })?.value else { throw Self.malformed }
                sheetParts.append((name, key))
            }
        })
        guard (1...WorkbookReading.maxArchiveEntries).contains(sheetParts.count),
              Set(sheetParts.map { $0.0.lowercased() }).count == sheetParts.count else { throw Self.malformed }
        var loaded: [Source] = [], warnings: [String] = []
        var worksheetPaths = Set<String>()
        var remaining = WorkbookReading.maxCells
        for (id, part) in sheetParts.enumerated() {
            try Task.checkCancellation()
            guard let link = relationships[part.1], !link.external else { throw Self.malformed }
            guard link.role == "worksheet" else {
                warnings.append("\(part.0): лист Excel типа \(link.role) без табличных данных.")
                continue
            }
            let member = try Self.resolve(link.target, relativeTo: book)
            guard worksheetPaths.insert(member).inserted else { throw Self.malformed }
            let source = try Self.source(zip.contents(at: member), id: id, name: part.0, strings: table,
                                         formats: formats, date1904: date1904, remaining: &remaining)
            loaded.append(source)
        }
        guard !loaded.isEmpty else { throw SigmaError.invalid("В книге Excel нет табличных листов.") }
        sources = loaded
        packageWarnings = warnings
    }

    public func workbook(_ selections: [Selection]? = nil) throws -> Workbook {
        let options = selections ?? sheets.map(Selection.init)
        let valid = Set(sheets.map(\.id))
        guard Set(options.map(\.id)).count == options.count,
              options.allSatisfy({ valid.contains($0.id) }) else { throw Self.malformed }
        let kept = Dictionary(uniqueKeysWithValues: options.filter(\.imported).map { ($0.id, $0) })
        guard !kept.isEmpty else { throw SigmaError.invalid("Выберите хотя бы один лист Excel.") }
        var remaining = WorkbookReading.maxCells
        var warnings = packageWarnings, imported: [Worksheet] = []
        for source in sources {
            guard let option = kept[source.sheet.id] else { continue }
            let dataEnd = option.lastRow
            guard (0...source.sheet.lastRow).contains(dataEnd),
                  (1...max(1, dataEnd)).contains(option.firstRow) else {
                throw SigmaError.invalid("Проверьте границы строк листа «\(source.sheet.name)».")
            }
            let dataStart = option.firstRow + (option.hasHeaders ? 1 : 0)
            let rows = max(0, dataEnd + 1 - dataStart)
            let sourceWidth = max(1, source.sheet.columnCount)
            guard option.omittedColumns.allSatisfy({ (1...sourceWidth).contains($0) }),
                  option.columnTypes.keys.allSatisfy({ (1...sourceWidth).contains($0) }) else { throw Self.malformed }
            let included = (1...sourceWidth).filter { !option.omittedColumns.contains($0) }
            let width = included.count
            guard width > 0 else { throw SigmaError.invalid("Выберите столбцы листа «\(source.sheet.name)».") }
            guard width <= 2048, rows <= remaining / width else {
                throw SigmaError.invalid("Импорт Excel превышает лимит проекта в 1 000 000 ячеек или 2048 столбцов на лист.")
            }
            remaining -= rows * width
            var columns: [Column] = []
            var mixed = 0, incompatible = 0
            for index in included {
                try Task.checkCancellation()
                let id = "C\(columns.count + 1)"
                let values = source.columns[index] ?? [:]
                let header = option.hasHeaders ? values[option.firstRow]?.text : nil
                let name = header.flatMap { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : $0 } ?? id
                let active = values.filter { $0.key >= dataStart && $0.key <= dataEnd }
                let formats: [Format] = active.values.compactMap {
                    if case .number(_, let style) = $0 { style } else { nil }
                }
                let dates = formats.compactMap { if case .date(let display) = $0 { display } else { nil } }
                let hasText = active.values.contains { if case .text = $0 { true } else { false } }
                let displays = Set(dates)
                let hasDuration = displays.contains(.elapsedHours) || displays.contains(.elapsedMinutes)
                let durationsOnly = hasDuration && displays.allSatisfy { $0 == .elapsedHours || $0 == .elapsedMinutes }
                let mixedDates = (!dates.isEmpty && dates.count != formats.count) || (hasDuration && !durationsOnly)
                // Only consult the last stored blank if there is no value to infer a type from.
                var hint: Format?
                if !hasText, formats.isEmpty, let last = active.keys.max(), case .storedBlank(let type) = active[last] {
                    hint = type
                }
                let blankDate: Column.DateDisplay? = if case .date(let display) = hint { display } else { nil }
                let inferred: Column.Kind = hasText || mixedDates || hint == .text ? .text
                    : dates.isEmpty && blankDate == nil ? .numeric : .dateSerial
                let kind = option.columnTypes[index] ?? inferred
                if option.columnTypes[index] == nil, (!formats.isEmpty && hasText) || mixedDates { mixed += 1 }
                let commonDisplay = displays.count == 1 ? displays.first : (durationsOnly ? .elapsedHours : nil)
                let date: Column.DateDisplay? = kind == .dateSerial ? (commonDisplay ?? blankDate ?? .dateTime) : nil
                let cells = (0..<rows).map { offset -> Cell in
                    guard let value = active[dataStart + offset] else { return .missing }
                    if kind == .text { return value.text.map(Cell.text) ?? .missing }
                    switch value {
                    case .number(let value, _):
                        if let date {
                            if let valid = WorksheetDates.normalized(value, as: date) { return .number(valid) }
                        } else { return .number(value) }
                    case .text(let value):
                        let converted = date.map { WorksheetDates.editedSerial(value, display: $0) } ?? DelimitedWorkbook.number(value)
                        if let converted { return .number(converted) }
                    case .missing, .storedBlank: return .missing
                    }
                    incompatible += 1
                    return .missing
                }
                let stored = active.keys.max().map { $0 - dataStart + 1 }
                var column = Column(id: id, name: name, kind: kind, values: cells, storedRowCount: stored, dateDisplay: date)
                if kind == .numeric, formats.isEmpty ? hint == .percent : formats.allSatisfy({ $0 == .percent }) {
                    column.numericNotation = .percentage
                }
                columns.append(column)
            }
            let selected = Set(included)
            func count(_ addresses: [Address]) -> Int {
                addresses.reduce(0) { $0 + ($1.row >= dataStart && $1.row <= dataEnd && selected.contains($1.column) ? 1 : 0) }
            }
            let formulas = count(source.formulas), uncached = count(source.uncached), errors = count(source.errors)
            if formulas > 0 {
                warnings.append("\(source.sheet.name): формулы Excel (\(formulas)) импортированы как сохранённые значения, \(uncached) без сохранённого результата.")
            }
            if errors > 0 { warnings.append("\(source.sheet.name): ошибок Excel, заменённых пропусками: \(errors).") }
            if mixed > 0 { warnings.append("\(source.sheet.name): смешанные столбцы импортированы как текст (\(mixed)).") }
            if incompatible > 0 { warnings.append("\(source.sheet.name): значений вне выбранного типа столбца, заменённых пропусками: \(incompatible).") }
            imported.append(.init(id: source.sheet.id, name: source.sheet.name, rowCount: rows, columns: columns))
        }
        try Workbook.checkDimensions(imported)
        return Workbook(name: name, sheets: imported, unhandled: warnings)
    }

    private static func relationships(_ data: Data) throws -> [String: Relationship] {
        var result: [String: Relationship] = [:]
        try ExcelXML.read(data, root: "Relationships", start: { path, attributes in
            guard path == ["Relationships", "Relationship"] else { return }
            let mode = attributes["TargetMode"] ?? "Internal"
            guard mode == "Internal" || mode == "External",
                  let id = attributes["Id"], !id.isEmpty, result[id] == nil,
                  let type = attributes["Type"]?.split(separator: "/").last,
                  let target = attributes["Target"], !target.isEmpty else { throw malformed }
            result[id] = .init(role: String(type), target: target, external: mode == "External")
        })
        return result
    }

    private static func part(_ role: String, in relationships: [String: Relationship], owner: String) throws -> String? {
        let matches = relationships.values.filter { $0.role == role && !$0.external }
        guard matches.count <= 1 else { throw malformed }
        return try matches.first.map { try resolve($0.target, relativeTo: owner) }
    }

    private static func resolve(_ target: String, relativeTo owner: String) throws -> String {
        guard let target = target.removingPercentEncoding, !target.hasPrefix("//"), !target.hasSuffix("/"),
              !target.contains(where: { ":\\?#\0".contains($0) }) else { throw malformed }
        var resolved = target.hasPrefix("/") ? [] : Array(owner.split(separator: "/").dropLast())
        for part in target.split(separator: "/") {
            switch part {
            case ".": continue
            case "..":
                guard !resolved.isEmpty else { throw malformed }
                resolved.removeLast()
            default: resolved.append(part)
            }
        }
        guard !resolved.isEmpty else { throw malformed }
        return resolved.joined(separator: "/")
    }

    // SpreadsheetML escapes UTF-16 units. Decode once so _x005F_x000D_ stays literal.
    private static func cellText(_ text: String) -> String {
        guard text.contains("_x") else { return text }
        let units = Array(text.utf16)
        var result: [UInt16] = []
        func escapedUnit(at i: Int) -> UInt16? {
            guard i + 6 < units.count, units[i] == 95, units[i + 1] == 120, units[i + 6] == 95 else { return nil }
            var value: UInt16 = 0
            for digit in units[(i + 2)...(i + 5)] {
                value <<= 4
                switch digit {
                case 48...57: value += digit - 48
                case 65...70: value += digit - 55
                case 97...102: value += digit - 87
                default: return nil
                }
            }
            return value
        }
        var i = 0
        while i < units.count {
            if let value = escapedUnit(at: i) {
                result.append(value)
                i += 7
                if value == 95, escapedUnit(at: i - 1) != nil {
                    result.append(contentsOf: units[i..<(i + 6)])
                    i += 6
                }
            } else {
                result.append(units[i])
                i += 1
            }
        }
        return String(decoding: result, as: UTF16.self)
    }

    private static func strings(_ data: Data) throws -> [String] {
        var strings: [String] = [], value = ""
        try ExcelXML.read(data, root: "sst", start: { path, _ in
            if path == ["sst", "si"] { value = "" }
        }, text: { path, text in
            if path == ["sst", "si", "t"] || path == ["sst", "si", "r", "t"] { value += text }
        }, end: { path in
            if path == ["sst", "si"] {
                guard strings.count < WorkbookReading.maxCells else { throw malformed }
                strings.append(cellText(value))
            }
        })
        return strings
    }

    private static func formats(_ data: Data) throws -> [Format] {
        var custom: [Int: String] = [:], identifiers: [Int] = []
        try ExcelXML.read(data, root: "styleSheet", start: { path, attributes in
            if path == ["styleSheet", "numFmts", "numFmt"], let id = attributes["numFmtId"].flatMap(Int.init),
               let code = attributes["formatCode"] {
                custom[id] = code
            } else if path == ["styleSheet", "cellXfs", "xf"] {
                identifiers.append(attributes["numFmtId"].flatMap(Int.init) ?? 0)
            }
        })
        return identifiers.map { id in
            if let code = custom[id]?.lowercased() {
                let format = code.replacingOccurrences(of: #""[^"]*"|\\.|[_*].|\[(?![hms]+\])[^\]]*\]"#, with: "", options: .regularExpression)
                if format.contains("[h]") || format.contains("[hh]") { return .date(.elapsedHours) }
                // Show total seconds as minutes:seconds without wrapping at midnight.
                if format.contains("[m]") || format.contains("[mm]") || format.contains("[s]") || format.contains("[ss]") {
                    return .date(.elapsedMinutes)
                }
                let clock = format.contains("h") || format.contains("s")
                let calendar = format.contains("y") || format.contains("d") || (!clock && format.contains("m"))
                if calendar { return .date(clock ? .dateTime : .date) }
                if clock { return .date(.time) }
                if format.contains("%") { return .percent }
            }
            switch id {
            case 9, 10: return .percent
            case 14...17, 27...31, 34...36, 50...58: return .date(.date)
            case 18...21, 32, 33, 45, 47: return .date(.time)
            case 22: return .date(.dateTime)
            case 46: return .date(.elapsedHours)
            default: return .number
            }
        }
    }

    private static func source(_ data: Data, id: Int, name: String, strings: [String], formats: [Format],
                               date1904: Bool, remaining: inout Int) throws -> Source {
        let rowPath = ["worksheet", "sheetData", "row"]
        let cellPath = rowPath + ["c"]
        let valuePath = cellPath + ["v"]
        let inlinePath = cellPath + ["is"]
        let textPath = inlinePath + ["t"]
        let runTextPath = inlinePath + ["r", "t"]
        var columns: [Int: [Int: Value]] = [:]
        var formulas: [Address] = [], uncached: [Address] = [], errors: [Address] = []
        var row = 0, position = 0, lastRow = 0
        var headerHint: Bool?
        var storedBlank = false, blankKind: String?
        var available = remaining
        var kind = "n", style = 0, value = "", isFormula = false
        var escapedInline = false, hasStringValue = false
        var inline: String?
        try ExcelXML.read(data, root: "worksheet", start: { path, attributes in
            if path == rowPath {
                let next = try attributes["r"].map { raw -> Int in
                    guard let number = Int(raw), number > row else { throw malformed }
                    return number
                } ?? (row + 1)
                guard next <= 1_048_576 else { throw malformed }
                row = next
                if row == 1, let flag = attributes["sigma:header"], flag == "0" || flag == "1" {
                    headerHint = flag == "1"
                }
                position = 0
            } else if path == cellPath {
                let next: Int
                if let ref = attributes["r"] {
                    let letters = ref.utf8.prefix { (65...90).contains($0) }
                    guard (1...3).contains(letters.count), Int(ref.dropFirst(letters.count)) == row else { throw malformed }
                    next = letters.reduce(0) { $0 * 26 + Int($1 - 64) }
                } else { next = position + 1 }
                guard next > position, next <= 16_384 else { throw malformed }
                position = next
                storedBlank = attributes["sigma:stored"] == "1"
                blankKind = storedBlank ? attributes["sigma:kind"] : nil
                kind = attributes["t"] ?? "n"
                style = attributes["s"].flatMap(Int.init) ?? 0
                value = ""
                inline = nil
                // Earlier Craft workbooks stored literal _xHHHH_ sequences in inline cells.
                escapedInline = headerHint == nil || attributes["sigma:escaped"] == "1"
                isFormula = false
                hasStringValue = false
            } else if path == valuePath && kind == "str" {
                // An explicit empty string cache has a <v/> element but no character callback.
                hasStringValue = true
            } else if path == textPath || path == runTextPath {
                // XMLParser emits no character callback for an explicit empty string.
                if kind == "inlineStr", inline == nil { inline = "" }
            } else if path == cellPath + ["f"] {
                isFormula = true
            }
        }, text: { path, text in
            if path == valuePath { value += text }
            else if path == textPath || path == runTextPath { inline?.append(text) }
        }, end: { path in
            guard path == cellPath, !value.isEmpty || inline != nil || isFormula || storedBlank else { return }
            guard available > 0 else { throw SigmaError.invalid("Книга Excel содержит слишком много заполненных ячеек.") }
            available -= 1
            lastRow = row
            let address = Address(row: row, column: position)
            if isFormula {
                formulas.append(address)
                if value.isEmpty && inline == nil && !hasStringValue { uncached.append(address) }
            }
            let content: Value
            switch kind {
            case "inlineStr": content = .text(escapedInline ? cellText(inline ?? "") : inline ?? "")
            case "s" where !value.isEmpty:
                guard let index = Int(value), strings.indices.contains(index) else { throw malformed }
                content = .text(strings[index])
            case "str": content = hasStringValue ? .text(cellText(value)) : .missing
            case "e":
                errors.append(address)
                content = .missing
            case "b" where value == "0" || value == "1": content = .text(value == "1" ? "TRUE" : "FALSE")
            case "d" where !value.isEmpty:
                let iso = value.hasSuffix("Z") ? String(value.dropLast()) : value
                if let serial = WorksheetDates.parse(iso) {
                    content = .number(serial, .date(iso.contains(":") ? .dateTime : .date))
                } else { content = .text(value) }
            case _ where value.isEmpty && storedBlank:
                if blankKind == "text" { content = .storedBlank(.text) }
                else if let display = blankKind.flatMap(Column.DateDisplay.init(rawValue:)) {
                    content = .storedBlank(.date(display))
                } else {
                    content = .storedBlank(formats.indices.contains(style) ? formats[style] : .number)
                }
            case _ where value.isEmpty: content = .missing
            case "n":
                guard let number = Double(value), number.isFinite else { throw malformed }
                let format = formats.indices.contains(style) ? formats[style] : .number
                if case .date(let display) = format {
                    if display == .time || display == .elapsedHours || display == .elapsedMinutes {
                        content = .number(display == .time ? WorksheetDates.timePart(number) : number, format)
                    } else if !date1904, floor(number) == 60 {
                        content = .text("1900-02-29")
                    } else {
                        let serial = date1904 ? number + 1462 : number < 60 ? number + 1 : number
                        content = WorksheetDates.contains(serial) ? .number(serial, format) : .text(value)
                    }
                } else { content = .number(number, format) }
            default: throw malformed
            }
            columns[position, default: [:]][row] = content
        })
        remaining = available
        let first = columns.values.compactMap { $0[1] }
        let inferred = lastRow > 1 && (first.count >= 2 || (first.count == 1 && columns.count == 1))
        let suggests = (headerHint ?? inferred) && !first.isEmpty && first.allSatisfy {
            if case .text = $0 { return true }
            return false
        }
        let sheet = Sheet(id: id, name: name, lastRow: lastRow, columnCount: columns.keys.max() ?? 0, suggestsHeaders: suggests)
        return Source(sheet: sheet, columns: columns, formulas: formulas, uncached: uncached, errors: errors)
    }
}

private final class ExcelXML: NSObject, XMLParserDelegate {
    private var path: [String] = []
    private var error: Error?
    private let root: String
    private let start: ([String], [String: String]) throws -> Void
    private let text: ([String], String) -> Void
    private let end: ([String]) throws -> Void
    private var foundRoot = false

    private init(root: String, start: @escaping ([String], [String: String]) throws -> Void,
                 text: @escaping ([String], String) -> Void, end: @escaping ([String]) throws -> Void) {
        self.root = root
        self.start = start
        self.text = text
        self.end = end
    }

    static func read(_ data: Data, root: String, start: @escaping ([String], [String: String]) throws -> Void,
                     text: @escaping ([String], String) -> Void = { _, _ in },
                     end: @escaping ([String]) throws -> Void = { _ in }) throws {
        let invalid = SigmaError.invalid("Повреждённая или неподдерживаемая структура XML в книге Excel.")
        let encodings: [String.Encoding] = [.utf8, .utf16LittleEndian, .utf16BigEndian, .utf32LittleEndian, .utf32BigEndian]
        guard !encodings.contains(where: { data.range(of: "<!DOCTYPE".data(using: $0)!) != nil }) else { throw invalid }
        let handler = ExcelXML(root: root, start: start, text: text, end: end)
        let parser = XMLParser(data: data)
        parser.shouldProcessNamespaces = true
        parser.shouldReportNamespacePrefixes = root == "worksheet"
        parser.shouldResolveExternalEntities = false
        parser.externalEntityResolvingPolicy = .never
        parser.delegate = handler
        guard parser.parse(), handler.foundRoot else { throw handler.error ?? invalid }
    }

    private var sigmaBindings: [String: [Bool]] = [:]

    func parser(_ parser: XMLParser, didStartMappingPrefix prefix: String, toURI namespaceURI: String) {
        guard !prefix.isEmpty else { return }
        sigmaBindings[prefix, default: []].append(namespaceURI == "urn:craft-sigmatab:worksheet:1")
    }

    func parser(_ parser: XMLParser, didEndMappingPrefix prefix: String) {
        _ = sigmaBindings[prefix]?.popLast()
        if sigmaBindings[prefix]?.isEmpty == true { sigmaBindings[prefix] = nil }
    }

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
                qualifiedName: String?, attributes: [String: String]) {
        path.append(elementName)
        do {
            guard path.count <= 64 else { throw SigmaError.invalid("Превышена допустимая вложенность XML книги Excel.") }
            if path.count == 1 {
                guard elementName == root else { throw SigmaError.invalid("Ожидался раздел Excel «\(root)».") }
                foundRoot = true
            }
            if root == "worksheet", (elementName == "row" || elementName == "c"),
               attributes.keys.contains(where: { $0.contains(":") }) {
                var normalized = attributes
                for field in elementName == "row" ? ["header"] : ["stored", "kind", "escaped"] {
                    let suffix = ":" + field
                    normalized["sigma:" + field] = attributes.first { key, _ in
                        key.hasSuffix(suffix) && sigmaBindings[String(key.dropLast(suffix.count))]?.last == true
                    }?.value
                }
                try start(path, normalized)
            } else {
                try start(path, attributes)
            }
        } catch { self.error = error; parser.abortParsing() }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) { text(path, string) }

    func parser(_ parser: XMLParser, foundCDATA data: Data) {
        if let string = String(data: data, encoding: .utf8) { text(path, string) }
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName: String?) {
        do {
            try end(path)
            path.removeLast()
        } catch { self.error = error; parser.abortParsing() }
    }
}
