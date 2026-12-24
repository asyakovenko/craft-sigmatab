import Foundation
import CryptoKit

extension Cell {
    public var editingText: String {
        switch self {
        case .number(let value): String(value)
        case .text(let value): value
        case .missing: ""
        }
    }
}

private struct DateClipboardColumn: Codable {
    let display: Column.DateDisplay
    let format: Column.DateFormatWords?
    let cells: [Cell]
}

private struct DateClipboard: Codable {
    let text: String
    let columns: [DateClipboardColumn?]
    var emptyText: Data?
    var missingMarker: String?
}

private struct PackedDateClipboardColumn: Codable {
    let display: Column.DateDisplay
    let format: Column.DateFormatWords?
    let cells: Data
}

private struct PackedDateClipboard: Codable {
    let version: Int
    let textDigest: Data
    let columns: [PackedDateClipboardColumn?]
    var emptyText: Data?
    var missingMarker: String?
}

extension Worksheet {
    public mutating func editCell(row: Int, columnID: String, text: String) throws {
        let index = try columnIndex(columnID)
        try requireUnassigned(columnID)
        guard (0..<rowCount).contains(row) else { throw SigmaError.invalid("Строка отсутствует на листе.") }
        var column = columns[index]
        if column.kind == .numeric, column.dataRowCount == 0, Self.unformattedNumeric(column),
           let display = Self.inferredDateDisplay([text]) {
            column.kind = .dateSerial
            column.dateDisplay = display
        }
        let value = try Self.cellValue(text, for: column)
        let wasEmpty = column.values.allSatisfy { $0 == .missing }
        Self.applyPercentageFormat(text, to: &column, whenEmpty: wasEmpty)
        columns[index] = column
        let explicitMissing = value == .missing && !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        writeCell(value, row: row, column: index, explicitMissing: explicitMissing)
    }

    private static func unformattedNumeric(_ column: Column) -> Bool {
        column.numericNotation == nil && column.fixedDecimalPlaces == nil && column.currencyFormat == nil
    }

