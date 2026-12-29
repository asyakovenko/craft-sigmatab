import XCTest
@testable import SigmaCore

final class NonparametricCapabilityTests: XCTestCase {
    func testInterpolatedTailKeepsTheSideOfOneAndSmallWeightsBesideAnOutlier() throws {
        for sign in [-1.0, 1.0] {
            let u = Double.leastNonzeroMagnitude
            let checks: [([Double], Double, Double, Double)] = [
                ([0, u, 2*u, 2*u, 1], u, 1, 0.870492657190593),
                ([0, u, 2*u, 1], u, 0.65, 0.7848710507069696),
                ([-0.5, 0.5.nextDown, 0.5, 1], -0.5.nextDown, 6, 1.0.nextDown),
                ((0...9).map(Double.init), 0.7452077932460278, 2, 1.0.nextDown)
            ]
            for (values, limit, tolerance, expected) in checks {
                let column = Column(id: "C1", name: "Run", kind: .numeric, values: values.map { .number(sign * $0) })
                let result = try NonparametricCapability.fit([column], options: .init(
                    lower: sign > 0 ? limit : nil, upper: sign < 0 ? -limit : nil, tolerance: tolerance))
                let index = try XCTUnwrap(result.cnpk)
                XCTAssertEqual(index, expected, accuracy: 1e-14)
                XCTAssertLessThan(index, 1)
            }
        }
    }

    func testOneSidedIndicesKeepSubnormalMediansAndWideSpecificationDistances() throws {
        for sign in [-1.0, 1.0] {
            let u = Double.leastNonzeroMagnitude, h = 0x1p1023
            for (values, limit, expected) in [([0, u, 2*u, 3*u], u, -1.0/3),
                                              ([-0.5*h, -h, -1.5*h], 1.5*h, 5.0)] {
                let column = Column(id: "C1", name: "Run", kind: .numeric, values: values.map { .number(sign * $0) })
                let options = NonparametricCapability.Options(lower: sign < 0 ? -limit : nil,
                                                               upper: sign > 0 ? limit : nil)
                let result = try NonparametricCapability.fit([column], options: options)
                XCTAssertEqual(result.cnpk, expected)
                XCTAssertEqual(result.cnpk, sign < 0 ? result.cnpl : result.cnpu)
            }
        }
    }

    func testOneSidedIndicesKeepTheSideOfOneBeforeRounding() throws {
        for sign in [-1.0, 1.0] {
            let u = Double.leastNonzeroMagnitude, a = 0x1p53
            for (values, limit, expected) in [([0, a, a+2, a+4], 1, 1.0.nextDown),
                                              ([0, u, 2*u, 1], u, 1.0/3)] {
                let column = Column(id: "C1", name: "Run", kind: .numeric, values: values.map { .number(sign * $0) })
                let options = NonparametricCapability.Options(lower: sign > 0 ? limit : nil,
                                                               upper: sign < 0 ? -limit : nil)
                let result = try NonparametricCapability.fit([column], options: options)
                XCTAssertEqual(result.cnpk, expected)
                XCTAssertEqual(result.cnpk, sign > 0 ? result.cnpl : result.cnpu)
            }
        }
    }

    func testRemoteObservationDoesNotRoundAwayOneSidedMedianDistances() throws {
        for sign in [-1.0, 1.0] {
            for unit in [0x1p-560, 1.0, 0x1p515] {
                let base = 0x1p53
                let readings = [1, base, base + 2, base + 4].map { $0 * unit * sign }
                let column = Column(id: "C1", name: "Run", kind: .numeric, values: readings.map(Cell.number))
                // The exact median is (base + 1) * unit * sign, halfway between inputs.
                for (i, expected) in [(1, -1.0 / 3), (2, 1.0 / 3), (3, 1.0)] {
                    let settings = NonparametricCapability.Options(lower: sign < 0 ? readings[i] : nil,
                                                                  upper: sign > 0 ? readings[i] : nil)
                    let fit = try NonparametricCapability.fit([column], options: settings)
                    XCTAssertEqual(fit.cnpk, expected)
                    XCTAssertEqual(sign < 0 ? fit.cnpl : fit.cnpu, expected)
                    XCTAssertNil(sign < 0 ? fit.cnpu : fit.cnpl)
                    XCTAssertEqual(fit.outside.count, 3 - i)
                    XCTAssertEqual(sign > 0 ? fit.lowerPercentile : fit.upperPercentile, readings[0])
                }
            }
        }
    }

