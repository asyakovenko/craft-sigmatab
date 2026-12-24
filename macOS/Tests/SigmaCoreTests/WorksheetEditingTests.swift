import XCTest
import CryptoKit
@testable import SigmaCore

final class WorksheetEditingTests: XCTestCase {

    func testClipboardKeepsEmptyTextDistinctFromMissingAndRejectsNumericOverwrite() throws {
        let cells: [Cell] = [.text(""), .missing, .text("x")]
        let source = Worksheet(id: 0, name: "Source", rowCount: 3, columns: [
            Column(id: "C1", name: "Text", kind: .text, values: cells)
        ])
        let text = "\"\"\n\"\"\nx"
        let rows = IndexSet(integersIn: 0..<3)
        let payload = try source.dateClipboardData(rows: rows, columns: ["C1"], text: text)
        var target = Worksheet(id: 1, name: "Target", rowCount: 6, columns: [
            Column(id: "C1", name: "Text", kind: .text, values: Array(repeating: .missing, count: 6))
        ])
        try target.pasteCells(text, rows: IndexSet(integersIn: 0..<6), columns: ["C1"],
                              sourceKinds: [.text], dateClipboardData: payload)
        XCTAssertEqual(target.columns[0].values, cells + cells)
        var numeric = Worksheet(id: 2, name: "Target", rowCount: 1, columns: [
            Column(id: "C1", name: "Number", kind: .numeric, values: [.number(42)])
        ])
        let single = try source.dateClipboardData(rows: IndexSet(integer: 0), columns: ["C1"], text: "\"\"")
        XCTAssertThrowsError(try numeric.pasteCells("\"\"", rows: IndexSet(integer: 0), columns: ["C1"],
                                                    sourceKinds: [.text], dateClipboardData: single))
        XCTAssertEqual(numeric.columns[0].values, [.number(42)])
        try target.pasteCells("other", rows: IndexSet(integer: 0), columns: ["C1"], sourceKinds: [.text], dateClipboardData: single)
        XCTAssertEqual(target.columns[0].values[0], .text("other"))
    }


    func testPackedEmptyTextMaskRequiresMatchingSizeFlagsAndFields() throws {
        let text = "\"\"\nx"
        for flags: [UInt8] in [[1, 0], [1], [2, 0], [1, 1]] {
            let object: [String: Any] = [
                "version": 2, "textDigest": Data(SHA256.hash(data: Data(text.utf8))).base64EncodedString(),
                "columns": [NSNull()], "emptyText": Data(flags).base64EncodedString()
            ]
            var target = Worksheet(id: 0, name: "Target", rowCount: 2, columns: [
                Column(id: "C1", name: "Text", kind: .text, values: [.missing, .missing])
            ])
            try target.pasteCells(text, rows: IndexSet(integer: 0), columns: ["C1"], sourceKinds: [.text],
                                  dateClipboardData: JSONSerialization.data(withJSONObject: object))
            XCTAssertEqual(target.columns[0].values, [flags == [1, 0] ? .text("") : .missing, .text("x")])
        }
    }

    func testPackedDateClipboardValidatesDataAndText() throws {
        let value = 45_659.123_456_789_123
        let source = Column(id: "C1", name: "Date", kind: .dateSerial,
                            values: [.number(value), .missing], dateDisplay: .dateTime)
        let text = source.editingText(for: .number(value)) + "\n\"\""
        func packed(_ bits: [UInt64], digest: Data? = nil) throws -> Data {
            var bytes = Data()
            for bitPattern in bits {
                var littleEndian = bitPattern.littleEndian
                withUnsafeBytes(of: &littleEndian) { bytes.append(contentsOf: $0) }
            }
            let object: [String: Any] = ["version": 2,
                "textDigest": (digest ?? Data(SHA256.hash(data: Data(text.utf8)))).base64EncodedString(),
                "columns": [["display": "dateTime", "cells": bytes.base64EncodedString()]]]
            return try JSONSerialization.data(withJSONObject: object)
        }
        func paste(_ payload: Data) throws -> Worksheet {
            var target = Worksheet(id: 0, name: "Target", rowCount: 2, columns: [
                Column(id: "C1", name: "Date", kind: .dateSerial, values: [.missing, .missing], dateDisplay: .dateTime)
            ])
            try target.pasteCells(text, rows: IndexSet(integer: 0), columns: ["C1"],
                                  sourceKinds: [.dateSerial], dateClipboardData: payload)
            return target
        }
        let missing = UInt64(0x7ff8_0000_0000_0000)
        let valid = try packed([value.bitPattern, missing])
        XCTAssertEqual(try paste(valid).columns[0].values, [.number(value), .missing])
        for payload in [try packed([missing, missing]),
                        try packed([(value + 1).bitPattern, missing]),
                        try packed([value.bitPattern, value.bitPattern]),
                        try packed([value.bitPattern]),
                        try packed([Double.nan.bitPattern | 1, missing]),
                        try packed([value.bitPattern, missing], digest: Data(repeating: 0, count: 32))] {
            let restored = try paste(payload)
            XCTAssertEqual(restored.columns[0].values[0].number, WorksheetDates.parse(source.editingText(for: .number(value))))
            XCTAssertNotEqual(restored.columns[0].values[0].number, value)
            XCTAssertEqual(restored.columns[0].values[1], .missing)
        }
    }

    func testDateClipboardCannotReplaceVisibleDateWithDifferentDayOrMissing() throws {
        let row = IndexSet(integer: 0)
        for hidden in [Cell.number(45_660), .missing] {
            let column = Column(id: "C1", name: "Date", kind: .dateSerial, values: [hidden], dateDisplay: .date)
            var sheet = Worksheet(id: 1, name: "Target", rowCount: 1, columns: [column])
            let text = column.editingText(for: .number(45_659))
            let data = try XCTUnwrap(sheet.dateClipboardData(rows: row, columns: ["C1"], text: text))
            try sheet.pasteCells(text, rows: row, columns: ["C1"], sourceKinds: [.dateSerial], dateClipboardData: data)
            XCTAssertEqual(sheet.columns[0].values, [.number(45_659)])
        }
    }

