import Darwin
import Foundation
import SigmaMCP

@main
enum CraftSigmaTabMCP {
    static func main() async throws {
        if CommandLine.arguments.dropFirst().first == "--codex" {
            Foundation.exit(CodexLaunch.run(arguments: Array(CommandLine.arguments.dropFirst(2))))
        }
        guard CommandLine.arguments.count == 2,
              let secret = ProcessInfo.processInfo.environment["CRAFT_SIGMATAB_MCP_TOKEN"],
              let token = UUID(uuidString: secret) else {
            let help = "Use the MCP configuration copied from Craft SigmaTab’s Agents menu, or run CraftSigmaTabMCP --codex.\n"
            try FileHandle.standardError.write(contentsOf: Data(help.utf8))
            Foundation.exit(2)
        }
        let client = MCPUnixClient(path: CommandLine.arguments[1], token: token)
        let version = Bundle.main.object(forInfoDictionaryKey: "CraftSigmaTabReleaseVersion") as? String
            ?? Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
        let session = MCPStdioSession(serverVersion: version, call: client.call) { response in
            try FileHandle.standardOutput.write(contentsOf: response + Data([0x0A]))
        }
        var line = Data()
        // Keep room for CR and one excess byte. Discard the rest through LF without parsing a truncated request.
        let capacity = MCPStdioSession.maxRequestBytes + 2
        var buffer = Data(count: 8192)
        let newline = Data([10])
        while true {
            // Read only what is available. The client can wait for a reply with stdin still open.
            let count = buffer.withUnsafeMutableBytes { Darwin.read(STDIN_FILENO, $0.baseAddress, $0.count) }
            if count < 0 {
                if errno == EINTR { continue }
                await session.close()
                Foundation.exit(1)
            }
            if count == 0 { break }
            var chunk = buffer[..<count]
            while !chunk.isEmpty {
                let end = chunk.range(of: newline)?.lowerBound ?? chunk.endIndex
                line.append(chunk[..<end].prefix(capacity - line.count))
                guard end < chunk.endIndex else { break }
                if line.last == 13 { line.removeLast() }
                await session.receive(line)
                line.removeAll(keepingCapacity: true)
                chunk = chunk[(end + 1)...]
            }
        }
        if !line.isEmpty { await session.receive(line) }
        await session.close()
    }
}
