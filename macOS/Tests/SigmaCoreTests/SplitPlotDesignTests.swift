import XCTest
@testable import SigmaCore

final class SplitPlotDesignTests: XCTestCase {
    func testAnalysisRespectsStoredDesignAndRejectsBlocks() throws {
        var book = Workbook(name: "DOE", sheets: [])
        let id = try book.addSheet(name: "Original")
        let command = "SPFA;\nRESPONSE C8;\nFACTOR C6-C7;\nHTCHANGE C6;\nWPID C5;\nTERMS C6 C7 C6*C7."
        for blocked in [false, true] {
            let option = blocked ? "RBLOCK;\n" : ""
            let plan = try SessionCommands.execute("SPDESIGN 2 1;\nWREPLICATES 2;\n\(option)DESIGN.",
                                                   workbook: book, sheetID: id)
            XCTAssertNil(plan.issue)
            var sheet = plan.worksheet
            sheet.columns.append(Column(id: "C8", name: "Strength", kind: .numeric,
                                        values: [10.0, 14, 20, 27, 12, 15, 23, 29].map(Cell.number)))
            let input = Workbook(name: "Design", sheets: [sheet])
            let result = try SessionCommands.execute(command, workbook: input, sheetID: sheet.id)
            if blocked {
                XCTAssertTrue(result.issue?.contains("блок") == true, result.issue ?? "")
                XCTAssertEqual(result.worksheet, sheet)
            } else {
                XCTAssertNil(result.issue)
                for (old, new) in [("HTCHANGE C6", "HTCHANGE C7"), ("WPID C5", "WPID C1"),
                                   ("C8", "C2"), ("C6*C7", "C6*C6"), ("C8;", "C8;\nCOVARIATE C2;")] {
                    let bad = try SessionCommands.execute(command.replacingOccurrences(of: old, with: new),
                                                          workbook: input, sheetID: sheet.id)
                    XCTAssertNotNil(bad.issue)
                    XCTAssertEqual(bad.worksheet, sheet)
                }
            }
        }
    }