    func testLargeDateClipboardRetainsExactValues() throws {
        let count = 1_000_000
        let value = 45_659.123_456_789_123
        var values = Array(repeating: Cell.number(value), count: count)
        values[1] = .number(value.nextUp)
        values[2] = .missing
        let column = Column(id: "C1", name: "Date", kind: .dateSerial,
                            values: values, dateDisplay: .dateTime)
        let source = Worksheet(id: 0, name: "Source", rowCount: count, columns: [column])
        let line = column.editingText(for: .number(value))
        let text = line + "\n" + column.editingText(for: values[1]) + "\n\"\"\n"
            + String(repeating: line + "\n", count: count - 4) + line
        let payload = try XCTUnwrap(source.dateClipboardData(rows: IndexSet(integersIn: 0..<count), columns: ["C1"], text: text))
        XCTAssertLessThanOrEqual(payload.count, WorkbookReading.maxFile)
        var target = Worksheet(id: 1, name: "Target", rowCount: count, columns: [
            Column(id: "C1", name: "Target", kind: .numeric, values: Array(repeating: .missing, count: count))
        ])
        try target.pasteCells(text, rows: IndexSet(integer: 0), columns: ["C1"], sourceKinds: [.dateSerial], dateClipboardData: payload)
        XCTAssertEqual(target.columns[0].values.first, .number(value))
        XCTAssertEqual(target.columns[0].values[1], .number(value.nextUp))
        XCTAssertEqual(target.columns[0].values[2], .missing)
        XCTAssertTrue(target.columns[0].values.dropFirst(3).allSatisfy { $0 == .number(value) })
        XCTAssertEqual(target.columns[0].values.last, .number(value))
        XCTAssertEqual(target.columns[0].dataRowCount, count)
    }

    func testDateClipboardPreservesFiveModesExactValuesAndMasks() throws {
        for display in [Column.DateDisplay.date, .dateTime, .time, .elapsedHours, .elapsedMinutes] {
            let value: Double = display == .date || display == .dateTime ? 45_659.123_456_789_123
                : display == .time ? 0.123_456_789_123 : -2.123_456_789_123
            var column = Column(id: "C1", name: "Original", kind: .dateSerial,
                                values: [.number(value), .missing], dateDisplay: display)
            column.importedDateFormat = display == .date
                ? .init(modern: [1_107_574_802, 0, 0, 0, 3_801_133], legacy14: nil, legacy17: nil)
                : MinitabWorksheetWriting.dateFormat(display)
            let source = Worksheet(id: 0, name: "Source", rowCount: 2, columns: [column])
            let text = column.editingText(for: .number(value)) + "\n\"\""
            let payload = try XCTUnwrap(source.dateClipboardData(rows: IndexSet(integersIn: 0..<2), columns: ["C1"], text: text))
            var destination = Worksheet(id: 1, name: "Destination", rowCount: 2,
                                        columns: [Column(id: "C1", name: "Target", kind: .numeric, values: [.missing, .missing])])
            try destination.pasteCells(text, rows: IndexSet(integer: 0), columns: ["C1"], sourceKinds: [.dateSerial], dateClipboardData: payload)
            let restored = destination.columns[0]
            XCTAssertEqual(restored.kind, .dateSerial)
            XCTAssertEqual(restored.dateDisplay, display)
            XCTAssertEqual(restored.importedDateFormat, column.importedDateFormat)
            XCTAssertEqual(restored.values, column.values)
            let project = try SigmaProject.decode(SigmaProject(workbook: Workbook(name: "Target", sheets: [destination])).encode())
            XCTAssertEqual(project.workbook.sheets[0].columns[0].values, column.values)
            for (data, isProject) in [(try MinitabWorksheetWriting.encode(destination), false),
                                      (try MinitabProjectWriting.encode(project), true)] {
                let reopened = try WorkbookReading.readMinitab(data, isProject: isProject)
                XCTAssertEqual(reopened.sheets[0].columns[0].values, column.values)
                XCTAssertEqual(reopened.sheets[0].columns[0].dateDisplay, display)
                XCTAssertEqual(reopened.sheets[0].columns[0].importedDateFormat, column.importedDateFormat)
            }
        }
    }

    func testDateClipboardKeepsMixedColumnsAndCreatesTargets() throws {
        let value = 45_659.123_456_789_123
        let date = Column(id: "C1", name: "Date", kind: .dateSerial, values: [.number(value)], dateDisplay: .dateTime)
        let label = Column(id: "C2", name: "Label", kind: .text, values: [.text("line")])
        let source = Worksheet(id: 0, name: "Source", rowCount: 1, columns: [date, label])
        let text = date.editingText(for: .number(value)) + "\tline"
        let payload = try XCTUnwrap(source.dateClipboardData(rows: IndexSet(integer: 0), columns: ["C1", "C2"], text: text))
        var target = Worksheet(id: 1, name: "Target", rowCount: 1,
                               columns: [Column(id: "C1", name: "Target", kind: .numeric, values: [.missing])])
        try target.pasteCells(text, rows: IndexSet(integer: 0), columns: ["C1"], sourceKinds: [.dateSerial, .text], dateClipboardData: payload)
        XCTAssertEqual(target.columns.map(\.kind), [.dateSerial, .text])
        XCTAssertEqual(target.columns[0].dateDisplay, .dateTime)
        XCTAssertEqual(target.columns[0].values[0], .number(value))
        XCTAssertEqual(target.columns[1].values[0], .text("line"))
    }

