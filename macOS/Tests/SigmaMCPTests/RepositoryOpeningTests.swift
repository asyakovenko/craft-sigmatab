import AppKit
import SigmaCore
import XCTest
import ZIPFoundation
@testable import CraftSigmaTab

@MainActor
final class RepositoryOpeningTests: XCTestCase {
    func testSaveDoesNotOverwriteExternalChangeDuringEncodingOrOnRetry() async throws {
        _ = NSApplication.shared
        let workspace = Workspace()
        workspace.openDemo()
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).sigmatab")
        defer { try? FileManager.default.removeItem(at: url) }
        let original = try XCTUnwrap(workspace.project)
        try original.encode().write(to: url, options: .withoutOverwriting)
        workspace.open(url)
        try await waitForOpen(workspace)
        guard workspace.projectURL == url else { return XCTFail("Project did not open") }
        workspace.newWorksheet()
        XCTAssertTrue(workspace.save())
        let lastSave = try Data(contentsOf: url)
        workspace.newWorksheet()
        let local = workspace.project
        workspace.beginSave()
        XCTAssertTrue(workspace.loading)
        let external = try original.encode()
        try external.write(to: url, options: .atomic)
        try await waitForOpen(workspace)
        XCTAssertTrue(workspace.error?.contains("Сохранить как") == true)
        XCTAssertTrue(workspace.dirty)
        XCTAssertEqual(workspace.project, local)
        XCTAssertEqual(try Data(contentsOf: url), external)
        XCTAssertFalse(workspace.save())
        XCTAssertEqual(try Data(contentsOf: url), external)

