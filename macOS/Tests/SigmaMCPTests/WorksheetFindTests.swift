import Foundation
import SigmaCore
import XCTest
@testable import CraftSigmaTab

final class WorksheetFindTests: XCTestCase {
    private func makeSheet(id: Int = 1, rows: Int, columns: [Column], name: String = "Данные") -> Worksheet {
        Worksheet(id: id, name: name, rowCount: rows, columns: columns)
    }

    private func textColumn(_ id: String, _ values: [Cell], storedRowCount: Int? = nil) -> Column {
        Column(id: id, name: "Столбец \(id)", kind: .text, values: values, storedRowCount: storedRowCount)
    }

    private func assertFound(_ outcome: WorksheetFind.Outcome, row: Int, columnID: String, wrapped: Bool,
                             in sheet: Worksheet? = nil, file: StaticString = #filePath, line: UInt = #line) {
        guard case .found(let match) = outcome else {
            XCTFail("Ожидалось .found, получено: \(outcome)", file: file, line: line)
            return
        }
        XCTAssertEqual(match.position, WorksheetFind.Position(row: row, columnID: columnID), file: file, line: line)
        XCTAssertEqual(match.wrapped, wrapped, file: file, line: line)
        if let sheet {
            XCTAssertEqual(match.sheetID, sheet.id, file: file, line: line)
            XCTAssertEqual(match.sheetRevision, sheet.dataRevision, file: file, line: line)
            XCTAssertTrue(match.isCurrent(in: sheet), file: file, line: line)
        }
    }

    func testEmptyQueryTakesPrecedenceAndWhitespaceIsLiteral() {
        let sheet = makeSheet(rows: 3, columns: [
            textColumn("C1", [.text("a b"), .text("ab"), .text("  ")]),
        ])
        XCTAssertEqual(WorksheetFind.findNext(in: makeSheet(rows: 0, columns: []), query: ""), .emptyQuery)
        XCTAssertEqual(WorksheetFind.findNext(in: sheet, query: ""), .emptyQuery)
        assertFound(WorksheetFind.findNext(in: sheet, query: " "), row: 0, columnID: "C1", wrapped: false)
        assertFound(WorksheetFind.findNext(in: sheet, query: "  "), row: 2, columnID: "C1", wrapped: false)
        XCTAssertEqual(WorksheetFind.findNext(in: sheet, query: "a  b"), .noMatch)
    }

    func testRowMajorTraversalWrapsAndVisitsCurrentLast() {
        let sheet = makeSheet(rows: 2, columns: [
            textColumn("C1", [.text("hit"), .text("miss")]),
            textColumn("C2", [.text("hit"), .text("hit")]),
        ])
        assertFound(WorksheetFind.findNext(in: sheet, query: "hit"),
                    row: 0, columnID: "C1", wrapped: false, in: sheet)
        assertFound(WorksheetFind.findNext(in: sheet, query: "hit",
                                           from: WorksheetFind.Position(row: 0, columnID: "C1")),
                    row: 0, columnID: "C2", wrapped: false)
        assertFound(WorksheetFind.findNext(in: sheet, query: "hit",
                                           from: WorksheetFind.Position(row: 0, columnID: "C2")),
                    row: 1, columnID: "C2", wrapped: false)
        assertFound(WorksheetFind.findNext(in: sheet, query: "hit",
                                           from: WorksheetFind.Position(row: 1, columnID: "C2")),
                    row: 0, columnID: "C1", wrapped: true)

        let currentOnly = makeSheet(rows: 1, columns: [
            textColumn("C1", [.text("target")]),
            textColumn("C2", [.text("other")]),
        ])
        assertFound(WorksheetFind.findNext(in: currentOnly, query: "target",
                                           from: WorksheetFind.Position(row: 0, columnID: "C1")),
                    row: 0, columnID: "C1", wrapped: true)
        assertFound(WorksheetFind.findNext(in: currentOnly, query: "other",
                                           from: WorksheetFind.Position(row: 0, columnID: "C1")),
                    row: 0, columnID: "C2", wrapped: false)
    }

