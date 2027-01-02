import XCTest
@testable import SigmaCore

final class DotPlotTests: XCTestCase {
    func testNativeDotPlotRetainsGroupOrderAndSourceRows() throws {
        let json = #"""
        {"Figure":{"ClassId":223,"Panels":[{"GraphModels":[0]}],"FigureState":{"Stack":false,"NoDotFootnote":false},
        "AxisLabelStates":[{"AxisLabel":{"LabelText":{"WorksheetVar":{"WorksheetVarBody":{"VarData":{"VarDataBody":{"TextData":["C1"]}}}}}}},
        {"AxisLabel":{"LabelText":{"WorksheetVar":{"WorksheetVarBody":{"VarData":{"VarDataBody":{"TextData":["Default Axis Label"]}}}}}},
         "AxisLabels":[{"LabelText":{"WorksheetVar":{"WorksheetVarBody":{"VarData":{"VarDataBody":{"TextData":["C2"]}}}}}}]}],
        "YTickLabels":[[["C1","C1"],["B","A"]]],
        "GraphModels":[{"ClassId":224,"NumBins":2,"RealGroupCt":2,"DotWeight":1,"XDataMin":0,"XDataMax":2,
        "MidPointCol":{"WorksheetVarBody":{"VarData":{"VarDataBody":{"NumericData":[0.5,1.5]}}}},
        "BinCount":[[0,2],[1,0]],"BinPosCoord":[1,0,1],"GroupPosCoord":[0,1,0],"RowPosCoord":[1,3,5]}]}}
        """#
        func read(_ text: String) throws -> DotPlot? {
            let document = try JSONDecoder().decode(DotPlot.NativeDocument.self, from: Data(text.utf8))
            return document.tables()?.first.flatMap(DotPlot.init(table:))
        }
        let plot = try XCTUnwrap(read(json))
        XCTAssertEqual(plot.axis, "C1")
        XCTAssertEqual(plot.category, "C2")
        XCTAssertEqual(plot.groups.map(\.label), ["A", "B"])
        XCTAssertEqual(plot.groups.flatMap(\.bins).map(\.center), [1.5, 0.5])
        XCTAssertEqual(plot.groups.flatMap(\.bins).map(\.observationRows), [[1, 5], [3]])
        for (old, bad) in [("[1,3,5]", "[1,3,1]"), ("[1,3,5]", "[0,3,5]"), ("[0,2]", "[0,3]"),
                           ("[1,0,1]", "[1,2,1]"), ("[0,1,0]", "[0,1]"), ("[0.5,1.5]", "[1.5,0.5]")] {
            XCTAssertNil(try read(json.replacingOccurrences(of: old, with: bad)), bad)
        }
    }

    func testNativeDotPlotResolvesPanelModelsByIndex() throws {
        let json = #"""
        {"Figure":{"ClassId":223,"FigureState":{"Stack":false,"NoDotFootnote":false},
        "Panels":[{"GraphModels":[1],"PanelLabel":{"PanelLabel":"Blue"}},{"GraphModels":[0],"PanelLabel":{"PanelLabel":"Red"}}],
        "AxisLabelStates":[{"AxisLabel":{"LabelText":{"WorksheetVar":{"WorksheetVarBody":{"VarData":{"VarDataBody":{"TextData":["C1"]}}}}}}},{}],
        "YTickLabels":[[["C1"]],[["C1"]]],
        "GraphModels":[{"ClassId":224,"NumBins":1,"RealGroupCt":1,"DotWeight":1,"XDataMin":0,"XDataMax":2,
        "MidPointCol":{"WorksheetVarBody":{"VarData":{"VarDataBody":{"NumericData":[1]}}}},
        "BinCount":[[1]],"BinPosCoord":[0],"GroupPosCoord":[0],"RowPosCoord":[1]},
        {"ClassId":224,"NumBins":1,"RealGroupCt":1,"DotWeight":1,"XDataMin":2,"XDataMax":4,
        "MidPointCol":{"WorksheetVarBody":{"VarData":{"VarDataBody":{"NumericData":[3]}}}},
        "BinCount":[[1]],"BinPosCoord":[0],"GroupPosCoord":[0],"RowPosCoord":[2]}]}}
        """#
        func panels(_ source: String) throws -> [DotPlot]? {
            let doc = try JSONDecoder().decode(DotPlot.NativeDocument.self, from: Data(source.utf8))
            return doc.tables()?.compactMap(DotPlot.init(table:))
        }
        let plots = try XCTUnwrap(panels(json))
        XCTAssertEqual(plots.map(\.title), ["Blue", "Red"])
        XCTAssertEqual(plots.map(\.panelIndex), [0, 1])
        XCTAssertEqual(plots.map { $0.panelLayout?.columns }, [2, 2])
        XCTAssertEqual(plots.map { $0.groups.first?.bins.first?.observationRows }, [[2], [1]])
        for key in [0, 2] {
            XCTAssertNil(try panels(json.replacingOccurrences(of: #""GraphModels":[1]"#, with: "\"GraphModels\":[\(key)]")))
        }
    }

    func testDotPlotAxisLabelReadsTextColumnsAndKeepsTheirSources() throws {
        let sheet = Worksheet(id: 0, name: "Axes", rowCount: 3, columns: [
            Column(id: "C1", name: "Value", kind: .numeric, values: [.number(1), .number(2), .number(3)]),
            Column(id: "C2", name: "Group", kind: .text, values: [.text("A"), .text("B"), .text("A")]),
            Column(id: "C3", name: "X source", kind: .text, values: [.text("Время \"сек\""), .missing, .missing]),
            Column(id: "C4", name: "Y source", kind: .text, values: [.text("Бригада"), .missing, .missing]),
            Column(id: "C5", name: "Many", kind: .text, values: [.text("One"), .text("Two"), .missing]),
            Column(id: "C6", name: "Empty", kind: .text, values: [.missing, .missing, .missing])
        ])
        let book = Workbook(name: "Axes", sheets: [sheet])
        let command = "DOTPLOT C1 * C2;\nAXLABEL 1 C3;\nAXLABEL 2 C4."
        let result = try SessionCommands.execute(command, workbook: book, sheetID: sheet.id)
        XCTAssertNil(result.issue)
        let run = try XCTUnwrap(result.reports.first)
        XCTAssertEqual(run.minitabSourceColumns, ["C1", "C2", "C3", "C4"])
        func check(_ run: AnalysisRun) throws {
            let plot = try XCTUnwrap(run.minitabTables?.first.flatMap(DotPlot.init(table:)))
            XCTAssertEqual(plot.axis, "Время \"сек\"")
            XCTAssertEqual(plot.category, "Бригада")
            XCTAssertEqual(plot.groups.flatMap(\.bins).flatMap { $0.observationRows ?? [] }.sorted(), [1, 2, 3])
        }
        try check(run)
        let project = try SigmaProject.decode(SigmaProject(workbook: book, runs: [run]).encode())
        try check(try XCTUnwrap(project.runs.first))
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: file) }
        try MinitabProjectWriting.encode(project).write(to: file)
        let restored = try XCTUnwrap(WorkbookReading.openProject(file).runs.first)
        try check(restored)
        XCTAssertEqual(restored.minitabSourceColumns, run.minitabSourceColumns)
        for label in ["C1", "C5", "C6", "C99"] {
            let rejected = try SessionCommands.execute("DOTPLOT C1;\nAXLABEL 1 " + label + ".", workbook: book, sheetID: sheet.id)
            XCTAssertNotNil(rejected.issue, label)
            XCTAssertTrue(rejected.reports.isEmpty)
        }
        let literal = try SessionCommands.execute("DOTPLOT C1;\nAXLABEL 1 \"C3\".", workbook: book, sheetID: sheet.id)
        XCTAssertEqual(literal.reports.first?.minitabTables?.first.flatMap(DotPlot.init(table:))?.axis, "C3")
        let same = try SessionCommands.execute("DOTPLOT C1;\nAXLABEL 1 C3;\nAXLABEL 2 C3.", workbook: book, sheetID: sheet.id)
        XCTAssertEqual(same.reports.first?.minitabSourceColumns, ["C1", "C3"])
        let replaced = try SessionCommands.execute("DOTPLOT C1;\nAXLABEL 1 C3;\nAXLABEL 1 C4;\nAXLABEL 2 C3;\nAXLABEL 2 \"literal\".", workbook: book, sheetID: sheet.id)
        XCTAssertNil(replaced.issue)
        XCTAssertEqual(replaced.reports.first?.minitabSourceColumns, ["C1", "C4"])
        let replacedPlot = try XCTUnwrap(replaced.reports.first?.minitabTables?.first.flatMap(DotPlot.init(table:)))
        XCTAssertEqual(replacedPlot.axis, "Бригада")
        XCTAssertEqual(replacedPlot.category, "literal")
    }

    func testDotPlotAnnotationsRejectMalformedSavedMetadata() throws {
        let book = try DelimitedWorkbook.read(Data("Value\n1\n2\n3".utf8), name: "Annotations")
        let output = try SessionCommands.execute("DOTPLOT C1;\nTITLE \"Value\";\nSUBTITLE \"Line\";\nFOOTNOTE \"Note\".", workbook: book, sheetID: 0)
        XCTAssertNil(output.issue)
        let table = try XCTUnwrap(output.reports.first?.minitabTables?.first)
        let plot = try XCTUnwrap(DotPlot(table: table))
        XCTAssertEqual(plot.subtitles, ["Line"])
        XCTAssertEqual(plot.footnotes, ["Note"])
        XCTAssertTrue(plot.showsTitle)
        XCTAssertTrue(plot.brushable)
        let index = try XCTUnwrap(table.headers.firstIndex(of: "Подписи графика"))
        var rows = table.rows
        rows[0][index] = .text("{invalid}")
        XCTAssertNil(DotPlot(table: .init(section: table.section, title: table.title, headers: table.headers, rows: rows)))
        rows = table.rows
        XCTAssertGreaterThan(rows.count, 1)
        rows[1][index] = rows[0][index]
        XCTAssertNil(DotPlot(table: .init(section: table.section, title: table.title, headers: table.headers, rows: rows)))
        let unquoted = try SessionCommands.execute("DOTPLOT C1;\nSUBTITLE C1.", workbook: book, sheetID: 0)
        XCTAssertNotNil(unquoted.issue)
        XCTAssertTrue(unquoted.reports.isEmpty)
    }

    func testExplicitTitleKeepsBrushRowsAndRejectsInvalidMarker() throws {
        let book = try DelimitedWorkbook.read(Data("Value,Group\n1,A\n2,A\n3,B".utf8), name: "Title")
        func table(_ suffix: String) throws -> MinitabProjectTable {
            let result = try SessionCommands.execute("DOTPLOT C1 * C2" + suffix + ".", workbook: book, sheetID: 0)
            XCTAssertNil(result.issue)
            return try XCTUnwrap(result.reports.first?.minitabTables?.first)
        }
        let legacy = try table("")
        XCTAssertFalse(try XCTUnwrap(DotPlot(table: legacy)).showsTitle)
        let explicit = try table(";\nTITLE \"Value\"")
        let plot = try XCTUnwrap(DotPlot(table: explicit))
        XCTAssertTrue(plot.showsTitle)
        XCTAssertTrue(plot.brushable)
        XCTAssertEqual(plot.groups.flatMap(\.bins).flatMap { $0.observationRows ?? [] }.sorted(), [1, 2, 3])
        let index = try XCTUnwrap(explicit.headers.firstIndex(of: "Явный заголовок"))
        var bad = explicit.rows
        bad[0][index] = .number(0)
        XCTAssertNil(DotPlot(table: .init(section: explicit.section, title: explicit.title, headers: explicit.headers, rows: bad)))
        bad = explicit.rows
        XCTAssertGreaterThan(bad.count, 1)
        bad[1][index] = .number(1)
        XCTAssertNil(DotPlot(table: .init(section: explicit.section, title: explicit.title, headers: explicit.headers, rows: bad)))
    }

    func testManualCutpointsKeepRowsOnTheirSideOfWideBins() throws {
        let csv = "X\n9999998000000\n9999999999999\n10000000000000\n10000000000001\n10000002000000"
        let book = try DelimitedWorkbook.read(Data(csv.utf8), name: "W")
        let cmd = "DOTPLOT C1;\nCUTPOINT 9999998000000 10000000000000 10000002000000."
        let output = try SessionCommands.execute(cmd, workbook: book, sheetID: 0)
        XCTAssertNil(output.issue)
        let plot = try XCTUnwrap(output.reports.first?.minitabTables?.first.flatMap(DotPlot.init(table:)))
        XCTAssertEqual(plot.groups.first?.bins.map(\.count), [2, 3])
        XCTAssertEqual(plot.groups.first?.bins.compactMap(\.observationRows), [[1, 2], [3, 4, 5]])
    }

    func testLargeOffsetCutpointsKeepOriginalRowsInCorrectBins() throws {
        let data = "Value\n1000000000000000\n1000000000000000.5\n1000000000000001\n1000000000000001.5\n1000000000000002"
        let book = try DelimitedWorkbook.read(Data(data.utf8), name: "Precise")
        let output = try SessionCommands.execute("DOTPLOT C1;\nCUTPOINT 1000000000000000 1000000000000001 1000000000000002.", workbook: book, sheetID: 0)
        XCTAssertNil(output.issue)
        let plot = try XCTUnwrap(output.reports.first?.minitabTables?.first.flatMap(DotPlot.init(table:)))
        XCTAssertEqual(plot.groups.first?.bins.map(\.count), [2, 3])
        XCTAssertEqual(plot.groups.first?.bins.map { $0.observationRows ?? [] }, [[1, 2], [3, 4, 5]])
    }

    func testOverlaidVariablesLastKeepsCategoriesAndSourceRows() throws {
        let csv = "Y1,Y2,Group,Subgroup,Third\n1,10,2,x,p\n2,20,10,y,q\n3,30,2,x,p"
        let book = try DelimitedWorkbook.read(Data(csv.utf8), name: "Variables last")
        let base = "DOTPLOT (C1 C2) * C3;\nGROUP C4 C5;\nOVERLAY"
        let normal = try SessionCommands.execute(base + ".", workbook: book, sheetID: 0)
        XCTAssertNil(normal.issue)
        let normalTable = try XCTUnwrap(normal.reports.first?.minitabTables?.first)
        XCTAssertEqual(try XCTUnwrap(DotPlot(table: normalTable)).groups.map(\.label),
                       ["Y1 · 2 · x · p", "Y1 · 10 · y · q", "Y2 · 2 · x · p", "Y2 · 10 · y · q"])
        let first = try SessionCommands.execute(base + ";\nVFIRST.", workbook: book, sheetID: 0)
        XCTAssertNil(first.issue)
        let firstPlot = try XCTUnwrap(first.reports.first?.minitabTables?.first.flatMap(DotPlot.init(table:)))
        let normalPlot = try XCTUnwrap(DotPlot(table: normalTable))
        XCTAssertEqual(firstPlot.groups.map(\.label), normalPlot.groups.map(\.label))
        XCTAssertEqual(firstPlot.groups.map { $0.bins.map(\.center) }, normalPlot.groups.map { $0.bins.map(\.center) })
        XCTAssertEqual(firstPlot.groups.map { $0.bins.map(\.count) }, normalPlot.groups.map { $0.bins.map(\.count) })
        XCTAssertEqual(firstPlot.groups.map { $0.bins.map(\.observationRows) }, normalPlot.groups.map { $0.bins.map(\.observationRows) })
        XCTAssertEqual(firstPlot.displayedDomain, normalPlot.displayedDomain)
        let withoutOverlay = try SessionCommands.execute("DOTPLOT (C1 C2) * C3;\nGROUP C4 C5;\nVLAST.", workbook: book, sheetID: 0)
        XCTAssertNotNil(withoutOverlay.issue)
        XCTAssertTrue(withoutOverlay.reports.isEmpty)

        let result = try SessionCommands.execute(base + ";\nVLAST.", workbook: book, sheetID: 0)
        XCTAssertNil(result.issue)
        let table = try XCTUnwrap(result.reports.first?.minitabTables?.first)
        let plot = try XCTUnwrap(DotPlot(table: table))
        XCTAssertEqual(plot.groups.map(\.label), ["2 · x · p · Y1", "2 · x · p · Y2", "10 · y · q · Y1", "10 · y · q · Y2"])
        XCTAssertEqual(plot.groups.map { $0.bins.flatMap { $0.observationRows ?? [] }.sorted() },
                       [[1, 3], [1, 3], [2], [2]])
        let project = SigmaProject(workbook: book, runs: result.reports)
        let reopened = try SigmaProject.decode(project.encode())
        let reopenedTable = try XCTUnwrap(reopened.runs.first?.minitabTables?.first)
        XCTAssertEqual(reopenedTable, table)
        XCTAssertNil(try XCTUnwrap(DotPlot(table: reopenedTable)).panelLayout)
    }

    func testMultipleResponsesWithFourGroupsRequireSeparatePlots() throws {
        let csv = "Y1,Y2,G1,G2,G3,G4\n1,2,a,x,p,k\n2,3,b,y,q,l\n3,4,a,x,p,k"
        let book = try DelimitedWorkbook.read(Data(csv.utf8), name: "Groups")
        func execute(_ text: String) throws -> SessionCommands.Result {
            try SessionCommands.execute(text, workbook: book, sheetID: 0)
        }
        let separate = try execute("DOTPLOT (C1 C2) * C3;\nGROUP C4 C5 C6.")
        XCTAssertNil(separate.issue)
        XCTAssertEqual(separate.reports.first?.minitabTables?.count, 2)
        let first = try XCTUnwrap(separate.reports.first?.minitabTables?.first.flatMap(DotPlot.init(table:)))
        XCTAssertEqual(first.groups.map(\.label), ["a · x · p · k", "b · y · q · l"])
        let overlay = try execute("DOTPLOT (C1 C2) * C3;\nGROUP C4 C5 C6;\nOVERLAY.")
        XCTAssertNotNil(overlay.issue)
        XCTAssertTrue(overlay.reports.isEmpty)
        let three = try execute("DOTPLOT (C1 C2) * C3;\nGROUP C4 C5;\nOVERLAY.")
        XCTAssertNil(three.issue)
        XCTAssertEqual(three.reports.first?.minitabTables?.count, 1)
        let direct = try execute("DOTPLOT C1 C2 * C3 C4 C5 C6.")
        XCTAssertNil(direct.issue)
        XCTAssertNotNil(try execute("DOTPLOT C1 C2 * C3 C4 C5 C6;\nOVERLAY.").issue)
        XCTAssertNotNil(try execute("DOTPLOT C1 * C3;\nGROUP C3.").issue)
    }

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
        let excluded = try SessionCommands.execute("DOTPLOT C1;\nCUTPOINT 0 2 4;\nEXCLUDE;\nBRUSHED.", workbook: book,
                                                   sheetID: sheet.id, brushedSelections: [sheet.id: selected])
        XCTAssertNil(excluded.issue)
        let complement = try XCTUnwrap(excluded.reports.first?.minitabTables?.first.flatMap(DotPlot.init(table:)))
        XCTAssertEqual(complement.groups.flatMap(\.bins).compactMap(\.observationRows).flatMap { $0 }.sorted(), [1, 3, 5])
        let stale = SessionCommands.BrushedSelection(revision: UUID(), rows: [4, 6])
        let rejected = try SessionCommands.execute("DOTPLOT C1;\nEXCLUDE;\nBRUSHED.", workbook: book,
                                                   sheetID: sheet.id, brushedSelections: [sheet.id: stale])
        XCTAssertNotNil(rejected.issue)
        XCTAssertTrue(rejected.reports.isEmpty)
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

    func testDensePanelsAllowSingleAutomaticInterval() throws {
        for values in [[-2.0, 0, 3], [3.1, 10.4, 15.1], [1.0, 1.0.nextUp]] {
            let edges = try DotPlot.boundaries(values, binning: .automatic, intervalLimit: 1, dateAxis: nil)
            XCTAssertEqual(edges, [values.first!, values.last!])
        }
        XCTAssertNil(GraphTickSelection.select(lower: 0, upper: 3, minTicks: 1, maxTicks: 1,
                                                inset: 0.5, paddingFraction: 0.15))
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
