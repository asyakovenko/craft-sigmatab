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

    func testSavingOptimizerSettingsCanBeUndoneAndRedone() throws {
        _ = NSApplication.shared
        let workspace = Workspace()
        let rows = (0..<20).map { "\(10 + 2 * $0),\($0)" }
        let workbook = try DelimitedWorkbook.read(Data((["Y,X"] + rows).joined(separator: "\n").utf8), name: "GOPT")
        let result = try SessionCommands.execute("""
            MARS;
              RESPONSE C1;
              CONTINUOUS C2;
              NTEST;
              SMARS.
            GOPT "mars_regression|1";
              GOAL 3;
              MINACCEPT 0;
              TARGET 100;
              MAXACCEPT 100;
              STOPRULE;
                SEARCHES 0.
            """, workbook: workbook, sheetID: workbook.sheets[0].id)
        XCTAssertNil(result.issue)
        workspace.project = .init(workbook: result.workbook, runs: result.reports)
        let run = try XCTUnwrap(result.reports.last)
        let values: [Cell] = [.number(3.5)]
        XCTAssertEqual(try workspace.savePredictiveSettings(values, runID: run.id), 1)
        let saved = try XCTUnwrap(workspace.project?.runs.last)
        XCTAssertEqual(saved.predictiveOptimization?.solutions.last, values)
        XCTAssertEqual(try workspace.savePredictiveSettings(values, runID: run.id), 1)
        XCTAssertTrue(workspace.dirty)
        workspace.undo()
        XCTAssertEqual(workspace.project?.runs.last, run)
        workspace.redo()
        XCTAssertEqual(workspace.project?.runs.last, saved)
    }

    func testAutomaticOptimizerSaveOnlyRecordsAnImprovement() throws {
        _ = NSApplication.shared
        let workspace = Workspace()
        let rows = (0..<20).map { "\(10 + 2 * $0),\($0)" }
        let workbook = try DelimitedWorkbook.read(Data((["Y,X"] + rows).joined(separator: "\n").utf8), name: "GOPT")
        let result = try SessionCommands.execute("""
            MARS;
              RESPONSE C1;
              CONTINUOUS C2;
              NTEST;
              SMARS.
            GOPT "mars_regression|1";
              GOAL 2;
              MINACCEPT 0;
              TARGET 17;
              MAXACCEPT 100;
              STOPRULE;
                SEARCHES 0.
            """, workbook: workbook, sheetID: workbook.sheets[0].id)
        XCTAssertNil(result.issue)
        workspace.project = .init(workbook: result.workbook, runs: result.reports)
        let run = try XCTUnwrap(result.reports.last)
        XCTAssertNil(try workspace.savePredictiveSettings([.number(19)], runID: run.id, onlyIfBetter: true))
        XCTAssertFalse(workspace.dirty)
        XCTAssertFalse(workspace.canUndo)
        XCTAssertEqual(try workspace.savePredictiveSettings([.number(3.5)], runID: run.id, onlyIfBetter: true), 1)
        XCTAssertNil(try workspace.savePredictiveSettings([.number(3.5)], runID: run.id, onlyIfBetter: true))
        let saved = try XCTUnwrap(workspace.project?.runs.last)
        XCTAssertEqual(saved.predictiveOptimization?.solutions.last, [.number(3.5)])
        workspace.undo()
        XCTAssertEqual(workspace.project?.runs.last, run)
        workspace.redo()
        XCTAssertEqual(workspace.project?.runs.last, saved)
        let sheetBefore = workspace.project?.workbook
        XCTAssertThrowsError(try workspace.predictOptimizerSettings([.number(999)], runID: run.id))
        try workspace.predictOptimizerSettings([.number(19)], runID: run.id)
        let prediction = try XCTUnwrap(workspace.project?.runs.last)
        XCTAssertEqual(workspace.selection, .result(prediction.id))
        XCTAssertEqual(workspace.project?.runs.dropLast().last, saved)
        XCTAssertEqual(workspace.project?.workbook, sheetBefore)
        XCTAssertEqual(prediction.minitabTables?.first?.rows, [[.text("X"), .number(19)]])
        workspace.undo()
        XCTAssertEqual(workspace.project?.runs.last, saved)
        workspace.redo()
        XCTAssertEqual(workspace.project?.runs.last, prediction)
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
