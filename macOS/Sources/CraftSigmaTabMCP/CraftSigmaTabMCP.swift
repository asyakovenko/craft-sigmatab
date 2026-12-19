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
        while let line = readLine() {
            await session.receive(Data(line.utf8))
        }
        await session.close()
    }
}
