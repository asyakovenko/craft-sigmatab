import XCTest
@testable import SigmaCore

final class ResamplingTests: XCTestCase {
    func testSeededResamplingMatchesPublishedMinitabExamples() throws {
        let sheet = Worksheet(id: 0, name: "Antacid", rowCount: 16, columns: [
            Column(id: "C1", name: "Time", kind: .numeric, values: [
                10.9, 15, 11.9, 8.8, 8.2, 14.8, 9.2, 8.8, 16, 15.2, 15.9, 9.2, 9.2, 7.7, 8, 12.5
            ].map(Cell.number))
        ])
        let workbook = Workbook(name: sheet.name, sheets: [sheet])
        let result = try SessionCommands.execute("""
            BTFT C1 1000;
              MEAN;
              BASE 1;
              SSAMPLE C2.
            RNMN C1 1000 12;
              ALTERNATIVE -1;
              BASE 1;
              SMEAN C3.
            BTPR 124 200 1000;
              BASE 1;
              SSAMPLE C4.
            RNPR 124 200 1000 0.5;
              ALTERNATIVE 1;
              BASE 1;
              SPROPORTION C5.
            """, workbook: workbook, sheetID: sheet.id)
        XCTAssertNil(result.issue)
        XCTAssertEqual(result.reports.count, 4)
        guard result.reports.count == 4 else { return }
        let expected = [11.30951875, 11.97826875, 0.619255, 0.49942]
        for (offset, expectedAverage) in expected.enumerated() {
            let stored = try XCTUnwrap(result.worksheet.columns.first(where: { $0.id == "C\(offset + 2)" }))
            let values = stored.values.compactMap(\.number)
            XCTAssertEqual(values.count, 1000)
            XCTAssertEqual(values.reduce(0, +) / 1000, expectedAverage, accuracy: 1e-10)
        }
        func metric(_ report: Int, _ title: String) throws -> Double {
            try XCTUnwrap(result.reports[report].metrics.first(where: { $0.name == title })?.value)
        }
        XCTAssertEqual(try metric(0, "Нижняя граница ДИ"), 9.85625, accuracy: 1e-9)
        XCTAssertEqual(try metric(0, "Верхняя граница ДИ"), 12.85625, accuracy: 1e-9)
        XCTAssertEqual(try metric(1, "p-value"), 0.199, accuracy: 1e-14)
        XCTAssertEqual(try metric(2, "Нижняя граница ДИ"), 0.555, accuracy: 1e-14)
        XCTAssertEqual(try metric(3, "p-value"), 0.002, accuracy: 1e-14)
    }

