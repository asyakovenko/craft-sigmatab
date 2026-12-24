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
    let modified: Duration
    let changed: Duration
    let size: off_t
    let fileNumber: ino_t
    let device: dev_t

    init(_ url: URL) throws {
        // One metadata snapshot, without following symlinks. A writer can restore mtime after an edit.
        var info = stat()
        try url.withUnsafeFileSystemRepresentation { path in
            guard let path else { throw SigmaError.invalid("Некорректный путь к источнику связи.") }
            guard lstat(path, &info) == 0 else { throw POSIXError(.init(rawValue: errno) ?? .EIO) }
        }
        guard info.st_mode & S_IFMT == S_IFREG else {
            throw SigmaError.invalid("Источник связи недоступен как обычный файл.")
        }
        modified = .seconds(info.st_mtimespec.tv_sec) + .nanoseconds(info.st_mtimespec.tv_nsec)
        changed = .seconds(info.st_ctimespec.tv_sec) + .nanoseconds(info.st_ctimespec.tv_nsec)
        size = info.st_size
        fileNumber = info.st_ino
        device = info.st_dev
    }
}

struct WorksheetLinkRead: Sendable {
    let columns: [Column]
    let digest: String

    init(_ link: WorksheetDataLink, stamp: WorksheetLinkStamp, options: DelimitedWorkbook.Options) throws {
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
        guard try WorksheetLinkStamp(link.source) == stamp else {
            throw SigmaError.invalid("Файл источника изменился во время чтения. Данные на листе сохранены. Дождитесь завершения записи файла и повторите операцию.")
        }
    }
}

extension Workspace {
    func registerWorksheetLinkTable(_ table: WorksheetTableView, projectID: UUID, sheetID: Int) {
        guard self.projectID == projectID, activeSheetID == sheetID else { return }
        worksheetLinkTable = table
        worksheetLinkTableOwner = (projectID, sheetID)
        guard pendingPaneSelection != nil else { return }
        // A split view can mount a temporary table while measuring its panes.
        DispatchQueue.main.async { [weak self, weak table] in
            guard let self, let table, self.worksheetLinkTable === table,
                  self.projectID == projectID, let saved = self.pendingPaneSelection else { return }
            self.pendingPaneSelection = nil
            guard self.activeSheetID == sheetID, saved.sheetID == sheetID,
                  saved.revision == self.activeSheet?.dataRevision, table.selectedRowIndexes.isEmpty else { return }
            table.restorePaneSelection(saved.selection)
        }
    }

