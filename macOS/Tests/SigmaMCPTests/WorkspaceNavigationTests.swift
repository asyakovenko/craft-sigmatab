import AppKit
import SigmaCore
import XCTest
@testable import CraftSigmaTab

@MainActor
final class WorkspaceNavigationTests: XCTestCase {
    func testWorkspaceToolbarsShowAndHideIndependently() {
        XCTAssertEqual(WorkspaceToolbar.allCases.count, 13)
        var visibility = WorkspaceToolbar.defaultVisibility
        XCTAssertEqual(WorkspaceToolbar.allCases.filter { $0.isVisible(in: visibility) }, [.standard, .worksheet])
        WorkspaceToolbar.factorial.setVisible(true, in: &visibility)
        WorkspaceToolbar.standard.setVisible(false, in: &visibility)
        XCTAssertEqual(WorkspaceToolbar.allCases.filter { $0.isVisible(in: visibility) }, [.worksheet, .factorial])
        WorkspaceToolbar.factorial.setVisible(true, in: &visibility)
        XCTAssertTrue(WorkspaceToolbar.factorial.isVisible(in: visibility))
        XCTAssertTrue(WorkspaceToolbar.analysisPanels.allSatisfy { !$0.actions.isEmpty })
    }

    func testCustomToolbarOrderAndShortcutsSurviveReloading() throws {
        let calculator = WorkspaceToolbar.Action.dialog("calculator", "Калькулятор")
        let regression = WorkspaceToolbar.Action.analysis(.regression)
        var layout = WorkspaceToolbarLayout()
        var items = WorkspaceToolbarItems(commandIDs: [regression.id, calculator.id])
        items.move(calculator.id, by: -1)
        layout.overrides[WorkspaceToolbar.factorial.rawValue] = items
        layout.customPanels = [WorkspaceToolbarGroup(name: "Измерения", items: items)]
        layout.customMenus = [WorkspaceToolbarGroup(name: "Расчёты", items: items)]
        XCTAssertTrue(layout.assignShortcut("R", to: regression.id))
        XCTAssertFalse(layout.assignShortcut("r", to: calculator.id))
        XCTAssertFalse(layout.assignShortcut("яя", to: calculator.id))

        var restored = WorkspaceToolbarLayout.load(try JSONEncoder().encode(layout))
        XCTAssertEqual(restored.items(for: .factorial).actions.map(\.id), [calculator.id, regression.id])
        XCTAssertEqual(restored.customPanels, layout.customPanels)
        XCTAssertEqual(restored.customMenus, layout.customMenus)
        XCTAssertEqual(restored.shortcuts[regression.id], "r")
        XCTAssertTrue(restored.assignShortcut("", to: regression.id))
        XCTAssertNil(restored.shortcuts[regression.id])
        restored.overrides.removeValue(forKey: WorkspaceToolbar.factorial.rawValue)
        XCTAssertEqual(restored.items(for: .factorial).actions, WorkspaceToolbar.factorial.actions)
        XCTAssertEqual(WorkspaceToolbarLayout.load(Data("invalid".utf8)), WorkspaceToolbarLayout())
    }

    func testZoomKeepsSeparateScalesAndRejectsValuesOutsideRange() async throws {
        let workspace = Workspace()
        workspace.openDemo()
        let sheet = try XCTUnwrap(workspace.activeSheet)
        let report = AnalysisRun(title: "Report", worksheet: sheet.name, worksheetID: sheet.id,
                                 inputs: [], parameters: [], metrics: [])
        workspace.addResult(report)
        workspace.setZoom(175, for: .sheet(sheet.id))
        workspace.setZoom(50, for: .result(report.id))
        workspace.setZoom(401, for: .result(report.id))
        XCTAssertEqual(workspace.zoom(for: .sheet(sheet.id)), 175)
        XCTAssertEqual(workspace.zoom(for: .result(report.id)), 50)
    }

    func testPrintWorksheetIncludesLastRowAndSeparatesHiddenColumns() async throws {
        var sheet = Worksheet(id: 1, name: "Printed worksheet", rowCount: 130, columns: [
            Column(id: "C1", name: "Measurement", kind: .numeric, values: (1...130).map { .number(Double($0)) }),
            Column(id: "C2", name: "Private notes", kind: .text, values: [.text("Hidden value")])
        ])
        sheet.columns[1].isHidden = true
        let pdf = try WorkspacePrinting.worksheet(sheet, options: .init())
        XCTAssertGreaterThan(pdf.pageCount, 1)
        XCTAssertTrue(pdf.page(at: 0)?.string?.contains("Measurement") == true)
        XCTAssertTrue(pdf.page(at: pdf.pageCount - 1)?.string?.contains("130") == true)
        XCTAssertFalse(pdf.string?.contains("Hidden value") == true)
    }

    func testReportPrintsScrollableTableContents() async throws {
        let pdf = try WorkspacePrinting.report(AnalysisResultsTable(header: ["Sample", "Average"],
                                                                    rows: [["Rating", "69.8"]]))
        XCTAssertTrue(pdf.string?.contains("Average") == true)
        XCTAssertTrue(pdf.string?.contains("69.8") == true)
    }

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
