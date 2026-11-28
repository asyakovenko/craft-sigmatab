import Foundation

enum LegacyMinitabWorksheet {
    private static let invalid = LegacyMinitabFormat.invalid

    static func read(_ data: Data, name: String) throws -> Workbook {
        if data.starts(with: "WORKSHEET STORED BY MINITAB VERSION  6.1".utf8) {
            return try flatWorksheet(data, name: name)
        }
        let storage = try MinitabCompoundStorage(data)
        let paths = storage.paths
        if let path = ["worksheetdata17", "worksheetdata16", "worksheetdatapresent"].first(where: paths.contains) {
            return try LegacyMinitabProject.read(storage, name: name, worksheetPath: path)
        }
        return try earlyWorksheet(storage.read("worksheet"), name: name)
    }

    private static func flatWorksheet(_ data: Data, name: String) throws -> Workbook {
        let missing = Float(WorkbookReading.minitabMissingNumber)
        var offset = 80
        var columns: [Column] = []
        var ids = Set<Int>()
        var rows = 0
        var constants: [Int: Worksheet.StoredConstant] = [:]
        while offset < data.count {
            // A 24-byte record header precedes a payload sized in four-byte words.
            let tag = try data.legacyWord(offset)
            let number = try data.legacyWord(offset + 4)
            let words = try data.legacyWord(offset + 8)
            let mode = Int(try data.legacyInteger(Int32.self, at: offset + 12))
            let start = offset + 24
            guard start <= data.count, words <= (data.count - start) / 4 else { throw invalid }
            defer { offset = start + words * 4 }
            if tag == 128 { continue }
            guard (1...2_048).contains(number) else { throw invalid }
            let label = try legacyText(data.legacySlice(offset + 16, count: 8))
            let title = label.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains) ? "" : label
            if tag == 2 {
                guard words == 1, mode == 0, constants[number] == nil else { throw invalid }
                let value = Float(bitPattern: try data.legacyInteger(UInt32.self, at: start))
                guard value.isFinite else { throw invalid }
                constants[number] = Worksheet.StoredConstant(value: value == missing ? nil : Double(value),
                                                               name: title.isEmpty ? nil : title)
                continue
            }
            guard tag == 3, ids.insert(number).inserted else { throw invalid }
            let width = mode < 0 ? -mode : 4
            let stride = (width + 3) / 4 * 4
            guard (words * 4).isMultiple(of: stride) else { throw invalid }
            let count = words * 4 / stride
            rows = max(rows, count)
            guard rows <= WorkbookReading.maxCells / ids.count else { throw invalid }
            let values: [Cell] = try (0..<count).map { row in
                let position = start + row * stride
                if mode < 0 { return textCell(try data.legacySlice(position, count: width)) }
                let value = Float(bitPattern: try data.legacyInteger(UInt32.self, at: position))
                guard value.isFinite else { throw invalid }
                return value == missing ? .missing : .number(Double(value))
            }
            let id = "C\(number)"
            columns.append(Column(id: id, name: title.isEmpty ? id : title, kind: mode < 0 ? .text : .numeric,
                                  values: values, storedRowCount: count))
        }
        guard offset == data.count, !columns.isEmpty else { throw invalid }
        var sheet = paddedSheet(name: name, rows: rows, columns: columns)
        if !constants.isEmpty { sheet.constants = constants }
        return Workbook(name: name, sheets: [sheet])
    }

    private static func earlyWorksheet(_ data: Data, name: String) throws -> Workbook {
        let signature = try data.legacySlice(16, count: 5)
        guard signature == Data("MTB12".utf8) || signature == Data("MTB13".utf8),
              try data.legacyWord(0) == 1 else { throw invalid }
        var offset = 0
        var rows = 0
        var ids = Set<Int>()
        var columns: [Column] = []
        while offset < data.count {
            let tag = try data.legacyWord(offset)
            let length = try data.legacyWord(offset + 4)
            guard length >= 8, length <= data.count - offset else { throw invalid }
            defer { offset += length }
            if tag == 1 || tag == 5 || tag == 6 || tag == 7 { continue }
            guard tag == 3, length >= 64 else { throw invalid }
            let prefix = try data.legacyWord(offset + 8)
            let number = try data.legacyWord(offset + 12)
            let kind = try data.legacyWord(offset + 16)
            let width = try data.legacyWord(offset + 20)
            let count = try data.legacyWord(offset + 24)
            let labelLength = try data.legacyWord(offset + 60)
            guard (1...2_048).contains(number), ids.insert(number).inserted,
                  prefix >= 64, prefix <= length, labelLength <= prefix - 64,
                  try data.legacyWord(offset + 32) == count else { throw invalid }
            if kind == 0, count == 0, labelLength == 0 { continue }
            guard (kind == 1 && width == 8) || (kind == 2 && width >= 4),
                  (length - prefix).isMultiple(of: width), count == (length - prefix) / width else { throw invalid }
            rows = max(rows, count)
            guard rows <= WorkbookReading.maxCells / (columns.count + 1) else { throw invalid }
            let label = try legacyText(data.legacySlice(offset + 64, count: labelLength))
            let values: [Cell] = try (0..<count).map { row in
                let position = offset + prefix + row * width
                if kind == 2 {
                    guard try data.legacyWord(position) == width - 4 else { throw invalid }
                    return textCell(try data.legacySlice(position + 4, count: width - 4))
                }
                let value = Double(bitPattern: try data.legacyInteger(UInt64.self, at: position))
                guard value.isFinite else { throw invalid }
                return value == WorkbookReading.minitabMissingNumber ? .missing : .number(value)
            }
            let id = "C\(number)"
            columns.append(Column(id: id, name: label.isEmpty ? id : label, kind: kind == 2 ? .text : .numeric,
                                  values: values, storedRowCount: count))
        }
        return Workbook(name: name, sheets: [paddedSheet(name: name, rows: rows, columns: columns)])
    }

    private static func legacyText(_ data: Data) -> String {
        let bytes = Data(data.prefix(while: { $0 != 0 }))
        let text = String(data: bytes, encoding: .windowsCP1252)
            ?? String(decoding: bytes, as: UTF8.self)
        return String(text.reversed().drop(while: { $0 == " " }).reversed())
    }

    private static func textCell(_ data: Data) -> Cell {
        let value = legacyText(data)
        return value.isEmpty ? .missing : .text(value)
    }

    private static func paddedSheet(name: String, rows: Int, columns: [Column]) -> Worksheet {
        var columns = columns
        for index in columns.indices {
            columns[index].values += Array(repeating: .missing, count: rows - columns[index].values.count)
        }
        return Worksheet(id: 0, name: name, rowCount: rows, columns: columns)
    }
}
