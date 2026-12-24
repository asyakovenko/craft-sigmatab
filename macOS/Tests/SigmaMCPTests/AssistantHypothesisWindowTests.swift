import SigmaCore
import SwiftUI
import XCTest
@testable import CraftSigmaTab

@MainActor
final class AssistantHypothesisWindowTests: XCTestCase {
    func testManualFrequenciesStayWithTheirGroupsWhenOrientationChangesWhileHidden() {
        var values = [["30", "70", "10"], ["55", "45", "20"]]
        let matrix = Binding(get: { values }, set: { values = $0 })
        func field(_ row: Int, _ column: Int, transposed: Bool) -> Binding<String> {
            AssistantHypothesisWindow.frequency(matrix, row: row, column: column, orientationRows: transposed)
        }
        XCTAssertEqual(field(1, 0, transposed: false).wrappedValue, "55")
        XCTAssertEqual(field(0, 1, transposed: true).wrappedValue, "55")
        XCTAssertEqual(field(2, 0, transposed: true).wrappedValue, "10")
        field(2, 1, transposed: true).wrappedValue = "25"
        XCTAssertEqual(field(1, 2, transposed: false).wrappedValue, "25")
        XCTAssertEqual(values, [["30", "70", "10"], ["55", "45", "25"]])
    }
}
