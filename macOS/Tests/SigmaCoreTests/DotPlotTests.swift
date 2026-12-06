import XCTest
@testable import SigmaCore

final class DotPlotTests: XCTestCase {
    func testBrushingUsesOriginalRowsInEachPanel() throws {
        let data = "Value,Panel,Weight\n2,B,1\n*,A,1\n1,A,2\n1,B,1\n3,A,0\n2,A,1"
        let book = try DelimitedWorkbook.read(Data(data.utf8), name: "Dot brush")
        let result = try SessionCommands.execute("DOTPLOT C1;\nPANEL C2;\nFREQ C3;\nCUTPOINT 0 2 4.", workbook: book, sheetID: 0)
        XCTAssertNil(result.issue)
        let tables = try XCTUnwrap(result.reports.first?.minitabTables)
        XCTAssertEqual(tables.map { $0.headers.last }, ["Строки листа", "Строки листа"])
        XCTAssertEqual(tables.map { $0.rows.map { $0.last?.text } }, [["3 3", "6"], ["4", "1"]])
        XCTAssertTrue(tables.compactMap(DotPlot.init(table:)).allSatisfy(\.brushable))

        let sheet = book.sheets[0]
        let selected = SessionCommands.BrushedSelection(revision: sheet.dataRevision, rows: [4, 6])
        let filtered = try SessionCommands.execute("DOTPLOT C1;\nCUTPOINT 0 2 4;\nINCLUDE;\nBRUSHED.", workbook: book,
                                                   sheetID: sheet.id, brushedSelections: [sheet.id: selected])
        XCTAssertNil(filtered.issue)
        let plot = try XCTUnwrap(filtered.reports.first?.minitabTables?.first.flatMap(DotPlot.init(table:)))
        XCTAssertEqual(plot.groups.first?.bins.compactMap(\.observationRows), [[4], [6]])
    }

    func testAggregatedDotSymbolsDoNotSupportBrushing() throws {
        let book = try DelimitedWorkbook.read(Data("Value,Frequency\n1,10\n3,1".utf8), name: "Weighted")
        let result = try SessionCommands.execute("DOTPLOT C1;\nFREQ C2;\nCUTPOINT 0 2 4.", workbook: book, sheetID: 0)
        XCTAssertNil(result.issue)
        let plot = try XCTUnwrap(result.reports.first?.minitabTables?.first.flatMap(DotPlot.init(table:)))
        XCTAssertEqual(plot.observationsPerDot, 2)
        XCTAssertFalse(plot.brushable)
    }

    func testGraphExportUsesReportPanelsAndRejectsConflictingFormats() throws {
        let book = try DelimitedWorkbook.read(Data("Time,Group\n3,A\n7,B\n9,B".utf8), name: "Time")
        let result = try SessionCommands.execute("DOTPLOT C1;\nPANEL C2;\nGSAV \"Times.tif\";\nRESO 180.", workbook: book, sheetID: 0)
        XCTAssertNil(result.issue)
        let export = try XCTUnwrap(result.graphExports.first)
        guard case .dotPlot(let report, let format, let dpi) = export.plot else { return XCTFail("Expected DOTPLOT") }
        XCTAssertEqual(export.path, "Times.tif")
        XCTAssertEqual(format, .raster(.tiff))
        XCTAssertEqual(dpi, 180)
        XCTAssertEqual(report.id, result.reports.first?.id)
        XCTAssertEqual(report.minitabTables?.compactMap(DotPlot.init(table:)).map(\.panelIndex), [0, 1])
        for options in ["GSAVE \"Times.emf\"", "GSAVE;\nEMF"] {
            let result = try SessionCommands.execute("DOTPLOT C1;\n" + options + ".", workbook: book, sheetID: 0)
            guard case .dotPlot(_, .emf, _) = result.graphExports.first?.plot else { return XCTFail("Expected EMF") }
        }
        for options in ["GSAVE;\nEMF;\nJPEG", "GSAVE \"Times.tif\";\nPNGC", "GSAVE;\nPNGC;\nPNGB", "RESOLUTION 180"] {
            let invalid = try SessionCommands.execute("DOTPLOT C1;\n" + options + ".", workbook: book, sheetID: 0)
            XCTAssertNotNil(invalid.issue)
            XCTAssertTrue(invalid.graphExports.isEmpty)
        }
    }

