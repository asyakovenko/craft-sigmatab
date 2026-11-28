import XCTest
@testable import SigmaCore

final class BinaryFittedLineTests: XCTestCase {
    func testPublishedFittedLineAndAlternativeLinksWithObservedCovariance() throws {
        let workbook = try sample()
        let columns = workbook.sheets[0].columns
        let reference: [(BinaryLogistic.Link, Double, Double, Double, Double, Double, Double)] = [
            (.logit, 3.62570170258, 1.29542509037, 0.74981858953, 0.42654062166, 0.92352750835, 22.70524262361),
            (.normit, 2.09439756275, 0.67938016208, 0.73155604198, 0.44332967665, 0.91583416963, 22.94252147741),
            (.gompit, 2.27021887572, 0.80519984297, 0.67360403292, 0.41526618674, 0.90330583085, 22.47671249599),
        ]
        for (link, slope, se, probability, lower, upper, likelihood) in reference {
            let result = try BinaryLogistic.fit(response: columns[1], trials: columns[2], predictors: [columns[0]],
                                                link: link, line: .init(showConfidence: true))
            XCTAssertEqual(result.model.link, link)
            XCTAssertEqual(result.events, 18)
            XCTAssertEqual(result.trials, 30)
            XCTAssertEqual(result.coefficients[1].estimate, slope, accuracy: 1e-7)
            XCTAssertEqual(result.coefficients[1].standardError, se, accuracy: 1e-7)
            XCTAssertEqual(result.tests[0].statistic, likelihood, accuracy: 1e-7)
            if link == .logit {
                XCTAssertEqual(try XCTUnwrap(result.coefficients[1].oddsRatio), 37.5511, accuracy: 0.0001)
                XCTAssertEqual(result.aic, 10.63, accuracy: 0.005)
                XCTAssertEqual(try XCTUnwrap(result.aicc), 14.63, accuracy: 0.005)
            } else {
                XCTAssertNil(result.coefficients[1].oddsRatio)
            }
            let run = result.report(in: workbook.sheets[0], trials: columns[2], eventName: "No bacteria")
            let restored = try SigmaProject.decode(SigmaProject(workbook: workbook, runs: [run]).encode())
            let fit = try XCTUnwrap(restored.runs.first?.binaryLogistic)
            XCTAssertEqual(fit, result)
            let point = try XCTUnwrap(fit.line?.curve[40])
            XCTAssertEqual(point.x, 1.75)
            XCTAssertEqual(point.fit, try fit.model.predict([.number(1.75)]))
            XCTAssertEqual(point.fit.probability, probability, accuracy: 1e-7)
            XCTAssertEqual(point.fit.interval.lower, lower, accuracy: 1e-7)
            XCTAssertEqual(point.fit.interval.upper, upper, accuracy: 1e-7)
        }
    }

    func testBFITSessionCommandStoresAlignedPredictionsAndKeepsOptions() throws {
        var workbook = try sample()
        workbook.sheets[0].columns[0].values[1] = .missing
        let outcome = try SessionCommands.execute("""
            BFIT;
              RESPONSE C2 C3;
              CONTINUOUS C1;
              NORMIT;
              EVNAME "No bacteria";
              CONFIDENCE 90;
              GFLINE;
              DCONFIDENCE;
              FITS C4;
              RESIDUALS C5;
              COEFFICIENTS C6.
            """, workbook: workbook, sheetID: 0)
        XCTAssertNil(outcome.issue)
        let run = try XCTUnwrap(outcome.reports.first)
        let result = try XCTUnwrap(run.binaryLogistic)
        XCTAssertEqual(run.title, BinaryLogistic.fittedLineTitle)
        XCTAssertTrue(run.parameters.contains("Событие No bacteria"))
        XCTAssertEqual(result.model.link, .normit)
        XCTAssertEqual(result.model.confidence, 0.9)
        XCTAssertEqual(result.line?.options.showConfidence, true)
        XCTAssertEqual(result.observations.map(\.row), [1, 3, 4, 5, 6])
        XCTAssertEqual(outcome.worksheet.columns[3].numbers[1], nil)
        XCTAssertEqual(outcome.worksheet.columns[3].numbers[2], result.observations[1].probability)
        XCTAssertEqual(outcome.worksheet.columns[4].numbers[2], result.observations[1].devianceResidual)
        XCTAssertEqual(outcome.worksheet.columns[5].numbers[1], result.coefficients[1].estimate)
        let bad = try SessionCommands.execute("BFIT;\n RESPONSE C2 C3;\n CONTINUOUS C1;\n LOGIT;\n GOMPIT.",
                                              workbook: workbook, sheetID: 0)
        XCTAssertNotNil(bad.issue)
        XCTAssertTrue(bad.reports.isEmpty)
        XCTAssertEqual(bad.worksheet, workbook.sheets[0])
    }

    func testLinkTailsKeepLogLikelihoodAndDerivativesFinite() {
        let normit = BinaryLogistic.Link.normit.evaluate(-45)
        XCTAssertEqual(normit.eventLoss, 1017.22609424195, accuracy: 1e-8)
        XCTAssertEqual(normit.eventScore, 45.02220032834, accuracy: 1e-8)
        XCTAssertGreaterThan(normit.eventWeight, 0.99)
        let gompit = BinaryLogistic.Link.gompit.evaluate(5)
        XCTAssertEqual(gompit.probability, 1)
        XCTAssertGreaterThan(gompit.complement, 0)
        XCTAssertGreaterThan(gompit.slope, 0)
        XCTAssertEqual(gompit.otherLoss, exp(5), accuracy: 1e-12)
    }

    private func sample() throws -> Workbook {
        guard let folder = ProcessInfo.processInfo.environment["MINITAB_BINARY_LINE_SAMPLES"] else {
            throw XCTSkip("MINITAB_BINARY_LINE_SAMPLES is not set")
        }
        return try WorkbookReading.read(URL(fileURLWithPath: folder).appending(path: "BacteriaMedicine.MWX"))
    }
}