    private static func inferredDateDisplay(_ values: [String]) -> Column.DateDisplay? {
        var inferred: Column.DateDisplay?
        for raw in values where !DelimitedWorkbook.isMissingNumber(raw) {
            let value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            let display: Column.DateDisplay
            if value.wholeMatch(of: #/[+-]?[0-9]+:[0-9]{2}(?::[0-9]{2}(?:[.,][0-9]{1,3})?)?/#) != nil,
               WorksheetDates.editedSerial(value, display: .elapsedHours) != nil {
                display = .elapsedHours
            } else if WorksheetDates.parse(value) != nil {
                if value.wholeMatch(of: #/[0-9]{1,2}:[0-9]{2}(?::[0-9]{2}(?:[.,][0-9]{1,3})?)?[ ]*(?i:AM|PM)/#) != nil {
                    display = .time
                } else { display = value.contains(":") ? .dateTime : .date }
            } else { return nil }
            if let existing = inferred, existing != display {
                guard (existing == .date || existing == .dateTime) && (display == .date || display == .dateTime) else { return nil }
                inferred = .dateTime
            } else { inferred = display }
        }
        return inferred
    }

    private static func cellValue(_ text: String, for column: Column) throws -> Cell {
        if column.kind == .text { return text.isEmpty ? .missing : .text(text) }
        if DelimitedWorkbook.isMissingNumber(text) { return .missing }
        if column.kind == .dateSerial {
            guard let number = WorksheetDates.editedSerial(text, display: column.dateDisplay ?? .dateTime) else {
                throw SigmaError.invalid("Введите корректную дату, время или числовое значение для «\(column.name)».")
            }
            return .number(number)
        }
        guard let number = DelimitedWorkbook.number(text) ?? DelimitedWorkbook.percentage(text) else {
            throw SigmaError.invalid("В столбце «\(column.name)» требуется число. Пустое значение — пропуск.")
        }
        return .number(number)
    }

    private static func applyPercentageFormat(_ text: String, to column: inout Column, whenEmpty: @autoclosure () -> Bool) {
        if column.kind == .numeric, column.numericNotation == nil, column.fixedDecimalPlaces == nil,
           column.currencyFormat == nil, DelimitedWorkbook.percentage(text) != nil, whenEmpty() {
            column.numericNotation = .percentage
            column.fixedDecimalPlaces = 2
        }
    }

    public mutating func clearCells(rows: IndexSet, columns ids: [String]) throws {
        guard let last = rows.last, !ids.isEmpty else { return }
        guard last < rowCount, Set(ids).count == ids.count else {
            throw SigmaError.invalid("Некорректное выделение ячеек.")
        }
        let indices = try ids.map { id in
            try requireUnassigned(id)
            return try columnIndex(id)
        }
        var changed: [String] = []
        for index in indices {
            let column = columns[index]
            let end = column.storedRowCount
            var newEnd = end
            if let end, end > 0, rows.contains(end - 1) {
                newEnd = (0..<end).last(where: { !rows.contains($0) }).map { $0 + 1 }
            }
            guard end != newEnd || rows.contains(where: { column.values[$0] != .missing }) else { continue }
            columns[index].storedRowCount = newEnd
            for row in rows { columns[index].values[row] = .missing }
            changed.append(column.id)
        }
        if !changed.isEmpty { recordColumnEdit(changed) }
    }

    public func dateClipboardData(rows: IndexSet, columns ids: [String], text: String, missingMarker: String? = nil) throws -> Data? {
        if let missingMarker, !ApplicationPreferences.validMissingMarker(missingMarker) { return nil }
        guard !rows.isEmpty, rows.last.map({ $0 < rowCount }) == true,
              !ids.isEmpty, rows.count <= WorkbookReading.maxCells / ids.count,
              Set(ids).count == ids.count, text.utf8.count <= WorkbookReading.maxFile else { return nil }
        let selected = try ids.map { columns[try columnIndex($0)] }
        // TSV encodes both missing cells and explicit empty strings as "".
        var emptyText: Data?
        for (index, column) in selected.enumerated() where column.kind == .text {
            for (position, row) in rows.enumerated() where column.values[row] == .text("") {
                if emptyText == nil { emptyText = Data(count: rows.count * ids.count) }
                emptyText?[position * ids.count + index] = 1
            }
        }
        guard missingMarker != nil || emptyText != nil || selected.contains(where: { $0.kind == .dateSerial }) else { return nil }
        let dates = selected.map { column -> DateClipboardColumn? in
            guard column.kind == .dateSerial else { return nil }
            return DateClipboardColumn(display: column.dateDisplay ?? .dateTime, format: column.importedDateFormat,
                                       cells: rows.map { column.values[$0] })
        }
        let dateCells = rows.count * dates.compactMap { $0 }.count
        if text.utf8.count + dateCells * 50 <= WorkbookReading.maxFile {
            let data = try JSONEncoder().encode(DateClipboard(text: text, columns: dates, emptyText: emptyText, missingMarker: missingMarker))
            if data.count <= WorkbookReading.maxFile { return data }
        }
        let missing = UInt64(0x7ff8_0000_0000_0000)
        let packed = try dates.map { column -> PackedDateClipboardColumn? in
            guard let column else { return nil }
            var bytes = Data(capacity: column.cells.count * MemoryLayout<UInt64>.size)
            for cell in column.cells {
                let bits: UInt64
                switch cell {
                case .missing: bits = missing
                case .number(let value):
                    guard value.isFinite else { throw SigmaError.invalid("Некорректное значение даты в буфере обмена.") }
                    bits = value.bitPattern
                case .text: throw SigmaError.invalid("Некорректный тип даты в буфере обмена.")
                }
                var littleEndian = bits.littleEndian
                withUnsafeBytes(of: &littleEndian) { bytes.append(contentsOf: $0) }
            }
            return PackedDateClipboardColumn(display: column.display, format: column.format, cells: bytes)
        }
        let data = try JSONEncoder().encode(PackedDateClipboard(version: 2, textDigest: Data(SHA256.hash(data: Data(text.utf8))), columns: packed, emptyText: emptyText, missingMarker: missingMarker))
        return data.count <= WorkbookReading.maxFile ? data : nil
    }

    private static func validDateClipboard(_ data: Data?, text: String, kinds: [Column.Kind]?,
                                           fields: [[String]]) -> DateClipboard? {
        let width = fields.first?.count ?? 0, height = fields.count
        guard let data, data.count <= WorkbookReading.maxFile, let kinds, kinds.count == width,
              width > 0, width <= 2048, height <= WorkbookReading.maxCells / width else { return nil }
        let payload: DateClipboard
        if let legacy = try? JSONDecoder().decode(DateClipboard.self, from: data) {
            payload = legacy
        } else if let packed = try? JSONDecoder().decode(PackedDateClipboard.self, from: data),
                  packed.version == 2, packed.textDigest == Data(SHA256.hash(data: Data(text.utf8))),
                  packed.columns.count == width {
            let missing = UInt64(0x7ff8_0000_0000_0000)
            var columns: [DateClipboardColumn?] = []
            for column in packed.columns {
                guard let column else { columns.append(nil); continue }
                guard column.cells.count == height * MemoryLayout<UInt64>.size else { return nil }
                let cells: [Cell] = column.cells.withUnsafeBytes { bytes in
                    (0..<height).map { index in
                        let bits = UInt64(littleEndian: bytes.loadUnaligned(fromByteOffset: index * 8, as: UInt64.self))
                        return bits == missing ? .missing : .number(Double(bitPattern: bits))
                    }
                }
                columns.append(DateClipboardColumn(display: column.display, format: column.format, cells: cells))
            }
            payload = DateClipboard(text: text, columns: columns, emptyText: packed.emptyText, missingMarker: packed.missingMarker)
        } else { return nil }
        guard payload.text == text, payload.columns.count == width else { return nil }
        if let marker = payload.missingMarker, !ApplicationPreferences.validMissingMarker(marker) { return nil }
        if let mask = payload.emptyText {
            guard mask.count == width * height else { return nil }
            for (offset, flag) in mask.enumerated() where flag != 0 {
                guard flag == 1, kinds[offset % width] == .text,
                      fields[offset / width][offset % width].isEmpty else { return nil }
            }
        }
        for (index, kind) in kinds.enumerated() {
            let column = payload.columns[index]
            guard (kind == .dateSerial) == (column != nil) else { return nil }
            guard let column else { continue }
            guard column.cells.count == height else { return nil }
            if let format = column.format {
                guard format.modern.count == 5, format.legacy14.map({ $0.count == 3 }) ?? true,
                      format.legacy17.map({ $0.count == 4 }) ?? true else { return nil }
            }
            // Extra precision is valid only when it reproduces the visible clipboard value.
            let source = Column(id: "", name: "", kind: .dateSerial, values: [], dateDisplay: column.display)
            for (row, cell) in column.cells.enumerated() {
                let field = fields[row][index]
                switch cell {
                case .missing:
                    guard field.isEmpty || field == (payload.missingMarker ?? "*") else { return nil }
                case .number(let value):
                    guard value.isFinite, WorksheetDates.normalized(value, as: column.display) != nil,
                          source.editingText(for: cell) == field else { return nil }
                case .text: return nil
                }
            }
        }
        return payload
    }

    public mutating func pasteCells(_ text: String, rows selectedRows: IndexSet, columns selectedIDs: [String],
                                    sourceKinds: [Column.Kind]? = nil, dateClipboardData: Data? = nil) throws {
        var fields = try DelimitedWorkbook.clipboardRows(text)
        guard let width = fields.first?.count, width > 0 else { return }
        let dateClipboard = Self.validDateClipboard(dateClipboardData, text: text, kinds: sourceKinds,
                                                    fields: fields)
        if let marker = dateClipboard?.missingMarker, let sourceKinds {
            for column in sourceKinds.indices where sourceKinds[column] != .text {
                for row in fields.indices where fields[row][column] == marker { fields[row][column] = "*" }
            }
        }
        let visible = visibleColumns.map(\.id)
        guard selectedRows.last.map({ $0 < max(rowCount, 1) }) != false,
              selectedIDs.allSatisfy(visible.contains), Set(selectedIDs).count == selectedIDs.count else {
            throw SigmaError.invalid("Некорректное выделение для вставки.")
        }
        let row = selectedRows.first ?? 0
        let column = selectedIDs.first.flatMap { visible.firstIndex(of: $0) } ?? 0
        let repeats = selectedRows.count > 1 || selectedIDs.count > 1
        if repeats, !selectedRows.count.isMultiple(of: fields.count) || !selectedIDs.count.isMultiple(of: width) {
            throw SigmaError.invalid("Блок из буфера не помещается в выделение целиком. Выберите одну ячейку или выделите область, кратную размеру блока.")
        }
        let targetRows = repeats && !selectedRows.isEmpty ? selectedRows : IndexSet(integersIn: row..<(row + fields.count))
        let extra = repeats ? 0 : max(0, column + width - visible.count)
        let height = max(rowCount, (targetRows.last ?? 0) + 1)
        let columnCount = columns.count + extra
        guard columnCount <= 2_048, height <= WorkbookReading.maxCells / max(columnCount, 1) else {
            throw SigmaError.invalid("Вставка превышает допустимый размер листа.")
        }

        var draft = self
        if height > rowCount { try draft.insertRows(count: height - rowCount, at: rowCount) }
        for offset in 0..<extra {
            let source = visible.count - column + offset
            let values = fields.map { $0[source] }
            let kind = sourceKinds?.count == width ? sourceKinds?[source] : nil
            let inferred = sourceKinds?.count != width ? Self.inferredDateDisplay(values) : nil
            try draft.addColumn(name: "", kind: kind ?? (inferred == nil ? DelimitedWorkbook.clipboardKind(values) : .numeric))
        }
        let ids = repeats && !selectedIDs.isEmpty ? selectedIDs : Array(draft.visibleColumns.dropFirst(column).prefix(width).map(\.id))
        var changed: [String] = []
        for (offset, id) in ids.enumerated() {
            let index = try draft.columnIndex(id)
            try draft.requireUnassigned(id)
            var column = draft.columns[index]
            let source = offset % width
            let values = fields.map { $0[source] }
            var wasEmpty = column.dataRowCount == 0
            if wasEmpty, column.kind == .numeric {
                let kind = sourceKinds?.count == width ? sourceKinds?[source] : nil
                if sourceKinds?.count != width, Self.unformattedNumeric(column), let display = Self.inferredDateDisplay(values) {
                    column.kind = .dateSerial
                    column.dateDisplay = display
                } else if Self.unformattedNumeric(column) {
                    column.kind = kind ?? DelimitedWorkbook.clipboardKind(values)
                }
            }
            if wasEmpty, column.kind == .dateSerial, column.dateDisplay == nil,
               let copied = dateClipboard?.columns[source] {
                column.dateDisplay = copied.display
                column.importedDateFormat = copied.format
            }
            for (position, row) in targetRows.enumerated() {
                let value = values[position % values.count]
                let parsed: Cell
                if dateClipboard?.emptyText?[(position % values.count) * width + source] == 1 {
                    guard column.kind == .text else {
                        throw SigmaError.invalid("Пустая строка станет пропуском. Выберите текстовый столбец.")
                    }
                    parsed = .text("")
                } else if column.kind == .text, sourceKinds?.count == width,
                   sourceKinds?[source] != .text, value == "*" {
                    parsed = .missing
                } else if column.kind == .dateSerial, let copied = dateClipboard?.columns[source] {
                    let cell = copied.cells[position % copied.cells.count]
                    if case .number(let number) = cell,
                       WorksheetDates.normalized(number, as: column.dateDisplay ?? .dateTime) == nil {
                        throw SigmaError.invalid("Значение даты или времени не подходит для столбца «\(column.name)».")
                    }
                    parsed = cell
                } else { parsed = try Self.cellValue(value, for: column) }
                if parsed == .missing, !value.isEmpty, column.kind != .text,
                   sourceKinds?.count == width, sourceKinds?[source] == .text {
                    throw SigmaError.invalid("В столбце «\(column.name)» текст станет пропуском. Выберите текстовый столбец.")
                }
                column.values[row] = parsed
                Self.applyPercentageFormat(value, to: &column, whenEmpty: wasEmpty)
                if parsed != .missing { wasEmpty = false }
                if parsed == .missing, !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    column.storedRowCount = max(column.storedRowCount ?? 0, row + 1)
                }
            }
            if column != draft.columns[index] {
                draft.columns[index] = column
                changed.append(id)
            }
        }
        if !changed.isEmpty { draft.recordColumnEdit(changed) }
        self = draft
    }

