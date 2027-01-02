import Foundation
import XCTest
@testable import SigmaCore

final class EqualVariancesTests: XCTestCase {
    func testFBoundaryStoresRequestedLevelDecisionInWorksheetAndProject() throws {
        for r in [(3.0).nextDown, 3.0, (3.0).nextUp] {
            let columns = zip(["C1", "C2"], [r, 1]).map { id, x in
                Column(id: id, name: id, kind: .numeric, values: [.number(-x), .number(0), .number(x)])
            }
            let sheet = Worksheet(id: 1, name: "Study", rowCount: 3, columns: columns)
            let command = "VARTEST C1-C2;\nUNSTACKED;\nCONF 80;\nUSEBARTLETT;\nSFPVALUE C3."
            let result = try SessionCommands.execute(command, workbook: Workbook(name: sheet.name, sheets: [sheet]), sheetID: 1)
            XCTAssertNil(result.issue)
            let saved = try SigmaProject.decode(SigmaProject(workbook: result.workbook, runs: result.reports).encode())
            let table = try XCTUnwrap(saved.runs.first?.minitabTables?.first { $0.title == "Критерии равенства дисперсий" })
            let p = try XCTUnwrap(table.rows.first?.last?.number)
            XCTAssertEqual(saved.workbook.sheets.first?.columns.last?.values.first?.number, p)
            XCTAssertEqual(p < 0.2, r > 3)
            if r == 3 { XCTAssertEqual(p, 0.2) }
        }
    }

    func testLeveneCentersGroupMeansBeforeComputingBetweenGroupVariation() throws {
        for (offsets, expected) in [([-1, 1, 2], 0.25957293190510367), ([-1, 5, 9], 0.04010364575159721)] {
            let x = offsets.flatMap { i -> [Double] in
                let t = 1.5 + Double(i) * Double.ulpOfOne
                return [t, -t]
            }
            let y = [1.5, -1.5, 1.5, -1.5, 1.5, -1.5]
            for data in [[x, y], [y, x]] {
                let columns = zip(["C1", "C2"], data).map { id, values in
                    Column(id: id, name: id, kind: .numeric, values: values.map(Cell.number))
                }
                let sheet = Worksheet(id: 1, name: "Study", rowCount: 6, columns: columns)
                let result = try SessionCommands.execute("VARTEST C1-C2;\nUNSTACKED.\nTWOVARIANCES C1 C2.",
                                                         workbook: Workbook(name: sheet.name, sheets: [sheet]), sheetID: 1)
                XCTAssertNil(result.issue)
                XCTAssertEqual(result.reports.count, 2)
                for report in result.reports {
                    let table = try XCTUnwrap(report.minitabTables?.first { $0.headers.last == "p-value" })
                    let value = try XCTUnwrap(table.rows.first { $0.first == .text("Левен") }?.last?.number)
                    XCTAssertEqual(value, expected, accuracy: 1e-12)
                }
            }
        }
    }

    func testThreeGroupsKeepLeveneAndBartlettAfterChangesOfUnits() throws {
        // SciPy 1.18.1 on the unscaled samples, median-centered Levene.
        let data = [[0, -10, -8, 6, -2, 2], [-6, -4, 14, 10, -16, 12], [6, -14, -14, 6, 4, -20]]
        for unit in [1.0, 0x1p-537, 0x1p-560, 0x1p515] {
            let columns = zip(["C1", "C2", "C3"], data).map { id, sample in
                Column(id: id, name: id, kind: .numeric, values: sample.map { .number(Double($0) * unit) })
            }
            let sheet = Worksheet(id: 1, name: "Study", rowCount: 6, columns: columns)
            let result = try SessionCommands.execute("""
                VARTEST C1-C3;
                  UNSTACKED;
                  SLPVALUE C4.
                VARTEST C1-C3;
                  UNSTACKED;
                  USEBARTLETT.
                """, workbook: Workbook(name: sheet.name, sheets: [sheet]), sheetID: 1)
            XCTAssertNil(result.issue)
            guard result.issue == nil else { continue }
            let levene = try XCTUnwrap(result.worksheet.columns.last?.values.first?.number)
            let table = try XCTUnwrap(result.reports.last?.minitabTables?.last { $0.headers.last == "p-value" })
            XCTAssertEqual(levene, 0.016696725389940548, accuracy: 1e-12)
            XCTAssertEqual(try XCTUnwrap(table.rows.first?.last?.number), 0.31064761045262573, accuracy: 1e-12)
        }
    }

