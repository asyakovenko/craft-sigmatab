import XCTest
import ZIPFoundation
@testable import SigmaCore

final class ExcelWorkbookTests: XCTestCase {
    func testLongSheetNamesKeepWholeCharactersAndDistinctSuffixes() throws {
        let prefix = String(repeating: "Я", count: 29)
        let tail = String(repeating: "Б", count: 16_000)
        let names = [prefix + "🧪" + tail, prefix + "🧪" + tail + "2", prefix + "е" + "🧪" + tail]
        let sheets = names.enumerated().map {
            Worksheet(id: $0.offset, name: $0.element, rowCount: 0, columns: [])
        }
        let data = try ExcelWorksheetWriting.encode(sheets)
        let reopened = try ExcelWorkbook(data: data, name: "Tabs")
        XCTAssertEqual(reopened.sheets.map(\.name), [prefix + "🧪", String(prefix.prefix(27)) + " (2)", prefix + "е"])
    }

    func testMixedDateStylesPreserveDurationsWithoutInventingCalendarDates() throws {
        for lastFormat in [46, 14, 20] {
            let data = try fixture(customFormat: "[m]:ss", lastFormatID: lastFormat)
            let source = try ExcelWorkbook(data: data, name: "Intervals")
            let book = try source.workbook()
            let sheet = try XCTUnwrap(book.sheets.first)
            let saved = try ExcelWorksheetWriting.encode([sheet])
            let reopened = try ExcelWorkbook(data: saved, name: "Reopened").workbook()
            for current in [sheet, try XCTUnwrap(reopened.sheets.first)] {
                let column = try XCTUnwrap(current.columns.first { $0.name == "Measured" })
                if lastFormat == 46 {
                    XCTAssertEqual(column.dateDisplay, .elapsedHours)
                    XCTAssertEqual(column.numbers, [1, nil, 2])
                    XCTAssertEqual(column.displayText(for: try XCTUnwrap(column.values.last)), "48:00:00")
                } else {
                    XCTAssertEqual(column.kind, .text)
                    XCTAssertEqual(column.values, [.text("1440:00"), .missing, .text(lastFormat == 14 ? "1904-01-03" : "00:00:00")])
                }
            }
            XCTAssertEqual(book.unhandled.contains { $0.contains("смешанные столбцы") }, lastFormat != 46)
            var options = source.sheets.map(ExcelWorkbook.Selection.init)
            options[0].columnTypes[2] = .numeric
            let manual = try source.workbook(options)
            XCTAssertFalse(manual.unhandled.contains { $0.contains("смешанные столбцы") })
            let numeric = try XCTUnwrap(manual.sheets.first?.columns.first { $0.name == "Measured" })
            XCTAssertEqual(numeric.kind, .numeric)
            XCTAssertEqual(numeric.numbers, [1, nil, lastFormat == 14 ? 1464 : lastFormat == 46 ? 2 : 0])
        }
    }

    func testElapsedSecondsKeepWholeDaysAcrossExcelReopen() throws {
        for format in ["[s]", "[SS].000", "hh:mm:ss"] {
            let book = try ExcelWorkbook(data: fixture(customFormat: format), name: "Seconds").workbook()
            let sheet = try XCTUnwrap(book.sheets.first)
            let data = try ExcelWorksheetWriting.encode([sheet])
            let reopened = try ExcelWorkbook(data: data, name: "Reopened").workbook()
            for current in [sheet, try XCTUnwrap(reopened.sheets.first)] {
                let column = try XCTUnwrap(current.columns.first { $0.name == "Measured" })
                let clock = format == "hh:mm:ss"
                XCTAssertEqual(column.dateDisplay, clock ? .time : .elapsedMinutes, format)
                XCTAssertEqual(column.numbers, clock ? [0, nil, 0] : [1, nil, 2], format)
                if !clock {
                    XCTAssertEqual(column.displayText(for: try XCTUnwrap(column.values.last)), "2880:00")
                }
            }
        }
    }

