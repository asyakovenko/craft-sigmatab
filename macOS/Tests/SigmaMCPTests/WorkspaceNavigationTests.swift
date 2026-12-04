import AppKit
import SigmaCore
import XCTest
@testable import CraftSigmaTab

@MainActor
final class WorkspaceNavigationTests: XCTestCase {
    func testSplitMovesActiveOutputAndKeepsItWhenReturningToOnePane() async throws {
        _ = NSApplication.shared
        let workspace = Workspace()
        workspace.openDemo()
        let sheet = try XCTUnwrap(workspace.activeSheet)
        let reportA = AnalysisRun(title: "First", worksheet: sheet.name, worksheetID: sheet.id, inputs: [], parameters: [], metrics: [])
        let reportB = AnalysisRun(title: "Second", worksheet: sheet.name, worksheetID: sheet.id, inputs: [], parameters: [], metrics: [])
        let reportC = AnalysisRun(title: "Third", worksheet: sheet.name, worksheetID: sheet.id, inputs: [], parameters: [], metrics: [])
        for run in [reportA, reportB, reportC] { workspace.addResult(run) }
        let original = workspace.project

        workspace.selection = .result(reportA.id)
        workspace.openBeside(reportB.id)
        XCTAssertEqual(workspace.selection, .result(reportB.id))
        XCTAssertEqual(workspace.comparedOutput?.id, reportA.id)
        XCTAssertTrue(workspace.activeOutputOnRight)
        workspace.moveActiveOutput(toRight: false)
        XCTAssertFalse(workspace.activeOutputOnRight)
        XCTAssertEqual(workspace.selection, .result(reportB.id))
        workspace.moveActiveOutput(toRight: true)
        XCTAssertTrue(workspace.activeOutputOnRight)
        workspace.selection = .result(reportA.id)
        XCTAssertFalse(workspace.activeOutputOnRight)
        XCTAssertEqual(workspace.comparedOutput?.id, reportB.id)
        workspace.selection = .result(reportC.id)
        XCTAssertEqual(workspace.comparedOutput?.id, reportB.id)
        workspace.unsplitOutputs()
        XCTAssertEqual(workspace.selection, .result(reportC.id))
        XCTAssertNil(workspace.comparedOutput)
        XCTAssertEqual(workspace.project, original)

        workspace.openBeside(reportA.id)
        workspace.paneMode = .outputOnly
        workspace.selection = .sheet(sheet.id)
        XCTAssertEqual(workspace.activeOutput?.id, reportA.id)
        XCTAssertEqual(workspace.comparedOutput?.id, reportC.id)
        workspace.dirty = false
        workspace.openDemo()
        XCTAssertNil(workspace.activeOutput)
        XCTAssertNil(workspace.comparedOutput)
        XCTAssertEqual(workspace.paneMode, .dataAndOutput)
    }
}
