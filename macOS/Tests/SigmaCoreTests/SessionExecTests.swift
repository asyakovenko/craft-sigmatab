import XCTest
@testable import SigmaCore

final class SessionExecTests: XCTestCase {
    private func withExecFile(_ check: (URL, URL) throws -> Void) throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("example.MTB")
        try check(directory, url)
    }

    func testLegacyAndUTF8ExecText() throws {
        try withExecFile { directory, url in
            try Data([0xEF, 0xBB, 0xBF] + Array("NOTE Тест.".utf8)).write(to: url)
            XCTAssertEqual(try SessionExec.read("example.MTB", relativeTo: directory).1, "NOTE Тест.")
            try Data([0x4E, 0x4F, 0x54, 0x45, 0x20, 0xE9, 0x2E, 0x1A]).write(to: url)
            XCTAssertEqual(try SessionExec.read("example", relativeTo: directory).1, "NOTE é.")
        }
    }

    func testRejectsInvalidPathsEmbeddedNULAndOversizeExec() throws {
        try withExecFile { directory, url in
            try Data("NOTE a.\0NOTE b.".utf8).write(to: url)
            XCTAssertThrowsError(try SessionExec.read("example", relativeTo: directory))
            try Data("NOTE a.".utf8).write(to: url)
            let other = directory.appendingPathComponent("example.txt")
            try Data("NOTE a.".utf8).write(to: other)
            for path in ["", "example.txt", "example.MTB\0.txt", "missing"] {
                XCTAssertThrowsError(try SessionExec.read(path, relativeTo: directory), path)
            }
            let file = try FileHandle(forWritingTo: url)
            defer { try? file.close() }
            try file.truncate(atOffset: UInt64(WorkbookReading.maxFile + 1))
            XCTAssertThrowsError(try SessionExec.read("example", relativeTo: directory)) { error in
                guard case SigmaError.invalid(let message) = error else { return XCTFail("Unexpected error: \(error)") }
                XCTAssertTrue(message.contains("32 МиБ"))
            }
        }
    }

    func testUTF16ExecRejectsPartialCodeUnitBeforeInterpretation() throws {
        try withExecFile { directory, url in
            let text = "NOTE Проверка."
            for encoding in [String.Encoding.utf16LittleEndian, .utf16BigEndian] {
                var data = try XCTUnwrap(("\u{FEFF}" + text + "\u{1A}").data(using: encoding))
                try data.write(to: url)
                XCTAssertEqual(try SessionExec.read("example", relativeTo: directory).1, text)
                data.removeLast()
                try data.write(to: url)
                XCTAssertThrowsError(try SessionExec.read("example", relativeTo: directory))
            }
        }
    }
}