    func testExcelCalendarBoundaryPreservesDatesAndDurations() throws {
        let days: [Cell] = [.number(2), .number(59), .number(60), .number(61), .missing, .number(45000)]
        let times: [Cell] = [.number(0.5), .number(0.25), .number(0.75), .number(0), .missing, .number(0.125)]
        let moments: [Cell] = [.number(2.5), .number(59.25), .number(60.75), .number(61.5), .missing, .number(45000.5)]
        let columns = [
            Column(id: "C1", name: "Day", kind: .dateSerial, values: days, dateDisplay: .date),
            Column(id: "C2", name: "Moment", kind: .dateSerial, values: moments, dateDisplay: .dateTime),
            Column(id: "C3", name: "Time", kind: .dateSerial, values: times, dateDisplay: .time),
            Column(id: "C4", name: "Hours", kind: .dateSerial, values: days, dateDisplay: .elapsedHours),
            Column(id: "C5", name: "Minutes", kind: .dateSerial, values: days, dateDisplay: .elapsedMinutes),
            Column(id: "C6", name: "Number", kind: .numeric, values: days)
        ]
        let sheet = Worksheet(id: 0, name: "Calendar", rowCount: days.count, columns: columns)
        let data = try ExcelWorksheetWriting.encode([sheet])
        let package = try WorkbookReading.Zip(data, malformed: WorkbookReading.archiveError)
        let xml = try XMLDocument(data: package.contents(at: "xl/worksheets/sheet1.xml"))
        let widths = try xml.nodes(forXPath: "//*[local-name()='col']").compactMap { node in
            (node as? XMLElement)?.attribute(forName: "width")?.stringValue.flatMap(Int.init)
        }
        XCTAssertEqual(widths, [14, 24, 12, 18, 18])
        let excel = try ExcelWorkbook(data: data, name: "Dates")
        let restored = try XCTUnwrap(excel.workbook().sheets.first)
        XCTAssertEqual(restored.columns.map(\.dateDisplay), columns.map(\.dateDisplay))
        XCTAssertEqual(restored.columns.map(\.kind), columns.map(\.kind))
        for (actual, expected) in zip(restored.columns, columns) {
            XCTAssertEqual(actual.values, expected.values, expected.name)
        }
    }

    func testBlankSheetDoesNotGainADataRowOnExcelReopen() throws {
        let blank = Worksheet(blankWithID: 1, name: "Blank")
        let named = Worksheet(id: 2, name: "Named", rowCount: 0,
                              columns: [Column(id: "C1", name: "Day", kind: .numeric, values: [])])
        let literal = Worksheet(id: 3, name: "Literal", rowCount: 1,
                                columns: [Column(id: "C1", name: "Label", kind: .text, values: [.text("C1")])])
        let labels = Worksheet(id: 4, name: "Labels", rowCount: 2,
                               columns: [Column(id: "C1", name: "Label", kind: .text, values: [.text("East"), .text("West")])])
        for headers in [true, false] {
            let data = try ExcelWorksheetWriting.encode([blank, named, literal, labels], includesHeaders: headers)
            let excel = try ExcelWorkbook(data: data, name: "Reopen")
            let restored = try excel.workbook()
            XCTAssertEqual(restored.sheets.map(\.name), ["Blank", "Named", "Literal", "Labels"])
            XCTAssertEqual(restored.sheets[0].rowCount, 0)
            XCTAssertEqual(excel.columnName(sheetID: 1, row: 1, column: 1), headers ? "Day" : nil)
            XCTAssertEqual(restored.sheets[1].rowCount, 0)
            XCTAssertEqual(restored.sheets[1].columns[0].name, headers ? "Day" : "C1")
            XCTAssertEqual(restored.sheets[2].columns.first?.values, [.text("C1")])
            XCTAssertEqual(restored.sheets[3].columns[0].values, labels.columns[0].values)
            var manual = ExcelWorkbook.Selection(excel.sheets[3])
            manual.hasHeaders = !headers
            let overridden = try excel.workbook([manual])
            XCTAssertEqual(overridden.sheets[0].rowCount, headers ? 3 : 1)
        }
    }

