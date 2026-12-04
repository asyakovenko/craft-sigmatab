import Foundation
import SigmaMCP

@main
enum CraftSigmaTabMCP {
    static func main() async throws {
        guard CommandLine.arguments.count == 2,
              let secret = ProcessInfo.processInfo.environment["CRAFT_SIGMATAB_MCP_TOKEN"],
              let token = UUID(uuidString: secret) else {
            let help = "Use the MCP configuration copied from Craft SigmaTab’s Agents menu.\n"
            try FileHandle.standardError.write(contentsOf: Data(help.utf8))
            Foundation.exit(2)
        }
        let client = MCPUnixClient(path: CommandLine.arguments[1], token: token)
        var session = MCPStdioSession()
        while let line = readLine() {
            let input = Data(line.utf8)
            guard let response = await session.receive(input, call: client.call) else { continue }
            try FileHandle.standardOutput.write(contentsOf: response + Data([0x0A]))
        }
    }
}
