import SigmaCore
import XCTest
@testable import CraftSigmaTab

@MainActor
final class AssistantRegressionWindowTests: XCTestCase {
    private func makeColumns(_ specs: [(String, Column.Kind)]) -> [Column] {
        specs.map { id, kind in
            Column(id: id, name: id, kind: kind,
                   values: kind == .numeric ? [.number(1), .number(2), .number(3)]
                                            : [.text("A"), .text("B"), .text("A")])
        }
    }

    private func command(multiple: Bool, response: String?, predictor: String? = nil,
                         factor: String? = nil, selected: Set<String> = [],
                         choice: AssistantRegression.Choice = .automatic, alpha: Double = 0.05,
                         quadraticTerms: Bool = false, timeOrder: Bool = false,
                         columns: [Column]) -> String? {
        AssistantRegressionWindow.command(multiple: multiple, response: response, predictor: predictor,
                                          factor: factor, selected: selected, choice: choice, alpha: alpha,
                                          quadraticTerms: quadraticTerms, timeOrder: timeOrder, columns: columns)
    }

    func testSimpleCommandKeepsFormatAndRejectsResponseOrStalePredictor() {
        let columns = makeColumns([("C1", .numeric), ("C2", .numeric), ("C3", .text)])
        XCTAssertEqual(command(multiple: false, response: "C1", predictor: "C2", columns: columns),
                       "XRegression;\n  Response C1;\n  Continuous C2;\n  Alpha 0.05.")
        XCTAssertEqual(command(multiple: false, response: "C1", predictor: "C2", choice: .quadratic,
                               alpha: 0.01, timeOrder: true, columns: columns),
                       "XRegression;\n  Response C1;\n  Continuous C2;\n  quadratic;\n  Alpha 0.01;\n  TimeOrder.")
        XCTAssertNil(command(multiple: false, response: "C1", predictor: "C1", columns: columns))
        XCTAssertNil(command(multiple: false, response: "C1", predictor: "C3", columns: columns))
        XCTAssertNil(command(multiple: false, response: "C3", predictor: "C2", columns: columns))
        XCTAssertNil(command(multiple: false, response: "C1", predictor: "C9", columns: columns))
        XCTAssertNil(command(multiple: false, response: "C9", predictor: "C2", columns: columns))
        XCTAssertNil(command(multiple: false, response: "C1", predictor: nil, columns: columns))
    }

    func testMultipleCommandRejectsStaleRolesAndRebuildsAfterReplacingColumns() {
        let first = makeColumns([("C1", .numeric), ("C2", .numeric), ("C3", .text), ("C4", .numeric)])
        XCTAssertEqual(command(multiple: true, response: "C1", factor: "C3",
                               selected: ["C1", "C2", "C4", "C9"], quadraticTerms: true,
                               timeOrder: true, columns: first),
                       "XMRegression;\n  Response C1;\n  Continuous C2 C4;\n  Categorical C3;\n  Order 2;\n  TimeOrder.")
        XCTAssertNil(command(multiple: true, response: "C1", factor: "C1", selected: ["C2"], columns: first))
        XCTAssertNil(command(multiple: true, response: "C1", factor: "C9", selected: ["C2"], columns: first))
        XCTAssertNil(command(multiple: true, response: "C1", selected: ["C2"], columns: first))

        let replacement = makeColumns([("C1", .numeric), ("C5", .numeric), ("C6", .numeric), ("C7", .text)])
        XCTAssertNil(command(multiple: true, response: "C1", factor: "C3",
                             selected: ["C2", "C4"], columns: replacement))
        XCTAssertEqual(command(multiple: true, response: "C1", factor: "C7",
                               selected: ["C5", "C6"], quadraticTerms: false,
                               columns: replacement),
                       "XMRegression;\n  Response C1;\n  Continuous C5 C6;\n  Categorical C7;\n  Order 1.")
    }
}