    func testCapabilityIndicesDoNotRoundInterpolatedPercentilesBeforeSubtracting() throws {
        for origin in [0.0, 1e16, -1e16] {
            let values = [0.0, 14, 28, 2, 16, 30, 4].map { Cell.number(origin + $0) }
            let column = Column(id: "C1", name: "Run", kind: .numeric, values: values)
            let result = try NonparametricCapability.fit([column],
                options: .init(lower: origin + 4, upper: origin + 38, tolerance: 1))
            XCTAssertEqual(try XCTUnwrap(result.cnp), 1.7486297732105007, accuracy: 1e-12)
            XCTAssertEqual(try XCTUnwrap(result.cnpl), 0.9038813167795737, accuracy: 1e-12)
            XCTAssertEqual(try XCTUnwrap(result.cnpu), 2.8638263861906705, accuracy: 1e-12)
            XCTAssertEqual(result.cnpk, result.cnpl)
            XCTAssertEqual(result.stdev, sqrt(3128.0 / 21), accuracy: 1e-12)
        }
    }

    func testStoredDeviationSurvivesChangeOfUnitsAndProjectRestore() throws {
        for unit in [1.0, 0x1p-537, 0x1p-560, 0x1p515] {
            let column = Column(id: "C1", name: "Run", kind: .numeric,
                                values: (0...4).map { .number(Double($0) * unit) })
            let sheet = Worksheet(id: 1, name: "Run", rowCount: 5, columns: [column])
            let workbook = Workbook(name: sheet.name, sheets: [sheet])
            let result = try SessionCommands.execute("""
                NPCAPA C1;
                  LSPEC \(-2 * unit);
                  USPEC \(6 * unit);
                  SDO C2;
                  CNP C3.
                """, workbook: workbook, sheetID: 1)
            XCTAssertNil(result.issue)
            guard result.issue == nil else { continue }
            let project = SigmaProject(workbook: result.workbook, runs: result.reports)
            let restored = try SigmaProject.decode(project.encode())
            XCTAssertEqual(restored, project)
            XCTAssertEqual(try number("C2", in: result) / unit, sqrt(2.5), accuracy: 1e-12)
            XCTAssertEqual(try number("C3", in: result), 2)
        }
    }

