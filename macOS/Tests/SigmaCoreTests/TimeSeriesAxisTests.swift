import XCTest
@testable import SigmaCore

final class TimeSeriesAxisTests: XCTestCase {
    func testSessionBriefZeroStoresForecastsWithoutReports() throws {
        let column = Column(id: "C1", name: "Series", kind: .numeric,
                            values: [80, 103, 121, 83, 102, 125, 87, 106, 123, 90, 108, 128].map(Cell.number))
        let book = Workbook(name: "Series", sheets: [
            Worksheet(id: 1, name: "Data", rowCount: column.values.count, columns: [column])
        ])
        for method in ["TREND C1", "DECOMP C1 3", "MA C1 2", "SES C1;\nWEIGHT 0.5",
                       "DES C1;\nWEIGHTS 0.6 0.2", "TSWINT C1 3;\nADDITIVE;\nWEIGHTS 1 1 0"] {
            let command = method + ";\nFORECASTS 2;\nFSTORE C2."
            let normal = try SessionCommands.execute(command, workbook: book, sheetID: 1)
            XCTAssertNil(normal.issue, method)
            XCTAssertEqual(normal.reports.count, 1, method)
            let quiet = try SessionCommands.execute("BRIEF 0.\n" + command, workbook: book, sheetID: 1)
            XCTAssertNil(quiet.issue, method)
            XCTAssertTrue(quiet.reports.isEmpty, method)
            XCTAssertEqual(quiet.worksheet.columns.last?.id, "C2", method)
            XCTAssertEqual(quiet.worksheet.columns.last?.sampleNumbers,
                           normal.worksheet.columns.last?.sampleNumbers, method)
        }
    }

    func testCalendarSpacingAndLeapDayWithMultiLevelLabels() throws {
        let book = workbook()
        let monthly = try run("""
            MA C1 2;
              M 1:11/2;
              Y;
              START 1 1990;
              FORECASTS 3.
            """, in: book)
        let months = try XCTUnwrap(monthly.options.timeScale)
        XCTAssertEqual(months.titles, ["Месяц", "Год"])
        XCTAssertEqual((1...7).map { months.labels(for: $0) }, [
            ["1", "1990"], ["3", "1990"], ["5", "1990"], ["7", "1990"],
            ["9", "1990"], ["11", "1990"], ["1", "1991"]
        ])

        let seasonal = try SessionCommands.execute("""
            TSPLOT C1;
              MONTH 3:8/2;
              YEAR;
              START 5 2024.
            """, workbook: book, sheetID: 1)
        XCTAssertNil(seasonal.issue)
        let project = SigmaProject(workbook: seasonal.workbook, runs: seasonal.reports)
        let restored = try SigmaProject.decode(project.encode())
        let season = try XCTUnwrap(restored.runs.first?.timeSeriesPlot?.options.timeAxis.scale)
        XCTAssertEqual((1...5).map { season.labels(for: $0) },
                       [["5", "2024"], ["7", "2024"], ["3", "2025"], ["5", "2025"], ["7", "2025"]])

        let daily = try run("""
            MA C1 2;
              DAY;
              MONTH;
              YEAR;
              START 28 2 2024;
              FORECASTS 1.
            """, in: book)
        let dates = try XCTUnwrap(daily.options.timeScale)
        XCTAssertEqual(dates.labels(for: 2), ["29", "2", "2024"])
        XCTAssertEqual(dates.labels(for: 3), ["1", "3", "2024"])
        XCTAssertEqual(dates.labels(for: 5), ["3", "3", "2024"])
        let quarterly = try run("""
            MA C1 2;
              Q;
              Y;
              START 4 2024;
              INCREMENT 2.
            """, in: book)
        XCTAssertEqual(quarterly.options.timeScale?.labels(for: 2), ["2", "2025"])
    }

    func testIrregularMonthListSurvivesSessionHistoryReplay() throws {
        let book = workbook()
        let input = "TSPLOT C1;\nMONTH 2 5:7/2 12;\nYEAR;\nSTART 5 2024."
        let result = try SessionCommands.execute(input, workbook: book, sheetID: 1)
        XCTAssertNil(result.issue)
        var project = SigmaProject(workbook: book, runs: result.reports)
        project.sessionHistory = result.history
        let restored = try SigmaProject.decode(project.encode())
        let command = try XCTUnwrap(restored.sessionHistory.first?.text)
        let replay = try SessionCommands.execute(command, workbook: restored.workbook, sheetID: 1)
        let plot = try XCTUnwrap(replay.reports.first?.timeSeriesPlot)
        XCTAssertEqual(plot, restored.runs.first?.timeSeriesPlot)
        XCTAssertEqual((1...5).map { plot.options.timeAxis.scale?.labels(for: $0) },
                       [["5", "2024"], ["7", "2024"], ["12", "2024"], ["2", "2025"], ["5", "2025"]])
        for months in ["5 3", "2:5 5", "2 13"] {
            let invalid = try SessionCommands.execute("TSPLOT C1;\nMONTH " + months + ".", workbook: book, sheetID: 1)
            XCTAssertNotNil(invalid.issue)
            XCTAssertTrue(invalid.reports.isEmpty)
        }
    }

