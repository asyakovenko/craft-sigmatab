import XCTest
@testable import CraftSigmaTab

@MainActor
final class WorksheetExternalCommandTests: XCTestCase {
    func testBuildsOneCommandForTheSelectedApplication() throws {
        XCTAssertEqual(try WorksheetExternalCommand.source(applicationID: "com.microsoft.Excel", command: "  get version  "),
                       """
                       with timeout of 60 seconds
                           tell application id "com.microsoft.Excel" to get version
                       end timeout
                       """)
        for command in ["", "get version\nreturn 2", "x\u{0}y"] {
            XCTAssertThrowsError(try WorksheetExternalCommand.source(applicationID: "com.microsoft.Excel", command: command))
        }
        XCTAssertThrowsError(try WorksheetExternalCommand.source(applicationID: "app\"id", command: "get version"))
    }

    func testSystemInterpreterReturnsResultAndReportsAnApplicationError() async throws {
        let result = try await WorksheetExternalCommand.run("return 42")
        XCTAssertEqual(result, "42")
        do {
            _ = try await WorksheetExternalCommand.run("error \"Rejected test command\" number -1708")
            XCTFail("The interpreter reported success for an AppleScript error")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("Rejected test command"))
        }
    }
}
