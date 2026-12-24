import Foundation
import ZIPFoundation

public enum ExcelWorksheetWriting {
    private static let bookNamespace = "http://schemas.openxmlformats.org/spreadsheetml/2006/main"
    private static let officeRelationships = "http://schemas.openxmlformats.org/officeDocument/2006/relationships"
    private static let packageRelationships = "http://schemas.openxmlformats.org/package/2006/relationships"

    public static func encode(_ sheets: [Worksheet], includesHeaders: Bool = true,
                              cancellation: () throws -> Void = {}) throws -> Data {
        let exceedsLimit = SigmaError.invalid("Экспорт превышает предел размера книги Excel.")
        guard !sheets.isEmpty, sheets.count <= WorkbookReading.maxArchiveEntries - 5 else { throw exceedsLimit }
        try Workbook.checkDimensions(sheets)

        var names = Set<String>()
        var sheetTags = ""
        var worksheetLinks = ""
        var overrides = ""
        var tabs: [(String, Data)] = []
        var remainingBytes = WorkbookReading.maxInflated
        for (offset, sheet) in sheets.enumerated() {
            try cancellation()
            let index = offset + 1
            let base = sheetName(sheet.name)
            var name = base
            var number = index
            while !names.insert(name.lowercased()).inserted {
                let suffix = " (\(number))"
                var prefix = base
                while prefix.utf16.count + suffix.utf16.count > 31 { prefix.removeLast() }
                name = prefix + suffix
                number += 1
            }
            let path = "worksheets/sheet\(index).xml"
            let tab = try worksheet(sheet, includesHeaders: includesHeaders, byteLimit: remainingBytes,
                                    exceedsLimit: exceedsLimit, cancellation: cancellation)
            remainingBytes -= tab.count
            tabs.append(("xl/" + path, tab))
            sheetTags += "<sheet name=\"\(try escaped(name))\" sheetId=\"\(index)\" r:id=\"rId\(index)\"/>"
            worksheetLinks += "<Relationship Id=\"rId\(index)\" Type=\"\(officeRelationships)/worksheet\" Target=\"\(path)\"/>"
            overrides += "<Override PartName=\"/xl/\(path)\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml\"/>"
        }

        let book = """
        <workbook xmlns="\(bookNamespace)" xmlns:r="\(officeRelationships)">
          <sheets>\(sheetTags)</sheets>
        </workbook>
        """
        let package = """
        <Relationships xmlns="\(packageRelationships)">
          <Relationship Id="rId1" Type="\(officeRelationships)/officeDocument" Target="xl/workbook.xml"/>
        </Relationships>
        """
        let links = """
        <Relationships xmlns="\(packageRelationships)">
          \(worksheetLinks)
          <Relationship Id="rId\(sheets.count + 1)" Type="\(officeRelationships)/styles" Target="styles.xml"/>
        </Relationships>
        """
        let members = [
            ("[Content_Types].xml", Data(contentTypes(overrides).utf8)),
            ("_rels/.rels", Data(package.utf8)),
            ("xl/workbook.xml", Data(book.utf8)),
            ("xl/_rels/workbook.xml.rels", Data(links.utf8)),
            ("xl/styles.xml", Data(styles.utf8))
        ] + tabs
        guard members.reduce(0, { $0 + $1.1.count }) <= WorkbookReading.maxInflated else { throw exceedsLimit }
        let archive = try Archive(accessMode: .create)
        for (path, data) in members {
            try cancellation()
            try archive.addEntry(with: path, type: .file, uncompressedSize: Int64(data.count), compressionMethod: .deflate) { offset, count in
                let start = Int(offset)
                return data.subdata(in: start..<(start + count))
            }
        }
        guard let data = archive.data, data.count <= WorkbookReading.maxFile else { throw exceedsLimit }
        return data
    }

