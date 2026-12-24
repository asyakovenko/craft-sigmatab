import Foundation
import SigmaCore

enum WorksheetExternalCommand {
    static func source(applicationID: String, command: String) throws -> String {
        let statement = command.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !applicationID.isEmpty,
              applicationID.utf8.allSatisfy({
                  (65...90).contains($0) || (97...122).contains($0) || (48...57).contains($0) || $0 == 45 || $0 == 46
              }), !statement.isEmpty, statement.utf8.count <= 4096, !statement.contains(where: \.isNewline),
              !statement.utf8.contains(0) else {
            throw SigmaError.invalid("Выберите приложение и укажите одну команду AppleScript длиной до 4096 байт.")
        }
        return """
        with timeout of 60 seconds
            tell application id "\(applicationID)" to \(statement)
        end timeout
        """
    }

    static func run(_ source: String) async throws -> String {
        try await Task.detached(priority: .userInitiated) {
            let input = Pipe(), output = Pipe()
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
            process.arguments = ["-"]
            process.standardInput = input
            process.standardOutput = output
            process.standardError = output
            try process.run()
            defer {
                try? input.fileHandleForWriting.close()
                try? output.fileHandleForReading.close()
                if process.isRunning { process.terminate() }
            }
            try input.fileHandleForWriting.write(contentsOf: Data(source.utf8))
            try input.fileHandleForWriting.close()
            var reply = Data()
            while let chunk = try output.fileHandleForReading.read(upToCount: 4096), !chunk.isEmpty {
                guard reply.count + chunk.count <= 65_536 else {
                    throw SigmaError.invalid("Ответ приложения превышает 64 КБ.")
                }
                reply.append(chunk)
            }
            process.waitUntilExit()
            // Strip only osascript's final LF, even when the reply ends in CR.
            if reply.last == 0x0a { reply.removeLast() }
            let result = String(decoding: reply, as: UTF8.self)
            guard process.terminationStatus == 0 else {
                let message = result.trimmingCharacters(in: .whitespacesAndNewlines)
                throw SigmaError.invalid(message.isEmpty ? "Приложение не выполнило команду." : message)
            }
            return result
        }.value
    }
}
