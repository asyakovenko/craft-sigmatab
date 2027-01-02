import XCTest
@testable import SigmaCore

final class SeriesPreparationTests: XCTestCase {
    func testMovingForecastDoesNotDependOnObservationsAfterOrigin() throws {
        for scale in [1.0, 0x1p50] {
            for tail in [15.0, 22.0] {
                let x = Array(repeating: Cell.number(15 * scale), count: 23) + [.number(tail * scale)]
                let source = Column(id: "C1", name: "X", kind: .numeric, values: x)
                for width in [1, 2, 5, 8] {
                    var options = MovingAverage.Options(length: width)
                    options.origin = 11
                    options.horizon = 2
                    let fit = try MovingAverage.fit(source, options: options)
                    XCTAssertEqual(fit.forecasts.map(\.value), [15 * scale, 15 * scale])
                    XCTAssertEqual(fit.fits[11], 15 * scale)
                    XCTAssertEqual(fit.residuals[11], 0)
                    XCTAssertEqual(fit.residuals[23], (tail - 15) * scale)
                }
            }
        }
    }

    func testCenteredWindowRoundsOnlyAfterCombiningBothHalves() throws {
        let next = 1.0.nextUp
        let actual: [Double?] = [1, next, next, nil, 1, next, next]
        let result = try MovingAverage.averages(actual, width: 2, centered: true, cancellation: {})
        XCTAssertEqual(result.trailing, [nil, 1, next, nil, nil, 1, next])
        XCTAssertEqual(result.smoothed, [nil, next, nil, nil, nil, next, nil])
    }

    func testResidualHistogramIncludesTiesAndExcludesGapsAfterReopen() throws {
        // A one-step window yields successive differences. The gap also removes the following fit.
        let input: [Cell] = [8, 6, 5, 5, 6].map(Cell.number) + [.missing] + [4, 6, 7, 7, 6].map(Cell.number)
        let expected: [Double?] = [nil, -2, -1, 0, 1, nil, nil, 2, 1, 0, -1]
        let column = Column(id: "C1", name: "Y", kind: .numeric, values: input)
        let sheet = Worksheet(id: 1, name: "W", rowCount: input.count, columns: [column])
        let output = try SessionCommands.execute("MA C1 1;\nGHISTOGRAM;\nRESIDUALS C2.",
                                                 workbook: Workbook(name: "W", sheets: [sheet]), sheetID: 1)
        XCTAssertNil(output.issue)
        let saved = SigmaProject(workbook: output.workbook, runs: output.reports)
        let restored = try SigmaProject.decode(saved.encode())
        let result = try XCTUnwrap(restored.runs.first?.movingAverage)
        XCTAssertEqual(result.residuals, expected)
        XCTAssertEqual(restored.workbook.sheets.first?.columns.last?.sampleNumbers, expected)
        let bins = try XCTUnwrap(result.diagnostics?.histogram)
        XCTAssertEqual(bins, saved.runs.first?.movingAverage?.diagnostics?.histogram)
        XCTAssertEqual(bins.map(\.lower), [-2, -1, 0, 1])
        XCTAssertEqual(bins.map(\.upper), [-1, 0, 1, 2])
        XCTAssertEqual(bins.map(\.count), [1, 2, 2, 3])
        let flat = Column(id: "C1", name: "Y", kind: .numeric, values: Array(repeating: .number(2), count: 5))
        let exact = try MovingAverage.fit(flat, options: .init(length: 1), residualPlots: [.histogram])
        XCTAssertEqual(exact.diagnostics?.histogram, [HistogramBin(lower: -0.5, upper: 0.5, count: 4)])
        let empty = try MovingAverage.fit(flat, options: .init(length: 5), residualPlots: [.histogram])
        XCTAssertEqual(empty.diagnostics?.histogram, [])
    }