    func testQuickDesignStrengthAndRoundTrip() throws {
        var workbook = Workbook(name: "Strength", sheets: [])
        let sourceID = try workbook.addSheet(name: "Original", columns: [
            Column(id: "C1", name: "Input", kind: .numeric, values: [.number(8)])
        ])
        let factors: [QuickDesigns.Factor] = [
            .init("Additive percentage", levels: [.number(2), .number(5)], continuous: true),
            .init("Temperature", levels: [.number(350), .number(550)], continuous: true, hardToChange: true),
            .init("Agitation rate", levels: [.number(100), .number(200)], continuous: true),
            .init("Processing time", levels: [.number(10), .number(40)], continuous: true)
        ]
        let output = try QuickDesigns.create(.splitPlot, factors: factors, response: "Strength", replicates: 2,
                                             in: workbook, sourceID: sourceID, randomize: false)
        XCTAssertEqual(output.workbook.sheets.first, workbook.sheets.first)
        let sheet = try XCTUnwrap(output.workbook.sheets.last)
        XCTAssertEqual(sheet.rowCount, 32)
        XCTAssertEqual(sheet.columns.map(\.name), ["StdOrder", "RunOrder", "CenterPt", "Blocks", "WholePlots",
                                                    "Temperature", "Additive percentage", "Agitation rate", "Processing time", "Strength"])
        XCTAssertEqual(sheet.columns.last?.values, Array(repeating: .missing, count: 32))
        let layout = try XCTUnwrap(sheet.factorialLayout?.splitPlot)
        XCTAssertEqual(layout.hardToChange, ["C6"])
        XCTAssertEqual(layout.wholePlots, "C5")
        for plot in 0..<4 {
            let rows = (plot * 8)..<((plot + 1) * 8)
            XCTAssertEqual(Set(rows.map { sheet.columns[4].values[$0] }), [.number(Double(plot + 1))])
            XCTAssertEqual(Set(rows.map { sheet.columns[5].values[$0] }), [.number(plot.isMultiple(of: 2) ? 350 : 550)])
            let combinations = Set(rows.map { row in (6...8).map { sheet.columns[$0].values[row] } })
            XCTAssertEqual(combinations.count, 8)
        }
        let project = SigmaProject(workbook: output.workbook, runs: [output.report])
        XCTAssertEqual(try SigmaProject.decode(project.encode()), project)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: url) }
        try MinitabProjectWriting.encode(project).write(to: url)
        let reopened = try WorkbookReading.openProject(url)
        XCTAssertEqual(reopened.workbook.sheets.last?.factorialLayout, sheet.factorialLayout)
        XCTAssertEqual(reopened.workbook.sheets.last?.columns.map(\.values), sheet.columns.map(\.values))
        let restored = try XCTUnwrap(reopened.workbook.sheets.last)
        let ordinary = try SessionCommands.execute("""
            FFACTORIAL;
              RESPONSE C10;
              FACTOR C6-C9.
            """, workbook: reopened.workbook, sheetID: restored.id)
        XCTAssertTrue(ordinary.issue?.contains("отдельной ошибкой целых участков") == true, ordinary.issue ?? "")
    }

    func testFractionalDesignCommandAndAliasStructure() throws {
        var workbook = Workbook(name: "DOE", sheets: [])
        let id = try workbook.addSheet(name: "Design")
        let command = """
            SPDESIGN 5 1;
              PLOTS 4 4;
              WREPLICATES 2;
              SREPLICATES 2;
              RBLOCK;
              RANDOMIZE 133;
              DESIGN;
                NAMES "Habitat" "Density" "Moisture" "Treatment" "Time";
              BRIEF 4.
            """
        let result = try SessionCommands.execute(command, workbook: workbook, sheetID: id)
        XCTAssertNil(result.issue)
        guard result.issue == nil else { return }
        XCTAssertEqual(result.worksheet.rowCount, 64)
        let report = try XCTUnwrap(result.reports.first?.twoLevelFactorial)
        XCTAssertEqual(report.generators, ["E = ABC"])
        XCTAssertEqual(report.wholePlotGenerators, ["A", "DE"])
        XCTAssertEqual(report.wholePlotAliases, ["DE", "ADE", "BCD", "ABCD"])
        XCTAssertEqual(report.definingRelation, ["I", "+ ABCE"])
        XCTAssertTrue(report.aliases.contains("A + BCE"))
        let columns = result.worksheet.columns
        let order = columns[0].values.compactMap(\.number)
        XCTAssertEqual(order.sorted(), (1...64).map(Double.init))
        XCTAssertNotEqual(order, order.sorted())
        for start in stride(from: 0, to: 64, by: 8) {
            let rows = start..<(start + 8)
            XCTAssertEqual(Set(rows.map { columns[4].values[$0] }).count, 1)
            XCTAssertEqual(Set(rows.map { columns[5].values[$0] }).count, 1)
            let design = rows.map { row in columns[5...9].map { $0.values[row].number! } }
            XCTAssertTrue(design.allSatisfy { $0[0] * $0[1] * $0[2] == $0[4] })
            XCTAssertEqual(Set(design.map { $0[3] * $0[4] }).count, 1)
            XCTAssertEqual(Set(design).count, 4)
        }
        XCTAssertEqual(Set(columns[3].values), [.number(1), .number(2)])
        let repeatDesign = try SessionCommands.execute(command, workbook: workbook, sheetID: id)
        XCTAssertEqual(repeatDesign.worksheet.columns, columns)
        let invalid = try SessionCommands.execute("""
            SPDESIGN 5 1;
              PLOTS 8 2;
              DESIGN.
            """, workbook: workbook, sheetID: id)
        XCTAssertTrue(invalid.issue?.contains("из каталога split-plot") == true, invalid.issue ?? "")
        XCTAssertEqual(invalid.workbook, workbook)
    }

    func testAllWindowsCatalogueEntriesAndFractions() throws {
        var checked = 0
        for count in 2...7 {
            let factors = TwoLevelFactorial.letters.prefix(count).map { TwoLevelFactorial.Factor($0) }
            for hard in 1...min(count - 1, 3) {
                for profile in SplitPlotDesign.profiles(factors: count, hardToChange: hard) {
                    checked += 1
                    var options = SplitPlotDesign.Options(factors: factors, hardToChange: hard)
                    options.wholePlots = profile.wholePlots
                    options.subplots = profile.subplots
                    var corners = Set<[Cell]>()
                    for fraction in 1...profile.fractions {
                        if profile.fractions > 1 { options.fraction = fraction }
                        let plan = try SplitPlotDesign.make(options)
                        XCTAssertEqual(plan.totalWholePlots, profile.wholePlots)
                        XCTAssertEqual(plan.runsPerWholePlot, profile.subplots)
                        XCTAssertEqual(plan.columns[0].values.count, (1 << count) / profile.fractions)
                        for row in 0..<plan.baseRuns {
                            XCTAssertTrue(corners.insert(plan.columns.dropFirst(5).map { $0.values[row] }).inserted)
                        }
                    }
                    XCTAssertEqual(corners.count, 1 << count)
                }
            }
        }
        XCTAssertEqual(checked, 51)
    }
}