    func testBartlettUsesUnroundedGroupSumsAtDecisionBoundary() throws {
        // For three groups, df = 2 and p = exp(-B / 2).
        // Ratios bracket the exact 5% threshold by one binary64 step.
        for (n, ratio, reject) in [(4, 3.6390643810461922, false), (4, 3.6390643810461922.nextUp, true),
                                   (18, 1.6522892933919486, true), (44, 1.3717045618251202, true)] {
            for unit in [1.0, 0x1p-1000, 0x1p-560, 0x1p515, 0x1p980] {
                let columns = [unit, unit, ratio * unit].enumerated().map { i, x in
                    Column(id: "C\(i + 1)", name: "Group \(i + 1)", kind: .numeric,
                           values: (0..<n).map { .number($0.isMultiple(of: 2) ? -x : x) })
                }
                let sheet = Worksheet(id: 1, name: "Study", rowCount: n, columns: columns)
                let result = try SessionCommands.execute("VARTEST C1-C3;\nUNSTACKED;\nUSEBARTLETT;\nSFPVALUE C4.",
                                                         workbook: Workbook(name: sheet.name, sheets: [sheet]), sheetID: 1)
                XCTAssertNil(result.issue)
                let table = try XCTUnwrap(result.reports.last?.minitabTables?.last { $0.headers.last == "p-value" })
                let p = try XCTUnwrap(table.rows.first?.last?.number)
                XCTAssertEqual(result.worksheet.columns.last?.values.first?.number, p)
                XCTAssertEqual(p < 0.05, reject, "ratio=\(ratio), unit=\(unit), p=\(p)")
                XCTAssertEqual(p, 0.05, accuracy: 3e-17)
            }
        }
    }

    func testBartlettKeepsOppositeDecisionsWhenStatisticsRoundToSameValue() throws {
        for (groups, ratio, change) in [(4, 3.594721377516422, 1.0000000000000004),
                                       (5, 3.624932473018638, 1.0000000000000002)] {
            for s in [change, change.nextUp] {
                let columns = (1...groups).map { i in
                    let x = i == groups ? ratio : 1
                    return Column(id: "C\(i)", name: "Group \(i)", kind: .numeric,
                                  values: [-x, i == 1 ? s : x, -x, x].map(Cell.number))
                }
                let sheet = Worksheet(id: 1, name: "Study", rowCount: 4, columns: columns)
                let command = "VARTEST C1-C\(groups);\nUNSTACKED;\nUSEBARTLETT;\nSFPVALUE C\(groups + 1)."
                let result = try SessionCommands.execute(command, workbook: Workbook(name: sheet.name, sheets: [sheet]), sheetID: 1)
                XCTAssertNil(result.issue)
                let tables = try XCTUnwrap(result.reports.last?.minitabTables)
                let alpha = try XCTUnwrap(tables.first { $0.headers.last == "α" }?.rows.first?.last?.number)
                let p = try XCTUnwrap(tables.first { $0.headers.last == "p-value" }?.rows.first?.last?.number)
                XCTAssertEqual(alpha, 0.05)
                XCTAssertEqual(p < alpha, s == change)
                XCTAssertEqual(result.worksheet.columns.last?.values.first?.number, p)
            }
        }
    }

    func testBartlettResolvesOneStepInNearlyEqualSpreads() throws {
        for x in [1.0, 1.0.nextUp] {
            let columns = [1.0, 1.0, x].enumerated().map { i, t in
                Column(id: "C\(i + 1)", name: "Group \(i + 1)", kind: .numeric,
                       values: [-t, t, -t, t, -t, t].map(Cell.number))
            }
            let sheet = Worksheet(id: 1, name: "Study", rowCount: 6, columns: columns)
            let result = try SessionCommands.execute("VARTEST C1-C3;\nUNSTACKED;\nUSEBARTLETT.",
                                                     workbook: Workbook(name: sheet.name, sheets: [sheet]), sheetID: 1)
            XCTAssertNil(result.issue)
            let table = try XCTUnwrap(result.reports.last?.minitabTables?.last { $0.headers.last == "p-value" })
            let statistic = try XCTUnwrap(table.rows.first?[1].number)
            let expected = x == 1 ? 0 : 3.018600402631422e-31
            XCTAssertEqual(statistic, expected, accuracy: expected * 1e-10)
            XCTAssertEqual(table.rows.first?.last?.number, 1)
        }
    }