    func testPublishedMovingAverageExample() throws {
        let book = try read("ToothpasteSales.MWX")
        let sheet = try XCTUnwrap(book.sheets.first)
        let command = """
            MA 'Sales' 2;
              FORECASTS 6;
              GFOURPACK;
              GVARIABLE C2;
              SMOOTHED C3;
              FITS C4;
              RESIDUALS C5;
              FSTORE C6;
              LOWER C7;
              UPPER C8.
            """
        let execution = try SessionCommands.execute(command, workbook: book, sheetID: sheet.id)
        XCTAssertNil(execution.issue)
        let report = try XCTUnwrap(execution.reports.first?.movingAverage)
        XCTAssertEqual(report.actual.count, 101)
        XCTAssertEqual(try XCTUnwrap(report.mape), 8.8780, accuracy: 0.00005)
        XCTAssertEqual(try XCTUnwrap(report.mad), 2.9242, accuracy: 0.00005)
        XCTAssertEqual(try XCTUnwrap(report.msd), 13.8308, accuracy: 0.00005)
        XCTAssertEqual(report.forecasts.map(\.period), Array(102...107))
        for forecast in report.forecasts {
            XCTAssertEqual(forecast.value, 60, accuracy: 1e-12)
            XCTAssertEqual(forecast.lower, 52.7109, accuracy: 0.00005)
            XCTAssertEqual(forecast.upper, 67.2891, accuracy: 0.00005)
        }
        let diagnostics = try XCTUnwrap(report.diagnostics)
        XCTAssertEqual(diagnostics.histogram?.reduce(0) { $0 + $1.count }, 99)
        XCTAssertEqual(diagnostics.normal?.count, 99)
        XCTAssertTrue(diagnostics.showFits && diagnostics.showOrder)
        XCTAssertEqual(diagnostics.variables.first?.values, sheet.columns[1].numbers)
        let stored = execution.worksheet.columns
        XCTAssertEqual(stored.last?.sampleNumbers.count, 6)
        XCTAssertEqual(stored[3].sampleNumbers, report.fits)
        XCTAssertEqual(stored[4].sampleNumbers, report.residuals)
        XCTAssertEqual(stored[5].sampleNumbers, report.forecasts.map(\.value))
        let project = SigmaProject(workbook: execution.workbook, runs: execution.reports)
        let restored = try SigmaProject.decode(project.encode())
        XCTAssertEqual(restored, project)
        XCTAssertFalse(restored.isOutdated(restored.runs[0]))
    }

