import XCTest
@testable import SigmaCore

final class AttributeGageTests: XCTestCase {
    func testShiftKeepsBiasTestAndAcceptanceCurve() throws {
        let counts = [0.0, 2, 4, 7, 10, 14, 18, 20]
        let parts = Column(id: "C1", name: "Part", kind: .numeric, values: counts.indices.map { .number(Double($0)) })
        let accepted = Column(id: "C3", name: "Accepted", kind: .numeric, values: counts.map(Cell.number))
        for shift in [0.0, 1e16, -1e16] {
            let reference = Column(id: "C2", name: "Reference", kind: .numeric,
                                   values: counts.indices.map { .number(shift + Double(2 * $0)) })
            var options = AttributeGage.Options()
            options.lower = shift + 6
            for regression in [false, true] {
                options.regressionTest = regression
                let result = try AttributeGage.fit(parts: parts, reference: reference, response: accepted,
                                                    trials: .count(20), options: options)
                XCTAssertEqual(result.bias, -1.303716277510631, accuracy: 1e-11)
                XCTAssertEqual(try XCTUnwrap(result.test).t, regression ? -4.913563536423024 : -2.1864823217400073, accuracy: 1e-10)
                XCTAssertEqual(result.probability(at: shift + 6), 0.36963162738620414, accuracy: 1e-12)
                XCTAssertEqual(result.fittedProbit(at: shift + 6), -1.303716277510631 * 0.25529262262426494, accuracy: 1e-12)
                let curve = result.performanceCurve
                XCTAssertTrue(zip(curve, curve.dropFirst()).allSatisfy { $0.reference <= $1.reference })
            }
        }
    }

    func testAutomotiveBoltThroughSession() throws {
        let folder = ProcessInfo.processInfo.environment["MINITAB_ATTRIBUTE_GAGE_SAMPLES"]
            ?? NSHomeDirectory() + "/Documents/REA/Minitab-22/20261125-analysis-components/attribute-gage-analytic"
        let url = URL(fileURLWithPath: folder).appendingPathComponent("AutomotiveBolt.MWX")
        guard FileManager.default.fileExists(atPath: url.path) else { throw XCTSkip("Provide AutomotiveBolt.MWX.") }
        let workbook = try WorkbookReading.read(url)
        let outcome = try SessionCommands.execute("""
            LONGMETHOD;
              PARTS C1;
              REFERENCE C2;
              RESPONSE C3 20;
              USELOW;
              TOLERANCE -0.020;
              STORE C4.
            """, workbook: workbook, sheetID: workbook.sheets[0].id)
        XCTAssertNil(outcome.issue)
        XCTAssertEqual(outcome.reports.count, 1)
        let result = try XCTUnwrap(outcome.reports.first?.attributeGage)
        XCTAssertEqual(result.parts.map(\.id), (1...8).map { .number(Double($0)) })
        XCTAssertEqual(result.excludedParts, 2)
        XCTAssertEqual(result.bias, 0.009795543312094313, accuracy: 1e-10)
        XCTAssertEqual(result.unadjustedRepeatability, 0.049470458786517735, accuracy: 1e-10)
        XCTAssertEqual(result.repeatability, 0.045805980357886786, accuracy: 1e-10)
        XCTAssertEqual(result.rSquared, 0.9693763367776607, accuracy: 1e-10)
        let test = try XCTUnwrap(result.test)
        XCTAssertEqual(test.t, 6.701226295650529, accuracy: 1e-8)
        XCTAssertEqual(test.degreesOfFreedom, 19)
        XCTAssertEqual(test.p, 0.000002092043465746529, accuracy: 1e-11)
        XCTAssertEqual(outcome.workbook.sheets[0].columns[3].sampleNumbers, result.storageColumn.sampleNumbers)
        let project = SigmaProject(workbook: outcome.workbook, runs: outcome.reports)
        XCTAssertEqual(try SigmaProject.decode(project.encode()), project)
        var twoLimits = result.options
        twoLimits.upper = 0.04
        let source = workbook.sheets[0]
        let displayed = try AttributeGage.fit(parts: source.columns[0], reference: source.columns[1], response: source.columns[2],
                                             trials: .count(20), options: twoLimits)
        XCTAssertEqual(displayed.bias, result.bias)
        XCTAssertEqual(displayed.probability(at: -0.02), 0.8461521962989664, accuracy: 1e-10)
        XCTAssertEqual(displayed.probability(at: 0.04), 0.15384780370103357, accuracy: 1e-10)
        XCTAssertTrue(displayed.performanceCurve.contains { $0.probability > 0.99 })
        XCTAssertLessThan(try XCTUnwrap(displayed.performanceCurve.last).probability, 0.005)
    }

    func testRawResponseAndVariableTrialColumn() throws {
        let counts = [0, 1, 2, 5, 8, 12, 17, 20]
        let parts = counts.indices.map { Cell.number(Double($0 + 1)) }
        let refs = [0.05, 0.045, 0.04, 0.035, 0.03, 0.025, 0.02, 0.015].map(Cell.number)
        var options = AttributeGage.Options()
        options.useUpper = true
        options.upper = 0.020
        options.regressionTest = true
        options.attribute = .text("Годен")
        let binary = counts.flatMap { n in
            Array(repeating: Cell.text("Годен"), count: n) + Array(repeating: .text("Брак"), count: 20 - n)
        }
        let raw = try AttributeGage.fit(
            parts: Column(id: "C1", name: "Part", kind: .numeric, values: parts.flatMap { Array(repeating: $0, count: 20) }),
            reference: Column(id: "C2", name: "Reference", kind: .numeric, values: refs.flatMap { Array(repeating: $0, count: 20) }),
            response: Column(id: "C3", name: "Response", kind: .text, values: binary),
            trials: .binary, options: options)
        XCTAssertEqual(raw.bias, -0.009795543312094313, accuracy: 1e-10)
        let test = try XCTUnwrap(raw.test)
        XCTAssertEqual(test.t, 7.961646061459135, accuracy: 1e-8)
        XCTAssertEqual(test.degreesOfFreedom, 6)
        XCTAssertEqual(test.p, 0.0002089613099121991, accuracy: 1e-10)
        let summarizedParts = Column(id: "C1", name: "Part", kind: .numeric, values: parts)
        let references = Column(id: "C2", name: "Reference", kind: .numeric, values: refs)
        let responses = Column(id: "C3", name: "Counts", kind: .numeric, values: counts.map { .number(Double($0)) })
        let trials = Column(id: "C4", name: "Trials", kind: .numeric, values: [.number(21)] + Array(repeating: .number(20), count: 7))
        let summarized = try AttributeGage.fit(parts: summarizedParts, reference: references, response: responses,
                                               trials: .column(trials), options: options)
        XCTAssertEqual(summarized.bias, raw.bias, accuracy: 1e-12)
        var invalid = trials
        invalid.values[1] = .number(14)
        XCTAssertThrowsError(try AttributeGage.fit(parts: summarizedParts, reference: references, response: responses,
                                                    trials: .column(invalid), options: options))
        options.regressionTest = false
        let aiag = try AttributeGage.fit(parts: summarizedParts, reference: references, response: responses,
                                       trials: .column(trials), options: options)
        XCTAssertNil(aiag.test)
        XCTAssertEqual(aiag.repeatability, raw.repeatability, accuracy: 1e-12)
    }
}
