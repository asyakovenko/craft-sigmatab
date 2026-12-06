import AppKit
import Foundation

enum CodexLaunch {
    private static let tokenName = "CRAFT_SIGMATAB_MCP_TOKEN"

    private struct ClipboardConfiguration: Decodable {
        struct Grant: Decodable {
            let args: [String]
            let env: [String: String]
        }
        let mcpServers: [String: Grant]
    }

    static func run(arguments: [String]) -> Int32 {
        do {
            return try launch(arguments: arguments)
        } catch {
            let message = "\(error.localizedDescription)\n"
            try? FileHandle.standardError.write(contentsOf: Data(message.utf8))
            return 2
        }
    }

    private static func launch(arguments: [String]) throws -> Int32 {
        guard let copied = NSPasteboard.general.string(forType: .string), copied.utf8.count <= 16_384,
              let configuration = try? JSONDecoder().decode(ClipboardConfiguration.self, from: Data(copied.utf8)),
              let grant = configuration.mcpServers["craft-sigmatab"], grant.args.count == 1,
              let token = grant.env[tokenName].flatMap(UUID.init(uuidString:)),
              let socket = privateSocket(grant.args[0]), let executable = Bundle.main.executableURL else {
            throw LaunchError.missingGrant
        }
        let prefix = "mcp_servers.craft-sigmatab"
        func quoted(_ value: String) throws -> String {
            let encoder = JSONEncoder()
            encoder.outputFormatting = .withoutEscapingSlashes
            return String(decoding: try encoder.encode(value), as: UTF8.self)
        }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        process.arguments = ["codex",
                             "-c", "\(prefix).command=\(try quoted(executable.path))",
                             "-c", "\(prefix).args=[\(try quoted(socket.path))]",
                             "-c", "\(prefix).env={}",
                             "-c", "\(prefix).env_vars=[\(try quoted(tokenName))]",
                             "-c", "\(prefix).enabled=true"] + arguments
        var environment = ProcessInfo.processInfo.environment
        environment[tokenName] = token.uuidString
        process.environment = environment
        try process.run()
        process.waitUntilExit()
        return process.terminationReason == .uncaughtSignal ? 128 + process.terminationStatus : process.terminationStatus
    }

    private static func privateSocket(_ path: String) -> URL? {
        guard path.hasPrefix("/"), !path.utf8.contains(0), path.utf8.count < 104 else { return nil }
        let socket = URL(fileURLWithPath: path).standardizedFileURL
        let folder = socket.deletingLastPathComponent()
        let temporary = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().path
        guard socket.lastPathComponent == "mcp", folder.lastPathComponent.hasPrefix("sigma-"),
              UUID(uuidString: String(folder.lastPathComponent.dropFirst("sigma-".count))) != nil,
              folder.deletingLastPathComponent().resolvingSymlinksInPath().path == temporary,
              let status = try? FileManager.default.attributesOfItem(atPath: folder.path),
              status[.type] as? FileAttributeType == .typeDirectory,
              (status[.ownerAccountID] as? NSNumber)?.uint32Value == getuid(),
              let mode = (status[.posixPermissions] as? NSNumber)?.intValue, mode & 0o077 == 0,
              FileManager.default.fileExists(atPath: socket.path) else { return nil }
        return socket
    }

    private enum LaunchError: LocalizedError {
        case missingGrant
        var errorDescription: String? {
            "Open Craft SigmaTab, share the worksheet from the Agents menu, and copy its MCP configuration."
        }
    }
}
