import XCTest
@testable import SigmaCore

final class ItemAnalysisTests: XCTestCase {
    func testPublishedCustomerSatisfactionRawAndStandardized() throws {
        guard let root = ProcessInfo.processInfo.environment["MINITAB_ITEM_SAMPLES"] else {
            throw XCTSkip("MINITAB_ITEM_SAMPLES is not set")
        }
        let input = URL(fileURLWithPath: root).appendingPathComponent("CustomerSatisfaction.MWX")
        let sheet = try XCTUnwrap(WorkbookReading.read(input).sheets.first)
        let raw = try ItemAnalysis.fit(sheet.columns, sections: [.standard, .covariance, .matrixPlot])
        XCTAssertEqual(raw.variables, ["Item 1", "Item 2", "Item 3"])
        XCTAssertEqual(raw.count, 50)
        XCTAssertEqual(raw.excluded, 0)
        XCTAssertEqual(try XCTUnwrap(raw.alpha), 0.9550097070988438, accuracy: 1e-12)
        XCTAssertEqual(raw.total.mean, 8.94, accuracy: 1e-12)
        XCTAssertEqual(raw.total.deviation, 3.8087439677989514, accuracy: 1e-12)
        XCTAssertEqual(raw.covariance[0][1], 1.5567346938775517, accuracy: 1e-12)
        XCTAssertEqual(try XCTUnwrap(raw.correlation[0][1]), 0.9026442519159947, accuracy: 1e-12)
        XCTAssertEqual(raw.observations?.map(\.count), [50, 50, 50])
        let expected: [[Double]] = [
            [5.780, 2.613, 0.9166, 0.8447, 0.9268],
            [6.100, 2.525, 0.9134, 0.8413, 0.9277],
            [6.000, 2.563, 0.8870, 0.7869, 0.9476]
        ]
        for (index, omission) in raw.omissions.enumerated() {
            let values = expected[index]
            XCTAssertEqual(omission.summary.mean, values[0], accuracy: 0.0005)
            XCTAssertEqual(omission.summary.deviation, values[1], accuracy: 0.0005)
            XCTAssertEqual(try XCTUnwrap(omission.adjustedCorrelation), values[2], accuracy: 0.00005)
            XCTAssertEqual(try XCTUnwrap(omission.multipleRSquared), values[3], accuracy: 0.00005)
            XCTAssertEqual(try XCTUnwrap(omission.alpha), values[4], accuracy: 0.00005)
        }
        let standardized = try ItemAnalysis.fit(sheet.columns, standardized: true)
        XCTAssertEqual(try XCTUnwrap(standardized.alpha), 0.9556059306173262, accuracy: 1e-12)
        XCTAssertEqual(standardized.total, raw.total)
        XCTAssertEqual(standardized.omissions[0].summary.mean, 0)
        XCTAssertEqual(standardized.omissions[0].summary.deviation, 1.9305898149473026, accuracy: 1e-12)
        XCTAssertEqual(try XCTUnwrap(standardized.omissions[0].adjustedCorrelation), 0.9165317989458062, accuracy: 1e-12)
    }

    func testCompleteCasesNegativeAlphaAndRankDeficientItems() throws {
        let sheet = try sheet("A,B,C\n1,2,1\n2,4,0\n3,6,1\n4,,0\n")
        let fit = try ItemAnalysis.fit(sheet.columns)
        XCTAssertEqual(fit.count, 3)
        XCTAssertEqual(fit.excluded, 1)
        XCTAssertEqual(fit.omissions[0].multipleRSquared, 1)
        XCTAssertEqual(fit.omissions[1].multipleRSquared, 1)
        XCTAssertEqual(try XCTUnwrap(fit.omissions[2].multipleRSquared), 0, accuracy: 1e-12)

        let anti = try self.sheet("A,B\n1,4\n2,3\n3,1\n")
        let negative = try ItemAnalysis.fit(anti.columns)
        XCTAssertLessThan(try XCTUnwrap(negative.alpha), 0)
        XCTAssertNil(negative.omissions[0].alpha)
        XCTAssertEqual(try XCTUnwrap(negative.omissions[0].adjustedCorrelation),
                       try XCTUnwrap(negative.correlation[0][1]), accuracy: 1e-12)
        let constant = try self.sheet("A,B\n1,4\n2,4\n3,4\n")
        XCTAssertThrowsError(try ItemAnalysis.fit(constant.columns, standardized: true))
        XCTAssertNil(try ItemAnalysis.fit(constant.columns).correlation[0][1])
        XCTAssertThrowsError(try ItemAnalysis.fit(sheet.columns, cancellation: { throw CancellationError() })) {
            XCTAssertTrue($0 is CancellationError)
        }
    }

    func testSessionSelectionAndArchiveRoundTrip() throws {
        let sheet = try sheet("A,B,C\n1,2,3\n2,3,3\n3,4,4\n4,4,5\n")
        let workbook = Workbook(name: "Шкала", sheets: [sheet])
        let command = try SessionCommands.execute("""
            ITEM C1-C3;
              STAN;
              RALP;
              RCOV;
              GMAT.
            """, workbook: workbook, sheetID: sheet.id)
        XCTAssertNil(command.issue)
        XCTAssertEqual(command.workbook, workbook)
        let run = try XCTUnwrap(command.reports.first)
        let result = try XCTUnwrap(run.itemAnalysis)
        XCTAssertEqual(result.sections, [.alpha, .covariance, .matrixPlot])
        XCTAssertTrue(result.standardized)
        XCTAssertEqual(result.observations?.count, 3)
        XCTAssertTrue(result.omissions.isEmpty)
        let project = SigmaProject(workbook: command.workbook, runs: command.reports)
        XCTAssertEqual(try SigmaProject.decode(project.encode()), project)
        for script in ["ITEM C1-C3;\n RALPHA 1.", "ITEM C1-C3;\n RCOR;\n RCOR."] {
            let invalid = try SessionCommands.execute(script, workbook: workbook, sheetID: sheet.id)
            XCTAssertNotNil(invalid.issue)
            XCTAssertTrue(invalid.reports.isEmpty)
        }
    }

    func testLowessLinearFitAndDuplicateNearestNeighbors() throws {
        let x = [0.0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11]
        let line = try Lowess.fit(x: x, y: x.map { 1 + 2 * $0 })
        XCTAssertEqual(line.map(\.x), x)
        for point in line { XCTAssertEqual(point.y, 1 + 2 * point.x, accuracy: 1e-10) }

        let discrete = try Lowess.fit(x: [0, 0, 0, 0, 0, 1, 2], y: [1, 2, 2, 2, 3, 6, 8])
        XCTAssertEqual(discrete.map(\.x), [0, 1, 2])
        XCTAssertEqual(discrete[0].y, 2, accuracy: 1e-10)
        XCTAssertEqual(discrete[2].y, 8, accuracy: 1e-10)
        XCTAssertThrowsError(try Lowess.fit(x: x, y: x, cancellation: { throw CancellationError() }))
    }

    private func sheet(_ csv: String) throws -> Worksheet {
        try XCTUnwrap(DelimitedWorkbook.read(Data(csv.utf8), name: "Шкала").sheets.first)
    }
}
