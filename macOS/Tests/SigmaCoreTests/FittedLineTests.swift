import XCTest
@testable import SigmaCore

final class FittedLineTests: XCTestCase {
    func testResidualHistogramFollowsRTypeAndMissingRowsAfterReopen() throws {
        // At x = ±1 each group has the same seven errors. SSE = 24, h = 1/7, df = 12.
        let errors: [Double] = [-2, -2, -1, -1, -1, -1, 0, 0, 1, 1, 1, 1, 2, 2]
        let x = errors.indices.map { $0.isMultiple(of: 2) ? -1.0 : 1.0 }
        let y = x.indices.map { 10 + 3 * x[$0] + errors[$0] }
        let sheet = Worksheet(id: 1, name: "W", rowCount: 16, columns: [
            Column(id: "C1", name: "Y", kind: .numeric, values: y.map(Cell.number) + [.missing, .number(500)]),
            Column(id: "C2", name: "X", kind: .numeric, values: x.map(Cell.number) + [.number(1), .missing])
        ])
        for kind in FittedLine.Residual.allCases {
            let cmd = "FITLINE C1 C2;\nGHISTOGRAM;\nGORDER;\nRTYPE \(kind.rawValue)."
            let output = try SessionCommands.execute(cmd, workbook: Workbook(name: "W", sheets: [sheet]), sheetID: 1)
            XCTAssertNil(output.issue, cmd)
            let saved = SigmaProject(workbook: output.workbook, runs: output.reports)
            let restored = try SigmaProject.decode(saved.encode())
            let line = try XCTUnwrap(restored.runs.first?.fittedLine)
            XCTAssertEqual(line.panels, saved.runs.first?.fittedLine?.panels)
            let points = try XCTUnwrap(line.panels.first { $0.title == FittedLine.Diagnostic.order.title }?.points)
            let expected = errors.map { error -> Double in
                switch kind {
                case .raw: return error
                case .standardized: return error / sqrt(12.0 / 7)
                case .deleted: return error * sqrt(11 / (144.0 / 7 - error * error))
                }
            }
            XCTAssertEqual(points.map(\.id), Array(1...14))
            for (point, residual) in zip(points, expected) {
                XCTAssertEqual(point.y, residual, accuracy: 1e-12, cmd)
            }
            let bins = try XCTUnwrap(line.panels.first?.histogram)
            XCTAssertEqual(bins.reduce(0) { $0 + $1.count }, 14, cmd)
            for (i, bin) in bins.enumerated() {
                XCTAssertLessThan(bin.lower, bin.upper)
                if i > 0 { XCTAssertEqual(bin.lower, bins[i - 1].upper) }
                let frequency = expected.filter { $0 >= bin.lower && ($0 < bin.upper || (i == bins.count - 1 && $0 == bin.upper)) }
                XCTAssertEqual(bin.count, frequency.count, "\(cmd) \(bin)")
            }
        }
    }

