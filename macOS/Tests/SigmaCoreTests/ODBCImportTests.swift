import XCTest
@testable import SigmaCore

final class ODBCImportTests: XCTestCase {
    func testRelativeFileDSNUsesExecFolderEvenWithoutTrailingSlash() throws {
        let files = FileManager.default
        let root = files.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let folder = root.appendingPathComponent("Exec folder", isDirectory: false)
        try files.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: root) }
        let file = folder.appendingPathComponent("input.dsn")
        try Data().write(to: root.appendingPathComponent("input.dsn"))
        try Data().write(to: file)
        let request = try ODBCSession.Connection("FILEDSN=input.dsn;", relativeTo: folder)
        guard case let .attributes(attributes, url, _) = request.target else { return XCTFail("Expected FILEDSN") }
        XCTAssertEqual(url?.path, file.standardizedFileURL.path)
        XCTAssertEqual(attributes.first?.1, file.standardizedFileURL.path)
        XCTAssertEqual(request.replaySource, "FILEDSN={\(file.standardizedFileURL.path)};")
        try files.removeItem(at: file)
        XCTAssertThrowsError(try ODBCSession.Connection("FILEDSN=input.dsn;", relativeTo: folder))
    }

    func testFileDSNHistoryReopensOriginalSourceAfterDirectoryChange() throws {
        guard let path = ProcessInfo.processInfo.environment["CRAFT_ODBC_FILE_DSN"] else {
            throw XCTSkip("CRAFT_ODBC_FILE_DSN is not set")
        }
        let file = URL(fileURLWithPath: path)
        let book = try DelimitedWorkbook.read(Data("X\n42\n".utf8), name: "Replay")
        let command = #"""
            ODBC;
            CONNECT "FILEDSN={\#(file.lastPathComponent)};";
            SQLSTRING "SELECT run FROM ""Process data"" WHERE run = 2";
            COLUMNS 2.
            """#
        let id = book.sheets[0].id
        let first = try SessionCommands.execute(command, workbook: book, sheetID: id,
                                                execDirectory: file.deletingLastPathComponent())
        XCTAssertNil(first.issue)
        var project = SigmaProject(workbook: first.workbook)
        project.sessionHistory = first.history
        let saved = try SigmaProject.decode(project.encode())
        let replay = try XCTUnwrap(saved.sessionHistory.first?.text)
        let other = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: other, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: other) }
        let result = try SessionCommands.execute(replay, workbook: saved.workbook, sheetID: id, execDirectory: other)
        XCTAssertNil(result.issue)
        XCTAssertEqual(result.history.count, 1)
        XCTAssertEqual(result.worksheet.columns.map(\.values), [[.number(42)], [.number(2)]])
    }

    func testFileDSNEncodingsAndIncompleteUTF16() throws {
        let source = "[ODBC]\r\nDriver = Example\r\n"
        XCTAssertEqual(try ODBCImport.fileDriver(Data(source.utf8)), "Example")
        for encoding in [String.Encoding.utf8, .utf16LittleEndian, .utf16BigEndian] {
            var data = try XCTUnwrap(("\u{FEFF}" + source).data(using: encoding))
            XCTAssertEqual(try ODBCImport.fileDriver(data), "Example")
            if encoding != .utf8 {
                data.append(0)
                XCTAssertThrowsError(try ODBCImport.fileDriver(data))
            }
        }
    }

    func testFileDSNRejectsInvalidSourceBeforeConnecting() {
        let source = "[ODBC]\nDriver=Example\n"
        for suffix in ["Driver=Other", "Driver=", "Setup=Other", "Setup64=Other", "Driver64=Other", "FileDSN=Other", "SaveFile=Other", "Label=a\0b"] {
            XCTAssertThrowsError(try ODBCImport.fileDriver(Data((source + suffix).utf8)))
        }
        XCTAssertThrowsError(try ODBCImport.fileDriver(Data("[Other]\nDriver=Example".utf8)))
        XCTAssertThrowsError(try ODBCImport.fileDriver(Data((source + String(repeating: " ", count: 65_537)).utf8)))
    }

    func testReplacingBlankWorksheetWithQueryUpdatesRevision() throws {
        var book = Workbook(name: "ODBC", sheets: [])
        _ = try book.addSheet(name: "Empty")
        var sheet = try XCTUnwrap(book.sheets.first)
        let original = sheet
        try ODBCImport.append([], to: &sheet)
        XCTAssertEqual(sheet, original)
        let incoming = Column(id: "C1", name: "Imported", kind: .numeric, values: [.number(42)])
        try ODBCImport.append([incoming], to: &sheet)
        XCTAssertNotEqual(sheet.dataRevision, original.dataRevision)
        XCTAssertEqual(sheet.columns.first?.values, [.number(42)])
        try book.replaceSheet(sheet, preservingRevisionWhenAppending: true, preservingRevisionWhenPadding: true)
        XCTAssertEqual(book.sheets.first?.dataRevision, sheet.dataRevision)
        let importedRevision = sheet.dataRevision
        try ODBCImport.append([incoming], to: &sheet)
        XCTAssertEqual(sheet.dataRevision, importedRevision)
        let unchanged = sheet
        XCTAssertThrowsError(try ODBCImport.append(Array(repeating: incoming, count: 2_049), to: &sheet))
        XCTAssertEqual(sheet, unchanged)
    }
    func testODBCColumnNamesPreserveUTF8AcrossBufferBoundary() throws {
        guard ProcessInfo.processInfo.environment["CRAFT_ODBC_FIXTURE"] == "1" else {
            throw XCTSkip("CRAFT_ODBC_FIXTURE is not set")
        }
        let request = try ODBCSession.Connection("DSN=CraftFixture;", relativeTo: nil)
        let names = [1023, 1024, 1300].map { String(repeating: "a", count: $0 - 2) + "Я" }
        let fields = names.enumerated().map { "\($0.offset) AS \"\($0.element)\"" }
        let columns = try ODBCImport.readSession("SELECT " + fields.joined(separator: ", "),
                                                 connection: request, cancellation: {})
        XCTAssertEqual(columns.map(\.name), names)
        XCTAssertEqual(columns.map(\.values), [[.number(0)], [.number(1)], [.number(2)]])
        for length in [32_767, 65_537, 66_836] {
            let alias = String(repeating: "a", count: length)
            XCTAssertThrowsError(try ODBCImport.readSession("SELECT 1 AS \"\(alias)\"",
                                                           connection: request, cancellation: {}))
        }
    }

    func testODBCSessionCommandAndExecRefreshColumns() throws {
        guard ProcessInfo.processInfo.environment["CRAFT_ODBC_FIXTURE"] == "1" else {
            throw XCTSkip("CRAFT_ODBC_FIXTURE is not set")
        }
        let book = try DelimitedWorkbook.read(Data("Original\n24\n14\n18\n".utf8), name: "ODBC")
        let sheetID = book.sheets[0].id
        let result = try SessionCommands.execute(#"""
            ODBC;
            CONNECT "DSN=CraftFixture;UID=fixture-user;PWD=fixture-only;";
            SQLSTRING "SELECT run, ""Label name"" FROM ""Process data"" WHERE run >= 2 ORDER BY run".
            """#, workbook: book, sheetID: sheetID)
        XCTAssertNil(result.issue)
        XCTAssertEqual(result.worksheet.columns.map(\.name), ["Original", "run", "Label name"])
        XCTAssertEqual(result.worksheet.columns.dropFirst().first?.values, [.number(2), .number(3), .missing])
        XCTAssertFalse(result.history.contains { $0.text.contains("fixture-only") || $0.text.contains("fixture-user") })
        XCTAssertTrue(result.history.first?.text.contains("DSN=CraftFixture") == true)

        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try #"""
            ODBC;
            CONNECT "DSN=CraftFixture;";
            SQLSTRING "WITH sample AS (
              SELECT run, ""Label name"" FROM ""Process data"" WHERE run = 1
            ) SELECT * FROM sample;";
            COLUMNS 2:k1.
            """#.write(to: folder.appending(path: "Refresh.MTB"), atomically: false, encoding: .utf8)
        let refresh = try SessionCommands.execute("LET K1 = 3\nEXECUTE \"Refresh.MTB\" 2.", workbook: result.workbook,
                                                  sheetID: sheetID, execDirectory: folder)
        XCTAssertNil(refresh.issue)
        XCTAssertEqual(refresh.worksheet.columns.count, 3)
        XCTAssertEqual(refresh.worksheet.columns[0].values, [.number(24), .number(14), .number(18)])
        XCTAssertEqual(refresh.worksheet.columns.dropFirst().first?.values, [.number(1), .missing, .missing])
        XCTAssertEqual(refresh.worksheet.columns.dropFirst(2).first?.values, [.text("omit"), .missing, .missing])
        XCTAssertEqual(refresh.history.filter { $0.text.hasPrefix("ODBC;") }.count, 2)

        let rejected = try SessionCommands.execute(#"""
            ODBC;
            CONNECT "DSN=CraftFixture;";
            SQLSTRING "SELECT run FROM ""Process data""; DELETE FROM ""Process data""".
            """#, workbook: book, sheetID: sheetID)
        XCTAssertTrue(rejected.issue?.contains("SELECT") == true)
        XCTAssertEqual(rejected.workbook, book)
    }

    @MainActor
    func testDatabaseQueryAppendsSelectedTypedFieldsToTheRight() async throws {
        guard ProcessInfo.processInfo.environment["CRAFT_ODBC_FIXTURE"] == "1" else {
            throw XCTSkip("CRAFT_ODBC_FIXTURE is not set")
        }
        XCTAssertTrue(try ODBCImport.sources().contains("CraftFixture"))
        let database = try ODBCImport(source: .named("CraftFixture"))
        let tables = try await database.tables()
        let table = try XCTUnwrap(tables.first { $0.name == "Process data" })
        let fields = try await database.fields(in: table)
        XCTAssertEqual(fields, ["run", "Label name", "passed", "logged", "reading", "stamp"])
        let result = try await database.read(table: table, fields: Array(fields.dropFirst()), condition: "run >= 2 ORDER BY run")
        var sheet = Worksheet(id: 3, name: "Existing", rowCount: 3,
                              columns: [.init(id: "C4", name: "Original", kind: .numeric,
                                              values: [.number(8), .number(12), .number(15)])])
        try ODBCImport.append(result, to: &sheet)
        XCTAssertEqual(sheet.columns.map(\.id), ["C4", "C5", "C6", "C7", "C8", "C9"])
        XCTAssertEqual(sheet.columns.map(\.kind), [.numeric, .text, .numeric, .dateSerial, .numeric, .dateSerial])
        XCTAssertEqual(sheet.columns[0].values, [.number(8), .number(12), .number(15)])
        XCTAssertEqual(sheet.columns[1].values, [.text("проба"), .text(String(repeating: "é", count: 80)), .missing])
        XCTAssertEqual(sheet.columns[2].values, [.number(1), .number(0), .missing])
        // 2026-12-01 is 46,357 days after 1899-12-30. Keep the oracle independent of WorksheetDates.
        XCTAssertEqual(sheet.columns[3].dateDisplay, .date)
        XCTAssertEqual(sheet.columns[3].values[0], .number(46_357))
        XCTAssertEqual(sheet.columns[4].values, [.number(12.5), .missing, .missing])
        XCTAssertEqual(sheet.columns[5].dateDisplay, .dateTime)
        let seconds = 3 * 3600 + 4 * 60 + 5.125
        XCTAssertEqual(try XCTUnwrap(sheet.columns[5].values[0].number), 46_357 + seconds / 86_400, accuracy: 1e-10)
        XCTAssertEqual(sheet.columns[5].values[1], .missing)
        XCTAssertEqual(sheet.rowCount, 3)
        if let path = ProcessInfo.processInfo.environment["CRAFT_ODBC_FILE_DSN"] {
            let file = try ODBCImport(source: .file(URL(fileURLWithPath: path)))
            let stored = try await file.read(table: table, fields: ["run"], condition: "WHERE\nrun = 2")
            XCTAssertEqual(stored.first?.values, [.number(2)])
            let fromFile = try await file.read(table: table, fields: Array(fields.dropFirst()), condition: "run >= 2 ORDER BY run")
            XCTAssertEqual(fromFile.map(\.name), result.map(\.name))
            XCTAssertEqual(fromFile.map(\.kind), result.map(\.kind))
            XCTAssertEqual(fromFile.map(\.dateDisplay), result.map(\.dateDisplay))
            XCTAssertEqual(fromFile.map(\.values), result.map(\.values))
        }
    }
}