    private mutating func writeCell(_ value: Cell, row: Int, column index: Int, explicitMissing: Bool) {
        let column = columns[index]
        let storedEnd = explicitMissing ? max(column.storedRowCount ?? 0, row + 1) : column.storedRowCount
        guard value != column.values[row] || storedEnd != column.storedRowCount else { return }
        columns[index].values[row] = value
        columns[index].storedRowCount = storedEnd
        recordColumnEdit([column.id])
    }

    fileprivate mutating func recordColumnEdit(_ ids: [String]?) {
        let previous = dataRevision
        dataRevision = UUID()
        guard let ids, let design = minitabIdentity?.stockDesign, design.compatibleRevision == previous else { return }
        let layout = design.layout
        let roles = layout.factors + [layout.block, layout.center, layout.standardOrder, layout.runOrder,
                                      layout.splitPlot?.wholePlots].compactMap { $0 }
        if Set(roles).isDisjoint(with: ids) {
            minitabIdentity?.stockDesign?.compatibleRevision = dataRevision
        }
    }

    public mutating func insertRows(count: Int, at row: Int) throws {
        guard (0...rowCount).contains(row), count >= 0,
              count <= WorkbookReading.maxCells / max(1, columns.count) - rowCount else {
            throw SigmaError.invalid("Недопустимая позиция или превышен лимит строк листа.")
        }
        guard count > 0 else { return }
        let values = Array(repeating: Cell.missing, count: count)
        for index in columns.indices {
            columns[index].values.insert(contentsOf: values, at: row)
            if let end = columns[index].storedRowCount, row < end {
                columns[index].storedRowCount = end + count
            }
        }
        rowCount += count
        dataRevision = UUID()
    }