    func testRegressionBlocksLiveModelAndPreservesHistoricalInferenceInMPX() throws {
        let sheet = Worksheet(id: 1, name: "Regression", rowCount: 6, columns: [
            Column(id: "C1", name: "Y", kind: .numeric, values: [3, 8, 9, 10, 17, 21].map(Cell.number)),
            Column(id: "C2", name: "X", kind: .numeric, values: [1, 2, 3, 4, 5, 6].map(Cell.number))
        ])
        let book = Workbook(name: sheet.name, sheets: [sheet])
        let result = try SessionCommands.execute("""
            REGRESS;
              RESPONSE C1;
              CONTINUOUS C2.
            """, workbook: book, sheetID: sheet.id)
        XCTAssertNil(result.issue)
        let fitted = try XCTUnwrap(result.reports.first?.regression)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: url) }
        let records = try roundTripLinearRecords(result.reports, in: sheet)
        XCTAssertNotNil(records.first?.storedLinearRegression)
        try writeHistoricalReport(SigmaProject(workbook: book, runs: result.reports), to: url)
        let reopened = try WorkbookReading.openProject(url)
        XCTAssertFalse(reopened.runs.contains { $0.storedLinearRegression != nil })
        let archived = try XCTUnwrap(reopened.runs.first { $0.title == "Линейная регрессия" })
        XCTAssertTrue(reopened.isOutdated(archived))
        let table = try XCTUnwrap(archived.minitabTables?.first { $0.title == "Коэффициенты" })
        XCTAssertEqual(table.headers, ["Член модели", "Оценка", "SE", "t", "p", "VIF"])
        XCTAssertEqual(table.rows.map { $0[4].number }, fitted.coefficients.map(\.p))
        XCTAssertEqual(archived.minitabSourceColumns, ["C1", "C2"])
        XCTAssertTrue(archived.minitabTables?.contains { $0.title == "ANOVA" } == true)
    }

    func testPublishedParticleBoardAndCommandOutput() throws {
        guard let folder = ProcessInfo.processInfo.environment["MINITAB_FITTED_LINE_SAMPLES"] else {
            throw XCTSkip("MINITAB_FITTED_LINE_SAMPLES is not set")
        }
        let file = URL(fileURLWithPath: folder).appendingPathComponent("ParticleBoard.MWX")
        let workbook = try WorkbookReading.read(file)
        let outcome = try SessionCommands.execute("""
            FITLINE C2 C1;
              POLY 2;
              CI;
              PI;
              GFOURPACK;
              GVARIABLE C3;
              FITS C4;
              RESIDUALS C5;
              COEFFICIENTS C6;
              TITLE "Particle board";
              WTITLE "ParticleBoard";
              GSAVE "ParticleBoard.png";
              PNGC.
            """, workbook: workbook, sheetID: 0)
        XCTAssertNil(outcome.issue)
        let run = try XCTUnwrap(outcome.reports.first)
        let line = try XCTUnwrap(run.fittedLine)
        XCTAssertEqual(run.title, "ParticleBoard")
        XCTAssertEqual(line.graphTitle, "Particle board")
        XCTAssertEqual(line.observed.count, 29)
        XCTAssertEqual(line.fit.errorDF, 26)
        XCTAssertEqual(line.fit.s, 7.56342, accuracy: 0.00001)
        XCTAssertEqual(line.fit.rSquared, 0.8913, accuracy: 0.00005)
        XCTAssertEqual(line.fit.adjustedRSquared, 0.8829, accuracy: 0.00005)
        XCTAssertEqual(line.coefficients[0], 12.70, accuracy: 0.005)
        XCTAssertEqual(line.coefficients[1], -1.517, accuracy: 0.00051)
        XCTAssertEqual(line.coefficients[2], 0.1622, accuracy: 0.000051)
        XCTAssertEqual(line.sequential.map(\.df), [1, 1])
        XCTAssertEqual(try XCTUnwrap(line.sequential.first?.f), 146.86, accuracy: 0.0051)
        XCTAssertEqual(try XCTUnwrap(line.sequential.last?.f), 11.13, accuracy: 0.0051)
        XCTAssertEqual(line.panels.count, 5)
        let midpoint = line.curve[60].prediction
        XCTAssertLessThan(midpoint.predictionLower, midpoint.meanLower)
        XCTAssertGreaterThan(midpoint.predictionUpper, midpoint.meanUpper)
        XCTAssertEqual(outcome.worksheet.columns[3].values[0].number, line.fit.observations[0].fitted)
        XCTAssertEqual(outcome.worksheet.columns[4].values[0].number, line.fit.observations[0].residual)
        XCTAssertEqual(outcome.worksheet.columns[5].values.prefix(3).compactMap(\.number), line.coefficients)
        XCTAssertEqual(outcome.graphExports.first?.path, "ParticleBoard.png")
        guard case .fittedLine(_, .png, nil)? = outcome.graphExports.first?.plot else { return XCTFail("Expected FITLINE export") }
        let project = SigmaProject(workbook: outcome.workbook, runs: outcome.reports)
        XCTAssertEqual(try SigmaProject.decode(project.encode()), project)
    }

    func testLogCubicUsesOriginalCoordinatesAndSurvivesMPXExchange() throws {
        let x = [1.0, 2, 3, 5, 8, 13, 21, 34, 54]
        let y = [1.2, 2.7, 2.9, 5.2, 7.5, 11.0, 16.3, 30.1, 48.5]
        let columns = [Column(id: "C1", name: "X", kind: .numeric, values: x.map(Cell.number) + [.number(-5)]),
                       Column(id: "C2", name: "Y", kind: .numeric, values: y.map(Cell.number) + [.missing])]
        let sheet = Worksheet(id: 0, name: "Log", rowCount: 10, columns: columns)
        let workbook = Workbook(name: sheet.name, sheets: [sheet])
        let program = """
            FITLINE C2 C1;
              POLY 3;
              LOGX;
              LOGY;
              XSCALE;
              YSCALE;
              CI;
              PI;
              CONFIDENCE 90;
              GFITS;
              RTYPE 3;
              FITS C3;
              RESIDUALS C4;
              BFITS C5;
              BRESIDUALS C6.
            """
        let result = try SessionCommands.execute(program, workbook: workbook, sheetID: 0)
        XCTAssertNil(result.issue)
        let line = try XCTUnwrap(result.reports.first?.fittedLine)
        XCTAssertEqual(line.fit.missing, 1)
        XCTAssertEqual(line.curve.first?.x, 1)
        XCTAssertEqual(try XCTUnwrap(line.curve.last?.x), 54, accuracy: 1e-10)
        XCTAssertEqual(line.panels.first?.points.count, 9)
        XCTAssertTrue(line.options.logXScale && line.options.logYScale)
        let t = 0.5 * log10(54)
        let polynomial = line.coefficients.enumerated().reduce(0.0) { $0 + $1.element * pow(t, Double($1.offset)) }
        XCTAssertEqual(line.curve[60].prediction.value, pow(10, polynomial), accuracy: 1e-10)
        let fit = try XCTUnwrap(result.worksheet.columns[2].values[0].number)
        let back = try XCTUnwrap(result.worksheet.columns[4].values[0].number)
        XCTAssertEqual(back, pow(10, fit), accuracy: 1e-12)
        XCTAssertEqual(try XCTUnwrap(result.worksheet.columns[5].values[0].number), y[0] - back, accuracy: 1e-12)
        XCTAssertEqual(result.worksheet.columns[2].values[9], .missing)

        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: url) }
        let project = SigmaProject(workbook: result.workbook, runs: result.reports)
        try MinitabProjectWriting.encode(project).write(to: url)
        let reopened = try WorkbookReading.openProject(url)
        let restored = try XCTUnwrap(reopened.runs.first)
        XCTAssertEqual(restored.fittedLine, line)
        XCTAssertEqual(restored.inputs, ["Y", "X"])
        XCTAssertEqual(restored.minitabTables, result.reports[0].minitabTables)
        XCTAssertFalse(reopened.isOutdated(restored))

        var edited = reopened
        edited.workbook.sheets[0].columns[1].values[0] = .number(8)
        edited.workbook.sheets[0].dataRevision = UUID()
        try MinitabProjectWriting.encode(edited).write(to: url)
        let historical = try WorkbookReading.openProject(url)
        let prior = try XCTUnwrap(historical.runs.first)
        XCTAssertEqual(prior.fittedLine, line)
        XCTAssertEqual(prior.title, result.reports[0].title)
        XCTAssertTrue(historical.isOutdated(prior))
    }
}