    func testFBoundaryBartlettUsesSavedAlphaOrPreciseProbabilityWhenHidden() throws {
        let columns = [1.0, 1.0, 3.072052554937579].enumerated().map { i, t in
            Column(id: "C\(i + 1)", name: "Group \(i + 1)", kind: .numeric, values: [-t, t, -t, t].map(Cell.number))
        }
        let sheet = Worksheet(id: 1, name: "Study", rowCount: 4, columns: columns)
        for hidden in [false, true] {
            let onlyTest = hidden ? "NODEFAULT;\nTTEST;\n" : ""
            let command = "VARTEST C1-C3;\nUNSTACKED;\nUSEBARTLETT;\nCONF 90.1;\n\(onlyTest)SFPVALUE C4."
            let result = try SessionCommands.execute(command, workbook: Workbook(name: sheet.name, sheets: [sheet]), sheetID: 1)
            XCTAssertNil(result.issue)
            let saved = try SigmaProject.decode(SigmaProject(workbook: result.workbook, runs: result.reports).encode())
            let run = try XCTUnwrap(saved.runs.first)
            let table = try XCTUnwrap(run.minitabTables?.first { $0.title == "Критерии равенства дисперсий" })
            let p = try XCTUnwrap(table.rows.first?.last?.number)
            XCTAssertEqual(p, 0.09900000000000003)
            let expected = hidden ? AnalysisMetric.reportText(p, precise: true) : "> " + Cell.number(0.099).text
            XCTAssertEqual(run.inferenceDisplayTable(table).rows.first?.last?.text, expected)
            XCTAssertEqual(saved.workbook.sheets.first?.columns.last?.values.first?.number, p)
        }
    }

    func testFractionalConfidenceKeepsTheEnteredSignificanceLevel() throws {
        for (percent, level, ratio, reject) in [(95.2, 0.048, 3.67455649154503, true),
                                                (90.1, 0.099, 3.072052554937579, false)] {
            let columns = [1.0, 1.0, ratio].enumerated().map { i, t in
                Column(id: "C\(i + 1)", name: "Group \(i + 1)", kind: .numeric, values: [-t, t, -t, t].map(Cell.number))
            }
            let sheet = Worksheet(id: 1, name: "Study", rowCount: 4, columns: columns)
            let command = "VARTEST C1-C3;\nUNSTACKED;\nUSEBARTLETT;\nCONF \(percent);\nSFPVALUE C4."
            let result = try SessionCommands.execute(command, workbook: Workbook(name: sheet.name, sheets: [sheet]), sheetID: 1)
            XCTAssertNil(result.issue)
            let tables = try XCTUnwrap(result.reports.last?.minitabTables)
            let alpha = try XCTUnwrap(tables.first { $0.headers.last == "α" }?.rows.first?.last?.number)
            let p = try XCTUnwrap(result.worksheet.columns.last?.values.first?.number)
            XCTAssertEqual(alpha, level)
            XCTAssertEqual(p < alpha, reject)
            let assistant = try SessionCommands.execute("XVARTEST;\nRESPONSE C1 C2 C3;\nALPHA \(level).",
                                                         workbook: Workbook(name: sheet.name, sheets: [sheet]), sheetID: 1)
            XCTAssertNil(assistant.issue)
            let output = try XCTUnwrap(assistant.reports.last?.minitabTables)
            XCTAssertEqual(output.first?.rows.first?.first?.number, level)
            XCTAssertEqual(output.first { $0.headers.last == "α" }?.rows.first?.last?.number, level)
        }
    }