    func testHiddenColumnsAreSkippedAndNeverMatched() {
        var hidden = textColumn("C2", [.text("hidden hit")])
        hidden.isHidden = true
        let sheet = makeSheet(rows: 1, columns: [
            textColumn("C1", [.text("hit")]),
            hidden,
            textColumn("C3", [.text("hit")]),
        ])
        assertFound(WorksheetFind.findNext(in: sheet, query: "hit"),
                    row: 0, columnID: "C1", wrapped: false, in: sheet)
        assertFound(WorksheetFind.findNext(in: sheet, query: "hit",
                                           from: WorksheetFind.Position(row: 0, columnID: "C1")),
                    row: 0, columnID: "C3", wrapped: false)
        assertFound(WorksheetFind.findNext(in: sheet, query: "hit",
                                           from: WorksheetFind.Position(row: 0, columnID: "C3")),
                    row: 0, columnID: "C1", wrapped: true)
        XCTAssertEqual(WorksheetFind.findNext(in: sheet, query: "hidden"), .noMatch)
    }

    func testVisibleRowsFilterAndInvalidCurrentPosition() {
        let sheet = makeSheet(rows: 3, columns: [
            textColumn("C1", [.text("x"), .text("y"), .text("x")]),
            textColumn("C2", [.text("x"), .text("x"), .text("x")]),
        ])
        let visibleRows = IndexSet([0, 2])
        assertFound(WorksheetFind.findNext(in: sheet, query: "x", visibleRows: visibleRows),
                    row: 0, columnID: "C1", wrapped: false, in: sheet)
        assertFound(WorksheetFind.findNext(in: sheet, query: "x",
                                           from: WorksheetFind.Position(row: 0, columnID: "C1"),
                                           visibleRows: visibleRows),
                    row: 0, columnID: "C2", wrapped: false)
        assertFound(WorksheetFind.findNext(in: sheet, query: "x",
                                           from: WorksheetFind.Position(row: 0, columnID: "C2"),
                                           visibleRows: visibleRows),
                    row: 2, columnID: "C1", wrapped: false)
        assertFound(WorksheetFind.findNext(in: sheet, query: "x",
                                           from: WorksheetFind.Position(row: 2, columnID: "C2"),
                                           visibleRows: visibleRows),
                    row: 0, columnID: "C1", wrapped: true)
        assertFound(WorksheetFind.findNext(in: sheet, query: "x",
                                           from: WorksheetFind.Position(row: 1, columnID: "C1"),
                                           visibleRows: visibleRows),
                    row: 0, columnID: "C1", wrapped: false)
        XCTAssertEqual(WorksheetFind.findNext(in: sheet, query: "y", visibleRows: visibleRows), .noMatch)
        assertFound(WorksheetFind.findNext(in: sheet, query: "y"), row: 1, columnID: "C1", wrapped: false)
        XCTAssertEqual(WorksheetFind.findNext(in: sheet, query: "x", visibleRows: IndexSet()), .noVisibleCells)
        XCTAssertEqual(WorksheetFind.findNext(in: sheet, query: "x", visibleRows: IndexSet(integer: 5)), .noVisibleCells)
    }

    func testInvalidCurrentPositionStartsAtFirstVisibleCell() {
        var hidden = textColumn("C2", [.text("needle"), .text("needle")])
        hidden.isHidden = true
        let sheet = makeSheet(rows: 2, columns: [
            textColumn("C1", [.text("no"), .text("needle")]),
            hidden,
        ])
        for position in [
            WorksheetFind.Position(row: 1, columnID: "C2"),
            WorksheetFind.Position(row: 99, columnID: "C1"),
            WorksheetFind.Position(row: -1, columnID: "C1"),
            WorksheetFind.Position(row: 0, columnID: "missing"),
        ] {
            assertFound(WorksheetFind.findNext(in: sheet, query: "needle", from: position),
                        row: 1, columnID: "C1", wrapped: false, in: sheet)
        }
        assertFound(WorksheetFind.findNext(in: sheet, query: "needle",
                                           from: WorksheetFind.Position(row: 1, columnID: "C1")),
                    row: 1, columnID: "C1", wrapped: true, in: sheet)
    }

