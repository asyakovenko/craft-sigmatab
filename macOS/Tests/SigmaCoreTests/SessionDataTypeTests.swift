import XCTest
@testable import SigmaCore

final class SessionDataTypeTests: XCTestCase {
    func testDataTypeCodesAndConstantHistorySurviveReopen() throws {
        let sheet = Worksheet(id: 1, name: "Types", rowCount: 3, columns: [
            Column(id: "C1", name: "Label", kind: .text, values: [.text("42"), .missing, .text("A")]),
            Column(id: "C2", name: "Real", kind: .numeric, values: [.number(1), .missing, .number(2.5)]),
            Column(id: "C3", name: "Integer", kind: .numeric, values: [.missing, .number(-2), .number(0)]),
            Column(id: "C4", name: "Day", kind: .dateSerial, values: [.number(45000), .missing, .missing]),
            Column(id: "C5", name: "Empty", kind: .numeric, values: [.missing, .missing, .missing])
        ])
        let result = try SessionCommands.execute("""
            DTYPE 'Label' K1.
            DTYPE C2 K2.
            dtype C3 K3.
            DTYPE C4 K4.
            DTYPE C5 K5.
            DTYPE K999 K6.
            DTYPE K5 K7.
            LET K8 = "123"
            DTYPE K8 K8.
            """, workbook: .init(name: "Types", sheets: [sheet]), sheetID: 1)
        XCTAssertNil(result.issue)
        XCTAssertTrue(result.reports.isEmpty)
        XCTAssertEqual(result.history.count, 9)
        var original = SigmaProject(workbook: result.workbook)
        original.sessionHistory = result.history
        let project = try SigmaProject.decode(original.encode())
        XCTAssertEqual(project.sessionHistory.map(\.text), result.history.map(\.text))
        let saved = try XCTUnwrap(project.workbook.sheets.first)
        XCTAssertEqual(saved.columns, sheet.columns)
        XCTAssertEqual((1...8).map { saved.constants?[$0]?.value }, [0, 1, 2, 3, 10, 1, 2, 0])
    }

    func testInvalidTypeRequestsCannotOverwriteFormulaOrData() throws {
        let initial = try DelimitedWorkbook.read(Data("X\n2\n3\n".utf8), name: "Test")
        let setup = try SessionCommands.execute("FORMULA K1 = SUM(C1)", workbook: initial, sheetID: 0)
        XCTAssertNil(setup.issue)
        for source in ["DTYPE C1 K1.", "DTYPE C1 C2.", "DTYPE K5 K2.", "DTYPE C1 K1001.",
                       "DTYPE C1 K2;\nFORMAT.", "LET K2 = DTYPE(C1)"] {
            let result = try SessionCommands.execute(source, workbook: setup.workbook, sheetID: 0)
            XCTAssertNotNil(result.issue, source)
            XCTAssertEqual(result.workbook, setup.workbook)
        }
    }

    func testTextFormatKeepsLeadingZerosAfterReopen() throws {
        let columns = [Column(id: "C1", name: "Code", kind: .numeric, values: [.missing]),
                       Column(id: "C2", name: "Day", kind: .dateSerial, values: [.missing]),
                       Column(id: "C3", name: "Label", kind: .text, values: [.text("ABC")])]
        let book = Workbook(name: "Codes", sheets: [.init(id: 1, name: "Data", rowCount: 1, columns: columns)])
        let result = try SessionCommands.execute("FNUM C1;\nFIXED 2.\nFTEXT C1-C3.\nFTEX 'Code'.", workbook: book, sheetID: 1)
        XCTAssertNil(result.issue)
        XCTAssertEqual(result.history.count, 3)
        var saved = result.workbook
        try saved.sheets[0].editCell(row: 0, columnID: "C1", text: "00123")
        let reopened = try SigmaProject.decode(SigmaProject(workbook: saved).encode())
        let output = reopened.workbook.sheets[0].columns
        XCTAssertEqual(output.map(\.kind), [.text, .text, .text])
        XCTAssertNil(output[0].fixedDecimalPlaces)
        XCTAssertEqual(output[0].values, [.text("00123")])
        XCTAssertEqual(output[2], columns[2])
    }