    func testLeveneDecisionAtAdjacentSpreadsAndOddGroupSizes() throws {
        // Upper F tail, median-centred deviations. Each boundary ratio
        // rejects at 5%, the immediately preceding binary64 ratio does not.
        for (groups, odd, boundary) in [(3, false, 1.9594747003939261), (4, false, 1.9332474541852849),
                                        (4, true, 1.8780836956564297), (5, true, 1.9052075722261645)] {
            for ratio in [boundary.nextDown, boundary] {
                let columns = (1...groups).map { i in
                    let t = i == groups ? ratio : 1
                    var values = [-t, t, -2*t, 2*t].map(Cell.number)
                    if odd { values.append(i == 1 ? .number(0) : .missing) }
                    return Column(id: "C\(i)", name: "Group \(i)", kind: .numeric, values: values)
                }
                let sheet = Worksheet(id: 1, name: "Study", rowCount: odd ? 5 : 4, columns: columns)
                let command = "VARTEST C1-C\(groups);\nUNSTACKED;\nSLPVALUE C\(groups + 1)."
                let result = try SessionCommands.execute(command, workbook: Workbook(name: sheet.name, sheets: [sheet]), sheetID: 1)
                XCTAssertNil(result.issue)
                let table = try XCTUnwrap(result.reports.last?.minitabTables?.last { $0.headers.last == "p-value" })
                let p = try XCTUnwrap(table.rows.first { $0.first == .text("Левен") }?.last?.number)
                XCTAssertEqual(result.worksheet.columns.last?.values.first?.number, p)
                XCTAssertEqual(p < 0.05, ratio == boundary)
                XCTAssertEqual(p, 0.05, accuracy: 1e-16)
            }
        }
    }

    func testLeveneDoesNotRoundHalfTheMedianGapIntoEachDistance() throws {
        let u = Double.ulpOfOne
        for scale in [1.0, 0x1p600, 0x1p-600] {
            let columns = [3.0, 2.0].enumerated().map { i, t in
                Column(id: "C\(i + 1)", name: "Group \(i)", kind: .numeric,
                       values: [-1, -1, 1 + t*u, 1 + (t+1)*u].map { .number($0 * scale) })
            }
            let sheet = Worksheet(id: 1, name: "Study", rowCount: 4, columns: columns)
            for confidence in [95, 96.99802547124556] {
                let cmd = "VARTEST C1-C2;\nUNSTACKED;\nCONF \(confidence).\nTWOVARIANCES C1 C2;\nCONF \(confidence)."
                let result = try SessionCommands.execute(cmd, workbook: Workbook(name: sheet.name, sheets: [sheet]), sheetID: 1)
                XCTAssertNil(result.issue)
                XCTAssertEqual(result.reports.count, 2)
                for report in result.reports {
                    let table = try XCTUnwrap(report.minitabTables?.first { $0.headers.last == "p-value" })
                    let row = try XCTUnwrap(table.rows.first { $0.first == .text("Левен") })
                    XCTAssertEqual(try XCTUnwrap(row[1].number), 2, accuracy: 1e-12)
                    XCTAssertEqual(try XCTUnwrap(row[4].number), 0.20703125, accuracy: 1e-13)
                }
            }
        }
    }

    func testLeveneRescalesTinyVariationAroundLargeSharedGap() throws {
        let u = 0x1p-180
        let r = 1.730227962910336
        for t in [r, r.nextUp] {
            let d = t * u
            let columns = [Column(id: "C1", name: "X", kind: .numeric, values: [-u, 0, 1, 1].map(Cell.number)),
                           Column(id: "C2", name: "Y", kind: .numeric, values: [-u-d, -d, 1, 1].map(Cell.number))]
            let sheet = Worksheet(id: 1, name: "Study", rowCount: 4, columns: columns)
            let result = try SessionCommands.execute("VARTEST C1-C2;\nUNSTACKED.\nTWOVARIANCES C1 C2.",
                                                     workbook: Workbook(name: sheet.name, sheets: [sheet]), sheetID: 1)
            XCTAssertNil(result.issue)
            XCTAssertEqual(result.reports.count, 2)
            for report in result.reports {
                let table = try XCTUnwrap(report.minitabTables?.first { $0.headers.last == "p-value" })
                let row = try XCTUnwrap(table.rows.first { $0.first == .text("Левен") })
                let p = try XCTUnwrap(row[4].number)
                XCTAssertEqual(p, 0.05, accuracy: 3e-17)
                XCTAssertEqual(p < 0.05, t == r.nextUp)
            }
        }
    }

