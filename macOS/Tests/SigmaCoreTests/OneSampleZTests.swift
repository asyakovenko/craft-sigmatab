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
