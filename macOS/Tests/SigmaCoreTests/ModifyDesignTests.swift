import XCTest
@testable import SigmaCore

final class ModifyDesignTests: XCTestCase {
    func testUltrasonicDisplayMovesResponseWithRunAndKeepsExcludedColumn() throws {
        guard let folder = ProcessInfo.processInfo.environment["MINITAB_DSD_SAMPLES"] else {
            throw XCTSkip("MINITAB_DSD_SAMPLES")
        }
        let workbook = try WorkbookReading.read(URL(fileURLWithPath: folder).appendingPathComponent("ultrasonic_cleaner_model.MWX"))
        let source = try XCTUnwrap(workbook.sheets.first)
        let result = try SessionCommands.execute("""
            MDESIGN;
              CODED;
              SORT C1;
              EXCLUDE C12;
              NEWWS.
            """, workbook: workbook, sheetID: source.id)
        if let issue = result.issue { return XCTFail(issue) }
        XCTAssertEqual(result.workbook.sheets.first, source)
        XCTAssertNotEqual(result.worksheet.id, source.id)
        XCTAssertEqual(result.worksheet.responseSurfacePlan?.columns.coded, true)
        XCTAssertEqual(result.worksheet.columns[0].values.first, .number(1))
        XCTAssertEqual(result.worksheet.columns[4].values.first, .number(0))
        XCTAssertEqual(result.worksheet.columns[11].values, source.columns[11].values)
        let native = try SessionCommands.execute("""
            MDESIGN;
              VAR C5;
              NAME "Train Time";
              LEVELS 100 200.
            MDESIGN;
              UNCODED.
            """, workbook: result.workbook, sheetID: result.worksheet.id)
        if let issue = native.issue { return XCTFail(issue) }
        XCTAssertEqual(native.worksheet.columns[4].name, "Train Time")
        XCTAssertEqual(native.worksheet.columns[4].values.first, .number(150))
        XCTAssertEqual(native.worksheet.responseSurfacePlan?.columns.levels["C5"], [.number(100), .number(200)])
        let ordered = source.columns[0].values.indices.sorted {
            source.columns[0].values[$0].number! < source.columns[0].values[$1].number!
        }
        for index in 5...10 {
            XCTAssertEqual(native.worksheet.columns[index].values,
                           ordered.map { source.columns[index].values[$0] })
        }
        let sorted = try SessionCommands.execute("MDESIGN;\n SORT C1.", workbook: workbook, sheetID: source.id)
        if let issue = sorted.issue { return XCTFail(issue) }
        XCTAssertEqual(sorted.worksheet.columns[11].values.first, .number(645))
    }

