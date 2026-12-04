import XCTest
@testable import SigmaCore

final class WorksheetEditingTests: XCTestCase {
    func testDelimitedExportPreservesRawValuesAndQuotedFields() throws {
        let name = "Код;номер"
        let text = "Код, \"А\"\tстрока\r\nдва"
        let columns = [Column(id: "C1", name: name, kind: .text, values: [.text("007"), .text(text), .missing]),
                       Column(id: "C2", name: "Доля", kind: .numeric, values: [.number(0.1234567890123456), .number(-3), .missing])]
        let sheet = Worksheet(id: 0, name: "Образец", rowCount: 3, columns: columns)
        for tab in [false, true] {
            let bytes = try DelimitedWorkbook.encode(sheet, tabSeparated: tab)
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