    func testLeveneOneSidedAtZero() throws {
        for sign in [-1, 1] {
            let columns = [1, 2].map { i in
                Column(id: "C\(i)", name: "Group \(i)", kind: .numeric, values: [-1.0, 1, -2, 2].map(Cell.number))
            }
            let sheet = Worksheet(id: 1, name: "Study", rowCount: 4, columns: columns)
            let result = try SessionCommands.execute("TWOVARIANCES C1 C2;\nCONF 50;\nALTERNATIVE \(sign).",
                                                     workbook: Workbook(name: sheet.name, sheets: [sheet]), sheetID: 1)
            XCTAssertNil(result.issue)
            let table = try XCTUnwrap(result.reports.first?.minitabTables?.first { $0.headers.last == "p-value" })
            let row = try XCTUnwrap(table.rows.first { $0.first == .text("Левен") })
            XCTAssertEqual(row[1].number, 0)
            XCTAssertEqual(row[4].number, 0.5)
        }
    }

    func testLeveneIntegratesSmallUpperTail() throws {
        for (conf, r, p) in [(99.99, 12.716004136005761, 9.999999999998904e-5),
                             (99.999, 26.65732151969362, 9.999999999954494e-6)] {
            let columns = [Column(id: "C1", name: "X", kind: .numeric, values: [-1.0, 0, 1].map(Cell.number)),
                           Column(id: "C2", name: "Y", kind: .numeric, values: [.number(-r), .number(r), .missing])]
            let sheet = Worksheet(id: 1, name: "Study", rowCount: 3, columns: columns)
            let cmd = "VARTEST C1-C2;\nUNSTACKED;\nCONF \(conf).\nTWOVARIANCES C1 C2;\nCONF \(conf)."
            let result = try SessionCommands.execute(cmd, workbook: Workbook(name: sheet.name, sheets: [sheet]), sheetID: 1)
            XCTAssertNil(result.issue)
            XCTAssertEqual(result.reports.count, 2)
            for report in result.reports {
                let table = try XCTUnwrap(report.minitabTables?.first { $0.headers.last == "p-value" })
                let row = try XCTUnwrap(table.rows.first { $0.first == .text("Левен") })
                XCTAssertEqual(try XCTUnwrap(row[4].number), p, accuracy: p * 1e-13)
            }
        }
    }

