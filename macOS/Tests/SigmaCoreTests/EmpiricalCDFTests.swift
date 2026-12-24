import XCTest
import ZIPFoundation
@testable import SigmaCore

final class EmpiricalCDFTests: XCTestCase {
    func testImportedElapsedMasksSurviveECDFAndProject() throws {
        let value = -129_909.876 / 86_400
        let separator = Locale.current.decimalSeparator ?? "."
        let cases: [(Column.DateDisplay, [UInt32], String)] = [
            (.elapsedHours, [0x420d10c2, 0, 0x20000000, 0, 0x3a0000], "-36:05"),
            (.elapsedHours, [0x420d20c3, 0x20e, 0x20000000, 0, 0x3a0000], "-36:05:10"),
            (.elapsedHours, [0x520d20c4, 0x20f20e, 0x20000000, 0, 0x3a0000], "-36:05:09" + separator + "9"),
            (.elapsedHours, [0x420d20c4, 0x20f20e, 0x20000000, 0, 0x3a0000], "-36:05:09" + separator + "88"),
            (.elapsedHours, [0x720d20c4, 0x20f20e, 0x20000000, 0, 0x3a0000], "-36:05:09" + separator + "876"),
            (.elapsedMinutes, [0x420e10d2, 0, 0x20000000, 0, 0x3a0000], "-2165:10"),
            (.elapsedMinutes, [0x720e20d3, 0x20f, 0x20000000, 0, 0x3a0000], "-2165:09" + separator + "876")
        ]
        for (display, words, expected) in cases {
            var column = Column(id: "C1", name: "Duration", kind: .dateSerial,
                                values: [.number(value), .number(0)], dateDisplay: display)
            column.importedDateFormat = .init(modern: words, legacy14: nil, legacy17: nil)
            XCTAssertEqual(column.displayText(for: .number(value)), expected)
            let book = Workbook(name: "Duration", sheets: [Worksheet(id: 0, name: "Duration", rowCount: 2, columns: [column])])
            let run = try XCTUnwrap(SessionCommands.execute("ECDF C1.", workbook: book, sheetID: 0).reports.first)
            let project = try SigmaProject.decode(SigmaProject(workbook: book, runs: [run]).encode())
            let plot = try XCTUnwrap(project.runs.first?.minitabTables.flatMap(EmpiricalCDF.init(tables:)))
            XCTAssertEqual(plot.dateText(value), expected)
            let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
            defer { try? FileManager.default.removeItem(at: url) }
            try MinitabProjectWriting.encode(project).write(to: url)
            let reopened = try WorkbookReading.openProject(url)
            XCTAssertEqual(reopened.runs.first?.minitabTables.flatMap(EmpiricalCDF.init(tables:))?.dateText(value), expected)
            let restored = try XCTUnwrap(reopened.workbook.sheets.first?.columns.first)
            XCTAssertEqual(restored.displayText(for: .number(value)), expected)
            XCTAssertEqual(restored.values, column.values)
        }
        let absoluteMask: [UInt32] = [0x420d20c3, 0x20e, 0, 0, 0x3a0000]
        XCTAssertNil(WorksheetDates.importedDuration(value, display: .elapsedHours, format: absoluteMask))
        for display in [Column.DateDisplay.elapsedHours, .elapsedMinutes] {
            let column = Column(id: "C1", name: "Duration", kind: .dateSerial, values: [.number(value)], dateDisplay: display)
            let edited = try XCTUnwrap(WorksheetDates.editedSerial(column.editingText(for: .number(value)), display: display))
            XCTAssertEqual(edited, value, accuracy: 0.0005 / 86_400)
        }
    }

    func testTwelveHourClockSuffixesSurviveECDF() throws {
        let suffixes = [(" AM", " PM"), (" am", " pm"), ("AM", "PM"), ("am", "pm"),
                        (" A", " P"), (" a", " p"), ("A", "P"), ("a", "p")]
        for (style, suffix) in suffixes.enumerated() {
            let words: [UInt32] = [0x020d10c2, 0, 0, 0, 0x3a0000 | UInt32(style) << 24]
            var column = Column(id: "C1", name: "Clock", kind: .dateSerial,
                                values: [.number(0), .number(0.5), .number(13.0 / 24)], dateDisplay: .time)
            column.importedDateFormat = .init(modern: words, legacy14: nil, legacy17: nil)
            let expected = ["12:00" + suffix.0, "12:00" + suffix.1, "1:00" + suffix.1]
            XCTAssertEqual(column.values.map(column.displayText(for:)), expected)
            let book = Workbook(name: "Clock", sheets: [Worksheet(id: 0, name: "Clock", rowCount: 3, columns: [column])])
            let run = try XCTUnwrap(SessionCommands.execute("ECDF C1.", workbook: book, sheetID: 0).reports.first)
            let project = try SigmaProject.decode(SigmaProject(workbook: book, runs: [run]).encode())
            let plot = try XCTUnwrap(project.runs.first?.minitabTables.flatMap(EmpiricalCDF.init(tables:)))
            XCTAssertEqual(column.values.compactMap(\.number).compactMap(plot.dateText), expected)
            let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
            defer { try? FileManager.default.removeItem(at: url) }
            try MinitabProjectWriting.encode(project).write(to: url)
            let reopened = try WorkbookReading.openProject(url)
            let saved = try XCTUnwrap(reopened.runs.first?.minitabTables.flatMap(EmpiricalCDF.init(tables:)))
            XCTAssertEqual(column.values.compactMap(\.number).compactMap(saved.dateText), expected)
            let restored = try XCTUnwrap(reopened.workbook.sheets.first?.columns.first)
            XCTAssertEqual(restored.values.map(restored.displayText(for:)), expected)
            XCTAssertEqual(restored.values, column.values)
        }
    }

    func testTwelveHourClockFractionAndUnsupportedSuffix() throws {
        let words: [UInt32] = [0x320d20c4, 0x20f20e, 0, 0, 0x3a0000]
        let value = 45_309.876 / 86_400.0
        let separator = Locale.current.decimalSeparator ?? "."
        XCTAssertEqual(WorksheetDates.importedClock(value, format: words), "12:35:09" + separator + "876 PM")
        XCTAssertNil(WorksheetDates.importedClock(value, format: [0x020d20c2, 0, 0, 0, 0x083a0000]))
        XCTAssertEqual(WorksheetDates.importedClock(value, format: [0x420d20c2, 0, 0, 0, 0x083a0000]), "12:35")
    }

    func testTwelveHourDateClockKeepsCorrectDayAtMidnight() throws {
        let words: [UInt32] = [0x01091044, 0x20d10c, 0, 0, 0x3a002f]
        XCTAssertEqual(WorksheetDates.importedDateTime(45_659.0 + 86_380.0 / 86_400, format: words), "1/2 11:59 PM")
        XCTAssertEqual(WorksheetDates.importedDateTime(45_659.0 + 86_399.6 / 86_400, format: words), "1/3 12:00 AM")
        let full: [UInt32] = [0x42044016, 0x0d20c209, 0x20e2, 0, 0x3a002d]
        XCTAssertEqual(WorksheetDates.importedDateTime(45_659.0 + 86_399.9 / 86_400, format: full), "2025-01-03 00:00:00")
    }

    func testNativeFractionalClockEncoding() throws {
        let value = 29_109.876 / 86_400.0
        let separator = Locale.current.decimalSeparator ?? "."
        for (width, tag, suffix) in [(1, UInt32(1), "9"), (2, UInt32(0), "88"), (3, UInt32(3), "876")] {
            let words: [UInt32] = [0x420d20c4 | tag << 28, 0x20f20e, 0, 0, 0x3a0000]
            let expected = "08:05:09" + separator + suffix
            var column = Column(id: "C1", name: "Clock", kind: .dateSerial, values: [.number(value)], dateDisplay: .time)
            column.importedDateFormat = .init(modern: words, legacy14: nil, legacy17: nil)
            XCTAssertEqual(column.displayText(for: .number(value)), expected, "width \(width)")
            let book = Workbook(name: "Clock", sheets: [Worksheet(id: 0, name: "Clock", rowCount: 1, columns: [column])])
            let run = try XCTUnwrap(SessionCommands.execute("ECDF C1.", workbook: book, sheetID: 0).reports.first)
            XCTAssertEqual(run.minitabTables.flatMap(EmpiricalCDF.init(tables:))?.dateText(value), expected)
            let project = SigmaProject(workbook: book, runs: [run])
            let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
            defer { try? FileManager.default.removeItem(at: url) }
            try MinitabProjectWriting.encode(project).write(to: url)
            let reopened = try WorkbookReading.openProject(url)
            XCTAssertEqual(reopened.runs.first?.minitabTables.flatMap(EmpiricalCDF.init(tables:))?.dateText(value), expected)
            XCTAssertEqual(reopened.workbook.sheets[0].columns[0].importedDateFormat?.modern, words)
        }
        XCTAssertNil(WorksheetDates.importedClock(value, format: [0x620d20c4, 0x20f20e, 0, 0, 0x3a0000]))
    }

    func testFractionalClockFormatsSurviveProjectRoundTrip() throws {
        let value = 29_109.876 / 86_400.0
        let separator = Locale.current.decimalSeparator ?? "."
        for (width, suffix) in [(1, "9"), (2, "88"), (3, "876")] {
            let mask: [UInt32] = [0x420d20c4, UInt32(0x20e | ((width << 8 | 0x11) << 12)), 0, 0, 0x3a0000]
            let expected = "08:05:09" + separator + suffix
            var column = Column(id: "C1", name: "Time", kind: .dateSerial,
                                values: [.number(value), .number(value + 1.0 / 24)], dateDisplay: .time)
            column.importedDateFormat = .init(modern: mask, legacy14: nil, legacy17: nil)
            XCTAssertEqual(column.displayText(for: .number(value)), expected)
            let sheet = Worksheet(id: 0, name: "Clock", rowCount: 2, columns: [column])
            let book = Workbook(name: "Clock", sheets: [sheet])
            let run = try XCTUnwrap(SessionCommands.execute("ECDF C1.", workbook: book, sheetID: 0).reports.first)
            let project = try SigmaProject.decode(SigmaProject(workbook: book, runs: [run]).encode())
            XCTAssertEqual(project.runs.first?.minitabTables.flatMap(EmpiricalCDF.init(tables:))?.dateText(value), expected)
            let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
            defer { try? FileManager.default.removeItem(at: file) }
            try MinitabProjectWriting.encode(project).write(to: file)
            let reopened = try WorkbookReading.openProject(file)
            XCTAssertEqual(reopened.runs.first?.minitabTables.flatMap(EmpiricalCDF.init(tables:))?.dateText(value), expected)
            let restored = try XCTUnwrap(reopened.workbook.sheets.first?.columns.first)
            XCTAssertEqual(restored.displayText(for: .number(value)), expected)
        }
        let tenths: [UInt32] = [0x420d20c4, 0x11120e, 0, 0, 0x3a0000]
        XCTAssertEqual(WorksheetDates.importedClock(29_109.976 / 86_400.0, format: tenths), "08:05:10" + separator + "0")
        XCTAssertEqual(WorksheetDates.importedClock(86_399.976 / 86_400.0, format: tenths), "00:00:00" + separator + "0")
        XCTAssertNil(WorksheetDates.importedClock(value, format: [0x420d20c4, 0x41120e, 0, 0, 0x3a0000]))
    }

    func testClockMinuteMasksDiscardSecondsAfterSecondRounding() throws {
        let timeMask: [UInt32] = [0x420d20c2, 0, 0, 0, 0x3a0000]
        let dateMask: [UInt32] = [1_091_113_028, 2_150_668, 0, 0, 3_801_135]
        let fraction = 29_140.0 / 86_400.0
        XCTAssertEqual(WorksheetDates.importedClock(fraction, format: timeMask), "08:05")
        XCTAssertEqual(WorksheetDates.importedDateTime(45_659 + fraction, format: dateMask), "1/2 8:05")
        for (display, mask, value, expected) in [(Column.DateDisplay.time, timeMask, fraction, "08:05"),
                                                  (.dateTime, dateMask, 45_659 + fraction, "1/2 8:05")] {
            var column = Column(id: "C1", name: "Time", kind: .dateSerial, values: [.number(value)], dateDisplay: display)
            column.importedDateFormat = .init(modern: mask, legacy14: nil, legacy17: nil)
            let book = Workbook(name: "Time", sheets: [Worksheet(id: 0, name: "Time", rowCount: 1, columns: [column])])
            XCTAssertEqual(column.displayText(for: .number(value)), expected)
            let run = try XCTUnwrap(SessionCommands.execute("ECDF C1.", workbook: book, sheetID: 0).reports.first)
            let project = try SigmaProject.decode(SigmaProject(workbook: book, runs: [run]).encode())
            XCTAssertEqual(project.runs.first?.minitabTables.flatMap(EmpiricalCDF.init(tables:))?.dateText(value), expected)
        }
    }

    func testClockMasksFromPackedFields() throws {
        let formats: [([UInt32], String)] = [
            ([0x420d10c2, 0, 0, 0, 0x3a0000], "8:05"),
            ([0x420d10c3, 0x20e, 0, 0, 0x3a0000], "8:05:09"),
            ([0x420d20c3, 0x20e, 0, 0, 0x3a0000], "08:05:09")
        ]
        let value = Double(8 * 3600 + 5 * 60 + 9) / 86_400
        for (mask, expected) in formats {
            var column = Column(id: "C1", name: "Time", kind: .dateSerial,
                                values: [.number(value), .number(value + 1.0 / 24)], dateDisplay: .time)
            column.importedDateFormat = .init(modern: mask, legacy14: nil, legacy17: nil)
            XCTAssertEqual(column.displayText(for: column.values[0]), expected)
            let sheet = Worksheet(id: 0, name: "Clock", rowCount: 2, columns: [column])
            let book = Workbook(name: "Clock", sheets: [sheet])
            let run = try XCTUnwrap(SessionCommands.execute("ECDF C1.", workbook: book, sheetID: 0).reports.first)
            let plot = try XCTUnwrap(run.minitabTables.flatMap(EmpiricalCDF.init(tables:)))
            XCTAssertEqual(plot.dateText(value), expected)
            let project = try SigmaProject.decode(SigmaProject(workbook: book, runs: [run]).encode())
            XCTAssertEqual(project.runs.first?.minitabTables.flatMap(EmpiricalCDF.init(tables:))?.dateText(value), expected)
            let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
            defer { try? FileManager.default.removeItem(at: file) }
            try MinitabProjectWriting.encode(project).write(to: file)
            let reopened = try WorkbookReading.openProject(file)
            XCTAssertEqual(reopened.runs.first?.minitabTables.flatMap(EmpiricalCDF.init(tables:))?.dateText(value), expected)
            let restoredColumn = try XCTUnwrap(reopened.workbook.sheets.first?.columns.first)
            XCTAssertEqual(restoredColumn.displayText(for: .number(value)), expected)
        }
        let secondsMask: [UInt32] = [0x420d10c3, 0x20e, 0, 0, 0x3a0000]
        XCTAssertEqual(WorksheetDates.importedClock(86_399.6 / 86_400, format: secondsMask), "0:00:00")
        XCTAssertNil(WorksheetDates.importedClock(value, format: [0x420d10c3, 0x20e, 0, 0, 0x3b0000]))
    }

    func testOriginalMinitabWaitingTimeClockDisplay() throws {
        guard let folder = ProcessInfo.processInfo.environment["MINITAB_EXERCISES"] else {
            throw XCTSkip("MINITAB_EXERCISES is not set")
        }
        let book = try WorkbookReading.read(URL(fileURLWithPath: folder).appendingPathComponent("Waiting Time.mwx"))
        let column = try XCTUnwrap(book.sheets.first?.columns.first)
        XCTAssertEqual([0, 3, 6].map { column.displayText(for: column.values[$0]) }, ["08:00", "08:30", "09:00"])
    }

    func testDefaultMinitabDateTimeMaskSurvivesWorksheetImport() throws {
        let column = Column(id: "C1", name: "Timestamp", kind: .dateSerial,
                            values: [.number(45_659.5)], dateDisplay: .dateTime)
        let sheet = Worksheet(id: 0, name: "Times", rowCount: 1, columns: [column])
        let data = try MinitabWorksheetWriting.encode(sheet)
        let reopened = try WorkbookReading.readMinitab(data, isProject: false)
        let restored = try XCTUnwrap(reopened.sheets.first?.columns.first)
        XCTAssertEqual(restored.displayText(for: .number(45_659.5)), "2025-01-02 12:00:00")
    }

