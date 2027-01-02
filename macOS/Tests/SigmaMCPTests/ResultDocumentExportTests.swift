import AppKit
import PDFKit
@testable import SigmaCore
import SwiftUI
import XCTest
@testable import CraftSigmaTab

@MainActor
final class ResultDocumentExportTests: XCTestCase {
    func testShiftedRankLocationsAndBoundsSurviveReopeningCopyAndPrint() throws {
        for base in [0x1p50, -0x1p50] {
            let columns = [base, 0.0].enumerated().map { i, offset in
                Column(id: "C\(i+1)", name: "X\(i+1)", kind: .numeric,
                       values: (0..<8).map { Cell.number(offset + Double($0)) })
            }
            let book = Workbook(name: "Ranks", sheets: [Worksheet(id: 1, name: "Data", rowCount: 8, columns: columns)])
            let cases: [(String, [Double])] = [
                ("MANN 0.95 C1 C2.", [3.5, 0, -3, 3]),
                ("WTEST \(base) C1.", [3.5]), ("STEST \(base) C1.", [3.5]),
                ("WINT 95 C1.", [3.5, 1.5, 5.5]), ("SINT 95 C1.", [3.5, 1, 6, 0, 7]),
                ("RUNS C1.", [3.5])
            ]
            for (command, offsets) in cases {
                let output = try SessionCommands.execute(command, workbook: book, sheetID: 1)
                XCTAssertNil(output.issue, command)
                let saved = try SigmaProject.decode(SigmaProject(workbook: book, runs: output.reports).encode())
                XCTAssertEqual(saved.runs, output.reports)
                let run = try XCTUnwrap(saved.runs.first)
                let workspace = Workspace()
                workspace.project = saved
                let pdf = try WorkspaceView(workspace: workspace).printResultDocument(run, project: saved)
                var documents = [try ResultOutputExport.plainText(run), try XCTUnwrap(pdf.string)]
                let blocks = try ResultDocumentExport.blocks(for: run, source: .current)
                for format in [ResultDocumentFormat.html, .rtf] {
                    let type: NSAttributedString.DocumentType = format == .html ? .html : .rtf
                    documents.append(try NSAttributedString(data: format.encode(blocks),
                        options: [.documentType: type], documentAttributes: nil).string)
                }
                for document in documents {
                    let text = document.filter { !$0.isWhitespace }
                    for offset in offsets {
                        let value = AnalysisMetric.reportText(base + offset, precise: true)
                        XCTAssertTrue(text.contains(value.filter { !$0.isWhitespace }), "\(command) \(value) \(text)")
                    }
                }
            }
        }
    }

    func testEquivalencePrintedTablesKeepAdjacentSummaryDecisionsAfterReopening() throws {
        let sheet = Worksheet(id: 1, name: "Study", rowCount: 0, columns: [])
        let book = Workbook(name: sheet.name, sheets: [sheet])
        for method in ["", "TMETHOD;\n"] {
            for (limit, sign) in [(6.313751514675043, ">"), (6.313751514675043.nextUp, "<")] {
                let command = "TOST 2 0 1.4142135623730951 0;\nLLIMIT -\(limit);\nULIMIT \(limit);\nCIALT;\n\(method)TTEST;\nGINTERVAL."
                let output = try SessionCommands.execute(command, workbook: book, sheetID: 1)
                XCTAssertNil(output.issue, command)
                let saved = try SigmaProject.decode(SigmaProject(workbook: book, runs: output.reports).encode())
                let run = try XCTUnwrap(saved.runs.first)
                let tables = try XCTUnwrap(run.minitabTables)
                let selected = try ["Решение", "Проверка гипотез"].map { title in
                    try XCTUnwrap(tables.firstIndex { $0.title == title })
                }
                let p = try XCTUnwrap(tables[selected[0]].rows.first?[2].number)
                XCTAssertTrue(sign == "<" ? p < 0.05 : p > 0.05, command)
                let expected = method.isEmpty ? AnalysisMetric.reportText(p, precise: true) : sign + Cell.number(0.05).text
                let report = SigmaProject.Report(title: "TOST", items: selected.map {
                    .init(.output(runID: run.id, selection: .table($0), caption: ""))
                })
                let workspace = Workspace()
                workspace.project = saved
                let view = ProjectReportView(report: report, project: saved, workspace: workspace, isPrinting: true) { _ in EmptyView() }
                let pages = try view.printDocument()
                let text = try XCTUnwrap(pages.string).filter { !$0.isWhitespace }
                XCTAssertEqual(text.components(separatedBy: expected).count - 1, 3, text)
                XCTAssertTrue(text.contains(AnalysisMetric.reportText(limit, precise: true)), text)
                XCTAssertTrue(text.contains(sign == "<" ? "Эквивалентностьподтверждена" : "Эквивалентностьнеподтверждена"), text)
            }
        }
    }

    func testFBoundaryShowsSameDirectionInTableAndGraphAfterReopening() throws {
        let sheet = Worksheet(id: 1, name: "Study", rowCount: 0, columns: [])
        let book = Workbook(name: sheet.name, sheets: [sheet])
        for (spread, sign) in [(2.679065963989702, ">"), (2.6790659639897023, "<")] {
            let command = "TWOVARIANCES 11 \(spread) 14 1;\nCONF 90.1;\nUSEF;\nGINTERVAL."
            let output = try SessionCommands.execute(command, workbook: book, sheetID: 1)
            XCTAssertNil(output.issue)
            let saved = try SigmaProject.decode(SigmaProject(workbook: book, runs: output.reports).encode())
            let run = try XCTUnwrap(saved.runs.first)
            let expected = sign + " " + Cell.number(0.099).text
            XCTAssertTrue(try ResultOutputExport.plainText(run).contains(expected), command)
            let blocks = try ResultDocumentExport.blocks(for: run, source: .current)
            for format in [ResultDocumentFormat.html, .rtf] {
                let type: NSAttributedString.DocumentType = format == .html ? .html : .rtf
                let text = try NSAttributedString(data: format.encode(blocks), options: [.documentType: type],
                                                  documentAttributes: nil).string
                XCTAssertEqual(text.components(separatedBy: expected).count - 1, 2, text)
            }
            let workspace = Workspace()
            workspace.project = saved
            let pdf = try WorkspaceView(workspace: workspace).printResultDocument(run, project: saved)
            let printed = try XCTUnwrap(pdf.string).filter { !$0.isWhitespace }
            XCTAssertTrue(printed.contains(expected.filter { !$0.isWhitespace }), printed)

            let tables = try XCTUnwrap(run.minitabTables)
            let selected = try ["Проверка гипотезы", "Доверительный интервал для отношения"].map { title in
                try XCTUnwrap(tables.firstIndex { $0.title == title })
            }
            let report = SigmaProject.Report(title: "F", items: selected.map {
                .init(.output(runID: run.id, selection: .table($0), caption: ""))
            })
            let view = ProjectReportView(report: report, project: saved, workspace: workspace, isPrinting: true) { _ in EmptyView() }
            let pages = try view.printDocument()
            let text = try XCTUnwrap(pages.string).filter { !$0.isWhitespace }
            let lower = try XCTUnwrap(tables[selected[1]].rows.first?[2].number)
            XCTAssertTrue(text.contains(expected.filter { !$0.isWhitespace }), text)
            XCTAssertTrue(text.contains(AnalysisMetric.reportText(lower, precise: true).filter { !$0.isWhitespace }), text)
            XCTAssertEqual(lower > 1, sign == "<")
        }
    }

    func testLimitLabelsHideIndependentlyWithoutChangingLinesOrMergedValues() throws {
        let book = try DelimitedWorkbook.read(Data("Count,Zero\n2,0\n4,0\n8,0\n6,0\n10,0".utf8), name: "Labels")
        for command in ["CCHART C1", "ICHART C1", "CCHART C2"] {
            let baseline = try SessionCommands.execute(command + ".", workbook: book, sheetID: 0)
            let chart = try XCTUnwrap(baseline.reports.first?.controlCharts?.first)
            for limits in [0, 1] {
                for center in [0, 1] {
                    let source = command + ";\nCLIMITS;\nLSHOW \(limits);\nCLINE;\nLSHOW \(center)."
                    let output = try SessionCommands.execute(source, workbook: book, sheetID: 0)
                    XCTAssertNil(output.issue, source)
                    let saved = try SigmaProject.decode(SigmaProject(workbook: book, runs: output.reports).encode())
                    let run = try XCTUnwrap(saved.runs.first)
                    XCTAssertEqual(run.controlCharts?.first, chart)
                    let styles = try ControlLineStyles(lines: XCTUnwrap(run.minitabCommandLines))
                    let labels = ControlChartView(series: chart, accent: .blue, interactive: false, lineStyles: styles).borderLabels
                    let text = labels.values.joined(separator: " ")
                    XCTAssertEqual(text.contains("LCL"), limits == 1)
                    XCTAssertEqual(text.contains("UCL"), limits == 1)
                    XCTAssertEqual(text.replacingOccurrences(of: "LCL", with: "").replacingOccurrences(of: "UCL", with: "")
                        .contains(command.hasPrefix("I") ? "X̄" : "C"), center == 1)
                    let count = limits * 2 + center
                    XCTAssertEqual(labels.count, command == "CCHART C2" ? min(1, count) : count)
                }
            }
        }
        for args in ["2", "0 1", "-1", "0;\nLSHOW 1"] {
            let invalid = try SessionCommands.execute("CCHART C1;\nCLINE;\nLSHOW " + args + ".", workbook: book, sheetID: 0)
            XCTAssertNotNil(invalid.issue)
            XCTAssertTrue(invalid.reports.isEmpty)
        }
    }

    func testPairedChartsUseFirstStyleFromColumnsAndFreezeItInTheReport() throws {
        let book = try DelimitedWorkbook.read(Data("Count,Color,Size\n2,2,1\n4,4,2\n8,8,2\n6,6,1\n10,10,1".utf8), name: "I-MR")
        for verb in ["IMRCHART", "CCHART"] {
            let command = "\(verb) C1;\nCLIMITS;\nCOLOR 'Color';\nSIZE C3;\nCLINE;\nCOLOR 4."
            let output = try SessionCommands.execute(command, workbook: book, sheetID: 0)
            XCTAssertNil(output.issue)
            XCTAssertEqual(output.history.first?.text, command)
            let saved = try SigmaProject.decode(SigmaProject(workbook: book, runs: output.reports).encode())
            let run = try XCTUnwrap(saved.runs.first)
            let lines = try XCTUnwrap(run.minitabCommandLines)
            let styles = try ControlLineStyles(lines: lines)
            XCTAssertEqual(styles.limits?.color, 2)
            XCTAssertEqual(styles.limits?.size, 1)
            XCTAssertEqual(styles.center?.color, 4)
            let other = try DelimitedWorkbook.read(Data("Count\n2\n4\n8\n6\n10".utf8), name: "I-MR")
            let replay = try SessionCommands.execute(lines.joined(separator: "\n"), workbook: other, sheetID: 0)
            XCTAssertNil(replay.issue)
            XCTAssertEqual(replay.reports.first?.controlCharts, run.controlCharts)
            let blocks = try ResultDocumentExport.blocks(for: run, source: .removed)
            XCTAssertEqual(blocks.count { if case .image = $0 { return true }; return false }, verb == "IMRCHART" ? 2 : 1)
        }
        for invalid in ["C9", "C3 C2"] {
            let failure = try SessionCommands.execute("CCHART C1;\nCLIMITS;\nCOLOR \(invalid).", workbook: book, sheetID: 0)
            XCTAssertNotNil(failure.issue)
            XCTAssertTrue(failure.reports.isEmpty)
            XCTAssertEqual(failure.workbook, book)
        }
    }

    func testControlLineAttributesSurviveReopeningAndChangeExportWithoutChangingLimits() throws {
        let book = try DelimitedWorkbook.read(Data("Count,Size\n2,20\n4,30\n8,20\n6,30\n10,20".utf8), name: "Defects")
        func report(_ source: String) throws -> AnalysisRun {
            let output = try SessionCommands.execute(source, workbook: book, sheetID: 0)
            XCTAssertNil(output.issue, source)
            let saved = try SigmaProject.decode(SigmaProject(workbook: book, runs: output.reports).encode())
            return try XCTUnwrap(saved.runs.first)
        }
        func image(_ run: AnalysisRun) throws -> Data {
            let blocks = try ResultDocumentExport.blocks(for: run, source: .current)
            return try XCTUnwrap(blocks.compactMap { if case .image(let data) = $0 { return data }; return nil }.first)
        }
        for command in ["CCHART C1", "PCHART C1 20", "PCHART C1 C2", "ICHART C1"] {
            let plain = try report(command + ".")
            let styled = try report(command + ";\nCLIMITS;\nCOLOR 4 2;\nSIZE 2 3;\nCLINE;\nCOLOR 3;\nTYPE 2.")
            let options = try ControlLineStyles(lines: XCTUnwrap(styled.minitabCommandLines))
            XCTAssertEqual(options.limits?.color, 4)
            XCTAssertEqual(options.limits?.size, 2)
            XCTAssertEqual(options.center?.color, 3)
            XCTAssertEqual(options.center?.type, 2)
            XCTAssertEqual(styled.controlCharts, plain.controlCharts)
            let exported = try image(styled)
            XCTAssertNotEqual(try image(plain), exported)
            let bitmap = try XCTUnwrap(NSBitmapImageRep(data: exported))
            var blue = 0, green = 0
            var pixel = [Int](repeating: 0, count: 5)
            for y in 0..<bitmap.pixelsHigh {
                for x in 0..<bitmap.pixelsWide {
                    bitmap.getPixel(&pixel, atX: x, y: y)
                    if pixel[2] > 200 && pixel[0] < 80 && pixel[1] < 80 { blue += 1 }
                    if pixel[1] > 200 && pixel[0] < 180 && pixel[2] < 180 { green += 1 }
                }
            }
            XCTAssertGreaterThan(blue, 100, command)
            XCTAssertGreaterThan(green, 30, command)
        }
        for source in ["CLINE.", "CLIMITS.", "CCHART C1;\nCOLOR 4.", "CCHART C1;\nCLINE;\nTYPE 8.",
                       "ICHART C1;\nCLIMITS;\nSIZE 0.", "CCHART C1;\nCLINE;\nCOLOR 2;\nCOLOR 3."] {
            let output = try SessionCommands.execute(source, workbook: book, sheetID: 0)
            XCTAssertNotNil(output.issue, source)
            XCTAssertTrue(output.reports.isEmpty)
            XCTAssertEqual(output.workbook, book)
        }
    }

    func testControlChartsExportImagesAndMatchingPointTablesAfterReopening() throws {
        let book = try DelimitedWorkbook.read(Data("Count,Part\n2,A\n4,A\n8,B\n6,B\n10,B".utf8), name: "Defects")
        for command in ["DEFTEST 1 1.\nCCHART C1.", "PCHART C1 20.", "IMRCHART C1.", "XRCHART C1 2.",
                        "ZMRCHART C1 C2;\nPROP;\nTEST 1:4.", "ZMRC C1 C2;\nPOOLED.",
                        "MACHART C1 1.", "EWMACHART C1 1.", "CUSUM C1 1;\nTARGET 6.",
                        "VMASK C1 1;\nTARGET 6.", "ZONE C1 1."] {
            let result = try SessionCommands.execute(command, workbook: book, sheetID: 0)
            XCTAssertNil(result.issue, command)
            let project = try SigmaProject.decode(SigmaProject(workbook: book, runs: result.reports).encode())
            var run = try XCTUnwrap(project.runs.first, command)
            let charts = try XCTUnwrap(run.controlCharts, command)
            let blocks = try ResultDocumentExport.blocks(for: run, source: .changed)
            let images = blocks.compactMap { if case .image(let data) = $0 { return NSImage(data: data) }; return nil }
            XCTAssertEqual(images.count, charts.count, command)
            if command.hasPrefix("ZMRC") {
                XCTAssertTrue(ControlChartTables.isShortRun(run.minitabCommandLines ?? []))
                let z = ControlChartView(series: try XCTUnwrap(charts.first), accent: .blue, standardized: true)
                XCTAssertEqual(z.borderLabels[0], "Z̄ 0")
                XCTAssertFalse(ControlChartTables.isShortRun(["ZMRCHARTOTHER C1 C2."]))
            }
            XCTAssertTrue(blocks.contains { if case .text("Данные изменились после этого расчёта") = $0 { return true }; return false })
            for chart in charts {
                let expected = ControlChartTables.table(chart)
                let rows = expected.rows.map { $0.map { $0 == .missing ? "—" : $0.text } }
                XCTAssertTrue(blocks.contains {
                    guard case .headedTable(let headers, let values) = $0 else { return false }
                    return headers == expected.headers && values == rows
                }, command)
            }
            for format in [ResultDocumentFormat.html, .rtf] {
                let text = try XCTUnwrap(String(data: format.encode(blocks), encoding: .utf8))
                let marker = format == .html ? "data:image/png;base64," : "\\pngblip"
                XCTAssertEqual(text.components(separatedBy: marker).count - 1, charts.count, command)
            }
            run.minitabOutputText = ["Unexpected"]
            XCTAssertThrowsError(try ResultDocumentExport.blocks(for: run, source: .current))
            run.minitabOutputText = nil
            run.minitabTables?.append(ControlChartTables.table(charts[0]))
            XCTAssertThrowsError(try ResultDocumentExport.blocks(for: run, source: .current))
            run.minitabTables = []
            XCTAssertThrowsError(try ResultDocumentExport.blocks(for: run, source: .current))
        }
    }

    func testPrintedSessionPlotsExcludeInteractiveControls() throws {
        let book = try DelimitedWorkbook.read(Data("X,Y,Z\n1,1,5\n2,1,3\n3,1,1\n1,2,7\n2,2,5\n3,2,3\n1,3,4\n2,3,6\n3,3,9".utf8), name: "Plots")
        let workspace = Workspace()
        let view = WorkspaceView(workspace: workspace)
        for command in ["LPLOT MEAN(C1) * C2.", "TSPLOT C1.", "ARGRAPH C1 C3.",
                        "CONTOURPLOT C3 * C2 * C1.", "PLTX C3 * C2 * C1.", "SURFACEPLOT C3 * C2 * C1."] {
            let output = try SessionCommands.execute(command, workbook: book, sheetID: book.sheets[0].id)
            XCTAssertNil(output.issue, command)
            let project = SigmaProject(workbook: book, runs: output.reports)
            workspace.project = project
            let run = try XCTUnwrap(output.reports.first)
            let pdf = try view.printResultDocument(run, project: project)
            let text = try XCTUnwrap(pdf.string)
            XCTAssertEqual(pdf.pageCount, 1, command)
            XCTAssertFalse(text.contains("Сохранить PNG"), command)
            XCTAssertFalse(text.contains(ResultOutputExport.tablesHeading), command)
            XCTAssertTrue(text.contains("C1") || text.contains("X"), command)
        }
    }

    func testFullyNestedPrintIncludesVarianceAndExpectedMeanSquares() throws {
        let book = try DelimitedWorkbook.read(Data("Response,Site,Lot\n1,A,1\n3,A,1\n2,A,2\n6,A,2\n4,B,1\n8,B,1\n9,B,2\n7,B,2".utf8), name: "Furnace")
        let output = try SessionCommands.execute("NESTED C1 = C2 C3.", workbook: book, sheetID: book.sheets[0].id)
        let project = SigmaProject(workbook: book, runs: output.reports)
        let workspace = Workspace()
        workspace.project = project
        let run = try XCTUnwrap(output.reports.first)
        let pdf = try WorkspaceView(workspace: workspace).printResultDocument(run, project: project)
        let text = try XCTUnwrap(pdf.string).replacingOccurrences(of: "ĸ", with: "к")
        let report = SigmaProject.Report(title: "Furnace", items: [.init(.analysis(runID: run.id, caption: "Итоги"))])
        let document = try WorkspaceView(workspace: workspace).printProjectReportDocument(report, project: project)
        XCTAssertTrue(document.string?.contains("Итоги") == true)
        for output in [pdf, document] {
            let pages = (0..<output.pageCount).compactMap { output.page(at: $0)?.string }
            XCTAssertTrue(pages.contains { $0.contains("Ожидаемые MS") && $0.contains("Site") && $0.contains("Lot") })
        }
        for title in ["Таблица ANOVA", "Компоненты дисперсии", "Ожидаемые MS", "Ст. откл.", "Коэффициенты"] {
            XCTAssertTrue(text.contains(title), title)
        }
    }

    func testSplitPlotOutputsKeepBothErrorStrataAndInteractionAfterReopen() throws {
        let csv = """
        Yield,Plot,Pressure,Speed
        10,1,1,1
        14,1,1,2
        12,2,1,1
        15,2,1,2
        11,3,1,1
        13,3,1,2
        20,4,2,1
        27,4,2,2
        23,5,2,1
        29,5,2,2
        21,6,2,1
        30,6,2,2
        """
        let book = try DelimitedWorkbook.read(Data(csv.utf8), name: "Split")
        let sheet = book.sheets[0]
        let entry = CraftHelpView.matchingEntries("SPFACTORIAL").first { $0.command == "SPFACTORIAL" }
        let command = try XCTUnwrap(entry?.example)
        let direct = try SessionCommands.execute(command, workbook: book, sheetID: sheet.id)
        XCTAssertNil(direct.issue)
        XCTAssertEqual(direct.workbook, book)
        let run = try XCTUnwrap(direct.reports.first)
        XCTAssertEqual(run.minitabSourceColumns, ["C1", "C2", "C3", "C4"])
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        try command.write(to: root.appendingPathComponent("Split.MTB"), atomically: true, encoding: .utf8)
        let exec = try SessionCommands.execute("EXECUTE 'Split'.", workbook: book, sheetID: sheet.id, execDirectory: root)
        XCTAssertNil(exec.issue)
        XCTAssertEqual(exec.workbook, book)
        let reports = exec.reports.filter { $0.title == SplitPlotANOVA.title }
        XCTAssertEqual(reports.count, 1)
        XCTAssertEqual(reports.first?.minitabTables, run.minitabTables)
        XCTAssertEqual(reports.first?.metrics, run.metrics)
        let invalid = command.replacingOccurrences(of: "WPID C2", with: "WPID C3")
        let rejected = try SessionCommands.execute(invalid, workbook: book, sheetID: sheet.id)
        XCTAssertNotNil(rejected.issue)
        XCTAssertTrue(rejected.reports.isEmpty)
        XCTAssertEqual(rejected.workbook, book)
        let project = try SigmaProject.decode(SigmaProject(workbook: book, runs: [run]).encode())
        let saved = try XCTUnwrap(project.runs.first)
        let blocks = try ResultDocumentExport.blocks(for: saved, source: .current)
        func check(_ text: String) {
            let compact = text.replacingOccurrences(of: "ĸ", with: "к").filter { !$0.isWhitespace }
            for label in ["Ошибкацелыхучастков", "Ошибкаподучастков", "Pressure*Speed", "Yield", "187.5"] {
                XCTAssertTrue(compact.replacingOccurrences(of: ",", with: ".").contains(label), text)
            }
        }
        for format in [ResultDocumentFormat.html, .rtf] {
            let type: NSAttributedString.DocumentType = format == .html ? .html : .rtf
            check(try NSAttributedString(data: format.encode(blocks), options: [.documentType: type],
                                         documentAttributes: nil).string)
        }
        let workspace = Workspace()
        workspace.project = project
        let pdf = try WorkspaceView(workspace: workspace).printResultDocument(saved, project: project)
        check(try XCTUnwrap(pdf.string))
    }

    func testReopenedSummaryExportsQuartiles() throws {
        let book = try DelimitedWorkbook.read(Data("Value\n2\n4\n6\n8\n10\n12\n14\n".utf8), name: "Pilot")
        let sheet = book.sheets[0]
        let metrics = try Statistics.describe(sheet.columns[0].numbers).metrics
        let run = AnalysisRun(title: DescriptiveStatistics.title, worksheet: sheet.name, worksheetID: sheet.id,
                              worksheetRevision: sheet.dataRevision, inputs: ["Value"], parameters: [], metrics: metrics)
        let old = AnalysisRun(title: run.title, worksheet: sheet.name, worksheetID: sheet.id,
                              worksheetRevision: sheet.dataRevision, inputs: ["Value"], parameters: [],
                              metrics: metrics.filter { !$0.name.contains("квартиль") })
        let project = try SigmaProject.decode(SigmaProject(workbook: book, runs: [run, old]).encode())
        XCTAssertEqual(project.runs[1].metrics, old.metrics)
        XCTAssertEqual(project.runs[0].metrics, metrics)
        let blocks = try ResultDocumentExport.blocks(for: project.runs[0], source: .current)
        for format in [ResultDocumentFormat.html, .rtf] {
            let type: NSAttributedString.DocumentType = format == .html ? .html : .rtf
            let text = try NSAttributedString(data: format.encode(blocks), options: [.documentType: type],
                                              documentAttributes: nil).string
            let cells = text.split(whereSeparator: \.isNewline)
            for (label, expected) in [("Первый квартиль (Q1)", "4"), ("Третий квартиль (Q3)", "12")] {
                let values = zip(cells, cells.dropFirst()).filter { $0.0 == label }.map { String($0.1) }
                XCTAssertEqual(values, [expected], "\(format.rawValue) \(label)")
            }
        }
    }

    func testImportedProbabilityPlotExportsAfterReopening() throws {
        guard let root = ProcessInfo.processInfo.environment["MINITAB_SAMPLES"] else {
            throw XCTSkip("MINITAB_SAMPLES is not set")
        }
        _ = NSApplication.shared
        let file = URL(fileURLWithPath: root).appendingPathComponent(
            "releases/20261218_D60_D63_ACCEPTANCE/D60-D63-Graph-1218.MPX")
        let project = try SigmaProject.decode(WorkbookReading.openProject(file).encode())
        var run = try XCTUnwrap(project.runs.first { $0.minitabCommandLines?.first?.hasPrefix("PPLOT ") == true })
        let plot = try XCTUnwrap(run.minitabGraphs?.first?.probabilityPlots?.first)
        XCTAssertEqual(plot.limits?.lower.count, 229)
        XCTAssertEqual(plot.yScale?.ticks.count, 13)
        let blocks = try ResultDocumentExport.blocks(for: run, source: .current)
        let images = blocks.compactMap { if case .image(let data) = $0 { return data }; return nil }
        XCTAssertEqual(images.count, 1)
        XCTAssertNotNil(images.first.flatMap(NSImage.init(data:)))
        for format in [ResultDocumentFormat.html, .rtf] {
            let bytes = try format.encode(blocks)
            let text = try XCTUnwrap(String(data: bytes, encoding: .utf8))
            XCTAssertTrue(text.contains(format == .html ? "data:image/png;base64," : "\\pngblip"))
        }
        run.minitabGraphs?[0].probabilityPlots = []
        XCTAssertThrowsError(try ResultDocumentExport.blocks(for: run, source: .current))
        run.minitabGraphs?[0].probabilityPlots = [plot, plot]
        XCTAssertThrowsError(try ResultDocumentExport.blocks(for: run, source: .current))
    }

    func testImportedScatterPlotsExportsAfterReopening() throws {
        guard let root = ProcessInfo.processInfo.environment["MINITAB_SAMPLES"] else {
            throw XCTSkip("MINITAB_SAMPLES is not set")
        }
        _ = NSApplication.shared
        let file = URL(fileURLWithPath: root).appendingPathComponent(
            "releases/20261218_D54_D58_ACCEPTANCE/D54-D58-Graph-1218.MPX")
        let project = try SigmaProject.decode(WorkbookReading.openProject(file).encode())
        for verb in ["PLOT", "MATRIXPLOT", "BUBBLEPLOT"] {
            var run = try XCTUnwrap(project.runs.first { $0.minitabCommandLines?.first?.hasPrefix(verb + " ") == true })
            let blocks = try ResultDocumentExport.blocks(for: run, source: .current)
            let images = blocks.compactMap { if case .image(let data) = $0 { return data }; return nil }
            XCTAssertEqual(images.count, 1)
            XCTAssertNotNil(images.first.flatMap(NSImage.init(data:)))
            for format in [ResultDocumentFormat.html, .rtf] {
                let bytes = try format.encode(blocks)
                let text = try XCTUnwrap(String(data: bytes, encoding: .utf8))
                XCTAssertTrue(text.contains(format == .html ? "data:image/png;base64," : "\\pngblip"))
            }
            run.minitabGraphs?[0].tables?.append(.init(section: "Unknown", title: nil, headers: ["X"], rows: [[.number(42)]]))
            XCTAssertThrowsError(try ResultDocumentExport.blocks(for: run, source: .current))
        }
    }

    func testTreeNetPanelsPrintTogetherWithFootnote() throws {
        guard let path = ProcessInfo.processInfo.environment["MINITAB_MARS_PROJECT"] else {
            throw XCTSkip("MINITAB_MARS_PROJECT is not set")
        }
        _ = NSApplication.shared
        let project = try WorkbookReading.openProject(URL(fileURLWithPath: path))
        let graphs = project.runs.flatMap { $0.minitabGraphs ?? [] }.filter { $0.xy?.series.count == 4 }
        XCTAssertEqual(graphs.count, 2)
        for graph in graphs {
            let pdf = try WorkspacePrinting.report(MinitabImportedGraphView(graph: graph))
            XCTAssertEqual(pdf.pageCount, 1)
            let words = try XCTUnwrap(pdf.string)
            XCTAssertEqual(words.components(separatedBy: "Mold Temperature").count - 1, 4)
            XCTAssertTrue(words.contains("Panel variable: Machine"))
            XCTAssertFalse(words.contains("…"))
        }
    }

    func testTreeNetPrintIncludesLastMachineLabel() throws {
        guard let path = ProcessInfo.processInfo.environment["MINITAB_MARS_PROJECT"] else {
            throw XCTSkip("MINITAB_MARS_PROJECT is not set")
        }
        _ = NSApplication.shared
        let project = try WorkbookReading.openProject(URL(fileURLWithPath: path))
        let graphs = project.runs.flatMap { $0.minitabGraphs ?? [] }.filter { $0.timeSeries?.timeAxis == "Machine" }
        XCTAssertEqual(graphs.count, 2)
        for graph in graphs {
            let pdf = try WorkspacePrinting.report(MinitabImportedGraphView(graph: graph))
            let words = try XCTUnwrap(pdf.string).split(whereSeparator: { $0.isWhitespace })
            for label in ["1", "2", "3", "4"] {
                XCTAssertTrue(words.contains(Substring(label)), "Missing Machine label \(label)")
            }
        }
    }

    func testDistributionPlotPrintKeepsTailHeadingWithProbabilities() throws {
        _ = NSApplication.shared
        let workspace = Workspace()
        workspace.openDemo()
        let book = try XCTUnwrap(workspace.project?.workbook)
        for (region, bounds, title, mass, count) in [(2, "1", "Левый хвост", "0,841344", 1),
                                                     (3, "-1", "Оба хвоста", "0,158655", 2)] {
            let command = "DPLOT;\nDISTRIBUTION;\nNORMAL 0 1;\nSHADE \(region);\nSHTYPE 2;\nSHVALUE \(bounds)."
            let result = try SessionCommands.execute(command, workbook: book, sheetID: book.sheets[0].id)
            XCTAssertNil(result.issue)
            let run = try XCTUnwrap(result.reports.first)
            let project = SigmaProject(workbook: book, runs: [run])
            workspace.project = project
            let pdf = try WorkspaceView(workspace: workspace).printResultDocument(run, project: project)
            let pages = (0..<pdf.pageCount).compactMap { pdf.page(at: $0)?.string }
            let summary = try XCTUnwrap(pages.first { $0.contains(title) }, "\(pages)")
            XCTAssertTrue(summary.contains("Вероятность"))
            let normalized = summary.replacingOccurrences(of: ".", with: ",")
            XCTAssertEqual(normalized.components(separatedBy: mass).count - 1, count, summary)
        }
    }

    func testImportedDistributionPlotRendersPrintsAndExportsDocuments() throws {
        guard let path = ProcessInfo.processInfo.environment["SIGMATAB_D65_NATIVE"] else {
            throw XCTSkip("SIGMATAB_D65_NATIVE is not set")
        }
        _ = NSApplication.shared
        let project = try WorkbookReading.openProject(URL(fileURLWithPath: path))
        let run = try XCTUnwrap(project.runs.first { $0.minitabGraphs?.first?.distributionPlot?.shadeLabels.contains { $0.text == "0,7" } == true })
        let graph = try XCTUnwrap(run.minitabGraphs?.first)
        let view = MinitabImportedGraphView(graph: graph).frame(width: 720)
        let pdf = try WorkspacePrinting.report(view)
        let words = try XCTUnwrap(pdf.string)
        for label in ["Distribution Plot", "Normal", "0,7", "0,8416", "-1,282"] {
            XCTAssertTrue(words.contains(label), words)
        }
        let image = try ResultGraphExport.png(graph)
        XCTAssertNotNil(NSImage(data: image))
        let folder = ProcessInfo.processInfo.environment["SIGMATAB_D65_DOCUMENT_OUTPUT"].map { URL(fileURLWithPath: $0) }
        try folder.map { try image.write(to: $0.appendingPathComponent("d65-middle-craft.png")) }
        if let folder, let bytes = pdf.dataRepresentation() {
            try bytes.write(to: folder.appendingPathComponent("d65-middle-craft.pdf"))
        }
        let blocks = try ResultDocumentExport.blocks(for: run, source: .current)
        XCTAssertEqual(blocks.count(where: { if case .image = $0 { return true }; return false }), 1)
        for format in [ResultDocumentFormat.html, .rtf] {
            let bytes = try format.encode(blocks)
            let text = try XCTUnwrap(String(data: bytes, encoding: .utf8))
            XCTAssertTrue(text.contains(format == .html ? "data:image/png;base64," : "\\pngblip"))
        }
    }

    func testImportedECDFRendersPrintsAndExportsDocuments() throws {
        guard let path = ProcessInfo.processInfo.environment["SIGMATAB_D64_NATIVE"] else {
            throw XCTSkip("SIGMATAB_D64_NATIVE is not set")
        }
        _ = NSApplication.shared
        let project = try WorkbookReading.openProject(URL(fileURLWithPath: path))
        let run = try XCTUnwrap(project.runs.first { $0.title.hasPrefix("Empirical CDF") })
        let graph = try XCTUnwrap(run.minitabGraphs?.first)
        let workspace = Workspace()
        workspace.project = project
        let view = WorkspaceView(workspace: workspace)
        let active = try view.printResultDocument(run, project: project)
        XCTAssertEqual(active.pageCount, 1)
        let report = SigmaProject.Report(title: "ECDF", items: [.init(.analysis(runID: run.id, caption: ""))])
        for document in [active,
                         try view.printProjectReportDocument(report, project: project)] {
            let pages = (0..<document.pageCount).compactMap { document.page(at: $0)?.string }
            XCTAssertTrue(pages.contains { $0.contains("Percent") && $0.contains("C1") && $0.contains("1; 3")
                && $0.replacingOccurrences(of: ",", with: ".").contains("12.25")
                && $0.replacingOccurrences(of: ",", with: ".").contains("11.5") }, pages.description)
        }
        let pdf = try WorkspacePrinting.report(MinitabImportedGraphView(graph: graph).frame(width: 720))
        let words = try XCTUnwrap(pdf.string)
        for label in ["Empirical CDF of C1", "Normal", "Percent", "12.25", "1; 3"] {
            XCTAssertTrue(words.replacingOccurrences(of: ",", with: ".").contains(label), words)
        }
        XCTAssertFalse(words.contains("Нормальное распределение"))
        let image = try ResultGraphExport.png(graph)
        XCTAssertNotNil(NSImage(data: image))
        let folder = ProcessInfo.processInfo.environment["SIGMATAB_D64_DOCUMENT_OUTPUT"].map { URL(fileURLWithPath: $0) }
        try folder.map { try image.write(to: $0.appendingPathComponent("d64-import-craft.png")) }
        let blocks = try ResultDocumentExport.blocks(for: run, source: .current)
        XCTAssertEqual(blocks.count(where: { if case .image = $0 { return true }; return false }), 1)
        for format in [ResultDocumentFormat.html, .rtf] {
            let bytes = try format.encode(blocks)
            let text = try XCTUnwrap(String(data: bytes, encoding: .utf8))
            XCTAssertTrue(text.contains(format == .html ? "data:image/png;base64," : "\\pngblip"))
            try folder.map { try bytes.write(to: $0.appendingPathComponent("d64-import-craft.\(format.rawValue)")) }
        }
    }

    func testWideCapabilityHistogramShowsBothLimitsAfterReopening() throws {
        _ = NSApplication.shared
        let s = 0x1p1020
        let columns = (1...2).map { i in
            let unit = Double(i) * s
            return Column(id: "C\(i)", name: "X\(i)", kind: .numeric, values: [-unit, 0, unit, 0].map(Cell.number))
        }
        let sheet = Worksheet(id: 1, name: "Wide", rowCount: 4, columns: columns)
        let book = Workbook(name: sheet.name, sheets: [sheet])
        for command in ["CAPA C1 2", "MCAPA C1-C2;\nSIZE 2"] {
            let text = command + ";\nLSPEC \(-9*s);\nUSPEC \(9*s)" + (command.hasPrefix("M") ? ";\nGHISTOGRAM." : ".")
            let output = try SessionCommands.execute(text, workbook: book, sheetID: 1)
            XCTAssertNil(output.issue)
            let project = SigmaProject(workbook: output.workbook, runs: output.reports)
            let saved = try SigmaProject.decode(project.encode())
            XCTAssertEqual(saved, project)
            let fits = saved.runs.compactMap(\.normalCapability)
            XCTAssertEqual(fits.count, command.hasPrefix("M") ? 2 : 1)
            if fits.count == 2 {
                let shared = try XCTUnwrap(fits.first?.histogramScale)
                XCTAssertEqual(shared, fits.last?.histogramScale)
                XCTAssertLessThan(shared.minimum, -9 * s)
                XCTAssertGreaterThan(shared.maximum, 9 * s)
            }
            for fit in fits {
                let view = CapabilityHistogram(result: fit, accent: .blue).frame(width: 720)
                    .fixedSize(horizontal: false, vertical: true).background(.white).environment(\.colorScheme, .light)
                let renderer = ImageRenderer(content: view)
                renderer.scale = 1
                let bitmap = try XCTUnwrap(renderer.nsImage?.tiffRepresentation.flatMap(NSBitmapImageRep.init(data:)))
                if let path = ProcessInfo.processInfo.environment["SIGMATAB_CAPA_PLOT_OUTPUT"] {
                    let png = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
                    try png.write(to: URL(fileURLWithPath: path).appendingPathComponent("CAPA-\(fits.count)-\(fit.inputs[0]).png"))
                }
                var left = 0, right = 0
                var pixel = [Int](repeating: 0, count: 5)
                for x in 0..<bitmap.pixelsWide where x < 120 || x > 560 {
                    for y in 40..<240 {
                        bitmap.getPixel(&pixel, atX: x, y: y)
                        if pixel[0] > 170 && pixel[1] > 60 && pixel[1] < pixel[0] - 25 && pixel[2] < pixel[1] - 30 {
                            if x < 120 { left += 1 } else { right += 1 }
                        }
                    }
                }
                XCTAssertGreaterThan(left, 25, command)
                XCTAssertGreaterThan(right, 25, command)
            }
        }
    }

    func testExtremeECDFCoordinateMappingPreservesRows() throws {
        let transform = ChartXAxisTransform(domain: -1.1e308...1.1e308)
        XCTAssertTrue(transform.isScaled)
        for value in [-1e308, 0, 1e308.nextDown, 1e308] {
            XCTAssertEqual(transform.value(transform.coordinate(value)) / 1e308, value / 1e308, accuracy: 1e-15)
            XCTAssertEqual(transform.value(transform.coordinate(value)), value)
        }
        let ordinary = ChartXAxisTransform(domain: -10...10)
        XCTAssertFalse(ordinary.isScaled)
        XCTAssertEqual(ordinary.value(ordinary.coordinate(3)), 3)
        let values = [Cell.number(-1e308), .number(1e308)]
        let sheet = Worksheet(id: 0, name: "X", rowCount: 2,
                              columns: [Column(id: "C1", name: "X", kind: .numeric, values: values)])
        let output = try SessionCommands.execute("ECDF C1.", workbook: Workbook(name: "X", sheets: [sheet]), sheetID: 0)
        XCTAssertNil(output.issue)
        let plot = try XCTUnwrap(output.reports.first?.minitabTables.flatMap(EmpiricalCDF.init))
        let x = transform.value(transform.coordinate(1e308))
        let hit = EmpiricalCDFView.nearestObservation(series: plot.series, xRange: x...x,
            pointer: CGPoint(x: 95, y: 50), frame: CGRect(x: 0, y: 0, width: 100, height: 100)) { point in
                let low = transform.coordinate(transform.domain.lowerBound)
                let high = transform.coordinate(transform.domain.upperBound)
                return CGPoint(x: (transform.coordinate(point.x) - low) / (high - low) * 100, y: 50)
            }
        XCTAssertEqual(hit?.point.sourceRows, [2])
    }

    func testExtremeNormalECDFExportsImage() throws {
        _ = NSApplication.shared
        for magnitude in [1e-200, 1e155, 1e308] {
            let column = Column(id: "C1", name: "X", kind: .numeric, values: [.number(-magnitude), .number(magnitude)])
            let sheet = Worksheet(id: 0, name: "X", rowCount: 2, columns: [column])
            let run = try SessionCommands.execute("ECDF C1;\nDISTRIBUTION;\nNORMAL.",
                workbook: Workbook(name: "X", sheets: [sheet]), sheetID: 0)
            XCTAssertNil(run.issue, "magnitude=\(magnitude)")
            let report = try XCTUnwrap(run.reports.first)
            let tables = try XCTUnwrap(report.minitabTables)
            let images = try ResultGraphExport.ecdf(tables, inputs: report.inputs)
            XCTAssertNotNil(images.first.flatMap(NSImage.init(data:)), "magnitude=\(magnitude)")
            let plot = try XCTUnwrap(EmpiricalCDF(tables: tables))
            let pdf = try WorkspacePrinting.report(EmpiricalCDFView(plot: plot, inputs: report.inputs, brushing: nil))
            XCTAssertTrue((pdf.string ?? "").contains(magnitude < 1 ? "E-200" : magnitude > 1e200 ? "E308" : "E155"))
            if let folder = ProcessInfo.processInfo.environment["SIGMATAB_ECDF_RANGE_IMAGES"], let image = images.first {
                try image.write(to: URL(fileURLWithPath: folder).appendingPathComponent("ecdf-\(magnitude).png"))
            }
        }
        let maximum = Double.greatestFiniteMagnitude
        let sheet = Worksheet(id: 0, name: "X", rowCount: 2,
            columns: [Column(id: "C1", name: "X", kind: .numeric, values: [.number(-maximum), .number(maximum)])])
        let run = try SessionCommands.execute("ECDF C1.", workbook: Workbook(name: "X", sheets: [sheet]), sheetID: 0)
        XCTAssertNil(run.issue)
        let report = try XCTUnwrap(run.reports.first)
        let image = try XCTUnwrap(ResultGraphExport.ecdf(XCTUnwrap(report.minitabTables), inputs: report.inputs).first)
        XCTAssertNotNil(NSImage(data: image))
    }

    func testExtremeECDFManualTicksAndReferenceLinesExport() throws {
        _ = NSApplication.shared
        let sheet = Worksheet(id: 0, name: "X", rowCount: 2,
            columns: [Column(id: "C1", name: "X", kind: .numeric, values: [.number(-1e308), .number(1e308)])])
        let command = "ECDF C1;\nSCALE 1;\nMIN -1.1e308;\nMAX 1.1e308;\nTICK -1e308 0 1e308;\nNMINOR 1;\nHDISPLAY 1 1 1 1;\nMGRID 1;\nREFERENCE 1 -5e307 5e307."
        let run = try SessionCommands.execute(command, workbook: Workbook(name: "X", sheets: [sheet]), sheetID: 0)
        XCTAssertNil(run.issue)
        let report = try XCTUnwrap(run.reports.first)
        let tables = try XCTUnwrap(report.minitabTables)
        let plot = try XCTUnwrap(EmpiricalCDF(tables: tables))
        XCTAssertEqual(plot.xTicks, [-1e308, 0, 1e308])
        XCTAssertEqual(plot.xReferenceLines, [-5e307, 5e307])
        XCTAssertEqual(plot.xDomain, -1.1e308...1.1e308)
        let image = try XCTUnwrap(ResultGraphExport.ecdf(tables, inputs: report.inputs).first)
        XCTAssertNotNil(NSImage(data: image))
        if let folder = ProcessInfo.processInfo.environment["SIGMATAB_ECDF_RANGE_IMAGES"] {
            try image.write(to: URL(fileURLWithPath: folder).appendingPathComponent("manual-axis.png"))
        }
        let pdf = try WorkspacePrinting.report(EmpiricalCDFView(plot: plot, inputs: report.inputs, brushing: nil))
        let text = try XCTUnwrap(pdf.string)
        XCTAssertTrue(text.contains("E308"))
        XCTAssertTrue(text.contains("E307"))
        let project = SigmaProject(workbook: run.workbook, runs: run.reports)
        let restored = try SigmaProject.decode(project.encode())
        let copied = try XCTUnwrap(restored.runs.first?.minitabTables.flatMap(EmpiricalCDF.init))
        XCTAssertEqual(copied.xTicks, plot.xTicks)
        XCTAssertEqual(copied.xReferenceLines, plot.xReferenceLines)
        let path = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: path) }
        try MinitabProjectWriting.encode(project).write(to: path)
        let reopened = try WorkbookReading.openProject(path)
        let exchange = try XCTUnwrap(reopened.runs.first?.minitabTables.flatMap(EmpiricalCDF.init))
        XCTAssertEqual(exchange.xTicks, plot.xTicks)
        XCTAssertEqual(exchange.xReferenceLines, plot.xReferenceLines)
        XCTAssertEqual(exchange.xDomain, plot.xDomain)
    }

    func testImportedMarginalPlotExportsHTMLAndRTF() throws {
        guard let path = ProcessInfo.processInfo.environment["SIGMATAB_D59_NATIVE"] else {
            throw XCTSkip("SIGMATAB_D59_NATIVE is not set")
        }
        _ = NSApplication.shared
        let project = try WorkbookReading.openProject(URL(fileURLWithPath: path))
        let restored = try SigmaProject.decode(project.encode())
        for (index, saved) in [project, restored].enumerated() {
            let run = try XCTUnwrap(saved.runs.first)
            let blocks = try ResultDocumentExport.blocks(for: run, source: .current)
            let images = blocks.compactMap { if case .image(let data) = $0 { return data }; return nil }
            XCTAssertEqual(images.count, 1)
            XCTAssertNotNil(images.first.flatMap(NSImage.init(data:)))
            for format in [ResultDocumentFormat.html, .rtf] {
                let bytes = try format.encode(blocks)
                let text = try XCTUnwrap(String(data: bytes, encoding: .utf8))
                XCTAssertTrue(text.contains(format == .html ? "data:image/png;base64," : "\\pngblip"))
                if let folder = ProcessInfo.processInfo.environment["SIGMATAB_D59_DOCUMENT_OUTPUT"] {
                    try bytes.write(to: URL(fileURLWithPath: folder).appendingPathComponent("D59-\(index).\(format.rawValue)"),
                                    options: .withoutOverwriting)
                }
            }
        }
    }

    func testImportedMarginalPlotRendersAndPrints() throws {
        guard let path = ProcessInfo.processInfo.environment["SIGMATAB_D59_NATIVE"] else {
            throw XCTSkip("SIGMATAB_D59_NATIVE is not set")
        }
        _ = NSApplication.shared
        let project = try WorkbookReading.openProject(URL(fileURLWithPath: path))
        let graph = try XCTUnwrap(project.runs.flatMap { $0.minitabGraphs ?? [] }.first)
        XCTAssertEqual(graph.marginalHistogram, true)
        let plot = try XCTUnwrap(MarginalPlot(importedGraph: graph))
        XCTAssertEqual(MarginalPlotView.automaticTicks(in: plot.x.domain), [0, 5, 10, 15, 20, 25])
        XCTAssertEqual(MarginalPlotView.automaticTicks(in: plot.y.domain), [11, 11.5, 12, 12.5])
        var custom = graph
        custom.xy?.xTicks = [1, 4, 9, 15, 22, 25]
        let customPlot = try XCTUnwrap(MarginalPlot(importedGraph: custom))
        let customPDF = try WorkspacePrinting.report(MarginalPlotView(plot: customPlot, accent: .blue, isDocumentImage: true))
        let words = Set(try XCTUnwrap(customPDF.string).components(separatedBy: .whitespacesAndNewlines))
        for value in ["1", "4", "9", "15", "22", "25"] { XCTAssertTrue(words.contains(value), value) }
        if let folder = ProcessInfo.processInfo.environment["SIGMATAB_D59_TICK_SAMPLE"] {
            let page = try XCTUnwrap(customPDF.page(at: 0))
            let image = page.thumbnail(of: NSSize(width: 842, height: 595), for: .mediaBox)
            let bitmap = try XCTUnwrap(image.tiffRepresentation.flatMap(NSBitmapImageRep.init(data:)))
            try XCTUnwrap(bitmap.representation(using: .png, properties: [:])).write(to: URL(fileURLWithPath: folder).appendingPathComponent("custom-ticks.png"))
        }
        let view = MinitabImportedGraphView(graph: graph).frame(width: 720)
        let pdf = try WorkspacePrinting.report(view)
        XCTAssertEqual(pdf.pageCount, 1)
        let text = try XCTUnwrap(pdf.string)
        for label in ["C1", "C2"] {
            XCTAssertTrue(text.contains(label), label)
        }
        let renderer = ImageRenderer(content: view.fixedSize(horizontal: false, vertical: true)
            .background(.white).environment(\.colorScheme, .light))
        renderer.scale = 1
        let bitmap = try XCTUnwrap(renderer.nsImage?.tiffRepresentation.flatMap(NSBitmapImageRep.init(data:)))
        XCTAssertGreaterThan(bitmap.pixelsWide, 0)
        XCTAssertGreaterThan(bitmap.pixelsHigh, 0)
        if let folder = ProcessInfo.processInfo.environment["SIGMATAB_D59_RENDER_OUTPUT"] {
            let destination = URL(fileURLWithPath: folder).appendingPathComponent("D59-import-render.png")
            try XCTUnwrap(bitmap.representation(using: .png, properties: [:])).write(to: destination, options: .withoutOverwriting)
            let dark = ImageRenderer(content: view.fixedSize(horizontal: false, vertical: true)
                .background(.black).environment(\.colorScheme, .dark))
            dark.scale = 1
            let darkBitmap = try XCTUnwrap(dark.nsImage?.tiffRepresentation.flatMap(NSBitmapImageRep.init(data:)))
            try XCTUnwrap(darkBitmap.representation(using: .png, properties: [:])).write(
                to: URL(fileURLWithPath: folder).appendingPathComponent("D59-import-dark.png"), options: .withoutOverwriting)
            XCTAssertTrue(pdf.write(to: URL(fileURLWithPath: folder).appendingPathComponent("D59-import-print.pdf")))
        }
    }

    func testImportedMarginalReferenceColorsAppearInExport() throws {
        guard let path = ProcessInfo.processInfo.environment["SIGMATAB_D59_NATIVE"] else {
            throw XCTSkip("SIGMATAB_D59_NATIVE is not set")
        }
        _ = NSApplication.shared
        let project = try WorkbookReading.openProject(URL(fileURLWithPath: path))
        var run = try XCTUnwrap(project.runs.first)
        run.minitabGraphs?[0].xy?.xReferenceValues = [7]
        run.minitabGraphs?[0].xy?.xReferenceColors = ["ff0000ff"]
        run.minitabGraphs?[0].xy?.xReferenceLabels = [.init(text: "Optimal = 89.92", color: "515151ff")]
        run.minitabGraphs?[0].xy?.yReferenceValues = [11.5]
        run.minitabGraphs?[0].xy?.yReferenceColors = ["00a000ff"]
        run.minitabGraphs?[0].xy?.yReferenceLabels = [.init(text: "2.228", color: "931313ff")]
        let labeledGraph = try XCTUnwrap(run.minitabGraphs?.first)
        let pdf = try WorkspacePrinting.report(MinitabImportedGraphView(graph: labeledGraph))
        let printedText = try XCTUnwrap(pdf.string)
        XCTAssertTrue(printedText.contains("Optimal = 89.92"))
        XCTAssertTrue(printedText.contains("2.228"))
        let blocks = try ResultDocumentExport.blocks(for: run, source: .current)
        let image = try XCTUnwrap(blocks.compactMap { if case .image(let data) = $0 { return data }; return nil }.first)
        let bitmap = try XCTUnwrap(NSBitmapImageRep(data: image))
        var red = 0, green = 0
        for y in 0..<bitmap.pixelsHigh {
            for x in 0..<bitmap.pixelsWide {
                var pixel = [Int](repeating: 0, count: 5)
                bitmap.getPixel(&pixel, atX: x, y: y)
                if pixel[0] > 180 && pixel[1] < 120 && pixel[2] < 120 { red += 1 }
                if pixel[1] > 80 && pixel[1] > pixel[0] + 40 && pixel[1] > pixel[2] + 40 { green += 1 }
            }
        }
        XCTAssertGreaterThan(red, 10)
        XCTAssertGreaterThan(green, 10)
        let graph = try XCTUnwrap(run.minitabGraphs?.first)
        let dark = ImageRenderer(content: MinitabImportedGraphView(graph: graph).frame(width: 720)
            .fixedSize(horizontal: false, vertical: true).background(.black).environment(\.colorScheme, .dark))
        dark.scale = 1
        let darkBitmap = try XCTUnwrap(dark.nsImage?.tiffRepresentation.flatMap(NSBitmapImageRep.init(data:)))
        var darkGreen = 0
        for y in 0..<darkBitmap.pixelsHigh {
            for x in 0..<darkBitmap.pixelsWide {
                var pixel = [Int](repeating: 0, count: 5)
                darkBitmap.getPixel(&pixel, atX: x, y: y)
                if pixel[1] > 80 && pixel[1] > pixel[0] + 40 && pixel[1] > pixel[2] + 40 { darkGreen += 1 }
            }
        }
        XCTAssertGreaterThan(darkGreen, 10)
        if let folder = ProcessInfo.processInfo.environment["SIGMATAB_D59_REFERENCE_OUTPUT"] {
            try image.write(to: URL(fileURLWithPath: folder).appendingPathComponent("reference-colors.png"))
        }
        run.minitabGraphs?[0].xy?.marginalReferencesIncomplete = true
        XCTAssertThrowsError(try ResultDocumentExport.blocks(for: run, source: .current))
        let invalid = try XCTUnwrap(run.minitabGraphs?.first)
        let warning = try WorkspacePrinting.report(MinitabImportedGraphView(graph: invalid).frame(width: 720))
        XCTAssertTrue(try XCTUnwrap(warning.string).contains("неполные опорные линии или подписи"))
    }

    func testImportedMarginalLongReferenceLabelsAreNotTruncatedInPDF() throws {
        guard let path = ProcessInfo.processInfo.environment["SIGMATAB_D59_NATIVE"] else {
            throw XCTSkip("SIGMATAB_D59_NATIVE is not set")
        }
        _ = NSApplication.shared
        let project = try WorkbookReading.openProject(URL(fileURLWithPath: path))
        var graph = try XCTUnwrap(project.runs.first?.minitabGraphs?.first)
        let text = String(repeating: "ReferenceLabel", count: 20)
        graph.xy?.xReferenceValues = [7]
        graph.xy?.xReferenceLabels = [.init(text: text, color: "515151ff")]
        let yText = String(repeating: "SecondReference", count: 20)
        graph.xy?.yReferenceValues = [11.5]
        graph.xy?.yReferenceLabels = [.init(text: yText, color: "931313ff")]
        let pdf = try WorkspacePrinting.report(MinitabImportedGraphView(graph: graph).frame(width: 720))
        let printed = (pdf.string ?? "").filter { !$0.isWhitespace }
        XCTAssertTrue(printed.contains(text), pdf.string ?? "")
        XCTAssertTrue(printed.contains(yText), pdf.string ?? "")
        XCTAssertTrue(printed.contains("X·7:") && (printed.contains("Y·11,5:") || printed.contains("Y·11.5:")), printed)
        let page = try XCTUnwrap(pdf.page(at: 0))
        let selection = try XCTUnwrap(pdf.findString("ReferenceLabel", withOptions: []).first)
        XCTAssertTrue(page.bounds(for: .mediaBox).insetBy(dx: 28, dy: 28).contains(selection.bounds(for: page)), "\(selection.bounds(for: page))")
        if let folder = ProcessInfo.processInfo.environment["SIGMATAB_D59_LONG_LABEL_OUTPUT"] {
            try XCTUnwrap(pdf.dataRepresentation()).write(to: URL(fileURLWithPath: folder).appendingPathComponent("long-label.pdf"))
        }
    }

    func testImportedMarginalNearbyReferenceLabelsDoNotOverlapInPDF() throws {
        guard let path = ProcessInfo.processInfo.environment["SIGMATAB_D59_NATIVE"] else {
            throw XCTSkip("SIGMATAB_D59_NATIVE is not set")
        }
        _ = NSApplication.shared
        let project = try WorkbookReading.openProject(URL(fileURLWithPath: path))
        var graph = try XCTUnwrap(project.runs.first?.minitabGraphs?.first)
        graph.xy?.xReferenceValues = [7, 7.05]
        graph.xy?.xReferenceLabels = [.init(text: "First X label", color: "515151ff"), .init(text: "Second X label", color: "515151ff")]
        graph.xy?.yReferenceValues = [11.5, 11.51]
        graph.xy?.yReferenceLabels = [.init(text: "First Y label", color: "931313ff"), .init(text: "Second Y label", color: "931313ff")]
        let pdf = try WorkspacePrinting.report(MinitabImportedGraphView(graph: graph).frame(width: 720))
        let page = try XCTUnwrap(pdf.page(at: 0))
        for (first, second) in [("First X label", "Second X label"), ("First Y label", "Second Y label")] {
            let a = try XCTUnwrap(pdf.findString(first, withOptions: []).first).bounds(for: page)
            let b = try XCTUnwrap(pdf.findString(second, withOptions: []).first).bounds(for: page)
            XCTAssertFalse(a.intersects(b), "\(first): \(a); \(second): \(b)")
        }
        graph.xy?.xReferenceValues = [7, 17]
        graph.xy?.yReferenceValues = nil
        graph.xy?.yReferenceLabels = nil
        let separated = try WorkspacePrinting.report(MinitabImportedGraphView(graph: graph).frame(width: 720))
        let text = try XCTUnwrap(separated.string)
        XCTAssertTrue(text.contains("First X label") && text.contains("Second X label"), text)
        XCTAssertFalse(text.contains("X · 7:"), text)
        graph.xy?.yReferenceValues = [11.5]
        graph.xy?.yReferenceLabels = [.init(text: String(repeating: "W", count: 38), color: "931313ff")]
        let compressed = try WorkspacePrinting.report(MinitabImportedGraphView(graph: graph).frame(width: 720))
        let compressedPage = try XCTUnwrap(compressed.page(at: 0))
        let first = try XCTUnwrap(compressed.findString("First X label", withOptions: []).first).bounds(for: compressedPage)
        let second = try XCTUnwrap(compressed.findString("Second X label", withOptions: []).first).bounds(for: compressedPage)
        XCTAssertFalse(first.intersects(second), "Compressed X labels: \(first); \(second)")
        let compressedText = try XCTUnwrap(compressed.string)
        XCTAssertTrue(compressedText.contains("Y · 11,5:") || compressedText.contains("Y · 11.5:"), compressedText)
        XCTAssertFalse(compressedText.contains("X · 7:"), compressedText)
        if let folder = ProcessInfo.processInfo.environment["SIGMATAB_D59_COMPRESSED_OUTPUT"] {
            try XCTUnwrap(compressed.dataRepresentation()).write(to: URL(fileURLWithPath: folder).appendingPathComponent("compressed.pdf"))
        }
    }

    func testImportedMarginalManyReferenceLabelsSurvivePrint() throws {
        guard let path = ProcessInfo.processInfo.environment["SIGMATAB_D59_NATIVE"] else {
            throw XCTSkip("SIGMATAB_D59_NATIVE is not set")
        }
        _ = NSApplication.shared
        let project = try WorkbookReading.openProject(URL(fileURLWithPath: path))
        var graph = try XCTUnwrap(project.runs.first?.minitabGraphs?.first)
        let labels = (0..<50).map { index in
            String(format: "Reference item %03d", index) + ([10, 44].contains(index) ? String(repeating: "LongLabel", count: 20) : "")
        }
        graph.xy?.xReferenceValues = (0..<50).map { 7 + Double($0) / 100 }
        graph.xy?.xReferenceLabels = labels.map { .init(text: $0, color: "515151ff") }
        let pdf = try WorkspacePrinting.report(MinitabImportedGraphView(graph: graph).frame(width: 720))
        let text = (0..<pdf.pageCount).compactMap { pdf.page(at: $0)?.string }.joined(separator: "\n").filter { !$0.isWhitespace }
        for label in labels { XCTAssertTrue(text.contains(label.filter { !$0.isWhitespace }), label) }
        XCTAssertGreaterThan(pdf.pageCount, 1)
        if let folder = ProcessInfo.processInfo.environment["SIGMATAB_D59_LABEL_PAGES_OUTPUT"] {
            try XCTUnwrap(pdf.dataRepresentation()).write(to: URL(fileURLWithPath: folder).appendingPathComponent("fifty-labels.pdf"))
            print("D59 reference labels: \(labels.count), PDF pages: \(pdf.pageCount)")
        }
    }

    func testGenericPrintKeepsMarginalLabelsAcrossPageBoundaries() throws {
        guard let path = ProcessInfo.processInfo.environment["SIGMATAB_D59_NATIVE"] else { throw XCTSkip("SIGMATAB_D59_NATIVE is not set") }
        _ = NSApplication.shared
        let project = try WorkbookReading.openProject(URL(fileURLWithPath: path))
        let original = try XCTUnwrap(project.runs.first?.minitabGraphs?.first)
        for longIndex in 0..<50 {
            var graph = original
            let labels = (0..<50).map { index in
                String(format: "RawReference%03d", index) + (index == longIndex ? String(repeating: "LongLabel", count: 20) : "")
            }
            graph.xy?.xReferenceValues = (0..<50).map { 7 + Double($0) / 100 }
            graph.xy?.xReferenceLabels = labels.map { .init(text: $0, color: "931313ff") }
            let pdf = try WorkspacePrinting.report(MinitabImportedGraphView(graph: graph).frame(width: 720))
            let text = try XCTUnwrap(pdf.string).filter { !$0.isWhitespace }
            XCTAssertTrue(text.contains(labels[longIndex]), "Long row \(longIndex)")
            for index in labels.indices {
                let name = String(format: "RawReference%03d", index)
                XCTAssertEqual(text.components(separatedBy: name).count - 1, 1, "\(longIndex): \(name)")
            }
        }
    }

    func testImportedMarginalAnnotationsAppearInPrintedAndExportedGraph() throws {
        guard let path = ProcessInfo.processInfo.environment["SIGMATAB_D59_NATIVE"] else {
            throw XCTSkip("SIGMATAB_D59_NATIVE is not set")
        }
        _ = NSApplication.shared
        let project = try WorkbookReading.openProject(URL(fileURLWithPath: path))
        var run = try XCTUnwrap(project.runs.first)
        run.minitabGraphs?[0].xy?.subtitles = ["Подзаголовок проверки"]
        run.minitabGraphs?[0].xy?.footnotes = ["Сноска результата"]
        let graph = try XCTUnwrap(run.minitabGraphs?.first)
        let pdf = try WorkspacePrinting.report(MinitabImportedGraphView(graph: graph).frame(width: 720))
        let text = try XCTUnwrap(pdf.string)
        XCTAssertTrue(text.contains("Подзаголовок проверки"))
        XCTAssertTrue(text.contains("Сноска результата"))
        let blocks = try ResultDocumentExport.blocks(for: run, source: .current)
        let images = blocks.compactMap { if case .image(let data) = $0 { return data }; return nil }
        XCTAssertEqual(images.count, 1)
        if let folder = ProcessInfo.processInfo.environment["SIGMATAB_D59_ANNOTATION_OUTPUT"] {
            let directory = URL(fileURLWithPath: folder)
            try XCTUnwrap(images.first).write(to: directory.appendingPathComponent("annotated.png"))
            XCTAssertTrue(pdf.write(to: directory.appendingPathComponent("annotated.pdf")))
        }
        for format in [ResultDocumentFormat.html, .rtf] {
            let data = try format.encode(blocks)
            let document = try XCTUnwrap(String(data: data, encoding: .utf8))
            XCTAssertTrue(document.contains(format == .html ? "data:image/png;base64," : "\\pngblip"))
        }
    }

    func testImportedMarginalAxisFlagsAffectPrintedLabels() throws {
        guard let path = ProcessInfo.processInfo.environment["SIGMATAB_D59_NATIVE"] else {
            throw XCTSkip("SIGMATAB_D59_NATIVE is not set")
        }
        _ = NSApplication.shared
        let project = try WorkbookReading.openProject(URL(fileURLWithPath: path))
        var graph = try XCTUnwrap(project.runs.first?.minitabGraphs?.first)
        graph.xy?.xTicks = [1, 4, 9, 15, 22, 25]
        graph.xy?.xLowDisplay = .init(line: true, majorTicks: true, majorLabels: false, minorTicks: false)
        graph.xy?.xHighDisplay = .init(line: true, majorTicks: true, majorLabels: true, minorTicks: false)
        let pdf = try WorkspacePrinting.report(MinitabImportedGraphView(graph: graph).frame(width: 720))
        let words = try XCTUnwrap(pdf.string).components(separatedBy: .whitespacesAndNewlines)
        XCTAssertEqual(words.filter { $0 == "22" }.count, 1)
        graph.xy?.xHighDisplay = .init(line: true, majorTicks: true, majorLabels: false, minorTicks: false)
        let hidden = try WorkspacePrinting.report(MinitabImportedGraphView(graph: graph).frame(width: 720))
        let hiddenWords = try XCTUnwrap(hidden.string).components(separatedBy: .whitespacesAndNewlines)
        XCTAssertFalse(hiddenWords.contains("22"))
    }

    func testImportedMarginalHistogramsMeetPlotFrame() throws {
        guard let path = ProcessInfo.processInfo.environment["SIGMATAB_D59_NATIVE"] else {
            throw XCTSkip("SIGMATAB_D59_NATIVE is not set")
        }
        _ = NSApplication.shared
        let project = try WorkbookReading.openProject(URL(fileURLWithPath: path))
        let graph = try XCTUnwrap(project.runs.flatMap { $0.minitabGraphs ?? [] }.first)
        let view = MinitabImportedGraphView(graph: graph).frame(width: 720)
        let renderer = ImageRenderer(content: view.fixedSize(horizontal: false, vertical: true)
            .background(.white).environment(\.colorScheme, .light))
        renderer.scale = 1
        let bitmap = try XCTUnwrap(renderer.nsImage?.tiffRepresentation.flatMap(NSBitmapImageRep.init(data:)))
        let png = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]).flatMap(NSBitmapImageRep.init(data:)))
        for (x, y) in [(140, 84), (570, 120)] {
            let color = try XCTUnwrap(bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB))
            XCTAssertGreaterThan(color.blueComponent - color.redComponent, 0.1, "Gap near \(x), \(y)")
            // The two native histogram fills are both 7da7d9ff in the saved D59 figure.
            var components = [Int](repeating: 0, count: 5)
            png.getPixel(&components, atX: x, y: y)
            XCTAssertEqual(Array(components.prefix(3)), [125, 167, 217])
        }
        // The original D59 saves neutral gray scale lines on both axes.
        for (x, y) in [(240, 303), (52, 180)] {
            var pixel = [Int](repeating: 0, count: 5)
            png.getPixel(&pixel, atX: x, y: y)
            XCTAssertLessThan(pixel[0], 230, "Missing axis at \(x), \(y)")
            XCTAssertLessThanOrEqual(abs(pixel[0] - pixel[1]), 2, "Non-gray axis at \(x), \(y)")
            XCTAssertLessThanOrEqual(abs(pixel[1] - pixel[2]), 2, "Non-gray axis at \(x), \(y)")
        }
        var customAxes = graph
        customAxes.xy?.xAxisRGBA = "ff0000ff"
        let axisRenderer = ImageRenderer(content: MinitabImportedGraphView(graph: customAxes).frame(width: 720)
            .fixedSize(horizontal: false, vertical: true).background(.white).environment(\.colorScheme, .light))
        axisRenderer.scale = 1
        let axisBitmap = try XCTUnwrap(axisRenderer.nsImage?.tiffRepresentation.flatMap(NSBitmapImageRep.init(data:)))
        let axisPNG = try XCTUnwrap(axisBitmap.representation(using: .png, properties: [:]).flatMap(NSBitmapImageRep.init(data:)))
        var xAxis = [Int](repeating: 0, count: 5)
        var yAxis = [Int](repeating: 0, count: 5)
        axisPNG.getPixel(&xAxis, atX: 240, y: 303)
        axisPNG.getPixel(&yAxis, atX: 52, y: 180)
        XCTAssertGreaterThan(xAxis[0] - xAxis[1], 100)
        XCTAssertLessThanOrEqual(abs(yAxis[0] - yAxis[1]), 2)
        // The original D59 saves a neutral gray grid on both axes.
        for (x, y) in [(97, 150), (90, 230)] {
            var pixel = [Int](repeating: 0, count: 5)
            png.getPixel(&pixel, atX: x, y: y)
            XCTAssertTrue((227...232).contains(pixel[0]), "Unexpected grid color at \(x), \(y): \(pixel)")
            XCTAssertLessThanOrEqual(abs(pixel[0] - pixel[1]), 2, "Non-gray grid at \(x), \(y)")
            XCTAssertLessThanOrEqual(abs(pixel[1] - pixel[2]), 2, "Non-gray grid at \(x), \(y)")
        }
        var customGrid = graph
        customGrid.xy?.xGridRGBA = "ff0000ff"
        let customRenderer = ImageRenderer(content: MinitabImportedGraphView(graph: customGrid).frame(width: 720)
            .fixedSize(horizontal: false, vertical: true).background(.white).environment(\.colorScheme, .light))
        customRenderer.scale = 1
        let customBitmap = try XCTUnwrap(customRenderer.nsImage?.tiffRepresentation.flatMap(NSBitmapImageRep.init(data:)))
        let customPNG = try XCTUnwrap(customBitmap.representation(using: .png, properties: [:]).flatMap(NSBitmapImageRep.init(data:)))
        var xGrid = [Int](repeating: 0, count: 5)
        var yGrid = [Int](repeating: 0, count: 5)
        customPNG.getPixel(&xGrid, atX: 97, y: 150)
        customPNG.getPixel(&yGrid, atX: 90, y: 230)
        XCTAssertGreaterThan(xGrid[0] - xGrid[1], 100)
        XCTAssertTrue((227...232).contains(yGrid[0]))
        XCTAssertLessThanOrEqual(abs(yGrid[0] - yGrid[1]), 2)
        // The single symbol layer in native D59 records MarkerRGBA 0054a6ff.
        var marker = [Int](repeating: 0, count: 5)
        png.getPixel(&marker, atX: 185, y: 99)
        XCTAssertEqual(Array(marker.prefix(3)), [0, 84, 166])
        let dark = ImageRenderer(content: view.fixedSize(horizontal: false, vertical: true)
            .background(.black).environment(\.colorScheme, .dark))
        dark.scale = 1
        let darkBitmap = try XCTUnwrap(dark.nsImage?.tiffRepresentation.flatMap(NSBitmapImageRep.init(data:)))
        let darkPNG = try XCTUnwrap(darkBitmap.representation(using: .png, properties: [:]).flatMap(NSBitmapImageRep.init(data:)))
        func relativeLuminance(_ pixel: [Int]) -> Double {
            func linear(_ value: Int) -> Double {
                let c = Double(value) / 255
                return c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
            }
            return 0.2126 * linear(pixel[0]) + 0.7152 * linear(pixel[1]) + 0.0722 * linear(pixel[2])
        }
        var background = [Int](repeating: 0, count: 5)
        darkPNG.getPixel(&background, atX: 90, y: 150)
        for (x, y) in [(97, 150), (90, 230)] {
            var pixel = [Int](repeating: 0, count: 5)
            darkPNG.getPixel(&pixel, atX: x, y: y)
            let contrast = (relativeLuminance(pixel) + 0.05) / (relativeLuminance(background) + 0.05)
            XCTAssertGreaterThanOrEqual(contrast, 3, "Dark grid at \(x), \(y)")
        }
        darkPNG.getPixel(&marker, atX: 185, y: 99)
        XCTAssertGreaterThan(marker[2], 220)
        var custom = graph
        custom.xy?.markerRGBA = "ff0000ff"
        custom.xy?.markerType = 12
        custom.xy?.markerSize = 2
        let bright = ImageRenderer(content: MinitabImportedGraphView(graph: custom).frame(width: 720)
            .fixedSize(horizontal: false, vertical: true).background(.black).environment(\.colorScheme, .dark))
        bright.scale = 1
        let brightBitmap = try XCTUnwrap(bright.nsImage?.tiffRepresentation.flatMap(NSBitmapImageRep.init(data:)))
        let brightPNG = try XCTUnwrap(brightBitmap.representation(using: .png, properties: [:]).flatMap(NSBitmapImageRep.init(data:)))
        brightPNG.getPixel(&marker, atX: 185, y: 99)
        XCTAssertEqual(Array(marker.prefix(3)), [255, 0, 0])
        brightPNG.getPixel(&marker, atX: 189, y: 99)
        XCTAssertEqual(Array(marker.prefix(3)), [255, 0, 0])
    }

    func testECDFPreservesImportedMinitabDateFormatInPrint() throws {
        _ = NSApplication.shared
        guard let root = ProcessInfo.processInfo.environment["MINITAB_SAMPLES"] else { throw XCTSkip("MINITAB_SAMPLES is not set") }
        let input = URL(fileURLWithPath: root).appendingPathComponent("20261125-analysis-components/arima/AirPassengers.MWX")
        let book = try WorkbookReading.read(input)
        let sheet = try XCTUnwrap(book.sheets.first)
        let column = try XCTUnwrap(sheet.columns.first)
        XCTAssertEqual(column.displayText(for: .number(40_210)), "2010-02")
        let result = try SessionCommands.execute("ECDF C1;\nSCALE 1;\nTICK 40210 41306 42401.", workbook: book, sheetID: sheet.id)
        XCTAssertNil(result.issue)
        let run = try XCTUnwrap(result.reports.first)
        let project = try SigmaProject.decode(SigmaProject(workbook: book, runs: [run]).encode())
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: file) }
        try MinitabProjectWriting.encode(project).write(to: file)
        let reopened = try WorkbookReading.openProject(file)
        for (index, item) in [run, try XCTUnwrap(project.runs.first), try XCTUnwrap(reopened.runs.first)].enumerated() {
            XCTAssertEqual(item.inputs, run.inputs)
            let plot = try XCTUnwrap(item.minitabTables.flatMap(EmpiricalCDF.init(tables:)))
            let pdf = try WorkspacePrinting.report(EmpiricalCDFView(plot: plot, inputs: item.inputs, brushing: nil))
            let text = try XCTUnwrap(pdf.string)
            XCTAssertTrue(text.contains("2010-02"), text)
            XCTAssertFalse(text.contains("2010-02-01"), text)
            XCTAssertTrue(text.contains("Date"), text)
            if let directory = ProcessInfo.processInfo.environment["SIGMATAB_ECDF_FORMAT_SAMPLE"] {
                XCTAssertTrue(pdf.write(to: URL(fileURLWithPath: directory).appendingPathComponent("date-format-\(index).pdf")))
            }
        }
    }

    func testECDFDateAxisPrintsDatesAndExports() throws {
        _ = NSApplication.shared
        let column = Column(id: "C1", name: "Date", kind: .dateSerial,
                            values: [.number(45_292), .number(45_293), .number(45_294)], dateDisplay: .date)
        let book = Workbook(name: "Dates", sheets: [Worksheet(id: 0, name: "Dates", rowCount: 3, columns: [column])])
        let output = try SessionCommands.execute("ECDF C1;\nSCALE 1;\nTICK 45292 45293 45294.", workbook: book, sheetID: 0)
        XCTAssertNil(output.issue)
        let run = try XCTUnwrap(output.reports.first)
        let plot = try XCTUnwrap(run.minitabTables.flatMap(EmpiricalCDF.init(tables:)))
        let pdf = try WorkspacePrinting.report(EmpiricalCDFView(plot: plot, inputs: run.inputs, brushing: nil))
        let printed = try XCTUnwrap(pdf.string)
        for value in [45_292.0, 45_293, 45_294] {
            XCTAssertTrue(printed.contains(column.displayText(for: .number(value))), printed)
        }
        XCTAssertFalse(printed.contains("45292"), printed)
        XCTAssertFalse(try ResultGraphExport.ecdf(try XCTUnwrap(run.minitabTables), inputs: run.inputs).isEmpty)
        let automatic = try XCTUnwrap(SessionCommands.execute("ECDF C1.", workbook: book, sheetID: 0).reports.first)
        let automaticPlot = try XCTUnwrap(automatic.minitabTables.flatMap(EmpiricalCDF.init(tables:)))
        let automaticPDF = try WorkspacePrinting.report(EmpiricalCDFView(plot: automaticPlot, inputs: automatic.inputs, brushing: nil))
        let automaticText = try XCTUnwrap(automaticPDF.string)
            .replacingOccurrences(of: "Среднее: " + column.displayText(for: .number(45_293)), with: "")
        for value in [45_292.0, 45_293, 45_294] {
            let label = column.displayText(for: .number(value))
            XCTAssertEqual(automaticText.components(separatedBy: label).count - 1, 1, automaticText)
        }
        let fitted = try XCTUnwrap(SessionCommands.execute("ECDF C1;\nDISTRIBUTION;\nNORMAL.", workbook: book, sheetID: 0).reports.first)
        let fittedPlot = try XCTUnwrap(fitted.minitabTables.flatMap(EmpiricalCDF.init(tables:)))
        let fittedPDF = try WorkspacePrinting.report(EmpiricalCDFView(plot: fittedPlot, inputs: fitted.inputs, brushing: nil))
        XCTAssertTrue(fittedPDF.string?.contains("Среднее: " + column.displayText(for: .number(45_293))) == true)
        XCTAssertTrue(fittedPDF.string?.contains("(дни)") == true)
        if let directory = ProcessInfo.processInfo.environment["SIGMATAB_ECDF_DATE_SAMPLE"] {
            XCTAssertTrue(pdf.write(to: URL(fileURLWithPath: directory).appendingPathComponent("ecdf-date.pdf")))
            XCTAssertTrue(automaticPDF.write(to: URL(fileURLWithPath: directory).appendingPathComponent("ecdf-date-auto.pdf")))
        }
    }

    func testECDFHoverIncludesPlotEdgesButNotClippedPoints() throws {
        let book = try DelimitedWorkbook.read(Data("X\n1\n2\n".utf8), name: "Hover edges")
        let run = try XCTUnwrap(SessionCommands.execute("ECDF C1.", workbook: book, sheetID: 0).reports.first)
        let plot = try XCTUnwrap(run.minitabTables.flatMap(EmpiricalCDF.init(tables:)))
        let frame = CGRect(x: 10, y: 10, width: 100, height: 100)
        let cases: [(CGPoint, CGPoint)] = [
            (CGPoint(x: 10, y: 60), CGPoint(x: 11, y: 60)),
            (CGPoint(x: 110, y: 60), CGPoint(x: 109, y: 60)),
            (CGPoint(x: 60, y: 10), CGPoint(x: 60, y: 11)),
            (CGPoint(x: 60, y: 110), CGPoint(x: 60, y: 109)),
            (CGPoint(x: 10, y: 60), CGPoint(x: 10, y: 60)),
            (CGPoint(x: 60, y: 10), CGPoint(x: 60, y: 10)),
            (CGPoint(x: 110, y: 60), CGPoint(x: 110, y: 60)),
            (CGPoint(x: 60, y: 110), CGPoint(x: 60, y: 110))
        ]
        for (point, pointer) in cases {
            let hit = EmpiricalCDFView.nearestObservation(series: plot.series, xRange: 1...1,
                pointer: pointer, frame: frame) { _ in point }
            XCTAssertEqual(hit?.point.x, 1, "Edge \(point)")
        }
        let clipped = EmpiricalCDFView.nearestObservation(series: plot.series, xRange: 1...1,
            pointer: CGPoint(x: 109, y: 60), frame: frame) { _ in CGPoint(x: 110.001, y: 60) }
        XCTAssertNil(clipped)
        let outside = EmpiricalCDFView.nearestObservation(series: plot.series, xRange: 1...1,
            pointer: CGPoint(x: 110.001, y: 60), frame: frame) { _ in CGPoint(x: 110, y: 60) }
        XCTAssertNil(outside)
    }

    func testECDFHoverFindsNearestVisibleObservationAcrossGroups() throws {
        let book = try DelimitedWorkbook.read(Data("X,Group\n1,A\n2,A\n1,B\n1,B\n3,B\n".utf8), name: "Hover")
        let result = try SessionCommands.execute("ECDF C1;\nCONNECT C2.", workbook: book, sheetID: 0)
        let plot = try XCTUnwrap(result.reports.first?.minitabTables.flatMap(EmpiricalCDF.init(tables:)))
        let frame = CGRect(x: 10, y: 10, width: 100, height: 100)
        func point(_ observation: EmpiricalCDF.Point) -> CGPoint? {
            CGPoint(x: 10 + observation.x * 20, y: 110 - observation.probability * 100)
        }
        let hit = EmpiricalCDFView.nearestObservation(series: plot.series, xRange: 0.6...1.4,
            pointer: CGPoint(x: 31, y: 60), frame: frame, position: point)
        XCTAssertEqual(hit?.series, 0)
        XCTAssertEqual(hit?.point.x, 1)
        XCTAssertEqual(hit?.point.probability, 0.5)
        XCTAssertEqual(hit?.point.sourceRows, [1])
        let other = EmpiricalCDFView.nearestObservation(series: plot.series, xRange: 0.6...1.4,
            pointer: CGPoint(x: 30, y: 43), frame: frame, position: point)
        XCTAssertEqual(other?.series, 1)
        XCTAssertEqual(other?.point.sourceRows, [3, 4])
        XCTAssertNil(EmpiricalCDFView.nearestObservation(series: plot.series, xRange: 0.6...1.4,
            pointer: CGPoint(x: 31, y: 75), frame: frame, position: point))
        XCTAssertNil(EmpiricalCDFView.nearestObservation(series: plot.series, xRange: 0.6...1.4,
            pointer: CGPoint(x: 9, y: 60), frame: frame, position: point))
        XCTAssertNil(EmpiricalCDFView.nearestObservation(series: plot.series, xRange: 1.1...1.4,
            pointer: CGPoint(x: 31, y: 60), frame: frame, position: point))
    }

    func testGraphHelpRendersInWindow() async throws {
        _ = NSApplication.shared
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 760, height: 640),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: .aqua)
        defer { window.close() }
        let view = NSHostingView(rootView: CraftHelpView().background(.white).environment(\.colorScheme, .light))
        window.contentView = view
        view.layoutSubtreeIfNeeded()
        func searchField(_ node: NSView) -> NSTextField? {
            if let field = node as? NSTextField, field.isEditable,
               field.placeholderString == "Название функции, меню или команда" { return field }
            return node.subviews.lazy.compactMap(searchField).first
        }
        let field = try XCTUnwrap(searchField(view))
        field.stringValue = "PLOT"
        field.delegate?.controlTextDidChange?(Notification(name: NSControl.textDidChangeNotification, object: field))
        try await Task.sleep(for: .milliseconds(100))
        view.displayIfNeeded()
        let bitmap = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: bitmap)
        let png = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
        XCTAssertGreaterThan(png.count, 1_000)
        if let folder = ProcessInfo.processInfo.environment["SIGMATAB_GRAPH_HELP_SAMPLE"] {
            try png.write(to: URL(fileURLWithPath: folder).appendingPathComponent("help-window.png"), options: .atomic)
        }
        field.stringValue = "SYMBOL"
        field.delegate?.controlTextDidChange?(Notification(name: NSControl.textDidChangeNotification, object: field))
        try await Task.sleep(for: .milliseconds(100))
        view.displayIfNeeded()
        let symbolBitmap = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: symbolBitmap)
        let symbolPNG = try XCTUnwrap(symbolBitmap.representation(using: .png, properties: [:]))
        XCTAssertNotEqual(symbolPNG, png)
        if let folder = ProcessInfo.processInfo.environment["SIGMATAB_GRAPH_HELP_SAMPLE"] {
            try symbolPNG.write(to: URL(fileURLWithPath: folder).appendingPathComponent("help-symbols.png"), options: .atomic)
        }
        for (query, name) in [("Options", "help-options"), ("CONTOURPLOT", "help-contour")] {
            field.stringValue = query
            field.delegate?.controlTextDidChange?(Notification(name: NSControl.textDidChangeNotification, object: field))
            try await Task.sleep(for: .milliseconds(100))
            view.displayIfNeeded()
            let image = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
            view.cacheDisplay(in: view.bounds, to: image)
            let rendered = try XCTUnwrap(image.representation(using: .png, properties: [:]))
            XCTAssertNotEqual(rendered, symbolPNG)
            if let folder = ProcessInfo.processInfo.environment["SIGMATAB_GRAPH_HELP_SAMPLE"] {
                try rendered.write(to: URL(fileURLWithPath: folder).appendingPathComponent(name + ".png"), options: .atomic)
            }
        }
    }

    func testScatterSymbolAttributesChangeExportedPlot() throws {
        _ = NSApplication.shared
        let book = try DelimitedWorkbook.read(Data("X,Y,Group\n1,5,B\n2,6,A\n3,7,B\n4,8,A\n".utf8), name: "Symbols")
        func image(_ types: String, _ colors: String) throws -> Data {
            let result = try SessionCommands.execute("PLOT C2*C1;\nSYMBOL C3;\nTYPE \(types);\nCOLOR \(colors);\nSIZE 4.", workbook: book, sheetID: 0)
            XCTAssertNil(result.issue)
            let tables = try XCTUnwrap(result.reports.first?.minitabTables)
            return try XCTUnwrap(ResultGraphExport.marginal(tables).first)
        }
        let original = try image("2 3", "25 74")
        XCTAssertNotEqual(original, try image("3 2", "25 74"))
        XCTAssertNotEqual(original, try image("2 3", "74 25"))
        if let folder = ProcessInfo.processInfo.environment["SIGMATAB_PLOT_SYMBOL_SAMPLE"] {
            try original.write(to: URL(fileURLWithPath: folder).appendingPathComponent("grouped-plot.png"), options: .atomic)
        }
    }

    func test3DScaleLabelsDistinguishCloseTicksAndShortenExtremeValues() {
        let low = 1e16
        let labels = distinctPlotLabels([low, low.nextUp, 1e308, 1e-308])
        XCTAssertEqual(Set(labels).count, 4)
        XCTAssertTrue(labels.allSatisfy { $0.count <= 20 })
        XCTAssertEqual(distinctPlotLabels([8, 10, 12]), ["8", "10", "12"])
    }

    func test3DGroupedSymbolsAndLegendUsePerGroupStyles() throws {
        _ = NSApplication.shared
        let book = try DelimitedWorkbook.read(Data("X,Y,Z,Group\n1,3,5,A\n2,4,6,B\n".utf8), name: "Grouped")
        func render(_ types: String, _ colors: String) throws -> Data {
            let result = try SessionCommands.execute("PLTX C3*C2*C1;\nSYMBOL C4;\nTYPE \(types);\nCOLOR \(colors);\nSIZE 4.", workbook: book, sheetID: 0)
            XCTAssertNil(result.issue)
            let plot = try XCTUnwrap(result.reports.first?.minitabTables.flatMap { ScatterPlot3D.plots(in: $0).first?.plot })
            let renderer = ImageRenderer(content: ScatterPlot3DView(plot: plot, allowSave: false)
                .frame(width: 720).background(.white).environment(\.colorScheme, .light))
            let image = try XCTUnwrap(renderer.nsImage?.tiffRepresentation)
            let bitmap = try XCTUnwrap(NSBitmapImageRep(data: image))
            return try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
        }
        let image = try render("2 3", "25 74")
        XCTAssertNotEqual(image, try render("3 2", "25 74"))
        XCTAssertNotEqual(image, try render("2 3", "74 25"))
        if let folder = ProcessInfo.processInfo.environment["SIGMATAB_3D_GROUP_SAMPLE"] {
            try image.write(to: URL(fileURLWithPath: folder).appendingPathComponent("grouped-symbols.png"), options: .atomic)
        }
    }

    func test3DSymbolCodesRenderPlusAndCross() throws {
        _ = NSApplication.shared
        let book = try DelimitedWorkbook.read(Data("X,Y,Z\n1,2,3\n".utf8), name: "Symbols")
        func pixels(_ type: Int) throws -> (Set<Int>, Int, Int, Int, Int) {
            let command = "PLTX C3 * C2 * C1;\nSYMBOL;\nTYPE \(type);\nCOLOR 25;\nSIZE 6;\nNOLEGEND."
            let result = try SessionCommands.execute(command, workbook: book, sheetID: 0)
            XCTAssertNil(result.issue)
            let run = try XCTUnwrap(result.reports.first)
            let plot = try XCTUnwrap(ScatterPlot3D.plots(in: try XCTUnwrap(run.minitabTables)).first?.plot)
            let renderer = ImageRenderer(content: ScatterPlot3DView(plot: plot, allowSave: false)
                .frame(width: 720).background(.white).environment(\.colorScheme, .light))
            renderer.scale = 1
            let data = try XCTUnwrap(renderer.nsImage?.tiffRepresentation)
            let source = try XCTUnwrap(NSBitmapImageRep(data: data))
            let png = try XCTUnwrap(source.representation(using: .png, properties: [:]))
            let bitmap = try XCTUnwrap(NSBitmapImageRep(data: png))
            XCTAssertEqual(bitmap.bitsPerSample, 8)
            XCTAssertGreaterThanOrEqual(bitmap.samplesPerPixel, 3)
            var red = Set<Int>(), left = bitmap.pixelsWide, right = 0, top = bitmap.pixelsHigh, bottom = 0
            var components = Array(repeating: UInt(0), count: max(4, bitmap.samplesPerPixel))
            for y in 0..<bitmap.pixelsHigh {
                for x in 0..<bitmap.pixelsWide {
                    bitmap.getPixel(&components, atX: x, y: y)
                    guard components[0] > 191, components[1] < 77, components[2] < 77 else { continue }
                    red.insert(y * bitmap.pixelsWide + x)
                    left = min(left, x); right = max(right, x); top = min(top, y); bottom = max(bottom, y)
                }
            }
            XCTAssertGreaterThan(red.count, 20)
            if let folder = ProcessInfo.processInfo.environment["SIGMATAB_3D_SYMBOL_SAMPLE"] {
                try png.write(to: URL(fileURLWithPath: folder).appendingPathComponent("3d-symbol-\(type).png"), options: .atomic)
            }
            return (red, bitmap.pixelsWide, (left + right) / 2, (top + bottom) / 2, min(right - left, bottom - top) / 3)
        }
        func near(_ red: Set<Int>, width: Int, x: Int, y: Int) -> Bool {
            (-2...2).contains { dy in (-2...2).contains { dx in red.contains((y + dy) * width + x + dx) } }
        }
        let (plus, pw, px, py, pr) = try pixels(2)
        XCTAssertTrue(near(plus, width: pw, x: px, y: py), "plus center=(\(px),\(py)) r=\(pr) count=\(plus.count)")
        XCTAssertTrue(near(plus, width: pw, x: px + pr, y: py), "plus center=(\(px),\(py)) r=\(pr) count=\(plus.count)")
        XCTAssertFalse(near(plus, width: pw, x: px + pr, y: py + pr), "center=(\(px), \(py)), step=\(pr), red=\(plus.count)")
        let (cross, cw, cx, cy, cr) = try pixels(3)
        XCTAssertTrue(near(cross, width: cw, x: cx, y: cy))
        XCTAssertFalse(near(cross, width: cw, x: cx + cr, y: cy))
        XCTAssertTrue(near(cross, width: cw, x: cx + cr, y: cy + cr), "cross center=(\(cx),\(cy)) r=\(cr) count=\(cross.count)")
    }

    func test3DLegacySymbolsAndGroupedPNGExport() throws {
        var outline = Path(), fill = Path()
        GraphSessionSymbol.append(0, center: .zero, radius: 4, outline: &outline, fill: &fill)
        XCTAssertTrue(outline.isEmpty && fill.isEmpty)
        for type in [31, 40] {
            outline = Path(); fill = Path()
            GraphSessionSymbol.append(type, center: .zero, radius: 4, outline: &outline, fill: &fill)
            XCTAssertTrue(outline.isEmpty)
            XCTAssertTrue(fill.contains(.zero))
            XCTAssertEqual(fill.boundingRect, CGRect(x: -4, y: -4, width: 8, height: 8))
        }
        let book = try DelimitedWorkbook.read(Data("X,Y,Z,Group\n1,3,5,A\n2,4,6,B\n".utf8), name: "Grouped")
        let result = try SessionCommands.execute("PLTX C3 * C2 * C1;\nSYMBOL C4;\nTYPE 2;\nCOLOR 25;\nSIZE 2.", workbook: book, sheetID: 0)
        XCTAssertNil(result.issue)
        let run = try XCTUnwrap(result.reports.first)
        let plot = try XCTUnwrap(ScatterPlot3D.plots(in: try XCTUnwrap(run.minitabTables)).first?.plot)
        XCTAssertEqual(plot.groups, ["Group"])
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
        defer { try? FileManager.default.removeItem(at: file) }
        XCTAssertEqual(try ScatterPlot3DView.save([plot], path: file.path, beside: nil), 1)
        XCTAssertNotNil(NSBitmapImageRep(data: try Data(contentsOf: file)))
    }

    func testMarginalSymbolStylesRenderAndExport() throws {
        _ = NSApplication.shared
        let book = try DelimitedWorkbook.read(Data("X,Y\n1,2\n2,4\n3,3\n".utf8), name: "Symbols")
        func image(_ suffix: String) throws -> Data {
            let result = try SessionCommands.execute("MARGPLOT C2 * C1" + suffix + ".", workbook: book, sheetID: 0)
            XCTAssertNil(result.issue, suffix)
            let run = try XCTUnwrap(result.reports.first)
            let tables = try XCTUnwrap(run.minitabTables)
            let blocks = try ResultDocumentExport.blocks(for: run, source: .current)
            XCTAssertTrue(blocks.contains { if case .image = $0 { return true }; return false })
            return try XCTUnwrap(ResultGraphExport.marginal(tables).first)
        }
        XCTAssertEqual(try image(""), try image(";\nSYMBOL"))
        var images = Set<Data>()
        for type in 1...30 {
            let data = try image(";\nSYMBOL;\nTYPE \(type);\nCOLOR 25;\nSIZE 3")
            images.insert(data)
            if [3, 12, 24].contains(type), let folder = ProcessInfo.processInfo.environment["SIGMATAB_MARGINAL_SYMBOL_SAMPLE"] {
                try data.write(to: URL(fileURLWithPath: folder).appendingPathComponent("symbol-\(type).png"), options: .atomic)
            }
        }
        XCTAssertEqual(images.count, 30)
        XCTAssertNotEqual(try image(";\nSYMBOL;\nTYPE 6;\nCOLOR 25;\nSIZE 3"),
                          try image(";\nSYMBOL;\nTYPE 6;\nCOLOR 74;\nSIZE 3"))
        XCTAssertNotEqual(try image(";\nSYMBOL;\nTYPE 6;\nSIZE 1"),
                          try image(";\nSYMBOL;\nTYPE 6;\nSIZE 3"))
    }

    func testDotPlotSubtitlesAndFootnotesSurviveProjectsAndPrint() throws {
        _ = NSApplication.shared
        let data = "Value,Group\n" + (0..<40).map { "1,\($0 < 20 ? "A" : "B")" }.joined(separator: "\n")
        let book = try DelimitedWorkbook.read(Data(data.utf8), name: "Annotations")
        let script = """
        DOTPLOT C1 * C2;
          TITLE "Value";
          SUBTITLE "First subtitle";
          SUBTITLE "Second subtitle";
          FOOTNOTE "First footnote";
          FOOTNOTE "Second footnote".
        """
        let output = try SessionCommands.execute(script, workbook: book, sheetID: 0)
        XCTAssertNil(output.issue)
        let run = try XCTUnwrap(output.reports.first)
        func check(_ run: AnalysisRun) throws {
            let plot = try XCTUnwrap(run.minitabTables?.first.flatMap(DotPlot.init(table:)))
            XCTAssertTrue(plot.showsTitle)
            XCTAssertGreaterThan(plot.observationsPerDot, 1)
            let pdf = try WorkspacePrinting.report(DotPlotView(plot: plot, accent: .blue))
            let text = (0..<pdf.pageCount).compactMap { pdf.page(at: $0)?.string }.joined(separator: " ")
            let entries = ["First subtitle", "Second subtitle", "First footnote", "Second footnote"]
            let ranges = try entries.map { try XCTUnwrap(text.range(of: $0)) }
            XCTAssertTrue(zip(ranges, ranges.dropFirst()).allSatisfy { $0.lowerBound < $1.lowerBound })
            XCTAssertTrue(text.contains("До \(plot.observationsPerDot) наблюдений"))
        }
        try check(run)
        let project = try SigmaProject.decode(SigmaProject(workbook: book, runs: [run]).encode())
        try check(try XCTUnwrap(project.runs.first))
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: url) }
        try MinitabProjectWriting.encode(project).write(to: url)
        let restored = try XCTUnwrap(WorkbookReading.openProject(url).runs.first)
        try check(restored)
        let blocks = try ResultDocumentExport.blocks(for: restored, source: .current)
        XCTAssertTrue(blocks.contains { if case .image = $0 { return true }; return false })
        for format in [ResultDocumentFormat.html, .rtf] { XCTAssertFalse(try format.encode(blocks).isEmpty) }
        let hidden = try SessionCommands.execute(script.replacingOccurrences(of: "FOOTNOTE \"Second footnote\".",
                                                                            with: "FOOTNOTE \"Second footnote\";\nNODOTFOOTNOTE."),
                                                 workbook: book, sheetID: 0)
        XCTAssertNil(hidden.issue)
        let hiddenPlot = try XCTUnwrap(hidden.reports.first?.minitabTables?.first.flatMap(DotPlot.init(table:)))
        let hiddenPDF = try WorkspacePrinting.report(DotPlotView(plot: hiddenPlot, accent: .blue))
        let hiddenText = (0..<hiddenPDF.pageCount).compactMap { hiddenPDF.page(at: $0)?.string }.joined(separator: " ")
        XCTAssertFalse(hiddenText.contains("До \(hiddenPlot.observationsPerDot) наблюдений"))
        XCTAssertTrue(hiddenText.contains("Second footnote"))
    }

    func testGroupedDotPlotPrintDistinguishesCloseTicks() throws {
        _ = NSApplication.shared
        let data = "X,Group\n100001,A\n100002,A\n100003,B\n100004,B\n"
        let book = try DelimitedWorkbook.read(Data(data.utf8), name: "Dot")
        let result = try SessionCommands.execute("DOTPLOT C1 * C2.", workbook: book, sheetID: book.sheets[0].id)
        XCTAssertNil(result.issue)
        let table = try XCTUnwrap(result.reports.first?.minitabTables?.first)
        let plot = try XCTUnwrap(DotPlot(table: table))
        XCTAssertEqual(plot.groups.map(\.label), ["A", "B"])
        XCTAssertEqual(plot.axisTicks, [100001, 100002, 100003, 100004])
        let pdf = try WorkspacePrinting.report(DotPlotView(plot: plot, accent: .blue))
        let labels = try XCTUnwrap(pdf.string).split(whereSeparator: \.isWhitespace)
        for label in ["A", "B", "100001", "100002", "100003", "100004"] {
            XCTAssertEqual(labels.filter { $0 == label }.count, 1, label)
        }
    }

    func testDotPlotMillisecondCentersSurviveMidnightAndProjectReopen() throws {
        _ = NSApplication.shared
        for display in [Column.DateDisplay.dateTime, .time] {
            let day = display == .dateTime ? 45_352.0 : 1.0
            let edges = (-2...2).map { day + Double($0) / 86_400_000 }
            let values = [-1.5, -0.5, 0.5, 1.5].map { day + $0 / 86_400_000 }
            let table = try DotPlot.table(title: "Clock", axis: "Time", category: "", date: display,
                                          groups: [("Time", values)], edges: edges, options: .init(),
                                          observationRows: [[1, 3, 4, 5]], cancellation: {})
            let cells: [Cell] = [.number(values[0]), .missing] + values.dropFirst().map(Cell.number)
            let column = Column(id: "C1", name: "Time", kind: .dateSerial, values: cells, dateDisplay: display)
            let sheet = Worksheet(id: 0, name: "Clock", rowCount: cells.count, columns: [column])
            var run = AnalysisRun(title: "Clock", worksheet: sheet.name, worksheetID: sheet.id,
                                  worksheetRevision: sheet.dataRevision, inputs: ["Time"], metrics: [])
            run.minitabTables = [table]
            let project = SigmaProject(workbook: Workbook(name: "Clock", sheets: [sheet]), runs: [run])
            let reopened = try SigmaProject.decode(project.encode())
            let restored = try XCTUnwrap(reopened.runs.first?.minitabTables?.first)
            let plot = try XCTUnwrap(DotPlot(table: restored))
            XCTAssertTrue(plot.brushable)
            XCTAssertEqual(plot.groups.first?.bins.compactMap(\.observationRows), [[1], [3], [4], [5]])
            let pdf = try WorkspacePrinting.report(DotPlotView(plot: plot, accent: .blue))
            let labels = try XCTUnwrap(pdf.string).split(whereSeparator: \.isWhitespace)
            for stamp in ["23:59:59.9985", "23:59:59.9995", "00:00:00.0005", "00:00:00.0015"] {
                XCTAssertEqual(labels.filter { $0 == stamp }.count, 1, stamp)
            }
            if display == .dateTime {
                XCTAssertTrue(labels.contains("2024-02-29"))
                XCTAssertTrue(labels.contains("2024-03-01"))
            }
        }
    }

    func testDotPlotFractionalLabelsWithAndWithoutStoredScale() throws {
        _ = NSApplication.shared
        let data = "X,Group\n100001.25,A\n100001.50,A\n100001.75,B\n100002,B\n"
        let book = try DelimitedWorkbook.read(Data(data.utf8), name: "Dot")
        let result = try SessionCommands.execute("DOTPLOT C1 * C2.", workbook: book, sheetID: book.sheets[0].id)
        let table = try XCTUnwrap(result.reports.first?.minitabTables?.first)
        let legacy = MinitabProjectTable(section: table.section, title: table.title,
                                         headers: Array(table.headers.prefix(10)), rows: table.rows.map { Array($0.prefix(10)) })
        for input in [table, legacy] {
            let plot = try XCTUnwrap(DotPlot(table: input))
            let pdf = try WorkspacePrinting.report(DotPlotView(plot: plot, accent: .blue))
            let text = try XCTUnwrap(pdf.string).replacingOccurrences(of: ",", with: ".")
            let numbers = text.split(whereSeparator: \.isWhitespace).compactMap { Double($0) }
            XCTAssertGreaterThanOrEqual(numbers.count, 2)
            XCTAssertEqual(numbers.count, Set(numbers).count)
            if let ticks = plot.axisTicks {
                XCTAssertEqual(numbers.count, ticks.count)
                for (label, tick) in zip(numbers, ticks) { XCTAssertEqual(label, tick, accuracy: 1e-8) }
            }
        }
    }

    func testDotPlotShowsExplicitTitleEvenWhenItMatchesAxis() throws {
        _ = NSApplication.shared
        let book = try DelimitedWorkbook.read(Data("Value\n1\n2\n3".utf8), name: "Title")
        func run(_ suffix: String) throws -> AnalysisRun {
            let result = try SessionCommands.execute("DOTPLOT C1" + suffix + ".", workbook: book, sheetID: 0)
            XCTAssertNil(result.issue)
            return try XCTUnwrap(result.reports.first)
        }
        func occurrences(_ run: AnalysisRun) throws -> Int {
            let table = try XCTUnwrap(run.minitabTables?.first)
            let plot = try XCTUnwrap(DotPlot(table: table))
            let pdf = try WorkspacePrinting.report(DotPlotView(plot: plot, accent: .blue))
            let text = (0..<pdf.pageCount).compactMap { pdf.page(at: $0)?.string }.joined(separator: " ")
            return text.components(separatedBy: "Value").count - 1
        }
        let automatic = try run("")
        let explicit = try run(";\nTITLE \"Value\"")
        XCTAssertEqual(try occurrences(automatic), 1)
        XCTAssertEqual(try occurrences(explicit), 2)
        let project = try SigmaProject.decode(SigmaProject(workbook: book, runs: [automatic, explicit]).encode())
        XCTAssertEqual(try occurrences(project.runs[0]), 1)
        XCTAssertEqual(try occurrences(project.runs[1]), 2)
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: file) }
        try MinitabProjectWriting.encode(project).write(to: file)
        let restored = try WorkbookReading.openProject(file)
        XCTAssertEqual(try occurrences(restored.runs[0]), 1)
        XCTAssertEqual(try occurrences(restored.runs[1]), 2)
        let blocks = try ResultDocumentExport.blocks(for: restored.runs[1], source: .current)
        XCTAssertTrue(blocks.contains { if case .image = $0 { return true }; return false })
        for format in [ResultDocumentFormat.html, .rtf] { XCTAssertFalse(try format.encode(blocks).isEmpty) }
    }

    func testAutomaticMarginalScaleSeparatesCloseLargeValuesInExport() throws {
        _ = NSApplication.shared
        let book = try DelimitedWorkbook.read(Data("X,Y\n1,1000000000000000\n2,1000000000000001\n3,1000000000000002".utf8), name: "Precision")
        let output = try SessionCommands.execute("MARGPLOT C2 * C1;\nSCALE 2;\nTICK 1000000000000000 1000000000000001 1000000000000002;\nLDISPLAY 1 1 0 0;\nHDISPLAY 1 1 1 0.", workbook: book, sheetID: book.sheets[0].id)
        XCTAssertNil(output.issue)
        let run = try XCTUnwrap(output.reports.first)
        let plot = try XCTUnwrap(run.minitabTables.flatMap(MarginalPlot.init(tables:)))
        let span = plot.y.domain.upperBound - plot.y.domain.lowerBound
        XCTAssertLessThanOrEqual(span, 40)
        XCTAssertGreaterThan((plot.points[2].y - plot.points[0].y) / span, 0.05)
        let blocks = try ResultDocumentExport.blocks(for: run, source: .current)
        let image = try XCTUnwrap(blocks.compactMap { if case .image(let data) = $0 { return data }; return nil }.first)
        for format in [ResultDocumentFormat.html, .rtf] { XCTAssertFalse(try format.encode(blocks).isEmpty) }
        if let folder = ProcessInfo.processInfo.environment["SIGMATAB_PRECISION_SAMPLE"] {
            try image.write(to: URL(fileURLWithPath: folder).appendingPathComponent("automatic-domain-fixed.png"))
        }
    }

    func testMarginalHighAxisFlagsShowAndSurviveMPX() throws {
        _ = NSApplication.shared
        let book = try DelimitedWorkbook.read(Data("X,Y\n0,100\n10,200\n20,300".utf8), name: "Axes")
        func run(_ x: String, _ y: String, margin: String = "") throws -> AnalysisRun {
            let command = "MARGPLOT C2 * C1;\nSCALE 1;\nTICK 0 11 22;\nNMINOR 3;\nLDISPLAY 1 1 0 0;\nHDISPLAY " + x + ";\nSCALE 2;\nTICK 100 200 300;\nLDISPLAY 1 1 0 0;\nHDISPLAY " + y + margin + "."
            let output = try SessionCommands.execute(command, workbook: book, sheetID: book.sheets[0].id)
            XCTAssertNil(output.issue)
            return try XCTUnwrap(output.reports.first)
        }
        func image(_ run: AnalysisRun) throws -> Data {
            try XCTUnwrap(ResultDocumentExport.blocks(for: run, source: .current).compactMap { if case .image(let data) = $0 { return data }; return nil }.first)
        }
        let hidden = try image(run("0 0 0 0", "0 0 0 0"))
        for flags in ["1 0 0 0", "0 1 0 0", "0 0 1 0", "0 0 0 1"] {
            XCTAssertNotEqual(hidden, try image(run(flags, "0 0 0 0")), "X \(flags)")
            XCTAssertNotEqual(hidden, try image(run("0 0 0 0", flags)), "Y \(flags)")
        }
        let selected = try run("1 1 1 1", "1 1 1 1")
        let graph = try XCTUnwrap(selected.minitabTables.flatMap(MarginalPlot.init(tables:)))
        let pdf = try WorkspacePrinting.report(MarginalPlotView(plot: graph, accent: .blue))
        let printed = (0..<pdf.pageCount).compactMap { pdf.page(at: $0)?.string }.joined(separator: " ")
        XCTAssertTrue(printed.contains("22"))
        XCTAssertTrue(printed.contains("300"))
        let selectedImage = try image(selected)
        let scatterCommand = "PLOT C2 * C1;\nSCALE 1;\nHDISPLAY 1 1 1 1;\nSCALE 2;\nHDISPLAY 1 1 1 1."
        let scatter = try SessionCommands.execute(scatterCommand, workbook: book, sheetID: book.sheets[0].id)
        XCTAssertNil(scatter.issue)
        let scatterImage = try image(XCTUnwrap(scatter.reports.first))
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: file) }
        try MinitabProjectWriting.encode(SigmaProject(workbook: book, runs: [selected])).write(to: file)
        XCTAssertEqual(try image(XCTUnwrap(WorkbookReading.openProject(file).runs.first)), selectedImage)
        for margin in [";\nMARGIN 1", ";\nMARGIN 2"] { XCTAssertFalse(try image(run("1 1 1 1", "1 1 1 1", margin: margin)).isEmpty) }
        for style in [2, 3] { XCTAssertFalse(try image(run("1 1 1 1", "1 1 1 1", margin: ";\nOPTION \(style)")).isEmpty) }
        if let folder = ProcessInfo.processInfo.environment["SIGMATAB_HIGH_DISPLAY_SAMPLE"] {
            try selectedImage.write(to: URL(fileURLWithPath: folder).appendingPathComponent("high-display.png"))
            try scatterImage.write(to: URL(fileURLWithPath: folder).appendingPathComponent("scatter-high.png"))
            try XCTUnwrap(pdf.dataRepresentation()).write(to: URL(fileURLWithPath: folder).appendingPathComponent("high-display.pdf"))
        }
    }

    func testHighAxisLongLabelsHaveRoomBesideHistogram() throws {
        _ = NSApplication.shared
        let book = try DelimitedWorkbook.read(Data("X,Y\n1,1000000000000000\n2,1000000000000001\n3,1000000000000002".utf8), name: "Long axes")
        XCTAssertEqual(book.sheets[0].columns[1].sampleNumbers, [1000000000000000, 1000000000000001, 1000000000000002])
        let command = "MARGPLOT C2 * C1;\nSCALE 2;\nMIN 999999999999999;\nMAX 1000000000000003;\nTICK 1000000000000000 1000000000000001 1000000000000002;\nLDISPLAY 1 1 0 0;\nHDISPLAY 1 1 1 0."
        let output = try SessionCommands.execute(command, workbook: book, sheetID: book.sheets[0].id)
        XCTAssertNil(output.issue)
        let run = try XCTUnwrap(output.reports.first)
        let graph = try XCTUnwrap(run.minitabTables.flatMap(MarginalPlot.init(tables:)))
        XCTAssertEqual(graph.points.map(\.y), [1000000000000000, 1000000000000001, 1000000000000002])
        let pdf = try WorkspacePrinting.report(MarginalPlotView(plot: graph, accent: .blue))
        let page = try XCTUnwrap(pdf.page(at: 0))
        let text = try XCTUnwrap(page.string)
        let digits = text.filter(\.isNumber)
        for value in ["1000000000000000", "1000000000000001", "1000000000000002"] { XCTAssertTrue(digits.contains(value), value) }
        if let folder = ProcessInfo.processInfo.environment["SIGMATAB_HIGH_DISPLAY_SAMPLE"] {
            try XCTUnwrap(pdf.dataRepresentation()).write(to: URL(fileURLWithPath: folder).appendingPathComponent("long-label.pdf"))
        }
    }

    func testMarginalLowAxisFlagsChangeOutputAndSurviveMPX() throws {
        _ = NSApplication.shared
        let book = try DelimitedWorkbook.read(Data("X,Y\n0,100\n10,200\n20,300".utf8), name: "Axes")
        func plot(_ flags: String) throws -> AnalysisRun {
            let command = "MARGPLOT C2 * C1;\nSCALE 1;\nTICK 0 11 22;\nNMINOR 3;\nLDISPLAY " + flags + "."
            let output = try SessionCommands.execute(command, workbook: book, sheetID: book.sheets[0].id)
            XCTAssertNil(output.issue)
            return try XCTUnwrap(output.reports.first)
        }
        let original = try plot("1 1 1 0"), changed = try plot("1 0 0 1")
        let graph = try XCTUnwrap(changed.minitabTables.flatMap(MarginalPlot.init(tables:)))
        let pdf = try WorkspacePrinting.report(MarginalPlotView(plot: graph, accent: .blue))
        let printed = (0..<pdf.pageCount).compactMap { pdf.page(at: $0)?.string }.joined(separator: " ")
        XCTAssertFalse(printed.contains("22"))
        XCTAssertTrue(printed.contains("300"))
        func image(_ run: AnalysisRun) throws -> Data {
            try XCTUnwrap(ResultDocumentExport.blocks(for: run, source: .current).compactMap { if case .image(let data) = $0 { return data }; return nil }.first)
        }
        let imageWithFlags = try image(changed)
        XCTAssertNotEqual(imageWithFlags, try image(original))
        let hidden = try image(plot("0 0 0 0"))
        XCTAssertNotEqual(hidden, try image(plot("1 0 0 0")), "Линия оси")
        XCTAssertNotEqual(hidden, try image(plot("0 1 0 0")), "Основные отметки")
        XCTAssertNotEqual(hidden, try image(plot("0 0 1 0")), "Подписи отметок")
        XCTAssertNotEqual(hidden, try image(plot("0 0 0 1")), "Дополнительные отметки")
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: file) }
        try MinitabProjectWriting.encode(SigmaProject(workbook: book, runs: [changed])).write(to: file)
        XCTAssertEqual(try image(XCTUnwrap(WorkbookReading.openProject(file).runs.first)), imageWithFlags)
        if let folder = ProcessInfo.processInfo.environment["SIGMATAB_LOW_DISPLAY_SAMPLE"] {
            try imageWithFlags.write(to: URL(fileURLWithPath: folder).appendingPathComponent("low-display.png"))
        }
    }

    func testMarginalMinorGridPositions() {
        XCTAssertEqual(MarginalPlotView.minorPositions(between: [0, 0.5, 1], count: 3),
                       [0.125, 0.25, 0.375, 0.625, 0.75, 0.875])
        XCTAssertTrue(MarginalPlotView.minorPositions(between: [0, 1], count: 0).isEmpty)
        XCTAssertTrue(MarginalPlotView.minorPositions(between: [0], count: 3).isEmpty)
    }

    func testMarginalMajorGridVisibilityInExport() throws {
        _ = NSApplication.shared
        let book = try DelimitedWorkbook.read(Data("X,Y\n0,10\n10,20\n20,30".utf8), name: "Grid")
        func image(_ suffix: String) throws -> Data {
            let result = try SessionCommands.execute("MARGPLOT C2 * C1" + suffix + ".", workbook: book, sheetID: 0)
            XCTAssertNil(result.issue)
            let blocks = try ResultDocumentExport.blocks(for: XCTUnwrap(result.reports.first), source: .current)
            return try XCTUnwrap(blocks.compactMap { if case .image(let data) = $0 { return data }; return nil }.first)
        }
        let both = try image(""), noX = try image(";\nNOGRID 1"), noY = try image(";\nNOGRID 2"), neither = try image(";\nNOGRID 1 2")
        XCTAssertEqual(Set([both, noX, noY, neither]).count, 4)
        if let folder = ProcessInfo.processInfo.environment["SIGMATAB_MAJOR_GRID_SAMPLE"] {
            try noX.write(to: URL(fileURLWithPath: folder).appendingPathComponent("no-x-grid.png"))
        }
    }

    func testReferenceLabelsOnScatterAndBubbleButNotMarginal() throws {
        _ = NSApplication.shared
        let book = try DelimitedWorkbook.read(Data("X,Y,Size\n0,0,1\n5,5,2\n10,10,3".utf8), name: "Reference labels")
        for main in ["PLOT C2 * C1", "BUBBLEPLOT C2 * C1;\nBSIZE C3", "MARGPLOT C2 * C1", "MARGPLOT C2 * C1;\nMARGIN 1"] {
            let command = main + ";\nSCALE 1;\nMIN 0;\nMAX 10;\nSCALE 2;\nMIN 0;\nMAX 10;\nREFERENCE 1 3.14159;\nREFERENCE 2 2.71828."
            let result = try SessionCommands.execute(command, workbook: book, sheetID: 0)
            XCTAssertNil(result.issue, main)
            let tables = try XCTUnwrap(result.reports.first?.minitabTables)
            let bubble = BubblePlot.panels(in: tables).first?.plot
            let plot = try XCTUnwrap(bubble?.scatter ?? MarginalPlot(tables: tables))
            let pdf = try WorkspacePrinting.report(MarginalPlotView(plot: plot, accent: .blue, bubbles: bubble, isDocumentImage: true))
            let text = try XCTUnwrap(pdf.string)
            if let folder = ProcessInfo.processInfo.environment["SIGMATAB_REFERENCE_LABEL_SAMPLE"] {
                let renderer = ImageRenderer(content: MarginalPlotView(plot: plot, accent: .blue, bubbles: bubble, isDocumentImage: true)
                    .frame(width: 720).fixedSize(horizontal: false, vertical: true).background(.white).environment(\.colorScheme, .light))
                let bitmap = try XCTUnwrap(renderer.nsImage?.tiffRepresentation.flatMap(NSBitmapImageRep.init(data:)))
                let name = main.hasPrefix("BUBBLEPLOT") ? "bubble.png" : (main.hasPrefix("PLOT") ? "scatter.png" : "marginal.png")
                try XCTUnwrap(bitmap.representation(using: .png, properties: [:])).write(to: URL(fileURLWithPath: folder).appendingPathComponent(name))
            }
            for label in [Cell.number(3.14159).text, Cell.number(2.71828).text] {
                if main.hasPrefix("MARGPLOT") { XCTAssertFalse(text.contains(label), main + ": " + text) }
                else { XCTAssertTrue(text.contains(label), main + ": " + text) }
            }
        }
    }

    func testReferenceLabelsKeepDatesAndHighAxesWithinPrintedPage() throws {
        _ = NSApplication.shared
        let dates = Column(id: "C1", name: "Date", kind: .dateSerial,
                           values: [.number(46000), .number(46001), .number(46002)], dateDisplay: .dateTime)
        let values = Column(id: "C2", name: "Value", kind: .numeric, values: [.number(0), .number(5), .number(10)])
        let sheet = Worksheet(id: 0, name: "Dates", rowCount: 3, columns: [dates, values])
        let book = Workbook(name: "Dates", sheets: [sheet])
        let command = "PLOT C2 * C1;\nSCALE 1;\nMIN 46000;\nMAX 46002;\nHDISPLAY 1 1 1 1;\nSCALE 2;\nMIN 0;\nMAX 10;\nHDISPLAY 1 1 1 1;\nREFERENCE 1 46001.5 99999;\nREFERENCE 2 3.14159 999."
        let result = try SessionCommands.execute(command, workbook: book, sheetID: 0)
        XCTAssertNil(result.issue)
        let plot = try XCTUnwrap(result.reports.first?.minitabTables.flatMap(MarginalPlot.init(tables:)))
        let pdf = try WorkspacePrinting.report(MarginalPlotView(plot: plot, accent: .blue, isDocumentImage: true))
        let page = try XCTUnwrap(pdf.page(at: 0))
        let text = try XCTUnwrap(page.string)
        for label in [dates.displayText(for: .number(46001.5)), Cell.number(3.14159).text] {
            let found = try XCTUnwrap(pdf.findString(label, withOptions: []).first)
            XCTAssertTrue(page.bounds(for: .mediaBox).insetBy(dx: 28, dy: 28).contains(found.bounds(for: page)), label)
        }
        XCTAssertFalse(text.contains("99999"))
        XCTAssertFalse(text.contains("999"))
        let tickLabels = [46000.0, 46001, 46002].map { dates.displayText(for: .number($0)) }
        for label in tickLabels {
            XCTAssertEqual(pdf.findString(label, withOptions: []).count, 2, label)
        }
        let bounds = tickLabels.flatMap { pdf.findString($0, withOptions: []).map { $0.bounds(for: page) } }
        for (index, first) in bounds.enumerated() {
            for second in bounds.dropFirst(index + 1) {
                XCTAssertFalse(first.intersects(second), "Overlapping date labels: \(first), \(second)")
            }
        }
        for main in ["PLOT C2 * C1", "MARGPLOT C2 * C1"] {
            let manual = main + ";\nSCALE 1;\nMIN 46000;\nMAX 46002;\nTICK 46000 46000.5 46001 46001.5 46002."
            let run = try SessionCommands.execute(manual, workbook: book, sheetID: 0)
            let manualPlot = try XCTUnwrap(run.reports.first?.minitabTables.flatMap(MarginalPlot.init(tables:)))
            let manualPDF = try WorkspacePrinting.report(MarginalPlotView(plot: manualPlot, accent: .blue, isDocumentImage: true))
            for value in [46000.0, 46000.5, 46001, 46001.5, 46002] {
                XCTAssertFalse(manualPDF.findString(dates.displayText(for: .number(value)), withOptions: []).isEmpty, main)
            }
        }
        let bubbleRun = try SessionCommands.execute("BUBBLEPLOT C2 * C1;\nBSIZE C2;\nSCALE 1;\nMIN 46000;\nMAX 46002.", workbook: book, sheetID: 0)
        let bubble = try XCTUnwrap(bubbleRun.reports.first?.minitabTables.flatMap { BubblePlot.panels(in: $0).first?.plot })
        let bubblePDF = try WorkspacePrinting.report(MarginalPlotView(plot: bubble.scatter, accent: .blue, bubbles: bubble, isDocumentImage: true))
        for label in tickLabels { XCTAssertFalse(bubblePDF.findString(label, withOptions: []).isEmpty) }
        if let folder = ProcessInfo.processInfo.environment["SIGMATAB_REFERENCE_LABEL_SAMPLE"] {
            let image = page.thumbnail(of: NSSize(width: 842, height: 595), for: .mediaBox)
            let bitmap = try XCTUnwrap(image.tiffRepresentation.flatMap(NSBitmapImageRep.init(data:)))
            try XCTUnwrap(bitmap.representation(using: .png, properties: [:])).write(to: URL(fileURLWithPath: folder).appendingPathComponent("dates-high.pdf.png"))
            let plainCommand = "PLOT C2 * C1;\nSCALE 1;\nMIN 46000;\nMAX 46002;\nHDISPLAY 1 1 1 1;\nSCALE 2;\nMIN 0;\nMAX 10;\nHDISPLAY 1 1 1 1."
            let plainRun = try SessionCommands.execute(plainCommand, workbook: book, sheetID: 0)
            let plainPlot = try XCTUnwrap(plainRun.reports.first?.minitabTables.flatMap(MarginalPlot.init(tables:)))
            let plainPDF = try WorkspacePrinting.report(MarginalPlotView(plot: plainPlot, accent: .blue, isDocumentImage: true))
            let plainPage = try XCTUnwrap(plainPDF.page(at: 0))
            let plainImage = plainPage.thumbnail(of: NSSize(width: 842, height: 595), for: .mediaBox)
            let plainBitmap = try XCTUnwrap(plainImage.tiffRepresentation.flatMap(NSBitmapImageRep.init(data:)))
            try XCTUnwrap(plainBitmap.representation(using: .png, properties: [:])).write(to: URL(fileURLWithPath: folder).appendingPathComponent("dates-no-reference.pdf.png"))
        }
    }

    func testAutomaticDateTicksDoNotRepeatSameDisplayedDay() throws {
        _ = NSApplication.shared
        let dates = Column(id: "C1", name: "Date", kind: .dateSerial,
                           values: [.number(46000.1), .number(46000.2), .number(46000.3)], dateDisplay: .date)
        let values = Column(id: "C2", name: "Value", kind: .numeric, values: [.number(1), .number(2), .number(3)])
        let sheet = Worksheet(id: 0, name: "Dates", rowCount: 3, columns: [dates, values])
        let book = Workbook(name: "Dates", sheets: [sheet])
        let day = dates.displayText(for: .number(46000.2))
        for (main, axis) in [("MARGPLOT C2 * C1", 1), ("MARGPLOT C1 * C2", 2),
                             ("PLOT C2 * C1", 1), ("PLOT C1 * C2", 2),
                             ("BUBBLEPLOT C2 * C1;\nBSIZE C2", 1)] {
            for manual in [false, true] {
                let tick = manual ? ";\nTICK 46000.1 46000.2 46000.3" : ""
                let command = "\(main);\nSCALE \(axis);\nHDISPLAY 1 1 1 1\(tick)."
                let result = try SessionCommands.execute(command, workbook: book, sheetID: 0)
                XCTAssertNil(result.issue, command)
                let tables = try XCTUnwrap(result.reports.first?.minitabTables)
                let bubble = BubblePlot.panels(in: tables).first?.plot
                let plot = try XCTUnwrap(bubble?.scatter ?? MarginalPlot(tables: tables))
                let pdf = try WorkspacePrinting.report(MarginalPlotView(plot: plot, accent: .blue, bubbles: bubble, isDocumentImage: true))
                XCTAssertEqual(pdf.findString(day, withOptions: []).count, manual ? 6 : 2, command)
                if !manual, let folder = ProcessInfo.processInfo.environment["SIGMATAB_DATE_TICKS_SAMPLE"], main.hasPrefix("MARGPLOT") {
                    XCTAssertTrue(pdf.write(to: URL(fileURLWithPath: folder).appendingPathComponent("axis-\(axis).pdf")))
                }
            }
        }
    }

    func testMarginalReferenceLinesUseRedOnBothAxes() throws {
        _ = NSApplication.shared
        let book = try DelimitedWorkbook.read(Data("X,Y\n0,10\n10,20\n20,30".utf8), name: "Reference color")
        func run(_ suffix: String) throws -> AnalysisRun {
            let command = "MARGPLOT C2 * C1;\nSCALE 1;\nMIN 0;\nMAX 20;\nSCALE 2;\nMIN 10;\nMAX 30" + suffix + "."
            let result = try SessionCommands.execute(command, workbook: book, sheetID: 0)
            XCTAssertNil(result.issue)
            return try XCTUnwrap(result.reports.first)
        }
        func redPixels(_ data: Data) throws -> Int {
            let image = try XCTUnwrap(NSBitmapImageRep(data: data))
            var count = 0
            for y in 0..<image.pixelsHigh {
                for x in 0..<image.pixelsWide {
                    guard let color = image.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB) else { continue }
                    if color.redComponent > 0.65 && color.redComponent - color.greenComponent > 0.1 && color.redComponent - color.blueComponent > 0.1 { count += 1 }
                }
            }
            return count
        }
        for suffix in [";\nREFERENCE 1 5", ";\nREFERENCE 2 25"] {
            let result = try run(suffix)
            let plot = try XCTUnwrap(result.minitabTables.flatMap(MarginalPlot.init(tables:)))
            let images = try ResultGraphExport.marginal(XCTUnwrap(result.minitabTables))
            XCTAssertGreaterThan(try redPixels(XCTUnwrap(images.first)), 10, suffix)
            let pdf = try WorkspacePrinting.report(MarginalPlotView(plot: plot, accent: .blue, isDocumentImage: true))
            let page = try XCTUnwrap(pdf.page(at: 0))
            let thumbnail = page.thumbnail(of: NSSize(width: 842, height: 595), for: .mediaBox)
            XCTAssertGreaterThan(try redPixels(XCTUnwrap(thumbnail.tiffRepresentation)), 10, suffix)
            for scheme in [ColorScheme.light, .dark] {
                let image = ImageRenderer(content: MarginalPlotView(plot: plot, accent: .blue)
                    .frame(width: 720).fixedSize(horizontal: false, vertical: true)
                    .background(scheme == .light ? Color.white : Color.black).environment(\.colorScheme, scheme))
                XCTAssertGreaterThan(try redPixels(XCTUnwrap(image.nsImage?.tiffRepresentation)), 10, suffix)
            }
        }
        let outside = try run(";\nREFERENCE 1 100;\nREFERENCE 2 100")
        let images = try ResultGraphExport.marginal(XCTUnwrap(outside.minitabTables))
        XCTAssertEqual(try redPixels(XCTUnwrap(images.first)), 0)
    }

    func testMarginalReferenceLinesAppearInExportAfterMPX() throws {
        _ = NSApplication.shared
        let book = try DelimitedWorkbook.read(Data("X,Y\n0,10\n10,20\n20,30".utf8), name: "Reference")
        func run(_ references: String) throws -> AnalysisRun {
            let output = try SessionCommands.execute("MARGPLOT C2 * C1;\nSCALE 1;\nMIN 0;\nMAX 20;\nSCALE 2;\nMIN 10;\nMAX 30" + references + ".", workbook: book, sheetID: 0)
            XCTAssertNil(output.issue)
            return try XCTUnwrap(output.reports.first)
        }
        let plain = try run(""), withLines = try run(";\nREFERENCE 1 5;\nREFERENCE 2 25")
        func image(_ run: AnalysisRun) throws -> Data {
            try XCTUnwrap(ResultDocumentExport.blocks(for: run, source: .current).compactMap { if case .image(let data) = $0 { return data }; return nil }.first)
        }
        let rendered = try image(withLines)
        XCTAssertNotEqual(rendered, try image(plain))
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: file) }
        try MinitabProjectWriting.encode(SigmaProject(workbook: book, runs: [withLines])).write(to: file)
        XCTAssertEqual(rendered, try image(XCTUnwrap(WorkbookReading.openProject(file).runs.first)))
        if let folder = ProcessInfo.processInfo.environment["SIGMATAB_REFERENCE_SAMPLE"] {
            try rendered.write(to: URL(fileURLWithPath: folder).appendingPathComponent("reference-lines.png"))
        }
    }

    func testMarginalMajorTickCountIsPrintedAndExported() throws {
        _ = NSApplication.shared
        let book = try DelimitedWorkbook.read(Data("X,Y\n0,100\n10,200\n20,300".utf8), name: "Major ticks")
        func run(_ count: Int) throws -> AnalysisRun {
            let command = "MARGPLOT C2 * C1;\nSCALE 1;\nMIN 0;\nMAX 20;\nNMAJOR \(count)."
            let output = try SessionCommands.execute(command, workbook: book, sheetID: book.sheets[0].id)
            XCTAssertNil(output.issue)
            return try XCTUnwrap(output.reports.first)
        }
        let three = try run(3), five = try run(5)
        let plot = try XCTUnwrap(three.minitabTables.flatMap(MarginalPlot.init(tables:)))
        let pdf = try WorkspacePrinting.report(MarginalPlotView(plot: plot, accent: .blue))
        let text = (0..<pdf.pageCount).compactMap { pdf.page(at: $0)?.string }.joined(separator: " ")
        for label in ["0", "10", "20"] { XCTAssertTrue(text.contains(label), label) }
        func image(_ run: AnalysisRun) throws -> Data {
            try XCTUnwrap(ResultDocumentExport.blocks(for: run, source: .current).compactMap { if case .image(let data) = $0 { return data }; return nil }.first)
        }
        XCTAssertNotEqual(try image(three), try image(five))
        if let folder = ProcessInfo.processInfo.environment["SIGMATAB_NMAJOR_SAMPLE"] {
            try image(three).write(to: URL(fileURLWithPath: folder).appendingPathComponent("nmajor.png"))
        }
    }

    func testMarginalMinorGridAppearsInExportAndAfterMPX() throws {
        _ = NSApplication.shared
        let book = try DelimitedWorkbook.read(Data("X,Y\n0,10\n10,20\n20,30".utf8), name: "Grid")
        func run(_ count: Int) throws -> AnalysisRun {
            let output = try SessionCommands.execute("MARGPLOT C2 * C1;\nSCALE 1;\nTICK 0 10 20;\nNMINOR \(count);\nMGRID 1.", workbook: book, sheetID: book.sheets[0].id)
            XCTAssertNil(output.issue)
            return try XCTUnwrap(output.reports.first)
        }
        let noGrid = try run(0), withGrid = try run(3)
        func image(_ run: AnalysisRun) throws -> Data {
            let blocks = try ResultDocumentExport.blocks(for: run, source: .current)
            return try XCTUnwrap(blocks.compactMap { if case .image(let data) = $0 { return data }; return nil }.first)
        }
        let without = try image(noGrid), with = try image(withGrid)
        XCTAssertNotEqual(without, with)
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: file) }
        try MinitabProjectWriting.encode(SigmaProject(workbook: book, runs: [withGrid])).write(to: file)
        let reopened = try XCTUnwrap(WorkbookReading.openProject(file).runs.first)
        XCTAssertEqual(try image(reopened), with)
        if let folder = ProcessInfo.processInfo.environment["SIGMATAB_MARGINAL_MINOR_SAMPLE"] {
            try with.write(to: URL(fileURLWithPath: folder).appendingPathComponent("minor-grid.png"))
        }
    }

    func testLinePlotExportPreservesCategoriesWithoutInventingBrushedRows() throws {
        _ = NSApplication.shared
        let header = ["Label", "A", "B", "C"]
        let rows = (1...20).map { "Series\($0),\($0),\($0 + 1),\($0 + 2)" }
        let book = try DelimitedWorkbook.read(Data((header.joined(separator: ",") + "\n" + rows.joined(separator: "\n")).utf8), name: "Line")
        let output = try SessionCommands.execute("LPLOT C2-C4;\nROWSERIES;\nLABEL C1;\nCONNECT.", workbook: book, sheetID: book.sheets[0].id)
        XCTAssertNil(output.issue)
        let run = try XCTUnwrap(output.reports.first)
        let plot = try XCTUnwrap(run.timeSeriesPlot)
        XCTAssertFalse(plot.supportsBrushing)
        var wrongCommand = run
        wrongCommand.minitabCommandLines = ["TSPLOT C2."]
        XCTAssertThrowsError(try ResultDocumentExport.blocks(for: wrongCommand, source: .current))
        let plain = try ResultDocumentExport.blocks(for: run, source: .current)
        let brushed = try ResultDocumentExport.blocks(for: run, source: .current, brushedRows: [1, 2])
        let images = plain.compactMap { if case .image(let image) = $0 { return image }; return nil }
        XCTAssertEqual(images.count, 2)
        XCTAssertEqual(images, brushed.compactMap { if case .image(let image) = $0 { return image }; return nil })
        let key = TimeSeriesPlotView.cursorKey(facet: 0, indices: Array(plot.series.indices))
        let selected = try ResultDocumentExport.blocks(for: run, source: .current, timeSeriesCursors: [key: 1])
        let description = selected.compactMap { if case .text(let text) = $0 { return text }; return nil }.joined(separator: " ")
        XCTAssertTrue(description.contains("B"))
        XCTAssertTrue(description.contains("Series20"))
        XCTAssertFalse(description.contains("Строка 2"))
        let project = SigmaProject(workbook: book, runs: [run])
        let native = try SigmaProject.decode(project.encode())
        XCTAssertNoThrow(try ResultDocumentExport.blocks(for: XCTUnwrap(native.runs.first), source: .current))
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: file) }
        try MinitabProjectWriting.encode(project).write(to: file)
        let reopened = try WorkbookReading.openProject(file)
        XCTAssertNoThrow(try ResultDocumentExport.blocks(for: XCTUnwrap(reopened.runs.first), source: .current))
        for format in [ResultDocumentFormat.html, .rtf] {
            let data = try format.encode(selected)
            if let directory = ProcessInfo.processInfo.environment["SIGMATAB_LINE_SAMPLE"] {
                try data.write(to: URL(fileURLWithPath: directory).appendingPathComponent("LPLOT.\(format.rawValue)"))
            }
        }
    }

    func testLinePlotExportOnFiberStrengthReference() throws {
        struct Reference: Decodable { let `operator`: Int; let machine: Int; let mean: Double }
        guard let sampleDir = ProcessInfo.processInfo.environment["MINITAB_LINE_PLOT_SAMPLES"] else { throw XCTSkip("MINITAB_LINE_PLOT_SAMPLES is not set") }
        let folder = URL(fileURLWithPath: sampleDir)
        guard FileManager.default.fileExists(atPath: folder.appendingPathComponent("FiberStrength-Line.sigmatab").path) else { throw XCTSkip("FiberStrength reference unavailable") }
        let project = try WorkbookReading.openProject(folder.appendingPathComponent("FiberStrength-Line.sigmatab"))
        let run = try XCTUnwrap(project.runs.first { $0.timeSeriesPlot?.options.categoricalLinePlot == true })
        let plot = try XCTUnwrap(run.timeSeriesPlot)
        let reference = try JSONDecoder().decode([Reference].self, from: Data(contentsOf: folder.appendingPathComponent("fiber-means.json")))
        XCTAssertEqual(reference.count, 12)
        for point in reference {
            let series = try XCTUnwrap(plot.series.first { $0.name == String(point.machine) })
            XCTAssertEqual(try XCTUnwrap(series.values[point.operator - 1].number), point.mean, accuracy: 1e-12)
        }
        XCTAssertFalse(try ResultDocumentExport.blocks(for: run, source: .current).filter { if case .image = $0 { return true }; return false }.isEmpty)
    }

    func testNativeTimeSeriesExportsAllLegendsAndSelection() throws {
        _ = NSApplication.shared
        let names = (1...20).map { "Series_\(String(format: "%02d", $0))_long_name" }
        let rows = (1...20).map { row in (1...20).map { String($0 + row) }.joined(separator: ",") + ",Stage\(String(format: "%02d", row))" }
        let book = try DelimitedWorkbook.read(Data(((names + ["Stage"]).joined(separator: ",") + "\n" + rows.joined(separator: "\n")).utf8), name: "Series")
        let output = try SessionCommands.execute("TSPLOT C1-C20;\nOVERLAY;\nGROUP C21.", workbook: book, sheetID: book.sheets[0].id)
        XCTAssertNil(output.issue)
        let run = try XCTUnwrap(output.reports.first)
        let plot = try XCTUnwrap(run.timeSeriesPlot)
        XCTAssertEqual(plot.groupNames.count, 20)
        let plain = try ResultDocumentExport.blocks(for: run, source: .current)
        let images = plain.compactMap { if case .image(let image) = $0 { return image }; return nil }
        XCTAssertEqual(images.count, 4)
        let text = plain.compactMap { if case .text(let value) = $0 { return value }; return nil }.joined(separator: " ")
        for name in names { XCTAssertTrue(text.contains(name), name) }
        for name in plot.groupNames { XCTAssertTrue(text.contains(name), name) }
        let key = TimeSeriesPlotView.cursorKey(facet: 0, indices: Array(plot.series.indices))
        let selected = try ResultDocumentExport.blocks(for: run, source: .current, brushedRows: [1], timeSeriesCursors: [key: 2])
        let selectedImages = selected.compactMap { if case .image(let image) = $0 { return image }; return nil }
        XCTAssertNotEqual(images, selectedImages)
        let selectedText = selected.compactMap { if case .text(let value) = $0 { return value }; return nil }.joined(separator: " ")
        XCTAssertTrue(selectedText.contains("Строка 3"))
        XCTAssertTrue(selectedText.contains("Stage03"))
        XCTAssertThrowsError(try ResultDocumentExport.blocks(for: run, source: .current, timeSeriesCursors: [key: 999]))
        let native = try SigmaProject.decode(SigmaProject(workbook: book, runs: [run]).encode())
        XCTAssertNoThrow(try ResultDocumentExport.blocks(for: XCTUnwrap(native.runs.first), source: .current))
        for format in [ResultDocumentFormat.html, .rtf] {
            let data = try format.encode(selected)
            if let directory = ProcessInfo.processInfo.environment["SIGMATAB_NATIVE_TS_SAMPLE"] {
                try data.write(to: URL(fileURLWithPath: directory).appendingPathComponent("TSPLOT.\(format.rawValue)"))
            }
        }
    }

    func testNativeTimeSeriesExportsSeparateAndPanelLayouts() throws {
        _ = NSApplication.shared
        let header = (1...7).map { "S\($0)" } + ["Panel"]
        let rows = (1...8).map { row in (1...7).map { String($0 + row) }.joined(separator: ",") + ",P\((row + 1) / 2)" }
        let book = try DelimitedWorkbook.read(Data((header.joined(separator: ",") + "\n" + rows.joined(separator: "\n")).utf8), name: "Panels")
        let sheet = book.sheets[0]
        for layout in [TimeSeriesPlot.Layout.separate, .panels] {
            var options = TimeSeriesPlot.Options()
            options.layout = layout
            let plot = try TimeSeriesPlot.build(Array(sheet.columns.prefix(7)), options: options, panels: [sheet.columns[7]])
            let run = plot.report(in: sheet)
            let project = SigmaProject(workbook: book, runs: [run])
            let workspace = Workspace()
            workspace.project = project
            let pdf = try WorkspaceView(workspace: workspace).printResultDocument(run, project: project)
            let text = try XCTUnwrap(pdf.string)
            XCTAssertFalse(text.contains("Сохранить PNG"))
            XCTAssertTrue(text.contains("P4"))
            XCTAssertGreaterThanOrEqual(text.components(separatedBy: "S7").count - 1, 4)
            let blocks = try ResultDocumentExport.blocks(for: run, source: .current)
            XCTAssertEqual(blocks.filter { if case .image = $0 { return true }; return false }.count, 16)
        }
    }

    func testNativeTimeSeriesExportOnStockPriceReference() throws {
        struct Reference: Decodable { let observations: Int; let columns: [String: [Double]] }
        _ = NSApplication.shared
        guard let sampleDir = ProcessInfo.processInfo.environment["MINITAB_TSPLOT_SAMPLES"] else { throw XCTSkip("MINITAB_TSPLOT_SAMPLES is not set") }
        let folder = URL(fileURLWithPath: sampleDir)
        let file = folder.appendingPathComponent("StockPrice.MWX")
        guard FileManager.default.fileExists(atPath: file.path) else { throw XCTSkip("Minitab time series reference unavailable") }
        let book = try WorkbookReading.read(file)
        let output = try SessionCommands.execute("TSPLOT C1 C2;\nOVERLAY;\nLOWESS.", workbook: book, sheetID: book.sheets[0].id)
        XCTAssertNil(output.issue)
        let run = try XCTUnwrap(output.reports.first)
        let plot = try XCTUnwrap(run.timeSeriesPlot)
        let reference = try JSONDecoder().decode(Reference.self, from: Data(contentsOf: folder.appendingPathComponent("reference.json")))
        XCTAssertEqual(reference.observations, 24)
        for series in plot.series { XCTAssertEqual(series.values.compactMap(\.number), try XCTUnwrap(reference.columns[series.name])) }
        XCTAssertNotNil(plot.smoothers)
        XCTAssertFalse(try ResultDocumentExport.blocks(for: run, source: .current).filter { if case .image = $0 { return true }; return false }.isEmpty)
    }

    func testImportedTimeSeriesExportsAllGraphsAndSelection() throws {
        _ = NSApplication.shared
        guard let sampleDir = ProcessInfo.processInfo.environment["MINITAB_TSPLOT_SAMPLES"] else { throw XCTSkip("MINITAB_TSPLOT_SAMPLES is not set") }
        let folder = URL(fileURLWithPath: sampleDir)
        let path = folder.appendingPathComponent("StockPrice.MWX")
        guard FileManager.default.fileExists(atPath: path.path) else { throw XCTSkip("Minitab time series reference unavailable") }
        let book = try WorkbookReading.read(path)
        let sheet = try XCTUnwrap(book.sheets.first)
        let result = try SessionCommands.execute("TSPLOT C1 C2.", workbook: book, sheetID: sheet.id)
        XCTAssertNil(result.issue)
        let project = SigmaProject(workbook: book, runs: result.reports)
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: file) }
        try MinitabProjectWriting.encode(project).write(to: file)
        let current = try WorkbookReading.openProject(file)
        XCTAssertEqual(current.runs.compactMap(\.timeSeriesPlot), result.reports.compactMap(\.timeSeriesPlot))
        for report in current.runs {
            let blocks = try ResultDocumentExport.blocks(for: report, source: .current)
            XCTAssertTrue(blocks.contains { if case .image = $0 { return true }; return false })
        }
        // Verify the linked figures emitted by older releases as separate import fixtures.
        try MinitabProjectWriting.archiveContents(project, legacyGraphLinks: true).data.write(to: file)
        let reopened = try WorkbookReading.openProject(file)
        let graphs = reopened.runs.flatMap { $0.minitabGraphs ?? [] }.compactMap(\.timeSeries)
        XCTAssertEqual(graphs.count, 2)
        XCTAssertEqual(graphs.map(\.values), sheet.columns.prefix(2).map { $0.values.compactMap(\.number) })
        struct Reference: Decodable { let observations: Int; let columns: [String: [Double]] }
        let reference = try JSONDecoder().decode(Reference.self, from: Data(contentsOf: folder.appendingPathComponent("reference.json")))
        XCTAssertEqual(reference.observations, 24)
        for graph in graphs { XCTAssertEqual(graph.values, try XCTUnwrap(reference.columns[graph.valueAxis])) }
        XCTAssertTrue(graphs.allSatisfy { $0.sourceRows == Array(1...24) })
        let runs = reopened.runs.filter { $0.minitabGraphs?.contains(where: { $0.timeSeries != nil }) == true }
        XCTAssertFalse(runs.isEmpty)
        for (index, run) in runs.enumerated() {
            let plain = try ResultDocumentExport.blocks(for: run, source: .current)
            let selected = try ResultDocumentExport.blocks(for: run, source: .current, brushedRows: [1])
            let images = selected.compactMap { if case .image(let data) = $0 { return data }; return nil }
            let original = plain.compactMap { if case .image(let data) = $0 { return data }; return nil }
            XCTAssertEqual(images.count, run.minitabGraphs?.count)
            XCTAssertNotEqual(images, original)
            for format in [ResultDocumentFormat.html, .rtf] {
                let data = try format.encode(selected)
                if let directory = ProcessInfo.processInfo.environment["SIGMATAB_IMPORTED_TS_SAMPLE"] {
                    try data.write(to: URL(fileURLWithPath: directory).appendingPathComponent("TS-\(index + 1).\(format.rawValue)"))
                }
            }
        }
    }

    func testImportedTimeSeriesGapsSurviveDocumentExport() throws {
        _ = NSApplication.shared
        let fixture = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Fixtures/TimeSeriesGapsExclude.mpx")
        try XCTSkipUnless(FileManager.default.fileExists(atPath: fixture.path), "Optional local Minitab fixture TimeSeriesGapsExclude.mpx is unavailable")
        let project = try WorkbookReading.openProject(fixture)
        let reopened = try SigmaProject.decode(project.encode())
        let runs = reopened.runs.filter { $0.minitabGraphs?.contains(where: { $0.timeSeries?.segments != nil }) == true }
        XCTAssertEqual(runs.count, 2)
        for (index, run) in runs.enumerated() {
            let blocks = try ResultDocumentExport.blocks(for: run, source: .current)
            for paragraph in run.minitabOutputText ?? [] {
                XCTAssertTrue(blocks.contains { if case .text(let text) = $0 { return text == paragraph }; return false })
            }
            let images = blocks.compactMap { if case .image(let data) = $0 { return data }; return nil }
            XCTAssertEqual(images.count, 1)
            if let directory = ProcessInfo.processInfo.environment["SIGMATAB_IMPORTED_GAPS_SAMPLE"] {
                try images[0].write(to: URL(fileURLWithPath: directory).appendingPathComponent("gaps-\(index).png"))
            }
            XCTAssertFalse(try ResultDocumentFormat.html.encode(blocks).isEmpty)
            XCTAssertFalse(try ResultDocumentFormat.rtf.encode(blocks).isEmpty)
        }
    }

    func testAreaExportPreservesPanelsAndLongLegend() throws {
        _ = NSApplication.shared
        let names = (1...20).map { "Series_\(String(format: "%02d", $0))_long_name" }
        let rows = (1...8).map { row in (1...20).map { String($0 + row) }.joined(separator: ",") + ",Panel\((row + 1) / 2)" }
        let book = try DelimitedWorkbook.read(Data(((names + ["Panel"]).joined(separator: ",") + "\n" + rows.joined(separator: "\n")).utf8), name: "Area")
        let outcome = try SessionCommands.execute("ARGRAPH C1-C20;\nPANEL C21.", workbook: book, sheetID: book.sheets[0].id)
        XCTAssertNil(outcome.issue)
        let run = try XCTUnwrap(outcome.reports.first)
        let plot = try XCTUnwrap(run.timeSeriesPlot)
        XCTAssertEqual(plot.facets.count, 4)
        let blocks = try ResultDocumentExport.blocks(for: run, source: .current)
        let images = blocks.compactMap { if case .image(let data) = $0 { return data }; return nil }
        XCTAssertEqual(images.count, 4)
        let key = TimeSeriesPlotView.cursorKey(facet: 0, indices: Array(plot.series.indices))
        let selected = try ResultDocumentExport.blocks(for: run, source: .current, timeSeriesCursors: [key: 1])
        let selectedImages = selected.compactMap { if case .image(let data) = $0 { return data }; return nil }
        XCTAssertEqual(selectedImages.count, images.count)
        XCTAssertNotEqual(selectedImages.first, images.first)
        XCTAssertEqual(selectedImages.last, images.last)
        let selectedText = selected.compactMap { if case .text(let value) = $0 { return value }; return nil }.joined(separator: " ")
        XCTAssertTrue(selectedText.contains("Panel1 · Строка 2"))
        XCTAssertTrue(selectedText.contains("Series_20_long_name: 22"))
        let panels = plot.facets[...]
        let pngPlain = try XCTUnwrap(TimeSeriesFacetGrid(result: plot, facets: panels).pngData())
        let pngSelected = try XCTUnwrap(TimeSeriesFacetGrid(result: plot, facets: panels, cursor: { facet, _ in .constant(facet == 0 ? 1 : nil) }).pngData())
        XCTAssertNotEqual(pngPlain, pngSelected)
        XCTAssertThrowsError(try ResultDocumentExport.blocks(for: run, source: .current, timeSeriesCursors: [key: 999]))
        XCTAssertThrowsError(try ResultDocumentExport.blocks(for: run, source: .current, timeSeriesCursors: ["unknown": 0]))
        let separate = try SessionCommands.execute("ARGRAPH C1-C20;\nPANEL C21;\nSEPARATE.", workbook: book, sheetID: book.sheets[0].id)
        XCTAssertNil(separate.issue)
        let separateRun = try XCTUnwrap(separate.reports.first)
        XCTAssertEqual(try ResultDocumentExport.blocks(for: separateRun, source: .current).filter { if case .image = $0 { return true }; return false }.count, 8)
        let text = blocks.compactMap { if case .text(let value) = $0 { return value }; return nil }.joined(separator: " ")
        for name in names { XCTAssertEqual(text.components(separatedBy: name).count - 1, 1, name) }
        let project = SigmaProject(workbook: book, runs: [run])
        let path = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: path) }
        try MinitabProjectWriting.encode(project).write(to: path)
        let reopened = try XCTUnwrap(WorkbookReading.openProject(path).runs.first)
        let reopenedBlocks = try ResultDocumentExport.blocks(for: reopened, source: .current)
        XCTAssertEqual(reopenedBlocks.filter { if case .image = $0 { return true }; return false }.count, 4)
        let reopenedText = reopenedBlocks.compactMap { if case .text(let value) = $0 { return value }; return nil }.joined(separator: " ")
        for name in names { XCTAssertTrue(reopenedText.contains(name), name) }
        for format in [ResultDocumentFormat.html, .rtf] {
            let data = try format.encode(blocks)
            if let directory = ProcessInfo.processInfo.environment["SIGMATAB_AREA_EXPORT_SAMPLE"] {
                let folder = URL(fileURLWithPath: directory)
                try data.write(to: folder.appendingPathComponent("AREA.\(format.rawValue)"))
                try format.encode(selected).write(to: folder.appendingPathComponent("AREA-SELECTED.\(format.rawValue)"))
            }
        }
    }

    func testAreaExportOnEmploymentReference() throws {
        struct Reference: Decodable {
            struct Observation: Decodable { let boundaries: [Double] }
            let observations: [Observation]
        }
        _ = NSApplication.shared
        guard let sampleDir = ProcessInfo.processInfo.environment["MINITAB_AREA_SAMPLES"] else { throw XCTSkip("MINITAB_AREA_SAMPLES is not set") }
        let folder = URL(fileURLWithPath: sampleDir)
        let path = folder.appendingPathComponent("EmploymentTrends-Area.sigmatab")
        guard FileManager.default.fileExists(atPath: path.path) else { throw XCTSkip("Area reference unavailable") }
        let project = try SigmaProject.decode(Data(contentsOf: path))
        let run = try XCTUnwrap(project.runs.first)
        let plot = try XCTUnwrap(run.timeSeriesPlot)
        let expected = try JSONDecoder().decode(Reference.self, from: Data(contentsOf: folder.appendingPathComponent("employment-stacks.json")))
        XCTAssertEqual(expected.observations.count, 60)
        for (row, reference) in expected.observations.enumerated() {
            let actual = plot.areaBands(at: row).reversed()
            XCTAssertEqual(actual.count, reference.boundaries.count)
            for (band, boundary) in zip(actual, reference.boundaries) {
                XCTAssertEqual(try XCTUnwrap(band).total, boundary, accuracy: 1e-9)
            }
        }
        XCTAssertFalse(try ResultDocumentExport.blocks(for: run, source: .current).filter { if case .image = $0 { return true }; return false }.isEmpty)
    }

    func testFishboneExportOnSurfaceFlawsReference() throws {
        struct Reference: Decodable {
            struct Cause: Decodable { let label: String; let subcauses: [String] }
            struct Branch: Decodable { let number: Int; let label: String; let causes: [Cause] }
            let effect: String
            let branches: [Branch]
        }
        _ = NSApplication.shared
        guard let sampleDir = ProcessInfo.processInfo.environment["MINITAB_FISHBONE_SAMPLES"] else { throw XCTSkip("MINITAB_FISHBONE_SAMPLES is not set") }
        let folder = URL(fileURLWithPath: sampleDir)
        let path = folder.appendingPathComponent("Surface-Flaws.sigmatab")
        guard FileManager.default.fileExists(atPath: path.path) else { throw XCTSkip("Minitab fishbone reference unavailable") }
        let reference = try JSONDecoder().decode(Reference.self, from: Data(contentsOf: folder.appendingPathComponent("Surface-Flaws-verified.json")))
        let project = try SigmaProject.decode(Data(contentsOf: path))
        let run = try XCTUnwrap(project.runs.first)
        let chart = try XCTUnwrap(run.minitabTables.flatMap(Fishbone.init(tables:)))
        XCTAssertEqual(chart.effect, reference.effect)
        XCTAssertEqual(chart.branches.count, reference.branches.count)
        for (actual, expected) in zip(chart.branches, reference.branches) {
            XCTAssertEqual(actual.number, expected.number)
            XCTAssertEqual(actual.label, expected.label)
            XCTAssertEqual(actual.causes.count, expected.causes.count)
            for (cause, expectedCause) in zip(actual.causes, expected.causes) {
                XCTAssertEqual(cause.label, expectedCause.label)
                XCTAssertEqual(cause.subcauses, expectedCause.subcauses)
            }
        }
        let blocks = try ResultDocumentExport.blocks(for: run, source: .current)
        XCTAssertFalse(blocks.filter { if case .image = $0 { return true }; return false }.isEmpty)
        let text = blocks.compactMap { if case .text(let value) = $0 { return value }; return nil }.joined(separator: " ")
        for branch in reference.branches {
            for cause in branch.causes {
                XCTAssertTrue(text.contains(cause.label))
                for subcause in cause.subcauses { XCTAssertTrue(text.contains(subcause)) }
            }
        }
    }

    func testFishboneExportKeepsAllBranchesAndAnnotations() throws {
        _ = NSApplication.shared
        let book = try DelimitedWorkbook.read(Data("X\n1\n".utf8), name: "Fishbone")
        let branches = (1...10).map { "BRANCH \($0) \"Cause_\($0)_with_long_text_for_export\"" }
        let command = (["FISHBONE"] + branches + ["SUBBRANCH 1 \"Detailed_subcause\"", "EFFECT \"A_very_long_effect_name_for_document\"", "ELLIPSE .1 .2 .8 .7", "ECOLOR 25"]).joined(separator: ";\n") + "."
        let result = try SessionCommands.execute(command, workbook: book, sheetID: book.sheets[0].id)
        XCTAssertNil(result.issue)
        let run = try XCTUnwrap(result.reports.first)
        let chart = try XCTUnwrap(run.minitabTables.flatMap(Fishbone.init(tables:)))
        XCTAssertEqual(chart.branches.count, 10)
        XCTAssertEqual(chart.ellipses.count, 1)
        let blocks = try ResultDocumentExport.blocks(for: run, source: .current)
        let images = blocks.compactMap { if case .image(let data) = $0 { return data }; return nil }
        XCTAssertGreaterThan(images.count, 1)
        let without = try ResultDocumentExport.blocks(for: Fishbone.annotate(run, with: []), source: .current)
        XCTAssertNotEqual(images, without.compactMap { if case .image(let data) = $0 { return data }; return nil })
        let text = blocks.compactMap { block -> String? in
            switch block { case .text(let s): return s; case .headedTable(_, let rows): return rows.flatMap { $0 }.joined(separator: " "); default: return nil }
        }.joined(separator: " ")
        for n in 1...10 { XCTAssertTrue(text.contains("Cause_\(n)_with_long_text_for_export")) }
        XCTAssertTrue(text.contains("Detailed_subcause"))
        XCTAssertTrue(text.contains("A_very_long_effect_name_for_document"))
        let project = SigmaProject(workbook: book, runs: [run])
        let path = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: path) }
        try MinitabProjectWriting.encode(project).write(to: path)
        let reopened = try XCTUnwrap(WorkbookReading.openProject(path).runs.first)
        XCTAssertNoThrow(try ResultDocumentExport.blocks(for: reopened, source: .current))
        for format in [ResultDocumentFormat.html, .rtf] {
            let data = try format.encode(blocks)
            if let directory = ProcessInfo.processInfo.environment["SIGMATAB_FISHBONE_EXPORT_SAMPLE"] {
                try data.write(to: URL(fileURLWithPath: directory).appendingPathComponent("FISHBONE.\(format.rawValue)"))
            }
        }
    }

    func testVariabilityExportKeepsWideGroupsAndSelection() throws {
        _ = NSApplication.shared
        for count in [1, 20, 21, 39, 58] {
            let pages = ResultGraphExport.variabilityRanges(count: count)
            XCTAssertEqual(Set(pages.flatMap(Array.init)), Set(0..<count))
            if count > 1 {
                for edge in 0..<(count - 1) {
                    XCTAssertTrue(pages.contains { $0.contains(edge) && $0.contains(edge + 1) })
                }
            }
        }
        let rows = (1...25).flatMap { group in (1...2).map { "\(group + $0),Group\(String(format: "%02d", group))" } }
        let book = try DelimitedWorkbook.read(Data(("Y,Factor\n" + rows.joined(separator: "\n")).utf8), name: "Wide")
        let command = "NMVARCHART;\nRESPONSE C1;\nFACTORS C2;\nDATAON;\nRANGE;\nCELLON;\nOMEAN;\nGSTD;\nSMEAN."
        let result = try SessionCommands.execute(command, workbook: book, sheetID: book.sheets[0].id)
        XCTAssertNil(result.issue)
        let run = try XCTUnwrap(result.reports.first)
        let plain = try ResultDocumentExport.blocks(for: run, source: .current)
        let selected = try ResultDocumentExport.blocks(for: run, source: .current, brushedRows: [1])
        let images = selected.compactMap { if case .image(let data) = $0 { return data }; return nil }
        let originals = plain.compactMap { if case .image(let data) = $0 { return data }; return nil }
        XCTAssertEqual(images.count, 4)
        XCTAssertNotEqual(images.first, originals.first)
        XCTAssertTrue(selected.contains { if case .headedTable(_, let rows) = $0 { return rows.count == 25 }; return false })
        for format in [ResultDocumentFormat.html, .rtf] {
            let data = try format.encode(selected)
            if let directory = ProcessInfo.processInfo.environment["SIGMATAB_VARIABILITY_EXPORT_SAMPLE"] {
                try data.write(to: URL(fileURLWithPath: directory).appendingPathComponent("VARIABILITY.\(format.rawValue)"))
            }
        }
    }

    func testMultiVariExportOnSinteringReference() throws {
        _ = NSApplication.shared
        guard let sampleDir = ProcessInfo.processInfo.environment["MINITAB_MULTIVARI_SAMPLES"] else { throw XCTSkip("MINITAB_MULTIVARI_SAMPLES is not set") }
        let folder = URL(fileURLWithPath: sampleDir)
        let path = folder.appendingPathComponent("SinteringTime-MultiVari.sigmatab")
        guard FileManager.default.fileExists(atPath: path.path) else { throw XCTSkip("Minitab reference unavailable") }
        let project = try SigmaProject.decode(Data(contentsOf: path))
        let run = try XCTUnwrap(project.runs.first)
        let plot = try XCTUnwrap(run.minitabTables.flatMap(VariabilityChart.init))
        XCTAssertEqual(plot.groups.count, 9)
        XCTAssertEqual(plot.groups.flatMap(\.observations).count, 27)
        XCTAssertEqual(plot.overallMean, 20.666666666666668, accuracy: 1e-12)
        let reference = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: folder.appendingPathComponent("sintering-reference.json"))) as? [String: Any])
        let metals = try XCTUnwrap(reference["metalGroups"] as? [[String: Any]])
        let metalIndex = try XCTUnwrap(plot.factors.firstIndex(of: "MetalType"))
        let timeIndex = try XCTUnwrap(plot.factors.firstIndex(of: "SinterTime"))
        for group in plot.groups {
            let metal = try XCTUnwrap(group.levels[metalIndex].number)
            let time = try XCTUnwrap(group.levels[timeIndex].number.flatMap(Int.init(exactly:)))
            let referenceMetal = try XCTUnwrap(metals.first { ($0["MetalType"] as? Double) == metal })
            let means = try XCTUnwrap(referenceMetal["meansByTime"] as? [String: Double])
            XCTAssertEqual(group.mean, try XCTUnwrap(means[String(time)]), accuracy: 1e-12)
        }
        let plain = try ResultDocumentExport.blocks(for: run, source: .current)
        let selected = try ResultDocumentExport.blocks(for: run, source: .current, brushedRows: [1])
        let images = plain.compactMap { if case .image(let data) = $0 { return data }; return nil }
        let selectedImages = selected.compactMap { if case .image(let data) = $0 { return data }; return nil }
        XCTAssertEqual(images.count, 2)
        XCTAssertEqual(images, selectedImages)
        if let directory = ProcessInfo.processInfo.environment["SIGMATAB_MULTIVARI_EXPORT_SAMPLE"] {
            let base = URL(fileURLWithPath: directory)
            for (index, image) in images.enumerated() {
                try image.write(to: base.appendingPathComponent("multivari-\(index + 1).png"))
            }
            try ResultDocumentFormat.rtf.encode(plain).write(to: base.appendingPathComponent("MULTIVARI.rtf"))
        }
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: file) }
        try MinitabProjectWriting.encode(project).write(to: file)
        let reopened = try XCTUnwrap(WorkbookReading.openProject(file).runs.first)
        XCTAssertNoThrow(try ResultDocumentExport.blocks(for: reopened, source: .current))
    }

    func testSymmetryExportPreservesReferenceAndSelection() throws {
        _ = NSApplication.shared
        guard let sampleDir = ProcessInfo.processInfo.environment["MINITAB_SYMMETRY_SAMPLES"] else { throw XCTSkip("MINITAB_SYMMETRY_SAMPLES is not set") }
        let folder = URL(fileURLWithPath: sampleDir)
        guard FileManager.default.fileExists(atPath: folder.appendingPathComponent("CerealBoxWeight-Symmetry.sigmatab").path) else { throw XCTSkip("Minitab symmetry reference unavailable") }
        let project = try SigmaProject.decode(Data(contentsOf: folder.appendingPathComponent("CerealBoxWeight-Symmetry.sigmatab")))
        let run = try XCTUnwrap(project.runs.first)
        let tables = try XCTUnwrap(run.minitabTables)
        let reference = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: folder.appendingPathComponent("cereal-reference.json"))) as? [String: Any])
        let pairs = try XCTUnwrap(reference["pairs"] as? [[Double]])
        let points = SymmetryPlot.points(in: tables[0])
        XCTAssertEqual(points.count, pairs.count)
        for (point, expected) in zip(points, pairs) {
            XCTAssertEqual(point.upper, expected[0], accuracy: 1e-12)
            XCTAssertEqual(point.lower, expected[1], accuracy: 1e-12)
        }
        XCTAssertNoThrow(try ResultDocumentExport.blocks(for: run, source: .current))
        let recalculated = try SessionCommands.execute("SYMPLOT 'Weight'.", workbook: project.workbook, sheetID: project.workbook.sheets[0].id)
        XCTAssertNil(recalculated.issue)
        let linkedRun = try XCTUnwrap(recalculated.reports.first)
        let linked = try XCTUnwrap(linkedRun.minitabTables?.first)
        let row = try XCTUnwrap(SymmetryPlot.points(in: linked).first?.sourceRows.first)
        let plain = try ResultDocumentExport.blocks(for: linkedRun, source: .current)
        let selected = try ResultDocumentExport.blocks(for: linkedRun, source: .current, brushedRows: IndexSet(integer: row))
        let images = selected.compactMap { if case .image(let data) = $0 { return data }; return nil }
        let original = plain.compactMap { if case .image(let data) = $0 { return data }; return nil }
        XCTAssertEqual(images.count, 1)
        XCTAssertNotEqual(images.first, original.first)
        let mpx = try MinitabProjectWriting.encode(project)
        let path = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: path) }
        try mpx.write(to: path)
        let reopened = try XCTUnwrap(WorkbookReading.openProject(path).runs.first)
        XCTAssertEqual(try ResultDocumentExport.blocks(for: reopened, source: .current).filter { if case .image = $0 { return true }; return false }.count, 1)
        for format in [ResultDocumentFormat.html, .rtf] {
            let data = try format.encode(selected)
            if let directory = ProcessInfo.processInfo.environment["SIGMATAB_SYMMETRY_EXPORT_SAMPLE"] {
                try data.write(to: URL(fileURLWithPath: directory).appendingPathComponent("SYMMETRY.\(format.rawValue)"))
            }
        }
    }

    func testFiveMainEffectPanelsPrintTogether() throws {
        _ = NSApplication.shared
        let names = ["Variety", "Light", "Fertilizer", "Water", "Spraying"]
        let settings = RawEffectsPlot.options(factors: names, interaction: false, grand: 0.7, title: nil)
        let panels = names.map { name in
            MinitabProjectTable(section: RawEffectsPlot.panelSection, title: name, headers: [name, "", "Slopes"],
                                rows: [[.text("1"), .missing, .number(0.6)], [.text("2"), .missing, .number(0.8)]])
        }
        let graph = MinitabProjectGraph(title: "Main Effects Plot for Slopes", tables: [settings] + panels)
        let pdf = try WorkspacePrinting.report(MinitabImportedGraphView(graph: graph))
        XCTAssertEqual(pdf.pageCount, 1)
        let text = try XCTUnwrap(pdf.string)
        for name in names { XCTAssertTrue(text.contains(name)) }
    }

    func testImportedParallelPrintIncludesBothAxes() throws {
        _ = NSApplication.shared
        let book = try DelimitedWorkbook.read(Data("First,Last\n1,2\n3,4".utf8), name: "Profiles")
        let result = try SessionCommands.execute("PARPLOT C1-C2.", workbook: book, sheetID: book.sheets[0].id)
        let table = try XCTUnwrap(result.reports.first?.minitabTables?.first)
        let graph = MinitabProjectGraph(title: "", tables: [table])
        let pdf = try WorkspacePrinting.report(MinitabImportedGraphView(graph: graph))
        let words = try XCTUnwrap(pdf.string)
        XCTAssertTrue(words.contains("First"))
        XCTAssertTrue(words.contains("Last"))
    }

    func testParallelExportWithBacteriaReference() throws {
        struct Reference: Decodable {
            struct Profile: Decodable {
                let label: String
                let values: [Double]
                let percent_of_range: [Double]
            }
            let variables: [String]
            let domains: [[Double]]
            let profiles: [Profile]
        }
        guard let directory = ProcessInfo.processInfo.environment["MINITAB_PARALLEL_SAMPLES"] else { throw XCTSkip("MINITAB_PARALLEL_SAMPLES is not set") }
        let folder = URL(fileURLWithPath: directory)
        guard FileManager.default.fileExists(atPath: folder.appendingPathComponent("bacteria-profiles.json").path) else {
            throw XCTSkip("Minitab reference is unavailable")
        }
        _ = NSApplication.shared
        let reference = try JSONDecoder().decode(Reference.self, from: Data(contentsOf: folder.appendingPathComponent("bacteria-profiles.json")))
        let project = try SigmaProject.decode(Data(contentsOf: folder.appendingPathComponent("BacteriaGrowth-Parallel.sigmatab")))
        let run = try XCTUnwrap(project.runs.first)
        let plot = try XCTUnwrap(run.minitabTables?.compactMap(ParallelCoordinates.init(table:)).first)
        XCTAssertEqual(plot.axes.map(\.label), reference.variables)
        XCTAssertEqual(plot.profiles.count, reference.profiles.count)
        for (axis, domain) in zip(plot.axes, reference.domains) {
            XCTAssertEqual(axis.bounds.lowerBound, domain[0], accuracy: 1e-12)
            XCTAssertEqual(axis.bounds.upperBound, domain[1], accuracy: 1e-12)
        }
        for (profile, expected) in zip(plot.profiles, reference.profiles) {
            XCTAssertEqual(profile.label, expected.label)
            for index in plot.axes.indices {
                let value = try XCTUnwrap(profile.values[index])
                XCTAssertEqual(value, expected.values[index], accuracy: 1e-12)
                XCTAssertEqual(plot.axes[index].position(value), expected.percent_of_range[index], accuracy: 1e-12)
            }
        }
        let images = try ResultDocumentExport.blocks(for: run, source: .current).filter { if case .image = $0 { return true }; return false }
        XCTAssertFalse(images.isEmpty)
    }

    func testParallelAxisPagesPreserveEveryAdjacentConnection() {
        for count in [2, 5, 6, 11, 19] {
            let ranges = ResultGraphExport.parallelAxisRanges(count: count)
            var seen = Set<Int>()
            for range in ranges {
                XCTAssertGreaterThanOrEqual(range.count, 2)
                for edge in range.lowerBound..<(range.upperBound - 1) {
                    XCTAssertTrue(seen.insert(edge).inserted)
                }
            }
            XCTAssertEqual(seen, Set(0..<(count - 1)))
        }
    }

    func testWideParallelCoordinatesKeepGroupsAndExportHighlight() throws {
        _ = NSApplication.shared
        let names = (1...11).map { "Variable_\(String(format: "%02d", $0))_long_name" }
        var rows: [String] = []
        for panel in 1...2 {
            for group in 1...12 {
                var values = (1...11).map { String($0 * group + panel) }
                if group == 2 { values[4] = "" }
                values += ["Group\(String(format: "%02d", group))", "Panel\(panel)"]
                rows.append(values.joined(separator: ","))
            }
        }
        let csv = (names + ["Group", "Panel"]).joined(separator: ",") + "\n" + rows.joined(separator: "\n")
        let book = try DelimitedWorkbook.read(Data(csv.utf8), name: "Parallel")
        let output = try SessionCommands.execute("PARPLOT C1-C11;\nGROUP C12;\nMULTIPLE C13.", workbook: book, sheetID: book.sheets[0].id)
        XCTAssertNil(output.issue)
        let run = try XCTUnwrap(output.reports.first)
        let tables = try XCTUnwrap(run.minitabTables)
        let plots = tables.compactMap(ParallelCoordinates.init(table:))
        XCTAssertEqual(plots.count, 2)
        XCTAssertEqual(plots[0].axes.count, 11)
        XCTAssertTrue(plots[0].profiles.contains { $0.values.contains(where: { $0 == nil }) })
        let plain = try ResultDocumentExport.blocks(for: run, source: .current)
        let selected = try ResultDocumentExport.blocks(for: run, source: .current, parallelHighlights: [0: 0])
        let plainImages = plain.compactMap { if case .image(let data) = $0 { return data }; return nil }
        let images = selected.compactMap { if case .image(let data) = $0 { return data }; return nil }
        XCTAssertEqual(images.count, 12)
        XCTAssertNotEqual(try XCTUnwrap(images.first), try XCTUnwrap(plainImages.first))
        let textBlocks = selected.compactMap { if case .text(let text) = $0 { return text }; return nil }.joined(separator: "\n")
        for name in names { XCTAssertTrue(textBlocks.contains(name), name) }
        let project = SigmaProject(workbook: book, runs: [run])
        let workspace = Workspace()
        workspace.project = project
        let resultView = WorkspaceView(workspace: workspace)
        let report = SigmaProject.Report(title: "Parallel", items: [.init(.analysis(runID: run.id, caption: ""))])
        for document in [try resultView.printResultDocument(run, project: project),
                         try resultView.printProjectReportDocument(report, project: project)] {
            let printed = try XCTUnwrap(document.string)
            XCTAssertTrue(printed.contains("Оси 9–11"), printed)
            XCTAssertTrue(printed.contains("Group01") && printed.contains("Group12"), printed)
        }
        let view = ParallelCoordinatesView(plot: plots[0], highlightedGroup: .constant(0), axisRange: 0..<5, legendRange: 0..<10)
        let pdf = try WorkspacePrinting.report(view)
        let text = (0..<pdf.pageCount).compactMap { pdf.page(at: $0)?.string }.joined(separator: "\n")
        XCTAssertTrue(text.contains("Выделена группа"))
        XCTAssertTrue(text.contains("Group01"))
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: file) }
        try MinitabProjectWriting.encode(SigmaProject(workbook: book, runs: [run])).write(to: file)
        let reopened = try XCTUnwrap(WorkbookReading.openProject(file).runs.first)
        XCTAssertEqual(try ResultDocumentExport.blocks(for: reopened, source: .current).filter { if case .image = $0 { return true }; return false }.count, 12)
        for format in [ResultDocumentFormat.html, .rtf] {
            let data = try format.encode(selected)
            let type: NSAttributedString.DocumentType = format == .html ? .html : .rtf
            let parsed = try NSAttributedString(data: data, options: [.documentType: type], documentAttributes: nil).string
            for name in names { XCTAssertTrue(parsed.contains(name), name) }
            if let folder = ProcessInfo.processInfo.environment["SIGMATAB_PARALLEL_EXPORT_SAMPLE"] {
                try data.write(to: URL(fileURLWithPath: folder).appendingPathComponent("PARALLEL.\(format.rawValue)"))
            }
        }
        if let folder = ProcessInfo.processInfo.environment["SIGMATAB_PARALLEL_EXPORT_SAMPLE"] {
            for (index, image) in images.enumerated() {
                try image.write(to: URL(fileURLWithPath: folder).appendingPathComponent("segment-\(index + 1).png"))
            }
        }
    }
    func testCorrelogramPagesCoverEveryCoefficientExactlyOnce() {
        for count in [1, 7, 13, 27] {
            let pages = ResultGraphExport.correlogramRanges(count: count)
            var seen = Set<String>()
            for page in pages {
                for row in page.rows {
                    for column in page.columns where column <= row {
                        XCTAssertTrue(seen.insert("\(row):\(column)").inserted)
                    }
                }
            }
            XCTAssertEqual(seen.count, count * (count + 1) / 2)
            for row in 0..<count {
                for column in 0...row { XCTAssertTrue(seen.contains("\(row):\(column)")) }
            }
        }
    }

    func testMarginalPlotDoesNotPrintAnEmptyTrailingPage() throws {
        _ = NSApplication.shared
        let book = try DelimitedWorkbook.read(Data("Y,X\n1,3\n2,6\n3,4\n4,1".utf8), name: "Print")
        let result = try SessionCommands.execute("MARGPLOT C1 * C2.", workbook: book, sheetID: book.sheets[0].id)
        let run = try XCTUnwrap(result.reports.first)
        let project = SigmaProject(workbook: book, runs: [run])
        let workspace = Workspace()
        workspace.project = project
        let pdf = try WorkspaceView(workspace: workspace).printResultDocument(run, project: project)
        XCTAssertEqual(pdf.pageCount, 1)
        XCTAssertTrue(pdf.page(at: 0)?.string?.contains(run.title) == true)
    }

    func testStandaloneMatrixAndCorrelogramPrintTheGraphWithItsLabels() throws {
        _ = NSApplication.shared
        let book = try DelimitedWorkbook.read(Data("North,South,West\n1,3,8\n2,6,5\n3,4,7\n4,1,6".utf8), name: "Print")
        for command in ["GCORRELATION C1 C2 C3.", "MATRIXPLOT C1 C2 C3."] {
            let result = try SessionCommands.execute(command, workbook: book, sheetID: book.sheets[0].id)
            let run = try XCTUnwrap(result.reports.first)
            let project = SigmaProject(workbook: book, runs: [run])
            let workspace = Workspace()
            workspace.project = project
            let pdf = try WorkspaceView(workspace: workspace).printResultDocument(run, project: project)
            XCTAssertEqual(pdf.pageCount, 1, command)
            let text = try XCTUnwrap(pdf.page(at: 0)?.string)
            let expected = command.hasPrefix("GCORRELATION") ? "Пирсона" : "West"
            XCTAssertTrue(text.contains(expected), text)
            if command.hasPrefix("MATRIXPLOT") {
                // Once in the inputs and once in the bottom-right cell.
                XCTAssertEqual(text.components(separatedBy: "West").count, 3, text)
            }
            let report = SigmaProject.Report(title: "Print", items: [.init(.analysis(runID: run.id, caption: ""))])
            let printed = try WorkspaceView(workspace: workspace).printProjectReportDocument(report, project: project)
            XCTAssertTrue(printed.string?.contains(expected) == true)
        }
    }

    func testWideCorrelogramExportsAllBlocksAndReopens() throws {
        _ = NSApplication.shared
        let names = (1...15).map { "Var\(String(format: "%02d", $0))" }
        var lines: [String] = []
        for row in 1...20 {
            var values: [String] = []
            for column in 1...15 {
                let value = column == 15 ? 1 : (row * column + row * row) % (31 + column)
                values.append(String(value))
            }
            lines.append(values.joined(separator: ","))
        }
        let data = lines.joined(separator: "\n")
        let book = try DelimitedWorkbook.read(Data((names.joined(separator: ",") + "\n" + data).utf8), name: "Wide")
        let result = try SessionCommands.execute("GCORRELATION C1-C15;\nR.", workbook: book, sheetID: book.sheets[0].id)
        XCTAssertNil(result.issue)
        let run = try XCTUnwrap(result.reports.first)
        let plot = try XCTUnwrap(run.minitabTables?.compactMap(Correlogram.init(table:)).first)
        XCTAssertEqual(plot.coefficients.count, 14)
        XCTAssertTrue(plot.coefficients.flatMap { $0 }.contains(where: { $0 == nil }))
        let pages = ResultGraphExport.correlogramRanges(count: plot.coefficients.count)
        let blocks = try ResultDocumentExport.blocks(for: run, source: .current)
        let images = blocks.compactMap { if case .image(let data) = $0 { return data }; return nil }
        XCTAssertEqual(images.count, 5)
        XCTAssertEqual(images.count, pages.count)
        for page in pages {
            let pdf = try WorkspacePrinting.report(CorrelogramView(plot: plot, rowRange: page.rows, columnRange: page.columns))
            let text = (0..<pdf.pageCount).compactMap { pdf.page(at: $0)?.string }.joined(separator: "\n")
            for row in page.rows { XCTAssertTrue(text.contains(plot.yLabels[row]), plot.yLabels[row]) }
            for column in page.columns { XCTAssertTrue(text.contains(plot.xLabels[column]), plot.xLabels[column]) }
            XCTAssertTrue(text.contains("Корреляция"))
            XCTAssertTrue(text.contains("Пирсона"))
        }
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: file) }
        try MinitabProjectWriting.encode(SigmaProject(workbook: book, runs: [run])).write(to: file)
        let reopened = try XCTUnwrap(WorkbookReading.openProject(file).runs.first)
        XCTAssertEqual(try ResultDocumentExport.blocks(for: reopened, source: .current).filter { if case .image = $0 { return true }; return false }.count, images.count)
        for format in [ResultDocumentFormat.html, .rtf] {
            let data = try format.encode(blocks)
            let type: NSAttributedString.DocumentType = format == .html ? .html : .rtf
            XCTAssertTrue(try NSAttributedString(data: data, options: [.documentType: type], documentAttributes: nil).string.contains(run.title))
            if let folder = ProcessInfo.processInfo.environment["SIGMATAB_CORRELOGRAM_EXPORT_SAMPLE"] {
                try data.write(to: URL(fileURLWithPath: folder).appendingPathComponent("CORRELOGRAM.\(format.rawValue)"))
            }
        }
        if let folder = ProcessInfo.processInfo.environment["SIGMATAB_CORRELOGRAM_EXPORT_SAMPLE"] {
            for (index, image) in images.enumerated() {
                try image.write(to: URL(fileURLWithPath: folder).appendingPathComponent("block-\(index + 1).png"))
            }
        }
    }

    func testGroupedCorrelogramsExportWithoutValueLabels() throws {
        _ = NSApplication.shared
        let data = "A,B,C,Group\n1,4,1,X\n2,3,2,X\n3,2,3,X\n1,1,3,Y\n2,2,2,Y\n3,3,1,Y\n"
        let book = try DelimitedWorkbook.read(Data(data.utf8), name: "Groups")
        let output = try SessionCommands.execute("GCORRELATION C1-C3;\nMULTIPLE C4.", workbook: book, sheetID: book.sheets[0].id)
        XCTAssertNil(output.issue)
        let run = try XCTUnwrap(output.reports.first)
        let panels = try XCTUnwrap(run.minitabTables).compactMap(Correlogram.init(table:))
        XCTAssertEqual(panels.count, 2)
        XCTAssertTrue(panels.allSatisfy { !$0.showsValues })
        let images = try ResultDocumentExport.blocks(for: run, source: .current).compactMap { if case .image(let data) = $0 { return data }; return nil }
        XCTAssertEqual(images.count, 2)
        XCTAssertNotEqual(images[0], images[1])
        for panel in panels {
            let pdf = try WorkspacePrinting.report(CorrelogramView(plot: panel, rowRange: 0..<2, columnRange: 0..<2))
            let text = (0..<pdf.pageCount).compactMap { pdf.page(at: $0)?.string }.joined(separator: "\n")
            XCTAssertTrue(text.contains(try XCTUnwrap(panel.panel)))
        }
    }

    func testManySmallCorrelogramPanelsExportWithinActualBudgets() throws {
        _ = NSApplication.shared
        let rows = (1...90).flatMap { group in
            ["1,2,Group\(group)", "2,4,Group\(group)"]
        }.joined(separator: "\n")
        let book = try DelimitedWorkbook.read(Data(("X,Y,Group\n" + rows).utf8), name: "Many panels")
        let result = try SessionCommands.execute("GCORRELATION C1 C2;\nMULTIPLE C3;\nR.", workbook: book, sheetID: book.sheets[0].id)
        XCTAssertNil(result.issue)
        let run = try XCTUnwrap(result.reports.first)
        XCTAssertEqual(try XCTUnwrap(run.minitabTables).count, 90)
        let blocks = try ResultDocumentExport.blocks(for: run, source: .current)
        let images = blocks.compactMap { if case .image(let data) = $0 { return data }; return nil }
        XCTAssertEqual(images.count, 90)
        XCTAssertNotEqual(images.first, images.last)
        for format in [ResultDocumentFormat.html, .rtf] {
            let data = try format.encode(blocks)
            XCTAssertFalse(data.isEmpty)
            if let folder = ProcessInfo.processInfo.environment["SIGMATAB_CORRELOGRAM_LIMIT_SAMPLE"] {
                try data.write(to: URL(fileURLWithPath: folder).appendingPathComponent("CORRELOGRAM-90.\(format.rawValue)"))
            }
        }
        let bitmap = try XCTUnwrap(NSBitmapImageRep(data: XCTUnwrap(images.first)))
        let tooMany = 32_000_000 / (bitmap.pixelsWide * bitmap.pixelsHigh) + 1
        XCTAssertLessThan(tooMany, 1000)
        let table = try XCTUnwrap(run.minitabTables?.first)
        XCTAssertThrowsError(try ResultGraphExport.correlogram(Array(repeating: table, count: tooMany)))
    }
    func testBinnedScatterFrequencyLegendUsesIntegerTicksAndSingleColorForConstantCounts() throws {
        _ = NSApplication.shared
        func view(_ data: String) throws -> BinnedScatterPlotView {
            let book = try DelimitedWorkbook.read(Data(("X\n" + data).utf8), name: "Bins")
            let result = try SessionCommands.execute("NPLOT C1 * C1;\nBINNED.", workbook: book, sheetID: book.sheets[0].id)
            XCTAssertNil(result.issue)
            let tables = try XCTUnwrap(result.reports.first?.minitabTables)
            return BinnedScatterPlotView(plot: try XCTUnwrap(BinnedScatterPlot.plots(in: tables).first?.plot))
        }
        let values = [12.1, 11.6, 12.4, 11.9, 12.7, 11.8, 12.2, 12.1, 11.4, 12.6, 12.0, 11.7,
                      11.6, 11.7, 11.2, 11.5, 11.9, 11.3, 11.8, 11.4, 11.7, 11.0, 11.2, 11.6]
        let paired = try view(values.map { String($0) }.joined(separator: "\n"))
        XCTAssertEqual(paired.plot.bins.map(\.count), [1, 3, 3, 6, 4, 3, 1, 1, 2])
        XCTAssertEqual(paired.legendValues, [2, 4, 6])
        let size = CGSize(width: 450, height: 180)
        for i in 0..<9 {
            let center = CGPoint(x: i * 50 + 25, y: (8 - i) * 20 + 10)
            XCTAssertEqual(paired.cellIndex(at: center, in: size), i * 9 + i)
            if i > 0 {
                let corner = CGPoint(x: i * 50, y: (9 - i) * 20)
                XCTAssertEqual(paired.cellIndex(at: corner, in: size), i * 9 + i)
                XCTAssertEqual(paired.cellIndex(at: CGPoint(x: corner.x - 0.1, y: corner.y + 0.1), in: size), (i - 1) * 10)
            }
        }
        XCTAssertEqual(paired.cellIndex(at: .zero, in: size), 72)
        XCTAssertNil(paired.cellIndex(at: CGPoint(x: -1, y: 10), in: size))
        XCTAssertNil(paired.cellIndex(at: CGPoint(x: 450, y: 10), in: size))
        XCTAssertNil(paired.cellIndex(at: CGPoint(x: 25, y: 180), in: size))
        XCTAssertNil(paired.cellIndex(at: .zero, in: .zero))
        let x = BinnedScatterPlotView.DisplayScale(paired.plot.x, vertical: false)
        let y = BinnedScatterPlotView.DisplayScale(paired.plot.y, vertical: true)
        XCTAssertEqual(x.domain, y.domain)
        XCTAssertEqual(paired.plot.x.value(at: x.domain.lowerBound), 10.892, accuracy: 1e-9)
        XCTAssertEqual(paired.plot.x.value(at: x.domain.upperBound), 13.036, accuracy: 1e-9)
        XCTAssertEqual(x.ticks.count, 9)
        XCTAssertEqual(y.ticks.count, 5)
        for (i, t) in x.ticks.enumerated() {
            XCTAssertEqual(paired.plot.x.value(at: t), 11 + Double(i) * 0.25, accuracy: 1e-9)
        }
        for (i, t) in y.ticks.enumerated() {
            XCTAssertEqual(paired.plot.y.value(at: t), 11 + Double(i) * 0.5, accuracy: 1e-9)
        }
        let constant = try view("1\n1\n1\n1")
        XCTAssertEqual(constant.legendValues, [4])
    }

    func testBinnedScatterPrintDistinguishesCloseAxesAndLegendValues() throws {
        _ = NSApplication.shared
        let data = "X,Y,Color\n100001,200001,300001\n100002,200002,300002\n100003,200003,300003\n100004,200004,300004\n"
        let book = try DelimitedWorkbook.read(Data(data.utf8), name: "Bins")
        let result = try SessionCommands.execute("NPLOT C2*C1;\nBINNED;\nMEAN C3.", workbook: book, sheetID: book.sheets[0].id)
        XCTAssertNil(result.issue)
        let tables = try XCTUnwrap(result.reports.first?.minitabTables)
        let plot = try XCTUnwrap(BinnedScatterPlot.plots(in: tables).first?.plot)
        let pdf = try WorkspacePrinting.report(BinnedScatterPlotView(plot: plot))
        let text = try XCTUnwrap(pdf.string).replacingOccurrences(of: ",", with: ".")
        for label in ["100001", "100001.75", "100002.5", "100003.25", "100004",
                      "200001", "200001.75", "200002.5", "200003.25", "200004",
                      "300001", "300002.25", "300003.5"] {
            XCTAssertTrue(text.contains(label), label)
        }
    }

    func testBinnedScatterExportKeepsEveryPanelAndReopens() throws {
        _ = NSApplication.shared
        let book = try DelimitedWorkbook.read(Data("X,Y,Color,Group\n1,2,3,A\n10,4,6,A\n100,6,9,B\n10,8,12,B\n".utf8), name: "Bins")
        let command = "NPLOT C2*C1;\nBINNED;\nMEAN C3;\nMULTIPLE C4;\nSCALE 1;\nLOGSK 10;\nGRADIENT;\nSAME 1 2 3."
        let result = try SessionCommands.execute(command, workbook: book, sheetID: book.sheets[0].id)
        XCTAssertNil(result.issue)
        let run = try XCTUnwrap(result.reports.first)
        let panels = BinnedScatterPlot.plots(in: try XCTUnwrap(run.minitabTables)).map(\.plot)
        XCTAssertEqual(panels.count, 2)
        XCTAssertTrue(panels.allSatisfy { $0.x.logBase == 10 && $0.colorRange == panels[0].colorRange })
        let axis = panels[0].x
        let scale = BinnedScatterPlotView.DisplayScale(axis, vertical: false)
        XCTAssertEqual(axis.value(at: scale.domain.lowerBound), 0.7586, accuracy: 1e-9)
        XCTAssertEqual(axis.value(at: scale.domain.upperBound), 131.8, accuracy: 1e-9)
        let blocks = try ResultDocumentExport.blocks(for: run, source: .current)
        let images = blocks.compactMap { if case .image(let data) = $0 { return data }; return nil }
        XCTAssertEqual(images.count, 2)
        XCTAssertNotEqual(images[0], images[1])
        for panel in panels {
            let pdf = try WorkspacePrinting.report(BinnedScatterPlotView(plot: panel))
            let text = (0..<pdf.pageCount).compactMap { pdf.page(at: $0)?.string }.joined(separator: "\n")
            XCTAssertTrue(text.contains(try XCTUnwrap(panel.panel)))
            XCTAssertTrue(text.contains(panel.colorLabel))
            XCTAssertTrue(text.contains("Число наблюдений — 2"))
        }
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: file) }
        try MinitabProjectWriting.encode(SigmaProject(workbook: book, runs: [run])).write(to: file)
        let reopened = try XCTUnwrap(WorkbookReading.openProject(file).runs.first)
        XCTAssertEqual(try ResultDocumentExport.blocks(for: reopened, source: .current).filter { if case .image = $0 { return true }; return false }.count, 2)
        for format in [ResultDocumentFormat.html, .rtf] {
            let data = try format.encode(blocks)
            let type: NSAttributedString.DocumentType = format == .html ? .html : .rtf
            XCTAssertTrue(try NSAttributedString(data: data, options: [.documentType: type], documentAttributes: nil).string.contains(run.title))
            if let folder = ProcessInfo.processInfo.environment["SIGMATAB_BINNED_EXPORT_SAMPLE"] {
                try data.write(to: URL(fileURLWithPath: folder).appendingPathComponent("BINNED.\(format.rawValue)"))
            }
        }
        if let folder = ProcessInfo.processInfo.environment["SIGMATAB_BINNED_EXPORT_SAMPLE"] {
            for (index, image) in images.enumerated() {
                try image.write(to: URL(fileURLWithPath: folder).appendingPathComponent("panel-\(index + 1).png"))
            }
        }
    }

    func testBinnedScatterExportOnPublishedReferences() throws {
        _ = NSApplication.shared
        let folder = ProcessInfo.processInfo.environment["MINITAB_BINNED_SCATTER_SAMPLES"]
            ?? NSHomeDirectory() + "/Documents/REA/Minitab-22/20261125-analysis-components/binned-scatterplot"
        for (name, extra, expected) in [("Debt", "GRADIENT;\nSEQUENTIAL 1.", 108376), ("Diamonds", "MEAN C3.", 53940)] {
            let file = URL(fileURLWithPath: folder).appendingPathComponent(name + ".MWX")
            guard FileManager.default.fileExists(atPath: file.path) else { throw XCTSkip("Missing \(file.lastPathComponent)") }
            let book = try WorkbookReading.read(file)
            let output = try SessionCommands.execute("NPLOT C2*C1;\nBINNED;\n" + extra, workbook: book, sheetID: book.sheets[0].id)
            XCTAssertNil(output.issue)
            let run = try XCTUnwrap(output.reports.first)
            XCTAssertEqual(BinnedScatterPlot.plots(in: try XCTUnwrap(run.minitabTables)).first?.plot.observations, expected)
            let images = try ResultDocumentExport.blocks(for: run, source: .current).compactMap { if case .image(let data) = $0 { return data }; return nil }
            XCTAssertEqual(images.count, 1)
            if let folder = ProcessInfo.processInfo.environment["SIGMATAB_BINNED_EXPORT_SAMPLE"] {
                try images[0].write(to: URL(fileURLWithPath: folder).appendingPathComponent(name + ".png"))
            }
        }
    }

    func testBubbleLogarithmicManualTicksPrintAtTheirPositions() throws {
        _ = NSApplication.shared
        let book = try DelimitedWorkbook.read(Data("X,Y,Size\n2,111,1\n20,222,2\n200,333,3".utf8), name: "Bubble scales")
        let command = "BUBBLEPLOT C2*C1;\nBSIZE C3;\nSCALE 1;\nMIN 2;\nMAX 200;\nLOGS 10;\nTICK 5.25 20 100;\nHDISPLAY 1 1 1 0."
        let output = try SessionCommands.execute(command, workbook: book, sheetID: 0)
        XCTAssertNil(output.issue)
        let plot = try XCTUnwrap(output.reports.first?.minitabTables.flatMap { BubblePlot.panels(in: $0).first?.plot })
        let pdf = try WorkspacePrinting.report(MarginalPlotView(plot: plot.scatter, accent: .blue, bubbles: plot, isDocumentImage: true))
        let page = try XCTUnwrap(pdf.page(at: 0))
        if let folder = ProcessInfo.processInfo.environment["SIGMATAB_BUBBLE_SCALE_SAMPLE"] {
            let image = page.thumbnail(of: NSSize(width: 842, height: 595), for: .mediaBox)
            let bitmap = try XCTUnwrap(image.tiffRepresentation.flatMap(NSBitmapImageRep.init(data:)))
            try XCTUnwrap(bitmap.representation(using: .png, properties: [:])).write(to: URL(fileURLWithPath: folder).appendingPathComponent("log-ticks.png"))
        }
        let positions = try [5.25, 20.0, 100.0].map { value -> CGFloat in
            let label = Cell.number(value).text
            let selections = pdf.findString(label, withOptions: [])
            XCTAssertGreaterThanOrEqual(selections.count, 2, label)
            return try XCTUnwrap(selections.map { $0.bounds(for: page) }.min { $0.midY < $1.midY }).midX
        }
        XCTAssertEqual((positions[1] - positions[0]) / (positions[2] - positions[1]), log(20 / 5.25) / log(100 / 20), accuracy: 0.05)
        let blocks = try ResultDocumentExport.blocks(for: XCTUnwrap(output.reports.first), source: .current)
        XCTAssertTrue(blocks.contains { if case .image = $0 { return true }; return false })
        let countCommand = "BUBBLEPLOT C2*C1;\nBSIZE C3;\nSCALE 1;\nMIN 2;\nMAX 200;\nLOGS 10;\nNMAJOR 3."
        let counted = try SessionCommands.execute(countCommand, workbook: book, sheetID: 0)
        let countPlot = try XCTUnwrap(counted.reports.first?.minitabTables.flatMap { BubblePlot.panels(in: $0).first?.plot })
        let countPDF = try WorkspacePrinting.report(MarginalPlotView(plot: countPlot.scatter, accent: .blue, bubbles: countPlot, isDocumentImage: true))
        let words = Set(try XCTUnwrap(countPDF.string).components(separatedBy: .whitespacesAndNewlines))
        for label in ["2", "20", "200"] { XCTAssertTrue(words.contains(label), label) }
    }

    func testBubbleExportKeepsPanelsLegendsAndLabels() throws {
        _ = NSApplication.shared
        let rows = (1...2).flatMap { panel in (1...12).map { group in
            "\(group),\(group + panel),\(group + 1),Group\(String(format: "%02d", group)),Panel\(panel)"
        } }.joined(separator: "\n")
        let book = try DelimitedWorkbook.read(Data(("X,Y,Size,Group,Panel\n" + rows).utf8), name: "Bubbles")
        let command = "BUBBLEPLOT C2*C1;\nBSIZE C3;\nBSYMBOL C4;\nPANEL C5;\nRC 1 2;\nDATLAB;\nROWNUM;\nSUBTITLE \"Subtitle\";\nFOOTNOTE \"Note\"."
        let result = try SessionCommands.execute(command, workbook: book, sheetID: book.sheets[0].id)
        XCTAssertNil(result.issue)
        let run = try XCTUnwrap(result.reports.first)
        let blocks = try ResultDocumentExport.blocks(for: run, source: .current)
        let images = blocks.compactMap { if case .image(let data) = $0 { return data }; return nil }
        XCTAssertEqual(images.count, 4)
        XCTAssertNotEqual(images[0], images[1])
        XCTAssertNotEqual(images[0], images[2])
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: file) }
        try MinitabProjectWriting.encode(SigmaProject(workbook: book, runs: [run])).write(to: file)
        let reopened = try XCTUnwrap(WorkbookReading.openProject(file).runs.first)
        let reopenedBlocks = try ResultDocumentExport.blocks(for: reopened, source: .current)
        XCTAssertEqual(reopenedBlocks.filter { if case .image = $0 { return true }; return false }.count, 4)
        let logarithmic = try SessionCommands.execute("BUBBLEPLOT C2*C1;\nBSIZE C3;\nSCALE 1;\nMIN 1;\nMAX 100;\nLOGS 10.", workbook: book, sheetID: book.sheets[0].id)
        XCTAssertNil(logarithmic.issue)
        let logRun = try XCTUnwrap(logarithmic.reports.first)
        let logPlot = try XCTUnwrap(BubblePlot.panels(in: XCTUnwrap(logRun.minitabTables)).first?.plot)
        XCTAssertEqual(logPlot.x.position(10), 0.5, accuracy: 1e-12)
        XCTAssertEqual(try ResultDocumentExport.blocks(for: logRun, source: .current).filter { if case .image = $0 { return true }; return false }.count, 1)
        let panels = BubblePlot.panels(in: try XCTUnwrap(run.minitabTables))
        for (index, panel) in panels.enumerated() {
            XCTAssertEqual(panel.plot.panel, "Panel = Panel\(index + 1)")
            XCTAssertEqual(panel.plot.points.count, 12)
            for range in [0..<10, 10..<12] {
                let pdf = try WorkspacePrinting.report(MarginalPlotView(plot: panel.plot.scatter, accent: .blue, bubbles: panel.plot, legendRange: range))
                let text = (0..<pdf.pageCount).compactMap { pdf.page(at: $0)?.string }.joined(separator: "\n")
                XCTAssertTrue(text.contains("Subtitle"))
                XCTAssertTrue(text.contains("Note"))
                for group in range { XCTAssertTrue(text.contains(panel.plot.scatter.groupLabels[group])) }
            }
        }
        for format in [ResultDocumentFormat.html, .rtf] {
            let data = try format.encode(blocks)
            let type: NSAttributedString.DocumentType = format == .html ? .html : .rtf
            let text = try NSAttributedString(data: data, options: [.documentType: type], documentAttributes: nil).string
            XCTAssertTrue(text.contains(run.title))
            if let folder = ProcessInfo.processInfo.environment["SIGMATAB_BUBBLE_EXPORT_SAMPLE"] {
                try data.write(to: URL(fileURLWithPath: folder).appendingPathComponent("BUBBLE.\(format.rawValue)"))
            }
        }
        if let folder = ProcessInfo.processInfo.environment["SIGMATAB_BUBBLE_EXPORT_SAMPLE"] {
            for (index, image) in images.enumerated() {
                try image.write(to: URL(fileURLWithPath: folder).appendingPathComponent("bubble-\(index + 1).png"))
            }
        }
    }

    func testBubbleExportOnLoanApplicantReference() throws {
        _ = NSApplication.shared
        let folder = ProcessInfo.processInfo.environment["MINITAB_BUBBLE_SAMPLES"]
            ?? NSHomeDirectory() + "/Documents/REA/Minitab-22/20261125-analysis-components/bubble-plot"
        let file = URL(fileURLWithPath: folder).deletingLastPathComponent().appendingPathComponent("correlation/LoanApplicant.MWX")
        guard FileManager.default.fileExists(atPath: file.path) else { throw XCTSkip("MINITAB_BUBBLE_SAMPLES is not available") }
        let book = try WorkbookReading.read(file)
        let result = try SessionCommands.execute("BUBBLEPLOT C6*C1;\nBSIZE C7.", workbook: book, sheetID: book.sheets[0].id)
        XCTAssertNil(result.issue)
        let run = try XCTUnwrap(result.reports.first)
        let panel = try XCTUnwrap(BubblePlot.panels(in: XCTUnwrap(run.minitabTables)).first?.plot)
        XCTAssertEqual(panel.points.count, 29)
        let blocks = try ResultDocumentExport.blocks(for: run, source: .current)
        XCTAssertEqual(blocks.filter { if case .image = $0 { return true }; return false }.count, 1)
    }

    func testBubbleExportAcceptsLongSourceLabels() throws {
        _ = NSApplication.shared
        let long = String(repeating: "Деталь-", count: 24) + "конец"
        let book = try DelimitedWorkbook.read(Data("X,Y,Size,Label\n1,2,3,\(long)\n2,3,4,Short".utf8), name: "Labels")
        let result = try SessionCommands.execute("BUBBLEPLOT C2 * C1;\nBSIZE C3;\nDATLAB C4.", workbook: book, sheetID: 0)
        XCTAssertNil(result.issue)
        let run = try XCTUnwrap(result.reports.first)
        let plot = try XCTUnwrap(BubblePlot.panels(in: run.minitabTables ?? []).first?.plot)
        XCTAssertEqual(plot.points.first?.label, long)
        let blocks = try ResultDocumentExport.blocks(for: run, source: .current)
        for format in [ResultDocumentFormat.html, .rtf] { XCTAssertFalse(try format.encode(blocks).isEmpty) }
    }

    func testFittedHistogramExportsSelectedBarsStatisticsAndReopens() throws {
        _ = NSApplication.shared
        let rows = (1...12).flatMap { group in (1...3).map { value in "\(value + group),Group\(String(format: "%02d", group))" } }.joined(separator: "\n")
        let book = try DelimitedWorkbook.read(Data(("Value,Group\n" + rows).utf8), name: "Data")
        let result = try SessionCommands.execute("HIST C1;\nDENSITY;\nBAR C2;\nDISTRIBUTION C2;\nNORMAL.", workbook: book, sheetID: book.sheets[0].id)
        XCTAssertNil(result.issue)
        let run = try XCTUnwrap(result.reports.first)
        let on = try ResultDocumentExport.blocks(for: run, source: .current, fittedHistogramBars: true)
        let off = try ResultDocumentExport.blocks(for: run, source: .current, fittedHistogramBars: false)
        let onImages = on.compactMap { if case .image(let image) = $0 { return image }; return nil }
        let offImages = off.compactMap { if case .image(let image) = $0 { return image }; return nil }
        XCTAssertEqual(onImages.count, 2)
        XCTAssertEqual(offImages.count, 2)
        XCTAssertNotEqual(onImages.first, offImages.first)
        for format in [ResultDocumentFormat.html, .rtf] {
            let data = try format.encode(off)
            let type: NSAttributedString.DocumentType = format == .html ? .html : .rtf
            let text = try NSAttributedString(data: data, options: [.documentType: type], documentAttributes: nil).string
            for value in ["Group01", "Group12", "Среднее", "Ст. откл."] { XCTAssertTrue(text.contains(value), value) }
            if let folder = ProcessInfo.processInfo.environment["SIGMATAB_FITTED_HISTOGRAM_EXPORT_SAMPLE"] {
                try data.write(to: URL(fileURLWithPath: folder).appendingPathComponent("FITTED-off.\(format.rawValue)"))
            }
        }
        if let folder = ProcessInfo.processInfo.environment["SIGMATAB_FITTED_HISTOGRAM_EXPORT_SAMPLE"] {
            try XCTUnwrap(onImages.first).write(to: URL(fileURLWithPath: folder).appendingPathComponent("FITTED-on.png"))
            try XCTUnwrap(offImages.first).write(to: URL(fileURLWithPath: folder).appendingPathComponent("FITTED-off.png"))
        }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".MPX")
        defer { try? FileManager.default.removeItem(at: url) }
        try MinitabProjectWriting.encode(SigmaProject(workbook: book, runs: [run])).write(to: url)
        let reopened = try XCTUnwrap(WorkbookReading.openProject(url).runs.first)
        XCTAssertNoThrow(try ResultDocumentExport.blocks(for: reopened, source: .current))
    }

    func testShiftedHistogramPrintsDistinctBinEdgesAfterReopening() throws {
        _ = NSApplication.shared
        for center in [1e13, -1e13, 1e15, -1e15] {
            let edges = [-12500000.0, 2500000, 17500000].map { Int64(center + $0) }
            let values = edges.map(String.init)
            let book = try DelimitedWorkbook.read(Data((["X"] + values).joined(separator: "\n").utf8), name: "Axis")
            let script = "HISTOGRAM C1;\nCUTPOINT " + values.joined(separator: " ") + "."
            let output = try SessionCommands.execute(script, workbook: book, sheetID: book.sheets[0].id)
            XCTAssertNil(output.issue)
            let project = SigmaProject(workbook: output.workbook, runs: output.reports)
            let saved = try SigmaProject.decode(project.encode())
            let bins = try XCTUnwrap(saved.runs.first?.histogram)
            XCTAssertEqual(bins.map(\.count), [1, 2])
            let pdf = try WorkspacePrinting.report(HistogramPlotView(bins: bins, accent: .blue))
            let page = try XCTUnwrap(pdf.page(at: 0))
            let bounds = try values.map { text in
                try XCTUnwrap(pdf.findString(text, withOptions: []).first, text).bounds(for: page)
            }
            XCTAssertTrue(zip(bounds, bounds.dropFirst()).allSatisfy { $0.maxX < $1.minX })
            XCTAssertTrue(bounds.allSatisfy { page.bounds(for: .mediaBox).contains($0) })
            XCTAssertFalse(try ResultGraphExport.histogram(bins).isEmpty)
        }
    }

    func testHistogramDocumentsContainChartAndSummaryBeforeAndAfterMPX() throws {
        _ = NSApplication.shared
        let book = try DelimitedWorkbook.read(Data("Value\n1\n2\n2\n3\n4\n5\n".utf8), name: "Data")
        let sheet = book.sheets[0]
        let reports = try HistogramAnalysis.reports(in: sheet, columns: [sheet.columns[0]], includeSummary: true)
        let run = try XCTUnwrap(reports.first)
        let blocks = try ResultDocumentExport.blocks(for: run, source: .current)
        let image = try XCTUnwrap(blocks.compactMap { if case .image(let data) = $0 { return data }; return nil }.first)
        let bitmap = try XCTUnwrap(NSBitmapImageRep(data: image))
        var colored = 0
        for y in stride(from: 0, to: bitmap.pixelsHigh, by: 4) {
            for x in stride(from: 0, to: bitmap.pixelsWide, by: 4) {
                guard let c = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB) else { continue }
                if max(c.redComponent, c.greenComponent, c.blueComponent) - min(c.redComponent, c.greenComponent, c.blueComponent) > 0.15 { colored += 1 }
            }
        }
        XCTAssertGreaterThan(colored, 20)
        for format in [ResultDocumentFormat.html, .rtf] {
            let data = try format.encode(blocks)
            if let folder = ProcessInfo.processInfo.environment["SIGMATAB_HISTOGRAM_EXPORT_SAMPLE"] {
                try data.write(to: URL(fileURLWithPath: folder).appendingPathComponent("HIST.\(format.rawValue)"), options: .atomic)
                try image.write(to: URL(fileURLWithPath: folder).appendingPathComponent("HIST.png"), options: .atomic)
            }
            let type: NSAttributedString.DocumentType = format == .html ? .html : .rtf
            let text = try NSAttributedString(data: data, options: [.documentType: type], documentAttributes: nil).string
            for metric in run.metrics { XCTAssertTrue(text.contains(metric.name), metric.name) }
        }
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".MPX")
        defer { try? FileManager.default.removeItem(at: file) }
        try MinitabProjectWriting.encode(SigmaProject(workbook: book, runs: reports)).write(to: file)
        let reopened = try XCTUnwrap(WorkbookReading.openProject(file).runs.first)
        let restoredBlocks = try ResultDocumentExport.blocks(for: reopened, source: .current)
        XCTAssertEqual(restoredBlocks.filter { if case .image = $0 { return true }; return false }.count, 1)
        let text = try NSAttributedString(data: ResultDocumentFormat.html.encode(restoredBlocks), options: [.documentType: NSAttributedString.DocumentType.html], documentAttributes: nil).string
        for metric in run.metrics { XCTAssertTrue(text.contains(metric.name), metric.name) }
    }

    func testImportedMultiPanelHistogramKeepsAllPanels() throws {
        _ = NSApplication.shared
        let book = try DelimitedWorkbook.read(Data("Value\n1\n2\n2\n3\n4\n5\n".utf8), name: "Data")
        let result = try SessionCommands.execute("HIST C1.", workbook: book, sheetID: book.sheets[0].id)
        XCTAssertNil(result.issue)
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".MPX")
        defer { try? FileManager.default.removeItem(at: file) }
        let project = SigmaProject(workbook: result.workbook, runs: result.reports)
        try MinitabProjectWriting.archiveContents(project, legacyGraphLinks: true).data.write(to: file)
        let run = try XCTUnwrap(WorkbookReading.openProject(file).runs.first)
        let graph = try XCTUnwrap(run.minitabGraphs?.first)
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(graph)) as? [String: Any])
        var histograms = try XCTUnwrap(json["histograms"] as? [[String: Any]])
        let panel = try XCTUnwrap((histograms[0]["panels"] as? [[String: Any]])?.first)
        histograms[0]["panels"] = ["First", "Second", "Third"].map { label in
            var copy = panel; copy["label"] = label; return copy
        }
        json["histograms"] = histograms
        var runJSON = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(run)) as? [String: Any])
        runJSON["minitabGraphs"] = [json]
        let changed = try JSONDecoder().decode(AnalysisRun.self, from: JSONSerialization.data(withJSONObject: runJSON))
        let blocks = try ResultDocumentExport.blocks(for: changed, source: .current)
        let images = blocks.compactMap { if case .image(let data) = $0 { return data }; return nil }
        XCTAssertEqual(images.count, 2)
        if let folder = ProcessInfo.processInfo.environment["SIGMATAB_HISTOGRAM_EXPORT_SAMPLE"] {
            let directory = URL(fileURLWithPath: folder)
            for (index, image) in images.enumerated() {
                try image.write(to: directory.appendingPathComponent("panels-\(index + 1).png"), options: .atomic)
            }
            for format in [ResultDocumentFormat.html, .rtf] {
                try format.encode(blocks).write(to: directory.appendingPathComponent("PANELS.\(format.rawValue)"), options: .atomic)
            }
        }
    }

    func testECDFExplicitTickLabelsRetainValuesWhenPrinted() throws {
        _ = NSApplication.shared
        let book = try DelimitedWorkbook.read(Data("X\n1000000\n1000001\n1000002\n1000003\n1000004\n".utf8), name: "Precision")
        let command = "ECDF C1;\nSCALE 1;\nMIN 1000000;\nMAX 1000004;\nTICK 1000000 1000001 1000002 1000003 1000004;\nHDISPLAY 1 1 1 0."
        let result = try SessionCommands.execute(command, workbook: book, sheetID: 0)
        XCTAssertNil(result.issue)
        let run = try XCTUnwrap(result.reports.first)
        let plot = try XCTUnwrap(run.minitabTables.flatMap(EmpiricalCDF.init(tables:)))
        let pdf = try WorkspacePrinting.report(EmpiricalCDFView(plot: plot, inputs: run.inputs, brushing: nil))
        if let directory = ProcessInfo.processInfo.environment["SIGMATAB_ECDF_PRECISION_SAMPLE"] {
            let folder = URL(fileURLWithPath: directory)
            XCTAssertTrue(pdf.write(to: folder.appendingPathComponent("precision.pdf")))
            let image = try XCTUnwrap(ResultGraphExport.ecdf(try XCTUnwrap(run.minitabTables), inputs: run.inputs).first)
            try image.write(to: folder.appendingPathComponent("precision.png"), options: .atomic)
        }
        // The four-significant-digit mean coincides with the first tick.
        let printed = (0..<pdf.pageCount).compactMap { pdf.page(at: $0)?.string }.joined(separator: "\n")
            .filter { !$0.isWhitespace && $0 != "," }
            .replacingOccurrences(of: "Среднее:1000000", with: "")
        for value in ["1000000", "1000001", "1000002", "1000003", "1000004"] {
            XCTAssertEqual(printed.components(separatedBy: value).count - 1, 2, "Missing axis label \(value): \(printed)")
        }
    }

    func testECDFSingleExplicitTickRetainsItsValueWhenPrinted() throws {
        _ = NSApplication.shared
        let book = try DelimitedWorkbook.read(Data("X\n523611390460653.4\n523611390462260.4\n".utf8), name: "Precision")
        let command = "ECDF C1;\nSCALE 1;\nMIN 523611390460653.4;\nMAX 523611390462260.4;\nTICK 523611390460717.4."
        let result = try SessionCommands.execute(command, workbook: book, sheetID: 0)
        XCTAssertNil(result.issue)
        let run = try XCTUnwrap(result.reports.first)
        let plot = try XCTUnwrap(run.minitabTables.flatMap(EmpiricalCDF.init(tables:)))
        let pdf = try WorkspacePrinting.report(EmpiricalCDFView(plot: plot, inputs: run.inputs, brushing: nil))
        let printed = (0..<pdf.pageCount).compactMap { pdf.page(at: $0)?.string }.joined(separator: "\n")
            .filter { !$0.isWhitespace && $0 != "\u{00a0}" && $0 != "\u{202f}" }.replacingOccurrences(of: ",", with: ".")
        XCTAssertTrue(printed.contains("523611390460717.4"), printed)
    }

    func testECDFDefaultTitleAppearsInPrintAndImage() throws {
        _ = NSApplication.shared
        let book = try DelimitedWorkbook.read(Data("Strength\n1\n2\n3\n4\n".utf8), name: "Sample")
        let result = try SessionCommands.execute("ECDF C1.", workbook: book, sheetID: 0)
        XCTAssertNil(result.issue)
        let run = try XCTUnwrap(result.reports.first)
        let tables = try XCTUnwrap(run.minitabTables)
        let plot = try XCTUnwrap(EmpiricalCDF(tables: tables))
        let pdf = try WorkspacePrinting.report(EmpiricalCDFView(plot: plot, inputs: run.inputs, brushing: nil))
        let text = (0..<pdf.pageCount).compactMap { pdf.page(at: $0)?.string }.joined(separator: "\n")
        XCTAssertTrue(text.contains("Эмпирическая функция распределения Strength"), text)
        XCTAssertTrue(text.contains("Накопленный процент"), text)
        let image = try XCTUnwrap(ResultGraphExport.ecdf(tables, inputs: run.inputs).first)
        if let path = ProcessInfo.processInfo.environment["SIGMATAB_ECDF_DEFAULT_TITLE_IMAGE"] {
            try image.write(to: URL(fileURLWithPath: path), options: .withoutOverwriting)
        }
    }

    func testGroupedECDFTitleAndTicksOnMinitabCalciumExample() throws {
        guard let folder = ProcessInfo.processInfo.environment["SIGMATAB_ECDF_CALCIUM"] else {
            throw XCTSkip("SIGMATAB_ECDF_CALCIUM is not set")
        }
        _ = NSApplication.shared
        let book = try WorkbookReading.read(URL(fileURLWithPath: folder).appendingPathComponent("CalciumIntake.MWX"))
        let result = try SessionCommands.execute("ECDF C1;\nCONNECT C2;\nDISTRIBUTION C2;\nNORMAL;\nPERCENT.",
                                                 workbook: book, sheetID: book.sheets[0].id)
        XCTAssertNil(result.issue)
        let run = try XCTUnwrap(result.reports.first)
        let tables = try XCTUnwrap(run.minitabTables)
        let plot = try XCTUnwrap(EmpiricalCDF(tables: tables))
        XCTAssertEqual(plot.series.count, 2)
        XCTAssertEqual(plot.graphTitle, "Эмпирическая функция распределения Calcium")
        let pdf = try WorkspacePrinting.report(EmpiricalCDFView(plot: plot, inputs: run.inputs, brushing: nil))
        let text = (0..<pdf.pageCount).compactMap { pdf.page(at: $0)?.string }.joined(separator: "\n")
        for value in ["20", "40", "60", "80", "100"] {
            XCTAssertTrue(text.split(whereSeparator: \.isWhitespace).contains(Substring(value)), text)
        }
        XCTAssertTrue(text.contains("Среднее"), text)
        XCTAssertTrue(text.contains("Ст. откл."), text)
        let page = try XCTUnwrap(pdf.page(at: 0))
        let group = try XCTUnwrap(pdf.findString("Group = Control", withOptions: []).first)
        XCTAssertGreaterThan(group.bounds(for: page).midX, page.bounds(for: .mediaBox).midX)
        let narrow = try WorkspacePrinting.report(EmpiricalCDFView(plot: plot, inputs: run.inputs, brushing: nil).frame(width: 260))
        let narrowPage = try XCTUnwrap(narrow.page(at: 0))
        let narrowGroup = try XCTUnwrap(narrow.findString("Group = Control", withOptions: []).first)
        let axisLabel = try XCTUnwrap(narrow.findString("Calcium", withOptions: []).last)
        XCTAssertLessThan(narrowGroup.bounds(for: narrowPage).midY, axisLabel.bounds(for: narrowPage).midY)
        let narrowText = (0..<narrow.pageCount).compactMap { narrow.page(at: $0)?.string }.joined(separator: "\n")
        XCTAssertTrue(narrowText.contains("Education"), narrowText)
        let compact = text.filter { !$0.isWhitespace }
        for value in ["808", "1113"] { XCTAssertTrue(compact.contains(value), text) }
        for (suffix, title) in [("NODTITLE", nil), ("NODTITLE;\nTITLE 'Custom'", "Custom")] {
            let alternate = try SessionCommands.execute("ECDF C1;\nCONNECT C2;\n" + suffix + ".",
                                                        workbook: book, sheetID: book.sheets[0].id)
            XCTAssertNil(alternate.issue)
            let alternateRun = try XCTUnwrap(alternate.reports.first)
            let alternatePlot = try XCTUnwrap(alternateRun.minitabTables.flatMap(EmpiricalCDF.init(tables:)))
            XCTAssertEqual(alternatePlot.graphTitle, title)
        }
        let manual = try SessionCommands.execute("ECDF C1;\nCONNECT C2;\nSCALE 2;\nTICK 0 25 50 75 100.",
                                                  workbook: book, sheetID: book.sheets[0].id)
        XCTAssertNil(manual.issue)
        let manualRun = try XCTUnwrap(manual.reports.first)
        let manualPlot = try XCTUnwrap(manualRun.minitabTables.flatMap(EmpiricalCDF.init(tables:)))
        let manualPDF = try WorkspacePrinting.report(EmpiricalCDFView(plot: manualPlot, inputs: manualRun.inputs, brushing: nil))
        let manualText = (0..<manualPDF.pageCount).compactMap { manualPDF.page(at: $0)?.string }.joined(separator: "\n")
        XCTAssertTrue(manualText.split(whereSeparator: \.isWhitespace).contains("25"), manualText)
        XCTAssertFalse(manualText.split(whereSeparator: \.isWhitespace).contains("20"), manualText)
        let image = try XCTUnwrap(ResultGraphExport.ecdf(tables, inputs: run.inputs).first)
        let legend = try XCTUnwrap(NSBitmapImageRep(data: image))
        func swatch(red: Bool) -> [Bool] {
            (67..<98).map { y in
                (430..<462).map { x in
                    guard let color = legend.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB) else { return false }
                    return red ? color.redComponent > 0.7 && color.greenComponent < 0.6 && color.blueComponent < 0.6
                        : color.blueComponent > 0.7 && color.redComponent < 0.4 && color.greenComponent > 0.2
                }
            }.max { $0.filter { $0 }.count < $1.filter { $0 }.count } ?? []
        }
        let blue = swatch(red: false), red = swatch(red: true)
        XCTAssertGreaterThanOrEqual(blue.filter { $0 }.count, 20)
        XCTAssertGreaterThanOrEqual(red.filter { $0 }.count, 10)
        let first = try XCTUnwrap(red.firstIndex(of: true)), last = try XCTUnwrap(red.lastIndex(of: true))
        XCTAssertTrue(red[first...last].contains(false), "Red legend line must have visible gaps")
        let dark = ImageRenderer(content: EmpiricalCDFView(plot: plot, inputs: run.inputs, brushing: nil)
            .frame(width: 720).fixedSize(horizontal: false, vertical: true).background(.black).environment(\.colorScheme, .dark))
        let darkBitmap = try XCTUnwrap(dark.nsImage?.tiffRepresentation.flatMap(NSBitmapImageRep.init(data:)))
        if let path = ProcessInfo.processInfo.environment["SIGMATAB_ECDF_GROUPED_DARK_IMAGE"] {
            try XCTUnwrap(darkBitmap.representation(using: .png, properties: [:])).write(to: URL(fileURLWithPath: path), options: .withoutOverwriting)
        }
        var darkBlue = 0, darkRed = 0
        for y in 60..<100 {
            for x in 448..<480 {
                guard let color = darkBitmap.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB) else { continue }
                if color.blueComponent > 0.7 && color.redComponent < 0.4 && color.greenComponent > 0.2 { darkBlue += 1 }
                if color.redComponent > 0.7 && color.greenComponent < 0.6 && color.blueComponent < 0.6 { darkRed += 1 }
            }
        }
        XCTAssertGreaterThan(darkBlue, 20)
        XCTAssertGreaterThan(darkRed, 10)
        let screen = ImageRenderer(content: EmpiricalCDFView(plot: plot, inputs: run.inputs, brushing: nil)
            .frame(width: 720).fixedSize(horizontal: false, vertical: true).background(.white).environment(\.colorScheme, .light))
        let screenData = try XCTUnwrap(screen.nsImage?.tiffRepresentation)
        for data in [image, screenData] {
            let bitmap = try XCTUnwrap(NSBitmapImageRep(data: data))
            var red = 0
            for y in stride(from: 50, to: min(310, bitmap.pixelsHigh), by: 2) {
                for x in stride(from: 40, to: min(430, bitmap.pixelsWide), by: 2) {
                    guard let color = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB) else { continue }
                    if color.redComponent > 0.65 && color.greenComponent < 0.4 && color.blueComponent < 0.4 { red += 1 }
                }
            }
            XCTAssertGreaterThan(red, 20)
        }
        if let path = ProcessInfo.processInfo.environment["SIGMATAB_ECDF_GROUPED_IMAGE"] {
            try image.write(to: URL(fileURLWithPath: path), options: .withoutOverwriting)
        }
        let project = SigmaProject(workbook: result.workbook, runs: [run])
        XCTAssertEqual(try SigmaProject.decode(project.encode()).runs.first?.minitabTables.flatMap(EmpiricalCDF.init(tables:))?.graphTitle, plot.graphTitle)
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: file) }
        try MinitabProjectWriting.encode(project).write(to: file)
        XCTAssertEqual(try WorkbookReading.openProject(file).runs.first?.minitabTables.flatMap(EmpiricalCDF.init(tables:))?.graphTitle, plot.graphTitle)
    }

    func testECDFGroupedShortLabelsRemainOnOneLine() throws {
        _ = NSApplication.shared
        let rows = "X,Variety\n1,1\n2,1\n3,2\n4,2\n"
        let book = try DelimitedWorkbook.read(Data(rows.utf8), name: "Groups")
        let result = try SessionCommands.execute("ECDF C1;\nCONNECT C2;\nDISTRIBUTION C2;\nNORMAL.", workbook: book, sheetID: 0)
        XCTAssertNil(result.issue)
        let run = try XCTUnwrap(result.reports.first)
        let plot = try XCTUnwrap(run.minitabTables.flatMap(EmpiricalCDF.init(tables:)))
        let pdf = try WorkspacePrinting.report(EmpiricalCDFView(plot: plot, inputs: run.inputs, brushing: nil).frame(width: 720))
        for label in ["Variety = 1", "Variety = 2"] {
            let selection = try XCTUnwrap(pdf.findString(label, withOptions: []).first, label)
            XCTAssertEqual(selection.selectionsByLine().count, 1, label)
        }
    }

    func testECDFNarrowGroupedSummaryKeepsLongLabelsAndValues() throws {
        _ = NSApplication.shared
        let longName = "Very long group label with multiple descriptive words ending Finish"
        let rows = "X,Group\n1,\(longName)\n2,\(longName)\n3,Other\n4,Other\n"
        let book = try DelimitedWorkbook.read(Data(rows.utf8), name: "Groups")
        let result = try SessionCommands.execute("ECDF C1;\nCONNECT C2;\nDISTRIBUTION C2.", workbook: book, sheetID: 0)
        XCTAssertNil(result.issue)
        let run = try XCTUnwrap(result.reports.first)
        let plot = try XCTUnwrap(run.minitabTables.flatMap(EmpiricalCDF.init(tables:)))
        let pdf = try WorkspacePrinting.report(EmpiricalCDFView(plot: plot, inputs: run.inputs, brushing: nil).frame(width: 260))
        let text = (0..<pdf.pageCount).compactMap { pdf.page(at: $0)?.string }.joined(separator: "\n")
        for word in ["Very", "descriptive", "Finish", "Other", "Среднее", "Ст. откл."] {
            XCTAssertTrue(text.contains(word), text)
        }
        for word in ["Very", "Finish", "Other"] {
            let selection = try XCTUnwrap(pdf.findString(word, withOptions: []).first, word)
            let page = try XCTUnwrap(selection.pages.first)
            let bounds = selection.bounds(for: page)
            let pageBounds = page.bounds(for: .mediaBox)
            XCTAssertGreaterThan(bounds.width, 0, word)
            XCTAssertGreaterThanOrEqual(bounds.minX, pageBounds.minX, word)
            XCTAssertLessThanOrEqual(bounds.maxX, pageBounds.maxX, word)
        }
    }

    func testECDFDefaultPercentTicksMatchSavedSingleSeriesExample() throws {
        _ = NSApplication.shared
        let book = try DelimitedWorkbook.read(Data("X\n1\n2\n3\n4\n".utf8), name: "Ticks")
        func printed(_ options: String) throws -> String {
            let result = try SessionCommands.execute("ECDF C1" + options + ".", workbook: book, sheetID: 0)
            XCTAssertNil(result.issue)
            let run = try XCTUnwrap(result.reports.first)
            let plot = try XCTUnwrap(run.minitabTables.flatMap(EmpiricalCDF.init(tables:)))
            let pdf = try WorkspacePrinting.report(EmpiricalCDFView(plot: plot, inputs: run.inputs, brushing: nil))
            return (0..<pdf.pageCount).compactMap { pdf.page(at: $0)?.string }.joined(separator: "\n")
        }
        let standard = try printed("")
        for value in ["20", "40", "60", "80", "100"] {
            XCTAssertTrue(standard.split(whereSeparator: \.isWhitespace).contains(Substring(value)), standard)
        }
        let manual = try printed(";\nSCALE 2;\nTICK 0 25 50 75 100")
        XCTAssertTrue(manual.split(whereSeparator: \.isWhitespace).contains("25"), manual)
        XCTAssertFalse(manual.split(whereSeparator: \.isWhitespace).contains("20"), manual)
        let counted = try printed(";\nSCALE 2;\nNMAJOR 3")
        XCTAssertTrue(counted.split(whereSeparator: \.isWhitespace).contains("50"), counted)
        XCTAssertFalse(counted.split(whereSeparator: \.isWhitespace).contains("20"), counted)
        let minor = try printed(";\nSCALE 2;\nNMINOR 1;\nMGRID 2")
        XCTAssertTrue(minor.split(whereSeparator: \.isWhitespace).contains("20"), minor)
    }

    func testECDFPercentileLabelsPreserveSmallNonzeroValuesInPDF() throws {
        _ = NSApplication.shared
        let book = try DelimitedWorkbook.read(Data("X\n-0.001\n0\n0.001\n".utf8), name: "Small")
        func printed(_ scale: String, value: String, show: Int) throws -> String {
            let command = "ECDF C1;\n\(scale);\nDISTRIBUTION;\nNORMAL;\nHPARAMETERS 0 0.0001;\nPTILES \(value);\nDVALUE;\nPSHOW \(show)."
            let result = try SessionCommands.execute(command, workbook: book, sheetID: 0)
            XCTAssertNil(result.issue)
            let run = try XCTUnwrap(result.reports.first)
            let tables = try XCTUnwrap(run.minitabTables)
            let plot = try XCTUnwrap(EmpiricalCDF(tables: tables))
            let pdf = try WorkspacePrinting.report(EmpiricalCDFView(plot: plot, inputs: run.inputs, brushing: nil))
            if show == 2, let path = ProcessInfo.processInfo.environment["SIGMATAB_ECDF_PERCENTILE_IMAGE"] {
                try XCTUnwrap(ResultGraphExport.ecdf(tables, inputs: run.inputs).first)
                    .write(to: URL(fileURLWithPath: path), options: .withoutOverwriting)
            }
            return (0..<pdf.pageCount).compactMap { pdf.page(at: $0)?.string }.joined(separator: "\n")
                .filter { !$0.isWhitespace }.replacingOccurrences(of: ",", with: ".")
        }
        let value = try printed("PERCENT", value: "0.0004", show: 2)
        XCTAssertTrue(value.contains("0.0004"), value)
        let probability = try printed("PROBABILITY", value: "-0.0004", show: 3)
        XCTAssertTrue(probability.contains("0.00003167"), probability)
        let percent = try printed("PERCENT", value: "-0.0004", show: 3)
        XCTAssertTrue(percent.contains("0.003167"), percent)
        let both = try printed("PROBABILITY", value: "-0.0004", show: 1)
        XCTAssertTrue(both.contains("-0.0004") && both.contains("0.00003167"), both)
        let hidden = try printed("PERCENT", value: "0.0004", show: 0)
        XCTAssertFalse(hidden.contains("0.0004"), hidden)
        let tiny = try printed("PROBABILITY", value: "-0.002", show: 3)
        XCTAssertTrue(tiny.contains("E-89"), tiny)
        let tinyPercent = try printed("PERCENT", value: "-0.002", show: 3)
        XCTAssertTrue(tinyPercent.contains("E-87"), tinyPercent)
    }

    func testECDFSinglePercentileLabelAtAxisEdgesIsNotClipped() throws {
        _ = NSApplication.shared
        let book = try DelimitedWorkbook.read(Data("X\n-0.001\n0\n0.001\n".utf8), name: "Edge")
        for (index, value) in ["-0.000999999987654", "0.000999999987654"].enumerated() {
            let command = "ECDF C1;\nPROBABILITY;\nDISTRIBUTION;\nNORMAL;\nHPARAMETERS 0 0.0001;\nPTILES \(value);\nDVALUE;\nPSHOW 1;\nSCALE 1;\nMIN -0.000999999987654;\nMAX 0.000999999987654."
            let result = try SessionCommands.execute(command, workbook: book, sheetID: 0)
            XCTAssertNil(result.issue)
            let run = try XCTUnwrap(result.reports.first)
            let plot = try XCTUnwrap(run.minitabTables.flatMap(EmpiricalCDF.init(tables:)))
            let label = try XCTUnwrap(ECDFReferenceLabels.visible(in: plot).first?.text)
            let pdf = try WorkspacePrinting.report(EmpiricalCDFView(plot: plot, inputs: run.inputs, brushing: nil))
            if let folder = ProcessInfo.processInfo.environment["SIGMATAB_ECDF_EDGE_SAMPLE"] {
                let image = try XCTUnwrap(ResultGraphExport.ecdf(try XCTUnwrap(run.minitabTables), inputs: run.inputs).first)
                try image.write(to: URL(fileURLWithPath: folder).appendingPathComponent("edge-\(index).png"), options: .withoutOverwriting)
            }
            let page = try XCTUnwrap(pdf.page(at: 0))
            let selection = try XCTUnwrap(pdf.findString(label, withOptions: []).first, label)
            XCTAssertTrue(page.bounds(for: .mediaBox).insetBy(dx: 28, dy: 28).contains(selection.bounds(for: page)),
                          "\(label): \(selection.bounds(for: page))")
            let narrow = try WorkspacePrinting.report(EmpiricalCDFView(plot: plot, inputs: run.inputs, brushing: nil).frame(width: 200))
            let narrowText = (narrow.string ?? "").filter { !$0.isWhitespace }
            XCTAssertTrue(narrowText.contains(label.filter { !$0.isWhitespace }), narrowText)
        }
    }

    func testECDFDatePercentileAtAxisEdgesPrintsCompleteLabel() throws {
        _ = NSApplication.shared
        let dates = Column(id: "C1", name: "Date", kind: .dateSerial,
                           values: [.number(45_292), .number(45_293), .number(45_294)], dateDisplay: .date)
        let book = Workbook(name: "Dates", sheets: [Worksheet(id: 0, name: "Dates", rowCount: 3, columns: [dates])])
        for value in [45_292, 45_294] {
            let command = "ECDF C1;\nPROBABILITY;\nDISTRIBUTION;\nNORMAL;\nHPARAMETERS 45293 1;\nPTILES \(value);\nDVALUE;\nPSHOW 1;\nSCALE 1;\nMIN 45292;\nMAX 45294."
            let result = try SessionCommands.execute(command, workbook: book, sheetID: 0)
            XCTAssertNil(result.issue)
            let run = try XCTUnwrap(result.reports.first)
            let plot = try XCTUnwrap(run.minitabTables.flatMap(EmpiricalCDF.init(tables:)))
            let label = try XCTUnwrap(ECDFReferenceLabels.visible(in: plot).first?.text)
            let expectedDate = dates.displayText(for: .number(Double(value)))
            XCTAssertTrue(label.contains(expectedDate), label)
            for width: CGFloat in [720, 160] {
                let pdf = try WorkspacePrinting.report(EmpiricalCDFView(plot: plot, inputs: run.inputs, brushing: nil).frame(width: width))
                if let folder = ProcessInfo.processInfo.environment["SIGMATAB_ECDF_DATE_EDGE_OUTPUT"] {
                    try XCTUnwrap(pdf.dataRepresentation()).write(to: URL(fileURLWithPath: folder).appendingPathComponent("date-\(value)-\(Int(width)).pdf"))
                }
                if width < 720 {
                    let text = (pdf.string ?? "").filter { !$0.isWhitespace }
                    XCTAssertTrue(text.contains(label.filter { !$0.isWhitespace }), text)
                    XCTAssertFalse(text.contains("2024-01…"), text)
                    XCTAssertTrue(text.contains(dates.displayText(for: .number(45_292)) + "Date"), text)
                } else {
                    let page = try XCTUnwrap(pdf.page(at: 0))
                    let selection = try XCTUnwrap(pdf.findString(label, withOptions: []).first, label)
                    XCTAssertTrue(page.bounds(for: .mediaBox).insetBy(dx: 28, dy: 28).contains(selection.bounds(for: page)),
                                  "\(width): \(label), \(selection.bounds(for: page))")
                }
            }
        }
    }

    func testECDFReferenceListKeepsIdenticalGroupLabelsAndRespectsVisibility() throws {
        let book = try DelimitedWorkbook.read(Data("X,Group\n1,A\n3,A\n1,B\n3,B\n".utf8), name: "Groups")
        func plot(_ suffix: String) throws -> EmpiricalCDF {
            let command = "ECDF C1;\nCONNECT C2;\nDISTRIBUTION C2;\nNORMAL;\nPTILES 50" + suffix + "."
            let result = try SessionCommands.execute(command, workbook: book, sheetID: 0)
            XCTAssertNil(result.issue)
            return try XCTUnwrap(result.reports.first?.minitabTables.flatMap(EmpiricalCDF.init(tables:)))
        }
        let visible = ECDFReferenceLabels.visible(in: try plot(""))
        XCTAssertEqual(visible.count, 2)
        XCTAssertEqual(Set(visible.map(\.id)).count, 2)
        XCTAssertEqual(Set(visible.map(\.name)).count, 2)
        XCTAssertEqual(Set(visible.map(\.text)).count, 1)
        XCTAssertTrue(ECDFReferenceLabels.visible(in: try plot(";\nPSHOW 0")).isEmpty)
        XCTAssertTrue(ECDFReferenceLabels.visible(in: try plot(";\nNOFRAME")).isEmpty)
        XCTAssertTrue(ECDFReferenceLabels.visible(in: try plot(";\nSCALE 1;\nMIN 100;\nMAX 200")).isEmpty)
    }

    func testECDFPrintedCustomAxesPreserveCyrillicAndNoFrame() throws {
        _ = NSApplication.shared
        let book = try DelimitedWorkbook.read(Data("X\n1\n2\n3\n".utf8), name: "Axis")
        for hidden in [false, true] {
            let command = "ECDF C1;\nAXLABEL 1 'Скорость';\nAXLABEL 2 'Плотность'" + (hidden ? ";\nNOFRAME." : ".")
            let result = try SessionCommands.execute(command, workbook: book, sheetID: 0)
            XCTAssertNil(result.issue)
            let run = try XCTUnwrap(result.reports.first)
            let plot = try XCTUnwrap(run.minitabTables.flatMap(EmpiricalCDF.init(tables:)))
            let pdf = try WorkspacePrinting.report(EmpiricalCDFView(plot: plot, inputs: run.inputs, brushing: nil))
            let text = (0..<pdf.pageCount).compactMap { pdf.page(at: $0)?.string }.joined(separator: "\n")
            XCTAssertEqual(text.contains("Скорость"), !hidden, text)
            XCTAssertEqual(text.contains("Плотность"), !hidden, text)
        }
    }

    func testECDFReferenceLinesChangeRenderedGraphAndExport() throws {
        _ = NSApplication.shared
        let book = try DelimitedWorkbook.read(Data("X\n1\n2\n3\n4\n".utf8), name: "Lines")
        func run(_ suffix: String) throws -> AnalysisRun {
            let result = try SessionCommands.execute("ECDF C1" + suffix + ".", workbook: book, sheetID: 0)
            XCTAssertNil(result.issue)
            return try XCTUnwrap(result.reports.first)
        }
        let plain = try run("")
        let labeled = try run(";\nREFERENCE 1 2.5;\nREFERENCE 2 50")
        let original = try XCTUnwrap(ResultGraphExport.ecdf(try XCTUnwrap(plain.minitabTables), inputs: plain.inputs).first)
        let withLines = try XCTUnwrap(ResultGraphExport.ecdf(try XCTUnwrap(labeled.minitabTables), inputs: labeled.inputs).first)
        XCTAssertNotEqual(original, withLines)
        if let path = ProcessInfo.processInfo.environment["SIGMATAB_ECDF_REFERENCE_IMAGE"] {
            try withLines.write(to: URL(fileURLWithPath: path), options: .withoutOverwriting)
        }
        let blocks = try ResultDocumentExport.blocks(for: labeled, source: .current)
        XCTAssertTrue(blocks.contains { if case .image = $0 { return true }; return false })
        let noGrid = try run(";\nREFERENCE 1 2.5;\nREFERENCE 2 50;\nNOGRID")
        let gridless = try XCTUnwrap(ResultGraphExport.ecdf(try XCTUnwrap(noGrid.minitabTables), inputs: noGrid.inputs).first)
        XCTAssertNotEqual(withLines, gridless)
        if let path = ProcessInfo.processInfo.environment["SIGMATAB_ECDF_NOGRID_IMAGE"] {
            try gridless.write(to: URL(fileURLWithPath: path), options: .withoutOverwriting)
        }
        let scaled = try run(";\nREFERENCE 1 2.5;\nREFERENCE 2 50;\nSCALE 1;\nMIN 1.5;\nMAX 3.5;\nSCALE 2;\nMIN 20;\nMAX 80")
        let zoomed = try XCTUnwrap(ResultGraphExport.ecdf(try XCTUnwrap(scaled.minitabTables), inputs: scaled.inputs).first)
        XCTAssertNotEqual(withLines, zoomed)
        if let path = ProcessInfo.processInfo.environment["SIGMATAB_ECDF_SCALE_IMAGE"] {
            try zoomed.write(to: URL(fileURLWithPath: path), options: .withoutOverwriting)
        }
        let ticks = try run(";\nSCALE 1;\nMIN 0;\nMAX 5;\nTICK 0 2 4;\nSCALE 2;\nNMAJOR 3")
        let tickImage = try XCTUnwrap(ResultGraphExport.ecdf(try XCTUnwrap(ticks.minitabTables), inputs: ticks.inputs).first)
        XCTAssertNotEqual(original, tickImage)
        if let path = ProcessInfo.processInfo.environment["SIGMATAB_ECDF_TICKS_IMAGE"] {
            try tickImage.write(to: URL(fileURLWithPath: path), options: .withoutOverwriting)
        }
        let minor = try run(";\nSCALE 1;\nMIN 0;\nMAX 5;\nTICK 0 2 4;\nNMINOR 1;\nMGRID 1;\nSCALE 2;\nNMAJOR 3;\nNMINOR 1;\nMGRID 2")
        let minorImage = try XCTUnwrap(ResultGraphExport.ecdf(try XCTUnwrap(minor.minitabTables), inputs: minor.inputs).first)
        XCTAssertNotEqual(tickImage, minorImage)
        if let path = ProcessInfo.processInfo.environment["SIGMATAB_ECDF_MINOR_IMAGE"] {
            try minorImage.write(to: URL(fileURLWithPath: path), options: .withoutOverwriting)
        }
        let zero = try run(";\nSCALE 1;\nMIN 0;\nMAX 5;\nTICK 0 2 4;\nNMINOR 0;\nMGRID 1;\nSCALE 2;\nNMAJOR 3")
        let zeroImage = try XCTUnwrap(ResultGraphExport.ecdf(try XCTUnwrap(zero.minitabTables), inputs: zero.inputs).first)
        XCTAssertEqual(tickImage, zeroImage)
        let automatic = try run(";\nMGRID 1;\nMGRID 2")
        let automaticImage = try XCTUnwrap(ResultGraphExport.ecdf(try XCTUnwrap(automatic.minitabTables), inputs: automatic.inputs).first)
        XCTAssertNotEqual(original, automaticImage)
        if let path = ProcessInfo.processInfo.environment["SIGMATAB_ECDF_MINOR_AUTO_IMAGE"] {
            try automaticImage.write(to: URL(fileURLWithPath: path), options: .withoutOverwriting)
        }
        let sides = try run(";\nSCALE 1;\nTICK 1 2 3 4;\nNMINOR 1;\nLDISPLAY 0 1 0 1;\nHDISPLAY 1 1 1 1;\nSCALE 2;\nNMAJOR 3;\nLDISPLAY 1 0 1 0;\nHDISPLAY 1 1 1 0;\nREFERENCE 1 2.5;\nREFERENCE 2 50;\nNOGRID")
        let sidesImage = try XCTUnwrap(ResultGraphExport.ecdf(try XCTUnwrap(sides.minitabTables), inputs: sides.inputs).first)
        XCTAssertNotEqual(original, sidesImage)
        if let path = ProcessInfo.processInfo.environment["SIGMATAB_ECDF_AXIS_DISPLAY_IMAGE"] {
            try sidesImage.write(to: URL(fileURLWithPath: path), options: .withoutOverwriting)
        }
    }

    func testECDFNoFrameHidesAxesGridAndReferenceLabelsInPrintAndExport() throws {
        _ = NSApplication.shared
        let book = try DelimitedWorkbook.read(Data("X\n1\n2\n3\n4\n".utf8), name: "Frame")
        func run(_ suffix: String) throws -> AnalysisRun {
            let result = try SessionCommands.execute("ECDF C1;\n" + suffix + ";\nNOFRAME.", workbook: book, sheetID: 0)
            XCTAssertNil(result.issue)
            return try XCTUnwrap(result.reports.first)
        }
        let plain = try run("AXLABEL 1 'AXISX';\nAXLABEL 2 'AXISY'")
        let decorated = try run("AXLABEL 1 'AXISX';\nAXLABEL 2 'AXISY';\nREFERENCE 1 2.5;\nREFERENCE 2 50;\nSCALE 1;\nHDISPLAY 1 1 1 1;\nNMINOR 1;\nMGRID 1;\nSCALE 2;\nHDISPLAY 1 1 1 1")
        let image = try XCTUnwrap(ResultGraphExport.ecdf(try XCTUnwrap(decorated.minitabTables), inputs: decorated.inputs).first)
        let plainImage = try XCTUnwrap(ResultGraphExport.ecdf(try XCTUnwrap(plain.minitabTables), inputs: plain.inputs).first)
        XCTAssertEqual(image, plainImage)
        let plot = try XCTUnwrap(decorated.minitabTables.flatMap(EmpiricalCDF.init(tables:)))
        let pdf = try WorkspacePrinting.report(EmpiricalCDFView(plot: plot, inputs: decorated.inputs, brushing: nil))
        let printed = (0..<pdf.pageCount).compactMap { pdf.page(at: $0)?.string }.joined(separator: "\n")
        XCTAssertFalse(printed.contains("AXISX"), printed)
        XCTAssertFalse(printed.contains("AXISY"), printed)
        XCTAssertFalse(printed.contains("2.5"), printed)
        if let directory = ProcessInfo.processInfo.environment["SIGMATAB_ECDF_NOFRAME_SAMPLE"] {
            let folder = URL(fileURLWithPath: directory)
            try image.write(to: folder.appendingPathComponent("no-frame.png"), options: .atomic)
            XCTAssertTrue(pdf.write(to: folder.appendingPathComponent("no-frame.pdf")))
        }
    }

    func testSeparateECDFExportIdentifiesEachGroup() throws {
        _ = NSApplication.shared
        let book = try DelimitedWorkbook.read(Data("X,Group\n1,A\n2,A\n3,B\n4,B\n".utf8), name: "Separate")
        let result = try SessionCommands.execute("ECDF C1;\nSEPARATE C2.", workbook: book, sheetID: 0)
        XCTAssertNil(result.issue)
        XCTAssertEqual(result.reports.count, 2)
        for (index, run) in result.reports.enumerated() {
            let plot = try XCTUnwrap(run.minitabTables.flatMap(EmpiricalCDF.init(tables:)))
            let pdf = try WorkspacePrinting.report(EmpiricalCDFView(plot: plot, inputs: run.inputs, brushing: nil))
            let printed = (0..<pdf.pageCount).compactMap { pdf.page(at: $0)?.string }.joined(separator: "\n")
            XCTAssertTrue(printed.contains(index == 0 ? "Group = A" : "Group = B"), printed)
            let image = try XCTUnwrap(ResultGraphExport.ecdf(try XCTUnwrap(run.minitabTables), inputs: run.inputs).first)
            if let folder = ProcessInfo.processInfo.environment["SIGMATAB_ECDF_SEPARATE_SAMPLE"] {
                try image.write(to: URL(fileURLWithPath: folder).appendingPathComponent("separate-\(index).png"), options: .atomic)
            }
        }
    }

    func testSeparateECDFPrintKeepsOnlyUserSubtitle() throws {
        _ = NSApplication.shared
        let book = try DelimitedWorkbook.read(Data("X,Group\n1,A\n2,A\n3,B\n4,B\n".utf8), name: "Separate")
        let result = try SessionCommands.execute("ECDF C1;\nSEPARATE C2;\nNOSEPSUBTITLE;\nSUBTITLE 'User'.", workbook: book, sheetID: 0)
        XCTAssertNil(result.issue)
        XCTAssertEqual(result.reports.count, 2)
        for run in result.reports {
            let plot = try XCTUnwrap(run.minitabTables.flatMap(EmpiricalCDF.init(tables:)))
            let pdf = try WorkspacePrinting.report(EmpiricalCDFView(plot: plot, inputs: run.inputs, brushing: nil))
            let printed = (0..<pdf.pageCount).compactMap { pdf.page(at: $0)?.string }.joined(separator: "\n")
            XCTAssertTrue(printed.contains("User"), printed)
            XCTAssertFalse(printed.contains("Group ="), printed)
            XCTAssertFalse(try ResultGraphExport.ecdf(try XCTUnwrap(run.minitabTables), inputs: run.inputs).isEmpty)
        }
    }

    func testECDFSharedScalePanelExport() throws {
        _ = NSApplication.shared
        let book = try DelimitedWorkbook.read(Data("X,Group\n1,A\n2,A\n8,B\n10,B\n".utf8), name: "Shared")
        let result = try SessionCommands.execute("ECDF C1;\nPANEL C2;\nRC 1 2;\nSAME 1;\nSCALE 1;\nNMAJOR 3.", workbook: book, sheetID: 0)
        XCTAssertNil(result.issue)
        let run = try XCTUnwrap(result.reports.first)
        let tables = try XCTUnwrap(run.minitabTables)
        let panels = EmpiricalCDF.panels(in: tables)
        XCTAssertEqual(panels.count, 2)
        if panels.count == 2 { XCTAssertEqual(panels[0].plot.xDomain, panels[1].plot.xDomain) }
        let images = try ResultGraphExport.ecdf(tables, inputs: run.inputs)
        XCTAssertEqual(images.count, 1)
        if let folder = ProcessInfo.processInfo.environment["SIGMATAB_ECDF_SHARED_SAMPLE"] {
            try XCTUnwrap(images.first).write(to: URL(fileURLWithPath: folder).appendingPathComponent("shared-panels.png"), options: .atomic)
        }
    }

    func testECDFPanelsAppearTogetherInExport() throws {
        _ = NSApplication.shared
        let book = try DelimitedWorkbook.read(Data("X,Group\n1,A\n2,A\n3,B\n4,B\n".utf8), name: "Panels")
        let result = try SessionCommands.execute("ECDF C1;\nPANEL C2;\nRC 1 2;\nTITLE 'Сравнение';\nSUBTITLE 'Смены';\nFOOTNOTE 'Источник'.", workbook: book, sheetID: 0)
        XCTAssertNil(result.issue)
        let run = try XCTUnwrap(result.reports.first)
        let tables = try XCTUnwrap(run.minitabTables)
        let images = try ResultGraphExport.ecdf(tables, inputs: run.inputs)
        XCTAssertEqual(images.count, 1)
        let blocks = try ResultDocumentExport.blocks(for: run, source: .current)
        XCTAssertEqual(blocks.compactMap { if case .image(let data) = $0 { return data }; return nil }.count, 1)
        XCTAssertThrowsError(try ResultGraphExport.ecdf(Array(tables.dropFirst()), inputs: run.inputs))
        if let directory = ProcessInfo.processInfo.environment["SIGMATAB_ECDF_PANELS_SAMPLE"] {
            try XCTUnwrap(images.first).write(to: URL(fileURLWithPath: directory).appendingPathComponent("panels.png"), options: .atomic)
        }
    }

    func testECDFPanelExportRetainsLongLegends() throws {
        _ = NSApplication.shared
        let rows = (1...11).map { "\($0),G\($0),A" }.joined(separator: "\n")
        let book = try DelimitedWorkbook.read(Data(("X,Group,Panel\n" + rows).utf8), name: "Panels")
        let result = try SessionCommands.execute("ECDF C1;\nCONNECT C2;\nPANEL C3.", workbook: book, sheetID: 0)
        XCTAssertNil(result.issue)
        let run = try XCTUnwrap(result.reports.first)
        let tables = try XCTUnwrap(run.minitabTables)
        let panels = EmpiricalCDF.panels(in: tables)
        XCTAssertEqual(panels.first?.plot.series.count, 11)
        XCTAssertEqual(try ResultGraphExport.ecdf(tables, inputs: run.inputs).count, 2)
        let blocks = try ResultDocumentExport.blocks(for: run, source: .current)
        XCTAssertEqual(blocks.compactMap { if case .image(let data) = $0 { return data }; return nil }.count, 2)
    }

    func testECDFBrushingRequiresVerifiedSourceIdentity() throws {
        let book = try DelimitedWorkbook.read(Data("X\n1\n2\n3\n".utf8), name: "ECDF")
        let result = try SessionCommands.execute("ECDF C1.", workbook: book, sheetID: 0)
        let run = try XCTUnwrap(result.reports.first)
        let tables = try XCTUnwrap(run.minitabTables)
        let current = try XCTUnwrap(EmpiricalCDF(tables: tables))
        let old = try XCTUnwrap(EmpiricalCDF(tables: tables.filter { $0.section != "Источники рядов ECDF" }))
        let brush = GraphBrushing(rows: [], update: { _, _ in }, storeIndicator: {}, subset: { _ in })
        func view(_ plot: EmpiricalCDF, source: Worksheet?, run: AnalysisRun?) -> EmpiricalCDFView {
            EmpiricalCDFView(plot: plot, inputs: ["X"], brushing: brush, sourceRowCount: 3, source: source, run: run)
        }
        XCTAssertTrue(view(current, source: book.sheets[0], run: run).hasCompleteSourceRows)
        XCTAssertTrue(view(old, source: book.sheets[0], run: run).hasCompleteSourceRows)
        var unknown = run
        unknown.minitabSourceColumns = nil
        XCTAssertNil(old.matchesSourceValues(run: unknown, sheet: book.sheets[0]))
        XCTAssertFalse(view(old, source: book.sheets[0], run: unknown).hasCompleteSourceRows)
        XCTAssertFalse(view(current, source: nil, run: run).hasCompleteSourceRows)
        XCTAssertFalse(view(current, source: book.sheets[0], run: nil).hasCompleteSourceRows)
        XCTAssertTrue(EmpiricalCDFView(plot: current, inputs: ["X"], brushing: nil).hasCompleteSourceRows)
    }

    func testECDFBrushingRequiresEveryPointToHaveSourceRows() throws {
        let book = try DelimitedWorkbook.read(Data("X\n1\n1\n2\n".utf8), name: "ECDF")
        let result = try SessionCommands.execute("ECDF C1.", workbook: book, sheetID: 0)
        let table = try XCTUnwrap(result.reports.first?.minitabTables?.first)
        func view(_ table: MinitabProjectTable, rowCount: Int? = nil) throws -> EmpiricalCDFView {
            let plot = try XCTUnwrap(EmpiricalCDF(tables: [table]))
            return EmpiricalCDFView(plot: plot, inputs: ["X"], brushing: nil, sourceRowCount: rowCount)
        }
        XCTAssertTrue(try view(table).hasCompleteSourceRows)
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(table)) as? [String: Any])
        var rows = try XCTUnwrap(object["rows"] as? [[Any]])
        rows[1][2] = try JSONSerialization.jsonObject(with: JSONEncoder().encode(Cell.text("2")))
        object["rows"] = rows
        let duplicate = try JSONDecoder().decode(MinitabProjectTable.self, from: JSONSerialization.data(withJSONObject: object))
        XCTAssertFalse(try view(duplicate).hasCompleteSourceRows)
        rows[1][2] = try JSONSerialization.jsonObject(with: JSONEncoder().encode(Cell.text("4")))
        object["rows"] = rows
        let outOfRange = try JSONDecoder().decode(MinitabProjectTable.self, from: JSONSerialization.data(withJSONObject: object))
        XCTAssertTrue(try view(outOfRange).hasCompleteSourceRows)
        XCTAssertFalse(try view(outOfRange, rowCount: 3).hasCompleteSourceRows)
        XCTAssertTrue(try view(table, rowCount: 3).hasCompleteSourceRows)
        rows[0][2] = try JSONSerialization.jsonObject(with: JSONEncoder().encode(Cell.text("2 3")))
        rows[1][2] = try JSONSerialization.jsonObject(with: JSONEncoder().encode(Cell.text("1")))
        object["rows"] = rows
        let wrongValues = try JSONDecoder().decode(MinitabProjectTable.self, from: JSONSerialization.data(withJSONObject: object))
        let wrongPlot = try XCTUnwrap(EmpiricalCDF(tables: [wrongValues]))
        let run = try XCTUnwrap(result.reports.first)
        XCTAssertFalse(EmpiricalCDFView(plot: wrongPlot, inputs: run.inputs, brushing: nil, sourceRowCount: 3,
                                       source: book.sheets[0], run: run).hasCompleteSourceRows)
        rows[0][2] = try JSONSerialization.jsonObject(with: JSONEncoder().encode(Cell.text("1 2")))
        rows[1][2] = try JSONSerialization.jsonObject(with: JSONEncoder().encode(Cell.text("bad")))
        object["rows"] = rows
        let partial = try JSONDecoder().decode(MinitabProjectTable.self, from: JSONSerialization.data(withJSONObject: object))
        XCTAssertEqual(try view(partial).plot.series.first?.points.first?.sourceRows, [1, 2])
        XCTAssertFalse(try view(partial).hasCompleteSourceRows)
        object["headers"] = Array(table.headers.dropLast())
        object["rows"] = rows.map { Array($0.dropLast()) }
        let legacy = try JSONDecoder().decode(MinitabProjectTable.self, from: JSONSerialization.data(withJSONObject: object))
        XCTAssertFalse(try view(legacy).hasCompleteSourceRows)

        let groupedBook = try DelimitedWorkbook.read(Data("X,Group\n1,A\n2,A\n3,B\n".utf8), name: "Groups")
        let groupedResult = try SessionCommands.execute("ECDF C1;\nCONNECT C2.", workbook: groupedBook, sheetID: 0)
        var tables = try XCTUnwrap(groupedResult.reports.first?.minitabTables)
        XCTAssertEqual(tables.filter { $0.section?.hasPrefix("Эмпирическая функция распределения ") == true }.count, 2)
        var group = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(tables[1])) as? [String: Any])
        var groupRows = try XCTUnwrap(group["rows"] as? [[Any]])
        groupRows[0][2] = try JSONSerialization.jsonObject(with: JSONEncoder().encode(Cell.text("1")))
        group["rows"] = groupRows
        var duplicateGroups = tables
        duplicateGroups[1] = try JSONDecoder().decode(MinitabProjectTable.self, from: JSONSerialization.data(withJSONObject: group))
        let duplicateGroupPlot = try XCTUnwrap(EmpiricalCDF(tables: duplicateGroups))
        XCTAssertFalse(EmpiricalCDFView(plot: duplicateGroupPlot, inputs: ["X"], brushing: nil, sourceRowCount: 3).hasCompleteSourceRows)
        groupRows[0][2] = try JSONSerialization.jsonObject(with: JSONEncoder().encode(Cell.text("bad")))
        group["rows"] = groupRows
        tables[1] = try JSONDecoder().decode(MinitabProjectTable.self, from: JSONSerialization.data(withJSONObject: group))
        let grouped = try XCTUnwrap(EmpiricalCDF(tables: tables))
        XCTAssertFalse(EmpiricalCDFView(plot: grouped, inputs: ["X"], brushing: nil).hasCompleteSourceRows)

        let multipleBook = try DelimitedWorkbook.read(Data("X,Y\n1,2\n2,1\n".utf8), name: "Variables")
        let multiple = try SessionCommands.execute("ECDF C1 C2;\nOVERLAY.", workbook: multipleBook, sheetID: 0)
        let multiplePlot = try XCTUnwrap(multiple.reports.first?.minitabTables.flatMap(EmpiricalCDF.init(tables:)))
        XCTAssertEqual(multiplePlot.series.count, 2)
        XCTAssertTrue(EmpiricalCDFView(plot: multiplePlot, inputs: ["X", "Y"], brushing: nil, sourceRowCount: 2).hasCompleteSourceRows)
    }

    func testECDFAxisTitleUsesSourceVariableInViewAndExport() throws {
        _ = NSApplication.shared
        let book = try DelimitedWorkbook.read(Data("C1\n12.1\n11.6\n12.4\n11.9\n12.7\n11.8\n12.2\n12.1\n11.4\n12.6\n12\n11.7\n11.6\n11.7\n11.2\n11.5\n11.9\n11.3\n11.8\n11.4\n11.7\n11\n11.2\n11.6\n".utf8), name: "Data")
        let result = try SessionCommands.execute("ECDF C1;\nDISTRIBUTION.", workbook: book, sheetID: book.sheets[0].id)
        XCTAssertNil(result.issue)
        let run = try XCTUnwrap(result.reports.first)
        let tables = try XCTUnwrap(run.minitabTables)
        let plot = try XCTUnwrap(EmpiricalCDF(tables: tables))
        XCTAssertEqual(EmpiricalCDFView(plot: plot, inputs: run.inputs, brushing: nil).xAxisTitle, "C1")
        XCTAssertEqual(EmpiricalCDFView(plot: plot, inputs: [], brushing: nil).xAxisTitle, "Значение")
        XCTAssertEqual(EmpiricalCDFView(plot: plot, inputs: ["A", "B"], brushing: nil).xAxisTitle, "Значение")
        let printed = try WorkspacePrinting.report(EmpiricalCDFView(plot: plot, inputs: run.inputs, brushing: nil))
        let printedText = (0..<printed.pageCount).compactMap { printed.page(at: $0)?.string }.joined(separator: "\n")
        XCTAssertTrue(printedText.contains("Ст. откл."), printedText)
        let blocks = try ResultDocumentExport.blocks(for: run, source: .current)
        let image = try XCTUnwrap(blocks.compactMap { if case .image(let data) = $0 { return data }; return nil }.first)
        let bitmap = try XCTUnwrap(NSBitmapImageRep(data: image))
        var red = 0, blue = 0
        for y in 0..<bitmap.pixelsHigh {
            for x in 0..<bitmap.pixelsWide {
                guard let color = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB) else { continue }
                if color.redComponent > 0.6 && color.redComponent > color.blueComponent * 1.5 { red += 1 }
                if color.blueComponent > 0.6 && color.blueComponent > color.redComponent * 1.5 { blue += 1 }
            }
        }
        XCTAssertGreaterThan(red, 50)
        XCTAssertGreaterThan(blue, 50)
        let fallback = try XCTUnwrap(ResultGraphExport.ecdf(tables, inputs: []).first)
        XCTAssertNotEqual(image, fallback)
        let labels = try AnalysisInspector.marginalLabelCommands(title: "Время партии", x: "Минуты", y: "Доля",
                                                                  subtitles: ["Смена \"А\"", "Партия 2"], footnotes: ["Источник данных", "Предварительно"])
        let labeled = try SessionCommands.execute((["ECDF C1", "DISTRIBUTION"] + labels).joined(separator: ";\n") + ".", workbook: book, sheetID: book.sheets[0].id)
        XCTAssertNil(labeled.issue)
        let labeledRun = try XCTUnwrap(labeled.reports.first)
        XCTAssertEqual(labeledRun.title, "Время партии")
        let labeledPlot = try XCTUnwrap(labeledRun.minitabTables.flatMap(EmpiricalCDF.init))
        XCTAssertEqual(EmpiricalCDFView(plot: labeledPlot, inputs: labeledRun.inputs, brushing: nil).xAxisTitle, "Минуты")
        XCTAssertEqual(labeledPlot.yAxisLabel, "Доля")
        XCTAssertEqual(labeledPlot.graphTitle, "Время партии")
        XCTAssertEqual(labeledPlot.subtitles, ["Смена \"А\"", "Партия 2"])
        XCTAssertEqual(labeledPlot.footnotes, ["Источник данных", "Предварительно"])
        let labeledBlocks = try ResultDocumentExport.blocks(for: labeledRun, source: .current)
        let labeledImage = try XCTUnwrap(labeledBlocks.compactMap { if case .image(let data) = $0 { return data }; return nil }.first)
        XCTAssertNotEqual(image, labeledImage)
        if let directory = ProcessInfo.processInfo.environment["SIGMATAB_ECDF_AXIS_SAMPLE"] {
            try image.write(to: URL(fileURLWithPath: directory).appendingPathComponent("ecdf-single-axis.png"), options: .atomic)
            try labeledImage.write(to: URL(fileURLWithPath: directory).appendingPathComponent("ecdf-custom-axis.png"), options: .atomic)
        }
    }

    func testECDFExportsFitAndManyGroupsWithCompleteLegend() throws {
        _ = NSApplication.shared
        let rows = (1...12).flatMap { group in (1...3).map { value in "\(value + group),Group\(String(format: "%02d", group)),1" } }.joined(separator: "\n")
        let book = try DelimitedWorkbook.read(Data(("Value,Group,Weight\n" + rows).utf8), name: "Data")
        let command = "ECDF C1;\nCONNECT C2;\nFREQUENCY C3;\nPROBABILITY;\nDISTRIBUTION;\nNORMAL;\nPTILES 50."
        let result = try SessionCommands.execute(command, workbook: book, sheetID: book.sheets[0].id)
        XCTAssertNil(result.issue)
        let run = try XCTUnwrap(result.reports.first)
        let plot = try XCTUnwrap(run.minitabTables.flatMap(EmpiricalCDF.init(tables:)))
        XCTAssertEqual(plot.series.count, 12)
        XCTAssertTrue(plot.series.allSatisfy { !$0.fit.isEmpty && $0.references.count == 1 })
        for range in [0..<10, 10..<12] {
            let pdf = try WorkspacePrinting.report(EmpiricalCDFView(plot: plot, inputs: run.inputs, brushing: nil, legendRange: range))
            let text = (0..<pdf.pageCount).compactMap { pdf.page(at: $0)?.string }.joined(separator: "\n")
            XCTAssertTrue(text.contains("Среднее"), text)
            XCTAssertTrue(text.contains("Ряды"), text)
            XCTAssertTrue(text.contains("Процентильные линии"), text)
            for index in plot.series.indices {
                XCTAssertEqual(text.contains(plot.series[index].name), range.contains(index), text)
            }
        }
        let blocks = try ResultDocumentExport.blocks(for: run, source: .current)
        let images = blocks.compactMap { if case .image(let data) = $0 { return data }; return nil }
        XCTAssertEqual(images.count, 2)
        for (index, image) in images.enumerated() {
            let bitmap = try XCTUnwrap(NSBitmapImageRep(data: image))
            var colored = 0
            for y in stride(from: 0, to: bitmap.pixelsHigh, by: 3) {
                for x in stride(from: 0, to: bitmap.pixelsWide, by: 3) {
                    guard let color = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB) else { continue }
                    if max(color.redComponent, color.greenComponent, color.blueComponent) - min(color.redComponent, color.greenComponent, color.blueComponent) > 0.15 { colored += 1 }
                }
            }
            XCTAssertGreaterThan(colored, 10)
            if let folder = ProcessInfo.processInfo.environment["SIGMATAB_ECDF_EXPORT_SAMPLE"] {
                try image.write(to: URL(fileURLWithPath: folder).appendingPathComponent("ECDF-\(index + 1).png"), options: .atomic)
            }
        }
        var project = SigmaProject(workbook: result.workbook, runs: result.reports); project.sessionHistory = result.history
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".MPX")
        defer { try? FileManager.default.removeItem(at: url) }
        try MinitabProjectWriting.encode(project).write(to: url)
        let restored = try XCTUnwrap(WorkbookReading.openProject(url).runs.first)
        let restoredBlocks = try ResultDocumentExport.blocks(for: restored, source: .current)
        XCTAssertEqual(restoredBlocks.filter { if case .image = $0 { return true }; return false }.count, 2)
        for format in [ResultDocumentFormat.html, .rtf] {
            let data = try format.encode(blocks)
            if let folder = ProcessInfo.processInfo.environment["SIGMATAB_ECDF_EXPORT_SAMPLE"] {
                try data.write(to: URL(fileURLWithPath: folder).appendingPathComponent("ECDF.\(format.rawValue)"), options: .atomic)
            }
            let type: NSAttributedString.DocumentType = format == .html ? .html : .rtf
            let text = try NSAttributedString(data: data, options: [.documentType: type], documentAttributes: nil).string
            XCTAssertTrue(text.contains(run.title))
            XCTAssertFalse(text.contains("Таблицы результата"))
        }
    }

    func testNarrowMarginalPlotCanScrollToCompleteChart() async throws {
        _ = NSApplication.shared
        let rows = (1...20).map { "\($0),\($0),20" }.joined(separator: "\n")
        let book = try DelimitedWorkbook.read(Data(("X,Y,Weight\n" + rows).utf8), name: "Narrow")
        let result = try SessionCommands.execute("MARGPLOT C2 * C1;\nFREQUENCY C3;\nHLABEL.", workbook: book, sheetID: book.sheets[0].id)
        let plot = try XCTUnwrap(result.reports.first?.minitabTables.flatMap(MarginalPlot.init(tables:)))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 320, height: 500), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let view = NSHostingView(rootView: MarginalPlotView(plot: plot, accent: .blue).background(.white).environment(\.colorScheme, .light))
        window.contentView = view
        func scrolls(_ view: NSView) -> [NSScrollView] {
            ((view as? NSScrollView).map { [$0] } ?? []) + view.subviews.flatMap(scrolls)
        }
        var found: NSScrollView?
        for _ in 0..<80 {
            view.layoutSubtreeIfNeeded()
            found = scrolls(view).first { ($0.documentView?.bounds.width ?? 0) > $0.contentView.bounds.width + 10 }
            if found != nil { break }
            try await Task.sleep(for: .milliseconds(25))
        }
        let scroll = try XCTUnwrap(found, "Узкий график должен иметь горизонтальную прокрутку")
        let document = try XCTUnwrap(scroll.documentView)
        func capture(_ name: String) throws {
            guard let folder = ProcessInfo.processInfo.environment["SIGMATAB_MARGINAL_NARROW_SAMPLE"] else { return }
            view.displayIfNeeded()
            let bitmap = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
            view.cacheDisplay(in: view.bounds, to: bitmap)
            try XCTUnwrap(bitmap.representation(using: .png, properties: [:])).write(to: URL(fileURLWithPath: folder).appendingPathComponent(name))
        }
        try capture("interactive-left.png")
        scroll.contentView.scroll(to: NSPoint(x: document.bounds.maxX - scroll.contentView.bounds.width, y: 0))
        scroll.reflectScrolledClipView(scroll.contentView)
        XCTAssertGreaterThan(scroll.contentView.bounds.minX, 0)
        try capture("interactive-right.png")
    }

    func testMarginalFrequencyTablesOnBBReference() throws {
        guard let path = ProcessInfo.processInfo.environment["SIGMATAB_MARGINAL_REFERENCE"] else { throw XCTSkip("SIGMATAB_MARGINAL_REFERENCE is not set") }
        let book = try DelimitedWorkbook.read(Data(contentsOf: URL(fileURLWithPath: path)), name: "Reference")
        let result = try SessionCommands.execute("MARGPLOT C1 * C2.", workbook: book, sheetID: book.sheets[0].id)
        XCTAssertNil(result.issue)
        let plot = try XCTUnwrap(result.reports.first?.minitabTables.flatMap(MarginalPlot.init(tables:)))
        XCTAssertEqual(plot.histogramAxes.count, 2)
        XCTAssertEqual(plot.x.bins.map(\.count), [1, 3, 3, 3, 3, 3, 3, 3, 2])
        XCTAssertEqual(plot.y.bins.map(\.count), [1, 2, 3, 4, 5, 3, 3, 1, 2])
        let lines = plot.histogramAxes.flatMap { item in
            [item.label] + MarginalPlot.histogramRows(item.axis).map { $0.joined(separator: "\t") }
        }
        if let folder = ProcessInfo.processInfo.environment["SIGMATAB_MARGINAL_FREQUENCY_SAMPLE"] {
            let directory = URL(fileURLWithPath: folder)
            try lines.joined(separator: "\n").write(to: directory.appendingPathComponent("bb-reference.tsv"), atomically: true, encoding: .utf8)
            _ = NSApplication.shared
            let renderer = ImageRenderer(content: MarginalPlotView(plot: plot, accent: .blue)
                .frame(width: 720).fixedSize(horizontal: false, vertical: true).background(.white).environment(\.colorScheme, .light))
            renderer.scale = 1
            let image = try XCTUnwrap(renderer.nsImage)
            let bitmap = try XCTUnwrap(image.tiffRepresentation.flatMap(NSBitmapImageRep.init(data:)))
            try XCTUnwrap(bitmap.representation(using: .png, properties: [:])).write(to: directory.appendingPathComponent("reference-form.png"))
        }
    }

    func testMarginalFrequencyTablesAvailableWithoutHistogramLabels() throws {
        let book = try DelimitedWorkbook.read(Data("X,Y,Weight\n1,10,2\n2,20,3\n3,30,1\n4,40,0\n".utf8), name: "Data")
        for (suffix, expectedAxes) in [("", ["X · X", "Y · Y"]), (";\nMARGIN 1", ["X · X"]), (";\nMARGIN 2", ["Y · Y"])] {
            let result = try SessionCommands.execute("MARGPLOT C2 * C1;\nFREQUENCY C3" + suffix + ".", workbook: book, sheetID: book.sheets[0].id)
            XCTAssertNil(result.issue)
            let plot = try XCTUnwrap(result.reports.first?.minitabTables.flatMap(MarginalPlot.init(tables:)))
            XCTAssertFalse(plot.showsHistogramLabels)
            XCTAssertEqual(plot.histogramAxes.map(\.label), expectedAxes)
            for item in plot.histogramAxes {
                let rows = MarginalPlot.histogramRows(item.axis)
                XCTAssertEqual(rows.count, item.axis.bins.count)
                XCTAssertEqual(rows.compactMap { Int($0[2]) }.reduce(0, +), 6)
                XCTAssertEqual(rows.first?.first, item.axis.bins.first.map { String($0.lower) })
            }
        }
        let box = try SessionCommands.execute("MARGPLOT C2 * C1;\nOPTION 2.", workbook: book, sheetID: book.sheets[0].id)
        XCTAssertTrue(try XCTUnwrap(box.reports.first?.minitabTables.flatMap(MarginalPlot.init(tables:))).histogramAxes.isEmpty)
    }

    func testDenseMarginalDatesRetainDisplayAndExactBoundaries() throws {
        let dates = Column(id: "C1", name: "Date", kind: .dateSerial,
                           values: (0..<80).map { .number(46_000 + Double($0)) }, dateDisplay: .date)
        let values = Column(id: "C2", name: "Value", kind: .numeric, values: (0..<80).map { .number(Double($0)) })
        let weight = Column(id: "C3", name: "Weight", kind: .numeric, values: Array(repeating: .number(100), count: 80))
        let book = Workbook(name: "Dates", sheets: [Worksheet(id: 0, name: "Dates", rowCount: 80, columns: [dates, values, weight])])
        let result = try SessionCommands.execute("MARGPLOT C2 * C1;\nFREQUENCY C3;\nHLABEL.", workbook: book, sheetID: 0)
        XCTAssertNil(result.issue)
        let plot = try XCTUnwrap(result.reports.first?.minitabTables.flatMap(MarginalPlot.init(tables:)))
        let axis = try XCTUnwrap(plot.denseHistogramAxes.first { $0.label.hasPrefix("X · ") }?.axis)
        let bin = try XCTUnwrap(axis.bins.first)
        let row = try XCTUnwrap(MarginalPlot.histogramRows(axis).first)
        XCTAssertTrue(row[0].contains(dates.displayText(for: .number(bin.lower))))
        XCTAssertTrue(row[0].contains(String(bin.lower)))
        XCTAssertEqual(row[2], String(bin.count))
    }

    func testDenseMarginalLabelsIncludeCompleteFrequencyTables() throws {
        _ = NSApplication.shared
        let rows = (1...80).map { "\($0),\($0),9999" }.joined(separator: "\n")
        let book = try DelimitedWorkbook.read(Data(("X,Y,Weight\n" + rows).utf8), name: "Stress")
        let result = try SessionCommands.execute("MARGPLOT C2 * C1;\nFREQUENCY C3;\nHLABEL.", workbook: book, sheetID: book.sheets[0].id)
        XCTAssertNil(result.issue)
        let run = try XCTUnwrap(result.reports.first)
        let blocks = try ResultDocumentExport.blocks(for: run, source: .current)
        let tables = blocks.compactMap { if case .headedTable(let headers, let rows) = $0 { return (headers, rows) }; return nil }
        if let folder = ProcessInfo.processInfo.environment["SIGMATAB_MARGINAL_STRESS_SAMPLE"],
           let image = blocks.compactMap({ if case .image(let bytes) = $0 { return bytes }; return nil }).first {
            try image.write(to: URL(fileURLWithPath: folder).appendingPathComponent("weighted-after.png"))
        }
        XCTAssertEqual(tables.count, 2)
        let plot = try XCTUnwrap(run.minitabTables.flatMap(MarginalPlot.init(tables:)))
        let pdf = try WorkspacePrinting.report(MarginalPlotView(plot: plot, accent: .blue))
        if let folder = ProcessInfo.processInfo.environment["SIGMATAB_MARGINAL_STRESS_SAMPLE"] {
            try XCTUnwrap(pdf.dataRepresentation()).write(to: URL(fileURLWithPath: folder).appendingPathComponent("printed.pdf"))
        }
        let printed = (0..<pdf.pageCount).compactMap { pdf.page(at: $0)?.string }.joined(separator: "\n")
        XCTAssertGreaterThanOrEqual(printed.components(separatedBy: "9999").count - 1, 160)
        for table in tables {
            XCTAssertEqual(table.0, ["Нижняя граница", "Верхняя граница", "Частота"])
            XCTAssertEqual(table.1.count, 80)
            XCTAssertTrue(table.1.allSatisfy { $0.last == "9999" })
        }
        for format in [ResultDocumentFormat.html, .rtf] {
            let data = try format.encode(blocks)
            if let folder = ProcessInfo.processInfo.environment["SIGMATAB_MARGINAL_STRESS_SAMPLE"] {
                try data.write(to: URL(fileURLWithPath: folder).appendingPathComponent("weighted.\(format.rawValue)"))
            }
            let type: NSAttributedString.DocumentType = format == .html ? .html : .rtf
            let text = try NSAttributedString(data: data, options: [.documentType: type], documentAttributes: nil).string
            XCTAssertTrue(text.contains("9999"))
            XCTAssertTrue(text.contains("Частота"))
        }
    }

    func testMarginalSubtitlesAndFootnotesAppearInPrintedGraph() throws {
        _ = NSApplication.shared
        let book = try DelimitedWorkbook.read(Data("X,Y\n1,4\n2,5\n3,6\n".utf8), name: "Labels")
        let result = try SessionCommands.execute("MARGPLOT C2 * C1;\nSUBTITLE \"First subtitle\";\nSUBTITLE \"Second subtitle\";\nFOOTNOTE \"First footnote\";\nFOOTNOTE \"Second footnote\".", workbook: book, sheetID: 0)
        let plot = try XCTUnwrap(result.reports.first?.minitabTables.flatMap(MarginalPlot.init(tables:)))
        let pdf = try WorkspacePrinting.report(MarginalPlotView(plot: plot, accent: .blue))
        let printed = (0..<pdf.pageCount).compactMap { pdf.page(at: $0)?.string }.joined(separator: "\n")
        for text in ["First subtitle", "Second subtitle", "First footnote", "Second footnote"] { XCTAssertTrue(printed.contains(text), text) }
    }

    func testMarginalOutlinesWithEmptyBins() throws {
        _ = NSApplication.shared
        let book = try DelimitedWorkbook.read(Data("X,Y\n1,1\n3,3\n5,5\n".utf8), name: "Gaps")
        let result = try SessionCommands.execute("MARGPLOT C2 * C1.", workbook: book, sheetID: 0)
        var tables = try XCTUnwrap(result.reports.first?.minitabTables)
        let bins: [[Cell]] = (1...5).map { [.number(Double($0) - 0.5), .number(Double($0) + 0.5), .number($0.isMultiple(of: 2) ? 0 : 1)] }
        for index in tables.indices where ["MARGPLOT · Распределение X", "MARGPLOT · Распределение Y"].contains(tables[index].section ?? "") {
            tables[index] = .init(section: tables[index].section, title: nil,
                                  headers: ["Нижняя граница", "Верхняя граница", "Частота"], rows: bins)
        }
        let plot = try XCTUnwrap(MarginalPlot(tables: tables))
        XCTAssertEqual(plot.x.bins.map(\.count), [1, 0, 1, 0, 1])
        XCTAssertEqual(plot.y.bins.map(\.count), [1, 0, 1, 0, 1])
        let renderer = ImageRenderer(content: MarginalPlotView(plot: plot, accent: .blue)
            .frame(width: 720).fixedSize(horizontal: false, vertical: true).background(.white).environment(\.colorScheme, .light))
        renderer.scale = 1
        let bitmap = try XCTUnwrap(renderer.nsImage?.tiffRepresentation.flatMap(NSBitmapImageRep.init(data:)))
        if let folder = ProcessInfo.processInfo.environment["SIGMATAB_D59_RENDER_OUTPUT"] {
            try XCTUnwrap(bitmap.representation(using: .png, properties: [:])).write(
                to: URL(fileURLWithPath: folder).appendingPathComponent("D59-empty-bins.png"), options: .withoutOverwriting)
        }
    }

    func testMarginalDenseOutlineBenchmark() throws {
        guard ProcessInfo.processInfo.environment["SIGMATAB_DENSE_OUTLINE_BENCHMARK"] == "1" else {
            throw XCTSkip("Set SIGMATAB_DENSE_OUTLINE_BENCHMARK=1 for the dense rendering measurement")
        }
        _ = NSApplication.shared
        let rows = (1...2048).map { "\($0),\($0)" }.joined(separator: "\n")
        let book = try DelimitedWorkbook.read(Data(("X,Y\n" + rows).utf8), name: "Dense")
        let result = try SessionCommands.execute("MARGPLOT C2 * C1.", workbook: book, sheetID: 0)
        XCTAssertNil(result.issue)
        var tables = try XCTUnwrap(result.reports.first?.minitabTables)
        let bins: [[Cell]] = (1...2048).map { [.number(Double($0) - 0.5), .number(Double($0) + 0.5), .number(1)] }
        for index in tables.indices where ["MARGPLOT · Распределение X", "MARGPLOT · Распределение Y"].contains(tables[index].section ?? "") {
            tables[index] = .init(section: tables[index].section, title: nil,
                                  headers: ["Нижняя граница", "Верхняя граница", "Частота"], rows: bins)
        }
        let plot = try XCTUnwrap(MarginalPlot(tables: tables))
        XCTAssertEqual(plot.x.bins.count, 2048)
        XCTAssertEqual(plot.y.bins.count, 2048)
        let start = Date()
        let renderer = ImageRenderer(content: MarginalPlotView(plot: plot, accent: .blue)
            .frame(width: 720).fixedSize(horizontal: false, vertical: true))
        renderer.scale = 1
        let image = try XCTUnwrap(renderer.nsImage)
        XCTAssertGreaterThan(image.size.width, 0)
        print("Dense marginal bins: X=\(plot.x.bins.count), Y=\(plot.y.bins.count); image seconds=\(Date().timeIntervalSince(start))")
    }

    func testMarginalExplicitScaleRendersAllStyles() throws {
        _ = NSApplication.shared
        let book = try DelimitedWorkbook.read(Data("X,Y\n1,4\n2,5\n3,6\n4,7\n5,8\n".utf8), name: "Scale")
        for style in 1...3 {
            let command = "MARGPLOT C2 * C1;\nOPTION \(style);\nSCALE 1;\nMIN 2;\nMAX 4;\nSCALE 2;\nMIN 5;\nMAX 7."
            let result = try SessionCommands.execute(command, workbook: book, sheetID: 0)
            XCTAssertNil(result.issue)
            let plot = try XCTUnwrap(result.reports.first?.minitabTables.flatMap(MarginalPlot.init(tables:)))
            let pdf = try WorkspacePrinting.report(MarginalPlotView(plot: plot, accent: .blue))
            XCTAssertGreaterThan(pdf.pageCount, 0)
            if let folder = ProcessInfo.processInfo.environment["SIGMATAB_SCALE_SAMPLE"] {
                let renderer = ImageRenderer(content: MarginalPlotView(plot: plot, accent: .blue).frame(width: 720).fixedSize(horizontal: false, vertical: true).background(.white).environment(\.colorScheme, .light))
                let bitmap = try XCTUnwrap(renderer.nsImage?.tiffRepresentation.flatMap(NSBitmapImageRep.init(data:)))
                try XCTUnwrap(bitmap.representation(using: .png, properties: [:])).write(to: URL(fileURLWithPath: folder).appendingPathComponent("scale-\(style).png"))
            }
        }
    }

    func testMarginalAxisTitlesAreCenteredOnScatterArea() throws {
        _ = NSApplication.shared
        let book = try DelimitedWorkbook.read(Data("Horizontal axis,Vertical axis\n100,11\n150,12\n200,13\n250,14\n300,15".utf8), name: "Axes")
        for (style, labels) in [(1, ""), (1, ";\nHLABEL"), (2, ""), (3, "")] {
            for margin in ["", ";\nMARGIN 1", ";\nMARGIN 2"] {
                let command = "MARGPLOT C2 * C1;\nOPTION \(style);\nSCALE 1;\nMIN 100;\nMAX 300;\nTICK 100 200 300" + margin + labels + "."
                let outcome = try SessionCommands.execute(command, workbook: book, sheetID: book.sheets[0].id)
                XCTAssertNil(outcome.issue)
                let plot = try XCTUnwrap(outcome.reports.first?.minitabTables.flatMap(MarginalPlot.init(tables:)))
                let pdf = try WorkspacePrinting.report(MarginalPlotView(plot: plot, accent: .blue))
                let page = try XCTUnwrap(pdf.page(at: 0))
                let title = try XCTUnwrap(pdf.findString("Horizontal axis", withOptions: []).first).bounds(for: page)
                let tick = try XCTUnwrap(pdf.findString("200", withOptions: []).first).bounds(for: page)
                XCTAssertEqual(title.midX, tick.midX, accuracy: 12, "style \(style), margin \(margin)")
                let yTitle = try XCTUnwrap(pdf.findString("Vertical axis", withOptions: []).first).bounds(for: page)
                let yTick = try XCTUnwrap(pdf.findString("13", withOptions: []).first).bounds(for: page)
                XCTAssertEqual(yTitle.midY, yTick.midY, accuracy: 12, "style \(style), margin \(margin)")
                if let folder = ProcessInfo.processInfo.environment["SIGMATAB_MARGINAL_XLABEL_SAMPLE"] {
                    let side = margin.isEmpty ? "both" : margin.hasSuffix("1") ? "top" : "right"
                    try XCTUnwrap(pdf.dataRepresentation()).write(to: URL(fileURLWithPath: folder).appendingPathComponent("style-\(style)-\(side)\(labels.isEmpty ? "" : "-labels").pdf"))
                }
            }
        }
    }

    func testMarginalLongAxisTitlesStayInsidePrintedPage() throws {
        _ = NSApplication.shared
        let xName = "Horizontal measurement time in seconds"
        let yName = "Vertical process temperature in degrees"
        let book = try DelimitedWorkbook.read(Data("\(xName),\(yName)\n1,10\n2,20\n3,30".utf8), name: "Long names")
        let output = try SessionCommands.execute("MARGPLOT C2 * C1.", workbook: book, sheetID: book.sheets[0].id)
        let plot = try XCTUnwrap(output.reports.first?.minitabTables.flatMap(MarginalPlot.init(tables:)))
        let pdf = try WorkspacePrinting.report(MarginalPlotView(plot: plot, accent: .blue))
        let page = try XCTUnwrap(pdf.page(at: 0))
        for title in [xName, yName] {
            let bounds = try XCTUnwrap(pdf.findString(title, withOptions: []).first).bounds(for: page)
            XCTAssertTrue(page.bounds(for: .mediaBox).contains(bounds), title)
        }
    }

    func testMarginalAutomaticTicksMatchBBReference() throws {
        _ = NSApplication.shared
        guard let path = ProcessInfo.processInfo.environment["SIGMATAB_MARGINAL_REFERENCE"] else { throw XCTSkip("SIGMATAB_MARGINAL_REFERENCE is not set") }
        let book = try DelimitedWorkbook.read(Data(contentsOf: URL(fileURLWithPath: path)), name: "Marginal")
        let result = try SessionCommands.execute("MARGPLOT C1 * C2.", workbook: book, sheetID: book.sheets[0].id)
        XCTAssertNil(result.issue)
        let plot = try XCTUnwrap(result.reports.first?.minitabTables.flatMap(MarginalPlot.init(tables:)))
        let x = MarginalPlotView.automaticTicks(in: plot.x.domain)
        let y = MarginalPlotView.automaticTicks(in: plot.y.domain)
        XCTAssertEqual(x.count, 6)
        XCTAssertEqual(y.count, 4)
        for (actual, expected) in zip(x, [0.0, 5, 10, 15, 20, 25]) { XCTAssertEqual(actual, expected, accuracy: 1e-10) }
        for (actual, expected) in zip(y, [11.0, 11.5, 12.0, 12.5]) { XCTAssertEqual(actual, expected, accuracy: 1e-10) }
        let pdf = try WorkspacePrinting.report(MarginalPlotView(plot: plot, accent: .blue))
        let printed = (0..<pdf.pageCount).compactMap { pdf.page(at: $0)?.string }.joined(separator: "\n").replacingOccurrences(of: ",", with: ".")
        for value in ["11.5", "12.5", "25"] { XCTAssertTrue(printed.contains(value), value) }
        XCTAssertFalse(printed.contains("0.000000000"), printed)
    }

    func testMarginalAutomaticTicksRemainFiniteAtExtremeScales() {
        for domain in [(-2.625)...26.625, (-1.0)...1.0, 0.0...1e-300, 1e300...(1e300 + 1e290)] {
            let ticks = MarginalPlotView.automaticTicks(in: domain)
            XCTAssertFalse(ticks.isEmpty)
            XCTAssertTrue(ticks.allSatisfy { $0.isFinite && domain.contains($0) })
            XCTAssertEqual(ticks, Array(Set(ticks)).sorted())
            XCTAssertLessThanOrEqual(ticks.count, 16)
        }
    }

    func testMarginalSingleExplicitTickKeepsItsExactValue() throws {
        _ = NSApplication.shared
        let data = "X,Y\n523611390460653.4,1\n523611390462260.4,2\n"
        let book = try DelimitedWorkbook.read(Data(data.utf8), name: "Precision")
        let command = "MARGPLOT C2 * C1;\nSCALE 1;\nMIN 523611390460653.4;\nMAX 523611390462260.4;\nTICK 523611390460717.4."
        let result = try SessionCommands.execute(command, workbook: book, sheetID: book.sheets[0].id)
        XCTAssertNil(result.issue)
        let plot = try XCTUnwrap(result.reports.first?.minitabTables.flatMap(MarginalPlot.init(tables:)))
        let pdf = try WorkspacePrinting.report(MarginalPlotView(plot: plot, accent: .blue))
        let printed = (0..<pdf.pageCount).compactMap { pdf.page(at: $0)?.string }.joined(separator: "\n")
            .filter { !$0.isWhitespace }.replacingOccurrences(of: ",", with: ".")
        XCTAssertTrue(printed.contains("523611390460717.4"), printed)
        if let directory = ProcessInfo.processInfo.environment["SIGMATAB_TICK_VALUE_SAMPLE"] {
            XCTAssertTrue(pdf.write(to: URL(fileURLWithPath: directory).appendingPathComponent("exact-tick.pdf")))
        }
    }

    func testMarginalAxisLabelsDistinguishNearbyLargeValues() throws {
        _ = NSApplication.shared
        let book = try DelimitedWorkbook.read(Data("X,Y\n1000000,1\n1000001,2\n1000002,3\n1000003,4\n1000004,5\n".utf8), name: "Precision")
        let command = "MARGPLOT C2 * C1;\nSCALE 1;\nMIN 1000000;\nMAX 1000004;\nTICK 1000000 1000001 1000002 1000003 1000004."
        let result = try SessionCommands.execute(command, workbook: book, sheetID: book.sheets[0].id)
        XCTAssertNil(result.issue)
        let plot = try XCTUnwrap(result.reports.first?.minitabTables.flatMap(MarginalPlot.init(tables:)))
        let pdf = try WorkspacePrinting.report(MarginalPlotView(plot: plot, accent: .blue))
        let printed = (0..<pdf.pageCount).compactMap { pdf.page(at: $0)?.string }.joined(separator: "\n")
            .filter { !$0.isWhitespace && $0 != "," && $0 != "\u{00a0}" && $0 != "\u{202f}" }
        for value in ["1000000", "1000001", "1000002", "1000003", "1000004"] {
            XCTAssertTrue(printed.contains(value), "Missing \(value) in \(printed)")
        }
        if let directory = ProcessInfo.processInfo.environment["SIGMATAB_AXIS_PRECISION_SAMPLE"] {
            XCTAssertTrue(pdf.write(to: URL(fileURLWithPath: directory).appendingPathComponent("precision.pdf")))
        }
    }

    func testMarginalExplicitTicksAppearOnPrintedGraph() throws {
        _ = NSApplication.shared
        let book = try DelimitedWorkbook.read(Data("X,Y\n1,4\n2,5\n3,6\n".utf8), name: "Ticks")
        let command = "MARGPLOT C2 * C1;\nSCALE 1;\nMIN 1;\nMAX 3;\nTICK 1.25 2.25;\nSCALE 2;\nMIN 4;\nMAX 6;\nTICK 4.125 5.125."
        let output = try SessionCommands.execute(command, workbook: book, sheetID: 0)
        XCTAssertNil(output.issue)
        let plot = try XCTUnwrap(output.reports.first?.minitabTables.flatMap(MarginalPlot.init(tables:)))
        let pdf = try WorkspacePrinting.report(MarginalPlotView(plot: plot, accent: .blue))
        let printed = (0..<pdf.pageCount).compactMap { pdf.page(at: $0)?.string }.joined(separator: "\n").replacingOccurrences(of: ",", with: ".")
        for value in ["1.25", "2.25", "4.125", "5.125"] { XCTAssertTrue(printed.contains(value), value) }
        if let folder = ProcessInfo.processInfo.environment["SIGMATAB_TICKS_SAMPLE"] {
            let renderer = ImageRenderer(content: MarginalPlotView(plot: plot, accent: .blue).frame(width: 720).fixedSize(horizontal: false, vertical: true).background(.white).environment(\.colorScheme, .light))
            let bitmap = try XCTUnwrap(renderer.nsImage?.tiffRepresentation.flatMap(NSBitmapImageRep.init(data:)))
            try XCTUnwrap(bitmap.representation(using: .png, properties: [:])).write(to: URL(fileURLWithPath: folder).appendingPathComponent("ticks.png"))
        }
    }

    func testMarginalHistogramLabelsAppearInExportedGraph() throws {
        _ = NSApplication.shared
        let book = try DelimitedWorkbook.read(Data("X,Y\n1,2\n2,3\n3,4\n4,5\n5,6\n".utf8), name: "Data")
        var images: [Data] = []
        for suffix in ["", ";\nHLABEL"] {
            let result = try SessionCommands.execute("MARGPLOT C2 * C1" + suffix + ".", workbook: book, sheetID: book.sheets[0].id)
            XCTAssertNil(result.issue)
            let run = try XCTUnwrap(result.reports.first)
            let blocks = try ResultDocumentExport.blocks(for: run, source: .current)
            let image = try XCTUnwrap(blocks.compactMap { if case .image(let image) = $0 { return image }; return nil }.first)
            images.append(image)
            if let folder = ProcessInfo.processInfo.environment["SIGMATAB_MARGINAL_LABEL_SAMPLE"] {
                try image.write(to: URL(fileURLWithPath: folder).appendingPathComponent(suffix.isEmpty ? "labels-off.png" : "labels-on.png"))
            }
        }
        XCTAssertNotEqual(images[0], images[1])
    }

    func testMarginalReferenceExports24PairedObservations() throws {
        _ = NSApplication.shared
        guard let path = ProcessInfo.processInfo.environment["SIGMATAB_MARGINAL_REFERENCE"] else { throw XCTSkip("SIGMATAB_MARGINAL_REFERENCE is not set") }
        let book = try DelimitedWorkbook.read(Data(contentsOf: URL(fileURLWithPath: path)), name: "Reference")
        let result = try SessionCommands.execute("MARGPLOT C1 * C2;\nOPTION 1.", workbook: book, sheetID: book.sheets[0].id)
        XCTAssertNil(result.issue)
        let run = try XCTUnwrap(result.reports.first)
        let plot = try XCTUnwrap(run.minitabTables.flatMap(MarginalPlot.init(tables:)))
        XCTAssertEqual(plot.points.count, 24)
        XCTAssertEqual(plot.x.bins.reduce(0) { $0 + $1.count }, 24)
        XCTAssertEqual(plot.y.bins.reduce(0) { $0 + $1.count }, 24)
        let blocks = try ResultDocumentExport.blocks(for: run, source: .current)
        let images = blocks.compactMap { if case .image(let data) = $0 { return data }; return nil }
        XCTAssertEqual(images.count, 1)
        if let folder = ProcessInfo.processInfo.environment["SIGMATAB_MARGINAL_EXPORT_SAMPLE"] {
            let directory = URL(fileURLWithPath: folder)
            try XCTUnwrap(images.first).write(to: directory.appendingPathComponent("REFERENCE.png"), options: .atomic)
            for format in [ResultDocumentFormat.html, .rtf] {
                try format.encode(blocks).write(to: directory.appendingPathComponent("REFERENCE.\(format.rawValue)"), options: .atomic)
            }
        }
    }

    func testScatterExportRejectsTooManyLegendPagesBeforeRendering() throws {
        _ = NSApplication.shared
        let data = "X,Y,Group\n" + (1...1620).map { "\($0),\($0 * 2),G\($0)" }.joined(separator: "\n")
        let book = try DelimitedWorkbook.read(Data(data.utf8), name: "Data")
        let result = try SessionCommands.execute("PLOT C2 * C1;\nSYMBOL C3.", workbook: book, sheetID: book.sheets[0].id)
        XCTAssertNil(result.issue)
        let run = try XCTUnwrap(result.reports.first)
        XCTAssertThrowsError(try ResultDocumentExport.blocks(for: run, source: .current)) { error in
            XCTAssertTrue(error.localizedDescription.contains("Слишком много групп"))
        }
    }

    func testMarginalExportsPlotAndManyScatterGroups() throws {
        _ = NSApplication.shared
        let data = "X,Y,Group\n" + (1...15).map { "\($0),\($0 * 2),G\(String(format: "%02d", $0))" }.joined(separator: "\n")
        let book = try DelimitedWorkbook.read(Data(data.utf8), name: "Data")
        for (name, command, count) in [("MARGINAL", "MARGPLOT C2 * C1;\nOPTION 1.", 1), ("SCATTER", "PLOT C2 * C1;\nSYMBOL C3.", 2)] {
            let result = try SessionCommands.execute(command, workbook: book, sheetID: book.sheets[0].id)
            XCTAssertNil(result.issue)
            let run = try XCTUnwrap(result.reports.first)
            let blocks = try ResultDocumentExport.blocks(for: run, source: .current)
            let images = blocks.compactMap { if case .image(let data) = $0 { return data }; return nil }
            XCTAssertEqual(images.count, count, name)
            for (index, image) in images.enumerated() {
                let bitmap = try XCTUnwrap(NSBitmapImageRep(data: image))
                var colored = 0
                for y in stride(from: 0, to: bitmap.pixelsHigh, by: 3) {
                    for x in stride(from: 0, to: bitmap.pixelsWide, by: 3) {
                        guard let color = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB) else { continue }
                        if max(color.redComponent, color.greenComponent, color.blueComponent) - min(color.redComponent, color.greenComponent, color.blueComponent) > 0.15 { colored += 1 }
                    }
                }
                XCTAssertGreaterThan(colored, 10, name)
                if let folder = ProcessInfo.processInfo.environment["SIGMATAB_MARGINAL_EXPORT_SAMPLE"] {
                    try image.write(to: URL(fileURLWithPath: folder).appendingPathComponent("\(name)-\(index + 1).png"), options: .atomic)
                }
            }
            for format in [ResultDocumentFormat.html, .rtf] {
                let data = try format.encode(blocks)
                if let folder = ProcessInfo.processInfo.environment["SIGMATAB_MARGINAL_EXPORT_SAMPLE"] {
                    try data.write(to: URL(fileURLWithPath: folder).appendingPathComponent("\(name).\(format.rawValue)"), options: .atomic)
                }
                let type: NSAttributedString.DocumentType = format == .html ? .html : .rtf
                let text = try NSAttributedString(data: data, options: [.documentType: type], documentAttributes: nil).string
                XCTAssertTrue(text.contains(run.title))
                XCTAssertFalse(text.contains("Таблицы результата"))
            }
        }
    }

    func testStackedDotPlotRepeatsCompletePlotWithPagedLegend() throws {
        _ = NSApplication.shared
        let data = "Value,Group\n" + (1...25).map { "\($0),G\(String(format: "%02d", $0))" }.joined(separator: "\n")
        let book = try DelimitedWorkbook.read(Data(data.utf8), name: "Data")
        let result = try SessionCommands.execute("DOTPLOT C1 * C2;\nSTACK 1.", workbook: book, sheetID: book.sheets[0].id)
        XCTAssertNil(result.issue)
        let run = try XCTUnwrap(result.reports.first)
        let plot = try XCTUnwrap(run.minitabTables?.first.flatMap(DotPlot.init(table:)))
        XCTAssertTrue(plot.stacked)
        XCTAssertEqual(plot.groups.count, 25)
        let blocks = try ResultDocumentExport.blocks(for: run, source: .current)
        let images = blocks.compactMap { if case .image(let data) = $0 { return data }; return nil }
        XCTAssertEqual(images.count, 2)
        if let folder = ProcessInfo.processInfo.environment["SIGMATAB_DOTPLOT_EXPORT_SAMPLE"] {
            for (index, data) in images.enumerated() {
                try data.write(to: URL(fileURLWithPath: folder).appendingPathComponent("stack-\(index + 1).png"), options: .atomic)
            }
        }
    }

    func testDotPlotExportsManyGroupsAndPanels() throws {
        _ = NSApplication.shared
        let data = "Value,Group\n" + (1...15).map { "\($0),G\(String(format: "%02d", $0))" }.joined(separator: "\n")
        let book = try DelimitedWorkbook.read(Data(data.utf8), name: "Data")
        let result = try SessionCommands.execute("DOTPLOT C1 * C2.", workbook: book, sheetID: book.sheets[0].id)
        XCTAssertNil(result.issue)
        let run = try XCTUnwrap(result.reports.first)
        let blocks = try ResultDocumentExport.blocks(for: run, source: .current)
        let images = blocks.compactMap { if case .image(let data) = $0 { return data }; return nil }
        XCTAssertEqual(images.count, 2)
        for (index, data) in images.enumerated() {
            let bitmap = try XCTUnwrap(NSBitmapImageRep(data: data))
            var colored = 0
            for y in stride(from: 0, to: bitmap.pixelsHigh, by: 2) {
                for x in stride(from: 0, to: bitmap.pixelsWide, by: 2) {
                    guard let color = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB) else { continue }
                    if max(color.redComponent, color.greenComponent, color.blueComponent) - min(color.redComponent, color.greenComponent, color.blueComponent) > 0.2 { colored += 1 }
                }
            }
            XCTAssertGreaterThan(colored, 5)
            if let folder = ProcessInfo.processInfo.environment["SIGMATAB_DOTPLOT_EXPORT_SAMPLE"] {
                try data.write(to: URL(fileURLWithPath: folder).appendingPathComponent("group-\(index + 1).png"), options: .atomic)
            }
        }
        for format in [ResultDocumentFormat.html, .rtf] {
            let data = try format.encode(blocks)
            if let folder = ProcessInfo.processInfo.environment["SIGMATAB_DOTPLOT_EXPORT_SAMPLE"] {
                try data.write(to: URL(fileURLWithPath: folder).appendingPathComponent("DOTPLOT.\(format.rawValue)"), options: .atomic)
            }
        }
        let panelBook = try DelimitedWorkbook.read(Data("Value,Panel\n1,A\n2,B\n3,C\n4,D\n".utf8), name: "Panels")
        let panelResult = try SessionCommands.execute("DOTPLOT C1;\nPANEL C2;\nRC 1 4.", workbook: panelBook, sheetID: panelBook.sheets[0].id)
        XCTAssertNil(panelResult.issue)
        let panelBlocks = try ResultDocumentExport.blocks(for: XCTUnwrap(panelResult.reports.first), source: .current)
        let panelImages = panelBlocks.compactMap { if case .image(let data) = $0 { return data }; return nil }
        XCTAssertEqual(panelImages.count, 1)
        if let folder = ProcessInfo.processInfo.environment["SIGMATAB_DOTPLOT_EXPORT_SAMPLE"] {
            try XCTUnwrap(panelImages.first).write(to: URL(fileURLWithPath: folder).appendingPathComponent("panels.png"), options: .atomic)
        }
    }

    func testVerticalPanelLayoutsDoNotSplitIndividualCharts() throws {
        _ = NSApplication.shared
        let book = try DelimitedWorkbook.read(Data("A,B,Batch\n1,11,Low\n2,12,Low\n3,13,Low\n7,17,High\n8,18,High\n9,19,High\n4,14,Mid\n5,15,Mid\n6,16,Mid\n".utf8), name: "Data")
        for command in ["INTPLOT C1 C2;\nPANEL;\nPANEL C3;\nRC 6 1.", "BOXPLOT (C1 C2);\nPANEL;\nPANEL C3."] {
            let result = try SessionCommands.execute(command, workbook: book, sheetID: book.sheets[0].id)
            XCTAssertNil(result.issue, command)
            let blocks = try ResultDocumentExport.blocks(for: XCTUnwrap(result.reports.first), source: .current)
            let images = blocks.compactMap { if case .image(let data) = $0 { return data }; return nil }
            XCTAssertEqual(images.count, 3, command)
            for data in images {
                let image = try XCTUnwrap(NSBitmapImageRep(data: data))
                XCTAssertGreaterThan(image.pixelsHigh, 400)
                XCTAssertLessThanOrEqual(image.pixelsHigh, 700)
            }
        }
    }

    func testMultiPanelCategoryChartsKeepAllPanelsAcrossPages() throws {
        _ = NSApplication.shared
        let book = try DelimitedWorkbook.read(Data("A,B,Batch\n1,11,Low\n2,12,Low\n3,13,Low\n7,17,High\n8,18,High\n9,19,High\n4,14,Mid\n5,15,Mid\n6,16,Mid\n".utf8), name: "Data")
        for (name, command) in [("BOX", "BOXPLOT (C1 C2);\nPANEL;\nPANEL C3;\nRC 1 6."), ("INDIVIDUAL", "INDPLOT (C1 C2);\nPANEL;\nPANEL C3;\nRC 1 6."), ("INTERVAL", "INTPLOT C1 C2;\nPANEL;\nPANEL C3;\nRC 1 6.")] {
            let result = try SessionCommands.execute(command, workbook: book, sheetID: book.sheets[0].id)
            XCTAssertNil(result.issue, command)
            let run = try XCTUnwrap(result.reports.first, command)
            let blocks = try ResultDocumentExport.blocks(for: run, source: .current)
            let images = blocks.compactMap { if case .image(let data) = $0 { return data }; return nil }
            XCTAssertEqual(images.count, 2, name)
            for data in images {
                let bitmap = try XCTUnwrap(NSBitmapImageRep(data: data))
                var colored = 0
                for y in stride(from: 0, to: bitmap.pixelsHigh, by: 3) {
                    for x in stride(from: 0, to: bitmap.pixelsWide, by: 3) {
                        guard let color = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB) else { continue }
                        if max(color.redComponent, color.greenComponent, color.blueComponent) - min(color.redComponent, color.greenComponent, color.blueComponent) > 0.2 { colored += 1 }
                    }
                }
                XCTAssertGreaterThan(colored, 10, name)
            }
            for format in [ResultDocumentFormat.html, .rtf] {
                let data = try format.encode(blocks)
                if let folder = ProcessInfo.processInfo.environment["SIGMATAB_CATEGORY_EXPORT_SAMPLE"] {
                    try data.write(to: URL(fileURLWithPath: folder).appendingPathComponent("\(name).\(format.rawValue)"), options: .atomic)
                }
                let type: NSAttributedString.DocumentType = format == .html ? .html : .rtf
                let text = try NSAttributedString(data: data, options: [.documentType: type], documentAttributes: nil).string
                for table in try XCTUnwrap(run.minitabTables) {
                    XCTAssertTrue(text.contains(try XCTUnwrap(table.title)), name)
                    for row in table.rows { for cell in row where cell != .missing { XCTAssertTrue(text.contains(cell.text), cell.text) } }
                }
            }
        }
    }

    func testGraphPageBreakKeepsEdgeMarksTogether() throws {
        for (mark, expected) in [(698...699, 700), (699...700, 699)] {
            let bitmap = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 9, pixelsHigh: 1399,
                bitsPerSample: 8, samplesPerPixel: 3, hasAlpha: false, isPlanar: false,
                colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
            let pixels = try XCTUnwrap(bitmap.bitmapData)
            memset(pixels, 255, bitmap.bytesPerRow * bitmap.pixelsHigh)
            memset(pixels + mark.lowerBound * bitmap.bytesPerRow, 0, mark.count * bitmap.bytesPerRow)
            let png = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
            let pages = try ResultGraphExport.pages(png).map { try XCTUnwrap(NSBitmapImageRep(data: $0)) }
            XCTAssertEqual(pages.map(\.pixelsHigh), [expected, 1399 - expected])
            let page = try XCTUnwrap(mark.upperBound < expected ? pages.first : pages.last)
            let start = mark.lowerBound < expected ? mark.lowerBound : mark.lowerBound - expected
            guard start >= 0, start + 1 < page.pixelsHigh else { return XCTFail("Mark split across pages") }
            for y in start...start + 1 {
                let color = try XCTUnwrap(page.colorAt(x: 0, y: y)?.usingColorSpace(.deviceRGB))
                XCTAssertLessThan(color.redComponent, 0.01)
            }
        }
    }

    func testTallHeatmapExportsEveryImageSlice() throws {
        _ = NSApplication.shared
        let rows = (1...50).map { "R\($0),Group,\($0)" }.joined(separator: "\n")
        let book = try DelimitedWorkbook.read(Data(("Row,Column,Value\n" + rows).utf8), name: "Data")
        let result = try SessionCommands.execute("HMAP C3;\nSUM;\nRVARIABLE C1;\nCVARIABLE C2.", workbook: book, sheetID: book.sheets[0].id)
        XCTAssertNil(result.issue)
        let run = try XCTUnwrap(result.reports.first)
        let graph = try XCTUnwrap(run.minitabGraphs?.first)
        let whole = try ResultGraphExport.png(graph, showsTitle: false)
        let original = try XCTUnwrap(NSBitmapImageRep(data: whole))
        XCTAssertGreaterThan(original.pixelsHigh, 700)
        let blocks = try ResultDocumentExport.blocks(for: run, source: .current)
        let images = blocks.compactMap { if case .image(let data) = $0 { return data }; return nil }
        XCTAssertGreaterThan(images.count, 1)
        XCTAssertEqual(images.count, (original.pixelsHigh + 699) / 700)
        let slices = try images.map { try XCTUnwrap(NSBitmapImageRep(data: $0)) }
        XCTAssertEqual(slices.reduce(0) { $0 + $1.pixelsHigh }, original.pixelsHigh)
        var start = 0
        for slice in slices {
            XCTAssertLessThanOrEqual(slice.pixelsHigh, 700)
            for y in stride(from: 0, to: slice.pixelsHigh, by: 33) {
                for x in stride(from: 0, to: slice.pixelsWide, by: 37) {
                    XCTAssertEqual(slice.colorAt(x: x, y: y), original.colorAt(x: x, y: start + y))
                }
            }
            start += slice.pixelsHigh
        }
        if let folder = ProcessInfo.processInfo.environment["SIGMATAB_GRAPH_ONLY_EXPORT_SAMPLE"] {
            for format in [ResultDocumentFormat.html, .rtf] {
                try format.encode(blocks).write(to: URL(fileURLWithPath: folder).appendingPathComponent("TALL.\(format.rawValue)"), options: .atomic)
            }
        }
    }

    func testBarAndHeatmapExportVisibleGraphsInBothFormats() throws {
        _ = NSApplication.shared
        let book = try DelimitedWorkbook.read(Data("Product,Person,Profit\nA,X,10\nB,X,20\nA,Y,30\nB,Y,40\n".utf8), name: "Data")
        let commands = [("BAR", "NCHART C1 C2;\nFUNCTION C3;\nSUM;\nOVERLAY;\nCLUSTER C2;\nCATONLY."), ("HEATMAP", "HMAP C3;\nSUM;\nRVARIABLE C1;\nCVARIABLE C2;\nGRADIENT;\nDIVERGING.")]
        for (name, command) in commands {
            let result = try SessionCommands.execute(command, workbook: book, sheetID: book.sheets[0].id)
            XCTAssertNil(result.issue)
            let run = try XCTUnwrap(result.reports.first)
            let blocks = try ResultDocumentExport.blocks(for: run, source: .current)
            let png = try XCTUnwrap(blocks.compactMap { if case .image(let data) = $0 { return data }; return nil }.first)
            let bitmap = try XCTUnwrap(NSBitmapImageRep(data: png))
            var coloured = 0
            for y in stride(from: 0, to: bitmap.pixelsHigh, by: 4) {
                for x in stride(from: 0, to: bitmap.pixelsWide, by: 4) {
                    guard let color = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB) else { continue }
                    if max(color.redComponent, color.greenComponent, color.blueComponent) - min(color.redComponent, color.greenComponent, color.blueComponent) > 0.1 { coloured += 1 }
                }
            }
            XCTAssertGreaterThan(coloured, 40, name)
            if let folder = ProcessInfo.processInfo.environment["SIGMATAB_GRAPH_ONLY_EXPORT_SAMPLE"] {
                try png.write(to: URL(fileURLWithPath: folder).appendingPathComponent("\(name).png"), options: .atomic)
            }
            for format in [ResultDocumentFormat.html, .rtf] {
                let data = try format.encode(blocks)
                if let folder = ProcessInfo.processInfo.environment["SIGMATAB_GRAPH_ONLY_EXPORT_SAMPLE"] {
                    try data.write(to: URL(fileURLWithPath: folder).appendingPathComponent("\(name).\(format.rawValue)"), options: .atomic)
                }
                let type: NSAttributedString.DocumentType = format == .html ? .html : .rtf
                let text = try NSAttributedString(data: data, options: [.documentType: type], documentAttributes: nil).string
                XCTAssertTrue(text.contains(run.title))
                XCTAssertFalse(text.contains("Таблицы результата"))
            }
        }
    }

    func testNormalityNotesUseSavedObservationsInExport() throws {
        _ = NSApplication.shared
        for (command, rows, small, ties) in [
            ("NORMTEST C1.", [1, 2, 4], true, false),
            ("NORMTEST C1;\nKSTEST.", [1, 4, 4], true, true),
            ("NORMTEST C1;\nRJTEST.", [1, 2, 4, 2], false, true),
            ("NORMTEST C1.", [1, 2, 3, 4], false, false)
        ] {
            let csv = "A\n" + rows.map(String.init).joined(separator: "\n")
            let book = try DelimitedWorkbook.read(Data(csv.utf8), name: "Data")
            let result = try SessionCommands.execute(command, workbook: book, sheetID: book.sheets[0].id)
            let saved = try XCTUnwrap(result.reports.first?.minitabTables.flatMap(NormalityTest.read))
            let note = saved.interpretationNote ?? ""
            XCTAssertEqual(note.contains("трёх"), small)
            XCTAssertEqual(note.contains("повторяются"), ties)
            XCTAssertEqual(note.isEmpty, !small && !ties)
            if let folder = ProcessInfo.processInfo.environment["SIGMATAB_NORMTEST_EXPORT_SAMPLE"], small && ties {
                let png = try ResultGraphExport.normality(saved)
                try png.write(to: URL(fileURLWithPath: folder).appendingPathComponent("KS-3.png"), options: .atomic)
            }
        }
    }

    func testNormalityNotesSurvivePlotThinningAndExport() throws {
        _ = NSApplication.shared
        var data = (0..<1250).map { Cell.number(Double($0)) }
        data[1] = data[0] // The second measurement does not appear among the 600 plotted points.
        let column = Column(id: "C1", name: "X", kind: .numeric, values: data + [.missing])
        let sheet = Worksheet(id: 1, name: "Study", rowCount: data.count + 1, columns: [column])
        for method in ["", "RJTEST;\n", "KSTEST;\n"] {
            let result = try SessionCommands.execute("NORMTEST C1;\n\(method)PTILES 25 75.",
                workbook: Workbook(name: "Study", sheets: [sheet]), sheetID: 1)
            XCTAssertNil(result.issue)
            let project = SigmaProject(workbook: result.workbook, runs: result.reports)
            let run = try XCTUnwrap(SigmaProject.decode(project.encode()).runs.first)
            let tables = try XCTUnwrap(run.minitabTables)
            let saved = try XCTUnwrap(NormalityTest.read(tables))
            XCTAssertEqual(Set(saved.plot.points.map(\.value)).count, 600)
            XCTAssertEqual(saved.tables, tables)
            XCTAssertTrue(saved.interpretationNote?.contains("повторяются") == true)
            XCTAssertEqual(saved.references.count, 2)
            let blocks = try ResultDocumentExport.blocks(for: run, source: .current)
            let html = try XCTUnwrap(String(data: ResultDocumentFormat.html.encode(blocks), encoding: .utf8))
            XCTAssertTrue(html.contains("Различных значений"))
            if saved.method == .ryanJoiner, let folder = ProcessInfo.processInfo.environment["SIGMATAB_NORMTEST_EXPORT_SAMPLE"] {
                let png = try XCTUnwrap(blocks.compactMap { if case .image(let data) = $0 { return data }; return nil }.first)
                try png.write(to: URL(fileURLWithPath: folder).appendingPathComponent("RJ-ties-1250.png"), options: .atomic)
            }
            guard tables.count == 4, let summary = tables.last else { return XCTFail("Missing tie information") }
            XCTAssertEqual(summary.rows, [[.number(1249)]])
            let old = Array(tables.dropLast())
            XCTAssertEqual(NormalityTest.read(old)?.tables, old)
            XCTAssertNil(NormalityTest.read(old)?.interpretationNote)
            XCTAssertNil(NormalityTest.read(tables + [summary]))
            for invalid in [599, 1249.5, 1250] {
                XCTAssertNil(NormalityTest.read(old + [.init(section: summary.section, title: summary.title,
                    headers: summary.headers, rows: [[.number(invalid)]])]))
            }
        }
    }

    func testLargeRyanJoinerKeepsCraftLabelInMPXAndHTML() throws {
        _ = NSApplication.shared
        let n = 1001
        let values = (1...n).map { Cell.number(Statistics.normalQuantile((Double($0) - 0.375) / (Double(n) + 0.25))) }
        let sheet = Worksheet(id: 1, name: "Study", rowCount: n, columns: [
            Column(id: "C1", name: "X", kind: .numeric, values: values)
        ])
        let result = try SessionCommands.execute("NORMTEST C1;\nRJTEST.", workbook: Workbook(name: "Study", sheets: [sheet]), sheetID: 1)
        XCTAssertNil(result.issue)
        let project = SigmaProject(workbook: result.workbook, runs: result.reports)
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".MPX")
        defer { try? FileManager.default.removeItem(at: file) }
        try MinitabProjectWriting.encode(project).write(to: file)
        let saved = try XCTUnwrap(WorkbookReading.openProject(file).runs.first)
        let normality = try XCTUnwrap(saved.minitabTables.flatMap(NormalityTest.read))
        XCTAssertTrue(normality.usesCraftThresholds)
        let blocks = try ResultDocumentExport.blocks(for: saved, source: .current)
        let html = try XCTUnwrap(String(data: ResultDocumentFormat.html.encode(blocks), encoding: .utf8))
        XCTAssertTrue(html.contains("RJ · пороги Craft 1"))
        let png = try XCTUnwrap(blocks.compactMap { if case .image(let data) = $0 { return data }; return nil }.first)
        if let folder = ProcessInfo.processInfo.environment["SIGMATAB_NORMTEST_EXPORT_SAMPLE"] {
            try png.write(to: URL(fileURLWithPath: folder).appendingPathComponent("RJ-1001.png"), options: .atomic)
        }
    }

    func testNormalityExportsGraphAndPercentileTablesInBothFormats() throws {
        _ = NSApplication.shared
        let book = try DelimitedWorkbook.read(Data("A\n1\n2\n3\n4\n6\n7\n9\n".utf8), name: "Data")
        let result = try SessionCommands.execute("NORMTEST C1;\nTITLE \"Graph\";\nPTILES 25 50 75;\nDVALUE.", workbook: book, sheetID: book.sheets[0].id)
        XCTAssertNil(result.issue)
        let run = try XCTUnwrap(result.reports.first)
        let blocks = try ResultDocumentExport.blocks(for: run, source: .current)
        let png = try XCTUnwrap(blocks.compactMap { if case .image(let data) = $0 { return data }; return nil }.first)
        if let folder = ProcessInfo.processInfo.environment["SIGMATAB_NORMTEST_EXPORT_SAMPLE"] {
            try png.write(to: URL(fileURLWithPath: folder).appendingPathComponent("график.png"), options: .atomic)
        }
        let bitmap = try XCTUnwrap(NSBitmapImageRep(data: png))
        var blue = 0
        for y in stride(from: 0, to: bitmap.pixelsHigh, by: 2) {
            for x in stride(from: 0, to: bitmap.pixelsWide, by: 2) {
                guard let color = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB) else { continue }
                if color.blueComponent > 0.6 && color.blueComponent > color.redComponent * 1.4 { blue += 1 }
            }
        }
        XCTAssertGreaterThan(blue, 10)
        for format in [ResultDocumentFormat.html, .rtf] {
            let data = try format.encode(blocks)
            if let folder = ProcessInfo.processInfo.environment["SIGMATAB_NORMTEST_EXPORT_SAMPLE"] {
                try data.write(to: URL(fileURLWithPath: folder).appendingPathComponent("NORMTEST.\(format.rawValue)"), options: .atomic)
            }
            let type: NSAttributedString.DocumentType = format == .html ? .html : .rtf
            let text = try NSAttributedString(data: data, options: [.documentType: type], documentAttributes: nil).string
            XCTAssertTrue(text.contains("Сводка проверки нормальности"))
            XCTAssertTrue(text.contains("Процентили нормального вероятностного графика"))
            XCTAssertFalse(text.contains("Точки нормального вероятностного графика"))
        }
        var project = SigmaProject(workbook: result.workbook, runs: result.reports)
        project.sessionHistory = result.history
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".MPX")
        defer { try? FileManager.default.removeItem(at: url) }
        try MinitabProjectWriting.encode(project).write(to: url)
        let restored = try XCTUnwrap(WorkbookReading.openProject(url).runs.first)
        let restoredBlocks = try ResultDocumentExport.blocks(for: restored, source: .current)
        XCTAssertEqual(restoredBlocks.filter { if case .image = $0 { return true }; return false }.count, 1)
        let restoredHTML = try XCTUnwrap(String(data: ResultDocumentFormat.html.encode(restoredBlocks), encoding: .utf8))
        XCTAssertTrue(restoredHTML.contains("Процентили нормального вероятностного графика"))
        let html = try XCTUnwrap(String(data: ResultDocumentFormat.html.encode(blocks), encoding: .utf8))
        XCTAssertLessThan(try XCTUnwrap(html.range(of: "<img")?.lowerBound), try XCTUnwrap(html.range(of: "Сводка проверки нормальности")?.lowerBound))
    }

    func testTTestPlotPrintsDistinctEstimatesAndLimitsAfterReopening() throws {
        _ = NSApplication.shared
        let c = 0x1p50
        let values = [0.0, 1, 2, 3].map { Cell.number(c + $0) }
        let book = Workbook(name: "Study", sheets: [Worksheet(id: 1, name: "Shift", rowCount: 4,
            columns: [Column(id: "C1", name: "X", kind: .numeric, values: values)])])
        for (kind, alt) in [("GHISTOGRAM", 0), ("GINDPLOT", -1), ("GBOXPLOT", 1)] {
            let output = try SessionCommands.execute("ONET C1;\nTEST \(c);\nALTERNATIVE \(alt);\n\(kind).",
                                                     workbook: book, sheetID: 1)
            let saved = try SigmaProject.decode(SigmaProject(workbook: output.workbook, runs: output.reports).encode())
            let plots = try XCTUnwrap(saved.runs.first?.tTestPlots)
            let sample = try XCTUnwrap(plots.samples.first)
            let pdf = try WorkspacePrinting.report(TTestPlotsView(plots: plots, accent: .blue))
            let text = try XCTUnwrap(pdf.string).filter { !$0.isWhitespace }
            let mean = AnalysisMetric("Оценка", sample.mean).reportText
            let reference = AnalysisMetric("Оценка", c).reportText
            if kind == "GHISTOGRAM" {
                XCTAssertFalse(text.contains("…"), text)
                XCTAssertFalse(pdf.findString(String(Int(c + 3)), withOptions: []).isEmpty, text)
            }
            XCTAssertTrue(text.contains("Среднее" + mean.filter { !$0.isWhitespace }), text)
            XCTAssertTrue(text.contains("ЗначениеприH₀" + reference.filter { !$0.isWhitespace }), text)
            for limit in [sample.lower, sample.upper].compactMap({ $0 }) {
                XCTAssertTrue(text.contains(AnalysisMetric("Оценка", limit).reportText.filter { !$0.isWhitespace }), text)
            }
        }
    }

    func testTTestPlotsKeepExtremeReferenceAndDataAfterReopening() throws {
        _ = NSApplication.shared
        let u = 0x1p1020
        let column = Column(id: "C1", name: "X", kind: .numeric, values: [4.0, 4, 4, 12].map { .number($0 * u) })
        let sheet = Worksheet(id: 1, name: "Wide", rowCount: 4, columns: [column])
        let book = Workbook(name: sheet.name, sheets: [sheet])
        for command in ["ONET C1", "ONEZ C1;\nSIGMA \(4*u)"] {
            let text = command + ";\nTEST \(-10*u);\nGHISTOGRAM;\nGINDPLOT;\nGBOXPLOT."
            let result = try SessionCommands.execute(text, workbook: book, sheetID: 1)
            XCTAssertNil(result.issue)
            guard result.issue == nil else { continue }
            let project = SigmaProject(workbook: result.workbook, runs: result.reports)
            let saved = try SigmaProject.decode(project.encode())
            XCTAssertEqual(saved, project)
            let plots = try XCTUnwrap(saved.runs.first?.tTestPlots)
            XCTAssertEqual(plots.reference, -10*u)
            XCTAssertEqual(plots.samples.first?.mean, 6*u)
            let png = try ResultGraphExport.tTest(plots)
            if let folder = ProcessInfo.processInfo.environment["SIGMATAB_TTEST_EXPORT_SAMPLE"] {
                try png.write(to: URL(fileURLWithPath: folder).appendingPathComponent(String(command.prefix(4)) + ".png"))
            }
            let bitmap = try XCTUnwrap(NSBitmapImageRep(data: png))
            var orange = 0
            for y in stride(from: 0, to: bitmap.pixelsHigh, by: 2) {
                for x in stride(from: 0, to: bitmap.pixelsWide, by: 2) {
                    guard let c = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB) else { continue }
                    if c.redComponent > 0.8 && c.greenComponent < 0.8 && c.blueComponent < 0.35 { orange += 1 }
                }
            }
            XCTAssertGreaterThan(orange, 50)
        }
    }

    func testTTestExportsGraphsTablesAndMetricsInOrder() throws {
        _ = NSApplication.shared
        let book = try DelimitedWorkbook.read(Data("A\n10\n12\n13\n15\n18\n20\n".utf8), name: "Data")
        let result = try SessionCommands.execute("ONET C1;\nTEST 10;\nGHISTOGRAM;\nGINDPLOT;\nGBOXPLOT.", workbook: book, sheetID: book.sheets[0].id)
        XCTAssertNil(result.issue)
        let run = try XCTUnwrap(result.reports.first)
        let blocks = try ResultDocumentExport.blocks(for: run, source: .current)
        for format in [ResultDocumentFormat.html, .rtf] {
            let data = try format.encode(blocks)
            if let folder = ProcessInfo.processInfo.environment["SIGMATAB_TTEST_EXPORT_SAMPLE"] {
                try data.write(to: URL(fileURLWithPath: folder).appendingPathComponent("TTEST.\(format.rawValue)"), options: .atomic)
            }
            let type: NSAttributedString.DocumentType = format == .html ? .html : .rtf
            let text = try NSAttributedString(data: data, options: [.documentType: type], documentAttributes: nil).string
            XCTAssertTrue(text.contains("Описательная статистика"))
            for metric in run.metrics { XCTAssertTrue(text.contains(metric.name), metric.name) }
        }
        let png = try XCTUnwrap(blocks.compactMap { block -> Data? in
            if case .image(let data) = block { return data }; return nil
        }.first)
        let bitmap = try XCTUnwrap(NSBitmapImageRep(data: png))
        var blue = 0
        for y in stride(from: 0, to: bitmap.pixelsHigh, by: 3) {
            for x in stride(from: 0, to: bitmap.pixelsWide, by: 3) {
                guard let color = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB) else { continue }
                if color.blueComponent > 0.6 && color.blueComponent > color.redComponent * 1.4 { blue += 1 }
            }
        }
        XCTAssertGreaterThan(blue, 50, "The rendered graph must contain visible data")
        var project = SigmaProject(workbook: result.workbook, runs: result.reports)
        project.sessionHistory = result.history
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".MPX")
        defer { try? FileManager.default.removeItem(at: url) }
        try MinitabProjectWriting.encode(project).write(to: url)
        let restored = try XCTUnwrap(WorkbookReading.openProject(url).runs.first)
        let restoredBlocks = try ResultDocumentExport.blocks(for: restored, source: .current)
        XCTAssertEqual(restoredBlocks.filter { if case .image = $0 { return true }; return false }.count, 1)
        let restoredText = try NSAttributedString(data: ResultDocumentFormat.html.encode(restoredBlocks),
            options: [.documentType: NSAttributedString.DocumentType.html], documentAttributes: nil).string
        for metric in run.metrics { XCTAssertTrue(restoredText.contains(metric.name), metric.name) }
        let html = try XCTUnwrap(String(data: ResultDocumentFormat.html.encode(blocks), encoding: .utf8))
        XCTAssertTrue(html.contains("data:image/png;base64,"))
        XCTAssertLessThan(try XCTUnwrap(html.range(of: "<img")?.lowerBound), try XCTUnwrap(html.range(of: "Описательная статистика")?.lowerBound))
        XCTAssertLessThan(try XCTUnwrap(html.range(of: "Описательная статистика")?.lowerBound), try XCTUnwrap(html.range(of: "Статистика t")?.lowerBound))
    }

    func testStemExportsLongLeavesWithoutLosingDigits() throws {
        _ = NSApplication.shared
        let book = try DelimitedWorkbook.read(Data(("A\n" + Array(repeating: "1", count: 200).joined(separator: "\n")).utf8), name: "Data")
        let result = try SessionCommands.execute("STEM-AND-LEAF C1.", workbook: book, sheetID: book.sheets[0].id)
        XCTAssertNil(result.issue)
        let blocks = try ResultDocumentExport.blocks(for: XCTUnwrap(result.reports.first), source: .current)
        for format in [ResultDocumentFormat.html, .rtf] {
            let data = try format.encode(blocks)
            if let folder = ProcessInfo.processInfo.environment["SIGMATAB_STEM_EXPORT_SAMPLE"] {
                try data.write(to: URL(fileURLWithPath: folder).appendingPathComponent("STEM-LONG.\(format.rawValue)"), options: .atomic)
            }
            let type: NSAttributedString.DocumentType = format == .html ? .html : .rtf
            let text = try NSAttributedString(data: data, options: [.documentType: type], documentAttributes: nil).string
            XCTAssertTrue(text.replacingOccurrences(of: "\u{200B}", with: "").contains(String(repeating: "0", count: 200)))
        }
    }

    func testStemExportsEveryGroupAndTrimmedValuesInBothFormats() throws {
        _ = NSApplication.shared
        let book = try DelimitedWorkbook.read(Data("A,B,Group\n-100,1,1\n-9,4,1\n-6,8,2\n-4,9,2\n-2,10,1\n0,11,1\n3,12,2\n7,13,2\n100,14,1\n".utf8), name: "Data")
        for (name, command) in [("GROUPS", "STEM-AND-LEAF C1-C2;\nBY C3;\nINCREMENT 5."), ("TRIM", "STEM-AND-LEAF C1;\nTRIM;\nINCREMENT 5.")] {
            let result = try SessionCommands.execute(command, workbook: book, sheetID: book.sheets[0].id)
            XCTAssertNil(result.issue)
            let run = try XCTUnwrap(result.reports.first)
            let blocks = try ResultDocumentExport.blocks(for: run, source: .current)
            for format in [ResultDocumentFormat.html, .rtf] {
                let data = try format.encode(blocks)
                if let folder = ProcessInfo.processInfo.environment["SIGMATAB_STEM_EXPORT_SAMPLE"] {
                    try data.write(to: URL(fileURLWithPath: folder).appendingPathComponent("STEM-\(name).\(format.rawValue)"), options: .atomic)
                }
                let type: NSAttributedString.DocumentType = format == .html ? .html : .rtf
                let text = try NSAttributedString(data: data, options: [.documentType: type], documentAttributes: nil).string
                for table in try XCTUnwrap(run.minitabTables) {
                    XCTAssertTrue(text.contains(try XCTUnwrap(table.section)))
                    XCTAssertTrue(text.contains(try XCTUnwrap(table.title)))
                    for row in table.rows { for cell in row where cell != .missing { XCTAssertTrue(text.contains(cell.text), cell.text) } }
                }
                if name == "TRIM" { XCTAssertTrue(text.contains("LO")); XCTAssertTrue(text.contains("HI")) }
            }
        }
    }

    func testCorrelationExportsEveryGraphPageAndTables() throws {
        _ = NSApplication.shared
        let book = try DelimitedWorkbook.read(Data("A,B,C,D,E\n1,2,3,4,5\n2,4,6,7,8\n3,5,8,9,11\n4,7,9,12,13\n".utf8), name: "Data")
        let result = try SessionCommands.execute("CORRELATION C1-C5;\nTPCORRELATION.", workbook: book, sheetID: book.sheets[0].id)
        XCTAssertNil(result.issue)
        let blocks = try ResultDocumentExport.blocks(for: XCTUnwrap(result.reports.first), source: .current)
        let images = blocks.compactMap { block -> Data? in
            if case .image(let data) = block { return data }
            return nil
        }
        let image = try XCTUnwrap(NSBitmapImageRep(data: XCTUnwrap(images.first)))
        var bluePixels = 0
        for y in stride(from: 70, to: image.pixelsHigh, by: 2) {
            for x in stride(from: 0, to: image.pixelsWide, by: 2) {
                guard let color = image.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB) else { continue }
                if color.blueComponent > 0.6 && color.blueComponent > color.redComponent * 1.4 { bluePixels += 1 }
            }
        }
        XCTAssertGreaterThan(bluePixels, 10, "The exported plot must contain visible points")
        let html = try ResultDocumentFormat.html.encode(blocks)
        let rtf = try ResultDocumentFormat.rtf.encode(blocks)
        if let folder = ProcessInfo.processInfo.environment["SIGMATAB_CORRELATION_EXPORT_SAMPLE"] {
            try html.write(to: URL(fileURLWithPath: folder).appendingPathComponent("CORRELATION.html"), options: .atomic)
            try rtf.write(to: URL(fileURLWithPath: folder).appendingPathComponent("CORRELATION.rtf"), options: .atomic)
        }
        let source = try XCTUnwrap(String(data: html, encoding: .utf8))
        XCTAssertEqual(source.components(separatedBy: "<img").count - 1, 4)
        XCTAssertTrue(source.contains("Попарные корреляции"))
        XCTAssertTrue(source.contains("Матрица корреляций"))
        XCTAssertEqual(try XCTUnwrap(String(data: rtf, encoding: .ascii)).components(separatedBy: "\\pngblip").count - 1, 4)
    }

    func testCovarianceKeepsRealMissingValuesAndHidesUpperTriangle() throws {
        _ = NSApplication.shared
        let book = try DelimitedWorkbook.read(Data("A,B,C\n1000000000001,2,*\n1000000000002,4,9\n1000000000003,*,7\n*,8,*\n".utf8), name: "Data")
        let result = try SessionCommands.execute("COVARIANCE C1-C3.", workbook: book, sheetID: book.sheets[0].id)
        XCTAssertNil(result.issue)
        let blocks = try ResultDocumentExport.blocks(for: XCTUnwrap(result.reports.first), source: .current)
        let htmlData = try ResultDocumentFormat.html.encode(blocks)
        let rtfData = try ResultDocumentFormat.rtf.encode(blocks)
        if let folder = ProcessInfo.processInfo.environment["SIGMATAB_COVARIANCE_EXPORT_SAMPLE"] {
            try htmlData.write(to: URL(fileURLWithPath: folder).appendingPathComponent("COVARIANCE.html"), options: .atomic)
            try rtfData.write(to: URL(fileURLWithPath: folder).appendingPathComponent("COVARIANCE.rtf"), options: .atomic)
        }
        let html = try XCTUnwrap(String(data: htmlData, encoding: .utf8))
        XCTAssertEqual(html.components(separatedBy: ">—</td>").count - 1, 1)
        XCTAssertEqual(html.components(separatedBy: "></td>").count - 1, 3)
        XCTAssertFalse(html.contains("Таблицы результата"))
        for (data, type) in [(htmlData, NSAttributedString.DocumentType.html), (rtfData, .rtf)] {
            let text = try NSAttributedString(data: data, options: [.documentType: type], documentAttributes: nil).string
            XCTAssertTrue(text.contains("Ковариация"))
            XCTAssertTrue(text.contains("—"))
            XCTAssertTrue(text.contains("−1") || text.contains("-1"))
        }
    }

    func testPrintExportsAllRowsAndUsesDisplayedMissingMarker() throws {
        _ = NSApplication.shared
        let data = "A,B\n" + (1...105).map { "\($0)," + ($0 == 2 ? "*" : "\($0 * 2)") }.joined(separator: "\n")
        let book = try DelimitedWorkbook.read(Data(data.utf8), name: "Data")
        let result = try SessionCommands.execute("PRINT C1 C2.", workbook: book, sheetID: book.sheets[0].id)
        XCTAssertNil(result.issue)
        let run = try XCTUnwrap(result.reports.first)
        let blocks = try ResultDocumentExport.blocks(for: run, source: .current)
        for format in [ResultDocumentFormat.html, .rtf] {
            let type: NSAttributedString.DocumentType = format == .html ? .html : .rtf
            let data = try format.encode(blocks)
            if let folder = ProcessInfo.processInfo.environment["SIGMATAB_PRINT_EXPORT_SAMPLE"] {
                try data.write(to: URL(fileURLWithPath: folder).appendingPathComponent("PRINT.\(format.rawValue)"), options: .atomic)
            }
            let text = try NSAttributedString(data: data, options: [.documentType: type], documentAttributes: nil).string
            XCTAssertTrue(text.contains("105"))
            XCTAssertTrue(text.contains("210"))
            XCTAssertTrue(text.contains("*"))
            XCTAssertFalse(text.contains("—"))
            XCTAssertFalse(text.contains("Таблицы результата"))
        }
    }

    func testTwoVariancesExportsGraphsAndTablesInHTMLAndRTF() throws {
        _ = NSApplication.shared
        guard let folder = ProcessInfo.processInfo.environment["MINITAB_TWO_VARIANCES_SAMPLES"] else {
            throw XCTSkip("MINITAB_TWO_VARIANCES_SAMPLES is not set")
        }
        let book = try WorkbookReading.read(URL(fileURLWithPath: folder).appendingPathComponent("HospitalComparison.MWX"))
        let commands = ["TWOVARIANCES 'Rating' 'Hospital';\nSTACKED;\nSTDEV.",
                        "TWOVARIANCES 'Rating' 'Hospital';\nSTACKED;\nSTDEV;\nGINTERVAL;\nGHISTOGRAM;\nGINDPLOT."]
        for command in commands {
            let output = try SessionCommands.execute(command, workbook: book, sheetID: book.sheets[0].id)
            XCTAssertNil(output.issue)
            let run = try XCTUnwrap(output.reports.first)
            let project = SigmaProject(workbook: output.workbook, runs: [run])
            let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
            defer { try? FileManager.default.removeItem(at: file) }
            try MinitabProjectWriting.encode(project).write(to: file)
            let restored = try XCTUnwrap(WorkbookReading.openProject(file).runs.first)
            for saved in [run, restored] {
                let blocks = try ResultDocumentExport.blocks(for: saved, source: .changed)
                if command.contains("GINTERVAL") {
                    XCTAssertEqual(blocks.filter { if case .image = $0 { true } else { false } }.count, 4)
                }
                for format in [ResultDocumentFormat.html, .rtf] {
                    let data = try format.encode(blocks)
                    let type: NSAttributedString.DocumentType = format == .html ? .html : .rtf
                    let text = try NSAttributedString(data: data, options: [.documentType: type], documentAttributes: nil).string
                    XCTAssertTrue(text.contains("Данные изменились после этого расчёта"))
                    for table in (run.minitabTables ?? []).filter({ !TwoVarianceSummary.isPlotTable($0) }) {
                        XCTAssertTrue(text.contains(try XCTUnwrap(table.title)))
                        for row in table.rows { for cell in row where cell != .missing { XCTAssertTrue(text.contains(cell.text), cell.text) } }
                    }
                    if let summary = run.twoVarianceSummary {
                        for row in summary.ratios + summary.samples {
                            XCTAssertTrue(text.contains(row.label))
                            XCTAssertTrue(text.contains(Cell.number(row.estimate).text))
                        }
                    }
                    if let directory = ProcessInfo.processInfo.environment["SIGMATAB_TWOV_EXPORT_SAMPLE"], command.contains("GINTERVAL") {
                        try data.write(to: URL(fileURLWithPath: directory).appendingPathComponent("TWOV.\(format.rawValue)"))
                    }
                }
            }
        }
    }

    func testOneVarianceExportsTablesAndParametersInHTMLAndRTF() throws {
        _ = NSApplication.shared
        guard let folder = ProcessInfo.processInfo.environment["MINITAB_ONE_VARIANCE_SAMPLES"] else {
            throw XCTSkip("MINITAB_ONE_VARIANCE_SAMPLES is not set")
        }
        let book = try WorkbookReading.read(URL(fileURLWithPath: folder).appendingPathComponent("BeamLength.MWX"))
        for command in ["ONEV 'Length';\nSTDEV;\nSTEST 1.", "ONEV 50 0.9;\nSTDEV;\nVTEST 1;\nALTERNATIVE 1.", "ONEV 'Length'."] {
            let output = try SessionCommands.execute(command, workbook: book, sheetID: book.sheets[0].id)
            XCTAssertNil(output.issue)
            let run = try XCTUnwrap(output.reports.first)
            let project = SigmaProject(workbook: output.workbook, runs: [run])
            let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
            defer { try? FileManager.default.removeItem(at: file) }
            try MinitabProjectWriting.encode(project).write(to: file)
            let restored = try XCTUnwrap(WorkbookReading.openProject(file).runs.first)
            for saved in [run, restored] {
                let blocks = try ResultDocumentExport.blocks(for: saved, source: .changed)
                for format in [ResultDocumentFormat.html, .rtf] {
                    let data = try format.encode(blocks)
                    let type: NSAttributedString.DocumentType = format == .html ? .html : .rtf
                    let text = try NSAttributedString(data: data, options: [.documentType: type], documentAttributes: nil).string
                    XCTAssertTrue(text.contains("Данные изменились после этого расчёта"))
                    XCTAssertFalse(text.contains("Таблицы результата"))
                    for parameter in run.parameters { XCTAssertTrue(text.contains(parameter), parameter) }
                    for table in try XCTUnwrap(run.minitabTables) {
                        XCTAssertTrue(text.contains(try XCTUnwrap(table.title)))
                        for row in table.rows { for cell in row where cell != .missing { XCTAssertTrue(text.contains(cell.text), cell.text) } }
                    }
                    if let directory = ProcessInfo.processInfo.environment["SIGMATAB_ONEV_EXPORT_SAMPLE"], command.contains("STEST") {
                        try data.write(to: URL(fileURLWithPath: directory).appendingPathComponent("ONEV.\(format.rawValue)"))
                    }
                }
            }
        }
    }

    func testShiftedIntervalsAndThresholdProbabilitiesSurviveDocumentExport() throws {
        _ = NSApplication.shared
        let book = Workbook(name: "Tests", sheets: [Worksheet(id: 1, name: "W", rowCount: 4, columns: [])])
        let columns = """
            SET C1
            -1 * 0 1
            END
            SET C2
            -1.6858544608470492 4 -1.6858544608470492 -1.6858544608470492
            END
            SET C3
            -1.685854460847049 4 -1.685854460847049 -1.685854460847049
            END

            """
        let exact = FloatingPointFormatStyle<Double>.number.precision(.significantDigits(1...17))
        let alpha = 0.05
        let commands = [
            ("ONET 4 1099511627777.5 1;\nTEST 1099511627776.",
             [1099511627775.9088, 1099511627777.5, 1099511627779.0913].map { $0.formatted(exact) }),
            (columns + "PAIR C1 C2;\nTEST 0;\nALTERNATIVE 1.", [alpha.nextDown.formatted(exact)]),
            (columns + "PAIR C1 C3;\nTEST 0;\nALTERNATIVE 1.", [alpha.nextUp.formatted(exact)]),
            ("PTWO 1 1 39 1;\nSPVALUE C1;\nSFISHER C2.", [Double.leastNonzeroMagnitude.formatted(exact.notation(.scientific))])
        ]
        for (command, labels) in commands {
            let output = try SessionCommands.execute(command, workbook: book, sheetID: 1)
            XCTAssertNil(output.issue)
            let project = SigmaProject(workbook: output.workbook, runs: output.reports)
            let run = try XCTUnwrap(SigmaProject.decode(project.encode()).runs.first)
            let plain = try ResultOutputExport.plainText(run)
            for label in labels { XCTAssertTrue(plain.contains(label), label) }
            let blocks = try ResultDocumentExport.blocks(for: run, source: .current)
            for format in [ResultDocumentFormat.html, .rtf] {
                let data = try format.encode(blocks)
                let type: NSAttributedString.DocumentType = format == .html ? .html : .rtf
                let text = try NSAttributedString(data: data, options: [.documentType: type], documentAttributes: nil).string
                for label in labels { XCTAssertTrue(text.contains(label), label) }
            }
        }
    }

    func testTwoProportionsExportsTablesAndParametersInHTMLAndRTF() throws {
        _ = NSApplication.shared
        let book = try DelimitedWorkbook.read(Data("A,B\nFail,Pass\nPass,Fail\nPass,Fail\n".utf8), name: "Proportions")
        for command in ["PTWO 802 725 712 573.", "PTWO C1 C2;\nALTERNATIVE -1;\nPOOLED.", "PTWO 20 3 25 9;\nTEST 0.1."] {
            let result = try SessionCommands.execute(command, workbook: book, sheetID: 0)
            XCTAssertNil(result.issue)
            let run = try XCTUnwrap(result.reports.first)
            let project = SigmaProject(workbook: result.workbook, runs: [run])
            let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
            defer { try? FileManager.default.removeItem(at: file) }
            try MinitabProjectWriting.encode(project).write(to: file)
            let restored = try XCTUnwrap(WorkbookReading.openProject(file).runs.first)
            for saved in [run, restored] {
                let blocks = try ResultDocumentExport.blocks(for: saved, source: .changed)
                for format in [ResultDocumentFormat.html, .rtf] {
                    let data = try format.encode(blocks)
                    let type: NSAttributedString.DocumentType = format == .html ? .html : .rtf
                    let text = try NSAttributedString(data: data, options: [.documentType: type], documentAttributes: nil).string
                    XCTAssertTrue(text.contains("Данные изменились после этого расчёта"))
                    XCTAssertFalse(text.contains("Таблицы результата"))
                    for parameter in run.parameters { XCTAssertTrue(text.contains(parameter), parameter) }
                    for table in try XCTUnwrap(run.minitabTables) {
                        XCTAssertTrue(text.contains(try XCTUnwrap(table.title)))
                        for row in table.rows { for cell in row where cell != .missing { XCTAssertTrue(text.contains(cell.text), cell.text) } }
                    }
                    if let directory = ProcessInfo.processInfo.environment["SIGMATAB_PTWO_EXPORT_SAMPLE"], command.contains("802") {
                        try data.write(to: URL(fileURLWithPath: directory).appendingPathComponent("PTWO.\(format.rawValue)"))
                    }
                }
            }
        }
    }

    func testOneProportionExportsTablesAndParametersInHTMLAndRTF() throws {
        _ = NSApplication.shared
        let book = try DelimitedWorkbook.read(Data("A,B\nFail,Pass\nPass,Fail\nPass,Fail\n".utf8), name: "Proportions")
        for command in ["PONE 1000 87;\nTEST 0.065.", "PONE C1 C2;\nEVENT \"Fail\";\nTEST 0.5;\nALTERNATIVE -1.", "PONE 10 0;\nCPEARSON."] {
            let result = try SessionCommands.execute(command, workbook: book, sheetID: 0)
            XCTAssertNil(result.issue)
            let run = try XCTUnwrap(result.reports.first)
            let project = SigmaProject(workbook: result.workbook, runs: [run])
            let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
            defer { try? FileManager.default.removeItem(at: file) }
            try MinitabProjectWriting.encode(project).write(to: file)
            let restored = try XCTUnwrap(WorkbookReading.openProject(file).runs.first)
            for saved in [run, restored] {
                let blocks = try ResultDocumentExport.blocks(for: saved, source: .changed)
                for format in [ResultDocumentFormat.html, .rtf] {
                    let data = try format.encode(blocks)
                    let type: NSAttributedString.DocumentType = format == .html ? .html : .rtf
                    let text = try NSAttributedString(data: data, options: [.documentType: type], documentAttributes: nil).string
                    XCTAssertTrue(text.contains("Данные изменились после этого расчёта"))
                    XCTAssertFalse(text.contains("Таблицы результата"))
                    for parameter in run.parameters { XCTAssertTrue(text.contains(parameter), parameter) }
                    for table in try XCTUnwrap(run.minitabTables) {
                        XCTAssertTrue(text.contains(try XCTUnwrap(table.title)))
                        for row in table.rows { for cell in row where cell != .missing { XCTAssertTrue(text.contains(cell.text), cell.text) } }
                    }
                    if let directory = ProcessInfo.processInfo.environment["SIGMATAB_PONE_EXPORT_SAMPLE"], command.contains("1000") {
                        try data.write(to: URL(fileURLWithPath: directory).appendingPathComponent("PONE.\(format.rawValue)"))
                    }
                }
            }
        }
    }

    func testTallyExportsBothTablesAndMissingCounts() throws {
        _ = NSApplication.shared
        let book = try DelimitedWorkbook.read(Data("Value,Group\n1,A\n2,B\n1,A\n1,\n3,B\n3,A\n1,B\n1,A\n3,B\n3,A\n".utf8), name: "Tally")
        let result = try SessionCommands.execute("TALLY C1-C2;\nALL.", workbook: book, sheetID: book.sheets[0].id)
        XCTAssertNil(result.issue)
        let run = try XCTUnwrap(result.reports.first)
        let blocks = try ResultDocumentExport.blocks(for: run, source: .current)
        for format in [ResultDocumentFormat.html, .rtf] {
            let type: NSAttributedString.DocumentType = format == .html ? .html : .rtf
            let data = try format.encode(blocks)
            if let folder = ProcessInfo.processInfo.environment["SIGMATAB_TALLY_EXPORT_SAMPLE"] {
                try data.write(to: URL(fileURLWithPath: folder).appendingPathComponent("TALLY.\(format.rawValue)"), options: .atomic)
            }
            let text = try NSAttributedString(data: data, options: [.documentType: type], documentAttributes: nil).string
            for table in try XCTUnwrap(run.minitabTables) {
                if let title = table.title { XCTAssertTrue(text.contains(title), title) }
                for row in table.rows { for cell in row { XCTAssertTrue(text.contains(cell.text), cell.text) } }
            }
            XCTAssertTrue(text.contains("N*="))
        }
    }

    func testHotelSurveyResultExportsToBothFormats() throws {
        _ = NSApplication.shared
        guard let folder = ProcessInfo.processInfo.environment["MINITAB_EXERCISES"] else { throw XCTSkip("MINITAB_EXERCISES is not set") }
        let workbook = try WorkbookReading.read(URL(fileURLWithPath: folder).appendingPathComponent("Hotel Survey.mwx"))
        let result = try SessionCommands.execute("XTABS C1 C2;\nCOUNTS;\nCHISQUARE.", workbook: workbook,
                                                 sheetID: try XCTUnwrap(workbook.sheets.first).id)
        XCTAssertNil(result.issue)
        let run = try XCTUnwrap(result.reports.first)
        let blocks = try ResultDocumentExport.blocks(for: run, source: .current)
        for format in [ResultDocumentFormat.html, .rtf] {
            let data = try format.encode(blocks)
            if let directory = ProcessInfo.processInfo.environment["SIGMATAB_XTABS_EXPORT_SAMPLE"] {
                try data.write(to: URL(fileURLWithPath: directory).appendingPathComponent("XTABS.\(format.rawValue)"), options: .atomic)
            }
            let type: NSAttributedString.DocumentType = format == .html ? .html : .rtf
            let text = try NSAttributedString(data: data, options: [.documentType: type], documentAttributes: nil).string
            for table in try XCTUnwrap(run.minitabTables) {
                if let title = table.title { XCTAssertTrue(text.contains(title), title) }
                for row in table.rows { for cell in row { XCTAssertTrue(text.contains(cell.text), cell.text) } }
            }
            XCTAssertTrue(text.contains("1831"))
        }
    }

    func testCrossTabExportsAllSectionsInHTMLAndRTF() throws {
        _ = NSApplication.shared
        let book = try DelimitedWorkbook.read(Data("Группа,Ответ\nA,X\nA,Y\nA,X\nB,Y\nB,Y\nB,X\n".utf8), name: "Пример")
        let result = try SessionCommands.execute("XTABS C1 C2;\nCOUNTS;\nROWPERCENTS;\nCHISQUARE.", workbook: book,
                                                 sheetID: book.sheets[0].id)
        XCTAssertNil(result.issue)
        let run = try XCTUnwrap(result.reports.first)
        let blocks = try ResultDocumentExport.blocks(for: run, source: .current)
        for format in [ResultDocumentFormat.html, .rtf] {
            let type: NSAttributedString.DocumentType = format == .html ? .html : .rtf
            let text = try NSAttributedString(data: format.encode(blocks), options: [.documentType: type], documentAttributes: nil).string
            for table in try XCTUnwrap(run.minitabTables) {
                if let title = table.title { XCTAssertTrue(text.contains(title), title) }
                for row in table.rows { for cell in row { XCTAssertTrue(text.contains(cell.text), cell.text) } }
            }
        }
    }

    func testExportTargetPreservesHTMAndExistingExtensions() {
        let htm = URL(fileURLWithPath: "/tmp/result.HTM")
        let html = URL(fileURLWithPath: "/tmp/result.html")
        let plain = URL(fileURLWithPath: "/tmp/result")
        let csv = URL(fileURLWithPath: "/tmp/result.csv")
        XCTAssertEqual(Workspace.exportTarget(htm, suffix: "html"), htm)
        XCTAssertEqual(Workspace.exportTarget(html, suffix: "html"), html)
        XCTAssertEqual(Workspace.exportTarget(plain, suffix: "html").path, "/tmp/result.html")
        XCTAssertEqual(Workspace.exportTarget(csv, suffix: "html").path, "/tmp/result.csv.html")
        XCTAssertEqual(Workspace.exportTarget(csv, suffix: "csv"), csv)
    }

    func testExportDoesNotReplaceNewOrChangedFilesDuringEncoding() throws {
        let manager = FileManager.default
        let folder = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try manager.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? manager.removeItem(at: folder) }
        let target = folder.appendingPathComponent("Лист.mpx")
        let foreign = Data("123456".utf8), mine = Data("export".utf8)
        let absent = try Workspace.replacementStamp(at: target, selected: target)
        XCTAssertNil(absent)
        try foreign.write(to: target)
        XCTAssertThrowsError(try Workspace.writeDocument(mine, to: target, replacing: absent))
        XCTAssertEqual(try Data(contentsOf: target), foreign)

        let expected = try XCTUnwrap(Workspace.replacementStamp(at: target, selected: target))
        let modified = try manager.attributesOfItem(atPath: target.path)[.modificationDate]
        let revision = Data("654321".utf8)
        try revision.write(to: target)
        try manager.setAttributes([.modificationDate: try XCTUnwrap(modified)], ofItemAtPath: target.path)
        XCTAssertThrowsError(try Workspace.writeDocument(mine, to: target, replacing: expected))
        XCTAssertEqual(try Data(contentsOf: target), revision)
        let changed = try XCTUnwrap(Workspace.replacementStamp(at: target, selected: target))
        try manager.removeItem(at: target)
        XCTAssertThrowsError(try Workspace.writeDocument(mine, to: target, replacing: changed))
        XCTAssertTrue(try manager.contentsOfDirectory(atPath: folder.path).isEmpty)
    }

    func testAddedExtensionNeverReplacesAnUnselectedFile() throws {
        let manager = FileManager.default
        let folder = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try manager.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? manager.removeItem(at: folder) }
        let original = Data("original".utf8), changed = Data("changed".utf8)
        for suffix in ["sigmatab", "rtf", "html", "csv", "tsv", "xlsx", "mwx", "mpx"] {
            let selected = folder.appendingPathComponent("Отчёт")
            let target = Workspace.exportTarget(selected, suffix: suffix)
            let absent = try Workspace.replacementStamp(at: target, selected: selected)
            try Workspace.writeDocument(original, to: target, replacing: absent)
            let unconfirmed = try Workspace.replacementStamp(at: target, selected: selected)
            XCTAssertNil(unconfirmed)
            XCTAssertThrowsError(try Workspace.writeDocument(changed, to: target, replacing: unconfirmed)) { error in
                XCTAssertTrue(error.localizedDescription.contains(target.lastPathComponent))
            }
            XCTAssertEqual(try Data(contentsOf: target), original)
            let approved = try Workspace.replacementStamp(at: target, selected: target)
            try Workspace.writeDocument(changed, to: target, replacing: approved)
            XCTAssertEqual(try Data(contentsOf: target), changed)
            try manager.removeItem(at: target)
            XCTAssertTrue(try manager.contentsOfDirectory(atPath: folder.path).isEmpty)
        }
    }

    func testExportSelectsTheActiveOutputAndRespectsDataOnlyMode() throws {
        _ = NSApplication.shared
        let workspace = Workspace()
        workspace.openDemo()
        let sheet = try XCTUnwrap(workspace.activeSheet)
        let first = AnalysisRun(title: "Первый", worksheet: sheet.name, worksheetID: sheet.id, inputs: [], metrics: [])
        let second = AnalysisRun(title: "Второй", worksheet: sheet.name, worksheetID: sheet.id, inputs: [], metrics: [])
        workspace.addResult(first)
        workspace.addResult(second)
        workspace.paneMode = .outputOnly
        workspace.selection = .result(first.id)
        XCTAssertEqual(workspace.outputForExport?.id, first.id)
        workspace.selection = .result(second.id)
        XCTAssertEqual(workspace.outputForExport?.id, second.id)
        workspace.paneMode = .dataOnly
        XCTAssertNil(workspace.outputForExport)
        workspace.paneMode = .outputOnly
        workspace.loading = true
        XCTAssertNil(workspace.outputForExport)
    }

    func testSplitExportFollowsActiveResultAfterMovingAndReopening() throws {
        _ = NSApplication.shared
        let book = try DelimitedWorkbook.read(Data("Alpha,Beta\n10,100\n11,100\n12,100\n13,125\n14,175\n".utf8), name: "Data")
        let sheet = try XCTUnwrap(book.sheets.first)
        let output = try SessionCommands.execute("DESCRIBE C1;\nGHISTOGRAM.\nDESCRIBE C2;\nGHISTOGRAM.",
                                                 workbook: book, sheetID: sheet.id)
        XCTAssertNil(output.issue)
        let project = try SigmaProject.decode(SigmaProject(workbook: book, runs: output.reports).encode())
        let first = try XCTUnwrap(project.runs.first)
        let second = try XCTUnwrap(project.runs.last)
        XCTAssertEqual(first.title, second.title)
        XCTAssertNotEqual(first.id, second.id)
        let workspace = Workspace()
        workspace.project = project
        workspace.activeSheetID = sheet.id
        workspace.paneMode = .outputOnly
        workspace.selection = .result(first.id)
        workspace.openBeside(second.id)
        var images: [Data] = []
        for (run, label, other, mean) in [(second, "Beta", "Alpha", "120"), (first, "Alpha", "Beta", "12")] {
            let active = try XCTUnwrap(workspace.outputForExport)
            XCTAssertEqual(active.id, run.id)
            let blocks = try ResultDocumentExport.blocks(for: active, source: .current)
            let image = try XCTUnwrap(blocks.compactMap { block -> Data? in
                if case .image(let data) = block { return data }
                return nil
            }.first)
            images.append(image)
            for (format, type) in [(ResultDocumentFormat.html, NSAttributedString.DocumentType.html), (.rtf, .rtf)] {
                let data = try format.encode(blocks)
                let text = try NSAttributedString(data: data, options: [.documentType: type], documentAttributes: nil).string
                XCTAssertTrue(text.contains(label))
                XCTAssertFalse(text.contains(other))
                XCTAssertTrue(text.contains("Mean"))
                XCTAssertTrue(text.split(whereSeparator: \.isNewline).contains(Substring(mean)))
                let payload = format == .html ? image.base64EncodedString() : image.map { String(format: "%02x", $0) }.joined()
                XCTAssertTrue(String(decoding: data, as: UTF8.self).contains(payload), format.rawValue)
            }
            workspace.moveActiveOutput(toRight: !workspace.activeOutputOnRight)
            XCTAssertEqual(workspace.outputForExport?.id, run.id)
            workspace.selection = .result(first.id)
        }
        XCTAssertNotEqual(images.first, images.last)
        workspace.unsplitOutputs()
        XCTAssertEqual(workspace.outputForExport?.id, first.id)
        XCTAssertEqual(workspace.project, project)
    }

    func testDescribeWithHistogramExportsCompleteDocumentInBothFormats() throws {
        _ = NSApplication.shared
        let book = try DelimitedWorkbook.read(Data("Измерение\n10\n11\n12\n13\n14\n".utf8), name: "Пример")
        let result = try SessionCommands.execute("DESCRIBE C1;\nGHISTOGRAM.", workbook: book, sheetID: book.sheets[0].id)
        XCTAssertNil(result.issue)
        let run = try XCTUnwrap(result.reports.first)
        let blocks = try ResultDocumentExport.blocks(for: run, source: .changed)
        let html = try ResultDocumentFormat.html.encode(blocks)
        let rtf = try ResultDocumentFormat.rtf.encode(blocks)
        if let directory = ProcessInfo.processInfo.environment["SIGMATAB_DOCUMENT_EXPORT_SAMPLE"] {
            try html.write(to: URL(fileURLWithPath: directory).appendingPathComponent("DESCRIBE.html"), options: .atomic)
            try rtf.write(to: URL(fileURLWithPath: directory).appendingPathComponent("DESCRIBE.rtf"), options: .atomic)
        }
        let htmlSource = try XCTUnwrap(String(data: html, encoding: .utf8))
        let rtfSource = try XCTUnwrap(String(data: rtf, encoding: .ascii))
        XCTAssertTrue(htmlSource.contains("data:image/png;base64,"))
        XCTAssertTrue(rtfSource.contains("\\pngblip"))
        XCTAssertLessThan(try XCTUnwrap(htmlSource.range(of: "<img")?.lowerBound),
                          try XCTUnwrap(htmlSource.range(of: "<table")?.lowerBound))
        for (data, type) in [(html, NSAttributedString.DocumentType.html), (rtf, .rtf)] {
            let text = try NSAttributedString(data: data, options: [.documentType: type], documentAttributes: nil).string
            for expected in [run.title, run.worksheet, "Данные изменились после этого расчёта", "Измерение", "Mean"] {
                XCTAssertTrue(text.contains(expected), "\(type): \(expected)")
            }
        }
    }

    func testWideWriteKeepsBothEndsInResultAndProjectPDF() throws {
        _ = NSApplication.shared
        let book = try DelimitedWorkbook.read(Data("A,B\n12345,67890\n23456,78901".utf8), name: "Data")
        let output = try SessionCommands.execute("WRITE C1 C2;\nFORMAT (I5,120X,I5).", workbook: book, sheetID: 0)
        XCTAssertNil(output.issue)
        let run = try XCTUnwrap(output.reports.first)
        var project = SigmaProject(workbook: book, runs: [run])
        let report = SigmaProject.Report(title: "D7", items: [.init(.analysis(runID: run.id, caption: ""))])
        project.reports = [report]
        let workspace = Workspace()
        workspace.project = project
        let view = WorkspaceView(workspace: workspace)
        let documents = [try view.printResultDocument(run, project: project),
                         try view.printProjectReportDocument(report, project: project)]
        for document in documents {
            let text = try XCTUnwrap(document.string)
            for value in ["12345", "67890", "23456", "78901"] {
                XCTAssertTrue(text.contains(value), text)
                let matches = document.findString(value, withOptions: [])
                XCTAssertEqual(matches.count, 1, value)
                let match = try XCTUnwrap(matches.first)
                let page = try XCTUnwrap(match.pages.first)
                XCTAssertTrue(page.bounds(for: .cropBox).contains(match.bounds(for: page)), value)
            }
        }
    }

    func testWriteFixedColumnsSurviveReopeningAndDocumentReaders() throws {
        _ = NSApplication.shared
        let book = try DelimitedWorkbook.read(Data("A,B\n1,12\n-123,9".utf8), name: "Data")
        let result = try SessionCommands.execute("WRITE C1 C2;\nFORMAT (2I5).", workbook: book, sheetID: 0)
        XCTAssertNil(result.issue)
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".sigmatab")
        defer { try? FileManager.default.removeItem(at: file) }
        let project = SigmaProject(workbook: book, runs: result.reports)
        try project.encode().write(to: file, options: .atomic)
        let saved = try WorkbookReading.openProject(file)
        XCTAssertEqual(saved, project)
        try saved.encode().write(to: file, options: .atomic)
        let reopened = try WorkbookReading.openProject(file)
        XCTAssertEqual(reopened, project)
        let run = try XCTUnwrap(reopened.runs.first)
        let rows = ["    1   12", " -123    9"]
        XCTAssertEqual(run.minitabOutputText, rows)
        let blocks = try ResultDocumentExport.blocks(for: run, source: .current)
        for (format, type) in [(ResultDocumentFormat.html, NSAttributedString.DocumentType.html), (.rtf, .rtf)] {
            let data = try format.encode(blocks)
            if let folder = ProcessInfo.processInfo.environment["SIGMATAB_WRITE_DOCUMENT_OUTPUT"] {
                let file = URL(fileURLWithPath: folder).appendingPathComponent("write-\(format.rawValue).\(format.rawValue)")
                try data.write(to: file, options: .atomic)
            }
            let document = try NSAttributedString(data: data, options: [.documentType: type],
                                                  documentAttributes: nil)
            for row in rows {
                let range = (document.string as NSString).range(of: row)
                guard range.location != NSNotFound else { return XCTFail("\(format): \(document.string.debugDescription)") }
                let font = try XCTUnwrap(document.attribute(.font, at: range.location + 4, effectiveRange: nil) as? NSFont)
                XCTAssertTrue(font.isFixedPitch, "\(format): \(font.fontName)")
            }
        }
    }

    func testExecTraceExportsLiteralCommandsInBothFormats() throws {
        _ = NSApplication.shared
        var run = AnalysisRun(title: "Выполнение Exec — Пример.MTB", worksheet: "Лист", inputs: [], metrics: [])
        let lines = ["NOTE <b>Текст</b> & {\\b пример}", "PRINT C1. # конец", "NOECHO."]
        run.minitabOutputText = lines
        let blocks = try ResultDocumentExport.blocks(for: run, source: .changed)
        for (format, type) in [(ResultDocumentFormat.html, NSAttributedString.DocumentType.html), (.rtf, .rtf)] {
            let text = try NSAttributedString(data: format.encode(blocks), options: [.documentType: type],
                                              documentAttributes: nil).string
            let expected = ["Лист", "Данные изменились после этого расчёта", run.title] + lines
            XCTAssertEqual(text.split(whereSeparator: \.isNewline).map(String.init), expected, format.rawValue)
        }
    }

    func testUnsupportedResultFailsBeforeDocumentCreation() {
        let run = AnalysisRun(title: "Неизвестный результат", worksheet: "Лист", inputs: [], metrics: [])
        XCTAssertThrowsError(try ResultDocumentExport.blocks(for: run, source: .current))
    }
}
