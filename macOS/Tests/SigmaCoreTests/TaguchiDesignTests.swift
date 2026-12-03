import XCTest
@testable import SigmaCore

final class TaguchiDesignTests: XCTestCase {
    func testDesignPreservesPreparedEmptyColumnsAndReusesANewSheet() throws {
        var fresh = Workbook(name: "DOE", sheets: [])
        let id = try fresh.addSheet(name: "Template")
        let command = "OADESIGN 4 2 2;\nDESIGN."
        let initial = try SessionCommands.execute(command, workbook: fresh, sheetID: id)
        XCTAssertNil(initial.issue)
        XCTAssertEqual(initial.workbook.sheets.count, 1)
        XCTAssertEqual(initial.worksheet.id, id)

        var formatted = fresh.sheets[0].columns[0]
        formatted.columnDescription = "Record operator"
        for column in [Column(id: "C1", name: "Operator", kind: .text, values: []), formatted] {
            var prepared = Workbook(name: "DOE", sheets: [])
            let templateID = try prepared.addSheet(name: "Template", columns: [column])
            let result = try SessionCommands.execute(command, workbook: prepared, sheetID: templateID)
            XCTAssertNil(result.issue)
            XCTAssertEqual(result.workbook.sheets.count, 2)
            XCTAssertEqual(result.workbook.sheets.first, prepared.sheets.first)
            XCTAssertNotEqual(result.worksheet.id, templateID)
            XCTAssertEqual(result.worksheet.taguchiPlan?.arrayColumns, [1, 2])
        }
    }

    func testInvalidExplicitArrayColumnLeavesWorkbookUntouched() throws {
        var book = Workbook(name: "DOE", sheets: [])
        let id = try book.addSheet(name: "Input")
        for (columns, invalidIndex) in [("1 99 2", "99"), ("0 1 2", "0")] {
            let result = try SessionCommands.execute("OADESIGN 4 2 2;\nCOLUMNS \(columns);\nDESIGN.",
                                                     workbook: book, sheetID: id)
            XCTAssertTrue(result.issue?.contains("Столбец массива Тагути " + invalidIndex) == true, result.issue ?? "")
            XCTAssertTrue(result.issue?.contains("1–3") == true, result.issue ?? "")
            XCTAssertEqual(result.workbook, book)
        }
    }

    func testAllPublishedArraysAreBalancedAndOrthogonal() throws {
        XCTAssertEqual(TaguchiDesign.catalogue.count, 21)
        for profile in TaguchiDesign.catalogue {
            let factors = profile.levels.enumerated().map { index, levels in
                TaguchiDesign.Factor(TaguchiDesign.factorLabel(index), levels: (1...levels).map { .number(Double($0)) })
            }
            let plan = try TaguchiDesign.make(.init(profile: profile, factors: factors))
            XCTAssertEqual(plan.columns.first?.values.count, profile.runs)
            XCTAssertEqual(plan.layout.arrayColumns.count, factors.count)
            XCTAssertEqual(plan.columns.count, profile.levels.count)
            for right in plan.columns.indices {
                let column = plan.columns[right].values
                let levels = profile.levels[right]
                let counts = Dictionary(grouping: column, by: { $0 }).values.map(\.count)
                XCTAssertEqual(counts.count, levels, profile.label)
                XCTAssertEqual(Set(counts), [profile.runs / levels], profile.label)
                for left in 0..<right {
                    let pairs = zip(plan.columns[left].values, column).map { [$0.0, $0.1] }
                    let combinations = profile.levels[left] * levels
                    let counts = Dictionary(grouping: pairs, by: { $0 }).values.map(\.count)
                    XCTAssertEqual(counts.count, combinations, profile.label)
                    XCTAssertEqual(Set(counts), [profile.runs / combinations], profile.label)
                }
            }
        }
    }