    public mutating func insertCells(rows: IndexSet, columns ids: [String]) throws {
        guard let start = rows.first, let last = rows.last, last < rowCount,
              rows.count == last - start + 1, !ids.isEmpty, Set(ids).count == ids.count else {
            throw SigmaError.invalid("Выберите непрерывный диапазон ячеек для вставки.")
        }
        let indices = try ids.map { id in
            try requireUnassigned(id)
            return try columnIndex(id)
        }
        let end = indices.map { columns[$0].dataRowCount }.max() ?? 0
        guard end > start else { return }
        let growth = max(0, rows.count - (rowCount - end))
        try insertRows(count: growth, at: rowCount)
        let blanks = Array(repeating: Cell.missing, count: rows.count)
        for index in indices {
            // Only trailing padding is removed. The longest shifted column determines growth.
            columns[index].values.removeLast(rows.count)
            columns[index].values.insert(contentsOf: blanks, at: start)
            if let stored = columns[index].storedRowCount, stored > start {
                columns[index].storedRowCount = stored + rows.count
            }
        }
        dataRevision = UUID()
    }

    public mutating func deleteRows(_ rows: IndexSet, in columnIDs: [String]? = nil) throws {
        guard let last = rows.last else { return }
        guard last < rowCount else { throw SigmaError.invalid("Выбранные строки отсутствуют на листе.") }
        let indices: [Int]
        if let columnIDs {
            guard !columnIDs.isEmpty, Set(columnIDs).count == columnIDs.count else {
                throw SigmaError.invalid("Выберите столбцы для удаления без повторов.")
            }
            indices = try columnIDs.map { id in
                try requireUnassigned(id)
                return try columnIndex(id)
            }
        } else {
            indices = Array(columns.indices)
        }
        let keep = (0..<rowCount).filter { !rows.contains($0) }
        let wholeSheet = indices.count == columns.count
        let padding = wholeSheet ? [] : Array(repeating: Cell.missing, count: rows.count)
        for index in indices {
            let values = columns[index].values
            if let end = columns[index].storedRowCount {
                columns[index].storedRowCount = end - rows.count(in: 0..<end)
            }
            columns[index].values = keep.map { values[$0] } + padding
        }
        if wholeSheet { rowCount -= rows.count }
        dataRevision = UUID()
    }

    public mutating func addColumn(name: String, kind: Column.Kind) throws {
        let ids = Set(columns.map(\.id))
        guard let next = (1...2_048).first(where: { !ids.contains("C\($0)") }) else {
            throw SigmaError.invalid("Исчерпаны номера столбцов.")
        }
        try addColumn(id: "C\(next)", name: name, kind: kind)
    }

    mutating func addColumn(id: String, name: String, kind: Column.Kind) throws {
        guard columns.count < 2_048, rowCount <= WorkbookReading.maxCells / (columns.count + 1) else {
            throw SigmaError.invalid("Превышен лимит размера листа.")
        }
        guard !columns.contains(where: { $0.id == id }) else {
            throw SigmaError.invalid("Столбец \(id) уже существует.")
        }
        let label = name.trimmingCharacters(in: .whitespacesAndNewlines)
        columns.append(Column(id: id, name: label.isEmpty ? id : label, kind: kind,
                              values: Array(repeating: .missing, count: rowCount)))
        dataRevision = UUID()
    }

    public mutating func moveColumns(_ ids: Set<String>, before destination: String?) throws {
        let moving = columns.filter { ids.contains($0.id) }
        guard !ids.isEmpty, moving.count == ids.count else {
            throw SigmaError.invalid("Выберите существующие столбцы для перемещения.")
        }
        var remaining = columns.filter { !ids.contains($0.id) }
        if let destination {
            guard let index = remaining.firstIndex(where: { $0.id == destination }) else {
                throw SigmaError.invalid("Выберите столбец назначения вне перемещаемой группы.")
            }
            remaining.insert(contentsOf: moving, at: index)
        } else {
            remaining.append(contentsOf: moving)
        }
        guard !zip(columns, remaining).allSatisfy({ $0.id == $1.id }) else { return }
        columns = remaining
        dataRevision = UUID()
    }

