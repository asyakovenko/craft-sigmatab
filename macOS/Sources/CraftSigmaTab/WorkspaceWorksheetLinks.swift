import AppKit
import CryptoKit
import SigmaCore

struct WorksheetLinkAddress: Hashable {
    let sheetID: Int
    let linkID: UUID
}

struct WorksheetLinkState: Sendable {
    let activation = UUID()
    let source: URL
    var observed: WorksheetLinkStamp?
    var message = "Ожидает обновления"
}

struct WorksheetLinkStamp: Equatable, Sendable {
    let modified: Date
    let size: UInt64
    let fileNumber: UInt64

    init(_ url: URL) throws {
        let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
        guard attributes[.type] as? FileAttributeType == .typeRegular,
              let modified = attributes[.modificationDate] as? Date,
              let size = attributes[.size] as? NSNumber,
              let fileNumber = attributes[.systemFileNumber] as? NSNumber else {
            throw SigmaError.invalid("Источник связи недоступен как обычный файл.")
        }
        self.modified = modified
        self.size = size.uint64Value
        self.fileNumber = fileNumber.uint64Value
    }
}

struct WorksheetLinkRead: Sendable {
    let columns: [Column]
    let digest: String

    init(_ link: WorksheetDataLink, options: DelimitedWorkbook.Options) throws {
        let file = try ExternalDataSource.read(link.source, options: options)
        guard let sheet = file.sheets.first(where: { link.sourceSheet.isEmpty || $0.name == link.sourceSheet }) else {
            throw SigmaError.invalid("Лист источника отсутствует.")
        }
        let columns = try file.columns(sheetID: sheet.id, item: link.range)
        struct Values: Encodable {
            let kind: Column.Kind
            let values: [Cell]
        }
        self.columns = columns
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        let data = try encoder.encode(columns.map { Values(kind: $0.kind, values: $0.values) })
        digest = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
}

extension Workspace {
    func registerWorksheetLinkTable(_ table: WorksheetTableView, projectID: UUID, sheetID: Int) {
        guard self.projectID == projectID, activeSheetID == sheetID else { return }
        worksheetLinkTable = table
        worksheetLinkTableOwner = (projectID, sheetID)
    }

    func pasteWorksheetLink(from pasteboard: NSPasteboard = .general) async {
        guard !isPastingWorksheetLink, !loading, sessionTask == nil, commitEditing() else { return }
        guard let owner = worksheetLinkTableOwner, owner.projectID == projectID, owner.sheetID == activeSheetID,
              let table = worksheetLinkTable, table.window != nil, !table.isHiddenOrHasHiddenAncestor,
              let column = table.linkDestination, column.first == "C", let anchor = Int(column.dropFirst()) else {
            error = "Выберите столбец назначения на листе."
            return
        }
        guard let item = pasteboard.pasteboardItems?.first,
              let linkData = item.data(forType: .init("com.microsoft.Link")),
              let sourceData = item.data(forType: .init("com.microsoft.Link-Source")),
              let descriptor = item.data(forType: .init("com.microsoft.Link-Source-Descriptor")) else {
            error = "Скопируйте ячейки из сохранённой книги XLSX в Microsoft Excel для Mac."
            return
        }

        isPastingWorksheetLink = true
        defer { isPastingWorksheetLink = false }
        do {
            let source = try ExcelPasteLink(link: linkData, source: sourceData, descriptor: descriptor)
            let link = WorksheetDataLink(source: source.file, sourceSheet: source.worksheet, range: source.range,
                                         anchor: anchor)
            let options = preferences.textImport
            let loaded = try await Self.readProjectInBackground {
                _ = try WorksheetLinkStamp(link.source)
                return try WorksheetLinkRead(link, options: options)
            }
            guard projectID == owner.projectID, activeSheetID == owner.sheetID, worksheetLinkTable === table,
                  table.window != nil, !Task.isCancelled else { return }
            try storeWorksheetLink(link, sheetID: owner.sheetID, initial: loaded)
        } catch {
            if projectID == owner.projectID, !Task.isCancelled { self.error = error.localizedDescription }
        }
    }

    func storeWorksheetLink(_ link: WorksheetDataLink, sheetID: Int, initial: WorksheetLinkRead? = nil) throws {
        guard link.hasValidDestination,
              projectURL?.standardizedFileURL.resolvingSymlinksInPath() != link.source.standardizedFileURL.resolvingSymlinksInPath() else {
            throw SigmaError.invalid("Укажите внешний файл, столбец C1–C2048 и приоритет 1–32.")
        }
        guard !loading, sessionTask == nil, var book = project?.workbook,
              var sheet = book.sheets.first(where: { $0.id == sheetID }) else {
            throw SigmaError.invalid("Лист связи отсутствует.")
        }
        var links = sheet.externalLinks
        var next = link
        let index = links.firstIndex(where: { $0.id == link.id })
        next.lastDigest = nil
        if let index {
            let previous = links[index]
            let sameTransfer = previous.source == link.source && previous.sourceSheet == link.sourceSheet
                && previous.range == link.range && previous.anchor == link.anchor && previous.mode == link.mode
            if sameTransfer { next.lastDigest = previous.lastDigest }
        }
        if let initial {
            try ExternalDataTransfer.apply(initial.columns, anchor: link.anchor, mode: link.mode, to: &sheet)
            next.lastDigest = initial.digest
        }
        if let index { links[index] = next } else { links.append(next) }
        sheet.externalLinks = links
        try book.replaceSheet(sheet)
        if book != project?.workbook {
            let action = initial == nil ? "Изменение связи листа" : "Вставка связи"
            applyWorkbook(book, focus: sheetID, action: action, keepSourceResult: true)
            if initial != nil { columnToReveal = (sheetID, "C\(link.anchor)") }
        }

        let address = WorksheetLinkAddress(sheetID: sheetID, linkID: link.id)
        worksheetLinkStates[address] = link.enabled ? WorksheetLinkState(source: link.source) : nil
        updateWorksheetLinkTask()
    }