    func testImportedClockFormatSurvivesECDF() throws {
        guard let folder = ProcessInfo.processInfo.environment["SIGMATAB_PAINT_THICKNESS"] else {
            throw XCTSkip("SIGMATAB_PAINT_THICKNESS is not set")
        }
        let url = URL(fileURLWithPath: folder).appendingPathComponent("PaintThickness-XR.mpx")
        let book = try WorkbookReading.openProject(url).workbook
        let sheet = try XCTUnwrap(book.sheets.first)
        let column = try XCTUnwrap(sheet.columns.first { $0.name == "Time" })
        let expected = ["06:00", "06:01", "06:02", "06:03"]
        let cells = Array(column.values.prefix(4))
        XCTAssertEqual(cells.map(column.displayText(for:)), expected)
        let run = try XCTUnwrap(SessionCommands.execute("ECDF \(column.id).", workbook: book, sheetID: sheet.id).reports.first)
        let plot = try XCTUnwrap(run.minitabTables.flatMap(EmpiricalCDF.init(tables:)))
        let values = cells.compactMap(\.number)
        XCTAssertEqual(values.compactMap(plot.dateText), expected)
        let project = try SigmaProject.decode(SigmaProject(workbook: book, runs: [run]).encode())
        let restored = try XCTUnwrap(project.runs.first?.minitabTables.flatMap(EmpiricalCDF.init(tables:)))
        XCTAssertEqual(values.compactMap(restored.dateText), expected)
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: file) }
        try MinitabProjectWriting.encode(project).write(to: file)
        let reopened = try WorkbookReading.openProject(file)
        let reloaded = try XCTUnwrap(reopened.runs.first?.minitabTables.flatMap(EmpiricalCDF.init(tables:)))
        XCTAssertEqual(values.compactMap(reloaded.dateText), expected)
        let mask = try XCTUnwrap(column.importedDateFormat?.modern)
        XCTAssertEqual(WorksheetDates.importedClock(0.0, format: mask), "00:00")
        XCTAssertEqual(WorksheetDates.importedClock(86_380.0 / 86_400.0, format: mask), "23:59")
        XCTAssertEqual(WorksheetDates.importedClock(86_399.6 / 86_400.0, format: mask), "00:00")
        XCTAssertNil(WorksheetDates.importedClock(.infinity, format: mask))
    }

    func testMinitabNeedleSticksDateTimeFormatSurvivesECDF() throws {
        guard let folder = ProcessInfo.processInfo.environment["MINITAB_RARE_EVENT_SAMPLES"] else {
            throw XCTSkip("MINITAB_RARE_EVENT_SAMPLES is not set")
        }
        let url = URL(fileURLWithPath: folder).appendingPathComponent("NeedleSticks.MWX")
        let book = try WorkbookReading.read(url)
        let sheet = try XCTUnwrap(book.sheets.first)
        let column = try XCTUnwrap(sheet.columns.first)
        let expected = ["1/2 12:00", "1/10 3:10", "1/17 11:33"]
        XCTAssertEqual(column.values.prefix(3).map(column.displayText(for:)), expected)
        let run = try XCTUnwrap(SessionCommands.execute("ECDF C1.", workbook: book, sheetID: sheet.id).reports.first)
        let plot = try XCTUnwrap(run.minitabTables.flatMap(EmpiricalCDF.init(tables:)))
        let values = column.values.prefix(3).compactMap(\.number)
        XCTAssertEqual(values.compactMap(plot.dateText), expected)
        let restored = try SigmaProject.decode(SigmaProject(workbook: book, runs: [run]).encode())
        let restoredPlot = try XCTUnwrap(restored.runs.first?.minitabTables.flatMap(EmpiricalCDF.init(tables:)))
        XCTAssertEqual(values.compactMap(restoredPlot.dateText), expected)
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: file) }
        try MinitabProjectWriting.encode(restored).write(to: file)
        let reopened = try WorkbookReading.openProject(file)
        let reopenedPlot = try XCTUnwrap(reopened.runs.first?.minitabTables.flatMap(EmpiricalCDF.init(tables:)))
        XCTAssertEqual(values.compactMap(reopenedPlot.dateText), expected)
        XCTAssertEqual(reopened.workbook.sheets[0].columns[0].values.prefix(3).map(reopened.workbook.sheets[0].columns[0].displayText(for:)), expected)
        let mask = try XCTUnwrap(column.importedDateFormat?.modern)
        XCTAssertEqual(WorksheetDates.importedDateTime(45_659.0 + 86_380.0 / 86_400.0, format: mask), "1/2 23:59")
        XCTAssertEqual(WorksheetDates.importedDateTime(45_659.0 + 86_399.6 / 86_400.0, format: mask), "1/3 0:00")
        XCTAssertNil(WorksheetDates.importedDateTime(.infinity, format: mask))
        XCTAssertEqual(WorksheetDates.importedDateTime(Double(WorksheetDates.maximumDay) + 0.99999, format: mask), "12/31 23:59")
        XCTAssertNil(WorksheetDates.importedDateTime(Double(WorksheetDates.maximumDay) + 0.999999, format: mask))
    }

    func testECDFRejectsDamagedImportedDateFormat() throws {
        var date = Column(id: "C1", name: "Date", kind: .dateSerial, values: [.number(40_210), .number(40_238)], dateDisplay: .date)
        date.importedDateFormat = .init(modern: [1107574802, 0, 0, 0, 3801133], legacy14: nil, legacy17: nil)
        let book = Workbook(name: "Dates", sheets: [Worksheet(id: 0, name: "Dates", rowCount: 2, columns: [date])])
        let run = try XCTUnwrap(SessionCommands.execute("ECDF C1.", workbook: book, sheetID: 0).reports.first)
        var tables = try XCTUnwrap(run.minitabTables)
        let index = try XCTUnwrap(tables.firstIndex { $0.section == "Формат даты X ECDF" })
        var rows = tables[index].rows
        rows[0][1] = .number(-1)
        tables[index] = .init(section: tables[index].section, title: nil, headers: tables[index].headers, rows: rows)
        XCTAssertNil(EmpiricalCDF(tables: tables))
        let plain = Column(id: "C2", name: "Other date", kind: .dateSerial, values: date.values, dateDisplay: .date)
        let combined = Workbook(name: "Dates", sheets: [Worksheet(id: 0, name: "Dates", rowCount: 2, columns: [date, plain])])
        let output = try SessionCommands.execute("ECDF C1 C2;\nOVERLAY.", workbook: combined, sheetID: 0)
        XCTAssertNil(output.issue)
        let plot = try XCTUnwrap(output.reports.first?.minitabTables.flatMap(EmpiricalCDF.init(tables:)))
        XCTAssertEqual(plot.dateText(40_210), "2010-02")
    }

    func testECDFUsesDateTimeValuesAndPreservesResult() throws {
        for display in [Column.DateDisplay.date, .dateTime, .time, .elapsedMinutes, .elapsedHours] {
            var column = Column(id: "C1", name: "Timestamp", kind: .dateSerial,
                                values: [.number(45_292), .number(45_293), .number(45_293), .number(45_294)], dateDisplay: display)
            let format = MinitabWorksheetWriting.dateFormat(display)
            column.importedDateFormat = format
            let sheet = Worksheet(id: 0, name: "Dates", rowCount: 4, columns: [column])
            let book = Workbook(name: "Dates", sheets: [sheet])
            let result = try SessionCommands.execute("ECDF C1.", workbook: book, sheetID: 0)
            XCTAssertNil(result.issue, display.rawValue)
            let run = try XCTUnwrap(result.reports.first, display.rawValue)
            let tables = try XCTUnwrap(run.minitabTables)
            let dateTable = try XCTUnwrap(tables.first { $0.section == "Формат даты X ECDF" })
            XCTAssertEqual(dateTable.rows.first, [.text(display.rawValue)] + format.modern.map { .number(Double($0)) })
            let plot = try XCTUnwrap(EmpiricalCDF(tables: tables))
            XCTAssertEqual(plot.xDateDisplay, display)
            XCTAssertEqual(plot.series.first?.points.map(\.x), [45_292, 45_293, 45_294])
            XCTAssertEqual(plot.series.first?.points.map(\.probability), [0.25, 0.75, 1])
            XCTAssertEqual(plot.series.first?.points.map(\.sourceRows), [[1], [2, 3], [4]])
            XCTAssertEqual(plot.matchesSourceValues(run: run, sheet: sheet), true)
            XCTAssertNotNil(ResultOutputExport.reportFigure(run))
            XCTAssertNoThrow(try ResultOutputExport.prepare(run, source: .current))
            let project = try SigmaProject.decode(SigmaProject(workbook: book, runs: [run]).encode())
            XCTAssertEqual(project.runs.first?.minitabTables, run.minitabTables)
            let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
            defer { try? FileManager.default.removeItem(at: file) }
            try MinitabProjectWriting.encode(project).write(to: file)
            let reopened = try WorkbookReading.openProject(file)
            XCTAssertEqual(reopened.runs.first?.minitabTables, run.minitabTables)
            XCTAssertEqual(reopened.runs.first?.inputs, run.inputs, display.rawValue)
            XCTAssertEqual(reopened.runs.first?.minitabTables.flatMap(EmpiricalCDF.init(tables:))?.xDateDisplay, display)
            var damaged = try XCTUnwrap(run.minitabTables)
            damaged.append(try XCTUnwrap(damaged.first { $0.section == "Формат даты X ECDF" }))
            XCTAssertNil(EmpiricalCDF(tables: damaged))
        }
    }

    func testECDFDateFitUsesFrequencyAndSeparatesDifferentFormats() throws {
        let dates = Column(id: "C1", name: "Date", kind: .dateSerial,
                           values: [.number(45_292), .number(45_293), .number(45_294)], dateDisplay: .date)
        let weights = Column(id: "C2", name: "Frequency", kind: .numeric,
                             values: [.number(1), .number(2), .number(1)])
        let times = Column(id: "C3", name: "Time", kind: .dateSerial,
                           values: [.number(0.1), .number(0.2), .number(0.3)], dateDisplay: .time)
        let otherDates = Column(id: "C4", name: "Other date", kind: .dateSerial,
                                values: [.number(45_293), .number(45_294), .number(45_295)], dateDisplay: .date)
        let groups = Column(id: "C5", name: "Group", kind: .text, values: [.text("A"), .text("A"), .text("B")])
        let book = Workbook(name: "Dates", sheets: [Worksheet(id: 0, name: "Dates", rowCount: 3, columns: [dates, weights, times, otherDates, groups])])
        let result = try SessionCommands.execute("ECDF C1;\nFREQUENCY C2;\nDISTRIBUTION;\nNORMAL;\nPTILES 50.", workbook: book, sheetID: 0)
        XCTAssertNil(result.issue)
        let plot = try XCTUnwrap(result.reports.first?.minitabTables.flatMap(EmpiricalCDF.init(tables:)))
        let series = try XCTUnwrap(plot.series.first)
        XCTAssertEqual(try XCTUnwrap(series.summary).mean, 45_293, accuracy: 1e-10)
        XCTAssertEqual(try XCTUnwrap(series.summary).standardDeviation, sqrt(2.0 / 3), accuracy: 1e-10)
        XCTAssertEqual(try XCTUnwrap(series.references.first).point.x, 45_293, accuracy: 1e-10)
        let separate = try SessionCommands.execute("ECDF C1 C3.", workbook: book, sheetID: 0)
        XCTAssertNil(separate.issue)
        XCTAssertEqual(separate.reports.compactMap { $0.minitabTables.flatMap(EmpiricalCDF.init(tables:))?.xDateDisplay }, [.date, .time])
        let overlaid = try SessionCommands.execute("ECDF C1 C4;\nOVERLAY.", workbook: book, sheetID: 0)
        XCTAssertNil(overlaid.issue)
        XCTAssertEqual(overlaid.reports.first?.minitabTables.flatMap(EmpiricalCDF.init(tables:))?.series.count, 2)
        let paneled = try SessionCommands.execute("ECDF C1;\nPANEL C5.", workbook: book, sheetID: 0)
        XCTAssertNil(paneled.issue)
        XCTAssertEqual(EmpiricalCDF.panels(in: try XCTUnwrap(paneled.reports.first?.minitabTables)).map(\.plot.xDateDisplay), [.date, .date])
        for result in [separate, overlaid, paneled] {
            let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
            defer { try? FileManager.default.removeItem(at: url) }
            try MinitabProjectWriting.encode(SigmaProject(workbook: book, runs: result.reports)).write(to: url)
            let restored = try WorkbookReading.openProject(url)
            XCTAssertEqual(restored.runs.map(\.inputs), result.reports.map(\.inputs))
            XCTAssertEqual(restored.runs.map(\.minitabSourceColumns), result.reports.map(\.minitabSourceColumns))
            for run in restored.runs {
                let tables = try XCTUnwrap(run.minitabTables)
                let plots = tables.contains(where: EmpiricalCDF.isPanelTable)
                    ? EmpiricalCDF.panels(in: tables).map(\.plot) : [try XCTUnwrap(EmpiricalCDF(tables: tables))]
                XCTAssertFalse(plots.isEmpty)
                XCTAssertTrue(plots.allSatisfy { $0.matchesSourceValues(run: run, sheet: restored.workbook.sheets[0]) == true })
                XCTAssertNotNil(ResultOutputExport.reportFigure(run))
            }
        }
        let mixed = try SessionCommands.execute("ECDF C1 C3;\nOVERLAY.", workbook: book, sheetID: 0)
        XCTAssertNotNil(mixed.issue)
        XCTAssertTrue(mixed.reports.isEmpty)
    }

    func testSharedAutomaticRangeMatchesOverlayForIdenticalData() throws {
        let data = "X,Y,Frequency,Group\n1,100,1,A\n2,200,2,A\n10,1000,1,B\n20,2000,1,B\n999,9999,0,B\n"
        let book = try DelimitedWorkbook.read(Data(data.utf8), name: "Range")
        for options in ["CONNECT;\nFREQUENCY C3", "FREQUENCY C3;\nDISTRIBUTION;\nNORMAL",
                        "CONNECT;\nFREQUENCY C3;\nSCALE 1;\nMIN 0", "FREQUENCY C3", "FREQUENCY C3;\nSCALE 1;\nMIN 0"] {
            let overlay = try SessionCommands.execute("ECDF C1 C2;\nOVERLAY;\n\(options).", workbook: book, sheetID: 0)
            XCTAssertNil(overlay.issue)
            let expected = try XCTUnwrap(overlay.reports.first?.minitabTables.flatMap(EmpiricalCDF.init(tables:)))
            for layout in ["", "PANEL C4;\n", "SEPARATE C4;\n"] {
                let separate = try SessionCommands.execute("ECDF C1 C2;\n\(layout)SAME 1;\n\(options).", workbook: book, sheetID: 0)
                XCTAssertNil(separate.issue, layout + options)
                XCTAssertFalse(separate.reports.isEmpty)
                var ranges: [ClosedRange<Double>] = []
                for run in separate.reports {
                    let tables = try XCTUnwrap(run.minitabTables)
                    let plots = tables.contains(where: EmpiricalCDF.isPanelTable)
                        ? EmpiricalCDF.panels(in: tables).map(\.plot) : [try XCTUnwrap(EmpiricalCDF(tables: tables))]
                    XCTAssertFalse(plots.isEmpty)
                    ranges.append(contentsOf: plots.map(\.xDomain))
                }
                let common = try XCTUnwrap(ranges.first)
                XCTAssertTrue(ranges.allSatisfy { $0 == common }, layout + options)
                // Separate fits use each group's parameters; the pooled fit has different quantiles.
                if layout.isEmpty || options.hasPrefix("CONNECT;") {
                    XCTAssertEqual(common, expected.xDomain, layout + options)
                }
            }
        }
        let equal = try DelimitedWorkbook.read(Data("X,Y\n4,4\n4,4\n".utf8), name: "Equal")
        let overlay = try SessionCommands.execute("ECDF C1 C2;\nOVERLAY.", workbook: equal, sheetID: 0)
        let same = try SessionCommands.execute("ECDF C1 C2;\nSAME 1.", workbook: equal, sheetID: 0)
        let expected = try XCTUnwrap(overlay.reports.first?.minitabTables.flatMap(EmpiricalCDF.init(tables:)))
        XCTAssertEqual(same.reports.count, 2)
        for run in same.reports {
            XCTAssertEqual(try XCTUnwrap(run.minitabTables.flatMap(EmpiricalCDF.init(tables:))).xDomain, expected.xDomain)
        }
    }

    func testSharedScalesAcrossSeparateResultsAndPanels() throws {
        let book = try DelimitedWorkbook.read(Data("X,Y,Group\n1,100,A\n2,200,A\n10,1000,B\n20,2000,B\n".utf8), name: "Shared")
        func plots(_ run: AnalysisRun) throws -> [EmpiricalCDF] {
            let tables = try XCTUnwrap(run.minitabTables)
            if tables.contains(where: EmpiricalCDF.isPanelTable) { return EmpiricalCDF.panels(in: tables).map(\.plot) }
            return [try XCTUnwrap(EmpiricalCDF(tables: tables))]
        }
        for layout in ["", "PANEL C3;\n", "SEPARATE C3;\n", "PANEL;\nSEPARATE C3;\n"] {
            let result = try SessionCommands.execute("ECDF C1 C2;\n\(layout)SAME 1 2.", workbook: book, sheetID: 0)
            XCTAssertNil(result.issue, layout)
            guard !result.reports.isEmpty else { continue }
            let all = try result.reports.flatMap(plots)
            XCTAssertGreaterThan(all.count, 1)
            let x = try XCTUnwrap(all.first?.xDomain), y = try XCTUnwrap(all.first?.yDomain)
            XCTAssertTrue(all.allSatisfy { $0.xDomain == x && $0.yDomain == y })
            XCTAssertLessThan(x.lowerBound, 1)
            XCTAssertGreaterThan(x.upperBound, 2000)
            let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
            defer { try? FileManager.default.removeItem(at: file) }
            try MinitabProjectWriting.encode(SigmaProject(workbook: book, runs: result.reports)).write(to: file)
            let restored = try WorkbookReading.openProject(file)
            let saved = try restored.runs.flatMap(plots)
            XCTAssertEqual(saved.count, all.count)
            XCTAssertTrue(saved.allSatisfy { $0.xDomain == x && $0.yDomain == y })
        }
        let yOnly = try SessionCommands.execute("ECDF C1 C2;\nSAME 2.", workbook: book, sheetID: 0)
        XCTAssertNil(yOnly.issue)
        let yPlots = try yOnly.reports.flatMap(plots)
        XCTAssertEqual(yPlots.count, 2)
        if yPlots.count == 2 { XCTAssertNotEqual(yPlots[0].xDomain, yPlots[1].xDomain) }
        let manual = try SessionCommands.execute("ECDF C1 C2;\nSAME 1;\nSCALE 1;\nMIN 15.", workbook: book, sheetID: 0)
        XCTAssertNil(manual.issue)
        let manualPlots = try manual.reports.flatMap(plots)
        XCTAssertEqual(manualPlots.count, 2)
        XCTAssertTrue(manualPlots.allSatisfy { $0.xDomain.lowerBound == 15 && $0.xDomain.upperBound > 2000 })
        for bad in ["SAME", "SAME 0", "SAME 3", "SAME 1 1", "SAME 1;\nSAME 2"] {
            XCTAssertNotNil(try SessionCommands.execute("ECDF C1;\n\(bad).", workbook: book, sheetID: 0).issue, bad)
        }
        let invalid = try SessionCommands.execute("ECDF C1 C2;\nSAME 1;\nSCALE 1;\nMIN 100;\nMAX 10.", workbook: book, sheetID: 0)
        XCTAssertNotNil(invalid.issue)
        XCTAssertEqual(invalid.workbook, book)
    }

    func testSharedScaleUsesSelectedWeightedDataAndFittedCurves() throws {
        let book = try DelimitedWorkbook.read(Data("X,Group,Frequency\n1,A,1\n3,A,2\n100,B,1\n104,B,2\n999,B,0\n".utf8), name: "Shared")
        let command = "ECDF C1;\nPANEL C2;\nFREQUENCY C3;\nDISTRIBUTION;\nNORMAL;\nPTILES 99;\nSAME 1;\nINCLUDE;\nROWS 1:5."
        let result = try SessionCommands.execute(command, workbook: book, sheetID: 0)
        XCTAssertNil(result.issue)
        let run = try XCTUnwrap(result.reports.first)
        let panels = EmpiricalCDF.panels(in: try XCTUnwrap(run.minitabTables))
        XCTAssertEqual(panels.count, 2)
        guard panels.count == 2 else { return }
        XCTAssertEqual(panels[0].plot.xDomain, panels[1].plot.xDomain)
        XCTAssertLessThan(panels[0].plot.xDomain.lowerBound, 1)
        XCTAssertGreaterThan(panels[0].plot.xDomain.upperBound, 104)
        XCTAssertLessThan(panels[0].plot.xDomain.upperBound, 999)
        XCTAssertEqual(panels.map { $0.plot.series[0].points.flatMap(\.sourceRows) }, [[1, 2], [3, 4]])
        XCTAssertTrue(panels.allSatisfy { !$0.plot.series[0].fit.isEmpty && $0.plot.matchesSourceValues(run: run, sheet: book.sheets[0]) == true })
        XCTAssertTrue(panels.allSatisfy { panel in
            panel.plot.series[0].references.allSatisfy { panel.plot.xDomain.contains($0.point.x) }
        })
        XCTAssertGreaterThan(try XCTUnwrap(panels[1].plot.series[0].references.first?.point.x), 104)
    }

    func testSingleSeriesDefaultTitleAndSuppressionSurviveProjects() throws {
        let book = try DelimitedWorkbook.read(Data("Strength\n1\n2\n3\n4\n".utf8), name: "Sample")
        for (suffix, expected) in [("", "Эмпирическая функция распределения Strength"),
                                   (";\nNODTITLE", nil),
                                   (";\nNODTITLE;\nTITLE 'Custom'", "Custom")] {
            let result = try SessionCommands.execute("ECDF C1" + suffix + ".", workbook: book, sheetID: 0)
            XCTAssertNil(result.issue, suffix)
            let run = try XCTUnwrap(result.reports.first)
            let plot = try XCTUnwrap(run.minitabTables.flatMap(EmpiricalCDF.init(tables:)))
            XCTAssertEqual(plot.graphTitle, expected)
            let project = SigmaProject(workbook: result.workbook, runs: [run])
            let saved = try SigmaProject.decode(project.encode())
            XCTAssertEqual(saved.runs.first?.minitabTables.flatMap(EmpiricalCDF.init(tables:))?.graphTitle, expected)
            let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
            defer { try? FileManager.default.removeItem(at: file) }
            try MinitabProjectWriting.encode(project).write(to: file)
            let reopened = try WorkbookReading.openProject(file)
            XCTAssertEqual(reopened.runs.first?.minitabTables.flatMap(EmpiricalCDF.init(tables:))?.graphTitle, expected)
        }
        for suffix in ["NODTITLE 1", "NODTITLE;\nNODTITLE"] {
            XCTAssertNotNil(try SessionCommands.execute("ECDF C1;\n" + suffix + ".", workbook: book, sheetID: 0).issue)
        }
    }

    func testSeparateSubtitleControlsPreserveUserLabelsAndSourceRows() throws {
        let book = try DelimitedWorkbook.read(Data("X,Y,Group\n1,10,A\n2,20,A\n1,30,B\n4,40,B\n".utf8), name: "Subtitles")
        for flag in ["NOSEPSUBTITLE", "NODSUBTITLE"] {
            for panel in [false, true] {
                let layout = panel ? "PANEL;\n" : ""
                let command = "ECDF C1 C2;\n\(layout)SEPARATE C3;\nSUBTITLE 'User';\n\(flag);\nFOOTNOTE 'Note'."
                let result = try SessionCommands.execute(command, workbook: book, sheetID: 0)
                XCTAssertNil(result.issue, command)
                XCTAssertEqual(result.reports.count, panel ? 2 : 4)
                for run in result.reports {
                    let tables = try XCTUnwrap(run.minitabTables)
                    let plots = panel ? EmpiricalCDF.panels(in: tables).map(\.plot) : [try XCTUnwrap(EmpiricalCDF(tables: tables))]
                    XCTAssertFalse(plots.isEmpty)
                    for plot in plots {
                        XCTAssertEqual(plot.subtitles, ["User"])
                        XCTAssertEqual(plot.footnotes, ["Note"])
                        XCTAssertEqual(plot.matchesSourceValues(run: run, sheet: book.sheets[0]), true)
                    }
                    XCTAssertTrue(run.title.contains("Group = "))
                }
                let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
                defer { try? FileManager.default.removeItem(at: file) }
                try MinitabProjectWriting.encode(SigmaProject(workbook: book, runs: result.reports)).write(to: file)
                let reopened = try WorkbookReading.openProject(file)
                XCTAssertEqual(reopened.runs.count, result.reports.count)
                for run in reopened.runs {
                    let tables = try XCTUnwrap(run.minitabTables)
                    let plots = panel ? EmpiricalCDF.panels(in: tables).map(\.plot) : [try XCTUnwrap(EmpiricalCDF(tables: tables))]
                    XCTAssertTrue(plots.allSatisfy { $0.subtitles == ["User"] && $0.matchesSourceValues(run: run, sheet: reopened.workbook.sheets[0]) == true })
                }
            }
        }
        for flag in ["NOSEPSUBTITLE 1", "NODSUBTITLE 1", "NOSEPSUBTITLE;\nNOSEPSUBTITLE"] {
            XCTAssertNotNil(try SessionCommands.execute("ECDF C1;\n\(flag).", workbook: book, sheetID: 0).issue)
        }
    }

    func testSeparateECDFGroupsAndVariablePanelsSurviveMPX() throws {
        let data = "X,Y,Group,Frequency\n1,10,A,2\n2,20,A,1\n1,30,B,1\n4,40,B,0\n"
        let book = try DelimitedWorkbook.read(Data(data.utf8), name: "Separate")
        let command = "ECDF C1 C2;\nSEPARATE C3;\nFREQUENCY C4."
        let result = try SessionCommands.execute(command, workbook: book, sheetID: 0)
        XCTAssertNil(result.issue)
        XCTAssertEqual(result.reports.count, 4)
        XCTAssertEqual(result.reports.map(\.inputs), [["X"], ["Y"], ["X"], ["Y"]])
        guard result.reports.count == 4 else { return }
        let plots = try result.reports.map { try XCTUnwrap($0.minitabTables.flatMap(EmpiricalCDF.init(tables:))) }
        XCTAssertEqual(plots.map { $0.series[0].points.flatMap(\.sourceRows) }, [[1, 2], [1, 2], [3], [3]])
        XCTAssertEqual(plots[0].series[0].points.map(\.probability), [2.0 / 3.0, 1])
        for (run, plot) in zip(result.reports, plots) {
            XCTAssertTrue(run.title.contains("Group = "))
            XCTAssertTrue(plot.subtitles.contains { $0.contains("Group = ") })
            XCTAssertEqual(plot.matchesSourceValues(run: run, sheet: book.sheets[0]), true)
        }
        XCTAssertEqual(Set(result.reports.map(\.title)).count, 4)
        var altered = try XCTUnwrap(result.reports[0].minitabTables)
        let original = altered[0]
        var rows = original.rows
        rows[0][2] = .text("3") // Same X, but a different group.
        altered[0] = .init(section: original.section, title: original.title, headers: original.headers, rows: rows)
        XCTAssertEqual(try XCTUnwrap(EmpiricalCDF(tables: altered)).matchesSourceValues(run: result.reports[0], sheet: book.sheets[0]), false)
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: file) }
        try MinitabProjectWriting.encode(SigmaProject(workbook: book, runs: result.reports)).write(to: file)
        let reopened = try WorkbookReading.openProject(file)
        XCTAssertEqual(reopened.runs.map(\.inputs), result.reports.map(\.inputs))
        for run in reopened.runs {
            let plot = try XCTUnwrap(run.minitabTables.flatMap(EmpiricalCDF.init(tables:)))
            XCTAssertEqual(plot.matchesSourceValues(run: run, sheet: reopened.workbook.sheets[0]), true)
        }
        let byPanel = try SessionCommands.execute("ECDF C1 C2;\nPANEL C3;\nSEPARATE;\nFREQUENCY C4.", workbook: book, sheetID: 0)
        XCTAssertNil(byPanel.issue)
        XCTAssertEqual(byPanel.reports.map(\.inputs), result.reports.map(\.inputs))
        try MinitabProjectWriting.encode(SigmaProject(workbook: book, runs: byPanel.reports)).write(to: file)
        XCTAssertEqual(try WorkbookReading.openProject(file).runs.map(\.inputs), result.reports.map(\.inputs))
        for separate in ["PANEL;\nSEPARATE C3", "PANEL C3;\nSEPARATE;\nPANEL"] {
            let paneled = try SessionCommands.execute("ECDF C1 C2;\n\(separate);\nFREQUENCY C4;\nRC 1 2.", workbook: book, sheetID: 0)
            XCTAssertNil(paneled.issue, separate)
            XCTAssertEqual(paneled.reports.count, 2)
            for run in paneled.reports {
                let panels = EmpiricalCDF.panels(in: try XCTUnwrap(run.minitabTables))
                XCTAssertEqual(panels.map(\.name), ["X", "Y"])
                XCTAssertTrue(panels.allSatisfy { $0.plot.matchesSourceValues(run: run, sheet: book.sheets[0]) == true })
            }
            try MinitabProjectWriting.encode(SigmaProject(workbook: book, runs: paneled.reports)).write(to: file)
            let restored = try WorkbookReading.openProject(file)
            XCTAssertEqual(restored.runs.map(\.inputs), [["X", "Y"], ["X", "Y"]])
            XCTAssertEqual(restored.runs.map { EmpiricalCDF.panels(in: $0.minitabTables ?? []).map(\.name) }, [["X", "Y"], ["X", "Y"]])
        }
        let overlay = try SessionCommands.execute("ECDF C1 C2;\nOVERLAY;\nSEPARATE C3;\nINCLUDE;\nROWS 1 3.", workbook: book, sheetID: 0)
        XCTAssertNil(overlay.issue)
        XCTAssertEqual(overlay.reports.count, 2)
        for run in overlay.reports {
            let plot = try XCTUnwrap(run.minitabTables.flatMap(EmpiricalCDF.init(tables:)))
            XCTAssertEqual(plot.series.count, 2)
            XCTAssertEqual(plot.matchesSourceValues(run: run, sheet: book.sheets[0]), true)
        }
        for bad in ["ECDF C1;\nSEPARATE.", "ECDF C1 C2;\nSEPARATE C3;\nRC 1 2.",
                    "ECDF C1;\nPANEL C3;\nSEPARATE C3."] {
            XCTAssertNotNil(try SessionCommands.execute(bad, workbook: book, sheetID: 0).issue, bad)
        }
    }

    func testPanelOrderPreservesDataAndSurvivesReopening() throws {
        let book = try DelimitedWorkbook.read(Data("X,Y,Panel,Frequency\n1,10,A,1\n2,,A,2\n3,30,B,1\n4,40,B,0\n".utf8), name: "Panels")
        for (order, expected) in [("VFIRST", ["X · Panel = A", "X · Panel = B", "Y · Panel = A", "Y · Panel = B"]),
                                  ("VLAST", ["X · Panel = A", "Y · Panel = A", "X · Panel = B", "Y · Panel = B"])] {
            let command = "ECDF C1 C2;\nPANEL;\nPANEL C3;\n\(order);\nFREQUENCY C4;\nRC 2 2."
            let result = try SessionCommands.execute(command, workbook: book, sheetID: 0)
            XCTAssertNil(result.issue, order)
            let run = try XCTUnwrap(result.reports.first)
            let panels = EmpiricalCDF.panels(in: try XCTUnwrap(run.minitabTables))
            XCTAssertEqual(panels.map(\.name), expected)
            XCTAssertTrue(panels.allSatisfy { $0.plot.matchesSourceValues(run: run, sheet: book.sheets[0]) == true })
            let rowsByPanel = Dictionary(uniqueKeysWithValues: panels.map { ($0.name, $0.plot.series[0].points.flatMap(\.sourceRows)) })
            XCTAssertEqual(rowsByPanel["X · Panel = A"], [1, 2])
            XCTAssertEqual(rowsByPanel["Y · Panel = A"], [1])
            XCTAssertEqual(rowsByPanel["X · Panel = B"], [3])
            XCTAssertEqual(rowsByPanel["Y · Panel = B"], [3])
            let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
            defer { try? FileManager.default.removeItem(at: url) }
            try MinitabProjectWriting.encode(SigmaProject(workbook: book, runs: [run])).write(to: url)
            let reopened = try WorkbookReading.openProject(url)
            let restoredRun = try XCTUnwrap(reopened.runs.first)
            let restored = EmpiricalCDF.panels(in: try XCTUnwrap(restoredRun.minitabTables))
            XCTAssertEqual(restored.map(\.name), expected)
            XCTAssertTrue(restored.allSatisfy { $0.plot.matchesSourceValues(run: restoredRun, sheet: reopened.workbook.sheets[0]) == true })
        }
        let defaultOrder = try SessionCommands.execute("ECDF C1 C2;\nPANEL C3;\nPANEL.", workbook: book, sheetID: 0)
        XCTAssertNil(defaultOrder.issue)
        XCTAssertEqual(EmpiricalCDF.panels(in: try XCTUnwrap(defaultOrder.reports.first?.minitabTables)).map(\.name),
                       ["X · Panel = A", "Y · Panel = A", "X · Panel = B", "Y · Panel = B"])
        for command in ["ECDF C1 C2;\nPANEL C3;\nVFIRST;\nVLAST.",
                        "ECDF C1;\nPANEL C3;\nVFIRST.", "ECDF C1 C2;\nPANEL;\nVFIRST.",
                        "ECDF C1 C2;\nPANEL C3;\nOVERLAY;\nVFIRST.",
                        "ECDF C1 C2;\nPANEL C3;\nPANEL C3."] {
            XCTAssertNotNil(try SessionCommands.execute(command, workbook: book, sheetID: 0).issue, command)
        }
    }

    func testPanelCommandCreatesGroupedECDFInOneResult() throws {
        let data = "X,Group\n1,A\n2,A\n3,B\n4,B\n"
        let book = try DelimitedWorkbook.read(Data(data.utf8), name: "Panels")
        let result = try SessionCommands.execute("ECDF C1;\nPANEL C2;\nRC 1 2;\nMARGIN 0.1.", workbook: book, sheetID: 0)
        XCTAssertNil(result.issue)
        let run = try XCTUnwrap(result.reports.first)
        XCTAssertEqual(result.reports.count, 1)
        let markers = try XCTUnwrap(run.minitabTables).filter { $0.section == "Панель ECDF" }
        XCTAssertEqual(markers.map(\.title), ["Group = A", "Group = B"])
        let tables = try XCTUnwrap(run.minitabTables)
        let panels = EmpiricalCDF.panels(in: tables)
        XCTAssertEqual(panels.count, 2)
        XCTAssertEqual(panels[0].layout.rows, 1)
        XCTAssertEqual(panels[0].layout.columns, 2)
        XCTAssertEqual(try XCTUnwrap(panels[0].layout.margin), 0.1, accuracy: 1e-12)
        XCTAssertEqual(panels.map { $0.plot.series[0].points.map(\.x) }, [[1, 2], [3, 4]])
        XCTAssertEqual(panels.map { $0.plot.series[0].points.flatMap(\.sourceRows) }, [[1, 2], [3, 4]])
        XCTAssertTrue(panels.allSatisfy { $0.plot.matchesSourceValues(run: run, sheet: book.sheets[0]) == true })
        XCTAssertTrue(EmpiricalCDF.safeForExport(tables))
        let native = try SigmaProject.decode(SigmaProject(workbook: book, runs: [run]).encode())
        XCTAssertEqual(EmpiricalCDF.panels(in: try XCTUnwrap(native.runs.first?.minitabTables)).count, 2)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: url) }
        try MinitabProjectWriting.encode(native).write(to: url)
        let restored = try WorkbookReading.openProject(url)
        let restoredRun = try XCTUnwrap(restored.runs.first)
        let restoredPanels = EmpiricalCDF.panels(in: try XCTUnwrap(restoredRun.minitabTables))
        XCTAssertEqual(restoredPanels.map(\.name), ["Group = A", "Group = B"])
        XCTAssertTrue(restoredPanels.allSatisfy { $0.plot.matchesSourceValues(run: restoredRun, sheet: restored.workbook.sheets[0]) == true })
        XCTAssertFalse(EmpiricalCDF.safeForExport(Array(tables.dropFirst())))
    }

    func testPanelECDFHandlesVariablesFrequencyAndRowSelection() throws {
        let data = "X,Y,Panel,Frequency\n1,10,A,2\n2,20,A,1\n3,30,B,1\n4,40,B,0\n"
        let book = try DelimitedWorkbook.read(Data(data.utf8), name: "Panels")
        let command = "ECDF C1-C2;\nOVERLAY;\nPANEL C3;\nFREQUENCY C4;\nINCLUDE;\nROWS 1:3."
        let result = try SessionCommands.execute(command, workbook: book, sheetID: 0)
        XCTAssertNil(result.issue)
        let run = try XCTUnwrap(result.reports.first)
        let panels = EmpiricalCDF.panels(in: try XCTUnwrap(run.minitabTables))
        XCTAssertEqual(panels.map(\.name), ["Panel = A", "Panel = B"])
        XCTAssertEqual(panels[0].plot.series.map { $0.points.map(\.probability) }, [[2.0 / 3, 1], [2.0 / 3, 1]])
        XCTAssertEqual(panels[1].plot.series.map { $0.points.flatMap(\.sourceRows) }, [[3], [3]])
        XCTAssertTrue(panels.allSatisfy { $0.plot.matchesSourceValues(run: run, sheet: book.sheets[0]) == true })
        let separate = try SessionCommands.execute("ECDF C1-C2;\nPANEL.", workbook: book, sheetID: 0)
        XCTAssertNil(separate.issue)
        XCTAssertEqual(EmpiricalCDF.panels(in: try XCTUnwrap(separate.reports.first?.minitabTables)).map(\.name), ["X", "Y"])
        let noLabel = try SessionCommands.execute("ECDF C1-C2;\nOVERLAY;\nPANEL.", workbook: book, sheetID: 0)
        let noLabelRun = try XCTUnwrap(noLabel.reports.first)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: url) }
        try MinitabProjectWriting.encode(SigmaProject(workbook: book, runs: [noLabelRun])).write(to: url)
        let reopened = try WorkbookReading.openProject(url)
        let reopenedRun = try XCTUnwrap(reopened.runs.first)
        XCTAssertEqual(reopenedRun.inputs, ["X", "Y"])
        let reopenedPanels = EmpiricalCDF.panels(in: try XCTUnwrap(reopenedRun.minitabTables))
        XCTAssertEqual(reopenedPanels.count, 1)
        XCTAssertEqual(reopenedPanels.first?.plot.matchesSourceValues(run: reopenedRun, sheet: reopened.workbook.sheets[0]), true)
        for bad in ["ECDF C1;\nPANEL C3;\nRC 1 1.", "ECDF C1;\nCONNECT C3;\nPANEL C3.", "ECDF C1;\nRC 1 2."] {
            XCTAssertNotNil(try SessionCommands.execute(bad, workbook: book, sheetID: 0).issue, bad)
        }
    }

    func testPanelECDFValidatesPanelMembershipAndMissingLevels() throws {
        let data = "X,Panel\n1,A\n2,A\n1,B\n2,B\n3,\n"
        let book = try DelimitedWorkbook.read(Data(data.utf8), name: "Panels")
        let result = try SessionCommands.execute("ECDF C1;\nPANEL C2.", workbook: book, sheetID: 0)
        XCTAssertNil(result.issue)
        let run = try XCTUnwrap(result.reports.first)
        var tables = try XCTUnwrap(run.minitabTables)
        let panels = EmpiricalCDF.panels(in: tables)
        XCTAssertEqual(panels.count, 3)
        XCTAssertTrue(panels.allSatisfy { $0.plot.matchesSourceValues(run: run, sheet: book.sheets[0]) == true })
        let pointIndex = panels[0].range.lowerBound + 1
        let original = tables[pointIndex]
        var rows = original.rows
        rows[0][2] = .text("3")
        tables[pointIndex] = .init(section: original.section, title: original.title, headers: original.headers, rows: rows)
        let corrupted = EmpiricalCDF.panels(in: tables)
        XCTAssertEqual(corrupted.count, 3)
        XCTAssertEqual(corrupted[0].plot.matchesSourceValues(run: run, sheet: book.sheets[0]), false)
        let withoutMissing = try SessionCommands.execute("ECDF C1;\nPANEL C2;\nNOMISS.", workbook: book, sheetID: 0)
        XCTAssertNil(withoutMissing.issue)
        XCTAssertEqual(EmpiricalCDF.panels(in: try XCTUnwrap(withoutMissing.reports.first?.minitabTables)).count, 2)
    }

    func testPanelFitMatchesSeparateCalculations() throws {
        let book = try DelimitedWorkbook.read(Data("X,Panel\n1,A\n3,A\n5,B\n9,B\n".utf8), name: "Panels")
        let paneled = try SessionCommands.execute("ECDF C1;\nPANEL C2;\nDISTRIBUTION;\nNORMAL;\nPTILES 50.", workbook: book, sheetID: 0)
        XCTAssertNil(paneled.issue)
        let panels = EmpiricalCDF.panels(in: try XCTUnwrap(paneled.reports.first?.minitabTables))
        XCTAssertEqual(panels.count, 2)
        for (index, rows) in ["1:2", "3:4"].enumerated() {
            let separate = try SessionCommands.execute("ECDF C1;\nDISTRIBUTION;\nNORMAL;\nPTILES 50;\nINCLUDE;\nROWS \(rows).", workbook: book, sheetID: 0)
            XCTAssertNil(separate.issue)
            let plot = try XCTUnwrap(separate.reports.first?.minitabTables.flatMap(EmpiricalCDF.init(tables:)))
            let actual = panels[index].plot.series[0]
            let expected = plot.series[0]
            XCTAssertEqual(actual.points.map(\.x), expected.points.map(\.x))
            XCTAssertEqual(actual.points.map(\.probability), expected.points.map(\.probability))
            XCTAssertEqual(try XCTUnwrap(actual.references.first?.point.x), try XCTUnwrap(expected.references.first?.point.x), accuracy: 1e-12)
        }
    }

    func testECDFOneHundredPanelsWithTenThousandRows() throws {
        let rows = (0..<10_000).map { "\($0),\($0 % 100)" }.joined(separator: "\n")
        let book = try DelimitedWorkbook.read(Data(("X,Panel\n" + rows).utf8), name: "Panels")
        let result = try SessionCommands.execute("ECDF C1;\nPANEL C2.", workbook: book, sheetID: 0)
        XCTAssertNil(result.issue)
        let run = try XCTUnwrap(result.reports.first)
        let panels = EmpiricalCDF.panels(in: try XCTUnwrap(run.minitabTables))
        XCTAssertEqual(panels.count, 100)
        XCTAssertTrue(panels.allSatisfy { $0.plot.series.first?.points.count == 100 })
        XCTAssertTrue(panels.allSatisfy { $0.plot.matchesSourceValues(run: run, sheet: book.sheets[0]) == true })
        let tooManyRows = (1...1025).map { "1,\($0)" }.joined(separator: "\n")
        let tooMany = try DelimitedWorkbook.read(Data(("X,Panel\n" + tooManyRows).utf8), name: "Panels")
        let rejected = try SessionCommands.execute("ECDF C1;\nPANEL C2.", workbook: tooMany, sheetID: 0)
        XCTAssertNotNil(rejected.issue)
        XCTAssertEqual(rejected.workbook, tooMany)
    }

    func testECDFRejectsRowsFromAnotherVariableOrGroup() throws {
        func swapped(_ table: MinitabProjectTable, first: String, second: String) -> MinitabProjectTable {
            var rows = table.rows
            rows[0][2] = .text(first)
            rows[1][2] = .text(second)
            return .init(section: table.section, title: table.title, headers: table.headers, rows: rows)
        }
        let overlayBook = try DelimitedWorkbook.read(Data("X,Y\n1,2\n2,1\n".utf8), name: "Overlay")
        let overlay = try SessionCommands.execute("ECDF C1 C2;\nOVERLAY.", workbook: overlayBook, sheetID: 0)
        let overlayRun = try XCTUnwrap(overlay.reports.first)
        var overlayTables = try XCTUnwrap(overlayRun.minitabTables)
        overlayTables[0] = swapped(overlayTables[0], first: "2", second: "1")
        let wrongColumn = try XCTUnwrap(EmpiricalCDF(tables: overlayTables))
        XCTAssertEqual(wrongColumn.matchesSourceValues(run: overlayRun, sheet: overlayBook.sheets[0]), false)

        let groupedBook = try DelimitedWorkbook.read(Data("X,Group\n1,A\n2,A\n1,B\n2,B\n".utf8), name: "Groups")
        let grouped = try SessionCommands.execute("ECDF C1;\nCONNECT C2.", workbook: groupedBook, sheetID: 0)
        let groupedRun = try XCTUnwrap(grouped.reports.first)
        var groupTables = try XCTUnwrap(groupedRun.minitabTables)
        groupTables[0] = swapped(groupTables[0], first: "3", second: "4")
        groupTables[1] = swapped(groupTables[1], first: "1", second: "2")
        let wrongGroup = try XCTUnwrap(EmpiricalCDF(tables: groupTables))
        XCTAssertEqual(wrongGroup.matchesSourceValues(run: groupedRun, sheet: groupedBook.sheets[0]), false)
        let project = try SigmaProject.decode(SigmaProject(workbook: groupedBook, runs: [groupedRun]).encode())
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: file) }
        try MinitabProjectWriting.encode(project).write(to: file)
        let restored = try WorkbookReading.openProject(file)
        let restoredRun = try XCTUnwrap(restored.runs.first)
        let restoredTables = try XCTUnwrap(restoredRun.minitabTables)
        let restoredPlot = try XCTUnwrap(EmpiricalCDF(tables: restoredTables))
        XCTAssertEqual(restoredPlot.matchesSourceValues(run: restoredRun, sheet: restored.workbook.sheets[0]), true)
        let metadata = try XCTUnwrap(restoredTables.first { $0.section == "Источники рядов ECDF" })
        let malformed = MinitabProjectTable(section: metadata.section, title: nil, headers: metadata.headers,
                                            rows: [[.number(0), .text("C1")]])
        let invalidTables = restoredTables.map { $0 == metadata ? malformed : $0 }
        let invalidPlot = try XCTUnwrap(EmpiricalCDF(tables: invalidTables))
        XCTAssertFalse(invalidPlot.sourceMetadataValid)
        XCTAssertEqual(invalidPlot.matchesSourceValues(run: restoredRun, sheet: restored.workbook.sheets[0]), false)
        XCTAssertFalse(EmpiricalCDF.safeForExport(invalidTables))
        let duplicated = try XCTUnwrap(EmpiricalCDF(tables: restoredTables + [metadata]))
        XCTAssertFalse(duplicated.sourceMetadataValid)
        let legacy = try XCTUnwrap(EmpiricalCDF(tables: restoredTables.filter { $0 != metadata }))
        XCTAssertTrue(legacy.sourceMetadataValid)
        XCTAssertNil(legacy.matchesSourceValues(run: restoredRun, sheet: restored.workbook.sheets[0]))
    }

    func testECDFSourceIDsSurviveRenamesAndSparseColumnNumbersInMPX() throws {
        var book = try DelimitedWorkbook.read(Data("X,Unused,Group\n1,7,A\n2,8,B\n3,9,A\n".utf8), name: "Rows")
        try book.sheets[0].deleteColumn(id: "C2")
        let result = try SessionCommands.execute("ECDF C1;\nCONNECT C3.", workbook: book, sheetID: 0)
        XCTAssertNil(result.issue)
        var project = SigmaProject(workbook: book, runs: result.reports)
        try project.workbook.sheets[0].renameColumn(id: "C3", name: "Renamed")
        let run = try XCTUnwrap(project.runs.first)
        let plot = try XCTUnwrap(run.minitabTables.flatMap(EmpiricalCDF.init(tables:)))
        XCTAssertEqual(plot.matchesSourceValues(run: run, sheet: project.workbook.sheets[0]), true)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: url) }
        try MinitabProjectWriting.encode(project).write(to: url)
        let restored = try WorkbookReading.openProject(url)
        let restoredRun = try XCTUnwrap(restored.runs.first)
        let restoredPlot = try XCTUnwrap(restoredRun.minitabTables.flatMap(EmpiricalCDF.init(tables:)))
        XCTAssertEqual(restored.workbook.sheets[0].columns.map(\.id), ["C1", "C3"])
        XCTAssertEqual(restoredPlot.matchesSourceValues(run: restoredRun, sheet: restored.workbook.sheets[0]), true)
    }

    func testECDFSourceGroupsPreserveMissingAndNumericLevels() throws {
        let book = try DelimitedWorkbook.read(Data("X,Text,Number\n1,A,1\n2,,1\n3,A,\n4,,\n".utf8), name: "Groups")
        for suffix in ["", ";\nNOMISS"] {
            let result = try SessionCommands.execute("ECDF C1;\nCONNECT C2 C3" + suffix + ".", workbook: book, sheetID: 0)
            XCTAssertNil(result.issue)
            let run = try XCTUnwrap(result.reports.first)
            let plot = try XCTUnwrap(run.minitabTables.flatMap(EmpiricalCDF.init(tables:)))
            XCTAssertTrue(plot.sourceMetadataValid)
            XCTAssertEqual(plot.matchesSourceValues(run: run, sheet: book.sheets[0]), true)
            let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
            defer { try? FileManager.default.removeItem(at: url) }
            try MinitabProjectWriting.encode(SigmaProject(workbook: book, runs: [run])).write(to: url)
            let restored = try WorkbookReading.openProject(url)
            let restoredRun = try XCTUnwrap(restored.runs.first)
            let restoredPlot = try XCTUnwrap(restoredRun.minitabTables.flatMap(EmpiricalCDF.init(tables:)))
            XCTAssertTrue(restoredPlot.sourceMetadataValid)
            XCTAssertEqual(restoredPlot.matchesSourceValues(run: restoredRun, sheet: restored.workbook.sheets[0]), true)
        }
    }

    func testNoFrameCommandKeepsAnalysisAndReferenceSettings() throws {
        let book = try DelimitedWorkbook.read(Data("X\n1\n2\n3\n4\n".utf8), name: "Frame")
        let result = try SessionCommands.execute("ECDF C1;\nREFERENCE 1 2.5;\nREFERENCE 2 50;\nNOFRAME.", workbook: book, sheetID: 0)
        XCTAssertNil(result.issue)
        let run = try XCTUnwrap(result.reports.first)
        let plot = try XCTUnwrap(run.minitabTables.flatMap(EmpiricalCDF.init(tables:)))
        XCTAssertTrue(plot.noFrame)
        XCTAssertEqual(plot.xReferenceLines, [2.5])
        XCTAssertEqual(plot.yReferenceLines, [50])
        XCTAssertEqual(plot.series.first?.points.map(\.x), [1, 2, 3, 4])
        let table = try XCTUnwrap(run.minitabTables?.first { $0.section == "Рамка ECDF" })
        XCTAssertNil(EmpiricalCDF(tables: try XCTUnwrap(run.minitabTables) + [table]))
        let old = try XCTUnwrap(EmpiricalCDF(tables: try XCTUnwrap(run.minitabTables).filter { $0 != table }))
        XCTAssertFalse(old.noFrame)
        let native = try SigmaProject.decode(SigmaProject(workbook: book, runs: [run]).encode())
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: url) }
        try MinitabProjectWriting.encode(native).write(to: url)
        let restored = try XCTUnwrap(WorkbookReading.openProject(url).runs.first?.minitabTables.flatMap(EmpiricalCDF.init(tables:)))
        XCTAssertTrue(restored.noFrame)
        XCTAssertEqual(restored.xReferenceLines, [2.5])
        for bad in ["ECDF C1;\nNOFRAME 1.", "ECDF C1;\nNOFRAME;\nNOFRAME."] {
            XCTAssertNotNil(try SessionCommands.execute(bad, workbook: book, sheetID: 0).issue)
        }
    }

    func testArchivedECDFInputsRequireMatchingDependencies() throws {
        let book = try DelimitedWorkbook.read(Data("First,Second,Group\n1,3,A\n2,4,B\n".utf8), name: "Rows")
        let sheet = book.sheets[0]
        XCTAssertEqual(SessionCommands.archivedECDFInputs(["ECDF 'Second';", "CONNECT C3."], sheet: sheet,
                                                          sourceColumns: ["C2", "C3"]), ["Second"])
        XCTAssertEqual(SessionCommands.archivedECDFInputs(["ECDF C1-C2;", "OVERLAY."], sheet: sheet,
                                                          sourceColumns: ["C1", "C2", "C3"]), ["First", "Second"])
        XCTAssertEqual(SessionCommands.archivedECDFInputs(["ECDF C1-C2."], sheet: sheet,
                                                          sourceColumns: ["C2"]), ["Second"])
        XCTAssertNil(SessionCommands.archivedECDFInputs(["ECDF C1-C2;", "OVERLAY."], sheet: sheet,
                                                       sourceColumns: ["C2", "C1"]))
        XCTAssertNil(SessionCommands.archivedECDFInputs(["ECDF C1;", "CONNECT C3."], sheet: sheet,
                                                       sourceColumns: ["C3", "C1"]))
        XCTAssertNil(SessionCommands.archivedECDFInputs(["ECDF 'Missing'."], sheet: sheet, sourceColumns: ["C1"]))
        XCTAssertNil(SessionCommands.archivedECDFInputs(["PPLOT C1."], sheet: sheet, sourceColumns: ["C1"]))
        var withDates = sheet
        withDates.columns.append(Column(id: "C4", name: "Date", kind: .dateSerial,
                                        values: [.number(45_292), .number(45_293)], dateDisplay: .date))
        XCTAssertEqual(SessionCommands.archivedECDFInputs(["ECDF C4."], sheet: withDates, sourceColumns: ["C4"]), ["Date"])
        XCTAssertNil(SessionCommands.archivedECDFInputs(["ECDF C4."], sheet: withDates, sourceColumns: ["C1"]))
        XCTAssertNil(SessionCommands.archivedECDFInputs(["ECDF C3."], sheet: withDates, sourceColumns: ["C3"]))
    }

    func testMPXRestoresECDFInputsForSeparateAndOverlaidGraphs() throws {
        let data = "First,Second,Group,Frequency\n1,4,A,1\n2,5,B,2\n3,6,A,1\n"
        let book = try DelimitedWorkbook.read(Data(data.utf8), name: "Rows")
        let commands = ["ECDF 'First';\nCONNECT C3;\nFREQUENCY C4.",
                        "ECDF C1-C2;\nOVERLAY;\nCONNECT C3;\nFREQUENCY C4.",
                        "ECDF C1-C2;\nCONNECT C3;\nFREQUENCY C4."]
        for command in commands {
            let result = try SessionCommands.execute(command, workbook: book, sheetID: 0)
            XCTAssertNil(result.issue, command)
            let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
            defer { try? FileManager.default.removeItem(at: url) }
            try MinitabProjectWriting.encode(SigmaProject(workbook: book, runs: result.reports)).write(to: url)
            let restored = try WorkbookReading.openProject(url)
            XCTAssertEqual(restored.runs.count, result.reports.count, command)
            for (before, after) in zip(result.reports, restored.runs) {
                XCTAssertEqual(after.inputs, before.inputs, command)
                XCTAssertEqual(after.minitabSourceColumns, before.minitabSourceColumns, command)
                let plot = try XCTUnwrap(after.minitabTables.flatMap(EmpiricalCDF.init(tables:)))
                XCTAssertEqual(plot.matchesSourceValues(run: after, sheet: restored.workbook.sheets[0]), true, command)
            }
        }
    }

    func testMPXRestoredECDFDetectsChangedSourceValues() throws {
        let book = try DelimitedWorkbook.read(Data("X\n1\n2\n3\n".utf8), name: "Rows")
        let result = try SessionCommands.execute("ECDF C1.", workbook: book, sheetID: 0)
        var project = SigmaProject(workbook: book, runs: result.reports)
        project.workbook.sheets[0].columns[0].values[0] = .number(99)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: url) }
        try MinitabProjectWriting.encode(project).write(to: url)
        let reopened = try WorkbookReading.openProject(url)
        let run = try XCTUnwrap(reopened.runs.first)
        XCTAssertEqual(run.inputs, ["X"])
        let plot = try XCTUnwrap(run.minitabTables.flatMap(EmpiricalCDF.init(tables:)))
        XCTAssertEqual(plot.matchesSourceValues(run: run, sheet: reopened.workbook.sheets[0]), false)
    }

    func testLinkedFrequencyRowsBecomeUnsafeWhenExcluded() throws {
        let book = try DelimitedWorkbook.read(Data("X,Group,Frequency\n1,A,2\n2,A,1\n3,B,1\n".utf8), name: "Frequency")
        let result = try SessionCommands.execute("ECDF C1;\nCONNECT C2;\nFREQUENCY C3.", workbook: book, sheetID: 0)
        let run = try XCTUnwrap(result.reports.first)
        let plot = try XCTUnwrap(run.minitabTables.flatMap(EmpiricalCDF.init(tables:)))
        XCTAssertEqual(plot.matchesSourceValues(run: run, sheet: book.sheets[0]), true)
        for invalid in [Cell.number(0), .missing, .number(-1), .number(1.5)] {
            var changed = book.sheets[0]
            changed.columns[2].values[0] = invalid
            XCTAssertEqual(plot.matchesSourceValues(run: run, sheet: changed), false, "\(invalid)")
        }
        var changed = book.sheets[0]
        changed.columns[2].values[0] = .number(5)
        XCTAssertEqual(plot.matchesSourceValues(run: run, sheet: changed), true)
        changed.columns.removeLast()
        XCTAssertEqual(plot.matchesSourceValues(run: run, sheet: changed), false)
        var tables = try XCTUnwrap(run.minitabTables)
        let index = try XCTUnwrap(tables.firstIndex { $0.section == "Источники рядов ECDF" })
        let metadata = tables[index]
        var rows = metadata.rows
        rows[0][rows[0].count - 1] = .missing
        tables[index] = .init(section: metadata.section, title: metadata.title, headers: metadata.headers, rows: rows)
        XCTAssertFalse(try XCTUnwrap(EmpiricalCDF(tables: tables)).sourceMetadataValid)
        tables[index] = .init(section: metadata.section, title: metadata.title,
                              headers: Array(metadata.headers.dropLast()), rows: metadata.rows.map { Array($0.dropLast()) })
        XCTAssertEqual(try XCTUnwrap(EmpiricalCDF(tables: tables)).matchesSourceValues(run: run, sheet: book.sheets[0]), true)
    }

    func testLegacyFrequencySourceIsRecoveredFromCommand() throws {
        let book = try DelimitedWorkbook.read(Data("X,Group,Frequency\n1,A,2\n2,A,1\n3,B,1\n".utf8), name: "Frequency")
        let result = try SessionCommands.execute("ECDF C1;\nCONNECT C2;\nFREQUENCY C3.", workbook: book, sheetID: 0)
        let run = try XCTUnwrap(result.reports.first)
        var tables = try XCTUnwrap(run.minitabTables)
        let index = try XCTUnwrap(tables.firstIndex { $0.section == "Источники рядов ECDF" })
        let metadata = tables[index]
        tables[index] = .init(section: metadata.section, title: metadata.title,
                              headers: Array(metadata.headers.dropLast()), rows: metadata.rows.map { Array($0.dropLast()) })
        let plot = try XCTUnwrap(EmpiricalCDF(tables: tables))
        XCTAssertEqual(plot.matchesSourceValues(run: run, sheet: book.sheets[0]), true)
        var changed = book.sheets[0]
        changed.columns[2].values[0] = .number(0)
        XCTAssertEqual(plot.matchesSourceValues(run: run, sheet: changed), false)
        changed.columns[2].values[0] = .missing
        XCTAssertEqual(plot.matchesSourceValues(run: run, sheet: changed), false)
        try changed.renameColumn(id: "C3", name: "Renamed")
        changed.columns[2].values[0] = .number(1)
        XCTAssertEqual(plot.matchesSourceValues(run: run, sheet: changed), true)
        var unknown = run
        unknown.minitabCommandLines = ["ECDF C1;", "CONNECT C2;", "FREQUENCY 'Missing'."]
        XCTAssertNil(plot.matchesSourceValues(run: unknown, sheet: book.sheets[0]))
        unknown = run
        unknown.minitabSourceColumns = ["C1", "C2"]
        XCTAssertNil(plot.matchesSourceValues(run: unknown, sheet: book.sheets[0]))
        unknown = run
        unknown.minitabCommandLines = nil
        XCTAssertNil(plot.matchesSourceValues(run: unknown, sheet: book.sheets[0]))
        unknown = run
        unknown.minitabCommandLines = ["ECDF C1;", "CONNECT C2;", "FREQUENCY 'Frequency'."]
        XCTAssertEqual(plot.matchesSourceValues(run: unknown, sheet: book.sheets[0]), true)
        XCTAssertNil(plot.matchesSourceValues(run: unknown, sheet: changed))
        unknown.minitabCommandLines = ["ECDF C1;", "FREQUENCY C3;", "FREQUENCY C3."]
        XCTAssertNil(plot.matchesSourceValues(run: unknown, sheet: book.sheets[0]))
        unknown.minitabCommandLines = ["ECDF C1;"]
        XCTAssertNil(plot.matchesSourceValues(run: unknown, sheet: book.sheets[0]))
        unknown.minitabCommandLines = ["ECDF C1;", "FREQUENCY C3;"]
        XCTAssertNil(plot.matchesSourceValues(run: unknown, sheet: book.sheets[0]))
        var legacy = run
        legacy.minitabTables = tables
        let project = SigmaProject(workbook: book, runs: [legacy])
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: url) }
        try MinitabProjectWriting.encode(project).write(to: url)
        for restored in [try SigmaProject.decode(project.encode()), try WorkbookReading.openProject(url)] {
            let restoredRun = try XCTUnwrap(restored.runs.first)
            let restoredPlot = try XCTUnwrap(restoredRun.minitabTables.flatMap(EmpiricalCDF.init(tables:)))
            var sheet = restored.workbook.sheets[0]
            XCTAssertEqual(restoredPlot.matchesSourceValues(run: restoredRun, sheet: sheet), true)
            sheet.columns[2].values[0] = .number(0)
            XCTAssertEqual(restoredPlot.matchesSourceValues(run: restoredRun, sheet: sheet), false)
        }
    }

    func testLegacyRowsWithoutOriginsDoNotInventGroupOrFrequency() throws {
        let book = try DelimitedWorkbook.read(Data("X,Group,Frequency\n1,A,2\n2,A,1\n3,B,1\n".utf8), name: "Frequency")
        let ungrouped = try SessionCommands.execute("ECDF C1;\nFREQUENCY C3.", workbook: book, sheetID: 0)
        let run = try XCTUnwrap(ungrouped.reports.first)
        let tables = try XCTUnwrap(run.minitabTables).filter { $0.section != "Источники рядов ECDF" }
        let plot = try XCTUnwrap(EmpiricalCDF(tables: tables))
        XCTAssertEqual(plot.matchesSourceValues(run: run, sheet: book.sheets[0]), true)
        var changed = book.sheets[0]
        changed.columns[2].values[0] = .number(0)
        XCTAssertEqual(plot.matchesSourceValues(run: run, sheet: changed), false)
        var missingCommand = run
        missingCommand.minitabCommandLines = nil
        XCTAssertNil(plot.matchesSourceValues(run: missingCommand, sheet: book.sheets[0]))
        let grouped = try SessionCommands.execute("ECDF C1;\nCONNECT C2;\nFREQUENCY C3.", workbook: book, sheetID: 0)
        let groupedRun = try XCTUnwrap(grouped.reports.first)
        let groupedTables = try XCTUnwrap(groupedRun.minitabTables).filter { $0.section != "Источники рядов ECDF" }
        let groupedPlot = try XCTUnwrap(EmpiricalCDF(tables: groupedTables))
        XCTAssertNil(groupedPlot.matchesSourceValues(run: groupedRun, sheet: book.sheets[0]))
        let implicit = try SessionCommands.execute("ECDF C1", workbook: book, sheetID: 0)
        let implicitRun = try XCTUnwrap(implicit.reports.first)
        let implicitTables = try XCTUnwrap(implicitRun.minitabTables).filter { $0.section != "Источники рядов ECDF" }
        XCTAssertEqual(try XCTUnwrap(EmpiricalCDF(tables: implicitTables)).matchesSourceValues(run: implicitRun, sheet: book.sheets[0]), true)
    }

    func testFrequencyEligibilitySurvivesProjectFormatsAndPanels() throws {
        let book = try DelimitedWorkbook.read(Data("X,Group,Frequency\n1,A,2\n2,A,1\n3,B,1\n".utf8), name: "Frequency")
        for command in ["ECDF C1;\nCONNECT C2;\nFREQUENCY C3.", "ECDF C1;\nPANEL C2;\nFREQUENCY C3."] {
            let result = try SessionCommands.execute(command, workbook: book, sheetID: 0)
            XCTAssertNil(result.issue)
            let project = SigmaProject(workbook: book, runs: result.reports)
            let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
            defer { try? FileManager.default.removeItem(at: url) }
            try MinitabProjectWriting.encode(project).write(to: url)
            for restored in [try SigmaProject.decode(project.encode()), try WorkbookReading.openProject(url)] {
                let run = try XCTUnwrap(restored.runs.first)
                let tables = try XCTUnwrap(run.minitabTables)
                let panels = EmpiricalCDF.panels(in: tables)
                let plots = panels.isEmpty ? [try XCTUnwrap(EmpiricalCDF(tables: tables))] : panels.map(\.plot)
                XCTAssertTrue(plots.allSatisfy { $0.matchesSourceValues(run: run, sheet: restored.workbook.sheets[0]) == true })
                var changed = restored.workbook.sheets[0]
                changed.columns[2].values[0] = .number(0)
                XCTAssertTrue(plots.contains { $0.matchesSourceValues(run: run, sheet: changed) == false })
            }
        }
    }

    func testSourceValueValidationOnTenThousandRows() throws {
        let rows = (0..<10_000).map { "\($0),\($0 + 20_000)" }.joined(separator: "\n")
        let book = try DelimitedWorkbook.read(Data(("X,Y\n" + rows).utf8), name: "Large ECDF")
        let result = try SessionCommands.execute("ECDF C1 C2;\nOVERLAY.", workbook: book, sheetID: 0)
        XCTAssertNil(result.issue)
        let run = try XCTUnwrap(result.reports.first)
        let plot = try XCTUnwrap(run.minitabTables.flatMap(EmpiricalCDF.init(tables:)))
        XCTAssertEqual(plot.series.map { $0.points.count }, [10_000, 10_000])
        XCTAssertEqual(plot.matchesSourceValues(run: run, sheet: book.sheets[0]), true)
    }

    func testLinkedValuesMatchSourceColumnsAndKeepLegacyResults() throws {
        let data = "X,Y,Group,Frequency\n1,4,A,2\n2,5,B,1\n3,6,A,1\n"
        let book = try DelimitedWorkbook.read(Data(data.utf8), name: "Rows")
        let result = try SessionCommands.execute("ECDF C1;\nCONNECT C3;\nFREQUENCY C4.", workbook: book, sheetID: 0)
        XCTAssertNil(result.issue)
        let run = try XCTUnwrap(result.reports.first)
        var tables = try XCTUnwrap(run.minitabTables)
        let plot = try XCTUnwrap(EmpiricalCDF(tables: tables))
        XCTAssertEqual(plot.matchesSourceValues(run: run, sheet: book.sheets[0]), true)
        let original = tables[0]
        var rows = original.rows
        XCTAssertEqual(rows.count, 2)
        rows[0][2] = .text("3")
        rows[1][2] = .text("1")
        tables[0] = MinitabProjectTable(section: original.section, title: original.title, headers: original.headers, rows: rows)
        let damaged = try XCTUnwrap(EmpiricalCDF(tables: tables))
        XCTAssertEqual(damaged.matchesSourceValues(run: run, sheet: book.sheets[0]), false)
        var legacy = run
        legacy.minitabSourceColumns = nil
        let legacyPlot = try XCTUnwrap(EmpiricalCDF(tables: tables.filter { $0.section != "Источники рядов ECDF" }))
        XCTAssertNil(legacyPlot.matchesSourceValues(run: legacy, sheet: book.sheets[0]))

        let overlay = try SessionCommands.execute("ECDF C1 C2;\nOVERLAY.", workbook: book, sheetID: 0)
        let overlayRun = try XCTUnwrap(overlay.reports.first)
        let overlayPlot = try XCTUnwrap(overlayRun.minitabTables.flatMap(EmpiricalCDF.init(tables:)))
        XCTAssertEqual(overlayPlot.series.count, 2)
        XCTAssertEqual(overlayPlot.matchesSourceValues(run: overlayRun, sheet: book.sheets[0]), true)

        let restored = try SigmaProject.decode(SigmaProject(workbook: book, runs: [run]).encode())
        let restoredRun = try XCTUnwrap(restored.runs.first)
        XCTAssertEqual(plot.matchesSourceValues(run: restoredRun, sheet: restored.workbook.sheets[0]), true)
    }

    func testRepeatedSourceRowDoesNotMakeResultSafeForExport() throws {
        let book = try DelimitedWorkbook.read(Data("X\n1\n1\n2\n".utf8), name: "Rows")
        let result = try SessionCommands.execute("ECDF C1.", workbook: book, sheetID: 0)
        let table = try XCTUnwrap(result.reports.first?.minitabTables?.first)
        var rows = table.rows
        rows[1][2] = .text("2")
        let damaged = MinitabProjectTable(section: table.section, title: table.title, headers: table.headers, rows: rows)
        XCTAssertNotNil(EmpiricalCDF(tables: [damaged]))
        XCTAssertFalse(EmpiricalCDF.safeForExport([damaged]))
    }

    func testAxisDisplaySidesSurviveProjects() throws {
        let book = try DelimitedWorkbook.read(Data("X\n1\n2\n3\n4\n".utf8), name: "Axis display")
        let command = "ECDF C1;\nSCALE 1;\nNMINOR 1;\nLDISPLAY 0 1 0 1;\nHDISPLAY 1 1 1 1;\nSCALE 2;\nLDISPLAY 1 0 1 0;\nHDISPLAY 0 1 0 0."
        let result = try SessionCommands.execute(command, workbook: book, sheetID: 0)
        XCTAssertNil(result.issue)
        let run = try XCTUnwrap(result.reports.first)
        let table = try XCTUnwrap(run.minitabTables?.first { $0.section == "Стороны шкал ECDF" })
        XCTAssertEqual(table.headers, ["Ось", "Сторона", "Линия", "Отметки", "Подписи", "Мелкие"])
        XCTAssertEqual(table.rows, [[.number(1), .number(0), .number(0), .number(1), .number(0), .number(1)],
                                   [.number(1), .number(1), .number(1), .number(1), .number(1), .number(1)],
                                   [.number(2), .number(0), .number(1), .number(0), .number(1), .number(0)],
                                   [.number(2), .number(1), .number(0), .number(1), .number(0), .number(0)]])
        let tables = try XCTUnwrap(run.minitabTables)
        let plot = try XCTUnwrap(EmpiricalCDF(tables: tables))
        XCTAssertEqual(plot.xLowDisplay, .init(line: false, majorTicks: true, majorLabels: false, minorTicks: true))
        XCTAssertEqual(plot.xHighDisplay, .init(line: true, majorTicks: true, majorLabels: true, minorTicks: true))
        XCTAssertEqual(plot.yLowDisplay, .init(line: true, majorTicks: false, majorLabels: true, minorTicks: false))
        XCTAssertEqual(plot.yHighDisplay, .init(line: false, majorTicks: true, majorLabels: false, minorTicks: false))
        XCTAssertTrue(EmpiricalCDF.safeForExport(tables))
        let old = try XCTUnwrap(EmpiricalCDF(tables: tables.filter { $0.section != table.section }))
        XCTAssertNil(old.xLowDisplay)
        XCTAssertNil(old.yHighDisplay)
        XCTAssertNil(EmpiricalCDF(tables: tables + [table]))
        let malformed = MinitabProjectTable(section: table.section, title: nil, headers: table.headers,
                                            rows: [[.number(1), .number(0), .number(2), .number(1), .number(0), .number(1)]])
        XCTAssertNil(EmpiricalCDF(tables: tables.filter { $0.section != table.section } + [malformed]))
        let native = try SigmaProject.decode(SigmaProject(workbook: book, runs: [run]).encode())
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: url) }
        try MinitabProjectWriting.encode(native).write(to: url)
        XCTAssertEqual(try WorkbookReading.openProject(url).runs.first?.minitabTables, run.minitabTables)
        for bad in ["ECDF C1;\nLDISPLAY 1 1 1 1.", "ECDF C1;\nSCALE 1;\nLDISPLAY 1 1 2 0.",
                    "ECDF C1;\nSCALE 1;\nLDISPLAY 1 1 1 0;\nLDISPLAY 1 1 1 0.",
                    "ECDF C1;\nSCALE 1;\nTICK 0 1 2;\nNMINOR 16001;\nHDISPLAY 1 0 0 1.",
                    "ECDF C1;\nSCALE 1;\nTICK 0 1 2;\nNMINOR 6000;\nLDISPLAY 1 1 1 1;\nHDISPLAY 1 0 0 1;\nMGRID 1."] {
            let output = try SessionCommands.execute(bad, workbook: book, sheetID: 0)
            XCTAssertNotNil(output.issue, bad)
            XCTAssertEqual(output.workbook, book)
        }
    }

    func testMinorGridAndCountsSurviveProjects() throws {
        let book = try DelimitedWorkbook.read(Data("X\n1\n2\n3\n4\n".utf8), name: "Minor grid")
        let command = "ECDF C1;\nSCALE 1;\nTICK 0 2 4;\nNMINOR 1;\nMGRID 1;\nSCALE 2;\nNMAJOR 3;\nNMINOR 2;\nMGRID 2;\nNOGRID."
        let result = try SessionCommands.execute(command, workbook: book, sheetID: 0)
        XCTAssertNil(result.issue)
        let run = try XCTUnwrap(result.reports.first)
        let table = try XCTUnwrap(run.minitabTables?.first { $0.section == "Дополнительная сетка ECDF" })
        XCTAssertEqual(table.headers, ["X число", "Y число", "X сетка", "Y сетка"])
        XCTAssertEqual(table.rows, [[.number(1), .number(2), .number(1), .number(1)]])
        let tables = try XCTUnwrap(run.minitabTables)
        let plot = try XCTUnwrap(EmpiricalCDF(tables: tables))
        XCTAssertEqual(plot.xMinorTickCount, 1)
        XCTAssertEqual(plot.yMinorTickCount, 2)
        XCTAssertTrue(plot.xMinorGrid && plot.yMinorGrid)
        XCTAssertFalse(plot.majorGrid)
        XCTAssertTrue(EmpiricalCDF.safeForExport(tables))
        let legacy = try XCTUnwrap(EmpiricalCDF(tables: tables.filter { $0.section != table.section }))
        XCTAssertFalse(legacy.xMinorGrid || legacy.yMinorGrid)
        XCTAssertNil(legacy.xMinorTickCount)
        let invalidTable = MinitabProjectTable(section: table.section, title: nil, headers: table.headers,
                                               rows: [[.number(1), .number(2), .number(4), .number(1)]])
        XCTAssertNil(EmpiricalCDF(tables: tables.filter { $0.section != table.section } + [invalidTable]))
        XCTAssertNil(EmpiricalCDF(tables: tables + [table]))
        let native = try SigmaProject.decode(SigmaProject(workbook: book, runs: [run]).encode())
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: url) }
        try MinitabProjectWriting.encode(native).write(to: url)
        XCTAssertEqual(try WorkbookReading.openProject(url).runs.first?.minitabTables, run.minitabTables)
        let cleared = try SessionCommands.execute("ECDF C1;\nMGRID 1;\nMGRID 2;\nNOMGRID.", workbook: book, sheetID: 0)
        let clearedPlot = try XCTUnwrap(cleared.reports.first?.minitabTables.flatMap(EmpiricalCDF.init))
        XCTAssertFalse(clearedPlot.xMinorGrid || clearedPlot.yMinorGrid)
        for axis in 1...2 {
            let single = try SessionCommands.execute("ECDF C1;\nMGRID \(axis).", workbook: book, sheetID: 0)
            let singlePlot = try XCTUnwrap(single.reports.first?.minitabTables.flatMap(EmpiricalCDF.init))
            XCTAssertEqual(singlePlot.xMinorGrid, axis == 1)
            XCTAssertEqual(singlePlot.yMinorGrid, axis == 2)
        }
        for bad in ["ECDF C1;\nMGRID.", "ECDF C1;\nMGRID 3.", "ECDF C1;\nNMINOR 1.",
                    "ECDF C1;\nSCALE 1;\nNMINOR -1.", "ECDF C1;\nSCALE 1;\nTICK 0 1 2;\nNMINOR 16001;\nMGRID 1."] {
            let output = try SessionCommands.execute(bad, workbook: book, sheetID: 0)
            XCTAssertNotNil(output.issue, bad)
            XCTAssertEqual(output.workbook, book)
        }
    }

    func testMajorTicksAndCountSurviveProjects() throws {
        let book = try DelimitedWorkbook.read(Data("X,Ticks\n1,0\n2,2\n3,4\n4,\n".utf8), name: "Ticks")
        for input in ["C2", "0:4/2"] {
            let command = "ECDF C1;\nSCALE 1;\nMIN 0;\nMAX 4;\nTICK \(input);\nSCALE 2;\nNMAJOR 5;\nREFERENCE 1 2;\nNOGRID."
            let result = try SessionCommands.execute(command, workbook: book, sheetID: 0)
            XCTAssertNil(result.issue, input)
            let run = try XCTUnwrap(result.reports.first)
            let x = try XCTUnwrap(run.minitabTables?.first { $0.section == "Деления X ECDF" })
            XCTAssertEqual(x.rows, [[.number(0)], [.number(2)], [.number(4)]])
            let n = try XCTUnwrap(run.minitabTables?.first { $0.section == "Число делений ECDF" })
            XCTAssertEqual(n.rows, [[.missing, .number(5)]])
            let plot = try XCTUnwrap(run.minitabTables.flatMap(EmpiricalCDF.init))
            XCTAssertEqual(plot.xTicks, [0, 2, 4])
            XCTAssertEqual(plot.yMajorTickCount, 5)
            XCTAssertEqual(plot.xDomain, 0...4)
            XCTAssertFalse(plot.majorGrid)
            XCTAssertTrue(EmpiricalCDF.safeForExport(try XCTUnwrap(run.minitabTables)))
            let tables = try XCTUnwrap(run.minitabTables)
            XCTAssertNil(EmpiricalCDF(tables: tables + [x]))
            let invalid = MinitabProjectTable(section: n.section, title: nil, headers: n.headers, rows: [[.number(3), .number(5)]])
            XCTAssertNil(EmpiricalCDF(tables: tables.filter { $0.section != n.section } + [invalid]))
            let legacy = try XCTUnwrap(EmpiricalCDF(tables: tables.filter { $0.section != x.section && $0.section != n.section }))
            XCTAssertNil(legacy.xTicks)
            XCTAssertNil(legacy.yMajorTickCount)
            XCTAssertEqual(run.minitabSourceColumns, input == "C2" ? ["C1", "C2"] : ["C1"])
            let project = try SigmaProject.decode(SigmaProject(workbook: book, runs: [run]).encode())
            let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
            defer { try? FileManager.default.removeItem(at: url) }
            try MinitabProjectWriting.encode(project).write(to: url)
            XCTAssertEqual(try WorkbookReading.openProject(url).runs.first?.minitabTables, run.minitabTables)
        }
        for command in ["ECDF C1;\nTICK 1.", "ECDF C1;\nSCALE 1;\nTICK 1;\nNMAJOR 3.",
                        "ECDF C1;\nSCALE 2;\nNMAJOR 1.", "ECDF C1;\nSCALE 1;\nTICK C99."] {
            let result = try SessionCommands.execute(command, workbook: book, sheetID: 0)
            XCTAssertNotNil(result.issue, command)
            XCTAssertEqual(result.workbook, book)
        }
    }

    func testScaleBoundsAndReferenceLinesSurviveProjects() throws {
        let book = try DelimitedWorkbook.read(Data("X\n1\n2\n3\n4\n".utf8), name: "Scale")
        for (scale, lower, upper) in [("PERCENT", "20", "80"), ("PROBABILITY", "0.2", "0.8")] {
            let command = "ECDF C1;\n\(scale);\nSCALE 1;\nMIN 0;\nMAX 5;\nSCALE 2;\nMIN \(lower);\nMAX \(upper);\nREFERENCE 1 2.5;\nNOGRID."
            let result = try SessionCommands.execute(command, workbook: book, sheetID: 0)
            XCTAssertNil(result.issue, scale)
            let run = try XCTUnwrap(result.reports.first)
            let table = try XCTUnwrap(run.minitabTables?.first { $0.section == "Шкалы ECDF" })
            XCTAssertEqual(table.headers, ["X от", "X до", "Y от", "Y до"])
            XCTAssertEqual(table.rows, [[.number(0), .number(5), .number(Double(lower)!), .number(Double(upper)!)]])
            let plot = try XCTUnwrap(run.minitabTables.flatMap(EmpiricalCDF.init))
            XCTAssertEqual(plot.xDomain, 0...5)
            XCTAssertEqual(plot.yDomain, Double(lower)!...Double(upper)!)
            XCTAssertFalse(plot.majorGrid)
            XCTAssertEqual(plot.xReferenceLines, [2.5])
            let old = try XCTUnwrap(EmpiricalCDF(tables: try XCTUnwrap(run.minitabTables).filter { $0.section != table.section }))
            XCTAssertEqual(old.yDomain, scale == "PERCENT" ? 0...100 : 0...1)
            let project = try SigmaProject.decode(SigmaProject(workbook: book, runs: [run]).encode())
            XCTAssertEqual(project.runs.first?.minitabTables, run.minitabTables)
            let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
            defer { try? FileManager.default.removeItem(at: url) }
            try MinitabProjectWriting.encode(project).write(to: url)
            XCTAssertEqual(try WorkbookReading.openProject(url).runs.first?.minitabTables, run.minitabTables)
        }
        for command in ["ECDF C1;\nMIN 1.", "ECDF C1;\nSCALE 3;\nMIN 1.",
                        "ECDF C1;\nSCALE 1;\nMIN 4;\nMAX 2.", "ECDF C1;\nSCALE 1;\nMIN 1;\nMIN 2."] {
            let result = try SessionCommands.execute(command, workbook: book, sheetID: 0)
            XCTAssertNotNil(result.issue, command)
            XCTAssertEqual(result.workbook, book)
        }
        let partial = try SessionCommands.execute("ECDF C1;\nSCALE 1;\nMIN 0.", workbook: book, sheetID: 0)
        XCTAssertEqual(partial.reports.first?.minitabTables.flatMap(EmpiricalCDF.init)?.xDomain.lowerBound, 0)
    }

    func testNoGridPreservesECDFAndReferenceLinesAcrossProjects() throws {
        let book = try DelimitedWorkbook.read(Data("X\n1\n2\n3\n4\n".utf8), name: "Grid")
        let command = "ECDF C1;\nREFERENCE 1 2.5;\nNOGRID."
        let output = try SessionCommands.execute(command, workbook: book, sheetID: 0)
        XCTAssertNil(output.issue)
        let run = try XCTUnwrap(output.reports.first)
        let grid = try XCTUnwrap(run.minitabTables?.first { $0.section == "Сетка ECDF" })
        XCTAssertEqual(grid.headers, ["Основная"])
        XCTAssertEqual(grid.rows, [[.number(0)]])
        let tables = try XCTUnwrap(run.minitabTables)
        let plot = try XCTUnwrap(EmpiricalCDF(tables: tables))
        XCTAssertFalse(plot.majorGrid)
        XCTAssertEqual(plot.xReferenceLines, [2.5])
        XCTAssertTrue(EmpiricalCDF.safeForExport(tables))
        let legacy = try XCTUnwrap(EmpiricalCDF(tables: tables.filter { $0.section != grid.section }))
        XCTAssertTrue(legacy.majorGrid)
        let invalid = MinitabProjectTable(section: grid.section, title: nil, headers: grid.headers, rows: [[.number(2)]])
        XCTAssertNil(EmpiricalCDF(tables: tables.filter { $0.section != grid.section } + [invalid]))
        XCTAssertNil(EmpiricalCDF(tables: tables + [grid]))
        XCTAssertNotNil(try SessionCommands.execute("ECDF C1;\nNOGRID 1.", workbook: book, sheetID: 0).issue)
        let saved = try SigmaProject.decode(SigmaProject(workbook: book, runs: [run]).encode())
        XCTAssertEqual(saved.runs.first?.minitabTables, run.minitabTables)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: url) }
        try MinitabProjectWriting.encode(saved).write(to: url)
        XCTAssertEqual(try WorkbookReading.openProject(url).runs.first?.minitabTables, run.minitabTables)
    }

    func testReferenceLinesFromValuesAndColumnSurviveProjects() throws {
        let book = try DelimitedWorkbook.read(Data("X,Markers\n1,1.5\n2,2.5\n3,\n".utf8), name: "Reference")
        for scale in ["PERCENT", "PROBABILITY"] {
            let y = scale == "PERCENT" ? "25 75" : "0.25 0.75"
            let command = "ECDF C1;\n\(scale);\nREFERENCE 1 C2;\nREFERENCE 2 \(y)."
            let result = try SessionCommands.execute(command, workbook: book, sheetID: 0)
            XCTAssertNil(result.issue, scale)
            let run = try XCTUnwrap(result.reports.first)
            XCTAssertEqual(run.minitabSourceColumns, ["C1", "C2"])
            let lines = try XCTUnwrap(run.minitabTables?.first { $0.section == "Опорные линии ECDF" })
            XCTAssertEqual(lines.headers, ["Ось", "Значение"])
            XCTAssertEqual(lines.rows, [[.number(1), .number(1.5)], [.number(1), .number(2.5)],
                                        [.number(2), .number(scale == "PERCENT" ? 25 : 0.25)],
                                        [.number(2), .number(scale == "PERCENT" ? 75 : 0.75)]])
            let plot = try XCTUnwrap(run.minitabTables.flatMap(EmpiricalCDF.init))
            XCTAssertEqual(plot.xReferenceLines, [1.5, 2.5])
            XCTAssertEqual(plot.yReferenceLines, scale == "PERCENT" ? [25, 75] : [0.25, 0.75])
            XCTAssertTrue(EmpiricalCDF.safeForExport(try XCTUnwrap(run.minitabTables)))
            let broken = MinitabProjectTable(section: lines.section, title: nil, headers: lines.headers, rows: [[.number(3), .number(1)]])
            let without = try XCTUnwrap(run.minitabTables).filter { $0.section != lines.section }
            XCTAssertNil(EmpiricalCDF(tables: without + [broken]))
            XCTAssertNil(EmpiricalCDF(tables: without + [lines, lines]))
            let legacy = try XCTUnwrap(EmpiricalCDF(tables: without))
            XCTAssertTrue(legacy.xReferenceLines.isEmpty && legacy.yReferenceLines.isEmpty)
            let native = try SigmaProject.decode(SigmaProject(workbook: book, runs: [run]).encode())
            XCTAssertEqual(native.runs.first?.minitabTables, run.minitabTables)
            let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
            defer { try? FileManager.default.removeItem(at: url) }
            try MinitabProjectWriting.encode(native).write(to: url)
            XCTAssertEqual(try WorkbookReading.openProject(url).runs.first?.minitabTables, run.minitabTables)
        }
        for command in ["ECDF C1;\nREFERENCE 3 1.", "ECDF C1;\nREFERENCE 1.", "ECDF C1;\nREFERENCE 1 C99."] {
            let invalid = try SessionCommands.execute(command, workbook: book, sheetID: 0)
            XCTAssertNotNil(invalid.issue)
            XCTAssertEqual(invalid.workbook, book)
        }
    }

    func testShortGroupingAndFrequencyColumnsActAsMissingValues() throws {
        let sheet = Worksheet(id: 0, name: "Uneven", rowCount: 4, columns: [
            Column(id: "C1", name: "Value", kind: .numeric, values: [.number(1), .number(1), .number(2), .number(3)]),
            Column(id: "C2", name: "Group", kind: .text, values: [.text("A"), .text("A")]),
            Column(id: "C3", name: "Weight", kind: .numeric, values: [.number(1), .number(2), .number(3)])
        ])
        let book = Workbook(name: "Uneven", sheets: [sheet])
        func plot(_ options: String) throws -> EmpiricalCDF {
            let result = try SessionCommands.execute("ECDF C1;\nCONNECT C2;\nFREQUENCY C3" + options + ".", workbook: book, sheetID: 0)
            XCTAssertNil(result.issue)
            return try XCTUnwrap(result.reports.first?.minitabTables.flatMap(EmpiricalCDF.init))
        }
        let all = try plot("")
        XCTAssertEqual(all.series.count, 2)
        XCTAssertEqual(all.series[0].points.first?.sourceRows, [1, 2])
        XCTAssertEqual(all.series[1].points.first?.sourceRows, [3])
        let noMissing = try plot(";\nNOMISS")
        XCTAssertEqual(noMissing.series.count, 1)
        XCTAssertEqual(noMissing.series[0].points.first?.sourceRows, [1, 2])
        var padded = sheet
        padded.columns[1].values += [.missing, .missing]
        padded.columns[2].values += [.missing]
        let paddedBook = Workbook(name: "Padded", sheets: [padded])
        for suffix in ["", ";\nNOMISS"] {
            let command = "ECDF C1;\nCONNECT C2;\nFREQUENCY C3" + suffix + "."
            let shortResult = try SessionCommands.execute(command, workbook: book, sheetID: 0)
            let paddedResult = try SessionCommands.execute(command, workbook: paddedBook, sheetID: 0)
            XCTAssertEqual(shortResult.reports.first?.minitabTables, paddedResult.reports.first?.minitabTables)
        }
    }

    func testECDFCustomAxisLabelsReachSavedResult() throws {
        let data = "X,Axis label,Keep\n1,Elapsed time,1\n2,,1\n3,,1\n4,,0\n"
        let book = try DelimitedWorkbook.read(Data(data.utf8), name: "Labels")
        let command = "ECDF C1;\nINCLUDE;\nWHERE 'C3 > 0';\nAXLABEL 1 C2;\nAXLABEL 2 'Percent passing';\nTITLE 'Process';\nSUBTITLE 'First';\nSUBTITLE 'Second';\nFOOTNOTE 'Source'."
        let result = try SessionCommands.execute(command, workbook: book, sheetID: book.sheets[0].id)
        XCTAssertNil(result.issue)
        let run = try XCTUnwrap(result.reports.first)
        XCTAssertEqual(run.minitabSourceColumns, ["C1", "C2", "C3"])
        let tables = try XCTUnwrap(run.minitabTables)
        let plot = try XCTUnwrap(EmpiricalCDF(tables: tables))
        XCTAssertEqual(plot.graphTitle, "Process")
        XCTAssertEqual(plot.subtitles, ["First", "Second"])
        XCTAssertEqual(plot.footnotes, ["Source"])
        let annotations = try XCTUnwrap(tables.first { $0.section == "Дополнительные подписи ECDF" })
        XCTAssertNil(EmpiricalCDF(tables: tables + [annotations]))
        let invalidAnnotation = MinitabProjectTable(section: annotations.section, title: nil, headers: ["Тип", "Текст"],
                                                    rows: [[.text("OTHER"), .text("Text")]])
        XCTAssertNil(EmpiricalCDF(tables: tables.filter { $0.section != annotations.section } + [invalidAnnotation]))
        let previous = try XCTUnwrap(EmpiricalCDF(tables: tables.filter { $0.section != annotations.section }))
        XCTAssertTrue(previous.subtitles.isEmpty)
        XCTAssertTrue(previous.footnotes.isEmpty)
        XCTAssertEqual(plot.xAxisLabel, "Elapsed time")
        XCTAssertEqual(plot.yAxisLabel, "Percent passing")
        let axisTable = try XCTUnwrap(tables.first { $0.section == "Подписи ECDF" })
        XCTAssertNil(EmpiricalCDF(tables: tables + [axisTable]))
        let bad = MinitabProjectTable(section: axisTable.section, title: nil, headers: ["Заголовок", "X", "Y"], rows: [[.missing, .number(1), .missing]])
        XCTAssertNil(EmpiricalCDF(tables: tables.filter { $0.section != axisTable.section } + [bad]))
        let legacy = try XCTUnwrap(EmpiricalCDF(tables: tables.filter { $0.section != axisTable.section }))
        XCTAssertNil(legacy.xAxisLabel)
        XCTAssertNil(legacy.yAxisLabel)
        let project = try SigmaProject.decode(SigmaProject(workbook: book, runs: [run]).encode())
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: url) }
        try MinitabProjectWriting.encode(project).write(to: url)
        let restored = try XCTUnwrap(WorkbookReading.openProject(url).runs.first?.minitabTables.flatMap(EmpiricalCDF.init))
        XCTAssertEqual(restored.graphTitle, plot.graphTitle)
        XCTAssertEqual(restored.subtitles, plot.subtitles)
        XCTAssertEqual(restored.footnotes, plot.footnotes)
        XCTAssertEqual(restored.xAxisLabel, plot.xAxisLabel)
        XCTAssertEqual(restored.yAxisLabel, plot.yAxisLabel)
        let overridden = try SessionCommands.execute("ECDF C1;\nAXLABEL 1 C2;\nAXLABEL 1 'Override'.", workbook: book, sheetID: book.sheets[0].id)
        XCTAssertNil(overridden.issue)
        XCTAssertEqual(overridden.reports.first?.minitabSourceColumns, ["C1"])
        XCTAssertEqual(overridden.reports.first?.minitabTables.flatMap(EmpiricalCDF.init)?.xAxisLabel, "Override")
        for clause in ["AXLABEL 0 'X'", "AXLABEL 3 'Z'", "AXLABEL 1 C1"] {
            let invalid = try SessionCommands.execute("ECDF C1;\n" + clause + ".", workbook: book, sheetID: book.sheets[0].id)
            XCTAssertNotNil(invalid.issue, clause)
        }
    }

    func testShiftedWeibullFixedShapeAndThresholdEstimateWeightedScale() throws {
        let book = try DelimitedWorkbook.read(Data("Value,Weight\n1,2\n2,1\n4,1\n".utf8), name: "Weibull")
        let command = "ECDF C1;\nFREQUENCY C2;\nDISTRIBUTION;\nTWEIBULL;\nHPARAMETERS 2 '*' 0.5;\nPTILES 50."
        let result = try SessionCommands.execute(command, workbook: book, sheetID: book.sheets[0].id)
        XCTAssertNil(result.issue)
        let run = try XCTUnwrap(result.reports.first)
        let point = try XCTUnwrap(run.minitabTables.flatMap(EmpiricalCDF.init)?.series.first?.references.first?.point)
        let scale = sqrt((2 * pow(1.0 - 0.5, 2) + pow(2.0 - 0.5, 2) + pow(4.0 - 0.5, 2)) / 4)
        XCTAssertEqual(point.x, 0.5 + scale * sqrt(log(2)), accuracy: 1e-10)
        XCTAssertEqual(point.probability, 0.5)
        let project = try SigmaProject.decode(SigmaProject(workbook: book, runs: [run]).encode())
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: url) }
        try MinitabProjectWriting.encode(project).write(to: url)
        XCTAssertEqual(try WorkbookReading.openProject(url).runs.first?.minitabTables, run.minitabTables)
        let replay = try SessionCommands.execute(try XCTUnwrap(result.history.first?.text), workbook: book, sheetID: book.sheets[0].id)
        XCTAssertNil(replay.issue)
        XCTAssertEqual(replay.reports.first?.minitabTables, run.minitabTables)
        let unsupported = try SessionCommands.execute("ECDF C1;\nDISTRIBUTION;\nTWEIBULL;\nHPARAMETERS '*' 3 0.5.", workbook: book, sheetID: book.sheets[0].id)
        XCTAssertNotNil(unsupported.issue)
        let stars = try SessionCommands.execute("ECDF C1;\nDISTRIBUTION;\nWEIBULL;\nHPARAMETERS '*' '*'.", workbook: book, sheetID: book.sheets[0].id)
        let defaults = try SessionCommands.execute("ECDF C1;\nDISTRIBUTION;\nWEIBULL.", workbook: book, sheetID: book.sheets[0].id)
        XCTAssertNil(stars.issue)
        XCTAssertNil(defaults.issue)
        XCTAssertEqual(stars.reports.first?.minitabTables, defaults.reports.first?.minitabTables)
    }

    func testNormalFixedSigmaEstimatesWeightedMeanAndReplays() throws {
        let book = try DelimitedWorkbook.read(Data("Value,Weight,Keep\n3,1,1\n7,3,1\n100,1,0\n".utf8), name: "Fixed sigma")
        for star in ["'*'", "*"] {
            let command = "ECDF C1;\nFREQUENCY C2;\nINCLUDE;\nWHERE 'C3 > 0';\nDISTRIBUTION;\nNORMAL;\nHPARAMETERS \(star) 2;\nPTILES 50 84.1344746068543."
            let result = try SessionCommands.execute(command, workbook: book, sheetID: book.sheets[0].id)
            XCTAssertNil(result.issue, star)
            let run = try XCTUnwrap(result.reports.first)
            XCTAssertEqual(run.minitabSourceColumns, ["C1", "C2", "C3"])
            let series = try XCTUnwrap(run.minitabTables.flatMap(EmpiricalCDF.init)?.series.first)
            let summary = try XCTUnwrap(series.summary)
            XCTAssertEqual(summary.count, 4)
            XCTAssertEqual(summary.mean, 6, accuracy: 1e-12)
            XCTAssertEqual(summary.standardDeviation, 2, accuracy: 1e-12)
            XCTAssertEqual(series.references[0].point.x, 6, accuracy: 1e-10)
            XCTAssertEqual(series.references[1].point.x, 8, accuracy: 1e-7)
            let replay = try SessionCommands.execute(try XCTUnwrap(result.history.first?.text), workbook: book, sheetID: book.sheets[0].id)
            XCTAssertNil(replay.issue)
            XCTAssertEqual(replay.reports.first?.minitabTables, run.minitabTables)
            let project = try SigmaProject.decode(SigmaProject(workbook: book, runs: [run]).encode())
            let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
            defer { try? FileManager.default.removeItem(at: url) }
            try MinitabProjectWriting.encode(project).write(to: url)
            XCTAssertEqual(try WorkbookReading.openProject(url).runs.first?.minitabTables, run.minitabTables)
        }
        for arguments in ["7 '*'", "'*' 0", "'*' -1", "'*' '*' 2"] {
            let result = try SessionCommands.execute("ECDF C1;\nDISTRIBUTION;\nNORMAL;\nHPARAMETERS " + arguments + ".", workbook: book, sheetID: book.sheets[0].id)
            XCTAssertNotNil(result.issue, arguments)
        }
        let allEstimated = try SessionCommands.execute("ECDF C1;\nDISTRIBUTION;\nNORMAL;\nHPARAMETERS '*' '*'.", workbook: book, sheetID: book.sheets[0].id)
        let defaults = try SessionCommands.execute("ECDF C1;\nDISTRIBUTION;\nNORMAL.", workbook: book, sheetID: book.sheets[0].id)
        XCTAssertNil(allEstimated.issue)
        XCTAssertEqual(allEstimated.reports.first?.minitabTables, defaults.reports.first?.minitabTables)
    }

    func testNormalSummaryMatchesMinitabReferenceAndSurvivesProjects() throws {
        let data = "C1\n12.1\n11.6\n12.4\n11.9\n12.7\n11.8\n12.2\n12.1\n11.4\n12.6\n12\n11.7\n11.6\n11.7\n11.2\n11.5\n11.9\n11.3\n11.8\n11.4\n11.7\n11\n11.2\n11.6\n"
        let book = try DelimitedWorkbook.read(Data(data.utf8), name: "ECDF reference")
        let result = try SessionCommands.execute("ECDF C1;\nDISTRIBUTION.", workbook: book, sheetID: book.sheets[0].id)
        XCTAssertNil(result.issue)
        let run = try XCTUnwrap(result.reports.first)
        let tables = try XCTUnwrap(run.minitabTables)
        let summary = try XCTUnwrap(EmpiricalCDF(tables: tables)?.series.first?.summary)
        XCTAssertEqual(summary.count, 24)
        XCTAssertEqual(summary.mean, 11.77, accuracy: 0.005)
        XCTAssertEqual(summary.standardDeviation, 0.4351, accuracy: 0.00005)
        let metadata = try XCTUnwrap(tables.first { $0.headers == ["N", "Среднее", "Стандартное отклонение"] })
        let legacy = tables.filter { $0.section != metadata.section }
        XCTAssertNotNil(EmpiricalCDF(tables: legacy))
        XCTAssertNil(EmpiricalCDF(tables: legacy)?.series.first?.summary)
        let malformed = MinitabProjectTable(section: metadata.section, title: metadata.title, headers: metadata.headers,
                                            rows: [[.number(24), .number(11), .number(-1)]])
        XCTAssertNil(EmpiricalCDF(tables: legacy + [malformed]))
        XCTAssertNil(EmpiricalCDF(tables: tables + [metadata]))
        XCTAssertFalse(EmpiricalCDF.safeForExport(legacy + [malformed]))
        for row: [Cell] in [[.number(24), .number(summary.mean + 2), .number(summary.standardDeviation)],
                            [.number(24), .number(summary.mean), .number(summary.standardDeviation * 2)],
                            [.number(1), .number(summary.mean), .number(summary.standardDeviation)]] {
            let inconsistent = MinitabProjectTable(section: metadata.section, title: metadata.title,
                                                   headers: metadata.headers, rows: [row])
            XCTAssertNil(EmpiricalCDF(tables: legacy + [inconsistent]))
            XCTAssertFalse(EmpiricalCDF.safeForExport(legacy + [inconsistent]))
            var damaged = run
            damaged.minitabTables = legacy + [inconsistent]
            let preserved = try SigmaProject.decode(SigmaProject(workbook: book, runs: [damaged]).encode())
            XCTAssertEqual(preserved.runs.first?.minitabTables, damaged.minitabTables)
        }
        let project = try SigmaProject.decode(SigmaProject(workbook: book, runs: [run]).encode())
        XCTAssertEqual(project.runs.first?.minitabTables, tables)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: url) }
        try MinitabProjectWriting.encode(project).write(to: url)
        let reopened = try XCTUnwrap(WorkbookReading.openProject(url).runs.first)
        let restored = try XCTUnwrap(reopened.minitabTables.flatMap(EmpiricalCDF.init)?.series.first?.summary)
        XCTAssertEqual(restored.count, summary.count)
        XCTAssertEqual(restored.mean, summary.mean, accuracy: 1e-12)
        XCTAssertEqual(restored.standardDeviation, summary.standardDeviation, accuracy: 1e-12)
    }

    func testNormalSummaryUsesFrequencyAndHistoricalParameters() throws {
        let book = try DelimitedWorkbook.read(Data("X,W\n1,2\n3,1\n".utf8), name: "Weighted")
        func summary(_ suffix: String) throws -> EmpiricalCDF.Summary {
            let result = try SessionCommands.execute("ECDF C1;\nFREQUENCY C2;\nDISTRIBUTION" + suffix + ".", workbook: book, sheetID: book.sheets[0].id)
            XCTAssertNil(result.issue)
            return try XCTUnwrap(result.reports.first?.minitabTables.flatMap(EmpiricalCDF.init)?.series.first?.summary)
        }
        let estimated = try summary("")
        XCTAssertEqual(estimated.count, 3)
        XCTAssertEqual(estimated.mean, 5.0 / 3.0, accuracy: 1e-12)
        XCTAssertEqual(estimated.standardDeviation, sqrt(4.0 / 3.0), accuracy: 1e-12)
        let historical = try summary(";\nNORMAL;\nHPARAMETERS 4 2")
        XCTAssertEqual(historical.count, 3)
        XCTAssertEqual(historical.mean, 4)
        XCTAssertEqual(historical.standardDeviation, 2)
    }

    func testDefaultFitKeepsStepsWhenSampleDeviationOverflows() throws {
        let limit = Double.greatestFiniteMagnitude
        let column = Column(id: "C1", name: "X", kind: .numeric, values: [.number(-limit), .number(limit)])
        let sheet = Worksheet(id: 0, name: "X", rowCount: 2, columns: [column])
        let book = Workbook(name: "X", sheets: [sheet])
        let output = try SessionCommands.execute("ECDF C1.", workbook: book, sheetID: 0)
        XCTAssertNil(output.issue)
        let tables = try XCTUnwrap(output.reports.first?.minitabTables)
        XCTAssertTrue(EmpiricalCDF.safeForExport(tables))
        let series = try XCTUnwrap(EmpiricalCDF(tables: tables)?.series.first)
        XCTAssertEqual(series.points.map(\.x), [-limit, limit])
        XCTAssertEqual(series.points.map(\.probability), [0.5, 1])
        XCTAssertTrue(series.fit.isEmpty)
        let explicit = try SessionCommands.execute("ECDF C1;\nDISTRIBUTION;\nNORMAL.", workbook: book, sheetID: 0)
        XCTAssertNotNil(explicit.issue)
    }

    func testDefaultFitAfterExclusionMatchesMinitabAndExplicitConnectKeepsOnlySteps() throws {
        // Minitab 22.6 D64.MPX, C1 with rows 1 and 3 excluded.
        let values = [12.1, 11.6, 12.4, 11.9, 12.7, 11.8, 12.2, 12.1, 11.4, 12.6, 12, 11.7,
                      11.6, 11.7, 11.2, 11.5, 11.9, 11.3, 11.8, 11.4, 11.7, 11, 11.2, 11.6]
        let column = Column(id: "C1", name: "X", kind: .numeric, values: values.map(Cell.number))
        let sheet = Worksheet(id: 0, name: "D64", rowCount: values.count, columns: [column])
        let book = Workbook(name: "D64", sheets: [sheet])
        func curve(_ options: String) throws -> EmpiricalCDF.Series {
            let result = try SessionCommands.execute("ECDF C1;\n" + options + "EXCLUDE;\nROWS 1 3.",
                                                     workbook: book, sheetID: sheet.id)
            XCTAssertNil(result.issue)
            let saved = try SigmaProject.decode(SigmaProject(workbook: book, runs: result.reports).encode())
            return try XCTUnwrap(saved.runs.first?.minitabTables.flatMap(EmpiricalCDF.init)?.series.first)
        }
        let fitted = try curve("")
        let summary = try XCTUnwrap(fitted.summary)
        XCTAssertEqual(summary.count, 22)
        XCTAssertEqual(summary.mean, 11.72272727272727, accuracy: 1e-12)
        XCTAssertEqual(summary.standardDeviation, 0.4253086477929245, accuracy: 1e-12)
        XCTAssertEqual(try XCTUnwrap(fitted.fit.first?.x), 10.733311404138533, accuracy: 1e-8)
        XCTAssertEqual(try XCTUnwrap(fitted.fit.last?.x), 12.712143141316009, accuracy: 1e-8)
        XCTAssertEqual(fitted.points.count, 14)
        XCTAssertEqual(fitted.points.first { $0.x == 12.1 }?.sourceRows, [8])
        let explicit = try curve("DISTRIBUTION;\nNORMAL;\n")
        XCTAssertEqual(fitted.fit.map(\.x), explicit.fit.map(\.x))
        XCTAssertEqual(fitted.fit.map(\.probability), explicit.fit.map(\.probability))
        for point in fitted.fit {
            let z = (11.72272727272727 - point.x) / (0.4253086477929245 * sqrt(2))
            XCTAssertEqual(point.probability, 0.5 * erfc(z), accuracy: 1e-10)
        }
        let steps = try curve("CONNECT;\n")
        XCTAssertTrue(steps.fit.isEmpty)
        XCTAssertNil(steps.summary)
        XCTAssertEqual(steps.points.map(\.probability), fitted.points.map(\.probability))
        XCTAssertEqual(steps.points.map(\.sourceRows), fitted.points.map(\.sourceRows))
    }

    func testExcludedBrushedRowsDoNotEnterEmpiricalCurve() throws {
        let workbook = try DelimitedWorkbook.read(Data("Value\n10\n2\n15\n6\n9\n30\n80\n3".utf8), name: "Exclude")
        let sheet = try XCTUnwrap(workbook.sheets.first)
        let brush = SessionCommands.BrushedSelection(revision: sheet.dataRevision, rows: [2, 4, 5, 8])
        let result = try SessionCommands.execute("ECDF C1;\nEXCLUDE;\nBRUSHED.", workbook: workbook,
                                                 sheetID: sheet.id, brushedSelections: [sheet.id: brush])
        XCTAssertNil(result.issue)
        let plot = try XCTUnwrap(result.reports.first?.minitabTables.flatMap(EmpiricalCDF.init))
        let points = try XCTUnwrap(plot.series.first?.points)
        XCTAssertEqual(points.map(\.x), [10, 15, 30, 80])
        XCTAssertEqual(points.flatMap(\.sourceRows).sorted(), [1, 3, 6, 7])
        XCTAssertEqual(points.map(\.probability), [0.25, 0.5, 0.75, 1])
        let replay = try SessionCommands.execute(try XCTUnwrap(result.history.first?.text), workbook: workbook, sheetID: sheet.id)
        XCTAssertEqual(replay.reports.first?.minitabTables, result.reports.first?.minitabTables)
    }

    func testDistributionGraphsSubsetBeforeFittingAndReplayBrushedRows() throws {
        let data = Data("Value,Group,Count\n10,A,1\n2,A,2\n15,B,1\n6,A,1\n9,B,2\n30,B,1\n80,A,1\n3,B,1".utf8)
        let workbook = try DelimitedWorkbook.read(data, name: "Distributions")
        let sheet = try XCTUnwrap(workbook.sheets.first)
        let brush = SessionCommands.BrushedSelection(revision: sheet.dataRevision, rows: [2, 4, 5, 8])
        let graphs = ["ECDF C1;\nCONNECT C2;\nFREQUENCY C3", "PPLOT C1;\nSYMBOL C2;\nFITD C2;\nFREQUENCY C3"]
        for graph in graphs {
            let command = graph + ";\nINCLUDE;\nBRUSHED."
            let result = try SessionCommands.execute(command, workbook: workbook, sheetID: sheet.id,
                                                     brushedSelections: [sheet.id: brush])
            XCTAssertNil(result.issue)
            XCTAssertEqual(result.workbook, workbook)
            let tables = try XCTUnwrap(result.reports.first?.minitabTables)
            if graph.hasPrefix("ECDF") {
                let plot = try XCTUnwrap(EmpiricalCDF(tables: tables))
                XCTAssertEqual(plot.series.map { $0.points.map(\.sourceRows) }, [[[2], [4]], [[8], [5]]])
                XCTAssertEqual(plot.series[0].points[0].probability, 2.0 / 3.0)
            } else {
                let plot = try XCTUnwrap(GroupedProbabilityPlot(tables: tables))
                XCTAssertEqual(plot.groups.map(\.sourceRows), [[0: 2, 1: 2, 2: 4], [0: 8, 1: 5, 2: 5]])
                XCTAssertEqual(try XCTUnwrap(plot.groups[0].fit.firstParameter), 10.0 / 3.0, accuracy: 1e-12)
            }
            let history = try XCTUnwrap(result.history.first?.text)
            XCTAssertTrue(history.contains("ROWS 2 4:5 8"))
            let replay = try SessionCommands.execute(history, workbook: workbook, sheetID: sheet.id)
            XCTAssertEqual(replay.reports.first?.minitabTables, tables)
            let explicit = try SessionCommands.execute(graph + ";\nINCLUDE;\nROWS 2:8/2.", workbook: workbook, sheetID: sheet.id)
            XCTAssertNil(explicit.issue)
            let filtered = try SessionCommands.execute(graph + ";\nINCLUDE;\nROWS 1 3;\nEXCLUDE;\nWHERE \"C1 = 10 OR C1 = 15 OR C1 = 9 OR C1 = 80\".",
                                                       workbook: workbook, sheetID: sheet.id)
            XCTAssertNil(filtered.issue)
            XCTAssertEqual(filtered.reports.first?.minitabTables, explicit.reports.first?.minitabTables)
            let absent = try SessionCommands.execute(command, workbook: workbook, sheetID: sheet.id)
            XCTAssertNotNil(absent.issue)
            XCTAssertTrue(absent.reports.isEmpty)
        }
    }

    func testGroupedFrequencyCurvePreservesTiesAndMissingRowsThroughMPX() throws {
        let data = Data("Value,Group,Count\n1,A,1\n1,A,2\n2,A,1\n5,A,0\n3,B,1\n6,B,1\n*,B,3\n8,B,*\n9,,1".utf8)
        let workbook = try DelimitedWorkbook.read(data, name: "ECDF")
        let command = "ECDF C1;\nCONNECT C2;\nFREQUENCY C3;\nNOMISS;\nPROBABILITY;\nDISTRIBUTION;\nNORMAL;\nPTILES 50;\nPSHOW 2;\nPTILES 2;\nDVALUE;\nPSHOW 3."
        let result = try SessionCommands.execute(command, workbook: workbook, sheetID: 0)
        XCTAssertNil(result.issue)
        let project = SigmaProject(workbook: result.workbook, runs: result.reports)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension("mpx")
        defer { try? FileManager.default.removeItem(at: url) }
        try MinitabProjectWriting.encode(SigmaProject.decode(project.encode())).write(to: url)
        let restored = try WorkbookReading.openProject(url)
        let tables = try XCTUnwrap(restored.runs.first?.minitabTables)
        let empirical = tables.filter { $0.section == EmpiricalCDF.section(for: .probability) }
        XCTAssertEqual(empirical.map { $0.rows.map { $0.last?.text } }, [["1 2", "3"], ["5", "6"]])
        let plot = try XCTUnwrap(EmpiricalCDF(tables: tables))
        XCTAssertEqual(plot.scale, .probability)
        let restoredRun = try XCTUnwrap(restored.runs.first)
        XCTAssertEqual(plot.matchesSourceValues(run: restoredRun, sheet: restored.workbook.sheets[0]), true)
        XCTAssertEqual(plot.series.map(\.name), ["Group = A", "Group = B"])
        XCTAssertEqual(plot.series[0].points.map(\.x), [1, 2])
        XCTAssertEqual(plot.series[0].points.map(\.probability), [0.75, 1])
        XCTAssertEqual(plot.series[0].points.map(\.sourceRows), [[1, 2], [3]])
        XCTAssertEqual(plot.series[1].points.map(\.x), [3, 6])
        XCTAssertEqual(plot.series[1].points.map(\.probability), [0.5, 1])
        XCTAssertEqual(plot.series[1].points.map(\.sourceRows), [[5], [6]])
        XCTAssertEqual(try XCTUnwrap(plot.series[0].fit.first(where: { $0.x == 1.25 })).probability, 0.5, accuracy: 1e-12)
        let references = plot.series[0].references
        XCTAssertEqual(references.count, 2)
        XCTAssertEqual(references[0].point.x, 1.25)
        XCTAssertEqual(references[0].point.probability, 0.5)
        XCTAssertEqual(references[0].labels, .value)
        XCTAssertEqual(references[1].point.x, 2)
        XCTAssertEqual(references[1].point.probability, 0.9331927987311419, accuracy: 1e-12)
        XCTAssertEqual(references[1].labels, .probability)
        XCTAssertTrue(plot.series[0].fit.allSatisfy { $0.sourceRows.isEmpty })
        XCTAssertTrue(references.allSatisfy { $0.point.sourceRows.isEmpty })

        let previous = MinitabProjectTable(section: empirical[0].section, title: empirical[0].title,
                                          headers: Array(empirical[0].headers.dropLast()),
                                          rows: empirical[0].rows.map { Array($0.dropLast()) })
        let previousPoints = try XCTUnwrap(EmpiricalCDF(tables: [previous])?.series.first?.points)
        XCTAssertEqual(previousPoints.map(\.probability), [0.75, 1])
        XCTAssertTrue(previousPoints.allSatisfy { $0.sourceRows.isEmpty })

        let bad = try SessionCommands.execute("ECDF C1;\nFREQUENCY C2.", workbook: workbook, sheetID: 0)
        XCTAssertNotNil(bad.issue)
    }
    func testNormalFitExtendsBothGroupsToCommonPercentileRange() throws {
        let workbook = try DelimitedWorkbook.read(Data("X,Group\n-1,A\n0,A\n1,A\n8,B\n9,B\n10,B\n".utf8), name: "ECDF")
        let result = try SessionCommands.execute("ECDF C1;\nCONNECT C2;\nDISTRIBUTION C2;\nNORMAL.", workbook: workbook, sheetID: 0)
        XCTAssertNil(result.issue)
        let plot = try XCTUnwrap(result.reports.first?.minitabTables.flatMap(EmpiricalCDF.init))
        XCTAssertEqual(plot.series.count, 2)
        for series in plot.series {
            XCTAssertEqual(try XCTUnwrap(series.fit.first?.x), -2.326347874, accuracy: 1e-8)
            XCTAssertEqual(try XCTUnwrap(series.fit.last?.x), 11.326347874, accuracy: 1e-8)
        }
        XCTAssertEqual(plot.series[0].points.map(\.x), [-1, 0, 1])
        XCTAssertEqual(plot.series[1].points.map(\.x), [8, 9, 10])
        let project = SigmaProject(workbook: result.workbook, runs: result.reports)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension("mpx")
        defer { try? FileManager.default.removeItem(at: url) }
        try MinitabProjectWriting.encode(project).write(to: url)
        for restored in [try SigmaProject.decode(project.encode()), try WorkbookReading.openProject(url)] {
            let restoredPlot = try XCTUnwrap(restored.runs.first?.minitabTables.flatMap(EmpiricalCDF.init))
            XCTAssertEqual(restoredPlot.series.count, 2)
            for series in restoredPlot.series {
                XCTAssertEqual(try XCTUnwrap(series.fit.first?.x), -2.326347874, accuracy: 1e-8)
                XCTAssertEqual(try XCTUnwrap(series.fit.last?.x), 11.326347874, accuracy: 1e-8)
            }
        }
        let withReference = try SessionCommands.execute("ECDF C1;\nCONNECT C2;\nDISTRIBUTION C2;\nNORMAL;\nPTILES 0.1.", workbook: workbook, sheetID: 0)
        XCTAssertNil(withReference.issue)
        let referenced = try XCTUnwrap(withReference.reports.first?.minitabTables.flatMap(EmpiricalCDF.init))
        let left = try XCTUnwrap(referenced.series[0].references.first?.point.x)
        XCTAssertLessThan(left, -2.326347874)
        for series in referenced.series {
            XCTAssertEqual(try XCTUnwrap(series.fit.first?.x), left, accuracy: 1e-10)
            let referenceX = try XCTUnwrap(series.references.first?.point.x)
            XCTAssertTrue(series.fit.contains { $0.x == referenceX })
        }
    }

    func testNormalFitKeepsObservationsOutsideHistoricalPercentiles() throws {
        let workbook = try DelimitedWorkbook.read(Data("X\n-1\n0\n1\n".utf8), name: "ECDF")
        let result = try SessionCommands.execute("ECDF C1;\nDISTRIBUTION;\nNORMAL;\nHPARAMETERS 100 2.", workbook: workbook, sheetID: 0)
        XCTAssertNil(result.issue)
        let series = try XCTUnwrap(result.reports.first?.minitabTables.flatMap(EmpiricalCDF.init)?.series.first)
        XCTAssertEqual(series.fit.first?.x, -1)
        XCTAssertEqual(try XCTUnwrap(series.fit.last?.x), 104.652695748, accuracy: 1e-8)
        XCTAssertEqual(series.points.map(\.x), [-1, 0, 1])
    }

    func testNormalFitRangeMatchesNativeMinitabSingleAndGrouped() throws {
        guard let path = ProcessInfo.processInfo.environment["SIGMATAB_ECDF_NATIVE_GROUP_FIT"] else {
            throw XCTSkip("SIGMATAB_ECDF_NATIVE_GROUP_FIT is not set")
        }
        let project = try WorkbookReading.openProject(URL(fileURLWithPath: path))
        let sheet = try XCTUnwrap(project.workbook.sheets.first)
        for (options, minimum, maximum, count) in [
            ("DISTRIBUTION;\nNORMAL", -1.282843015940192, 10.461819197333941, 1),
            ("CONNECT C1;\nDISTRIBUTION C1;\nNORMAL", -1.4959031316508256, 10.57556171497911, 2)
        ] {
            let result = try SessionCommands.execute("ECDF C7;\n\(options).", workbook: project.workbook, sheetID: sheet.id)
            XCTAssertNil(result.issue)
            let plot = try XCTUnwrap(result.reports.first?.minitabTables.flatMap(EmpiricalCDF.init))
            XCTAssertEqual(plot.series.count, count)
            for series in plot.series {
                XCTAssertEqual(try XCTUnwrap(series.fit.first?.x), minimum, accuracy: 1e-8)
                XCTAssertEqual(try XCTUnwrap(series.fit.last?.x), maximum, accuracy: 1e-8)
            }
        }
    }

    func testNormalFitRangeMatchesNativeMinitabWithExtremeObservation() throws {
        guard let path = ProcessInfo.processInfo.environment["SIGMATAB_ECDF_NATIVE_OUTLIER"] else {
            throw XCTSkip("SIGMATAB_ECDF_NATIVE_OUTLIER is not set")
        }
        let project = try WorkbookReading.openProject(URL(fileURLWithPath: path))
        let sheet = try XCTUnwrap(project.workbook.sheets.first)
        let result = try SessionCommands.execute("ECDF C7;\nDISTRIBUTION;\nNORMAL.", workbook: project.workbook, sheetID: sheet.id)
        XCTAssertNil(result.issue)
        let series = try XCTUnwrap(result.reports.first?.minitabTables.flatMap(EmpiricalCDF.init)?.series.first)
        // The bounds come from the saved Minitab 22.6 graph model, not rounded axis labels.
        XCTAssertEqual(try XCTUnwrap(series.fit.first?.x), -31.905498040422316, accuracy: 1e-8)
        XCTAssertEqual(try XCTUnwrap(series.fit.last?.x), 100, accuracy: 1e-8)
        XCTAssertEqual(series.points.last?.x, 100)
    }

    func testExponentialFitExtendsToPercentilesAndSurvivesProjects() throws {
        let workbook = try DelimitedWorkbook.read(Data("X\n1\n2\n3\n".utf8), name: "ECDF")
        let result = try SessionCommands.execute("ECDF C1;\nDISTRIBUTION;\nEXPONENTIAL.", workbook: workbook, sheetID: 0)
        XCTAssertNil(result.issue)
        let project = SigmaProject(workbook: result.workbook, runs: result.reports)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension("mpx")
        defer { try? FileManager.default.removeItem(at: url) }
        try MinitabProjectWriting.encode(project).write(to: url)
        for restored in [project, try SigmaProject.decode(project.encode()), try WorkbookReading.openProject(url)] {
            let series = try XCTUnwrap(restored.runs.first?.minitabTables.flatMap(EmpiricalCDF.init)?.series.first)
            XCTAssertEqual(try XCTUnwrap(series.fit.first?.x), -2 * log(0.99), accuracy: 1e-10)
            XCTAssertEqual(try XCTUnwrap(series.fit.last?.x), -2 * log(0.01), accuracy: 1e-10)
            XCTAssertEqual(series.points.map(\.x), [1, 2, 3])
        }
        let reference = try SessionCommands.execute("ECDF C1;\nDISTRIBUTION;\nEXPONENTIAL;\nPTILES 99.9.", workbook: workbook, sheetID: 0)
        XCTAssertNil(reference.issue)
        let referenceSeries = try XCTUnwrap(reference.reports.first?.minitabTables.flatMap(EmpiricalCDF.init)?.series.first)
        XCTAssertEqual(try XCTUnwrap(referenceSeries.fit.last?.x), -2 * log(0.001), accuracy: 1e-10)
        let historical = try SessionCommands.execute("ECDF C1;\nDISTRIBUTION;\nEXPONENTIAL;\nHPARAMETERS 0.1.", workbook: workbook, sheetID: 0)
        XCTAssertNil(historical.issue)
        let historicalSeries = try XCTUnwrap(historical.reports.first?.minitabTables.flatMap(EmpiricalCDF.init)?.series.first)
        XCTAssertEqual(historicalSeries.fit.last?.x, 3)
    }

    func testExponentialFitRangeMatchesNativeMinitab() throws {
        guard let path = ProcessInfo.processInfo.environment["SIGMATAB_ECDF_NATIVE_EXPONENTIAL"] else {
            throw XCTSkip("SIGMATAB_ECDF_NATIVE_EXPONENTIAL is not set")
        }
        let project = try WorkbookReading.openProject(URL(fileURLWithPath: path))
        let sheet = try XCTUnwrap(project.workbook.sheets.first)
        let result = try SessionCommands.execute("ECDF C7;\nDISTRIBUTION;\nEXPONENTIAL.", workbook: project.workbook, sheetID: sheet.id)
        XCTAssertNil(result.issue)
        let series = try XCTUnwrap(result.reports.first?.minitabTables.flatMap(EmpiricalCDF.init)?.series.first)
        XCTAssertEqual(try XCTUnwrap(series.fit.first?.x), 0.046125896707148714, accuracy: 1e-8)
        XCTAssertEqual(try XCTUnwrap(series.fit.last?.x), 21.135373724224653, accuracy: 1e-8)
    }

    func testGroupedExponentialFitUsesCommonRangeAndRetainsReferences() throws {
        let workbook = try DelimitedWorkbook.read(Data("X,Group\n1,A\n2,A\n3,A\n4,B\n5,B\n6,B\n".utf8), name: "ECDF")
        let result = try SessionCommands.execute("ECDF C1;\nCONNECT C2;\nDISTRIBUTION C2;\nEXPONENTIAL;\nPTILES 99.9.", workbook: workbook, sheetID: 0)
        XCTAssertNil(result.issue)
        let project = SigmaProject(workbook: result.workbook, runs: result.reports)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension("mpx")
        defer { try? FileManager.default.removeItem(at: url) }
        try MinitabProjectWriting.encode(project).write(to: url)
        for restored in [project, try SigmaProject.decode(project.encode()), try WorkbookReading.openProject(url)] {
            let plot = try XCTUnwrap(restored.runs.first?.minitabTables.flatMap(EmpiricalCDF.init))
            XCTAssertEqual(plot.series.count, 2)
            for series in plot.series {
                XCTAssertEqual(try XCTUnwrap(series.fit.first?.x), -2 * log(0.99), accuracy: 1e-10)
                XCTAssertEqual(try XCTUnwrap(series.fit.last?.x), -5 * log(0.001), accuracy: 1e-10)
                let referenceX = try XCTUnwrap(series.references.first?.point.x)
                XCTAssertTrue(series.fit.contains { $0.x == referenceX })
            }
        }
        let constant = try DelimitedWorkbook.read(Data("X,Group\n1,A\n2,A\n40,B\n40,B\n".utf8), name: "ECDF")
        let mixed = try SessionCommands.execute("ECDF C1;\nCONNECT C2;\nDISTRIBUTION C2;\nEXPONENTIAL.", workbook: constant, sheetID: 0)
        XCTAssertNil(mixed.issue)
        let plots = try XCTUnwrap(mixed.reports.first?.minitabTables.flatMap(EmpiricalCDF.init))
        XCTAssertEqual(plots.series.count, 2)
        XCTAssertEqual(plots.series[0].fit.last?.x, 40)
        XCTAssertTrue(plots.series[1].fit.isEmpty)
    }

    func testGroupedExponentialFitRangeMatchesNativeMinitab() throws {
        guard let path = ProcessInfo.processInfo.environment["SIGMATAB_ECDF_NATIVE_EXPONENTIAL_GROUP"] else {
            throw XCTSkip("SIGMATAB_ECDF_NATIVE_EXPONENTIAL_GROUP is not set")
        }
        let project = try WorkbookReading.openProject(URL(fileURLWithPath: path))
        let sheet = try XCTUnwrap(project.workbook.sheets.first)
        let result = try SessionCommands.execute("ECDF C7;\nCONNECT C1;\nDISTRIBUTION C1;\nEXPONENTIAL.", workbook: project.workbook, sheetID: sheet.id)
        XCTAssertNil(result.issue)
        let plot = try XCTUnwrap(result.reports.first?.minitabTables.flatMap(EmpiricalCDF.init))
        XCTAssertEqual(plot.series.count, 2)
        for series in plot.series {
            XCTAssertEqual(try XCTUnwrap(series.fit.first?.x), 0.04543414049252019, accuracy: 1e-7)
            XCTAssertEqual(try XCTUnwrap(series.fit.last?.x), 21.452343663460372, accuracy: 1e-7)
        }
    }

    func testGroupedWeibullFitRetainsSharedRangeAndReferencesInProjects() throws {
        let workbook = try DelimitedWorkbook.read(Data("X,Group\n1,A\n2,A\n3,B\n4,B\n".utf8), name: "ECDF")
        let result = try SessionCommands.execute("ECDF C1;\nCONNECT C2;\nDISTRIBUTION C2;\nWEIBULL;\nHPARAMETERS 2 2;\nPTILES 99.9.", workbook: workbook, sheetID: 0)
        XCTAssertNil(result.issue)
        let project = SigmaProject(workbook: result.workbook, runs: result.reports)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension("mpx")
        defer { try? FileManager.default.removeItem(at: url) }
        try MinitabProjectWriting.encode(project).write(to: url)
        for restored in [project, try SigmaProject.decode(project.encode()), try WorkbookReading.openProject(url)] {
            let plot = try XCTUnwrap(restored.runs.first?.minitabTables.flatMap(EmpiricalCDF.init))
            XCTAssertEqual(plot.series.count, 2)
            for series in plot.series {
                XCTAssertEqual(try XCTUnwrap(series.fit.first?.x), 2 * sqrt(-log(0.99)), accuracy: 1e-10)
                XCTAssertEqual(try XCTUnwrap(series.fit.last?.x), 2 * sqrt(-log(0.001)), accuracy: 1e-10)
                let referenceX = try XCTUnwrap(series.references.first?.point.x)
                XCTAssertTrue(series.fit.contains { $0.x == referenceX })
            }
        }
    }

    func testGroupedWeibullFitRangeMatchesNativeMinitab() throws {
        guard let path = ProcessInfo.processInfo.environment["SIGMATAB_ECDF_NATIVE_WEIBULL_GROUP"] else {
            throw XCTSkip("SIGMATAB_ECDF_NATIVE_WEIBULL_GROUP is not set")
        }
        let project = try WorkbookReading.openProject(URL(fileURLWithPath: path))
        let sheet = try XCTUnwrap(project.workbook.sheets.first)
        let result = try SessionCommands.execute("ECDF C7;\nCONNECT C1;\nDISTRIBUTION C1;\nWEIBULL.", workbook: project.workbook, sheetID: sheet.id)
        XCTAssertNil(result.issue)
        let plot = try XCTUnwrap(result.reports.first?.minitabTables.flatMap(EmpiricalCDF.init))
        XCTAssertEqual(plot.series.count, 2)
        for series in plot.series {
            XCTAssertEqual(try XCTUnwrap(series.fit.first?.x), 0.45435532396378875, accuracy: 1e-6)
            XCTAssertEqual(try XCTUnwrap(series.fit.last?.x), 11.408510059704186, accuracy: 1e-6)
        }
    }

    func testGroupedLognormalFitRangeMatchesNativeMinitab() throws {
        guard let path = ProcessInfo.processInfo.environment["SIGMATAB_ECDF_NATIVE_LOGNORMAL_GROUP"] else {
            throw XCTSkip("SIGMATAB_ECDF_NATIVE_LOGNORMAL_GROUP is not set")
        }
        let project = try WorkbookReading.openProject(URL(fileURLWithPath: path))
        let sheet = try XCTUnwrap(project.workbook.sheets.first)
        let result = try SessionCommands.execute("ECDF C7;\nCONNECT C1;\nDISTRIBUTION C1;\nLNORMAL.", workbook: project.workbook, sheetID: sheet.id)
        XCTAssertNil(result.issue)
        let plot = try XCTUnwrap(result.reports.first?.minitabTables.flatMap(EmpiricalCDF.init))
        XCTAssertEqual(plot.series.count, 2)
        let nativeParameters = [(1.3285105908272916, 0.6610053023736535), (1.3642004007642357, 0.6569522672719068)]
        for (series, parameters) in zip(plot.series, nativeParameters) {
            XCTAssertEqual(try XCTUnwrap(series.fit.first?.x), 0.8112186230051334, accuracy: 1e-6)
            XCTAssertEqual(try XCTUnwrap(series.fit.last?.x), 18.038347547105097, accuracy: 1e-6)
            let point = try XCTUnwrap(series.fit.dropFirst(60).first)
            let expected = erfc(-(log(point.x) - parameters.0) / parameters.1 / sqrt(2)) / 2
            XCTAssertEqual(point.probability, expected, accuracy: 1e-8)
        }
    }

    func testNativeGroupedFitsMatchAllComputedCurvePoints() throws {
        guard let path = ProcessInfo.processInfo.environment["SIGMATAB_ECDF_NATIVE_LOGNORMAL_FIXED_SCALE"] else {
            throw XCTSkip("SIGMATAB_ECDF_NATIVE_LOGNORMAL_FIXED_SCALE is not set")
        }
        let url = URL(fileURLWithPath: path)
        let project = try WorkbookReading.openProject(url)
        let sheet = try XCTUnwrap(project.workbook.sheets.first)
        let archive = try Archive(data: Data(contentsOf: url), accessMode: .read)
        let cases = [("NORMAL", "/commands/3/figures/4/figure.json", "", "normal"),
                     ("EXPONENTIAL", "/commands/11/figures/12/figure.json", "", "exponential"),
                     ("WEIBULL", "/commands/15/figures/16/figure.json", "", "weibull"),
                     ("LNORMAL", "/commands/19/figures/20/figure.json", "", "lognormal"),
                     ("LNORMAL", "/commands/23/figures/24/figure.json", ";\nHPARAMETERS 1 1", "lognormal-historical"),
                     ("LNORMAL", "/commands/27/figures/28/figure.json", ";\nHPARAMETERS '*' 2", "lognormal-fixed-scale")]
        for (family, member, options, label) in cases {
            var data = Data()
            _ = try archive.extract(XCTUnwrap(archive[member])) { data.append($0) }
            let root = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
            let figure = try XCTUnwrap(root["Figure"] as? [String: Any])
            let model = try XCTUnwrap((figure["GraphModels"] as? [[String: Any]])?.first)
            XCTAssertEqual(model["ClassId"] as? Int, 228, family)
            let parameters = try XCTUnwrap(model["Parameters"] as? [[Double]], family)
            XCTAssertEqual(parameters.count, 2, family)
            let result = try SessionCommands.execute("ECDF C7;\nCONNECT C1;\nDISTRIBUTION C1;\n\(family)\(options).", workbook: project.workbook, sheetID: sheet.id)
            XCTAssertNil(result.issue, family)
            let plot = try XCTUnwrap(result.reports.first?.minitabTables.flatMap(EmpiricalCDF.init))
            XCTAssertEqual(plot.series.count, 2, family)
            var nodeCount = 0, midpointCount = 0
            var maximumNodeError = 0.0, maximumMidpointError = 0.0
            for (series, p) in zip(plot.series, parameters) {
                let required = family == "EXPONENTIAL" ? 1 : 2
                XCTAssertEqual(p.count, required, family)
                guard p.count == required else { continue }
                XCTAssertGreaterThan(series.fit.count, 100, family)
                func nativeCDF(_ x: Double) -> Double {
                    switch family {
                    case "NORMAL": return erfc(-(x - p[0]) / p[1] / sqrt(2)) / 2
                    case "EXPONENTIAL": return x <= 0 ? 0 : -expm1(-x / p[0])
                    case "WEIBULL": return x <= 0 ? 0 : -expm1(-pow(x / p[1], p[0]))
                    default: return x <= 0 ? 0 : erfc(-(log(x) - p[0]) / p[1] / sqrt(2)) / 2
                    }
                }
                for point in series.fit {
                    let error = abs(point.probability - nativeCDF(point.x))
                    maximumNodeError = max(maximumNodeError, error)
                    nodeCount += 1
                    XCTAssertLessThanOrEqual(error, 1e-6, "\(family), x=\(point.x)")
                }
                for (left, right) in zip(series.fit, series.fit.dropFirst()) {
                    let midpoint = left.x / 2 + right.x / 2
                    let error = abs((left.probability + right.probability) / 2 - nativeCDF(midpoint))
                    maximumMidpointError = max(maximumMidpointError, error)
                    midpointCount += 1
                    XCTAssertLessThanOrEqual(error, 0.002, "\(family), midpoint=\(midpoint)")
                }
            }
            print("\(label): nodes=\(nodeCount), max node error=\(maximumNodeError), midpoints=\(midpointCount), max midpoint error=\(maximumMidpointError)")
        }
    }

    func testGroupedHistoricalLognormalFitMatchesNativeMinitab() throws {
        guard let path = ProcessInfo.processInfo.environment["SIGMATAB_ECDF_NATIVE_LOGNORMAL_HISTORICAL"] else {
            throw XCTSkip("SIGMATAB_ECDF_NATIVE_LOGNORMAL_HISTORICAL is not set")
        }
        let project = try WorkbookReading.openProject(URL(fileURLWithPath: path))
        let sheet = try XCTUnwrap(project.workbook.sheets.first)
        let command = "ECDF C7;\nCONNECT C1;\nDISTRIBUTION C1;\nLNORMAL;\nHPARAMETERS 1 1."
        let result = try SessionCommands.execute(command, workbook: project.workbook, sheetID: sheet.id)
        XCTAssertNil(result.issue)
        let plot = try XCTUnwrap(result.reports.first?.minitabTables.flatMap(EmpiricalCDF.init))
        XCTAssertEqual(plot.series.count, 2)
        for series in plot.series {
            XCTAssertEqual(try XCTUnwrap(series.fit.first?.x), 0.26544493153231125, accuracy: 1e-6)
            XCTAssertEqual(try XCTUnwrap(series.fit.last?.x), 27.83649345375131, accuracy: 1e-6)
            let point = try XCTUnwrap(series.fit.dropFirst(60).first)
            XCTAssertEqual(point.probability, erfc(-(log(point.x) - 1) / sqrt(2)) / 2, accuracy: 1e-8)
        }
    }

    func testGroupedLognormalFixedScaleMatchesNativeMinitab() throws {
        guard let path = ProcessInfo.processInfo.environment["SIGMATAB_ECDF_NATIVE_LOGNORMAL_FIXED_SCALE"] else {
            throw XCTSkip("SIGMATAB_ECDF_NATIVE_LOGNORMAL_FIXED_SCALE is not set")
        }
        let project = try WorkbookReading.openProject(URL(fileURLWithPath: path))
        let sheet = try XCTUnwrap(project.workbook.sheets.first)
        let command = "ECDF C7;\nCONNECT C1;\nDISTRIBUTION C1;\nLNORMAL;\nHPARAMETERS '*' 2."
        let result = try SessionCommands.execute(command, workbook: project.workbook, sheetID: sheet.id)
        XCTAssertNil(result.issue)
        let plot = try XCTUnwrap(result.reports.first?.minitabTables.flatMap(EmpiricalCDF.init))
        XCTAssertEqual(plot.series.count, 2)
        for (series, location) in zip(plot.series, [1.3285105908272916, 1.3642004007642357]) {
            XCTAssertEqual(try XCTUnwrap(series.fit.first?.x), 0.0360018426475616, accuracy: 1e-6)
            XCTAssertEqual(try XCTUnwrap(series.fit.last?.x), 410.303097499663, accuracy: 1e-5)
            let point = try XCTUnwrap(series.fit.dropFirst(60).first)
            XCTAssertEqual(point.probability, erfc(-(log(point.x) - location) / 2 / sqrt(2)) / 2, accuracy: 1e-8)
        }
    }

    func testLognormalFitResolvesSteepPartOfWideRange() throws {
        let workbook = try DelimitedWorkbook.read(Data("X,Group\n1,A\n2,A\n3,B\n4,B\n".utf8), name: "ECDF")
        let command = "ECDF C1;\nCONNECT C2;\nDISTRIBUTION C2;\nLNORMAL;\nHPARAMETERS 0 2."
        let result = try SessionCommands.execute(command, workbook: workbook, sheetID: 0)
        XCTAssertNil(result.issue)
        let plot = try XCTUnwrap(result.reports.first?.minitabTables.flatMap(EmpiricalCDF.init))
        XCTAssertEqual(plot.series.count, 2)
        for series in plot.series {
            for x in [0.25, 0.5, 1.0, 2.0, 5.0, 10.0] {
                let pair = try XCTUnwrap(zip(series.fit, series.fit.dropFirst()).first { $0.x <= x && x <= $1.x })
                let probability = pair.0.probability + (pair.1.probability - pair.0.probability) * (x - pair.0.x) / (pair.1.x - pair.0.x)
                XCTAssertEqual(probability, erfc(-log(x) / 2 / sqrt(2)) / 2, accuracy: 0.002, "x=\(x)")
            }
        }
    }

    func testOtherFitsResolveSteepPartWithDistantObservation() throws {
        let cases: [(String, String, String, [Double], (Double) -> Double)] = [
            ("NORMAL", "-10\n10000", "0 1", [-1, 0, 1], { erfc(-$0 / sqrt(2)) / 2 }),
            ("LOGISTIC", "-10\n10000", "0 1", [-1, 0, 1], { 1 / (1 + exp(-$0)) }),
            ("GAMMA", "0.1\n10000", "1 1", [0.25, 0.5, 1], { -expm1(-$0) }),
            ("GAMMA", "0.1\n10000", "2 1", [0.5, 1, 2], { 1 - exp(-$0) * (1 + $0) })
        ]
        for (family, values, parameters, xs, cdf) in cases {
            let workbook = try DelimitedWorkbook.read(Data("X\n\(values)\n".utf8), name: "ECDF")
            let run = try SessionCommands.execute("ECDF C1;\nDISTRIBUTION;\n\(family);\nHPARAMETERS \(parameters).", workbook: workbook, sheetID: 0)
            XCTAssertNil(run.issue, family)
            let series = try XCTUnwrap(run.reports.first?.minitabTables.flatMap(EmpiricalCDF.init)?.series.first)
            for x in xs {
                let pair = try XCTUnwrap(zip(series.fit, series.fit.dropFirst()).first { $0.x <= x && x <= $1.x })
                let probability = pair.0.probability + (pair.1.probability - pair.0.probability) * (x - pair.0.x) / (pair.1.x - pair.0.x)
                XCTAssertEqual(probability, cdf(x), accuracy: 0.002, "\(family), x=\(x)")
            }
        }
    }

    func testFittedTailsRemainAccurateWithDistantObservations() throws {
        let cases: [(String, String, String, [Double], (Double) -> Double)] = [
            ("NORMAL", "-10\n10000", "0 1", [-3, 3], { erfc(-$0 / sqrt(2)) / 2 }),
            ("LOGISTIC", "-10\n10000", "0 1", [-7, 7], { 1 / (1 + exp(-$0)) }),
            ("LNORMAL", "0.00001\n10000", "0 1", [exp(-3.0), exp(3.0)], { erfc(-log($0) / sqrt(2)) / 2 })
        ]
        for (family, values, parameters, xs, cdf) in cases {
            let workbook = try DelimitedWorkbook.read(Data("X\n\(values)\n".utf8), name: "ECDF")
            let run = try SessionCommands.execute("ECDF C1;\nDISTRIBUTION;\n\(family);\nHPARAMETERS \(parameters).", workbook: workbook, sheetID: 0)
            XCTAssertNil(run.issue, family)
            let series = try XCTUnwrap(run.reports.first?.minitabTables.flatMap(EmpiricalCDF.init)?.series.first)
            for x in xs {
                let pair = try XCTUnwrap(zip(series.fit, series.fit.dropFirst()).first { $0.x <= x && x <= $1.x })
                let probability = pair.0.probability + (pair.1.probability - pair.0.probability) * (x - pair.0.x) / (pair.1.x - pair.0.x)
                XCTAssertEqual(probability, cdf(x), accuracy: 0.0005, "\(family), x=\(x)")
            }
        }
    }

    func testNormalFitPreservesRepresentableExtremeStandardDeviations() throws {
        for magnitude in [1e-200, 1e155, 1e308] {
            for weighted in [false, true] {
                let column = Column(id: "C1", name: "X", kind: .numeric, values: [.number(-magnitude), .number(magnitude)])
                let frequency = Column(id: "C2", name: "Frequency", kind: .numeric, values: [.number(2), .number(1)])
                let sheet = Worksheet(id: 0, name: "X", rowCount: 2, columns: [column, frequency])
                let book = Workbook(name: "X", sheets: [sheet])
                let command = "ECDF C1;\n" + (weighted ? "FREQUENCY C2;\n" : "") + "DISTRIBUTION;\nNORMAL."
                let result = try SessionCommands.execute(command, workbook: book, sheetID: 0)
                XCTAssertNil(result.issue, "magnitude=\(magnitude), weighted=\(weighted)")
                guard let tables = result.reports.first?.minitabTables,
                      let series = EmpiricalCDF(tables: tables)?.series.first,
                      let summary = series.summary else {
                    XCTFail("Missing normal summary for magnitude=\(magnitude), weighted=\(weighted)")
                    continue
                }
                XCTAssertEqual(summary.mean / magnitude, weighted ? -1.0 / 3.0 : 0, accuracy: 1e-12)
                XCTAssertEqual(summary.standardDeviation / magnitude, weighted ? sqrt(4.0 / 3.0) : sqrt(2), accuracy: 1e-12)
                XCTAssertTrue(series.fit.contains { $0.x == summary.mean && abs($0.probability - 0.5) < 1e-12 })
                let project = SigmaProject(workbook: result.workbook, runs: result.reports)
                let restored = try SigmaProject.decode(project.encode())
                let saved = try XCTUnwrap(restored.runs.first?.minitabTables.flatMap(EmpiricalCDF.init)?.series.first?.summary)
                XCTAssertEqual(saved.mean, summary.mean)
                XCTAssertEqual(saved.standardDeviation, summary.standardDeviation)
            }
        }
        let base = 1e155, step = 1e155.ulp
        let values = [base, base + 2 * step, base + 4 * step].map(Cell.number)
        let sheet = Worksheet(id: 0, name: "Offset", rowCount: 3,
                              columns: [Column(id: "C1", name: "X", kind: .numeric, values: values)])
        let result = try SessionCommands.execute("ECDF C1;\nDISTRIBUTION;\nNORMAL.",
                                                 workbook: Workbook(name: "Offset", sheets: [sheet]), sheetID: 0)
        XCTAssertNil(result.issue)
        let summary = try XCTUnwrap(result.reports.first?.minitabTables.flatMap(EmpiricalCDF.init)?.series.first?.summary)
        XCTAssertEqual(summary.mean, base + 2 * step)
        XCTAssertEqual(summary.standardDeviation / step, 2, accuracy: 1e-12)
        let oldTables = try XCTUnwrap(result.reports.first?.minitabTables).map { table in
            guard table.section == EmpiricalCDF.section(for: .percent) else { return table }
            var rows = table.rows
            rows[0][0] = .number(-1e308)
            rows[rows.count - 1][0] = .number(1e308)
            return MinitabProjectTable(section: table.section, title: table.title, headers: table.headers, rows: rows)
        }
        XCTAssertNotNil(EmpiricalCDF(tables: oldTables))
        let extreme = Worksheet(id: 0, name: "Unsafe domain", rowCount: 2,
            columns: [Column(id: "C1", name: "X", kind: .numeric, values: [.number(-1e308), .number(1e308)])])
        for command in ["ECDF C1.", "ECDF C1;\nDISTRIBUTION;\nNORMAL."] {
            let output = try SessionCommands.execute(command, workbook: Workbook(name: "X", sheets: [extreme]), sheetID: 0)
            XCTAssertNil(output.issue, command)
            XCTAssertNotNil(output.reports.first, command)
        }
    }

    func testFittedExtremeTailsRemainAccurateWithDistantObservations() throws {
        let cases: [(String, String, String, [Double], (Double) -> Double)] = [
            ("NORMAL", "-10\n10000", "0 1", [-5, -4, 4, 5], { erfc(-$0 / sqrt(2)) / 2 }),
            ("LOGISTIC", "-20\n10000", "0 1", [-15, -11, 11, 15], { 1 / (1 + exp(-$0)) }),
            ("LNORMAL", "0.00001\n10000", "0 1", [exp(-5.0), exp(-4.0), exp(4.0), exp(5.0)], { erfc(-log($0) / sqrt(2)) / 2 }),
            ("GAMMA", "0.00000001\n10000", "1 1", [0.0000003, 0.00003, 10.4, 15], { -expm1(-$0) }),
            ("WEIBULL", "0.00000001\n10000", "1 1", [0.0000003, 0.00003, 10.4, 15], { -expm1(-$0) }),
            ("EXPONENTIAL", "0.00000001\n10000", "1", [0.0000003, 0.00003, 10.4, 15], { -expm1(-$0) })
        ]
        for (family, values, parameters, xs, cdf) in cases {
            let workbook = try DelimitedWorkbook.read(Data("X\n\(values)\n".utf8), name: "Extreme tails")
            let run = try SessionCommands.execute("ECDF C1;\nDISTRIBUTION;\n\(family);\nHPARAMETERS \(parameters).", workbook: workbook, sheetID: 0)
            XCTAssertNil(run.issue, family)
            let series = try XCTUnwrap(run.reports.first?.minitabTables.flatMap(EmpiricalCDF.init)?.series.first)
            for x in xs {
                let pair = try XCTUnwrap(zip(series.fit, series.fit.dropFirst()).first { $0.x <= x && x <= $1.x })
                let probability = pair.0.probability + (pair.1.probability - pair.0.probability) * (x - pair.0.x) / (pair.1.x - pair.0.x)
                XCTAssertEqual(probability, cdf(x), accuracy: 0.000001, "\(family), x=\(x)")
            }
            if family == "NORMAL" {
                let saved = SigmaProject(workbook: run.workbook, runs: run.reports)
                let restored = try SigmaProject.decode(saved.encode())
                let restoredSeries = try XCTUnwrap(restored.runs.first?.minitabTables.flatMap(EmpiricalCDF.init)?.series.first)
                XCTAssertEqual(restoredSeries.fit.map(\.x), series.fit.map(\.x))
                XCTAssertEqual(restoredSeries.fit.map(\.probability), series.fit.map(\.probability))
            }
        }
    }

    func testHistoricalLognormalPercentileExtendsFitOutsideObservedRange() throws {
        let workbook = try DelimitedWorkbook.read(Data("X\n5\n6".utf8), name: "ECDF")
        let command = "ECDF C1;\nDISTRIBUTION;\nLNORMAL;\nHPARAMETERS 0 1;\nPTILES 50."
        let result = try SessionCommands.execute(command, workbook: workbook, sheetID: 0)
        XCTAssertNil(result.issue)
        let series = try XCTUnwrap(result.reports.first?.minitabTables.flatMap(EmpiricalCDF.init)?.series.first)
        XCTAssertEqual(series.points.first?.x, 5)
        XCTAssertEqual(try XCTUnwrap(series.fit.first?.x), exp(Statistics.normalQuantile(0.01)), accuracy: 1e-10)
        XCTAssertEqual(series.references.first?.point.probability, 0.5)
        let invalid = try SessionCommands.execute("ECDF C1;\nPTILES 50.", workbook: workbook, sheetID: 0)
        XCTAssertNotNil(invalid.issue)
    }

    func testLognormalSampleScaleAndHistoricalParametersSurviveProjects() throws {
        let csv = "X,Frequency\n1,1\n\(exp(1.0)),2\n\(exp(2.0)),1\n"
        let workbook = try DelimitedWorkbook.read(Data(csv.utf8), name: "ECDF")
        for (options, deviation) in [("", sqrt(2.0 / 3.0)), ("HPARAMETERS '*' 2;\n", 2.0)] {
            let command = "ECDF C1;\nFREQUENCY C2;\nDISTRIBUTION;\nLNORMAL;\n\(options)PTILES 50."
            let result = try SessionCommands.execute(command, workbook: workbook, sheetID: 0)
            XCTAssertNil(result.issue)
            let project = SigmaProject(workbook: result.workbook, runs: result.reports)
            let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension("mpx")
            defer { try? FileManager.default.removeItem(at: url) }
            try MinitabProjectWriting.encode(project).write(to: url)
            for restored in [project, try SigmaProject.decode(project.encode()), try WorkbookReading.openProject(url)] {
                let series = try XCTUnwrap(restored.runs.first?.minitabTables.flatMap(EmpiricalCDF.init)?.series.first)
                XCTAssertEqual(try XCTUnwrap(series.fit.first?.x), exp(1 + deviation * Statistics.normalQuantile(0.01)), accuracy: 1e-9)
                XCTAssertEqual(try XCTUnwrap(series.fit.last?.x), exp(1 + deviation * Statistics.normalQuantile(0.99)), accuracy: 1e-9)
                let reference = try XCTUnwrap(series.references.first?.point)
                XCTAssertEqual(reference.x, exp(1), accuracy: 1e-10)
                XCTAssertTrue(series.fit.contains { $0.x == reference.x && abs($0.probability - 0.5) < 1e-10 })
            }
        }
    }

}
