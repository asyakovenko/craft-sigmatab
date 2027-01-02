import XCTest
@testable import SigmaCore

final class DistributionIdentificationTests: XCTestCase {
    func testCloseObservationsKeepNormalityDecisionAfterBoxCoxAndJohnson() throws {
        for x in [10.0, 1e12, 1e-12] {
            let offsets = [-3, -2, -1, -1, 0, 0, 1, 1, 2, 3, 4, 0]
            let data = offsets.map { x + Double($0) * x.ulp }
            let column = Column(id: "C1", name: "X", kind: .numeric, values: data.map(Cell.number))
            let sheet = Worksheet(id: 1, name: "Process", rowCount: data.count, columns: [column])
            let workbook = Workbook(name: sheet.name, sheets: [sheet])
            let commands = ["DCAPA C1 3;\nBOXCOX 0;\nSTORE C2.", "DCAPA C1 3;\nBOXCOX -1;\nSTORE C2.",
                            "ATCAPA C1 3;\nBOXCOX 0;\nUSPEC \(1.25*x).",
                            "ATCAPA C1 3;\nJOHNSON 2 0 1 0;\nUSPEC \(1.25*x)."]
            for command in commands {
                let output = try SessionCommands.execute(command, workbook: workbook, sheetID: 1)
                let detail = "\(command), x=\(x)"
                XCTAssertNil(output.issue, detail)
                guard output.issue == nil else { continue }
                let project = SigmaProject(workbook: output.workbook, runs: output.reports)
                let saved = try SigmaProject.decode(project.encode())
                XCTAssertEqual(saved, project)
                let report = try XCTUnwrap(saved.runs.first)
                let test: (Double, Double)
                if let dc = report.distributionIdentification {
                    guard case .normal(let plot) = dc.candidates.first?.fit else {
                        XCTFail("Missing transformed plot for \(detail)")
                        continue
                    }
                    let negative = command.contains("BOXCOX -1")
                    let expected = data.map { negative ? pow($0, -1) : log($0) }
                    XCTAssertEqual(saved.workbook.sheets[0].columns[1].sampleNumbers.compactMap { $0 }, expected)
                    XCTAssertEqual(plot.mean, negative ? 1 / x : log(x), accuracy: 3 * plot.mean.ulp, detail)
                    test = (plot.test.statistic, plot.test.pValue)
                } else {
                    let chosen = try XCTUnwrap(report.automatedCapability?.selection)
                    XCTAssertTrue(chosen.meets(0.05), detail)
                    test = (try XCTUnwrap(chosen.statistic), try XCTUnwrap(chosen.pValue))
                }
                // Independent normal CDF sum on the standardized offsets.
                XCTAssertEqual(test.0, 0.1899781811332133, accuracy: 1e-12, detail)
                XCTAssertEqual(test.1, 0.8734340945685477, accuracy: 1e-12, detail)
            }
        }
    }

