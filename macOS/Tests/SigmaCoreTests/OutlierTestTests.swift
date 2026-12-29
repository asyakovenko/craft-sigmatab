import XCTest
@testable import SigmaCore

final class OutlierTestTests: XCTestCase {
    func testGrubbsAtDecisionBoundaryAndUnderflowOfResidualVariation() throws {
        for (x, expected) in [(1549.252168523686, 0.05), (1549.252168523686.nextUp, 0.05.nextDown)] {
            let data = [0.0, 91, x].enumerated().map { OutlierTest.Observation(index: $0.offset + 1, value: $0.element) }
            let result = try OutlierTest.evaluate(data, method: .grubbs, alternative: .greater, cancellation: {})
            XCTAssertEqual(result.p < 0.05, expected < 0.05)
            XCTAssertEqual(result.outlier(alpha: 0.05)?.index, expected < 0.05 ? 3 : nil)
        }
        let tiny = [0, 0, 0, 0, Double.leastNonzeroMagnitude, 1]
        let data = tiny.enumerated().map { OutlierTest.Observation(index: $0.offset + 1, value: $0.element) }
        let fit = try OutlierTest.evaluate(data, method: .grubbs, alternative: .greater, cancellation: {})
        XCTAssertEqual(fit.p, 0)
    }

    func testGrubbsKeepsSmallPositiveTailsSeparateFromPerfectSeparation() throws {
        for (n, exponent, expected) in [(3, -1, 0.0), (3, 48, 2.938070562424452e-15),
                                         (4, 27, 1.4802973441087257e-16), (8, 14, 2.115256751209207e-21)] {
            for sign in [-1.0, 1.0] {
                var values = (0..<(n - 1)).map { exponent < 0 ? 0 : -sign * Double($0) }
                values.append(sign * Double(sign: .plus, exponent: max(0, exponent), significand: 1))
                let rows = values.enumerated().map { OutlierTest.Observation(index: $0.offset + 2, value: $0.element) }
                for side in [sign > 0 ? Alternative.greater : .less, .twoSided] {
                    let result = try OutlierTest.evaluate(rows, method: .grubbs, alternative: side, cancellation: {})
                    XCTAssertEqual(result.candidate.index, n + 1)
                    XCTAssertEqual(result.p, expected * (side == .twoSided ? 2 : 1), accuracy: expected * 1e-10)
                }
            }
        }
    }

    func testGrubbsRetainsDecisionAtLargeOffsetsAndExtremeScales() throws {
        let offsets: [Double] = [0, -10, -8, 6, -2, -32, -16, 12, -16, 2, -2, 6, -8, -10, 0, -12, -12, 0, -10, -8, 6, -2]
        for (shift, exponent) in [(0.0, 0), (1e16, 0), (1e16, 900), (-1e16, -900)] {
            let scale = Double(sign: .plus, exponent: exponent, significand: 1)
            let data = offsets.enumerated().map { index, value in
                OutlierTest.Observation(index: index + 1, value: (shift + value) * scale)
            }
            let result = try OutlierTest.evaluate(data, method: .grubbs, alternative: .twoSided, cancellation: {})
            XCTAssertEqual(result.p, 0.04997246148075016, accuracy: 1e-12)
            XCTAssertEqual(result.outlier(alpha: 0.05)?.index, 6)
        }
    }