    public mutating func renameColumn(id: String, name: String) throws {
        let index = try columnIndex(id)
        columns[index].name = try nonemptyName(name)
    }

    public mutating func deleteColumn(id: String) throws {
        let index = try columnIndex(id)
        if let dependent = formulas?.keys.sorted().first(where: { formulas?[$0]?.dependencies.contains(id) == true }) {
            throw SigmaError.invalid("Столбец \(id) используется формулой \(dependent). Снимите формулу перед удалением.")
        }
        removeFormulas(for: [id])
        invalidateReliabilityDefinitions(referencing: id)
        columns.remove(at: index)
        if let uuid = minitabIdentity?.columns.removeValue(forKey: id) {
            if minitabIdentity?.deletedColumns == nil { minitabIdentity?.deletedColumns = [:] }
            minitabIdentity?.deletedColumns?[id] = uuid
        }
        variabilityInputs = variabilityInputs?.filter { deviation, binding in
            deviation != id && binding.counts != .column(id)
        }.mapValues { binding in
            binding.location == id ? .init(counts: binding.counts, location: nil, archiveType: binding.archiveType,
                                           replicated: binding.replicated) : binding
        }
        if variabilityInputs?.isEmpty == true { variabilityInputs = nil }
        if factorialLayout?.factors.contains(id) == true || factorialLayout?.splitPlot?.wholePlots == id {
            factorialLayout = nil
            variabilityInputs = nil
        }
        if factorialLayout?.block == id { factorialLayout?.block = nil }
        if factorialLayout?.center == id { factorialLayout?.center = nil }
        if factorialLayout?.runOrder == id { factorialLayout?.runOrder = nil }
        if factorialLayout?.standardOrder == id { factorialLayout?.standardOrder = nil }
        if mixturePlan?.columnIDs.contains(id) == true { mixturePlan = nil }
        if taguchiPlan?.columnIDs.contains(id) == true { taguchiPlan = nil }
        if responseSurfacePlan?.columns.factors.contains(id) == true { responseSurfacePlan = nil }
        if responseSurfacePlan?.columns.block == id { responseSurfacePlan?.columns.block = nil }
        if responseSurfacePlan?.columns.center == id { responseSurfacePlan?.columns.center = nil }
        if responseSurfacePlan?.columns.runOrder == id { responseSurfacePlan?.columns.runOrder = nil }
        if responseSurfacePlan?.columns.standardOrder == id { responseSurfacePlan?.columns.standardOrder = nil }
        dataRevision = UUID()
    }

    public var displayVariables: [(id: String, name: String)] {
        var items = columns.map { ($0.id, $0.name) }
        for (id, constant) in (constants ?? [:]).sorted(by: { $0.key < $1.key }) {
            items.append(("K\(id)", constant.name ?? "K\(id)"))
        }
        for id in storedMatrixIDs { items.append(("M\(id)", matrixName(id) ?? "M\(id)")) }
        return items
    }

    public var storedMatrixIDs: [Int] { matrices?.keys.sorted() ?? [] }

    public func matrixColumns(_ id: Int) throws -> [Column] {
        guard let values = matrices?[id] else { throw SigmaError.invalid("На листе нет матрицы M\(id).") }
        return values.enumerated().map { index, column in
            let name = "M\(id) · \(index + 1)"
            return Column(id: name, name: name, kind: .numeric,
                          values: column.map { $0.map(Cell.number) ?? .missing }, storedRowCount: column.count)
        }
    }

    public mutating func storeMatrix(_ columns: [Column], id: Int) throws {
        let rows = columns.map(\.dataRowCount).max() ?? 0
        guard id > 0, rows > 0, columns.count <= WorkbookReading.maxCells / rows,
              columns.allSatisfy({ $0.kind == .numeric }) else {
            throw SigmaError.invalid("Для матрицы нужны числовые столбцы допустимого размера.")
        }
        let values = columns.map { column in
            let numbers = Array(column.values.prefix(rows)).map(\.number)
            return numbers + Array(repeating: nil, count: rows - numbers.count)
        }
        setMatrix(values, id: id)
    }

    mutating func setMatrix(_ values: [[Double?]], id: Int) {
        if matrices?[id] != values {
            var saved = matrices ?? [:]
            saved[id] = values
            matrices = saved
            dataRevision = UUID()
        }
    }

    public mutating func storeNumericColumns(_ output: [Column], replacing destinationIDs: [String]? = nil) throws {
        guard output.allSatisfy({ $0.kind == .numeric }) else {
            throw SigmaError.invalid("Ожидаются числовые результаты одинаковой длины.")
        }
        try storeColumns(output, replacing: destinationIDs, formulaOutput: false)
    }

    public mutating func storeAnalysisColumns(_ output: [Column], replacing destinationIDs: [String]? = nil) throws {
        try storeColumns(output, replacing: destinationIDs, formulaOutput: false)
    }