    func testDateClipboardRejectsStaleAndMalformedPayload() throws {
        let value = 45_659.123_456_789_123
        let secret = 46_001.987_654_321
        let column = Column(id: "C1", name: "Date", kind: .dateSerial,
                            values: [.number(value), .number(secret)], dateDisplay: .dateTime)
        let sheet = Worksheet(id: 0, name: "Source", rowCount: 2, columns: [column])
        let text = column.editingText(for: .number(value))
        let payload = try XCTUnwrap(sheet.dateClipboardData(rows: IndexSet(integer: 0), columns: ["C1"], text: text))
        XCTAssertFalse(String(decoding: payload, as: UTF8.self).contains(String(secret)))
        func target() -> Worksheet {
            Worksheet(id: 1, name: "Target", rowCount: 1,
                      columns: [Column(id: "C1", name: "Target", kind: .dateSerial, values: [.missing], dateDisplay: .dateTime)])
        }
        var stale = target()
        let replacement = "2025-01-03 01:02:03"
        try stale.pasteCells(replacement, rows: IndexSet(integer: 0), columns: ["C1"], sourceKinds: [.dateSerial], dateClipboardData: payload)
        XCTAssertEqual(stale.columns[0].values[0].number, WorksheetDates.parse(replacement))
        XCTAssertNotEqual(stale.columns[0].values[0].number, value)
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: payload) as? [String: Any])
        var columns = try XCTUnwrap(object["columns"] as? [[String: Any]])
        columns[0]["cells"] = [["number": ["_0": 1e50]]]
        object["columns"] = columns
        let forged = try JSONSerialization.data(withJSONObject: object)
        var malformed = target()
        try malformed.pasteCells(text, rows: IndexSet(integer: 0), columns: ["C1"], sourceKinds: [.dateSerial], dateClipboardData: forged)
        XCTAssertEqual(malformed.columns[0].values[0].number, WorksheetDates.parse(text))
        XCTAssertNotEqual(malformed.columns[0].values[0].number, value)
        var explicitText = Worksheet(id: 2, name: "Text", rowCount: 1,
                                    columns: [Column(id: "C1", name: "Text", kind: .numeric, values: [.missing])])
        try explicitText.pasteCells(text, rows: IndexSet(integer: 0), columns: ["C1"], sourceKinds: [.text], dateClipboardData: payload)
        XCTAssertEqual(explicitText.columns[0].values[0], .text(text))
        var fixed = Column(id: "C1", name: "Numeric", kind: .numeric, values: [.missing])
        fixed.fixedDecimalPlaces = 2
        var numeric = Worksheet(id: 3, name: "Numeric", rowCount: 1, columns: [fixed])
        let before = numeric
        XCTAssertThrowsError(try numeric.pasteCells(text, rows: IndexSet(integer: 0), columns: ["C1"], sourceKinds: [.dateSerial], dateClipboardData: payload))
        XCTAssertEqual(numeric, before)
    }

    func testDateClipboardRejectsValuesOutsideDestinationRange() throws {
        let duration = -1_000_000.0
        let column = Column(id: "C1", name: "Duration", kind: .dateSerial,
                            values: [.number(duration)], dateDisplay: .elapsedHours)
        let source = Worksheet(id: 0, name: "Source", rowCount: 1, columns: [column])
        let text = column.editingText(for: .number(duration))
        let payload = try XCTUnwrap(source.dateClipboardData(rows: IndexSet(integer: 0), columns: ["C1"], text: text))
        let targetColumn = Column(id: "C1", name: "Date", kind: .dateSerial, values: [.number(45_659)], dateDisplay: .date)
        var target = Worksheet(id: 1, name: "Target", rowCount: 1, columns: [targetColumn])
        let before = target
        XCTAssertThrowsError(try target.pasteCells(text, rows: IndexSet(integer: 0), columns: ["C1"], sourceKinds: [.dateSerial], dateClipboardData: payload))
        XCTAssertEqual(target, before)
    }

    func testDateClipboardRepeatsAndKeepsDestinationFormat() throws {
        let value = 45_659.123_456_789_123
        let sourceColumn = Column(id: "C1", name: "Date", kind: .dateSerial,
                                  values: [.number(value), .missing], dateDisplay: .dateTime)
        let source = Worksheet(id: 0, name: "Source", rowCount: 2, columns: [sourceColumn])
        let text = sourceColumn.editingText(for: .number(value)) + "\n\"\""
        let payload = try XCTUnwrap(source.dateClipboardData(rows: IndexSet(integersIn: 0..<2), columns: ["C1"], text: text))
        var targetColumn = Column(id: "C1", name: "Target", kind: .dateSerial,
                                  values: Array(repeating: .missing, count: 4), dateDisplay: .date)
        let mask = MinitabWorksheetWriting.dateFormat(.date)
        targetColumn.importedDateFormat = mask
        var target = Worksheet(id: 1, name: "Target", rowCount: 4, columns: [targetColumn])
        try target.pasteCells(text, rows: IndexSet(integersIn: 0..<4), columns: ["C1"], sourceKinds: [.dateSerial], dateClipboardData: payload)
        XCTAssertEqual(target.columns[0].dateDisplay, .date)
        XCTAssertEqual(target.columns[0].importedDateFormat, mask)
        XCTAssertEqual(target.columns[0].values, [.number(value), .missing, .number(value), .missing])
    }

    func testEmptyColumnInfersDateAndTimeOnCellInput() throws {
        let columns = (1...6).map { Column(id: "C\($0)", name: "C\($0)", kind: .numeric, values: [.missing, .missing]) }
        var sheet = Worksheet(id: 0, name: "Input", rowCount: 2, columns: columns)
        try sheet.editCell(row: 0, columnID: "C1", text: "1:17")
        try sheet.editCell(row: 1, columnID: "C1", text: "2:03")
        try sheet.editCell(row: 0, columnID: "C2", text: "2025-03-04")
        try sheet.editCell(row: 0, columnID: "C3", text: "2025-03-04 08:34")
        try sheet.editCell(row: 0, columnID: "C4", text: "1:17 PM")
        XCTAssertEqual(sheet.columns.prefix(4).map(\.dateDisplay), [.elapsedHours, .date, .dateTime, .time])
        XCTAssertEqual(try XCTUnwrap(sheet.columns[0].values[0].number), 77.0 / 1_440, accuracy: 1e-12)
        XCTAssertEqual(try XCTUnwrap(sheet.columns[3].values[0].number), 797.0 / 1_440, accuracy: 1e-12)
        sheet.columns[4].fixedDecimalPlaces = 2
        let snapshot = sheet
        XCTAssertThrowsError(try sheet.editCell(row: 0, columnID: "C5", text: "1:17"))
        XCTAssertEqual(sheet, snapshot)
        try sheet.editCell(row: 0, columnID: "C6", text: "1")
        let populated = sheet
        XCTAssertThrowsError(try sheet.editCell(row: 1, columnID: "C6", text: "1:17"))
        XCTAssertEqual(sheet, populated)
    }

    func testDateInferencePreservesTextAndFormattedNumbers() throws {
        let empty = [Cell.missing, .missing]
        let text = Column(id: "C1", name: "Text", kind: .text, values: empty)
        var numeric = Column(id: "C2", name: "Numeric", kind: .numeric, values: empty)
        numeric.fixedDecimalPlaces = 2
        let blank = Column(id: "C3", name: "Blank", kind: .numeric, values: empty)
        var sheet = Worksheet(id: 0, name: "Input", rowCount: 2, columns: [text, numeric, blank])
        try sheet.editCell(row: 0, columnID: "C1", text: "1:17")
        XCTAssertEqual(sheet.columns[0].values[0], .text("1:17"))
        let before = sheet
        XCTAssertThrowsError(try sheet.pasteCells("1:17", rows: IndexSet(integer: 0), columns: ["C2"]))
        XCTAssertEqual(sheet, before)
        try sheet.pasteCells("1:17", rows: IndexSet(integer: 0), columns: ["C3"], sourceKinds: [.text])
        XCTAssertEqual(sheet.columns[2].kind, .text)
        XCTAssertEqual(sheet.columns[2].values[0], .text("1:17"))
        let invalid = sheet
        XCTAssertThrowsError(try sheet.editCell(row: 1, columnID: "C2", text: "12:99"))
        XCTAssertEqual(sheet, invalid)
    }

    func testPastedDatesAndDurationsStayTypedAcrossProjects() throws {
        let column = Column(id: "C1", name: "Duration", kind: .numeric, values: [.missing, .missing, .missing])
        var sheet = Worksheet(id: 0, name: "Input", rowCount: 3, columns: [column])
        try sheet.pasteCells("1:17\t2025-03-04\n2:03\t2025-03-05 08:34", rows: IndexSet(integer: 0), columns: ["C1"])
        XCTAssertEqual(sheet.columns.map(\.dateDisplay), [.elapsedHours, .dateTime])
        XCTAssertEqual(try XCTUnwrap(sheet.columns[0].values[1].number), 123.0 / 1_440, accuracy: 1e-12)
        let book = Workbook(name: "Input", sheets: [sheet])
        let project = try SigmaProject.decode(SigmaProject(workbook: book, runs: []).encode())
        for (data, isProject) in [(try MinitabWorksheetWriting.encode(sheet), false), (try MinitabProjectWriting.encode(project), true)] {
            let reopened = try WorkbookReading.readMinitab(data, isProject: isProject)
            XCTAssertEqual(reopened.sheets[0].columns.map(\.dateDisplay), [.elapsedHours, .dateTime])
            XCTAssertEqual(reopened.sheets[0].columns.map(\.values), sheet.columns.map(\.values))
        }
        let snapshot = sheet
        XCTAssertThrowsError(try sheet.pasteCells("3:00\ninvalid", rows: IndexSet(integer: 0), columns: ["C1"]))
        XCTAssertEqual(sheet, snapshot)
    }

    func testWSAVEReplacesStandardMissingValuesByColumnType() throws {
        let sheet = Worksheet(id: 0, name: "Missing", rowCount: 3, columns: [
            Column(id: "C1", name: "Number", kind: .numeric, values: [.number(1.5), .missing, .number(3)]),
            Column(id: "C2", name: "Text", kind: .text, values: [.text("present"), .missing, .text(" ")])
        ])
        let book = Workbook(name: sheet.name, sheets: [sheet])
        let command = """
        WSAVE "missing";
          FTYPE;
            U8CSV;
          MISSING;
            NUMERIC '*' -99;
            TEXT ' ' 'нет, данных'.
        """
        let result = try SessionCommands.execute(command, workbook: book, sheetID: sheet.id,
                                                 execDirectory: FileManager.default.temporaryDirectory)
        XCTAssertNil(result.issue)
        let bytes = try XCTUnwrap(result.worksheetExports.first?.data)
        XCTAssertEqual(String(data: bytes, encoding: .utf8), "\"Number\",\"Text\"\r\n1.5,\"present\"\r\n-99,\r\n3,\"нет, данных\"\r\n")
        XCTAssertEqual(result.workbook.sheets.first?.columns.map(\.values), sheet.columns.map(\.values))
        let utf16 = command.replacingOccurrences(of: "U8CSV;", with: "UTEXT;\n  FIELD;\n    SEMICOLON;\n  DECSP;\n    COMMA;")
            .replacingOccurrences(of: "-99;", with: "-9.5;")
            .replacingOccurrences(of: "нет, данных", with: "NA")
        let unicode = try SessionCommands.execute(utf16, workbook: book, sheetID: sheet.id,
                                                  execDirectory: FileManager.default.temporaryDirectory)
        XCTAssertNil(unicode.issue)
        let utf16Data = try XCTUnwrap(unicode.worksheetExports.first?.data)
        XCTAssertTrue(utf16Data.starts(with: [0xFF, 0xFE]))
        XCTAssertEqual(String(data: utf16Data, encoding: .utf16), "\"Number\";\"Text\"\r\n1,5;\"present\"\r\n-9,5;\r\n3;\"NA\"\r\n")
        let textOnly = command.replacingOccurrences(of: "NUMERIC '*' -99;", with: "")
            .replacingOccurrences(of: "нет, данных", with: "NA")
        let onlyText = try SessionCommands.execute(textOnly, workbook: book, sheetID: sheet.id,
                                                   execDirectory: FileManager.default.temporaryDirectory)
        XCTAssertNil(onlyText.issue)
        XCTAssertEqual(String(data: try XCTUnwrap(onlyText.worksheetExports.first?.data), encoding: .utf8),
                       "\"Number\",\"Text\"\r\n1.5,\"present\"\r\n*,\r\n3,\"NA\"\r\n")
        let dateSheet = Worksheet(id: 0, name: "Date", rowCount: 2, columns: [
            Column(id: "C1", name: "Date", kind: .dateSerial, values: [.number(1), .missing], dateDisplay: .date)
        ])
        let dateBook = Workbook(name: dateSheet.name, sheets: [dateSheet])
        let numericOnly = "WSAVE 'date';\nFTYPE;\nU8CSV;\nMISSING;\nNUMERIC '*' '*'."
        let dateResult = try SessionCommands.execute(numericOnly, workbook: dateBook, sheetID: 0,
                                                     execDirectory: FileManager.default.temporaryDirectory)
        XCTAssertNil(dateResult.issue)
        XCTAssertEqual(String(data: try XCTUnwrap(dateResult.worksheetExports.first?.data), encoding: .utf8),
                       "\"Date\"\r\n1899-12-31\r\n*\r\n")
        for invalid in [command.replacingOccurrences(of: "NUMERIC '*' -99;", with: "NUMERIC 'x' -99;"),
                        command.replacingOccurrences(of: "TEXT ' ' 'нет, данных'.", with: "TEXT 'other' 'NA'."),
                        command.replacingOccurrences(of: "TEXT ' ' 'нет, данных'.", with: "NUMERIC '*' 0."),
                        command.replacingOccurrences(of: "-99;", with: "NaN;"),
                        command.replacingOccurrences(of: "U8CSV;", with: "U8CSV;\n  TDELIMITER;\n    NONE;")] {
            let rejected = try SessionCommands.execute(invalid, workbook: book, sheetID: sheet.id,
                                                       execDirectory: FileManager.default.temporaryDirectory)
            XCTAssertNotNil(rejected.issue)
            XCTAssertTrue(rejected.worksheetExports.isEmpty)
        }
    }

    func testWSAVETextReplacementUsesLiteralSpaceOnly() throws {
        let sheet = Worksheet(id: 1, name: "Text", rowCount: 5, columns: [
            Column(id: "C1", name: "Label", kind: .text,
                   values: [.text(" "), .missing, .text(""), .text("  "), .text("tail")])
        ])
        let workbook = Workbook(name: "Text", sheets: [sheet])
        let result = try SessionCommands.execute("""
            WSAVE "text";
            FTYPE;
            U8CSV;
            MISSING;
            TEXT ' ' 'NA'.
            """, workbook: workbook, sheetID: sheet.id, execDirectory: FileManager.default.temporaryDirectory)
        XCTAssertNil(result.issue)
        let data = try XCTUnwrap(result.worksheetExports.first?.data)
        XCTAssertEqual(data, Data("\u{FEFF}\"Label\"\r\n\"NA\"\r\n\r\n\r\n\"  \"\r\n\"tail\"\r\n".utf8))
        XCTAssertEqual(result.workbook, workbook)
    }

    func testWSAVEPreservesDatesAndUsesNativeTextConventions() throws {
        var dates = Column(id: "C3", name: "Day", kind: .dateSerial,
                           values: [.number(45000), .missing, .number(45002)], dateDisplay: .date)
        dates.importedDateFormat = .init(modern: [0x02042093, 0x401, 0, 0, 0x2e], legacy14: nil, legacy17: nil)
        let sheet = Worksheet(id: 1, name: "Mixed", rowCount: 3, columns: [
            Column(id: "C1", name: "Number", kind: .numeric, values: [.number(1.5), .missing, .number(6)]),
            Column(id: "C2", name: "Label", kind: .text, values: [.text("А;Б"), .text("двойная \"кавычка\""), .missing]),
            dates
        ])
        let workbook = Workbook(name: "Mixed", sheets: [sheet])
        let result = try SessionCommands.execute("""
            WSAVE "mixed";
            FTYPE;
            U8CSV;
            FIELD;
            SEMICOLON;
            DECSP;
            COMMA;
            TDELIMITER;
            DOUBLEQUOTE.
            """, workbook: workbook, sheetID: sheet.id, execDirectory: FileManager.default.temporaryDirectory)
        XCTAssertNil(result.issue)
        let data = try XCTUnwrap(result.worksheetExports.first?.data)
        XCTAssertEqual(data, Data("\u{FEFF}\"Number\";\"Label\";\"Day\"\r\n1,5;\"А;Б\";15.03.2023\r\n*;\"двойная \"\"кавычка\"\"\";*\r\n6;;17.03.2023\r\n".utf8))
    }

    func testWSAVELegacyFormatsMatchRussianWindowsWithoutBOM() throws {
        let columns = [
            Column(id: "C1", name: "Number", kind: .numeric, values: [.number(1.5), .missing]),
            Column(id: "C2", name: "Label", kind: .text, values: [.text("А;Б"), .text("中文 🧪")])
        ]
        let sheet = Worksheet(id: 0, name: "Mixed", rowCount: 2, columns: columns)
        let book = Workbook(name: sheet.name, sheets: [sheet])
        let root = FileManager.default.temporaryDirectory
        for (format, suffix, separator) in [("CSV", "csv", ","), ("TEXT", "txt", "\t")] {
            let result = try SessionCommands.execute("WSAVE 'legacy';\nFTYPE;\n\(format).",
                                                      workbook: book, sheetID: sheet.id, execDirectory: root)
            XCTAssertNil(result.issue)
            let export = try XCTUnwrap(result.worksheetExports.first)
            XCTAssertEqual(export.destination.pathExtension, suffix)
            var expected = Data("\"Number\"\(separator)\"Label\"\r\n1.5\(separator)\"".utf8)
            expected.append(contentsOf: [0xC0, 0x3B, 0xC1])
            expected.append(contentsOf: "\"\r\n*\(separator)\"?? ??\"\r\n".utf8)
            XCTAssertEqual(export.data, expected)
        }
        for option in ["FIELD", "TDELIMITER"] {
            for mark in ["漢", "?"] {
                let command = "WSAVE 'legacy';\nFTYPE;\nCSV;\n\(option);\nCUSTOM '\(mark)'."
                let result = try SessionCommands.execute(command, workbook: book, sheetID: sheet.id, execDirectory: root)
                XCTAssertNotNil(result.issue)
                XCTAssertTrue(result.worksheetExports.isEmpty)
            }
        }
    }

    func testWSAVEUnicodeDelimitedFormats() throws {
        let columns = [
            Column(id: "C1", name: "Доля", kind: .numeric, values: [.number(1.5)]),
            Column(id: "C2", name: "Текст; тип\t2", kind: .text, values: [.text("Объём; O'Brian 🧪")])
        ]
        let sheet = Worksheet(id: 0, name: "Образец", rowCount: 1, columns: columns)
        let book = Workbook(name: sheet.name, sheets: [sheet])
        let root = FileManager.default.temporaryDirectory
        for (format, suffix, separator, unicode) in [
            ("U8CSV", "csv", ",", false), ("U8TEXT", "txt", "\t", false),
            ("UCSV", "csv", ",", true), ("UTEXT", "txt", "\t", true)
        ] {
            let result = try SessionCommands.execute("WSAVE \"unicode\";\n FTYPE;\n \(format).",
                                                     workbook: book, sheetID: sheet.id, execDirectory: root)
            XCTAssertNil(result.issue, format)
            let export = try XCTUnwrap(result.worksheetExports.first)
            XCTAssertEqual(export.destination.pathExtension, suffix)
            XCTAssertEqual(export.data.starts(with: [0xFF, 0xFE]), unicode)
            XCTAssertEqual(export.data.starts(with: [0xEF, 0xBB, 0xBF]), !unicode)
            XCTAssertEqual(String(data: export.data, encoding: unicode ? .utf16 : .utf8),
                           "\"Доля\"\(separator)\"Текст; тип\t2\"\r\n1.5\(separator)\"Объём; O'Brian 🧪\"\r\n")
            let reopened = try DelimitedWorkbook.read(export.data, name: "Unicode")
            XCTAssertEqual(reopened.sheets[0].columns.map(\.values), columns.map(\.values))
            XCTAssertEqual(reopened.sheets[0].columns.map(\.name), columns.map(\.name))
        }
        let command = #"""
            WSAVE "options";
              FTYPE;
                U8CSV;
                  FIELD;
                    SEMICOLON;
                  TDELIMITER;
                    SINGLEQUOTE;
                  DECSP;
                    COMMA;
                  NOVNAMES.
            """#
        let result = try SessionCommands.execute(command, workbook: book, sheetID: sheet.id, execDirectory: root)
        XCTAssertNil(result.issue)
        let export = try XCTUnwrap(result.worksheetExports.first)
        XCTAssertEqual(String(data: export.data, encoding: .utf8), "1,5;'Объём; O''Brian 🧪'\r\n")
        var options = DelimitedWorkbook.Options()
        options.hasHeaders = false
        options.field = ";"
        options.qualifier = .single
        options.decimal = .comma
        let reopened = try DelimitedWorkbook.read(export.data, name: "Without headers", options: options)
        XCTAssertEqual(reopened.sheets[0].columns.map(\.values), columns.map(\.values))
        let customized = command.replacingOccurrences(of: "SEMICOLON", with: "CUSTOM \"|\"")
            .replacingOccurrences(of: "SINGLEQUOTE", with: "CUSTOM \"'\"")
        let custom = try SessionCommands.execute(customized, workbook: book, sheetID: sheet.id, execDirectory: root)
        XCTAssertNil(custom.issue)
        XCTAssertEqual(try XCTUnwrap(custom.worksheetExports.first).data, Data("\u{FEFF}1,5|'Объём; O''Brian 🧪'\r\n".utf8))
        let impossible = try SessionCommands.execute(command.replacingOccurrences(of: "SINGLEQUOTE", with: "NONE"),
                                                     workbook: book, sheetID: sheet.id, execDirectory: root)
        XCTAssertNotNil(impossible.issue)
        XCTAssertTrue(impossible.worksheetExports.isEmpty)
        let duplicate = try SessionCommands.execute(command.replacingOccurrences(of: "NOVNAMES.", with: "NOVNAMES;\n NOVNAMES."),
                                                    workbook: book, sheetID: sheet.id, execDirectory: root)
        XCTAssertNotNil(duplicate.issue)
        XCTAssertTrue(duplicate.worksheetExports.isEmpty)
    }

    func testDelimiterBeforeCombiningMarkInHeaderAndData() throws {
        for separator in [";", "👨‍👩‍👦"] {
            let bytes = Data("A\(separator)\u{301}B\r\n1\(separator)\u{301}text\r\n".utf8)
            var options = DelimitedWorkbook.Options()
            if separator != ";" { options.field = separator }
            let sheet = try DelimitedWorkbook.read(bytes, name: "Data", options: options).sheets[0]
            XCTAssertEqual(sheet.columns.map(\.name), ["A", "\u{301}B"])
            XCTAssertEqual(sheet.columns.last?.values, [.text("\u{301}text")])
        }
    }

    func testDelimitedLeadingByteOrderMarkBelongsToTheFirstField() throws {
        let name = "\u{FEFF}Метка"
        let column = Column(id: "C1", name: name, kind: .text, values: [.text("\u{FEFF}Код")])
        let sheet = Worksheet(id: 0, name: "Source", rowCount: 1, columns: [column])
        XCTAssertThrowsError(try DelimitedWorkbook.encode(sheet, options: .init(separator: ",", qualifier: nil)))
        for tab in [false, true] {
            let bytes = try DelimitedWorkbook.encode(sheet, tabSeparated: tab)
            let restored = try DelimitedWorkbook.read(bytes, name: sheet.name, tabSeparated: tab).sheets[0]
            XCTAssertEqual(restored.columns[0].name, name)
            XCTAssertEqual(restored.columns[0].values, column.values)
        }
    }

    func testDelimitedExportPreservesRawValuesAndQuotedFields() throws {
        let name = "Код;\u{301}номер"
        let text = "Код,\u{301} \"\u{301}А\"\tстрока\r\nдва"
        let columns = [Column(id: "C1", name: name, kind: .text, values: [.text("007"), .text(text), .missing]),
                       Column(id: "C2", name: "\u{301}Доля", kind: .numeric, values: [.number(0.1234567890123456), .number(-3), .missing])]
        let sheet = Worksheet(id: 0, name: "Образец", rowCount: 3, columns: columns)
        for tab in [false, true] {
            let bytes = try DelimitedWorkbook.encode(sheet, tabSeparated: tab)
            let csv = String(decoding: bytes, as: UTF8.self)
            XCTAssertTrue(csv.contains("\"Код;\u{301}номер\""))
            XCTAssertTrue(csv.contains("\"\"\u{301}А"))
            let reopened = try DelimitedWorkbook.read(bytes, name: sheet.name, tabSeparated: tab).sheets[0]
            XCTAssertEqual(reopened.columns.map(\.values), columns.map(\.values))
            XCTAssertEqual(reopened.columns.map(\.name), columns.map(\.name))
            XCTAssertEqual(reopened.rowCount, 3)
        }
    }

    func testDelimitedPercentageColumnsMatchManualInput() throws {
        for separator in [";", "\t", ","] {
            let records = [
                ["Доля", "Число", "Код", "Комментарий"],
                ["*", "", "007", "12%"], ["12%", "0.12", "008", "скидка"],
                ["\"−1\u{202F}234,5 %\"", "50%", "009", "12%%"], ["0.5", "*", "010", ""]
            ]
            let input = records.map { $0.joined(separator: separator) }.joined(separator: "\r\n")
            let book = try DelimitedWorkbook.read(Data(input.utf8), name: "Доли", tabSeparated: separator == "\t")
            let sheet = book.sheets[0]
            XCTAssertEqual(sheet.columns[0].numbers, [nil, 0.12, -12.345, 0.5])
            XCTAssertEqual(sheet.columns[0].numericNotation, .percentage)
            XCTAssertEqual(sheet.columns[1].numbers, [nil, 0.12, 0.5, nil])
            XCTAssertNil(sheet.columns[1].numericNotation)
            XCTAssertEqual(sheet.columns[2].values.first, .text("007"))
            XCTAssertEqual(sheet.columns[3].values, [.text("12%"), .text("скидка"), .text("12%%"), .missing])
            let exported = try WorkbookReading.readMinitab(MinitabWorksheetWriting.encode(sheet), isProject: false)
            XCTAssertEqual(exported.sheets[0].columns[0].numbers, sheet.columns[0].numbers)
            XCTAssertEqual(exported.sheets[0].columns[0].numericNotation, .percentage)
        }
    }

    func testPercentageEntryAndFormulaRoundTrip() throws {
        let sheet = Worksheet(id: 0, name: "Доли", rowCount: 3, columns: [
            Column(id: "C1", name: "Доля", kind: .numeric, values: [.missing, .missing, .missing])
        ])
        let book = Workbook(name: "Проценты", sheets: [sheet])
        let formula = try SessionCommands.execute("FORMULA C2=C1*200", workbook: book, sheetID: 0)
        XCTAssertNil(formula.issue)
        var edited = formula.worksheet
        try edited.editCell(row: 0, columnID: "C1", text: "12%")
        try edited.editCell(row: 1, columnID: "C1", text: "−1\u{202F}234,5 %")
        try edited.editCell(row: 2, columnID: "C1", text: "0.5")
        let retained = edited
        for invalid in ["12%%", "1 2%", "nan%"] {
            XCTAssertThrowsError(try edited.editCell(row: 0, columnID: "C1", text: invalid))
            XCTAssertEqual(edited, retained)
        }
        var current = formula.workbook
        try current.replaceSheet(edited)
        XCTAssertEqual(current.sheets[0].columns[1].numbers, [24, -2469, 100])
        let project = try SigmaProject.decode(SigmaProject(workbook: current).encode())
        let saved = try WorkbookReading.readMinitab(MinitabWorksheetWriting.encode(project.workbook.sheets[0]), isProject: false)
        XCTAssertEqual(saved.sheets[0].columns[0].numericNotation, .percentage)
        XCTAssertEqual(saved.sheets[0].columns[0].numbers, [0.12, -12.345, 0.5])
    }

    func testImportDelimitedWithQuotedFieldsCRLFAndMissing() throws {
        let data = Data("\u{FEFF}Деталь;Вес;Комментарий\r\n007;12,5;\"Серия; A\"\r\n008;;\"Строка\r\nс \"\"кавычкой\"\"\"\r\n".utf8)
        let sheet = try DelimitedWorkbook.read(data, name: "Измерения").sheets[0]
        XCTAssertEqual(sheet.rowCount, 2)
        XCTAssertEqual(sheet.columns.map(\.kind), [.text, .numeric, .text])
        XCTAssertEqual(sheet.columns[0].values, [.text("007"), .text("008")])
        XCTAssertEqual(sheet.columns[1].values, [.number(12.5), .missing])
        XCTAssertEqual(sheet.columns[2].values, [.text("Серия; A"), .text("Строка\r\nс \"кавычкой\"")])
        XCTAssertThrowsError(try DelimitedWorkbook.read(Data("A,B\n1\n".utf8), name: "Broken"))
        XCTAssertThrowsError(try DelimitedWorkbook.read(Data("A,B\n\"x,1".utf8), name: "Broken"))
    }

    func testImportTabAndHeaderOnlyAllowEditingEmptySheet() throws {
        let sheet = try DelimitedWorkbook.read(Data("A\tB\n".utf8), name: "Пустой", tabSeparated: true).sheets[0]
        XCTAssertEqual(sheet.rowCount, 0)
        XCTAssertEqual(sheet.columns.map(\.kind), [.numeric, .numeric])
        XCTAssertEqual(sheet.columns.map(\.name), ["A", "B"])
    }

    func testEditTypedCellsAndKeepOldResultProvenance() throws {
        var sheet = makeSheet()
        let original = AnalysisRun(title: "Тест", worksheet: sheet.name, worksheetID: sheet.id,
                                   worksheetRevision: sheet.dataRevision, inputs: ["Measure"], metrics: [])
        let workbook = Workbook(name: "Test", sheets: [sheet])
        XCTAssertFalse(SigmaProject(workbook: workbook, runs: [original]).isOutdated(original))

        try sheet.editCell(row: 0, columnID: "C1", text: "3,75")
        try sheet.editCell(row: 2, columnID: "C2", text: "  B  ")
        try sheet.editCell(row: 1, columnID: "C1", text: "*")
        XCTAssertEqual(sheet.columns[0].values, [.number(3.75), .missing, .missing, .number(2)])
        XCTAssertEqual(sheet.columns[1].values[2], .text("  B  "))
        let revision = try XCTUnwrap(sheet.dataRevision)
        XCTAssertThrowsError(try sheet.editCell(row: 1, columnID: "C1", text: "not-a-number"))
        XCTAssertEqual(sheet.dataRevision, revision)
        XCTAssertEqual(sheet.columns[0].values[1], .missing)
        try sheet.editCell(row: 0, columnID: "C1", text: "3.75")
        XCTAssertEqual(sheet.dataRevision, revision)

        var project = SigmaProject(workbook: workbook, runs: [original])
        try project.workbook.replaceSheet(sheet)
        XCTAssertTrue(project.isOutdated(original))
        let roundTrip = try SigmaProject.decode(project.encode())
        XCTAssertTrue(roundTrip.isOutdated(original))
        XCTAssertEqual(roundTrip.workbook.sheets[0].dataRevision, revision)
    }

    func testSortRowsIsStableAndMovesAllColumnsTogether() throws {
        var sheet = makeSheet()
        try sheet.sortRows(by: "C1", ascending: false)
        XCTAssertEqual(sheet.columns[0].values, [.number(3), .number(2), .number(2), .missing])
        XCTAssertEqual(sheet.columns[1].values, [.text("b"), .text("a"), .text("d"), .text("c")])
        try sheet.sortRows(by: "C1", ascending: true)
        XCTAssertEqual(sheet.columns[1].values, [.text("a"), .text("d"), .text("b"), .text("c")])
    }

    func testInsertDeleteAndDuplicateKeepRectangularData() throws {
        var sheet = makeSheet()
        try sheet.insertRows(count: 2, at: 1)
        XCTAssertEqual(sheet.rowCount, 6)
        XCTAssertEqual(sheet.columns[1].values, [.text("a"), .missing, .missing, .text("b"), .text("c"), .text("d")])
        try sheet.deleteRows(IndexSet([0, 2, 4]))
        XCTAssertEqual(sheet.columns[1].values, [.missing, .text("b"), .text("d")])
        try sheet.addColumn(name: "Sequence", kind: .numeric)
        XCTAssertEqual(sheet.columns[2].id, "C3")
        XCTAssertEqual(sheet.columns[2].values, [.missing, .missing, .missing])
        try sheet.renameColumn(id: "C3", name: "Renamed")
        var book = Workbook(name: "Test", sheets: [sheet])
        let copyID = try book.duplicateSheet(id: sheet.id)
        XCTAssertNotEqual(copyID, sheet.id)
        XCTAssertEqual(book.sheets[1].columns, sheet.columns)
        XCTAssertThrowsError(try sheet.insertRows(count: Int.max, at: 0))
    }

    func testMoveColumnsPreservesIdentifiersAndOrderAcrossInsertion() throws {
        var sheet = makeSheet()
        let original = sheet.columns
        try sheet.addColumn(name: "New", kind: .numeric)
        try sheet.moveColumns(["C3"], before: "C2")
        XCTAssertEqual(sheet.columns.map(\.id), ["C1", "C3", "C2"])
        try sheet.moveColumns(["C2", "C1"], before: "C3")
        XCTAssertEqual(Array(sheet.columns.prefix(2)), original)
        try sheet.moveColumns(["C1"], before: nil)
        XCTAssertEqual(sheet.columns.map(\.id), ["C2", "C3", "C1"])
        let snapshot = sheet
        try sheet.moveColumns(["C1"], before: nil)
        XCTAssertThrowsError(try sheet.moveColumns(["C1"], before: "C1"))
        XCTAssertThrowsError(try sheet.moveColumns(["C1", "C9"], before: nil))
        XCTAssertThrowsError(try sheet.moveColumns([], before: "C1"))
        XCTAssertThrowsError(try sheet.moveColumns(["C1"], before: "C9"))
        XCTAssertEqual(sheet, snapshot)
    }

    func testInsertCellsShiftsOnlySelectedColumnsAndReusesPadding() throws {
        var sheet = makeSheet()
        sheet.columns[1].storedRowCount = 4
        try sheet.insertCells(rows: [1, 2], columns: ["C2"])
        XCTAssertEqual(sheet.rowCount, 6)
        XCTAssertEqual(sheet.columns[0].values, makeSheet().columns[0].values + [.missing, .missing])
        XCTAssertEqual(sheet.columns[1].values, [.text("a"), .missing, .missing, .text("b"), .text("c"), .text("d")])
        XCTAssertEqual(sheet.columns[1].storedRowCount, 6)
        try sheet.insertCells(rows: [0], columns: ["C1"])
        XCTAssertEqual(sheet.rowCount, 6)
        XCTAssertEqual(sheet.columns[0].numbers, [nil, 2, 3, nil, 2, nil])
        let original = sheet
        XCTAssertThrowsError(try sheet.insertCells(rows: [1], columns: ["C1", "C9"]))
        XCTAssertThrowsError(try sheet.insertCells(rows: [0, 2], columns: ["C1"]))
        XCTAssertThrowsError(try sheet.insertCells(rows: [6], columns: ["C1"]))
        XCTAssertThrowsError(try sheet.insertCells(rows: [0], columns: ["C1", "C1"]))
        XCTAssertEqual(sheet, original)
    }

    func testTypedTextPasteDoesNotSilentlyClearNumbersOrDates() throws {
        let row = IndexSet(integer: 0)
        for kind in [Column.Kind.numeric, .dateSerial] {
            var sheet = Worksheet(id: 1, name: "Target", rowCount: 1, columns: [
                Column(id: "C1", name: "First", kind: .numeric, values: [.number(3)]),
                Column(id: "C2", name: "Second", kind: kind, values: [.number(42)])
            ])
            let original = sheet
            for literal in ["*", " * ", "   "] {
                XCTAssertThrowsError(try sheet.pasteCells("7\t" + literal, rows: row, columns: ["C1"],
                                                          sourceKinds: [.numeric, .text]))
                XCTAssertEqual(sheet, original)
            }
            try sheet.pasteCells("*", rows: row, columns: ["C2"])
            XCTAssertEqual(sheet.columns[1].values, [.missing])
            sheet = original
            try sheet.pasteCells("7\t\"\"", rows: row, columns: ["C1"], sourceKinds: [.numeric, .text])
            XCTAssertEqual(sheet.columns[0].values, [.number(7)])
            XCTAssertEqual(sheet.columns[1].values, [.missing])
        }
    }

    func testPasteRejectsClippedBlocksAndIncompleteRepeatsWithoutChangingSheet() throws {
        let original = makeSheet()
        var sheet = original
        for (text, rows, columns) in [
            ("7\tnew\n8\tother", [0, 1], ["C1"]),
            ("7\tnew\n8\tother", [0], ["C1", "C2"]),
            ("7\n8", [0, 1, 2], ["C1"]),
            ("7\tnew\t9", [0], ["C1", "C2"])
        ] {
            XCTAssertThrowsError(try sheet.pasteCells(text, rows: IndexSet(rows), columns: columns))
            XCTAssertEqual(sheet, original)
            sheet = original
        }
        try sheet.pasteCells("7\tnew\n8\tother", rows: IndexSet(integersIn: 0..<4), columns: ["C1", "C2"])
        XCTAssertEqual(sheet.columns[0].numbers, [7, 8, 7, 8])
        XCTAssertEqual(sheet.columns[1].values, [.text("new"), .text("other"), .text("new"), .text("other")])
    }

    func testClipboardBlockEditingPreservesSelectionShapeAndAtomicity() throws {
        var sheet = makeSheet()
        sheet.columns[0].storedRowCount = 4
        try sheet.clearCells(rows: IndexSet([1, 3]), columns: ["C1"])
        XCTAssertEqual(sheet.columns[0].values, [.number(2), .missing, .missing, .missing])
        XCTAssertEqual(sheet.columns[0].dataRowCount, 3)
        XCTAssertEqual(sheet.columns[1].values, makeSheet().columns[1].values)
        try sheet.pasteCells("4,5\t\"literal\ttext\"\r\n8\t\"a \"\"quote\"\"\"", rows: IndexSet(integer: 1), columns: ["C1"])
        XCTAssertEqual(sheet.columns[0].numbers, [2, 4.5, 8, nil])
        XCTAssertEqual(sheet.columns[1].values, [.text("a"), .text("literal\ttext"), .text("a \"quote\""), .text("d")])
        try sheet.pasteCells("9", rows: IndexSet(integersIn: 1..<4), columns: ["C1"])
        XCTAssertEqual(sheet.columns[0].numbers, [2, 9, 9, 9])
        let snapshot = sheet
        XCTAssertThrowsError(try sheet.pasteCells("7\ninvalid", rows: IndexSet(integer: 3), columns: ["C1"]))
        XCTAssertEqual(sheet, snapshot)
        try sheet.deleteRows(IndexSet(integer: 1), in: ["C2"])
        XCTAssertEqual(sheet.columns[1].values, [.text("a"), .text("a \"quote\""), .text("d"), .missing])
        XCTAssertEqual(sheet.columns[0].numbers, [2, 9, 9, 9])
    }

    private func makeSheet() -> Worksheet {
        Worksheet(id: 5, name: "Measurements", rowCount: 4, columns: [
            Column(id: "C1", name: "Measure", kind: .numeric, values: [.number(2), .number(3), .missing, .number(2)]),
            Column(id: "C2", name: "Label", kind: .text, values: [.text("a"), .text("b"), .text("c"), .text("d")]),
        ])
    }
}
