import SigmaCore
import XCTest
@testable import CraftSigmaTab

@MainActor
final class AssistantDOEAnalysisWindowTests: XCTestCase {
    private func plan(_ source: String) throws -> Worksheet {
        let blank = Worksheet(id: 1, name: "DOE", rowCount: 0, columns: [])
        let result = try SessionCommands.execute(source, workbook: Workbook(name: "DOE", sheets: [blank]), sheetID: 1)
        XCTAssertNil(result.issue)
        return result.worksheet
    }

    private func populated(_ source: Worksheet) throws -> Worksheet {
        var sheet = source
        let response = try XCTUnwrap(AssistantDOEAnalysis.responses(in: sheet).first)
        let index = try XCTUnwrap(sheet.columns.firstIndex { $0.id == response.id })
        sheet.columns[index].values[0] = .number(1)
        return sheet
    }

    private func command(_ action: AssistantDOEAnalysis.Kind, _ response: String?,
                         in sheet: Worksheet?) -> String? {
        AssistantDOEAnalysisWindow.command(action: action, response: response, in: sheet)
    }

    func testCommandRequiresCurrentActionAndEligibleResponse() throws {
        let sheet = try plan("""
            XFFDes 2;
              FNames "A" "B";
              Levels -1 1 -1 1;
              RName "Y";
              Reps 2;
              NoRandomize.
            """)
        XCTAssertEqual(AssistantDOEAnalysis.responses(in: sheet).map(\.id), ["C7"])
        XCTAssertEqual(command(.linear, "C7", in: sheet), "XFFACT;\n  Response C7.")
        XCTAssertEqual(command(.augment, nil, in: sheet), "XMFDES.")
        XCTAssertEqual(command(.augment, "C99", in: sheet), "XMFDES.")
        XCTAssertNil(command(.linear, nil, in: sheet))
        XCTAssertNil(command(.linear, "C5", in: sheet))
        XCTAssertNil(command(.linear, "C99", in: sheet))
        XCTAssertNil(command(.quadratic, "C7", in: sheet))
        XCTAssertNil(command(.linear, "C7", in: nil))
    }

    func testCommandAndDefaultSelectionFollowSheetAndPlanChange() throws {
        let observed = try populated(plan("""
            XFFDes 2;
              FNames "A" "B";
              Levels -1 1 -1 1;
              RName "Y";
              Reps 2;
              NoRandomize.
            """))
        let initial = AssistantDOEAnalysisWindow.defaultSelection(in: observed)
        XCTAssertEqual(initial.action, .linear)
        XCTAssertEqual(initial.response, "C7")

        let other = try populated(plan("""
            XFFDes 3;
              FNames "A" "B" "C";
              Levels -1 1 -1 1 -1 1;
              RName "Y";
              Reps 2;
              NoRandomize.
            """))
        XCTAssertEqual(AssistantDOEAnalysis.responses(in: other).map(\.id), ["C8"])
        XCTAssertNil(command(.linear, "C7", in: other))
        XCTAssertEqual(command(.linear, "C8", in: other), "XFFACT;\n  Response C8.")
        let switched = AssistantDOEAnalysisWindow.defaultSelection(in: other)
        XCTAssertEqual(switched.action, .linear)
        XCTAssertEqual(switched.response, "C8")

        let augmentedResult = try SessionCommands.execute("XMFDes.", workbook: Workbook(name: "DOE", sheets: [observed]), sheetID: observed.id)
        XCTAssertNil(augmentedResult.issue)
        let augmented = augmentedResult.worksheet
        XCTAssertEqual(AssistantDOEAnalysis.actions(in: augmented), [.quadratic])
        XCTAssertNil(command(.linear, "C7", in: augmented))
        XCTAssertNil(command(.augment, nil, in: augmented))
        XCTAssertEqual(command(.quadratic, "C7", in: augmented), "XRSREG;\n  Response C7.")
        let replanned = AssistantDOEAnalysisWindow.defaultSelection(in: augmented)
        XCTAssertEqual(replanned.action, .quadratic)
        XCTAssertEqual(replanned.response, "C7")
    }
}