    func testTextFormatRejectsPartialConversion() throws {
        let columns = [Column(id: "C1", name: "Code", kind: .numeric, values: [.missing]),
                       Column(id: "C2", name: "Value", kind: .numeric, values: [.number(10)])]
        let book = Workbook(name: "Test", sheets: [.init(id: 1, name: "Data", rowCount: 1, columns: columns)])
        for source in ["FTEXT C1-C2.", "FTEXT.", "FTEXT C1;\nFIXED 2.", "FTEXT 'Unknown'."] {
            let result = try SessionCommands.execute(source, workbook: book, sheetID: 1)
            XCTAssertNotNil(result.issue, source)
            XCTAssertEqual(result.workbook, book)
        }
    }

    func testFormatsCreateNumberedColumnsOnBlankSheet() throws {
        let book = Workbook(name: "Test", sheets: [.init(id: 1, name: "Data", rowCount: 2, columns: [])])
        let result = try SessionCommands.execute("FTEXT C1-C2 c1.\nFNUMERIC C4;\nFIXED 2.", workbook: book, sheetID: 1)
        XCTAssertNil(result.issue)
        var saved = result.workbook
        try saved.sheets[0].editCell(row: 1, columnID: "C2", text: "00123")
        try saved.sheets[0].editCell(row: 0, columnID: "C4", text: "12")
        let reopened = try SigmaProject.decode(SigmaProject(workbook: saved).encode())
        let columns = reopened.workbook.sheets[0].columns
        XCTAssertEqual(columns.map(\.id), ["C1", "C2", "C4"])
        XCTAssertEqual(columns.map(\.kind), [.text, .text, .numeric])
        XCTAssertEqual(columns.last?.fixedDecimalPlaces, 2)
        XCTAssertEqual(columns.last?.values, [.number(12), .missing])
        XCTAssertEqual(columns.first(where: { $0.id == "C2" })?.values, [.missing, .text("00123")])
    }

    func testFailedFormatDoesNotLeaveNewColumns() throws {
        let book = try DelimitedWorkbook.read(Data("X\n42\n".utf8), name: "Test")
        for source in ["FTEXT C3 C1.", "FTEXT C3 'C4'.", "FTEXT C3 C2049.",
                       "FNUM C3 'Other';\nAUTO.", "FNUM C3 C0;\nFIXED 1."] {
            let result = try SessionCommands.execute(source, workbook: book, sheetID: 0)
            XCTAssertNotNil(result.issue, source)
            XCTAssertEqual(result.workbook, book)
        }
    }

    func testDateFormatExamplesKeepTimeAfterReopen() throws {
        let column = Column(id: "C1", name: "Day", kind: .dateSerial, values: [.number(43245.5 + 0.125 / 86400)])
        let book = Workbook(name: "Test", sheets: [.init(id: 1, name: "Data", rowCount: 1, columns: [column])])
        for (mask, expected) in [("m/d/yy", "5/25/18"), ("m-d-yy", "5-25-18"), ("dd.mm.yyyy", "25.05.2018"),
                                 ("yyyy-mm-dd", "2018-05-25"), ("hh:mm:ss", "12:00:00"), ("hh:mm", "12:00")] {
            let result = try SessionCommands.execute("FDATE/TIME 'Day';\nFORMAT (DT\(mask)).", workbook: book, sheetID: 1)
            XCTAssertNil(result.issue)
            let project = try SigmaProject.decode(SigmaProject(workbook: result.workbook).encode())
            let saved = project.workbook.sheets[0].columns[0]
            XCTAssertEqual(saved.values, column.values)
            XCTAssertEqual(saved.displayText(for: saved.values[0]), expected)
        }
    }