    func testWSAVEWithXLSXIncludesInactiveWorksheetsInOrder() throws {
        let first = Worksheet(id: 1, name: "A/B", rowCount: 1,
                              columns: [Column(id: "C1", name: "Number", kind: .numeric, values: [.number(12.5)])])
        let second = Worksheet(id: 2, name: "a:b", rowCount: 2,
                               columns: [Column(id: "C1", name: "Label", kind: .text, values: [.text("А;Б"), .missing]),
                                         Column(id: "C2", name: "Day", kind: .dateSerial,
                                                values: [.number(45000), .number(45002)], dateDisplay: .date)])
        let blank = Worksheet(id: 3, name: "Пустой", rowCount: 0,
                              columns: [Column(id: "C1", name: "C1", kind: .numeric, values: [])])
        let codes = Worksheet(id: 4, name: "Коды", rowCount: 2,
                              columns: [Column(id: "C1", name: "Code", kind: .text, values: [.text("001"), .text("002")])])
        let workbook = Workbook(name: "Sheets", sheets: [first, second, blank, codes])
        for headers in [true, false] {
            let suffix = headers ? "." : ";\nNOVNAMES."
            let output = try SessionCommands.execute("WSAVE \"two sheets\";\nFTYPE;\nXLSX" + suffix,
                                                     workbook: workbook, sheetID: second.id,
                                                     execDirectory: FileManager.default.temporaryDirectory)
            XCTAssertNil(output.issue)
            let excel = try ExcelWorkbook(data: XCTUnwrap(output.worksheetExports.first).data, name: workbook.name)
            XCTAssertEqual(excel.sheets.map(\.name), ["A-B", "a-b (2)", "Пустой", "Коды"])
            XCTAssertEqual(excel.sheets.map(\.suggestsHeaders), [headers, headers, false, headers])
            let restored = try excel.workbook()
            XCTAssertEqual(restored.sheets.map(\.rowCount), [1, 2, 0, 2])
            if headers {
                XCTAssertEqual(restored.sheets.map { $0.columns.map(\.name) }, workbook.sheets.map { $0.columns.map(\.name) })
            }
            XCTAssertEqual(restored.sheets.map { $0.columns.map(\.values) }, workbook.sheets.map { $0.columns.map(\.values) })
            XCTAssertEqual(restored.sheets.map { $0.columns.map(\.kind) }, workbook.sheets.map { $0.columns.map(\.kind) })
            XCTAssertEqual(restored.sheets[1].columns.last?.dateDisplay, .date)
        }
    }