    func testAutomaticNumericAxisForOnePanel() throws {
        let worksheet = try DelimitedWorkbook.read(Data("Seconds\n3.1\n10.4\n15.1".utf8), name: "Time")
        let result = try SessionCommands.execute("DOTPLOT C1.", workbook: worksheet, sheetID: 0)
        XCTAssertNil(result.issue)
        let table = try XCTUnwrap(result.reports.first?.minitabTables?.first)
        let plot = try XCTUnwrap(DotPlot(table: table))
        XCTAssertEqual(plot.domain.lowerBound, 3.1, accuracy: 1e-12)
        XCTAssertEqual(plot.domain.upperBound, 15.3, accuracy: 1e-12)
        let bins = try XCTUnwrap(plot.groups.first?.bins)
        XCTAssertEqual(bins.map(\.count), [1, 1, 1])
        for (bin, expected) in zip(bins, [3.2, 10.4, 15.2]) {
            XCTAssertEqual(bin.center, expected, accuracy: 1e-12)
        }
    }

    func testRequestedIntervalsUseMinitabCentersAndCutpoints() throws {
        let workbook = try DelimitedWorkbook.read(Data("Seconds\n3.1\n10.4\n15.1".utf8), name: "Time")
        let examples = [
            ("NINTERVAL 3 7", [4.0, 10, 16]),
            ("CUTPOINT; NINTERVAL 3 7", [3.0, 11, 15]),
            ("MIDPOINT; NINTERVAL 60", [3.0, 10.5, 15]),
            ("CUTPOINT; NINTERVAL 60", [3.125, 10.375, 15.125]),
        ]
        for (options, expected) in examples {
            let result = try SessionCommands.execute("DOTPLOT C1;\n" + options.replacingOccurrences(of: "; ", with: ";\n") + ".", workbook: workbook, sheetID: 0)
            XCTAssertNil(result.issue, options)
            let table = try XCTUnwrap(result.reports.first?.minitabTables?.first)
            let bins = try XCTUnwrap(DotPlot(table: table)?.groups.first?.bins)
            XCTAssertEqual(bins.map(\.center), expected, options)
            XCTAssertEqual(bins.map(\.count), [1, 1, 1], options)
        }
    }

    func testDateIntervalsUseWholeCalendarDaysAcrossLeapDay() throws {
        let dates = Column(id: "C1", name: "Date", kind: .dateSerial,
                           values: [45_349, 45_350, 45_351, 45_356].map(Cell.number), dateDisplay: .date)
        let book = Workbook(name: "Dates", sheets: [Worksheet(id: 0, name: "Sheet", rowCount: 4, columns: [dates])])
        let output = try SessionCommands.execute("DOTPLOT C1;\nNINTERVAL 3 7.", workbook: book, sheetID: 0)
        XCTAssertNil(output.issue)
        let table = try XCTUnwrap(output.reports.first?.minitabTables?.first)
        let plot = try XCTUnwrap(DotPlot(table: table))
        XCTAssertEqual(plot.dateDisplay, .date)
        XCTAssertEqual(plot.domain, 45_349...45_357)
        XCTAssertEqual(plot.groups[0].bins.map(\.center), [45_350, 45_352, 45_356])
        XCTAssertEqual(plot.groups[0].bins.map(\.count), [2, 1, 1])
    }

    func testMonthEndsAndYearStartsUseCalendarBoundaries() throws {
        for (values, expected) in [
            ([45_351.0, 45_380], [45_323.0, 45_352, 45_383]), // Feb 29 and Mar 29
            ([45_351, 45_382], [45_323, 45_352, 45_383]),     // Feb 29 and Mar 31
            ([44_927, 45_292], [44_927, 45_292, 45_658])      // Jan 1 in 2023 and 2024
        ] {
            let edges = try DotPlot.boundaries(values, binning: .intervals(2...7, cutpointTicks: false),
                                               intervalLimit: 75, dateAxis: .date)
            XCTAssertEqual(edges, expected)
            let auto = try DotPlot.boundaries(values, binning: .automatic, intervalLimit: 75, dateAxis: .date)
            XCTAssertEqual(auto, expected)
        }
    }

