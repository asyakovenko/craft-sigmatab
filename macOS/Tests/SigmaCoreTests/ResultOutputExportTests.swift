import Foundation
import XCTest
import ZIPFoundation
@testable import SigmaCore

final class ResultOutputExportTests: XCTestCase {
    func testNoteExportKeepsLiteralTextAndRejectsExtraContent() throws {
        let text = "Партия <A> & B #1; {тест}"
        var note = AnalysisRun(title: "Примечание", worksheet: "Лист", inputs: [], metrics: [])
        note.minitabOutputText = [text]
        let parts = try ResultOutputExport.prepare(note, source: .removed)
        XCTAssertEqual(parts, [.text("Лист"), .text("Исходный лист удалён"), .text("Примечание"), .text(text)])
        note.minitabCommandLines = ["DESCRIBE C1"]
        XCTAssertThrowsError(try ResultOutputExport.prepare(note, source: .current))
    }

    func testExecTraceExportsOnlySelectedLinesAfterProjectRoundTrip() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let lines = ["NOTE Пример <A> & B {1}", "PRINT C1. # hidden", "NOECHO."]
        try (["ECHO."] + lines + ["NOTE Other"]).joined(separator: "\n").write(
            to: root.appendingPathComponent("Test.MTB"), atomically: false, encoding: .utf8)
        let book = try DelimitedWorkbook.read(Data("X\n1".utf8), name: "Test")
        let result = try SessionCommands.execute("EXECUTE 'Test'.", workbook: book, sheetID: 0, execDirectory: root)
        XCTAssertNil(result.issue)
        let project = SigmaProject(workbook: result.workbook, runs: result.reports)
        let reopened = try SigmaProject.decode(project.encode())
        var trace = try XCTUnwrap(reopened.runs.last)
        let parts = try ResultOutputExport.prepare(trace, source: .current)
        XCTAssertEqual(parts, [.text(trace.worksheet), .text("Выполнение Exec — Test.MTB")] + lines.map(ResultOutputExport.Part.text))
        trace.minitabCommandLines = ["DESCRIBE C1"]
        XCTAssertThrowsError(try ResultOutputExport.prepare(trace, source: .current))
    }

    func testTwoVariancesExportsCompleteResultsAfterProjectRoundTrip() throws {
        guard let folder = ProcessInfo.processInfo.environment["MINITAB_TWO_VARIANCES_SAMPLES"] else {
            throw XCTSkip("MINITAB_TWO_VARIANCES_SAMPLES is not set")
        }
        let book = try WorkbookReading.read(URL(fileURLWithPath: folder).appendingPathComponent("HospitalComparison.MWX"))
        let sheetID = try XCTUnwrap(book.sheets.first).id
        let commands = [
            "TWOVARIANCES 'Rating' 'Hospital';\nSTACKED;\nSTDEV.",
            "TWOVARIANCES 'Rating' 'Hospital';\nSTACKED;\nSTDEV;\nNODEFAULT;\nGINTERVAL;\nGHISTOGRAM;\nGINDPLOT.",
            "TWOVARIANCES 'Rating' 'Hospital';\nSTACKED;\nUSEF;\nNODEFAULT;\nGINTERVAL.",
            "TWOVARIANCES 'Rating' 'Hospital';\nSTACKED;\nNODEFAULT;\nGHISTOGRAM.",
            "TWOVARIANCES 8 5 12 1;\nVTEST 4;\nALTERNATIVE 1;\nNODEFAULT;\nGINTERVAL.",
            "TWOVARIANCES 8 5 12 1;\nVTEST 4;\nCONFIDENCE 90;\nALTERNATIVE 1;\nNODEFAULT;\nTMETHOD;\nTCONFIDENCE;\nSNAMES 'First' 'Second'.",
            "TWOVARIANCES 8 5 12 1;\nNODEFAULT;\nTSTATISTICS.",
            "TWOVARIANCES 8 5 12 1;\nNODEFAULT."
        ]
        for command in commands {
            let output = try SessionCommands.execute(command, workbook: book, sheetID: sheetID)
            XCTAssertNil(output.issue, command)
            let run = try XCTUnwrap(output.reports.first)
            var changed = output.workbook
            try changed.sheets[0].editCell(row: 0, columnID: "C1", text: "82")
            let project = SigmaProject(workbook: changed, runs: [run])
            XCTAssertTrue(project.isOutdated(run))
            let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
            defer { try? FileManager.default.removeItem(at: file) }
            try MinitabProjectWriting.encode(project).write(to: file)
            let reopened = try WorkbookReading.openProject(file)
            let restored = try XCTUnwrap(reopened.runs.first)
            XCTAssertEqual(restored.title, run.title, command)
            XCTAssertEqual(restored.inputs, run.inputs, command)
            XCTAssertTrue(reopened.isOutdated(restored), command)
            let changedGraph = restored.minitabGraphs?.contains {
                $0.marginalHistogram == true || $0.timeSeries != nil || $0.individualValuePlots?.isEmpty == false
            } == true
            var items = [run, try XCTUnwrap(SigmaProject.decode(project.encode()).runs.first), restored]
            if changedGraph {
                XCTAssertThrowsError(try MinitabProjectWriting.encode(reopened), command)
            } else {
                try MinitabProjectWriting.encode(reopened).write(to: file)
                let twice = try WorkbookReading.openProject(file)
                let again = try XCTUnwrap(twice.runs.first)
                XCTAssertEqual(again.title, run.title, command)
                XCTAssertEqual(again.inputs, run.inputs, command)
                XCTAssertTrue(twice.isOutdated(again), command)
                items.append(again)
            }
            for item in items {
                let parts = try ResultOutputExport.prepare(item, source: .changed)
                XCTAssertTrue(parts.contains(.text("Данные изменились после этого расчёта")), command)
                let expected = (item.minitabTables ?? []).filter { !TwoVarianceSummary.isPlotTable($0) }
                XCTAssertEqual(parts.compactMap { if case .table(let table) = $0 { table } else { nil } }, expected, command)
                if command.contains("GINTERVAL") {
                    XCTAssertEqual(parts.filter { if case .twoVarianceSummary = $0 { true } else { false } }.count, 1)
                    let categories = command.contains("GINDPLOT") ? 2 : (command.contains("'Rating'") ? 1 : 0)
                    XCTAssertEqual(parts.filter { if case .categoryGraph = $0 { true } else { false } }.count, categories)
                    XCTAssertEqual(parts.filter { if case .histogramGraph = $0 { true } else { false } }.count, command.contains("GHISTOGRAM") ? 1 : 0)
                    XCTAssertNotNil(ResultOutputExport.reportFigure(item))
                }
                if command.contains("GHISTOGRAM"), !command.contains("GINTERVAL") {
                    XCTAssertEqual(parts.filter { if case .histogramGraph = $0 { true } else { false } }.count, 1)
                }
            }
            if command.contains("GINDPLOT") {
                var modified = restored
                var graphs = try XCTUnwrap(modified.minitabGraphs)
                let index = try XCTUnwrap(graphs.firstIndex { $0.title == "Доверительные интервалы отношения" })
                var plots = try XCTUnwrap(graphs[index].individualValuePlots)
                plots[0].connectsMeans = true
                graphs[index].individualValuePlots = plots
                modified.minitabGraphs = graphs
                let parts = try ResultOutputExport.prepare(modified, source: .current)
                XCTAssertEqual(parts.filter { if case .categoryGraph = $0 { true } else { false } }.count, 3)
                var report = project
                report.reports = [.init(title: "Summary", items: [.init(.output(runID: run.id, selection: .figure, caption: "Intervals"))])]
                let savedReport = try SigmaProject.decode(report.encode())
                XCTAssertEqual(savedReport.reports, report.reports)
                XCTAssertNotNil(ResultOutputExport.reportFigure(try XCTUnwrap(savedReport.runs.first)))
                XCTAssertThrowsError(try MinitabProjectWriting.encode(report))
            }
            if command.contains("GINTERVAL") {
                var malformed = run
                let index = try XCTUnwrap(malformed.minitabTables?.firstIndex(where: TwoVarianceSummary.isPlotTable))
                let table = try XCTUnwrap(malformed.minitabTables?[index])
                var rows = table.rows
                rows[0][2] = .text("invalid bound")
                malformed.minitabTables?[index] = .init(section: table.section, title: table.title, headers: table.headers, rows: rows)
                XCTAssertThrowsError(try ResultOutputExport.prepare(malformed, source: .current))
            }
            var damaged = run
            damaged.minitabTables = (run.minitabTables ?? []) + [.init(section: "Unknown", title: "Extra", headers: ["X"], rows: [[.number(1)]])]
            XCTAssertThrowsError(try ResultOutputExport.prepare(damaged, source: .current))
            let settings = try XCTUnwrap(TwoVariances.exportSettings(run))
            XCTAssertNil(TwoVariances.savedDetails(in: (run.minitabTables ?? []) + [settings, settings]))
        }
    }
    func testOneVarianceExportsCompleteResultsAfterProjectRoundTrip() throws {
        let book = try DelimitedWorkbook.read(Data("A,B\n1,2\n2,5\n3,7\n4,9\n5,11\n6,13\n".utf8), name: "Variance")
        for command in ["ONEV C1 C2;\nSTEST 1.", "ONEV 50 0.9;\nSTDEV;\nVTEST 1;\nALTERNATIVE 1;\nCONFIDENCE 90.", "ONEV C1."] {
            let output = try SessionCommands.execute(command, workbook: book, sheetID: 0)
            XCTAssertNil(output.issue, command)
            let run = try XCTUnwrap(output.reports.first)
            var changed = output.workbook
            try changed.sheets[0].editCell(row: 0, columnID: "C1", text: "20")
            let project = SigmaProject(workbook: changed, runs: [run])
            XCTAssertTrue(project.isOutdated(run))
            let restored = try XCTUnwrap(SigmaProject.decode(project.encode()).runs.first)
            let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
            defer { try? FileManager.default.removeItem(at: file) }
            try MinitabProjectWriting.encode(project).write(to: file)
            let mpx = try WorkbookReading.openProject(file)
            let fromMPX = try XCTUnwrap(mpx.runs.first)
            XCTAssertEqual(fromMPX.title, run.title)
            XCTAssertEqual(fromMPX.parameters, run.parameters)
            XCTAssertEqual(fromMPX.inputs, run.inputs)
            XCTAssertTrue(mpx.isOutdated(fromMPX))
            try MinitabProjectWriting.encode(mpx).write(to: file)
            let twice = try WorkbookReading.openProject(file)
            XCTAssertEqual(twice.runs.first?.title, run.title)
            XCTAssertEqual(twice.runs.first?.parameters, run.parameters)
            XCTAssertTrue(twice.isOutdated(try XCTUnwrap(twice.runs.first)))
            for item in [run, restored, fromMPX] {
                let parts = try ResultOutputExport.prepare(item, source: .changed)
                XCTAssertTrue(parts.contains(.text("Данные изменились после этого расчёта")))
                XCTAssertEqual(parts.compactMap { if case .table(let table) = $0 { table } else { nil } }, item.minitabTables)
            }
            var damaged = run
            damaged.minitabTables?.append(.init(section: "Unknown", title: "Extra", headers: ["X"], rows: [[.number(1)]]))
            XCTAssertThrowsError(try ResultOutputExport.prepare(damaged, source: .current))
            let intervals = try XCTUnwrap(run.minitabTables?[1])
            damaged = run
            damaged.minitabTables?[1] = .init(section: intervals.section, title: intervals.title,
                                               headers: intervals.headers, rows: Array(intervals.rows.dropLast()))
            XCTAssertThrowsError(try ResultOutputExport.prepare(damaged, source: .current))
            let settings = try XCTUnwrap(OneVariance.exportSettings(run))
            let tables = try XCTUnwrap(run.minitabTables)
            XCTAssertNil(OneVariance.savedDetails(in: tables + [settings, settings]))
            let bad = MinitabProjectTable(section: settings.section, title: settings.title,
                                          headers: settings.headers, rows: [[.number(1)]])
            XCTAssertNil(OneVariance.savedDetails(in: tables + [bad]))
        }
    }
    func testTwoProportionsExportsCompleteResultsAfterProjectRoundTrip() throws {
        let book = try DelimitedWorkbook.read(Data("A,B\nFail,Pass\nPass,Fail\nPass,Fail\n".utf8), name: "Proportions")
        for command in ["PTWO 802 725 712 573.", "PTWO C1 C2;\nALTERNATIVE -1;\nPOOLED.", "PTWO 20 3 25 9;\nTEST 0.1."] {
            let result = try SessionCommands.execute(command, workbook: book, sheetID: 0)
            XCTAssertNil(result.issue, command)
            let run = try XCTUnwrap(result.reports.first)
            let project = SigmaProject(workbook: result.workbook, runs: [run])
            let restored = try XCTUnwrap(SigmaProject.decode(project.encode()).runs.first)
            let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
            defer { try? FileManager.default.removeItem(at: file) }
            try MinitabProjectWriting.encode(project).write(to: file)
            let fromMPX = try XCTUnwrap(WorkbookReading.openProject(file).runs.first)
            XCTAssertEqual(fromMPX.parameters, run.parameters)
            XCTAssertEqual(fromMPX.inputs, run.inputs)
            for item in [run, restored, fromMPX] {
                let parts = try ResultOutputExport.prepare(item, source: .changed)
                XCTAssertTrue(parts.contains(.text("Данные изменились после этого расчёта")))
                XCTAssertEqual(parts.compactMap { if case .table(let table) = $0 { table } else { nil } }, item.minitabTables)
            }
            var damaged = run
            damaged.minitabTables?.append(.init(section: "Unknown", title: "Extra", headers: ["X"], rows: [[.number(1)]]))
            XCTAssertThrowsError(try ResultOutputExport.prepare(damaged, source: .current))
            let table = try XCTUnwrap(run.minitabTables?.first)
            var rows = table.rows
            rows[0][2] = .text("not a count")
            damaged = run
            damaged.minitabTables?[0] = .init(section: table.section, title: table.title, headers: table.headers, rows: rows)
            XCTAssertThrowsError(try ResultOutputExport.prepare(damaged, source: .current))
            let settings = try XCTUnwrap(TwoProportions.exportSettings(run))
            let tables = try XCTUnwrap(run.minitabTables)
            XCTAssertNil(TwoProportions.savedDetails(in: tables + [settings, settings]))
            let badSettings = MinitabProjectTable(section: settings.section, title: settings.title,
                                                   headers: settings.headers, rows: [[.number(42)]])
            XCTAssertNil(TwoProportions.savedDetails(in: tables + [badSettings]))
        }
    }
    func testOneProportionExportsCompleteResultsAfterProjectRoundTrip() throws {
        let book = try DelimitedWorkbook.read(Data("A,B\nFail,Pass\nPass,Fail\nPass,Fail\n".utf8), name: "Proportions")
        for command in ["PONE 1000 87;\nTEST 0.065.", "PONE C1 C2;\nEVENT \"Fail\";\nTEST 0.5;\nALTERNATIVE -1.", "PONE 10 0;\nCPEARSON."] {
            let result = try SessionCommands.execute(command, workbook: book, sheetID: 0)
            XCTAssertNil(result.issue, command)
            let run = try XCTUnwrap(result.reports.first)
            let project = SigmaProject(workbook: result.workbook, runs: [run])
            let restored = try XCTUnwrap(SigmaProject.decode(project.encode()).runs.first)
            let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
            defer { try? FileManager.default.removeItem(at: file) }
            try MinitabProjectWriting.encode(project).write(to: file)
            let fromMPX = try XCTUnwrap(WorkbookReading.openProject(file).runs.first)
            XCTAssertEqual(fromMPX.parameters, run.parameters)
            XCTAssertEqual(fromMPX.inputs, run.inputs)
            for item in [run, restored, fromMPX] {
                let parts = try ResultOutputExport.prepare(item, source: .changed)
                XCTAssertTrue(parts.contains(.text("Данные изменились после этого расчёта")))
                XCTAssertEqual(parts.compactMap { if case .table(let table) = $0 { table } else { nil } }, item.minitabTables)
            }
            var damaged = run
            damaged.minitabTables?.append(.init(section: "Unknown", title: "Extra", headers: ["X"], rows: [[.number(1)]]))
            XCTAssertThrowsError(try ResultOutputExport.prepare(damaged, source: .current))
            let table = try XCTUnwrap(run.minitabTables?.first)
            var rows = table.rows
            rows[0][2] = .text("not a count")
            damaged = run
            damaged.minitabTables?[0] = .init(section: table.section, title: table.title, headers: table.headers, rows: rows)
            XCTAssertThrowsError(try ResultOutputExport.prepare(damaged, source: .current))
        }
    }
    func testReportFigureKeepsBinnedScatterPanelsAndRejectsLossyMPX() throws {
        let book = try DelimitedWorkbook.read(Data("X,Y,Color,Group\n1,2,3,A\n10,4,6,A\n100,6,9,B\n10,8,12,B\n".utf8), name: "Bins")
        let result = try SessionCommands.execute("NPLOT C2*C1;\nBINNED;\nMEAN C3;\nMULTIPLE C4.", workbook: book, sheetID: 0)
        XCTAssertNil(result.issue)
        let run = try XCTUnwrap(result.reports.first)
        guard case .binnedScatter(let tables) = ResultOutputExport.reportFigure(run) else { return XCTFail("Binned figure unavailable") }
        XCTAssertEqual(BinnedScatterPlot.plots(in: tables).count, 2)
        var project = SigmaProject(workbook: result.workbook, runs: [run])
        project.reports = [.init(title: "Bins", items: [.init(.output(runID: run.id, selection: .figure, caption: "Caption"))])]
        let restored = try SigmaProject.decode(project.encode())
        XCTAssertEqual(restored.reports, project.reports)
        XCTAssertNotNil(ResultOutputExport.reportFigure(try XCTUnwrap(restored.runs.first)))
        XCTAssertThrowsError(try MinitabProjectWriting.encode(project))
        var damaged = run
        damaged.minitabTables?.append(.init(section: "Unknown", title: nil, headers: ["X"], rows: [[.number(1)]]))
        XCTAssertNil(ResultOutputExport.reportFigure(damaged))
    }

    func testReportFigureKeepsECDFAndMarginalInSigmaProject() throws {
        let book = try DelimitedWorkbook.read(Data("X,Y,Group\n1,4,A\n2,5,A\n3,6,B\n4,7,B\n".utf8), name: "Figures")
        for command in ["ECDF C1.", "ECDF C1 C2;\nPANEL.", "ECDF C1 C2;\nPANEL;\nPANEL C3;\nRC 2 2.", "MARGPLOT C2 * C1."] {
            let result = try SessionCommands.execute(command, workbook: book, sheetID: 0)
            XCTAssertNil(result.issue, command)
            let run = try XCTUnwrap(result.reports.first, command)
            XCTAssertNotNil(ResultOutputExport.reportFigure(run), command)
            var damaged = run
            damaged.minitabTables?.append(.init(section: "Unknown", title: nil, headers: ["X"], rows: [[.number(1)]]))
            XCTAssertNil(ResultOutputExport.reportFigure(damaged), command)
            var project = SigmaProject(workbook: result.workbook, runs: [run])
            project.reports = [.init(title: "Figures", items: [.init(.output(runID: run.id, selection: .figure, caption: "Caption"))])]
            let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".sigmatab")
            defer { if FileManager.default.fileExists(atPath: file.path) { try? FileManager.default.removeItem(at: file) } }
            try project.encode().write(to: file, options: .atomic)
            let reopened = try WorkbookReading.openProject(file)
            XCTAssertEqual(reopened.reports, project.reports, command)
            XCTAssertNotNil(ResultOutputExport.reportFigure(try XCTUnwrap(reopened.runs.first)), command)
            XCTAssertThrowsError(try MinitabProjectWriting.validateExport(project), command)
            XCTAssertThrowsError(try MinitabProjectWriting.encode(project), command)
            XCTAssertEqual(project.reports, reopened.reports, command)
        }
        let tally = try SessionCommands.execute("TALLY C1.", workbook: book, sheetID: 0)
        XCTAssertNil(ResultOutputExport.reportFigure(try XCTUnwrap(tally.reports.first)))
    }

    func testReportKeepsSelectedGraphAndTableInMPX() throws {
        let book = try DelimitedWorkbook.read(Data("Value,Group\n1,A\n2,A\n3,A\n4,B\n5,B\n6,B\n".utf8), name: "Report graph")
        let result = try SessionCommands.execute("BOXPLOT C1 * C2;\nMEAN;\nCMEAN.", workbook: book, sheetID: 0)
        XCTAssertNil(result.issue)
        let run = try XCTUnwrap(result.reports.first)
        XCTAssertFalse(try XCTUnwrap(run.minitabGraphs).isEmpty)
        XCTAssertFalse(try XCTUnwrap(run.minitabTables).isEmpty)
        var project = SigmaProject(workbook: result.workbook, runs: [run])
        project.reports = [.init(title: "Report", items: [
            .init(.analysis(runID: run.id, caption: "All")),
            .init(.output(runID: run.id, selection: .graph(0), caption: "Graph")),
            .init(.output(runID: run.id, selection: .table(0), caption: "Table"))
        ])]
        XCTAssertEqual(try SigmaProject.decode(project.encode()).reports, project.reports)
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { if FileManager.default.fileExists(atPath: file.path) { try? FileManager.default.removeItem(at: file) } }
        let data = try MinitabProjectWriting.encode(project)
        try data.write(to: file)
        let restored = try WorkbookReading.openProject(file)
        XCTAssertEqual(restored.reports, project.reports)
        XCTAssertEqual(restored.runs.first?.minitabGraphs, run.minitabGraphs)
        let second = try MinitabProjectWriting.encode(restored)
        try second.write(to: file)
        XCTAssertEqual(try WorkbookReading.openProject(file).reports, project.reports)
    }

    func testReportKeepsSelectedAndWholeMultiTableAnalysisInMPX() throws {
        let book = try DelimitedWorkbook.read(Data("A,B\n1,4\n1,5\n2,5\n".utf8), name: "Report")
        let result = try SessionCommands.execute("TALLY C1 C2.", workbook: book, sheetID: 0)
        XCTAssertNil(result.issue)
        let run = try XCTUnwrap(result.reports.first)
        XCTAssertEqual(run.minitabTables?.count, 2)
        var project = SigmaProject(workbook: result.workbook, runs: [run])
        project.reports = [.init(title: "Report", items: [
            .init(.analysis(runID: run.id, caption: "All")),
            .init(.output(runID: run.id, selection: .table(1), caption: "Second"))
        ])]
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: file) }
        try MinitabProjectWriting.encode(project).write(to: file)
        XCTAssertEqual(try WorkbookReading.openProject(file).reports, project.reports)
    }

    func testReportPreservesSingleSelectedTableAndWholeAnalysisInMPX() throws {
        let book = try DelimitedWorkbook.read(Data("X\n1\n1\n2\n".utf8), name: "Report")
        let result = try SessionCommands.execute("TALLY C1.", workbook: book, sheetID: 0)
        XCTAssertNil(result.issue)
        let run = try XCTUnwrap(result.reports.first)
        XCTAssertEqual(run.minitabTables?.count, 1)
        var project = SigmaProject(workbook: result.workbook, runs: [run])
        project.reports = [.init(title: "Report", items: [
            .init(.analysis(runID: run.id, caption: "All")),
            .init(.output(runID: run.id, selection: .table(0), caption: "Selected"))
        ])]
        XCTAssertEqual(try SigmaProject.decode(project.encode()).reports, project.reports)
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: file) }
        let archiveData = try MinitabProjectWriting.encode(project)
        try archiveData.write(to: file)
        let reopened = try WorkbookReading.openProject(file)
        XCTAssertEqual(reopened.reports, project.reports)
        try MinitabProjectWriting.encode(reopened).write(to: file)
        XCTAssertEqual(try WorkbookReading.openProject(file).reports, project.reports)

        func withMarker(_ marker: [String: [String]]?) throws -> Data {
            let source = try Archive(data: archiveData, accessMode: .read)
            let copy = try Archive(accessMode: .create)
            var changed = false
            for entry in source where entry.type == .file {
                var data = Data()
                _ = try source.extract(entry) { data.append($0) }
                if entry.path.hasSuffix("project_metadata_20.json") {
                    var root = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
                    var extra = try XCTUnwrap(root["ExtraInformation"] as? [String: Any])
                    extra["CraftSigmaTab.ReportSingleSelections"] = marker
                    root["ExtraInformation"] = extra
                    data = try JSONSerialization.data(withJSONObject: root)
                    changed = true
                }
                let bytes = data
                try copy.addEntry(with: entry.path, type: .file, uncompressedSize: Int64(bytes.count)) { offset, count in
                    bytes.subdata(in: Int(offset)..<Int(offset) + count)
                }
            }
            XCTAssertTrue(changed)
            return try XCTUnwrap(copy.data)
        }
        try withMarker(nil).write(to: file)
        let legacy = try WorkbookReading.openProject(file)
        guard case .analysis = legacy.reports.first?.items.last?.content else {
            return XCTFail("Legacy reports must retain the original interpretation")
        }
        let badMarker = [project.reports[0].id.uuidString.lowercased(): [UUID().uuidString.lowercased()]]
        try withMarker(badMarker).write(to: file)
        let damaged = try WorkbookReading.openProject(file)
        XCTAssertTrue(damaged.reports.isEmpty)
        XCTAssertTrue(damaged.workbook.unhandled.contains(Workbook.unsupportedReports))
        XCTAssertThrowsError(try MinitabProjectWriting.encode(damaged))
    }

    func testHistogramExportsGroupsMetricsAndNativeProject() throws {
        let book = try DelimitedWorkbook.read(Data("Value,Group\n0,A\n1,A\n2,B\n3,B\n".utf8), name: "Data")
        let result = try SessionCommands.execute("HIST C1;\nCUTPOINT 0 2 4;\nSEPARATE C2.", workbook: book, sheetID: book.sheets[0].id)
        XCTAssertNil(result.issue)
        XCTAssertEqual(result.reports.count, 2)
        for run in result.reports {
            let parts = try ResultOutputExport.prepare(run, source: .changed)
            XCTAssertTrue(parts.contains(.histogram(run.histogram)))
            XCTAssertTrue(parts.contains(.text("Данные изменились после этого расчёта")))
            XCTAssertFalse(parts.contains(.text("Таблицы результата")))
        }
        let sheet = book.sheets[0]
        let reports = try HistogramAnalysis.reports(in: sheet, columns: [sheet.columns[0]], includeSummary: true)
        let run = try XCTUnwrap(reports.first)
        let parts = try ResultOutputExport.prepare(run, source: .current)
        XCTAssertTrue(parts.contains(.histogram(run.histogram)))
        XCTAssertTrue(parts.contains(.metrics(run.metrics)))
        let native = try XCTUnwrap(SigmaProject.decode(SigmaProject(workbook: book, runs: reports).encode()).runs.first)
        XCTAssertEqual(native.histogram, run.histogram)
        XCTAssertTrue(try ResultOutputExport.prepare(native, source: .current).contains(.histogram(run.histogram)))
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".MPX")
        defer { try? FileManager.default.removeItem(at: file) }
        try MinitabProjectWriting.encode(SigmaProject(workbook: book, runs: reports)).write(to: file)
        let reopened = try XCTUnwrap(WorkbookReading.openProject(file).runs.first)
        XCTAssertEqual(reopened.histogram, run.histogram)
        XCTAssertEqual(reopened.metrics, run.metrics)
        XCTAssertTrue(try ResultOutputExport.prepare(reopened, source: .current).contains(.histogram(run.histogram)))
        let malformed = AnalysisRun(title: "Bad", worksheet: "Data", inputs: [], metrics: [], histogram: [.init(lower: 0, upper: 1, count: -1)])
        XCTAssertThrowsError(try ResultOutputExport.prepare(malformed, source: .current))
        let fitted = try SessionCommands.execute("HIST C1;\nDENSITY;\nBAR;\nDISTRIBUTION;\nNORMAL.", workbook: book, sheetID: sheet.id)
        XCTAssertNil(fitted.issue)
        var fittedRun = try XCTUnwrap(fitted.reports.first)
        let fittedTable = try XCTUnwrap(fittedRun.minitabTables?.first)
        XCTAssertTrue(try ResultOutputExport.prepare(fittedRun, source: .current).contains(.fittedHistogram(fittedTable)))
        let restoredFitted = try XCTUnwrap(SigmaProject.decode(SigmaProject(workbook: book, runs: [fittedRun]).encode()).runs.first)
        XCTAssertTrue(try ResultOutputExport.prepare(restoredFitted, source: .current).contains(.fittedHistogram(fittedTable)))
        fittedRun.minitabTables?.append(MinitabProjectTable(section: "Unknown", title: nil, headers: ["X"], rows: [[.number(1)]]))
        XCTAssertThrowsError(try ResultOutputExport.prepare(fittedRun, source: .current))
    }

    func testImportedMinitabHistogramsCanBePreparedForExport() throws {
        guard let folder = ProcessInfo.processInfo.environment["MINITAB_MPX_GRAPH_SAMPLES"] else { throw XCTSkip("MINITAB_MPX_GRAPH_SAMPLES is not set") }
        let project = try WorkbookReading.openProject(URL(fileURLWithPath: folder).appendingPathComponent("Sales_CatchUp.MPX"))
        let runs = project.runs.filter { $0.minitabGraphCommand?.prefix == "commands/30" }
        XCTAssertFalse(runs.isEmpty)
        for run in runs {
            let graphs = try XCTUnwrap(run.minitabGraphs)
            XCTAssertTrue(graphs.allSatisfy { $0.histograms?.count == 1 })
            let parts = try ResultOutputExport.prepare(run, source: .current)
            XCTAssertEqual(parts.compactMap { if case .histogramGraph(let graph) = $0 { return graph }; return nil }, graphs)
        }
    }

    func testImportedMinitabBoxplotCanBePreparedForExport() throws {
        guard let folder = ProcessInfo.processInfo.environment["MINITAB_MPX_GRAPH_SAMPLES"] else { throw XCTSkip("MINITAB_MPX_GRAPH_SAMPLES is not set") }
        let project = try WorkbookReading.openProject(URL(fileURLWithPath: folder).appendingPathComponent("Sales_CatchUp.MPX"))
        let run = try XCTUnwrap(project.runs.first { $0.title == "Boxplot of Profit" })
        let graph = try XCTUnwrap(run.minitabGraphs?.first)
        XCTAssertTrue(try ResultOutputExport.prepare(run, source: .current).contains(.categoryGraph(graph)))
    }

    func testECDFExportPreservesFitReferencesAndReopens() throws {
        let book = try DelimitedWorkbook.read(Data("Value,Group,Count\n1,A,1\n1,A,2\n2,A,1\n5,A,0\n3,B,1\n6,B,1\n8,B,1\n".utf8), name: "Data")
        let commands = ["ECDF C1;\nCONNECT C2;\nFREQUENCY C3;\nPROBABILITY;\nDISTRIBUTION;\nNORMAL;\nPTILES 50;\nPSHOW 2;\nPTILES 2;\nDVALUE;\nPSHOW 3.", "ECDF C1;\nPERCENT;\nINCLUDE;\nROWS 1:4."]
        for command in commands {
            let result = try SessionCommands.execute(command, workbook: book, sheetID: book.sheets[0].id)
            XCTAssertNil(result.issue, command)
            var run = try XCTUnwrap(result.reports.first)
            let tables = try XCTUnwrap(run.minitabTables)
            let plot = try XCTUnwrap(EmpiricalCDF(tables: tables))
            let parts = try ResultOutputExport.prepare(run, source: .changed)
            XCTAssertTrue(parts.contains(.ecdf(tables)))
            XCTAssertFalse(parts.contains(.text("Таблицы результата")))
            if command.contains("DISTRIBUTION") {
                XCTAssertEqual(plot.series.count, 2)
                XCTAssertEqual(plot.series[0].references.count, 2)
                XCTAssertFalse(plot.series[0].fit.isEmpty)
            }
            var project = SigmaProject(workbook: result.workbook, runs: result.reports); project.sessionHistory = result.history
            let native = try XCTUnwrap(SigmaProject.decode(project.encode()).runs.first)
            XCTAssertTrue(try ResultOutputExport.prepare(native, source: .current).contains(.ecdf(tables)))
            let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".MPX")
            defer { try? FileManager.default.removeItem(at: file) }
            try MinitabProjectWriting.encode(project).write(to: file)
            let reopened = try XCTUnwrap(WorkbookReading.openProject(file).runs.first)
            let restored = try XCTUnwrap(reopened.minitabTables)
            XCTAssertTrue(try ResultOutputExport.prepare(reopened, source: .current).contains(.ecdf(restored)))
            run.minitabTables = tables + [MinitabProjectTable(section: "Unknown", title: nil, headers: ["X"], rows: [[.number(1)]])]
            XCTAssertThrowsError(try ResultOutputExport.prepare(run, source: .current))
            let empirical = try XCTUnwrap(tables.first { $0.section?.hasPrefix("Эмпирическая функция распределения ") == true })
            if empirical.headers.count == 3 {
                var rows = empirical.rows
                rows[0][2] = .text("invalid")
                let broken = MinitabProjectTable(section: empirical.section, title: empirical.title, headers: empirical.headers, rows: rows)
                run.minitabTables = tables.map { $0 == empirical ? broken : $0 }
                XCTAssertThrowsError(try ResultOutputExport.prepare(run, source: .current))
            }
            if let fit = tables.first(where: { $0.section == "Теоретическая функция распределения" }) {
                let orphan = MinitabProjectTable(section: fit.section, title: "999", headers: fit.headers, rows: fit.rows)
                run.minitabTables = tables + [orphan]
                XCTAssertThrowsError(try ResultOutputExport.prepare(run, source: .current))
                run.minitabTables = tables + [fit]
                XCTAssertThrowsError(try ResultOutputExport.prepare(run, source: .current))
            }
        }
    }

    func testMarginalAndScatterExportPreserveOptionsAndReopenMPX() throws {
        let book = try DelimitedWorkbook.read(Data("X,Y,Group,Weight\n1,5,A,2\n2,4,A,3\n3,3,B,1\n4,2,B,1\n5,1,C,1\n".utf8), name: "Data")
        let commands = ["MARGPLOT C2 * C1;\nFREQUENCY C4;\nOPTION 1.", "MARGPLOT C2 * C1;\nOPTION 2;\nMARGIN 1;\nEXCLUDE;\nROWS 1.", "MARGPLOT C2 * C1;\nOPTION 3;\nMARGIN 2;\nREFERENCE 1 8.", "PLOT C2 * C1;\nSYMBOL C3;\nREGRESS C3."]
        for command in commands {
            let result = try SessionCommands.execute(command, workbook: book, sheetID: book.sheets[0].id)
            XCTAssertNil(result.issue, command)
            var run = try XCTUnwrap(result.reports.first)
            let tables = try XCTUnwrap(run.minitabTables)
            let plot = try XCTUnwrap(MarginalPlot(tables: tables))
            let parts = try ResultOutputExport.prepare(run, source: .changed)
            XCTAssertTrue(parts.contains(.marginalPlot(tables)))
            XCTAssertFalse(parts.contains(.text("Таблицы результата")))
            if command.contains("FREQUENCY") { XCTAssertEqual(plot.points.reduce(0) { $0 + $1.count }, 8) }
            var project = SigmaProject(workbook: result.workbook, runs: result.reports); project.sessionHistory = result.history
            let native = try XCTUnwrap(SigmaProject.decode(project.encode()).runs.first)
            XCTAssertEqual(native.minitabTables, tables)
            XCTAssertTrue(try ResultOutputExport.prepare(native, source: .current).contains(.marginalPlot(tables)))
            let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".MPX")
            defer { try? FileManager.default.removeItem(at: file) }
            try MinitabProjectWriting.encode(project).write(to: file)
            let reopened = try XCTUnwrap(WorkbookReading.openProject(file).runs.first)
            let restoredTables = try XCTUnwrap(reopened.minitabTables)
            XCTAssertTrue(try ResultOutputExport.prepare(reopened, source: .current).contains(.marginalPlot(restoredTables)))
            run.minitabTables = tables + [MinitabProjectTable(section: "Unknown", title: nil, headers: ["X"], rows: [[.number(1)]])]
            XCTAssertThrowsError(try ResultOutputExport.prepare(run, source: .current))
            run.minitabTables = Array(tables.dropFirst())
            XCTAssertThrowsError(try ResultOutputExport.prepare(run, source: .current))
        }
    }

    func testBubbleExportKeepsPanelsAndRejectsUnknownData() throws {
        let book = try DelimitedWorkbook.read(Data("X,Y,Size,Group,Panel\n1,2,100,A,P1\n10,3,25,B,P1\n100,4,25,B,P2\n10,5,10,A,P2\n".utf8), name: "Bubbles")
        let command = "BUBBLEPLOT C2*C1;\nBSIZE C3;\nBSYMBOL C4;\nPANEL C5;\nRC 1 2;\nDATLAB;\nROWNUM;\nSCALE 1;\nMIN 1;\nMAX 100;\nLOGS 10;\nSUBTITLE \"Subtitle\";\nFOOTNOTE \"Note\"."
        let result = try SessionCommands.execute(command, workbook: book, sheetID: book.sheets[0].id)
        XCTAssertNil(result.issue)
        var run = try XCTUnwrap(result.reports.first)
        let tables = try XCTUnwrap(run.minitabTables)
        XCTAssertEqual(BubblePlot.panels(in: tables).count, 2)
        XCTAssertTrue(BubblePlot.safeForExport(tables), "\(tables.map { ($0.section, $0.title, $0.headers, $0.rows.first ?? []) })")
        XCTAssertNoThrow(try ResultOutputExport.prepare(run, source: .current))
        let project = SigmaProject(workbook: book, runs: [run])
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: url) }
        try MinitabProjectWriting.encode(project).write(to: url)
        let restored = try XCTUnwrap(WorkbookReading.openProject(url).runs.first)
        XCTAssertNoThrow(try ResultOutputExport.prepare(restored, source: .current))
        run.minitabTables = tables.filter { $0.section != "PLOT · Строки листа" }
        XCTAssertNoThrow(try ResultOutputExport.prepare(run, source: .current))
        run.minitabTables = tables + [MinitabProjectTable(section: "Unknown", title: nil, headers: ["X"], rows: [[.number(1)]])]
        XCTAssertThrowsError(try ResultOutputExport.prepare(run, source: .current))
        let index = try XCTUnwrap(tables.firstIndex { $0.section == "BUBBLEPLOT · Настройки" })
        let original = tables[index]
        var row = try XCTUnwrap(original.rows.first)
        row[4] = .number(1.5)
        var damaged = tables
        damaged[index] = MinitabProjectTable(section: original.section, title: original.title, headers: original.headers, rows: [row])
        run.minitabTables = damaged
        XCTAssertThrowsError(try ResultOutputExport.prepare(run, source: .current))
    }

    func testBinnedScatterExportKeepsPanelsAndRejectsUnrepresentedData() throws {
        let book = try DelimitedWorkbook.read(Data("X,Y,Color,Group\n1,2,3,A\n10,4,6,A\n100,6,9,B\n10,8,12,B\n".utf8), name: "Bins")
        let command = "NPLOT C2*C1;\nBINNED;\nMEAN C3;\nMULTIPLE C4;\nSCALE 1;\nLOGSK 10;\nGRADIENT;\nSAME 1 2 3."
        let output = try SessionCommands.execute(command, workbook: book, sheetID: book.sheets[0].id)
        XCTAssertNil(output.issue)
        var run = try XCTUnwrap(output.reports.first)
        let tables = try XCTUnwrap(run.minitabTables)
        XCTAssertEqual(BinnedScatterPlot.plots(in: tables).count, 2)
        XCTAssertNoThrow(try ResultOutputExport.prepare(run, source: .current))
        let abbreviated = try SessionCommands.execute(command.replacingOccurrences(of: "NPLOT", with: "NPLO"), workbook: book, sheetID: book.sheets[0].id)
        XCTAssertNil(abbreviated.issue)
        XCTAssertNoThrow(try ResultOutputExport.prepare(XCTUnwrap(abbreviated.reports.first), source: .current))
        let project = SigmaProject(workbook: book, runs: [run])
        let native = try SigmaProject.decode(project.encode())
        XCTAssertNoThrow(try ResultOutputExport.prepare(XCTUnwrap(native.runs.first), source: .current))
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: url) }
        try MinitabProjectWriting.encode(project).write(to: url)
        let reopened = try XCTUnwrap(WorkbookReading.openProject(url).runs.first)
        XCTAssertNoThrow(try ResultOutputExport.prepare(reopened, source: .current))
        run.minitabTables = tables + [MinitabProjectTable(section: "Unknown", title: nil, headers: ["X"], rows: [[.number(1)]])]
        XCTAssertThrowsError(try ResultOutputExport.prepare(run, source: .current))
        var damaged = tables
        let axes = damaged[0]
        var rows = axes.rows
        rows[2][4] = .text("hidden")
        damaged[0] = MinitabProjectTable(section: axes.section, title: axes.title, headers: axes.headers, rows: rows)
        run.minitabTables = damaged
        XCTAssertThrowsError(try ResultOutputExport.prepare(run, source: .current))
    }

    func testCorrelogramExportPreservesPanelsAndRejectsHiddenValues() throws {
        let book = try DelimitedWorkbook.read(Data("A,B,C,Group\n1,4,1,X\n2,3,2,X\n3,2,3,X\n1,1,3,Y\n2,2,2,Y\n3,3,1,Y\n".utf8), name: "Correlation")
        let command = "GCORRELATION C1-C3;\nMULTIPLE C4;\nR."
        let result = try SessionCommands.execute(command, workbook: book, sheetID: book.sheets[0].id)
        XCTAssertNil(result.issue)
        var run = try XCTUnwrap(result.reports.first)
        let tables = try XCTUnwrap(run.minitabTables)
        XCTAssertEqual(tables.compactMap(Correlogram.init(table:)).count, 2)
        XCTAssertNoThrow(try ResultOutputExport.prepare(run, source: .current))
        let abbreviated = try SessionCommands.execute(command.replacingOccurrences(of: "GCORRELATION", with: "GCOR"), workbook: book, sheetID: book.sheets[0].id)
        XCTAssertNil(abbreviated.issue)
        XCTAssertNoThrow(try ResultOutputExport.prepare(XCTUnwrap(abbreviated.reports.first), source: .current))
        let project = SigmaProject(workbook: book, runs: [run])
        XCTAssertNoThrow(try ResultOutputExport.prepare(XCTUnwrap(SigmaProject.decode(project.encode()).runs.first), source: .current))
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: file) }
        try MinitabProjectWriting.encode(project).write(to: file)
        let reopened = try XCTUnwrap(WorkbookReading.openProject(file).runs.first)
        XCTAssertNoThrow(try ResultOutputExport.prepare(reopened, source: .current))
        run.minitabTables = tables + [MinitabProjectTable(section: "Unknown", title: nil, headers: ["X"], rows: [[.number(1)]])]
        XCTAssertThrowsError(try ResultOutputExport.prepare(run, source: .current))
        var damaged = tables
        var rows = tables[0].rows
        rows[0][2] = .number(0.5)
        damaged[0] = MinitabProjectTable(section: tables[0].section, title: tables[0].title, headers: tables[0].headers, rows: rows)
        run.minitabTables = damaged
        XCTAssertThrowsError(try ResultOutputExport.prepare(run, source: .current))
    }

    func testNativeTimeSeriesExportRejectsUnknownFields() throws {
        let book = try DelimitedWorkbook.read(Data("A\n1\n2\n3\n".utf8), name: "Series")
        let output = try SessionCommands.execute("TSPLOT C1.", workbook: book, sheetID: book.sheets[0].id)
        XCTAssertNil(output.issue)
        var run = try XCTUnwrap(output.reports.first)
        let plot = try XCTUnwrap(run.timeSeriesPlot)
        XCTAssertTrue(try ResultOutputExport.prepare(run, source: .current).contains(.timeSeriesGraph(plot)))
        run.minitabTables = [MinitabProjectTable(section: "Unknown", title: nil, headers: ["X"], rows: [[.number(1)]])]
        XCTAssertThrowsError(try ResultOutputExport.prepare(run, source: .current))
    }

    func testImportedTimeSeriesRejectsUnknownContentAndBrokenRows() throws {
        let book = try DelimitedWorkbook.read(Data("A\n1\n2\n3\n".utf8), name: "Series")
        let outcome = try SessionCommands.execute("TSPLOT C1.", workbook: book, sheetID: book.sheets[0].id)
        XCTAssertNil(outcome.issue)
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: file) }
        try checkedLegacyGraphFixture(SigmaProject(workbook: book, runs: outcome.reports)).write(to: file)
        let reopened = try WorkbookReading.openProject(file)
        var run = try XCTUnwrap(reopened.runs.first { $0.minitabGraphs?.first?.timeSeries != nil })
        let graph = try XCTUnwrap(run.minitabGraphs?.first)
        XCTAssertNoThrow(try ResultOutputExport.prepare(run, source: .current))
        var extra = graph
        extra.tables = [MinitabProjectTable(section: nil, title: nil, headers: ["X"], rows: [[.number(1)]])]
        run.minitabGraphs = [extra]
        XCTAssertThrowsError(try ResultOutputExport.prepare(run, source: .current))
        var broken = graph
        var series = try XCTUnwrap(broken.timeSeries)
        series.sourceRows = [1, 1, 3]
        broken.timeSeries = series
        run.minitabGraphs = [broken]
        XCTAssertThrowsError(try ResultOutputExport.prepare(run, source: .current))
    }

    func testAreaExportRejectsUnsupportedExtraResults() throws {
        let book = try DelimitedWorkbook.read(Data("A,B\n1,2\n3,4\n".utf8), name: "Area")
        let outcome = try SessionCommands.execute("ARGRAPH C1-C2.", workbook: book, sheetID: book.sheets[0].id)
        XCTAssertNil(outcome.issue)
        var run = try XCTUnwrap(outcome.reports.first)
        let plot = try XCTUnwrap(run.timeSeriesPlot)
        XCTAssertTrue(try ResultOutputExport.prepare(run, source: .current).contains(.areaGraph(plot)))
        run.minitabTables = [MinitabProjectTable(section: "Unknown", title: nil, headers: ["X"], rows: [[.number(1)]])]
        XCTAssertThrowsError(try ResultOutputExport.prepare(run, source: .current))
    }

    func testFishboneExportRejectsHiddenAndUnknownTables() throws {
        let book = try DelimitedWorkbook.read(Data("X\n1\n".utf8), name: "Data")
        let result = try SessionCommands.execute("FISHBONE;\nBRANCH 1 \"Cause\";\nEFFECT \"Effect\";\nELLIPSE .1 .2 .8 .7.", workbook: book, sheetID: book.sheets[0].id)
        XCTAssertNil(result.issue)
        var run = try XCTUnwrap(result.reports.first)
        let tables = try XCTUnwrap(run.minitabTables)
        XCTAssertTrue(try ResultOutputExport.prepare(run, source: .current).contains(.fishbone(tables)))
        var rows = tables[0].rows
        rows[0][3] = .text("hidden")
        run.minitabTables = [MinitabProjectTable(section: tables[0].section, title: tables[0].title, headers: tables[0].headers, rows: rows)] + tables.dropFirst()
        XCTAssertThrowsError(try ResultOutputExport.prepare(run, source: .current))
        run.minitabTables = tables + [MinitabProjectTable(section: "Unknown", title: nil, headers: ["X"], rows: [[.number(1)]])]
        XCTAssertThrowsError(try ResultOutputExport.prepare(run, source: .current))
    }

    func testVariabilityExportRejectsUnknownOrCorruptTables() throws {
        let book = try DelimitedWorkbook.read(Data("Y,Factor\n1,A\n2,A\n3,B\n4,B\n".utf8), name: "Data")
        let result = try SessionCommands.execute("NMVARCHART;\nRESPONSE C1;\nFACTORS C2;\nDATAON;\nRANGE;\nCELLON;\nOMEAN.", workbook: book, sheetID: book.sheets[0].id)
        XCTAssertNil(result.issue)
        var run = try XCTUnwrap(result.reports.first)
        let tables = try XCTUnwrap(run.minitabTables)
        XCTAssertTrue(try ResultOutputExport.prepare(run, source: .current).contains(.variability(tables)))
        var metadata = tables[0].rows
        metadata[0][1] = .text("UNKNOWN")
        run.minitabTables = [MinitabProjectTable(section: tables[0].section, title: tables[0].title, headers: tables[0].headers, rows: metadata)] + tables.dropFirst()
        XCTAssertThrowsError(try ResultOutputExport.prepare(run, source: .current))
        run.minitabTables = tables + [MinitabProjectTable(section: "Unknown", title: nil, headers: ["X"], rows: [[.number(1)]])]
        XCTAssertThrowsError(try ResultOutputExport.prepare(run, source: .current))
    }

    func testSymmetryExportChecksAllVisibleData() throws {
        let book = try DelimitedWorkbook.read(Data("Value\n1\n3\n5\n11\n".utf8), name: "Data")
        let result = try SessionCommands.execute("SYMP C1.", workbook: book, sheetID: book.sheets[0].id)
        XCTAssertNil(result.issue)
        var run = try XCTUnwrap(result.reports.first)
        let tables = try XCTUnwrap(run.minitabTables)
        XCTAssertTrue(try ResultOutputExport.prepare(run, source: .current).contains(.symmetryPlot(tables[0], tables[1])))
        let legacy = MinitabProjectTable(section: tables[0].section, title: tables[0].title,
            headers: Array(tables[0].headers.prefix(2)), rows: tables[0].rows.map { Array($0.prefix(2)) })
        run.minitabTables = [legacy, tables[1]]
        XCTAssertNoThrow(try ResultOutputExport.prepare(run, source: .current))
        var rows = tables[1].rows
        rows[0][2] = .number(99)
        run.minitabTables = [tables[0], MinitabProjectTable(section: tables[1].section, title: tables[1].title, headers: tables[1].headers, rows: rows)]
        XCTAssertThrowsError(try ResultOutputExport.prepare(run, source: .current))
        run.minitabTables = tables + [MinitabProjectTable(section: "Unknown", title: nil, headers: ["X"], rows: [[.number(1)]])]
        XCTAssertThrowsError(try ResultOutputExport.prepare(run, source: .current))
    }

    func testParallelCoordinatesExportPreservesPanelsAndRejectsHiddenValues() throws {
        let data = "A,B,C,Group,Label,Panel\n1,4,1,X,First,P1\n2,3,,Y,Second,P1\n3,2,3,X,Third,P2\n4,1,4,Y,Fourth,P2\n"
        let book = try DelimitedWorkbook.read(Data(data.utf8), name: "Profiles")
        let command = "PARPLOT C1-C3;\nGROUP C4;\nRLABEL C5;\nMULTIPLE C6."
        let result = try SessionCommands.execute(command, workbook: book, sheetID: book.sheets[0].id)
        XCTAssertNil(result.issue)
        var run = try XCTUnwrap(result.reports.first)
        let tables = try XCTUnwrap(run.minitabTables)
        XCTAssertEqual(tables.compactMap(ParallelCoordinates.init(table:)).count, 2)
        XCTAssertNoThrow(try ResultOutputExport.prepare(run, source: .current))
        let short = try SessionCommands.execute(command.replacingOccurrences(of: "PARPLOT", with: "PARP"), workbook: book, sheetID: book.sheets[0].id)
        XCTAssertNil(short.issue)
        XCTAssertNoThrow(try ResultOutputExport.prepare(XCTUnwrap(short.reports.first), source: .current))
        let project = SigmaProject(workbook: book, runs: [run])
        XCTAssertNoThrow(try ResultOutputExport.prepare(XCTUnwrap(SigmaProject.decode(project.encode()).runs.first), source: .current))
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: file) }
        try MinitabProjectWriting.encode(project).write(to: file)
        let reopened = try XCTUnwrap(WorkbookReading.openProject(file).runs.first)
        XCTAssertNoThrow(try ResultOutputExport.prepare(reopened, source: .current))
        run.minitabTables = tables + [MinitabProjectTable(section: "Unknown", title: nil, headers: ["X"], rows: [[.number(1)]])]
        XCTAssertThrowsError(try ResultOutputExport.prepare(run, source: .current))
        var damaged = tables
        var rows = tables[0].rows
        rows[0][0] = .text("hidden")
        damaged[0] = MinitabProjectTable(section: tables[0].section, title: tables[0].title, headers: tables[0].headers, rows: rows)
        run.minitabTables = damaged
        XCTAssertThrowsError(try ResultOutputExport.prepare(run, source: .current))
        rows = tables[0].rows
        rows[3][2] = rows[2][2]
        damaged[0] = MinitabProjectTable(section: tables[0].section, title: tables[0].title, headers: tables[0].headers, rows: rows)
        run.minitabTables = damaged
        XCTAssertThrowsError(try ResultOutputExport.prepare(run, source: .current))
    }

    func testMarginalOnExistingReferenceHas24PairsAndHistogramCounts() throws {
        guard let path = ProcessInfo.processInfo.environment["SIGMATAB_MARGINAL_REFERENCE"] else { throw XCTSkip("SIGMATAB_MARGINAL_REFERENCE is not set") }
        let book = try DelimitedWorkbook.read(Data(contentsOf: URL(fileURLWithPath: path)), name: "Reference")
        let result = try SessionCommands.execute("MARGPLOT C1 * C2;\nOPTION 1.", workbook: book, sheetID: book.sheets[0].id)
        XCTAssertNil(result.issue)
        let run = try XCTUnwrap(result.reports.first)
        let tables = try XCTUnwrap(run.minitabTables)
        let plot = try XCTUnwrap(MarginalPlot(tables: tables))
        XCTAssertEqual(plot.points.count, 24)
        XCTAssertEqual(plot.x.bins.reduce(0) { $0 + $1.count }, 24)
        XCTAssertEqual(plot.y.bins.reduce(0) { $0 + $1.count }, 24)
        XCTAssertTrue(try ResultOutputExport.prepare(run, source: .current).contains(.marginalPlot(tables)))
    }

    func testDotPlotExportKeepsFiguresAndRejectsBrokenPanels() throws {
        let book = try DelimitedWorkbook.read(Data("Value,Group,Panel,Weight\n1,A,One,2\n2,B,One,1\n3,A,Two,1\n4,B,Two,2\n".utf8), name: "Data")
        for command in ["DOTPLOT C1 * C2;\nFREQ C4.", "DOTPLOT C1;\nPANEL C3;\nRC 1 2.", "DOTPLOT C1 C4."] {
            let result = try SessionCommands.execute(command, workbook: book, sheetID: book.sheets[0].id)
            XCTAssertNil(result.issue, command)
            var run = try XCTUnwrap(result.reports.first)
            let tables = try XCTUnwrap(run.minitabTables)
            let parts = try ResultOutputExport.prepare(run, source: .changed)
            XCTAssertEqual(parts.flatMap { if case .dotFigure(let tables) = $0 { return tables }; return [] }, tables)
            XCTAssertFalse(parts.contains(.text("Таблицы результата")))
            var project = SigmaProject(workbook: result.workbook, runs: result.reports); project.sessionHistory = result.history
            let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".MPX")
            defer { try? FileManager.default.removeItem(at: file) }
            try MinitabProjectWriting.encode(project).write(to: file)
            let reopened = try XCTUnwrap(WorkbookReading.openProject(file).runs.first)
            let restored = try ResultOutputExport.prepare(reopened, source: .current)
            XCTAssertEqual(restored.flatMap { if case .dotFigure(let tables) = $0 { return tables }; return [] }, reopened.minitabTables)
            run.minitabTables = tables + [MinitabProjectTable(section: "Unknown", title: nil, headers: ["X"], rows: [[.number(1)]])]
            XCTAssertThrowsError(try ResultOutputExport.prepare(run, source: .current))
            if tables.count > 1, DotPlot(table: tables[1])?.panelIndex == 1 {
                run.minitabTables = [tables[1]]
                XCTAssertThrowsError(try ResultOutputExport.prepare(run, source: .current))
            }
        }
    }

    func testCategoryAndIntervalExportsGraphsTablesAndMPX() throws {
        let book = try DelimitedWorkbook.read(Data("A,B,Batch\n1,11,Low\n2,12,Low\n3,13,Low\n7,17,High\n8,18,High\n9,19,High\n".utf8), name: "Data")
        let commands = ["BOXPLOT C1 * C3;\nMEAN;\nCMEAN.", "INDPLOT C1 * C3;\nNOJITTER.", "INTPLOT C1 * C3;\nINTBAR;\nCIBAR 90.", "INTPLOT C1 C2;\nPANEL;\nPANEL C3;\nRC 1 4."]
        for command in commands {
            let result = try SessionCommands.execute(command, workbook: book, sheetID: book.sheets[0].id)
            XCTAssertNil(result.issue, command)
            var run = try XCTUnwrap(result.reports.first, command)
            let graphs = try XCTUnwrap(run.minitabGraphs)
            let tables = try XCTUnwrap(run.minitabTables)
            let parts = try ResultOutputExport.prepare(run, source: .current)
            XCTAssertEqual(parts.compactMap { if case .categoryGraph(let graph) = $0 { return graph }; return nil }, graphs)
            XCTAssertEqual(parts.compactMap { if case .table(let table) = $0 { return table }; return nil }, tables)
            var project = SigmaProject(workbook: result.workbook, runs: [run]); project.sessionHistory = result.history
            let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".MPX")
            defer { try? FileManager.default.removeItem(at: url) }
            try MinitabProjectWriting.encode(project).write(to: url)
            let reopened = try XCTUnwrap(WorkbookReading.openProject(url).runs.first)
            let restored = try ResultOutputExport.prepare(reopened, source: .current)
            XCTAssertEqual(restored.compactMap { if case .categoryGraph(let graph) = $0 { return graph }; return nil }, reopened.minitabGraphs)
            run.minitabTables = tables + [MinitabProjectTable(section: "Extra", title: "Unknown", headers: ["X"], rows: [[.number(1)]])]
            XCTAssertThrowsError(try ResultOutputExport.prepare(run, source: .current))
        }
    }

    func testBarAndHeatmapFromMinitabProjectCanBePreparedForExport() throws {
        guard let folder = ProcessInfo.processInfo.environment["MINITAB_MPX_GRAPH_SAMPLES"] else { throw XCTSkip("MINITAB_MPX_GRAPH_SAMPLES is not set") }
        let project = try WorkbookReading.openProject(URL(fileURLWithPath: folder).appendingPathComponent("Sales_CatchUp.MPX"))
        for title in ["Heatmap of Profit", "Bar Chart of Sum(Profit)"] {
            let run = try XCTUnwrap(project.runs.first { $0.title == title })
            let graph = try XCTUnwrap(run.minitabGraphs?.first)
            XCTAssertTrue(try ResultOutputExport.prepare(run, source: .current).contains(.graph(graph)))
        }
    }

    func testBarAndHeatmapExportWithoutTableAndAfterProjectRoundTrip() throws {
        let book = try DelimitedWorkbook.read(Data("Product,Person,Profit\nA,X,10\nB,X,20\nA,Y,30\nB,Y,40\n".utf8), name: "Data")
        let commands = ["NCHART C1 C2;\nFUNCTION C3;\nSUM;\nOVERLAY;\nCLUSTER C2;\nCATONLY.", "HMAP C3;\nSUM;\nRVARIABLE C1;\nCVARIABLE C2;\nGRADIENT;\nDIVERGING."]
        for command in commands {
            let result = try SessionCommands.execute(command, workbook: book, sheetID: book.sheets[0].id)
            XCTAssertNil(result.issue)
            var run = try XCTUnwrap(result.reports.first)
            let graph = try XCTUnwrap(run.minitabGraphs?.first)
            XCTAssertTrue(run.minitabTables?.isEmpty ?? true)
            let parts = try ResultOutputExport.prepare(run, source: .changed)
            XCTAssertTrue(parts.contains(.graph(graph)))
            XCTAssertTrue(parts.contains(.text("Данные изменились после этого расчёта")))
            XCTAssertFalse(parts.contains(.text("Таблицы результата")))
            var project = SigmaProject(workbook: result.workbook, runs: [run]); project.sessionHistory = result.history
            let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".MPX")
            defer { try? FileManager.default.removeItem(at: url) }
            try MinitabProjectWriting.encode(project).write(to: url)
            let restored = try XCTUnwrap(WorkbookReading.openProject(url).runs.first)
            let imported = try XCTUnwrap(restored.minitabGraphs?.first)
            XCTAssertTrue(try ResultOutputExport.prepare(restored, source: .current).contains(.graph(imported)))
            run.minitabOutputText = ["Дополнительный раздел"]
            XCTAssertThrowsError(try ResultOutputExport.prepare(run, source: .current))
            run.minitabOutputText = nil
            var modified = graph
            modified.tables = [MinitabProjectTable(section: nil, title: "Дополнительная таблица", headers: ["X"], rows: [[.number(1)]])]
            run.minitabGraphs = [modified]
            XCTAssertThrowsError(try ResultOutputExport.prepare(run, source: .current))
        }
    }

    func testNormalityExportsAllMethodsScalesAndRejectsDamagedPoints() throws {
        let book = try DelimitedWorkbook.read(Data("A\n15.2\n12.4\n15.4\n16.5\n15.9\n17.1\n16.9\n14.3\n19.1\n18.2\n18.5\n16.3\n20\n19.2\n12.3\n12.8\n17.9\n16.3\n18.7\n16.2\n".utf8), name: "Data")
        for command in ["NORMTEST C1;\nTITLE \"Graph\";\nWTITLE \"Report\";\nPTILES 25 50 75;\nDVALUE.", "NORMTEST C1;\nRJTEST;\nSCORES.", "NORMTEST C1;\nKSTEST;\nPROBABILITY."] {
            let result = try SessionCommands.execute(command, workbook: book, sheetID: book.sheets[0].id)
            XCTAssertNil(result.issue)
            var run = try XCTUnwrap(result.reports.first)
            let tables = try XCTUnwrap(run.minitabTables)
            let normality = try XCTUnwrap(NormalityTest.read(tables))
            let parts = try ResultOutputExport.prepare(run, source: .current)
            XCTAssertTrue(parts.contains(.normalityPlot(normality)))
            XCTAssertEqual(parts.compactMap { if case .table(let table) = $0 { return table }; return nil }, tables.filter { $0.title != NormalityTest.pointsTitle })
            run.minitabTables = tables + [MinitabProjectTable(section: "Extra", title: nil, headers: ["X"], rows: [[.number(1)]])]
            XCTAssertThrowsError(try ResultOutputExport.prepare(run, source: .current))
            let point = try XCTUnwrap(tables.first { $0.title == NormalityTest.pointsTitle })
            let broken = MinitabProjectTable(section: point.section, title: point.title, headers: point.headers, rows: Array(point.rows.dropLast()))
            run.minitabTables = tables.map { $0 == point ? broken : $0 }
            XCTAssertThrowsError(try ResultOutputExport.prepare(run, source: .current))
        }
    }

    func testNormalityExportsAfterMPXRoundTrip() throws {
        let book = try DelimitedWorkbook.read(Data("A\n1\n2\n3\n4\n6\n7\n9\n".utf8), name: "Data")
        let result = try SessionCommands.execute("NORMTEST C1;\nPTILES 25 50 75;\nDVALUE.", workbook: book, sheetID: book.sheets[0].id)
        XCTAssertNil(result.issue)
        var project = SigmaProject(workbook: result.workbook, runs: result.reports)
        project.sessionHistory = result.history
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".MPX")
        defer { try? FileManager.default.removeItem(at: url) }
        try MinitabProjectWriting.encode(project).write(to: url)
        let run = try XCTUnwrap(WorkbookReading.openProject(url).runs.first)
        let normality = try XCTUnwrap(run.minitabTables.flatMap(NormalityTest.read))
        XCTAssertTrue(try ResultOutputExport.prepare(run, source: .current).contains(.normalityPlot(normality)))
    }

    func testNativeTTestTablesAndChartsExportWithoutInventingACommand() throws {
        let book = try DelimitedWorkbook.read(Data("X,Y,G\n8,1,1\n12,4,1\n13,3,2\n9,5,2\n".utf8), name: "Study")
        for verb in ["PAIR C1 C2", "TWOSAMPLE C1 C2", "TWOT C1 C3"] {
            let result = try SessionCommands.execute(verb + ";\nTEST 0;\nGINDPLOT.", workbook: book, sheetID: book.sheets[0].id)
            let command = try XCTUnwrap(result.reports.first)
            // AnalysisInspector builds native runs without a command or imported column references.
            var form = AnalysisRun(title: command.title, worksheet: command.worksheet, worksheetID: command.worksheetID,
                                   worksheetRevision: command.worksheetRevision, inputs: command.inputs,
                                   parameters: command.parameters, metrics: command.metrics)
            form.minitabTables = command.minitabTables
            form.tTestPlots = command.tTestPlots
            let saved = try SigmaProject.decode(SigmaProject(workbook: book, runs: [form]).encode())
            var run = try XCTUnwrap(saved.runs.first)
            XCTAssertNil(run.minitabCommandLines)
            XCTAssertEqual(try ResultOutputExport.prepare(run, source: .current),
                           try ResultOutputExport.prepare(command, source: .current), verb)
            run.tTestPlots = nil
            XCTAssertTrue(try ResultOutputExport.plainText(run).contains("p-value"), verb)
            run.minitabCommandLines = ["OTHER."]
            XCTAssertThrowsError(try ResultOutputExport.prepare(run, source: .current))
            run.minitabCommandLines = nil
            run.minitabTables?.append(MinitabProjectTable(section: nil, title: "Описательная статистика",
                                                         headers: ["Неизвестно"], rows: [[.number(123)]]))
            XCTAssertThrowsError(try ResultOutputExport.prepare(run, source: .current))
        }
    }

    func testShiftedTTestTablePreservesMeanAndLimitsInCopiedText() throws {
        let c = 0x1p50
        let column = Column(id: "C1", name: "X", kind: .numeric, values: [0.0, 1, 2, 3].map { .number(c + $0) })
        let book = Workbook(name: "Study", sheets: [Worksheet(id: 1, name: "X", rowCount: 4, columns: [column])])
        for alt in [-1, 0, 1] {
            let command = "ONET C1;\nTEST \(c);\nALTERNATIVE \(alt)."
            let output = try SessionCommands.execute(command, workbook: book, sheetID: 1)
            let run = try XCTUnwrap(output.reports.first)
            let text = try ResultOutputExport.plainText(run)
            let row = try XCTUnwrap(text.components(separatedBy: "\n").first { $0.hasPrefix("4\t") })
            let fields = row.components(separatedBy: "\t")
            XCTAssertEqual(fields.count, 5)
            let mean = try XCTUnwrap(run.metrics.first { $0.name == "Оценка" })
            XCTAssertEqual(mean.value, c + 1.5)
            XCTAssertEqual(fields.dropFirst().first, mean.reportText)
            for limit in run.metrics.filter({ $0.name.hasSuffix("граница ДИ") }) {
                XCTAssertTrue(fields.last?.contains(limit.reportText) == true, row)
            }
        }
    }

    func testTTestsPrepareAllTablesMetricsAndPlots() throws {
        let book = try DelimitedWorkbook.read(Data("A,B,Group\n10,3,1\n12,7,1\n13,8,1\n15,8,2\n18,10,2\n20,14,2\n".utf8), name: "Data")
        for command in ["ONET C1;\nTEST 10.", "ONET C1;\nGHISTOGRAM;\nGINDPLOT;\nGBOXPLOT.", "PAIR C1 C2;\nTEST 0;\nGBOXPLOT.", "TWOT C1 C3;\nGINDPLOT.", "TWOSAMPLE C1 C2;\nGBOXPLOT.", "ONET 25 330.56 154.2."] {
            let result = try SessionCommands.execute(command, workbook: book, sheetID: book.sheets[0].id)
            XCTAssertNil(result.issue, command)
            var run = try XCTUnwrap(result.reports.first, command)
            let tables = try XCTUnwrap(run.minitabTables)
            let parts = try ResultOutputExport.prepare(run, source: .changed)
            XCTAssertEqual(parts.compactMap { if case .table(let table) = $0 { return table }; return nil }, tables)
            XCTAssertTrue(parts.contains(.metrics(run.metrics)))
            if let plot = run.tTestPlots { XCTAssertTrue(parts.contains(.tTestPlots(plot))) }
            run.minitabTables = tables + [MinitabProjectTable(section: "Неизвестный раздел", title: nil, headers: ["X"], rows: [[.number(1)]])]
            XCTAssertThrowsError(try ResultOutputExport.prepare(run, source: .current))
        }
    }

    func testTTestExportsAfterMPXRoundTripWithoutDuplicateGraphs() throws {
        let book = try DelimitedWorkbook.read(Data("A,B\n10,3\n12,7\n13,8\n15,8\n18,10\n20,14\n".utf8), name: "Data")
        let result = try SessionCommands.execute("PAIR C1 C2;\nTEST 0;\nGHISTOGRAM;\nGINDPLOT;\nGBOXPLOT.", workbook: book, sheetID: book.sheets[0].id)
        XCTAssertNil(result.issue)
        var project = SigmaProject(workbook: result.workbook, runs: result.reports)
        project.sessionHistory = result.history
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".MPX")
        defer { try? FileManager.default.removeItem(at: url) }
        try MinitabProjectWriting.encode(project).write(to: url)
        var run = try XCTUnwrap(WorkbookReading.openProject(url).runs.first)
        let plots = try XCTUnwrap(run.tTestPlots)
        let parts = try ResultOutputExport.prepare(run, source: .current)
        XCTAssertTrue(parts.contains(.tTestPlots(plots)))
        XCTAssertTrue(parts.contains(.metrics(run.metrics)))
        XCTAssertFalse(parts.contains { if case .graph(let graph) = $0 { return plots.duplicates(graph) }; return false })
        XCTAssertFalse(parts.contains { if case .table(let table) = $0 { return TTestPlots.isPlotTable(table) }; return false })
        run.tTestPlots = nil
        XCTAssertThrowsError(try ResultOutputExport.prepare(run, source: .current))
    }

    func testStemPreservesAllColumnsGroupsAndRejectsUnknownTables() throws {
        let book = try DelimitedWorkbook.read(Data("A,B,Group\n-100,1,1\n-9,4,1\n-6,8,2\n-4,9,2\n-2,10,1\n0,11,1\n3,12,2\n7,13,2\n100,14,1\n".utf8), name: "Data")
        for command in ["STEM-AND-LEAF C1-C2;\nBY C3;\nINCREMENT 5.", "STEM-AND-LEAF C1;\nTRIM;\nINCREMENT 5."] {
            let result = try SessionCommands.execute(command, workbook: book, sheetID: book.sheets[0].id)
            XCTAssertNil(result.issue)
            var run = try XCTUnwrap(result.reports.first)
            let tables = try XCTUnwrap(run.minitabTables)
            let parts = try ResultOutputExport.prepare(run, source: .changed)
            XCTAssertEqual(parts.compactMap { if case .stemTable(let table) = $0 { return table }; return nil }, tables)
            XCTAssertTrue(parts.contains(.text("Таблицы результата")))
            XCTAssertTrue(parts.contains(.text("Данные изменились после этого расчёта")))
            if command.contains("BY") { XCTAssertEqual(tables.count, 4) }
            else { XCTAssertEqual(tables[0].rows.first?[1], .text("LO")); XCTAssertEqual(tables[0].rows.last?[1], .text("HI")) }
            run.minitabTables = tables + [MinitabProjectTable(section: "Неизвестный раздел", title: nil, headers: ["X"], rows: [[.number(1)]])]
            XCTAssertThrowsError(try ResultOutputExport.prepare(run, source: .current))
        }
    }

    func testCorrelationPreparesPlotAndTablesAndRejectsHiddenValues() throws {
        let book = try DelimitedWorkbook.read(Data("A,B,C,D,E\n1,2,3,4,5\n2,4,6,7,8\n3,5,8,9,11\n4,7,9,12,13\n".utf8), name: "Data")
        for command in ["CORRELATION C1-C5.", "CORRELATION C1-C5;\nNODEFAULT;\nTPCORRELATION;\nSPEARMAN."] {
            let result = try SessionCommands.execute(command, workbook: book, sheetID: book.sheets[0].id)
            XCTAssertNil(result.issue)
            var run = try XCTUnwrap(result.reports.first)
            let tables = try XCTUnwrap(run.minitabTables)
            let parts = try ResultOutputExport.prepare(run, source: .changed)
            XCTAssertTrue(parts.contains(.text("Данные изменились после этого расчёта")))
            XCTAssertFalse(parts.contains(.text("Таблицы результата")))
            if let matrix = tables.first(where: { $0.section == "Матрица корреляций" }) {
                XCTAssertTrue(parts.contains(.triangularTable(matrix)))
                var rows = matrix.rows
                rows[0][2] = .number(99)
                run.minitabTables = tables.map { $0.section == matrix.section ? MinitabProjectTable(section: matrix.section, title: matrix.title, headers: matrix.headers, rows: rows) : $0 }
                XCTAssertThrowsError(try ResultOutputExport.prepare(run, source: .current))
            }
            if let plot = tables.first(where: CorrelationMatrixPlot.isPlotTable) {
                run.minitabTables = tables.map { $0 == plot ? MinitabProjectTable(section: plot.section, title: "broken", headers: plot.headers, rows: plot.rows) : $0 }
                XCTAssertThrowsError(try ResultOutputExport.prepare(run, source: .current))
            }
            run.minitabTables = tables + [MinitabProjectTable(section: "Неизвестный раздел", title: nil, headers: ["X"], rows: [[.number(1)]])]
            XCTAssertThrowsError(try ResultOutputExport.prepare(run, source: .current))
        }
    }

    func testCovariancePreparesScalarAndTriangularTablesAndRejectsHiddenValues() throws {
        let book = try DelimitedWorkbook.read(Data("A,B,C\n1000000000001,2,*\n1000000000002,4,9\n1000000000003,*,7\n*,8,*\n".utf8), name: "Data")
        let result = try SessionCommands.execute("COVARIANCE C1 C2.\nCOVARIANCE C1-C3.", workbook: book, sheetID: book.sheets[0].id)
        XCTAssertNil(result.issue)
        XCTAssertEqual(result.reports.count, 2)
        for run in result.reports {
            let table = try XCTUnwrap(run.minitabTables?.first)
            let parts = try ResultOutputExport.prepare(run, source: .current)
            XCTAssertTrue(parts.contains(.triangularTable(table)))
            XCTAssertFalse(parts.contains(.text("Таблицы результата")))
        }
        var run = try XCTUnwrap(result.reports.last)
        let table = try XCTUnwrap(run.minitabTables?.first)
        var rows = table.rows
        rows[0][2] = .number(99)
        run.minitabTables = [MinitabProjectTable(section: table.section, title: table.title, headers: table.headers, rows: rows)]
        XCTAssertThrowsError(try ResultOutputExport.prepare(run, source: .current))
    }

    func testPrintPreservesOrderForMatricesConstantsAndColumns() throws {
        let book = try DelimitedWorkbook.read(Data("A,B\n1,3\n2,4\n".utf8), name: "Data")
        let setup = try SessionCommands.execute("COPY C1-C2 M1.\nLET K2 = 5\nNAME M1 \"Pair\" K2 \"Scale\".", workbook: book, sheetID: book.sheets[0].id)
        XCTAssertNil(setup.issue)
        let result = try SessionCommands.execute("PRINT C2 \"Pair\" \"scale\" C1.", workbook: setup.workbook, sheetID: book.sheets[0].id)
        XCTAssertNil(result.issue)
        var run = try XCTUnwrap(result.reports.first)
        let tables = try XCTUnwrap(run.minitabTables)
        XCTAssertEqual(tables.count, 3)
        let parts = try ResultOutputExport.prepare(run, source: .current)
        XCTAssertEqual(parts.compactMap { if case .displayedTable(let table) = $0 { return table }; return nil }, tables)
        XCTAssertFalse(parts.contains(.text("Таблицы результата")))
        run.minitabTables = [MinitabProjectTable(section: nil, title: "Неизвестный результат", headers: ["X"], rows: [[.number(1)]])]
        XCTAssertThrowsError(try ResultOutputExport.prepare(run, source: .current))
        run.minitabTables = tables + [MinitabProjectTable(section: "Служебный график", title: nil, headers: ["X"], rows: [[.number(1)]])]
        XCTAssertThrowsError(try ResultOutputExport.prepare(run, source: .current))
    }

    func testTallyRetainsMultipleTablesAndMissingCounts() throws {
        let book = try DelimitedWorkbook.read(Data("Value,Group\n1,A\n2,B\n1,A\n1,\n3,B\n3,A\n1,B\n1,A\n3,B\n3,A\n".utf8), name: "Tally")
        for command in ["TALLY C1.", "TALLY C1-C2;\nALL;\nSTORE C3-C12."] {
            let result = try SessionCommands.execute(command, workbook: book, sheetID: book.sheets[0].id)
            XCTAssertNil(result.issue)
            let run = try XCTUnwrap(result.reports.first)
            let tables = try XCTUnwrap(run.minitabTables)
            let parts = try ResultOutputExport.prepare(run, source: .current)
            XCTAssertEqual(parts.compactMap { if case .table(let table) = $0 { return table }; return nil }, tables)
            XCTAssertTrue(parts.contains(.text("Таблицы результата")))
            if tables.count == 2 { XCTAssertEqual(tables[1].rows.last?.prefix(2), [.text("N*="), .number(1)]) }
        }
    }

    func testTallyRejectsCollidingGraphTitleAndUnknownTable() throws {
        let title = PoissonGoodness.countsTitle
        let book = try DelimitedWorkbook.read(Data("\(title)\n1\n2\n1\n".utf8), name: "Collision")
        let result = try SessionCommands.execute("TALLY C1;\nALL.", workbook: book, sheetID: book.sheets[0].id)
        XCTAssertNil(result.issue)
        var run = try XCTUnwrap(result.reports.first)
        XCTAssertThrowsError(try ResultOutputExport.prepare(run, source: .current))
        run.minitabTables = [MinitabProjectTable(section: "Служебный график", title: title, headers: [title, "Count"], rows: [[.number(1), .number(2)]])]
        XCTAssertThrowsError(try ResultOutputExport.prepare(run, source: .current))
    }

    func testCrossTabPreservesEveryDisplayedTableAndRejectsUnknownSections() throws {
        let book = try DelimitedWorkbook.read(Data("Группа,Ответ\nA,X\nA,Y\nA,X\nB,Y\nB,Y\nB,X\n".utf8), name: "Пример")
        let result = try SessionCommands.execute("XTABS C1 C2;\nCOUNTS;\nROWPERCENTS;\nCHISQUARE.", workbook: book,
                                                 sheetID: book.sheets[0].id)
        XCTAssertNil(result.issue)
        var run = try XCTUnwrap(result.reports.first)
        let tables = try XCTUnwrap(run.minitabTables)
        XCTAssertGreaterThanOrEqual(tables.count, 3)
        let parts = try ResultOutputExport.prepare(run, source: .current)
        XCTAssertEqual(parts.compactMap { if case .table(let table) = $0 { return table }; return nil }, tables)
        run.minitabTables = tables + [MinitabProjectTable(section: "Неизвестный раздел", title: "График", headers: ["X"], rows: [[.number(1)]])]
        XCTAssertThrowsError(try ResultOutputExport.prepare(run, source: .current))
    }

    func testCrossTabDefaultAndAllStatisticsRemainInOrder() throws {
        let book = try DelimitedWorkbook.read(Data("Группа,Ответ\nA,X\nA,Y\nA,X\nB,Y\nB,Y\nB,X\n".utf8), name: "Пример")
        for command in ["XTABS C1 C2.", """
            XTABS C1 C2;
              COUNTS;
              EXPECTED;
              RESIDUALS;
              SRESIDUALS;
              ARESIDUALS;
              XRESIDUALS;
              ROWPERCENTS;
              COLPERCENTS;
              TOTPERCENTS;
              CHISQUARE.
            """] {
            let result = try SessionCommands.execute(command, workbook: book, sheetID: book.sheets[0].id)
            XCTAssertNil(result.issue)
            let run = try XCTUnwrap(result.reports.first)
            let tables = try XCTUnwrap(run.minitabTables)
            let parts = try ResultOutputExport.prepare(run, source: .current)
            XCTAssertEqual(parts.compactMap { if case .table(let table) = $0 { return table }; return nil }, tables)
            if command.contains("EXPECTED") { XCTAssertGreaterThanOrEqual(tables.count, 10) }
        }
    }

    func testHotelSurveyReferenceCanBePreparedForExport() throws {
        guard let folder = ProcessInfo.processInfo.environment["MINITAB_EXERCISES"] else { throw XCTSkip("MINITAB_EXERCISES is not set") }
        let workbook = try WorkbookReading.read(URL(fileURLWithPath: folder).appendingPathComponent("Hotel Survey.mwx"))
        let result = try SessionCommands.execute("XTABS C1 C2;\nCOUNTS;\nCHISQUARE.", workbook: workbook,
                                                 sheetID: try XCTUnwrap(workbook.sheets.first).id)
        XCTAssertNil(result.issue)
        let run = try XCTUnwrap(result.reports.first)
        let tables = try XCTUnwrap(run.minitabTables)
        let parts = try ResultOutputExport.prepare(run, source: .current)
        XCTAssertEqual(parts.compactMap { if case .table(let table) = $0 { return table }; return nil }, tables)
        XCTAssertEqual(tables[0].rows.last?.last, .number(1831))
        let tests = try XCTUnwrap(tables.first { $0.title == "Проверка гипотезы о независимости" })
        XCTAssertEqual(try XCTUnwrap(tests.rows[0][1].number), 5.810452076, accuracy: 1e-6)
    }


    func testPlainTextKeepsMinitabTextOutputWithoutDuplicatingHeader() throws {
        let literal = "Партия <A> & B #1; {тест}"
        var note = AnalysisRun(title: "Примечание", worksheet: "Лист", inputs: [], metrics: [])
        note.minitabOutputText = [literal]
        XCTAssertEqual(try ResultOutputExport.plainText(note), "Лист\nПримечание\n\(literal)")
        XCTAssertEqual(try ResultOutputExport.plainText(note, source: .removed),
                       "Лист\nИсходный лист удалён\nПримечание\n\(literal)")
        let trace = ["NOTE Пример <A> & B {1}", "PRINT C1. # hidden", "NOECHO."]
        var exec = AnalysisRun(title: "Выполнение Exec — Test.MTB", worksheet: "Данные", inputs: [], metrics: [])
        exec.minitabOutputText = trace
        XCTAssertEqual(try ResultOutputExport.plainText(exec),
                       (["Данные", "Выполнение Exec — Test.MTB"] + trace).joined(separator: "\n"))
        exec.minitabCommandLines = ["DESCRIBE C1"]
        XCTAssertThrowsError(try ResultOutputExport.plainText(exec))
    }

    func testPlainTextRendersPrintTablesOnceWithoutHeadingOrGraphics() throws {
        let book = try DelimitedWorkbook.read(Data("A,B\n1,3\n2,*\n".utf8), name: "Data")
        let setup = try SessionCommands.execute("COPY C1-C2 M1.\nLET K2 = 5\nNAME M1 \"Pair\" K2 \"Scale\".",
                                                workbook: book, sheetID: book.sheets[0].id)
        XCTAssertNil(setup.issue)
        let result = try SessionCommands.execute("PRINT C2 \"Pair\" \"scale\" C1.",
                                                 workbook: setup.workbook, sheetID: book.sheets[0].id)
        XCTAssertNil(result.issue)
        let run = try XCTUnwrap(result.reports.first)
        let expected = ([run.worksheet, run.title, run.inputs.joined(separator: " · ")] + [
            "M1 · Pair", "1\t2", "1\t3", "2\t*",
            "K2 · Scale", "5",
            "B\tA", "3\t1", "*\t2"
        ]).joined(separator: "\n")
        let text = try ResultOutputExport.plainText(run)
        XCTAssertEqual(text, expected)
        XCTAssertFalse(text.contains(ResultOutputExport.tablesHeading))
        XCTAssertEqual(text.components(separatedBy: "M1 · Pair").count - 1, 1)
    }

    func testPlainTextRendersOrdinaryStatisticsOnceAndOmitsGraph() throws {
        let run = try describe("DESCRIBE C1;\nGHISTOGRAM.")
        let parts = try ResultOutputExport.prepare(run, source: .current)
        XCTAssertTrue(parts.contains { if case .graph = $0 { return true }; return false })
        let table = try XCTUnwrap(run.minitabTables?.first)
        let expected = ([run.worksheet, run.title, run.inputs.joined(separator: " · "), ResultOutputExport.tablesHeading,
                         table.headers.joined(separator: "\t")]
            + table.rows.map { $0.map(\.text).joined(separator: "\t") }).joined(separator: "\n")
        let text = try ResultOutputExport.plainText(run)
        XCTAssertEqual(text, expected)
        XCTAssertEqual(text.components(separatedBy: run.title).count - 1, 1)
    }

    func testPlainTextRendersQuickSummaryMetricsAndRejectsUnsupportedRun() throws {
        let metrics = [AnalysisMetric("Наблюдения (N)", 5), AnalysisMetric("Среднее", 12)]
        let run = AnalysisRun(title: DescriptiveStatistics.title, worksheet: "Лист", inputs: ["Измерение"], metrics: metrics)
        let expected = ["Лист", DescriptiveStatistics.title, "Измерение", "Наблюдения (N)\t5", "Среднее\t12"].joined(separator: "\n")
        XCTAssertEqual(try ResultOutputExport.plainText(run), expected)
        var damaged = run
        damaged.minitabOutputText = ["Лишний текст"]
        XCTAssertThrowsError(try ResultOutputExport.plainText(damaged))
    }

    func testPlainTextIncludesWriteRows() throws {
        let run = try describe("WRITE 10 20 30.")
        XCTAssertEqual(try ResultOutputExport.plainText(run), run.worksheet + "\nОтображение данных (WRITE)\n10\t20\t30")
    }

    func testMultilineTextSurvivesTwoProjectOpeningsAndPlainTextExport() throws {
        let book = try DelimitedWorkbook.read(Data("X\n1".utf8), name: "Лист")
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".sigmatab")
        defer { try? FileManager.default.removeItem(at: file) }
        let lines = ["Первая строка", "", "", "  Строка с отступом\nпродолжение  ", ""]
        let runs = ["Выполнение Exec — Test.MTB", SessionCommands.writeTitle].map { title in
            var run = AnalysisRun(title: title, worksheet: "Лист", inputs: [], metrics: [])
            run.minitabOutputText = lines
            return run
        }
        var project = SigmaProject(workbook: book, runs: runs)
        for _ in 0..<2 {
            try project.encode().write(to: file, options: .atomic)
            project = try WorkbookReading.openProject(file)
            XCTAssertEqual(project.runs.count, runs.count)
            for (restored, original) in zip(project.runs, runs) {
                XCTAssertEqual(restored.minitabOutputText, lines)
                XCTAssertEqual(try ResultOutputExport.plainText(restored),
                               (["Лист", original.title] + lines).joined(separator: "\n"))
            }
        }
    }

    private func describe(_ command: String) throws -> AnalysisRun {
        let book = try DelimitedWorkbook.read(Data("Измерение\n10\n11\n12\n13\n14\n".utf8), name: "Пример")
        let result = try SessionCommands.execute(command, workbook: book, sheetID: book.sheets[0].id)
        XCTAssertNil(result.issue)
        return try XCTUnwrap(result.reports.first)
    }

    func testDescribePreservesHeaderGraphAndTableInDisplayOrder() throws {
        let run = try describe("DESCRIBE C1;\nGHISTOGRAM.")
        let parts = try ResultOutputExport.prepare(run, source: .current)
        XCTAssertEqual(parts, [.text(run.worksheet), .text(run.title), .text(run.inputs.joined(separator: " · ")),
                               .graph(try XCTUnwrap(run.minitabGraphs?.first)),
                               .text("Таблицы результата"),
                               .table(try XCTUnwrap(run.minitabTables?.first))])
    }

    func testOutdatedAndDeletedSourcesAreIdentified() throws {
        let run = try describe("DESCRIBE C1.")
        XCTAssertTrue(try ResultOutputExport.prepare(run, source: .changed).contains(.text("Данные изменились после этого расчёта")))
        XCTAssertTrue(try ResultOutputExport.prepare(run, source: .removed).contains(.text("Исходный лист удалён")))
    }

    func testUnsupportedDataIsRejectedInsteadOfSilentlyDropped() throws {
        var run = try describe("DESCRIBE C1.")
        run.minitabOutputText = ["Дополнительный раздел"]
        XCTAssertThrowsError(try ResultOutputExport.prepare(run, source: .current))
        run.minitabOutputText = nil
        let original = try XCTUnwrap(run.minitabTables?.first)
        run.minitabTables = [MinitabProjectTable(section: "Неизвестный раздел", title: nil,
                                                  headers: original.headers, rows: original.rows)]
        XCTAssertThrowsError(try ResultOutputExport.prepare(run, source: .current))
        run.minitabTables = nil
        XCTAssertThrowsError(try ResultOutputExport.prepare(run, source: .current))
        let other = AnalysisRun(title: "Другой результат", worksheet: "Лист", inputs: [], metrics: [])
        XCTAssertThrowsError(try ResultOutputExport.prepare(other, source: .current))
    }
}
