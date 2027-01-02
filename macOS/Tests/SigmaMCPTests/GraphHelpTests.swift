@testable import SigmaCore
import XCTest
@testable import CraftSigmaTab

@MainActor
final class GraphHelpTests: XCTestCase {
    func testProjectHelpExplainsSummaryOnlyMPXAndCompactFileCompatibility() throws {
        let entry = try XCTUnwrap(CraftHelpView.matchingEntries("Open and Save Project").first)
        for term in ["RNGAGE", "TREND", "сводки", "PNG", "beta.1", "beta.2", "OptionsSelection", "RRFOREST",
                     "Данные и план", "Predict", "TSPLOT", "BOXPLOT", "HIST", "XCAPA", "XBCAPA", "XPCAPA",
                     "исходный MPX", "повторите поддерживаемый расчёт", "повторить прогноз"] {
            XCTAssertTrue(entry.instructions.contains(term), term)
        }
        XCTAssertTrue(CraftHelpView.matchingEntries("RNGAGE").contains { $0.id == entry.id })
    }

    func testMCPHelpFindsReadOnlyProfilesAndExplainsWhenReportsAreSaved() throws {
        let entry = try XCTUnwrap(CraftHelpView.matchingEntries("profile_columns").first)
        XCTAssertEqual(entry.craft, "Поделиться листом")
        for term in ["видимые", "описательную статистику", "диаграммы размаха", "скрытые столбцы",
                     "check", "preview", "summary", "full", "Отозвать доступ", "Доступ MCP", "dataRowCount"] {
            XCTAssertTrue(entry.instructions.contains(term), term)
        }
        XCTAssertEqual(CraftHelpView.matchingEntries("run_analysis").first?.craft, entry.craft)
    }

    func testRegressionHelpRunsFromBlankSheetAndRestoresPredictions() throws {
        for command in ["REGRESS", "GLM"] {
            let entries = CraftHelpView.matchingEntries(command.lowercased() + ".")
            XCTAssertEqual(entries.map(\.command), [command])
            let entry = try XCTUnwrap(entries.first)
            let method: WorkspaceAnalysisMethod = command == "GLM" ? .glm : .regression
            XCTAssertEqual(entry.craft, method.rawValue)
            let book = Workbook(name: "Help", sheets: [.init(id: 1, name: "Data", rowCount: 0, columns: [])])
            let result = try SessionCommands.execute(XCTUnwrap(entry.example), workbook: book, sheetID: 1)
            XCTAssertNil(result.issue)
            let project = SigmaProject(workbook: result.workbook, runs: result.reports)
            let saved = try SigmaProject.decode(project.encode())
            let fit = try XCTUnwrap(saved.runs.compactMap(\.regression).first)
            XCTAssertEqual(fit.model.predictors.map(\.isCategorical), [false, command == "GLM"])
            XCTAssertEqual(fit.errorDF, 5)
            XCTAssertEqual(fit.s, sqrt(8.0/5), accuracy: 1e-12)
            let a = try fit.model.predict([.number(0), .number(command == "GLM" ? 1 : -1)])
            let b = try fit.model.predict([.number(0), .number(command == "GLM" ? 2 : 1)])
            XCTAssertEqual(a.value, 9, accuracy: 1e-12)
            XCTAssertEqual(b.value, 11, accuracy: 1e-12)
            if command == "REGRESS" {
                XCTAssertEqual(fit.coefficients.count, 3)
                for (term, expected) in zip(fit.coefficients, [10.0,2.0,1.0]) {
                    XCTAssertEqual(term.estimate, expected, accuracy: 1e-12)
                }
            }
        }
    }

