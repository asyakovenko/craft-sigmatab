import XCTest
import ZIPFoundation
@testable import SigmaCore

final class TimeSeriesPlotTests: XCTestCase {
    func testMPXRetainsCalendarSeriesSmoothingAndSecondaryAxisAsTables() throws {
        guard let root = ProcessInfo.processInfo.environment["MINITAB_SAMPLES"] else {
            throw XCTSkip("MINITAB_SAMPLES is not set")
        }
        let base = URL(fileURLWithPath: root).appendingPathComponent("20261125-analysis-components/time-series-plot")
        let path = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: path) }
        for sample in ["Irregular-months", "Seasonal-dialog", "Seasonal-months", "StockPrice-verified",
                       "smoothing-and-axes/StockPrice-lowess", "smoothing-and-axes/TwoAxes-verified"] {
            var project = try WorkbookReading.openProject(base.appendingPathComponent(sample + ".sigmatab"))
            let plots = project.runs.compactMap(\.timeSeriesPlot)
            XCTAssertFalse(plots.isEmpty)
            XCTAssertThrowsError(try MinitabProjectWriting.archiveContents(project, legacyGraphLinks: true))
            for stale in [false, true] {
                if stale { project.workbook.sheets[0].dataRevision = UUID() }
                do { try MinitabProjectWriting.validateExport(project) }
                catch { XCTFail("\(sample) · \(error.localizedDescription)"); break }
                let file = try MinitabProjectWriting.fileContents(project)
                XCTAssertNil(file.compatibilityWarning)
                try file.data.write(to: path)
                project = try WorkbookReading.openProject(path)
                XCTAssertEqual(project.runs.compactMap(\.timeSeriesPlot), plots, sample)
                for run in project.runs {
                    XCTAssertEqual(project.isOutdated(run), stale)
                    XCTAssertNil(run.minitabTables)
                    XCTAssertFalse(run.minitabGraphCommand?.members.keys.contains { $0.hasSuffix("/graph.json") } == true)
                }
            }
        }
    }

    func testSummaryKeepsBeta2StampedColumnLayout() throws {
        let workbook = try DelimitedWorkbook.read(Data("Y,Month\n1,Jan\n2,Feb\n3,Mar\n".utf8), name: "Months")
        let command = try SessionCommands.execute("TSPLOT C1;\n STAMP C2.", workbook: workbook, sheetID: workbook.sheets[0].id)
        let report = try XCTUnwrap(command.reports.first)
        let summary = try MinitabProjectOutput.GraphSummary(report)
        var tables: [MinitabProjectTable] = []
        try summary.appendTables(to: &tables)
        XCTAssertEqual(tables.first?.headers, ["Строка", "Y"])
        XCTAssertEqual(summary.series?.options.timeAxis.scale?.labels(for: 2), ["Feb"])
    }

    private func commandText(_ mini: [String: Any], _ subcommands: [[String: Any]]) throws -> String {
        try XCTUnwrap(mini["CompleteCmnd"] as? String) + subcommands.flatMap { item in
            [item["CompleteCmnd"] as? String] + ((item["SubCmnds"] as? [[String: Any]]) ?? []).map { $0["CompleteCmnd"] as? String }
        }.compactMap { $0 }.joined()
    }

    func testAxisLabelColumnsArePreservedForTimeSeriesAndArea() throws {
        let sheet = Worksheet(id: 0, name: "Axes", rowCount: 3, columns: [
            Column(id: "C1", name: "Y", kind: .numeric, values: [.number(1), .number(2), .number(3)]),
            Column(id: "C2", name: "Y2", kind: .numeric, values: [.number(4), .number(5), .number(6)]),
            Column(id: "C3", name: "X label source", kind: .text, values: [.text("Time"), .missing, .missing]),
            Column(id: "C4", name: "Y label source", kind: .text, values: [.text("Weight"), .missing, .missing]),
            Column(id: "C5", name: "Right label source", kind: .text, values: [.text("Pressure"), .missing, .missing]),
            Column(id: "C6", name: "Multiple", kind: .text, values: [.text("A"), .text("B"), .missing]),
            Column(id: "C7", name: "Empty", kind: .text, values: [.missing, .missing, .missing])
        ])
        let book = Workbook(name: "Axes", sheets: [sheet])
        for verb in ["TSPLOT", "ARGRAPH"] {
            let result = try SessionCommands.execute("\(verb) C1;\nAXLABEL 1 C3;\nAXLABEL 2 C4.", workbook: book, sheetID: 0)
            XCTAssertNil(result.issue, verb)
            let run = try XCTUnwrap(result.reports.first)
            XCTAssertEqual(run.timeSeriesPlot?.options.xTitle, "Time", verb)
            XCTAssertEqual(run.timeSeriesPlot?.options.yTitle, "Weight", verb)
            XCTAssertEqual(run.minitabSourceColumns, ["C1", "C3", "C4"], verb)
            let native = try SigmaProject.decode(SigmaProject(workbook: book, runs: [run]).encode())
            XCTAssertEqual(native.runs.first?.timeSeriesPlot, run.timeSeriesPlot, verb)
            let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
            defer { try? FileManager.default.removeItem(at: url) }
            try checkedLegacyGraphFixture(native).write(to: url)
            let restored = try XCTUnwrap(WorkbookReading.openProject(url).runs.first)
            XCTAssertEqual(restored.minitabSourceColumns, run.minitabSourceColumns, verb)
            if verb == "ARGRAPH" {
                XCTAssertEqual(restored.timeSeriesPlot?.options.xTitle, "Time")
                XCTAssertEqual(restored.timeSeriesPlot?.options.yTitle, "Weight")
            } else {
                XCTAssertEqual(restored.minitabGraphs?.first?.timeSeries?.timeAxis, "Time")
                XCTAssertEqual(restored.minitabGraphs?.first?.timeSeries?.valueAxis, "Weight")
            }
            for invalid in ["C1", "C6", "C7", "C99"] {
                let output = try SessionCommands.execute("\(verb) C1;\nAXLABEL 1 " + invalid + ".", workbook: book, sheetID: 0)
                XCTAssertNotNil(output.issue, "\(verb) \(invalid)")
                XCTAssertEqual(output.workbook, book)
            }
            let replaced = try SessionCommands.execute("\(verb) C1;\nAXLABEL 1 C3;\nAXLABEL 1 C4;\nAXLABEL 2 C3;\nAXLABEL 2 \"C3\".", workbook: book, sheetID: 0)
            XCTAssertNil(replaced.issue, verb)
            XCTAssertEqual(replaced.reports.first?.minitabSourceColumns, ["C1", "C4"], verb)
            XCTAssertEqual(replaced.reports.first?.timeSeriesPlot?.options.yTitle, "C3", verb)
        }
        let secondary = try SessionCommands.execute("""
            TSPLOT C1 C2;
              OVERLAY;
              SCALE 2;
              SECSCALE C2;
              AXLABEL 2 C4;
              AXLABEL 2 C5;
              SECSCALE.
            """, workbook: book, sheetID: 0)
        XCTAssertNil(secondary.issue)
        let run = try XCTUnwrap(secondary.reports.first)
        XCTAssertEqual(run.timeSeriesPlot?.options.yTitle, "Weight")
        XCTAssertEqual(run.timeSeriesPlot?.options.secondaryY?.title, "Pressure")
        XCTAssertEqual(run.minitabSourceColumns, ["C1", "C2", "C4", "C5"])
        let restored = try SigmaProject.decode(SigmaProject(workbook: book, runs: [run]).encode())
        XCTAssertEqual(restored.runs.first?.timeSeriesPlot, run.timeSeriesPlot)
    }

    func testAxisLabelKeepsOtherTimeSeriesDependencies() throws {
        var sheet = fixture()
        sheet.columns.append(Column(id: "C7", name: "Caption", kind: .text, values: [.text("Time")] + Array(repeating: .missing, count: 6)))
        let book = Workbook(name: "Process", sheets: [sheet])
        let result = try SessionCommands.execute("""
            TSPLOT C1;
              CONNECT C3;
              STAMP C4;
              PANEL C5;
              LOWESS C3;
              REFERENCE 2 C2;
              AXLABEL 1 C7.
            """, workbook: book, sheetID: sheet.id)
        XCTAssertNil(result.issue)
        let run = try XCTUnwrap(result.reports.first)
        XCTAssertEqual(run.minitabSourceColumns, ["C1", "C4", "C5", "C3", "C2", "C7"])
        XCTAssertEqual(run.timeSeriesPlot?.options.xTitle, "Time")
        let project = try SigmaProject.decode(SigmaProject(workbook: book, runs: [run]).encode())
        XCTAssertEqual(project.runs.first?.minitabSourceColumns, run.minitabSourceColumns)
    }

    func testSelectedTimeSeriesRoundTripsThroughMPXWithNativeGraph() throws {
        let book = try DelimitedWorkbook.read(Data("Y,Stamp,Filter\n10,A,1\n20,B,0\n30,C,1\n40,D,0\n50,E,1".utf8), name: "Selected")
        for clauses in ["", ";\nGAPS", ";\nSTAMP C2", ";\nSTAMP C2;\nGAPS", ";\nSTART -5;\nINCREMENT 2", ";\nSTART -5;\nINCREMENT 2;\nGAPS"] {
            let execution = try SessionCommands.execute("TSPLOT C1;\nINCLUDE;\nWHERE 'C3 > 0'" + clauses + ".", workbook: book, sheetID: 0)
            XCTAssertNil(execution.issue, clauses)
            let run = try XCTUnwrap(execution.reports.first)
            let original = try XCTUnwrap(run.timeSeriesPlot)
            XCTAssertEqual(original.facets.first?.rows, [0, 2, 4])
            let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
            defer { try? FileManager.default.removeItem(at: url) }
            try checkedLegacyGraphFixture(SigmaProject(workbook: book, runs: [run])).write(to: url)
            let restored = try XCTUnwrap(WorkbookReading.openProject(url).runs.first)
            XCTAssertEqual(restored.timeSeriesPlot, original, clauses)
            XCTAssertFalse(restored.minitabTables?.contains { $0.title == "Страты временного ряда" } ?? false)
            XCTAssertEqual(restored.minitabSourceColumns, run.minitabSourceColumns, clauses)
            XCTAssertEqual(restored.minitabCommandLines, run.minitabCommandLines, clauses)
            XCTAssertTrue(restored.minitabCommandLines?.contains { $0.contains("WHERE") } == true)
            let native = try XCTUnwrap(restored.minitabGraphs?.first?.timeSeries, clauses)
            XCTAssertEqual(native.values, [10, 30, 50], clauses)
            XCTAssertEqual(native.sourceRows, [1, 3, 5], clauses)
            if clauses.contains("GAPS") {
                XCTAssertEqual(native.positions, clauses.contains("START") ? [-5, -1, 3] : [1, 3, 5], clauses)
                XCTAssertEqual(native.segments, [0, 1, 2], clauses)
            }
            let expectedStamps = clauses.contains("STAMP") ? ["A", "C", "E"]
                : (clauses.contains("START") ? (clauses.contains("GAPS") ? ["-5", "-1", "3"] : ["-5", "-3", "-1"])
                   : (clauses.contains("GAPS") ? ["1", "3", "5"] : ["1", "2", "3"]))
            XCTAssertEqual(native.stamps, expectedStamps, clauses)
            let command = try XCTUnwrap(restored.minitabGraphCommand)
            let graphData = try XCTUnwrap(command.members.first { $0.key.hasSuffix("/graph.json") }?.value)
            let graph = try XCTUnwrap(JSONSerialization.jsonObject(with: graphData) as? [String: Any])
            let links = try XCTUnwrap(graph["CmndsToGraphsheets"] as? [[String: Any]])
            let link = try XCTUnwrap(links.last?["Key"] as? [String: Any])
            let mini = try XCTUnwrap(link["MiniCmnd"] as? [String: Any])
            let subcommands = try XCTUnwrap(mini["SubCmnds"] as? [[String: Any]])
            if clauses.contains("START") {
                for (verb, expected) in [("START", -5.0), ("INCREMENT", 2.0)] {
                    let clause = try XCTUnwrap(subcommands.first { $0["CmndName"] as? String == verb })
                    let args = try XCTUnwrap(clause["InputArgs"] as? [[String: Any]])
                    let variable = try XCTUnwrap(args.first?["WorksheetVar"] as? [String: Any])
                    XCTAssertEqual(variable["ReadOnly"] as? Bool, false)
                    XCTAssertEqual(variable["OriginalVarId"] as? String, "")
                    XCTAssertEqual(variable["Imported"] as? Bool, false)
                    let body = try XCTUnwrap(variable["WorksheetVarBody"] as? [String: Any])
                    let data = try XCTUnwrap(body["VarData"] as? [String: Any])
                    let storage = try XCTUnwrap(data["VarDataBody"] as? [String: Any])
                    XCTAssertEqual(storage["NumericData"] as? [Double], [expected])
                }
            }
            let text = try commandText(mini, subcommands)
            let replay = try SessionCommands.execute(text, workbook: book, sheetID: 0)
            XCTAssertNil(replay.issue, text)
            XCTAssertEqual(replay.reports.first?.timeSeriesPlot, original, text)
            let figureData = try XCTUnwrap(command.members.first { $0.key.hasSuffix("/figure.json") }?.value)
            let payload = try XCTUnwrap(JSONSerialization.jsonObject(with: figureData) as? [String: Any])
            let figure = try XCTUnwrap(payload["Figure"] as? [String: Any])
            let state = try XCTUnwrap(figure["FigureState"] as? [String: Any])
            XCTAssertEqual(state["Gaps"] as? Bool, clauses.contains("GAPS"))
            let models = try XCTUnwrap(figure["GraphModels"] as? [[String: Any]])
            let selection = try XCTUnwrap(models.first?["Rows"] as? [String: Any])
            XCTAssertEqual(selection["UseAllRows"] as? Bool, false)
            XCTAssertEqual(selection["RowCt"] as? Int, 3)
            let xColumn = try XCTUnwrap(models.first?["XCol"] as? [String: Any])
            let variable = try XCTUnwrap(xColumn["WorksheetVar"] as? [String: Any])
            let body = try XCTUnwrap(variable["WorksheetVarBody"] as? [String: Any])
            let varData = try XCTUnwrap(body["VarData"] as? [String: Any])
            let dataBody = try XCTUnwrap(varData["VarDataBody"] as? [String: Any])
            let positions = try XCTUnwrap(dataBody["NumericData"] as? [Double])
            let expectedPositions: [Double] = clauses.contains("START")
                ? (clauses.contains("GAPS") ? [-5, -1, 3] : [-5, -3, -1])
                : (clauses.contains("GAPS") ? [1, 3, 5] : [1, 2, 3])
            XCTAssertEqual([positions[0], positions[2], positions[4]], expectedPositions, clauses)
        }
    }

    func testTimeSeriesLargeSubsetPreservesDataInMPX() throws {
        let count = 20_000
        let sheet = Worksheet(id: 0, name: "Large", rowCount: count, columns: [
            Column(id: "C1", name: "Y", kind: .numeric, values: (1...count).map { .number(Double($0)) })
        ])
        let book = Workbook(name: "Large", sheets: [sheet])
        let execution = try SessionCommands.execute("TSPLOT C1;\nEXCLUDE;\nROWS 10000.", workbook: book, sheetID: 0)
        XCTAssertNil(execution.issue)
        let project = SigmaProject(workbook: book, runs: execution.reports)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: url) }
        try checkedLegacyGraphFixture(project).write(to: url)
        let restored = try XCTUnwrap(WorkbookReading.openProject(url).runs.first)
        let native = try XCTUnwrap(restored.minitabGraphs?.first?.timeSeries)
        XCTAssertEqual(native.values.count, count - 1)
        XCTAssertEqual(native.sourceRows?.count, count - 1)
        XCTAssertEqual(native.sourceRows?[9998], 9999)
        XCTAssertEqual(native.sourceRows?[9999], 10001)
        XCTAssertEqual(restored.timeSeriesPlot, execution.reports.first?.timeSeriesPlot)
        let command = try XCTUnwrap(restored.minitabGraphCommand)
        let data = try XCTUnwrap(command.members.first { $0.key.hasSuffix("/graph.json") }?.value)
        let graph = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let links = try XCTUnwrap(graph["CmndsToGraphsheets"] as? [[String: Any]])
        let key = try XCTUnwrap(links.last?["Key"] as? [String: Any])
        let mini = try XCTUnwrap(key["MiniCmnd"] as? [String: Any])
        let subcommands = try XCTUnwrap(mini["SubCmnds"] as? [[String: Any]])
        let selection = try XCTUnwrap(subcommands.first { $0["CmndName"] as? String == "EXCLUDE" })
        let rows = try XCTUnwrap(selection["SubCmnds"] as? [[String: Any]])
        XCTAssertEqual(rows.first?["CompleteCmnd"] as? String, "ROWS 10000.\n")
        XCTAssertFalse(subcommands.contains { $0["CmndName"] as? String == "ROWS" })
        let text = try commandText(mini, subcommands)
        let replay = try SessionCommands.execute(text, workbook: book, sheetID: 0)
        XCTAssertNil(replay.issue)
        XCTAssertEqual(replay.reports.first?.timeSeriesPlot, execution.reports.first?.timeSeriesPlot)
    }

    func testTimeSeriesHalfSelectedPreservesAlternatingRows() throws {
        let count = 20_000
        let sheet = Worksheet(id: 0, name: "Alternating", rowCount: count, columns: [
            Column(id: "C1", name: "Y", kind: .numeric, values: (1...count).map { .number(Double($0)) })
        ])
        let book = Workbook(name: "Alternating", sheets: [sheet])
        let execution = try SessionCommands.execute("TSPLOT C1;\nINCLUDE;\nROWS 1:20000/2.", workbook: book, sheetID: 0)
        XCTAssertNil(execution.issue)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: url) }
        try checkedLegacyGraphFixture(SigmaProject(workbook: book, runs: execution.reports)).write(to: url)
        let restored = try XCTUnwrap(WorkbookReading.openProject(url).runs.first)
        let native = try XCTUnwrap(restored.minitabGraphs?.first?.timeSeries)
        XCTAssertEqual(native.sourceRows?.count, count / 2)
        XCTAssertEqual(native.sourceRows?.prefix(3), [1, 3, 5])
        XCTAssertEqual(native.sourceRows?.last, 19999)
        XCTAssertEqual(restored.timeSeriesPlot, execution.reports.first?.timeSeriesPlot)
    }

    func testTimeSeriesSubsetChoosesShorterEquivalentRowCommand() throws {
        let book = try DelimitedWorkbook.read(Data("Y\n1\n2\n3\n4\n5\n6".utf8), name: "Selection")
        let cases = [("2:6", "EXCLUDE", "1"), ("1:5", "EXCLUDE", "6"),
                     ("1 2 4 5", "EXCLUDE", "3 6"), ("2 4 6", "INCLUDE", "2 4 6"),
                     ("1 6", "INCLUDE", "1 6")]
        for (selection, mode, rows) in cases {
            let original = try SessionCommands.execute("TSPLOT C1;\nINCLUDE;\nROWS " + selection + ".", workbook: book, sheetID: 0)
            XCTAssertNil(original.issue, selection)
            let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
            defer { try? FileManager.default.removeItem(at: url) }
            try checkedLegacyGraphFixture(SigmaProject(workbook: book, runs: original.reports)).write(to: url)
            let restored = try XCTUnwrap(WorkbookReading.openProject(url).runs.first)
            let command = try XCTUnwrap(restored.minitabGraphCommand)
            let data = try XCTUnwrap(command.members.first { $0.key.hasSuffix("/graph.json") }?.value)
            let graph = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
            let links = try XCTUnwrap(graph["CmndsToGraphsheets"] as? [[String: Any]])
            let key = try XCTUnwrap(links.last?["Key"] as? [String: Any])
            let mini = try XCTUnwrap(key["MiniCmnd"] as? [String: Any])
            let subcommands = try XCTUnwrap(mini["SubCmnds"] as? [[String: Any]])
            let selectionCommand = try XCTUnwrap(subcommands.first { $0["CmndName"] as? String == mode })
            let nested = try XCTUnwrap(selectionCommand["SubCmnds"] as? [[String: Any]])
            XCTAssertEqual(nested.first?["CompleteCmnd"] as? String, "ROWS " + rows + ".\n", selection)
            let arguments = try XCTUnwrap(nested.first?["InputArgs"] as? [[String: Any]])
            for argument in arguments {
                let variable = try XCTUnwrap(argument["WorksheetVar"] as? [String: Any])
                XCTAssertEqual(variable["ReadOnly"] as? Bool, false)
                XCTAssertEqual(variable["OriginalVarId"] as? String, "")
                XCTAssertEqual(variable["Imported"] as? Bool, false)
            }
            XCTAssertFalse(subcommands.contains { $0["CmndName"] as? String == "ROWS" }, selection)
            let text = try commandText(mini, subcommands)
            let replay = try SessionCommands.execute(text, workbook: book, sheetID: 0)
            XCTAssertNil(replay.issue, selection)
            XCTAssertEqual(replay.reports.first?.timeSeriesPlot, original.reports.first?.timeSeriesPlot, selection)
        }
    }

    func testTimeSeriesSubsetRowMaskCrosses64BitBlocks() throws {
        let text = "Y\n" + (1...130).map(String.init).joined(separator: "\n")
        let book = try DelimitedWorkbook.read(Data(text.utf8), name: "Blocks")
        let run = try SessionCommands.execute("TSPLOT C1;\nINCLUDE;\nROWS 1 64 65 128 130.", workbook: book, sheetID: 0)
        XCTAssertNil(run.issue)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: url) }
        try checkedLegacyGraphFixture(SigmaProject(workbook: book, runs: run.reports)).write(to: url)
        let restored = try XCTUnwrap(WorkbookReading.openProject(url).runs.first)
        XCTAssertEqual(restored.timeSeriesPlot, run.reports.first?.timeSeriesPlot)
        let native = try XCTUnwrap(restored.minitabGraphs?.first?.timeSeries)
        XCTAssertEqual(native.sourceRows, [1, 64, 65, 128, 130])
        XCTAssertEqual(native.values, [1, 64, 65, 128, 130])
        XCTAssertEqual(native.stamps, ["1", "2", "3", "4", "5"])
    }

    func testBrushedTimeSeriesUsesSheetRowsWhenOtherColumnsAreLonger() throws {
        let short = Column(id: "C1", name: "Short", kind: .numeric,
                           values: [.number(10), .missing, .number(30), .number(40)], storedRowCount: 4)
        let longer = Column(id: "C2", name: "Long", kind: .numeric, values: (1...6).map { .number(Double($0)) })
        let sheet = Worksheet(id: 0, name: "Brush", rowCount: 6, columns: [short, longer])
        let book = Workbook(name: "Brush", sheets: [sheet])
        let brush = SessionCommands.BrushedSelection(revision: sheet.dataRevision, rows: [2, 4, 6])
        let command = "TSPLOT C1;\nINCLUDE;\nBRUSHED."
        let result = try SessionCommands.execute(command, workbook: book, sheetID: sheet.id,
                                                 brushedSelections: [sheet.id: brush])
        XCTAssertNil(result.issue)
        let plot = try XCTUnwrap(result.reports.first?.timeSeriesPlot)
        XCTAssertEqual(plot.facets.first?.rows, [1, 3])
        XCTAssertEqual(plot.observedRows(in: plot.facets, series: [0]), [4])
        let history = try XCTUnwrap(result.history.first?.text)
        let replay = try SessionCommands.execute(history, workbook: book, sheetID: sheet.id)
        XCTAssertEqual(replay.reports.first?.timeSeriesPlot, result.reports.first?.timeSeriesPlot)

        let outside = SessionCommands.BrushedSelection(revision: sheet.dataRevision, rows: [6])
        let remaining = try SessionCommands.execute("TSPLOT C1;\nEXCLUDE;\nBRUSHED;\nGAPS.", workbook: book,
                                                    sheetID: sheet.id, brushedSelections: [sheet.id: outside])
        XCTAssertNil(remaining.issue)
        let fullPlot = try XCTUnwrap(remaining.reports.first?.timeSeriesPlot)
        XCTAssertEqual(fullPlot.facets.first?.rows, [0, 1, 2, 3])
        XCTAssertEqual(fullPlot.observedRows(in: fullPlot.facets, series: [0]), [1, 3, 4])
    }

    func testSameRowsAsMinitabReferenceSurviveCraftMPX() throws {
        let fixture = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Fixtures/TimeSeriesRowsRange.mpx")
        try XCTSkipUnless(FileManager.default.fileExists(atPath: fixture.path), "Optional local Minitab fixture TimeSeriesRowsRange.mpx is unavailable")
        let reference = try WorkbookReading.openProject(fixture)
        let referencePlot = try XCTUnwrap(reference.runs.flatMap { $0.minitabGraphs ?? [] }.compactMap(\.timeSeries).first)
        let book = try DelimitedWorkbook.read(Data("C1\n1\n2\n3\n4\n5\n6\n7\n8\n9\n10\n".utf8), name: "Matched")
        let referenceColumn = try XCTUnwrap(reference.workbook.sheets.first?.columns.first)
        XCTAssertEqual(Array(referenceColumn.values.prefix(10)), book.sheets[0].columns[0].values)
        let result = try SessionCommands.execute("TSPLOT C1;\nINCLUDE;\nROWS 1:9/2.", workbook: book, sheetID: 0)
        XCTAssertNil(result.issue)
        let output = ProcessInfo.processInfo.environment["SIGMATAB_TS_MATCHED_MPX"].map { URL(fileURLWithPath: $0) }
        let url = output ?? FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { if output == nil { try? FileManager.default.removeItem(at: url) } }
        try checkedLegacyGraphFixture(SigmaProject(workbook: book, runs: result.reports)).write(to: url, options: .withoutOverwriting)
        let restored = try WorkbookReading.openProject(url)
        let plot = try XCTUnwrap(restored.runs.flatMap { $0.minitabGraphs ?? [] }.compactMap(\.timeSeries).first)
        XCTAssertEqual(referencePlot.values, [1, 3, 5, 7, 9])
        XCTAssertEqual(plot.values, referencePlot.values)
        XCTAssertEqual(plot.sourceRows, referencePlot.sourceRows)
        XCTAssertEqual(plot.stamps, referencePlot.stamps)
    }

    func testFullIndexedSeriesNeedsMatchingSourceAndCompleteRows() throws {
        let fixture = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Fixtures/TimeSeriesGapsExclude.mpx")
        try XCTSkipUnless(FileManager.default.fileExists(atPath: fixture.path), "Optional local Minitab fixture TimeSeriesGapsExclude.mpx is unavailable")
        let project = try WorkbookReading.openProject(fixture)
        var sheet = try XCTUnwrap(project.workbook.sheets.first)
        let path = "commands/1/figures/2/figure"
        let archive = try Archive(url: fixture, accessMode: .read)
        var bytes = Data()
        _ = try archive.extract(try XCTUnwrap(archive["/" + path + ".json"])) { bytes.append($0) }
        var payload = try XCTUnwrap(JSONSerialization.jsonObject(with: bytes) as? [String: Any])
        var figure = try XCTUnwrap(payload["Figure"] as? [String: Any])
        var state = try XCTUnwrap(figure["FigureState"] as? [String: Any])
        state["Gaps"] = false
        figure["FigureState"] = state
        var models = try XCTUnwrap(figure["GraphModels"] as? [[String: Any]])
        models[0]["IncludeRows"] = models[0]["Rows"]
        figure["GraphModels"] = models
        payload["Figure"] = figure
        let graph = try JSONDecoder().decode(MinitabCategoryPlotDocument.self, from: JSONSerialization.data(withJSONObject: payload))
        func read(_ source: Worksheet) -> MinitabProjectGraph.TimeSeries? {
            graph.timeSeries(path: path, command: "commands/1", read: { _ in nil },
                             sourceWorksheet: source, subtitle: nil, footnotes: [])
        }
        XCTAssertNil(read(sheet))
        sheet.columns[0].values = (1...9).map { .number(Double($0 * 2)) }
        sheet.columns[0].storedRowCount = 9
        let series = try XCTUnwrap(read(sheet))
        XCTAssertEqual(series.sourceRows, Array(1...9))
        XCTAssertEqual(series.values, (1...9).map { Double($0 * 2) })
        XCTAssertEqual(series.positions, (1...9).map(Double.init))
        XCTAssertEqual(series.segments, Array(repeating: 0, count: 9))

        let originalID = sheet.columns[0].id
        try sheet.addColumn(name: "Other", kind: .numeric)
        let otherID = try XCTUnwrap(sheet.columns.last?.id)
        try sheet.moveColumns([otherID], before: originalID)
        XCTAssertEqual(read(sheet)?.values, series.values)
        XCTAssertEqual(read(sheet)?.sourceRows, series.sourceRows)

        try sheet.deleteColumn(id: originalID)
        try sheet.addColumn(name: "Replacement", kind: .numeric)
        let replacement = try XCTUnwrap(sheet.columns.lastIndex { $0.id == originalID })
        sheet.columns[replacement].values = series.values.map(Cell.number)
        sheet.columns[replacement].storedRowCount = 9
        XCTAssertNil(read(sheet))
    }

    func testImportsMinitabTimeSeriesWithSelectedRows() throws {
        let fixture = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Fixtures/TimeSeriesRowsRange.mpx")
        try XCTSkipUnless(FileManager.default.fileExists(atPath: fixture.path), "Optional local Minitab fixture TimeSeriesRowsRange.mpx is unavailable")
        let project = try WorkbookReading.openProject(fixture)
        let plot = try XCTUnwrap(project.runs.flatMap { $0.minitabGraphs ?? [] }.compactMap(\.timeSeries).first)
        XCTAssertEqual(plot.values, [1, 3, 5, 7, 9])
        XCTAssertEqual(plot.sourceRows, [1, 3, 5, 7, 9])
        XCTAssertEqual(plot.stamps, ["1", "2", "3", "4", "5"])

        let archive = try Archive(url: fixture, accessMode: .read)
        var figure = Data()
        _ = try archive.extract(try XCTUnwrap(archive["/commands/1/figures/2/figure.json"])) { figure.append($0) }
        let document = try JSONDecoder().decode(MinitabCategoryPlotDocument.self, from: figure)
        var changed = try XCTUnwrap(project.workbook.sheets.first)
        let originalID = changed.columns[0].id
        try changed.addColumn(name: "Copy", kind: .numeric)
        let copy = changed.columns.count - 1
        changed.columns[copy].values = changed.columns[0].values
        changed.columns[0].values[2] = .number(99)
        try changed.moveColumns([changed.columns[copy].id], before: originalID)
        let historical = try XCTUnwrap(document.timeSeries(path: "commands/1/figures/2/figure", command: "commands/1",
            read: { _ in nil }, sourceWorksheet: changed, subtitle: nil, footnotes: []))
        XCTAssertEqual(historical.values, [1, 3, 5, 7, 9])
        XCTAssertNil(historical.sourceRows)
    }

    func testImportsMinitabTimeSeriesWithExcludedRows() throws {
        let fixture = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Fixtures/TimeSeriesGapsExclude.mpx")
        try XCTSkipUnless(FileManager.default.fileExists(atPath: fixture.path), "Optional local Minitab fixture TimeSeriesGapsExclude.mpx is unavailable")
        let project = try WorkbookReading.openProject(fixture)
        XCTAssertEqual(project.runs.compactMap(\.minitabOutputText), [
            ["Results include specified rows: 1; 3; 5; 7; 9", "5 rows are excluded."],
            ["Results exclude specified rows: 1; 3; 5; 7; 9", "5 rows are excluded."],
            ["Results exclude specified rows: 1; 3; 5; 7; 9", "5 rows are excluded."]
        ])
        let plots = project.runs.flatMap { $0.minitabGraphs ?? [] }.compactMap(\.timeSeries)
        let excluded = try XCTUnwrap(plots.first { $0.values == [2, 4, 6, 8, 10] })
        XCTAssertEqual(excluded.sourceRows, [2, 4, 6, 8, 10])
        XCTAssertEqual(excluded.stamps, ["1", "2", "3", "4", "5"])
        let axes = try XCTUnwrap(excluded.axes)
        XCTAssertEqual(axes.positions, [1, 2, 3, 4, 5])
        XCTAssertEqual(axes.ticks, [1, 2, 3, 4, 5])
        XCTAssertEqual(axes.yTicks, Array(1...10).map(Double.init))
        XCTAssertEqual(axes.xGrid, true)
        XCTAssertEqual(axes.yGrid, true)
        XCTAssertEqual(axes.xMin, 0.9, accuracy: 1e-12)
        XCTAssertEqual(axes.xMax, 5.1, accuracy: 1e-12)
    }

    func testExportedTimeSeriesGapsPreserveAdjacentSegments() throws {
        let book = try DelimitedWorkbook.read(Data("Y\n1\n2\n3\n4\n5\n6".utf8), name: "Selection")
        let execution = try SessionCommands.execute("TSPLOT C1;\nINCLUDE;\nROWS 1 2 4 5;\nGAPS.", workbook: book, sheetID: 0)
        XCTAssertNil(execution.issue)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: url) }
        try checkedLegacyGraphFixture(SigmaProject(workbook: book, runs: execution.reports)).write(to: url)
        let restored = try WorkbookReading.openProject(url)
        let graph = try XCTUnwrap(restored.runs.first?.minitabGraphs?.first?.timeSeries)
        XCTAssertEqual(graph.values, [1, 2, 4, 5])
        XCTAssertEqual(graph.positions, [1, 2, 4, 5])
        XCTAssertEqual(graph.segments, [0, 0, 1, 1])
        XCTAssertEqual(graph.sourceRows, [1, 2, 4, 5])
        let command = try XCTUnwrap(restored.runs.first?.minitabGraphCommand)
        let member = try XCTUnwrap(command.members.first { $0.key.hasSuffix("/figure.json") })
        let path = String(member.key.dropLast(".json".count))
        let original = try JSONDecoder().decode(MinitabCategoryPlotDocument.self, from: member.value)
        XCTAssertNotNil(original.timeSeries(path: path, command: command.prefix, read: { _ in nil },
                                            sourceWorksheet: restored.workbook.sheets.first, subtitle: nil, footnotes: []))
        var payload = try XCTUnwrap(JSONSerialization.jsonObject(with: member.value) as? [String: Any])
        var figure = try XCTUnwrap(payload["Figure"] as? [String: Any])
        var models = try XCTUnwrap(figure["GraphModels"] as? [[String: Any]])
        models[0]["IncludeRows"] = ["ClassId": 433, "UseAllRows": false, "RowCt": 1, "BlockSize": 1,
                                    "Blocks": [1, 0, 0, 0, 0, 0, 0, 0, 1, 0, 0, 0, 0, 0, 0, 0]] as [String: Any]
        figure["GraphModels"] = models
        payload["Figure"] = figure
        let inconsistent = try JSONDecoder().decode(MinitabCategoryPlotDocument.self, from: JSONSerialization.data(withJSONObject: payload))
        XCTAssertNil(inconsistent.timeSeries(path: path, command: command.prefix, read: { _ in nil },
                                             sourceWorksheet: restored.workbook.sheets.first, subtitle: nil, footnotes: []))
    }

    func testUnrecognizedGapsAreNotImportedAsContinuousTimeSeries() throws {
        let fixture = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Fixtures/TimeSeriesGapsExclude.mpx")
        try XCTSkipUnless(FileManager.default.fileExists(atPath: fixture.path), "Optional local Minitab fixture TimeSeriesGapsExclude.mpx is unavailable")
        let project = try WorkbookReading.openProject(fixture)
        let archive = try Archive(url: fixture, accessMode: .read)
        var bytes = Data()
        _ = try archive.extract(try XCTUnwrap(archive["/commands/5/figures/6/figure.json"])) { bytes.append($0) }
        var document = try XCTUnwrap(JSONSerialization.jsonObject(with: bytes) as? [String: Any])
        var figure = try XCTUnwrap(document["Figure"] as? [String: Any])
        var state = try XCTUnwrap(figure["FigureState"] as? [String: Any])
        state["Gaps"] = true
        figure["FigureState"] = state
        document["Figure"] = figure
        let input = try JSONDecoder().decode(MinitabCategoryPlotDocument.self, from: JSONSerialization.data(withJSONObject: document))
        XCTAssertNil(input.timeSeries(path: "commands/5/figures/6/figure", command: "commands/5",
                                      read: { _ in nil }, sourceWorksheet: project.workbook.sheets.first,
                                      subtitle: nil, footnotes: []))
        let modified = try JSONSerialization.data(withJSONObject: document)
        let members = try archive.filter { $0.type == .file }.map { entry -> (String, Data) in
            var data = Data()
            _ = try archive.extract(entry) { data.append($0) }
            return (entry.path, entry.path == "/commands/5/figures/6/figure.json" ? modified : data)
        }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: url) }
        try MinitabWorksheetWriting.archive([], preserving: members).write(to: url)
        let restored = try WorkbookReading.openProject(url)
        let run = try XCTUnwrap(restored.runs.first { $0.minitabGraphCommand?.prefix == "commands/5" })
        XCTAssertNil(run.minitabGraphs?.first?.timeSeries)
        let written = try MinitabProjectWriting.encode(restored)
        let roundTrip = try Archive(data: written, accessMode: .read)
        var saved = Data()
        _ = try roundTrip.extract(try XCTUnwrap(roundTrip["/commands/5/figures/6/figure.json"])) { saved.append($0) }
        XCTAssertEqual(saved, modified)
    }

    func testSubsetTextKeepsUnsupportedValuesAndUsesSavedDelimiter() throws {
        let group = Data(#"""
        {"ListSeparator":",","Outputs":[{"Data":{"ClassId":403,"LiveLinkingId":"subset_info","Strings":[
          {"Value":{"ClassId":398,"Base":"Results include specified rows:","UseListDelimiter":true,"LabelOnSeparateLine":false,
           "SentenceValues":[{"Key":1,"Value":{"FormatType":0,"DecimalPlaceCt":-1,"Value":1}},
                             {"Key":1,"Value":{"FormatType":0,"DecimalPlaceCt":-1,"Value":3}}]}},
          {"Value":{"ClassId":397,"Base":"%1 rows are excluded.","MakeSubstitutions":true,
           "SentenceValues":[{"Key":1,"Value":{"FormatType":0,"DecimalPlaceCt":-1,"Value":2.5}}]}}
        ]},"Outputs":[]}]}
        """#.utf8)
        let output = try MinitabProjectOutput.decode(group)
        var budget = 100
        XCTAssertEqual(output.results(budget: &budget, linkedGraph: { _ in nil }).text,
                       ["Results include specified rows: 1, 3", "%1 rows are excluded."])
    }

    func testSelectedTimeSeriesKeepsCustomIndexAxisTitle() throws {
        let fixture = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Fixtures/TimeSeriesGapsExclude.mpx")
        try XCTSkipUnless(FileManager.default.fileExists(atPath: fixture.path), "Optional local Minitab fixture TimeSeriesGapsExclude.mpx is unavailable")
        let project = try WorkbookReading.openProject(fixture)
        let archive = try Archive(url: fixture, accessMode: .read)
        for (command, figure, expected) in [(1, 2, [1.0, 3, 5, 7, 9]), (5, 6, [2.0, 4, 6, 8, 10])] {
            let path = "commands/\(command)/figures/\(figure)/figure"
            var data = Data()
            _ = try archive.extract(try XCTUnwrap(archive["/" + path + ".json"])) { data.append($0) }
            var root = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
            var body = try XCTUnwrap(root["Figure"] as? [String: Any])
            var labels = try XCTUnwrap(body["AxisLabelStates"] as? [[String: Any]])
            let customLabel = try MinitabGraphWriting.axisLabel("Sample number", axis: 1)
            labels[0]["AxisLabel"] = customLabel["AxisLabel"]
            body["AxisLabelStates"] = labels
            root["Figure"] = body
            let document = try JSONDecoder().decode(MinitabCategoryPlotDocument.self, from: JSONSerialization.data(withJSONObject: root))
            let plot = try XCTUnwrap(document.timeSeries(path: path, command: "commands/\(command)", read: { _ in nil },
                sourceWorksheet: project.workbook.sheets.first, subtitle: nil, footnotes: []))
            XCTAssertEqual(plot.timeAxis, "Sample number")
            XCTAssertEqual(plot.values, expected)
            XCTAssertEqual(plot.sourceRows, expected.map(Int.init))
            if command == 1 { XCTAssertEqual(plot.segments, [0, 1, 2, 3, 4]) }
            let modified = try JSONSerialization.data(withJSONObject: root)
            let members = try archive.filter { $0.type == .file }.map { entry -> (String, Data) in
                var bytes = Data()
                _ = try archive.extract(entry) { bytes.append($0) }
                return (entry.path, entry.path == "/" + path + ".json" ? modified : bytes)
            }
            let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
            defer { try? FileManager.default.removeItem(at: url) }
            try MinitabWorksheetWriting.archive([], preserving: members).write(to: url)
            let reopened = try WorkbookReading.openProject(url)
            let run = try XCTUnwrap(reopened.runs.first { $0.minitabGraphCommand?.prefix == "commands/\(command)" })
            let openedPlot = try XCTUnwrap(run.minitabGraphs?.first?.timeSeries)
            XCTAssertEqual(openedPlot.timeAxis, plot.timeAxis)
            XCTAssertEqual(openedPlot.values, plot.values)
            XCTAssertEqual(openedPlot.sourceRows, plot.sourceRows)
            XCTAssertEqual(openedPlot.segments, plot.segments)
            XCTAssertEqual(openedPlot.axes, plot.axes)
            try MinitabProjectWriting.encode(reopened).write(to: url)
            let roundTrip = try WorkbookReading.openProject(url)
            XCTAssertEqual(roundTrip.runs.first { $0.minitabGraphCommand?.prefix == "commands/\(command)" }?.minitabGraphs?.first?.timeSeries, openedPlot)
            var explicitLabels = labels
            let indexLabel = try MinitabGraphWriting.axisLabel("Index", axis: 1)
            explicitLabels[0]["AxisLabel"] = indexLabel["AxisLabel"]
            explicitLabels[0]["AxisLabels"] = [[String: Any]]()
            body["AxisLabelStates"] = explicitLabels
            root["Figure"] = body
            let explicit = try JSONDecoder().decode(MinitabCategoryPlotDocument.self, from: JSONSerialization.data(withJSONObject: root))
            let explicitPlot = try XCTUnwrap(explicit.timeSeries(path: path, command: "commands/\(command)", read: { _ in nil },
                sourceWorksheet: project.workbook.sheets.first, subtitle: nil, footnotes: []))
            XCTAssertEqual(explicitPlot.timeAxis, "Index")
            XCTAssertEqual(explicitPlot.values, expected)
            XCTAssertEqual(explicitPlot.segments, plot.segments)
            let dateLabel = try MinitabGraphWriting.axisLabel("Day", axis: 1)
            labels[0]["AxisLabels"] = [try XCTUnwrap(dateLabel["AxisLabel"])]
            body["AxisLabelStates"] = labels
            root["Figure"] = body
            let dated = try JSONDecoder().decode(MinitabCategoryPlotDocument.self, from: JSONSerialization.data(withJSONObject: root))
            XCTAssertNil(dated.timeSeries(path: path, command: "commands/\(command)", read: { _ in nil },
                sourceWorksheet: project.workbook.sheets.first, subtitle: nil, footnotes: []))
            labels[0]["AxisLabel"] = indexLabel["AxisLabel"]
            body["AxisLabelStates"] = labels
            root["Figure"] = body
            let misleading = try JSONDecoder().decode(MinitabCategoryPlotDocument.self, from: JSONSerialization.data(withJSONObject: root))
            XCTAssertNil(misleading.timeSeries(path: path, command: "commands/\(command)", read: { _ in nil },
                sourceWorksheet: project.workbook.sheets.first, subtitle: nil, footnotes: []))
        }
    }

    func testImportsMinitabTimeSeriesWithGaps() throws {
        let fixture = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Fixtures/TimeSeriesGapsExclude.mpx")
        try XCTSkipUnless(FileManager.default.fileExists(atPath: fixture.path), "Optional local Minitab fixture TimeSeriesGapsExclude.mpx is unavailable")
        let project = try WorkbookReading.openProject(fixture)
        let plots = project.runs.flatMap { $0.minitabGraphs ?? [] }.compactMap(\.timeSeries)
        XCTAssertEqual(plots.count, 3)
        let included = try XCTUnwrap(plots.first { $0.values == [1, 3, 5, 7, 9] })
        XCTAssertEqual(included.positions, [1, 3, 5, 7, 9])
        XCTAssertEqual(included.sourceRows, [1, 3, 5, 7, 9])
        XCTAssertEqual(included.segments, [0, 1, 2, 3, 4])
        let excluded = try XCTUnwrap(plots.first { $0.positions == [2, 4, 6, 8, 10] })
        XCTAssertEqual(excluded.values, [2, 4, 6, 8, 10])
        XCTAssertEqual(excluded.sourceRows, [2, 4, 6, 8, 10])
        XCTAssertEqual(excluded.segments, [0, 1, 2, 3, 4])
        let axes = try XCTUnwrap(excluded.axes)
        XCTAssertEqual(axes.ticks, Array(2...10).map(Double.init))
        XCTAssertEqual(axes.yTicks, Array(1...10).map(Double.init))
        XCTAssertEqual(axes.xMin, 1.8, accuracy: 1e-12)
        XCTAssertEqual(axes.xMax, 10.2, accuracy: 1e-12)
        XCTAssertEqual(axes.yMin, 0.84, accuracy: 1e-12)
        XCTAssertEqual(axes.yMax, 10.48, accuracy: 1e-12)
        XCTAssertEqual(try SigmaProject.decode(project.encode()), project)

        let changedFixture = fixture.deletingLastPathComponent().appendingPathComponent("TimeSeriesGapsChanged.mpx")
        try XCTSkipUnless(FileManager.default.fileExists(atPath: changedFixture.path), "Optional local Minitab fixture TimeSeriesGapsChanged.mpx is unavailable")
        let changed = try WorkbookReading.openProject(changedFixture)
        let historical = try XCTUnwrap(changed.runs.flatMap { $0.minitabGraphs ?? [] }.compactMap(\.timeSeries)
            .first { $0.positions == [2, 4, 6, 8, 10] })
        XCTAssertEqual(changed.workbook.sheets.first?.columns.first?.values[1].number, 99)
        XCTAssertEqual(historical.values, [2, 4, 6, 8, 10])
        XCTAssertNil(historical.sourceRows)
        let roundTrip = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: roundTrip) }
        try MinitabProjectWriting.encode(changed).write(to: roundTrip)
        let saved = try WorkbookReading.openProject(roundTrip)
        let savedHistorical = try XCTUnwrap(saved.runs.flatMap { $0.minitabGraphs ?? [] }.compactMap(\.timeSeries)
            .first { $0.positions == [2, 4, 6, 8, 10] })
        XCTAssertEqual(savedHistorical.values, historical.values)
        XCTAssertEqual(savedHistorical.axes, historical.axes)
        XCTAssertNil(savedHistorical.sourceRows)

        // Keep the Minitab figure structure but exercise both adjacent and separated rows.
        let archive = try Archive(url: fixture, accessMode: .read)
        var figure = Data()
        _ = try archive.extract(try XCTUnwrap(archive["/commands/1/figures/2/figure.json"])) { figure.append($0) }
        var root = try XCTUnwrap(JSONSerialization.jsonObject(with: figure) as? [String: Any])
        var body = try XCTUnwrap(root["Figure"] as? [String: Any])
        var models = try XCTUnwrap(body["GraphModels"] as? [[String: Any]])
        var includedRows = try XCTUnwrap(models[0]["IncludeRows"] as? [String: Any])
        includedRows["Blocks"] = [1, 0, 0, 0, 0, 0, 0, 0, 29, 1, 0, 0, 0, 0, 0, 0]
        models[0]["IncludeRows"] = includedRows
        body["GraphModels"] = models
        var panels = try XCTUnwrap(body["Panels"] as? [[String: Any]])
        var frame = try XCTUnwrap(panels[0]["Frame"] as? [String: Any])
        for key in ["XGridLine", "YGridLine"] {
            var grid = try XCTUnwrap(frame[key] as? [String: Any])
            grid["Show"] = false
            frame[key] = grid
        }
        panels[0]["Frame"] = frame
        body["Panels"] = panels
        root["Figure"] = body
        let document = try JSONDecoder().decode(MinitabCategoryPlotDocument.self, from: JSONSerialization.data(withJSONObject: root))
        let mixed = try XCTUnwrap(document.timeSeries(path: "commands/1/figures/2/figure", command: "commands/1",
            read: { _ in nil }, sourceWorksheet: project.workbook.sheets.first, subtitle: nil, footnotes: []))
        XCTAssertEqual(mixed.values, [1, 3, 4, 5, 9])
        XCTAssertEqual(mixed.segments, [0, 1, 1, 1, 2])
        XCTAssertEqual(mixed.axes?.xGrid, false)
        XCTAssertEqual(mixed.axes?.yGrid, false)
        frame["XGridLine"] = "unknown scale data"
        panels[0]["Frame"] = frame
        body["Panels"] = panels
        root["Figure"] = body
        let unknown = try JSONDecoder().decode(MinitabCategoryPlotDocument.self, from: JSONSerialization.data(withJSONObject: root))
        let withoutScale = try XCTUnwrap(unknown.timeSeries(path: "commands/1/figures/2/figure", command: "commands/1",
            read: { _ in nil }, sourceWorksheet: project.workbook.sheets.first, subtitle: nil, footnotes: []))
        XCTAssertEqual(withoutScale.values, mixed.values)
        XCTAssertNil(withoutScale.axes)
    }

    func testPublishedStockPriceSeriesPreserveOrderAndMultipleLayout() throws {
        guard let directory = ProcessInfo.processInfo.environment["MINITAB_TSPLOT_SAMPLES"] else {
            throw XCTSkip("MINITAB_TSPLOT_SAMPLES is not set")
        }
        let book = try WorkbookReading.read(URL(fileURLWithPath: directory).appendingPathComponent("StockPrice.MWX"))
        let sheet = try XCTUnwrap(book.sheets.first)
        let run = try SessionCommands.execute("""
            TSPLOT C1-C2;
              MONTH;
              START 8;
              OVERLAY;
              TITLE 'Котировки';
              WTITLE 'StockPrice';
              GSAVE 'stocks.png'.
            TSPLOT C1 C2
            """, workbook: book, sheetID: sheet.id)
        XCTAssertNil(run.issue)
        XCTAssertEqual(run.reports.count, 2)
        XCTAssertEqual(run.reports.first?.title, "StockPrice")
        let graph = try XCTUnwrap(run.reports.first?.timeSeriesPlot)
        XCTAssertEqual(graph.options.title, "Котировки")
        XCTAssertEqual(graph.rowCount, 24)
        XCTAssertEqual(graph.options.layout, .overlay)
        XCTAssertEqual(run.reports.last?.timeSeriesPlot?.options.layout, .separate)
        XCTAssertEqual(graph.series.map(\.name), ["Company A", "Company B"])
        XCTAssertEqual(graph.series.map(\.numbers), sheet.columns.map(\.sampleNumbers))
        let crossing = Array(zip(graph.series[0].numbers, graph.series[1].numbers)).firstIndex { ($0.1 ?? 0) > ($0.0 ?? 0) }
        XCTAssertEqual(crossing, 8)
        XCTAssertEqual(graph.options.timeAxis.scale?.labels(for: 9), ["4"])
        let export = try XCTUnwrap(run.graphExports.first)
        XCTAssertEqual(export.path, "stocks.png")
        guard case .timeSeries(let exported) = export.plot else { return XCTFail("Expected TSPLOT graph export") }
        XCTAssertEqual(exported, graph)
        let project = SigmaProject(workbook: run.workbook, runs: run.reports)
        XCTAssertEqual(try SigmaProject.decode(project.encode()), project)
        XCTAssertNoThrow(try MinitabProjectWriting.validateExport(project))
        XCTAssertThrowsError(try MinitabProjectWriting.archiveContents(project, legacyGraphLinks: true))
        let separate = SigmaProject(workbook: book, runs: [try XCTUnwrap(run.reports.last)])
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: url) }
        try checkedLegacyGraphFixture(separate).write(to: url)
        let reopened = try WorkbookReading.openProject(url)
        let lines = reopened.runs.flatMap { $0.minitabGraphs ?? [] }.compactMap(\.timeSeries)
        XCTAssertEqual(lines.map(\.valueAxis), graph.series.map(\.name))
        XCTAssertEqual(lines.map(\.values), graph.series.map { $0.values.compactMap(\.number) })
        XCTAssertEqual(lines.map(\.sourceRows), [Array(1...24), Array(1...24)])
        XCTAssertEqual(lines.first?.stamps, (1...24).map(String.init))
        var options = TimeSeriesPlot.Options()
        let dates = Column(id: "C3", name: "Date", kind: .dateSerial,
                           values: (0..<24).map { .number(43101 + Double($0)) }, dateDisplay: .date)
        options.timeAxis.scale = .stamps([dates])
        options.connect = false
        let stamped = try TimeSeriesPlot.build([sheet.columns[0]], options: options).report(in: sheet)
        try checkedLegacyGraphFixture(SigmaProject(workbook: book, runs: [stamped])).write(to: url)
        let dated = try XCTUnwrap(WorkbookReading.openProject(url).runs.first?.minitabGraphs?.first?.timeSeries)
        XCTAssertEqual(dated.stamps, dates.values.map { dates.displayText(for: $0) })
        XCTAssertFalse(dated.connected)
        XCTAssertTrue(dated.symbols)
        for mark in [
            Column(id: "C3", name: "Company A", kind: .text,
                   values: (0..<24).map { .text($0.isMultiple(of: 2) ? "Смена А" : "Смена Б") }),
            Column(id: "C3", name: "Index", kind: .numeric,
                   values: (0..<24).map { .number(Double(12 - $0) * 0.25) })
        ] {
            options.timeAxis.scale = .stamps([mark])
            let run = try TimeSeriesPlot.build([sheet.columns[0]], options: options).report(in: sheet)
            try checkedLegacyGraphFixture(SigmaProject(workbook: book, runs: [run])).write(to: url)
            let imported = try XCTUnwrap(WorkbookReading.openProject(url).runs.first?.minitabGraphs?.first?.timeSeries)
            XCTAssertEqual(imported.timeAxis, mark.name)
            XCTAssertEqual(imported.stamps, mark.values.map { mark.displayText(for: $0) })
            XCTAssertEqual(imported.values, lines.first?.values)
        }
        let shift = Column(id: "C4", name: "Смена", kind: .text, values: Array(repeating: .text("Ночь"), count: 24))
        for stamps in [[shift, dates], [dates, sheet.columns[1], shift]] {
            options.timeAxis.scale = .stamps(stamps)
            let run = try TimeSeriesPlot.build([sheet.columns[0]], options: options).report(in: sheet)
            try checkedLegacyGraphFixture(SigmaProject(workbook: book, runs: [run])).write(to: url)
            let restored = try WorkbookReading.openProject(url)
            let imported = try XCTUnwrap(restored.runs.first?.minitabGraphs?.first?.timeSeries)
            let command = try XCTUnwrap(restored.runs.first?.minitabGraphCommand)
            let member = try XCTUnwrap(command.members.first { $0.key.hasSuffix("/graph.json") })
            let payload = try XCTUnwrap(JSONSerialization.jsonObject(with: member.value) as? [String: Any])
            let links = try XCTUnwrap(payload["CmndsToGraphsheets"] as? [[String: Any]])
            let graphKey = try XCTUnwrap(links.last?["Key"] as? [String: Any])
            let mini = try XCTUnwrap(graphKey["MiniCmnd"] as? [String: Any])
            XCTAssertEqual(mini["CompleteCmnd"] as? String, "TSPLOT C1;\n")
            let clauses = try XCTUnwrap(mini["SubCmnds"] as? [[String: Any]])
            XCTAssertEqual(clauses.first?["CompleteCmnd"] as? String, "SYMBOL;\n")
            let arguments = try XCTUnwrap(clauses.last)
            XCTAssertEqual(arguments["CompleteCmnd"] as? String, "STAMP " + stamps.map(\.id).joined(separator: " ") + ".\n")
            XCTAssertEqual((arguments["InputArgs"] as? [[String: Any]])?.count, stamps.count)
            XCTAssertEqual(imported.timeAxis, stamps.map(\.name).joined(separator: " · "))
            XCTAssertEqual(imported.stamps, (0..<24).map { row in
                stamps.map { $0.displayText(for: $0.values[row]) }.joined(separator: " · ")
            })
        }
        XCTAssertEqual(run.workbook, book)
    }

    func testExportedIndexCommandRecreatesStartAndIncrement() throws {
        let sheet = fixture()
        let book = Workbook(name: "Процесс", sheets: [sheet])
        let caption = String(repeating: "План ", count: 17) + "«А»"
        let run = try SessionCommands.execute("""
            TSPLOT C2;
              START -5;
              INCREMENT 3;
              AXLABEL 1 'Момент "А"';
              AXLABEL 2 "Вес, кг";
              SUBTITLE 'Смена "А"';
              FOOTNOTE "Из журнала";
              TITLE "\(caption)";
              WTITLE 'Окно "А"'.
            """, workbook: book, sheetID: sheet.id)
        let original = try XCTUnwrap(run.reports.first?.timeSeriesPlot)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: url) }
        try checkedLegacyGraphFixture(SigmaProject(workbook: book, runs: run.reports)).write(to: url)
        let restored = try WorkbookReading.openProject(url)
        let graph = try XCTUnwrap(restored.runs.first?.minitabGraphs?.first?.timeSeries)
        XCTAssertEqual(graph.timeAxis, "Момент \"А\"")
        XCTAssertEqual(graph.valueAxis, "Вес, кг")
        XCTAssertEqual(graph.subtitle, "Смена \"А\"")
        XCTAssertEqual(graph.footnote, "Из журнала")
        XCTAssertEqual(graph.stamps, (1...original.rowCount).map { String(original.options.timeAxis.index(for: $0)) })
        let saved = try XCTUnwrap(restored.runs.first?.minitabGraphCommand?.members.first { $0.key.hasSuffix("/graph.json") })
        let payload = try XCTUnwrap(JSONSerialization.jsonObject(with: saved.value) as? [String: Any])
        let links = try XCTUnwrap(payload["CmndsToGraphsheets"] as? [[String: Any]])
        let key = try XCTUnwrap(links.last?["Key"] as? [String: Any])
        let command = try XCTUnwrap(key["MiniCmnd"] as? [String: Any])
        let subcommands = try XCTUnwrap(command["SubCmnds"] as? [[String: Any]])
        let text = try XCTUnwrap(command["CompleteCmnd"] as? String) + subcommands.compactMap { $0["CompleteCmnd"] as? String }.joined()
        let replay = try SessionCommands.execute(text, workbook: restored.workbook, sheetID: restored.workbook.sheets[0].id)
        XCTAssertEqual(replay.reports.first?.timeSeriesPlot, original)
    }

    func testGroupsPanelsStampAndGapsKeepOriginalRowPositions() throws {
        let sheet = fixture()
        let book = Workbook(name: "Процесс", sheets: [sheet])
        let run = try SessionCommands.execute("""
            TSPLOT C1 C2;
              OVERLAY;
              CONNECT C3;
              SYMBOL C3;
              STAMP C4;
              PANEL C5;
              EXCLUDE;
              ROWS 2:4/2;
              GAPS;
              NOMISS;
              REFERENCE 2 12;
              AXLABEL 2 'Отсчёт'.
            """, workbook: book, sheetID: sheet.id)
        XCTAssertNil(run.issue)
        let graph = try XCTUnwrap(run.reports.first?.timeSeriesPlot)
        XCTAssertEqual(graph.rowCount, 7)
        XCTAssertEqual(graph.groupNames, ["А", "Б", "—"])
        XCTAssertEqual(graph.groupIDs, [0, 0, 1, 1, 0, 2, 0])
        XCTAssertEqual(graph.facets.map(\.title), ["X", "Y"])
        XCTAssertEqual(graph.facets.map(\.rows), [[0, 2, 4], [6]])
        XCTAssertEqual(graph.options.timeAxis.scale?.labels(for: 5), ["Д05"])
        XCTAssertEqual(graph.options.yTitle, "Отсчёт")
        XCTAssertEqual(graph.options.yReferences, [12])
        XCTAssertTrue(graph.options.connect && graph.options.symbols && graph.options.preserveGaps)
        XCTAssertNil(graph.series[0].values[2].number)
        let restored = try SigmaProject.decode(SigmaProject(workbook: book, runs: run.reports).encode())
        XCTAssertEqual(restored.runs.first?.timeSeriesPlot, graph)
    }

    func testWeekdayStrataUseColumnOrderAndSurviveMPX() throws {
        var sheet = fixture()
        let weekdays = ["Mon", "Tue", "Fri", "Mon", "Tue", "Fri", "Mon"]
        sheet.columns.append(Column(id: "C7", name: "Day of Week", kind: .text, values: weekdays.map(Cell.text)))
        let book = Workbook(name: "Baseline", sheets: [sheet])
        let execution = try SessionCommands.execute("""
            TSPLOT C2;
              PANEL C7;
              SAME 2.
            VORDER C7;
              VALUES 'Mon' 'Tue' 'Fri'.
            TSPLOT C2;
              PANEL C7;
              SAME 2.
            TSPLOT C2;
              GROUP C7.
            """, workbook: book, sheetID: sheet.id)
        XCTAssertNil(execution.issue)
        let plots = execution.reports.compactMap(\.timeSeriesPlot)
        XCTAssertEqual(plots.map { $0.facets.map(\.title) }, [["Fri", "Mon", "Tue"], ["Mon", "Tue", "Fri"], [""]])
        XCTAssertEqual(plots[0].facets.map(\.rows), [[2, 5], [0, 3, 6], [1, 4]])
        XCTAssertEqual(plots[1].facets.map(\.rows), [[0, 3, 6], [1, 4], [2, 5]])
        XCTAssertEqual(plots.map(\.usesOriginalIndex), [true, true, false])
        XCTAssertEqual(plots[2].groupNames, ["Mon", "Tue", "Fri"])
        XCTAssertEqual(plots[2].groupIDs, [0, 1, 2, 0, 1, 2, 0])
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: url) }
        let project = SigmaProject(workbook: execution.workbook, runs: execution.reports)
        try MinitabProjectWriting.encode(project).write(to: url)
        let reopened = try WorkbookReading.openProject(url)
        XCTAssertEqual(reopened.runs.compactMap(\.timeSeriesPlot), plots)
        XCTAssertEqual(reopened.workbook.sheets.first?.columns.last?.levelOrder, [.text("Mon"), .text("Tue"), .text("Fri")])
        XCTAssertTrue(reopened.isOutdated(reopened.runs[0]))
        XCTAssertFalse(reopened.isOutdated(reopened.runs[1]))
        XCTAssertNoThrow(try MinitabProjectWriting.encode(reopened))
    }

    func testDateValuesWhereAndDisplaySelection() throws {
        let sheet = fixture()
        let book = Workbook(name: "Процесс", sheets: [sheet])
        let run = try SessionCommands.execute("""
            TSPLOT C6;
              PROJECT;
              SYMBOL;
              INCLUDE;
              WHERE 'C2 >= 15';
              START 4;
              INCREMENT 2.
            """, workbook: book, sheetID: sheet.id)
        XCTAssertNil(run.issue)
        let graph = try XCTUnwrap(run.reports.first?.timeSeriesPlot)
        XCTAssertEqual(graph.facets.first?.rows, [3, 4, 5, 6])
        XCTAssertEqual(graph.options.timeAxis.index(for: 4), 10)
        XCTAssertTrue(graph.options.project && graph.options.symbols)
        XCTAssertFalse(graph.options.connect)
        XCTAssertEqual(graph.series.first?.dateDisplay, .date)
        XCTAssertEqual(graph.series[0].displayText(for: graph.series[0].values[3]), "2024-03-01")
    }

    func testRejectedCommandsDoNotPublishPartialGraphs() throws {
        let sheet = fixture()
        let book = Workbook(name: "Процесс", sheets: [sheet])
        for command in ["TSPLOT C3", "TSPLOT C1;\n GAPS.", "TSPLOT C1;\n INCLUDE;\n ROWS 8.",
                        "TSPLOT C1;\n STAMP C4;\n INCREMENT 2.", "TSPLOT C1;\n GSAVE 'bad.pdf'."] {
            let execution = try SessionCommands.execute(command, workbook: book, sheetID: sheet.id)
            XCTAssertNotNil(execution.issue, command)
            XCTAssertTrue(execution.reports.isEmpty && execution.graphExports.isEmpty, command)
            XCTAssertEqual(execution.workbook, book, command)
        }
    }

    private func fixture() -> Worksheet {
        let dates = (27...29).map { "2024-02-\($0)" } + (1...4).map { "2024-03-0\($0)" }
        return Worksheet(id: 1, name: "Испытание", rowCount: 7, columns: [
            Column(id: "C1", name: "Датчик A", kind: .numeric, values: [.number(10), .number(11), .missing, .number(16), .number(18), .number(19), .number(21)]),
            Column(id: "C2", name: "Датчик B", kind: .numeric, values: [8, 9, 13, 15, 18, 21, 25].map(Cell.number)),
            Column(id: "C3", name: "Стадия", kind: .text, values: [.text("А"), .text("А"), .text("Б"), .text("Б"), .text("А"), .missing, .text("А")]),
            Column(id: "C4", name: "Метки", kind: .text, values: (1...7).map { .text(String(format: "Д%02d", $0)) }),
            Column(id: "C5", name: "Площадка", kind: .text, values: ["X", "X", "X", "Y", "X", "X", "Y"].map(Cell.text)),
            Column(id: "C6", name: "Дата", kind: .dateSerial, values: dates.map { WorksheetDates.parse($0).map(Cell.number) ?? .missing }, dateDisplay: .date)
        ])
    }
}
