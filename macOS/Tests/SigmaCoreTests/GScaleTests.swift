import XCTest
@testable import SigmaCore

final class GScaleTests: XCTestCase {
    // Minitab 22.6, GSCALE with six output constants, printed in this order.
    func testNativeScales() throws {
        let cases: [(Double, Double, GScale.Options, [Double])] = [
            (0, 100, .init(), [6, 0, 100, 20, -6, 106]),
            (2.3, 9.7, .init(), [9, 2, 10, 1, 1.852, 10.148]),
            (-108, -102, .init(), [7, -108, -102, 1, -108.36, -101.64]),
            (1, 9, .init(), [10, 0, 9, 1, -0.16, 9.48]),
            (-13, 37, .init(nMinimum: 4, nMaximum: 6), [6, -10, 40, 10, -16, 41]),
            (5, 5, .init(), [5, 4.5, 5.5, 0.25, 4.44, 5.56]),
            (0, 100, .init(nMinimum: 12, nMaximum: 15), [12, 0, 110, 10, -6, 112])
        ]
        for (low, high, options, expected) in cases {
            let axis = try XCTUnwrap(GScale.compute(minimum: low, maximum: high, options: options))
            let values = [Double(axis.nTicks), axis.tMinimum, axis.tMaximum, axis.tIncrement, axis.sMinimum, axis.sMaximum]
            for (value, reference) in zip(values, expected) {
                XCTAssertEqual(value, reference, accuracy: 1e-10, "\(low)...\(high) \(values)")
            }
        }
    }

    func testConstantArgumentsAndAtomicFailure() throws {
        let book = try DelimitedWorkbook.read(Data("X\n1\n9".utf8), name: "Scale")
        let setup = try SessionCommands.execute("LET K1 = 1\nLET K2 = 9\nFORMULA K3 = SUM(C1)", workbook: book, sheetID: 0)
        XCTAssertNil(setup.issue)
        let result = try SessionCommands.execute("GSCALE K1 K2;\nTMIN K1;\nTMAX K2;\nNTIC K4.",
                                                 workbook: setup.workbook, sheetID: 0)
        XCTAssertNil(result.issue)
        XCTAssertEqual(result.worksheet.constants?[1]?.value, 0)
        XCTAssertEqual(result.worksheet.constants?[2]?.value, 9)
        XCTAssertEqual(result.worksheet.constants?[4]?.value, 10)
        for bad in ["TMIN K1;\nTMAX K3", "TMIN K1;\nTMAX K1", "TMIN K1;\nTMINIMUM K2",
                    "NTICKS C1", "NMAXIMUM 4.5", "NMINIMUM 6;\nNMAXIMUM 5", "TMAX K1001"] {
            let rejected = try SessionCommands.execute("GSCALE K1 K2;\n" + bad + ".", workbook: setup.workbook, sheetID: 0)
            XCTAssertNotNil(rejected.issue, bad)
            XCTAssertEqual(rejected.worksheet, setup.worksheet)
        }
    }

    func testInvalidRanges() {
        for (low, high) in [(Double.nan, 0.0), (0, .infinity), (2, 1), (-Double.greatestFiniteMagnitude, Double.greatestFiniteMagnitude), (0, Double.leastNonzeroMagnitude)] {
            XCTAssertNil(GScale.compute(minimum: low, maximum: high))
        }
        XCTAssertNil(GScale.compute(minimum: 0, maximum: 1, options: .init(nMaximum: .max)))
    }
}
