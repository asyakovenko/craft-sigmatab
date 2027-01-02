import AppKit
@testable import SigmaCore
import SwiftUI
import XCTest
@testable import CraftSigmaTab

@MainActor
final class WorkspaceNavigationTests: XCTestCase {
    func testControlChartPrintIncludesLateSignalsAndHonorsDisplayRange() throws {
        _ = NSApplication.shared
        let examples: [(String, [Double], [Int], [String])] = [
            ("ICHART C1;\nMU 0;\nSIGMA 1;\nTEST 1.", Array(repeating: 0, count: 100) + [4, 0], [101], ["1–100", "101–102"]),
            ("TCHART C1;\nWSHAPE 1;\nWSCALE 1;\nTEST 1;\nDISPLAY 5;\nSPLIT 3.",
             [10, 1, 1, 10, 1, 1, 1, 10], [4, 8], ["4–6", "7–8"])
        ]
        for (command, x, expected, ranges) in examples {
            let column = Column(id: "C1", name: "X", kind: .numeric, values: x.map(Cell.number))
            let sheet = Worksheet(id: 1, name: "Process", rowCount: x.count, columns: [column])
            let result = try SessionCommands.execute(command, workbook: Workbook(name: "Chart", sheets: [sheet]), sheetID: 1)
            XCTAssertNil(result.issue)
            let project = try SigmaProject.decode(SigmaProject(workbook: result.workbook, runs: result.reports).encode())
            let run = try XCTUnwrap(project.runs.first)
            let series = try XCTUnwrap(run.controlCharts?.first)
            XCTAssertEqual(series.visiblePoints.filter(\.isSignal).map(\.index), expected)
            let workspace = Workspace()
            workspace.project = project
            let view = WorkspaceView(workspace: workspace)
            let report = SigmaProject.Report(title: "Quality", items: [.init(.analysis(runID: run.id, caption: "Control run"))])
            let standalone = try view.printResultDocument(run, project: project)
            let embedded = try view.printProjectReportDocument(report, project: project)
            for pdf in [standalone, embedded] {
                let text = (pdf.string ?? "").replacingOccurrences(of: "ĸ", with: "к").filter { !$0.isWhitespace }
                for range in ranges { XCTAssertTrue(text.contains(range), range) }
                for index in expected {
                    XCTAssertEqual(text.components(separatedBy: "Точка\(index)").count - 1, 1, command)
                }
                if command.hasPrefix("TCHART") { XCTAssertFalse(text.contains("Точка1")) }
                XCTAssertEqual(text.components(separatedBy: "Правило1").count - 1, expected.count)
                XCTAssertFalse(text.contains("из102"))
                XCTAssertFalse(text.contains("доокругления"))
            }
            XCTAssertTrue(embedded.string?.contains("Control run") == true)
        }
    }

    func testAssistantChartPrintKeepsEachTitleWithItsPlotAndSignals() throws {
        _ = NSApplication.shared
        let col = Column(id: "C1", name: "X", kind: .numeric,
                         values: [3, 3, 3.0.nextUp, 3, -2, -2, (-2.0).nextDown, -2].map(Cell.number))
        let sheet = Worksheet(id: 1, name: "Process", rowCount: 8, columns: [col])
        let result = try SessionCommands.execute("XXRCHART;\nONECOLUMN C1 2;\nFCLIMITS -2 0 3 0 1 9.",
                                                 workbook: Workbook(name: "Chart", sheets: [sheet]), sheetID: 1)
        XCTAssertNil(result.issue)
        let project = try SigmaProject.decode(SigmaProject(workbook: result.workbook, runs: result.reports).encode())
        let workspace = Workspace()
        workspace.project = project
        let pdf = try WorkspaceView(workspace: workspace).printResultDocument(XCTUnwrap(project.runs.first), project: project)
        let pages = (0..<pdf.pageCount).map { (pdf.page(at: $0)?.string ?? "").replacingOccurrences(of: "ĸ", with: "к").filter { !$0.isWhitespace } }
        for (name, count) in [("Средниеподгрупп", 2), ("Размахподгрупп", 0)] {
            XCTAssertTrue(pages.contains { $0.contains(name) && $0.contains("Сигналы:\(count)") && $0.contains("Подгруппа") && $0.contains("LCL") }, name)
        }
        let text = pages.joined()
        for index in [2, 4] { XCTAssertTrue(text.contains("Точка\(index)")) }
        XCTAssertTrue(text.contains("Устойчивость2"))
        XCTAssertEqual(text.components(separatedBy: "заграницейдоокругления").count - 1, 2)
    }

    func testAssistantAttributeSignalsExplainRoundedBoundaryInPrint() throws {
        _ = NSApplication.shared
        let book = try DelimitedWorkbook.read(Data("Events,Size\n1,3\n2,6\n1,4".utf8), name: "Test")
        for verb in ["XPCHART", "XUCHART"] {
            let result = try SessionCommands.execute("\(verb) C1 C2;\nFCLIMITS 0 0.125 0.3333333333333333.",
                                                     workbook: book, sheetID: 0)
            let project = try SigmaProject.decode(SigmaProject(workbook: result.workbook, runs: result.reports).encode())
            let workspace = Workspace()
            workspace.project = project
            let pdf = try WorkspaceView(workspace: workspace).printResultDocument(XCTUnwrap(project.runs.first), project: project)
            let text = (pdf.string ?? "").replacingOccurrences(of: "ĸ", with: "к").filter { !$0.isWhitespace }
            XCTAssertEqual(text.components(separatedBy: "заграницейдоокругления").count - 1, 2, verb)
        }
    }

    func testCapabilityInspectorIdentifiesLimitsWithAndWithoutValues() {
        _ = NSApplication.shared
        var normal = NormalCapabilityFields.Form()
        normal.lower = "90"
        normal.upper = "120"
        normal.target = "100"
        let panels = [
            AnyView(NormalCapabilityFields(form: .constant(normal), sixpack: true)),
            AnyView(NormalCapabilityFields(form: .constant(normal), betweenWithin: true, sixpack: true)),
            AnyView(NonnormalCapabilityFields(form: .constant(.init()), sixpack: true)),
            AnyView(AutomatedCapabilityFields(form: .constant(.init())))
        ]
        func fields(_ view: NSView) -> [NSTextField] {
            ((view as? NSTextField).map { [$0] } ?? []) + view.subviews.flatMap(fields)
        }
        for (index, panel) in panels.enumerated() {
            let view = NSHostingView(rootView: VStack { panel }.frame(width: 280))
            view.frame.size = view.fittingSize
            view.layoutSubtreeIfNeeded()
            let labels = fields(view).filter(\.isEditable).compactMap { $0.accessibilityLabel() }
            XCTAssertTrue(labels.contains("Нижняя граница (LSL)"), "\(index): \(labels)")
            XCTAssertTrue(labels.contains("Верхняя граница (USL)"), "\(index): \(labels)")
            if index < 2 { XCTAssertTrue(labels.contains("Цель"), "\(index): \(labels)") }
        }
    }

    func testSixpackProbabilityLabelsPreserveTheDecisionAndSmallTail() throws {
        _ = NSApplication.shared
        let threshold = 0.05.formatted(.number.precision(.fractionLength(3)))
        let small = 1.505e-6.formatted(.number.notation(.scientific).precision(.significantDigits(1...4)))
        for (high, label) in [(23.035, "<" + threshold), (23.027, ">" + threshold), (60.0, small)] {
            let x: [Double] = (0...10).map { Double($0) } + [high]
            let column = Column(id: "C1", name: "X", kind: .numeric, values: x.map(Cell.number))
            let test = try NormalityTest.fit(column, method: .andersonDarling, scale: .percent, graphTitle: nil,
                                             probabilities: [], labelsReferenceValues: false, cancellation: {})
            let view = NormalProbabilityPlotView(plot: test.plot, count: x.count, title: "AD", accent: .blue, showsTest: true)
            let pdf = try WorkspacePrinting.report(view)
            let text = try XCTUnwrap(pdf.string).filter { !$0.isWhitespace }
            XCTAssertTrue(text.contains("·p" + label), text)
            let declared = high == 60 ? "<" + 0.005.formatted() : label
            XCTAssertEqual(test.displayPValue.filter { !$0.isWhitespace }, declared)
        }
    }

    func testSixpackPrintedLimitsRemainDistinctAfterReopening() throws {
        _ = NSApplication.shared
        for (base, step) in [(1e13, 1.0), (1.0, 1e-14)] {
            let raw = [97, 100, 103, 99, 100, 101, 98, 100, 102, 115, 116, 117, 99, 100, 101, 98, 99, 100]
            let values = raw.map { Cell.number(base + Double($0) * step) }
            let column = Column(id: "C1", name: "X", kind: .numeric, values: values)
            var form = NormalCapabilityFields.Form()
            let lo = base + 90 * step, hi = base + 120 * step
            form.lower = String(lo)
            form.upper = String(hi)
            let fit = try NormalCapability.fit([column], grouping: .size(3), options: form.settings(sixpack: true))
            let sheet = Worksheet(id: 1, name: "Process", rowCount: values.count, columns: [column])
            let project = SigmaProject(workbook: Workbook(name: sheet.name, sheets: [sheet]), runs: [fit.report(in: sheet)])
            let saved = try SigmaProject.decode(project.encode())
            let workspace = Workspace()
            workspace.project = saved
            let run = try XCTUnwrap(saved.runs.first)
            let limits = try XCTUnwrap(run.normalCapability?.sixpack?.charts.first?.visiblePoints.first?.limits)
            let pdf = try WorkspaceView(workspace: workspace).printResultDocument(run, project: saved)
            let text = try XCTUnwrap(pdf.string).filter { !$0.isWhitespace }
            func label(_ value: Double) -> String {
                AnalysisMetric.reportText(value, precise: true).filter { !$0.isWhitespace }
            }
            for (key, value) in [("LSL", lo), ("USL", hi), ("LCL", limits.lower), ("CL", limits.center), ("UCL", limits.upper)] {
                XCTAssertTrue(text.contains(key + label(value)), "\(key) \(value): \(text)")
            }
            XCTAssertFalse(text.contains("СохранитьPNG"))
            XCTAssertFalse(text.contains("Записатьналист"))
        }
    }

    func testSixpackPrintedExponentialPBoundIsNotRoundedInward() throws {
        _ = NSApplication.shared
        let x: [Double] = (1...11).map { Double($0) } + [1000]
        let column = Column(id: "C1", name: "X", kind: .numeric, values: x.map(Cell.number))
        var form = NonnormalCapabilityFields.Form()
        form.lower = "0.1"
        form.upper = "1200"
        form.distribution = .exponential
        let fit = try NonnormalCapability.fit([column], grouping: .size(3), options: form.options(sixpack: true))
        let plot = try XCTUnwrap(fit.sixpack?.probability)
        XCTAssertEqual(plot.pBound, .upper)
        XCTAssertEqual(plot.pValue, 0.0025)
        let pdf = try WorkspacePrinting.report(NonnormalCapabilityReport(result: fit, accent: .blue, forExport: true))
        let text = try XCTUnwrap(pdf.string).filter { !$0.isWhitespace }
        let bound = 0.0025.formatted(.number.precision(.fractionLength(4)))
        XCTAssertTrue(text.contains("·p<" + bound), text)
    }

    func testAutomatedCapabilityExplainsAdjacentSelectionThresholdsInPrint() throws {
        _ = NSApplication.shared
        let x: [Double] = (1...11).map { Double($0) } + [24.035]
        let column = Column(id: "C1", name: "X", kind: .numeric, values: x.map(Cell.number))
        let sheet = Worksheet(id: 1, name: "Process", rowCount: x.count, columns: [column])
        var form = AutomatedCapabilityFields.Form()
        form.lower = "0"
        form.upper = "26"
        let initial = try AutomatedCapability.fit([column], grouping: .size(3), options: form.options())
        let normal = try XCTUnwrap(initial.evaluations.first)
        let p = try XCTUnwrap(normal.pValue)
        XCTAssertNil(normal.pBound)
        for (alpha, sign) in [(p.nextDown, ">"), (p, "="), (p.nextUp, "<")] {
            form.alpha = String(alpha)
            let fit = try AutomatedCapability.fit([column], grouping: .size(3), options: form.options())
            XCTAssertEqual(fit.selected == normal.method, sign == ">")
            let project = SigmaProject(workbook: Workbook(name: sheet.name, sheets: [sheet]), runs: [fit.report(in: sheet)])
            let saved = try SigmaProject.decode(project.encode())
            let workspace = Workspace()
            workspace.project = saved
            let run = try XCTUnwrap(saved.runs.first)
            let pdf = try WorkspaceView(workspace: workspace).printResultDocument(run, project: saved)
            let text = try XCTUnwrap(pdf.string).filter { !$0.isWhitespace }
            XCTAssertTrue(text.contains("p" + sign + "α"), text)
            XCTAssertFalse(text.contains("Пересчитатьметод"))
        }
    }

    func testSmallCapabilityLimitsSurviveSixpackFormAndPrintedReports() throws {
        _ = NSApplication.shared
        let x = [1.0, 1.1, 1.2, 1.0, 1.2, 1.4, 1.8, 1.6, 1.4, 1.1, 1.5, 1.3]
        let column = Column(id: "C1", name: "X", kind: .numeric, values: x.map { .number($0 * 1e-8) })
        var form = NonnormalCapabilityFields.Form()
        form.distribution = .logistic
        form.lower = "0,5e-8"
        form.upper = "2e-8"
        let settings = try form.options(sixpack: true)
        XCTAssertEqual(settings.lower, 5e-9)
        XCTAssertEqual(settings.upper, 2e-8)
        let fit = try NonnormalCapability.fit([column], grouping: .size(3), options: settings)
        let sheet = Worksheet(id: 1, name: "Readings", rowCount: x.count, columns: [column])
        let project = SigmaProject(workbook: Workbook(name: sheet.name, sheets: [sheet]), runs: [fit.report(in: sheet)])
        let saved = try XCTUnwrap(SigmaProject.decode(project.encode()).runs.first?.nonnormalCapability)
        XCTAssertEqual(saved.sixpack?.charts.map(\.kind), [.mean, .range])
        let sixpack = try WorkspacePrinting.report(NonnormalCapabilityReport(result: saved, accent: .blue, forExport: true))
        let labels = try XCTUnwrap(sixpack.string).filter { !$0.isWhitespace }
        XCTAssertNil(labels.range(of: #"0[.,]0+…"#, options: .regularExpression), labels)
        XCTAssertEqual(labels.components(separatedBy: "Сигналы:").count - 1, 2)
        XCTAssertTrue(labels.contains("Ppk"))
        let np = try NonparametricCapability.fit([column], options: .init(lower: settings.lower, upper: settings.upper))
        let nonparametric = try WorkspacePrinting.report(NonparametricCapabilityReport(result: np, accent: .blue, forExport: true))
        for pdf in [sixpack, nonparametric] {
            let text = try XCTUnwrap(pdf.string).filter { !$0.isWhitespace }
            for (name, value) in [("LSL", 5e-9), ("USL", 2e-8)] {
                let shown = value.formatted(.number.notation(.scientific).precision(.significantDigits(1...8)))
                XCTAssertTrue(text.contains(name + shown), text)
            }
        }
    }

    func testCapabilityReportsDistinguishTinyScoresFromZero() {
        for digits in [6, 7] {
            func display(_ value: Double?) -> String { NormalCapabilityReport.display(value, digits: digits) }
            XCTAssertEqual(display(nil), "—")
            XCTAssertEqual(display(-0.0), display(0))
            XCTAssertEqual(display(-4.5), (-4.5).formatted())
            for z in [9.201747670412302e-51, Double.leastNonzeroMagnitude] {
                XCTAssertNotEqual(display(-z), display(z))
                XCTAssertNotEqual(display(z), display(0))
                XCTAssertEqual(display(-z), (-z).formatted(.number.notation(.scientific).precision(.significantDigits(1...8))))
            }
            XCTAssertLessThan(display(.greatestFiniteMagnitude).count, 24)
        }
    }

    func testProbabilityColumnOnlyInTestAndModelTables() {
        func table(_ title: String) -> MinitabProjectTable {
            MinitabProjectTable(section: nil, title: title, headers: ["p", "p-value"], rows: [])
        }
        XCTAssertEqual(table("ANOVA").probabilityColumn(generalLinear: true), 0)
        XCTAssertEqual(table("Проверка гипотезы").probabilityColumn(generalLinear: false), 1)
        XCTAssertEqual(table("Критерии равенства дисперсий").probabilityColumn(generalLinear: false), 1)
        XCTAssertNil(table("Данные").probabilityColumn(generalLinear: false))
    }

    func testAssistantProbabilityColumnRespectsSelectedAlpha() {
        for alpha in [0.01, 0.05, 0.10] {
            for (p, sign) in [(alpha.nextDown, "< "), (alpha, ""), (alpha.nextUp, "> ")] {
                let row: [Cell] = [.number(alpha), .number(p), .text("Вывод")]
                let table = MinitabProjectTable(section: nil, title: "Итог проверки",
                                                headers: ["α", "p-value", "Вывод"], rows: [row])
                XCTAssertEqual(table.probabilityColumn(generalLinear: false), 1)
                XCTAssertEqual(row[0].text, row[1].text)
                let label = reportedPValue(p, alpha: row.first?.number) { $0.map { Cell.number($0).text } ?? "—" }
                XCTAssertEqual(label, sign + row[0].text)
            }
        }
        let other = MinitabProjectTable(section: nil, title: "Итог проверки", headers: ["p-value"], rows: [])
        XCTAssertNil(other.probabilityColumn(generalLinear: false))
    }

    func testRegressionPDFKeepsCoefficientsAndANOVAOnBothSidesOfThreshold() throws {
        // M4-rank: the last slope is within 2e-9 of the decision boundary.
        let x: [Double] = [1,1,-1,1,-1,-1,1,-1]
        let delta: [Double] = [-1,1,1,-1,-1,-1,1,1]
        let residual: [Double] = [-1,-1,1,1,-1,1,1,-1]
        let z = x.indices.map { x[$0] + delta[$0] * 0x1p-26 }
        for (amplitude, sign) in [(1.1495991337458071, ">"), (1.1495991567377899, "<")] {
            let y = x.indices.map { 2*x[$0] + amplitude*delta[$0] + residual[$0] }
            let columns = [y,x,z].enumerated().map { j, values in
                Column(id: "C\(j+1)", name: "C\(j+1)", kind: .numeric, values: values.map(Cell.number))
            }
            let sheet = Worksheet(id: 1, name: "W", rowCount: 8, columns: columns)
            let book = Workbook(name: "W", sheets: [sheet])
            for verb in ["REGRESS", "GLM"] {
                let script = "\(verb);\nRESPONSE C1;\nCONTINUOUS C2 C3;\nTERMS C2 C3."
                let output = try SessionCommands.execute(script, workbook: book, sheetID: 1)
                XCTAssertNil(output.issue)
                let project = try SigmaProject.decode(SigmaProject(workbook: book, runs: output.reports).encode())
                let run = try XCTUnwrap(project.runs.first)
                let workspace = Workspace()
                workspace.project = project
                let pdf = try WorkspaceView(workspace: workspace).printResultDocument(run, project: project)
                let text = try XCTUnwrap(pdf.string).filter { !$0.isWhitespace }
                let tables = text.components(separatedBy: "ANOVA")
                XCTAssertEqual(tables.count, 2, verb)
                XCTAssertTrue(tables.first?.contains("VIF") == true && tables.last?.contains("DF") == true, verb)
                // C2 stays above 0.05. Only the last slope (C3) changes sides.
                let boundary = 0.05.formatted(.number.precision(.significantDigits(1...6)))
                for table in tables {
                    let signs = table.components(separatedBy: boundary).dropLast().compactMap(\.last)
                    XCTAssertEqual(String(signs), ">" + sign, verb)
                }
            }
        }
    }

    func testReportedPValuesKeepSideOfRoundedBoundary() {
        for locale in ["ru_RU", "en_US"] {
            for digits in [5, 6, 9] {
                func format(_ p: Double?) -> String {
                    p?.formatted(.number.precision(.significantDigits(1...digits))
                        .locale(Locale(identifier: locale))) ?? "—"
                }
                let boundary = format(0.05)
                XCTAssertEqual(reportedPValue(0.05.nextDown, format: format), "< " + boundary)
                XCTAssertEqual(reportedPValue(0.05.nextUp, format: format), "> " + boundary)
                XCTAssertEqual(reportedPValue(0.05, format: format), boundary)
                XCTAssertEqual(reportedPValue(0.04999, format: format), format(0.04999))
                XCTAssertEqual(reportedPValue(nil, format: format), "—")
            }
        }
    }

    func testAlternativeUsesSelectedRunAndKeepsOtherModelNumbers() throws {
        let runs = ["First", "Other", "Selected"].map {
            AnalysisRun(title: $0, worksheet: "Sheet", worksheetID: 1, inputs: [], parameters: [], metrics: [])
        }
        let ordered = try Workspace.alternativeModels(runs, sourceID: runs[2].id)
        XCTAssertEqual(ordered.map(\.id), [runs[2].id, runs[0].id, runs[1].id])
        XCTAssertEqual(runs.map(\.title), ["First", "Other", "Selected"])
        XCTAssertThrowsError(try Workspace.alternativeModels(runs, sourceID: UUID()))

        var models = runs
        models[0].automaticRegressionObjectID = 1
        models[1].multipleRegressionObjectID = 1
        models[2].automaticRegressionObjectID = 1
        for selected in [0, 2] {
            let scoped = try Workspace.alternativeModels(models, sourceID: models[selected].id)
            XCTAssertEqual(scoped.map(\.id), [models[selected].id, models[1].id])
        }
    }

    func testECDFBrushChecksCurrentFrequencyAfterSparseProjectReopen() throws {
        var book = try DelimitedWorkbook.read(Data("X,Unused,Group,Weight\n1,9,A,2\n2,8,A,1\n3,7,B,1\n".utf8), name: "Frequency")
        try book.sheets[0].deleteColumn(id: "C2")
        let result = try SessionCommands.execute("ECDF C1;\nCONNECT C3;\nFREQUENCY C4.", workbook: book, sheetID: 0)
        XCTAssertNil(result.issue)
        var project = SigmaProject(workbook: book, runs: result.reports)
        try project.workbook.sheets[0].renameColumn(id: "C4", name: "Renamed weight")
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: url) }
        try MinitabProjectWriting.encode(project).write(to: url)
        for reopened in [try SigmaProject.decode(project.encode()), try WorkbookReading.openProject(url)] {
            let run = try XCTUnwrap(reopened.runs.first)
            let plot = try XCTUnwrap(run.minitabTables.flatMap(EmpiricalCDF.init(tables:)))
            var sheet = reopened.workbook.sheets[0]
            let frequencyIndex = try XCTUnwrap(sheet.columns.firstIndex { $0.name == "Renamed weight" })
            func canBrush(_ source: Worksheet) -> Bool {
                EmpiricalCDFView(plot: plot, inputs: run.inputs, brushing: nil,
                                 sourceRowCount: source.rowCount, source: source, run: run).hasCompleteSourceRows
            }
            XCTAssertTrue(canBrush(sheet))
            sheet.columns[frequencyIndex].values[0] = .number(0)
            XCTAssertFalse(canBrush(sheet))
            sheet.columns[frequencyIndex].values[0] = .number(3)
            XCTAssertTrue(canBrush(sheet))
        }
    }

    func testLargeSelectedTablePrintBenchmark() throws {
        guard ProcessInfo.processInfo.environment["SIGMATAB_PRINT_BENCHMARK"] == "1" else {
            throw XCTSkip("Set SIGMATAB_PRINT_BENCHMARK=1 to run the large-table measurement")
        }
        _ = NSApplication.shared
        let rows = (0..<2_000).map { String(format: "Row-%05d", $0) }
        let book = try DelimitedWorkbook.read(Data(("Name\n" + rows.joined(separator: "\n")).utf8), name: "Data")
        let result = try SessionCommands.execute("PRINT C1.", workbook: book, sheetID: 0)
        let run = try XCTUnwrap(result.reports.first)
        let report = SigmaProject.Report(title: "Large table", items: [.init(.output(runID: run.id, selection: .table(0), caption: ""))])
        let project = SigmaProject(workbook: book, runs: [run])
        let workspace = Workspace()
        workspace.project = project
        let start = Date()
        let pdf = try ProjectReportView(report: report, project: project, workspace: workspace, isPrinting: true) { _ in EmptyView() }.printDocument()
        let elapsed = Date().timeIntervalSince(start)
        XCTAssertEqual(pdf.findString("Row-00000", withOptions: []).count, 1)
        XCTAssertEqual(pdf.findString("Row-01999", withOptions: []).count, 1)
        print("PRINT_BENCHMARK rows=2000 pages=\(pdf.pageCount) seconds=\(elapsed)")
    }
    func testReportPrintsAllRowsAndColumnsOfWideSelectedTable() throws {
        _ = NSApplication.shared
        let header = (1...22).map { "V\($0)" }.joined(separator: ",")
        let rows = (0..<110).map { index in
            ([String(format: "A%03d", index)] + (1...20).map { String(format: "M%02d", $0) } + [String(format: "Z%03d", index)]).joined(separator: ",")
        }
        let book = try DelimitedWorkbook.read(Data((header + "\n" + rows.joined(separator: "\n")).utf8), name: "Wide")
        let output = try SessionCommands.execute("PRINT C1-C22.", workbook: book, sheetID: 0)
        XCTAssertNil(output.issue)
        let run = try XCTUnwrap(output.reports.first)
        var project = SigmaProject(workbook: book, runs: [run])
        let report = SigmaProject.Report(title: "Wide table", items: [.init(.output(runID: run.id, selection: .table(0), caption: ""))])
        project.reports = [report]
        let workspace = Workspace()
        workspace.project = project
        let view = ProjectReportView(report: report, project: project, workspace: workspace, isPrinting: true) { _ in EmptyView() }
        let pdf = try view.printDocument()
        for index in 0..<110 {
            for prefix in ["A", "Z"] {
                let value = String(format: "%@%03d", prefix, index)
                let matches = pdf.findString(value, withOptions: []).filter { selection in
                    selection.pages.contains { page in page.bounds(for: .mediaBox).insetBy(dx: 28, dy: 28).contains(selection.bounds(for: page)) }
                }
                XCTAssertEqual(matches.count, 1, value)
            }
        }
        for column in 1...20 {
            let value = String(format: "M%02d", column)
            let matches = pdf.findString(value, withOptions: []).filter { selection in
                selection.pages.contains { page in page.bounds(for: .mediaBox).insetBy(dx: 28, dy: 28).contains(selection.bounds(for: page)) }
            }
            XCTAssertEqual(matches.count, 110, value)
        }
        if let folder = ProcessInfo.processInfo.environment["SIGMATAB_REPORT_ROWS_SAMPLES"] {
            XCTAssertTrue(pdf.write(to: URL(fileURLWithPath: folder).appendingPathComponent("wide.pdf")))
        }
    }
    func testReportPrintsEverySelectedTableRowWithAndWithoutFigure() throws {
        _ = NSApplication.shared
        let rows = (0..<230).map { String(format: "Скважина-%03d,%d", $0, $0 + 1) }
        let book = try DelimitedWorkbook.read(Data(("Name,Value\n" + rows.joined(separator: "\n")).utf8), name: "Data")
        let tableOutput = try SessionCommands.execute("PRINT C1.", workbook: book, sheetID: 0)
        let graphOutput = try SessionCommands.execute("ECDF C2.", workbook: book, sheetID: 0)
        XCTAssertNil(tableOutput.issue)
        XCTAssertNil(graphOutput.issue)
        let tableRun = try XCTUnwrap(tableOutput.reports.first)
        let graphRun = try XCTUnwrap(graphOutput.reports.first)
        for includeFigure in [false, true] {
            var project = SigmaProject(workbook: book, runs: [tableRun, graphRun])
            var items: [SigmaProject.Report.Item] = [.init(.output(runID: tableRun.id, selection: .table(0), caption: "Все строки"))]
            if includeFigure { items.append(.init(.output(runID: graphRun.id, selection: .figure, caption: "График"))) }
            let report = SigmaProject.Report(title: "Отчёт", items: items)
            project.reports = [report]
            let workspace = Workspace()
            workspace.project = project
            let view = ProjectReportView(report: report, project: project, workspace: workspace, isPrinting: true) { _ in EmptyView() }
            let pdf = try view.printDocument()
            XCTAssertGreaterThan(pdf.pageCount, 1)
            let text = try XCTUnwrap(pdf.string)
            let header = try XCTUnwrap(tableRun.minitabTables?.first?.headers.first)
            XCTAssertTrue(pdf.page(at: 0)?.string?.contains("Скважина-000") == true)
            for pageIndex in 0..<pdf.pageCount {
                let page = try XCTUnwrap(pdf.page(at: pageIndex))
                if page.string?.contains("Скважина-") == true {
                    XCTAssertTrue(page.string?.contains(header) == true, "Page \(pageIndex + 1)")
                }
            }
            var nextPosition = text.startIndex
            for index in 0..<230 {
                let value = String(format: "Скважина-%03d", index)
                XCTAssertEqual(text.components(separatedBy: value).count - 1, 1, "\(includeFigure): \(value)")
                let range = try XCTUnwrap(text.range(of: value, range: nextPosition..<text.endIndex))
                nextPosition = range.upperBound
                let contained = pdf.findString(value, withOptions: []).contains { selection in
                    selection.pages.contains { page in page.bounds(for: .mediaBox).insetBy(dx: 28, dy: 28).contains(selection.bounds(for: page)) }
                }
                XCTAssertTrue(contained, "\(includeFigure): \(value)")
            }
            XCTAssertFalse(text.contains("Строки 1–100"))
            if includeFigure {
                let page = try XCTUnwrap(pdf.page(at: pdf.pageCount - 1)?.string)
                XCTAssertTrue(page.contains("График"))
                XCTAssertTrue(page.contains(graphRun.title))
                XCTAssertTrue(page.contains("Value"))
            }
            if let folder = ProcessInfo.processInfo.environment["SIGMATAB_REPORT_ROWS_SAMPLES"] {
                XCTAssertTrue(pdf.write(to: URL(fileURLWithPath: folder).appendingPathComponent(includeFigure ? "table-figure.pdf" : "table.pdf")))
            }
        }
    }
    func testReportPDFPreservesUserUnicodeInBothPrintPaths() throws {
        _ = NSApplication.shared
        let sheet = Worksheet(id: 0, name: "Скважина Aĸ", rowCount: 0, columns: [])
        let book = Workbook(name: "Data", sheets: [sheet])
        let output = try SessionCommands.execute("TWOVARIANCES 8 5 12 1;\nNODEFAULT;\nGINTERVAL.", workbook: book, sheetID: 0)
        XCTAssertNil(output.issue)
        let run = try XCTUnwrap(output.reports.first)
        for includeFigure in [false, true] {
            var project = SigmaProject(workbook: output.workbook, runs: [run])
            var items: [SigmaProject.Report.Item] = [.init(.text("Текст скважины Aĸ"))]
            if includeFigure { items.append(.init(.output(runID: run.id, selection: .figure, caption: "Подпись скважины Aĸ"))) }
            let report = SigmaProject.Report(title: "Отчёт скважины Aĸ", items: items)
            project.reports = [report]
            let workspace = Workspace()
            workspace.project = project
            let view = ProjectReportView(report: report, project: project, workspace: workspace, isPrinting: true) { _ in EmptyView() }
            let pdf = try view.printDocument()
            let text = try XCTUnwrap(pdf.string)
            XCTAssertTrue(text.contains("Отчёт скважины Aĸ"), text)
            XCTAssertTrue(text.contains("Текст скважины Aĸ"), text)
            if includeFigure { XCTAssertTrue(text.contains("Подпись скважины Aĸ"), text) }
            if let folder = ProcessInfo.processInfo.environment["SIGMATAB_REPORT_UNICODE_SAMPLES"] {
                XCTAssertTrue(pdf.write(to: URL(fileURLWithPath: folder).appendingPathComponent(includeFigure ? "figure.pdf" : "text.pdf")))
            }
        }
    }

    func testTableWorksheetAndHistoryPDFPreserveUnicode() throws {
        _ = NSApplication.shared
        let column = Column(id: "C1", name: "Скважина Aĸ", kind: .text, values: [.text("Текст скважины Aĸ")])
        let sheet = Worksheet(id: 0, name: "Скважина Aĸ", rowCount: 1, columns: [column])
        let book = Workbook(name: "Data", sheets: [sheet])
        let result = try SessionCommands.execute("PRINT C1.", workbook: book, sheetID: 0)
        XCTAssertNil(result.issue)
        let docs = [
            ("table", try WorkspacePrinting.report(AnalysisResultsTable(header: ["Скважина Aĸ"], rows: [["Текст скважины Aĸ"]]))),
            ("worksheet", try WorkspacePrinting.worksheet(sheet, options: .init())),
            ("history", try WorkspacePrinting.history(result.history))
        ]
        for (name, pdf) in docs {
            let text = try XCTUnwrap(pdf.string, name)
            XCTAssertTrue(text.contains("Скважина Aĸ"), "\(name): \(text)")
            if name != "history" { XCTAssertTrue(text.contains("Текст скважины Aĸ"), "\(name): \(text)") }
            if let folder = ProcessInfo.processInfo.environment["SIGMATAB_REPORT_UNICODE_SAMPLES"] {
                XCTAssertTrue(pdf.write(to: URL(fileURLWithPath: folder).appendingPathComponent("\(name).pdf")))
            }
        }
    }

    func testLongTablePDFPreservesUnicodeOnEveryPage() throws {
        let rows = (0..<120).map { [String(format: "скважина-%03d Aĸ", $0), String($0)] }
        let pdf = try WorkspacePrinting.report(AnalysisResultsTable(header: ["Скважина Aĸ", "Значение"], rows: rows))
        XCTAssertGreaterThan(pdf.pageCount, 1)
        let text = try XCTUnwrap(pdf.string)
        for row in rows { XCTAssertTrue(text.contains(row[0]), row[0]) }
        XCTAssertFalse(text.contains("сĸважина"))
    }
    func testTwoVarianceSummaryPDFPreservesDistinctUnicodeLabels() throws {
        _ = NSApplication.shared
        let sheet = Worksheet(id: 0, name: "Data", rowCount: 0, columns: [])
        let book = Workbook(name: "Data", sheets: [sheet])
        let output = try SessionCommands.execute("TWOVARIANCES 8 5 12 1;\nNODEFAULT;\nGINTERVAL;\nSNAMES 'Скважина' 'Aĸ'.", workbook: book, sheetID: 0)
        XCTAssertNil(output.issue)
        let summary = try XCTUnwrap(output.reports.first?.twoVarianceSummary)
        let pdf = try WorkspacePrinting.report(TwoVarianceSummaryView(summary: summary))
        XCTAssertTrue(pdf.string?.contains("Скважина") == true)
        XCTAssertTrue(pdf.string?.contains("Aĸ") == true)
        if let folder = ProcessInfo.processInfo.environment["SIGMATAB_PDF_UNICODE_SAMPLES"] {
            XCTAssertTrue(pdf.write(to: URL(fileURLWithPath: folder).appendingPathComponent("labels.pdf")))
        }
    }
    func testReportPrintsTwoVarianceSummary() throws {
        _ = NSApplication.shared
        guard let folder = ProcessInfo.processInfo.environment["MINITAB_TWO_VARIANCES_SAMPLES"] else {
            throw XCTSkip("MINITAB_TWO_VARIANCES_SAMPLES is not set")
        }
        let book = try WorkbookReading.read(URL(fileURLWithPath: folder).appendingPathComponent("HospitalComparison.MWX"))
        let output = try SessionCommands.execute("TWOVARIANCES 'Rating' 'Hospital';\nSTACKED;\nNODEFAULT;\nGINTERVAL.",
                                                 workbook: book, sheetID: book.sheets[0].id)
        XCTAssertNil(output.issue)
        let run = try XCTUnwrap(output.reports.first)
        var project = SigmaProject(workbook: output.workbook, runs: [run])
        let report = SigmaProject.Report(title: "Variance Report", items: [.init(.output(runID: run.id, selection: .figure, caption: "Intervals"))])
        project.reports = [report]
        let workspace = Workspace()
        workspace.project = project
        let view = ProjectReportView(report: report, project: project, workspace: workspace, isPrinting: true) { _ in EmptyView() }
        let pdf = try view.printDocument()
        for text in ["Intervals", "Сводный график сравнения", "Бонетт", "Левен"] {
            XCTAssertTrue(pdf.string?.contains(text) == true, text)
        }
        XCTAssertFalse(pdf.string?.contains("Исходный результат недоступен") == true)
        if let directory = ProcessInfo.processInfo.environment["SIGMATAB_TWOV_EXPORT_SAMPLE"] {
            XCTAssertTrue(pdf.write(to: URL(fileURLWithPath: directory).appendingPathComponent("TWOV-report.pdf")))
        }
    }
    func testReportPrintsEveryBinnedScatterPanel() throws {
        _ = NSApplication.shared
        let book = try DelimitedWorkbook.read(Data("X,Y,Color,Group\n1,2,3,A\n10,4,6,A\n100,6,9,B\n10,8,12,B\n".utf8), name: "Bins")
        let result = try SessionCommands.execute("NPLOT C2*C1;\nBINNED;\nMEAN C3;\nMULTIPLE C4.", workbook: book, sheetID: 0)
        XCTAssertNil(result.issue)
        let run = try XCTUnwrap(result.reports.first)
        var project = SigmaProject(workbook: result.workbook, runs: [run])
        let report = SigmaProject.Report(title: "Bins Report", items: [.init(.output(runID: run.id, selection: .figure, caption: "Bins Caption"))])
        project.reports = [report]
        let workspace = Workspace()
        workspace.project = project
        let view = ProjectReportView(report: report, project: project, workspace: workspace, isPrinting: true) { _ in EmptyView() }
        let pdf = try view.printDocument()
        XCTAssertTrue(pdf.string?.contains("Bins Caption") == true)
        for panel in BinnedScatterPlot.plots(in: try XCTUnwrap(run.minitabTables)) {
            let title = try XCTUnwrap(run.minitabTables?[panel.index].title)
            XCTAssertTrue(pdf.string?.contains(title) == true, title)
        }
        XCTAssertFalse(pdf.string?.contains("Исходный результат недоступен") == true)
        if let directory = ProcessInfo.processInfo.environment["SIGMATAB_REPORT_FIGURE_SAMPLE"] {
            XCTAssertTrue(pdf.write(to: URL(fileURLWithPath: directory).appendingPathComponent("binned-report.pdf")))
        }
    }

    func testBinnedScatterKeepsPanelsTogetherInResultAndWholeReport() throws {
        _ = NSApplication.shared
        let data = "X,Y,Group\n1,2,A\n2,3,B\n3,4,C\n4,5,D\n5,6,E\n6,7,A"
        let book = try DelimitedWorkbook.read(Data(data.utf8), name: "Bins")
        let result = try SessionCommands.execute("NPLOT C2*C1;\nBINNED;\nMULTIPLE C3.", workbook: book, sheetID: 0)
        XCTAssertNil(result.issue)
        let run = try XCTUnwrap(result.reports.first)
        let tables = try XCTUnwrap(run.minitabTables)
        let panels = BinnedScatterPlot.plots(in: tables)
        XCTAssertEqual(panels.count, 5)
        var project = SigmaProject(workbook: book, runs: [run])
        let report = SigmaProject.Report(title: "Panels", items: [
            .init(.analysis(runID: run.id, caption: "End of panels"))
        ])
        project.reports = [report]
        let workspace = Workspace()
        workspace.project = project
        let view = WorkspaceView(workspace: workspace)
        let active = try view.printResultDocument(run, project: project)
        let whole = try view.printProjectReportDocument(report, project: project)
        let last = try XCTUnwrap(whole.page(at: whole.pageCount - 1)?.string)
        XCTAssertTrue(last.contains("End of panels") && last.contains("Число наблюдений"), last)
        for document in [active, whole] {
            let pages = (0..<document.pageCount).compactMap { document.page(at: $0)?.string }
            for panel in panels {
                let title = try XCTUnwrap(tables[panel.index].title)
                let matches = pages.filter { $0.contains(title) }
                XCTAssertEqual(matches.count, 1, title)
                let page = try XCTUnwrap(matches.first)
                XCTAssertTrue(page.contains("Частота"), title)
                XCTAssertTrue(page.contains("Число наблюдений — \(panel.plot.observations)"), title)
            }
        }
    }

    func testReportWithoutSelectedFigureKeepsExistingPrintLayout() throws {
        _ = NSApplication.shared
        let book = try DelimitedWorkbook.read(Data("X\n1\n".utf8), name: "Legacy")
        var project = SigmaProject(workbook: book)
        let report = SigmaProject.Report(title: "Existing Report", items: [.init(.text("Existing text"))])
        project.reports = [report]
        let workspace = Workspace()
        workspace.project = project
        let view = ProjectReportView(report: report, project: project, workspace: workspace, isPrinting: true) { _ in EmptyView() }
        let existing = try WorkspacePrinting.report(view.reportContent)
        let current = try view.printDocument()
        XCTAssertEqual(current.pageCount, existing.pageCount)
        XCTAssertEqual(current.string, existing.string)
    }

    func testReportRefusesToSplitOversizeProtectedGraphic() {
        XCTAssertThrowsError(try WorkspacePrinting.reportParts([.view(AnyView(Color.red.frame(height: 700)), keepTogether: true)])) {
            XCTAssertTrue($0.localizedDescription.contains("не помещается на странице"))
        }
    }

    func testReportPrintsAllECDFLegendGroups() throws {
        _ = NSApplication.shared
        let rows = (0..<11).flatMap { group in ["1,G\(group)", "2,G\(group)"] }
        let book = try DelimitedWorkbook.read(Data((["X,Group"] + rows).joined(separator: "\n").utf8), name: "Groups")
        let result = try SessionCommands.execute("ECDF C1;\nCONNECT C2.", workbook: book, sheetID: 0)
        XCTAssertNil(result.issue)
        let run = try XCTUnwrap(result.reports.first)
        var project = SigmaProject(workbook: result.workbook, runs: [run])
        let report = SigmaProject.Report(title: "Groups", items: [.init(.output(runID: run.id, selection: .figure, caption: ""))])
        project.reports = [report]
        let workspace = Workspace()
        workspace.project = project
        let view = ProjectReportView(report: report, project: project, workspace: workspace, isPrinting: true) { _ in EmptyView() }
        let pdf = try view.printDocument()
        XCTAssertGreaterThanOrEqual(pdf.pageCount, 2)
        for group in 0..<11 { XCTAssertTrue(pdf.string?.contains("Group = G\(group)") == true, "G\(group)") }
    }

    func testECDFManyGroupsAndPercentilesExportBenchmark() throws {
        let mode = ProcessInfo.processInfo.environment["SIGMATAB_ECDF_STRESS"]
        guard mode == "pdf" || mode == "image" else {
            throw XCTSkip("Set SIGMATAB_ECDF_STRESS=pdf or image to measure the 64-group ECDF export")
        }
        _ = NSApplication.shared
        let rows = (1...64).flatMap { group in
            (1...3).map { value in "\(value + group),Group\(String(format: "%02d", group))" }
        }.joined(separator: "\n")
        let book = try DelimitedWorkbook.read(Data(("Value,Group\n" + rows).utf8), name: "Stress")
        let values = (1...50).map(String.init).joined(separator: " ")
        let command = "ECDF C1;\nCONNECT C2;\nDISTRIBUTION C2;\nNORMAL;\nPTILES \(values);\nPSHOW 2."
        let result = try SessionCommands.execute(command, workbook: book, sheetID: 0)
        XCTAssertNil(result.issue)
        let run = try XCTUnwrap(result.reports.first)
        let plot = try XCTUnwrap(run.minitabTables.flatMap(EmpiricalCDF.init(tables:)))
        XCTAssertEqual(plot.series.count, 64)
        XCTAssertTrue(plot.series.allSatisfy { $0.references.count == 50 })
        var project = SigmaProject(workbook: result.workbook, runs: [run])
        let report = SigmaProject.Report(title: "Stress", items: [.init(.output(runID: run.id, selection: .figure, caption: ""))])
        project.reports = [report]
        let workspace = Workspace(); workspace.project = project
        let start = Date()
        if mode == "pdf" {
            let pdf = try ProjectReportView(report: report, project: project, workspace: workspace, isPrinting: true) { _ in EmptyView() }.printDocument()
            let text = try XCTUnwrap(pdf.string)
            let lines = text.components(separatedBy: .newlines)
            let counts = Dictionary(lines.map { ($0, 1) }, uniquingKeysWith: +)
            var expected: [String: Int] = [:]
            for series in plot.series {
                for reference in series.references {
                    let row = "\(series.name) \(Cell.number(reference.point.x).text)"
                    expected[row, default: 0] += 1
                }
            }
            for (row, count) in expected {
                XCTAssertEqual(counts[row, default: 0], count, row)
            }
            print("64x50 PDF pages=\(pdf.pageCount), seconds=\(Date().timeIntervalSince(start))")
        } else {
            let images = try ResultDocumentExport.blocks(for: run, source: .current).compactMap { block in
                if case .image(let data) = block { return data }; return nil
            }
            XCTAssertGreaterThan(images.count, 7)
            print("64x50 image pages=\(images.count), bytes=\(images.reduce(0) { $0 + $1.count }), seconds=\(Date().timeIntervalSince(start))")
        }
    }

    func testReportPaginatesLongReferenceRowsWithoutHiddenCopies() throws {
        _ = NSApplication.shared
        let rows = (0..<80).map { index in
            [String(format: "Ряд-%03d", index) + String(repeating: " длинное", count: index % 5) + " длинное название группы с переносом", String(format: "Value-%03d", index)]
        }
        let pdf = try WorkspacePrinting.reportParts([.textRows(title: "Процентильные линии", headers: ["Ряд", "Значение"], rows: rows)])
        XCTAssertGreaterThan(pdf.pageCount, 1)
        XCTAssertThrowsError(try WorkspacePrinting.reportParts([.textRows(title: "Invalid", headers: ["A", "B", "C"], rows: [["1", "2", "3"]])]))
        let longName = (0..<800).map { String(format: "Name%04d", $0) }.joined(separator: " ")
        let longValue = (0..<500).map { String(format: "Value%04d", $0) }.joined(separator: " ")
        for longRows in [[[longName]], [[longName, longValue], ["NextName", "NextValue"]]] {
            let longPDF = try WorkspacePrinting.reportParts([.textRows(title: "Long", headers: Array(["A", "B"].prefix(longRows[0].count)), rows: longRows)])
            let text = (longPDF.string ?? "").filter { !$0.isWhitespace }
            var previous = text.startIndex
            for index in 0..<800 {
                let token = String(format: "Name%04d", index)
                XCTAssertEqual(text.components(separatedBy: token).count - 1, 1)
                let range = try XCTUnwrap(text.range(of: token))
                XCTAssertGreaterThanOrEqual(range.lowerBound, previous)
                previous = range.upperBound
            }
            if longRows[0].count == 2 {
                if let path = ProcessInfo.processInfo.environment["SIGMATAB_LONG_REFERENCE_PDF"] {
                    XCTAssertTrue(longPDF.write(to: URL(fileURLWithPath: path)))
                }
                previous = text.startIndex
                for index in 0..<500 {
                    let token = String(format: "Value%04d", index)
                    XCTAssertEqual(text.components(separatedBy: token).count - 1, 1)
                    let range = try XCTUnwrap(text.range(of: token))
                    XCTAssertGreaterThanOrEqual(range.lowerBound, previous)
                    previous = range.upperBound
                }
                XCTAssertTrue(text.hasSuffix("NextNameNextValue"))
            }
        }
        let unbroken = String(repeating: "Z", count: 3_000)
        let longPDF = try WorkspacePrinting.reportParts([.textRows(title: "Word", headers: ["A"], rows: [[unbroken]])])
        XCTAssertEqual((longPDF.string ?? "").filter { $0 == "Z" }.count, unbroken.count)
        let joined = (pdf.string ?? "").filter { !$0.isWhitespace }
        XCTAssertEqual(joined.components(separatedBy: "длинноеназваниегруппыспереносом").count - 1, 80)
        for index in 0..<80 {
            let name = String(format: "Ряд-%03d", index)
            let value = String(format: "Value-%03d", index)
            let nameMatches = pdf.findString(name, withOptions: [])
            let valueMatches = pdf.findString(value, withOptions: [])
            XCTAssertEqual(nameMatches.count, 1, name)
            XCTAssertEqual(valueMatches.count, 1, value)
            guard let nameSelection = nameMatches.first, let valueSelection = valueMatches.first,
                  let page = nameSelection.pages.first else { continue }
            XCTAssertEqual(valueSelection.pages.first, page, name)
            let printable = page.bounds(for: .mediaBox).insetBy(dx: 28, dy: 28)
            XCTAssertTrue(printable.contains(nameSelection.bounds(for: page)), name)
            XCTAssertTrue(printable.contains(valueSelection.bounds(for: page)), value)
        }
    }

    func testProjectReportPaginatesImportedMarginalReferencesWithoutHiddenCopies() throws {
        guard let path = ProcessInfo.processInfo.environment["SIGMATAB_D59_NATIVE"] else {
            throw XCTSkip("SIGMATAB_D59_NATIVE is not set")
        }
        _ = NSApplication.shared
        var project = try WorkbookReading.openProject(URL(fileURLWithPath: path))
        let runID = try XCTUnwrap(project.runs.first?.id)
        let labels = (0..<50).map { String(format: "UniqueLabel%03d", $0) + String(repeating: "LongLabel", count: 20) }
        project.runs[0].minitabGraphs?[0].xy?.xReferenceValues = (0..<50).map { 7 + Double($0) / 100 }
        project.runs[0].minitabGraphs?[0].xy?.xReferenceLabels = labels.map { .init(text: $0, color: "931313ff") }
        project.runs[0].minitabGraphs?[0].xy?.yReferenceValues = [11.5, 11.51]
        project.runs[0].minitabGraphs?[0].xy?.yReferenceLabels = [.init(text: "Граница Y первая", color: "0044ccff"), .init(text: "Граница Y вторая", color: "0044ccff")]
        let report = SigmaProject.Report(title: "Отчёт D59", items: [
            .init(.text("Начало отчёта")), .init(.output(runID: runID, selection: .graph(0), caption: "Подпись графика")),
            .init(.text("Конец отчёта"))
        ])
        project.reports = [report]
        let workspace = Workspace(); workspace.project = project
        let pdf = try ProjectReportView(report: report, project: project, workspace: workspace, isPrinting: true) { _ in EmptyView() }.printDocument()
        if let folder = ProcessInfo.processInfo.environment["SIGMATAB_D59_REPORT_OUTPUT"] {
            try XCTUnwrap(pdf.dataRepresentation()).write(to: URL(fileURLWithPath: folder).appendingPathComponent("report.pdf"))
        }
        let text = try XCTUnwrap(pdf.string).filter { !$0.isWhitespace }
        for (index, label) in labels.enumerated() {
            let unique = String(format: "UniqueLabel%03d", index)
            XCTAssertEqual(text.components(separatedBy: unique).count - 1, 1, unique)
            XCTAssertTrue(text.contains(label), unique)
        }
        for value in ["Началоотчёта", "ГраницаYпервая", "ГраницаYвторая", "Подписьграфика", "Конецотчёта"] {
            XCTAssertTrue(text.contains(value), value)
        }
        let start = try XCTUnwrap(text.range(of: "Началоотчёта"))
        let first = try XCTUnwrap(text.range(of: "UniqueLabel000"))
        let last = try XCTUnwrap(text.range(of: "ГраницаYвторая"))
        let caption = try XCTUnwrap(text.range(of: "Подписьграфика"))
        let end = try XCTUnwrap(text.range(of: "Конецотчёта"))
        XCTAssertTrue(start.lowerBound < first.lowerBound && first.lowerBound < last.lowerBound && last.lowerBound < caption.lowerBound && caption.lowerBound < end.lowerBound)
    }

    func testProjectReportMarginalLongLabelAtEveryPageBoundary() throws {
        guard let path = ProcessInfo.processInfo.environment["SIGMATAB_D59_NATIVE"] else { throw XCTSkip("SIGMATAB_D59_NATIVE is not set") }
        _ = NSApplication.shared
        for longIndex in 0..<50 {
            var project = try WorkbookReading.openProject(URL(fileURLWithPath: path))
            let runID = try XCTUnwrap(project.runs.first?.id)
            let labels = (0..<50).map { index in
                String(format: "Reference item %03d", index) + (index == longIndex ? String(repeating: "LongLabel", count: 20) : "")
            }
            project.runs[0].minitabGraphs?[0].xy?.xReferenceValues = (0..<50).map { 7 + Double($0) / 100 }
            project.runs[0].minitabGraphs?[0].xy?.xReferenceLabels = labels.map { .init(text: $0, color: "931313ff") }
            let report = SigmaProject.Report(title: "Отчёт D59", items: [.init(.output(runID: runID, selection: .graph(0), caption: ""))])
            project.reports = [report]
            let workspace = Workspace(); workspace.project = project
            let pdf = try ProjectReportView(report: report, project: project, workspace: workspace, isPrinting: true) { _ in EmptyView() }.printDocument()
            let text = try XCTUnwrap(pdf.string).filter { !$0.isWhitespace }
            XCTAssertTrue(text.contains(labels[longIndex].filter { !$0.isWhitespace }), "Long row \(longIndex)")
        }
    }

    func testActiveResultPaginatesImportedMarginalReferenceLabels() throws {
        guard let path = ProcessInfo.processInfo.environment["SIGMATAB_D59_NATIVE"] else { throw XCTSkip("SIGMATAB_D59_NATIVE is not set") }
        _ = NSApplication.shared
        for longIndex in 0..<50 {
            var project = try WorkbookReading.openProject(URL(fileURLWithPath: path))
            let labels = (0..<50).map { index in
                String(format: "Active reference %03d", index) + (index == longIndex ? String(repeating: "LongLabel", count: 20) : "")
            }
            project.runs[0].minitabGraphs?[0].xy?.xReferenceValues = (0..<50).map { 7 + Double($0) / 100 }
            project.runs[0].minitabGraphs?[0].xy?.xReferenceLabels = labels.map { .init(text: $0, color: "931313ff") }
            let run = try XCTUnwrap(project.runs.first)
            let workspace = Workspace(); workspace.project = project
            let pdf = try WorkspaceView(workspace: workspace).printResultDocument(run, project: project)
            let text = try XCTUnwrap(pdf.string).filter { !$0.isWhitespace }
            XCTAssertTrue(text.contains(labels[longIndex].filter { !$0.isWhitespace }), "Long row \(longIndex)")
            for label in labels {
                let name = String(label.prefix(20)).filter { !$0.isWhitespace }
                XCTAssertEqual(text.components(separatedBy: name).count - 1, 1, "\(longIndex): \(name)")
            }
        }
    }

    func testProjectReportPaginatesWholeImportedMarginalAnalysis() throws {
        guard let path = ProcessInfo.processInfo.environment["SIGMATAB_D59_NATIVE"] else { throw XCTSkip("SIGMATAB_D59_NATIVE is not set") }
        _ = NSApplication.shared
        for longIndex in 0..<50 {
            var project = try WorkbookReading.openProject(URL(fileURLWithPath: path))
            let labels = (0..<50).map { index in
                String(format: "Analysis reference %03d", index) + (index == longIndex ? String(repeating: "LongLabel", count: 20) : "")
            }
            project.runs[0].minitabGraphs?[0].xy?.xReferenceValues = (0..<50).map { 7 + Double($0) / 100 }
            project.runs[0].minitabGraphs?[0].xy?.xReferenceLabels = labels.map { .init(text: $0, color: "931313ff") }
            let run = try XCTUnwrap(project.runs.first)
            let report = SigmaProject.Report(title: "Отчёт D59", items: [
                .init(.text("До анализа")), .init(.analysis(runID: run.id, caption: "Подпись анализа")), .init(.text("После анализа"))
            ])
            project.reports = [report]
            let workspace = Workspace(); workspace.project = project
            let pdf = try WorkspaceView(workspace: workspace).printProjectReportDocument(report, project: project)
            let text = try XCTUnwrap(pdf.string).filter { !$0.isWhitespace }
            XCTAssertTrue(text.contains(labels[longIndex].filter { !$0.isWhitespace }), "Long row \(longIndex)")
            XCTAssertTrue(text.contains("Подписьанализа"), text)
            let before = try XCTUnwrap(text.range(of: "Доанализа"))
            let first = try XCTUnwrap(text.range(of: "Analysisreference000"))
            let caption = try XCTUnwrap(text.range(of: "Подписьанализа"))
            let after = try XCTUnwrap(text.range(of: "Послеанализа"))
            XCTAssertTrue(before.lowerBound < first.lowerBound && first.lowerBound < caption.lowerBound && caption.lowerBound < after.lowerBound)
        }
    }

    func testProjectReportCombinesAnalysesAndSelectedGraphInOrder() throws {
        guard let path = ProcessInfo.processInfo.environment["SIGMATAB_D59_NATIVE"] else { throw XCTSkip("SIGMATAB_D59_NATIVE is not set") }
        _ = NSApplication.shared
        var project = try WorkbookReading.openProject(URL(fileURLWithPath: path))
        project.runs[0].minitabGraphs?[0].xy?.xReferenceValues = [7, 7.05]
        project.runs[0].minitabGraphs?[0].xy?.xReferenceLabels = [.init(text: "Alpha one", color: "931313ff"), .init(text: "Alpha two", color: "931313ff")]
        var second = project.runs[0]
        second.id = UUID()
        second.minitabGraphs?[0].xy?.xReferenceLabels = [.init(text: "Beta one", color: "0044ccff"), .init(text: "Beta two", color: "0044ccff")]
        project.runs.append(second)
        let first = project.runs[0]
        let report = SigmaProject.Report(title: "Mixed report", items: [
            .init(.text("Before all")), .init(.analysis(runID: first.id, caption: "First caption")),
            .init(.output(runID: second.id, selection: .graph(0), caption: "Graph caption")),
            .init(.analysis(runID: second.id, caption: "Second caption")), .init(.text("After all"))
        ])
        project.reports = [report]
        let workspace = Workspace(); workspace.project = project
        let pdf = try WorkspaceView(workspace: workspace).printProjectReportDocument(report, project: project)
        let text = try XCTUnwrap(pdf.string)
        for (value, count) in [("Alpha one", 1), ("Alpha two", 1), ("Beta one", 2), ("Beta two", 2)] {
            XCTAssertEqual(text.components(separatedBy: value).count - 1, count, value)
        }
        var position = text.startIndex
        for value in ["Before all", "Alpha one", "First caption", "Beta one", "Graph caption", "Beta one", "Second caption", "After all"] {
            let range = try XCTUnwrap(text.range(of: value, range: position..<text.endIndex), value)
            position = range.upperBound
        }
    }

    func testProjectReportPaginatesMaximumWholeMarginalAnalysis() throws {
        guard ProcessInfo.processInfo.environment["SIGMATAB_D59_REPORT_STRESS"] == "1",
              let path = ProcessInfo.processInfo.environment["SIGMATAB_D59_NATIVE"] else {
            throw XCTSkip("Set SIGMATAB_D59_REPORT_STRESS=1 and SIGMATAB_D59_NATIVE")
        }
        _ = NSApplication.shared
        var project = try WorkbookReading.openProject(URL(fileURLWithPath: path))
        let labels = (0..<2048).map { String(format: "AnalysisStress%04d", $0) }
        project.runs[0].minitabGraphs?[0].xy?.xReferenceValues = (0..<2048).map { 7 + Double($0) / 100_000 }
        project.runs[0].minitabGraphs?[0].xy?.xReferenceLabels = labels.map { .init(text: $0, color: "931313ff") }
        let run = try XCTUnwrap(project.runs.first)
        let report = SigmaProject.Report(title: "D59", items: [.init(.analysis(runID: run.id, caption: "Final caption"))])
        project.reports = [report]
        let workspace = Workspace(); workspace.project = project
        let start = Date()
        let pdf = try WorkspaceView(workspace: workspace).printProjectReportDocument(report, project: project)
        let text = try XCTUnwrap(pdf.string)
        for label in labels { XCTAssertEqual(text.components(separatedBy: label).count - 1, 1, label) }
        XCTAssertEqual(text.components(separatedBy: "Final caption").count - 1, 1)
        for index in 0..<pdf.pageCount {
            let page = try XCTUnwrap(pdf.page(at: index))
            XCTAssertFalse((page.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, "Empty page \(index + 1)")
        }
        print("D59 whole analysis: \(labels.count) labels, \(pdf.pageCount) pages, \(Date().timeIntervalSince(start)) seconds")
    }

    func testActiveResultPrintPreservesMultipleGraphsAndTables() throws {
        guard let path = ProcessInfo.processInfo.environment["SIGMATAB_D59_NATIVE"] else { throw XCTSkip("SIGMATAB_D59_NATIVE is not set") }
        _ = NSApplication.shared
        var project = try WorkbookReading.openProject(URL(fileURLWithPath: path))
        let native = try XCTUnwrap(project.runs.first?.minitabGraphs?.first)
        var first = MinitabProjectGraph(title: "Graph One")
        first.xy = native.xy; first.histograms = native.histograms; first.marginalHistogram = true
        first.xy?.xReferenceValues = [7, 7.05]
        first.xy?.xReferenceLabels = [.init(text: "Первая A", color: "931313ff"), .init(text: "Первая B", color: "931313ff")]
        var second = MinitabProjectGraph(title: "Graph Two")
        second.xy = first.xy; second.histograms = first.histograms; second.marginalHistogram = true
        second.xy?.xReferenceLabels = [.init(text: "Вторая A", color: "0044ccff"), .init(text: "Вторая B", color: "0044ccff")]
        var third = MinitabProjectGraph(title: "Graph Three")
        third.xy = first.xy; third.histograms = first.histograms; third.marginalHistogram = true
        third.xy?.xReferenceValues = [7]
        third.xy?.xReferenceLabels = [.init(text: "Одиночная метка", color: "515151ff")]
        project.runs[0].minitabGraphs = [first, second, third]
        project.runs[0].minitabTables = [.init(section: "Проверка таблицы", title: nil, headers: ["Данные"], rows: [[.text("Уникальная ячейка")]])]
        let run = try XCTUnwrap(project.runs.first)
        let workspace = Workspace(); workspace.project = project
        let pdf = try WorkspaceView(workspace: workspace).printResultDocument(run, project: project)
        let text = try XCTUnwrap(pdf.string)
        for item in ["Первая A", "Первая B", "Вторая A", "Вторая B", "Одиночная метка", "Уникальная ячейка"] {
            XCTAssertEqual(text.components(separatedBy: item).count - 1, 1, item)
        }
        let graphOne = try XCTUnwrap(text.range(of: "Graph One"))
        let labelOne = try XCTUnwrap(text.range(of: "Первая A"))
        let graphTwo = try XCTUnwrap(text.range(of: "Graph Two"))
        let labelTwo = try XCTUnwrap(text.range(of: "Вторая A"))
        let graphThree = try XCTUnwrap(text.range(of: "Graph Three"))
        let table = try XCTUnwrap(text.range(of: "Уникальная ячейка"))
        XCTAssertTrue(graphOne.lowerBound < labelOne.lowerBound && labelOne.lowerBound < graphTwo.lowerBound && graphTwo.lowerBound < labelTwo.lowerBound && labelTwo.lowerBound < graphThree.lowerBound && graphThree.lowerBound < table.lowerBound)
        for title in ["Graph One", "Graph Two", "Graph Three"] {
            let selection = try XCTUnwrap(pdf.findString(title, withOptions: []).first)
            let page = try XCTUnwrap(selection.pages.first)
            let pageText = try XCTUnwrap(page.string)
            XCTAssertTrue(pageText.contains("C1") && pageText.contains("C2") && pageText.contains("Число наблюдений — 24"), title)
            if title == "Graph One" { XCTAssertTrue(pageText.contains(run.title), pageText) }
        }
        if let folder = ProcessInfo.processInfo.environment["SIGMATAB_D59_ACTIVE_OUTPUT"] {
            try XCTUnwrap(pdf.dataRepresentation()).write(to: URL(fileURLWithPath: folder).appendingPathComponent("active-multiple.pdf"))
        }
    }

    func testActiveResultPrintWithoutReferenceListKeepsGraph() throws {
        guard let path = ProcessInfo.processInfo.environment["SIGMATAB_D59_NATIVE"] else { throw XCTSkip("SIGMATAB_D59_NATIVE is not set") }
        _ = NSApplication.shared
        let project = try WorkbookReading.openProject(URL(fileURLWithPath: path))
        let run = try XCTUnwrap(project.runs.first)
        let workspace = Workspace(); workspace.project = project
        let pdf = try WorkspaceView(workspace: workspace).printResultDocument(run, project: project)
        let text = try XCTUnwrap(pdf.string)
        XCTAssertTrue(text.contains(run.title) && text.contains("C1") && text.contains("C2") && text.contains("Число наблюдений — 24"), text)
        XCTAssertFalse(text.contains("Подписи опорных линий"), text)
    }

    func testImportedGraphCyrillicTitleExtractsExactlyFromPDF() throws {
        guard let path = ProcessInfo.processInfo.environment["SIGMATAB_D59_NATIVE"] else { throw XCTSkip("SIGMATAB_D59_NATIVE is not set") }
        _ = NSApplication.shared
        var project = try WorkbookReading.openProject(URL(fileURLWithPath: path))
        let native = try XCTUnwrap(project.runs.first?.minitabGraphs?.first)
        var graph = MinitabProjectGraph(title: "Второй график проверки")
        graph.xy = native.xy; graph.histograms = native.histograms; graph.marginalHistogram = true
        graph.tables = [.init(section: nil, title: "Таблица проверки", headers: ["Ссылка"], rows: [])]
        project.runs[0].minitabGraphs = [graph]
        let run = try XCTUnwrap(project.runs.first)
        let report = SigmaProject.Report(title: "D59", items: [.init(.output(runID: run.id, selection: .graph(0), caption: ""))])
        project.reports = [report]
        let workspace = Workspace(); workspace.project = project
        let documents = [
            try WorkspacePrinting.report(MinitabImportedGraphView(graph: graph)),
            try WorkspaceView(workspace: workspace).printResultDocument(run, project: project),
            try WorkspaceView(workspace: workspace).printProjectReportDocument(report, project: project)
        ]
        for (index, pdf) in documents.enumerated() {
            let text = pdf.string ?? ""
            for value in [graph.title, "Таблица проверки", "Ссылка"] { XCTAssertTrue(text.contains(value), text) }
            if let folder = ProcessInfo.processInfo.environment["SIGMATAB_D59_CYRILLIC_OUTPUT"] {
                try XCTUnwrap(pdf.dataRepresentation()).write(to: URL(fileURLWithPath: folder).appendingPathComponent("title-\(index).pdf"))
            }
        }
    }

    func testActiveResultPaginatesMaximumImportedMarginalReferences() throws {
        guard ProcessInfo.processInfo.environment["SIGMATAB_D59_REPORT_STRESS"] == "1",
              let path = ProcessInfo.processInfo.environment["SIGMATAB_D59_NATIVE"] else {
            throw XCTSkip("Set SIGMATAB_D59_REPORT_STRESS=1 and SIGMATAB_D59_NATIVE")
        }
        _ = NSApplication.shared
        var project = try WorkbookReading.openProject(URL(fileURLWithPath: path))
        let labels = (0..<2048).map { String(format: "ActiveStress%04d", $0) }
        project.runs[0].minitabGraphs?[0].xy?.xReferenceValues = (0..<2048).map { 7 + Double($0) / 100_000 }
        project.runs[0].minitabGraphs?[0].xy?.xReferenceLabels = labels.map { .init(text: $0, color: "931313ff") }
        let run = try XCTUnwrap(project.runs.first)
        let workspace = Workspace(); workspace.project = project
        let start = Date()
        let pdf = try WorkspaceView(workspace: workspace).printResultDocument(run, project: project)
        let text = try XCTUnwrap(pdf.string)
        for label in labels { XCTAssertEqual(text.components(separatedBy: label).count - 1, 1, label) }
        for index in 0..<pdf.pageCount {
            let page = try XCTUnwrap(pdf.page(at: index))
            XCTAssertFalse((page.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, "Empty page \(index + 1)")
        }
        print("D59 active result: \(labels.count) labels, \(pdf.pageCount) pages, \(Date().timeIntervalSince(start)) seconds")
    }

    func testProjectReportSplitsReferenceLabelLargerThanPage() throws {
        guard let path = ProcessInfo.processInfo.environment["SIGMATAB_D59_NATIVE"] else { throw XCTSkip("SIGMATAB_D59_NATIVE is not set") }
        _ = NSApplication.shared
        var project = try WorkbookReading.openProject(URL(fileURLWithPath: path))
        let runID = try XCTUnwrap(project.runs.first?.id)
        project.runs[0].minitabGraphs?[0].xy?.xReferenceValues = [7, 7.05, 7.1]
        let label = (0..<3000).map { String(format: "Reference%04d", $0) }.joined(separator: " ")
        project.runs[0].minitabGraphs?[0].xy?.xReferenceLabels = [
            .init(text: "BeforeOversize", color: "931313ff"), .init(text: label, color: "931313ff"),
            .init(text: "AfterOversize", color: "008000ff")
        ]
        let yLabel = (0..<1000).map { String(format: "СерияЁж%04d", $0) }.joined(separator: " ")
        project.runs[0].minitabGraphs?[0].xy?.yReferenceValues = [11.5]
        project.runs[0].minitabGraphs?[0].xy?.yReferenceLabels = [.init(text: yLabel, color: "0044ccff")]
        let report = SigmaProject.Report(title: "D59", items: [.init(.output(runID: runID, selection: .graph(0), caption: ""))])
        project.reports = [report]
        let workspace = Workspace(); workspace.project = project
        let pdf = try ProjectReportView(report: report, project: project, workspace: workspace, isPrinting: true) { _ in EmptyView() }.printDocument()
        let run = try XCTUnwrap(project.runs.first)
        let active = try WorkspaceView(workspace: workspace).printResultDocument(run, project: project)
        let whole = SigmaProject.Report(title: "Whole", items: [.init(.analysis(runID: runID, caption: ""))])
        let analysis = try WorkspaceView(workspace: workspace).printProjectReportDocument(whole, project: project)
        for document in [pdf, active, analysis] {
            let text = try XCTUnwrap(document.string).filter { !$0.isWhitespace }
            XCTAssertTrue(text.contains(label.filter { !$0.isWhitespace }))
            XCTAssertTrue(text.contains(yLabel.filter { !$0.isWhitespace }))
            XCTAssertEqual(text.components(separatedBy: "Reference").count - 1, 3000)
            XCTAssertEqual(text.components(separatedBy: "СерияЁж").count - 1, 1000)
            let before = try XCTUnwrap(text.range(of: "BeforeOversize"))
            let body = try XCTUnwrap(text.range(of: "Reference0000"))
            let after = try XCTUnwrap(text.range(of: "AfterOversize"))
            let yBody = try XCTUnwrap(text.range(of: "СерияЁж0000"))
            XCTAssertTrue(before.lowerBound < body.lowerBound && body.lowerBound < after.lowerBound && after.lowerBound < yBody.lowerBound)
            XCTAssertGreaterThan(document.pageCount, 1)
        }
        for index in 0..<pdf.pageCount {
            let page = try XCTUnwrap(pdf.page(at: index))
            let pageText = (page.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            XCTAssertFalse(pageText.isEmpty, "Empty page \(index + 1)")
            if index > 0 {
                XCTAssertTrue(["X ·", "Y ·", "Reference", "СерияЁж"].contains { pageText.hasPrefix($0) }, "Page \(index + 1): \(pageText.prefix(30))")
            }
        }
        if let folder = ProcessInfo.processInfo.environment["SIGMATAB_D59_OVERSIZE_OUTPUT"] {
            try XCTUnwrap(pdf.dataRepresentation()).write(to: URL(fileURLWithPath: folder).appendingPathComponent("oversize.pdf"))
            print("D59 oversized references: \(pdf.pageCount) pages")
        }
    }

    func testPrintSplitsUnbrokenAndNewlineHeavyColoredRows() throws {
        _ = NSApplication.shared
        let unbroken = String(repeating: "Unbroken", count: 2000)
        let lines = (0..<800).map { String(format: "Line%04d", $0) }.joined(separator: "\n")
        let pdf = try WorkspacePrinting.reportParts([.coloredTextRows([(text: unbroken, color: .red), (text: lines, color: .blue)])])
        let text = try XCTUnwrap(pdf.string).filter { !$0.isWhitespace }
        XCTAssertTrue(text.contains(unbroken))
        XCTAssertTrue(text.contains(lines.filter { !$0.isWhitespace }))
        XCTAssertEqual(text.components(separatedBy: "Unbroken").count - 1, 2000)
        XCTAssertEqual(text.components(separatedBy: "Line").count - 1, 800)
        XCTAssertGreaterThan(pdf.pageCount, 2)
    }

    func testProjectReportPaginatesMaximumImportedMarginalReferences() throws {
        guard ProcessInfo.processInfo.environment["SIGMATAB_D59_REPORT_STRESS"] == "1",
              let path = ProcessInfo.processInfo.environment["SIGMATAB_D59_NATIVE"] else {
            throw XCTSkip("Set SIGMATAB_D59_REPORT_STRESS=1 and SIGMATAB_D59_NATIVE")
        }
        _ = NSApplication.shared
        var project = try WorkbookReading.openProject(URL(fileURLWithPath: path))
        let runID = try XCTUnwrap(project.runs.first?.id)
        let labels = (0..<2048).map { String(format: "StressLabel%04d", $0) }
        project.runs[0].minitabGraphs?[0].xy?.xReferenceValues = (0..<2048).map { 7 + Double($0) / 100_000 }
        project.runs[0].minitabGraphs?[0].xy?.xReferenceLabels = labels.map { .init(text: $0, color: "931313ff") }
        let report = SigmaProject.Report(title: "D59", items: [.init(.output(runID: runID, selection: .graph(0), caption: ""))])
        project.reports = [report]
        let workspace = Workspace(); workspace.project = project
        let start = Date()
        let pdf = try ProjectReportView(report: report, project: project, workspace: workspace, isPrinting: true) { _ in EmptyView() }.printDocument()
        let text = try XCTUnwrap(pdf.string)
        for label in labels { XCTAssertEqual(text.components(separatedBy: label).count - 1, 1, label) }
        print("D59 report: \(labels.count) labels, \(pdf.pageCount) pages, \(Date().timeIntervalSince(start)) seconds")
    }

    func testMarginalPlotPDFPreservesCyrillicSubtitleAndFootnote() throws {
        _ = NSApplication.shared
        let book = try DelimitedWorkbook.read(Data("Скважина,Отклик\n1,4\n2,5\n3,6\n".utf8), name: "Figures")
        let output = try SessionCommands.execute("MARGPLOT C2 * C1;\nSUBTITLE \"Подзаголовок\";\nFOOTNOTE \"Сноска\".", workbook: book, sheetID: 0)
        XCTAssertNil(output.issue)
        let run = try XCTUnwrap(output.reports.first)
        var project = SigmaProject(workbook: output.workbook, runs: [run])
        let report = SigmaProject.Report(title: "Отчёт", items: [.init(.output(runID: run.id, selection: .figure, caption: ""))])
        project.reports = [report]
        let workspace = Workspace(); workspace.project = project
        let pdf = try ProjectReportView(report: report, project: project, workspace: workspace, isPrinting: true) { _ in EmptyView() }.printDocument()
        if let folder = ProcessInfo.processInfo.environment["SIGMATAB_SYSTEM_FONT_SAMPLE"] {
            XCTAssertTrue(pdf.write(to: URL(fileURLWithPath: folder).appendingPathComponent("marginal.pdf")))
        }
        let text = try XCTUnwrap(pdf.string)
        XCTAssertTrue(text.contains("Подзаголовок"), "Extracted PDF text: \(text)")
        XCTAssertTrue(text.contains("Сноска"), "Extracted PDF text: \(text)")
        XCTAssertTrue(text.contains("Скважина"), "Extracted PDF text: \(text)")
        XCTAssertTrue(text.contains("Отклик"), "Extracted PDF text: \(text)")
    }

    func testECDFReportPDFPreservesCyrillicAnnotationsAndLegend() throws {
        _ = NSApplication.shared
        let book = try DelimitedWorkbook.read(Data("Отклик,Группа\n1,Скважина А\n2,Скважина Б\n3,Скважина А\n4,Скважина Б\n".utf8), name: "ECDF")
        for (name, options) in [("unfitted", ""), ("fitted", "DISTRIBUTION C2;\nNORMAL;\nPTILES 25 75;\n")] {
            let output = try SessionCommands.execute("ECDF C1;\nCONNECT C2;\n\(options)SUBTITLE 'Подзаголовок';\nFOOTNOTE 'Сноска'.", workbook: book, sheetID: 0)
            XCTAssertNil(output.issue)
            let run = try XCTUnwrap(output.reports.first)
            var project = SigmaProject(workbook: output.workbook, runs: [run])
            let report = SigmaProject.Report(title: "Отчёт", items: [.init(.output(runID: run.id, selection: .figure, caption: ""))])
            project.reports = [report]
            let workspace = Workspace(); workspace.project = project
            let pdf = try ProjectReportView(report: report, project: project, workspace: workspace, isPrinting: true) { _ in EmptyView() }.printDocument()
            if let folder = ProcessInfo.processInfo.environment["SIGMATAB_ECDF_UNICODE_SAMPLE"] {
                XCTAssertTrue(pdf.write(to: URL(fileURLWithPath: folder).appendingPathComponent("ecdf-\(name).pdf")))
            }
            let text = try XCTUnwrap(pdf.string)
            for label in ["Подзаголовок", "Сноска", "Отклик", "Скважина А", "Скважина Б"] {
                XCTAssertTrue(text.contains(label), "\(name), missing \(label): \(text)")
            }
        }
    }

    func testECDFPDFKeepsLongCyrillicLegendNamesOnPage() throws {
        _ = NSApplication.shared
        let rows = (1...4).flatMap { group in
            (1...2).map { value in "\(value),Скважина \(group) " + String(repeating: "очень длинное ", count: 12) + "название участка" }
        }
        let book = try DelimitedWorkbook.read(Data((["X,Группа"] + rows).joined(separator: "\n").utf8), name: "ECDF")
        let output = try SessionCommands.execute("ECDF C1;\nCONNECT C2.", workbook: book, sheetID: 0)
        XCTAssertNil(output.issue)
        let run = try XCTUnwrap(output.reports.first)
        let plot = try XCTUnwrap(run.minitabTables.flatMap(EmpiricalCDF.init(tables:)))
        let pdf = try WorkspacePrinting.report(EmpiricalCDFView(plot: plot, inputs: run.inputs, brushing: nil))
        if let folder = ProcessInfo.processInfo.environment["SIGMATAB_ECDF_LONG_LEGEND_SAMPLE"] {
            XCTAssertTrue(pdf.write(to: URL(fileURLWithPath: folder).appendingPathComponent("long-legend.pdf")))
        }
        for group in 1...4 {
            let label = "Скважина \(group)"
            let matches = pdf.findString(label, withOptions: [])
            XCTAssertEqual(matches.count, 1, label)
            guard let match = matches.first, let page = match.pages.first else { continue }
            XCTAssertTrue(page.bounds(for: .mediaBox).insetBy(dx: 28, dy: 28).contains(match.bounds(for: page)), label)
            let normalized = try XCTUnwrap(page.string).filter { !$0.isWhitespace }
            let complete = "Скважина\(group)" + String(repeating: "оченьдлинное", count: 12) + "названиеучастка"
            XCTAssertEqual(normalized.components(separatedBy: complete).count - 1, 1, label)
        }
        let suffixes = pdf.findString("название участка", withOptions: [])
        XCTAssertEqual(suffixes.count, 4)
        for suffix in suffixes {
            let page = try XCTUnwrap(suffix.pages.first)
            XCTAssertTrue(page.bounds(for: .mediaBox).insetBy(dx: 28, dy: 28).contains(suffix.bounds(for: page)))
        }
    }

    func testGroupedScatterPDFPreservesCyrillicLegend() throws {
        _ = NSApplication.shared
        let book = try DelimitedWorkbook.read(Data("X,Y,Группа\n1,4,Скважина А\n2,5,Скважина Б\n3,6,Скважина А\n".utf8), name: "Figures")
        let output = try SessionCommands.execute("PLOT C2*C1;\nSYMBOL C3.", workbook: book, sheetID: 0)
        XCTAssertNil(output.issue)
        let plot = try XCTUnwrap(output.reports.first?.minitabTables.flatMap(MarginalPlot.init(tables:)))
        let pdf = try WorkspacePrinting.report(MarginalPlotView(plot: plot, accent: .blue, isDocumentImage: true))
        let text = try XCTUnwrap(pdf.string)
        XCTAssertTrue(text.contains("Скважина А"), "Extracted PDF text: \(text)")
        XCTAssertTrue(text.contains("Скважина Б"), "Extracted PDF text: \(text)")
    }

    func testReportPaginatesWrappedRowsAfterFigure() throws {
        _ = NSApplication.shared
        let rows = (0..<65).map { index in
            [String(format: "Ряд-%03d", index) + String(repeating: " длинное название", count: index % 4), String(format: "Value-%03d", index)]
        }
        let pdf = try WorkspacePrinting.reportParts([
            .view(AnyView(Text("Figure").font(.custom("Helvetica", size: 12)).frame(height: 180)), keepTogether: true),
            .textRows(title: "Список", headers: ["Ряд", "Значение"], rows: rows)
        ])
        XCTAssertGreaterThan(pdf.pageCount, 1)
        XCTAssertTrue(pdf.page(at: 0)?.string?.contains("Figure") == true)
        XCTAssertTrue(pdf.page(at: 0)?.string?.contains("Value-000") == true)
        for index in rows.indices {
            let name = String(format: "Ряд-%03d", index)
            let value = String(format: "Value-%03d", index)
            let names = pdf.findString(name, withOptions: [])
            let values = pdf.findString(value, withOptions: [])
            XCTAssertEqual(names.count, 1, name)
            XCTAssertEqual(values.count, 1, value)
            guard let nameSelection = names.first, let valueSelection = values.first,
                  let page = nameSelection.pages.first else { continue }
            XCTAssertEqual(valueSelection.pages.first, page, name)
            let printable = page.bounds(for: .mediaBox).insetBy(dx: 28, dy: 28)
            XCTAssertTrue(printable.contains(nameSelection.bounds(for: page)), name)
            XCTAssertTrue(printable.contains(valueSelection.bounds(for: page)), value)
        }
    }

    func testReportPrintsReferenceListsForEachECDFPanel() throws {
        _ = NSApplication.shared
        let book = try DelimitedWorkbook.read(Data("X,Y\n1,101\n2,102\n3,103\n4,104\n".utf8), name: "Panels")
        let result = try SessionCommands.execute("ECDF C1 C2;\nPANEL;\nDISTRIBUTION;\nNORMAL;\nPTILES 25 75;\nPSHOW 2.", workbook: book, sheetID: 0)
        XCTAssertNil(result.issue)
        let run = try XCTUnwrap(result.reports.first)
        let panels = EmpiricalCDF.panels(in: try XCTUnwrap(run.minitabTables))
        XCTAssertEqual(panels.count, 2)
        var project = SigmaProject(workbook: result.workbook, runs: [run])
        let report = SigmaProject.Report(title: "Panels", items: [.init(.output(runID: run.id, selection: .figure, caption: ""))])
        project.reports = [report]
        let workspace = Workspace(); workspace.project = project
        let pdf = try ProjectReportView(report: report, project: project, workspace: workspace, isPrinting: true) { _ in EmptyView() }.printDocument()
        let lines = (pdf.string ?? "").components(separatedBy: .newlines)
        for panel in panels {
            let labels = ECDFReferenceLabels.visible(in: panel.plot)
            XCTAssertEqual(labels.count, 2)
            for label in labels { XCTAssertEqual(lines.filter { $0 == label.text }.count, 1, label.text) }
        }
    }

    func testReportPrintsFiftyECDFPercentileLabelsWithoutLoss() throws {
        _ = NSApplication.shared
        let book = try DelimitedWorkbook.read(Data("X\n1\n2\n3\n4\n".utf8), name: "Percentiles")
        let values = (1...50).map(String.init).joined(separator: " ")
        let command = "ECDF C1;\nDISTRIBUTION;\nNORMAL;\nPTILES \(values);\nPSHOW 2."
        let result = try SessionCommands.execute(command, workbook: book, sheetID: 0)
        XCTAssertNil(result.issue)
        let run = try XCTUnwrap(result.reports.first)
        let plot = try XCTUnwrap(run.minitabTables.flatMap(EmpiricalCDF.init(tables:)))
        XCTAssertEqual(plot.series.first?.references.count, 50)
        var project = SigmaProject(workbook: result.workbook, runs: [run])
        let report = SigmaProject.Report(title: "Percentiles", items: [.init(.output(runID: run.id, selection: .figure, caption: ""))])
        project.reports = [report]
        let workspace = Workspace(); workspace.project = project
        let view = ProjectReportView(report: report, project: project, workspace: workspace, isPrinting: true) { _ in EmptyView() }
        let pdf = try view.printDocument()
        let text = try XCTUnwrap(pdf.string)
        XCTAssertTrue(text.contains("Процентильные линии"), text)
        for reference in try XCTUnwrap(plot.series.first?.references) {
            XCTAssertTrue(text.contains(Cell.number(reference.point.x).text), text)
        }
        let blocks = try ResultDocumentExport.blocks(for: run, source: .current)
        let images = blocks.compactMap { if case .image(let data) = $0 { return data }; return nil }
        XCTAssertGreaterThan(images.count, 1)
        if let directory = ProcessInfo.processInfo.environment["SIGMATAB_ECDF_COLLISION_SAMPLE"] {
            let folder = URL(fileURLWithPath: directory)
            XCTAssertTrue(pdf.write(to: folder.appendingPathComponent("fifty.pdf")))
            for (index, image) in images.enumerated() {
                try image.write(to: folder.appendingPathComponent("fifty-\(index + 1).png"), options: .withoutOverwriting)
            }
        }
    }

    func testReportPrintsSelectedECDFAndMarginalFigures() throws {
        _ = NSApplication.shared
        let book = try DelimitedWorkbook.read(Data("X,Y,Group\n1,4,A\n2,5,A\n3,6,B\n4,7,B\n".utf8), name: "Figures")
        for (index, command) in ["ECDF C1.", "ECDF C1 C2;\nPANEL.", "MARGPLOT C2 * C1.",
                                  "ECDF C1 C2;\nPANEL;\nPANEL C3;\nRC 2 2."].enumerated() {
            let result = try SessionCommands.execute(command, workbook: book, sheetID: 0)
            XCTAssertNil(result.issue, command)
            let run = try XCTUnwrap(result.reports.first)
            var project = SigmaProject(workbook: result.workbook, runs: [run])
            var items: [SigmaProject.Report.Item] = []
            if index == 3 { items.append(.init(.text((0..<80).map { "Leading line \($0)" }.joined(separator: "\n")))) }
            items.append(.init(.output(runID: run.id, selection: .figure, caption: "Figure Caption")))
            let report = SigmaProject.Report(title: "Figure Report", items: items)
            project.reports = [report]
            let workspace = Workspace()
            workspace.project = project
            let view = ProjectReportView(report: report, project: project, workspace: workspace, isPrinting: true) { _ in
                Text("Entire analysis placeholder")
            }
            let pdf = try view.printDocument()
            XCTAssertTrue(pdf.string?.contains("Figure Caption") == true, command)
            let titleFragment = run.title.hasPrefix("Эмпирическая") ? "распределения" : run.title
            XCTAssertTrue(pdf.string?.contains(titleFragment) == true, command)
            XCTAssertFalse(pdf.string?.contains("Entire analysis placeholder") == true, command)
            XCTAssertFalse(pdf.string?.contains("Исходный результат недоступен") == true, command)
            XCTAssertGreaterThan(try XCTUnwrap(pdf.dataRepresentation()).count, 1_000, command)
            if index == 3 {
                for label in ["X · Group = A", "Y · Group = A", "X · Group = B", "Y · Group = B"] {
                    let pages = (0..<pdf.pageCount).compactMap { pdf.page(at: $0) }
                        .filter { $0.string?.contains(label) == true }
                    XCTAssertEqual(pages.count, 1, label)
                    XCTAssertTrue(pages.first?.string?.contains("Значение") == true, label)
                }
                XCTAssertTrue(pdf.string?.contains("Leading line 79") == true)
            }
            if let directory = ProcessInfo.processInfo.environment["SIGMATAB_REPORT_FIGURE_SAMPLE"] {
                XCTAssertTrue(pdf.write(to: URL(fileURLWithPath: directory).appendingPathComponent("figure-\(index).pdf")))
            }
        }
    }

    func testAreaCursorStaysInItsProjectAndPanel() throws {
        let book = try DelimitedWorkbook.read(Data("A,B,Panel\n1,4,P1\n2,3,P1\n3,2,P2\n4,1,P2\n".utf8), name: "Area")
        let output = try SessionCommands.execute("ARGRAPH C1-C2;\nPANEL C3.", workbook: book, sheetID: book.sheets[0].id)
        XCTAssertNil(output.issue)
        let run = try XCTUnwrap(output.reports.first)
        let workspace = Workspace()
        workspace.project = SigmaProject(workbook: book, runs: [run])
        let projectID = workspace.projectID
        workspace.setTimeSeriesCursor(1, run: run, facet: 0, indices: [0, 1], projectID: projectID)
        XCTAssertEqual(workspace.timeSeriesCursor(run: run, facet: 0, indices: [0, 1]), 1)
        XCTAssertNil(workspace.timeSeriesCursor(run: run, facet: 1, indices: [0, 1]))
        workspace.setTimeSeriesCursor(999, run: run, facet: 0, indices: [0, 1], projectID: projectID)
        workspace.setTimeSeriesCursor(2, run: run, facet: 0, indices: [0, 1], projectID: UUID())
        XCTAssertEqual(workspace.timeSeriesCursor(run: run, facet: 0, indices: [0, 1]), 1)
        workspace.projectID = UUID()
        XCTAssertNil(workspace.timeSeriesCursor(run: run, facet: 0, indices: [0, 1]))
    }

    func testParallelHighlightStaysInItsProjectAndPanel() throws {
        let data = "A,B,Group,Panel\n1,4,X,P1\n2,3,Y,P1\n3,2,X,P2\n4,1,Y,P2\n"
        let book = try DelimitedWorkbook.read(Data(data.utf8), name: "Profiles")
        let output = try SessionCommands.execute("PARPLOT C1 C2;\nGROUP C3;\nMULTIPLE C4.", workbook: book, sheetID: book.sheets[0].id)
        XCTAssertNil(output.issue)
        let run = try XCTUnwrap(output.reports.first)
        let workspace = Workspace()
        workspace.project = SigmaProject(workbook: book, runs: [run])
        let projectID = workspace.projectID
        workspace.setParallelHighlight(0, run: run, index: 0, projectID: projectID)
        workspace.setParallelHighlight(1, run: run, index: 1, projectID: projectID)
        XCTAssertEqual(workspace.parallelHighlight(run: run, index: 0), 0)
        XCTAssertEqual(workspace.parallelHighlight(run: run, index: 1), 1)
        workspace.setParallelHighlight(999, run: run, index: 0, projectID: projectID)
        workspace.setParallelHighlight(1, run: run, index: 0, projectID: UUID())
        XCTAssertEqual(workspace.parallelHighlight(run: run, index: 0), 0)
        workspace.setParallelHighlight(nil, run: run, index: 0, projectID: projectID)
        XCTAssertNil(workspace.parallelHighlight(run: run, index: 0))
        XCTAssertEqual(workspace.parallelHighlight(run: run, index: 1), 1)
        workspace.projectID = UUID()
        workspace.project = SigmaProject(workbook: book, runs: [run])
        XCTAssertNil(workspace.parallelHighlight(run: run, index: 1))
    }

    func testParallelHighlightSurvivesSavingAndOpeningProject() throws {
        let data = "A,B,Group,Panel\n1,4,X,P1\n2,3,Y,P1\n3,2,X,P2\n4,1,Y,P2\n"
        let book = try DelimitedWorkbook.read(Data(data.utf8), name: "Profiles")
        let command = "PARPLOT C1 C2;\nGROUP C3;\nMULTIPLE C4."
        let first = try XCTUnwrap(SessionCommands.execute(command, workbook: book, sheetID: 0).reports.first)
        let second = try XCTUnwrap(SessionCommands.execute(command, workbook: book, sheetID: 0).reports.first)
        let workspace = Workspace()
        workspace.project = SigmaProject(workbook: book, runs: [first, second])
        XCTAssertFalse(workspace.dirty)
        workspace.setParallelHighlight(0, run: first, index: 0, projectID: workspace.projectID)
        workspace.setParallelHighlight(1, run: first, index: 1, projectID: workspace.projectID)
        workspace.setParallelHighlight(1, run: second, index: 0, projectID: workspace.projectID)
        XCTAssertTrue(workspace.dirty)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".sigmatab")
        defer { try? FileManager.default.removeItem(at: url) }
        try XCTUnwrap(workspace.project).encode().write(to: url)
        let restored = try SigmaProject.decode(Data(contentsOf: url))
        let reopened = Workspace()
        reopened.project = restored
        let firstRun = try XCTUnwrap(restored.runs.first)
        let secondRun = try XCTUnwrap(restored.runs.last)
        XCTAssertEqual(reopened.parallelHighlight(run: firstRun, index: 0), 0)
        XCTAssertEqual(reopened.parallelHighlight(run: firstRun, index: 1), 1)
        XCTAssertEqual(reopened.parallelHighlight(run: secondRun, index: 0), 1)
        XCTAssertNil(reopened.parallelHighlight(run: secondRun, index: 1))
        reopened.setParallelHighlight(0, run: firstRun, index: 0, projectID: reopened.projectID)
        XCTAssertFalse(reopened.dirty)
        reopened.setParallelHighlight(nil, run: firstRun, index: 0, projectID: reopened.projectID)
        XCTAssertTrue(reopened.dirty)
        let cleared = try SigmaProject.decode(XCTUnwrap(reopened.project).encode())
        reopened.project = cleared
        XCTAssertNil(reopened.parallelHighlight(run: firstRun, index: 0))
        XCTAssertEqual(reopened.parallelHighlight(run: firstRun, index: 1), 1)
        var damaged = cleared
        damaged.dialogSettings?["parallel-highlight-\(firstRun.id.uuidString)-1"] = Data("999".utf8)
        reopened.project = damaged
        XCTAssertNil(reopened.parallelHighlight(run: firstRun, index: 1))
    }

    func testFittedHistogramPreferenceSurvivesMPXRoundTrip() throws {
        let book = try DelimitedWorkbook.read(Data("Value\n1\n2\n3\n".utf8), name: "Data")
        let result = try SessionCommands.execute("HIST C1;\nDENSITY;\nBAR;\nDISTRIBUTION;\nNORMAL.", workbook: book, sheetID: book.sheets[0].id)
        let run = try XCTUnwrap(result.reports.first)
        let workspace = Workspace()
        workspace.project = SigmaProject(workbook: book, runs: [run])
        workspace.setFittedHistogramBars(false, run: run, index: 0, projectID: workspace.projectID)
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: file) }
        let project = try XCTUnwrap(workspace.project)
        let bytes = try MinitabProjectWriting.encode(project)
        if let folder = ProcessInfo.processInfo.environment["SIGMATAB_FITTED_MPX_SAMPLE"] {
            try bytes.write(to: URL(fileURLWithPath: folder).appendingPathComponent("sample.mpx"))
        }
        try bytes.write(to: file)
        let reopened = try WorkbookReading.openProject(file)
        let restoredRun = try XCTUnwrap(reopened.runs.first)
        let plot = try XCTUnwrap(restoredRun.minitabTables?.first.flatMap(FittedHistogram.init(table:)))
        XCTAssertFalse(plot.showsBars)
        XCTAssertEqual(workspace.project, project)
        XCTAssertEqual(plot.groups.first?.count, 3)
        XCTAssertNoThrow(try MinitabProjectWriting.encode(reopened))
        let imported = Workspace()
        imported.project = reopened
        imported.setFittedHistogramBars(true, run: restoredRun, index: 0, projectID: imported.projectID)
        let changed = try XCTUnwrap(imported.project)
        XCTAssertThrowsError(try MinitabProjectWriting.validateExport(changed))
        XCTAssertThrowsError(try MinitabProjectWriting.encode(changed))
        imported.setFittedHistogramBars(false, run: restoredRun, index: 0, projectID: imported.projectID)
        XCTAssertNoThrow(try MinitabProjectWriting.encode(XCTUnwrap(imported.project)))
    }

    func testFittedHistogramPreferenceIsProjectScopedAndSaved() throws {
        let book = try DelimitedWorkbook.read(Data("Value\n1\n2\n3\n".utf8), name: "Data")
        let result = try SessionCommands.execute("HIST C1;\nDENSITY;\nBAR;\nDISTRIBUTION;\nNORMAL.", workbook: book, sheetID: book.sheets[0].id)
        let run = try XCTUnwrap(result.reports.first)
        let plot = try XCTUnwrap(run.minitabTables?.first.flatMap(FittedHistogram.init(table:)))
        let workspace = Workspace()
        workspace.project = SigmaProject(workbook: book, runs: [run])
        let projectID = workspace.projectID
        XCTAssertTrue(workspace.fittedHistogramBars(run: run, index: 0, fallback: plot.showsBars))
        workspace.setFittedHistogramBars(false, run: run, index: 0, projectID: projectID)
        XCTAssertTrue(workspace.dirty)
        let restored = try SigmaProject.decode(XCTUnwrap(workspace.project).encode())
        workspace.project = restored
        XCTAssertFalse(workspace.fittedHistogramBars(run: run, index: 0, fallback: plot.showsBars))
        workspace.setFittedHistogramBars(true, run: run, index: 0, projectID: UUID())
        XCTAssertFalse(workspace.fittedHistogramBars(run: run, index: 0, fallback: plot.showsBars))
        workspace.setFittedHistogramBars(true, run: run, index: 1, projectID: projectID)
        XCTAssertFalse(workspace.fittedHistogramBars(run: run, index: 0, fallback: plot.showsBars))
    }

    func testMarginalConditionFiltersObservationsAndRejectsConflicts() throws {
        let book = try DelimitedWorkbook.read(Data("X,Y,Group\n1,11,A\n2,12,B\n3,13,A\n4,14,B\n".utf8), name: "Data")
        for (exclude, expected) in [(false, [2.0, 4.0]), (true, [1.0, 3.0])] {
            let selection = try AnalysisInspector.marginalRowCommands("", exclude: exclude, hasBrush: false, condition: "C3 = \"B\"")
            let command = (["MARGPLOT C2 * C1"] + selection).joined(separator: ";\n") + "."
            let result = try SessionCommands.execute(command, workbook: book, sheetID: book.sheets[0].id)
            XCTAssertNil(result.issue)
            let plot = try XCTUnwrap(result.reports.first?.minitabTables.flatMap(MarginalPlot.init(tables:)))
            XCTAssertEqual(plot.points.map(\.x), expected)
        }
        let numeric = try AnalysisInspector.marginalRowCommands("", exclude: false, hasBrush: false, condition: "C1 > 2")
        let numericResult = try SessionCommands.execute((["MARGPLOT C2 * C1"] + numeric).joined(separator: ";\n") + ".", workbook: book, sheetID: book.sheets[0].id)
        XCTAssertNil(numericResult.issue)
        let numericPlot = try XCTUnwrap(numericResult.reports.first?.minitabTables.flatMap(MarginalPlot.init(tables:)))
        XCTAssertEqual(numericPlot.points.map(\.x), [3, 4])
        let injected = try AnalysisInspector.marginalRowCommands("", exclude: false, hasBrush: false, condition: "C1 > 2; DELETE C1")
        let injectionResult = try SessionCommands.execute((["MARGPLOT C2 * C1"] + injected).joined(separator: ";\n") + ".", workbook: book, sheetID: book.sheets[0].id)
        XCTAssertNotNil(injectionResult.issue)
        XCTAssertEqual(injectionResult.workbook, book)
        XCTAssertThrowsError(try AnalysisInspector.marginalRowCommands("1", exclude: false, hasBrush: false, condition: "C1 > 2"))
        XCTAssertThrowsError(try AnalysisInspector.marginalRowCommands("", exclude: false, hasBrush: true, condition: "C1 > 2"))
        XCTAssertThrowsError(try AnalysisInspector.marginalRowCommands("", exclude: false, hasBrush: false, condition: "C1 > 2\nDELETE C1"))
    }

    func testMarginalRowNumbersIncludeExcludeAndRejectConflicts() throws {
        let book = try DelimitedWorkbook.read(Data("X,Y\n1,11\n2,12\n3,13\n4,14\n5,15\n".utf8), name: "Data")
        for (exclude, expected) in [(false, [1.0, 3.0, 4.0]), (true, [2.0, 5.0])] {
            let selection = try AnalysisInspector.marginalRowCommands("1, 3:4", exclude: exclude, hasBrush: false)
            let command = (["MARGPLOT C2 * C1"] + selection).joined(separator: ";\n") + "."
            let result = try SessionCommands.execute(command, workbook: book, sheetID: book.sheets[0].id)
            XCTAssertNil(result.issue)
            let plot = try XCTUnwrap(result.reports.first?.minitabTables.flatMap(MarginalPlot.init(tables:)))
            XCTAssertEqual(plot.points.map(\.x), expected)
        }
        XCTAssertTrue(try AnalysisInspector.marginalRowCommands(" ", exclude: true, hasBrush: false).isEmpty)
        XCTAssertThrowsError(try AnalysisInspector.marginalRowCommands("1; DELETE C1", exclude: false, hasBrush: false))
        XCTAssertThrowsError(try AnalysisInspector.marginalRowCommands("1", exclude: false, hasBrush: true))
    }

    func testDistributionPlotRowOptionsPreserveSelections() throws {
        let data = "Value,Group\n1,A\n2,B\n3,A\n4,B\n5,A\n6,B\n7,A\n8,B\n"
        let book = try DelimitedWorkbook.read(Data(data.utf8), name: "Subset")
        for graph in ["ECDF C1", "PPLOT C1"] {
            for (exclude, expected) in [(false, [1, 3, 5, 7]), (true, [2, 4, 6, 8])] {
                let clauses = try AnalysisInspector.marginalRowCommands("1:7/2", exclude: exclude, hasBrush: false)
                let result = try SessionCommands.execute(([graph] + clauses).joined(separator: ";\n") + ".", workbook: book, sheetID: 0)
                XCTAssertNil(result.issue, graph)
                let report = try XCTUnwrap(result.reports.first)
                let tables = try XCTUnwrap(report.minitabTables)
                if graph.hasPrefix("ECDF") {
                    XCTAssertEqual(EmpiricalCDF(tables: tables)?.series.first?.points.flatMap(\.sourceRows).sorted(), expected)
                } else {
                    XCTAssertEqual(GroupedProbabilityPlot(tables: tables)?.groups.first?.sourceRows.values.sorted(), expected)
                }
                let project = try SigmaProject.decode(SigmaProject(workbook: book, runs: [report]).encode())
                XCTAssertEqual(project.runs.first?.minitabTables, report.minitabTables)
                let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
                defer { try? FileManager.default.removeItem(at: url) }
                try MinitabProjectWriting.encode(project).write(to: url)
                XCTAssertEqual(try WorkbookReading.openProject(url).runs.first?.minitabTables, report.minitabTables)
            }
            let condition = try AnalysisInspector.marginalRowCommands("", exclude: false, hasBrush: false, condition: "C2 = \"A\"")
            let filtered = try SessionCommands.execute(([graph] + condition).joined(separator: ";\n") + ".", workbook: book, sheetID: 0)
            XCTAssertNil(filtered.issue, graph)
            let tables = try XCTUnwrap(filtered.reports.first?.minitabTables)
            if graph.hasPrefix("ECDF") {
                XCTAssertEqual(EmpiricalCDF(tables: tables)?.series.first?.points.flatMap(\.sourceRows).sorted(), [1, 3, 5, 7])
            } else {
                XCTAssertEqual(GroupedProbabilityPlot(tables: tables)?.groups.first?.sourceRows.values.sorted(), [1, 3, 5, 7])
            }
        }
        XCTAssertThrowsError(try AnalysisInspector.marginalRowCommands("1/2", exclude: false, hasBrush: false))
        XCTAssertThrowsError(try AnalysisInspector.marginalRowCommands("1:7/2", exclude: false, hasBrush: true))
        XCTAssertThrowsError(try AnalysisInspector.marginalRowCommands("1:7/2", exclude: false, hasBrush: false, condition: "C2 = 1"))
    }

    func testMarginalLabelsReachGraphAndRejectNewlines() throws {
        let book = try DelimitedWorkbook.read(Data("X,Y\n1,2\n3,4".utf8), name: "Labels")
        let labels = try AnalysisInspector.marginalLabelCommands(title: "Заголовок \"А\"", x: "Время", y: "Отклик", subtitles: ["Первый", "Второй"], footnotes: ["Сноска \"А\"", nil])
        let command = (["MARGPLOT C2 * C1"] + labels).joined(separator: ";\n") + "."
        let result = try SessionCommands.execute(command, workbook: book, sheetID: 0)
        XCTAssertNil(result.issue)
        let report = try XCTUnwrap(result.reports.first)
        XCTAssertEqual(report.title, "Заголовок \"А\"")
        let plot = try XCTUnwrap(report.minitabTables.flatMap(MarginalPlot.init(tables:)))
        XCTAssertEqual(plot.x.name, "Время")
        XCTAssertEqual(plot.y.name, "Отклик")
        XCTAssertEqual(plot.subtitles, ["Первый", "Второй"])
        XCTAssertEqual(plot.footnotes, ["Сноска \"А\""])
        XCTAssertTrue(try AnalysisInspector.marginalLabelCommands(title: nil, x: "", y: nil).isEmpty)
        XCTAssertThrowsError(try AnalysisInspector.marginalLabelCommands(title: "строка\nкоманда", x: nil, y: nil))
        XCTAssertThrowsError(try AnalysisInspector.marginalLabelCommands(title: nil, x: nil, y: nil, footnotes: ["строка\nкоманда"]))
    }

    func testMarginalScaleFieldsBuildCommandsAndRejectInvalidInput() throws {
        let book = try DelimitedWorkbook.read(Data("X,Y\n1,4\n2,5\n3,6\n".utf8), name: "Scale")
        let scale = try AnalysisInspector.marginalScaleCommands(["1.5", "4", nil, "5.5"])
        let output = try SessionCommands.execute((["MARGPLOT C2 * C1"] + scale).joined(separator: ";\n") + ".", workbook: book, sheetID: 0)
        XCTAssertNil(output.issue)
        let plot = try XCTUnwrap(output.reports.first?.minitabTables.flatMap(MarginalPlot.init(tables:)))
        XCTAssertEqual(plot.x.domain, 1.5...4)
        XCTAssertEqual(plot.y.domain.upperBound, 5.5)
        XCTAssertThrowsError(try AnalysisInspector.marginalScaleCommands(["2", "1", nil, nil]))
        XCTAssertThrowsError(try AnalysisInspector.marginalScaleCommands(["1; DELETE C1", nil, nil, nil]))
        XCTAssertThrowsError(try AnalysisInspector.marginalScaleCommands(["NaN", nil, nil, nil]))
    }

    func testMarginalTickFieldsBuildCommandsAndRejectInvalidInput() throws {
        let book = try DelimitedWorkbook.read(Data("X,Y\n1,4\n2,5\n3,6\n".utf8), name: "Ticks")
        let ticks = try AnalysisInspector.marginalTickCommands(["0:4/2", "4 5 6"])
        let output = try SessionCommands.execute((["MARGPLOT C2 * C1"] + ticks).joined(separator: ";\n") + ".", workbook: book, sheetID: 0)
        XCTAssertNil(output.issue)
        let plot = try XCTUnwrap(output.reports.first?.minitabTables.flatMap(MarginalPlot.init(tables:)))
        XCTAssertEqual(plot.x.ticks, [0, 2, 4])
        XCTAssertEqual(plot.y.ticks, [4, 5, 6])
        XCTAssertThrowsError(try AnalysisInspector.marginalTickCommands(["1; DELETE C1", nil]))
        XCTAssertThrowsError(try AnalysisInspector.marginalTickCommands(["0:5000", nil]))
    }

    func testMarginalHighAxisDisplayControlsCreateCommands() throws {
        let commands = try AnalysisInspector.marginalHighDisplayCommands([[true, true, true, true], [false, true, false, true]])
        let book = try DelimitedWorkbook.read(Data("X,Y\n0,100\n10,200\n20,300".utf8), name: "Axes")
        let output = try SessionCommands.execute((["MARGPLOT C2 * C1"] + commands).joined(separator: ";\n") + ".", workbook: book, sheetID: 0)
        XCTAssertNil(output.issue)
        let plot = try XCTUnwrap(output.reports.first?.minitabTables.flatMap(MarginalPlot.init(tables:)))
        XCTAssertTrue(plot.x.highDisplay.majorLabels)
        XCTAssertTrue(plot.x.highDisplay.minorTicks)
        XCTAssertFalse(plot.y.highDisplay.line)
        XCTAssertTrue(plot.y.highDisplay.majorTicks)
        XCTAssertThrowsError(try AnalysisInspector.marginalHighDisplayCommands([[true], []]))
    }

    func testMarginalLowAxisDisplayControlsCreateCommands() throws {
        let settings = [[true, true, false, true], [false, true, true, false]]
        let commands = try AnalysisInspector.marginalLowDisplayCommands(settings)
        let book = try DelimitedWorkbook.read(Data("X,Y\n0,100\n10,200\n20,300".utf8), name: "Axes")
        let output = try SessionCommands.execute((["MARGPLOT C2 * C1"] + commands).joined(separator: ";\n") + ".", workbook: book, sheetID: 0)
        XCTAssertNil(output.issue)
        let plot = try XCTUnwrap(output.reports.first?.minitabTables.flatMap(MarginalPlot.init(tables:)))
        XCTAssertFalse(plot.x.lowDisplay.majorLabels)
        XCTAssertTrue(plot.x.lowDisplay.minorTicks)
        XCTAssertFalse(plot.y.lowDisplay.line)
        XCTAssertTrue(plot.y.lowDisplay.majorLabels)
        XCTAssertThrowsError(try AnalysisInspector.marginalLowDisplayCommands([[true], []]))
    }

    func testMarginalMinorTickControlsCreateCommands() throws {
        let commands = try AnalysisInspector.marginalMinorTickCommands(["3", "0"], grid: [true, false])
        let book = try DelimitedWorkbook.read(Data("X,Y\n0,10\n10,20\n20,30".utf8), name: "Grid")
        let output = try SessionCommands.execute((["MARGPLOT C2 * C1"] + commands).joined(separator: ";\n") + ".", workbook: book, sheetID: 0)
        XCTAssertNil(output.issue)
        let plot = try XCTUnwrap(output.reports.first?.minitabTables.flatMap(MarginalPlot.init(tables:)))
        XCTAssertEqual(plot.x.minorTickCount, 3)
        XCTAssertEqual(plot.y.minorTickCount, 0)
        XCTAssertTrue(plot.x.minorGrid)
        XCTAssertFalse(plot.y.minorGrid)
        XCTAssertThrowsError(try AnalysisInspector.marginalMinorTickCommands(["-1", nil], grid: [true, false]))
        XCTAssertThrowsError(try AnalysisInspector.marginalMinorTickCommands(["1; DELETE C1", nil], grid: [true, false]))
    }

    func testMarginalMajorGridControlsAreIndependentAndSurviveProjects() throws {
        let book = try DelimitedWorkbook.read(Data("X,Y\n0,10\n10,20\n20,30".utf8), name: "Grid")
        for x in [false, true] {
            for y in [false, true] {
                let commands = try AnalysisInspector.marginalMajorGridCommands([x, y]) + ["MGRID 1", "MGRID 2"]
                let output = try SessionCommands.execute((["MARGPLOT C2 * C1"] + commands).joined(separator: ";\n") + ".", workbook: book, sheetID: 0)
                XCTAssertNil(output.issue)
                let run = try XCTUnwrap(output.reports.first)
                let native = try SigmaProject.decode(SigmaProject(workbook: book, runs: [run]).encode())
                let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
                defer { try? FileManager.default.removeItem(at: file) }
                try MinitabProjectWriting.encode(native).write(to: file)
                for project in [native, try WorkbookReading.openProject(file)] {
                    let plot = try XCTUnwrap(project.runs.first?.minitabTables.flatMap(MarginalPlot.init(tables:)))
                    XCTAssertEqual(plot.x.grid, x)
                    XCTAssertEqual(plot.y.grid, y)
                    XCTAssertTrue(plot.x.minorGrid)
                    XCTAssertTrue(plot.y.minorGrid)
                }
            }
        }
        XCTAssertTrue(try AnalysisInspector.marginalMajorGridCommands([true, true]).isEmpty)
        XCTAssertThrowsError(try AnalysisInspector.marginalMajorGridCommands([false]))
    }

    func testBubbleFormScaleOptionsPersistAndBuildValidCommand() throws {
        let book = try DelimitedWorkbook.read(Data("X,Y,Size,Ticks\n2,11,1,2\n20,22,2,20\n200,33,3,200".utf8), name: "Bubble scales")
        var form = AnalysisInspector.BubblePlotInputs()
        form.x = "C1"; form.y = "C2"; form.size = "C3"; form.logX = true
        var scale = AnalysisInspector.PairedPlotInputs()
        scale.xMinimum = "2"; scale.xMaximum = "200"; scale.xTicks = "C4"
        scale.yMajorTickCount = "3"; scale.xMinorTickCount = "1"; scale.xMinorGrid = true
        scale.yGrid = false; scale.xHighDisplay = [true, true, true, true]
        form.scale = scale
        let restored = try JSONDecoder().decode(AnalysisInspector.BubblePlotInputs.self, from: JSONEncoder().encode(form))
        XCTAssertEqual(restored, form)
        let commands = try AnalysisInspector.pairedPlotOptionCommands(XCTUnwrap(restored.scale))
        let command = (["BUBBLEPLOT C2*C1", "BSIZE C3", "SCALE 1", "LOGS 10"] + commands).joined(separator: ";\n") + "."
        let output = try SessionCommands.execute(command, workbook: book, sheetID: 0)
        XCTAssertNil(output.issue)
        let plot = try XCTUnwrap(output.reports.first?.minitabTables.flatMap { BubblePlot.panels(in: $0).first?.plot })
        XCTAssertEqual(plot.scatter.x.ticks, [2, 20, 200])
        XCTAssertEqual(plot.scatter.y.majorTickCount, 3)
        XCTAssertTrue(plot.scatter.x.minorGrid)
        XCTAssertFalse(plot.scatter.y.grid)
        XCTAssertTrue(plot.scatter.x.highDisplay.majorLabels)
        XCTAssertEqual(plot.x.position(20), 0.5, accuracy: 1e-12)
        var old = form; old.scale = nil
        let oldForm = try JSONDecoder().decode(AnalysisInspector.BubblePlotInputs.self, from: JSONEncoder().encode(old))
        XCTAssertNil(oldForm.scale)
        scale.xMajorTickCount = "3"
        XCTAssertThrowsError(try AnalysisInspector.pairedPlotOptionCommands(scale))
        scale.xMajorTickCount = nil; scale.xTicks = "C4; DELETE C1"
        XCTAssertThrowsError(try AnalysisInspector.pairedPlotOptionCommands(scale))
    }

    func testPairedPlotFormAcceptsTickColumnsOnBothAxes() throws {
        let book = try DelimitedWorkbook.read(Data("X,Y,Size,XTicks,YTicks,Text\n2,11,1,2,10,A\n20,22,2,20,20,B\n200,33,3,200,30,C".utf8), name: "Ticks")
        var options = AnalysisInspector.PairedPlotInputs()
        options.xTicks = " c4 "; options.yTicks = "C5"
        let lines = try AnalysisInspector.pairedPlotOptionCommands(options)
        for main in ["MARGPLOT C2*C1", "PLOT C2*C1", "BUBBLEPLOT C2*C1;\nBSIZE C3"] {
            let output = try SessionCommands.execute(([main] + lines).joined(separator: ";\n") + ".", workbook: book, sheetID: 0)
            XCTAssertNil(output.issue, main)
            let run = try XCTUnwrap(output.reports.first)
            let plot = try XCTUnwrap(BubblePlot.panels(in: run.minitabTables ?? []).first?.plot.scatter
                                      ?? run.minitabTables.flatMap(MarginalPlot.init(tables:)))
            XCTAssertEqual(plot.x.ticks, [2, 20, 200], main)
            XCTAssertEqual(plot.y.ticks, [10, 20, 30], main)
            XCTAssertTrue(run.minitabSourceColumns?.contains("C4") == true, main)
            XCTAssertTrue(run.minitabSourceColumns?.contains("C5") == true, main)
            let native = try SigmaProject.decode(SigmaProject(workbook: book, runs: [run]).encode())
            let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
            defer { try? FileManager.default.removeItem(at: file) }
            try MinitabProjectWriting.encode(native).write(to: file)
            let tables = try XCTUnwrap(WorkbookReading.openProject(file).runs.first?.minitabTables)
            let reopened = try XCTUnwrap(BubblePlot.panels(in: tables).first?.plot.scatter ?? MarginalPlot(tables: tables))
            XCTAssertEqual(reopened.x.ticks, plot.x.ticks, main)
            XCTAssertEqual(reopened.y.ticks, plot.y.ticks, main)
        }
        options.xMajorTickCount = "3"
        XCTAssertThrowsError(try AnalysisInspector.pairedPlotOptionCommands(options))
        options.xMajorTickCount = nil; options.xTicks = "C4; DELETE C1"
        XCTAssertThrowsError(try AnalysisInspector.pairedPlotOptionCommands(options))
        options.xTicks = "C6"
        let invalid = try SessionCommands.execute((["PLOT C2*C1"] + AnalysisInspector.pairedPlotOptionCommands(options)).joined(separator: ";\n") + ".", workbook: book, sheetID: 0)
        XCTAssertNotNil(invalid.issue)
        XCTAssertTrue(invalid.reports.isEmpty)
    }

    func testScatterFormOptionsWorkWithGroupingAndRowSelection() throws {
        _ = NSApplication.shared
        let book = try DelimitedWorkbook.read(Data("X,Y,Group,Ref\n1,4,A,2\n2,5,A,3\n3,6,B,4\n4,7,B,5".utf8), name: "Scatter")
        var options = AnalysisInspector.PairedPlotInputs()
        options.title = "Зависимость"
        options.subtitle1 = "Группы"
        options.xMinimum = "0"
        options.xMaximum = "5"
        options.xReferences = "C4"
        options.xTicks = "0 2 4"
        options.yMajorTickCount = "3"
        options.xGrid = false
        options.yMinorGrid = true
        options.xLowDisplay = [true, true, false, true]
        options.yHighDisplay = [true, true, true, false]
        options.rowNumbers = "1 3:4"
        let commands = try AnalysisInspector.pairedPlotOptionCommands(options)
            + AnalysisInspector.marginalRowCommands(options.rowNumbers ?? "", exclude: false, hasBrush: false)
        let command = (["PLOT C2 * C1", "SYMBOL C3", "REGRESS C3"] + commands).joined(separator: ";\n") + "."
        let output = try SessionCommands.execute(command, workbook: book, sheetID: 0)
        XCTAssertNil(output.issue)
        let run = try XCTUnwrap(output.reports.first)
        XCTAssertEqual(run.title, "Зависимость")
        let plot = try XCTUnwrap(run.minitabTables.flatMap(MarginalPlot.init(tables:)))
        XCTAssertEqual(plot.points.map(\.x), [1, 3, 4])
        XCTAssertEqual(plot.subtitles, ["Группы"])
        XCTAssertEqual(plot.x.references, [2, 3, 4, 5])
        XCTAssertEqual(plot.x.ticks, [0, 2, 4])
        XCTAssertFalse(plot.x.grid)
        XCTAssertTrue(plot.y.minorGrid)
        XCTAssertTrue(plot.y.highDisplay.majorLabels)
        XCTAssertEqual(plot.groupLabels, ["A", "B"])
        XCTAssertFalse(plot.regressionLines.isEmpty)
        XCTAssertTrue(try ResultDocumentExport.blocks(for: run, source: .current).contains { if case .image = $0 { return true }; return false })
        let native = try SigmaProject.decode(SigmaProject(workbook: book, runs: [run]).encode())
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: file) }
        try MinitabProjectWriting.encode(native).write(to: file)
        let reopened = try XCTUnwrap(WorkbookReading.openProject(file).runs.first?.minitabTables.flatMap(MarginalPlot.init(tables:)))
        XCTAssertEqual(reopened.x.references, plot.x.references)
        XCTAssertEqual(reopened.y.majorTickCount, 3)
        XCTAssertFalse(reopened.x.grid)
        options.xMajorTickCount = "4"
        XCTAssertThrowsError(try AnalysisInspector.pairedPlotOptionCommands(options))
    }

    func testMarginalMajorTickControlsCreateCommands() throws {
        let commands = try AnalysisInspector.marginalMajorTickCommands(["3", "4"], ticks: [nil, ""])
        let book = try DelimitedWorkbook.read(Data("X,Y\n0,10\n10,20\n20,30".utf8), name: "Ticks")
        let output = try SessionCommands.execute((["MARGPLOT C2 * C1"] + commands).joined(separator: ";\n") + ".", workbook: book, sheetID: 0)
        XCTAssertNil(output.issue)
        let plot = try XCTUnwrap(output.reports.first?.minitabTables.flatMap(MarginalPlot.init(tables:)))
        XCTAssertEqual(plot.x.majorTickCount, 3)
        XCTAssertEqual(plot.y.majorTickCount, 4)
        XCTAssertThrowsError(try AnalysisInspector.marginalMajorTickCommands(["3", nil], ticks: ["0 10", nil]))
        XCTAssertThrowsError(try AnalysisInspector.marginalMajorTickCommands(["1; DELETE C1", nil], ticks: [nil, nil]))
    }

    func testMarginalReferenceFieldsCreateCommandsAndSurviveProjects() throws {
        let commands = try AnalysisInspector.marginalReferenceCommands(["1 2.5", "4 8"])
        let book = try DelimitedWorkbook.read(Data("X,Y\n1,4\n2,6\n3,8".utf8), name: "Reference")
        let output = try SessionCommands.execute((["MARGPLOT C2 * C1"] + commands).joined(separator: ";\n") + ".", workbook: book, sheetID: 0)
        XCTAssertNil(output.issue)
        let run = try XCTUnwrap(output.reports.first)
        let native = try SigmaProject.decode(SigmaProject(workbook: book, runs: [run]).encode())
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: url) }
        try MinitabProjectWriting.encode(native).write(to: url)
        for project in [native, try WorkbookReading.openProject(url)] {
            let restored = try XCTUnwrap(project.runs.first?.minitabTables.flatMap(MarginalPlot.init(tables:)))
            XCTAssertEqual(restored.x.references, [1, 2.5])
            XCTAssertEqual(restored.y.references, [4, 8])
        }
        XCTAssertTrue(try AnalysisInspector.marginalReferenceCommands([nil, "  "]).isEmpty)
        XCTAssertThrowsError(try AnalysisInspector.marginalReferenceCommands(["1; DELETE C1", nil]))
        XCTAssertThrowsError(try AnalysisInspector.marginalReferenceCommands(["NaN", nil]))
        XCTAssertThrowsError(try AnalysisInspector.marginalReferenceCommands([String(repeating: "1 ", count: 2049), nil]))
        let fromColumns = try AnalysisInspector.marginalReferenceCommands(["c3", "4 C3"])
        let extra = try DelimitedWorkbook.read(Data("X,Y,References\n1,4,1.5\n2,6,2.5\n3,8,3.5".utf8), name: "Reference columns")
        let byColumn = try SessionCommands.execute((["MARGPLOT C2 * C1"] + fromColumns).joined(separator: ";\n") + ".", workbook: extra, sheetID: 0)
        XCTAssertNil(byColumn.issue)
        let plot = try XCTUnwrap(byColumn.reports.first?.minitabTables.flatMap(MarginalPlot.init(tables:)))
        XCTAssertEqual(plot.x.references, [1.5, 2.5, 3.5])
        XCTAssertEqual(plot.y.references, [4, 1.5, 2.5, 3.5])
    }

    func testTickFieldsAcceptQuotedColumnNamesWithoutCommandInjection() throws {
        let book = try DelimitedWorkbook.read(Data("X,Y,Size,Tick X,Tick Y,Text\n1,4,1,1,10,a\n2,6,2,2,20,b".utf8), name: "Names")
        let input = ["'Tick X'", "'Tick Y'"]
        for main in ["MARGPLOT C2*C1", "PLOT C2*C1", "BUBBLEPLOT C2*C1;\nBSIZE C3", "ECDF C1"] {
            let direct = try SessionCommands.execute(main + ";\nSCALE 1;\nTICK 'Tick X';\nSCALE 2;\nTICK 'Tick Y'.", workbook: book, sheetID: 0)
            XCTAssertNil(direct.issue, main)
            let commands = try AnalysisInspector.ecdfTickCommands(input)
            let result = try SessionCommands.execute(([main] + commands).joined(separator: ";\n") + ".", workbook: book, sheetID: 0)
            XCTAssertNil(result.issue, main)
            let run = try XCTUnwrap(result.reports.first)
            XCTAssertTrue(run.minitabSourceColumns?.contains("C4") == true)
            XCTAssertTrue(run.minitabSourceColumns?.contains("C5") == true)
            let native = try SigmaProject.decode(SigmaProject(workbook: book, runs: [run]).encode())
            let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
            defer { try? FileManager.default.removeItem(at: file) }
            try MinitabProjectWriting.encode(native).write(to: file)
            for project in [native, try WorkbookReading.openProject(file)] {
                let saved = try XCTUnwrap(project.runs.first)
                XCTAssertTrue(saved.minitabSourceColumns?.contains("C4") == true, main)
                XCTAssertTrue(saved.minitabSourceColumns?.contains("C5") == true, main)
                let tables = try XCTUnwrap(saved.minitabTables)
                if main.hasPrefix("ECDF") {
                    let plot = try XCTUnwrap(EmpiricalCDF(tables: tables))
                    XCTAssertEqual(plot.xTicks, [1, 2]); XCTAssertEqual(plot.yTicks, [10, 20])
                } else {
                    let plot = try XCTUnwrap(BubblePlot.panels(in: tables).first?.plot.scatter ?? MarginalPlot(tables: tables))
                    XCTAssertEqual(plot.x.ticks, [1, 2]); XCTAssertEqual(plot.y.ticks, [10, 20])
                }
            }
        }
        let apostrophe = try DelimitedWorkbook.read(Data("X,Y,Owner's ticks\n1,4,1.5\n2,6,2.5".utf8), name: "Apostrophe")
        let escaped = try AnalysisInspector.ecdfTickCommands(["'Owner''s ticks'", nil])
        let result = try SessionCommands.execute((["MARGPLOT C2*C1"] + escaped).joined(separator: ";\n") + ".", workbook: apostrophe, sheetID: 0)
        XCTAssertNil(result.issue)
        XCTAssertEqual(result.reports.first?.minitabTables.flatMap(MarginalPlot.init(tables:))?.x.ticks, [1.5, 2.5])
        for input in ["'Unclosed", "'Name'1", "'Name'; DELETE C1", "'Name'\nDELETE C1", "''"] {
            XCTAssertThrowsError(try AnalysisInspector.ecdfTickCommands([input, nil]), input)
        }
        let invalid = try AnalysisInspector.ecdfTickCommands(["'Text'", nil])
        let rejected = try SessionCommands.execute((["PLOT C2*C1"] + invalid).joined(separator: ";\n") + ".", workbook: book, sheetID: 0)
        XCTAssertNotNil(rejected.issue)
        XCTAssertEqual(rejected.workbook, book)
    }

    func testReferenceFieldsAcceptQuotedColumnNamesWithoutCommandInjection() throws {
        let book = try DelimitedWorkbook.read(Data("X,Y,Reference X,Owner limit,Text\n1,4,1.5,3,a\n2,6,2.5,4,b".utf8), name: "Names")
        let commands = try AnalysisInspector.marginalReferenceCommands(["'Reference X' 1", "'Owner limit'"])
        for main in ["MARGPLOT C2 * C1", "PLOT C2 * C1", "BUBBLEPLOT C2 * C1;\nBSIZE C3", "ECDF C1"] {
            let result = try SessionCommands.execute(([main] + commands).joined(separator: ";\n") + ".", workbook: book, sheetID: 0)
            XCTAssertNil(result.issue, main)
            let run = try XCTUnwrap(result.reports.first)
            let project = try SigmaProject.decode(SigmaProject(workbook: result.workbook, runs: [run]).encode())
            let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
            defer { try? FileManager.default.removeItem(at: url) }
            try MinitabProjectWriting.encode(project).write(to: url)
            let reopened = try WorkbookReading.openProject(url)
            for copy in [project, reopened] {
                let restored = try XCTUnwrap(copy.runs.first)
                if main.hasPrefix("ECDF") {
                    let plot = try XCTUnwrap(restored.minitabTables.flatMap(EmpiricalCDF.init(tables:)))
                    XCTAssertEqual(plot.xReferenceLines, [1.5, 2.5, 1])
                    XCTAssertEqual(plot.yReferenceLines, [3, 4])
                } else {
                    let plot = try XCTUnwrap(restored.minitabTables.flatMap(MarginalPlot.init(tables:)))
                    XCTAssertEqual(plot.x.references, [1.5, 2.5, 1])
                    XCTAssertEqual(plot.y.references, [3, 4])
                }
            }
        }
        let apostrophe = try DelimitedWorkbook.read(Data("X,Y,Owner's limit\n1,4,1.5\n2,6,2.5".utf8), name: "Apostrophe")
        let quoted = try AnalysisInspector.marginalReferenceCommands(["'Owner''s limit'", nil])
        let apostropheResult = try SessionCommands.execute((["MARGPLOT C2 * C1"] + quoted).joined(separator: ";\n") + ".", workbook: apostrophe, sheetID: 0)
        XCTAssertNil(apostropheResult.issue)
        XCTAssertEqual(apostropheResult.reports.first?.minitabTables.flatMap(MarginalPlot.init(tables:))?.x.references, [1.5, 2.5])
        for input in ["'Unclosed", "'Name'1", "'Name'; DELETE C1", "'Name'\nDELETE C1", "''"] {
            XCTAssertThrowsError(try AnalysisInspector.marginalReferenceCommands([input, nil]), input)
        }
        let invalid = try AnalysisInspector.marginalReferenceCommands(["'Text'", nil])
        let result = try SessionCommands.execute((["MARGPLOT C2 * C1"] + invalid).joined(separator: ";\n") + ".", workbook: book, sheetID: 0)
        XCTAssertNotNil(result.issue)
        XCTAssertEqual(result.workbook, book)
    }

    func testDotPlotHiddenGroupSurvivesSelectionAndReordering() throws {
        let columns = ["C1", "C2", "C3", "C4"]
        let original: Set<String> = ["C2", "C3", "C4"]
        let hidden: Set<String> = ["C1", "C3"]
        let selected = AnalysisInspector.dotPlotSelection(current: original, visible: ["C2"], responses: hidden)
        XCTAssertEqual(selected, ["C2", "C3"])
        let kept = AnalysisInspector.orderedDotPlotGroups(selected: selected, saved: ["C4", "C3", "C2"], columns: columns)
        XCTAssertEqual(kept, ["C3", "C2"])

        let all = AnalysisInspector.dotPlotSelection(current: original, visible: ["C2", "C4"], responses: hidden)
        XCTAssertEqual(all, original)
        XCTAssertEqual(AnalysisInspector.dotPlotSelection(current: original, visible: [], responses: hidden), ["C3"])
        let reordered = AnalysisInspector.reorderDotPlotGroups(selected: all, saved: ["C4", "C3", "C2"],
                                                                columns: columns, first: "C4", second: "C2")
        XCTAssertEqual(reordered, ["C2", "C3", "C4"])
        let book = try DelimitedWorkbook.read(Data("Y,A,B,C\n1,a,x,p\n2,b,y,q".utf8), name: "Order")
        let sheet = try XCTUnwrap(book.sheets.first)
        let result = try SessionCommands.execute("DOTPLOT C1 * " + reordered.joined(separator: " ") + ".",
                                                 workbook: book, sheetID: sheet.id)
        XCTAssertNil(result.issue)
        let table = try XCTUnwrap(result.reports.first?.minitabTables?.first)
        XCTAssertEqual(try XCTUnwrap(DotPlot(table: table)).groups.map(\.label), ["a · x · p", "b · y · q"])
    }

    func testDotPlotGroupsKeepSelectionOrderAndDiscardInvalidColumns() {
        let columns = ["C1", "C2", "C3", "C4", "C5"]
        let selected: Set<String> = ["C2", "C3", "C5"]
        XCTAssertEqual(AnalysisInspector.orderedDotPlotGroups(selected: selected, saved: ["C5", "C2", "C5", "C9"], columns: columns), ["C5", "C2", "C3"])
        XCTAssertEqual(AnalysisInspector.orderedDotPlotGroups(selected: selected, saved: nil, columns: columns), ["C2", "C3", "C5"])
        XCTAssertEqual(AnalysisInspector.orderedDotPlotGroups(selected: ["C2", "C3"], saved: ["C5", "C2"], columns: columns), ["C2", "C3"])
    }

    func testDotPlotOrderedGroupsReachGraph() throws {
        let book = try DelimitedWorkbook.read(Data("Y,Outer,Inner\n1,a,x\n2,b,y".utf8), name: "Order")
        let sheet = try XCTUnwrap(book.sheets.first)
        let groups = AnalysisInspector.orderedDotPlotGroups(selected: ["C2", "C3"], saved: ["C3", "C2"],
                                                            columns: sheet.columns.map(\.id))
        let result = try SessionCommands.execute("DOTPLOT C1 * " + groups.joined(separator: " ") + ".",
                                                 workbook: book, sheetID: sheet.id)
        XCTAssertNil(result.issue)
        let table = try XCTUnwrap(result.reports.first?.minitabTables?.first)
        let plot = try XCTUnwrap(DotPlot(table: table))
        XCTAssertEqual(plot.groups.map(\.label), ["x · a", "y · b"])
    }
    func testDotPlotGroupLimitsFollowNumberOfResponses() throws {
        let one = ["C1"], multiple = ["C1", "C2"]
        let three = ["C3", "C4", "C5"], four = three + ["C6"], five = four + ["C7"]
        XCTAssertNoThrow(try AnalysisInspector.validateCategoryGroups(method: .dotPlot, responses: one, groups: four))
        XCTAssertThrowsError(try AnalysisInspector.validateCategoryGroups(method: .dotPlot, responses: one, groups: five))
        XCTAssertNoThrow(try AnalysisInspector.validateCategoryGroups(method: .dotPlot, responses: multiple, groups: three))
        XCTAssertThrowsError(try AnalysisInspector.validateCategoryGroups(method: .dotPlot, responses: multiple, groups: four))
        XCTAssertNoThrow(try AnalysisInspector.validateCategoryGroups(method: .intervalPlot, responses: multiple, groups: four))
        XCTAssertThrowsError(try AnalysisInspector.validateCategoryGroups(method: .dotPlot, responses: [], groups: []))
    }

    func testDotPlotVariableLevelIsAvailableOnlyForSupportedLayout() {
        func available(_ responses: Int, _ groups: Int, _ overlay: Bool, _ panels: Bool, _ stack: Bool) -> Bool {
            AnalysisInspector.canOrderDotVariables(responseCount: responses, groupCount: groups,
                                                   overlay: overlay, hasPanels: panels, stack: stack)
        }
        XCTAssertTrue(available(2, 1, true, false, false))
        XCTAssertFalse(available(1, 1, true, false, false))
        XCTAssertFalse(available(2, 0, true, false, false))
        XCTAssertFalse(available(2, 1, false, false, false))
        XCTAssertFalse(available(2, 1, true, true, false))
        XCTAssertFalse(available(2, 1, true, false, true))
    }
    func testGraphBrushCommandsRejectMissingSelectionInsteadOfUsingAllRows() throws {
        let book = try DelimitedWorkbook.read(Data("X,Y\n1,10\n2,20\n3,30".utf8), name: "Brush")
        let sheet = try XCTUnwrap(book.sheets.first)
        func command(_ mode: String) -> String {
            (["PLOT C2*C1"] + AnalysisInspector.graphBrushCommands(mode)).joined(separator: ";\n") + "."
        }
        let all = try SessionCommands.execute(command(""), workbook: book, sheetID: sheet.id)
        XCTAssertNil(all.issue)
        XCTAssertNil(try AnalysisInspector.graphBrushSubset("", rows: []))
        for mode in ["INCLUDE", "EXCLUDE"] {
            XCTAssertThrowsError(try AnalysisInspector.graphBrushSubset(mode, rows: []))
            let subset = try XCTUnwrap(AnalysisInspector.graphBrushSubset(mode, rows: [2]))
            XCTAssertEqual(subset.include, mode == "INCLUDE")
            XCTAssertEqual(subset.rows, [2])
            let missing = try SessionCommands.execute(command(mode), workbook: book, sheetID: sheet.id)
            XCTAssertNotNil(missing.issue)
            XCTAssertTrue(missing.reports.isEmpty)
            let selection = SessionCommands.BrushedSelection(revision: sheet.dataRevision, rows: [2])
            let selected = try SessionCommands.execute(command(mode), workbook: book, sheetID: sheet.id,
                brushedSelections: [sheet.id: selection])
            XCTAssertNil(selected.issue)
            let plot = try XCTUnwrap(selected.reports.first?.minitabTables.flatMap(MarginalPlot.init(tables:)))
            XCTAssertEqual(plot.observationRows, mode == "INCLUDE" ? [2] : [1, 3])
        }
    }

    func testBubbleBrushUsesSelectedRowsAndRejectsStaleSelection() throws {
        let book = try DelimitedWorkbook.read(Data("X,Y,Size\n1,10,2\n2,20,3\n3,30,4\n4,40,5".utf8), name: "Bubble brush")
        let sheet = try XCTUnwrap(book.sheets.first)
        let rows: IndexSet = [1, 3]
        XCTAssertTrue(try AnalysisInspector.bubbleBrushCommands(nil, sheet: sheet, rows: rows).isEmpty)
        for mode in ["INCLUDE", "EXCLUDE"] {
            let brush = AnalysisInspector.ECDFBrush(mode: mode, revision: sheet.dataRevision, rows: rows)
            let commands = try AnalysisInspector.bubbleBrushCommands(brush, sheet: sheet, rows: rows)
            let text = (["BUBBLEPLOT C2 * C1", "BSIZE C3"] + commands).joined(separator: ";\n") + "."
            let selection = SessionCommands.BrushedSelection(revision: sheet.dataRevision, rows: rows)
            let result = try SessionCommands.execute(text, workbook: book, sheetID: sheet.id,
                                                     brushedSelections: [sheet.id: selection])
            XCTAssertNil(result.issue)
            let report = try XCTUnwrap(result.reports.first)
            let plot = try XCTUnwrap(BubblePlot.panels(in: report.minitabTables ?? []).first?.plot)
            let expected = mode == "INCLUDE" ? [1, 3] : [2, 4]
            XCTAssertEqual(plot.points.map(\.row), expected)
            let native = try SigmaProject.decode(SigmaProject(workbook: book, runs: [report]).encode())
            let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
            defer { try? FileManager.default.removeItem(at: file) }
            try MinitabProjectWriting.encode(native).write(to: file)
            let saved = try XCTUnwrap(WorkbookReading.openProject(file).runs.first)
            XCTAssertEqual(BubblePlot.panels(in: saved.minitabTables ?? []).first?.plot.points.map(\.row), expected)
            let missing = try SessionCommands.execute(text, workbook: book, sheetID: sheet.id)
            XCTAssertNotNil(missing.issue)
            XCTAssertTrue(missing.reports.isEmpty)
            XCTAssertThrowsError(try AnalysisInspector.bubbleBrushCommands(brush, sheet: sheet, rows: []))
            XCTAssertThrowsError(try AnalysisInspector.bubbleBrushCommands(brush, sheet: sheet, rows: [2]))
            let old = AnalysisInspector.ECDFBrush(mode: mode, revision: UUID(), rows: rows)
            XCTAssertThrowsError(try AnalysisInspector.bubbleBrushCommands(old, sheet: sheet, rows: rows))
        }
    }

    func testBubbleLabelsSurviveProjectAndDocumentExport() throws {
        _ = NSApplication.shared
        let book = try DelimitedWorkbook.read(Data("X,Y,Size,Group\n1,10,2,A\n2,20,3,B\n3,30,4,A".utf8), name: "Bubble labels")
        let labels = try AnalysisInspector.marginalLabelCommands(title: "График \"А\"", x: "Время", y: "Отклик",
                                                                 subtitles: ["Подзаголовок"], footnotes: ["Сноска"])
        let text = (["BUBBLEPLOT C2 * C1", "BSIZE C3", "BSYMBOL C4"] + labels).joined(separator: ";\n") + "."
        let output = try SessionCommands.execute(text, workbook: book, sheetID: 0)
        XCTAssertNil(output.issue)
        let run = try XCTUnwrap(output.reports.first)
        XCTAssertEqual(run.title, "График \"А\"")
        let original = try XCTUnwrap(BubblePlot.panels(in: run.minitabTables ?? []).first?.plot)
        XCTAssertEqual(original.subtitle, "Подзаголовок")
        XCTAssertEqual(original.footnote, "Сноска")
        XCTAssertEqual(original.scatter.x.name, "Время")
        XCTAssertEqual(original.scatter.y.name, "Отклик")
        let native = try SigmaProject.decode(SigmaProject(workbook: book, runs: [run]).encode())
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: file) }
        try MinitabProjectWriting.encode(native).write(to: file)
        let reopened = try XCTUnwrap(WorkbookReading.openProject(file).runs.first)
        let plot = try XCTUnwrap(BubblePlot.panels(in: reopened.minitabTables ?? []).first?.plot)
        XCTAssertEqual(plot.subtitle, original.subtitle)
        XCTAssertEqual(plot.footnote, original.footnote)
        XCTAssertEqual(plot.scatter.x.name, original.scatter.x.name)
        XCTAssertEqual(plot.scatter.y.name, original.scatter.y.name)
        let blocks = try ResultDocumentExport.blocks(for: reopened, source: .current)
        for format in [ResultDocumentFormat.html, .rtf] { XCTAssertFalse(try format.encode(blocks).isEmpty) }
        if let folder = ProcessInfo.processInfo.environment["SIGMATAB_BUBBLE_LABEL_SAMPLE"] {
            let image = try XCTUnwrap(blocks.compactMap { if case .image(let data) = $0 { return data }; return nil }.first)
            try image.write(to: URL(fileURLWithPath: folder).appendingPathComponent("bubble-labels.png"))
        }
        XCTAssertThrowsError(try AnalysisInspector.marginalLabelCommands(title: "A\nDELETE C1", x: nil, y: nil))
    }

    func testAllGraphBrushCommandRoutesRejectMissingSelection() throws {
        let book = try DelimitedWorkbook.read(Data("X,Y\n1,10\n2,20\n3,30\n4,40\n5,50\n6,60".utf8), name: "Brush")
        let sheet = try XCTUnwrap(book.sheets.first)
        for graph in ["PPLOT C1", "PLOT C2 * C1", "MARGPLOT C2 * C1", "DOTPLOT C1", "INDPLOT C1"] {
            let all = try SessionCommands.execute(graph + ".", workbook: book, sheetID: sheet.id)
            XCTAssertNil(all.issue, graph)
            XCTAssertFalse(all.reports.isEmpty, graph)
            for mode in ["INCLUDE", "EXCLUDE"] {
                let command = ([graph] + AnalysisInspector.graphBrushCommands(mode)).joined(separator: ";\n") + "."
                let missing = try SessionCommands.execute(command, workbook: book, sheetID: sheet.id)
                XCTAssertNotNil(missing.issue, "\(graph) \(mode)")
                XCTAssertTrue(missing.issue?.contains("Сначала выделите точки графика") == true, "\(graph) \(mode)")
                XCTAssertTrue(missing.reports.isEmpty, "\(graph) \(mode)")
            }
        }
    }

    func testThreeDimensionalSymbolInputsReachGroupedPlotAndRejectUnsafeText() throws {
        let book = try DelimitedWorkbook.read(Data("X,Y,Z,Group,Types,Colors\n1,3,5,A,2,25\n2,4,6,B,3,74\n".utf8), name: "Symbols")
        let sheet = try XCTUnwrap(book.sheets.first)
        for (types, colors) in [("2 3", "25 74"), ("c5", "C6")] {
            let commands = try AnalysisInspector.threeDimensionalSymbolCommands(types: types, colors: colors, sheet: sheet)
            let result = try SessionCommands.execute((["PLTX C3*C2*C1", "SYMBOL C4"] + commands).joined(separator: ";\n") + ".", workbook: book, sheetID: sheet.id)
            XCTAssertNil(result.issue)
            let plot = try XCTUnwrap(result.reports.first?.minitabTables.flatMap { ScatterPlot3D.plots(in: $0).first?.plot })
            XCTAssertEqual(plot.settings.groupSymbols, [2, 3])
            XCTAssertEqual(plot.settings.groupColors, [25, 74])
        }
        XCTAssertEqual(try AnalysisInspector.threeDimensionalSymbolCommands(types: nil, colors: "  ", sheet: sheet), [])
        for unsafe in ["2; DELETE C1", "C999", "C4", "2 C5", "1.5"] {
            XCTAssertThrowsError(try AnalysisInspector.threeDimensionalSymbolCommands(types: unsafe, colors: nil, sheet: sheet), unsafe)
        }
    }

    func testThreeDimensionalLegacySettingsStillRestore() async throws {
        _ = NSApplication.shared
        let workspace = Workspace()
        workspace.openDemo()
        let sheetID = try XCTUnwrap(workspace.activeSheetID)
        let key = "analysis-3d/\(sheetID)"
        let legacy: [String: Any] = ["y": "C1", "responses": ["C1", "C999"], "groups": [],
            "symbols": true, "projections": false, "direction": 2, "base": "7", "box": 2,
            "legend": true, "omitMissing": false, "wireframe": false, "surfaceSymbols": false,
            "surfaceProjections": false, "brightness": "", "meshX": "", "meshY": "",
            "power": "", "polynomial": false, "boundary": "", "standardize": true]
        workspace.project?.dialogSettings = [key: try JSONSerialization.data(withJSONObject: legacy)]
        workspace.analysisRequest = .init(sheetID: sheetID, method: .surfacePlot3D)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1200, height: 750),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let view = NSHostingView(rootView: WorkspaceView(workspace: workspace))
        window.contentView = view
        var restored: [String: Any]?
        for _ in 0..<80 {
            view.layoutSubtreeIfNeeded()
            if let data = workspace.project?.dialogSettings?[key],
               let decoded = try JSONSerialization.jsonObject(with: data) as? [String: Any],
               Set(decoded["responses"] as? [String] ?? []) == ["C1"] {
                restored = decoded
                break
            }
            try await Task.sleep(for: .milliseconds(25))
        }
        XCTAssertEqual(restored?["y"] as? String, "C1")
        XCTAssertEqual(restored?["base"] as? String, "7")
        XCTAssertEqual(restored?["direction"] as? Int, 2)
    }

    func testThreeDimensionalSettingsRestoreAndDiscardMissingColumns() async throws {
        _ = NSApplication.shared
        let workspace = Workspace()
        workspace.openDemo()
        let sheetID = try XCTUnwrap(workspace.activeSheetID)
        let key = "analysis-3d/\(sheetID)"
        let saved: [String: Any] = [
            "x": "C2", "y": "C1", "responses": ["C1", "C2", "C999"], "groups": ["C2", "C999"],
            "symbols": false, "projections": true, "direction": 2, "base": "7", "box": 2,
            "legend": false, "omitMissing": true, "wireframe": true, "surfaceSymbols": true,
            "surfaceProjections": true, "brightness": "75", "meshX": "9", "meshY": "11",
            "power": "2", "polynomial": true, "boundary": "3", "standardize": false,
            "symbolTypes": "2 3", "symbolColors": "C3", "symbolSize": "2"
        ]
        workspace.project?.dialogSettings = [key: try JSONSerialization.data(withJSONObject: saved)]
        workspace.analysisRequest = .init(sheetID: sheetID, method: .surfacePlot3D)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1200, height: 750),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let view = NSHostingView(rootView: WorkspaceView(workspace: workspace))
        window.contentView = view
        view.layoutSubtreeIfNeeded()
        var restored: [String: Any]?
        for _ in 0..<80 {
            if let data = workspace.project?.dialogSettings?[key],
               let decoded = try JSONSerialization.jsonObject(with: data) as? [String: Any],
               decoded["x"] == nil, Set(decoded["responses"] as? [String] ?? []) == ["C1"],
               Set(decoded["groups"] as? [String] ?? []) == ["C2"] {
                restored = decoded
                break
            }
            try await Task.sleep(for: .milliseconds(25))
        }
        XCTAssertEqual(restored?["y"] as? String, "C1")
        XCTAssertEqual(restored?["direction"] as? Int, 2)
        XCTAssertEqual(restored?["wireframe"] as? Bool, true)
        XCTAssertEqual(restored?["meshX"] as? String, "9")
        XCTAssertEqual(restored?["boundary"] as? String, "3")
        XCTAssertEqual(restored?["standardize"] as? Bool, false)
        XCTAssertEqual(restored?["symbolTypes"] as? String, "2 3")
        XCTAssertEqual(restored?["symbolColors"] as? String, "C3")
        XCTAssertEqual(restored?["symbolSize"] as? String, "2")

        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("ThreeDimensional.sigmatab")
        try XCTUnwrap(workspace.project).encode().write(to: url, options: .atomic)
        let opened = Workspace()
        opened.open(url, from: .project)
        for _ in 0..<120 {
            if !opened.loading { break }
            try await Task.sleep(for: .milliseconds(25))
        }
        XCTAssertFalse(opened.loading)
        XCTAssertNil(opened.error)
        let reopenedData = try XCTUnwrap(opened.project?.dialogSettings?[key])
        let reopened = try XCTUnwrap(JSONSerialization.jsonObject(with: reopenedData) as? [String: Any])
        XCTAssertEqual(reopened["wireframe"] as? Bool, true)
        XCTAssertEqual(reopened["base"] as? String, "7")
        XCTAssertEqual(reopened["symbolTypes"] as? String, "2 3")
        XCTAssertEqual(reopened["symbolColors"] as? String, "C3")
        XCTAssertEqual(reopened["symbolSize"] as? String, "2")
        XCTAssertEqual(Set(reopened["groups"] as? [String] ?? []), ["C2"])

        workspace.editSheet(sheetID, action: "Удалить столбец") { try $0.deleteColumn(id: "C1") }
        var afterDeletion: [String: Any]?
        for _ in 0..<80 {
            if let data = workspace.project?.dialogSettings?[key],
               let decoded = try JSONSerialization.jsonObject(with: data) as? [String: Any],
               decoded["y"] == nil, (decoded["responses"] as? [String])?.isEmpty == true {
                afterDeletion = decoded
                break
            }
            try await Task.sleep(for: .milliseconds(25))
        }
        XCTAssertEqual(afterDeletion?["meshX"] as? String, "9")
    }

    func testContourRestoresAndValidatesWorksheetColumns() async throws {
        _ = NSApplication.shared
        let workspace = Workspace()
        workspace.openDemo()
        let sheetID = try XCTUnwrap(workspace.activeSheetID)
        let key = "analysis-contour/\(sheetID)"
        let saved: [String: Any] = ["x": "C2", "y": "C1", "responses": ["C1", "C2", "C999"],
                                    "levels": "1 2 3", "levelCount": "", "meshX": "9", "meshY": "11",
                                    "power": "2", "polynomial": false, "boundary": "", "standardize": true,
                                    "areas": false, "lines": true, "symbols": true, "legend": false]
        workspace.project?.dialogSettings = [key: try JSONSerialization.data(withJSONObject: saved)]
        workspace.analysisRequest = .init(sheetID: sheetID, method: .contourPlot)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1200, height: 750),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let view = NSHostingView(rootView: WorkspaceView(workspace: workspace))
        window.contentView = view
        view.layoutSubtreeIfNeeded()
        var restored: [String: Any]?
        for _ in 0..<80 {
            if let data = workspace.project?.dialogSettings?[key],
               let decoded = try JSONSerialization.jsonObject(with: data) as? [String: Any],
               Set(decoded["responses"] as? [String] ?? []) == ["C1"], decoded["x"] == nil {
                restored = decoded
                break
            }
            try await Task.sleep(for: .milliseconds(25))
        }
        XCTAssertEqual(restored?["y"] as? String, "C1")
        XCTAssertEqual(restored?["levels"] as? String, "1 2 3")
        XCTAssertEqual(restored?["meshX"] as? String, "9")
        XCTAssertEqual(restored?["meshY"] as? String, "11")
        XCTAssertEqual(restored?["areas"] as? Bool, false)
        XCTAssertEqual(restored?["lines"] as? Bool, true)
        XCTAssertEqual(restored?["symbols"] as? Bool, true)
        XCTAssertEqual(restored?["legend"] as? Bool, false)

        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("Contour.sigmatab")
        try XCTUnwrap(workspace.project).encode().write(to: url, options: .atomic)
        let opened = Workspace()
        opened.open(url, from: .project)
        for _ in 0..<120 {
            if !opened.loading { break }
            try await Task.sleep(for: .milliseconds(25))
        }
        XCTAssertFalse(opened.loading)
        XCTAssertNil(opened.error)
        let reopenedData = try XCTUnwrap(opened.project?.dialogSettings?[key])
        let reopened = try XCTUnwrap(JSONSerialization.jsonObject(with: reopenedData) as? [String: Any])
        XCTAssertEqual(reopened["levels"] as? String, "1 2 3")
        XCTAssertEqual(Set(reopened["responses"] as? [String] ?? []), ["C1"])

        workspace.editSheet(sheetID, action: "Удалить столбец") { try $0.deleteColumn(id: "C1") }
        var afterDeletion: [String: Any]?
        for _ in 0..<80 {
            if let data = workspace.project?.dialogSettings?[key],
               let decoded = try JSONSerialization.jsonObject(with: data) as? [String: Any],
               decoded["y"] == nil, (decoded["responses"] as? [String])?.isEmpty == true {
                afterDeletion = decoded
                break
            }
            try await Task.sleep(for: .milliseconds(25))
        }
        XCTAssertEqual(afterDeletion?["levels"] as? String, "1 2 3")
    }

    func testParallelCoordinatesSettingsRestorePerSheetAndAfterReopening() async throws {
        _ = NSApplication.shared
        let first = Worksheet(id: 1, name: "Profiles", rowCount: 3, columns: [
            Column(id: "C1", name: "X", kind: .numeric, values: [.number(1), .number(2), .number(3)]),
            Column(id: "C2", name: "Y", kind: .numeric, values: [.number(3), .number(2), .number(1)]),
            Column(id: "C3", name: "Team", kind: .text, values: [.text("A"), .text("A"), .text("B")]),
            Column(id: "C4", name: "Label", kind: .text, values: [.text("one"), .text("two"), .text("three")]),
            Column(id: "C5", name: "Panel", kind: .text, values: [.text("P1"), .text("P2"), .text("P1")]),
            Column(id: "C7", name: "When", kind: .dateSerial, values: [.number(45_000), .number(45_001), .number(45_002)])
        ])
        let second = Worksheet(id: 2, name: "Other", rowCount: 2, columns: [
            Column(id: "C1", name: "X", kind: .numeric, values: [.number(1), .number(2)]),
            Column(id: "C2", name: "Y", kind: .numeric, values: [.number(4), .number(5)]),
            Column(id: "C3", name: "Team", kind: .text, values: [.text("A"), .text("B")])
        ])
        let workspace = Workspace()
        workspace.project = SigmaProject(workbook: Workbook(name: "Profiles", sheets: [first, second]))
        workspace.activeSheetID = first.id
        let firstKey = "analysis-parallel/\(first.id)"
        let secondKey = "analysis-parallel/\(second.id)"
        let savedFirst: [String: Any] = [
            "axes": ["C2", "C3", "C1", "C999"], "labels": "C4", "group": "C3", "mean": false,
            "panels": ["C5", "C7", "C999"], "independent": true, "scale": "SHARED", "sort": true
        ]
        let savedSecond: [String: Any] = [
            "axes": ["C2", "C999"], "mean": false, "panels": [], "independent": false,
            "scale": "STANDARD", "sort": true
        ]
        workspace.project?.dialogSettings = [
            firstKey: try JSONSerialization.data(withJSONObject: savedFirst),
            secondKey: try JSONSerialization.data(withJSONObject: savedSecond)
        ]
        workspace.analysisRequest = .init(sheetID: first.id, method: .parallelCoordinates)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1200, height: 750),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let view = NSHostingView(rootView: WorkspaceView(workspace: workspace))
        window.contentView = view
        view.layoutSubtreeIfNeeded()
        var restoredFirst: [String: Any]?
        for _ in 0..<80 {
            if let data = workspace.project?.dialogSettings?[firstKey],
               let decoded = try JSONSerialization.jsonObject(with: data) as? [String: Any],
               decoded["axes"] as? [String] == ["C2", "C1"],
               decoded["panels"] as? [String] == ["C5"] {
                restoredFirst = decoded
                break
            }
            try await Task.sleep(for: .milliseconds(25))
        }
        XCTAssertEqual(restoredFirst?["axes"] as? [String], ["C2", "C1"])
        XCTAssertEqual(restoredFirst?["labels"] as? String, "C4")
        XCTAssertEqual(restoredFirst?["group"] as? String, "C3")
        XCTAssertEqual(restoredFirst?["mean"] as? Bool, false)
        XCTAssertEqual(restoredFirst?["panels"] as? [String], ["C5"])
        XCTAssertEqual(restoredFirst?["independent"] as? Bool, true)
        XCTAssertEqual(restoredFirst?["scale"] as? String, "SHARED")
        XCTAssertEqual(restoredFirst?["sort"] as? Bool, true)

        workspace.activeSheetID = second.id
        var restoredSecond: [String: Any]?
        for _ in 0..<80 {
            view.layoutSubtreeIfNeeded()
            if let data = workspace.project?.dialogSettings?[secondKey],
               let decoded = try JSONSerialization.jsonObject(with: data) as? [String: Any],
               decoded["axes"] as? [String] == ["C2"] {
                restoredSecond = decoded
                break
            }
            try await Task.sleep(for: .milliseconds(25))
        }
        XCTAssertEqual(restoredSecond?["axes"] as? [String], ["C2"])
        XCTAssertEqual(restoredSecond?["scale"] as? String, "STANDARD")
        XCTAssertEqual(restoredSecond?["sort"] as? Bool, true)
        XCTAssertEqual(Set(restoredSecond?["panels"] as? [String] ?? []), [])
        let firstAfterSwitch = try XCTUnwrap(workspace.project?.dialogSettings?[firstKey])
        let decodedFirstAfterSwitch = try XCTUnwrap(JSONSerialization.jsonObject(with: firstAfterSwitch) as? [String: Any])
        XCTAssertEqual(decodedFirstAfterSwitch["axes"] as? [String], ["C2", "C1"])
        XCTAssertEqual(decodedFirstAfterSwitch["scale"] as? String, "SHARED")

        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("Parallel.sigmatab")
        try XCTUnwrap(workspace.project).encode().write(to: url, options: .atomic)
        let opened = Workspace()
        opened.open(url, from: .project)
        for _ in 0..<120 {
            if !opened.loading { break }
            try await Task.sleep(for: .milliseconds(25))
        }
        XCTAssertFalse(opened.loading)
        XCTAssertNil(opened.error)
        let reopenedFirst = try XCTUnwrap(opened.project?.dialogSettings?[firstKey])
        let decodedFirst = try XCTUnwrap(JSONSerialization.jsonObject(with: reopenedFirst) as? [String: Any])
        XCTAssertEqual(decodedFirst["axes"] as? [String], ["C2", "C1"])
        XCTAssertEqual(decodedFirst["scale"] as? String, "SHARED")
        XCTAssertEqual(decodedFirst["sort"] as? Bool, true)
        let reopenedSecond = try XCTUnwrap(opened.project?.dialogSettings?[secondKey])
        let decodedSecond = try XCTUnwrap(JSONSerialization.jsonObject(with: reopenedSecond) as? [String: Any])
        XCTAssertEqual(decodedSecond["axes"] as? [String], ["C2"])
        XCTAssertEqual(decodedSecond["scale"] as? String, "STANDARD")
    }

    func testChangingDistributionResetsParametersOnlyWhenFamilyChanges() {
        var settings = DistributionPlotSettings()
        settings.first = "55"
        settings.second = "77"
        settings.selectFamily(.normal)
        XCTAssertEqual(settings.first, "55")
        settings.selectFamily(.gamma)
        XCTAssertEqual(settings.family, .gamma)
        XCTAssertEqual(settings.first, String(ContinuousDistribution.gamma.defaults.first))
        XCTAssertEqual(settings.second, String(ContinuousDistribution.gamma.defaults.second))
    }

    func testSavedDistributionDialogKeepsTheMiddleProbabilityInterval() throws {
        let savedForm: [String: Any] = ["family": "NORMAL", "first": "0", "second": "1", "third": "",
                                        "valuesColumn": "", "probabilitiesColumn": "", "countTrials": true,
                                        "region": 4, "byX": false, "lower": "0.1", "upper": "0.8"]
        let settings = try JSONDecoder().decode(DistributionPlotSettings.self,
                                                from: JSONSerialization.data(withJSONObject: savedForm))
        let lines = try settings.commands { text, _ in try XCTUnwrap(Double(text)) }
        let tokens = try XCTUnwrap(lines.last).split(separator: " ")
        XCTAssertEqual(tokens.first, "SHVALUE")
        XCTAssertEqual(tokens.count, 3)
        XCTAssertEqual(try XCTUnwrap(Double(tokens[1])), 0.1, accuracy: 1e-12)
        XCTAssertEqual(try XCTUnwrap(Double(tokens[2])), 0.2, accuracy: 1e-12)
    }

    func testDistributionSettingsRestoreWithoutResettingParameters() async throws {
        _ = NSApplication.shared
        let workspace = Workspace()
        workspace.openDemo()
        let sheetID = try XCTUnwrap(workspace.activeSheetID)
        let key = "analysis-distribution-plot/\(sheetID)"
        let primary: [String: Any] = ["family": "DISCRETE", "first": "7", "second": "8", "third": "9",
                                      "valuesColumn": "C1", "probabilitiesColumn": "C999", "countTrials": true,
                                      "byX": false, "lower": "3", "upper": "4"]
        let comparison: [String: Any] = ["family": "NORMAL", "first": "3", "second": "4", "third": "",
                                         "valuesColumn": "", "probabilitiesColumn": "", "countTrials": true,
                                         "byX": true, "lower": "", "upper": ""]
        let saved: [String: Any] = ["primary": primary, "comparison": comparison, "compares": true, "separates": true]
        workspace.project?.dialogSettings = [key: try JSONSerialization.data(withJSONObject: saved)]
        workspace.analysisRequest = .init(sheetID: sheetID, method: .distributionPlot)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1200, height: 750),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let view = NSHostingView(rootView: WorkspaceView(workspace: workspace))
        window.contentView = view
        view.layoutSubtreeIfNeeded()
        var restored: [String: Any]?
        for _ in 0..<80 {
            if let data = workspace.project?.dialogSettings?[key],
               let decoded = try JSONSerialization.jsonObject(with: data) as? [String: Any],
               let first = decoded["primary"] as? [String: Any], first["probabilitiesColumn"] as? String == "" {
                restored = decoded
                break
            }
            try await Task.sleep(for: .milliseconds(25))
        }
        let first = try XCTUnwrap(restored?["primary"] as? [String: Any])
        let second = try XCTUnwrap(restored?["comparison"] as? [String: Any])
        XCTAssertEqual(first["family"] as? String, "DISCRETE")
        XCTAssertEqual(first["first"] as? String, "7")
        XCTAssertEqual(first["valuesColumn"] as? String, "C1")
        XCTAssertEqual(second["first"] as? String, "3")
        XCTAssertEqual(second["second"] as? String, "4")
        XCTAssertEqual(restored?["compares"] as? Bool, true)
        XCTAssertEqual(restored?["separates"] as? Bool, true)
        try await Task.sleep(for: .milliseconds(200))
        let finalData = try XCTUnwrap(workspace.project?.dialogSettings?[key])
        let finalForm = try XCTUnwrap(JSONSerialization.jsonObject(with: finalData) as? [String: Any])
        XCTAssertEqual((finalForm["primary"] as? [String: Any])?["first"] as? String, "7")
        XCTAssertEqual((finalForm["comparison"] as? [String: Any])?["first"] as? String, "3")

        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("Distributions.sigmatab")
        try XCTUnwrap(workspace.project).encode().write(to: url, options: .atomic)
        let opened = Workspace()
        opened.open(url, from: .project)
        for _ in 0..<120 {
            if !opened.loading { break }
            try await Task.sleep(for: .milliseconds(25))
        }
        XCTAssertFalse(opened.loading)
        XCTAssertNil(opened.error)
        opened.analysisRequest = .init(sheetID: sheetID, method: .distributionPlot)
        let reopenedView = NSHostingView(rootView: WorkspaceView(workspace: opened))
        window.contentView = reopenedView
        for _ in 0..<80 {
            reopenedView.layoutSubtreeIfNeeded()
            if opened.analysisRequest == nil { break }
            try await Task.sleep(for: .milliseconds(25))
        }
        XCTAssertNil(opened.analysisRequest)
        try await Task.sleep(for: .milliseconds(150))
        func textFields(_ root: NSView) -> [NSTextField] {
            ((root as? NSTextField).map { [$0] } ?? []) + root.subviews.flatMap(textFields)
        }
        func isOutsideTable(_ field: NSTextField) -> Bool {
            var parent = field.superview
            while let view = parent {
                if view is NSTableView { return false }
                parent = view.superview
            }
            return true
        }
        let parameters = textFields(reopenedView).filter { $0.isEditable && isOutsideTable($0) }
        XCTAssertEqual(parameters.map(\.stringValue), ["3", "4"])
    }

    func testECDFHistoricalNormalParametersReachFittedCurve() throws {
        XCTAssertEqual(try AnalysisInspector.ecdfHistoricalCommands(mean: nil, deviation: nil), [])
        XCTAssertThrowsError(try AnalysisInspector.ecdfHistoricalCommands(mean: 10, deviation: nil))
        XCTAssertEqual(try AnalysisInspector.ecdfHistoricalCommands(mean: nil, deviation: 2), ["HPARAMETERS '*' 2.0"])
        XCTAssertThrowsError(try AnalysisInspector.ecdfHistoricalCommands(mean: 10, deviation: 0))
        XCTAssertThrowsError(try AnalysisInspector.ecdfHistoricalCommands(mean: .nan, deviation: 2))
        let parameters = try AnalysisInspector.ecdfHistoricalCommands(mean: 10, deviation: 2)
        let workbook = try DelimitedWorkbook.read(Data("X\n1\n2\n3\n".utf8), name: "ECDF")
        let command = (["ECDF C1", "DISTRIBUTION", "NORMAL"] + parameters + ["PTILES 50 84.1344746068543"]).joined(separator: ";\n") + "."
        let output = try SessionCommands.execute(command, workbook: workbook, sheetID: workbook.sheets[0].id)
        XCTAssertNil(output.issue)
        let run = try XCTUnwrap(output.reports.first)
        let series = try XCTUnwrap(run.minitabTables.flatMap(EmpiricalCDF.init)?.series.first)
        XCTAssertEqual(series.references.count, 2)
        XCTAssertEqual(series.references[0].point.x, 10, accuracy: 1e-10)
        XCTAssertEqual(series.references[1].point.x, 12, accuracy: 1e-7)
        let project = SigmaProject(workbook: workbook, runs: [run])
        let reopened = try SigmaProject.decode(project.encode())
        let restored = try XCTUnwrap(reopened.runs.first?.minitabTables.flatMap(EmpiricalCDF.init)?.series.first)
        XCTAssertEqual(restored.references[1].point.x, 12, accuracy: 1e-7)
    }

    func testECDFHistoricalFamiliesUseTheirParameterOrder() throws {
        let book = try DelimitedWorkbook.read(Data("X\n3\n4\n5\n".utf8), name: "Historical ECDF")
        let cases: [(CapabilityDistribution, [Double?], Double)] = [
            (.weibull, [2, 3], 1 - exp(-1)), (.gamma, [1, 3], 1 - exp(-1)),
            (.exponential, [3], 1 - exp(-1)), (.shiftedLognormal, [0, 1, 2], 0.5)
        ]
        for (family, values, expected) in cases {
            let parameters = try AnalysisInspector.ecdfHistoricalCommands(values: values, parameters: family.parameters)
            let command = (["ECDF C1", "DISTRIBUTION", family.rawValue] + parameters + ["PTILES 3", "DVALUE"]).joined(separator: ";\n") + "."
            let result = try SessionCommands.execute(command, workbook: book, sheetID: book.sheets[0].id)
            XCTAssertNil(result.issue, family.rawValue)
            let run = try XCTUnwrap(result.reports.first)
            let point = try XCTUnwrap(run.minitabTables.flatMap(EmpiricalCDF.init)?.series.first?.references.first?.point)
            XCTAssertEqual(point.x, 3)
            XCTAssertEqual(point.probability, expected, accuracy: 1e-10, family.rawValue)
            let project = try SigmaProject.decode(SigmaProject(workbook: book, runs: [run]).encode())
            let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
            defer { try? FileManager.default.removeItem(at: url) }
            try MinitabProjectWriting.encode(project).write(to: url)
            let restored = try XCTUnwrap(WorkbookReading.openProject(url).runs.first?.minitabTables.flatMap(EmpiricalCDF.init)?.series.first?.references.first?.point)
            XCTAssertEqual(restored.probability, expected, accuracy: 1e-10, family.rawValue)
        }
        XCTAssertEqual(try AnalysisInspector.ecdfHistoricalCommands(values: [nil, nil], parameters: [.shape, .scale]), [])
        XCTAssertEqual(try AnalysisInspector.ecdfHistoricalCommands(values: [2, nil, 0.5], parameters: [.shape, .scale, .threshold]),
                       ["HPARAMETERS 2.0 '*' 0.5"])
        XCTAssertThrowsError(try AnalysisInspector.ecdfHistoricalCommands(values: [0, 3], parameters: [.shape, .scale]))
        XCTAssertThrowsError(try AnalysisInspector.ecdfHistoricalCommands(values: [3], parameters: [.shape, .scale]))
        XCTAssertThrowsError(try AnalysisInspector.ecdfHistoricalCommands(values: [.infinity], parameters: [.scale]))
    }

    func testECDFBrushRequiresSameRowsAndWorksheetRevision() throws {
        _ = NSApplication.shared
        let workspace = Workspace()
        workspace.openDemo()
        let sheet = try XCTUnwrap(workspace.activeSheet)
        let rows = IndexSet([1, 3])
        let saved = AnalysisInspector.ECDFBrush(mode: "INCLUDE", revision: sheet.dataRevision, rows: rows)
        let restored = try JSONDecoder().decode(AnalysisInspector.ECDFBrush.self, from: JSONEncoder().encode(saved))
        XCTAssertTrue(restored.matches(sheet: sheet, rows: rows))
        XCTAssertFalse(restored.matches(sheet: sheet, rows: IndexSet([1, 4])))
        XCTAssertFalse(restored.matches(sheet: sheet, rows: []))
        var changed = sheet
        try changed.editCell(row: 0, columnID: "C1", text: "99")
        XCTAssertFalse(restored.matches(sheet: changed, rows: rows))
        let invalid = AnalysisInspector.ECDFBrush(mode: "INCLUDE", revision: sheet.dataRevision,
                                                   rows: IndexSet(integer: sheet.rowCount + 1))
        XCTAssertFalse(invalid.matches(sheet: sheet, rows: invalid.rows))
        let invalidMode = AnalysisInspector.ECDFBrush(mode: "INVALID", revision: sheet.dataRevision, rows: rows)
        XCTAssertFalse(invalidMode.matches(sheet: sheet, rows: rows))

        var legacyData = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(sheet)) as? [String: Any])
        legacyData.removeValue(forKey: "dataRevision")
        var legacy = try JSONDecoder().decode(Worksheet.self, from: JSONSerialization.data(withJSONObject: legacyData))
        XCTAssertNil(legacy.dataRevision)
        let legacyBrush = AnalysisInspector.ECDFBrush(mode: "EXCLUDE", revision: nil, rows: rows)
        XCTAssertTrue(legacyBrush.matches(sheet: legacy, rows: rows))
        try legacy.editCell(row: 0, columnID: "C1", text: "99")
        XCTAssertNotNil(legacy.dataRevision)
        XCTAssertFalse(legacyBrush.matches(sheet: legacy, rows: rows))
    }

    func testStaleBrushErrorClearsWhenSavedSelectionMatchesAgain() throws {
        _ = NSApplication.shared
        let workspace = Workspace()
        workspace.openDemo()
        let sheet = try XCTUnwrap(workspace.activeSheet)
        let savedRows = IndexSet([1, 3])
        let brush = AnalysisInspector.ECDFBrush(mode: "INCLUDE", revision: sheet.dataRevision, rows: savedRows)
        let stale = AnalysisInspector.staleBrushMessage

        // Пользователь вручную возвращает прежнее выделение: ошибка снимается.
        var error: String? = stale
        error = AnalysisInspector.clearedBrushErrorAfterSelectionChange(error, brush: brush, sheet: sheet, rows: savedRows)
        XCTAssertNil(error)

        // Несовпавшие строки и изменённый лист: ошибка остаётся.
        XCTAssertEqual(AnalysisInspector.clearedBrushErrorAfterSelectionChange(stale, brush: brush, sheet: sheet,
                                                                               rows: IndexSet([1, 4])), stale)
        var changed = sheet
        try changed.editCell(row: 0, columnID: "C1", text: "99")
        XCTAssertEqual(AnalysisInspector.clearedBrushErrorAfterSelectionChange(stale, brush: brush, sheet: changed,
                                                                               rows: savedRows), stale)

        // Другая ошибка не стирается даже при совпавшем выделении.
        let other = "Выберите переменные и до трёх столбцов группировки."
        XCTAssertEqual(AnalysisInspector.clearedBrushErrorAfterSelectionChange(other, brush: brush, sheet: sheet,
                                                                               rows: savedRows), other)

        // Последовательность: ошибка снята после возврата выделения и не возвращается.
        XCTAssertNil(AnalysisInspector.clearedBrushErrorAfterSelectionChange(nil, brush: brush, sheet: sheet,
                                                                              rows: savedRows))
    }

    func testECDFSavedSelectionAndTiedPointsOnBBFixture() throws {
        guard let path = ProcessInfo.processInfo.environment["SIGMATAB_ECDF_BRUSH_FIXTURE"] else {
            throw XCTSkip("SIGMATAB_ECDF_BRUSH_FIXTURE is not set")
        }
        let project = try SigmaProject.decode(Data(contentsOf: URL(fileURLWithPath: path)))
        let sheet = try XCTUnwrap(project.workbook.sheets.first)
        let settings = try XCTUnwrap(project.dialogSettings?["analysis-ecdf/\(sheet.id)"])
        let form = try XCTUnwrap(JSONSerialization.jsonObject(with: settings) as? [String: Any])
        let brushData = try JSONSerialization.data(withJSONObject: XCTUnwrap(form["brush"]))
        let brush = try JSONDecoder().decode(AnalysisInspector.ECDFBrush.self, from: brushData)
        XCTAssertEqual(brush.mode, "EXCLUDE")
        XCTAssertEqual(brush.rows, IndexSet([1, 3]))
        let changed = IndexSet([1, 4, 8, 11, 17])
        XCTAssertFalse(brush.matches(sheet: sheet, rows: changed))
        XCTAssertEqual(AnalysisInspector.clearedBrushErrorAfterSelectionChange(AnalysisInspector.staleBrushMessage,
                                                                               brush: brush, sheet: sheet, rows: changed),
                       AnalysisInspector.staleBrushMessage)
        XCTAssertTrue(brush.matches(sheet: sheet, rows: [1, 3]))
        XCTAssertNil(AnalysisInspector.clearedBrushErrorAfterSelectionChange(AnalysisInspector.staleBrushMessage,
                                                                             brush: brush, sheet: sheet, rows: [1, 3]))

        func points(_ command: String, selection: IndexSet? = nil) throws -> [EmpiricalCDF.Point] {
            let selected = selection.map { [sheet.id: SessionCommands.BrushedSelection(revision: sheet.dataRevision, rows: $0)] } ?? [:]
            let result = try SessionCommands.execute(command, workbook: project.workbook, sheetID: sheet.id, brushedSelections: selected)
            XCTAssertNil(result.issue)
            return try XCTUnwrap(result.reports.first?.minitabTables.flatMap(EmpiricalCDF.init)?.series.first?.points)
        }
        let all = try points("ECDF C1.")
        XCTAssertEqual(try XCTUnwrap(all.first { abs($0.x - 11.9) < 1e-12 }).sourceRows, [4, 17])
        XCTAssertEqual(try XCTUnwrap(all.first { abs($0.x - 12.1) < 1e-12 }).sourceRows, [1, 8])
        let selected = try points("ECDF C1;\nINCLUDE;\nBRUSHED.", selection: [1, 3])
        XCTAssertEqual(try XCTUnwrap(selected.first { abs($0.x - 12.1) < 1e-12 }).sourceRows, [1])
        XCTAssertEqual(selected.flatMap(\.sourceRows).sorted(), [1, 3])

        let excluded = try points("ECDF C1;\n\(brush.mode);\nBRUSHED.", selection: brush.rows)
        XCTAssertEqual(excluded.flatMap(\.sourceRows).sorted(), (1...24).filter { $0 != 1 && $0 != 3 })
        let remaining = try XCTUnwrap(excluded.first { abs($0.x - 12.1) < 1e-12 })
        XCTAssertEqual(remaining.sourceRows, [8])
        XCTAssertEqual(remaining.probability, 19.0 / 22, accuracy: 1e-12)
        XCTAssertEqual(try XCTUnwrap(excluded.last).probability, 1, accuracy: 1e-12)
    }

    func testECDFSavedBrushRequiresExplicitRestore() async throws {
        try await checkECDFSavedBrushRequiresExplicitRestore(mode: "INCLUDE")
    }

    func testRestoringSavedBrushReplacesActiveSelectionOnlyOnSameUnchangedSheet() throws {
        _ = NSApplication.shared
        let workspace = Workspace()
        workspace.openDemo()
        let sheet = try XCTUnwrap(workspace.activeSheet)
        let projectID = workspace.projectID
        let original = try XCTUnwrap(workspace.project)
        for mode in ["INCLUDE", "EXCLUDE"] {
            let saved = AnalysisInspector.ECDFBrush(mode: mode, revision: sheet.dataRevision, rows: [1, 3])
            workspace.brushRows([2, 4], of: sheet, add: false)
            XCTAssertEqual(workspace.brushedRows(for: sheet), [2, 4])
            XCTAssertTrue(AnalysisInspector.restoreSavedBrush(saved, projectID: projectID, sheetID: sheet.id, workspace: workspace))
            XCTAssertEqual(workspace.brushedRows(for: sheet), [1, 3])
            XCTAssertEqual(workspace.project, original)
            let selection = SessionCommands.BrushedSelection(revision: sheet.dataRevision, rows: workspace.brushedRows(for: sheet))
            let result = try SessionCommands.execute("ECDF C1;\n\(mode);\nBRUSHED.", workbook: original.workbook,
                                                     sheetID: sheet.id, brushedSelections: [sheet.id: selection])
            XCTAssertNil(result.issue)
            let plot = try XCTUnwrap(result.reports.first?.minitabTables.flatMap(EmpiricalCDF.init))
            let usedRows = plot.series.flatMap(\.points).flatMap(\.sourceRows).sorted()
            XCTAssertEqual(usedRows, mode == "INCLUDE" ? [1, 3] : (1...sheet.rowCount).filter { ![1, 3].contains($0) })
            workspace.brushRows([], of: sheet, add: false)
            XCTAssertTrue(AnalysisInspector.restoreSavedBrush(saved, projectID: projectID, sheetID: sheet.id, workspace: workspace))
            XCTAssertEqual(workspace.brushedRows(for: sheet), [1, 3])
        }
        workspace.brushRows([2, 4], of: sheet, add: false)
        let valid = AnalysisInspector.ECDFBrush(mode: "INCLUDE", revision: sheet.dataRevision, rows: [1, 3])
        let invalidMode = AnalysisInspector.ECDFBrush(mode: "INVALID", revision: sheet.dataRevision, rows: [1, 3])
        let empty = AnalysisInspector.ECDFBrush(mode: "INCLUDE", revision: sheet.dataRevision, rows: [])
        let outside = AnalysisInspector.ECDFBrush(mode: "INCLUDE", revision: sheet.dataRevision, rows: [sheet.rowCount + 1])
        let stale = AnalysisInspector.ECDFBrush(mode: "INCLUDE", revision: UUID(), rows: [1, 3])
        for bad in [invalidMode, empty, outside, stale] {
            XCTAssertFalse(AnalysisInspector.restoreSavedBrush(bad, projectID: projectID, sheetID: sheet.id, workspace: workspace))
            XCTAssertEqual(workspace.brushedRows(for: sheet), [2, 4])
        }
        XCTAssertFalse(AnalysisInspector.restoreSavedBrush(valid, projectID: UUID(), sheetID: sheet.id, workspace: workspace))
        XCTAssertFalse(AnalysisInspector.restoreSavedBrush(valid, projectID: projectID, sheetID: sheet.id + 1, workspace: workspace))
        XCTAssertEqual(workspace.brushedRows(for: sheet), [2, 4])
        workspace.newWorksheet()
        XCTAssertNotEqual(workspace.activeSheetID, sheet.id)
        XCTAssertFalse(AnalysisInspector.restoreSavedBrush(valid, projectID: projectID, sheetID: sheet.id, workspace: workspace))
        XCTAssertEqual(workspace.brushedRows(for: sheet), [2, 4])
        workspace.activeSheetID = sheet.id
        workspace.editSheet(sheet.id, action: "Изменить данные") { try $0.editCell(row: 0, columnID: "C1", text: "99") }
        let changed = try XCTUnwrap(workspace.activeSheet)
        workspace.brushRows([2, 4], of: changed, add: false)
        XCTAssertFalse(AnalysisInspector.restoreSavedBrush(valid, projectID: projectID, sheetID: sheet.id, workspace: workspace))
        XCTAssertEqual(workspace.brushedRows(for: changed), [2, 4])
    }

    func testECDFSavedExcludedBrushRequiresExplicitRestore() async throws {
        try await checkECDFSavedBrushRequiresExplicitRestore(mode: "EXCLUDE")
    }

    private func checkECDFSavedBrushRequiresExplicitRestore(mode: String) async throws {
        _ = NSApplication.shared
        let source = Workspace()
        source.openDemo()
        let sheet = try XCTUnwrap(source.activeSheet)
        let rows = IndexSet([1, 3])
        let brush = AnalysisInspector.ECDFBrush(mode: mode, revision: sheet.dataRevision, rows: rows)
        let brushObject = try JSONSerialization.jsonObject(with: JSONEncoder().encode(brush))
        let form: [String: Any] = ["inputs": ["C1"], "groups": [], "percent": true, "overlay": false,
                                   "fit": "NORMAL", "percentiles": "", "referenceValues": "", "brush": brushObject]
        source.project?.dialogSettings = ["analysis-ecdf/\(sheet.id)": try JSONSerialization.data(withJSONObject: form)]
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("ECDF.sigmatab")
        try XCTUnwrap(source.project).encode().write(to: url, options: .atomic)
        let opened = Workspace()
        opened.open(url, from: .project)
        for _ in 0..<120 {
            if !opened.loading { break }
            try await Task.sleep(for: .milliseconds(25))
        }
        XCTAssertFalse(opened.loading)
        XCTAssertNil(opened.error)
        let openedSheet = try XCTUnwrap(opened.activeSheet)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1200, height: 750),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let view = NSHostingView(rootView: WorkspaceView(workspace: opened))
        window.contentView = view
        view.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(250))
        XCTAssertTrue(opened.brushedRows(for: openedSheet).isEmpty)
        opened.analysisRequest = .init(sheetID: openedSheet.id, method: .empiricalCDF)
        for _ in 0..<80 {
            if opened.analysisRequest == nil { break }
            try await Task.sleep(for: .milliseconds(25))
        }
        XCTAssertNil(opened.analysisRequest)
        XCTAssertTrue(opened.brushedRows(for: openedSheet).isEmpty)
        func storedBrush(_ workspace: Workspace) throws -> AnalysisInspector.ECDFBrush {
            let settings = try XCTUnwrap(workspace.project?.dialogSettings?["analysis-ecdf/\(sheet.id)"])
            let form = try XCTUnwrap(JSONSerialization.jsonObject(with: settings) as? [String: Any])
            let saved = try XCTUnwrap(form["brush"])
            return try JSONDecoder().decode(AnalysisInspector.ECDFBrush.self, from: JSONSerialization.data(withJSONObject: saved))
        }
        XCTAssertEqual(try storedBrush(opened), brush)
        opened.brushRows(rows, of: openedSheet, add: false)
        XCTAssertEqual(opened.brushedRows(for: openedSheet), rows)
        opened.brushRows(IndexSet(integer: 2), of: openedSheet, add: false)
        XCTAssertFalse(brush.matches(sheet: openedSheet, rows: opened.brushedRows(for: openedSheet)))
        if mode == "INCLUDE", let folder = ProcessInfo.processInfo.environment["SIGMATAB_ECDF_RESTORE_SAMPLE"] {
            try await Task.sleep(for: .milliseconds(200))
            view.layoutSubtreeIfNeeded()
            func scrollViews(_ node: NSView) -> [NSScrollView] {
                ((node as? NSScrollView).map { [$0] } ?? []) + node.subviews.flatMap(scrollViews)
            }
            let candidates = scrollViews(view).filter { scroll in
                guard let document = scroll.documentView else { return false }
                return scroll.bounds.width < 500 && document.bounds.height > scroll.contentView.bounds.height + 1
            }
            if let scroll = candidates.max(by: { $0.convert(.zero, to: view).x < $1.convert(.zero, to: view).x }),
               let document = scroll.documentView {
                let bottom = document.isFlipped ? document.bounds.maxY - scroll.contentView.bounds.height : document.bounds.minY
                scroll.contentView.scroll(to: NSPoint(x: 0, y: bottom))
                scroll.reflectScrolledClipView(scroll.contentView)
            }
            view.wantsLayer = true
            view.layer?.backgroundColor = NSColor.white.cgColor
            view.displayIfNeeded()
            let bitmap = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
            view.cacheDisplay(in: view.bounds, to: bitmap)
            try XCTUnwrap(bitmap.representation(using: .png, properties: [:])).write(to: URL(fileURLWithPath: folder).appendingPathComponent("active-selection.png"))
        }
        opened.brushRows([], of: openedSheet, add: false)
        opened.analysisRequest = .init(sheetID: openedSheet.id, method: .stem)
        for _ in 0..<80 {
            if opened.analysisRequest == nil { break }
            try await Task.sleep(for: .milliseconds(25))
        }
        XCTAssertNil(opened.analysisRequest)
        opened.analysisRequest = .init(sheetID: openedSheet.id, method: .empiricalCDF)
        for _ in 0..<80 {
            if opened.analysisRequest == nil { break }
            try await Task.sleep(for: .milliseconds(25))
        }
        XCTAssertNil(opened.analysisRequest)
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertTrue(opened.brushedRows(for: openedSheet).isEmpty)
        try XCTUnwrap(opened.project).encode().write(to: url, options: .atomic)
        let reopened = Workspace()
        reopened.open(url, from: .project)
        for _ in 0..<120 {
            if !reopened.loading { break }
            try await Task.sleep(for: .milliseconds(25))
        }
        XCTAssertFalse(reopened.loading)
        XCTAssertNil(reopened.error)
        let reopenedSheet = try XCTUnwrap(reopened.activeSheet)
        reopened.analysisRequest = .init(sheetID: reopenedSheet.id, method: .empiricalCDF)
        window.contentView = NSHostingView(rootView: WorkspaceView(workspace: reopened))
        window.contentView?.layoutSubtreeIfNeeded()
        for _ in 0..<80 {
            if reopened.analysisRequest == nil { break }
            try await Task.sleep(for: .milliseconds(25))
        }
        XCTAssertNil(reopened.analysisRequest)
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertTrue(reopened.brushedRows(for: reopenedSheet).isEmpty)
        XCTAssertEqual(try storedBrush(reopened), brush)
    }

    func testECDFRestoresAndSanitizesSavedSettings() async throws {
        _ = NSApplication.shared
        let workspace = Workspace()
        workspace.openDemo()
        let sheetID = try XCTUnwrap(workspace.activeSheetID)
        let key = "analysis-ecdf/\(sheetID)"
        let input: [String: Any] = ["inputs": ["C1", "C2", "C999"], "groups": ["C2", "C999"],
                                    "panels": ["C1", "C999"], "panelVariables": true, "panelVariablesFirst": false, "splitPanels": true, "hideSeparateSubtitle": true, "panelRows": "1", "panelColumns": "2", "panelMargin": "0.1",
                                    "frequency": "C2", "percent": false, "overlay": true,
                                    "fit": "unknown", "historicalMean": "10,5", "historicalStDev": "2",
                                    "historicalParameters": ["WEIBULL Форма": "2", "WEIBULL Масштаб": "3", "LNORMAL Положение": "0"],
                                    "rowNumbers": "1:7/2", "excludeRows": true,
                                    "title": "Партия", "subtitle1": "Смена А", "subtitle2": "День", "extraSubtitles": ["Третья", "День"],
                                    "footnote1": "Источник", "footnote2": "Примечание", "extraFootnotes": ["Третья сноска"], "xLabel": "Время", "yLabel": "Доля",
                                    "xLabelColumn": "C2", "yLabelColumn": "C999", "xReferences": "1.5 C3", "yReferences": "25 75", "majorGrid": false, "noFrame": true, "sameX": true, "sameY": false,
                                    "xMinimum": "0", "xMaximum": "5", "yMinimum": "20", "yMaximum": "80",
                                    "xTicks": "C3", "yMajorTickCount": "5", "xMinorTickCount": "1", "yMinorTickCount": "2", "xMinorGrid": true, "yMinorGrid": false,
                                    "xLowDisplay": [false, true, false, true], "xHighDisplay": [true, true, true, true],
                                    "yLowDisplay": [true, false, true, false], "yHighDisplay": [false, true, false, false],
                                    "percentiles": "25 90", "referenceValues": "42"]
        workspace.project?.dialogSettings = [key: try JSONSerialization.data(withJSONObject: input)]
        workspace.analysisRequest = .init(sheetID: sheetID, method: .empiricalCDF)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1200, height: 750),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let view = NSHostingView(rootView: WorkspaceView(workspace: workspace))
        window.contentView = view
        view.layoutSubtreeIfNeeded()
        var restored: [String: Any]?
        for _ in 0..<80 {
            if let data = workspace.project?.dialogSettings?[key],
               let decoded = try JSONSerialization.jsonObject(with: data) as? [String: Any],
               Set(decoded["inputs"] as? [String] ?? []) == ["C1"],
               Set(decoded["groups"] as? [String] ?? []) == ["C2"], decoded["frequency"] == nil {
                restored = decoded
                break
            }
            try await Task.sleep(for: .milliseconds(25))
        }
        XCTAssertNotNil(restored)
        XCTAssertEqual(restored?["percent"] as? Bool, false)
        XCTAssertEqual(restored?["fit"] as? String, "NORMAL")
        XCTAssertEqual(restored?["historicalMean"] as? String, "10,5")
        XCTAssertEqual(restored?["historicalStDev"] as? String, "2")
        let reopenedSettings = try SigmaProject.decode(XCTUnwrap(workspace.project).encode()).dialogSettings?[key]
        let reopenedForm = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(reopenedSettings)) as? [String: Any])
        XCTAssertEqual(reopenedForm["historicalMean"] as? String, "10,5")
        XCTAssertEqual(reopenedForm["historicalStDev"] as? String, "2")
        XCTAssertEqual(reopenedForm["rowNumbers"] as? String, "1:7/2")
        XCTAssertEqual(reopenedForm["excludeRows"] as? Bool, true)
        XCTAssertEqual(reopenedForm["title"] as? String, "Партия")
        XCTAssertEqual(reopenedForm["subtitle1"] as? String, "Смена А")
        XCTAssertEqual(reopenedForm["subtitle2"] as? String, "День")
        XCTAssertEqual(reopenedForm["extraSubtitles"] as? [String], ["Третья", "День"])
        XCTAssertEqual(reopenedForm["extraFootnotes"] as? [String], ["Третья сноска"])
        XCTAssertEqual(reopenedForm["footnote1"] as? String, "Источник")
        XCTAssertEqual(reopenedForm["footnote2"] as? String, "Примечание")
        XCTAssertEqual(reopenedForm["xLabel"] as? String, "Время")
        XCTAssertEqual(reopenedForm["yLabel"] as? String, "Доля")
        XCTAssertEqual(reopenedForm["xLabelColumn"] as? String, "C2")
        XCTAssertEqual(reopenedForm["yLabelColumn"] as? String, "C999")
        XCTAssertEqual(reopenedForm["xReferences"] as? String, "1.5 C3")
        XCTAssertEqual(reopenedForm["yReferences"] as? String, "25 75")
        XCTAssertEqual(reopenedForm["majorGrid"] as? Bool, false)
        XCTAssertEqual(reopenedForm["noFrame"] as? Bool, true)
        XCTAssertEqual(reopenedForm["sameX"] as? Bool, true)
        XCTAssertEqual(reopenedForm["sameY"] as? Bool, false)
        XCTAssertEqual(Set(reopenedForm["panels"] as? [String] ?? []), ["C1"])
        XCTAssertEqual(reopenedForm["panelVariables"] as? Bool, true)
        XCTAssertEqual(reopenedForm["panelVariablesFirst"] as? Bool, false)
        XCTAssertEqual(reopenedForm["splitPanels"] as? Bool, true)
        XCTAssertEqual(reopenedForm["hideSeparateSubtitle"] as? Bool, true)
        XCTAssertEqual(reopenedForm["panelRows"] as? String, "1")
        XCTAssertEqual(reopenedForm["panelColumns"] as? String, "2")
        XCTAssertEqual(reopenedForm["panelMargin"] as? String, "0.1")
        XCTAssertEqual(reopenedForm["xMinimum"] as? String, "0")
        XCTAssertEqual(reopenedForm["xMaximum"] as? String, "5")
        XCTAssertEqual(reopenedForm["yMinimum"] as? String, "20")
        XCTAssertEqual(reopenedForm["yMaximum"] as? String, "80")
        XCTAssertEqual(reopenedForm["xTicks"] as? String, "C3")
        XCTAssertEqual(reopenedForm["yMajorTickCount"] as? String, "5")
        XCTAssertEqual(reopenedForm["xMinorTickCount"] as? String, "1")
        XCTAssertEqual(reopenedForm["yMinorTickCount"] as? String, "2")
        XCTAssertEqual(reopenedForm["xMinorGrid"] as? Bool, true)
        XCTAssertEqual(reopenedForm["yMinorGrid"] as? Bool, false)
        XCTAssertEqual(reopenedForm["xLowDisplay"] as? [Bool], [false, true, false, true])
        XCTAssertEqual(reopenedForm["xHighDisplay"] as? [Bool], [true, true, true, true])
        XCTAssertEqual(reopenedForm["yLowDisplay"] as? [Bool], [true, false, true, false])
        XCTAssertEqual(reopenedForm["yHighDisplay"] as? [Bool], [false, true, false, false])
        XCTAssertEqual(reopenedForm["historicalParameters"] as? [String: String],
                       ["WEIBULL Форма": "2", "WEIBULL Масштаб": "3", "LNORMAL Положение": "0"])
        XCTAssertEqual(restored?["percentiles"] as? String, "25 90")
        XCTAssertEqual(restored?["referenceValues"] as? String, "42")
        workspace.editSheet(sheetID, action: "Удалить столбец") { try $0.deleteColumn(id: "C1") }
        var afterDeletion: [String: Any]?
        for _ in 0..<80 {
            if let data = workspace.project?.dialogSettings?[key],
               let decoded = try JSONSerialization.jsonObject(with: data) as? [String: Any],
               (decoded["inputs"] as? [String])?.isEmpty == true {
                afterDeletion = decoded
                break
            }
            try await Task.sleep(for: .milliseconds(25))
        }
        XCTAssertNotNil(afterDeletion)
        XCTAssertEqual(afterDeletion?["percentiles"] as? String, "25 90")
        XCTAssertEqual(Set(afterDeletion?["groups"] as? [String] ?? []), ["C2"])
        XCTAssertEqual(afterDeletion?["xLabelColumn"] as? String, "C2")
        XCTAssertEqual(afterDeletion?["yLabelColumn"] as? String, "C999")
    }

    func testStemSettingsSurviveHidingAnalysisPanel() async throws {
        _ = NSApplication.shared
        let workspace = Workspace()
        workspace.openDemo()
        let sheetID = try XCTUnwrap(workspace.activeSheetID)
        workspace.analysisRequest = .init(sheetID: sheetID, method: .stem)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1200, height: 750),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        var view = NSHostingView(rootView: WorkspaceView(workspace: workspace))
        window.contentView = view
        func findField(_ root: NSView) -> NSTextField? {
            if let field = root as? NSTextField, field.accessibilityLabel() == "Шаг между строками" { return field }
            return root.subviews.lazy.compactMap(findField).first
        }
        func waitForField(_ present: Bool) async throws -> NSTextField? {
            for _ in 0..<80 {
                view.layoutSubtreeIfNeeded()
                let field = findField(view)
                if (field != nil) == present { return field }
                try await Task.sleep(for: .milliseconds(25))
            }
            return findField(view)
        }
        let initialField = try await waitForField(true)
        let field = try XCTUnwrap(initialField)
        field.stringValue = "2,5"
        field.delegate?.controlTextDidChange?(Notification(name: NSControl.textDidChangeNotification, object: field))
        for _ in 0..<80 {
            if workspace.project?.dialogSettings?["analysis-stem/\(sheetID)"] != nil { break }
            try await Task.sleep(for: .milliseconds(25))
        }
        XCTAssertNotNil(workspace.project?.dialogSettings?["analysis-stem/\(sheetID)"])
        workspace.analysisVisible = false
        let hiddenField = try await waitForField(false)
        XCTAssertNil(hiddenField)
        window.contentView = nil
        view = NSHostingView(rootView: WorkspaceView(workspace: workspace))
        window.contentView = view
        workspace.analysisRequest = .init(sheetID: sheetID, method: .stem)
        workspace.analysisVisible = true
        let restoredField = try await waitForField(true)
        let restored = try XCTUnwrap(restoredField)
        XCTAssertEqual(restored.stringValue, "2,5")

        let encoded = try XCTUnwrap(workspace.project).encode()
        window.contentView = nil
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("Stem.sigmatab")
        try encoded.write(to: url, options: .atomic)
        let opened = Workspace()
        opened.open(url, from: .project)
        for _ in 0..<120 {
            if !opened.loading { break }
            try await Task.sleep(for: .milliseconds(25))
        }
        XCTAssertFalse(opened.loading)
        XCTAssertNil(opened.error)
        opened.analysisRequest = .init(sheetID: sheetID, method: .stem)
        view = NSHostingView(rootView: WorkspaceView(workspace: opened))
        window.contentView = view
        let openedField = try await waitForField(true)
        XCTAssertEqual(try XCTUnwrap(openedField).stringValue, "2,5")
        window.contentView = nil
        workspace.project = try SigmaProject.decode(encoded)
        workspace.analysisRequest = .init(sheetID: sheetID, method: .stem)
        view = NSHostingView(rootView: WorkspaceView(workspace: workspace))
        window.contentView = view
        let reopenedField = try await waitForField(true)
        XCTAssertEqual(try XCTUnwrap(reopenedField).stringValue, "2,5")

        window.contentView = nil
        var project = try XCTUnwrap(workspace.project)
        let key = "analysis-stem/\(sheetID)"
        let savedData = try XCTUnwrap(project.dialogSettings?[key])
        var saved = try XCTUnwrap(JSONSerialization.jsonObject(with: savedData) as? [String: Any])
        saved["responses"] = ["C1", "C2", "C999"]
        saved["by"] = "C2"
        project.dialogSettings?[key] = try JSONSerialization.data(withJSONObject: saved)
        workspace.project = project
        workspace.analysisRequest = .init(sheetID: sheetID, method: .stem)
        view = NSHostingView(rootView: WorkspaceView(workspace: workspace))
        window.contentView = view
        _ = try await waitForField(true)
        var sanitized: [String: Any]?
        for _ in 0..<80 {
            if let data = workspace.project?.dialogSettings?[key],
               let decoded = try JSONSerialization.jsonObject(with: data) as? [String: Any],
               Set(decoded["responses"] as? [String] ?? []) == ["C1"], decoded["by"] == nil {
                sanitized = decoded
                break
            }
            try await Task.sleep(for: .milliseconds(25))
        }
        XCTAssertNotNil(sanitized)
        XCTAssertEqual(sanitized?["increment"] as? String, "2,5")
        window.contentView = nil
        let pretty = try JSONSerialization.data(withJSONObject: XCTUnwrap(sanitized), options: [.prettyPrinted, .sortedKeys])
        workspace.project?.dialogSettings?[key] = pretty
        workspace.dirty = false
        workspace.analysisRequest = .init(sheetID: sheetID, method: .stem)
        view = NSHostingView(rootView: WorkspaceView(workspace: workspace))
        window.contentView = view
        let prettyField = try await waitForField(true)
        XCTAssertEqual(try XCTUnwrap(prettyField).stringValue, "2,5")
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertFalse(workspace.dirty)
        XCTAssertEqual(workspace.project?.dialogSettings?[key], pretty)
        workspace.editSheet(sheetID, action: "Удалить столбец") { try $0.deleteColumn(id: "C1") }
        var afterDeletion: [String: Any]?
        for _ in 0..<80 {
            if let data = workspace.project?.dialogSettings?[key],
               let decoded = try JSONSerialization.jsonObject(with: data) as? [String: Any],
               (decoded["responses"] as? [String])?.isEmpty == true {
                afterDeletion = decoded
                break
            }
            try await Task.sleep(for: .milliseconds(25))
        }
        XCTAssertNotNil(afterDeletion)
        XCTAssertEqual(afterDeletion?["increment"] as? String, "2,5")

        window.contentView = nil
        let oldProjectID = workspace.projectID
        workspace.dirty = false
        workspace.openDemo()
        XCTAssertNotEqual(workspace.projectID, oldProjectID)
        XCTAssertEqual(workspace.activeSheetID, sheetID)
        workspace.analysisRequest = .init(sheetID: sheetID, method: .stem)
        view = NSHostingView(rootView: WorkspaceView(workspace: workspace))
        window.contentView = view
        let otherProjectField = try await waitForField(true)
        XCTAssertEqual(try XCTUnwrap(otherProjectField).stringValue, "")

        window.contentView = nil
        workspace.project?.dialogSettings = [key: Data("invalid".utf8)]
        workspace.analysisRequest = .init(sheetID: sheetID, method: .stem)
        view = NSHostingView(rootView: WorkspaceView(workspace: workspace))
        window.contentView = view
        let invalidSettingsField = try await waitForField(true)
        XCTAssertEqual(try XCTUnwrap(invalidSettingsField).stringValue, "")
        XCTAssertEqual(workspace.project?.dialogSettings?[key], Data("invalid".utf8))

        window.contentView = nil
        workspace.project?.dialogSettings?[key] = try JSONSerialization.data(withJSONObject: [
            "responses": ["C999"], "trim": false, "increment": ""
        ])
        workspace.dirty = false
        workspace.analysisRequest = .init(sheetID: sheetID, method: .stem)
        view = NSHostingView(rootView: WorkspaceView(workspace: workspace))
        window.contentView = view
        _ = try await waitForField(true)
        var cleanedDefault: [String: Any]?
        for _ in 0..<80 {
            if let data = workspace.project?.dialogSettings?[key],
               let decoded = try JSONSerialization.jsonObject(with: data) as? [String: Any],
               (decoded["responses"] as? [String])?.isEmpty == true {
                cleanedDefault = decoded
                break
            }
            try await Task.sleep(for: .milliseconds(25))
        }
        XCTAssertNotNil(cleanedDefault)
        XCTAssertTrue(workspace.dirty)
    }

    func testHistogramAndProbabilitySettingsStayWithTheirWorksheets() async throws {
        _ = NSApplication.shared
        let workspace = Workspace()
        workspace.openDemo()
        let first = try XCTUnwrap(workspace.activeSheetID)
        workspace.newWorksheet()
        let second = try XCTUnwrap(workspace.activeSheetID)
        var settings: [String: Data] = [:]
        for id in [first, second] {
            var form = HistogramForm()
            form.primary = "C1"
            form.columns = ["C1", "C999"]
            form.groups = ["C2", "C2", "C999"]
            form.normalFit = id == first
            form.intervals = .boundaries
            form.boundaryText = id == first ? "10 11,5 13" : "0 2 4"
            form.boundaryColumn = "C999"
            settings["analysis-histogram/\(id)"] = try JSONEncoder().encode(form)
            let probability: [String: Any] = [
                "inputs": ["C1", "C999"], "groups": ["C999"], "frequencies": [:],
                "distribution": id == first ? "WEIBULL" : "LNORMAL", "scale": "PROBABILITY",
                "overlay": false, "intervals": id == first, "adjustsThreshold": true, "historical": [:]
            ]
            settings["analysis-probability/\(id)"] = try JSONSerialization.data(withJSONObject: probability)
        }
        workspace.project?.dialogSettings = settings
        workspace.project = try SigmaProject.decode(XCTUnwrap(workspace.project).encode())
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1200, height: 750),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        func findBoundary(_ node: NSView) -> NSTextField? {
            if let field = node as? NSTextField, field.accessibilityLabel() == "Границы интервалов" { return field }
            return node.subviews.lazy.compactMap(findBoundary).first
        }
        for id in [first, second, first] {
            workspace.activeSheetID = id
            workspace.selection = .sheet(id)
            workspace.analysisRequest = .init(sheetID: id, method: .histogram)
            if window.contentView as? NSHostingView<WorkspaceView> == nil {
                window.contentView = NSHostingView(rootView: WorkspaceView(workspace: workspace))
            }
            let view = try XCTUnwrap(window.contentView)
            let expected = id == first ? "10 11,5 13" : "0 2 4"
            let key = "analysis-probability/\(id)"
            for _ in 0..<100 {
                view.layoutSubtreeIfNeeded()
                if findBoundary(view)?.stringValue == expected,
                   let data = workspace.project?.dialogSettings?[key],
                   let form = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                   (form["groups"] as? [String]) == [] { break }
                try await Task.sleep(for: .milliseconds(25))
            }
            XCTAssertEqual(findBoundary(view)?.stringValue, expected)
            let data = try XCTUnwrap(workspace.project?.dialogSettings?["analysis-histogram/\(id)"])
            let histogram = try JSONDecoder().decode(HistogramForm.self, from: data)
            XCTAssertEqual(histogram.normalFit, id == first)
            XCTAssertFalse(histogram.columns.contains("C999"))
            XCTAssertNil(histogram.boundaryColumn)
            XCTAssertEqual(histogram.groups.count, 3)
            if id == first { XCTAssertEqual(histogram.groups, ["C2", nil, nil]) }
            let record = try XCTUnwrap(workspace.project?.dialogSettings?[key])
            let probability = try XCTUnwrap(JSONSerialization.jsonObject(with: record) as? [String: Any])
            XCTAssertEqual(probability["distribution"] as? String, id == first ? "WEIBULL" : "LNORMAL")
            XCTAssertEqual(probability["intervals"] as? Bool, id == first)
            XCTAssertEqual(probability["groups"] as? [String], [])
        }
    }

    func testProbabilitySettingsRestoreWithoutChangingGlobalPreference() async throws {
        _ = NSApplication.shared
        let workspace = Workspace()
        workspace.openDemo()
        let sheet = try XCTUnwrap(workspace.activeSheet)
        let key = "analysis-probability/\(sheet.id)"
        let preference = UserDefaults.standard.string(forKey: "probabilityPlotPosition")
        defer {
            if let preference { UserDefaults.standard.set(preference, forKey: "probabilityPlotPosition") }
            else { UserDefaults.standard.removeObject(forKey: "probabilityPlotPosition") }
        }
        let brush = AnalysisInspector.ECDFBrush(mode: "EXCLUDE", revision: sheet.dataRevision, rows: [1, 3])
        let saved: [String: Any] = ["inputs": ["C1", "C2", "C999"], "groups": ["C2", "C999"],
            "frequency": "C2", "frequencies": ["C1": "C2", "C999": "C1"],
            "distribution": "WEIBULL", "scale": "PROBABILITY", "position": "Херд — Джонсон",
            "overlay": true, "intervals": false, "adjustsThreshold": false,
            "rowCondition": "C1 > 2", "excludeRows": true,
            "historical": ["WEIBULL Shape": "2,5"],
            "brush": try JSONSerialization.jsonObject(with: JSONEncoder().encode(brush))]
        workspace.project?.dialogSettings = [key: try JSONSerialization.data(withJSONObject: saved)]
        workspace.analysisRequest = .init(sheetID: sheet.id, method: .probabilityPlot)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1200, height: 750),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.contentView = NSHostingView(rootView: WorkspaceView(workspace: workspace))
        window.contentView?.layoutSubtreeIfNeeded()
        var restored: [String: Any]?
        for _ in 0..<80 {
            if let data = workspace.project?.dialogSettings?[key],
               let value = try JSONSerialization.jsonObject(with: data) as? [String: Any],
               Set(value["inputs"] as? [String] ?? []) == ["C1"],
               Set(value["groups"] as? [String] ?? []) == ["C2"] {
                restored = value
                break
            }
            try await Task.sleep(for: .milliseconds(25))
        }
        let result = try XCTUnwrap(restored)
        XCTAssertNil(result["frequency"])
        XCTAssertTrue((result["frequencies"] as? [String: String])?.isEmpty == true)
        XCTAssertEqual(result["distribution"] as? String, "WEIBULL")
        XCTAssertEqual(result["scale"] as? String, "PROBABILITY")
        XCTAssertEqual(result["position"] as? String, "Херд — Джонсон")
        XCTAssertEqual(result["rowCondition"] as? String, "C1 > 2")
        XCTAssertEqual(result["excludeRows"] as? Bool, true)
        XCTAssertEqual((result["historical"] as? [String: String])?["WEIBULL Shape"], "2,5")
        XCTAssertNotNil(result["brush"])
        XCTAssertTrue(workspace.brushedRows(for: sheet).isEmpty)
        XCTAssertEqual(UserDefaults.standard.string(forKey: "probabilityPlotPosition"), preference)
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("Probability.sigmatab")
        try XCTUnwrap(workspace.project).encode().write(to: url, options: .atomic)
        window.contentView = nil
        let reopened = Workspace()
        reopened.open(url, from: .project)
        for _ in 0..<120 {
            if !reopened.loading { break }
            try await Task.sleep(for: .milliseconds(25))
        }
        XCTAssertFalse(reopened.loading)
        XCTAssertNil(reopened.error)
        reopened.analysisRequest = .init(sheetID: sheet.id, method: .probabilityPlot)
        let view = NSHostingView(rootView: WorkspaceView(workspace: reopened))
        window.contentView = view
        func positionPicker(_ node: NSView) -> NSPopUpButton? {
            if let button = node as? NSPopUpButton, button.title == "Херд — Джонсон" { return button }
            return node.subviews.lazy.compactMap(positionPicker).first
        }
        for _ in 0..<80 {
            view.layoutSubtreeIfNeeded()
            if positionPicker(view) != nil { break }
            try await Task.sleep(for: .milliseconds(25))
        }
        let picker = try XCTUnwrap(positionPicker(view))
        XCTAssertTrue(reopened.brushedRows(for: try XCTUnwrap(reopened.activeSheet)).isEmpty)
        XCTAssertEqual(UserDefaults.standard.string(forKey: "probabilityPlotPosition"), preference)
        let chosen = ReliabilityDistributionID.Position.kaplanMeier.rawValue
        XCTAssertNotNil(picker.item(withTitle: chosen))
        picker.selectItem(withTitle: chosen)
        let menu = try XCTUnwrap(picker.menu)
        let index = menu.indexOfItem(withTitle: chosen)
        guard index >= 0 else { return XCTFail("В меню нет выбранного варианта") }
        menu.performActionForItem(at: index)
        for _ in 0..<80 {
            if let data = reopened.project?.dialogSettings?[key],
               let form = try JSONSerialization.jsonObject(with: data) as? [String: Any],
               form["position"] as? String == chosen,
               UserDefaults.standard.string(forKey: "probabilityPlotPosition") == chosen { break }
            try await Task.sleep(for: .milliseconds(25))
        }
        let changed = try XCTUnwrap(reopened.project?.dialogSettings?[key])
        let changedForm = try XCTUnwrap(JSONSerialization.jsonObject(with: changed) as? [String: Any])
        XCTAssertEqual(changedForm["position"] as? String, chosen)
        XCTAssertEqual(UserDefaults.standard.string(forKey: "probabilityPlotPosition"), chosen)
    }

    func testMarginalAndScatterSettingsRemainSeparateAndDiscardInvalidColumns() async throws {
        _ = NSApplication.shared
        let workspace = Workspace()
        workspace.openDemo()
        let sheet = try XCTUnwrap(workspace.activeSheet)
        let brush = AnalysisInspector.ECDFBrush(mode: "INCLUDE", revision: sheet.dataRevision, rows: [1, 3])
        let brushValue = try JSONSerialization.jsonObject(with: JSONEncoder().encode(brush))
        let marginal: [String: Any] = ["x": "C1", "y": "C999", "frequency": "C2", "groups": ["C2", "C999"],
                                      "regression": false, "style": 2, "margins": 1, "brush": brushValue, "symbolType": "3", "symbolColor": "25", "symbolSize": "2",
                                      "title": "Заголовок \"А\"", "subtitle1": "Подзаголовок", "footnote2": "Сноска", "xMinimum": "1.5", "yMaximum": "5.5", "xTicks": "1 2 3", "yTicks": "0:10/5", "xReferences": "1 2", "yReferences": "4 8", "xMajorTickCount": "4", "yMajorTickCount": "5", "xMinorTickCount": "3", "yMinorTickCount": "0", "xMinorGrid": true, "yMinorGrid": false, "xGrid": false, "yGrid": true, "xLowDisplay": [true, false, true, true], "yLowDisplay": [false, true, false, false], "xHighDisplay": [false, true, true, false], "yHighDisplay": [true, false, true, true], "xLabel": "Время", "yLabel": "Отклик", "rowNumbers": "1 3:5", "rowCondition": "C1 > 5", "excludeRowNumbers": true, "histogramLabels": true]
        let scatter: [String: Any] = ["x": "C999", "y": "C1", "groups": ["C2", "C999"],
                                     "regression": true, "style": 1, "margins": 0, "title": "Scatter title", "xGrid": false, "rowNumbers": "2 4",
                                     "symbolType": "2 3", "symbolColor": "25 74", "symbolSize": "1 2"]
        let marginalKey = "analysis-marginal/\(sheet.id)", scatterKey = "analysis-scatter/\(sheet.id)"
        workspace.project?.dialogSettings = [marginalKey: try JSONSerialization.data(withJSONObject: marginal),
                                             scatterKey: try JSONSerialization.data(withJSONObject: scatter)]
        workspace.analysisRequest = .init(sheetID: sheet.id, method: .marginalPlot)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1200, height: 750),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let view = NSHostingView(rootView: WorkspaceView(workspace: workspace))
        window.contentView = view
        view.layoutSubtreeIfNeeded()
        var first: [String: Any]?, second: [String: Any]?
        for _ in 0..<80 {
            if let a = workspace.project?.dialogSettings?[marginalKey],
               let b = workspace.project?.dialogSettings?[scatterKey],
               let ma = try JSONSerialization.jsonObject(with: a) as? [String: Any],
               let sc = try JSONSerialization.jsonObject(with: b) as? [String: Any],
               ma["y"] == nil, sc["x"] == nil,
               Set(ma["groups"] as? [String] ?? []) == ["C2"],
               Set(sc["groups"] as? [String] ?? []) == ["C2"] {
                first = ma
                second = sc
                break
            }
            try await Task.sleep(for: .milliseconds(25))
        }
        XCTAssertEqual(first?["x"] as? String, "C1")
        XCTAssertNil(first?["frequency"])
        XCTAssertEqual(first?["style"] as? Int, 2)
        XCTAssertEqual(first?["margins"] as? Int, 1)
        XCTAssertEqual(first?["title"] as? String, "Заголовок \"А\"")
        XCTAssertEqual(first?["subtitle1"] as? String, "Подзаголовок")
        XCTAssertEqual(first?["footnote2"] as? String, "Сноска")
        XCTAssertEqual(first?["xMinimum"] as? String, "1.5")
        XCTAssertEqual(first?["yMaximum"] as? String, "5.5")
        XCTAssertEqual(first?["xTicks"] as? String, "1 2 3")
        XCTAssertEqual(first?["yTicks"] as? String, "0:10/5")
        XCTAssertEqual(first?["xReferences"] as? String, "1 2")
        XCTAssertEqual(first?["yReferences"] as? String, "4 8")
        XCTAssertEqual(first?["xMajorTickCount"] as? String, "4")
        XCTAssertEqual(first?["yMajorTickCount"] as? String, "5")
        XCTAssertEqual(first?["xMinorTickCount"] as? String, "3")
        XCTAssertEqual(first?["yMinorTickCount"] as? String, "0")
        XCTAssertEqual(first?["xGrid"] as? Bool, false)
        XCTAssertEqual(first?["yGrid"] as? Bool, true)
        XCTAssertEqual(first?["xMinorGrid"] as? Bool, true)
        XCTAssertEqual(first?["yMinorGrid"] as? Bool, false)
        XCTAssertEqual(first?["xLowDisplay"] as? [Bool], [true, false, true, true])
        XCTAssertEqual(first?["yLowDisplay"] as? [Bool], [false, true, false, false])
        XCTAssertEqual(first?["xHighDisplay"] as? [Bool], [false, true, true, false])
        XCTAssertEqual(first?["yHighDisplay"] as? [Bool], [true, false, true, true])
        XCTAssertEqual(first?["xLabel"] as? String, "Время")
        XCTAssertEqual(first?["yLabel"] as? String, "Отклик")
        XCTAssertEqual(first?["rowNumbers"] as? String, "1 3:5")
        XCTAssertEqual(first?["rowCondition"] as? String, "C1 > 5")
        XCTAssertEqual(first?["excludeRowNumbers"] as? Bool, true)
        XCTAssertEqual(first?["histogramLabels"] as? Bool, true)
        XCTAssertEqual(first?["symbolType"] as? String, "3")
        XCTAssertEqual(first?["symbolColor"] as? String, "25")
        XCTAssertEqual(first?["symbolSize"] as? String, "2")
        XCTAssertNotNil(first?["brush"])
        XCTAssertEqual(second?["y"] as? String, "C1")
        XCTAssertEqual(second?["regression"] as? Bool, true)
        XCTAssertEqual(second?["title"] as? String, "Scatter title")
        XCTAssertEqual(second?["xGrid"] as? Bool, false)
        XCTAssertEqual(second?["rowNumbers"] as? String, "2 4")
        XCTAssertEqual(second?["symbolType"] as? String, "2 3")
        XCTAssertEqual(second?["symbolColor"] as? String, "25 74")
        XCTAssertEqual(second?["symbolSize"] as? String, "1 2")
        XCTAssertTrue(workspace.brushedRows(for: sheet).isEmpty)
        workspace.analysisRequest = .init(sheetID: sheet.id, method: .scatterPlot)
        for _ in 0..<80 {
            if workspace.analysisRequest == nil { break }
            try await Task.sleep(for: .milliseconds(25))
        }
        XCTAssertNil(workspace.analysisRequest)
        workspace.analysisRequest = .init(sheetID: sheet.id, method: .marginalPlot)
        for _ in 0..<80 {
            if workspace.analysisRequest == nil { break }
            try await Task.sleep(for: .milliseconds(25))
        }
        XCTAssertNil(workspace.analysisRequest)
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("PairedPlots.sigmatab")
        try XCTUnwrap(workspace.project).encode().write(to: url, options: .atomic)
        window.contentView = nil
        let reopened = Workspace()
        reopened.open(url, from: .project)
        for _ in 0..<120 {
            if !reopened.loading { break }
            try await Task.sleep(for: .milliseconds(25))
        }
        XCTAssertFalse(reopened.loading)
        XCTAssertNil(reopened.error)
        reopened.analysisRequest = .init(sheetID: sheet.id, method: .marginalPlot)
        window.contentView = NSHostingView(rootView: WorkspaceView(workspace: reopened))
        window.contentView?.layoutSubtreeIfNeeded()
        for _ in 0..<80 {
            if reopened.analysisRequest == nil { break }
            try await Task.sleep(for: .milliseconds(25))
        }
        XCTAssertNil(reopened.analysisRequest)
        let afterData = try XCTUnwrap(reopened.project?.dialogSettings?[marginalKey])
        let after = try XCTUnwrap(JSONSerialization.jsonObject(with: afterData) as? [String: Any])
        XCTAssertEqual(after["x"] as? String, "C1")
        XCTAssertEqual(after["style"] as? Int, 2)
        XCTAssertEqual(after["title"] as? String, "Заголовок \"А\"")
        XCTAssertEqual(after["xReferences"] as? String, "1 2")
        XCTAssertEqual(after["yReferences"] as? String, "4 8")
        XCTAssertEqual(after["xMajorTickCount"] as? String, "4")
        XCTAssertEqual(after["yMajorTickCount"] as? String, "5")
        XCTAssertEqual(after["xMinorTickCount"] as? String, "3")
        XCTAssertEqual(after["yMinorTickCount"] as? String, "0")
        XCTAssertEqual(after["xGrid"] as? Bool, false)
        XCTAssertEqual(after["yGrid"] as? Bool, true)
        XCTAssertEqual(after["xMinorGrid"] as? Bool, true)
        XCTAssertEqual(after["yMinorGrid"] as? Bool, false)
        XCTAssertEqual(after["xLowDisplay"] as? [Bool], [true, false, true, true])
        XCTAssertEqual(after["yLowDisplay"] as? [Bool], [false, true, false, false])
        XCTAssertEqual(after["xHighDisplay"] as? [Bool], [false, true, true, false])
        XCTAssertEqual(after["yHighDisplay"] as? [Bool], [true, false, true, true])
        XCTAssertEqual(after["xLabel"] as? String, "Время")
        XCTAssertEqual(after["yLabel"] as? String, "Отклик")
        let savedScatter = try XCTUnwrap(reopened.project?.dialogSettings?[scatterKey])
        let scatterAfter = try XCTUnwrap(JSONSerialization.jsonObject(with: savedScatter) as? [String: Any])
        XCTAssertEqual(scatterAfter["title"] as? String, "Scatter title")
        XCTAssertEqual(scatterAfter["xGrid"] as? Bool, false)
        XCTAssertEqual(scatterAfter["rowNumbers"] as? String, "2 4")
        XCTAssertEqual(scatterAfter["symbolType"] as? String, "2 3")
        XCTAssertEqual(scatterAfter["symbolColor"] as? String, "25 74")
        XCTAssertEqual(scatterAfter["symbolSize"] as? String, "1 2")
        XCTAssertNotNil(after["brush"])
        XCTAssertTrue(reopened.brushedRows(for: try XCTUnwrap(reopened.activeSheet)).isEmpty)
    }

    func testMarginalLegacySettingsAndLabelsRemainIsolatedBySheet() async throws {
        _ = NSApplication.shared
        let workspace = Workspace()
        workspace.openDemo()
        let firstID = try XCTUnwrap(workspace.activeSheetID)
        workspace.newWorksheet()
        let secondID = try XCTUnwrap(workspace.activeSheetID)
        XCTAssertNotEqual(firstID, secondID)
        let firstKey = "analysis-marginal/\(firstID)"
        let secondKey = "analysis-marginal/\(secondID)"
        let legacy: [String: Any] = ["x": "C1", "y": "C999", "groups": [],
                                     "regression": false, "style": 2, "margins": 1]
        let labeled: [String: Any] = ["x": "C999", "groups": [], "regression": false,
                                      "style": 1, "margins": 0, "title": "Второй лист",
                                      "xLabel": "Ось X", "yLabel": "Ось Y"]
        workspace.project?.dialogSettings = [firstKey: try JSONSerialization.data(withJSONObject: legacy),
                                             secondKey: try JSONSerialization.data(withJSONObject: labeled)]
        workspace.activeSheetID = firstID
        workspace.selection = .sheet(firstID)
        workspace.analysisRequest = .init(sheetID: firstID, method: .marginalPlot)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1200, height: 750),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.contentView = NSHostingView(rootView: WorkspaceView(workspace: workspace))
        window.contentView?.layoutSubtreeIfNeeded()
        func settings(_ key: String) throws -> [String: Any] {
            let data = try XCTUnwrap(workspace.project?.dialogSettings?[key])
            return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        }
        for _ in 0..<80 {
            if try settings(firstKey)["y"] == nil { break }
            try await Task.sleep(for: .milliseconds(25))
        }
        let restoredLegacy = try settings(firstKey)
        XCTAssertNil(restoredLegacy["y"])
        XCTAssertEqual(restoredLegacy["x"] as? String, "C1")
        XCTAssertEqual(restoredLegacy["style"] as? Int, 2)
        XCTAssertNil(restoredLegacy["title"])
        workspace.activeSheetID = secondID
        workspace.selection = .sheet(secondID)
        workspace.analysisRequest = .init(sheetID: secondID, method: .marginalPlot)
        for _ in 0..<80 {
            if try settings(secondKey)["x"] == nil { break }
            try await Task.sleep(for: .milliseconds(25))
        }
        let restoredSecond = try settings(secondKey)
        XCTAssertNil(restoredSecond["x"])
        XCTAssertEqual(restoredSecond["title"] as? String, "Второй лист")
        XCTAssertEqual(restoredSecond["xLabel"] as? String, "Ось X")
        XCTAssertEqual(restoredSecond["yLabel"] as? String, "Ось Y")
        workspace.activeSheetID = firstID
        workspace.selection = .sheet(firstID)
        workspace.analysisRequest = .init(sheetID: firstID, method: .marginalPlot)
        for _ in 0..<80 {
            if workspace.analysisRequest == nil { break }
            try await Task.sleep(for: .milliseconds(25))
        }
        XCTAssertNil(workspace.analysisRequest)
        XCTAssertNil(try settings(firstKey)["title"])
        XCTAssertEqual(try settings(secondKey)["title"] as? String, "Второй лист")
    }

    func testBubbleFormRestoresAndSanitizesSavedSettings() async throws {
        _ = NSApplication.shared
        let workspace = Workspace()
        workspace.openDemo()
        let sheet = try XCTUnwrap(workspace.activeSheet)
        let brush = AnalysisInspector.ECDFBrush(mode: "INCLUDE", revision: sheet.dataRevision, rows: [1, 3])
        let brushValue = try JSONSerialization.jsonObject(with: JSONEncoder().encode(brush))
        var scale = AnalysisInspector.PairedPlotInputs()
        scale.xTicks = "C2"; scale.yMajorTickCount = "3"; scale.xHighDisplay = [true]
        let scaleValue = try JSONSerialization.jsonObject(with: JSONEncoder().encode(scale))
        let saved: [String: Any] = ["x": "C1", "y": "C2", "size": "C999", "groups": ["C2", "C999"],
                                    "panels": ["C1", "C999"], "maximum": "35", "usesSymbolSizes": false,
                                    "legend": false, "rowLabels": true, "logX": true, "logY": false, "brush": brushValue,
                                    "title": "График \"А\"", "subtitle": "Подзаголовок", "footnote": "Сноска",
                                    "xLabel": "Время", "yLabel": "Отклик", "scale": scaleValue]
        let key = "analysis-bubble/\(sheet.id)"
        workspace.newWorksheet()
        let secondID = try XCTUnwrap(workspace.activeSheetID)
        let secondKey = "analysis-bubble/\(secondID)"
        var second = saved
        second["maximum"] = "15"
        second["brush"] = nil
        second["scale"] = nil
        for key in ["title", "subtitle", "footnote", "xLabel", "yLabel"] { second[key] = nil }
        workspace.project?.dialogSettings = [key: try JSONSerialization.data(withJSONObject: saved),
                                             secondKey: try JSONSerialization.data(withJSONObject: second)]
        workspace.activeSheetID = sheet.id
        workspace.selection = .sheet(sheet.id)
        workspace.analysisRequest = .init(sheetID: sheet.id, method: .bubblePlot)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1200, height: 750),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.contentView = NSHostingView(rootView: WorkspaceView(workspace: workspace))
        window.contentView?.layoutSubtreeIfNeeded()
        var restored: [String: Any]?
        for _ in 0..<80 {
            if let data = workspace.project?.dialogSettings?[key],
               let form = try JSONSerialization.jsonObject(with: data) as? [String: Any],
               form["y"] == nil, form["size"] == nil {
                restored = form
                break
            }
            try await Task.sleep(for: .milliseconds(25))
        }
        XCTAssertEqual(restored?["x"] as? String, "C1")
        XCTAssertNil(restored?["y"])
        XCTAssertNil(restored?["size"])
        XCTAssertEqual(Set(restored?["groups"] as? [String] ?? []), ["C2"])
        XCTAssertEqual(Set(restored?["panels"] as? [String] ?? []), ["C1"])
        XCTAssertEqual(restored?["maximum"] as? String, "35")
        XCTAssertEqual(restored?["legend"] as? Bool, false)
        XCTAssertEqual(restored?["rowLabels"] as? Bool, true)
        XCTAssertEqual(restored?["logX"] as? Bool, true)
        XCTAssertEqual(restored?["logY"] as? Bool, false)
        XCTAssertNotNil(restored?["brush"])
        XCTAssertEqual(restored?["title"] as? String, "График \"А\"")
        XCTAssertEqual(restored?["subtitle"] as? String, "Подзаголовок")
        XCTAssertEqual(restored?["footnote"] as? String, "Сноска")
        XCTAssertEqual(restored?["xLabel"] as? String, "Время")
        XCTAssertEqual(restored?["yLabel"] as? String, "Отклик")
        let savedScale = try XCTUnwrap(restored?["scale"] as? [String: Any])
        XCTAssertEqual(savedScale["xTicks"] as? String, "C2")
        XCTAssertEqual(savedScale["yMajorTickCount"] as? String, "3")
        XCTAssertNil(savedScale["xHighDisplay"])
        workspace.activeSheetID = secondID
        workspace.selection = .sheet(secondID)
        workspace.analysisRequest = .init(sheetID: secondID, method: .bubblePlot)
        var other: [String: Any]?
        for _ in 0..<80 {
            if let data = workspace.project?.dialogSettings?[secondKey],
               let form = try JSONSerialization.jsonObject(with: data) as? [String: Any], form["size"] == nil {
                other = form
                break
            }
            try await Task.sleep(for: .milliseconds(25))
        }
        XCTAssertEqual(other?["maximum"] as? String, "15")
        XCTAssertNil(other?["brush"])
        XCTAssertNil(other?["title"])
        XCTAssertNil(other?["scale"])
        workspace.activeSheetID = sheet.id
        workspace.selection = .sheet(sheet.id)
        workspace.analysisRequest = .init(sheetID: sheet.id, method: .bubblePlot)
        for _ in 0..<80 {
            if workspace.analysisRequest == nil { break }
            try await Task.sleep(for: .milliseconds(25))
        }
        XCTAssertNil(workspace.analysisRequest)
        let firstAfter = try XCTUnwrap(workspace.project?.dialogSettings?[key])
        XCTAssertEqual(try (JSONSerialization.jsonObject(with: firstAfter) as? [String: Any])?["maximum"] as? String, "35")
        let data = try XCTUnwrap(workspace.project).encode()
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".sigmatab")
        defer { try? FileManager.default.removeItem(at: file) }
        try data.write(to: file)
        window.contentView = nil
        let reopened = Workspace()
        reopened.open(file, from: .project)
        for _ in 0..<120 {
            if !reopened.loading { break }
            try await Task.sleep(for: .milliseconds(25))
        }
        XCTAssertFalse(reopened.loading)
        XCTAssertNil(reopened.error)
        reopened.activeSheetID = sheet.id
        reopened.selection = .sheet(sheet.id)
        reopened.analysisRequest = .init(sheetID: sheet.id, method: .bubblePlot)
        window.contentView = NSHostingView(rootView: WorkspaceView(workspace: reopened))
        window.contentView?.layoutSubtreeIfNeeded()
        for _ in 0..<80 {
            if reopened.analysisRequest == nil { break }
            try await Task.sleep(for: .milliseconds(25))
        }
        XCTAssertNil(reopened.analysisRequest)
        let reopenedData = try XCTUnwrap(reopened.project?.dialogSettings?[key])
        let reopenedForm = try XCTUnwrap(JSONSerialization.jsonObject(with: reopenedData) as? [String: Any])
        XCTAssertEqual(reopenedForm["maximum"] as? String, "35")
        XCTAssertEqual(reopenedForm["x"] as? String, "C1")
        XCTAssertNotNil(reopenedForm["brush"])
        XCTAssertEqual(reopenedForm["title"] as? String, "График \"А\"")
        XCTAssertEqual(reopenedForm["yLabel"] as? String, "Отклик")
        XCTAssertEqual((reopenedForm["scale"] as? [String: Any])?["xTicks"] as? String, "C2")
        reopened.editSheet(sheet.id, action: "Удалить столбец") { try $0.deleteColumn(id: "C1") }
        var afterDeletion: [String: Any]?
        for _ in 0..<80 {
            if let saved = reopened.project?.dialogSettings?[key],
               let form = try JSONSerialization.jsonObject(with: saved) as? [String: Any], form["x"] == nil {
                afterDeletion = form
                break
            }
            try await Task.sleep(for: .milliseconds(25))
        }
        XCTAssertNotNil(afterDeletion)
        XCTAssertNil(afterDeletion?["x"])
        XCTAssertTrue((afterDeletion?["panels"] as? [String] ?? []).isEmpty)
    }

    func testBinnedFormRestoresOrderedPairsAndSettingsPerSheet() async throws {
        _ = NSApplication.shared
        let workspace = Workspace()
        workspace.openDemo()
        let firstID = try XCTUnwrap(workspace.activeSheetID)
        workspace.newWorksheet()
        let secondID = try XCTUnwrap(workspace.activeSheetID)
        let firstKey = "analysis-binned/\(firstID)", secondKey = "analysis-binned/\(secondID)"
        let firstPair = UUID().uuidString, secondPair = UUID().uuidString
        let saved: [String: Any] = ["pairs": [["id": firstPair, "x": "C1", "y": "C999"],
                                                ["id": secondPair, "x": "C2", "y": "C1"]],
                                    "allPairs": false, "x": ["C1", "C2", "C999"], "y": ["C1"],
                                    "groups": ["C2", "C999"], "independent": true, "mean": "C2",
                                    "gradient": 1, "center": "12.5", "logX": true, "logY": false,
                                    "sameX": true, "sameY": false, "sameGradient": true]
        var other = saved
        other["center"] = "99"
        other["gradient"] = 999
        other["pairs"] = [["id": firstPair, "x": "C999", "y": "C999"],
                          ["id": firstPair, "x": "C999", "y": "C999"]]
        workspace.project?.dialogSettings = [firstKey: try JSONSerialization.data(withJSONObject: saved),
                                             secondKey: try JSONSerialization.data(withJSONObject: other)]
        workspace.activeSheetID = firstID
        workspace.selection = .sheet(firstID)
        workspace.analysisRequest = .init(sheetID: firstID, method: .binnedScatterPlot)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1200, height: 750),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.contentView = NSHostingView(rootView: WorkspaceView(workspace: workspace))
        window.contentView?.layoutSubtreeIfNeeded()
        var restored: [String: Any]?
        for _ in 0..<80 {
            if let data = workspace.project?.dialogSettings?[firstKey],
               let form = try JSONSerialization.jsonObject(with: data) as? [String: Any],
               let pairs = form["pairs"] as? [[String: Any]], pairs.count == 2,
               pairs[0]["y"] == nil, pairs[1]["x"] == nil {
                restored = form
                break
            }
            try await Task.sleep(for: .milliseconds(25))
        }
        let pairs = try XCTUnwrap(restored?["pairs"] as? [[String: Any]])
        XCTAssertEqual(pairs.compactMap { $0["id"] as? String }, [firstPair, secondPair])
        XCTAssertEqual(pairs[0]["x"] as? String, "C1")
        XCTAssertEqual(pairs[1]["y"] as? String, "C1")
        XCTAssertEqual(Set(restored?["x"] as? [String] ?? []), ["C1"])
        XCTAssertEqual(Set(restored?["groups"] as? [String] ?? []), ["C2"])
        XCTAssertNil(restored?["mean"])
        XCTAssertEqual(restored?["gradient"] as? Int, 1)
        XCTAssertEqual(restored?["center"] as? String, "12.5")
        XCTAssertEqual(restored?["logX"] as? Bool, true)
        XCTAssertEqual(restored?["sameGradient"] as? Bool, true)
        workspace.activeSheetID = secondID
        workspace.selection = .sheet(secondID)
        workspace.analysisRequest = .init(sheetID: secondID, method: .binnedScatterPlot)
        var second: [String: Any]?
        for _ in 0..<80 {
            if let data = workspace.project?.dialogSettings?[secondKey],
               let form = try JSONSerialization.jsonObject(with: data) as? [String: Any],
               let pairs = form["pairs"] as? [[String: Any]], pairs.first?["y"] == nil {
                second = form
                break
            }
            try await Task.sleep(for: .milliseconds(25))
        }
        XCTAssertEqual(second?["center"] as? String, "99")
        XCTAssertEqual(second?["gradient"] as? Int, 0)
        let secondPairs = try XCTUnwrap(second?["pairs"] as? [[String: Any]])
        XCTAssertEqual(Set(secondPairs.compactMap { $0["id"] as? String }).count, 2)
        let encoded = try XCTUnwrap(workspace.project).encode()
        let reopened = try SigmaProject.decode(encoded)
        XCTAssertEqual(reopened.dialogSettings?[firstKey], workspace.project?.dialogSettings?[firstKey])
        XCTAssertEqual(reopened.dialogSettings?[secondKey], workspace.project?.dialogSettings?[secondKey])
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".sigmatab")
        defer { try? FileManager.default.removeItem(at: file) }
        try encoded.write(to: file)
        window.contentView = nil
        let opened = Workspace()
        opened.open(file, from: .project)
        for _ in 0..<120 {
            if !opened.loading { break }
            try await Task.sleep(for: .milliseconds(25))
        }
        XCTAssertFalse(opened.loading)
        XCTAssertNil(opened.error)
        opened.activeSheetID = firstID
        opened.selection = .sheet(firstID)
        opened.analysisRequest = .init(sheetID: firstID, method: .binnedScatterPlot)
        window.contentView = NSHostingView(rootView: WorkspaceView(workspace: opened))
        window.contentView?.layoutSubtreeIfNeeded()
        for _ in 0..<80 {
            if opened.analysisRequest == nil { break }
            try await Task.sleep(for: .milliseconds(25))
        }
        XCTAssertNil(opened.analysisRequest)
        opened.editSheet(firstID, action: "Удалить столбец") { try $0.deleteColumn(id: "C1") }
        var afterDeletion: [String: Any]?
        for _ in 0..<80 {
            if let data = opened.project?.dialogSettings?[firstKey],
               let form = try JSONSerialization.jsonObject(with: data) as? [String: Any],
               let pairs = form["pairs"] as? [[String: Any]], pairs.allSatisfy({ $0["x"] == nil && $0["y"] == nil }) {
                afterDeletion = form
                break
            }
            try await Task.sleep(for: .milliseconds(25))
        }
        XCTAssertNotNil(afterDeletion)
        XCTAssertEqual(afterDeletion?["center"] as? String, "12.5")
    }

    func testECDFTickFieldsCreateColumnAndRangeCommands() throws {
        XCTAssertEqual(try AnalysisInspector.ecdfTickCommands(["c3", "0:100/25"]),
                       ["SCALE 1", "TICK C3", "SCALE 2", "TICK 0.0 25.0 50.0 75.0 100.0"])
        XCTAssertThrowsError(try AnalysisInspector.ecdfTickCommands(["C3", "2 invalid"]))
        XCTAssertThrowsError(try AnalysisInspector.marginalMajorTickCommands(["4", nil], ticks: ["C3", nil]))
    }

    func testECDFAxisLabelColumnCommandsUseSelectedSourceAndRejectStaleSelection() throws {
        let book = try DelimitedWorkbook.read(Data("X,Label\n1,Время\n2,\n3,\n".utf8), name: "Axis")
        let sheet = try XCTUnwrap(book.sheets.first)
        let x = try AnalysisInspector.ecdfAxisLabelCommands(axis: 1, text: "Сохранённый текст", column: "C2", sheet: sheet)
        let y = try AnalysisInspector.ecdfAxisLabelCommands(axis: 2, text: "Доля \"готово\"", column: nil, sheet: sheet)
        XCTAssertEqual(x, ["AXLABEL 1 C2"])
        XCTAssertEqual(y, ["AXLABEL 2 \"Доля \"\"готово\"\"\""])
        let result = try SessionCommands.execute((["ECDF C1"] + x + y).joined(separator: ";\n") + ".", workbook: book, sheetID: sheet.id)
        XCTAssertNil(result.issue)
        let run = try XCTUnwrap(result.reports.first)
        let plot = try XCTUnwrap(run.minitabTables.flatMap(EmpiricalCDF.init))
        XCTAssertEqual(plot.xAxisLabel, "Время")
        XCTAssertEqual(plot.yAxisLabel, "Доля \"готово\"")
        XCTAssertEqual(try AnalysisInspector.ecdfAxisLabelCommands(axis: 2, text: nil, column: "C2", sheet: sheet), ["AXLABEL 2 C2"])
        for id in ["C1", "C999", "C2; TITLE 'bad'"] {
            XCTAssertThrowsError(try AnalysisInspector.ecdfAxisLabelCommands(axis: 1, text: "fallback", column: id, sheet: sheet))
        }
    }

    func testECDFAdditionalAnnotationsPreserveOrderAndProjects() throws {
        var subtitle = "A", second: String? = "B", remaining: [String]? = ["C", "B"]
        let extra = AnalysisInspector.ecdfAdditionalAnnotations(
            second: Binding(get: { second }, set: { second = $0 }),
            remaining: Binding(get: { remaining }, set: { remaining = $0 }))
        XCTAssertEqual(extra.wrappedValue, ["B", "C", "B"])
        var values = extra.wrappedValue
        AnalysisInspector.moveDotAnnotation(first: &subtitle, extra: &values, index: 0, offset: -1)
        extra.wrappedValue = values
        XCTAssertEqual(subtitle, "B")
        XCTAssertEqual(second, "A")
        XCTAssertEqual(remaining, ["C", "B"])
        let subtitles = [subtitle, second ?? ""] + (remaining ?? [])
        let footnotes = ["Источник", "Вторая", "Третья", "Источник"]
        let labels = try AnalysisInspector.marginalLabelCommands(title: "Процесс", x: nil, y: nil,
            subtitles: subtitles.map(Optional.some), footnotes: footnotes.map(Optional.some))
        let book = try DelimitedWorkbook.read(Data("X\n1\n2\n3\n".utf8), name: "Annotations")
        let result = try SessionCommands.execute((["ECDF C1"] + labels).joined(separator: ";\n") + ".", workbook: book, sheetID: 0)
        XCTAssertNil(result.issue)
        let run = try XCTUnwrap(result.reports.first)
        let plot = try XCTUnwrap(run.minitabTables.flatMap(EmpiricalCDF.init))
        XCTAssertEqual(plot.subtitles, ["B", "A", "C", "B"])
        XCTAssertEqual(plot.footnotes, footnotes)
        let project = try SigmaProject.decode(SigmaProject(workbook: book, runs: [run]).encode())
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: url) }
        try MinitabProjectWriting.encode(project).write(to: url)
        let reopened = try XCTUnwrap(WorkbookReading.openProject(url).runs.first?.minitabTables.flatMap(EmpiricalCDF.init))
        XCTAssertEqual(reopened.subtitles, plot.subtitles)
        XCTAssertEqual(reopened.footnotes, footnotes)
        extra.wrappedValue = []
        XCTAssertNil(second)
        XCTAssertNil(remaining)
    }

    func testDotPlotAnnotationMovementPreservesEveryValue() {
        var first = "A", extra = ["B", "C", "B", ""]
        AnalysisInspector.moveDotAnnotation(first: &first, extra: &extra, index: 0, offset: -1)
        XCTAssertEqual(first, "B")
        XCTAssertEqual(extra, ["A", "C", "B", ""])
        AnalysisInspector.moveDotAnnotation(first: &first, extra: &extra, index: 1, offset: 1)
        XCTAssertEqual(extra, ["A", "B", "C", ""])
        AnalysisInspector.moveDotAnnotation(first: &first, extra: &extra, index: 3, offset: 1)
        AnalysisInspector.moveDotAnnotation(first: &first, extra: &extra, index: 9, offset: -1)
        AnalysisInspector.moveDotAnnotation(first: &first, extra: &extra, index: 0, offset: 0)
        XCTAssertEqual(first, "B")
        XCTAssertEqual(extra, ["A", "B", "C", ""])
    }

    func testDotPlotLabelsCanBeEditedAndRestored() async throws {
        _ = NSApplication.shared
        let workspace = Workspace()
        workspace.openDemo()
        let sheetID = try XCTUnwrap(workspace.activeSheetID)
        workspace.analysisRequest = .init(sheetID: sheetID, method: .dotPlot)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1200, height: 750),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        var view = NSHostingView(rootView: WorkspaceView(workspace: workspace))
        window.contentView = view
        func find(_ root: NSView, label: String) -> NSTextField? {
            if let field = root as? NSTextField, field.accessibilityLabel() == label { return field }
            return root.subviews.lazy.compactMap { find($0, label: label) }.first
        }
        func waitFor(_ label: String) async throws -> NSTextField {
            for _ in 0..<80 {
                view.layoutSubtreeIfNeeded()
                if let field = find(view, label: label) { return field }
                try await Task.sleep(for: .milliseconds(25))
            }
            return try XCTUnwrap(find(view, label: label))
        }
        let values = [("Заголовок графика", "Смена \"А\""), ("Подзаголовок", "Партия 1"),
                      ("Сноска", "Данные за смену"), ("Подпись оси X", "Время"), ("Подпись оси Y", "Бригада")]
        for (label, value) in values {
            let field = try await waitFor(label)
            field.stringValue = value
            field.delegate?.controlTextDidChange?(Notification(name: NSControl.textDidChangeNotification, object: field))
        }
        try await Task.sleep(for: .milliseconds(150))
        let key = "analysis-dotplot/\(sheetID)"
        let data = try XCTUnwrap(workspace.project?.dialogSettings?[key])
        var saved = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        var category = try XCTUnwrap(saved["category"] as? [String: Any])
        category["responses"] = ["C1"]
        category["groups"] = ["C2"]
        saved["category"] = category
        saved["extraSubtitles"] = ["Вторая строка", "Третья строка"]
        saved["extraFootnotes"] = ["Вторая сноска"]
        workspace.project?.dialogSettings?[key] = try JSONSerialization.data(withJSONObject: saved)
        let project = try SigmaProject.decode(try XCTUnwrap(workspace.project).encode())
        window.contentView = nil
        workspace.project = project
        workspace.analysisRequest = .init(sheetID: sheetID, method: .dotPlot)
        view = NSHostingView(rootView: WorkspaceView(workspace: workspace))
        window.contentView = view
        for (label, value) in values {
            let restored = try await waitFor(label)
            XCTAssertEqual(restored.stringValue, value)
        }
        for (label, value) in [("Подзаголовок 2", "Вторая строка"), ("Подзаголовок 3", "Третья строка"),
                               ("Сноска 2", "Вторая сноска")] {
            let restored = try await waitFor(label)
            XCTAssertEqual(restored.stringValue, value)
        }
        let third = try await waitFor("Подзаголовок 3")
        third.stringValue = "Исправленная строка"
        third.delegate?.controlTextDidChange?(Notification(name: NSControl.textDidChangeNotification, object: third))
        try await Task.sleep(for: .milliseconds(150))
        let persisted = try XCTUnwrap(workspace.project?.dialogSettings?[key])
        let form = try XCTUnwrap(JSONSerialization.jsonObject(with: persisted) as? [String: Any])
        let labels = try AnalysisInspector.marginalLabelCommands(title: form["title"] as? String,
                                                                  x: form["xLabel"] as? String,
                                                                  y: form["yLabel"] as? String,
                                                                  subtitles: [form["subtitle"] as? String] + (form["extraSubtitles"] as? [String] ?? []).map(Optional.some),
                                                                  footnotes: [form["footnote"] as? String] + (form["extraFootnotes"] as? [String] ?? []).map(Optional.some))
        let book = try XCTUnwrap(workspace.project?.workbook)
        let command = (["DOTPLOT C1 * C2"] + labels).joined(separator: ";\n") + "."
        let output = try SessionCommands.execute(command, workbook: book, sheetID: sheetID)
        XCTAssertNil(output.issue)
        let run = try XCTUnwrap(output.reports.first)
        let plot = try XCTUnwrap(run.minitabTables?.compactMap(DotPlot.init(table:)).first)
        XCTAssertEqual(plot.title, "Смена \"А\"")
        XCTAssertEqual(plot.axis, "Время")
        XCTAssertEqual(plot.category, "Бригада")
        XCTAssertEqual(plot.subtitles, ["Партия 1", "Вторая строка", "Исправленная строка"])
        XCTAssertEqual(plot.footnotes, ["Данные за смену", "Вторая сноска"])
        let native = try SigmaProject.decode(SigmaProject(workbook: book, runs: [run]).encode())
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: url) }
        try MinitabProjectWriting.encode(native).write(to: url)
        let reopened = try WorkbookReading.openProject(url)
        let restoredPlot = try XCTUnwrap(reopened.runs.last?.minitabTables?.compactMap(DotPlot.init(table:)).first)
        XCTAssertEqual(restoredPlot.title, plot.title)
        XCTAssertEqual(restoredPlot.axis, plot.axis)
        XCTAssertEqual(restoredPlot.category, plot.category)
        XCTAssertEqual(restoredPlot.subtitles, plot.subtitles)
        XCTAssertEqual(restoredPlot.footnotes, plot.footnotes)
    }

    func testDotPlotRestoresIntervalCountAfterReopeningInspector() async throws {
        _ = NSApplication.shared
        let workspace = Workspace()
        workspace.openDemo()
        let sheetID = try XCTUnwrap(workspace.activeSheetID)
        workspace.editSheet(sheetID, action: "Добавить группу") { try $0.addColumn(name: "Группа", kind: .text) }
        workspace.editSheet(sheetID, action: "Добавить измерение") { try $0.addColumn(name: "Измерение", kind: .numeric) }
        workspace.editSheet(sheetID, action: "Заполнить измерение") { sheet in
            for row in 0..<sheet.rowCount { try sheet.editCell(row: row, columnID: "C4", text: String(row + 1)) }
        }
        workspace.analysisRequest = .init(sheetID: sheetID, method: .dotPlot)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1200, height: 750),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        var view = NSHostingView(rootView: WorkspaceView(workspace: workspace))
        window.contentView = view
        func findField(_ root: NSView) -> NSTextField? {
            if let field = root as? NSTextField, field.accessibilityLabel() == "Число интервалов" { return field }
            return root.subviews.lazy.compactMap(findField).first
        }
        func waitForField() async throws -> NSTextField {
            for _ in 0..<80 {
                view.layoutSubtreeIfNeeded()
                if let field = findField(view) { return field }
                try await Task.sleep(for: .milliseconds(25))
            }
            return try XCTUnwrap(findField(view))
        }
        let field = try await waitForField()
        field.stringValue = "7"
        field.delegate?.controlTextDidChange?(Notification(name: NSControl.textDidChangeNotification, object: field))
        try await Task.sleep(for: .milliseconds(150))
        window.contentView = nil
        workspace.analysisRequest = .init(sheetID: sheetID, method: .dotPlot)
        view = NSHostingView(rootView: WorkspaceView(workspace: workspace))
        window.contentView = view
        let restored = try await waitForField()
        XCTAssertEqual(restored.stringValue, "7")
        let sheet = try XCTUnwrap(workspace.activeSheet)
        let key = "analysis-dotplot/\(sheetID)"
        let savedData = try XCTUnwrap(workspace.project?.dialogSettings?[key])
        var saved = try XCTUnwrap(JSONSerialization.jsonObject(with: savedData) as? [String: Any])
        var category = try XCTUnwrap(saved["category"] as? [String: Any])
        XCTAssertEqual(category["layout"] as? String, "Наложение")
        category["responses"] = ["C1", "C4", "C999"]
        category["groups"] = ["C2", "C3", "C999"]
        category["layout"] = "Наложение"
        category["frequency"] = "C2"
        category["frequenciesByResponse"] = ["C1": "C2", "C999": "C1"]
        saved["category"] = category
        saved["groupOrder"] = ["C3", "C999", "C2", "C2"]
        saved["variablesLast"] = true
        saved["omitMissing"] = true
        let brush = AnalysisInspector.ECDFBrush(mode: "INCLUDE", revision: sheet.dataRevision, rows: [1, 3])
        saved["brush"] = try JSONSerialization.jsonObject(with: JSONEncoder().encode(brush))
        workspace.project?.dialogSettings?[key] = try JSONSerialization.data(withJSONObject: saved)
        let encoded = try XCTUnwrap(workspace.project).encode()
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("DotPlot.sigmatab")
        try encoded.write(to: url, options: .atomic)
        window.contentView = nil
        let opened = Workspace()
        opened.open(url, from: .project)
        for _ in 0..<120 {
            if !opened.loading { break }
            try await Task.sleep(for: .milliseconds(25))
        }
        XCTAssertFalse(opened.loading)
        XCTAssertNil(opened.error)
        opened.analysisRequest = .init(sheetID: sheetID, method: .dotPlot)
        view = NSHostingView(rootView: WorkspaceView(workspace: opened))
        window.contentView = view
        let openedField = try await waitForField()
        XCTAssertEqual(openedField.stringValue, "7")
        var clean: [String: Any]?
        for _ in 0..<80 {
            if let data = opened.project?.dialogSettings?[key],
               let decoded = try JSONSerialization.jsonObject(with: data) as? [String: Any],
               let values = decoded["category"] as? [String: Any],
               Set(values["responses"] as? [String] ?? []) == ["C1", "C4"],
               Set(values["groups"] as? [String] ?? []) == ["C2", "C3"] {
                clean = decoded
                break
            }
            try await Task.sleep(for: .milliseconds(25))
        }
        let cleanCategory = try XCTUnwrap(clean?["category"] as? [String: Any])
        XCTAssertNil(cleanCategory["frequency"])
        XCTAssertTrue((cleanCategory["frequenciesByResponse"] as? [String: String])?.isEmpty == true)
        XCTAssertEqual(clean?["groupOrder"] as? [String], ["C3", "C2"])
        XCTAssertEqual(clean?["variablesLast"] as? Bool, true)
        XCTAssertEqual(clean?["omitMissing"] as? Bool, true)
        XCTAssertNotNil(clean?["brush"])
        XCTAssertTrue(opened.brushedRows(for: try XCTUnwrap(opened.activeSheet)).isEmpty)
        opened.analysisRequest = .init(sheetID: sheetID, method: .intervalPlot)
        for _ in 0..<80 {
            if opened.analysisRequest == nil { break }
            try await Task.sleep(for: .milliseconds(25))
        }
        opened.analysisRequest = .init(sheetID: sheetID, method: .dotPlot)
        for _ in 0..<80 {
            if opened.analysisRequest == nil { break }
            try await Task.sleep(for: .milliseconds(25))
        }
        XCTAssertNil(opened.analysisRequest)
        let switchedField = try await waitForField()
        XCTAssertEqual(switchedField.stringValue, "7")
        XCTAssertTrue(opened.brushedRows(for: try XCTUnwrap(opened.activeSheet)).isEmpty)

        opened.newWorksheet()
        let otherID = try XCTUnwrap(opened.activeSheetID)
        XCTAssertNotEqual(otherID, sheetID)
        opened.analysisRequest = .init(sheetID: otherID, method: .dotPlot)
        for _ in 0..<80 {
            view.layoutSubtreeIfNeeded()
            if opened.analysisRequest == nil, findField(view)?.stringValue == "" { break }
            try await Task.sleep(for: .milliseconds(25))
        }
        XCTAssertEqual(findField(view)?.stringValue, "")
        opened.activeSheetID = sheetID
        opened.selection = .sheet(sheetID)
        opened.analysisRequest = .init(sheetID: sheetID, method: .dotPlot)
        for _ in 0..<80 {
            view.layoutSubtreeIfNeeded()
            if findField(view)?.stringValue == "7" { break }
            try await Task.sleep(for: .milliseconds(25))
        }
        XCTAssertEqual(findField(view)?.stringValue, "7")

        // Настройки, созданные до добавления порядка групп, должны открываться из проекта.
        window.contentView = nil
        saved.removeValue(forKey: "groupOrder")
        saved.removeValue(forKey: "variablesLast")
        saved.removeValue(forKey: "omitMissing")
        var legacyCategorySettings = try XCTUnwrap(saved["category"] as? [String: Any])
        legacyCategorySettings["layout"] = "Отдельные графики"
        saved["category"] = legacyCategorySettings
        var legacyProject = try XCTUnwrap(opened.project)
        var legacySettings = legacyProject.dialogSettings ?? [:]
        legacySettings[key] = try JSONSerialization.data(withJSONObject: saved)
        legacyProject.dialogSettings = legacySettings
        let legacyURL = directory.appendingPathComponent("LegacyDotPlot.sigmatab")
        try legacyProject.encode().write(to: legacyURL, options: .atomic)
        let legacy = Workspace()
        legacy.open(legacyURL, from: .project)
        for _ in 0..<120 {
            if !legacy.loading { break }
            try await Task.sleep(for: .milliseconds(25))
        }
        XCTAssertFalse(legacy.loading)
        XCTAssertNil(legacy.error)
        legacy.analysisRequest = .init(sheetID: sheetID, method: .dotPlot)
        view = NSHostingView(rootView: WorkspaceView(workspace: legacy))
        window.contentView = view
        let legacyField = try await waitForField()
        XCTAssertEqual(legacyField.stringValue, "7")
        var legacyClean: [String: Any]?
        for _ in 0..<80 {
            if let data = legacy.project?.dialogSettings?[key],
               let decoded = try JSONSerialization.jsonObject(with: data) as? [String: Any],
               let values = decoded["category"] as? [String: Any],
               Set(values["groups"] as? [String] ?? []) == ["C2", "C3"] {
                legacyClean = decoded
                break
            }
            try await Task.sleep(for: .milliseconds(25))
        }
        let legacyCategory = try XCTUnwrap(legacyClean?["category"] as? [String: Any])
        XCTAssertEqual(legacyCategory["layout"] as? String, "Отдельные графики")
        let legacyGroups = Set(try XCTUnwrap(legacyCategory["groups"] as? [String]))
        let legacySheet = try XCTUnwrap(legacy.activeSheet)
        XCTAssertNil(legacyClean?["groupOrder"])
        XCTAssertNil(legacyClean?["variablesLast"])
        XCTAssertNil(legacyClean?["omitMissing"])
        XCTAssertEqual(AnalysisInspector.orderedDotPlotGroups(selected: legacyGroups, saved: nil,
                                                               columns: legacySheet.columns.map(\.id)), ["C2", "C3"])
    }

    func testGraphInspectorRouteSelectsMethodOnCurrentSheet() async throws {
        _ = NSApplication.shared
        let workspace = Workspace()
        workspace.openDemo()
        workspace.analysisVisible = false
        let sheetID = try XCTUnwrap(workspace.activeSheetID)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 200, height: 100),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.contentView = NSHostingView(rootView: GraphRouteProbe(workspace: workspace, method: .dotPlot))
        window.contentView?.layoutSubtreeIfNeeded()
        for _ in 0..<80 {
            if workspace.analysisRequest != nil { break }
            try await Task.sleep(for: .milliseconds(25))
        }
        XCTAssertEqual(workspace.analysisRequest?.sheetID, sheetID)
        XCTAssertEqual(workspace.analysisRequest?.method, .dotPlot)
        XCTAssertTrue(workspace.analysisVisible)
        let project = try XCTUnwrap(workspace.project)
        XCTAssertFalse(workspace.dirty, "Opening the inspector alone must not trigger a save prompt")
        let dialog = try XCTUnwrap(project.lastDialog)
        XCTAssertEqual(dialog.identifier, "analysis-inspector")
        XCTAssertEqual(dialog.worksheetID, sheetID)
        XCTAssertEqual(try JSONDecoder().decode(String.self, from: XCTUnwrap(dialog.parameters)), WorkspaceAnalysisMethod.dotPlot.rawValue)
        XCTAssertEqual(try SigmaProject.decode(project.encode()).lastDialog, dialog)

        workspace.analysisRequest = nil
        workspace.analysisVisible = false
        workspace.newWorksheet()
        XCTAssertNotEqual(workspace.activeSheetID, sheetID)
        window.contentView = NSHostingView(rootView: GraphRouteProbe(workspace: workspace, method: .dotPlot, reopen: true))
        window.contentView?.layoutSubtreeIfNeeded()
        for _ in 0..<80 {
            if workspace.analysisRequest != nil { break }
            try await Task.sleep(for: .milliseconds(25))
        }
        XCTAssertEqual(workspace.analysisRequest?.sheetID, sheetID)
        XCTAssertEqual(workspace.analysisRequest?.method, .dotPlot)
        XCTAssertEqual(workspace.activeSheetID, sheetID)
        XCTAssertTrue(workspace.analysisVisible)

        XCTAssertTrue(workspace.dirty, "Reopening a dialog must not discard the pending worksheet edit")
        workspace.newWorksheet()
        let otherSheetID = try XCTUnwrap(workspace.activeSheetID)
        workspace.analysisRequest = nil
        workspace.project?.lastDialog = .init(identifier: "analysis-inspector", worksheetID: sheetID,
                                               parameters: Data("invalid".utf8))
        window.contentView = NSHostingView(rootView: GraphRouteProbe(workspace: workspace, method: .dotPlot, reopen: true))
        window.contentView?.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(workspace.activeSheetID, otherSheetID)
        XCTAssertNil(workspace.analysisRequest)
    }

    func testGraphBuilderDropUsesDestinationIndexAndPreservesRepeatedAxes() throws {
        let ids = ["C1", "C2", "C3"]
        for source in ids.indices {
            for target in ids.indices {
                let moved = try XCTUnwrap(GraphBuilderDialog.reorderedColumns(ids, dragging: ids[source], to: target,
                                                                             repeatedField: nil))
                XCTAssertEqual(moved[target], ids[source])
                XCTAssertEqual(moved.filter { $0 != ids[source] }, ids.filter { $0 != ids[source] })
            }
        }
        let book = try DelimitedWorkbook.read(Data("X1,X2,Y1,Y2\n1,4,7,10\n2,5,8,11\n3,6,9,12".utf8), name: "Pairs")
        let x = ["C1", "C2", "C1"]
        let field = GraphBuilder.Field.x
        let moved = try XCTUnwrap(GraphBuilderDialog.reorderedColumns(x, dragging: "C1|\(field.rawValue)|0", to: 1,
                                                                     repeatedField: field))
        XCTAssertEqual(moved, ["C2", "C1", "C1"])
        for token in ["C1", "C1|\(field.rawValue)|1", "C1|\(field.rawValue)|3", "C1|\(GraphBuilder.Field.response.rawValue)|0"] {
            XCTAssertNil(GraphBuilderDialog.reorderedColumns(x, dragging: token, to: 1, repeatedField: field))
        }
        var input = GraphBuilder.Input()
        input.columns = [.x: moved, .response: ["C3", "C4", "C3"]]
        let restored = try JSONDecoder().decode(GraphBuilder.Input.self, from: JSONEncoder().encode(input))
        let sheet = book.sheets[0]
        let command = try XCTUnwrap(restored.command(for: .binned, in: sheet))
        let output = try SessionCommands.execute(command, workbook: book, sheetID: sheet.id)
        XCTAssertNil(output.issue)
        XCTAssertEqual(output.reports.map(\.minitabSourceColumns), [["C3", "C2"], ["C4", "C1"], ["C3", "C1"]])
    }

    func testGraphBuilderFieldDropIsAtomicAndKeepsLayersOnFailure() throws {
        let sheet = try DelimitedWorkbook.read(Data("A,B,Label\n1,2,Red\n3,4,Blue".utf8), name: "Drop").sheets[0]
        var input = GraphBuilder.Input()
        input.columns = [.category: ["C1", "C2"]]
        input.tableLayers = ["C3"]
        XCTAssertThrowsError(try GraphBuilderDialog.assigning(["C3"], to: .category, kind: .tabulated,
                                                             input: input, sheet: sheet))
        XCTAssertEqual(input.tableLayers, ["C3"])
        let moved = try GraphBuilderDialog.assigning(["C3"], to: .secondCategory, kind: .tabulated,
                                                    input: input, sheet: sheet)
        XCTAssertTrue(moved.tableLayers.isEmpty)
        XCTAssertEqual(moved.columns[.secondCategory], ["C3"])
        input = GraphBuilder.Input()
        input.columns = [.x: ["C1"]]
        for ids in [["C1", "C3"], ["C3", "C1"], ["C2", "C9"], []] {
            XCTAssertThrowsError(try GraphBuilderDialog.assigning(ids, to: .response, kind: .scatter,
                                                                 input: input, sheet: sheet))
        }
        XCTAssertThrowsError(try GraphBuilderDialog.assigning(["C1", "C2"], to: .x, kind: .scatter,
                                                             input: input, sheet: sheet))
        let result = try GraphBuilderDialog.assigning(["C2", "C1", "C2"], to: .response, kind: .scatter,
                                                     input: input, sheet: sheet)
        XCTAssertEqual(result.columns[.response], ["C2", "C1"])
        XCTAssertEqual(result.columns[.x], [])
    }

    func testGraphBuilderAxisDropChecksOriginalPositionBeforeAssignment() throws {
        let sheet = try DelimitedWorkbook.read(Data("A,B\n1,2\n3,4".utf8), name: "Pairs").sheets[0]
        var input = GraphBuilder.Input()
        input.columns = [.x: ["C1", "C2", "C1"], .response: ["C2", "C1"]]
        let x = GraphBuilder.Field.x.rawValue, y = GraphBuilder.Field.response.rawValue
        let result = try GraphBuilderDialog.assigning(["C1|\(x)|2"], to: .response, kind: .binned,
                                                     input: input, sheet: sheet)
        XCTAssertEqual(result.columns[.response], ["C2", "C1", "C1"])
        XCTAssertEqual(result.columns[.x], input.columns[.x])
        let reverse = try GraphBuilderDialog.assigning(["C1|\(y)|1"], to: .x, kind: .binned,
                                                      input: input, sheet: sheet)
        XCTAssertEqual(reverse.columns[.x], ["C1", "C2", "C1", "C1"])
        for token in ["C1|\(x)|1", "C1|\(x)|3", "C1|\(x)|-1", "C1|\(y)|0", "C1|\(x)", "C1|\(x)|0|extra",
                      "C1|\(x)|00", "C1|\(x)|x", "C1|\(GraphBuilder.Field.group.rawValue)|0"] {
            XCTAssertThrowsError(try GraphBuilderDialog.assigning([token], to: .response, kind: .binned,
                                                                 input: input, sheet: sheet), token)
        }
        XCTAssertThrowsError(try GraphBuilderDialog.assigning(["C1|\(x)|0"], to: .response, kind: .scatter,
                                                             input: input, sheet: sheet))
    }

    func testGraphBuilderDropRejectsUnavailableMovesAndSelectsSecondOccurrence() {
        let ids = ["C1", "C2", "C3"]
        let repeated = ["C1", "C2", "C1"]
        let token = "C1|\(GraphBuilder.Field.x.rawValue)|2"
        for target in [-1, ids.count] {
            XCTAssertNil(GraphBuilderDialog.reorderedColumns(ids, dragging: "C2", to: target, repeatedField: nil))
            XCTAssertNil(GraphBuilderDialog.reorderedColumns(repeated, dragging: token, to: target, repeatedField: .x))
        }
        XCTAssertNil(GraphBuilderDialog.reorderedColumns([], dragging: "C1", to: 0, repeatedField: nil))
        XCTAssertNil(GraphBuilderDialog.reorderedColumns(ids, dragging: "C9", to: 1, repeatedField: nil))
        XCTAssertEqual(GraphBuilderDialog.reorderedColumns(repeated, dragging: token, to: 0, repeatedField: .x),
                       ["C1", "C1", "C2"])
    }

    func testGraphBuilderRequiresNumberForAmbiguousNames() throws {
        let sheet = Worksheet(id: 0, name: "Лист", rowCount: 1, columns: [
            Column(id: "C1", name: "Рост", kind: .numeric, values: [.number(170)]),
            Column(id: "C2", name: "РОСТ", kind: .numeric, values: [.number(180)]),
            Column(id: "C3", name: "C2", kind: .numeric, values: [.number(200)]),
            Column(id: "C4", name: "Вес", kind: .numeric, values: [.number(80)])
        ])
        XCTAssertThrowsError(try GraphBuilderDialog.columnID("Рост", in: sheet)) { error in
            XCTAssertTrue(error.localizedDescription.contains("Укажите номер"))
        }
        XCTAssertEqual(try GraphBuilderDialog.columnID(" c2 ", in: sheet), "C2")
        XCTAssertEqual(try GraphBuilderDialog.columnID("вес", in: sheet), "C4")
        XCTAssertEqual(try GraphBuilderDialog.columnID("C02", in: sheet), "C2")
        let sparse = Worksheet(id: 1, name: "Лист", rowCount: 1, columns: [sheet.columns[2]])
        XCTAssertThrowsError(try GraphBuilderDialog.columnID("C2", in: sparse))
        XCTAssertEqual(try GraphBuilderDialog.columnID("C3", in: sparse), "C3")
        XCTAssertThrowsError(try GraphBuilderDialog.columnID(" ", in: sheet))
        XCTAssertThrowsError(try GraphBuilderDialog.columnID("Нет", in: sheet))
    }

    func testBinnedGraphBuilderRestoresSelectedPreview() async throws {
        try await checkBinnedGraphBuilderPreview(initial: 1, expected: 1, title: "Z · X")
        try await checkBinnedGraphBuilderPreview(initial: 99, expected: 0, title: "Y · X")
    }

    private func checkBinnedGraphBuilderPreview(initial: Int, expected: Int, title: String) async throws {
        _ = NSApplication.shared
        let book = try DelimitedWorkbook.read(Data("X,Y,Z\n1,2,5\n2,3,6\n3,4,7".utf8), name: "Pairs")
        let sheet = try XCTUnwrap(book.sheets.first)
        let workspace = Workspace()
        workspace.openDemo()
        workspace.project = SigmaProject(workbook: book)
        workspace.activeSheetID = sheet.id
        let key = "graph-builder-\(GraphBuilder.Kind.binned.rawValue)/\(sheet.id)"
        var input = GraphBuilder.Input()
        input.columns = [.response: ["C2", "C3"], .x: ["C1"]]
        let saved: [String: Any] = ["chosenColumns": [], "kind": GraphBuilder.Kind.binned.rawValue,
            "filter": GraphBuilder.Filter.all.rawValue,
            "input": try JSONSerialization.jsonObject(with: JSONEncoder().encode(input)), "savedIndex": initial]
        workspace.project?.dialogSettings = [key: try JSONSerialization.data(withJSONObject: saved)]
        workspace.project = try SigmaProject.decode(try XCTUnwrap(workspace.project).encode())
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1030, height: 710),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let view = NSHostingView(rootView: LiveGraphBuilderProbe(workspace: workspace, kind: .binned))
        window.contentView = view
        func previewPicker(_ node: NSView) -> NSPopUpButton? {
            if let picker = node as? NSPopUpButton, picker.itemTitles.contains("Z · X") { return picker }
            return node.subviews.lazy.compactMap(previewPicker).first
        }
        var picker: NSPopUpButton?
        for _ in 0..<120 {
            view.layoutSubtreeIfNeeded()
            if let found = previewPicker(view) { picker = found; break }
            try await Task.sleep(for: .milliseconds(25))
        }
        let selected = try XCTUnwrap(picker)
        XCTAssertEqual(selected.titleOfSelectedItem, title)
        try await Task.sleep(for: .milliseconds(100))
        func savedIndex() throws -> Int? {
            let data = try XCTUnwrap(workspace.project?.dialogSettings?[key])
            let restored = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
            return restored["savedIndex"] as? Int
        }
        XCTAssertEqual(try savedIndex(), expected)
        if initial == 1 {
            let oldRevision = workspace.activeSheet?.dataRevision
            workspace.editSheet(sheet.id, action: "Обновить данные") { try $0.editCell(row: 0, columnID: "C1", text: "9") }
            XCTAssertNotEqual(workspace.activeSheet?.dataRevision, oldRevision)
            try await Task.sleep(for: .milliseconds(500))
            view.layoutSubtreeIfNeeded()
            XCTAssertEqual(previewPicker(view)?.titleOfSelectedItem, "Z · X")
            XCTAssertEqual(try savedIndex(), 1)
            workspace.editSheet(sheet.id, action: "Удалить столбец") { try $0.deleteColumn(id: "C3") }
            for _ in 0..<80 {
                if try savedIndex() == 0 { break }
                try await Task.sleep(for: .milliseconds(25))
            }
            XCTAssertEqual(try savedIndex(), 0)
        }
    }

    func testBinnedGraphBuilderSavesEveryPairAndKeepsPreviewSelected() throws {
        let book = try DelimitedWorkbook.read(Data("X,Y,Z\n1,2,5\n2,3,6\n3,4,7".utf8), name: "Pairs")
        let sheet = try XCTUnwrap(book.sheets.first)
        let output = try SessionCommands.execute("NPLOT C2*C1 C3*C1;\nBINNED.", workbook: book, sheetID: sheet.id)
        XCTAssertNil(output.issue)
        XCTAssertEqual(output.reports.count, 2)
        let workspace = Workspace()
        workspace.project = SigmaProject(workbook: book)
        let selected = output.reports[0]
        GraphBuilderDialog.saveResults(output.reports, selected: selected, kind: .binned, workspace: workspace)
        XCTAssertEqual(workspace.project?.runs.map(\.id), output.reports.map(\.id))
        XCTAssertEqual(workspace.selection, .result(selected.id))
        let reopened = try SigmaProject.decode(try XCTUnwrap(workspace.project).encode())
        XCTAssertEqual(reopened.runs.map(\.minitabTables), output.reports.map(\.minitabTables))
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: url) }
        try MinitabProjectWriting.encode(reopened).write(to: url)
        XCTAssertEqual(try WorkbookReading.openProject(url).runs.map(\.minitabTables), output.reports.map(\.minitabTables))

        let other = Workspace()
        other.project = SigmaProject(workbook: book)
        GraphBuilderDialog.saveResults(output.reports, selected: selected, kind: .scatter, workspace: other)
        XCTAssertEqual(other.project?.runs.map(\.id), [selected.id])
        GraphBuilderDialog.saveResults(output.reports, selected: selected, kind: .wafer, workspace: other)
        XCTAssertEqual(other.project?.runs.suffix(2).map(\.id), output.reports.map(\.id))
        XCTAssertEqual(other.selection, .result(selected.id))
    }

    func testBinnedGraphBuilderRestoresGradientCenterInForm() async throws {
        _ = NSApplication.shared
        let workspace = Workspace()
        workspace.openDemo()
        let sheet = try XCTUnwrap(workspace.activeSheet)
        let key = "graph-builder-\(GraphBuilder.Kind.binned.rawValue)/\(sheet.id)"
        var input = GraphBuilder.Input()
        var options = GraphBuilder.BinnedOptions()
        options.center = "3,5"
        options.logX = true
        options.allPairs = true
        input.binnedOptions = options
        let saved: [String: Any] = ["chosenColumns": [], "kind": GraphBuilder.Kind.binned.rawValue,
            "filter": GraphBuilder.Filter.all.rawValue,
            "input": try JSONSerialization.jsonObject(with: JSONEncoder().encode(input)), "savedIndex": 0]
        workspace.project?.dialogSettings = [key: try JSONSerialization.data(withJSONObject: saved)]
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1030, height: 710),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let view = NSHostingView(rootView: GraphBuilderDialog(workspace: workspace, sheet: sheet,
                                                               projectID: workspace.projectID, initialKind: .binned))
        window.contentView = view
        func containsCenter(_ node: NSView) -> Bool {
            if let field = node as? NSTextField, field.isEditable, field.stringValue == "3,5" { return true }
            return node.subviews.contains(where: containsCenter)
        }
        for _ in 0..<80 {
            view.layoutSubtreeIfNeeded()
            if containsCenter(view) { break }
            try await Task.sleep(for: .milliseconds(25))
        }
        XCTAssertTrue(containsCenter(view))
        func containsPairMode(_ node: NSView) -> Bool {
            if let button = node as? NSPopUpButton, button.title == "Все сочетания X и Y" { return true }
            return node.subviews.contains(where: containsPairMode)
        }
        XCTAssertTrue(containsPairMode(view))
    }

    func testBinnedGraphBuilderPreservesRepeatedPairsWhenRestoringForm() async throws {
        _ = NSApplication.shared
        let workspace = Workspace()
        workspace.openDemo()
        let sheet = try XCTUnwrap(workspace.activeSheet)
        let key = "graph-builder-\(GraphBuilder.Kind.binned.rawValue)/\(sheet.id)"
        var input = GraphBuilder.Input()
        input.columns = [.response: ["C1", "C1", "C1"], .x: ["C1", "C999", "C1"]]
        let saved: [String: Any] = ["chosenColumns": [], "kind": GraphBuilder.Kind.binned.rawValue,
            "filter": GraphBuilder.Filter.all.rawValue,
            "input": try JSONSerialization.jsonObject(with: JSONEncoder().encode(input)), "savedIndex": 0]
        workspace.project?.dialogSettings = [key: try JSONSerialization.data(withJSONObject: saved)]
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1030, height: 710),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let view = NSHostingView(rootView: GraphBuilderDialog(workspace: workspace, sheet: sheet,
                                                               projectID: workspace.projectID, initialKind: .binned))
        window.contentView = view
        var result: GraphBuilder.Input?
        for _ in 0..<80 {
            view.layoutSubtreeIfNeeded()
            if let data = workspace.project?.dialogSettings?[key],
               let form = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let object = form["input"], let encoded = try? JSONSerialization.data(withJSONObject: object),
               let decoded = try? JSONDecoder().decode(GraphBuilder.Input.self, from: encoded),
               decoded.columns[.x] == ["C1", "C1"] { result = decoded; break }
            try await Task.sleep(for: .milliseconds(25))
        }
        let restored = try XCTUnwrap(result)
        XCTAssertEqual(restored.columns[.response], ["C1", "C1"])
        XCTAssertEqual(restored.columns[.x], ["C1", "C1"])
        let project = try SigmaProject.decode(try XCTUnwrap(workspace.project).encode())
        XCTAssertEqual(project.dialogSettings?[key], workspace.project?.dialogSettings?[key])
    }

    func testGraphBuilderRestoresDistinctSettingsForSheetsAndProjects() async throws {
        _ = NSApplication.shared
        let workspace = Workspace()
        workspace.openDemo()
        let firstSheet = try XCTUnwrap(workspace.activeSheetID)
        workspace.newWorksheet()
        let secondSheet = try XCTUnwrap(workspace.activeSheetID)
        XCTAssertNotEqual(firstSheet, secondSheet)
        let kind = GraphBuilder.Kind.interval
        func setting(_ value: Double) throws -> Data {
            var input = GraphBuilder.Input()
            input.columns[.measurements] = ["C1"]
            input.confidence = value
            return try JSONSerialization.data(withJSONObject: [
                "chosenColumns": ["C1"], "kind": kind.rawValue, "filter": GraphBuilder.Filter.all.rawValue,
                "input": JSONSerialization.jsonObject(with: JSONEncoder().encode(input)), "savedIndex": 0
            ])
        }
        let firstKey = "graph-builder-\(kind.rawValue)/\(firstSheet)"
        let secondKey = "graph-builder-\(kind.rawValue)/\(secondSheet)"
        workspace.project?.dialogSettings = [firstKey: try setting(90), secondKey: try setting(80)]
        workspace.activeSheetID = firstSheet
        workspace.selection = .sheet(firstSheet)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1030, height: 710),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let view = NSHostingView(rootView: LiveGraphBuilderProbe(workspace: workspace, kind: kind))
        window.contentView = view
        func containsValue(_ node: NSView, _ value: Double) -> Bool {
            if let field = node as? NSTextField, field.isEditable,
               Double(field.stringValue.replacingOccurrences(of: ",", with: ".")) == value { return true }
            return node.subviews.contains { containsValue($0, value) }
        }
        func waitForValue(_ value: Double) async throws {
            for _ in 0..<80 {
                view.layoutSubtreeIfNeeded()
                if containsValue(view, value) { return }
                try await Task.sleep(for: .milliseconds(25))
            }
            XCTFail("Настройка \(value) не появилась")
        }
        try await waitForValue(90)
        workspace.activeSheetID = secondSheet
        workspace.selection = .sheet(secondSheet)
        try await waitForValue(80)
        workspace.activeSheetID = firstSheet
        workspace.selection = .sheet(firstSheet)
        try await waitForValue(90)
        XCTAssertFalse(containsValue(view, 80))
        let previousProject = workspace.projectID
        workspace.dirty = false
        workspace.openDemo()
        XCTAssertNotEqual(workspace.projectID, previousProject)
        workspace.project?.dialogSettings = [firstKey: try setting(70)]
        try await waitForValue(70)
        XCTAssertFalse(containsValue(view, 90))
    }

    func testGraphBuilderClearsRemovedColumnsWhileOpen() async throws {
        for kind in [GraphBuilder.Kind.histogram, .box, .interval, .individual, .line] {
            try await checkRemovedMeasurement(in: kind)
        }
    }

    private func checkRemovedMeasurement(in kind: GraphBuilder.Kind) async throws {
        _ = NSApplication.shared
        let workspace = Workspace()
        workspace.openDemo()
        if kind == .line {
            workspace.editSheet(try XCTUnwrap(workspace.activeSheet).id, action: "Добавить категории") {
                try $0.addColumn(name: "Категория", kind: .text)
                try $0.editCell(row: 0, columnID: "C3", text: "X")
                try $0.editCell(row: 1, columnID: "C3", text: "Y")
            }
            XCTAssertNil(workspace.error)
        }
        let sheet = try XCTUnwrap(workspace.activeSheet)
        let key = "graph-builder-\(kind.rawValue)/\(sheet.id)"
        var input = GraphBuilder.Input()
        input.columns[.measurements] = ["C1"]
        input.confidence = 90
        input.statistic = .median
        input.columns[.group] = ["C2"]
        if kind == .line { input.columns[.category] = ["C3"] }
        let inputObject = try JSONSerialization.jsonObject(with: JSONEncoder().encode(input))
        let saved: [String: Any] = ["chosenColumns": ["C1"], "kind": kind.rawValue,
                                   "filter": GraphBuilder.Filter.all.rawValue, "input": inputObject, "savedIndex": 0]
        workspace.project?.dialogSettings = [key: try JSONSerialization.data(withJSONObject: saved)]
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1030, height: 710),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let view = NSHostingView(rootView: LiveGraphBuilderProbe(workspace: workspace, kind: kind))
        window.contentView = view
        view.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(300))
        workspace.editSheet(sheet.id, action: "Удалить столбец") { try $0.deleteColumn(id: "C1") }
        XCTAssertNil(workspace.error)
        var cleaned: GraphBuilder.Input?
        var chosen: [String]?
        for _ in 0..<80 {
            if let data = workspace.project?.dialogSettings?[key],
               let form = try JSONSerialization.jsonObject(with: data) as? [String: Any],
               let object = form["input"],
               let decoded = try? JSONDecoder().decode(GraphBuilder.Input.self, from: JSONSerialization.data(withJSONObject: object)),
               decoded.columns[.measurements, default: []].isEmpty,
               let columns = form["chosenColumns"] as? [String], columns.isEmpty {
                cleaned = decoded
                chosen = columns
                break
            }
            try await Task.sleep(for: .milliseconds(25))
        }
        XCTAssertNotNil(cleaned)
        XCTAssertEqual(chosen, [])
        XCTAssertEqual(cleaned?.confidence, 90, kind.rawValue)
        XCTAssertEqual(cleaned?.statistic, .median, kind.rawValue)
        XCTAssertEqual(cleaned?.columns[.group], ["C2"], kind.rawValue)
        if kind == .line { XCTAssertEqual(cleaned?.columns[.category], ["C3"]) }
        let cleanData = try XCTUnwrap(workspace.project?.dialogSettings?[key])
        workspace.editSheet(sheet.id, action: "Добавить столбец") { try $0.addColumn(name: "Новый", kind: .numeric) }
        XCTAssertNil(workspace.error)
        XCTAssertTrue(try XCTUnwrap(workspace.activeSheet).columns.contains { $0.id == "C1" })
        try await Task.sleep(for: .milliseconds(150))
        XCTAssertEqual(workspace.project?.dialogSettings?[key], cleanData)
    }

    func testGraphBuilderClearsOnlyIncompatibleColumnsWhenTypeChanges() async throws {
        _ = NSApplication.shared
        let workspace = Workspace()
        workspace.openDemo()
        let sheet = try XCTUnwrap(workspace.activeSheet)
        let key = "graph-builder-Гистограмма/\(sheet.id)"
        var input = GraphBuilder.Input()
        input.columns[.measurements] = ["C1"]
        input.columns[.group] = ["C2"]
        input.confidence = 90
        let saved: [String: Any] = ["chosenColumns": ["C1", "C2"], "kind": GraphBuilder.Kind.histogram.rawValue,
            "filter": GraphBuilder.Filter.all.rawValue,
            "input": try JSONSerialization.jsonObject(with: JSONEncoder().encode(input)), "savedIndex": 0]
        workspace.project?.dialogSettings = [key: try JSONSerialization.data(withJSONObject: saved)]
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1030, height: 710),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let view = NSHostingView(rootView: LiveGraphBuilderProbe(workspace: workspace))
        window.contentView = view
        view.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(300))
        workspace.editSheet(sheet.id, action: "Заменить тип") { sheet in
            let replacement = Column(id: "C1", name: "Строки", kind: .text,
                                     values: Array(repeating: .text("a"), count: sheet.rowCount))
            try sheet.storeAnalysisColumns([replacement], replacing: ["C1"])
        }
        XCTAssertNil(workspace.error)
        var cleaned: GraphBuilder.Input?
        for _ in 0..<80 {
            if let data = workspace.project?.dialogSettings?[key],
               let form = try JSONSerialization.jsonObject(with: data) as? [String: Any],
               let object = form["input"],
               let value = try? JSONDecoder().decode(GraphBuilder.Input.self, from: JSONSerialization.data(withJSONObject: object)),
               value.columns[.measurements, default: []].isEmpty {
                cleaned = value
                break
            }
            try await Task.sleep(for: .milliseconds(25))
        }
        XCTAssertEqual(cleaned?.columns[.group], ["C2"])
        XCTAssertEqual(cleaned?.confidence, 90)
    }

    func testScatterBuilderSymbolSettingsSurviveRestoreAndProjectReopen() async throws {
        _ = NSApplication.shared
        let workspace = Workspace()
        workspace.openDemo()
        let sheet = try XCTUnwrap(workspace.activeSheet)
        var input = GraphBuilder.Input()
        input.symbolTypes = "2 3"
        input.symbolColors = "25 74"
        input.symbolSizes = "1 2"
        let encodedInput = try JSONSerialization.jsonObject(with: JSONEncoder().encode(input))
        let key = "graph-builder-\(GraphBuilder.Kind.scatter.rawValue)/\(sheet.id)"
        let saved: [String: Any] = ["kind": GraphBuilder.Kind.scatter.rawValue, "input": encodedInput,
                                    "chosenColumns": ["C999"], "filter": GraphBuilder.Filter.all.rawValue, "savedIndex": 0]
        workspace.project?.dialogSettings = [key: try JSONSerialization.data(withJSONObject: saved)]
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1030, height: 710),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let view = NSHostingView(rootView: GraphBuilderDialog(workspace: workspace, sheet: sheet,
                                                               projectID: workspace.projectID, initialKind: .scatter))
        window.contentView = view
        var restored: [String: Any]?
        for _ in 0..<80 {
            view.layoutSubtreeIfNeeded()
            if let data = workspace.project?.dialogSettings?[key],
               let form = try JSONSerialization.jsonObject(with: data) as? [String: Any],
               (form["chosenColumns"] as? [String])?.isEmpty == true {
                restored = form
                break
            }
            try await Task.sleep(for: .milliseconds(25))
        }
        let settings = try XCTUnwrap(restored?["input"] as? [String: Any])
        XCTAssertEqual(settings["symbolTypes"] as? String, "2 3")
        XCTAssertEqual(settings["symbolColors"] as? String, "25 74")
        XCTAssertEqual(settings["symbolSizes"] as? String, "1 2")
        let project = try SigmaProject.decode(XCTUnwrap(workspace.project).encode())
        let reopenedData = try XCTUnwrap(project.dialogSettings?[key])
        let reopened = try XCTUnwrap(JSONSerialization.jsonObject(with: reopenedData) as? [String: Any])
        XCTAssertEqual((reopened["input"] as? [String: Any])?["symbolColors"] as? String, "25 74")
    }

    func testDirectGraphDialogKeepsItsRequestedKind() async throws {
        _ = NSApplication.shared
        let workspace = Workspace()
        workspace.openDemo()
        let sheet = try XCTUnwrap(workspace.activeSheet)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1030, height: 710),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let view = NSHostingView(rootView: GraphBuilderDialog(workspace: workspace, sheet: sheet,
                                                               projectID: workspace.projectID, initialKind: .histogram))
        window.contentView = view
        view.layoutSubtreeIfNeeded()
        let key = "graph-builder-Гистограмма/\(sheet.id)"
        for _ in 0..<80 {
            if workspace.project?.dialogSettings?[key] != nil { break }
            try await Task.sleep(for: .milliseconds(25))
        }
        let data = try XCTUnwrap(workspace.project?.dialogSettings?[key])
        let saved = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(saved["kind"] as? String, GraphBuilder.Kind.histogram.rawValue)

        let scatterWindow = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1030, height: 710),
                                     styleMask: [.titled], backing: .buffered, defer: false)
        scatterWindow.isReleasedWhenClosed = false
        defer { scatterWindow.close() }
        scatterWindow.contentView = NSHostingView(rootView: GraphBuilderDialog(workspace: workspace, sheet: sheet,
                                                                                projectID: workspace.projectID, initialKind: .scatter))
        scatterWindow.contentView?.layoutSubtreeIfNeeded()
        let scatterKey = "graph-builder-\(GraphBuilder.Kind.scatter.rawValue)/\(sheet.id)"
        for _ in 0..<80 {
            if workspace.project?.dialogSettings?[scatterKey] != nil { break }
            try await Task.sleep(for: .milliseconds(25))
        }
        let scatterData = try XCTUnwrap(workspace.project?.dialogSettings?[scatterKey])
        let scatter = try XCTUnwrap(JSONSerialization.jsonObject(with: scatterData) as? [String: Any])
        XCTAssertEqual(scatter["kind"] as? String, GraphBuilder.Kind.scatter.rawValue)
        XCTAssertEqual(workspace.project?.dialogSettings?[key], data)

        window.close()
        var project = try XCTUnwrap(workspace.project)
        var wrong = scatter
        var wrongInput = try XCTUnwrap(wrong["input"] as? [String: Any])
        wrongInput["fittedLine"] = true
        wrong["input"] = wrongInput
        project.dialogSettings?[key] = try JSONSerialization.data(withJSONObject: wrong)
        workspace.project = project
        let restoredWindow = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1030, height: 710),
                                      styleMask: [.titled], backing: .buffered, defer: false)
        restoredWindow.isReleasedWhenClosed = false
        defer { restoredWindow.close() }
        restoredWindow.contentView = NSHostingView(rootView: GraphBuilderDialog(workspace: workspace, sheet: sheet,
                                                                                 projectID: workspace.projectID, initialKind: .histogram))
        restoredWindow.contentView?.layoutSubtreeIfNeeded()
        var restored: [String: Any]?
        for _ in 0..<80 {
            if let value = workspace.project?.dialogSettings?[key],
               let decoded = try JSONSerialization.jsonObject(with: value) as? [String: Any],
               decoded["kind"] as? String == GraphBuilder.Kind.histogram.rawValue {
                restored = decoded
                break
            }
            try await Task.sleep(for: .milliseconds(25))
        }
        XCTAssertEqual(restored?["kind"] as? String, GraphBuilder.Kind.histogram.rawValue)
        let restoredInput = try XCTUnwrap(restored?["input"] as? [String: Any])
        XCTAssertEqual(restoredInput["fittedLine"] as? Bool, false)
    }

    func testNativePlotsRemainVisibleAfterTable() async throws {
        _ = NSApplication.shared
        let workspace = Workspace()
        workspace.openDemo()
        workspace.project?.workbook.sheets[0].columns.append(
            Column(id: "C3", name: "Index", kind: .numeric, values: (1...24).map { Cell.number(Double($0)) })
        )
        let book = try XCTUnwrap(workspace.project?.workbook)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1200, height: 750),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let view = NSHostingView(rootView: WorkspaceView(workspace: workspace))
        window.contentView = view
        func outputHeight(_ node: NSView) -> CGFloat? {
            if let split = node as? NSSplitView, !split.isVertical, split.arrangedSubviews.count == 2 {
                return split.arrangedSubviews.first?.frame.height
            }
            return node.subviews.compactMap(outputHeight).first
        }
        for command in ["DESCRIBE C1.", "HIST C1.", "BOXPLOT C1.", "PLOT C1*C3."] {
            let result = try SessionCommands.execute(command, workbook: book, sheetID: 0)
            workspace.addResult(try XCTUnwrap(result.reports.first))
            let minimum: CGFloat = command == "DESCRIBE C1." ? 150 : 450
            for _ in 0..<40 {
                try await Task.sleep(for: .milliseconds(25))
                view.layoutSubtreeIfNeeded()
                if let height = outputHeight(view), height >= minimum { break }
            }
            XCTAssertGreaterThanOrEqual(try XCTUnwrap(outputHeight(view)), minimum, command)
        }
        XCTAssertEqual(workspace.project?.workbook, book)
    }

    func testNavigatorVisibilityChangesDisplayedSplitView() async throws {
        _ = NSApplication.shared
        let workspace = Workspace()
        workspace.openDemo()
        workspace.analysisVisible = false
        let original = try XCTUnwrap(workspace.project)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1200, height: 750),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let view = NSHostingView(rootView: WorkspaceView(workspace: workspace))
        window.contentView = view
        func splits(_ view: NSView) -> [NSSplitView] {
            ((view as? NSSplitView).map { [$0] } ?? []) + view.subviews.flatMap(splits)
        }
        func waitForSplit(_ matches: (Int) -> Bool) async throws -> Int {
            var last: Int?
            for _ in 0..<80 {
                view.layoutSubtreeIfNeeded()
                last = splits(view).first(where: \.isVertical)?.subviews.count
                if let last, matches(last) { return last }
                try await Task.sleep(for: .milliseconds(25))
            }
            return try XCTUnwrap(last, "Панель не появилась в скрытом окне")
        }
        let shown = try await waitForSplit { $0 > 1 }
        XCTAssertGreaterThan(shown, 1)
        let selection = workspace.selection
        workspace.navigatorVisible = false
        let hidden = try await waitForSplit { $0 < shown }
        XCTAssertGreaterThan(shown, hidden)
        workspace.navigatorVisible = true
        let restored = try await waitForSplit { $0 == shown }
        XCTAssertEqual(restored, shown)
        XCTAssertEqual(workspace.project, original)
        XCTAssertEqual(workspace.selection, selection)
    }

    func testDescriptionFieldsSubmitCurrentTextAndCancelLeavesOriginalIntact() throws {
        _ = NSApplication.shared
        let sheet = Worksheet(id: 0, name: "Лист", rowCount: 0, columns: [])
        var book = Workbook(name: "Проект", sheets: [sheet])

        func edit(_ form: DescriptionForm, author: String, date: String, comment: String, cancel: Bool = false) throws {
            let host = NSHostingView(rootView: form)
            let window = NSWindow(contentRect: NSRect(x: -5000, y: -5000, width: 460, height: 360),
                                  styleMask: .borderless, backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = host
            window.alphaValue = 0
            window.orderBack(nil)
            defer { window.orderOut(nil) }
            func settle() {
                host.layoutSubtreeIfNeeded()
                RunLoop.main.run(until: Date().addingTimeInterval(0.09))
            }
            func views(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(views) }
            settle()
            let controls = views(host)
            let fields = controls.compactMap { $0 as? NSTextField }.filter { $0.isEditable }
            XCTAssertEqual(fields.count, 2)
            let editor = try XCTUnwrap(controls.compactMap { $0 as? NSTextView }.first { !$0.isFieldEditor && $0.isEditable })
            for (field, value) in zip(fields, [author, date]) {
                XCTAssertTrue(window.makeFirstResponder(field))
                let input = try XCTUnwrap(field.currentEditor() as? NSTextView)
                input.selectAll(nil)
                input.insertText(value, replacementRange: input.selectedRange())
                settle()
            }
            XCTAssertTrue(window.makeFirstResponder(editor))
            editor.selectAll(nil)
            editor.insertText(comment, replacementRange: editor.selectedRange())
            settle()
            let key = cancel ? "\u{1b}" : "\r"
            let event = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
                timestamp: 0, windowNumber: window.windowNumber, context: nil, characters: key,
                charactersIgnoringModifiers: key, isARepeat: false, keyCode: cancel ? 53 : 36))
            XCTAssertTrue(host.performKeyEquivalent(with: event))
            settle()
        }

        try edit(.project(book, projectURL: nil) { book.projectDescription = $0 },
                 author: "pq", date: "20.12.2026", comment: "Первая\nВторая")
        try edit(.worksheet(sheet, projectURL: nil) { book.sheets[0].sheetDescription = $0 },
                 author: "aq", date: "2026-12-18", comment: "test")
        try edit(.project(book, projectURL: nil) { _ in XCTFail("Отмена вызвала сохранение") },
                 author: "cancel", date: "", comment: "", cancel: true)
        let saved = try SigmaProject.decode(SigmaProject(workbook: book).encode()).workbook
        let project = try XCTUnwrap(saved.projectDescription)
        let worksheet = try XCTUnwrap(saved.sheets.first?.sheetDescription)
        XCTAssertEqual([project.creator, project.date, project.comments], ["pq", "20.12.2026", "Первая\nВторая"])
        XCTAssertEqual([worksheet.creator, worksheet.date, worksheet.comments], ["aq", "2026-12-18", "test"])
    }

    func testReplacingProjectDismissesItsDescription() {
        let workspace = Workspace()
        workspace.newProject()
        workspace.showsProjectDescription = true
        let previous = workspace.projectID
        workspace.newProject()
        XCTAssertNotEqual(previous, workspace.projectID)
        XCTAssertFalse(workspace.showsProjectDescription)
    }

    func testDescriptionsUseTheCurrentProjectFolder() {
        let sheet = Worksheet(id: 0, name: "Замеры", rowCount: 0, columns: [])
        let book = Workbook(name: "Проект с замерами", sheets: [sheet])
        let url = URL(fileURLWithPath: "/проверка/Проекты/Проект с замерами.sigmatab")
        let worksheet = DescriptionForm.worksheet(sheet, projectURL: url) { _ in }
        let project = DescriptionForm.project(book, projectURL: url) { _ in }
        XCTAssertEqual(worksheet.title, "Описание · Замеры")
        XCTAssertEqual(project.title, "Описание проекта · Проект с замерами")
        XCTAssertEqual(worksheet.projectLocation, "/проверка/Проекты")
        XCTAssertEqual(project.projectLocation, worksheet.projectLocation)
        XCTAssertEqual(DescriptionForm.worksheet(sheet, projectURL: nil) { _ in }.projectLocation, "Проект ещё не сохранён")
        XCTAssertEqual(DescriptionForm.project(book, projectURL: nil) { _ in }.projectLocation, "Проект ещё не сохранён")
    }

    func testWorksheetDescriptionSurvivesSavingAndCanBeUndone() throws {
        _ = NSApplication.shared
        let workspace = Workspace()
        workspace.openDemo()
        let sheet = try XCTUnwrap(workspace.activeSheet)
        var description = Worksheet.Description()
        description.creator = "Автор"
        description.date = "07.12.2026"
        description.comments = "Первая строка\nВторая строка"
        workspace.editSheet(sheet.id, action: "Описание листа") { $0.sheetDescription = description }
        let saved = try SigmaProject.decode(XCTUnwrap(workspace.project).encode())
        XCTAssertEqual(saved.workbook.sheets.first?.sheetDescription, description)
        XCTAssertEqual(saved.workbook.sheets.first?.columns, sheet.columns)
        workspace.undo()
        XCTAssertEqual(workspace.activeSheet?.sheetDescription, sheet.sheetDescription)
    }

    func testNewWorksheetCreatesDistinctSheetsAndSupportsUndo() throws {
        _ = NSApplication.shared
        let workspace = Workspace()
        workspace.newProject()
        workspace.newWorksheet()
        XCTAssertEqual(workspace.project?.workbook.sheets.map(\.name), ["Лист 1", "Лист 2"])
        XCTAssertEqual(workspace.activeSheet?.name, "Лист 2")
        workspace.undo()
        XCTAssertEqual(workspace.project?.workbook.sheets.map(\.name), ["Лист 1"])
        XCTAssertEqual(workspace.activeSheet?.name, "Лист 1")
        workspace.redo()
        workspace.newWorksheet()
        XCTAssertEqual(workspace.project?.workbook.sheets.map(\.name), ["Лист 1", "Лист 2", "Лист 3"])
        XCTAssertEqual(workspace.activeSheet?.name, "Лист 3")
    }

    func testWorksheetCommandChangesFocusWithoutRewritingTheBook() async throws {
        _ = NSApplication.shared
        let workspace = Workspace()
        workspace.newProject()
        let first = try XCTUnwrap(workspace.activeSheetID)
        workspace.newWorksheet()
        XCTAssertNotEqual(workspace.activeSheetID, first)
        let original = try XCTUnwrap(workspace.project?.workbook)
        workspace.runSession(#"WORKSHEET "Лист 1"."#)
        for _ in 0..<200 {
            if workspace.sessionTask == nil { break }
            try await Task.sleep(for: .milliseconds(25))
        }
        XCTAssertNil(workspace.sessionTask)
        XCTAssertNil(workspace.sessionIssue)
        XCTAssertEqual(workspace.activeSheetID, first)
        XCTAssertEqual(workspace.selection, .sheet(first))
        XCTAssertEqual(workspace.project?.workbook, original)
    }

    func testSessionHelpOnlyRequestsWindowForNewHelpCommands() async throws {
        _ = NSApplication.shared
        let workspace = Workspace()
        workspace.newProject()
        func run(_ text: String) async throws {
            workspace.runSession(text)
            for _ in 0..<200 {
                if workspace.sessionTask == nil { break }
                try await Task.sleep(for: .milliseconds(25))
            }
            XCTAssertNil(workspace.sessionTask)
            XCTAssertNil(workspace.sessionIssue)
        }
        try await run("help.")
        let first = try XCTUnwrap(workspace.sessionHelpRequest)
        XCTAssertEqual(first, workspace.project?.sessionHistory.last?.id)
        try await run("NOTE HELP.")
        XCTAssertEqual(workspace.sessionHelpRequest, first)
        try await run("HELP.")
        XCTAssertNotEqual(workspace.sessionHelpRequest, first)
        XCTAssertEqual(workspace.sessionHelpRequest, workspace.project?.sessionHistory.last?.id)
    }

    func testTaguchiPlanAndReportUndoAndRedoTogether() throws {
        _ = NSApplication.shared
        let profile = try XCTUnwrap(TaguchiDesign.catalogue.first)
        let factors = profile.levels.enumerated().map { index, count in
            TaguchiDesign.Factor(TaguchiDesign.factorLabel(index), levels: (1...count).map { .number(Double($0)) })
        }
        let plan = try TaguchiDesign.make(.init(profile: profile, factors: factors))
        for blank in [true, false] {
            let workspace = Workspace()
            if blank { workspace.newProject() } else { workspace.openDemo() }
            let original = try XCTUnwrap(workspace.activeSheet)
            try TaguchiDesignDialog(workspace: workspace).store(plan)
            let sheet = try XCTUnwrap(workspace.activeSheet)
            let run = try XCTUnwrap(workspace.project?.runs.last)
            XCTAssertEqual(sheet.id == original.id, blank)
            XCTAssertEqual(run.worksheetID, sheet.id)
            XCTAssertEqual(workspace.selection, .result(run.id))
            workspace.undo()
            XCTAssertEqual(workspace.project?.workbook.sheets, [original])
            XCTAssertEqual(workspace.project?.runs.count, 0)
            workspace.redo()
            XCTAssertEqual(workspace.activeSheet, sheet)
            XCTAssertEqual(workspace.project?.runs.map(\.id), [run.id])
            XCTAssertEqual(workspace.project?.isOutdated(run), false)
        }
    }

    func testDesignReplacementClearsBrushAndPreservesUndoRedo() async throws {
        _ = NSApplication.shared
        let workspace = Workspace()
        workspace.newProject()
        let original = try XCTUnwrap(workspace.activeSheet)
        workspace.brushRows([1, 3], of: original, add: false)
        XCTAssertEqual(workspace.brushedRows(for: original), [1, 3])
        workspace.runSession("FDESIGN 2 2;\nDESIGN;\nBRIEF 3.")
        for _ in 0..<200 {
            if workspace.sessionTask == nil { break }
            try await Task.sleep(for: .milliseconds(25))
        }
        XCTAssertNil(workspace.sessionTask)
        XCTAssertNil(workspace.sessionIssue)
        let design = try XCTUnwrap(workspace.activeSheet)
        XCTAssertEqual(design.id, original.id)
        XCTAssertNotEqual(design.dataRevision, original.dataRevision)
        XCTAssertTrue(workspace.brushedRows(for: design).isEmpty)
        workspace.undo()
        XCTAssertEqual(workspace.activeSheet, original)
        workspace.redo()
        XCTAssertEqual(workspace.activeSheet, design)
        XCTAssertTrue(workspace.brushedRows(for: design).isEmpty)
    }

    func testODBCBlankImportClearsBrushButAppendingPreservesIt() throws {
        _ = NSApplication.shared
        let workspace = Workspace()
        workspace.newProject()
        let original = try XCTUnwrap(workspace.activeSheet)
        let input = Column(id: "C1", name: "Imported", kind: .numeric, values: [.number(42), .number(84)])
        func importColumns(_ columns: [Column]) {
            workspace.changeWorkbook("ODBC", keepSourceResult: true) { workbook in
                var sheet = try XCTUnwrap(workbook.sheets.first { $0.id == original.id })
                try ODBCImport.append(columns, to: &sheet)
                try workbook.replaceSheet(sheet, preservingRevisionWhenAppending: true, preservingRevisionWhenPadding: true)
                return sheet.id
            }
        }
        workspace.brushRows([1], of: original, add: false)
        importColumns([])
        XCTAssertEqual(workspace.brushedRows(for: original), [1])
        importColumns([input])
        let imported = try XCTUnwrap(workspace.activeSheet)
        XCTAssertNotEqual(imported.dataRevision, original.dataRevision)
        XCTAssertTrue(workspace.brushedRows(for: imported).isEmpty)
        workspace.undo()
        XCTAssertEqual(workspace.activeSheet, original)
        workspace.redo()
        XCTAssertEqual(workspace.activeSheet, imported)
        workspace.brushRows([1], of: imported, add: false)
        importColumns([input])
        let appended = try XCTUnwrap(workspace.activeSheet)
        XCTAssertEqual(appended.dataRevision, imported.dataRevision)
        XCTAssertEqual(workspace.brushedRows(for: appended), [1])
    }

    func testNewWorksheetStartsProjectWhenNoneIsOpen() {
        _ = NSApplication.shared
        let workspace = Workspace()
        workspace.newWorksheet()
        XCTAssertEqual(workspace.project?.workbook.sheets.map(\.name), ["Лист 1"])
        XCTAssertEqual(workspace.activeSheet?.name, "Лист 1")
    }

    func testNewWorksheetDoesNothingWhileLoading() {
        _ = NSApplication.shared
        let workspace = Workspace()
        workspace.newProject()
        workspace.loading = true
        workspace.newWorksheet()
        XCTAssertEqual(workspace.project?.workbook.sheets.map(\.name), ["Лист 1"])
        XCTAssertFalse(workspace.dirty)
    }

    func testNewWorksheetKeepsExistingDataAndReports() throws {
        _ = NSApplication.shared
        let workspace = Workspace()
        workspace.openDemo()
        let original = try XCTUnwrap(workspace.activeSheet)
        workspace.addReport()
        let reports = try XCTUnwrap(workspace.project?.reports)
        XCTAssertEqual(reports.count, 1)
        workspace.newWorksheet()
        XCTAssertEqual(workspace.project?.workbook.sheets.first, original)
        XCTAssertEqual(workspace.project?.reports, reports)
        XCTAssertEqual(workspace.activeSheet?.name, "Лист 1")
        XCTAssertTrue(workspace.dirty)
        let project = try XCTUnwrap(workspace.project)
        let restored = try SigmaProject.decode(project.encode())
        XCTAssertEqual(restored.workbook, project.workbook)
        XCTAssertEqual(restored.reports, reports)
    }

    func testNewWorksheetAvoidsNamesThatDifferOnlyInCase() throws {
        _ = NSApplication.shared
        let workspace = Workspace()
        workspace.newProject()
        let id = try XCTUnwrap(workspace.activeSheet?.id)
        workspace.changeWorkbook("Переименовать лист") { workbook in
            try workbook.renameSheet(id: id, name: "лист 1")
            return id
        }
        workspace.newWorksheet()
        XCTAssertEqual(workspace.project?.workbook.sheets.map(\.name), ["лист 1", "Лист 2"])
    }

    func testNewWorksheetReopensFromProjectFile() async throws {
        _ = NSApplication.shared
        let original = Workspace()
        original.openDemo()
        original.addReport()
        original.newWorksheet()
        let project = try XCTUnwrap(original.project)
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("Project.sigmatab")
        try project.encode().write(to: url, options: .atomic)

        let reopened = Workspace()
        reopened.open(url, from: .project)
        for _ in 0..<120 {
            if !reopened.loading { break }
            try await Task.sleep(for: .milliseconds(25))
        }
        XCTAssertFalse(reopened.loading)
        XCTAssertNil(reopened.error)
        XCTAssertEqual(reopened.project?.workbook, project.workbook)
        XCTAssertEqual(reopened.project?.reports, project.reports)
    }

    func testToolbarSaveKeepsTheOriginalFileWhenProjectChangesDuringEncoding() async throws {
        _ = NSApplication.shared
        let workspace = Workspace()
        workspace.openDemo()
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".sigmatab")
        defer { try? FileManager.default.removeItem(at: url) }
        let original = try XCTUnwrap(workspace.project).encode()
        try original.write(to: url, options: .withoutOverwriting)
        func waitUntilIdle() async throws {
            for _ in 0..<120 {
                if !workspace.loading { return }
                try await Task.sleep(for: .milliseconds(25))
            }
            XCTFail("Project operation did not complete")
        }
        workspace.open(url)
        try await waitUntilIdle()
        guard workspace.projectURL == url else { return XCTFail("Missing save destination") }
        let router = WorkspaceToolbarRouter(workspace: workspace, openWindow: EnvironmentValues().openWindow)
        workspace.newWorksheet()
        router.run(.command(.save))
        guard workspace.loading else { return XCTFail("Save blocked the UI until completion") }
        XCTAssertFalse(router.canRun(.command(.save)))
        XCTAssertFalse(workspace.mayReplaceProject())
        workspace.project?.reports.append(.init(title: "Newer report"))
        try await waitUntilIdle()
        XCTAssertNotNil(workspace.error)
        XCTAssertTrue(workspace.dirty)
        XCTAssertEqual(try Data(contentsOf: url), original)

        workspace.error = nil
        router.run(.command(.save))
        try await waitUntilIdle()
        XCTAssertNil(workspace.error)
        XCTAssertFalse(workspace.dirty)
        XCTAssertEqual(try WorkbookReading.openProject(url), workspace.project)
    }

    func testSavePersistsNewWorksheetAndReport() async throws {
        _ = NSApplication.shared
        let seed = Workspace()
        seed.openDemo()
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("Project.sigmatab")
        try XCTUnwrap(seed.project).encode().write(to: url, options: .atomic)

        let workspace = Workspace()
        workspace.open(url)
        for _ in 0..<120 {
            if !workspace.loading { break }
            try await Task.sleep(for: .milliseconds(25))
        }
        XCTAssertFalse(workspace.loading)
        XCTAssertNil(workspace.error)
        guard workspace.projectURL == url else {
            XCTFail("Проект не открылся для сохранения в исходный файл")
            return
        }
        let originalSheet = try XCTUnwrap(workspace.activeSheet)
        workspace.newWorksheet()
        workspace.addReport()
        let saved = try XCTUnwrap(workspace.project)
        XCTAssertTrue(workspace.dirty)
        XCTAssertTrue(workspace.save())
        XCTAssertFalse(workspace.dirty)
        XCTAssertEqual(saved.workbook.sheets.first, originalSheet)
        XCTAssertEqual(saved.workbook.sheets.count, 2)
        XCTAssertEqual(saved.reports.count, 1)

        let reopened = Workspace()
        reopened.open(url, from: .project)
        for _ in 0..<120 {
            if !reopened.loading { break }
            try await Task.sleep(for: .milliseconds(25))
        }
        XCTAssertFalse(reopened.loading)
        XCTAssertNil(reopened.error)
        XCTAssertEqual(reopened.project?.workbook, saved.workbook)
        XCTAssertEqual(reopened.project?.reports, saved.reports)
    }

    func testBrushedToolbarFollowsSelectionAndWraps() {
        let rows = IndexSet([1, 4, 9])
        let next = WorkspaceToolbarCommand.nextBrushed
        let previous = WorkspaceToolbarCommand.previousBrushed
        XCTAssertNil(next.brushedRow(in: [], selection: []))
        XCTAssertEqual(next.brushedRow(in: rows, selection: []), 0)
        XCTAssertEqual(previous.brushedRow(in: rows, selection: []), 8)
        XCTAssertEqual(next.brushedRow(in: rows, selection: [0]), 3)
        XCTAssertEqual(previous.brushedRow(in: rows, selection: [8]), 3)
        XCTAssertEqual(next.brushedRow(in: rows, selection: [0, 3]), 8)
        XCTAssertEqual(previous.brushedRow(in: rows, selection: [3, 8]), 0)
        XCTAssertEqual(next.brushedRow(in: rows, selection: [8]), 0)
        XCTAssertEqual(previous.brushedRow(in: rows, selection: [0]), 8)
    }

    func testSessionToolbarRoutePreservesSelectedResultHistoryAndSheet() throws {
        _ = NSApplication.shared
        let workspace = Workspace()
        let router = WorkspaceToolbarRouter(workspace: workspace, openWindow: EnvironmentValues().openWindow)
        XCTAssertFalse(router.canRun(.command(.session)))
        workspace.openDemo()
        let sheet = try XCTUnwrap(workspace.activeSheet)
        let workbook = try XCTUnwrap(workspace.project?.workbook)
        let session = try SessionCommands.execute("DESCRIBE C1.\nPRINT C1.", workbook: workbook, sheetID: sheet.id)
        XCTAssertNil(session.issue)
        XCTAssertEqual(session.reports.count, 2)
        XCTAssertFalse(session.history.isEmpty)
        for run in session.reports { workspace.addResult(run) }
        let first = try XCTUnwrap(session.reports.first)
        workspace.selection = .result(first.id)
        workspace.project?.sessionHistory = session.history
        let original = try XCTUnwrap(workspace.project)
        XCTAssertFalse(workspace.sessionVisible)
        for visible in [true, false] {
            router.run(.command(.session))
            XCTAssertEqual(workspace.sessionVisible, visible)
            XCTAssertEqual(workspace.selection, .result(first.id))
            XCTAssertEqual(workspace.activeOutput?.id, first.id)
            XCTAssertEqual(workspace.activeSheet, sheet)
            XCTAssertEqual(workspace.project?.sessionHistory, session.history)
            XCTAssertEqual(workspace.project, original)
        }
    }

    func testStandardToolbarCommandsAndWorksheetClear() {
        let commands = ["open", "save", "printProject", "cut", "copy", "paste", "undo", "redo",
                        "reopen", "find", "findNext", "stopSession", "help", "analysis", "session"]
        XCTAssertEqual(WorkspaceToolbar.standard.actions.map(\.id), commands.map { "command:" + $0 })
        let worksheet = WorkspaceToolbar.worksheet.actions.map(\.id)
        XCTAssertTrue(worksheet.contains("command:clearCells"))
        XCTAssertTrue(worksheet.contains("command:insertCells"))
        XCTAssertTrue(worksheet.contains("command:insertColumn"))
        XCTAssertTrue(worksheet.contains("command:moveColumns"))
        XCTAssertEqual(worksheet.first, "dialog:assign-column-formula")
        XCTAssertTrue(worksheet.contains("dialog:calculator"))
        let saved = WorkspaceToolbarItems(commandIDs: ["command:save", "command:session"])
        XCTAssertEqual(saved.actions.map(\.id), saved.commandIDs)
    }

    func testWorkspaceToolbarsShowAndHideIndependently() {
        XCTAssertEqual(WorkspaceToolbar.allCases.count, 13)
        var visibility = WorkspaceToolbar.defaultVisibility
        XCTAssertEqual(WorkspaceToolbar.allCases.filter { $0.isVisible(in: visibility) }, [.standard, .worksheet])
        WorkspaceToolbar.factorial.setVisible(true, in: &visibility)
        WorkspaceToolbar.standard.setVisible(false, in: &visibility)
        XCTAssertEqual(WorkspaceToolbar.allCases.filter { $0.isVisible(in: visibility) }, [.worksheet, .factorial])
        WorkspaceToolbar.factorial.setVisible(true, in: &visibility)
        XCTAssertTrue(WorkspaceToolbar.factorial.isVisible(in: visibility))
        XCTAssertTrue(WorkspaceToolbar.analysisPanels.allSatisfy { !$0.actions.isEmpty })
    }

    func testAssistantToolbarOpensGuidesAndKeepsPreviousCustomActions() throws {
        var layout = WorkspaceToolbarLayout()
        let guides = ["msa", "capability", "graphical-analysis", "hypothesis-tests", "regression",
                      "doe-plan", "doe-analysis", "capability-comparison", "control-comparison", "monitoring-charts"]
        XCTAssertEqual(layout.items(for: .assistant).actions.map(\.id), guides.map { "dialog:assistant-" + $0 })

        let saved = ["dialog:graph-builder", "analysis:one", "dialog:quick-designs"]
        layout.overrides[WorkspaceToolbar.assistant.rawValue] = WorkspaceToolbarItems(commandIDs: saved)
        layout.shortcuts[saved[2]] = "q" // Legacy layout from before system shortcuts were excluded.
        let restored = WorkspaceToolbarLayout.load(try JSONEncoder().encode(layout))
        XCTAssertEqual(restored.items(for: .assistant).actions.map(\.id), saved)
        XCTAssertEqual(restored.shortcuts[saved[2]], "q")
    }

    func testModelToolbarDialogsStayInTheirModelFamily() {
        let layout = WorkspaceToolbarLayout()
        XCTAssertEqual(layout.items(for: .mixedEffects).actions.map(\.id),
                       ["analysis:mixedEffects", "dialog:compare-mixed", "dialog:predict-mixed", "dialog:factorial-plots-mixed"])
        let linear = layout.items(for: .regression).actions.map(\.id).filter { $0.hasPrefix("dialog:") }
        XCTAssertEqual(linear, ["dialog:predict-linear", "dialog:regression-factorial-plots", "dialog:RMCONTOUR-linear",
                                "dialog:MSURFACE-linear", "dialog:MOVERCONT", "dialog:MMOPT-linear"])
        for (panel, family) in [(WorkspaceToolbar.binaryRegression, "binary"),
                                (.poissonRegression, "poisson"), (.generalLinearModel, "glm")] {
            let dialogs = layout.items(for: panel).actions.map(\.id).filter { $0.hasPrefix("dialog:") }
            let comparisons = family == "glm" ? ["compare"] : []
            XCTAssertEqual(dialogs, (comparisons + ["predict", "regression-factorial-plots", "RMCONTOUR", "MSURFACE", "MOVERCONT", "MMOPT"])
                .map { "dialog:\($0)-\(family)" }, panel.title)
        }
    }

    func testDesignToolbarDefaultsIncludeModifyAndDisplay() {
        let layout = WorkspaceToolbarLayout()
        XCTAssertTrue(WorkspaceToolbar.responseSurface.actions.map(\.id).contains("dialog:MMOPT-surface"))
        for toolbar in [WorkspaceToolbar.screening, .factorial, .responseSurface, .mixture, .taguchi] {
            let ids = layout.items(for: toolbar).actions.map(\.id)
            XCTAssertEqual(Array(ids.suffix(2)), ["dialog:modify-design", "dialog:display-design"], toolbar.title)
            XCTAssertEqual(Set(ids).count, ids.count, toolbar.title)
        }
    }

    func testCustomToolbarDragAndArrowsUseVisibleOrder() throws {
        let a = "command:open", b = "command:save", c = "command:session", d = "command:analysis"
        var items = WorkspaceToolbarItems(commandIDs: [a, "legacy", b, c, d, a], showsLabels: false)
        items.move(b, by: -1)
        XCTAssertEqual(items.commandIDs, [b, "legacy", a, c, d])
        items.move(fromOffsets: [0, 2], toOffset: 4)
        XCTAssertEqual(items.actions.map(\.id), [a, d, b, c])
        items.move(fromOffsets: [3], toOffset: 0)
        items.move(c, by: 1)
        XCTAssertEqual(items.commandIDs, [a, "legacy", c, d, b])
        let saved = items
        items.move(fromOffsets: [4], toOffset: 0)
        items.move(fromOffsets: [0], toOffset: 5)
        items.move(b, by: 1)
        XCTAssertEqual(items, saved)
        XCTAssertEqual(try JSONDecoder().decode(WorkspaceToolbarItems.self, from: JSONEncoder().encode(items)), saved)
    }

    func testToolbarKeepsLegacyCommandsWithoutOverridingMacShortcuts() throws {
        let id = WorkspaceToolbar.Action.command(.open).id
        for key in ["h", "m", "q", "w"] {
            var layout = WorkspaceToolbarLayout()
            XCTAssertFalse(layout.assignShortcut(key.uppercased(), to: id))
            layout.shortcuts[id] = key
            var restored = WorkspaceToolbarLayout.load(try JSONEncoder().encode(layout))
            XCTAssertEqual(restored.shortcuts[id], key)
            XCTAssertNil(restored.activeShortcut(for: id))
            XCTAssertTrue(restored.assignShortcut("J", to: id))
            XCTAssertEqual(restored.activeShortcut(for: id), "j")
        }
    }

    func testToolbarReleasesOnlyTheUnavailableShortcutAndRejectsAmbiguousKeys() throws {
        let open = WorkspaceToolbar.Action.command(.open).id
        let save = WorkspaceToolbar.Action.command(.save).id
        var layout = WorkspaceToolbarLayout()
        layout.shortcuts = ["obsolete": "j", save: "s"]
        XCTAssertNil(layout.activeShortcut(for: "obsolete"))
        XCTAssertFalse(layout.assignShortcut("J", to: open))
        XCTAssertFalse(layout.assignShortcut("k", to: "obsolete"))
        XCTAssertTrue(layout.assignShortcut("", to: "obsolete"))
        XCTAssertTrue(layout.assignShortcut("J", to: open))
        XCTAssertEqual(layout.shortcuts, [save: "s", open: "j"])

        layout.shortcuts[save] = "j"
        var restored = WorkspaceToolbarLayout.load(try JSONEncoder().encode(layout))
        XCTAssertNil(restored.activeShortcut(for: open))
        XCTAssertNil(restored.activeShortcut(for: save))
        XCTAssertTrue(restored.assignShortcut("s", to: save))
        XCTAssertEqual(restored.activeShortcut(for: open), "j")
        XCTAssertEqual(restored.activeShortcut(for: save), "s")
    }

    func testCustomToolbarOrderAndShortcutsSurviveReloading() throws {
        let calculator = WorkspaceToolbar.Action.dialog("calculator", "Калькулятор")
        let regression = WorkspaceToolbar.Action.analysis(.regression)
        var layout = WorkspaceToolbarLayout()
        var items = WorkspaceToolbarItems(commandIDs: [regression.id, calculator.id])
        items.move(calculator.id, by: -1)
        layout.overrides[WorkspaceToolbar.factorial.rawValue] = items
        layout.customPanels = [WorkspaceToolbarGroup(name: "Измерения", items: items)]
        layout.customMenus = [WorkspaceToolbarGroup(name: "Расчёты", items: items)]
        XCTAssertTrue(layout.assignShortcut("R", to: regression.id))
        XCTAssertFalse(layout.assignShortcut("r", to: calculator.id))
        XCTAssertFalse(layout.assignShortcut("яя", to: calculator.id))

        var restored = WorkspaceToolbarLayout.load(try JSONEncoder().encode(layout))
        XCTAssertEqual(restored.items(for: .factorial).actions.map(\.id), [calculator.id, regression.id])
        XCTAssertEqual(restored.customPanels, layout.customPanels)
        XCTAssertEqual(restored.customMenus, layout.customMenus)
        XCTAssertEqual(restored.shortcuts[regression.id], "r")
        XCTAssertTrue(restored.assignShortcut("", to: regression.id))
        XCTAssertNil(restored.shortcuts[regression.id])
        restored.overrides.removeValue(forKey: WorkspaceToolbar.factorial.rawValue)
        XCTAssertEqual(restored.items(for: .factorial).actions, WorkspaceToolbar.factorial.actions)
        XCTAssertEqual(WorkspaceToolbarLayout.load(Data("invalid".utf8)), WorkspaceToolbarLayout())
    }

    func testZoomManualEntryValidatesTheCurrentText() {
        for value in 50...400 {
            XCTAssertEqual(WorkspaceZoomDialog.parsedPercent(String(value)), value)
            XCTAssertEqual(WorkspaceZoomDialog.parsedPercent(" \(value) % "), value)
        }
        for input in ["", " ", "%", "49", "401%", "-75", "100.5", "75,0", "1 25", "125%%", "125abc",
                      "10\n0", String(repeating: "9", count: 50)] {
            XCTAssertNil(WorkspaceZoomDialog.parsedPercent(input), input)
        }
    }

    func testZoomReturnAppliesLatestValidEntryAfterInvalidText() throws {
        _ = NSApplication.shared
        var accepted = [Int]()
        let host = NSHostingView(rootView: WorkspaceZoomDialog(percent: 100) { accepted.append($0) })
        let window = NSWindow(contentRect: NSRect(x: -5000, y: -5000, width: 400, height: 300),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        window.alphaValue = 0
        window.orderBack(nil)
        defer { window.orderOut(nil) }
        func settle() {
            host.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.08))
        }
        func findField(_ view: NSView) -> NSTextField? {
            if let field = view as? NSTextField, field.isEditable { return field }
            return view.subviews.lazy.compactMap(findField).first
        }
        settle()
        let field = try XCTUnwrap(findField(host))
        let enter = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
            timestamp: 0, windowNumber: window.windowNumber, context: nil, characters: "\r",
            charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36))
        for text in ["125", "401", "abc", "", "50", "400", "75 %", "136"] {
            field.stringValue = text
            NotificationCenter.default.post(name: NSControl.textDidChangeNotification, object: field)
            settle()
        }
        _ = host.performKeyEquivalent(with: enter)
        settle()
        XCTAssertEqual(accepted, [136])

        // Return may reach the editor while the default button is still disabled.
        XCTAssertTrue(window.makeFirstResponder(field))
        let editor = try XCTUnwrap(field.currentEditor() as? NSTextView)
        editor.selectAll(nil)
        editor.insertText("401", replacementRange: editor.selectedRange())
        settle()
        editor.selectAll(nil)
        editor.insertText("125 %", replacementRange: editor.selectedRange())
        if !host.performKeyEquivalent(with: enter) { editor.keyDown(with: enter) }
        settle()
        XCTAssertEqual(accepted, [136, 125])
    }

    func testZoomKeepsSeparateScalesAndRejectsValuesOutsideRange() async throws {
        let workspace = Workspace()
        workspace.openDemo()
        let sheet = try XCTUnwrap(workspace.activeSheet)
        let report = AnalysisRun(title: "Report", worksheet: sheet.name, worksheetID: sheet.id,
                                 inputs: [], parameters: [], metrics: [])
        workspace.addResult(report)
        workspace.setZoom(175, for: .sheet(sheet.id))
        workspace.setZoom(50, for: .result(report.id))
        workspace.setZoom(401, for: .result(report.id))
        XCTAssertEqual(workspace.zoom(for: .sheet(sheet.id)), 175)
        XCTAssertEqual(workspace.zoom(for: .result(report.id)), 50)
        workspace.setZoom(49, for: .sheet(sheet.id))
        XCTAssertEqual(workspace.zoom(for: .sheet(sheet.id)), 175)
        workspace.setZoom(400, for: .result(report.id))
        XCTAssertEqual(workspace.zoom(for: .result(report.id)), 400)
    }

    func testOpeningTheSameProjectResetsTransientZoom() async throws {
        _ = NSApplication.shared
        let source = Workspace()
        source.openDemo()
        let sheet = try XCTUnwrap(source.activeSheet)
        let result = AnalysisRun(title: "Zoom", worksheet: sheet.name, worksheetID: sheet.id,
                                 worksheetRevision: sheet.dataRevision, inputs: [], metrics: [])
        source.addResult(result)
        source.addReport()
        let project = try XCTUnwrap(source.project)
        let report = try XCTUnwrap(project.reports.last)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".sigmatab")
        defer { try? FileManager.default.removeItem(at: url) }
        try project.encode().write(to: url, options: .atomic)

        let workspace = Workspace()
        func open() async throws {
            workspace.open(url)
            for _ in 0..<120 {
                if !workspace.loading { break }
                try await Task.sleep(for: .milliseconds(25))
            }
            XCTAssertFalse(workspace.loading)
            XCTAssertNil(workspace.error)
            XCTAssertEqual(workspace.projectURL, url)
            XCTAssertEqual(workspace.project?.runs.map(\.id), project.runs.map(\.id))
            XCTAssertEqual(workspace.project?.reports.map(\.id), project.reports.map(\.id))
        }
        try await open()
        let destinations: [Destination] = [.sheet(sheet.id), .result(result.id), .report(report.id)]
        for (destination, scale) in zip(destinations, [75, 200, 350]) {
            workspace.setZoom(scale, for: destination)
            XCTAssertEqual(workspace.zoom(for: destination), scale)
        }
        XCTAssertFalse(workspace.dirty)
        try await open()
        XCTAssertEqual(destinations.map { workspace.zoom(for: $0) }, [100, 100, 100])
    }

    func testWorksheetPrintDefaultsAndOneOffOverride() throws {
        let sheet = Worksheet(id: 1, name: "Data", rowCount: 1, columns: [
            Column(id: "C1", name: "Reading", kind: .text, values: [.text("Sample")])
        ])
        let defaults = WorkspacePrintOptions()
        XCTAssertTrue(defaults.rowLabels && defaults.columnLabels && defaults.columnNames && defaults.grid)
        var preferences = ApplicationPreferences()
        preferences.printRowLabels = false
        preferences.printColumnLabels = false
        preferences.printColumnNames = false
        preferences.printGrid = false
        var job = WorkspacePrintOptions(preferences: preferences, title: "Report")
        XCTAssertFalse(job.rowLabels || job.columnLabels || job.columnNames || job.grid)
        let text = try XCTUnwrap(WorkspacePrinting.worksheet(sheet, options: job).string)
        XCTAssertTrue(text.contains("Sample") && text.contains("Report"))
        XCTAssertFalse(text.contains("Reading") || text.contains("C1") || text.contains("1"))
        job.columnNames = true
        XCTAssertTrue(try WorkspacePrinting.worksheet(sheet, options: job).string?.contains("Reading") == true)
        XCTAssertFalse(WorkspacePrintOptions(preferences: preferences).columnNames)
    }

    func testPrintWorksheetIncludesLastRowAndSeparatesHiddenColumns() async throws {
        var sheet = Worksheet(id: 1, name: "Printed worksheet", rowCount: 130, columns: [
            Column(id: "C1", name: "Measurement", kind: .numeric, values: (1...130).map { .number(Double($0)) }),
            Column(id: "C2", name: "Private notes", kind: .text, values: [.text("Hidden value")])
        ])
        sheet.columns[1].isHidden = true
        let pdf = try WorkspacePrinting.worksheet(sheet, options: .init())
        XCTAssertGreaterThan(pdf.pageCount, 1)
        XCTAssertTrue(pdf.page(at: 0)?.string?.contains("Measurement") == true)
        XCTAssertTrue(pdf.page(at: pdf.pageCount - 1)?.string?.contains("130") == true)
        XCTAssertFalse(pdf.string?.contains("Hidden value") == true)
    }

    func testReportPrintsScrollableTableContents() async throws {
        let pdf = try WorkspacePrinting.report(AnalysisResultsTable(header: ["Sample", "Average"],
                                                                    rows: [["Rating", "69.8"]]))
        XCTAssertTrue(pdf.string?.contains("Average") == true)
        XCTAssertTrue(pdf.string?.contains("69.8") == true)
    }

    func testLongReportPrintsEveryTextLineWithinPageBounds() throws {
        let rows = (0..<120).map { [String(format: "Record-%04d", $0), String(format: "Value-%04d", $0)] }
        let pdf = try WorkspacePrinting.report(AnalysisResultsTable(header: ["Sample", "Value"], rows: rows))
        XCTAssertGreaterThan(pdf.pageCount, 1)
        for row in rows {
            for value in row {
                let matches = pdf.findString(value, withOptions: [])
                let complete = matches.filter { selection in
                    selection.pages.contains { page in
                        page.bounds(for: .mediaBox).insetBy(dx: 28, dy: 28).contains(selection.bounds(for: page))
                    }
                }
                XCTAssertEqual(complete.count, 1, value)
            }
        }
    }

    func testReportKeepsMultilineCellTextVisible() throws {
        let rows = (0..<50).map { [String(format: "First-%04d\nSecond-%04d", $0, $0)] }
        let pdf = try WorkspacePrinting.report(AnalysisResultsTable(header: ["Sample"], rows: rows))
        XCTAssertGreaterThan(pdf.pageCount, 1)
        for index in 0..<50 {
            for prefix in ["First", "Second"] {
                let value = String(format: "%@-%04d", prefix, index)
                let complete = pdf.findString(value, withOptions: []).filter { selection in
                    selection.pages.contains { page in
                        page.bounds(for: .mediaBox).insetBy(dx: 28, dy: 28).contains(selection.bounds(for: page))
                    }
                }
                XCTAssertEqual(complete.count, 1, value)
            }
        }
    }

    func testReportKeepsLargeTextOnOnePage() throws {
        let pdf = try WorkspacePrinting.report(VStack(spacing: 3) {
            ForEach(0..<15, id: \.self) { index in
                Text(String(format: "Large-%04d", index)).font(.system(size: 80))
            }
        })
        XCTAssertGreaterThan(pdf.pageCount, 1)
        for index in 0..<15 {
            let value = String(format: "Large-%04d", index)
            let complete = pdf.findString(value, withOptions: []).filter { selection in
                selection.pages.contains { page in
                    page.bounds(for: .mediaBox).insetBy(dx: 28, dy: 28).contains(selection.bounds(for: page))
                }
            }
            XCTAssertEqual(complete.count, 1, value)
        }
    }

    func testReportRejectsTextTallerThanPrintablePage() {
        XCTAssertThrowsError(try WorkspacePrinting.report(Text("Oversize").font(.system(size: 700)))) {
            XCTAssertTrue($0.localizedDescription.contains("не помещается на странице"))
        }
    }

    func testReportPreservesTallGraphicAcrossPages() throws {
        let pdf = try WorkspacePrinting.report(VStack(spacing: 0) {
            ForEach(0..<85, id: \.self) { index in
                (index.isMultiple(of: 2) ? Color(red: 1, green: 0, blue: 0) : Color(red: 0, green: 0, blue: 1))
                    .frame(width: 200, height: 10)
            }
        })
        XCTAssertGreaterThan(pdf.pageCount, 1)
        var bands: [(isRed: Bool, height: Int)] = []
        for index in 0..<pdf.pageCount {
            let page = try XCTUnwrap(pdf.page(at: index))
            let image = page.thumbnail(of: NSSize(width: 842, height: 595), for: .mediaBox)
            let cgImage = try XCTUnwrap(image.cgImage(forProposedRect: nil, context: nil, hints: nil))
            let bitmap = NSBitmapImageRep(cgImage: cgImage)
            for y in 0..<bitmap.pixelsHigh {
                guard let color = bitmap.colorAt(x: bitmap.pixelsWide / 2, y: y)?.usingColorSpace(.sRGB) else { continue }
                let isRed = color.redComponent > 0.7 && color.greenComponent < 0.4 && color.blueComponent < 0.4
                let isBlue = color.blueComponent > 0.7 && color.greenComponent < 0.5 && color.redComponent < 0.4
                guard isRed || isBlue else { continue }
                if let last = bands.indices.last, bands[last].isRed == isRed {
                    bands[last].height += 1
                } else {
                    bands.append((isRed, 1))
                }
            }
        }
        XCTAssertEqual(bands.count, 85)
        for (index, band) in bands.enumerated() {
            XCTAssertEqual(band.isRed, index.isMultiple(of: 2))
            XCTAssertEqual(Double(band.height), 10, accuracy: 2)
        }
    }

    func testSavingOptimizerSettingsCanBeUndoneAndRedone() throws {
        _ = NSApplication.shared
        let workspace = Workspace()
        let rows = (0..<20).map { "\(10 + 2 * $0),\($0)" }
        let workbook = try DelimitedWorkbook.read(Data((["Y,X"] + rows).joined(separator: "\n").utf8), name: "GOPT")
        let result = try SessionCommands.execute("""
            MARS;
              RESPONSE C1;
              CONTINUOUS C2;
              NTEST;
              SMARS.
            GOPT "mars_regression|1";
              GOAL 3;
              MINACCEPT 0;
              TARGET 100;
              MAXACCEPT 100;
              STOPRULE;
                SEARCHES 0.
            """, workbook: workbook, sheetID: workbook.sheets[0].id)
        XCTAssertNil(result.issue)
        workspace.project = .init(workbook: result.workbook, runs: result.reports)
        let run = try XCTUnwrap(result.reports.last)
        let values: [Cell] = [.number(3.5)]
        XCTAssertEqual(try workspace.savePredictiveSettings(values, runID: run.id), 1)
        let saved = try XCTUnwrap(workspace.project?.runs.last)
        XCTAssertEqual(saved.predictiveOptimization?.solutions.last, values)
        XCTAssertEqual(try workspace.savePredictiveSettings(values, runID: run.id), 1)
        XCTAssertTrue(workspace.dirty)
        workspace.undo()
        XCTAssertEqual(workspace.project?.runs.last, run)
        workspace.redo()
        XCTAssertEqual(workspace.project?.runs.last, saved)
    }

    func testAutomaticOptimizerSaveOnlyRecordsAnImprovement() throws {
        _ = NSApplication.shared
        let workspace = Workspace()
        let rows = (0..<20).map { "\(10 + 2 * $0),\($0)" }
        let workbook = try DelimitedWorkbook.read(Data((["Y,X"] + rows).joined(separator: "\n").utf8), name: "GOPT")
        let result = try SessionCommands.execute("""
            MARS;
              RESPONSE C1;
              CONTINUOUS C2;
              NTEST;
              SMARS.
            GOPT "mars_regression|1";
              GOAL 2;
              MINACCEPT 0;
              TARGET 17;
              MAXACCEPT 100;
              STOPRULE;
                SEARCHES 0.
            """, workbook: workbook, sheetID: workbook.sheets[0].id)
        XCTAssertNil(result.issue)
        workspace.project = .init(workbook: result.workbook, runs: result.reports)
        let run = try XCTUnwrap(result.reports.last)
        XCTAssertNil(try workspace.savePredictiveSettings([.number(19)], runID: run.id, onlyIfBetter: true))
        XCTAssertFalse(workspace.dirty)
        XCTAssertFalse(workspace.canUndo)
        XCTAssertEqual(try workspace.savePredictiveSettings([.number(3.5)], runID: run.id, onlyIfBetter: true), 1)
        XCTAssertNil(try workspace.savePredictiveSettings([.number(3.5)], runID: run.id, onlyIfBetter: true))
        let saved = try XCTUnwrap(workspace.project?.runs.last)
        XCTAssertEqual(saved.predictiveOptimization?.solutions.last, [.number(3.5)])
        workspace.undo()
        XCTAssertEqual(workspace.project?.runs.last, run)
        workspace.redo()
        XCTAssertEqual(workspace.project?.runs.last, saved)
        let sheetBefore = workspace.project?.workbook
        XCTAssertThrowsError(try workspace.predictOptimizerSettings([.number(999)], runID: run.id))
        try workspace.predictOptimizerSettings([.number(19)], runID: run.id)
        let prediction = try XCTUnwrap(workspace.project?.runs.last)
        XCTAssertEqual(workspace.selection, .result(prediction.id))
        XCTAssertEqual(workspace.project?.runs.dropLast().last, saved)
        XCTAssertEqual(workspace.project?.workbook, sheetBefore)
        XCTAssertEqual(prediction.minitabTables?.first?.rows, [[.text("X"), .number(19)]])
        workspace.undo()
        XCTAssertEqual(workspace.project?.runs.last, saved)
        workspace.redo()
        XCTAssertEqual(workspace.project?.runs.last, prediction)
    }

    func testEmptyProjectPaneModesPreserveSheetAndDisableMoves() throws {
        _ = NSApplication.shared
        let workspace = Workspace()
        XCTAssertNil(workspace.activeDisplay)
        workspace.newProject()
        let sheet = try XCTUnwrap(workspace.activeSheet)
        let original = workspace.project
        for mode in [WorkspacePaneMode.outputOnly, .dataOnly, .dataAndOutput] {
            workspace.changePaneMode(mode)
            XCTAssertEqual(workspace.paneMode, mode)
            XCTAssertEqual(workspace.activeDisplay, mode == .outputOnly ? nil : .sheet(sheet.id))
            XCTAssertNil(workspace.outputForExport)
            XCTAssertFalse(workspace.canMoveActiveOutput(toRight: true))
            XCTAssertFalse(workspace.canMoveActiveOutput(toRight: false))
            XCTAssertEqual(workspace.selection, .sheet(sheet.id))
            XCTAssertEqual(workspace.project, original)
        }
    }

    func testSplitMovesActiveOutputAndKeepsItWhenReturningToOnePane() async throws {
        _ = NSApplication.shared
        let workspace = Workspace()
        workspace.openDemo()
        let sheet = try XCTUnwrap(workspace.activeSheet)
        let reportA = AnalysisRun(title: "First", worksheet: sheet.name, worksheetID: sheet.id, inputs: [], parameters: [], metrics: [])
        let reportB = AnalysisRun(title: "Second", worksheet: sheet.name, worksheetID: sheet.id, inputs: [], parameters: [], metrics: [])
        let reportC = AnalysisRun(title: "Third", worksheet: sheet.name, worksheetID: sheet.id, inputs: [], parameters: [], metrics: [])
        for run in [reportA, reportB, reportC] { workspace.addResult(run) }
        let original = workspace.project

        workspace.selection = .result(reportA.id)
        workspace.openBeside(reportB.id)
        XCTAssertEqual(workspace.selection, .result(reportB.id))
        XCTAssertEqual(workspace.comparedOutput?.id, reportA.id)
        XCTAssertTrue(workspace.activeOutputOnRight)
        for mode in [WorkspacePaneMode.outputOnly, .dataOnly, .dataAndOutput] {
            workspace.changePaneMode(mode)
            XCTAssertEqual(workspace.paneMode, mode)
            XCTAssertEqual(workspace.canMoveActiveOutput(toRight: false), mode != .dataOnly)
            XCTAssertFalse(workspace.canMoveActiveOutput(toRight: true))
            if mode == .dataOnly {
                workspace.moveActiveOutput(toRight: false)
                XCTAssertEqual(workspace.activeDisplay, .sheet(sheet.id))
                XCTAssertNil(workspace.outputForExport)
            } else {
                XCTAssertEqual(workspace.outputForExport?.id, reportB.id)
            }
            XCTAssertTrue(workspace.activeOutputOnRight)
            XCTAssertEqual(workspace.selection, .result(reportB.id))
            XCTAssertEqual(workspace.comparedOutput?.id, reportA.id)
            XCTAssertEqual(workspace.project, original)
        }
        workspace.moveActiveOutput(toRight: false)
        XCTAssertFalse(workspace.activeOutputOnRight)
        XCTAssertEqual(workspace.selection, .result(reportB.id))
        workspace.moveActiveOutput(toRight: true)
        XCTAssertTrue(workspace.activeOutputOnRight)
        workspace.selection = .result(reportA.id)
        XCTAssertFalse(workspace.activeOutputOnRight)
        XCTAssertEqual(workspace.comparedOutput?.id, reportB.id)
        workspace.selection = .result(reportC.id)
        XCTAssertEqual(workspace.comparedOutput?.id, reportB.id)
        workspace.unsplitOutputs()
        XCTAssertEqual(workspace.selection, .result(reportC.id))
        XCTAssertNil(workspace.comparedOutput)
        XCTAssertEqual(workspace.project, original)

        workspace.openBeside(reportA.id)
        workspace.paneMode = .outputOnly
        workspace.selection = .sheet(sheet.id)
        XCTAssertEqual(workspace.activeOutput?.id, reportA.id)
        XCTAssertEqual(workspace.comparedOutput?.id, reportC.id)
        workspace.dirty = false
        workspace.openDemo()
        XCTAssertNil(workspace.activeOutput)
        XCTAssertNil(workspace.comparedOutput)
        XCTAssertEqual(workspace.paneMode, .dataAndOutput)
    }
}

@MainActor
private struct GraphRouteProbe: View {
    @Environment(\.openWindow) private var openWindow
    let workspace: Workspace
    let method: WorkspaceAnalysisMethod
    var reopen = false

    var body: some View {
        Text("Проверка маршрута")
            .onAppear {
                if reopen { WorkspaceDialogLauncher(action: openWindow, workspace: workspace).reopen() }
                else { WorkspaceToolbarRouter(workspace: workspace, openWindow: openWindow).run(.analysis(method)) }
            }
    }
}

@MainActor
private struct LiveGraphBuilderProbe: View {
    let workspace: Workspace
    var kind = GraphBuilder.Kind.histogram
    var body: some View {
        if let sheet = workspace.activeSheet {
            GraphBuilderDialog(workspace: workspace, sheet: sheet, projectID: workspace.projectID, initialKind: kind)
                .id("\(workspace.projectID)-\(sheet.id)-\(kind.rawValue)")
        }
    }
}