    private static func worksheet(_ sheet: Worksheet, includesHeaders: Bool, byteLimit: Int,
                                  exceedsLimit: SigmaError, cancellation: () throws -> Void) throws -> Data {
        let columns = sheet.columns
        let addresses = columns.indices.map { columnAddress($0 + 1) }
        let lengths = columns.map(\.dataRowCount)
        let rows = lengths.max() ?? 0
        let headerRows = includesHeaders ? 1 : 0
        guard rows + headerRows <= 1_048_576 else { throw exceedsLimit }
        // First-row text alone cannot distinguish a header from NOVNAMES data.
        var tab = Data("""
        <worksheet xmlns="\(bookNamespace)" xmlns:mc="http://schemas.openxmlformats.org/markup-compatibility/2006" xmlns:sigma="urn:craft-sigmatab:worksheet:1" mc:Ignorable="sigma">
        """.utf8)
        if columns.contains(where: { $0.kind == .dateSerial }) {
            tab.append(contentsOf: "<cols>".utf8)
            for (index, column) in columns.enumerated() where column.kind == .dateSerial {
                let width = switch column.dateDisplay ?? .dateTime {
                case .date: 14
                case .dateTime: 24
                case .time: 12
                case .elapsedMinutes, .elapsedHours: 18
                }
                let position = index + 1
                tab.append(contentsOf: "<col min=\"\(position)\" max=\"\(position)\" width=\"\(width)\" customWidth=\"1\"/>".utf8)
            }
            tab.append(contentsOf: "</cols>".utf8)
        }
        tab.append(contentsOf: "<sheetData>".utf8)
        // A blank worksheet starts with a numeric C1 placeholder. A lone header reopens as data.
        let placeholder = rows == 0 && columns.count == 1 && columns[0].kind == .numeric && columns[0].name == "C1"
        if includesHeaders, !columns.isEmpty, !placeholder {
            var header = "<row r=\"1\" sigma:header=\"1\">"
            for (index, column) in columns.enumerated() {
                header += try textCell(column.name, at: addresses[index] + "1")
            }
            tab.append(contentsOf: (header + "</row>").utf8)
        }
        for index in 0..<rows {
            try cancellation()
            let number = String(index + headerRows + 1)
            var line = ""
            for (position, column) in columns.enumerated() where index < column.values.count {
                let address = addresses[position] + number
                switch column.values[index] {
                case .missing:
                    // Only the last stored blank distinguishes a missing value from unused rows.
                    if index + 1 == lengths[position] {
                        let hint = column.kind == .text ? " sigma:kind=\"text\"" : " s=\"\(numberStyle(column))\""
                        line += "<c r=\"\(address)\" sigma:stored=\"1\"\(hint)/>"
                    }
                case .text(let value):
                    line += try textCell(value, at: address)
                case .number(let value):
                    guard value.isFinite else { throw SigmaError.invalid("Excel не сохраняет бесконечные или неопределённые числа.") }
                    // Excel reserves serial 60 for the fictitious 1900-02-29.
                    let display = column.dateDisplay ?? .dateTime
                    let calendar = column.kind == .dateSerial && (display == .date || display == .dateTime)
                    let serial = calendar && value < 61 ? value - 1 : value
                    line += "<c r=\"\(address)\" s=\"\(numberStyle(column))\"><v>\(serial)</v></c>"
                }
            }
            if !line.isEmpty {
                let marker = number == "1" ? " sigma:header=\"0\"" : ""
                tab.append(contentsOf: "<row r=\"\(number)\"\(marker)>\(line)</row>".utf8)
                guard tab.count < byteLimit else { throw exceedsLimit }
            }
        }
        tab.append(contentsOf: "</sheetData></worksheet>".utf8)
        guard tab.count <= byteLimit else { throw exceedsLimit }
        return tab
    }