    func testPublishedSixGroupsAndNativeGraphs() throws {
        let folder = try samples()
        let workbook = try WorkbookReading.read(folder.appendingPathComponent("RoadConditions.MWX"))
        let sheet = try XCTUnwrap(workbook.sheets.first)
        let result = try SessionCommands.execute("""
            VARTEST C3 C1 C2;
              STDEVS C4;
              SBONFERRONI C5 C6;
              SMCI C7 C8;
              SMPVALUE C9;
              SLPVALUE C10;
              GINTERVAL;
              GINDPLOT;
              GBOXPLOT.
            """, workbook: workbook, sheetID: sheet.id)
        XCTAssertNil(result.issue)
        let report = try XCTUnwrap(result.reports.first)
        let tables = try XCTUnwrap(report.minitabTables)
        XCTAssertEqual(tables[1].rows.count, 6)
        XCTAssertEqual(tables[1].rows[0].prefix(3), [.text("Advanced"), .text("Dirt"), .number(4)])
        XCTAssertEqual(try XCTUnwrap(tables[1].rows[0][4].number), 0.45310401932032135, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(tables[1].rows[0][5].number), 168.5545033959905, accuracy: 1e-8)
        XCTAssertEqual(try XCTUnwrap(tables[2].rows[0][4].number), 0.9430588939226481, accuracy: 1e-7)
        XCTAssertEqual(try XCTUnwrap(tables[2].rows[1][1].number), 0.41818181818181815, accuracy: 1e-12)
        XCTAssertEqual(try XCTUnwrap(tables[2].rows[1][4].number), 0.829951111436235, accuracy: 1e-12)
        XCTAssertEqual(try XCTUnwrap(result.worksheet.columns.first(where: { $0.id == "C7" })?.values.first?.number),
                       4.365107386291259, accuracy: 1e-8)
        XCTAssertEqual(result.worksheet.columns.first(where: { $0.id == "C9" })?.values.first, tables[2].rows[0][4])
        XCTAssertEqual(result.worksheet.columns.first(where: { $0.id == "C9" })?.storedRowCount, 1)
        var project = SigmaProject(workbook: result.workbook, runs: result.reports)
        project.sessionHistory = result.history
        XCTAssertEqual(try SigmaProject.decode(project.encode()).runs.first?.minitabTables, tables)
        let exchange = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: exchange) }
        try MinitabProjectWriting.encode(project).write(to: exchange)
        let reopened = try WorkbookReading.openProject(exchange)
        XCTAssertEqual(reopened.runs.first?.minitabTables, tables)
        XCTAssertEqual(reopened.runs.first?.minitabGraphs?.count, 3)
        XCTAssertEqual(reopened.workbook.minitabHistory, result.history.map(\.text))
    }

    func testNormalTestUsesFForTwoSeparateColumns() throws {
        let columns = [
            Column(id: "C1", name: "A", kind: .numeric, values: [1, 2, 4, 7, 9].map(Cell.number)),
            Column(id: "C2", name: "B", kind: .numeric, values: [2, 3, 4, 4, 6, 11, 14].map(Cell.number))
        ]
        let sheet = Worksheet(id: 1, name: "Samples", rowCount: 7, columns: columns)
        let workbook = Workbook(name: sheet.name, sheets: [sheet])
        let result = try SessionCommands.execute("VARTEST C1 C2;\nUNSTACKED;\nUSEBARTLETT;\nNODEFAULT;\nTTEST.",
                                                 workbook: workbook, sheetID: sheet.id)
        XCTAssertNil(result.issue)
        let table = try XCTUnwrap(result.reports.first?.minitabTables?.first)
        XCTAssertEqual(result.reports.first?.minitabTables?.count, 1)
        XCTAssertEqual(table.rows.first?[0], .text("F-тест"))
        XCTAssertEqual(try XCTUnwrap(table.rows.first?[1].number), 0.5583529411764705, accuracy: 1e-13)
        XCTAssertEqual(try XCTUnwrap(table.rows.first?[4].number), 0.5961190294666638, accuracy: 1e-12)
    }

    func testLegacyUnbalancedProjectAndBartlett() throws {
        let folder = try samples()
        let workbook = try WorkbookReading.read(folder.appendingPathComponent("TEST FOR EQUAL VARIANCES.MPJ"))
        let sheet = try XCTUnwrap(workbook.sheets.first)
        let robust = try SessionCommands.execute("VARTEST C1 C2.", workbook: workbook, sheetID: sheet.id)
        XCTAssertNil(robust.issue)
        let tables = try XCTUnwrap(robust.reports.first?.minitabTables)
        XCTAssertEqual(tables[1].rows.map { $0[1] }, [.number(20), .number(30), .number(15)])
        XCTAssertEqual(try XCTUnwrap(tables[2].rows[0][4].number), 3.4173439134033146e-7, accuracy: 1e-12)
        let normal = try SessionCommands.execute("VARTEST C1 C2;\nUSEBARTLETT;\nSFPVALUE C3.",
                                                  workbook: workbook, sheetID: sheet.id)
        XCTAssertNil(normal.issue)
        let stats = try XCTUnwrap(normal.reports.first?.minitabTables?[2].rows.first)
        XCTAssertEqual(try XCTUnwrap(stats[1].number), 34.092042081936434, accuracy: 1e-11)
        XCTAssertEqual(try XCTUnwrap(stats[4].number), 3.953731051091344e-8, accuracy: 1e-16)
        XCTAssertEqual(normal.worksheet.columns.first(where: { $0.id == "C3" })?.values.first, stats[4])
    }

    private func samples() throws -> URL {
        guard let path = ProcessInfo.processInfo.environment["MINITAB_EQUAL_VARIANCE_SAMPLES"] else {
            throw XCTSkip("MINITAB_EQUAL_VARIANCE_SAMPLES is not set")
        }
        return URL(fileURLWithPath: path, isDirectory: true)
    }
}