    func testReplicateKeepsMeasuredRowsAndNumbersNewBlocks() throws {
        let created = try SessionCommands.execute("FFDESIGN 3 4;\n DESIGN.", workbook: .init(name: "DOE", sheets: [Worksheet(blankWithID: 0, name: "Original")]), sheetID: 0)
        if let issue = created.issue { return XCTFail(issue) }
        var measured = created.worksheet
        try measured.storeAnalysisColumns([Column(id: "", name: "Power", kind: .numeric, values: [3, 5, 7, 9].map(Cell.number))])
        let source = Workbook(name: "DOE", sheets: [measured])
        let result = try SessionCommands.execute("MDESIGN;\n REPLICATE 2.", workbook: source, sheetID: measured.id)
        if let issue = result.issue { return XCTFail(issue) }
        XCTAssertEqual(result.worksheet.columns[0].values, (1...8).map { .number(Double($0)) })
        XCTAssertEqual(result.worksheet.columns[1].values, (1...8).map { .number(Double($0)) })
        XCTAssertEqual(result.worksheet.columns[3].values, [1, 1, 1, 1, 2, 2, 2, 2].map(Cell.number))
        XCTAssertEqual(result.worksheet.columns.last?.values, [3, 5, 7, 9].map(Cell.number) + Array(repeating: .missing, count: 4))
        let random = try SessionCommands.execute("MDESIGN;\n RANDOMIZE;\n BASE 123;\n BLOCKS 2;\n SORT C2.", workbook: result.workbook, sheetID: measured.id)
        if let issue = random.issue { return XCTFail(issue) }
        XCTAssertEqual(random.worksheet.columns.last?.values, result.worksheet.columns.last?.values)
        XCTAssertEqual(random.worksheet.columns[1].values, result.worksheet.columns[1].values)
        XCTAssertEqual(Set(random.worksheet.columns[0].values.suffix(4)), Set((5...8).map { .number(Double($0)) }))
    }
    func testTaguchiSignalMatchesPublishedBlockOrderingAndSurvivesMPX() throws {
        let sheet = Worksheet(blankWithID: 0, name: "Taguchi")
        let book = Workbook(name: "DOE", sheets: [sheet])
        let created = try SessionCommands.execute("OADESIGN 4 2 2;\nDESIGN.", workbook: book, sheetID: sheet.id)
        if let issue = created.issue { return XCTFail(issue) }
        let dynamic = try SessionCommands.execute("""
            MDESIGN;
              SIGNAL;
              INCLUDE;
              SNAME "Input";
              SLEVEL 1 2 3.
            """, workbook: created.workbook, sheetID: sheet.id)
        if let issue = dynamic.issue { return XCTFail(issue) }
        XCTAssertEqual(dynamic.worksheet.columns[0].values, [1, 1, 2, 2, 1, 1, 2, 2, 1, 1, 2, 2].map(Cell.number))
        XCTAssertEqual(dynamic.worksheet.columns[2].values, [1, 1, 1, 1, 2, 2, 2, 2, 3, 3, 3, 3].map(Cell.number))
        let extended = try SessionCommands.execute("MDESIGN;\n SIGNAL;\n SLEVEL 4.", workbook: dynamic.workbook, sheetID: sheet.id)
        if let issue = extended.issue { return XCTFail(issue) }
        XCTAssertEqual(Array(extended.worksheet.columns[2].values.suffix(4)), Array(repeating: .number(4), count: 4))
        let coded = try SessionCommands.execute("""
            MDESIGN;
              VAR C1;
              LEVELS "Low" "High".
            MDESIGN;
              CODED.
            """, workbook: extended.workbook, sheetID: sheet.id)
        if let issue = coded.issue { return XCTFail(issue) }
        XCTAssertEqual(coded.worksheet.columns[0].kind, .numeric)
        let saved = try reopen(coded.workbook)
        XCTAssertEqual(saved.sheets[0].taguchiPlan, coded.worksheet.taguchiPlan)
        XCTAssertEqual(saved.sheets[0].columns[0].values, coded.worksheet.columns[0].values)
        let staticAgain = try SessionCommands.execute("MDESIGN;\n SIGNAL;\n IGNORE.", workbook: saved, sheetID: saved.sheets[0].id)
        XCTAssertNil(staticAgain.issue, staticAgain.issue ?? "")
        XCTAssertNil(staticAgain.worksheet.taguchiPlan?.signal)
        XCTAssertEqual(staticAgain.worksheet.columns[2].values, extended.worksheet.columns[2].values)
    }