    private static func sheetName(_ source: String) -> String {
        let forbidden = CharacterSet(charactersIn: "[]:*?/\\").union(.controlCharacters)
        var name = source.components(separatedBy: forbidden).joined(separator: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "'")))
        // Bound repeated UTF-16 counts before trimming whole graphemes to Excel's limit.
        name = String(name.prefix(31))
        while name.utf16.count > 31 { name.removeLast() }
        name = name.trimmingCharacters(in: CharacterSet(charactersIn: "'"))
        return name.isEmpty || name.caseInsensitiveCompare("History") == .orderedSame ? "Sheet1" : name
    }

    private static func columnAddress(_ index: Int) -> String {
        var number = index
        var result = [UInt8]()
        while number > 0 {
            number -= 1
            result.append(UInt8(65 + number % 26))
            number /= 26
        }
        return String(decoding: result.reversed(), as: UTF8.self)
    }

    private static func numberStyle(_ column: Column) -> Int {
        if column.kind == .dateSerial {
            switch column.dateDisplay ?? .dateTime {
            case .date: return 1
            case .dateTime: return 2
            case .time: return 3
            case .elapsedMinutes: return 4
            case .elapsedHours: return 5
            }
        }
        return column.numericNotation == .percentage ? 6 : 0
    }

    private static func textCell(_ text: String, at address: String) throws -> String {
        guard text.utf16.count <= 32_767 else { throw SigmaError.invalid("Ячейка Excel содержит больше 32 767 знаков.") }
        var encoded = text
        if text.contains("_x") {
            // Adjacent escape-like literals can share an underscore. Escape the x before that boundary.
            if text.range(of: "_x[0-9A-Fa-f]{4}_x[0-9A-Fa-f]{4}_", options: .regularExpression) != nil {
                encoded = text.replacingOccurrences(of: "_x(?=[0-9A-Fa-f]{4}_)", with: "__x0078_", options: .regularExpression)
            } else {
                encoded = text.replacingOccurrences(of: "_(x[0-9A-Fa-f]{4}_)", with: "_x005F_$1", options: .regularExpression)
            }
        }
        if encoded.unicodeScalars.contains(where: { $0.value < 32 && ![9, 10, 13].contains($0.value) }) {
            // The leading underscore of an encoded control could complete a literal _xHHHH prefix.
            if encoded.contains("_x") {
                encoded = encoded.replacingOccurrences(of: #"_x([0-9A-Fa-f]{4})(?=[\x00-\x08\x0B\x0C\x0E-\x1F])"#,
                                                       with: "__x0078_$1", options: .regularExpression)
            }
            var output = ""
            for scalar in encoded.unicodeScalars {
                if scalar.value < 32 && ![9, 10, 13].contains(scalar.value) {
                    output += String(format: "_x%04X_", scalar.value)
                } else {
                    output.unicodeScalars.append(scalar)
                }
            }
            encoded = output
        }
        let marker = encoded == text ? "" : " sigma:escaped=\"1\""
        return "<c r=\"\(address)\" t=\"inlineStr\"\(marker)><is><t xml:space=\"preserve\">\(try escaped(encoded))</t></is></c>"
    }

    private static func escaped(_ text: String) throws -> String {
        let valid = text.unicodeScalars.allSatisfy {
            switch $0.value {
            case 0x9, 0xA, 0xD, 0x20...0xD7FF, 0xE000...0xFFFD, 0x10000...0x10FFFF: return true
            default: return false
            }
        }
        guard valid else { throw SigmaError.invalid("Текст содержит символ, который нельзя сохранить в XML книги Excel.") }
        return text.replacingOccurrences(of: "&", with: "&amp;", options: .literal)
            .replacingOccurrences(of: "<", with: "&lt;", options: .literal)
            .replacingOccurrences(of: ">", with: "&gt;", options: .literal)
            .replacingOccurrences(of: "\"", with: "&quot;", options: .literal)
            .replacingOccurrences(of: "\r", with: "&#13;", options: .literal)
    }

    private static func contentTypes(_ overrides: String) -> String {
        """
        <Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">
          <Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>
          <Default Extension="xml" ContentType="application/xml"/>
          <Override PartName="/xl/workbook.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/>
          \(overrides)
          <Override PartName="/xl/styles.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.styles+xml"/>
        </Types>
        """
    }

    private static let styles = """
    <styleSheet xmlns="\(bookNamespace)">
      <numFmts count="1"><numFmt numFmtId="164" formatCode="[m]:ss"/></numFmts>
      <fonts count="1"><font><sz val="11"/><name val="Calibri"/></font></fonts>
      <fills count="2"><fill><patternFill patternType="none"/></fill><fill><patternFill patternType="gray125"/></fill></fills>
      <borders count="1"><border><left/><right/><top/><bottom/><diagonal/></border></borders>
      <cellStyleXfs count="1"><xf numFmtId="0" fontId="0" fillId="0" borderId="0"/></cellStyleXfs>
      <cellXfs count="7">
        <xf numFmtId="0" fontId="0" fillId="0" borderId="0" xfId="0"/>
        <xf numFmtId="14" fontId="0" fillId="0" borderId="0" xfId="0" applyNumberFormat="1"/>
        <xf numFmtId="22" fontId="0" fillId="0" borderId="0" xfId="0" applyNumberFormat="1"/>
        <xf numFmtId="21" fontId="0" fillId="0" borderId="0" xfId="0" applyNumberFormat="1"/>
        <xf numFmtId="164" fontId="0" fillId="0" borderId="0" xfId="0" applyNumberFormat="1"/>
        <xf numFmtId="46" fontId="0" fillId="0" borderId="0" xfId="0" applyNumberFormat="1"/>
        <xf numFmtId="10" fontId="0" fillId="0" borderId="0" xfId="0" applyNumberFormat="1"/>
      </cellXfs>
      <cellStyles count="1"><cellStyle name="Normal" xfId="0" builtinId="0"/></cellStyles>
    </styleSheet>
    """
}
