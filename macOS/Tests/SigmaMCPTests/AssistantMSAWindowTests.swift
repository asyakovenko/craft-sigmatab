import SigmaCore
import XCTest
@testable import CraftSigmaTab

@MainActor
final class AssistantMSAWindowTests: XCTestCase {
    func testAutoSelectionRequiresOneEligibleColumnAcrossAliases() {
        let first = Column(id: "C1", name: "Measurement", kind: .numeric, values: [.number(1)])
        let second = Column(id: "C2", name: "MEASUREMENT", kind: .numeric, values: [.number(2)])
        let text = Column(id: "C3", name: "Измерение", kind: .text, values: [.text("OK")])
        let names = ["Измерение", "Measurement"]
        XCTAssertNil(AssistantMSAWindow.column(in: [first, second], named: names, kind: .numeric))
        XCTAssertNil(AssistantMSAWindow.column(in: [second, first], named: names, kind: .numeric))
        XCTAssertNil(AssistantMSAWindow.column(in: [text, first], named: names))
        XCTAssertNil(AssistantMSAWindow.column(in: [text], named: names, kind: .numeric))
        XCTAssertEqual(AssistantMSAWindow.column(in: [text, second], named: names, kind: .numeric), "C2")
    }
}
