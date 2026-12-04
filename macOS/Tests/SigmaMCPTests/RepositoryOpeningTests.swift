import AppKit
import SigmaCore
import XCTest
@testable import CraftSigmaTab

@MainActor
final class RepositoryOpeningTests: XCTestCase {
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

        let worksheet = directory.appendingPathComponent("Import.mwx")
        let incoming = try DelimitedWorkbook.read(Data("Torque,Setting\n8,1\n16,2\n25,3\n31,4\n".utf8), name: "Incoming")
        let sheet = incoming.sheets[0]
        let fit = try LinearRegression.fit(response: sheet.columns[0], predictors: [sheet.columns[1]])
        let run = AnalysisRun(title: "Fit", worksheet: sheet.name, worksheetID: sheet.id,
                              worksheetRevision: sheet.dataRevision, inputs: ["C2"], metrics: [], regression: fit)
        try MinitabWorksheetWriting.encode(sheet, runs: [run]).write(to: worksheet)
        workspace.open(worksheet, from: .worksheet)
        try await waitForOpen(workspace)

        let imported = try XCTUnwrap(workspace.project?.workbook.sheets)
        XCTAssertEqual(imported.count, 2)
        XCTAssertEqual(imported.first, original.sheets.first)
        XCTAssertEqual(imported.last?.columns.first?.values, [.number(8), .number(16), .number(25), .number(31)])
        XCTAssertEqual(workspace.activeSheetID, imported.last?.id)
        let merged = try XCTUnwrap(workspace.project)
        let stored = try XCTUnwrap(merged.runs.first { $0.storedLinearRegression != nil })
        XCTAssertEqual(stored.worksheetID, imported.last?.id)
        XCTAssertFalse(merged.isOutdated(stored))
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

    private func waitForOpen(_ workspace: Workspace) async throws {
        for _ in 0..<120 {
            if !workspace.loading { return }
            try await Task.sleep(for: .milliseconds(25))
        }
        XCTFail("Opening did not finish.")
    }
}