    func pasteWorksheetLink(from pasteboard: NSPasteboard = .general) async {
        guard !isPastingWorksheetLink, !loading, sessionTask == nil, commitEditing() else { return }
        guard let owner = worksheetLinkTableOwner, owner.projectID == projectID, owner.sheetID == activeSheetID,
              let destination = activeSheet,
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
            guard link.hasValidDestination else {
                throw SigmaError.invalid("Для вставки диапазона не хватает столбцов. Уменьшите диапазон или выберите начальный столбец левее.")
            }
            let options = preferences.textImport
            let loaded = try await Self.readProjectInBackground {
                let stamp = try WorksheetLinkStamp(link.source)
                return try WorksheetLinkRead(link, stamp: stamp, options: options)
            }
            guard projectID == owner.projectID, activeSheetID == owner.sheetID, worksheetLinkTable === table,
                  table.window != nil, !Task.isCancelled else { return }
            guard !table.isHiddenOrHasHiddenAncestor, table.linkDestination == column else {
                throw SigmaError.invalid("Выделение изменилось. Выберите столбец и повторите вставку связи.")
            }
            try finishPasteLink(link, loaded: loaded, destination: destination)
        } catch {
            if projectID == owner.projectID, !Task.isCancelled { self.error = error.localizedDescription }
        }
    }

    func finishPasteLink(_ link: WorksheetDataLink, loaded: WorksheetLinkRead, destination: Worksheet) throws {
        guard canRefreshWorksheetLinks, activeSheet == destination else {
            throw SigmaError.invalid("Лист изменился или занят. Завершите редактирование и повторите вставку связи.")
        }
        try storeWorksheetLink(link, sheetID: destination.id, initial: loaded)
    }

    func storeWorksheetLink(_ link: WorksheetDataLink, sheetID: Int, initial: WorksheetLinkRead? = nil) throws {
        guard link.hasValidDestination,
              projectURL?.standardizedFileURL.resolvingSymlinksInPath() != link.source.standardizedFileURL.resolvingSymlinksInPath() else {
            throw SigmaError.invalid("Проверьте внешний файл, диапазон и приоритет (1–32). Все столбцы должны помещаться в C1–C2048.")
        }
        guard !loading, sessionTask == nil, var book = project?.workbook,
              var sheet = book.sheets.first(where: { $0.id == sheetID }) else {
            throw SigmaError.invalid("Лист связи отсутствует.")
        }
        var links = sheet.externalLinks
        // Match the range syntax used by ExternalDataTransfer without changing the saved spelling.
        func canonicalRange(_ range: String) -> String {
            guard range.utf8.count <= 64 else { return range }
            let value = range.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
            let ends = value.split(separator: ":", omittingEmptySubsequences: false)
            return ends.count == 2 && !ends[0].isEmpty && ends[0] == ends[1] ? String(ends[0]) : value
        }
        func sameTransfer(_ previous: WorksheetDataLink) -> Bool {
            previous.source == link.source && previous.sourceSheet == link.sourceSheet
                && canonicalRange(previous.range) == canonicalRange(link.range)
                && previous.anchor == link.anchor && previous.mode == link.mode
        }
        var next = link
        next.lastDigest = nil
        var index = links.firstIndex(where: { $0.id == link.id })
        if let index {
            let previous = links[index]
            if sameTransfer(previous) { next.lastDigest = previous.lastDigest }
        } else if initial != nil, let existing = links.firstIndex(where: sameTransfer) {
            // Pasting the same Excel range again refreshes values without changing priority or resuming a paused link.
            index = existing
            next = links[existing]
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

        let address = WorksheetLinkAddress(sheetID: sheetID, linkID: next.id)
        worksheetLinkStates[address] = next.enabled ? WorksheetLinkState(source: next.source) : nil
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
        // A rejected workbook edit must leave the live refresh running.
        guard let sheet = project?.workbook.sheets.first(where: { $0.id == sheetID }),
              !sheet.externalLinks.contains(where: { $0.id == id }) else { return }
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

    func pauseConflictingReplacement(_ link: WorksheetDataLink, width: Int, before: Worksheet, after: Worksheet) -> Bool {
        guard link.mode == .replace else { return false }
        let ids = Set((0..<width).map { "C\(link.anchor + $0)" })
        let original = before.columns.filter { ids.contains($0.id) }
        let current = after.columns.filter { ids.contains($0.id) }
        // Growing a neighbouring column can pad the entire sheet with missing cells.
        guard !original.elementsEqual(current, by: { old, new in
            if old == new { return true }
            let rows = old.dataRowCount
            return old.id == new.id && old.kind == new.kind && rows == new.dataRowCount
                && old.values.prefix(rows).elementsEqual(new.values.prefix(rows))
        }) else { return false }
        worksheetLinkStates[WorksheetLinkAddress(sheetID: after.id, linkID: link.id)] = nil
        if error == nil {
            error = "Во время чтения «\(link.source.lastPathComponent)» изменились данные на листе «\(after.name)». Правки сохранены на листе. Проверьте диапазон от C\(link.anchor) и запустите связь вручную, чтобы заменить данные."
        }
        return true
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
            // Earlier reads suspend this loop. A later link may already point at another file.
            guard let state = worksheetLinkStates[address],
                  let destination = self.project?.workbook.sheets.first(where: { $0.id == address.sheetID }),
                  destination.externalLinks.contains(link) else { continue }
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
                    return (stamp, Result { try WorksheetLinkRead(link, stamp: stamp, options: options) })
                }
            } catch {
                if projectID == owner, projectURL == currentProject, worksheetLinkStates[address]?.activation == state.activation {
                    worksheetLinkStates[address]?.message = error.localizedDescription
                }
                continue
            }
            guard !Task.isCancelled, projectID == owner, projectURL == currentProject,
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
                    if pauseConflictingReplacement(link, width: loaded.columns.count, before: destination, after: sheet) { continue }
                    guard canRefreshWorksheetLinks else { continue }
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
