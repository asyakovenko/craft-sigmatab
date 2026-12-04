import XCTest
@testable import SigmaCore

final class ODBCImportTests: XCTestCase {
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
        let result = try await database.read(table: table, fields: Array(fields.dropFirst()), condition: "run >= 2")
        var sheet = Worksheet(id: 3, name: "Existing", rowCount: 3,
                              columns: [.init(id: "C4", name: "Original", kind: .numeric,
                                              values: [.number(8), .number(12), .number(15)])])
        try ODBCImport.append(result, to: &sheet)
        XCTAssertEqual(sheet.columns.map(\.id), ["C4", "C5", "C6", "C7", "C8", "C9"])
        XCTAssertEqual(sheet.columns.map(\.kind), [.numeric, .text, .numeric, .dateSerial, .numeric, .dateSerial])
        XCTAssertEqual(sheet.columns[0].values, [.number(8), .number(12), .number(15)])
        XCTAssertEqual(sheet.columns[1].values, [.text("проба"), .text(String(repeating: "é", count: 80)), .missing])
        XCTAssertEqual(sheet.columns[2].values, [.number(1), .number(0), .missing])
        XCTAssertEqual(sheet.columns[3].values[0].number, WorksheetDates.parse("2026-12-01"))
        XCTAssertEqual(sheet.columns[4].values, [.number(12.5), .missing, .missing])
        XCTAssertEqual(sheet.columns[5].values[0].number, WorksheetDates.parse("2026-12-01 03:04:05.125"))
        XCTAssertEqual(sheet.columns[5].values[1], .missing)
        XCTAssertEqual(sheet.rowCount, 3)
        if let path = ProcessInfo.processInfo.environment["CRAFT_ODBC_FILE_DSN"] {
            let file = try ODBCImport(source: .file(URL(fileURLWithPath: path)))
            let stored = try await file.read(table: table, fields: ["run"], condition: "WHERE\nrun = 2")
            XCTAssertEqual(stored.first?.values, [.number(2)])
        }
    }
}
