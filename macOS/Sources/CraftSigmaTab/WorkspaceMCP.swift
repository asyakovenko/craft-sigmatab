import AppKit
import SigmaCore
import SigmaMCP
import SigmaMCPWorkspace

@MainActor
struct MCPWorkspaceGrant {
    let access: MCPProjectAccess
    let server: MCPUnixServer
    let sheetID: Int
    let permissions: String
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
    var mcpStatus: (sheet: String, permissions: String)? {
        guard let grant = mcpGrant, let sheet = project?.workbook.sheets.first(where: { $0.id == grant.sheetID })
        else { return nil }
        return (sheet.name, grant.permissions)
    }

    func chooseMCPAccess() {
        guard let sheet = activeSheet, !loading, sessionTask == nil, commitEditing() else { return }
        let checkedProject = projectID
        let alert = NSAlert()
        alert.messageText = "Доступ к листу «\(sheet.name)»"
        alert.informativeText = "Агент сможет читать видимые столбцы этого листа. Настройки MCP с ключом доступа заменят содержимое буфера обмена."
        let analysis = NSButton(checkboxWithTitle: "Запускать t-тесты", target: nil, action: nil)
        let gage = NSButton(checkboxWithTitle: "Строить графики повторных измерений", target: nil, action: nil)
        let stats = NSButton(checkboxWithTitle: "Добавлять описательную статистику", target: nil, action: nil)
        let graphs = NSButton(checkboxWithTitle: "Строить гистограммы, диаграммы размаха и рассеяния", target: nil, action: nil)
        let write = NSButton(checkboxWithTitle: "Изменять видимые ячейки", target: nil, action: nil)
        let export = NSButton(checkboxWithTitle: "Экспортировать весь проект в выбранную папку", target: nil, action: nil)
        let permissions = NSStackView(views: [analysis, gage, stats, graphs, write, export])
        permissions.orientation = .vertical
        permissions.alignment = .leading
        permissions.setFrameSize(permissions.fittingSize)
        alert.accessoryView = permissions
        alert.addButton(withTitle: "Предоставить доступ")
        alert.addButton(withTitle: "Отмена")
        guard alert.runModal() == .alertFirstButtonReturn, projectID == checkedProject else { return }
        var exportDirectory: URL?
        if export.state == .on {
            let panel = NSOpenPanel()
            panel.title = "Папка для копий проекта"
            panel.message = "Разрешение на экспорт включает другие листы и скрытые столбцы проекта."
            panel.canChooseDirectories = true
            panel.canChooseFiles = false
            panel.canCreateDirectories = true
            panel.allowsMultipleSelection = false
            guard panel.runModal() == .OK, let directory = panel.url, projectID == checkedProject else { return }
            exportDirectory = directory
        }
        do {
            try shareMCPAccess(sheetID: sheet.id, canRun: analysis.state == .on, canRunGage: gage.state == .on,
                               canDescribe: stats.state == .on, canGraph: graphs.state == .on,
                               canEdit: write.state == .on, exportDirectory: exportDirectory)
            copyMCPConfiguration()
        } catch {
            self.error = "Не удалось выдать доступ через MCP. \(error.localizedDescription)"
        }
    }

    func shareMCPAccess(sheetID: Int, canRun: Bool, canRunGage: Bool = false,
                        canDescribe: Bool = false, canGraph: Bool = false, canEdit: Bool = false,
                        exportDirectory: URL? = nil) throws {
        guard let project, project.workbook.sheets.contains(where: { $0.id == sheetID }),
              !loading, sessionTask == nil, commitEditing() else {
            throw SigmaError.invalid("Откройте лист и завершите его редактирование.")
        }
        let grantedProject = projectID
        let access = MCPProjectAccess(projectID: grantedProject, sheetID: sheetID, canRun: canRun, canRunGage: canRunGage,
                                      canDescribe: canDescribe, canGraph: canGraph, canEdit: canEdit, exportDirectory: exportDirectory, fileProtection: fileProtection,
                                      commit: { [weak self] book, origin in
            guard let self else { return }
            if let book {
                changeWorkbook("Правка ячеек через MCP", keepSourceResult: true) { destination in
                    destination = book
                    return sheetID
                }
            }
            self.project?.agentOperations.append(origin)
            dirty = true
        }) { [weak self] in
            guard let self, projectID == grantedProject, !loading, sessionTask == nil, commitEditing(),
                  let project = self.project else { return nil }
            return (projectID, project)
        } publish: { [weak self] run, history in
            self?.project?.sessionHistory += history
            self?.addResult(run)
        }
        let server = try MCPUnixServer { request, progress in
            await access.call(request, progress: progress)
        }
        revokeMCPAccess()
        var rights = ["Чтение"]
        if canEdit { rights.append("Правка ячеек") }
        if exportDirectory != nil { rights.append("Экспорт всего проекта") }
        if canRun { rights.append("t-тест") }
        if canRunGage { rights.append("Повторные измерения") }
        if canDescribe { rights.append("Описательная статистика") }
        if canGraph { rights.append("Гистограммы, размах и рассеяние") }
        mcpGrant = MCPWorkspaceGrant(access: access, server: server, sheetID: sheetID,
                                     permissions: rights.count == 1 ? "Только чтение" : rights.joined(separator: " · "))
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