    func testCommandSignalRangesMixedColumnOrderAndDummyLevels() throws {
        var book = Workbook(name: "Experiments", sheets: [])
        let id = try book.addSheet(name: "Input")
        let result = try SessionCommands.execute("""
            OADESIGN 4 2 3;
              DESIGN;
              SNAME "Signal";
              SLEVEL 1:5/2.
            """, workbook: book, sheetID: id)
        XCTAssertNil(result.issue)
        XCTAssertEqual(result.worksheet.columns.map(\.name), ["A", "B", "C", "Signal"])
        XCTAssertEqual(result.worksheet.columns[0].values, (Array(repeating: 1.0, count: 6) + Array(repeating: 2.0, count: 6)).map(Cell.number))
        XCTAssertEqual(result.worksheet.columns[3].values, (0..<4).flatMap { _ in [Cell.number(1), .number(3), .number(5)] })
        XCTAssertEqual(result.worksheet.taguchiPlan?.signal, "C4")

        let mixed = try SessionCommands.execute("""
            OADESIGN 18 3 4 2 1;
              COLUMNS 2 3 5 7 1;
              DESIGN;
              LEVELS 1 2 3 "red" "green" "blue" 2.7 2.9 3.4 3.9 4.2 6.8 -1 1.
            """, workbook: book, sheetID: id)
        XCTAssertNil(mixed.issue)
        XCTAssertEqual(mixed.worksheet.columns.map(\.kind), [.numeric, .text, .numeric, .numeric, .numeric])
        XCTAssertEqual(mixed.worksheet.taguchiPlan?.arrayColumns, [2, 3, 5, 7, 1])

        let repeated = try SessionCommands.execute("""
            OADESIGN 16 8 1 2 1;
              DESIGN;
              LEVELS 1 1 2 3 4 5 6 7 0 1.
            """, workbook: book, sheetID: id)
        XCTAssertNil(repeated.issue)
        XCTAssertEqual(repeated.worksheet.columns[0].values.filter { $0 == .number(1) }.count, 4)
        let invalid = try SessionCommands.execute("""
            OADESIGN 8 2 7;
              INTERACTIONS C1 C2;
              DESIGN.
            """, workbook: book, sheetID: id)
        XCTAssertNotNil(invalid.issue)
        XCTAssertEqual(invalid.workbook, book)
    }