    func testSelectedMonthsDefaultToFirstMonthAndMatchingQuarter() throws {
        let season = try TimeSeriesAxis.CalendarScale(units: [.month, .quarter, .year],
                                                      overrides: [nil, nil, 2024], increment: 1, monthsInYear: [3, 5, 12])
        XCTAssertEqual((1...4).map { season.labels(for: $0) },
                       [["3", "1", "2024"], ["5", "2", "2024"], ["12", "4", "2024"], ["3", "1", "2025"]])
        for invalid in [[], [0], [13], [3, 3], [5, 3]] {
            XCTAssertThrowsError(try TimeSeriesAxis.CalendarScale(units: [.month], overrides: nil, increment: 1, monthsInYear: invalid))
        }
    }

    func testClockMidnightAndIndexStayAlignedWithPeriods() throws {
        let book = workbook()
        let minutes = try run("""
            MA C1 2;
              HH;
              MM;
              SS;
              START 23 59 30;
              INCREMENT 30;
              FORECASTS 1.
            """, in: book)
        let axis = try XCTUnwrap(minutes.options.timeScale)
        XCTAssertEqual(axis.labels(for: 1), ["23", "59", "30"])
        XCTAssertEqual(axis.labels(for: 2), ["00", "00", "00"])
        XCTAssertEqual(axis.labels(for: 5), ["00", "01", "30"])
        let index = try run("""
            MA C1 2;
              I;
              START -5;
              INCREMENT 2;
              FORECASTS 1.
            """, in: book)
        XCTAssertNil(index.options.timeScale)
        XCTAssertEqual(index.index(for: 5), 3)
        XCTAssertEqual(minutes.forecasts, index.forecasts)
    }

    func testMixedStampsRetainOriginalRowsAndExtraForecastLabelsAfterSave() throws {
        func date(_ value: String) -> Cell { WorksheetDates.parse(value).map(Cell.number) ?? .missing }
        let columns = [
            Column(id: "C2", name: "Дата", kind: .dateSerial,
                   values: [date("2024-02-27"), date("2024-02-28"), .missing, date("2024-03-01"), date("2024-03-02")], dateDisplay: .date),
            Column(id: "C3", name: "Смена", kind: .text, values: ["А", "Б", "В", "А", "Б"].map(Cell.text)),
            Column(id: "C4", name: "Партия", kind: .numeric, values: [100, 100, 101, 101, 102].map(Cell.number))
        ]
        let book = workbook(columns)
        let result = try SessionCommands.execute("""
            MA C1 2;
              STAMP C2-C4;
              FORECASTS 2;
              FSTORE C5.
            """, workbook: book, sheetID: 1)
        XCTAssertNil(result.issue)
        let project = SigmaProject(workbook: result.workbook, runs: result.reports)
        let reopened = try SigmaProject.decode(project.encode())
        let axis = try XCTUnwrap(reopened.runs.first?.movingAverage?.options.timeScale)
        XCTAssertEqual(axis.titles, ["Дата", "Смена", "Партия"])
        XCTAssertEqual(axis.labels(for: 1), ["2024-02-27", "А", "100"])
        XCTAssertEqual(axis.labels(for: 3), [nil, "В", "101"])
        XCTAssertEqual(axis.labels(for: 5), ["2024-03-02", "Б", "102"])
        XCTAssertEqual(axis.labels(for: 6), [nil, nil, nil])
        XCTAssertFalse(reopened.isOutdated(reopened.runs[0]))
        XCTAssertEqual(reopened.workbook.sheets[0].columns[4].sampleNumbers, [9.5, 9.5])
    }

    func testInvalidCoordinatesLeaveWorksheetIntact() throws {
        let stamp = Column(id: "C2", name: "Метки", kind: .numeric, values: [1, 2, 3, 4, 5].map(Cell.number))
        let short = Column(id: "C3", name: "Группа", kind: .text, values: [.text("А"), .text("Б"), .text("А"), .text("Б"), .missing])
        let book = workbook([stamp, short])
        for axis in ["STAMP C2;\nSTART 1", "INCREMENT 2;\nSTAMP C2", "STAMP C2-C3",
                     "STAMP C2 C2", "MONTH;\nSTAMP C2", "DAY;\nMONTH;\nYEAR;\nSTART 29 2 2023",
                     "QUARTER;\nYEAR;\nSTART 4 4000", "MONTH;\nYEAR;\nSTART 1",
                     "MONTH;\nQUARTER;\nSTART 1 2", "HOUR;\nSTART 1;\nMINUTE",
                     "MONTH 1:12/0;\nYEAR", "HOUR;\nINCREMENT 0"] {
            let result = try SessionCommands.execute("MA C1 2;\nFITS C5;\n\(axis).", workbook: book, sheetID: 1)
            XCTAssertNotNil(result.issue, axis)
            XCTAssertEqual(result.workbook, book, axis)
        }
    }

    private func run(_ command: String, in book: Workbook) throws -> MovingAverage.Result {
        let result = try SessionCommands.execute(command, workbook: book, sheetID: 1)
        XCTAssertNil(result.issue)
        return try XCTUnwrap(result.reports.first?.movingAverage)
    }

    private func workbook(_ stamps: [Column] = []) -> Workbook {
        let source = Column(id: "C1", name: "Исходный ряд", kind: .numeric,
                            values: [.number(4), .number(7), .number(9), .number(10), .missing], storedRowCount: 4)
        return Workbook(name: "Шкалы", sheets: [Worksheet(id: 1, name: "Старт", rowCount: 5, columns: [source] + stamps)])
    }
}
