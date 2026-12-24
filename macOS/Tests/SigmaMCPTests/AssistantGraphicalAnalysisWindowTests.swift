import SigmaCore
import XCTest
@testable import CraftSigmaTab

@MainActor
final class AssistantGraphicalAnalysisWindowTests: XCTestCase {
    func testNumericCategoryIsNeverAlsoASummaryValue() {
        let columns = (1...3).map { Column(id: "C\($0)", name: "Group", kind: .numeric, values: [.number(Double($0))]) }
        func ids(_ kind: AssistantGraphicalAnalysis.Kind, names: String) -> [String] {
            AssistantGraphicalAnalysisWindow.valueColumns(columns, kind: kind, response: "C1",
                                                         names: names, summarized: true).map(\.id)
        }
        for kind in [AssistantGraphicalAnalysis.Kind.bars, .pie, .pareto] {
            XCTAssertEqual(ids(kind, names: "C1"), ["C2", "C3"])
            XCTAssertEqual(ids(kind, names: "C2"), ["C1", "C3"])
        }
        XCTAssertEqual(ids(.scatterplot, names: "C2"), ["C2", "C3"])
        XCTAssertEqual(ids(.screener, names: "C2"), ["C2", "C3"])
        XCTAssertEqual(ids(.histogram, names: "C2"), ["C1", "C2", "C3"])
    }
}
