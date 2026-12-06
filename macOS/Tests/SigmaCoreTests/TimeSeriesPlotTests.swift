import XCTest
@testable import SigmaCore

final class TimeSeriesPlotTests: XCTestCase {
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
        XCTAssertThrowsError(try MinitabProjectWriting.validateExport(project))
        let separate = SigmaProject(workbook: book, runs: [try XCTUnwrap(run.reports.last)])
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: url) }
        try MinitabProjectWriting.encode(separate).write(to: url)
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
        try MinitabProjectWriting.encode(SigmaProject(workbook: book, runs: [stamped])).write(to: url)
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
            try MinitabProjectWriting.encode(SigmaProject(workbook: book, runs: [run])).write(to: url)
            let imported = try XCTUnwrap(WorkbookReading.openProject(url).runs.first?.minitabGraphs?.first?.timeSeries)
            XCTAssertEqual(imported.timeAxis, mark.name)
            XCTAssertEqual(imported.stamps, mark.values.map { mark.displayText(for: $0) })
            XCTAssertEqual(imported.values, lines.first?.values)
        }
        let shift = Column(id: "C4", name: "Смена", kind: .text, values: Array(repeating: .text("Ночь"), count: 24))
        for stamps in [[shift, dates], [dates, sheet.columns[1], shift]] {
            options.timeAxis.scale = .stamps(stamps)
            let run = try TimeSeriesPlot.build([sheet.columns[0]], options: options).report(in: sheet)
            try MinitabProjectWriting.encode(SigmaProject(workbook: book, runs: [run])).write(to: url)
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
        try MinitabProjectWriting.encode(SigmaProject(workbook: book, runs: run.reports)).write(to: url)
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