    func testDixonRatiosMatchNormalOrderStatisticReference() throws {
        let book = try DelimitedWorkbook.read(Data("X\n1\n2\n4\n5\n6\n9\n10\n18".utf8), name: "Dixon")
        // McBane (2006), Eq. 4, integrated over the upper tail.
        let cases = [(1, 0, 1.0 / 17, 8.0 / 17, 0.807094619031444, 0.048102358095369),
                     (1, 1, 1.0 / 9, 8.0 / 16, 0.723601772369264, 0.083853660728906),
                     (1, 2, 1.0 / 8, 8.0 / 14, 0.750164209611546, 0.090503867382127),
                     (2, 0, 3.0 / 17, 9.0 / 17, 0.813508248883484, 0.116542327307518),
                     (2, 1, 3.0 / 9, 9.0 / 16, 0.635929699487779, 0.208648407935323),
                     (2, 2, 3.0 / 8, 9.0 / 14, 0.697909989433932, 0.237476817109098)]
        for (i, j, lower, upper, lowerP, upperP) in cases {
            for (alternative, statistic, p) in [(-1, lower, lowerP), (0, upper, 2 * upperP), (1, upper, upperP)] {
                let command = "OUTLIER C1;\nDIXON \(i) \(j);\nALTERNATIVE \(alternative);\nSINDICATOR C2."
                let result = try SessionCommands.execute(command, workbook: book, sheetID: 0)
                XCTAssertNil(result.issue, command)
                let header = "r\(i)\(j)"
                let table = try XCTUnwrap(result.reports.first?.minitabTables?.first { $0.headers.contains(header) })
                let row = try XCTUnwrap(table.rows.first)
                XCTAssertEqual(try XCTUnwrap(row[row.count - 2].number), statistic, accuracy: 1e-14)
                XCTAssertEqual(try XCTUnwrap(row.last?.number), p, accuracy: 1e-10)
                XCTAssertEqual(result.worksheet.columns.last?.numbers, [0, 0, 0, 0, 0, 0, 0, p < 0.05 ? 1 : 0])
            }
        }
        for options in ["DIXON 0 1", "DIXON 1 0;\nGRUBBS"] {
            let result = try SessionCommands.execute("OUTLIER C1;\n\(options);\nSINDICATOR C2.", workbook: book, sheetID: 0)
            XCTAssertNotNil(result.issue)
            XCTAssertEqual(result.workbook, book)
        }
    }

    func testGroupedGrubbsMarksOriginalRowsAndRestoresGraph() throws {
        let book = try DelimitedWorkbook.read(
            Data("X,Group\n1,A\n*,A\n2,B\n1.05,A\n2.2,B\n2.1,B\n100,A\n1.1,A\n2.3,B".utf8),
            name: "Outliers")
        let command = """
        OUTLIER C1;
          BY C2;
          ALTERNATIVE 1;
          GOUTLIERPLOT;
          SINDICATOR C3.
        """
        let session = try SessionCommands.execute(command, workbook: book, sheetID: 0)
        XCTAssertNil(session.issue)
        let report = try XCTUnwrap(session.reports.first)
        let test = try XCTUnwrap(report.minitabTables?.first { $0.title == "Критерий Граббса" })
        XCTAssertEqual(test.rows.map { $0[1] }, [.text("A"), .text("B")])
        XCTAssertEqual(test.rows.map { $0[2] }, [.number(4), .number(4)])
        XCTAssertTrue((test.rows[0].last?.number ?? 1) < 0.05)
        XCTAssertTrue((test.rows[1].last?.number ?? 0) >= 0.05)
        XCTAssertEqual(session.worksheet.columns.last?.numbers, [0, 0, 0, 0, 0, 0, 1, 0, 0])

        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: url) }
        let project = SigmaProject(workbook: session.workbook, runs: [report])
        try MinitabProjectWriting.encode(SigmaProject.decode(project.encode())).write(to: url)
        let reopened = try WorkbookReading.openProject(url)
        let plots = reopened.runs.first?.minitabTables?.compactMap(OutlierTest.Plot.init(table:))
        XCTAssertEqual(plots?.map { $0.points.map(\.row) }, [[1, 4, 7, 8], [3, 5, 6, 9]])
        XCTAssertEqual(plots?.flatMap(\.points).filter(\.outlier).map(\.row), [7])
        XCTAssertEqual(reopened.workbook.sheets.first?.columns.last?.numbers, session.worksheet.columns.last?.numbers)

        let suppressed = try SessionCommands.execute("OUTLIER C1;\nNODEFAULT;\nTMETHOD.", workbook: book, sheetID: 0)
        XCTAssertEqual(suppressed.reports.first?.minitabTables?.compactMap(\.title), ["Метод"])
        let invalid = try SessionCommands.execute("OUTLIER C1;\nALPHA 1;\nSINDICATOR C3.", workbook: book, sheetID: 0)
        XCTAssertNotNil(invalid.issue)
        XCTAssertEqual(invalid.workbook, book)
    }
}
