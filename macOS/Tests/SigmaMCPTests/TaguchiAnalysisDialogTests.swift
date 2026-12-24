import XCTest
import SigmaCore
@testable import CraftSigmaTab

final class TaguchiAnalysisDialogTests: XCTestCase {
    func testInteractionPairsAllowSpacingAndRejectMissingFactors() throws {
        func parse(_ text: String) throws -> [String] {
            try TaguchiAnalysisDialog.interactionTerms(text, selected: ["C1", "C2", "C3"])
        }
        XCTAssertEqual(try parse(" c2 * c1, C3* C2  C1\t* C3 "), ["C2*C1", "C3*C2", "C1*C3"])
        XCTAssertEqual(try parse(" "), [])
        for invalid in ["C1**C2", "*C1*C2", "C1*C2*", "C1 * * C2", "C1*C1", "C1*C4", "C1*C2*C3"] {
            XCTAssertThrowsError(try parse(invalid), invalid)
        }
    }

    func testRestoredDialogAfterAnalysisOnNativeSheets() throws {
        guard let root = ProcessInfo.processInfo.environment["MINITAB_SAMPLES"] else {
            throw XCTSkip("MINITAB_SAMPLES is not set")
        }
        let folder = URL(fileURLWithPath: root).appendingPathComponent("releases/20261218_TAGUCHI_ACCEPTANCE")
        let reduced = "ROBUST C5 C6 = C1 C2;\nDESIGN C1-C4;\nHIGHER;\nASN;\nRTYPE 1;\n"
        let cases = [
            ("A7-Static", "ROBUST C3 = C1 C2 C1*C2;\nLOWER;\nTMEANS;\nGMEANS;\nASN;\nRTYPE 2;\nGHISTOGRAM;\nINTSEP."),
            ("A8-Dynamic", "ROBUST C4 = C1 C2 C1*C2;\nDYNAMIC C3;\nSREF 2;\nTSLOPES;\nGSLOPES;\nGSCATTER;\nINTROWS C2 C1;\nINTCOLS C1 C2."),
            ("A9-A10-Ties", reduced + "GFOURPACK C4."),
            ("A10-Order", reduced + "GORDER C10.")
        ]
        for (name, command) in cases {
            let project = try WorkbookReading.openProject(folder.appendingPathComponent(name + "-native.MPX"))
            let sheet = try XCTUnwrap(project.workbook.sheets.first)
            let result = try SessionCommands.execute(command, workbook: project.workbook, sheetID: sheet.id)
            XCTAssertNil(result.issue, name)
            let reopened = try SigmaProject.decode(SigmaProject(workbook: result.workbook, runs: result.reports).encode())
            let restored = try XCTUnwrap(reopened.workbook.sheets.first)
            let inputs = try XCTUnwrap(TaguchiAnalysis.importedInputs(in: restored), name)
            XCTAssertEqual(inputs.factorIDs, ["C1", "C2"], name)
            let settings = inputs.settings
            let dynamic = inputs.signalID != nil
            let layout = settings.plotLayout
            switch name {
            case "A7-Static":
                XCTAssertTrue(layout.separateInteractions)
                XCTAssertEqual(settings.residuals.type, 2)
                XCTAssertEqual(settings.residuals.plots, [.histogram])
                XCTAssertEqual(TaguchiAnalysisDialog.selectedOutputs(settings.graphs, dynamic: dynamic), [.mean])
                XCTAssertEqual(TaguchiAnalysisDialog.selectedOutputs(settings.models, dynamic: dynamic), [.sn])
            case "A8-Dynamic":
                XCTAssertEqual(inputs.signalID, "C3")
                XCTAssertTrue(layout.signalScatter)
                XCTAssertEqual(layout.rowIDs, ["C2", "C1"])
                XCTAssertEqual(layout.columnIDs, ["C1", "C2"])
                XCTAssertEqual(TaguchiAnalysisDialog.selectedOutputs(settings.graphs, dynamic: dynamic), [.slope])
            default:
                let packed = name == "A9-A10-Ties"
                XCTAssertEqual(settings.residuals.fourPack, packed)
                XCTAssertEqual(inputs.residualOrderID, packed ? "C4" : "C10")
                XCTAssertEqual(settings.residuals.plots.contains(.order), !packed)
                let clause = TaguchiAnalysisDialog.designClause(plan: inputs.groupingIDs ?? [], factors: Set(inputs.factorIDs),
                                                                 responses: Set(inputs.responseIDs), signal: "")
                XCTAssertEqual(clause, "DESIGN C1 C2 C3 C4")
            }
        }
    }

    func testModelAndGraphOutputsFollowTheSignalWithoutAddingExtraFits() {
        let outputs = TaguchiAnalysisDialog.selectedOutputs
        XCTAssertEqual(outputs([.sn, .mean], false), [.sn, .mean])
        XCTAssertEqual(outputs([.slope], true), [.slope])
        XCTAssertEqual(outputs([.deviation, .slope], true), [.deviation, .slope])
        XCTAssertEqual(outputs([.mean], true), [.slope])
        XCTAssertEqual(outputs([.slope], false), [.mean])
        XCTAssertEqual(outputs(nil, false), [.sn, .deviation, .mean])
        XCTAssertEqual(outputs([], true), [.sn, .deviation, .slope])
    }

    func testSignalTicksUseDistinctLevelsAcrossPanels() {
        XCTAssertEqual(TaguchiSignalPlots.signalTicks([3, 1, 2, 3, 1]), [1, 2, 3])
        XCTAssertEqual(TaguchiSignalPlots.signalTicks([9, 7, 5, 3, 5, .nan]), [3, 5, 7, 9])
        XCTAssertNil(TaguchiSignalPlots.signalTicks([2, 2]))
        XCTAssertNil(TaguchiSignalPlots.signalTicks([1, 2, 3, 4, 5, 6]))
    }

    func testRestoredColumnOrderSurvivesSelectionChanges() {
        let ids = ["C1", "C2", "C3", "C4", "C5", "C6"]
        let factors = TaguchiAnalysisDialog.orderedSelection(["C1", "C2"], preferred: ["C2", "C1"], columns: ids)
        XCTAssertEqual(factors, ["C2", "C1"])
        let responses = TaguchiAnalysisDialog.orderedSelection(["C3", "C4", "C5", "C8"],
                                                               preferred: ["C5", "C6", "C4", "C8"], columns: ids)
        XCTAssertEqual(responses, ["C5", "C4", "C3"])
        XCTAssertEqual(TaguchiAnalysisDialog.orderedSelection(["C4", "C1"], preferred: [], columns: ids), ["C1", "C4"])
    }

    func testReducedModelKeepsTheExperimentalUnitsOfTheOriginalPlan() {
        let plan = ["C1", "C2", "C3", "C4"]
        func clause(_ factors: Set<String>, responses: Set<String> = ["C5", "C6"], signal: String = "") -> String? {
            TaguchiAnalysisDialog.designClause(plan: plan, factors: factors, responses: responses, signal: signal)
        }
        XCTAssertEqual(clause(["C1", "C2"]), "DESIGN C1 C2 C3 C4")
        XCTAssertEqual(clause(["C1", "C3"], signal: "C7"), "DESIGN C1 C2 C3 C4")
        XCTAssertNil(clause(Set(plan)))
        XCTAssertNil(clause(["C1", "C8"]))
        XCTAssertNil(clause(["C1", "C2"], responses: ["C4"]))
        XCTAssertNil(clause(["C1", "C2"], signal: "C3"))
    }
}