    func testPublishedCalciumFitsAndStoredResults() throws {
        let folder = ProcessInfo.processInfo.environment["MINITAB_DCAPA_SAMPLES"]
            ?? NSHomeDirectory() + "/Documents/REA/Minitab-22/20261125-analysis-components/individual-distribution-identification"
        let url = URL(fileURLWithPath: folder).appendingPathComponent("CalciumContent.MWX")
        guard FileManager.default.fileExists(atPath: url.path) else { throw XCTSkip("Provide CalciumContent.MWX.") }
        let workbook = try WorkbookReading.read(url)
        let outcome = try SessionCommands.execute("""
            DCAPA C1 1;
              ALL;
              BOXCOX;
              STORE C2;
              JOHNSON;
              STORE C3;
              RFITTESTS;
              SPVALUE C4 C5 C6;
              RESTIMATE;
              RPTILE 1 50.
            """, workbook: workbook, sheetID: workbook.sheets[0].id)
        XCTAssertNil(outcome.issue)
        guard outcome.issue == nil else { return }
        XCTAssertEqual(outcome.reports.count, 1)
        let report = try XCTUnwrap(outcome.reports.first?.distributionIdentification)
        XCTAssertEqual(report.candidates.count, 16)
        XCTAssertTrue(report.candidates.allSatisfy { $0.statistic != nil })
        XCTAssertEqual(report.sample.count, 50)
        XCTAssertEqual(report.sample.mean, 50.782, accuracy: 1e-11)
        XCTAssertEqual(try XCTUnwrap(report.sample.skewness), 0.644923, accuracy: 1e-6)
        XCTAssertEqual(report.lambda, -4)
        func candidate(_ model: DistributionIdentification.Model) throws -> DistributionIdentification.Candidate {
            try XCTUnwrap(report.candidates.first { $0.model == model })
        }
        XCTAssertEqual(try XCTUnwrap(candidate(.normal).statistic), 0.7544179898652814, accuracy: 1e-10)
        XCTAssertEqual(try XCTUnwrap(candidate(.boxCox).pValue), 0.32444499, accuracy: 1e-7)
        XCTAssertEqual(try XCTUnwrap(candidate(.lognormal).statistic), 0.6498487385005376, accuracy: 1e-8)
        XCTAssertEqual(try XCTUnwrap(candidate(.shiftedLognormal).likelihoodRatioP), 0.01738280, accuracy: 1e-7)
        let shiftedGamma = try candidate(.shiftedGamma)
        XCTAssertEqual(try XCTUnwrap(shiftedGamma.statistic), 0.268, accuracy: 0.0005)
        XCTAssertEqual(try XCTUnwrap(shiftedGamma.likelihoodRatioP), 0.006, accuracy: 0.0005)
        XCTAssertNil(shiftedGamma.pValue)
        let shiftedExponential = try candidate(.shiftedExponential)
        XCTAssertEqual(try XCTUnwrap(shiftedExponential.statistic), 1.6844078211211766, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(shiftedExponential.pValue), 0.014, accuracy: 0.0005)
        XCTAssertNil(shiftedExponential.pBound)
        XCTAssertEqual(try candidate(.shiftedWeibull).pValue, 0.5)
        XCTAssertEqual(try candidate(.shiftedWeibull).pBound, .lower)
        XCTAssertEqual(try candidate(.largestExtreme).pBound, .lower)
        XCTAssertEqual(try XCTUnwrap(candidate(.johnson).pValue), 0.98583520, accuracy: 1e-7)
        XCTAssertEqual(try XCTUnwrap(candidate(.normal).percentiles.first?.value), 44.3502, accuracy: 0.001)
        XCTAssertEqual(outcome.worksheet.columns[1].values[0].number ?? .nan, pow(53.2, -4), accuracy: 1e-16)
        XCTAssertEqual(outcome.worksheet.columns[2].sampleNumbers.count, 50)
        XCTAssertEqual(outcome.worksheet.columns[3].kind, .text)
        XCTAssertEqual(outcome.worksheet.columns[4].kind, .numeric)
        let project = SigmaProject(workbook: outcome.workbook, runs: outcome.reports)
        XCTAssertEqual(try SigmaProject.decode(project.encode()), project)
    }

    func testRowStorageIsAtomicAndPreservesMissingCells() throws {
        let sheet = Worksheet(id: 1, name: "Rows", rowCount: 3, columns: [
            Column(id: "C1", name: "Left", kind: .numeric, values: [.number(1), .missing, .number(4)]),
            Column(id: "C2", name: "Right", kind: .numeric, values: [.number(2), .number(3), .number(8)])
        ])
        let workbook = Workbook(name: sheet.name, sheets: [sheet])
        let result = try SessionCommands.execute("""
            DCAPA;
              RSUB C1-C2;
              BOXCOX 0;
              STORE C3-C4;
              NOCI.
            """, workbook: workbook, sheetID: sheet.id)
        XCTAssertNil(result.issue)
        guard result.issue == nil else { return }
        XCTAssertEqual(result.worksheet.columns[2].values, [.number(0), .missing, .number(log(4))])
        XCTAssertEqual(result.worksheet.columns[3].values, [.number(log(2)), .number(log(3)), .number(log(8))])
        let rejected = try SessionCommands.execute("""
            DCAPA;
              RSUB C1-C2;
              BOXCOX 0;
              STORE C3-C4;
              RFITTESTS;
              SPVALUE C5 C3 C6.
            """, workbook: workbook, sheetID: sheet.id)
        XCTAssertNotNil(rejected.issue)
        XCTAssertEqual(rejected.workbook, workbook)
    }
}