    private mutating func storeColumns(_ output: [Column], replacing destinationIDs: [String]?, formulaOutput: Bool) throws {
        guard let first = output.first, output.allSatisfy({
            let rows = $0.storedRowCount ?? $0.values.count
            guard (0...$0.values.count).contains(rows) else { return false }
            let kind = $0.kind
            return $0.values.count == first.values.count && $0.values.allSatisfy { cell in
                switch cell {
                case .missing: true
                case .text: kind == .text
                case .number(let number): kind != .text && number.isFinite
                }
            }
        }) else { throw SigmaError.invalid("Тип или длина столбцов не соответствует результату вычисления.") }
        let destinations = try destinationIDs.map { ids in
            guard ids.count == output.count, Set(ids).count == ids.count else {
                throw SigmaError.invalid("Укажите отдельный столбец для каждого ряда результатов.")
            }
            if !formulaOutput { try ids.forEach(requireUnassigned) }
            return try ids.map(columnIndex)
        }
        let totalColumns = columns.count + (destinations == nil ? output.count : 0)
        let totalRows = max(rowCount, first.values.count)
        guard totalColumns <= 2_048, totalRows <= WorkbookReading.maxCells / totalColumns else {
            throw SigmaError.invalid("Превышен лимит размера листа.")
        }
        var draft = self
        try draft.insertRows(count: totalRows - rowCount, at: rowCount)
        for (offset, values) in output.enumerated() {
            let index: Int
            if let destinations {
                index = destinations[offset]
            } else {
                try draft.addColumn(name: values.name, kind: values.kind)
                index = draft.columns.count - 1
            }
            if values.fixedDecimalPlaces != nil || values.currencyFormat != nil || values.kind != .numeric {
                draft.columns[index].numericNotation = values.numericNotation
                draft.columns[index].fixedDecimalPlaces = values.fixedDecimalPlaces
                draft.columns[index].currencyFormat = values.currencyFormat
            }
            draft.columns[index].kind = values.kind
            draft.columns[index].dateDisplay = values.dateDisplay
            if let order = values.levelOrder { draft.columns[index].levelOrder = order }
            draft.columns[index].values = values.values + Array(repeating: .missing, count: totalRows - values.values.count)
            draft.columns[index].storedRowCount = values.storedRowCount ?? values.values.count
        }
        if draft != self {
            let sameKinds = destinations?.allSatisfy { columns[$0].kind == draft.columns[$0].kind } == true
            draft.recordColumnEdit(sameKinds ? destinationIDs : nil)
            self = draft
        }
    }

    mutating func storeValue(_ value: SessionCalculator.Value, at id: String, row: Int? = nil,
                             formulaOutput: Bool = false) throws {
        if !formulaOutput { try requireUnassigned(id) }
        if let key = try SessionCalculator.constantID(.init(value: id)) {
            guard row == nil, let cell = value.scalarCell else {
                throw SigmaError.invalid("В константу K\(key) можно сохранить одно значение.")
            }
            var constants = constants ?? [:]
            constants[key] = value.kind == .text
                ? StoredConstant(value: nil, text: cell.editingText, name: constants[key]?.name)
                : StoredConstant(value: cell.number, name: constants[key]?.name)
            self.constants = constants
            return
        }
        guard let row else {
            let output = Column(id: id, name: id, kind: value.kind, values: value.cells, dateDisplay: value.dateDisplay)
            try storeColumns([output], replacing: [id], formulaOutput: formulaOutput)
            return
        }
        let index = try columnIndex(id)
        guard var cell = value.scalarCell, row > 0 else { throw SigmaError.invalid("В ячейку можно сохранить одно значение.") }
        let target = columns[index]
        let kind = target.kind == .dateSerial && value.kind == .numeric ? .dateSerial : value.kind
        let changesKind = target.kind != kind
        if changesKind {
            guard target.kind != .dateSerial, target.values.allSatisfy({ $0 == .missing }) else {
                throw SigmaError.invalid("Тип значения не подходит для ячейки столбца \(id).")
            }
        }
        let display = changesKind ? value.dateDisplay : target.dateDisplay
        if kind == .dateSerial, let serial = cell.number {
            guard let normalized = WorksheetDates.normalized(serial, as: display ?? .dateTime) else {
                throw SigmaError.invalid("Дата или время выходят за диапазон столбца \(id).")
            }
            cell = .number(normalized)
        }
        try insertRows(count: max(0, row - rowCount), at: rowCount)
        if changesKind {
            columns[index].numericNotation = nil
            columns[index].fixedDecimalPlaces = nil
            columns[index].currencyFormat = nil
            columns[index].kind = kind
            columns[index].dateDisplay = display
            dataRevision = UUID()
        }
        writeCell(cell, row: row - 1, column: index, explicitMissing: cell == .missing)
    }

    static func sortedRowIndices(count: Int, keys: [Column], descending: Set<String>) -> [Int] {
        let locale = Locale(identifier: "en_US_POSIX")
        let orders = keys.map { key in
            Dictionary((key.levelOrder ?? []).enumerated().map { ($0.element, $0.offset) }, uniquingKeysWith: min)
        }
        return (0..<count).sorted { left, right in
            for (index, key) in keys.enumerated() {
                let a = key.values[left], b = key.values[right]
                if a == b { continue }
                let ascending = !descending.contains(key.id)
                if a == .missing || b == .missing {
                    return key.kind == .text && ascending ? a == .missing : b == .missing
                }
                let order: ComparisonResult
                switch (a, b) {
                case let (.number(x), .number(y)): order = x < y ? .orderedAscending : .orderedDescending
                case let (.text(x), .text(y)):
                    let ai = orders[index][a] ?? Int.max, bi = orders[index][b] ?? Int.max
                    if ai != bi { return ascending ? ai < bi : ai > bi }
                    let folded = x.compare(y, options: .caseInsensitive, locale: locale)
                    order = folded == .orderedSame ? y.compare(x, options: .literal) : folded
                default: continue
                }
                if order != .orderedSame { return ascending ? order == .orderedAscending : order == .orderedDescending }
            }
            return left < right
        }
    }

    public mutating func sortRows(by columnID: String, ascending: Bool) throws {
        let column = columns[try columnIndex(columnID)]
        let rows = Self.sortedRowIndices(count: rowCount, keys: [column], descending: ascending ? [] : [columnID])
        guard !rows.elementsEqual(0..<rowCount) else { return }
        for index in columns.indices {
            let values = columns[index].values
            if let end = columns[index].storedRowCount {
                columns[index].storedRowCount = rows.lastIndex(where: { $0 < end }).map { $0 + 1 } ?? 0
            }
            columns[index].values = rows.map { values[$0] }
        }
        dataRevision = UUID()
    }