    func testQuickGolfBallAddsResponseAndPreservesSource() throws {
        var book = Workbook(name: "Golf Ball", sheets: [])
        let id = try book.addSheet(name: "Input", columns: [
            Column(id: "C1", name: "Existing", kind: .numeric, values: [.number(3)])
        ])
        let factors = [
            QuickDesigns.Factor("Core material", levels: [.text("Polybutadiene"), .text("Polyurethane")], continuous: false),
            .init("Core diameter", levels: [.number(40.6), .number(41.9)], continuous: false),
            .init("Number of dimples", levels: [.number(300), .number(500)], continuous: false),
            .init("Cover thickness", levels: [.number(1.6), .number(2.1)], continuous: false),
            .init("Type of golf club", levels: [.text("Iron"), .text("Driver")], continuous: false)
        ]
        let output = try QuickDesigns.create(.taguchi, factors: factors, response: "Flight distance",
                                             in: book, sourceID: id, taguchiRuns: 8)
        XCTAssertEqual(output.workbook.sheets.first, book.sheets.first)
        let sheet = try XCTUnwrap(output.workbook.sheets.last)
        XCTAssertEqual(sheet.rowCount, 8)
        XCTAssertEqual(sheet.columns.last?.name, "Flight distance")
        XCTAssertEqual(sheet.columns.last?.values, Array(repeating: .missing, count: 8))
        let project = SigmaProject(workbook: output.workbook, runs: [output.report])
        XCTAssertEqual(try SigmaProject.decode(project.encode()), project)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: url) }
        try MinitabProjectWriting.encode(project).write(to: url)
        let reopened = try WorkbookReading.openProject(url)
        XCTAssertEqual(reopened.workbook.sheets.last?.taguchiPlan, sheet.taguchiPlan)
        XCTAssertEqual(reopened.workbook.sheets.last?.columns.map(\.values), sheet.columns.map(\.values))
        XCTAssertTrue(reopened.runs.contains { $0.minitabTables?.contains { $0.rows.count == 8 } == true })
    }

    func testOriginalStaticAndDynamicWorksheets() throws {
        guard let directory = ProcessInfo.processInfo.environment["MINITAB_TAGUCHI_SAMPLES"] else {
            throw XCTSkip("MINITAB_TAGUCHI_SAMPLES is not set")
        }
        let folder = URL(fileURLWithPath: directory)
        let golf = try XCTUnwrap(WorkbookReading.read(folder.appendingPathComponent("GolfBall.MWX")).sheets.first)
        let basil = try XCTUnwrap(WorkbookReading.read(folder.appendingPathComponent("BasilGrowth.MWX")).sheets.first)
        XCTAssertEqual(golf.taguchiPlan?.arrayColumns, [1, 2, 4, 7])
        XCTAssertEqual(golf.taguchiPlan?.interactions, [.init(0, 1)])
        XCTAssertEqual(basil.taguchiPlan?.signalLevels, [3, 5, 7, 9])
        XCTAssertEqual(basil.taguchiPlan?.signal, "C6")

        var book = Workbook(name: "DOE", sheets: [])
        let id = try book.addSheet(name: "Design")
        let staticDesign = try SessionCommands.execute("""
            OADESIGN 8 2 4;
              INTERACTIONS C1 C2;
              DESIGN;
              NAMES "Material" "Diameter" "Dimples" "Thickness";
              LEVELS "Liquid" "Tungsten" 118 156 392 422 0.03 0.06.
            """, workbook: book, sheetID: id)
        XCTAssertNil(staticDesign.issue)
        XCTAssertEqual(staticDesign.worksheet.taguchiPlan, golf.taguchiPlan)
        XCTAssertEqual(staticDesign.worksheet.columns.map(\.values), [
            ["Liquid", "Liquid", "Liquid", "Liquid", "Tungsten", "Tungsten", "Tungsten", "Tungsten"].map(Cell.text),
            [118, 118, 156, 156, 118, 118, 156, 156].map(Cell.number),
            [392, 422, 392, 422, 392, 422, 392, 422].map(Cell.number),
            [0.03, 0.06, 0.06, 0.03, 0.06, 0.03, 0.03, 0.06].map(Cell.number)
        ])
        // The shipped GolfBall worksheet has different measured settings for Thickness than the stock assignment.
        let storedGolf = try SessionCommands.execute("""
            OADESIGN 8 2 4;
              COLUMNS 1 2 4 5;
              DESIGN;
              NAMES "Material" "Diameter" "Dimples" "Thickness";
              LEVELS "Liquid" "Tungsten" 118 156 392 422 0.03 0.06.
            """, workbook: book, sheetID: id)
        XCTAssertNil(storedGolf.issue)
        XCTAssertEqual(storedGolf.worksheet.columns.map(\.values), Array(golf.columns.prefix(4).map(\.values)))

        let dynamicDesign = try SessionCommands.execute("""
            OADESIGN 8 2 5;
              COLUMNS 1 2 4 6 7;
              DESIGN;
              NAMES "Variety" "Light" "Fertilizer" "Water" "Spraying";
              SNAME "Time";
              SLEVEL 3:9/2.
            """, workbook: book, sheetID: id)
        XCTAssertNil(dynamicDesign.issue)
        XCTAssertEqual(dynamicDesign.worksheet.rowCount, 32)
        XCTAssertEqual(dynamicDesign.worksheet.columns.map(\.values), Array(basil.columns.prefix(6).map(\.values)))

        for original in [golf, basil] {
            let output = try MinitabWorksheetWriting.encode(original)
            let reopened = try XCTUnwrap(WorkbookReading.readMinitab(output, isProject: false).sheets.first)
            XCTAssertEqual(reopened.taguchiPlan, original.taguchiPlan)
            XCTAssertEqual(reopened.columns.map(\.values), original.columns.map(\.values))
        }
    }
}