    func testSessionDataHelpExamplesFromBlankSheet() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let book = Workbook(name: "Help", sheets: [.init(id: 0, name: "Data", rowCount: 0, columns: [])])
        func run(_ name: String, output: URL? = nil) throws -> SessionCommands.Result {
            let topics = CraftHelpView.matchingEntries(name.lowercased() + ".")
            XCTAssertEqual(topics.map(\.command), [name])
            let example = try XCTUnwrap(topics.first?.example)
            let result = try SessionCommands.execute(example, workbook: book, sheetID: 0,
                                                     execDirectory: folder, outputFile: output)
            XCTAssertNil(result.issue, name)
            return result
        }
        let read = try run("READ")
        XCTAssertEqual(read.worksheet.columns.map(\.values), [[.number(10), .number(15), .number(20)],
                                                             [.number(12), .missing, .number(24)]])
        let write = try run("WRITE")
        XCTAssertEqual(write.reports.first?.minitabOutputText, ["    1   12", " -123    9"])
        let output = try run("OUTFILE")
        XCTAssertNil(output.outputFile)
        let file = try XCTUnwrap(output.worksheetExports.first)
        XCTAssertEqual(file.destination.lastPathComponent, "Измерения.LIS")
        try file.write()
        let text = try String(contentsOf: file.destination, encoding: .utf8)
        XCTAssertTrue(text.hasSuffix("10\t20\t30\n"))
        let stop = try run("NOOUTFILE", output: file.destination)
        XCTAssertNil(stop.outputFile)
        XCTAssertTrue(stop.worksheetExports.isEmpty)
        let brief = try run("BRIEF")
        XCTAssertEqual(brief.worksheet.rowCount, 15)
        XCTAssertEqual(brief.reports.compactMap(\.minitabOutputText), [(1...15).map(String.init)])
        XCTAssertEqual(brief.reports.count, 1)
        XCTAssertEqual(brief.history.last?.text, "BRIEF 2.")
    }

    func testSimprocHelpRunsOnBlankWorksheetFromExec() throws {
        let topic = try XCTUnwrap(CraftHelpView.matchingEntries("%simproc.").first)
        XCTAssertEqual(topic.command, "%SIMPROC")
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".MTB")
        defer { try? FileManager.default.removeItem(at: file) }
        try XCTUnwrap(topic.example).write(to: file, atomically: true, encoding: .utf8)
        let sheet = Worksheet(id: 1, name: "Mix", rowCount: 0, columns: [])
        let result = try SessionCommands.execute("EXECUTE '\(file.lastPathComponent)'.",
                                                 workbook: Workbook(name: "Mix", sheets: [sheet]), sheetID: sheet.id,
                                                 execDirectory: file.deletingLastPathComponent())
        XCTAssertNil(result.issue)
        let tables = try XCTUnwrap(result.reports.first?.minitabTables)
        let plots = MixtureGrid.Plot.plots(in: tables)
        XCTAssertEqual(plots.map { $0.plot.points.first?.sample?.rows }, (1...8).map { [$0] })
        let last = try XCTUnwrap(plots.last?.plot.points.first)
        XCTAssertEqual(last.x, 0.4, accuracy: 1e-9)
        XCTAssertEqual(last.y, 0.4, accuracy: 1e-9)
    }

    func testDEFTESTHelpExampleShowsLocalAndSessionLimits() throws {
        let entry = try XCTUnwrap(CraftHelpView.matchingEntries("deftest.").first)
        XCTAssertEqual(entry.command, "DEFTEST")
        let book = try DelimitedWorkbook.read(Data("Count\n2\n4\n8\n6\n10".utf8), name: "Defects")
        let output = try SessionCommands.execute(XCTUnwrap(entry.example), workbook: book, sheetID: 0)
        XCTAssertNil(output.issue)
        XCTAssertEqual(output.reports.compactMap { $0.controlCharts?.first?.signals.map(\.index) }, [[1, 5], []])
    }

    func testControlLineStylesHelpSearchAndExampleKeepChartCalculation() throws {
        let limits = try XCTUnwrap(CraftHelpView.matchingEntries("climits.").first)
        let center = try XCTUnwrap(CraftHelpView.matchingEntries("cline.").first)
        XCTAssertEqual(limits.id, center.id)
        let example = try XCTUnwrap(limits.example)
        let book = try DelimitedWorkbook.read(Data("Count\n2\n4\n8\n6\n10".utf8), name: "Defects")
        let plain = try SessionCommands.execute("CCHART C1.", workbook: book, sheetID: 0)
        XCTAssertNil(plain.issue)
        let styled = try SessionCommands.execute(example, workbook: book, sheetID: 0)
        XCTAssertNil(styled.issue)
        let plainCharts = try XCTUnwrap(plain.reports.first?.controlCharts)
        let styledCharts = try XCTUnwrap(styled.reports.first?.controlCharts)
        XCTAssertEqual(styledCharts, plainCharts)
        XCTAssertEqual(styledCharts.first?.points.first?.limits?.center, 6)
        XCTAssertEqual(styled.workbook, book)
        let lines = try XCTUnwrap(styled.reports.first?.minitabCommandLines)
        let styles = try ControlLineStyles(lines: lines)
        XCTAssertEqual(styles.limits?.color, 4)
        XCTAssertEqual(styles.limits?.size, 2)
        XCTAssertEqual(styles.limits?.showLabel, false)
        XCTAssertEqual(styles.center?.color, 3)
        XCTAssertEqual(styles.center?.type, 2)
        XCTAssertEqual(styles.center?.showLabel, true)
    }

    func testMinitabFileAndLinkCommandsFindMacMenuAlternatives() throws {
        let routes = [
            "File → New": ["RESTART"], "File → Exit": ["STOP"], "⌘S": ["SAVE"],
            "File → Open from Repository → Worksheet": ["RETRIEVE", "WOPEN"],
            "Manage Links": ["XDADD", "XDACTIVATE", "XDDEACTIVATE", "XDREMOVE"],
            "Get External Data": ["XDGET"], "AppleScript": ["XDEXEC"]
        ]
        for (route, names) in routes {
            for name in names {
                let hits = CraftHelpView.matchingEntries(name.lowercased() + ".")
                let topic = try XCTUnwrap(hits.first { $0.command == route }, name)
                XCTAssertTrue(topic.instructions.contains(name), name)
                XCTAssertFalse(hits.contains { $0.command == name }, name)
            }
        }
        let save = try XCTUnwrap(CraftHelpView.matchingEntries("WSAVE").first)
        XCTAssertTrue(save.instructions.contains("Даты и кавычки Minitab (WSAVE)"))
        XCTAssertTrue(save.instructions.contains("Windows-1251 для файлов без метки кодировки"))
        let read = try XCTUnwrap(CraftHelpView.matchingEntries("READ").first { $0.command == "READ" })
        for encoding in ["UTF-8", "UTF-16", "Windows-1251"] {
            XCTAssertTrue(read.instructions.contains(encoding), encoding)
        }
    }

    func testExternalCommandNamesFindBetaLimits() throws {
        for verb in ["PYSC", "RSCR", "XPPOINT", "XWORD"] {
            let entry = try XCTUnwrap(CraftHelpView.matchingEntries(verb.lowercased() + ".").first, verb)
            XCTAssertEqual(entry.command, "EXECUTE")
            XCTAssertTrue(entry.instructions.contains(verb))
            XCTAssertTrue(entry.instructions.contains("бета-версии"))
        }
    }

    func testUnsupportedMacroNamesFindExecLimitAndLeaveWorksheetUnchanged() throws {
        let book = try DelimitedWorkbook.read(Data("X\n1\n2".utf8), name: "Exec")
        for name in ["%CONTPROC", "%FORM"] {
            let command = name.lowercased() + "."
            let entry = try XCTUnwrap(CraftHelpView.matchingEntries(command).first, command)
            XCTAssertEqual(entry.command, "EXECUTE")
            XCTAssertTrue(entry.instructions.contains(name))
            let result = try SessionCommands.execute(command, workbook: book, sheetID: 0)
            XCTAssertTrue(result.issue?.contains("Макросы Minitab") == true, command)
            XCTAssertEqual(result.workbook, book)
            XCTAssertTrue(result.reports.isEmpty)
        }
    }

    func testSearchAcceptsTerminatedCommandsWithoutChangingNumbersOrPaths() {
        XCTAssertEqual(CraftHelpView.searchQuery("  HELP.\n"), "HELP")
        XCTAssertEqual(CraftHelpView.searchQuery("xffact."), "xffact")
        XCTAssertEqual(CraftHelpView.searchQuery("STEM-AND-LEAF."), "STEM-AND-LEAF")
        XCTAssertEqual(CraftHelpView.searchQuery("FDATE/TIME."), "FDATE/TIME")
        XCTAssertEqual(CraftHelpView.searchQuery("fdate/time."), "fdate/time")
        XCTAssertEqual(CraftHelpView.searchQuery("File/Example."), "File/Example.")
        XCTAssertEqual(CraftHelpView.searchQuery("0.05"), "0.05")
        XCTAssertEqual(CraftHelpView.searchQuery("..."), "...")
        XCTAssertEqual(CraftHelpView.searchQuery("File → Open…"), "File → Open")
        XCTAssertEqual(CraftHelpView.searchQuery("NOTE Step 1."), "NOTE Step 1.")
    }

    func testHelpSearchIncludesAllTopicsAfterClearingAndIgnoresEmptyMenuPaths() {
        let all = CraftHelpView.matchingEntries("")
        XCTAssertTrue(all.contains { $0.command == "⌘S" })
        XCTAssertTrue(all.contains { $0.craft == "Поделиться листом" })
        XCTAssertEqual(CraftHelpView.matchingEntries(" … ").map(\.id), all.map(\.id))
        XCTAssertTrue(CraftHelpView.matchingEntries("→ >").isEmpty)
        XCTAssertEqual(CraftHelpView.matchingEntries("⇧⌘S.").map(\.command), ["⇧⌘S"])
        XCTAssertEqual(CraftHelpView.matchingEntries("Агенты → Отозвать доступ").map(\.craft), ["Отозвать доступ"])
    }

    func testGScaleHelpExampleFromExecAndReopen() throws {
        let book = try DelimitedWorkbook.read(Data("X\n1\n2".utf8), name: "Scale")
        let example = try XCTUnwrap(CraftHelpView.matchingEntries("GSCALE").first { $0.command == "GSCALE" }?.example)
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".MTB")
        defer { try? FileManager.default.removeItem(at: file) }
        try example.write(to: file, atomically: true, encoding: .utf8)
        let result = try SessionCommands.execute("EXECUTE '\(file.lastPathComponent)'.", workbook: book, sheetID: 0,
                                                 execDirectory: file.deletingLastPathComponent())
        XCTAssertNil(result.issue)
        let reopened = try SigmaProject.decode(SigmaProject(workbook: result.workbook).encode())
        let sheet = try XCTUnwrap(reopened.workbook.sheets.first)
        XCTAssertEqual((1...6).map { sheet.constants?[$0]?.value }, [6, -10, 40, 10, -16, 41])
        XCTAssertEqual(sheet.columns, book.sheets.first?.columns)
    }

    func testDispersionHelpExamplesRunFromExec() throws {
        let book = try DelimitedWorkbook.read(Data("Count,Size\n1,10\n2,10\n3,10\n4,10\n5,10".utf8), name: "Diagnostics")
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        for (command, model) in [("PDIAGNOSTIC", AttributeDispersion.Model.binomial), ("UDIAGNOSTIC", .poisson)] {
            let entries = CraftHelpView.matchingEntries(command)
            XCTAssertEqual(entries.map(\.command), [command])
            let example = try XCTUnwrap(entries.first?.example)
            XCTAssertEqual(example, command + " C1 C2.")
            guard example == command + " C1 C2." else { continue }
            try example.write(to: directory.appendingPathComponent("diagnostic.MTB"), atomically: true, encoding: .utf8)
            let output = try SessionCommands.execute("EXECUTE 'diagnostic.MTB'.", workbook: book,
                                                     sheetID: book.sheets[0].id, execDirectory: directory)
            XCTAssertNil(output.issue)
            XCTAssertEqual(output.reports.first?.dispersionDiagnostic?.model, model)
            let project = SigmaProject(workbook: book, runs: output.reports)
            let workspace = Workspace()
            workspace.project = project
            let pdf = try WorkspaceView(workspace: workspace).printResultDocument(XCTUnwrap(output.reports.first), project: project)
            let first = try XCTUnwrap(pdf.page(at: 0)?.string)
            XCTAssertTrue(first.contains("вероятностный"))
            XCTAssertTrue(first.contains("в регрессии"), "Легенда должна быть на странице с графиком")
        }
    }

    func testGraphExamplesFromHelp() throws {
        // Only these exact argument lists may reach the session interpreter.
        let allowed: [String: (String, String)] = [
            "ECDF": (WorkspaceAnalysisMethod.empiricalCDF.rawValue, " C1;\n  CONNECT C2."),
            "DPLOT": (WorkspaceAnalysisMethod.distributionPlot.rawValue, ";\n  DISTRIBUTION;\n  NORMAL 0 1;\n  SHADE 4;\n  SHTYPE 1;\n  SHVALUE 0.1 0.2."),
            "CONTOURPLOT": (WorkspaceAnalysisMethod.contourPlot.rawValue, " C3*C2*C1;\n  LEVELS 8 10 12 14 16 18;\n  AREA."),
            "PLOT": (GraphBuilder.Kind.scatter.rawValue, " C2*C1;\n  SYMBOL C4;\n  TYPE 2 3;\n  COLOR 25 74;\n  REGRESS C4."),
            "NPLOT": (GraphBuilder.Kind.binned.rawValue, " C2*C1;\n  BINNED;\n  MEAN C3."),
            "STEM-AND-LEAF": (WorkspaceAnalysisMethod.stem.rawValue, " C1."),
            "PPLOT": (GraphBuilder.Kind.probability.rawValue, " C1."),
            "BOXPLOT": (GraphBuilder.Kind.box.rawValue, " C1 * C2."),
            "INTPLOT": (GraphBuilder.Kind.interval.rawValue, " C1 * C2."),
            "INDPLOT": (GraphBuilder.Kind.individual.rawValue, " C1 * C2."),
            "LPLOT": (GraphBuilder.Kind.line.rawValue, " MEAN(C1) * C2."),
            "PARPLOT": (GraphBuilder.Kind.parallel.rawValue, " C1 C3."),
            "NCHART": (GraphBuilder.Kind.bar.rawValue, " C2."),
            "HMAP": (GraphBuilder.Kind.heatmap.rawValue, ";\n  RVARIABLE C4;\n  CVARIABLE C2."),
            "PIECHART": (GraphBuilder.Kind.pie.rawValue, " C2."),
            "TSPLOT": (GraphBuilder.Kind.timeSeries.rawValue, " C1."),
            "ARGRAPH": (GraphBuilder.Kind.area.rawValue, " C1 C3."),
            "MATRIXPLOT": (GraphBuilder.Kind.matrix.rawValue, " C1 C2 C3."),
            "GCORRELATION": (GraphBuilder.Kind.correlogram.rawValue, " C1 C2 C3."),
            "BUBBLEPLOT": (GraphBuilder.Kind.bubble.rawValue, " C1 * C2;\n  BSIZE C3."),
            "DOTPLOT": (WorkspaceAnalysisMethod.dotPlot.rawValue, " C1 * C2."),
            "MARGPLOT": (WorkspaceAnalysisMethod.marginalPlot.rawValue, " C2 * C1;\n  OPTION 1;\n  SYMBOL;\n  TYPE 2;\n  COLOR 25;\n  SIZE 1.5."),
            "PLTX": (WorkspaceAnalysisMethod.scatter3D.rawValue, " C3*C2*C1;\n  SYMBOL C4;\n  TYPE 2 3;\n  COLOR 25 74;\n  SIZE 1.5."),
            "SURFACEPLOT": (WorkspaceAnalysisMethod.surfacePlot3D.rawValue, " C3*C2*C1;\n  SFIT;\n  SYMBOL;\n  TYPE 2;\n  COLOR 25."),
            "HISTOGRAM": (GraphBuilder.Kind.histogram.rawValue, " C1.")
        ]
        let examples = CraftHelpView.graphExamples
        XCTAssertEqual(examples.count, 25)
        XCTAssertEqual(Set(examples.map(\.command)), Set(allowed.keys))
        let rows = 0..<36
        func numeric(_ id: String, _ value: (Int) -> Int) -> Column {
            Column(id: id, name: id, kind: .numeric, values: rows.map { .number(Double(value($0))) })
        }
        let sheet = Worksheet(id: 0, name: "Help", rowCount: rows.count, columns: [
            numeric("C1") { $0 % 6 + 1 }, numeric("C2") { $0 / 6 + 1 },
            numeric("C3") { 4 + 2 * ($0 % 6) + ($0 / 6) + ($0 % 3) },
            numeric("C4") { ($0 % 6 + $0 / 6) % 2 + 1 }
        ])
        let book = Workbook(name: "Help", sheets: [sheet])
        for (command, menu, example) in examples {
            guard let (label, arguments) = allowed[command], let example, example == command + arguments else {
                XCTFail("Unapproved graph example \(command)")
                continue
            }
            XCTAssertTrue(menu.hasPrefix("Графики → \(label)…"), command)
            let result = try SessionCommands.execute(example, workbook: book, sheetID: sheet.id)
            XCTAssertNil(result.issue, command)
            XCTAssertTrue(result.graphExports.isEmpty && result.worksheetExports.isEmpty, command)
            XCTAssertEqual(result.history.count, 1, command)
            XCTAssertFalse(result.reports.isEmpty, command)
            for report in result.reports {
                XCTAssertFalse(report.title.isEmpty, command)
                switch command {
                case "HISTOGRAM": XCTAssertEqual(report.histogram.map(\.count).reduce(0, +), rows.count)
                case "LPLOT", "TSPLOT", "ARGRAPH": XCTAssertNotNil(report.timeSeriesPlot, command)
                case "BOXPLOT", "INDPLOT", "INTPLOT", "HMAP", "NCHART":
                    XCTAssertFalse(try XCTUnwrap(report.minitabGraphs, command).isEmpty, command)
                default: XCTAssertFalse(try XCTUnwrap(report.minitabTables, command).isEmpty, command)
                }
            }
        }
    }
}