    private func columnIndex(_ id: String) throws -> Int {
        guard let index = columns.firstIndex(where: { $0.id == id }) else {
            throw SigmaError.invalid("Столбец отсутствует на листе.")
        }
        return index
    }
}

extension Workbook {
    public mutating func preserveSheetIdentifiers(from other: Workbook) {
        if let allocated = other.nextSheetID { nextSheetID = max(allocated, nextSheetID ?? 0) }
    }

    public mutating func replaceSheet(_ sheet: Worksheet, preservingRevisionWhenAppending: Bool = false,
                                      preservingRevisionWhenPadding: Bool = false,
                                      preservingRevisionWhenAddingConstants: Bool = false,
                                      cancellation: () throws -> Void = {}) throws {
        let index = try sheetIndex(sheet.id)
        let previous = sheets[index]
        var sheet = sheet
        try sheet.refreshFormulas(previous: previous, manual: usesManualFormulas, cancellation: cancellation)
        if preservingRevisionWhenAppending,
           sheet.constants == previous.constants
            || (preservingRevisionWhenAddingConstants && (previous.constants?.allSatisfy { sheet.constants?[$0.key] == $0.value } ?? true)),
           sheet.formulas == previous.formulas,
           (previous.matrices?.allSatisfy { sheet.matrices?[$0.key] == $0.value } ?? true) {
            let prefix = sheet.columns.prefix(previous.columns.count)
            if sheet.rowCount == previous.rowCount, prefix.elementsEqual(previous.columns) {
                sheet.dataRevision = previous.dataRevision
            } else if preservingRevisionWhenPadding, sheet.rowCount > previous.rowCount,
                      prefix.count == previous.columns.count,
                      zip(prefix, previous.columns).allSatisfy({ current, original in
                          guard current.values.dropFirst(previous.rowCount).allSatisfy({ $0 == .missing }) else { return false }
                          var snapshot = current
                          snapshot.values = Array(current.values.prefix(previous.rowCount))
                          return snapshot == original
                      }) {
                sheet.dataRevision = previous.dataRevision
            }
        }
        if sheet.dataRevision == previous.dataRevision {
            let constantIDs = Set(previous.constants?.keys.map { $0 } ?? [])
                .union(sheet.constants?.keys.map { $0 } ?? [])
            let changedExisting = constantIDs.contains { id in
                guard let old = previous.resolvedConstant(id) else { return false }
                guard let current = sheet.resolvedConstant(id) else { return true }
                return old.value != current.value || old.text != current.text
            }
            if changedExisting {
                let settings = sheet.minitabIdentity?.taguchiSettings
                sheet.recordColumnEdit([])
                if let settings, settings.compatibleRevision == previous.dataRevision {
                    sheet.minitabIdentity?.taguchiSettings?.compatibleRevision = sheet.dataRevision
                }
            }
        }
        var replacement = sheets
        replacement[index] = sheet
        try Self.checkDimensions(replacement)
        sheets = replacement
    }

    public mutating func setFormulaCalculation(manual: Bool, cancellation: () throws -> Void) throws {
        if !manual { try recalculateFormulas(cancellation: cancellation) }
        manualFormulaCalculation = manual ? true : nil
    }

    public mutating func recalculateFormulas(cancellation: () throws -> Void) throws {
        let calculated = try sheets.map { sheet in
            var draft = sheet
            try draft.refreshFormulas(previous: sheet, manual: false, recalculateAll: true, cancellation: cancellation)
            return draft
        }
        try Self.checkDimensions(calculated)
        sheets = calculated
    }

    public mutating func addSheet(name: String, enterAcross: Bool = false, columnWidth: Int? = nil) throws -> Int {
        var sheet = Worksheet(blankWithID: 0, name: try nonemptyName(name))
        if let columnWidth {
            guard (1...80).contains(columnWidth) else { throw SigmaError.invalid("Укажите ширину от 1 до 80 символов.") }
            sheet.defaultColumnWidth = columnWidth
        }
        if enterAcross { sheet.enterAcross = true }
        return try appendSheet(sheet)
    }

    public mutating func addSheet(name: String, columns: [Column], factorialLayout: FactorialAnalysis.Layout? = nil,
                                  responseSurfacePlan: ResponseSurfaceAnalysis.Layout? = nil,
                                  mixturePlan: MixtureDesign.Layout? = nil, taguchiPlan: TaguchiDesign.Layout? = nil) throws -> Int {
        var sheet = Worksheet(id: 0, name: try nonemptyName(name), rowCount: columns.first?.values.count ?? 0, columns: columns)
        sheet.factorialLayout = factorialLayout
        sheet.responseSurfacePlan = responseSurfacePlan
        sheet.mixturePlan = mixturePlan
        sheet.taguchiPlan = taguchiPlan
        return try appendSheet(sheet)
    }

