import XCTest
@testable import SigmaCore

final class DoubleExponentialTests: XCTestCase {
    func testPublishedWorksheetWithManualWeightsAndEightStoredOutputs() throws {
        let directory = ProcessInfo.processInfo.environment["MINITAB_DES_SAMPLES"]
            ?? NSHomeDirectory() + "/Documents/REA/Minitab-22/20261125-analysis-components/double-exponential-smoothing"
        let url = URL(fileURLWithPath: directory).appendingPathComponent("ComputerSales.MWX")
        guard FileManager.default.fileExists(atPath: url.path) else { throw XCTSkip("Provide ComputerSales.MWX.") }
        let workbook = try WorkbookReading.read(url)
        let run = try execute("""
            DES 'Computer Sales';
              WEIGHTS .6 .2;
              FORECASTS 6;
              GFOURPACK;
              GVARIABLE C2;
              SMOOTHED C3;
              LEVEL C4;
              TREND C5;
              FITS C6;
              RESIDUALS C7;
              FSTORE C8;
              LOWER C9;
              UPPER C10;
              BRIEF 2.
            """, workbook)
        if let issue = run.issue { return XCTFail(issue) }
        XCTAssertEqual(run.worksheet.columns.count, 10)
        guard run.worksheet.columns.count == 10 else { return }
        let vectors = run.worksheet.columns.map(\.sampleNumbers)
        XCTAssertEqual(vectors[2], vectors[3])
        XCTAssertEqual(try XCTUnwrap(vectors[3].first ?? nil), 198728.3493333333, accuracy: 1e-7)
        XCTAssertEqual(try XCTUnwrap(vectors[4].first ?? nil), 7220.5134608696, accuracy: 1e-7)
        XCTAssertEqual(try XCTUnwrap(vectors[5].first ?? nil), 204320.8733333332, accuracy: 1e-7)
        XCTAssertEqual(try XCTUnwrap(vectors[6].first ?? nil), -9320.8733333332, accuracy: 1e-7)
        XCTAssertEqual(try XCTUnwrap(vectors[7].last ?? nil), 404577.7898900104, accuracy: 1e-6)
        XCTAssertEqual(try XCTUnwrap(vectors[8].last ?? nil), 273507.3785452397, accuracy: 1e-5)
        XCTAssertEqual(try XCTUnwrap(vectors[9].last ?? nil), 535648.2012347811, accuracy: 1e-5)
        let project = SigmaProject(workbook: run.workbook, runs: run.reports)
        let reloaded = try SigmaProject.decode(project.encode())
        XCTAssertEqual(reloaded, project)
        XCTAssertFalse(reloaded.isOutdated(try XCTUnwrap(reloaded.runs.first)))
    }

    func testExactLinearSeriesAndNoLeakageFromAfterOrigin() throws {
        let make: ([Double]) -> Workbook = { values in
            let column = Column(id: "C1", name: "Demand", kind: .numeric, values: values.map(Cell.number))
            return Workbook(name: "Demand", sheets: [Worksheet(id: 1, name: "Demand", rowCount: values.count, columns: [column])])
        }
        let initial = (1...10).map { 3 * Double($0) + 10 }
        let a = make(initial + [91, 12, 72])
        let b = make(initial + [4, -12, 340])
        let cmd = """
            DES C1;
              FORECASTS 3;
              ORIGIN 10;
              FSTORE C2.
            """
        let first = try execute(cmd, a)
        let second = try execute(cmd, b)
        if let issue = first.issue ?? second.issue { return XCTFail(issue) }
        for run in [first, second] {
            let output = try XCTUnwrap(run.worksheet.columns.last)
            for (actual, expected) in zip(output.sampleNumbers, [43.0, 46, 49]) {
                XCTAssertEqual(try XCTUnwrap(actual), expected, accuracy: 1e-9)
            }
        }
    }

    func testEqualRootsAndRejectsUnstableWeightsBeforeStorage() throws {
        let column = Column(id: "C1", name: "Demand", kind: .numeric, values: [10, 18, 19, 25, 20, 29].map(Cell.number))
        let workbook = Workbook(name: "Demand", sheets: [Worksheet(id: 1, name: "Demand", rowCount: 6, columns: [column])])
        let brown = try execute("""
            DES C1;
              WEIGHT .75 .3333333333333333;
              FORECASTS 4.
            """, workbook)
        XCTAssertNil(brown.issue)
        let report = try XCTUnwrap(brown.reports.first)
        XCTAssertTrue(report.parameters.contains("Метод Брауна"))
        let forecast = try XCTUnwrap(report.doubleExponential).forecasts
        let widths = forecast.map { $0.upper - $0.lower }
        XCTAssertEqual(widths, widths.sorted())
        XCTAssertNotEqual(widths.first, widths.last)

        let unstable = try execute("""
            DES C1;
              WEIGHTS 1.5 1;
              LEVEL C2.
            """, workbook)
        XCTAssertNotNil(unstable.issue)
        XCTAssertEqual(unstable.workbook, workbook)
    }

    private func execute(_ cmd: String, _ workbook: Workbook) throws -> SessionCommands.Result {
        try SessionCommands.execute(cmd, workbook: workbook, sheetID: workbook.sheets[0].id)
    }
}