    func testWSAVEWithXLSXPreservesWorksheetValuesAndTypes() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        var percent = Column(id: "C4", name: "Rate", kind: .numeric,
                             values: [.number(0.15), .missing, .number(0.25)])
        percent.numericNotation = .percentage
        let values: [Column] = [
            Column(id: "C1", name: "Count", kind: .numeric, values: [.number(5), .missing, .number(60.25)]),
            Column(id: "C2", name: "Label", kind: .text, values: [.text(" A & Б <"), .missing, .text("=1+2\nnext")]),
            Column(id: "C3", name: "Day", kind: .dateSerial,
                   values: [.number(45000), .missing, .number(45002)], dateDisplay: .date),
            percent
        ]
        let sheet = Worksheet(id: 1, name: "Measures", rowCount: 3, columns: values)
        let book = Workbook(name: "Measures", sheets: [sheet])
        let result = try SessionCommands.execute(#"""
            WSAVE "measures";
              FTYPE;
                XLSX.
            """#, workbook: book, sheetID: sheet.id, execDirectory: root)
        XCTAssertNil(result.issue)
        let export = try XCTUnwrap(result.worksheetExports.first)
        XCTAssertEqual(export.destination, root.appending(path: "measures.xlsx").standardizedFileURL)
        try export.write()
        let restored = try XCTUnwrap(WorkbookReading.openProject(export.destination).workbook.sheets.first)
        XCTAssertEqual(restored.name, sheet.name)
        XCTAssertEqual(restored.columns.map(\.name), values.map(\.name))
        XCTAssertEqual(restored.columns.map(\.kind), values.map(\.kind))
        XCTAssertEqual(restored.columns.map(\.values), values.map(\.values))
        XCTAssertEqual(restored.columns[2].dateDisplay, .date)
        XCTAssertEqual(restored.columns[3].numericNotation, .percentage)

        let noHeader = try SessionCommands.execute(#"""
            WSAVE "no headers.xlsx";
              FTYPE;
                XLSX;
              NOVNAMES.
            """#, workbook: book, sheetID: sheet.id, execDirectory: root)
        XCTAssertNil(noHeader.issue)
        let xlsx = try XCTUnwrap(noHeader.worksheetExports.first)
        let source = try ExcelWorkbook(data: xlsx.data, name: "No headers")
        var selection = ExcelWorkbook.Selection(try XCTUnwrap(source.sheets.first))
        selection.hasHeaders = false
        let withoutNames = try XCTUnwrap(source.workbook([selection]).sheets.first)
        XCTAssertEqual(withoutNames.columns.map(\.name), ["C1", "C2", "C3", "C4"])
        XCTAssertEqual(withoutNames.columns.map(\.values), values.map(\.values))
        let mismatch = try SessionCommands.execute(#"""
            WSAVE "wrong.MWX";
              FTYPE;
                XLSX.
            """#, workbook: book, sheetID: sheet.id, execDirectory: root)
        XCTAssertNotNil(mismatch.issue)
        XCTAssertTrue(mismatch.worksheetExports.isEmpty)
    }


    func testWSAVEWithXLSXPreservesTextCodesLiteralsAndLineBreaks() throws {
        let values = ["00123", "1234567890123456", "=1+1", "  Тест\nстрока  "]
        let columns = values.enumerated().map { index, value in
            Column(id: "C\(index + 1)", name: "Код\(index + 1)", kind: .text, values: [.text(value)])
        }
        let sheet = Worksheet(id: 1, name: "Текст", rowCount: 1, columns: columns)
        let book = Workbook(name: "Текст", sheets: [sheet])
        for headers in [true, false] {
            let suffix = headers ? "." : ";\nNOVNAMES."
            let output = try SessionCommands.execute("WSAVE \"text\";\nFTYPE;\nXLSX" + suffix,
                                                     workbook: book, sheetID: sheet.id,
                                                     execDirectory: FileManager.default.temporaryDirectory)
            XCTAssertNil(output.issue)
            let export = try XCTUnwrap(output.worksheetExports.first)
            let package = try WorkbookReading.Zip(export.data, malformed: WorkbookReading.archiveError)
            let xml = try XMLDocument(data: package.contents(at: "xl/worksheets/sheet1.xml"))
            XCTAssertTrue(try xml.nodes(forXPath: "//*[local-name()='f']").isEmpty)
            let restored = try XCTUnwrap(ExcelWorkbook(data: export.data, name: book.name).workbook().sheets.first)
            XCTAssertEqual(restored.columns.map(\.kind), columns.map(\.kind))
            XCTAssertEqual(restored.columns.map(\.name), headers ? columns.map(\.name) : columns.map(\.id))
            XCTAssertEqual(restored.columns.map(\.values), columns.map(\.values))
        }
    }

    func testOpenProjectRetainsExcelSheetOrderTypesAndCachedValues() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension("xlsx")
        defer { try? FileManager.default.removeItem(at: file) }
        try fixture().write(to: file)
        let project = try WorkbookReading.openProject(file)
        let sheet = try XCTUnwrap(project.workbook.sheets.first)
        XCTAssertEqual(project.workbook.sheets.map(\.name), ["Measurements", "Empty"])
        XCTAssertEqual(sheet.columns.map(\.name), ["Code", "Measured", "Value"])
        XCTAssertEqual(sheet.columns.map(\.kind), [.text, .dateSerial, .numeric])
        XCTAssertEqual(sheet.columns[0].values, [.text("001 A"), .missing, .text("003")])
        XCTAssertEqual(sheet.columns[1].values, [.number(1463), .missing, .number(1464)])
        XCTAssertEqual(sheet.columns[2].values, [.number(12.5), .missing, .missing])
        XCTAssertEqual(project.workbook.sheets.last?.rowCount, 0)
        XCTAssertTrue(project.workbook.unhandled.contains { $0.contains("1 без сохранённого результата") })
        XCTAssertEqual(try SigmaProject.decode(project.encode()).workbook, project.workbook)

        let source = try ExcelWorkbook(data: fixture(), name: "Filtered")
        var options = source.sheets.map(ExcelWorkbook.Selection.init)
        options[0].firstRow = 2
        options[0].hasHeaders = false
        options[0].omittedColumns = [2]
        options[0].columnTypes[1] = .numeric
        options[1].imported = false
        let filtered = try source.workbook(options)
        XCTAssertEqual(filtered.sheets.count, 1)
        XCTAssertEqual(filtered.sheets[0].columns.map(\.id), ["C1", "C2"])
        XCTAssertEqual(filtered.sheets[0].columns[0].values, [.missing, .missing, .number(3)])
        XCTAssertEqual(filtered.sheets[0].columns[1].values, [.number(12.5), .missing, .missing])
    }

    func testRejectsPackageRelationshipOutsideArchiveRoot() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension("xlsx")
        defer { try? FileManager.default.removeItem(at: file) }
        try fixture(target: "../../payload.xml").write(to: file)
        XCTAssertThrowsError(try WorkbookReading.openProject(file))
    }

    func testInternalWorksheetAndUnrelatedExternalLink() throws {
        let link = #"<Relationship Id="link" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/hyperlink" Target="https://example.invalid/" TargetMode="External"/>"#
        let data = try fixture(target: "../custom/worksheets/measurements.xml", mode: "Internal", extra: link)
        let book = try ExcelWorkbook(data: data, name: "Links")
        XCTAssertEqual(book.sheets.map(\.name), ["Measurements", "Empty"])
        let first = try XCTUnwrap(book.sheets.first)
        XCTAssertEqual(book.columnName(sheetID: first.id, row: 2, column: 3), "12.5")
    }

    func testRejectsUnknownModesAndExternalWorksheets() throws {
        for mode in ["external", "Nested", "External"] {
            let data = try fixture(mode: mode)
            XCTAssertThrowsError(try ExcelWorkbook(data: data, name: "Mode"), mode)
        }
    }

    func testRejectsRepeatedWorksheetEvenThroughDifferentRelationships() throws {
        let repeated = try fixture(secondID: "data")
        XCTAssertThrowsError(try ExcelWorkbook(data: repeated, name: "Repeated"))
        let alias = try fixture(target: "worksheets/%65mpty.xml")
        XCTAssertThrowsError(try ExcelWorkbook(data: alias, name: "Alias"))
        let duplicate = try fixture(extra: #"<Relationship Id="data" Type="customXml" Target="item.xml"/>"#)
        XCTAssertThrowsError(try ExcelWorkbook(data: duplicate, name: "Duplicate"))
    }

    func testExternalDataTransfersRawExcelRangeWithAppendAndReplace() throws {
        let source = try ExcelWorkbook(data: fixture(), name: "Transfer")
        let worksheet = try XCTUnwrap(source.sheets.first)
        let columns = try ExternalDataTransfer.columns(in: source, sheetID: worksheet.id, item: "R2C2:R3C3")
        XCTAssertEqual(columns.map(\.kind), [.dateSerial, .numeric])
        XCTAssertEqual(columns.map(\.values), [[.number(1463), .missing], [.number(12.5), .missing]])
        XCTAssertThrowsError(try ExternalDataTransfer.columns(in: source, sheetID: worksheet.id, item: "R3C2:R1C2"))

        let keep = Column(id: "C1", name: "Keep", kind: .numeric, values: [.number(9), .missing, .missing])
        let dates = Column(id: "C2", name: "Date", kind: .dateSerial, values: [.number(1462), .missing, .missing],
                           dateDisplay: .date)
        let values = Column(id: "C3", name: "Value", kind: .numeric, values: [.number(1), .number(2), .missing])
        var target = Worksheet(id: 0, name: "Target", rowCount: 3, columns: [keep, dates, values])
        try ExternalDataTransfer.apply(columns, anchor: 2, mode: .append, to: &target)
        XCTAssertEqual(target.columns.map(\.values), [
            [.number(9), .missing, .missing, .missing],
            [.number(1462), .number(1463), .missing, .missing],
            [.number(1), .number(2), .number(12.5), .missing]
        ])
        XCTAssertEqual(target.columns.map(\.dataRowCount), [1, 3, 4])

        let snapshot = target
        XCTAssertThrowsError(try ExternalDataTransfer.apply(columns, anchor: 2048, mode: .replace, to: &target))
        XCTAssertEqual(target, snapshot)

        try ExternalDataTransfer.apply(columns, anchor: 2, mode: .replace, to: &target)
        XCTAssertEqual(target.columns.map(\.name), ["Keep", "Date", "Value"])
        XCTAssertEqual(target.columns.map(\.dataRowCount), [1, 2, 2])
        XCTAssertEqual(target.columns[2].values, [.number(12.5), .missing, .missing, .missing])
    }

    func testExcelStoredMissingRowsRetainTypeAndAllowManualOverride() throws {
        let blanks: [Cell] = [.missing, .missing]
        let columns = [
            Column(id: "C1", name: "Label", kind: .text, values: blanks, storedRowCount: 2),
            Column(id: "C2", name: "Day", kind: .dateSerial, values: blanks, storedRowCount: 2, dateDisplay: .date),
            Column(id: "C3", name: "Duration", kind: .dateSerial, values: blanks, storedRowCount: 2, dateDisplay: .elapsedHours)
        ]
        let sheet = Worksheet(id: 1, name: "Sample", rowCount: 2, columns: columns)
        for headers in [true, false] {
            let data = try ExcelWorksheetWriting.encode([sheet], includesHeaders: headers)
            let excel = try ExcelWorkbook(data: data, name: "Sample")
            let restored = try excel.workbook().sheets[0].columns
            XCTAssertEqual(restored.map(\.kind), columns.map(\.kind))
            XCTAssertEqual(restored.map(\.dateDisplay), columns.map(\.dateDisplay))
            XCTAssertEqual(restored.map(\.values), columns.map(\.values))
            var override = ExcelWorkbook.Selection(excel.sheets[0])
            override.columnTypes = [1: .numeric, 2: .text]
            XCTAssertEqual(try excel.workbook([override]).sheets[0].columns.prefix(2).map(\.kind), [.numeric, .text])
        }
    }

    func testExcelStoredMissingRowsPreservePercentageAfterLeadingBlanks() throws {
        let labels = Column(id: "C1", name: "City", kind: .text, values: [.missing, .missing, .text("Москва")])
        var rate = Column(id: "C2", name: "Rate", kind: .numeric, values: [.missing, .missing, .missing], storedRowCount: 3)
        rate.numericNotation = .percentage
        let sheet = Worksheet(id: 1, name: "Sample", rowCount: 3, columns: [labels, rate])
        for headers in [true, false] {
            let data = try ExcelWorksheetWriting.encode([sheet], includesHeaders: headers)
            let excel = try ExcelWorkbook(data: data, name: "Sample")
            let restored = try excel.workbook().sheets[0].columns
            XCTAssertEqual(restored.map(\.values), sheet.columns.map(\.values))
            XCTAssertEqual(restored[1].dataRowCount, 3)
            XCTAssertEqual(restored[1].numericNotation, .percentage)
            var override = ExcelWorkbook.Selection(excel.sheets[0])
            override.columnTypes[2] = .text
            XCTAssertNil(try excel.workbook([override]).sheets[0].columns[1].numericNotation)
        }
    }

    func testExcelStoredMissingRowsKeepColumnLengths() throws {
        let columns = [
            Column(id: "C1", name: "A", kind: .numeric, values: [.number(4), .missing, .missing], storedRowCount: 2),
            Column(id: "C2", name: "B", kind: .numeric, values: [.missing, .missing, .missing], storedRowCount: 3)
        ]
        let sheet = Worksheet(id: 1, name: "Sample", rowCount: 3, columns: columns)
        for headers in [true, false] {
            let data = try ExcelWorksheetWriting.encode([sheet], includesHeaders: headers)
            let book = try ExcelWorkbook(data: data, name: "Sample").workbook()
            XCTAssertEqual(book.sheets[0].rowCount, 3)
            XCTAssertEqual(book.sheets[0].columns.map(\.dataRowCount), [2, 3])
            XCTAssertEqual(book.sheets[0].columns.map(\.values), columns.map(\.values))
        }
    }

    func testEmptyCachedFormulaStringIsDistinctFromAbsentResult() throws {
        for (type, cache, expected, absent) in [("str", "<v/>", Cell.text(""), 1),
                                               ("str", "", .missing, 2), ("n", "<v/>", .missing, 2)] {
            let cell = #"<c r="C2" t="\#(type)"><f>""</f>\#(cache)</c>"#
            let data = try fixture(formulaCell: cell)
            let book = try ExcelWorkbook(data: data, name: "Cache").workbook()
            XCTAssertTrue(book.unhandled.contains { $0.contains("\(absent) без сохранённого результата") })
            let sheet = try XCTUnwrap(book.sheets.first)
            let output = try ExcelWorksheetWriting.encode([sheet])
            let restored = try ExcelWorkbook(data: output, name: "Reopened").workbook()
            for current in [sheet, try XCTUnwrap(restored.sheets.first)] {
                let column = try XCTUnwrap(current.columns.first { $0.name == "Value" })
                XCTAssertEqual(column.values, [expected, .missing, .missing])
            }
        }
    }

    func testExcelStoredMissingRowsRemainDistinctFromEmptyText() throws {
        let values: [Cell] = [.text(""), .missing, .text(" "), .text("")]
        let column = Column(id: "C1", name: "Label", kind: .text, values: values)
        let sheet = Worksheet(id: 1, name: "Sample", rowCount: values.count, columns: [column])
        for headers in [true, false] {
            let data = try ExcelWorksheetWriting.encode([sheet], includesHeaders: headers)
            let restored = try ExcelWorkbook(data: data, name: "Sample").workbook().sheets[0]
            XCTAssertEqual(restored.rowCount, values.count)
            XCTAssertEqual(restored.columns.map(\.values), [values])
        }
    }

    func testExcelEscapesInSharedAndInlineStrings() throws {
        let data = try fixture(sharedText: "A_x000D_Б", inlineText: "_x005F_x000D_x000A_")
        let sheet = try ExcelWorkbook(data: data, name: "Escapes").workbook().sheets[0]
        XCTAssertEqual(sheet.columns[0].values, [.text("A\rБ A"), .missing, .text("_x000D_x000A_")])

        let legacy = try fixture(rowAttributes: #"xmlns:sigma="urn:craft-sigmatab:worksheet:1" sigma:header="1""#,
                                 inlineText: "_x000D_")
        let oldSheet = try ExcelWorkbook(data: legacy, name: "Legacy").workbook().sheets[0]
        XCTAssertEqual(oldSheet.columns[0].values.last, .text("_x000D_"))
    }

    func testExcelEscapesRemainDistinctFromLiteralText() throws {
        let values: [Cell] = [.text("А\r\nБ"), .text("_x000D_"), .text("_x005F_"), .text("a\u{B}b"),
                              .text("_x0041_x0042_x0043_"), .text("_x0041_"), .text("_x000D_x000A_"), .text("_x+123_"), .text("🧪"),
                              .text("_x0041\u{B}"), .text("А_x00af\u{1}Б"), .text("_x005F\u{C}"),
                              .text("А&\u{301}Б"), .text("<\u{301}>\u{301}"), .text("\r\u{301}")]
        let column = Column(id: "C1", name: "_x000D_", kind: .text, values: values)
        let sheet = Worksheet(id: 1, name: "Text&\u{301}\"\u{301}", rowCount: values.count, columns: [column])
        for headers in [true, false] {
            let data = try ExcelWorksheetWriting.encode([sheet], includesHeaders: headers)
            let package = try WorkbookReading.Zip(data, malformed: WorkbookReading.archiveError)
            let xml = String(decoding: try package.contents(at: "xl/worksheets/sheet1.xml"), as: UTF8.self)
            XCTAssertTrue(xml.contains(">_x005F_x000D_</t>"))
            XCTAssertTrue(xml.contains(">a_x000B_b</t>"))
            XCTAssertTrue(xml.contains(">__x0078_0041__x0078_0042__x0078_0043_</t>"))
            let restored = try ExcelWorkbook(data: data, name: "Text").workbook().sheets[0]
            XCTAssertEqual(restored.name, sheet.name)
            if headers { XCTAssertEqual(restored.columns[0].name, column.name) }
            XCTAssertEqual(restored.columns[0].values, values)
        }
    }

    func testExcelHeaderNamespace() throws {
        let uri = "urn:craft-sigmatab:worksheet:1"
        for (binding, expected) in [
            (#"xmlns:st="\#(uri)" st:header="0""#, false),
            (#"xmlns:sigma="urn:other" sigma:header="0""#, true),
            (#"header="0""#, true)
        ] {
            let data = try fixture(rowAttributes: binding)
            let source = try ExcelWorkbook(data: data, name: "Namespaces")
            XCTAssertEqual(source.sheets[0].suggestsHeaders, expected, binding)
        }
    }

    private func fixture(target: String = "worksheets/measurements.xml", mode: String? = nil,
                         secondID: String = "empty", extra: String = "", rowAttributes: String = "",
                         sharedText: String = "001", inlineText: String = "003",
                         customFormat: String? = nil, lastFormatID: Int? = nil,
                         formulaCell: String = #"<c r="C2"><f>5+7.5</f><v>12.5</v></c>"#) throws -> Data {
        let targetMode = mode.map { " TargetMode=\"\($0)\"" } ?? ""
        let main = "http://schemas.openxmlformats.org/spreadsheetml/2006/main"
        let package = "http://schemas.openxmlformats.org/package/2006/relationships"
        let document = "http://schemas.openxmlformats.org/officeDocument/2006/relationships"
        let formats = customFormat.map { #"<numFmts count="1"><numFmt numFmtId="164" formatCode="\#($0)"/></numFmts>"# } ?? ""
        let entries = [
            "_rels/.rels": """
            <Relationships xmlns="\(package)"><Relationship Id="main" Type="\(document)/officeDocument" Target="custom/workbook.xml"/></Relationships>
            """,
            "custom/workbook.xml": """
            <workbook xmlns="\(main)" xmlns:r="\(document)"><workbookPr date1904="1"/><sheets>
              <sheet name="Measurements" sheetId="42" r:id="data"/><sheet name="Empty" sheetId="17" r:id="\(secondID)"/>
            </sheets></workbook>
            """,
            "custom/_rels/workbook.xml.rels": """
            <Relationships xmlns="\(package)">
              <Relationship Id="data" Type="\(document)/worksheet" Target="\(target)"\(targetMode)/>
              <Relationship Id="empty" Type="\(document)/worksheet" Target="/custom/worksheets/empty.xml"/>
              <Relationship Id="style" Type="\(document)/styles" Target="style.xml"/>
              \(extra)
              <Relationship Id="strings" Type="\(document)/sharedStrings" Target="strings.xml"/>
            </Relationships>
            """,
            "custom/strings.xml": """
            <sst xmlns="\(main)"><si><t>Code</t></si><si><r><t>\(sharedText)</t></r><rPh sb="0" eb="1"><t>ignored</t></rPh><r><t xml:space="preserve"> A</t></r></si></sst>
            """,
            "custom/style.xml": """
            <styleSheet xmlns="\(main)">\(formats)<cellXfs count="3"><xf numFmtId="0"/><xf numFmtId="\(customFormat == nil ? 14 : 164)"/><xf numFmtId="\(lastFormatID ?? 0)"/></cellXfs></styleSheet>
            """,
            "custom/worksheets/measurements.xml": """
            <worksheet xmlns="\(main)"><sheetData>
              <row r="1" \(rowAttributes)><c r="A1" t="s"><v>0</v></c><c r="B1" t="inlineStr"><is><t>Measured</t></is></c>
              <c r="C1" t="inlineStr"><is><t>Value</t></is></c></row>
              <row r="2"><c r="A2" t="s"><v>1</v></c><c r="B2" s="1"><v>1</v></c>\(formulaCell)</row>
              <row r="4"><c r="A4" t="inlineStr"><is><t>\(inlineText)</t></is></c><c r="B4" s="\(lastFormatID == nil ? 1 : 2)"><v>2</v></c><c r="C4"><f>99</f></c></row>
            </sheetData></worksheet>
            """,
            "custom/worksheets/empty.xml": "<worksheet xmlns=\"\(main)\"><sheetData/></worksheet>"
        ]
        let archive = try Archive(accessMode: .create)
        for (name, value) in entries {
            let data = Data(value.utf8)
            try archive.addEntry(with: name, type: .file, uncompressedSize: Int64(data.count)) { position, count in
                data.subdata(in: Int(position)..<Int(position) + count)
            }
        }
        return try XCTUnwrap(archive.data)
    }
}
