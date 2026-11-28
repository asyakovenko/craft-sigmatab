import Foundation
import XCTest
@testable import SigmaCore

final class PairwiseTransformsTests: XCTestCase {
    func testPublishedWalshValuesAndIntervalExample() throws {
        let published = [24, 12, 24, 19, 12, 21, 23, 11, 17, 19, 23, 14, 23, 15, 14, 6.0]
        let result = try PairwiseTransforms.calculate(.averages, first: column("C1", published), includeRows: true)
        XCTAssertEqual(result[0].numbers.prefix(6), [24, 18, 12, 24, 18, 24])
        XCTAssertEqual(result[1].numbers.prefix(6), [1, 1, 2, 1, 2, 3])
        XCTAssertEqual(result[2].numbers.prefix(6), [1, 2, 2, 3, 3, 3])
        let ordered = result[0].numbers.compactMap { $0 }.sorted()
        XCTAssertEqual(ordered.count, 136)
        XCTAssertEqual(RankTests.median(ordered), 17.5)
        XCTAssertEqual(ordered[30], 14.5)
        XCTAssertEqual(ordered[105], 21)
    }

    func testPairOrderAndTrailingExplicitMissingRoundTrip() throws {
        let csv = Data("A,B,Y,X\n2,1,1,3\n5,3,7,5\n*,8,4,9\n,,9,5\n".utf8)
        let imported = try DelimitedWorkbook.read(csv, name: "Pairs")
        let restored = try SigmaProject.decode(SigmaProject(workbook: imported).encode()).workbook
        let a = restored.sheets[0].columns[0], b = restored.sheets[0].columns[1]
        let walsh = try PairwiseTransforms.calculate(.averages, first: a, includeRows: true)
        XCTAssertEqual(walsh[0].numbers, [2, 3.5, 5, nil, nil, nil])
        XCTAssertEqual(walsh[1].numbers, [1, 1, 2, 1, 2, 3])
        XCTAssertEqual(walsh[2].numbers, [1, 2, 2, 3, 3, 3])
        let differences = try PairwiseTransforms.calculate(.differences, first: a, second: b, includeRows: true)
        XCTAssertEqual(differences[0].numbers, [1, -1, -6, 4, 2, -3, nil, nil, nil])
        XCTAssertEqual(differences[1].numbers, [1, 1, 1, 2, 2, 2, 3, 3, 3])
        XCTAssertEqual(differences[2].numbers, [1, 2, 3, 1, 2, 3, 1, 2, 3])
    }

    func testSlopesKeepUndefinedPairsAndNativeIndexOrder() throws {
        let y = column("C1", [1, 7, 4, 9, 2])
        let x = column("C2", [3, 5, 9, 5])
        let result = try PairwiseTransforms.calculate(.slopes, first: y, second: x, includeRows: true)
        XCTAssertEqual(result[0].numbers, [3, 0.5, -0.75, 4, nil, -1.25, nil, nil, nil, nil])
        XCTAssertEqual(result[1].numbers, [2, 3, 3, 4, 4, 4, 5, 5, 5, 5])
        XCTAssertEqual(result[2].numbers, [1, 1, 2, 1, 2, 3, 1, 2, 3, 4])
        XCTAssertThrowsError(try PairwiseTransforms.calculate(.slopes, first: column("C1", [0]),
                                                             second: column("C2", [1]), includeRows: false))
    }

    func testStorageExtendsRowsAndReplacesOnlySelectedColumns() throws {
        let y = column("C1", [2, 4])
        let empty = Column(id: "C2", name: "Target", kind: .text, values: [.text("old"), .missing])
        var sheet = Worksheet(id: 0, name: "Data", rowCount: 2, columns: [y, empty])
        let result = try PairwiseTransforms.calculate(.averages, first: y, includeRows: true)
        let original = sheet
        XCTAssertThrowsError(try sheet.storeNumericColumns(result, replacing: ["C1", "C2", "C2"]))
        XCTAssertEqual(sheet, original)
        try sheet.storeNumericColumns(result)
        XCTAssertEqual(sheet.rowCount, 3)
        XCTAssertEqual(sheet.columns.map(\.id), ["C1", "C2", "C3", "C4", "C5"])
        XCTAssertEqual(sheet.columns[0].numbers, [2, 4, nil])
        XCTAssertEqual(sheet.columns[2].numbers, [2, 3, 4])
        let priorRevision = sheet.dataRevision
        try sheet.storeNumericColumns([result[0]], replacing: ["C2"])
        XCTAssertNotEqual(sheet.dataRevision, priorRevision)
        XCTAssertEqual(sheet.columns[1].name, "Target")
        XCTAssertEqual(sheet.columns[1].kind, .numeric)
        XCTAssertEqual(sheet.columns[1].numbers, [2, 3, 4])
        XCTAssertThrowsError(try sheet.storeNumericColumns(result, replacing: ["C2", "C4", "C9"]))
        XCTAssertEqual(sheet.columns[2].numbers, [2, 3, 4])
    }

    func testExtentEditsAndPairLimits() throws {
        let csv = Data("A,B\n3,1\n*,2\n,3\n".utf8)
        var sheet = try DelimitedWorkbook.read(csv, name: "Edits").sheets[0]
        try sheet.insertRows(count: 1, at: 0)
        XCTAssertEqual(sheet.columns[0].dataRowCount, 3)
        try sheet.deleteRows(IndexSet(integer: 1))
        XCTAssertEqual(sheet.columns[0].dataRowCount, 2)
        try sheet.sortRows(by: "C2", ascending: true)
        XCTAssertEqual(sheet.columns[0].dataRowCount, 3)
        let long = column("C1", Array(repeating: 1, count: 1_414))
        XCTAssertThrowsError(try PairwiseTransforms.calculate(.averages, first: long, includeRows: false))
        XCTAssertThrowsError(try PairwiseTransforms.calculate(.averages, first: column("C1", [1, 2]),
                                                             includeRows: false) { throw CancellationError() }) {
            XCTAssertTrue($0 is CancellationError)
        }
    }

    private func column(_ id: String, _ numbers: [Double]) -> Column {
        Column(id: id, name: id, kind: .numeric, values: numbers.map(Cell.number))
    }
}
