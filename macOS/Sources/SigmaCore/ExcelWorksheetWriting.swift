import Foundation
import ZIPFoundation

enum ExcelWorksheetWriting {
    private static let bookNamespace = "http://schemas.openxmlformats.org/spreadsheetml/2006/main"
    private static let officeRelationships = "http://schemas.openxmlformats.org/officeDocument/2006/relationships"
    private static let packageRelationships = "http://schemas.openxmlformats.org/package/2006/relationships"

    static func encode(_ sheet: Worksheet, includesHeaders: Bool, cancellation: () throws -> Void) throws -> Data {
        try Workbook.checkDimensions([sheet])
        let title = try escaped(sheetName(sheet.name))
        let columns = sheet.columns
        let addresses = columns.indices.map { columnAddress($0 + 1) }
        let rows = columns.map(\.dataRowCount).max() ?? 0
        let headerRows = includesHeaders ? 1 : 0
        let exceedsLimit = SigmaError.invalid("Экспорт превышает предел размера книги Excel.")
        guard rows + headerRows <= 1_048_576 else { throw exceedsLimit }
        var tab = Data("<worksheet xmlns=\"\(bookNamespace)\"><sheetData>".utf8)
        if includesHeaders, !columns.isEmpty {
            var header = "<row r=\"1\">"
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
                    break
                case .text(let value):
                    line += try textCell(value, at: address)
                case .number(let value):
                    guard value.isFinite else { throw SigmaError.invalid("Excel не сохраняет бесконечные или неопределённые числа.") }
                    line += "<c r=\"\(address)\" s=\"\(numberStyle(column))\"><v>\(value)</v></c>"
                }
            }
            if !line.isEmpty {
                tab.append(contentsOf: "<row r=\"\(number)\">\(line)</row>".utf8)
                guard tab.count < WorkbookReading.maxInflated else { throw exceedsLimit }
            }
        }
        tab.append(contentsOf: "</sheetData></worksheet>".utf8)

        let book = """
        <workbook xmlns="\(bookNamespace)" xmlns:r="\(officeRelationships)">
          <sheets><sheet name="\(title)" sheetId="1" r:id="rId1"/></sheets>
        </workbook>
        """
        let package = """
        <Relationships xmlns="\(packageRelationships)">
          <Relationship Id="rId1" Type="\(officeRelationships)/officeDocument" Target="xl/workbook.xml"/>
        </Relationships>
        """
        let links = """
        <Relationships xmlns="\(packageRelationships)">
          <Relationship Id="rId1" Type="\(officeRelationships)/worksheet" Target="worksheets/sheet1.xml"/>
          <Relationship Id="rId2" Type="\(officeRelationships)/styles" Target="styles.xml"/>
        </Relationships>
        """
        let members = [
            ("[Content_Types].xml", Data(contentTypes.utf8)),
            ("_rels/.rels", Data(package.utf8)),
            ("xl/workbook.xml", Data(book.utf8)),
            ("xl/_rels/workbook.xml.rels", Data(links.utf8)),
            ("xl/styles.xml", Data(styles.utf8)),
            ("xl/worksheets/sheet1.xml", tab)
        ]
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

    private static func sheetName(_ source: String) -> String {
        let forbidden = CharacterSet(charactersIn: "[]:*?/\\").union(.controlCharacters)
        var name = source.components(separatedBy: forbidden).joined(separator: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "'")))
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
        return "<c r=\"\(address)\" t=\"inlineStr\"><is><t xml:space=\"preserve\">\(try escaped(text))</t></is></c>"
    }

    private static func escaped(_ text: String) throws -> String {
        let valid = text.unicodeScalars.allSatisfy {
            switch $0.value {
            case 0x9, 0xA, 0xD, 0x20...0xD7FF, 0xE000...0xFFFD, 0x10000...0x10FFFF: return true
            default: return false
            }
        }
        guard valid else { throw SigmaError.invalid("Текст содержит символ, который нельзя сохранить в XML книги Excel.") }
        return text.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "\r", with: "&#13;")
    }

    private static let contentTypes = """
    <Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">
      <Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>
      <Default Extension="xml" ContentType="application/xml"/>
      <Override PartName="/xl/workbook.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/>
      <Override PartName="/xl/worksheets/sheet1.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/>
      <Override PartName="/xl/styles.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.styles+xml"/>
    </Types>
    """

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