    func testNoVisibleCellsAndNoMatch() {
        XCTAssertEqual(WorksheetFind.findNext(in: makeSheet(rows: 0, columns: [textColumn("C1", [])]), query: "a"),
                       .noVisibleCells)
        XCTAssertEqual(WorksheetFind.findNext(in: makeSheet(rows: 2, columns: []), query: "a"), .noVisibleCells)
        var hidden = textColumn("C1", [.text("a")])
        hidden.isHidden = true
        XCTAssertEqual(WorksheetFind.findNext(in: makeSheet(rows: 1, columns: [hidden]), query: "a"),
                       .noVisibleCells)
        let sheet = makeSheet(rows: 2, columns: [
            textColumn("C1", [.text("a"), .text("b")]),
        ])
        XCTAssertEqual(WorksheetFind.findNext(in: sheet, query: "нет"), .noMatch)
    }

    func testMissingMarkersAndDisplayedFormats() {
        let missing = makeSheet(rows: 2, columns: [
            Column(id: "C1", name: "Число", kind: .numeric, values: [.missing, .missing], storedRowCount: 1),
            Column(id: "C2", name: "Дата", kind: .dateSerial, values: [.missing, .missing],
                   storedRowCount: 1, dateDisplay: .date),
            Column(id: "C3", name: "Текст", kind: .text, values: [.missing, .missing], storedRowCount: 2),
        ])
        assertFound(WorksheetFind.findNext(in: missing, query: "*"),
                    row: 0, columnID: "C1", wrapped: false, in: missing)
        assertFound(WorksheetFind.findNext(in: missing, query: "*",
                                           from: WorksheetFind.Position(row: 0, columnID: "C1")),
                    row: 0, columnID: "C2", wrapped: false)
        assertFound(WorksheetFind.findNext(in: missing, query: "*",
                                           from: WorksheetFind.Position(row: 0, columnID: "C2")),
                    row: 0, columnID: "C1", wrapped: true)
        XCTAssertEqual(WorksheetFind.findNext(in: missing, query: "—"), .noMatch)

        let textOnly = makeSheet(rows: 2, columns: [
            Column(id: "C1", name: "Текст", kind: .text, values: [.missing, .missing], storedRowCount: 2),
        ])
        XCTAssertEqual(WorksheetFind.findNext(in: textOnly, query: "*"), .noMatch)

        var numeric = Column(id: "C1", name: "Число", kind: .numeric, values: [.number(12.345)])
        numeric.fixedDecimalPlaces = 2
        let numericText = numeric.displayText(for: .number(12.345))
        XCTAssertNotEqual(numericText, "12.345")
        let numericSheet = makeSheet(rows: 1, columns: [numeric])
        assertFound(WorksheetFind.findNext(in: numericSheet, query: numericText),
                    row: 0, columnID: "C1", wrapped: false, in: numericSheet)
        XCTAssertEqual(WorksheetFind.findNext(in: numericSheet, query: "12.345"), .noMatch)

        let date = Column(id: "C1", name: "Дата", kind: .dateSerial, values: [.number(45_659)],
                          dateDisplay: .date)
        let dateText = date.displayText(for: .number(45_659))
        XCTAssertNotEqual(dateText, "45659")
        let dateSheet = makeSheet(rows: 1, columns: [date])
        assertFound(WorksheetFind.findNext(in: dateSheet, query: dateText),
                    row: 0, columnID: "C1", wrapped: false, in: dateSheet)
        XCTAssertEqual(WorksheetFind.findNext(in: dateSheet, query: "45659"), .noMatch)
    }

    func testCaseInsensitiveUnicodeAndLiteralMetacharacters() {
        let sheet = makeSheet(rows: 4, columns: [
            textColumn("C1", [.text("abc"), .text("a.*b"), .text("ЁЛКА"), .text("CAFÉ")]),
        ])
        assertFound(WorksheetFind.findNext(in: sheet, query: ".*"),
                    row: 1, columnID: "C1", wrapped: false, in: sheet)
        assertFound(WorksheetFind.findNext(in: sheet, query: "ёлка"),
                    row: 2, columnID: "C1", wrapped: false, in: sheet)
        assertFound(WorksheetFind.findNext(in: sheet, query: "café"),
                    row: 3, columnID: "C1", wrapped: false, in: sheet)
        XCTAssertEqual(WorksheetFind.findNext(in: sheet, query: "a.b"), .noMatch)
        XCTAssertEqual(WorksheetFind.findNext(in: sheet, query: "["), .noMatch)
    }