    func testPublishedPulpBrightnessAndObservedInterval() throws {
        let folder = ProcessInfo.processInfo.environment["MINITAB_NONPARAMETRIC_CAPABILITY_SAMPLES"]
            ?? NSHomeDirectory() + "/Documents/REA/Minitab-22/20261125-analysis-components/nonparametric-capability"
        let url = URL(fileURLWithPath: folder).appendingPathComponent("PulpBrightness.MWX")
        guard FileManager.default.fileExists(atPath: url.path) else { throw XCTSkip("Provide PulpBrightness.MWX.") }
        let workbook = try WorkbookReading.read(url)
        let session = try SessionCommands.execute("""
            NPCAPA C1;
              LSPEC 72;
              TWOCI;
              CONFIDENCE 95;
              NAME C2;
              CNP C3;
              CNPL C4;
              CNPK C5;
              PPML C6 C7 C8;
              PPMT C9;
              SDO C10;
              MEDIAN C11.
            """, workbook: workbook, sheetID: workbook.sheets[0].id)
        XCTAssertNil(session.issue)
        guard session.issue == nil else { return }
        XCTAssertEqual(session.reports.count, 1)
        XCTAssertEqual(session.worksheet.columns.first { $0.id == "C2" }?.values.first, .text("Brightness"))
        XCTAssertNil(session.worksheet.columns.first { $0.id == "C3" }?.sampleNumbers.first ?? nil)
        XCTAssertEqual(try number("C4", in: session), 0.8870458135860974, accuracy: 1e-12)
        XCTAssertEqual(try number("C5", in: session), try number("C4", in: session))
        XCTAssertEqual(try number("C6", in: session), 10_000)
        XCTAssertEqual(try number("C7", in: session), 1_733.9693431557858, accuracy: 1e-7)
        XCTAssertEqual(try number("C8", in: session), 39_492.28522266054, accuracy: 1e-7)
        XCTAssertEqual(try number("C9", in: session), 10_000)
        XCTAssertEqual(try number("C10", in: session), 3.3583474755200147, accuracy: 1e-12)
        XCTAssertEqual(try number("C11", in: session), 83.23, accuracy: 1e-12)
        let project = SigmaProject(workbook: session.workbook, runs: session.reports)
        XCTAssertEqual(try SigmaProject.decode(project.encode()), project)
    }

    func testPooledColumnsExcludeMissingAndIncludeSpecificationEndpoints() throws {
        let sheet = Worksheet(id: 1, name: "Pulp", rowCount: 3, columns: [
            Column(id: "C1", name: "Line A", kind: .numeric, values: [.number(1), .missing, .number(3)]),
            Column(id: "C2", name: "Line B", kind: .numeric, values: [.number(4), .number(7), .number(8)])
        ])
        let workbook = Workbook(name: sheet.name, sheets: [sheet])
        let command = """
            NPCAPA;
              RSUBS C1-C2;
              LSPEC 3;
              USPEC 7;
              PERCENT;
              NOCHART;
              ONECI;
              PPERFORMANCE;
              CAIAGVDA;
              PPML C3;
              PPMU C4;
              PPMT C5 C6;
              N C7;
              CNP C8.
            """
        let result = try SessionCommands.execute(command, workbook: workbook, sheetID: sheet.id)
        XCTAssertNil(result.issue)
        guard result.issue == nil else { return }
        XCTAssertEqual(try number("C3", in: result), 20)
        XCTAssertEqual(try number("C4", in: result), 20)
        XCTAssertEqual(try number("C5", in: result), 40)
        XCTAssertGreaterThan(try number("C6", in: result), 40)
        XCTAssertEqual(try number("C7", in: result), 5)
        XCTAssertEqual(try number("C8", in: result), 4.0 / 7.0, accuracy: 1e-12)

        let invalid = try SessionCommands.execute("NPCAPA C1; LSPEC 3; USPEC 2; CNP C3.",
                                                  workbook: workbook, sheetID: sheet.id)
        XCTAssertNotNil(invalid.issue)
        XCTAssertEqual(invalid.workbook, workbook)
        XCTAssertTrue(invalid.reports.isEmpty)
    }

    private func number(_ id: String, in result: SessionCommands.Result) throws -> Double {
        try XCTUnwrap(result.worksheet.columns.first { $0.id == id }?.sampleNumbers.first ?? nil)
    }

    func testCollapsedLowerTailKeepsTheOtherCapabilityIndex() throws {
        let column = Column(id: "C1", name: "Rounded", kind: .numeric,
                            values: [.number(2), .number(2), .number(2), .number(4), .number(6)])
        let result = try NonparametricCapability.fit([column], options: .init(lower: 1, upper: 5, interval: .twoSided))
        XCTAssertNil(result.cnpl)
        XCTAssertEqual(result.cnpu, 0.75)
        XCTAssertEqual(result.cnpk, 0.75)
        XCTAssertEqual(result.below?.lower, 0)
        XCTAssertEqual(result.above?.count, 1)
    }
}
