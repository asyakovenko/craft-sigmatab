import XCTest
@testable import SigmaCore

final class LowessTimeSeriesTests: XCTestCase {
    func testRobustFitMatchesIndependentReferenceAndCancels() throws {
        var values: [Double] = (0..<25).map { index in
            let time = Double(index)
            return 30.0 + 0.7 * time + 2.0 * sin(time / 3.0)
        }
        values[12] += 95
        let x = Array(values.indices)
        let ordinary = try Lowess.fit(values, positions: x, options: .init(fraction: 0.6, steps: 0), cancellation: {})
        let robust = try Lowess.fit(values, positions: x, options: .init(fraction: 0.6, steps: 2), cancellation: {})
        XCTAssertEqual(ordinary.values[12], 49.128208353863215, accuracy: 2e-11)
        XCTAssertEqual(robust.values[12], 37.67342101691547, accuracy: 2e-11)
        XCTAssertEqual(robust.values[0], 30.930736504511387, accuracy: 2e-11)
        XCTAssertEqual(robust.values[24], 49.23432879384701, accuracy: 2e-11)
        XCTAssertFalse(robust.interpolated)
        XCTAssertThrowsError(try Lowess.fit(values, positions: x, options: .init()) { throw CancellationError() })
    }

    func testStockPriceSeparateYDomainsAndPublishedInputs() throws {
        guard let directory = ProcessInfo.processInfo.environment["MINITAB_TSPLOT_SAMPLES"] else {
            throw XCTSkip("MINITAB_TSPLOT_SAMPLES is not set")
        }
        let book = try WorkbookReading.read(URL(fileURLWithPath: directory).appendingPathComponent("StockPrice.MWX"))
        let sheet = try XCTUnwrap(book.sheets.first)
        let result = try SessionCommands.execute("""
            TSPLOT C1-C2;
              OVERLAY;
              SCALE 2;
                SECSCALE C2;
              AXLABEL 2 'Company A';
              AXLABEL 2 'Company B';
                SECSCALE;
              REFERENCE 2 65;
                SECSCALE;
              LOWESS;
                F 0.5;
                NSTEPS 2;
                FITS C3-C4;
                RESIDUALS C5-C6.
            """, workbook: book, sheetID: sheet.id)
        XCTAssertNil(result.issue)
        let graph = try XCTUnwrap(result.reports.first?.timeSeriesPlot)
        let fit = try XCTUnwrap(graph.smoothers?.first)
        XCTAssertEqual(fit.options, .init())
        XCTAssertEqual(try XCTUnwrap(fit.values[0][8]), 40.27975936887897, accuracy: 2e-11)
        XCTAssertEqual(try XCTUnwrap(fit.values[1][23]), 61.305271158621665, accuracy: 2e-11)
        XCTAssertEqual(graph.options.yTitle, "Company A")
        XCTAssertEqual(graph.options.secondaryY?.title, "Company B")
        XCTAssertEqual(graph.options.secondaryY?.references, [65])
        XCTAssertEqual(graph.yDomain(indices: [0, 1], facet: graph.facets[0], secondary: false), 36.25...45.5)
        XCTAssertEqual(graph.yDomain(indices: [0, 1], facet: graph.facets[0], secondary: true)?.upperBound, 65)
        XCTAssertEqual(try XCTUnwrap(result.worksheet.columns[2].sampleNumbers[8]), 40.27975936887897, accuracy: 2e-11)
        XCTAssertEqual(try XCTUnwrap(result.worksheet.columns[4].sampleNumbers[8]), 41.5 - 40.27975936887897, accuracy: 2e-11)
        let project = SigmaProject(workbook: result.workbook, runs: result.reports)
        let reopened = try SigmaProject.decode(project.encode())
        XCTAssertEqual(reopened, project)
        XCTAssertFalse(reopened.isOutdated(reopened.runs[0]))
    }

    func testLayerGroupsAndFilteredRowsAreRestoredInWorksheetOrder() throws {
        let book = workbook()
        let result = try SessionCommands.execute("""
            TSPLOT C1;
              LOWESS C2;
                F 1;
                NSTEPS 0;
                FITS C3;
              LOWESS;
                F 0.5;
                NSTEPS 1;
                RESI C4;
              EXCLUDE;
                ROWS 2;
                GAPS.
            """, workbook: book, sheetID: 1)
        XCTAssertNil(result.issue)
        let graph = try XCTUnwrap(result.reports.first?.timeSeriesPlot)
        let layers = try XCTUnwrap(graph.smoothers)
        XCTAssertEqual(layers.count, 2)
        XCTAssertEqual(layers[0].groupIDs, [0, 0, 1, 1, 0, 0, 0])
        XCTAssertNil(layers[1].groupIDs)
        assertOptional(layers[0].values[0], expected: [1, nil, 100, 102, 5, 6, nil])
        assertOptional(result.worksheet.columns[2].sampleNumbers, expected: [1, nil, 100, 102, 5, 6, nil])
        XCTAssertNil(result.worksheet.columns[3].sampleNumbers[1])
        XCTAssertNil(layers[1].values[0][6])
        XCTAssertEqual(result.lastColumnID, "C4")
    }

    func testInvalidAxisAndSmootherRequestsDoNotModifyWorksheet() throws {
        let book = workbook()
        for command in [
            "TSPLOT C1;\nLOWESS;\nF 1.01.",
            "TSPLOT C1;\nLOWESS;\nNSTEPS 11.",
            "TSPLOT C1;\nFITS C3.",
            "TSPLOT C1;\nLOWESS;\nFITS C3;\nRESI C3.",
            "TSPLOT C1;\nOVERLAY;\nSCALE 2;\nSECSCALE C1.",
            "TSPLOT C1;\nAXLABEL 2 'Правая';\nSECSCALE."
        ] {
            let result = try SessionCommands.execute(command, workbook: book, sheetID: 1)
            XCTAssertNotNil(result.issue, command)
            XCTAssertTrue(result.reports.isEmpty && result.graphExports.isEmpty, command)
            XCTAssertEqual(result.workbook, book, command)
        }
    }

    private func assertOptional(_ actual: [Double?], expected: [Double?], file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(actual.count, expected.count, file: file, line: line)
        for (left, right) in zip(actual, expected) {
            if let left, let right { XCTAssertEqual(left, right, accuracy: 1e-11, file: file, line: line) }
            else { XCTAssertEqual(left, right, file: file, line: line) }
        }
    }

    private func workbook() -> Workbook {
        let sheet = Worksheet(id: 1, name: "Стадии", rowCount: 7, columns: [
            Column(id: "C1", name: "Числовой ряд", kind: .numeric,
                   values: [.number(1), .number(2), .number(100), .number(102), .number(5), .number(6), .missing], storedRowCount: 7),
            Column(id: "C2", name: "Группа", kind: .text, values: ["A", "A", "B", "B", "A", "A", "A"].map(Cell.text))
        ])
        return Workbook(name: "Стадии", sheets: [sheet])
    }
}
