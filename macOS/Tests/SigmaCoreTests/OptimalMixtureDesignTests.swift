import XCTest
@testable import SigmaCore

final class OptimalMixtureDesignTests: XCTestCase {
    func testFondueDistanceSelectionAndAugmentationStoreDesign() throws {
        let (book, sheet) = try fondue()
        let result = try SessionCommands.execute("""
            OPTDES 6, C5-C7;
              INDICATOR C12;
              DESIGN;
                COPY C9.
            """, workbook: book, sheetID: sheet.id)
        XCTAssertNil(result.issue)
        let prepared = try XCTUnwrap(result.workbook.sheets.last)
        XCTAssertEqual(prepared.rowCount, 6)
        XCTAssertEqual(prepared.columns.first { $0.name == "Flavor" }?.values,
                       [4, 1, 2, 3, 5, 6].map { sheet.columns[8].values[$0 - 1] })
        XCTAssertEqual(prepared.mixturePlan?.process, ["C8"])
        let reopened = try WorkbookReading.readMinitab(MinitabWorksheetWriting.encode(prepared), isProject: false)
        XCTAssertEqual(reopened.sheets.first?.mixturePlan, prepared.mixturePlan)
        XCTAssertEqual(reopened.sheets.first?.columns.map(\.values), prepared.columns.map(\.values))
        let source = try XCTUnwrap(result.workbook.sheets.first)
        XCTAssertEqual(source.columns.last?.sampleNumbers, Array(repeating: 1, count: 6) + Array(repeating: 0, count: 12))
        let augmented = try SessionCommands.execute("""
            OPTDES 7 C5-C7;
              AUGMENT C12;
              INDICATOR C13;
              BRIEF 0.
            """, workbook: result.workbook, sheetID: sheet.id)
        XCTAssertNil(augmented.issue)
        XCTAssertTrue(augmented.reports.isEmpty)
        XCTAssertEqual(augmented.worksheet.columns.last?.sampleNumbers.compactMap { $0 }.reduce(0,+), 7)
    }

    func testFondueDOptimalSelectionAndEvaluationAgreeWithReference() throws {
        let (book, sheet) = try fondue()
        let terms = "MIXMODEL C5-C7 C5*C6 C5*C7 C6*C7 C5*C8 C6*C8 C7*C8"
        let selected = try SessionCommands.execute("""
            OPTDES 10;
              \(terms);
              PROCESS C8;
              FEDOROV;
              INDICATOR C12.
            """, workbook: book, sheetID: sheet.id)
        XCTAssertNil(selected.issue)
        let chosen = try XCTUnwrap(selected.worksheet.columns.last?.sampleNumbers.compactMap { $0 })
        XCTAssertEqual(chosen.reduce(0,+), 10)
        let evaluated = try SessionCommands.execute("""
            OPTDES 0;
              \(terms);
              PROCESS C8;
              EVALUATE C12.
            """, workbook: selected.workbook, sheetID: sheet.id)
        XCTAssertNil(evaluated.issue)
        let table = try XCTUnwrap(evaluated.reports.first?.minitabTables?.first { $0.title == "Показатели оптимальности" })
        let determinant = try XCTUnwrap(table.rows.first { $0.first == .text("D-оптимальность") }?.last?.number)
        XCTAssertEqual(determinant, 4.212e-15, accuracy: 1e-23)
        XCTAssertEqual(table.rows.first { $0.first == .text("V-оптимальность") }?.last?.number ?? 0, 0.9, accuracy: 1e-9)
        var lockedBook = selected.workbook
        var lockedSheet = selected.worksheet
        var indicators = chosen
        let protected = try XCTUnwrap(chosen.firstIndex(of: 1))
        indicators[protected] = -2
        try lockedSheet.storeNumericColumns([Column(id: "", name: "Protected", kind: .numeric, values: indicators.map(Cell.number))])
        try lockedBook.replaceSheet(lockedSheet)
        let augmented = try SessionCommands.execute("""
            OPTDES 12;
              \(terms);
              PROCESS C8;
              AUGMENT 'Protected';
              INDICATOR C14.
            """, workbook: lockedBook, sheetID: sheet.id)
        XCTAssertNil(augmented.issue)
        let extended = try XCTUnwrap(augmented.worksheet.columns.last?.sampleNumbers.compactMap { $0 })
        XCTAssertEqual(extended.reduce(0, +), 12)
        XCTAssertGreaterThanOrEqual(extended[protected], 2)

        let random = """
            OPTDES 10;
              \(terms);
              PROCESS C8;
              GENERATE 100 25 25;
              INDICATOR C12.
            """
        let first = try SessionCommands.execute(random, workbook: book, sheetID: sheet.id)
        let second = try SessionCommands.execute(random, workbook: book, sheetID: sheet.id)
        XCTAssertNil(first.issue)
        XCTAssertEqual(first.worksheet.columns.last?.values, second.worksheet.columns.last?.values)
        let invalid = try SessionCommands.execute("OPTDES 20 C5-C7.", workbook: book, sheetID: sheet.id)
        XCTAssertNotNil(invalid.issue)
        XCTAssertEqual(invalid.workbook, book)
    }

    private func fondue() throws -> (Workbook, Worksheet) {
        guard let directory = ProcessInfo.processInfo.environment["MINITAB_MIXTURE_SAMPLES"] else {
            throw XCTSkip("MINITAB_MIXTURE_SAMPLES is not set")
        }
        let url = URL(fileURLWithPath: directory).appendingPathComponent("FondueRecipe.MWX")
        let book = try WorkbookReading.read(url)
        return try (book, XCTUnwrap(book.sheets.first))
    }
}