    func testMillisecondDateTimeCountsNearAnInteriorBoundary() throws {
        let day = 45_351.0
        let values = [1001, 1002, 1005].map { day + Double($0) / 86_400_000 }
        let edges = try DotPlot.boundaries(values, binning: .automatic, intervalLimit: 75, dateAxis: .dateTime, clockUnit: 17)
        let table = try DotPlot.table(title: "Clock", axis: "Time", category: "", date: .dateTime,
                                      groups: [("Time", values)], edges: edges, options: .init(), cancellation: {})
        let bins = try XCTUnwrap(DotPlot(table: table)?.groups.first?.bins)
        XCTAssertEqual(bins.map(\.count), [1, 1, 1])
        for (bin, ms) in zip(bins, [1001.5, 1002.5, 1005.5]) {
            XCTAssertEqual((bin.center - day) * 86_400_000, ms, accuracy: 0.002)
        }
    }

    func testPanelGridSurvivesProjectExport() throws {
        let book = try DelimitedWorkbook.read(Data("Time,Team\n3.1,A\n10.4,A\n15.1,B".utf8), name: "Times")
        let run = try SessionCommands.execute("DOTPLOT C1;\nPANEL C2;\nRC 1 2;\nMARGIN 0.05.", workbook: book, sheetID: 0)
        XCTAssertNil(run.issue)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension("mpx")
        defer { try? FileManager.default.removeItem(at: url) }
        try MinitabProjectWriting.encode(SigmaProject(workbook: book, runs: run.reports)).write(to: url)
        let plots = try XCTUnwrap(WorkbookReading.openProject(url).runs.first?.minitabTables?.compactMap(DotPlot.init(table:)))
        XCTAssertEqual(plots.map(\.panelIndex), [0, 1])
        XCTAssertTrue(plots.allSatisfy { $0.panelLayout == .init(rows: 1, columns: 2, margin: 0.05) })
        XCTAssertEqual(plots.map { $0.groups[0].bins.map(\.count).reduce(0, +) }, [2, 1])
    }

    func testDisplayedScaleIncludesUnoccupiedTickInBilliardsExample() throws {
        let edges = stride(from: 33.0, through: 91, by: 2).map { $0 }
        let table = try DotPlot.table(title: "Elastic", axis: "Elastic", category: "", date: nil,
                                      groups: [("", [34, 89])], edges: edges, options: .init(), cancellation: {})
        let plot = try XCTUnwrap(DotPlot(table: table))
        XCTAssertEqual(plot.domain, 33...91)
        XCTAssertEqual(plot.displayedDomain, 31.84...92.16)
        XCTAssertEqual(plot.axisTicks, [32, 40, 48, 56, 64, 72, 80, 88])
    }

    func testGroupedDotCountsSurviveProjectExports() throws {
        let source = "Time,Team,Weight\n1,A,2\n1.5,A,1\n2,A,1\n2,B,3\n3,B,1\n4,B,2\n2,,5"
        let workbook = try DelimitedWorkbook.read(Data(source.utf8), name: "Complaint Resolution")
        let script = "DOTPLOT C1*C2;\nCUTPOINT 0 2 4;\nFREQUENCY C3;\nNOMISS."
        let result = try SessionCommands.execute(script, workbook: workbook, sheetID: 0)
        XCTAssertNil(result.issue)
        XCTAssertEqual(result.workbook, workbook)
        let project = try SigmaProject.decode(SigmaProject(workbook: workbook, runs: result.reports).encode())
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension("mpx")
        defer { try? FileManager.default.removeItem(at: url) }
        try MinitabProjectWriting.encode(project).write(to: url)
        let restored = try WorkbookReading.openProject(url)
        let table = try XCTUnwrap(restored.runs.first?.minitabTables?.first)
        XCTAssertEqual(DotPlot(table: table)?.domain, 0...4)
        XCTAssertEqual(DotPlot(table: table)?.groups.flatMap(\.bins).compactMap(\.observationRows), [[1, 1, 2], [3], [4, 4, 4, 5, 6, 6]])
        let rows = table.rows
        XCTAssertEqual(rows.map { $0[1].text }, ["A", "A", "B"])
        XCTAssertEqual(rows.map { $0[2].number }, [1, 3, 3])
        XCTAssertEqual(rows.map { $0[3].number }, [3, 1, 6])
    }
}
