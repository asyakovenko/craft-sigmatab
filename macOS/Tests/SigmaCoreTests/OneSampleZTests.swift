import Foundation
import XCTest
@testable import SigmaCore

final class OneSampleZTests: XCTestCase {
    func testPublishedFatContentWithStorageAndNativeGraphs() throws {
        guard let folder = ProcessInfo.processInfo.environment["MINITAB_ONE_Z_SAMPLES"] else {
            throw XCTSkip("MINITAB_ONE_Z_SAMPLES is not set")
        }
        let source = URL(fileURLWithPath: folder).appendingPathComponent("FatContent.MWX")
        let bytes = try Data(contentsOf: source)
        let workbook = try WorkbookReading.read(source)
        let sheet = try XCTUnwrap(workbook.sheets.first)
        let command = """
            ONEZ 'Percent Fat';
              SIGMA 2.6;
              TEST 15;
              GHISTOGRAM;
              GINDPLOT;
              GBOXPLOT;
              SPVALUE C3;
              SCONF C4 C5.
            """
        let run = try SessionCommands.execute(command, workbook: workbook, sheetID: sheet.id)
        XCTAssertNil(run.issue)
        let report = try XCTUnwrap(run.reports.first)
        XCTAssertEqual(report.worksheetRevision, run.worksheet.dataRevision)
        let tables = try XCTUnwrap(report.minitabTables)
        let row = tables[0].rows[0]
        XCTAssertEqual(row[0], .number(20))
        XCTAssertEqual(try XCTUnwrap(row[1].number), 16.46, accuracy: 1e-12)
        XCTAssertEqual(try XCTUnwrap(row[2].number), 2.258178119868455, accuracy: 1e-12)
        XCTAssertEqual(try XCTUnwrap(row[3].number), 0.5813776741499453, accuracy: 1e-12)
        XCTAssertEqual(try XCTUnwrap(row[4].number), 15.320520697250444, accuracy: 1e-12)
        XCTAssertEqual(try XCTUnwrap(row[5].number), 17.599479302749558, accuracy: 1e-12)
        XCTAssertEqual(try XCTUnwrap(tables[1].rows[0][0].number), 2.5112763439613035, accuracy: 1e-12)
        XCTAssertEqual(try XCTUnwrap(tables[1].rows[0][1].number), 0.01202954863807425, accuracy: 1e-12)
        XCTAssertEqual(run.worksheet.columns.suffix(3).map { $0.values.first },
                       [tables[1].rows[0][1], row[4], row[5]])
        let plots = try XCTUnwrap(report.tTestPlots)
        XCTAssertEqual(plots.kinds, [.histogram, .individual, .boxplot])
        XCTAssertEqual(plots.reference, 15)
        XCTAssertEqual(plots.samples[0].lower, row[4].number)
        XCTAssertEqual(plots.samples[0].upper, row[5].number)
        var project = SigmaProject(workbook: run.workbook, runs: run.reports)
        project.sessionHistory = run.history
        XCTAssertEqual(try SigmaProject.decode(project.encode()).runs.first?.tTestPlots, plots)
        let mpx = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".MPX")
        defer { try? FileManager.default.removeItem(at: mpx) }
        try MinitabProjectWriting.encode(project).write(to: mpx)
        let reopened = try WorkbookReading.openProject(mpx)
        XCTAssertEqual(reopened.runs.first?.tTestPlots, plots)
        XCTAssertEqual(reopened.runs.first?.inputs, report.inputs)
        XCTAssertEqual(reopened.runs.first?.parameters, report.parameters)
        let native = try XCTUnwrap(reopened.runs.first?.minitabGraphCommand)
        XCTAssertEqual(native.members.keys.filter { $0.hasSuffix("/figure.json") }.count, 3)
        XCTAssertEqual(reopened.workbook.minitabHistory, run.history.map(\.text))
        XCTAssertEqual(try Data(contentsOf: source), bytes)
    }

    func testSummaryOneSidedAndRequiredSigma() throws {
        let sheet = Worksheet(id: 1, name: "Summary", rowCount: 0, columns: [])
        let workbook = Workbook(name: sheet.name, sheets: [sheet])
        let result = try SessionCommands.execute(
            "ONEZ 4 5;\nSIGMA 1;\nTEST 6;\nCONFIDENCE 90;\nALTERNATIVE -1;\nGBOXPLOT;\nSCONF C1 C2.",
            workbook: workbook, sheetID: sheet.id)
        XCTAssertNil(result.issue)
        let run = try XCTUnwrap(result.reports.first)
        XCTAssertNil(run.tTestPlots)
        let tables = try XCTUnwrap(run.minitabTables)
        XCTAssertEqual(tables[0].rows[0][2], .missing)
        XCTAssertEqual(result.worksheet.columns.first?.values.first, .missing)
        XCTAssertEqual(try XCTUnwrap(result.worksheet.columns.last?.values.first?.number), 5.6407757827723, accuracy: 1e-12)
        XCTAssertEqual(try XCTUnwrap(tables[1].rows[0][1].number), 0.022750131948179198, accuracy: 1e-12)
        let bad = try SessionCommands.execute("ONEZ 4 5;\nSPVALUE C1.", workbook: workbook, sheetID: sheet.id)
        XCTAssertNotNil(bad.issue)
        XCTAssertTrue(bad.worksheet.columns.isEmpty)
    }

    func testOneZMPXKeepsInputsAndSettingsAfterSheetChanges() throws {
        let sheet = Worksheet(id: 1, name: "Study", rowCount: 3, columns: [
            Column(id: "C1", name: "Initial", kind: .numeric, values: [.number(1), .missing, .number(5)])
        ])
        let result = try SessionCommands.execute("""
            ONEZ C1;
              SIGMA 2;
              TEST 1;
              CONFIDENCE 99;
              ALTERNATIVE 1.
            ONEZ 4 5;
              SIGMA 3.
            """, workbook: Workbook(name: "Book", sheets: [sheet]), sheetID: 1)
        XCTAssertNil(result.issue)
        XCTAssertEqual(result.reports.count, 2)
        var project = SigmaProject(workbook: result.workbook, runs: result.reports)
        let report = try XCTUnwrap(result.reports.first)
        let settings = try XCTUnwrap(OneSampleZ.exportSettings(report))
        let tables = try XCTUnwrap(report.minitabTables)
        XCTAssertNil(OneSampleZ.savedDetails(in: tables))
        XCTAssertNil(OneSampleZ.savedDetails(in: tables + [settings, settings]))
        XCTAssertNil(OneSampleZ.savedDetails(in: [tables[0], settings]))
        let damaged = MinitabProjectTable(section: settings.section, title: settings.title, headers: settings.headers,
                                          rows: [[]] + settings.rows.dropFirst())
        XCTAssertNil(OneSampleZ.savedDetails(in: tables + [damaged]))
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: url) }
        for pass in 0...2 {
            if pass == 1 {
                project.workbook.sheets[0].columns[0].name = "Updated"
                project.workbook.sheets[0].columns[0].values[0] = .number(1000)
                project.workbook.sheets[0].dataRevision = UUID()
            }
            let historical = project.runs.map { project.isOutdated($0) }
            try MinitabProjectWriting.encode(project).write(to: url)
            project = try WorkbookReading.openProject(url)
            XCTAssertEqual(project.runs.map(\.title), result.reports.map(\.title))
            XCTAssertEqual(project.runs.map(\.inputs), result.reports.map(\.inputs))
            XCTAssertEqual(project.runs.map(\.parameters), result.reports.map(\.parameters))
            XCTAssertEqual(project.runs.map(\.minitabTables), result.reports.map(\.minitabTables))
            XCTAssertEqual(project.runs.map { project.isOutdated($0) }, historical)
        }
    }

    func testOneZAndCenterPreserveSampleDeviationAfterChangesOfUnits() throws {
        for unit in [1.0, 0x1p-537, 0x1p-560, 0x1p515] {
            let column = Column(id: "C1", name: "X", kind: .numeric,
                                values: [.number(0), .number(unit), .missing, .number(2 * unit),
                                         .number(3 * unit), .number(4 * unit)])
            let sheet = Worksheet(id: 1, name: "Raw", rowCount: column.values.count, columns: [column])
            let book = Workbook(name: "Book", sheets: [sheet])
            let output = try SessionCommands.execute("""
                ONEZ C1;
                  SIGMA \(2 * unit);
                  TEST \(unit);
                  SPVALUE C2.
                CENTER C1 C3.
                """, workbook: book, sheetID: 1)
            XCTAssertNil(output.issue)
            guard output.issue == nil else { continue }
            let project = SigmaProject(workbook: output.workbook, runs: output.reports)
            let saved = try SigmaProject.decode(project.encode())
            XCTAssertEqual(saved, project)
            let tables = try XCTUnwrap(saved.runs.first?.minitabTables)
            let deviation = sqrt(2.5)
            XCTAssertEqual(try XCTUnwrap(tables[0].rows[0][2].number) / unit, deviation, accuracy: 1e-14)
            // The test uses known sigma = 2 units, not the sample deviation.
            XCTAssertEqual(try XCTUnwrap(tables[1].rows[0][0].number), sqrt(5.0) / 2, accuracy: 1e-14)
            let columns = saved.workbook.sheets[0].columns
            XCTAssertEqual(columns.count, 3)
            guard columns.count == 3 else { continue }
            XCTAssertEqual(columns.first, column)
            XCTAssertEqual(try XCTUnwrap(columns[1].values[0].number), 0.2635524772829727, accuracy: 1e-14)
            let centered = columns[2].sampleNumbers
            XCTAssertEqual(centered.count, column.values.count)
            guard centered.count == column.values.count else { continue }
            XCTAssertNil(centered[2])
            for (i, x) in column.sampleNumbers.enumerated() {
                if let x {
                    XCTAssertEqual(try XCTUnwrap(centered[i]), (x / unit - 2) / deviation, accuracy: 1e-14)
                }
            }
        }
    }

    func testOneZRetainsDecisionWhenDifferenceAndMarginOverflow() throws {
        for unit in [1.0, 0x1p1020] {
            for sign in [1.0, -1.0] {
                let sheet = Worksheet(id: 1, name: "Input", rowCount: 1, columns: [])
                let result = try SessionCommands.execute("""
                    ONEZ 1 \(sign * 6 * unit);
                    SIGMA \(10 * unit);
                    TEST \(-sign * 10 * unit);
                    ALTERNATIVE \(Int(sign));
                    SPVALUE C1.
                    """, workbook: Workbook(name: "Book", sheets: [sheet]), sheetID: 1)
                XCTAssertNil(result.issue)
                let tables = try XCTUnwrap(result.reports.first?.minitabTables)
                let row = tables[1].rows[0]
                XCTAssertEqual(try XCTUnwrap(row[0].number), sign * 1.6, accuracy: 1e-14)
                XCTAssertEqual(try XCTUnwrap(row[1].number), 0.054799291699557974, accuracy: 1e-14)
                XCTAssertEqual(result.worksheet.columns.first?.values.first, row[1])
                let limit = try XCTUnwrap(tables[0].rows[0][sign == 1 ? 4 : 5].number)
                XCTAssertEqual(limit / unit, -sign * 10.44853626951473, accuracy: 1e-12)
            }
        }
    }

    func testOneZDoesNotStoreAZeroWhenTheStatisticIsOutOfRange() throws {
        let options = OneSampleZ.Options(sigma: 0.25, confidence: 0.95, alternative: .twoSided, hypothesis: 0)
        XCTAssertThrowsError(try OneSampleZ.estimate(count: 1, mean: Double.greatestFiniteMagnitude,
                                                    stdev: nil, options: options))
    }

    func testQuantilesAdjacentToTheMedianRetainTheirScale() {
        for p in [Double(0.5).nextDown, Double(0.5).nextUp] {
            let slope = sqrt(2 * Double.pi)
            XCTAssertEqual(Statistics.normalQuantile(p) / (p - 0.5), slope, accuracy: 1e-14)
        }
    }

    func testOneZQuantileSeparatesFiniteAndOverflowingLimits() throws {
        let u = 0x1p1020
        for sign in [1.0, -1.0] {
            func fit(_ sigma: Double, _ confidence: Double) throws -> OneSampleZ.Result {
                let options = OneSampleZ.Options(sigma: sigma * u, confidence: confidence,
                    alternative: sign > 0 ? .greater : .less, hypothesis: -10 * sign * u)
                return try OneSampleZ.estimate(count: 1, mean: 6 * sign * u, stdev: nil, options: options)
            }
            // Independent high-precision CDF inversion puts the endpoints just outside
            // and just inside the finite range, respectively.
            XCTAssertThrowsError(try fit(13.375050302058948, 0.95))
            let result = try fit(9.456883145247822, 0.99)
            let limit = try XCTUnwrap(sign > 0 ? result.lower : result.upper)
            XCTAssertEqual(limit / u, -sign * 15.99999999999993, accuracy: 1e-14)
            let ordinary = try fit(10, 0.90)
            XCTAssertEqual(try XCTUnwrap(ordinary.p), 0.054799291699557974, accuracy: 1e-14)
        }
    }

    func testOneZRetainsSmallMeanDifferenceAtLargeOffsets() throws {
        for offset in [0.0, 1e16] {
            let values: [Cell] = [.number(offset), .missing, .number(offset), .number(offset + 2)]
            let column = Column(id: "C1", name: "X", kind: .numeric, values: values)
            let sheet = Worksheet(id: 1, name: "Raw", rowCount: values.count, columns: [column])
            let workbook = Workbook(name: "Book", sheets: [sheet])
            let command = "ONEZ C1;\nSIGMA 1;\nTEST \(Int(offset));\nSPVALUE C2."
            let run = try SessionCommands.execute(command, workbook: workbook, sheetID: 1)
            XCTAssertNil(run.issue)
            let tables = try XCTUnwrap(run.reports.first?.minitabTables)
            XCTAssertEqual(try XCTUnwrap(tables[0].rows[0][2].number), 2 / sqrt(3.0), accuracy: 1e-14)
            XCTAssertEqual(try XCTUnwrap(tables[1].rows[0][0].number), 2 / sqrt(3.0), accuracy: 1e-14)
            XCTAssertEqual(try XCTUnwrap(tables[1].rows[0][1].number), 0.24821307898992362, accuracy: 1e-14)
            XCTAssertEqual(run.worksheet.columns.last?.values.first, tables[1].rows[0][1])
        }
    }

    func testMultipleColumnsAndSingletonGraphWithoutHypothesis() throws {
        let sheet = Worksheet(id: 1, name: "Raw", rowCount: 3, columns: [
            Column(id: "C1", name: "Sample A", kind: .numeric, values: [.number(2), .missing, .number(4)]),
            Column(id: "C2", name: "Sample B", kind: .numeric, values: [.number(9), .missing, .missing])
        ])
        let run = try SessionCommands.execute("ONEZ C1-C2;\nSIGMA 2;\nGBOXPLOT;\nSCONF C3 C4.",
                                              workbook: Workbook(name: sheet.name, sheets: [sheet]), sheetID: sheet.id)
        XCTAssertNil(run.issue)
        XCTAssertEqual(run.reports.count, 2)
        let singleton = try XCTUnwrap(run.reports.last)
        XCTAssertEqual(singleton.minitabTables?.count, 1)
        XCTAssertEqual(singleton.minitabTables?.first?.rows[0][0], .number(1))
        XCTAssertEqual(singleton.minitabTables?.first?.rows[0][3], .number(2))
        XCTAssertEqual(singleton.tTestPlots?.samples[0].values, [9])
        XCTAssertEqual(singleton.tTestPlots?.samples[0].box?.median, 9)
        XCTAssertNil(singleton.tTestPlots?.reference)
        XCTAssertEqual(run.worksheet.columns[2].values.compactMap(\.number).count, 2)
    }
}