    func testDateFormatOnEmptyRange() throws {
        let book = Workbook(name: "Test", sheets: [.init(id: 1, name: "Data", rowCount: 1, columns: [])])
        let result = try SessionCommands.execute("FDATE/TIME C1-C2;\nFORMAT (2DTm-d-yy).\nFDAT C3.", workbook: book, sheetID: 1)
        XCTAssertNil(result.issue)
        XCTAssertEqual(result.worksheet.columns.map(\.dateDisplay), [.date, .date, .dateTime])
        for column in result.worksheet.columns.prefix(2) {
            XCTAssertEqual(column.displayText(for: .number(43245)), "5-25-18")
        }
    }

    func testMalformedDateFormatLeavesWorksheetIntact() throws {
        let book = try DelimitedWorkbook.read(Data("X\n42\n".utf8), name: "Test")
        for source in ["FDAT C2 C1.", "FDAT C2;\nFORMAT (DTdd/mm/dd).", "FDAT C2-C3;\nFORMAT (DTm/d/yy).",
                       "FDAT C2;\nFORMAT (DTm/d/yy);\nAUTO.", "FDAT C2;\nFORMAT (DT)."] {
            let result = try SessionCommands.execute(source, workbook: book, sheetID: 0)
            XCTAssertNotNil(result.issue, source)
            XCTAssertEqual(result.workbook, book)
        }
    }

    func testMonthNamesAndCombinedFormatsKeepSerialAndHistory() throws {
        let value = Cell.number(43105.25)
        let column = Column(id: "C1", name: "Day", kind: .dateSerial, values: [value])
        let book = Workbook(name: "Test", sheets: [.init(id: 1, name: "Data", rowCount: 1, columns: [column])])
        let january = Locale.current.language.languageCode?.identifier == "ru" ? "Январь" : "January"
        for (mask, expected) in [("d-mmmm-yy", "5-\(january)-18"), ("mmmm yyyy", "\(january) 2018"),
                                 ("mmmm d", "\(january) 5"), ("d mmmm", "5 \(january)"), ("d mmmm yy", "5 \(january) 18"),
                                 ("yyyy-mm-dd hh:mm:ss", "2018-01-05 06:00:00"), ("m/d h:mm", "1/5 6:00")] {
            let command = "FDATE/TIME C1;\nFORMAT (DT\(mask))."
            let result = try SessionCommands.execute(command, workbook: book, sheetID: 1)
            XCTAssertNil(result.issue, mask)
            XCTAssertEqual(result.history.first?.text, command)
            let project = try SigmaProject.decode(SigmaProject(workbook: result.workbook).encode())
            let saved = project.workbook.sheets[0].columns[0]
            XCTAssertEqual(saved.values, [value])
            XCTAssertEqual(saved.displayText(for: value), expected, mask)
        }
        for mask in ["mm mmmm yy", "d yy", "d mmmm yy extra", "m/d invalid"] {
            let result = try SessionCommands.execute("FDAT C1;\nFORMAT (DT\(mask)).", workbook: book, sheetID: 1)
            XCTAssertNotNil(result.issue, mask)
            XCTAssertEqual(result.workbook, book)
        }
    }

