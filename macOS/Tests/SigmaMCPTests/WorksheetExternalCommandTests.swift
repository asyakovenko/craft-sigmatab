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

    func testCommandLimitCountsUTF8Bytes() throws {
        let command = String(repeating: "Я", count: 2048)
        XCTAssertNoThrow(try WorksheetExternalCommand.source(applicationID: "com.microsoft.Excel", command: command))
        XCTAssertThrowsError(try WorksheetExternalCommand.source(applicationID: "com.microsoft.Excel", command: command + "x"))
    }

    func testInterpreterBoundsReplyAndRecoversAfterOverflow() async throws {
        // osascript appends a newline to the returned string.
        let script = """
        set payload to "x"
        repeat 16 times
            set payload to payload & payload
        end repeat
        """
        let reply = try await WorksheetExternalCommand.run(script + "\nreturn text 1 thru 65535 of payload")
        XCTAssertEqual(reply, String(repeating: "x", count: 65_535))
        do {
            _ = try await WorksheetExternalCommand.run(script + "\nreturn payload")
            XCTFail("Expected the 64 KiB response limit")
        } catch {
            XCTAssertEqual(error.localizedDescription, "Ответ приложения превышает 64 КБ.")
        }
        let next = try await WorksheetExternalCommand.run("return \"Готово\"")
        XCTAssertEqual(next, "Готово")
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
