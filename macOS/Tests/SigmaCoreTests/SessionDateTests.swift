import Foundation
import XCTest
@testable import SigmaCore

final class SessionDateTests: XCTestCase {
    func testDateTextPreservesMillisecondPaddingAndUnboundedElapsedHours() {
        let day = 86_400_000.0
        let decimal = Locale.current.decimalSeparator ?? "."
        for (ticks, digits) in [(1, "001"), (9, "009"), (10, "010"), (99, "099"), (100, "100"), (999, "999")] {
            let time = (3_723_000 + Double(ticks)) / day
            XCTAssertEqual(WorksheetDates.format(time, as: .time), "01:02:03." + digits)
            XCTAssertEqual(WorksheetDates.format(-time - 5, as: .elapsedHours), "-121:02:03" + decimal + digits)
            XCTAssertEqual(WorksheetDates.format(-time - 5, as: .elapsedMinutes), "-7262:03" + decimal + digits)
        }
        XCTAssertEqual(WorksheetDates.format(1.0.nextDown, as: .dateTime), "1899-12-31 00:00:00")
        XCTAssertEqual(WorksheetDates.format(Double(WorksheetDates.minimumDay), as: .date), "1000-01-01")
        XCTAssertEqual(WorksheetDates.format(Double(WorksheetDates.maximumDay), as: .date), "4000-12-31")
        XCTAssertNil(WorksheetDates.format(Double(WorksheetDates.maximumDay + 1).nextDown, as: .dateTime))
    }