    func setWorksheetLinkActive(_ enabled: Bool, id: UUID, sheetID: Int) throws {
        guard var link = project?.workbook.sheets.first(where: { $0.id == sheetID })?
            .externalLinks.first(where: { $0.id == id }) else {
            throw SigmaError.invalid("Связь отсутствует.")
        }
        link.enabled = enabled
        try storeWorksheetLink(link, sheetID: sheetID)
    }

    func removeWorksheetLink(_ id: UUID, sheetID: Int) {
        changeWorkbook("Удаление связи листа", keepSourceResult: true) { book in
            guard var sheet = book.sheets.first(where: { $0.id == sheetID }) else { return nil }
            sheet.externalLinks.removeAll { $0.id == id }
            try book.replaceSheet(sheet)
            return sheetID
        }
        worksheetLinkStates.removeValue(forKey: WorksheetLinkAddress(sheetID: sheetID, linkID: id))
        updateWorksheetLinkTask()
    }

    func stopWorksheetLinks() {
        worksheetLinkTask?.cancel()
        worksheetLinkTask = nil
        worksheetLinkStates.removeAll()
    }

    private func updateWorksheetLinkTask() {
        guard !worksheetLinkStates.isEmpty else { stopWorksheetLinks(); return }
        guard worksheetLinkTask == nil else { return }
        worksheetLinkTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                await refreshWorksheetLinks()
                do { try await Task.sleep(for: .milliseconds(600)) }
                catch { return }
            }
        }
    }

    private var canRefreshWorksheetLinks: Bool {
        guard !loading, sessionTask == nil else { return false }
        let window = NSApp.keyWindow ?? NSApp.mainWindow
        return (window?.firstResponder as? NSTextView)?.isFieldEditor != true
    }

    private func refreshWorksheetLinks() async {
        guard canRefreshWorksheetLinks, let project else { return }
        let links = project.workbook.sheets.flatMap { sheet in
            sheet.externalLinks.filter(\.enabled).map { (WorksheetLinkAddress(sheetID: sheet.id, linkID: $0.id), $0) }
        }.filter { worksheetLinkStates[$0.0]?.source == $0.1.source }
        let addresses = Set(links.map(\.0))
        for address in worksheetLinkStates.keys.filter({ !addresses.contains($0) }) {
            worksheetLinkStates.removeValue(forKey: address)
        }
        if worksheetLinkStates.isEmpty { stopWorksheetLinks(); return }

        let owner = projectID
        let options = preferences.textImport
        for (address, link) in links.sorted(by: { $0.1.priority < $1.1.priority }) {
            guard !Task.isCancelled, projectID == owner, canRefreshWorksheetLinks else { return }
            guard let state = worksheetLinkStates[address] else { continue }
            let currentProject = projectURL
            let read: (WorksheetLinkStamp, Result<WorksheetLinkRead, Error>)?
            do {
                read = try await Self.readProjectInBackground {
                    if let currentProject,
                       currentProject.standardizedFileURL.resolvingSymlinksInPath() == link.source.standardizedFileURL.resolvingSymlinksInPath() {
                        throw SigmaError.invalid("Источник совпадает с рабочим проектом.")
                    }
                    let stamp = try WorksheetLinkStamp(link.source)
                    if stamp == state.observed { return nil }
                    return (stamp, Result { try WorksheetLinkRead(link, options: options) })
                }
            } catch {
                if projectID == owner, projectURL == currentProject, worksheetLinkStates[address]?.activation == state.activation {
                    worksheetLinkStates[address]?.message = error.localizedDescription
                }
                continue
            }
            guard !Task.isCancelled, projectID == owner, projectURL == currentProject, canRefreshWorksheetLinks,
                  worksheetLinkStates[address]?.activation == state.activation,
                  var book = self.project?.workbook,
                  var sheet = book.sheets.first(where: { $0.id == address.sheetID }),
                  let index = sheet.externalLinks.firstIndex(of: link) else { continue }
            guard let (stamp, result) = read else {
                worksheetLinkStates[address]?.message = "Актуальна"
                continue
            }
            do {
                let loaded = try result.get()
                if loaded.digest != link.lastDigest {
                    try ExternalDataTransfer.apply(loaded.columns, anchor: link.anchor, mode: link.mode, to: &sheet)
                    sheet.externalLinks[index].lastDigest = loaded.digest
                    try book.replaceSheet(sheet)
                    let displayed = selection
                    applyWorkbook(book, focus: activeSheetID, action: "Обновление связи листа", keepSourceResult: true)
                    selection = displayed
                }
                worksheetLinkStates[address]?.observed = stamp
                worksheetLinkStates[address]?.message = "Актуальна"
            } catch {
                worksheetLinkStates[address]?.message = error.localizedDescription
            }
        }
    }
}