        // A new inode or a different modification date alone is not a content conflict.
        try lastSave.write(to: url, options: .atomic)
        workspace.error = nil
        workspace.beginSave()
        try await waitForOpen(workspace)
        XCTAssertNil(workspace.error)
        XCTAssertFalse(workspace.dirty)
        XCTAssertEqual(try WorkbookReading.openProject(url), local)
        workspace.newWorksheet()
        XCTAssertTrue(workspace.save())
        XCTAssertEqual(try WorkbookReading.openProject(url), workspace.project)
    }

    func testSavePreservesReplacementSymlinkEvenWhenItsContentsMatch() async throws {
        _ = NSApplication.shared
        let workspace = Workspace()
        workspace.openDemo()
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("Document.sigmatab")
        let other = folder.appendingPathComponent("Original.sigmatab")
        let bytes = try XCTUnwrap(workspace.project).encode()
        try bytes.write(to: url, options: .withoutOverwriting)
        workspace.open(url)
        try await waitForOpen(workspace)
        guard workspace.projectURL == url else { return XCTFail("Project did not open") }
        workspace.newWorksheet()
        let local = workspace.project
        workspace.beginSave()
        XCTAssertTrue(workspace.loading)
        try FileManager.default.moveItem(at: url, to: other)
        try FileManager.default.createSymbolicLink(at: url, withDestinationURL: other)
        try await waitForOpen(workspace)
        XCTAssertTrue(workspace.error?.contains("Сохранить как") == true)
        XCTAssertFalse(workspace.save())
        XCTAssertTrue(workspace.dirty)
        XCTAssertEqual(workspace.project, local)
        XCTAssertEqual(try FileManager.default.destinationOfSymbolicLink(atPath: url.path), other.path)
        XCTAssertEqual(try Data(contentsOf: other), bytes)
    }

    func testProtectedProjectChangedWhileAwaitingPasswordIsNotReplaced() async throws {
        _ = NSApplication.shared
        let workspace = Workspace()
        workspace.openDemo()
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).sigmatab")
        defer { try? FileManager.default.removeItem(at: url) }
        let password = String(UUID().uuidString.prefix(12))
        let protection = try ProjectFileProtection(password: password)
        let source = try XCTUnwrap(workspace.project)
        try protection.encode(source).write(to: url, options: .withoutOverwriting)
        workspace.open(url)
        try await waitForOpen(workspace)
        let locked = try XCTUnwrap(workspace.lockedProject)
        var newer = source
        newer.reports = [.init(title: "External report")]
        let external = try protection.encode(newer)
        try external.write(to: url, options: .atomic)
        try await workspace.unlock(locked, password: password)
        guard workspace.projectURL == url else { return XCTFail("Protected project did not open") }
        workspace.newWorksheet()
        XCTAssertFalse(workspace.save())
        XCTAssertTrue(workspace.dirty)
        XCTAssertTrue(workspace.error?.contains("Сохранить как") == true)
        XCTAssertEqual(try Data(contentsOf: url), external)
        try locked.data.write(to: url, options: .atomic)
        workspace.error = nil
        XCTAssertTrue(workspace.save())
        let saved = try Data(contentsOf: url)
        XCTAssertTrue(ProjectFileProtection.isProtected(saved))
        XCTAssertEqual(try ProjectFileProtection.open(saved, password: password).project, workspace.project)
    }

    func testOpensProtectedCopyAndAppendsWorksheetWithoutReplacingExistingProject() async throws {
        _ = NSApplication.shared
        let workspace = Workspace()
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }

        let original = try DelimitedWorkbook.read(Data("Torque\n2\n4\n".utf8), name: "Source")
        let native = directory.appendingPathComponent("Source.sigmatab")
        let password = "FixtureCase"
        let encrypted = try ProjectFileProtection(password: password).encode(SigmaProject(workbook: original))
        try encrypted.write(to: native)
        workspace.open(native, from: .project)
        try await waitForOpen(workspace)
        try await workspace.unlock(XCTUnwrap(workspace.lockedProject), password: password)
        XCTAssertEqual(workspace.project?.workbook, original)
        XCTAssertNil(workspace.projectURL)
        XCTAssertNotNil(workspace.fileProtection)
        let project = workspace.projectID

        guard let directoryName = ProcessInfo.processInfo.environment["MINITAB_REGRESSION_SAMPLES"] else {
            throw XCTSkip("MINITAB_REGRESSION_SAMPLES is not set")
        }
        let worksheet = URL(fileURLWithPath: directoryName).appendingPathComponent("ThermalEnergyTest.MWX")
        let incoming = try WorkbookReading.read(worksheet)
        let sheet = try XCTUnwrap(incoming.sheets.first)
        workspace.open(worksheet, from: .worksheet)
        try await waitForOpen(workspace)

        let imported = try XCTUnwrap(workspace.project?.workbook.sheets)
        XCTAssertEqual(imported.count, 2)
        XCTAssertEqual(imported.first, original.sheets.first)
        XCTAssertEqual(imported.last?.columns.map(\.values), sheet.columns.map(\.values))
        XCTAssertEqual(workspace.activeSheetID, imported.last?.id)
        let merged = try XCTUnwrap(workspace.project)
        XCTAssertEqual(merged.runs.compactMap { $0.storedLinearRegression?.response }, ["Heat Flux", "Insolation"])
        for stored in merged.runs where stored.storedLinearRegression != nil {
            XCTAssertEqual(stored.worksheetID, imported.last?.id)
            XCTAssertFalse(merged.isOutdated(stored))
        }
        XCTAssertEqual(workspace.projectID, project)
        XCTAssertNotNil(workspace.fileProtection)
        XCTAssertEqual(try Data(contentsOf: native), encrypted)
        workspace.undo()
        XCTAssertEqual(workspace.project?.workbook.sheets, original.sheets)
        XCTAssertEqual(workspace.project?.runs, [])

        workspace.open(worksheet, from: .project)
        XCTAssertNotNil(workspace.error)
        XCTAssertFalse(workspace.loading)
        XCTAssertEqual(workspace.projectID, project)
    }

    func testPendingUnlockCannotReplaceNewProjectWithUnsavedEdits() async throws {
        _ = NSApplication.shared
        let workspace = Workspace()
        workspace.openDemo()
        let original = try XCTUnwrap(workspace.project)
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".sigmatab")
        defer { try? FileManager.default.removeItem(at: file) }
        let password = String(UUID().uuidString.prefix(12))
        let data = try ProjectFileProtection(password: password).encode(original)
        try data.write(to: file)
        workspace.open(file, from: .project)
        try await waitForOpen(workspace)
        let pending = try XCTUnwrap(workspace.lockedProject)
        workspace.newProject()
        workspace.newWorksheet()
        let edited = try XCTUnwrap(workspace.project)
        let id = workspace.projectID
        XCTAssertTrue(workspace.dirty)
        XCTAssertTrue(workspace.lockedProject == nil)
        do {
            try await workspace.unlock(pending, password: password)
            XCTFail("Stale unlock replaced the new project")
        } catch is CancellationError {}
        XCTAssertEqual(workspace.projectID, id)
        XCTAssertTrue(workspace.project == edited)
        XCTAssertTrue(workspace.dirty)
        XCTAssertTrue(workspace.fileProtection == nil)
        XCTAssertEqual(try Data(contentsOf: file), data)
    }

    func testLocalExcelImportCannotDiscardEditsMadeDuringSelection() async throws {
        _ = NSApplication.shared
        let workspace = Workspace()
        workspace.openDemo()
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).xlsx")
        defer { try? FileManager.default.removeItem(at: file) }
        let source = try excelFixture()
        try source.write(to: file)
        workspace.open(file)
        try await waitForOpen(workspace)
        let pending = try XCTUnwrap(workspace.excelImport)
        let original = workspace.project?.workbook.sheets
        workspace.newWorksheet()
        let edited = try XCTUnwrap(workspace.project)
        let id = workspace.projectID
        XCTAssertTrue(workspace.dirty)
        workspace.finishExcelImport(try pending.workbook(), importID: pending.id)

        XCTAssertEqual(workspace.projectID, id)
        XCTAssertTrue(workspace.project == edited)
        XCTAssertTrue(workspace.dirty)
        XCTAssertNil(workspace.excelImport)
        XCTAssertTrue(workspace.error?.contains("изменился") == true)
        XCTAssertEqual(try Data(contentsOf: file), source)
        workspace.undo()
        XCTAssertEqual(workspace.project?.workbook.sheets, original)
    }

    func testPendingUnlockCannotDiscardNewFileProtection() async throws {
        _ = NSApplication.shared
        let workspace = Workspace()
        workspace.openDemo()
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).sigmatab")
        defer { try? FileManager.default.removeItem(at: file) }
        let password = String(UUID().uuidString.prefix(12))
        let data = try ProjectFileProtection(password: password).encode(XCTUnwrap(workspace.project))
        try data.write(to: file)
        workspace.open(file, from: .project)
        try await waitForOpen(workspace)
        let pending = try XCTUnwrap(workspace.lockedProject)
        let id = workspace.projectID
        try workspace.setFileProtection(ProjectFileProtection(password: String(UUID().uuidString.prefix(12))), for: id)
        do {
            try await workspace.unlock(pending, password: password)
            XCTFail("Opening another file discarded an unsaved change to file protection")
        } catch is CancellationError {}
        XCTAssertEqual(workspace.projectID, id)
        XCTAssertTrue(workspace.dirty)
        XCTAssertTrue(workspace.fileProtection != nil)
        XCTAssertNil(workspace.lockedProject)
        XCTAssertTrue(workspace.error?.contains("изменился") == true)
    }

    func testRepositoryExcelImportKeepsItsOriginalDestination() async throws {
        _ = NSApplication.shared
        let workspace = Workspace()
        workspace.openDemo()
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).xlsx")
        defer { try? FileManager.default.removeItem(at: file) }
        let source = try excelFixture()
        try source.write(to: file)

        workspace.open(file, from: .worksheet)
        try await waitForOpen(workspace)
        let pending = try XCTUnwrap(workspace.excelImport)
        let selection = pending.sheets.map(ExcelWorkbook.Selection.init)
        let parsed = try pending.workbook(selection)
        workspace.newProject()
        let destination = try XCTUnwrap(workspace.project?.workbook)
        let destinationID = workspace.projectID
        workspace.finishExcelImport(parsed, importID: pending.id)

        XCTAssertEqual(workspace.project?.workbook, destination)
        XCTAssertEqual(workspace.projectID, destinationID)
        XCTAssertNotNil(workspace.error)
        XCTAssertNil(workspace.excelImport)

        workspace.error = nil
        workspace.open(file, from: .worksheet)
        try await waitForOpen(workspace)
        let retry = try XCTUnwrap(workspace.excelImport)
        workspace.finishExcelImport(parsed, importID: pending.id)
        XCTAssertEqual(workspace.excelImport?.id, retry.id)
        workspace.finishExcelImport(parsed, importID: retry.id)
        workspace.finishExcelImport(parsed, importID: retry.id)
        XCTAssertEqual(workspace.projectID, destinationID)
        XCTAssertEqual(workspace.project?.workbook.sheets.first, destination.sheets.first)
        XCTAssertEqual(workspace.project?.workbook.sheets.last?.columns.first?.values, [.number(12)])
        XCTAssertEqual(try Data(contentsOf: file), source)
        workspace.undo()
        XCTAssertEqual(workspace.project?.workbook.sheets, destination.sheets)
    }

    func testOpeningMissingRecentFilePreservesProjectSelectionHistoryAndRecents() async throws {
        _ = NSApplication.shared
        let workspace = Workspace()
        workspace.openDemo()
        let sheet = try XCTUnwrap(workspace.activeSheet)
        let workbook = try XCTUnwrap(workspace.project?.workbook)
        let session = try SessionCommands.execute("DESCRIBE C1.\nPRINT C1.", workbook: workbook, sheetID: sheet.id)
        XCTAssertNil(session.issue)
        XCTAssertEqual(session.reports.count, 2)
        XCTAssertFalse(session.history.isEmpty)
        let selected = try XCTUnwrap(session.reports.first)
        workspace.project?.runs = session.reports
        workspace.project?.sessionHistory = session.history
        workspace.selection = .result(selected.id)
        let project = try XCTUnwrap(workspace.project)
        let projectID = workspace.projectID
        let recentFiles = workspace.recentFiles
        let missing = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        XCTAssertFalse(workspace.dirty)
        workspace.open(missing)
        XCTAssertTrue(workspace.loading)
        try await waitForOpen(workspace)

        let error = try XCTUnwrap(workspace.error)
        XCTAssertTrue(error.hasPrefix("Не удалось открыть \(missing.lastPathComponent)."), error)
        XCTAssertEqual(workspace.project, project)
        XCTAssertEqual(workspace.projectID, projectID)
        XCTAssertEqual(workspace.activeSheetID, sheet.id)
        XCTAssertEqual(workspace.selection, .result(selected.id))
        XCTAssertEqual(workspace.activeOutput?.id, selected.id)
        XCTAssertTrue(workspace.recentFiles == recentFiles)
        XCTAssertFalse(NSDocumentController.shared.recentDocumentURLs.contains(missing))
        XCTAssertFalse(workspace.dirty)
    }

    func testPendingUnlockCannotReplaceWorksheetAddedToCurrentProject() async throws {
        _ = NSApplication.shared
        let workspace = Workspace()
        workspace.openDemo()
        let original = try XCTUnwrap(workspace.project)
        let sheet = try XCTUnwrap(workspace.activeSheet)
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".sigmatab")
        defer { try? FileManager.default.removeItem(at: file) }
        let password = String(UUID().uuidString.prefix(12))
        let data = try ProjectFileProtection(password: password).encode(original)
        try data.write(to: file)
        workspace.open(file, from: .project)
        try await waitForOpen(workspace)
        let pending = try XCTUnwrap(workspace.lockedProject)
        XCTAssertEqual(workspace.project, original)
        workspace.newWorksheet()
        let edited = try XCTUnwrap(workspace.project)
        let project = workspace.projectID
        XCTAssertEqual(edited.workbook.sheets.count, original.workbook.sheets.count + 1)
        XCTAssertEqual(edited.workbook.sheets.first, sheet)
        XCTAssertTrue(workspace.dirty)
        do {
            try await workspace.unlock(pending, password: password)
            XCTFail("Pending unlock replaced the edited project")
        } catch is CancellationError {}
        XCTAssertEqual(workspace.projectID, project)
        XCTAssertEqual(workspace.project, edited)
        XCTAssertTrue(workspace.dirty)
        XCTAssertEqual(try Data(contentsOf: file), data)
    }

    private func excelFixture() throws -> Data {
        let main = "http://schemas.openxmlformats.org/spreadsheetml/2006/main"
        let package = "http://schemas.openxmlformats.org/package/2006/relationships"
        let document = "http://schemas.openxmlformats.org/officeDocument/2006/relationships"
        let entries = [
            "_rels/.rels": """
            <Relationships xmlns="\(package)">
              <Relationship Id="main" Type="\(document)/officeDocument" Target="workbook.xml"/>
            </Relationships>
            """,
            "workbook.xml": """
            <workbook xmlns="\(main)" xmlns:r="\(document)">
              <sheets><sheet name="Incoming" sheetId="1" r:id="data"/></sheets>
            </workbook>
            """,
            "_rels/workbook.xml.rels": """
            <Relationships xmlns="\(package)">
              <Relationship Id="data" Type="\(document)/worksheet" Target="sheet.xml"/>
            </Relationships>
            """,
            "sheet.xml": """
            <worksheet xmlns="\(main)">
              <sheetData><row r="1"><c r="A1"><v>12</v></c></row></sheetData>
            </worksheet>
            """
        ]
        let archive = try Archive(accessMode: .create)
        for (name, xml) in entries {
            let data = Data(xml.utf8)
            try archive.addEntry(with: name, type: .file, uncompressedSize: Int64(data.count)) { position, size in
                data.subdata(in: Int(position)..<(Int(position) + size))
            }
        }
        return try XCTUnwrap(archive.data)
    }

    private func waitForOpen(_ workspace: Workspace) async throws {
        for _ in 0..<120 {
            if !workspace.loading { return }
            try await Task.sleep(for: .milliseconds(25))
        }
        XCTFail("Opening did not finish.")
    }
}