    func testDateExecPreservesFractionalDaysAndMissingCellsAfterReopen() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try """
            DATE C1-C2 'Event time' 'Serial time'.
            WSAVE "dates.MWX".
            """.write(to: root.appendingPathComponent("dates.MTB"), atomically: true, encoding: .utf8)
        let original = try book("Event,Serial\n1899-12-29 18:00,-0.25\n*,*\n2024-02-29 12:30,45351.5208333333\n")
        let result = try SessionCommands.execute(#"EXECUTE "dates.MTB"."#, workbook: original, sheetID: 0,
                                                 execDirectory: root)
        XCTAssertNil(result.issue)
        let project = SigmaProject(workbook: result.workbook)
        let export = try XCTUnwrap(result.worksheetExports.first)
        let workbooks = [try SigmaProject.decode(project.encode()).workbook,
                         try WorkbookReading.readMinitab(export.data, isProject: false),
                         try WorkbookReading.readMinitab(MinitabProjectWriting.encode(project), isProject: true)]
        for workbook in workbooks {
            let columns = try XCTUnwrap(workbook.sheets.first).columns
            XCTAssertEqual(columns.count, 4)
            for name in ["Event time", "Serial time"] {
                let column = try XCTUnwrap(columns.first { $0.name == name })
                XCTAssertEqual(column.kind, .dateSerial)
                XCTAssertEqual(column.dateDisplay, .dateTime)
                XCTAssertEqual(column.numbers.count, 3)
                XCTAssertEqual(column.numbers.first ?? nil, -0.25)
                XCTAssertEqual(column.values.dropFirst().first, .missing)
                let last = try XCTUnwrap(column.numbers.last ?? nil)
                XCTAssertEqual(last, try XCTUnwrap(WorksheetDates.parse("2024-02-29 12:30")), accuracy: 1e-9)
            }
        }
    }

    func testDateCommandPreservesTimeAndConvertsOverlappingColumnsAtomically() throws {
        let original = try book("Day,Serial,Bad\n2024-02-29 12:30,45200.5,invalid\n*,*,2\n2025-01-01,0,3\n")
        let result = try run("DATE C1-C2 C2-C3.", original)
        XCTAssertNil(result.issue)
        let columns = result.worksheet.columns
        XCTAssertEqual(columns[1].kind, .dateSerial)
        XCTAssertEqual(columns[1].numbers, [WorksheetDates.parse("2024-02-29 12:30"), nil, WorksheetDates.parse("2025-01-01")])
        XCTAssertEqual(columns[2].kind, .dateSerial)
        XCTAssertEqual(columns[2].numbers, [45200.5, nil, 0])
        for command in ["DATE C1 C3 C2 C4.", "DATE C1-C2 C3 C3.", "DATE C1 C2;\nFORMAT (DTm/d/yy)."] {
            let failed = try run(command, original)
            XCTAssertNotNil(failed.issue, command)
            XCTAssertEqual(failed.workbook, original)
        }
    }

    func testRoundDatesUsesMinitabCalendarMidpointsAndKeepsDateValues() throws {
        let workbook = try book("Sale\n2015-01-30 12:52:19\n2015-01-31 10:29:26\n2015-04-04 02:34:01\n2015-06-30 08:04:10\n")
        let run = try run("LET C2=WHEN(C1)\nDROUND C2 'Day';\nDAY.", workbook)
        XCTAssertNil(run.issue)
        let rounded = try XCTUnwrap(run.worksheet.columns.last)
        XCTAssertEqual(rounded.kind, .dateSerial)
        XCTAssertEqual(rounded.numbers, ["2015-01-30", "2015-01-31", "2015-04-04", "2015-06-30"].map(WorksheetDates.parse))
        let cases: [(String, DateRounding.Unit, DateRounding.Method, String)] = [
            ("2024-02-15 23:59:59.999", .month, .nearest, "2024-02-01"),
            ("2024-02-16", .month, .nearest, "2024-03-01"),
            ("2024-02-16", .quarter, .nearest, "2024-04-01"),
            ("2024-06-30 23:59:59", .year, .nearest, "2024-01-01"),
            ("2024-07-01", .year, .nearest, "2025-01-01"),
            ("2024-01-03 12:00", .week, .nearest, "2024-01-07"),
            ("1899-12-28 23:59:59.995", .hundredth, .nearest, "1899-12-29"),
            ("4000-12-01", .month, .up, "4000-12-01")
        ]
        for (input, unit, method, expected) in cases {
            let serial = try XCTUnwrap(WorksheetDates.parse(input))
            XCTAssertEqual(try DateRounding.round(serial, unit: unit, method: method), WorksheetDates.parse(expected), input)
        }
        XCTAssertThrowsError(try DateRounding.round(Double(WorksheetDates.maximumDay), unit: .year, method: .up))
    }

    func testNumericExtractionOfPublishedSalesWeeksAndSerialValues() throws {
        let workbook = try book("Date,Value\n1/30/2015,1\n1/31/2015,2\n4/4/2015,*\n6/30/2015,3%\n")
        let result = try run("""
            LET C3 = WHEN(C1)
            NUMERIC C3 'Week';
              WEEK.
            NUME C3 C5.
            NUMERIC C3 C6;
              YEAR;
              MONTH.
            """, workbook)
        XCTAssertNil(result.issue)
        let columns = result.worksheet.columns
        guard columns.count == 6 else { return XCTFail("Missing columns") }
        XCTAssertEqual(columns[3].kind, .numeric)
        XCTAssertEqual(columns[3].numbers, [5, 5, 14, 27])
        XCTAssertEqual(columns[4].numbers, columns[2].numbers)
        XCTAssertEqual(columns[5].numbers, [201501, 201501, 201504, 201506])
        let invalid = try run("NUMERIC C1 C1.", result.workbook)
        XCTAssertNotNil(invalid.issue)
        XCTAssertEqual(invalid.workbook, result.workbook)
    }

    func testExtractDateComponentsToText() throws {
        let workbook = try book("Date\n08/2014\n12/2014\n01/2015\n2016-02-29 04:05:06.007\n2017-01-01\n2017-01-08\ninvalid\n")
        let result = try run("""
            LET C2 = WHEN(C1)
            TEXT C2 C3;
              QUARTER;
              YEAR.
            TEXT C2 C4;
              WKDAY;
              DAY;
              MONTH;
              YEAR;
              TWODIGIT;
              HOUR;
              MINUTE;
              SECOND;
              TENTHS;
              HUNDREDTHS;
              THOUSANDTHS;
              MISSING "NA".
            TEXT C2 C5;
              WEEK.
            """, workbook)
        XCTAssertNil(result.issue)
        let columns = result.worksheet.columns
        guard columns.count == 5 else { return XCTFail("Missing text output") }
        XCTAssertEqual(Array(columns[2].values.prefix(3)), [.text("Q32014"), .text("Q42014"), .text("Q12015")])
        XCTAssertEqual(columns[3].values[3], .text("Mon29Feb16040506000007"))
        XCTAssertEqual(columns[3].values.last, .text("NA"))
        XCTAssertEqual(Array(columns[4].values[4...5]), [.text("Wk01"), .text("Wk02")])
        let invalid = try run("TEXT C1 C6;\nYEAR.", result.workbook)
        XCTAssertNotNil(invalid.issue)
        XCTAssertEqual(invalid.workbook, result.workbook)
    }

    func testPackedElapsedFlagIsIndependentOfTwelveHourClock() throws {
        let clock12: [UInt32] = [0x020d20c2, 0, 0, 0, 0x3a0000]
        let dateClock12: [UInt32] = [0x01091044, 0x20d10c, 0, 0, 0x3a002f]
        let elapsedHours: [UInt32] = [0x420d20c2, 0, 0x20000000, 0, 0x3a0000]
        let elapsedMinutes: [UInt32] = [0x420e20d2, 0, 0x20000000, 0, 0x3a0000]
        XCTAssertEqual(WorksheetDates.importedDisplay(clock12), .time)
        XCTAssertEqual(WorksheetDates.importedDisplay(dateClock12), .dateTime)
        XCTAssertEqual(WorksheetDates.importedDisplay(elapsedHours), .elapsedHours)
        XCTAssertEqual(WorksheetDates.importedDisplay(elapsedMinutes), .elapsedMinutes)
    }

    func testTwelveHourPackedFormatsRemainAbsoluteAfterNativeImport() throws {
        let cases: [(Column.DateDisplay, [UInt32], Double)] = [
            (.time, [0x020d20c2, 0, 0, 0, 0x3a0000], 0.75),
            (.dateTime, [0x01091044, 0x20d10c, 0, 0, 0x3a002f], 45_659.5)
        ]
        for (display, words, value) in cases {
            var column = Column(id: "C1", name: "Timestamp", kind: .dateSerial,
                                values: [.number(value)], dateDisplay: display)
            column.importedDateFormat = .init(modern: words, legacy14: nil, legacy17: nil)
            let sheet = Worksheet(id: 0, name: "Time", rowCount: 1, columns: [column])
            let project = SigmaProject(workbook: Workbook(name: "Time", sheets: [sheet]), runs: [])
            for (data, isProject) in [(try MinitabWorksheetWriting.encode(sheet), false),
                                      (try MinitabProjectWriting.encode(project), true)] {
                let reopened = try WorkbookReading.readMinitab(data, isProject: isProject)
                let restored = try XCTUnwrap(reopened.sheets.first?.columns.first)
                XCTAssertEqual(restored.dateDisplay, display)
                XCTAssertEqual(restored.values.first?.number, value)
                XCTAssertEqual(restored.importedDateFormat?.modern, words)
            }
        }
    }

    func testElapsedColumnsRoundTripNativeFilesWithElapsedFlag() throws {
        for display in [Column.DateDisplay.elapsedHours, .elapsedMinutes] {
            let values: [Cell] = [.number(-1.5), .number(2.25), .missing]
            let column = Column(id: "C1", name: "Duration", kind: .dateSerial, values: values, dateDisplay: display)
            let sheet = Worksheet(id: 0, name: "Duration", rowCount: values.count, columns: [column])
            let project = SigmaProject(workbook: Workbook(name: "Duration", sheets: [sheet]), runs: [])
            for (data, isProject) in [(try MinitabWorksheetWriting.encode(sheet), false),
                                      (try MinitabProjectWriting.encode(project), true)] {
                let reopened = try WorkbookReading.readMinitab(data, isProject: isProject)
                let restored = try XCTUnwrap(reopened.sheets.first?.columns.first)
                XCTAssertEqual(restored.dateDisplay, display)
                XCTAssertEqual(restored.values, values)
                XCTAssertEqual(restored.values.map(restored.displayText(for:)), values.map(column.displayText(for:)))
            }
            let words = MinitabWorksheetWriting.dateFormat(display).modern
            XCTAssertEqual(words[2] & 0x20000000, 0x20000000)
            XCTAssertEqual(words[0] & 0x40000000, 0x40000000)
        }
    }

    func testPublishedSerialsDateTimeAndElapsedFormatting() throws {
        let workbook = try book("Start,End\n2015-11-29 16:27,2015-11-29 16:55\n11/29/2015 4:33PM,11/29/2015 4:41PM\ninvalid,2015-11-29 17:00\n")
        let result = try run("""
            LET C3 = WHEN(C1)
            LET C4 = WHEN(C2)
            LET C5 = ELAPSED(C4-C3)
            LET C6 = DATE(C3)
            LET C7 = TIME(C4)
            LET K1 = WHEN("1990-01-01 06:00")
            LET C8 = WHEN(41804.5)
            LET C9 = WHEN(-.75)
            LET C10 = DATE("1500-02-29")
            LET C11 = DATE("1600-02-29")
            LET C12 = TEXT(C8)
            LET C13 = WHEN(C3) <= WHEN("11/29/15 4:30:00 PM")
            LET C14 = C4-C3
            LET K2 = TIME("5/11/14 12:55:35 PM")
            """, workbook)
        XCTAssertNil(result.issue)
        let columns = result.worksheet.columns
        XCTAssertEqual(columns[2].dateDisplay, .dateTime)
        XCTAssertEqual(columns[2].displayText(for: columns[2].values[0]), "2015-11-29 16:27:00")
        XCTAssertEqual(columns[4].dateDisplay, .elapsedMinutes)
        XCTAssertEqual(columns[4].values.map { columns[4].displayText(for: $0) }, ["28:00", "08:00", "—"])
        XCTAssertEqual(columns[5].displayText(for: columns[5].values[0]), "2015-11-29")
        XCTAssertEqual(columns[6].displayText(for: columns[6].values[0]), "16:55:00")
        XCTAssertEqual(result.worksheet.constants?[1]?.value, 32874.25)
        XCTAssertEqual(columns[7].displayText(for: columns[7].values[0]), "2014-06-14 12:00:00")
        XCTAssertEqual(columns[8].displayText(for: columns[8].values[0]), "1899-12-29 06:00:00")
        XCTAssertEqual(columns[9].values[0], .missing)
        XCTAssertEqual(columns[10].displayText(for: columns[10].values[0]), "1600-02-29")
        XCTAssertEqual(columns[11].values[0], .text("2014-06-14 12:00:00"))
        XCTAssertEqual(columns[12].sampleNumbers, [1, 0, nil])
        XCTAssertEqual(columns[13].kind, .numeric)
        XCTAssertEqual(try XCTUnwrap(columns[13].values[0].number), 28.0 / 1_440, accuracy: 1e-10)
        XCTAssertEqual(try XCTUnwrap(result.worksheet.constants?[2]?.value), 46_535.0 / 86_400, accuracy: 1e-12)
    }

    func testWorkdaysUsesSharedHolidayListAndTracksDatesAcrossSave() throws {
        let workbook = try book("Received,Finished,Holiday\n5/12/2014,5/24/2014,5/26/2014\n5/15/2014,5/22/2014,7/4/2014\n5/15/2014,5/30/2014,\n5/18/2014,6/14/2014,5/26/2014\n")
        let assigned = try run("""
            FORMULA C4 = DATE(C1)
            FORMULA C5 = DATE(C2)
            FORMULA K1 = NETWORKDAYS(DATE("1/1/2009"),DATE("1/31/2009"))
            FORMULA C6 = NETWORKDAYS(C4,C5,C3)
            FORMULA C7 = WDAYS(DATE("1/1/2025"),4)
            FORMULA C8 = WDAYS(C4,-1)
            LET C9 = WDAYS(DATE("1/1/2025"),1.25)
            LET K2 = NETWORKDAYS(DATE("1/31/2009"),DATE("1/1/2009"))
            """, workbook)
        XCTAssertNil(assigned.issue)
        XCTAssertEqual(assigned.worksheet.columns[5].sampleNumbers, [10, 6, 11, 19])
        XCTAssertEqual(assigned.worksheet.constants?[1]?.value, 22)
        XCTAssertEqual(assigned.worksheet.constants?[2]?.value, -22)
        let offset = assigned.worksheet.columns[6]
        XCTAssertEqual(offset.displayText(for: offset.values[0]), "2025-01-07")
        let previous = assigned.worksheet.columns[7]
        XCTAssertEqual(previous.displayText(for: previous.values[0]), "2014-05-09")
        let fractionalOffset = assigned.worksheet.columns[8]
        XCTAssertEqual(fractionalOffset.displayText(for: fractionalOffset.values[0]), "2025-01-03")

        let persisted = try SigmaProject.decode(SigmaProject(workbook: assigned.workbook).encode())
        XCTAssertEqual(persisted.workbook, assigned.workbook)
        var next = persisted.workbook
        var sheet = next.sheets[0]
        try sheet.editCell(row: 0, columnID: "C1", text: "2014-05-20")
        try next.replaceSheet(sheet)
        XCTAssertEqual(next.sheets[0].columns[5].sampleNumbers, [4, 6, 11, 19])
        let dateOutput = next.sheets[0].columns[3]
        XCTAssertEqual(dateOutput.displayText(for: dateOutput.values[0]), "2014-05-20")
    }

    func testTimeEditingAndCurrentClockKeepNumericSerials() throws {
        let workbook = try book("Input\n1\n")
        let result = try run("""
            LET K1 = NOW()
            LET K2 = TODAY()
            LET K3 = CTIME()
            LET C2 = TIME(0.471543)
            LET C3 = ELAPSED(1/24)
            LET C4 = DATE("2000-02-29")
            """, workbook)
        XCTAssertNil(result.issue)
        let time = result.worksheet.columns[1]
        XCTAssertEqual(time.displayText(for: time.values[0]), "11:19:01.315")
        let elapsed = result.worksheet.columns[2]
        XCTAssertEqual(elapsed.displayText(for: elapsed.values[0]), "01:00:00")
        let now = try XCTUnwrap(result.worksheet.constants?[1]?.value)
        let today = try XCTUnwrap(result.worksheet.constants?[2]?.value)
        XCTAssertEqual(floor(now), today)
        XCTAssertEqual(try XCTUnwrap(result.worksheet.constants?[3]?.value), now - today, accuracy: 1.0 / 86_400)

        var edited = result.worksheet
        try edited.editCell(row: 0, columnID: "C2", text: "06:00")
        try edited.editCell(row: 0, columnID: "C3", text: "25:30:00")
        try edited.editCell(row: 0, columnID: "C4", text: "29.02.2024")
        XCTAssertEqual(edited.columns[1].values[0], .number(0.25))
        XCTAssertEqual(edited.columns[2].values[0], .number(25.5 / 24))
        XCTAssertEqual(edited.columns[3].displayText(for: edited.columns[3].values[0]), "2024-02-29")
        XCTAssertThrowsError(try edited.editCell(row: 0, columnID: "C4", text: "2025-02-29"))
    }

    private func book(_ csv: String) throws -> Workbook {
        try DelimitedWorkbook.read(Data(csv.utf8), name: "Dates")
    }

    private func run(_ source: String, _ workbook: Workbook) throws -> SessionCommands.Result {
        try SessionCommands.execute(source, workbook: workbook, sheetID: 0)
    }
}
