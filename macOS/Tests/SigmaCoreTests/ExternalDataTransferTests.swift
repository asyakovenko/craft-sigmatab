import XCTest
@testable import SigmaCore

final class ExternalDataTransferTests: XCTestCase {
    func testApplyIsAtomicWhenSecondColumnHasWrongKind() {
        let a = Column(id: "C1", name: "A", kind: .numeric, values: [.number(1)])
        let b = Column(id: "C2", name: "B", kind: .numeric, values: [.number(2)])
        var target = Worksheet(id: 0, name: "Target", rowCount: 1, columns: [a, b])
        let original = target
        let incoming = [
            Column(id: "C1", name: "A", kind: .numeric, values: [.number(9)]),
            Column(id: "C2", name: "B", kind: .text, values: [.text("X")])
        ]

        XCTAssertThrowsError(try ExternalDataTransfer.apply(incoming, anchor: 1, mode: .append, to: &target)) { error in
            guard case SigmaError.invalid(let message) = error else {
                XCTFail("Expected SigmaError.invalid, got \(error)")
                return
            }
            XCTAssertTrue(message.contains("C2"), "Message should mention C2: \(message)")
        }
        XCTAssertEqual(target, original)
    }

    func testColumnsExpandsRangeAcrossMissingColumnAndRejectsMixedAddresses() throws {
        let a = Column(id: "C1", name: "A", kind: .numeric, values: [.number(1), .number(2), .number(3)])
        let c = Column(id: "C3", name: "C", kind: .numeric, values: [.number(4), .number(5), .number(6)])
        let source = Worksheet(id: 0, name: "Source", rowCount: 3, columns: [a, c])

        let columns = try ExternalDataTransfer.columns(in: source, item: " r2c1:r3c3 ")

        XCTAssertEqual(columns.map(\.id), ["C1", "C2", "C3"])
        XCTAssertEqual(columns.map(\.values), [
            [.number(2), .number(3)],
            [.missing, .missing],
            [.number(5), .number(6)]
        ])
        XCTAssertEqual(columns.map(\.dataRowCount), [2, 2, 2])

        XCTAssertThrowsError(try ExternalDataTransfer.columns(in: source, item: "C1:R3C3")) { error in
            guard case SigmaError.invalid(_) = error else {
                XCTFail("Expected SigmaError.invalid, got \(error)")
                return
            }
        }
    }
}