    public mutating func appendImportedWorksheets(from source: SigmaProject) throws -> [AnalysisRun] {
        var names = Set(sheets.map { $0.name.lowercased() })
        let additions = source.workbook.sheets.map { original in
            var copy = original
            var number = 2
            while !names.insert(copy.name.lowercased()).inserted {
                copy.name = original.name + " (\(number))"
                number += 1
            }
            copy.minitabIdentity = original.minitabIdentity.map { identity in
                .init(uri: nil, id: nil, columns: [:], columnOrder: identity.columnOrder,
                      createdDate: identity.createdDate, stockDesign: identity.stockDesign,
                      taguchiSettings: identity.taguchiSettings)
            }
            copy.matrixIdentities = original.matrixIdentities?.mapValues {
                .init(name: $0.name, uuid: UUID().uuidString.lowercased())
            }
            return copy
        }
        try appendSheets(additions)
        unhandled += source.workbook.unhandled
        let imported = Dictionary(zip(additions.map(\.id), sheets.suffix(additions.count)), uniquingKeysWith: { first, _ in first })
        return source.runs.compactMap { run in
            guard let id = run.worksheetID, let sheet = imported[id] else { return nil }
            var copy = run
            copy.id = UUID()
            copy.worksheet = sheet.name
            copy.worksheetID = sheet.id
            if !source.isOutdated(run) { copy.worksheetRevision = sheet.dataRevision }
            return copy
        }
    }

    public mutating func duplicateSheet(id: Int) throws -> Int {
        var sheet = sheets[try sheetIndex(id)]
        let base = sheet.name + " — копия"
        let names = Set(sheets.map { $0.name.lowercased() })
        var suffix = 1
        sheet.name = base
        while names.contains(sheet.name.lowercased()) {
            suffix += 1
            sheet.name = base + " (\(suffix))"
        }
        if let identity = sheet.minitabIdentity, let settings = identity.taguchiSettings,
           settings.compatibleRevision == sheet.dataRevision {
            sheet.minitabIdentity = .init(uri: nil, id: nil, columns: [:], columnOrder: identity.columnOrder,
                                          taguchiSettings: settings)
        } else {
            sheet.minitabIdentity = nil
        }
        sheet.matrixIdentities = sheet.matrixIdentities?.mapValues {
            .init(name: $0.name, uuid: UUID().uuidString.lowercased())
        }
        return try appendSheet(sheet)
    }

    public mutating func renameSheet(id: Int, name: String) throws {
        let index = try sheetIndex(id)
        sheets[index].name = try nonemptyName(name)
    }

    public mutating func deleteSheet(id: Int) throws {
        guard sheets.count > 1 else { throw SigmaError.invalid("В проекте должен остаться хотя бы один лист.") }
        let index = try sheetIndex(id)
        if nextSheetID == nil { nextSheetID = try availableSheetID() }
        sheets.remove(at: index)
    }

    private mutating func appendSheet(_ source: Worksheet) throws -> Int {
        try appendSheets([source])
        return sheets[sheets.count - 1].id
    }

    mutating func appendSheets(_ additions: [Worksheet]) throws {
        guard !additions.isEmpty else { return }
        var id = try availableSheetID()
        guard additions.count <= Int.max - id else { throw SigmaError.invalid("Исчерпаны номера листов.") }
        var replacement = sheets
        for var sheet in additions {
            sheet.id = id
            let previous = sheet.dataRevision
            sheet.dataRevision = UUID()
            if sheet.minitabIdentity?.taguchiSettings?.compatibleRevision == previous {
                sheet.minitabIdentity?.taguchiSettings?.compatibleRevision = sheet.dataRevision
            }
            replacement.append(sheet)
            id += 1
        }
        try Self.checkDimensions(replacement)
        sheets = replacement
        nextSheetID = id
    }

    private func availableSheetID() throws -> Int {
        let maximum = sheets.map(\.id).max() ?? -1
        guard maximum < Int.max else { throw SigmaError.invalid("Исчерпаны номера листов.") }
        return max(0, maximum + 1, nextSheetID ?? 0)
    }

    private func sheetIndex(_ id: Int) throws -> Int {
        guard let index = sheets.firstIndex(where: { $0.id == id }) else {
            throw SigmaError.invalid("Лист не найден.")
        }
        return index
    }

    static func checkDimensions(_ sheets: [Worksheet]) throws {
        for sheet in sheets where !sheet.reliabilityDefinitions.isEmpty {
            try ReliabilityDataDefinition.validateArchive(sheet.reliabilityDefinitions)
        }
        var remaining = WorkbookReading.maxCells
        var ids = Set<Int>()
        for sheet in sheets {
            let columnCount = sheet.columns.count
            guard ids.insert(sheet.id).inserted, sheet.rowCount >= 0, columnCount <= 2_048,
                  sheet.rowCount <= remaining / max(1, columnCount),
                  Set(sheet.columns.map(\.id)).count == columnCount,
                  sheet.constants?.allSatisfy({ id, constant in
                      (1...1_000).contains(id) && (constant.value?.isFinite ?? true) &&
                          (constant.text == nil || constant.value == nil)
                  }) ?? true,
                  sheet.columns.allSatisfy({ column in
                      (column.dateDisplay == nil || column.kind == .dateSerial) &&
                          column.values.count == sheet.rowCount &&
                          (0...sheet.rowCount).contains(column.storedRowCount ?? 0)
                  }) else {
                throw SigmaError.invalid("Некорректная структура листов или превышен лимит ячеек проекта.")
            }
            remaining -= sheet.rowCount * max(1, columnCount)
            for (id, matrix) in sheet.matrices ?? [:] {
                guard id > 0, let rows = matrix.first?.count, rows > 0, matrix.count <= remaining / rows,
                      matrix.allSatisfy({ column in
                          column.count == rows && column.allSatisfy { $0?.isFinite != false }
                      }) else {
                    throw SigmaError.invalid("Некорректная структура матрицы или превышен лимит ячеек проекта.")
                }
                remaining -= rows * matrix.count
            }
        }
    }
}

private func nonemptyName(_ name: String) throws -> String {
    let value = name.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !value.isEmpty else { throw SigmaError.invalid("Введите название.") }
    return value
}