    func testContextAndMatchBecomeStaleWhenSheetChanges() throws {
        var sheet = makeSheet(id: 7, rows: 2, columns: [
            textColumn("C1", [.text("alpha"), .text("beta")]),
            textColumn("C2", [.text("gamma"), .text("delta")]),
        ])
        let initialContext = WorksheetFind.Context(sheet: sheet)
        XCTAssertTrue(initialContext.matches(sheet))
        let otherSheet = makeSheet(id: 8, rows: 2, columns: sheet.columns)
        XCTAssertNotEqual(WorksheetFind.Context(sheet: otherSheet), initialContext)
        XCTAssertNotEqual(WorksheetFind.Context(sheet: sheet, visibleRows: IndexSet(integer: 1)),
                          initialContext)
        XCTAssertEqual(WorksheetFind.Context(sheet: sheet, visibleRows: IndexSet([0, 5])),
                       WorksheetFind.Context(sheet: sheet, visibleRows: IndexSet(integer: 0)))
        guard case .found(let match) = WorksheetFind.findNext(in: sheet, query: "alpha") else {
            XCTFail("Ожидалось совпадение")
            return
        }
        XCTAssertTrue(match.isCurrent(in: sheet))
        XCTAssertFalse(match.isCurrent(in: sheet, visibleRows: IndexSet(integer: 1)))

        try sheet.editCell(row: 0, columnID: "C1", text: "omega")
        XCTAssertNotNil(sheet.dataRevision)
        XCTAssertFalse(match.isCurrent(in: sheet))
        XCTAssertFalse(initialContext.matches(sheet))
        XCTAssertEqual(WorksheetFind.findNext(in: sheet, query: "alpha"), .noMatch)
        assertFound(WorksheetFind.findNext(in: sheet, query: "omega"),
                    row: 0, columnID: "C1", wrapped: false, in: sheet)

        var hideSheet = makeSheet(id: 7, rows: 1, columns: [
            textColumn("C1", [.text("hit")]),
            textColumn("C2", [.text("other")]),
        ])
        let beforeHide = WorksheetFind.Context(sheet: hideSheet)
        XCTAssertTrue(beforeHide.matches(hideSheet))
        guard case .found(let matchBeforeHide) = WorksheetFind.findNext(in: hideSheet, query: "hit") else {
            XCTFail("Ожидалось совпадение")
            return
        }
        hideSheet.columns[0].isHidden = true
        XCTAssertNil(hideSheet.dataRevision)
        XCTAssertFalse(beforeHide.matches(hideSheet))
        XCTAssertNotEqual(WorksheetFind.Context(sheet: hideSheet), beforeHide)
        XCTAssertFalse(matchBeforeHide.isCurrent(in: hideSheet))
    }

    func testSearchIsReadOnlyAndDeterministic() {
        let sheet = makeSheet(rows: 2, columns: [
            textColumn("C1", [.text("alpha"), .text("beta")]),
            textColumn("C2", [.text("alpha"), .text("gamma")]),
        ])
        let snapshot = sheet
        let first = WorksheetFind.findNext(in: sheet, query: "alpha")
        let again = WorksheetFind.findNext(in: sheet, query: "alpha")
        XCTAssertEqual(first, again)
        assertFound(WorksheetFind.findNext(in: sheet, query: "alpha",
                                           from: WorksheetFind.Position(row: 0, columnID: "C1")),
                    row: 0, columnID: "C2", wrapped: false)
        XCTAssertEqual(WorksheetFind.findNext(in: sheet, query: "missing"), .noMatch)
        XCTAssertEqual(sheet, snapshot)
        XCTAssertNil(sheet.dataRevision)
    }
}
