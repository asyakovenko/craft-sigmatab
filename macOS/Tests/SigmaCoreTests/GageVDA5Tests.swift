import XCTest
@testable import SigmaCore

final class GageVDA5Tests: XCTestCase {
    func testCrossedStudyAcceptsVDA5AndRetainsExistingOutput() throws {
        let parts = Column(id: "C1", name: "Part", kind: .numeric, values: [1, 1, 2, 2, 1, 1, 2, 2].map(Cell.number))
        let operators = Column(id: "C2", name: "Operator", kind: .text,
                               values: ["A", "A", "A", "A", "B", "B", "B", "B"].map(Cell.text))
        let measurements = Column(id: "C3", name: "Value", kind: .numeric,
                                  values: [0, 0.1, 8, 8.1, 8, 8.1, 0, 0.1].map(Cell.number))
        let factors = Column(id: "C4", name: "Other factors", kind: .numeric,
                             values: [.number(0.3), .number(0.4)] + Array(repeating: .missing, count: 6),
                             storedRowCount: 2)
        let sheet = Worksheet(id: 1, name: "Crossed", rowCount: 8, columns: [parts, operators, measurements, factors])
        let workbook = Workbook(name: sheet.name, sheets: [sheet])
        let result = try SessionCommands.execute("""
            GAGERR;
              PARTS C1;
              OPERS C2;
              RESPONSE C3;
              TOLER 10;
              STUDYVAR 4;
              VDA5;
                RESOLUTION 0.1;
                CALIBRATION 0.1;
                LINEARITY 0.15;
                REST C4;
                REPEATABILITY 0.2;
                BIAS 0.05;
              SSTDEV C5.
            """, workbook: workbook, sheetID: sheet.id)
        XCTAssertNil(result.issue)
        XCTAssertEqual(result.worksheet.columns.count, 5)
        let report = try XCTUnwrap(result.reports.first?.gageRR)
        let uncertainty = try XCTUnwrap(report.vda5)
        XCTAssertEqual(uncertainty.processUncertainty, sqrt(64.3225), accuracy: 1e-12)
        XCTAssertEqual(try XCTUnwrap(uncertainty.tolerancePercent), 40 * sqrt(64.3225), accuracy: 1e-10)
        XCTAssertEqual(uncertainty.components.first { $0.source == .other }?.uncertainty, 0.5)
        XCTAssertEqual(try XCTUnwrap(uncertainty.components.first { $0.source == .interaction }?.uncertainty),
                       sqrt(63.9975), accuracy: 1e-12)
        XCTAssertEqual(uncertainty.components.filter { $0.percentOfTotal == nil }.map(\.source),
                       [.resolution, .objectRepeatability])
        XCTAssertEqual(uncertainty.components.compactMap(\.percentOfTotal).reduce(0, +), 100, accuracy: 1e-12)
        let project = SigmaProject(workbook: result.workbook, runs: result.reports)
        XCTAssertEqual(try SigmaProject.decode(project.encode()), project)

        let ranges = try SessionCommands.execute("""
            GAGERR;
              PARTS C1;
              OPERS C2;
              RESPONSE C3;
              XBAR;
              VDA5.
            """, workbook: workbook, sheetID: sheet.id)
        XCTAssertNil(ranges.issue)
        let rangeStudy = try XCTUnwrap(ranges.reports.first?.gageRR)
        let rangeUncertainty = try XCTUnwrap(rangeStudy.vda5)
        XCTAssertEqual(rangeUncertainty.components.map(\.source), [.objectRepeatability, .operators])
        XCTAssertEqual(rangeUncertainty.processUncertainty, try XCTUnwrap(rangeStudy.components.first?.sigma),
                       accuracy: 1e-12)
    }

    func testVDA5WithTwoLimitsVersusSingleLimitAndInvalidFactors() throws {
        let parts = Column(id: "C1", name: "Part", kind: .numeric, values: [1, 1, 2, 2, 3, 3, 4, 4].map(Cell.number))
        let operators = Column(id: "C2", name: "Operator", kind: .text,
                               values: ["A", "A", "A", "A", "B", "B", "B", "B"].map(Cell.text))
        let measurements = Column(id: "C3", name: "Value", kind: .numeric,
                                  values: [0, 0.1, 2, 2.1, 1, 1.1, 3, 3.1].map(Cell.number))
        let sheet = Worksheet(id: 1, name: "Nested", rowCount: 8, columns: [parts, operators, measurements])
        let workbook = Workbook(name: sheet.name, sheets: [sheet])
        let command = "NTGAGE;\nPARTS C1;\nOPERS C2;\nRESPONSE C3;\nUSL 5;\n"
        for limits in ["LSL 1;\n", ""] {
            let result = try SessionCommands.execute(command + limits + """
                VDA5;
                RESOLUTION 1.8;
                REPE 0.1;
                REST 0.3 0.4.
                """, workbook: workbook, sheetID: sheet.id)
            XCTAssertNil(result.issue)
            let uncertainty = try XCTUnwrap(result.reports.first?.gageRR?.vda5)
            XCTAssertEqual(uncertainty.processUncertainty, sqrt(0.52), accuracy: 1e-12)
            XCTAssertNil(uncertainty.components.first { $0.source == .interaction })
            XCTAssertEqual(uncertainty.components.filter { $0.percentOfTotal == nil }.map(\.source),
                           [.referenceRepeatability, .objectRepeatability])
            if limits.isEmpty {
                XCTAssertNil(uncertainty.tolerancePercent)
            } else {
                XCTAssertEqual(try XCTUnwrap(uncertainty.tolerancePercent), 150 * sqrt(0.52), accuracy: 1e-12)
            }
        }
        for parameters in ["REST 0.1.", "VDA5;\nREST -0.1.", "VDA5;\nRESOLUTION 0.",
                           "VDA5;\nREST " + Array(repeating: "0.01", count: 101).joined(separator: " ") + "."] {
            let result = try SessionCommands.execute(command + parameters, workbook: workbook, sheetID: sheet.id)
            XCTAssertNotNil(result.issue)
            XCTAssertEqual(result.workbook, workbook)
        }
    }
}
