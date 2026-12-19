import XCTest
@testable import CraftSigmaTab

final class TaguchiAnalysisDialogTests: XCTestCase {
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
