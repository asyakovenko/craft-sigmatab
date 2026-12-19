import XCTest
import ZIPFoundation
@testable import SigmaCore

final class ExcelWorkbookTests: XCTestCase {
    func testWSAVEWithXLSXIncludesInactiveWorksheetsInOrder() throws {
        let first = Worksheet(id: 1, name: "A/B", rowCount: 1,
                              columns: [Column(id: "C1", name: "Number", kind: .numeric, values: [.number(12.5)])])
        let second = Worksheet(id: 2, name: "a:b", rowCount: 2,
                               columns: [Column(id: "C1", name: "Label", kind: .text, values: [.text("А;Б"), .missing]),
                                         Column(id: "C2", name: "Day", kind: .dateSerial,
                                                values: [.number(45000), .number(45002)], dateDisplay: .date)])
        let workbook = Workbook(name: "Two sheets", sheets: [first, second])
        for headers in [true, false] {
            let suffix = headers ? "." : ";\nNOVNAMES."
            let output = try SessionCommands.execute("WSAVE \"two sheets\";\nFTYPE;\nXLSX" + suffix,
                                                     workbook: workbook, sheetID: second.id,
                                                     execDirectory: FileManager.default.temporaryDirectory)
            XCTAssertNil(output.issue)
            let excel = try ExcelWorkbook(data: XCTUnwrap(output.worksheetExports.first).data, name: workbook.name)
            XCTAssertEqual(excel.sheets.map(\.name), ["A-B", "a-b (2)"])
            var selections = excel.sheets.map(ExcelWorkbook.Selection.init)
            for index in selections.indices { selections[index].hasHeaders = headers }
            let restored = try excel.workbook(selections)
            XCTAssertEqual(restored.sheets.map { $0.columns.map(\.values) }, workbook.sheets.map { $0.columns.map(\.values) })
            XCTAssertEqual(restored.sheets.map { $0.columns.map(\.kind) }, workbook.sheets.map { $0.columns.map(\.kind) })
            XCTAssertEqual(restored.sheets.last?.columns.last?.dateDisplay, .date)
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

    private func fixture(target: String = "worksheets/measurements.xml", mode: String? = nil,
                         secondID: String = "empty", extra: String = "") throws -> Data {
        let targetMode = mode.map { " TargetMode=\"\($0)\"" } ?? ""
        let main = "http://schemas.openxmlformats.org/spreadsheetml/2006/main"
        let package = "http://schemas.openxmlformats.org/package/2006/relationships"
        let document = "http://schemas.openxmlformats.org/officeDocument/2006/relationships"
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
            <sst xmlns="\(main)"><si><t>Code</t></si><si><r><t>001</t></r><rPh sb="0" eb="1"><t>ignored</t></rPh><r><t xml:space="preserve"> A</t></r></si></sst>
            """,
            "custom/style.xml": """
            <styleSheet xmlns="\(main)"><cellXfs count="2"><xf numFmtId="0"/><xf numFmtId="14"/></cellXfs></styleSheet>
            """,
            "custom/worksheets/measurements.xml": """
            <worksheet xmlns="\(main)"><sheetData>
              <row r="1"><c r="A1" t="s"><v>0</v></c><c r="B1" t="inlineStr"><is><t>Measured</t></is></c>
              <c r="C1" t="inlineStr"><is><t>Value</t></is></c></row>
              <row r="2"><c r="A2" t="s"><v>1</v></c><c r="B2" s="1"><v>1</v></c><c r="C2"><f>5+7.5</f><v>12.5</v></c></row>
              <row r="4"><c r="A4" t="inlineStr"><is><t>003</t></is></c><c r="B4" s="1"><v>2</v></c><c r="C4"><f>99</f></c></row>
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