    func testPrintTypeCodesFromMinitabWorksheet() throws {
        let book = Workbook(name: "Types", sheets: [.init(id: 1, name: "Data", rowCount: 1, columns: [])])
        let result = try SessionCommands.execute("""
            FTEXT C1-C2.
            FNUMERIC C4;
            FIXED 2.
            FDATE/TIME C5-C6;
            FORMAT (2DTm-d-yy).
            LET C1 = "00123"
            LET C4 = 12
            FNUMERIC C4;
            FIXED 2.
            LET C5 = 86491/2
            DATE C5 C6.
            FDATE/TIME C6;
            FORMAT (DTm-d-yy).
            DTYPE C1 K1.
            DTYPE C4 K2.
            DTYPE C5 K3.
            DTYPE C2 K4.
            DTYPE C6 K5.
            PRINT K1-K5.
            """, workbook: book, sheetID: 1)
        XCTAssertNil(result.issue)
        let tables = try XCTUnwrap(result.reports.first?.minitabTables)
        XCTAssertEqual(tables.map(\.headers), [["Константа", "Значение"]])
        XCTAssertEqual(tables.first?.rows, [0, 2, 1, 10, 3].enumerated().map { [.text("K\($0.offset + 1)"), .number(Double($0.element))] })
        let day = try XCTUnwrap(result.worksheet.columns.first { $0.id == "C6" })
        XCTAssertEqual(day.displayText(for: day.values[0]), "5-25-18")
        let reverse = try SessionCommands.execute("PRINT K3-K1 C1.", workbook: result.workbook, sheetID: 1)
        XCTAssertNil(reverse.issue)
        XCTAssertEqual(reverse.reports.first?.minitabTables?.flatMap(\.rows), [[.text("K3"), .number(1)], [.text("K2"), .number(2)], [.text("K1"), .number(0)], [.text("00123")]])
        for source in ["PRINT K1-K6.", "PRINT K1-K1001."] {
            let invalid = try SessionCommands.execute(source, workbook: result.workbook, sheetID: 1)
            XCTAssertNotNil(invalid.issue)
            XCTAssertTrue(invalid.reports.isEmpty)
            XCTAssertEqual(invalid.workbook, result.workbook)
        }
    }

    func testMinitabRussianMonthsOnSheetAndECDF() throws {
        let russian = Locale.current.language.languageCode?.identifier == "ru"
        let expected = russian ? "25-Май-18" : "25-May-18"
        XCTAssertEqual(WorksheetDates.parse("5-Январь-18"), 43105)
        XCTAssertEqual(WorksheetDates.parse("25-Май-18"), 43245)
        XCTAssertEqual(WorksheetDates.parse("май 2018"), WorksheetDates.parse("May 2018"))
        XCTAssertEqual(WorksheetDates.parse("25-May-18"), 43245)
        XCTAssertNil(WorksheetDates.parse("25-Ма-18"))
        let column = Column(id: "C1", name: "Day", kind: .dateSerial, values: [.number(43105), .number(43245.5)])
        let book = Workbook(name: "Test", sheets: [.init(id: 1, name: "Data", rowCount: 2, columns: [column])])
        let result = try SessionCommands.execute("FDATE/TIME C1;\nFORMAT (DTd-mmmm-yy).\nPRINT C1.\nECDF C1.", workbook: book, sheetID: 1)
        XCTAssertNil(result.issue)
        let project = try SigmaProject.decode(SigmaProject(workbook: result.workbook, runs: result.reports).encode())
        XCTAssertEqual(project.runs.first?.minitabTables?.first?.rows.last, [.text(expected)])
        let plot = try XCTUnwrap(project.runs.last?.minitabTables.flatMap(EmpiricalCDF.init(tables:)))
        XCTAssertEqual(plot.dateText(43245.5), expected)
        XCTAssertEqual(project.workbook.sheets[0].columns[0].values, column.values)
    }

    func testPrintExecStoresOneTableAndPreservesMixedValues() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        let script = "LET K1 = 12\nLET K2 = \"00123\"\nNAME K2 \"Code\".\nPRINT K1-K2."
        try script.write(to: folder.appendingPathComponent("display.mtb"), atomically: true, encoding: .utf8)
        let book = try DelimitedWorkbook.read(Data("A\n4\n".utf8), name: "Test")
        let result = try SessionCommands.execute("EXEC \"display.mtb\"", workbook: book, sheetID: 0, execDirectory: folder)
        XCTAssertNil(result.issue)
        let saved = try SigmaProject.decode(SigmaProject(workbook: result.workbook, runs: result.reports).encode())
        let run = try XCTUnwrap(saved.runs.first)
        let tables = try XCTUnwrap(run.minitabTables)
        XCTAssertEqual(tables.count, 1)
        XCTAssertEqual(tables.first?.rows, [[.text("K1"), .number(12)], [.text("K2 · Code"), .text("00123")]])
        let parts = try ResultOutputExport.prepare(run, source: .current)
        XCTAssertTrue(parts.contains(.displayedTable(try XCTUnwrap(tables.first))))
    }
}
