import XCTest
@testable import SigmaCore

final class ProjectFileProtectionTests: XCTestCase {
    func testProtectedProjectRequiresPasswordAndAuthenticatesContents() throws {
        let book = try DelimitedWorkbook.read(Data("Torque\n2\n4\n".utf8), name: "Private readings")
        let project = SigmaProject(workbook: book)
        let password = "FixtureCase"
        let protection = try ProjectFileProtection(password: password)
        let protected = try protection.encode(project)
        XCTAssertTrue(ProjectFileProtection.isProtected(protected))
        XCTAssertNil(protected.range(of: Data(book.name.utf8)))
        XCTAssertNotEqual(try protection.encode(project), protected)

        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".sigmatab")
        defer { try? FileManager.default.removeItem(at: url) }
        try protected.write(to: url, options: .atomic)

        XCTAssertThrowsError(try WorkbookReading.openProject(url)) {
            XCTAssertEqual($0 as? ProjectFileProtection.AccessError, .passwordRequired)
        }
        XCTAssertThrowsError(try WorkbookReading.openProject(url, password: "fixturecase")) {
            XCTAssertEqual($0 as? ProjectFileProtection.AccessError, .invalidPasswordOrFile)
        }
        XCTAssertEqual(try WorkbookReading.openProject(url, password: password), project)
        let opened = try ProjectFileProtection.open(protected, password: password)
        let restored = try XCTUnwrap(opened.protection)
        XCTAssertTrue(try restored.verifies(password))
        XCTAssertFalse(try restored.verifies("fixturecase"))

        var damaged = protected
        damaged[damaged.index(before: damaged.endIndex)] ^= 1
        XCTAssertThrowsError(try ProjectFileProtection.open(damaged, password: password)) {
            XCTAssertEqual($0 as? ProjectFileProtection.AccessError, .invalidPasswordOrFile)
        }

        try opened.project.encode().write(to: url, options: .atomic)
        XCTAssertEqual(try WorkbookReading.openProject(url), project)
        XCTAssertThrowsError(try ProjectFileProtection(password: "1234567890123456"))
    }
}