    func testTwoSampleResultsRespectGroupsAndSurviveSaving() throws {
        guard let folder = ProcessInfo.processInfo.environment["MINITAB_SAMPLES"] else {
            throw XCTSkip("MINITAB_SAMPLES is not set")
        }
        let file = URL(fileURLWithPath: folder).appendingPathComponent("HospitalComparison.MWX")
        let workbook = try WorkbookReading.read(file)
        let sheet = try XCTUnwrap(workbook.sheets.first)
        let result = try SessionCommands.execute("""
            BTTM 'Rating' 'Hospital' 1000;
              BASE 1;
              SDIFFERENCES C3.
            RNTM 'Rating' 'Hospital' 1000;
              BASE 1;
              SDIFFERENCES C4.
            """, workbook: workbook, sheetID: sheet.id)
        XCTAssertNil(result.issue)
        XCTAssertEqual(result.reports.count, 2)
        let boot = try XCTUnwrap(result.reports.first)
        let permuted = try XCTUnwrap(result.reports.last)
        func metric(_ report: AnalysisRun, _ name: String) throws -> Double {
            try XCTUnwrap(report.metrics.first { $0.name == name }?.value)
        }
        XCTAssertEqual(try metric(boot, "Разность средних"), 21, accuracy: 1e-10)
        XCTAssertEqual(try metric(boot, "Среднее повторов"), 20.96, accuracy: 1e-10)
        XCTAssertEqual(try metric(boot, "Нижняя граница ДИ"), 14.4, accuracy: 1e-10)
        XCTAssertEqual(try metric(boot, "Верхняя граница ДИ"), 27.6, accuracy: 1e-10)
        XCTAssertEqual(try metric(permuted, "Среднее повторов"), -0.1853, accuracy: 1e-10)
        XCTAssertEqual(try metric(permuted, "Стандартное отклонение повторов"), 4.7278331523348323, accuracy: 1e-10)
        XCTAssertEqual(permuted.minitabTables?.last?.rows.first?.last, .text("< " + Cell.number(0.002).text))
        XCTAssertEqual(permuted.histogram.map(\.count).reduce(0, +), 1000)
        var saved = SigmaProject(workbook: result.workbook, runs: result.reports)
        saved.sessionHistory = result.history
        let reopened = try SigmaProject.decode(saved.encode())
        XCTAssertEqual(reopened.runs, saved.runs)
        let exchange = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: exchange) }
        try MinitabProjectWriting.encode(saved).write(to: exchange)
        let imported = try WorkbookReading.openProject(exchange)
        XCTAssertEqual(imported.workbook.sheets.first?.columns.first(where: { $0.id == "C3" })?.values,
                       result.worksheet.columns.first(where: { $0.id == "C3" })?.values)
        XCTAssertEqual(imported.runs.count, 2)
    }

    func testSingleDrawChartsAndInvalidCommandAreAtomic() throws {
        let sheet = Worksheet(id: 0, name: "Samples", rowCount: 4, columns: [
            Column(id: "C1", name: "Group A", kind: .numeric, values: [1, 3, 6, 8].map(Cell.number)),
            Column(id: "C2", name: "Group B", kind: .numeric, values: [2, 4, 5, 7].map(Cell.number)),
            Column(id: "C3", name: "Status", kind: .text, values: [.text("yes"), .text("no"), .missing, .text("no")])
        ])
        let workbook = Workbook(name: sheet.name, sheets: [sheet])
        let result = try SessionCommands.execute("""
            BTTM C1 C2 1;
              UNSTACKED;
              BASE 1;
              GINDIVIDUAL.
            RNPR C3 1 0.4;
              EVENT 'yes';
              BASE 1;
              GBARCHART.
            """, workbook: workbook, sheetID: 0)
        XCTAssertNil(result.issue)
        let chart = try XCTUnwrap(result.reports.first?.minitabGraphs?.first?.individualValuePlots?.first)
        XCTAssertEqual(chart.panels.first?.groups.map(\.values.count), [4, 4, 4, 4])
        let bars = try XCTUnwrap(result.reports.last?.minitabGraphs?.first?.bars)
        XCTAssertEqual(try XCTUnwrap(bars.values[0][0]), 1.0 / 3, accuracy: 1e-14)
        let saved = SigmaProject(workbook: result.workbook, runs: result.reports)
        let exchange = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: exchange) }
        try MinitabProjectWriting.encode(saved).write(to: exchange)
        let reopened = try WorkbookReading.openProject(exchange)
        let grid = try XCTUnwrap(reopened.runs.first?.minitabGraphs?.flatMap { $0.individualValuePlots ?? [] }.first)
        XCTAssertEqual(grid.panels.first?.groups.map(\.values), chart.panels.first?.groups.map(\.values))
        XCTAssertEqual(reopened.runs.last?.minitabGraphs?.compactMap(\.bars).first?.values, bars.values)
        let invalid = try SessionCommands.execute("BTFT C1 1;\nGHISTOGRAM;\nSSAMPLE C8.", workbook: result.workbook,
                                                  sheetID: 0, initialRandomState: result.randomState)
        XCTAssertNotNil(invalid.issue)
        XCTAssertEqual(invalid.randomState, result.randomState)
        XCTAssertEqual(invalid.workbook, result.workbook)
        XCTAssertTrue(invalid.reports.isEmpty)
    }
}