    func testFoldAndAxialPreserveOriginalRuns() throws {
        let book = Workbook(name: "DOE", sheets: [Worksheet(blankWithID: 0, name: "Original")])
        let created = try SessionCommands.execute("FFDESIGN 3 4;\n DESIGN.", workbook: book, sheetID: 0)
        if let issue = created.issue { return XCTFail(issue) }
        let folded = try SessionCommands.execute("MDESIGN;\n FOLD C5.", workbook: created.workbook, sheetID: 0)
        if let issue = folded.issue { return XCTFail(issue) }
        for index in 4...6 {
            let original = created.worksheet.columns[index].values
            XCTAssertEqual(Array(folded.worksheet.columns[index].values.prefix(4)), original)
            let expected = index == 4 ? original.compactMap { $0.number.map { Cell.number(-$0) } } : original
            XCTAssertEqual(Array(folded.worksheet.columns[index].values.suffix(4)), expected)
        }
        let redundant = try SessionCommands.execute("MDESIGN;\n FOLD.", workbook: folded.workbook, sheetID: 0)
        XCTAssertNotNil(redundant.issue)
        XCTAssertEqual(redundant.workbook, folded.workbook)
        let axial = try SessionCommands.execute("MDESIGN;\n AXIAL;\n FACE;\n CENTER 2.", workbook: created.workbook, sheetID: 0)
        if let issue = axial.issue { return XCTFail(issue) }
        XCTAssertEqual(axial.worksheet.responseSurfacePlan?.kind, .centralComposite)
        XCTAssertEqual(axial.worksheet.responseSurfacePlan?.alpha, 1)
        XCTAssertEqual(axial.worksheet.columns[2].values, ([1, 1, 1, 1] + Array(repeating: -1.0, count: 6) + [0, 0]).map(Cell.number))
        XCTAssertEqual(axial.worksheet.columns[3].values, (Array(repeating: 1.0, count: 4) + Array(repeating: 2.0, count: 8)).map(Cell.number))
        XCTAssertEqual(Array(axial.worksheet.columns[4].values.suffix(8)), [-1, 1, 0, 0, 0, 0, 0, 0].map(Cell.number))
        XCTAssertEqual(try reopen(axial.workbook).sheets[0].responseSurfacePlan, axial.worksheet.responseSurfacePlan)
    }

    func testChangingMixtureUnitsPreservesModelMatrixWithSeveralAmounts() throws {
        var options = MixtureDesign.Options(kind: .centroid, components: [
            .init("A", lower: 10, upper: 80), .init("B", upper: 70)
        ])
        options.totals = [50, 80]
        let plan = try MixtureDesign.make(options)
        var book = Workbook(name: "DOE", sheets: [Worksheet(blankWithID: 0, name: "Mixture")])
        let id = try plan.store(in: &book, worksheetID: 0)
        var sheet = try XCTUnwrap(book.sheets.first { $0.id == id })
        let y = Array(0..<sheet.rowCount).map { Cell.number(Double(($0 * 7) % 9)) }
        try sheet.storeNumericColumns([Column(id: "", name: "Y", kind: .numeric, values: y)])
        try book.replaceSheet(sheet)
        let changed = try SessionCommands.execute("MDESIGN;\n PSEUDO.", workbook: book, sheetID: id)
        if let issue = changed.issue { return XCTFail(issue) }
        func matrix(_ worksheet: Worksheet, input: MixtureDesign.Unit) throws -> [[Cell]] {
            let cols = worksheet.columns
            let fit = try MixtureRegression.fit(sheet: worksheet, responses: [cols[7]], components: [cols[4], cols[5]], process: [],
                                                amount: cols[6], blocks: nil, input: input, pseudo: false, lower: nil,
                                                order: .linear, explicit: [], confidence: 0.95, cancellation: {})
            return fit[0].predictors.map(\.values)
        }
        for (before, after) in zip(try matrix(sheet, input: .amount), try matrix(changed.worksheet, input: .pseudo)) {
            for (a, b) in zip(before, after) {
                XCTAssertEqual(try XCTUnwrap(a.number), try XCTUnwrap(b.number), accuracy: 1e-12)
            }
        }
    }

    private func reopen(_ workbook: Workbook) throws -> Workbook {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: url) }
        let project = SigmaProject(workbook: workbook, runs: [])
        try MinitabProjectWriting.encode(project).write(to: url)
        return try WorkbookReading.openProject(url).workbook
    }
}
