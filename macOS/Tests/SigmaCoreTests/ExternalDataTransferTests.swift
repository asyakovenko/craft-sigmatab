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

    func testTransferRejectsDurationOutsideCalendarRangeWithoutPartialChanges() throws {
        let number = Column(id: "C1", name: "Value", kind: .numeric, values: [.number(1)])
        let date = Column(id: "C2", name: "Date", kind: .dateSerial, values: [.number(45_659)], dateDisplay: .date)
        let duration = Column(id: "C2", name: "Elapsed", kind: .dateSerial,
                              values: [.number(-1_000_000)], dateDisplay: .elapsedHours)
        let original = Worksheet(id: 0, name: "Target", rowCount: 1, columns: [number, date])
        for mode in [ExternalDataTransfer.Mode.append, .replace] {
            var target = original
            var changed = number
            changed.values = [.number(2)]
            XCTAssertThrowsError(try ExternalDataTransfer.apply([changed, duration], anchor: 1, mode: mode, to: &target)) {
                XCTAssertTrue($0.localizedDescription.contains("C2"))
            }
            XCTAssertEqual(target, original)
        }
        var elapsed = Worksheet(id: 0, name: "Elapsed", rowCount: 1, columns: [duration])
        try ExternalDataTransfer.apply([duration], anchor: 2, mode: .append, to: &elapsed)
        XCTAssertEqual(elapsed.columns[0].values, [.number(-1_000_000), .number(-1_000_000)])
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

    func testTwoColumnsAtWorksheetLimitPreserveDataOnOverflow() throws {
        let incoming = [
            Column(id: "C1", name: "A", kind: .numeric, values: [.number(1)]),
            Column(id: "C2", name: "B", kind: .numeric, values: [.number(2)])
        ]
        for mode in [ExternalDataTransfer.Mode.append, .replace] {
            var target = Worksheet(id: 0, name: "Target", rowCount: 1, columns: [
                Column(id: "C2047", name: "X", kind: .numeric, values: [.number(7)]),
                Column(id: "C2048", name: "Y", kind: .numeric, values: [.number(8)])
            ])
            try ExternalDataTransfer.apply(incoming, anchor: 2047, mode: mode, to: &target)
            XCTAssertEqual(target.columns.map(\.id), ["C2047", "C2048"])
            XCTAssertEqual(target.columns.map(\.values), mode == .append
                ? [[.number(7), .number(1)], [.number(8), .number(2)]]
                : [[.number(1)], [.number(2)]])
            let snapshot = target
            XCTAssertThrowsError(try ExternalDataTransfer.apply(incoming, anchor: 2048, mode: mode, to: &target))
            XCTAssertEqual(target, snapshot)
        }
    }
}
