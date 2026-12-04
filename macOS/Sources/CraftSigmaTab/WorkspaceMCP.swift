import AppKit
import SigmaCore
import SigmaMCP

@MainActor
struct MCPWorkspaceGrant {
    let access: MCPProjectAccess
    let server: MCPUnixServer
    let sheetID: Int
    var clipboardChange: Int?

    func stop() {
        access.revoke()
        server.stop()
        if let clipboardChange {
            let clipboard = NSPasteboard.general
            if clipboardChange == clipboard.changeCount { clipboard.clearContents() }
        }
    }

    func configuration(executable: URL) throws -> String {
        let configuration: [String: Any] = ["mcpServers": ["craft-sigmatab": [
            "command": executable.path, "args": [server.client.path],
            "env": ["CRAFT_SIGMATAB_MCP_TOKEN": server.client.token.uuidString]
        ]]]
        let data = try JSONSerialization.data(withJSONObject: configuration,
                                              options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        return String(decoding: data, as: UTF8.self)
    }
}

extension Workspace {
    func chooseMCPAccess() {
        guard let sheet = activeSheet, !loading, sessionTask == nil, commitEditing() else { return }
        let checkedProject = projectID
        let alert = NSAlert()
        alert.messageText = "Доступ к листу «\(sheet.name)»"
        alert.informativeText = "Поделитесь видимыми столбцами этого листа с локальным агентом. При выборе t-теста агент также сможет добавлять отчёты в проект. Настройки с ключом доступа будут скопированы в буфер обмена."
        alert.addButton(withTitle: "Только чтение")
        alert.addButton(withTitle: "Чтение и t-тест")
        alert.addButton(withTitle: "Отмена")
        let choice = alert.runModal()
        guard choice == .alertFirstButtonReturn || choice == .alertSecondButtonReturn,
              projectID == checkedProject else { return }
        do {
            try shareMCPAccess(sheetID: sheet.id, canRun: choice == .alertSecondButtonReturn)
            copyMCPConfiguration()
        } catch {
            self.error = "Не удалось выдать доступ через MCP. \(error.localizedDescription)"
        }
    }

    func shareMCPAccess(sheetID: Int, canRun: Bool) throws {
        guard let project, project.workbook.sheets.contains(where: { $0.id == sheetID }),
              !loading, sessionTask == nil, commitEditing() else {
            throw SigmaError.invalid("Откройте лист и завершите его редактирование.")
        }
        let grantedProject = projectID
        let access = MCPProjectAccess(projectID: grantedProject, sheetID: sheetID, canRun: canRun) { [weak self] in
            guard let self, projectID == grantedProject, !loading, sessionTask == nil, commitEditing(),
                  let project = self.project else { return nil }
            return (projectID, project)
        } publish: { [weak self] run, history in
            self?.project?.sessionHistory += history
            self?.addResult(run)
        }
        let server = try MCPUnixServer { await access.call($0) }
        revokeMCPAccess()
        mcpGrant = MCPWorkspaceGrant(access: access, server: server, sheetID: sheetID)
    }

    func copyMCPConfiguration() {
        guard let grant = mcpGrant,
              let executable = Bundle.main.executableURL?.deletingLastPathComponent().appendingPathComponent("CraftSigmaTabMCP"),
              FileManager.default.isExecutableFile(atPath: executable.path) else {
            error = "Сервер MCP доступен в установленной сборке Craft SigmaTab."
            return
        }
        do {
            let configuration = try grant.configuration(executable: executable)
            let clipboard = NSPasteboard.general
            clipboard.clearContents()
            guard clipboard.setString(configuration, forType: .string) else {
                error = "Не удалось скопировать настройки MCP."
                return
            }
            mcpGrant?.clipboardChange = clipboard.changeCount
        } catch {
            self.error = "Не удалось подготовить настройки MCP. \(error.localizedDescription)"
        }
    }

    func revokeMCPAccess() {
        mcpGrant?.stop()
        mcpGrant = nil
    }
}