    func testMLAGSettingsSurviveMPXWithoutRecalculatingTheColumns() throws {
        let names = ["Energy — East", "West"]
        let columns = names.enumerated().map { index, name in
            Column(id: "C\(index + 1)", name: name, kind: .numeric, values: [1, 2, 4, 8, 16].map(Cell.number))
        }
        let sheet = Worksheet(id: 1, name: "Usage", rowCount: 5, columns: columns)
        let result = try SessionCommands.execute("""
            MLAG;
              ROOT C1;
              LAGS 3 1;
              ROOT C2;
              LAGS 2;
              NWORKSHEET;
              TMETHOD.
            """, workbook: Workbook(name: sheet.name, sheets: [sheet]), sheetID: 1)
        XCTAssertNil(result.issue)
        let original = try XCTUnwrap(result.reports.first)
        var project = SigmaProject(workbook: result.workbook, runs: result.reports)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: url) }
        for stale in [false, true] {
            if stale { project.workbook.sheets[0].dataRevision = UUID() }
            let file = try MinitabProjectWriting.fileContents(project)
            XCTAssertNil(file.compatibilityWarning)
            try file.data.write(to: url)
            project = try WorkbookReading.openProject(url)
            XCTAssertEqual(project.runs.count, 1)
            let saved = try XCTUnwrap(project.runs.first)
            XCTAssertEqual(saved.inputs, names)
            XCTAssertEqual(saved.parameters, ["Energy — East — 3, 1", "West — 2"])
            XCTAssertEqual(saved.parameters, original.parameters)
            XCTAssertEqual(project.isOutdated(saved), stale)
            XCTAssertNil(saved.minitabTables)
            XCTAssertEqual(project.workbook.sheets.last?.columns.map(\.sampleNumbers),
                           result.workbook.sheets.last?.columns.map(\.sampleNumbers))
            XCTAssertTrue(try ResultOutputExport.plainText(saved).contains("Energy — East — 3, 1"))
        }
    }

    func testLagSettingsDoNotAbsorbUnrelatedOrMalformedTables() {
        let table = MinitabProjectTable(section: nil, title: "Параметры MLAG", headers: ["Исходный ряд", "Номера лагов"],
                                        rows: [[.text("Usage"), .text("2, 1")]])
        XCTAssertEqual(SeriesTransforms.savedLagSettings(in: [table])?.parameters, ["Usage — 2, 1"])
        XCTAssertNil(SeriesTransforms.savedLagSettings(in: [table, table]))
        for list in ["", "1, 1", "0", "1, 2.", "3, -1", "1, 2, 1000000"] {
            let other = MinitabProjectTable(section: nil, title: table.title, headers: table.headers,
                                            rows: [[.text("Usage"), .text(list)]])
            XCTAssertNil(SeriesTransforms.savedLagSettings(in: [other]))
        }
    }

    func testPublishedLagExampleAndWorksheetDestinations() throws {
        let book = try read("UtilityUsage.MWX")
        let sheet = try XCTUnwrap(book.sheets.first)
        let execution = try SessionCommands.execute("""
            DIFFERENCES 'Electric Charges' C2
            MLAG;
              ROOT 'Electric Charges';
              LAGS 1:2;
              AFTER;
              TMETHOD.
            MLAG;
              ROOT C1;
              LAGS 2;
              NWORKSHEET;
              INROOT.
            """, workbook: book, sheetID: sheet.id)
        XCTAssertNil(execution.issue)
        XCTAssertEqual(execution.worksheet.columns.map(\.name),
                       ["Electric Charges", "C2", "Electric Charges_Lag1", "Electric Charges_Lag2"])
        XCTAssertEqual(Array(execution.worksheet.columns[1].sampleNumbers.prefix(5)), [nil, -114, 234, 267, -277])
        XCTAssertEqual(Array(execution.worksheet.columns[2].sampleNumbers.prefix(5)), [nil, 1264, 1150, 1384, 1651])
        XCTAssertEqual(Array(execution.worksheet.columns[3].sampleNumbers.prefix(5)), [nil, nil, 1264, 1150, 1384])
        XCTAssertEqual(execution.workbook.sheets.last?.columns.map(\.name), ["Electric Charges", "Electric Charges_Lag2"])
        XCTAssertEqual(execution.reports.count, 1)
        XCTAssertTrue(execution.updatesFormulaModeOrAllSheets)
    }

    func testDifferenceAndMissingPositionsAcrossCommands() throws {
        let rates = Column(id: "C1", name: "Orders", kind: .numeric,
                           values: [.number(55), .number(45), .number(51), .number(38), .missing],
                           storedRowCount: 4)
        let dates = Column(id: "C2", name: "Day", kind: .dateSerial,
                           values: [.number(10), .number(11), .missing, .number(13), .missing], dateDisplay: .date)
        let book = Workbook(name: "Orders", sheets: [Worksheet(id: 1, name: "Orders", rowCount: 5, columns: [rates, dates])])
        let execution = try SessionCommands.execute("""
            DIFFERENCES C1 C3
            LAG 1 C2 C4
            FORMULA C5 = DIFFERENCES(C1, 2)
            LET C6 = LAG(C2)
            LET C1[3] = 50
            """, workbook: book, sheetID: 1)
        XCTAssertNil(execution.issue)
        XCTAssertEqual(execution.worksheet.columns[2].sampleNumbers, [nil, -10, 6, -13])
        XCTAssertEqual(execution.worksheet.columns[3].sampleNumbers, [nil, 10, 11, nil])
        XCTAssertEqual(execution.worksheet.columns[3].dateDisplay, .date)
        XCTAssertEqual(execution.worksheet.columns[4].sampleNumbers, [nil, nil, -5, -7])
        XCTAssertEqual(execution.worksheet.columns[5].sampleNumbers, [nil, 10, 11, nil])
        XCTAssertEqual(execution.worksheet.columns[5].dateDisplay, .date)
        let duplicate = try SessionCommands.execute("""
            MLAG;
              ROOT C1;
              LAGS 1:2 2;
              AFTER.
            """, workbook: book, sheetID: 1)
        XCTAssertNotNil(duplicate.issue)
        XCTAssertEqual(duplicate.workbook, book)
        let invalid = try SessionCommands.execute("MA C1 2;\n FITS C3;\n RESIDUALS C3.", workbook: book, sheetID: 1)
        XCTAssertNotNil(invalid.issue)
        XCTAssertEqual(invalid.workbook, book)
    }

    func testCenteringAndHistoricalOrigin() throws {
        let column = Column(id: "C1", name: "X", kind: .numeric, values: [4, 5, 8, 9, 10].map(Cell.number))
        var options = MovingAverage.Options(length: 2)
        options.centered = true
        options.origin = 4
        options.horizon = 3
        let even = try MovingAverage.fit(column, options: options)
        XCTAssertEqual(even.smoothed.map { $0.map { ($0 * 100).rounded() / 100 } }, [nil, 5.5, 7.5, 9, nil])
        XCTAssertEqual(even.fits.map { $0.map { ($0 * 100).rounded() / 100 } }, [nil, nil, 4.5, 6.5, 8.5])
        XCTAssertEqual(even.forecasts.map(\.period), [5, 6, 7])
        XCTAssertEqual(try XCTUnwrap(even.forecasts.first?.value), 8.5, accuracy: 1e-12)
        XCTAssertEqual(try XCTUnwrap(even.msd), 83.0 / 12, accuracy: 1e-12)
        options.length = 3
        options.horizon = 0
        options.origin = nil
        let odd = try MovingAverage.fit(column, options: options)
        XCTAssertEqual(odd.smoothed.map { $0.map { ($0 * 1_000).rounded() / 1_000 } }, [nil, 5.667, 7.333, 9, nil])
        var incomplete = column
        incomplete.values[2] = .missing
        let gap = try MovingAverage.fit(incomplete, options: .init(length: 2))
        XCTAssertEqual(gap.fits.map { $0.map { ($0 * 100).rounded() / 100 } }, [nil, nil, 4.5, nil, nil])
        XCTAssertThrowsError(try MovingAverage.fit(column, options: .init(length: Int.max)))
    }

    private func read(_ name: String) throws -> Workbook {
        guard let path = ProcessInfo.processInfo.environment["MINITAB_MOVING_AVERAGE_SAMPLES"] else {
            throw XCTSkip("MINITAB_MOVING_AVERAGE_SAMPLES is not set")
        }
        return try WorkbookReading.read(URL(fileURLWithPath: path).appendingPathComponent(name))
    }
}
