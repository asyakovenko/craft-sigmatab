import Foundation

public enum ExternalDataTransfer {
    public enum Mode: String, Codable, Sendable {
        case append
        case replace
    }

    struct Selection {
        let rows: Range<Int>
        let columns: Range<Int>

        init(excelRange: String) throws {
            try self.init(excelRange, rowCount: 1_048_576, columnCount: 16_384)
        }

        init(_ item: String, rowCount: Int, columnCount: Int) throws {
            let invalid = SigmaError.invalid("Укажите диапазон источника, например C1 или R2C1:R5C3.")
            guard rowCount > 0, columnCount > 0, item.utf8.count <= 64 else { throw invalid }
            let item = item.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
            let parts = item.split(separator: ":", omittingEmptySubsequences: false)
            if item.isEmpty {
                rows = 0..<rowCount
                columns = 0..<columnCount
                return
            }
            guard (1...2).contains(parts.count),
                  let first = Self.address(parts[0]), let last = Self.address(parts[parts.count - 1]),
                  (first.row == nil) == (last.row == nil),
                  first.column <= last.column, last.column <= columnCount else { throw invalid }
            let firstRow = first.row ?? 1
            let lastRow = last.row ?? rowCount
            guard firstRow <= lastRow, lastRow <= rowCount else { throw invalid }
            rows = (firstRow - 1)..<lastRow
            columns = (first.column - 1)..<last.column
        }

        private static func address(_ text: Substring) -> (row: Int?, column: Int)? {
            guard let match = text.wholeMatch(of: #/(?:R([1-9][0-9]*))?C([1-9][0-9]*)/#),
                  let column = Int(match.2) else { return nil }
            if let digits = match.1 {
                guard let row = Int(digits) else { return nil }
                return (row, column)
            }
            return (nil, column)
        }
    }

    public static func columns(in workbook: ExcelWorkbook, sheetID: Int, item: String) throws -> [Column] {
        guard let sheet = workbook.sheets.first(where: { $0.id == sheetID }) else {
            throw SigmaError.invalid("Лист источника отсутствует.")
        }
        let range = try Selection(item, rowCount: sheet.lastRow, columnCount: sheet.columnCount)
        var selected = ExcelWorkbook.Selection(sheet)
        selected.hasHeaders = false
        selected.firstRow = range.rows.lowerBound + 1
        selected.lastRow = range.rows.upperBound
        selected.omittedColumns = Set((1...sheet.columnCount).filter { !range.columns.contains($0 - 1) })
        return try workbook.workbook([selected]).sheets[0].columns
    }

    public static func columns(in worksheet: Worksheet, item: String) throws -> [Column] {
        let byNumber = Dictionary(worksheet.columns.compactMap { column in
            Int(column.id.dropFirst()).map { ($0, column) }
        }, uniquingKeysWith: { first, _ in first })
        let range = try Selection(item, rowCount: worksheet.rowCount, columnCount: byNumber.keys.max() ?? 0)
        guard range.columns.count <= 2_048, range.rows.count <= WorkbookReading.maxCells / range.columns.count else {
            throw SigmaError.invalid("Диапазон превышает лимит ячеек.")
        }
        return try range.columns.map { index in
            let id = "C\(index + 1)"
            var column = byNumber[index + 1] ?? Column(id: id, name: id, kind: .numeric, values: [])
            if let original = byNumber[index + 1] {
                guard original.values.count >= range.rows.upperBound else {
                    throw SigmaError.invalid("Столбец источника содержит неполные данные.")
                }
                column.values = Array(original.values[range.rows])
            } else {
                column.values = Array(repeating: .missing, count: range.rows.count)
            }
            column.storedRowCount = range.rows.count
            return column
        }
    }

    public static func apply(_ columns: [Column], anchor: Int, mode: Mode, to worksheet: inout Worksheet) throws {
        guard !columns.isEmpty, columns.count <= 2_048,
              (1...(2_049 - columns.count)).contains(anchor),
              let incomingRows = columns.first?.values.count, incomingRows > 0,
              columns.allSatisfy({ $0.values.count == incomingRows }) else {
            throw SigmaError.invalid("Проверьте начальный столбец и размер переносимых данных.")
        }
        let ids = columns.indices.map { "C\(anchor + $0)" }
        let existing = Dictionary(worksheet.columns.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let offsets = ids.map { id in mode == .append ? (existing[id]?.dataRowCount ?? 0) : 0 }
        let width = worksheet.columns.count + ids.count(where: { existing[$0] == nil })
        let retainedRows = offsets.max() ?? 0
        guard width <= 2_048, retainedRows <= WorkbookReading.maxCells / width,
              incomingRows <= WorkbookReading.maxCells / width - retainedRows else {
            throw SigmaError.invalid("Перенос превышает лимит ячеек листа.")
        }
        let rows = max(worksheet.rowCount, retainedRows + incomingRows)
        guard rows <= WorkbookReading.maxCells / width else {
            throw SigmaError.invalid("Перенос превышает лимит ячеек листа.")
        }

        var draft = worksheet
        let padding = rows - draft.rowCount
        if padding > 0 {
            for i in draft.columns.indices { draft.columns[i].values.append(contentsOf: repeatElement(.missing, count: padding)) }
        }
        draft.rowCount = rows
        for (offset, incoming) in columns.enumerated() {
            let id = ids[offset]
            try draft.requireUnassigned(id)
            if existing[id] == nil { try draft.addColumn(id: id, name: id, kind: incoming.kind) }
            guard let index = draft.columns.firstIndex(where: { $0.id == id }) else {
                throw SigmaError.invalid("Начальный столбец отсутствует.")
            }
            var target = draft.columns[index]
            let start = offsets[offset]
            guard start == 0 || target.kind == incoming.kind else {
                throw SigmaError.invalid("Для дописывания тип данных источника должен совпадать с типом столбца \(id).")
            }
            if start == 0 {
                if target.kind != incoming.kind || target.dataRowCount == 0 {
                    target.kind = incoming.kind
                    target.dateDisplay = incoming.dateDisplay
                    target.numericNotation = incoming.numericNotation
                    target.fixedDecimalPlaces = incoming.fixedDecimalPlaces
                    target.currencyFormat = incoming.currencyFormat
                }
                target.values = Array(repeating: .missing, count: rows)
            }
            if target.kind == .dateSerial {
                let display = target.dateDisplay ?? .dateTime
                for cell in incoming.values where cell != .missing {
                    guard let value = cell.number, WorksheetDates.normalized(value, as: display) != nil else {
                        throw SigmaError.invalid("Значение даты или времени не подходит для столбца \(id).")
                    }
                }
            }
            let end = start + incomingRows
            target.values.replaceSubrange(start..<end, with: incoming.values)
            target.storedRowCount = end
            draft.columns[index] = target
        }
        if draft != worksheet {
            draft.dataRevision = UUID()
            worksheet = draft
        }
    }
}
