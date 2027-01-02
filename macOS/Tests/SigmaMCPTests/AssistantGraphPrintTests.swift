import AppKit
import PDFKit
@testable import SigmaCore
import XCTest
@testable import CraftSigmaTab

@MainActor
final class AssistantGraphPrintTests: XCTestCase {
    private struct PlotInk {
        var count = 0
        var widest = 0
        var tallest = 0
        var heights: [Int] = []
    }

    private func makeWorkbook(name: String, value: [Cell], group: [Cell]) -> Workbook {
        let sheet = Worksheet(id: 0, name: name, rowCount: value.count, columns: [
            Column(id: "C1", name: "Value", kind: .numeric, values: value, storedRowCount: value.count),
            Column(id: "C2", name: "Group", kind: .text, values: group, storedRowCount: group.count)
        ])
        return Workbook(name: name, sheets: [sheet])
    }

    private func pdfText(_ document: PDFDocument) -> String {
        (0..<document.pageCount).compactMap { document.page(at: $0)?.string }.joined(separator: "\n")
    }

    private func tokens(in text: String) -> Set<String> {
        Set(text.split(whereSeparator: \.isWhitespace).map { String($0) })
    }

    // Saturated pixels on these result pages can only come from chart marks:
    // the header and tables are drawn in black and grey.
    private func plotInk(in document: PDFDocument) throws -> PlotInk {
        var result = PlotInk()
        for index in 0..<document.pageCount {
            let page = try XCTUnwrap(document.page(at: index))
            let image = page.thumbnail(of: NSSize(width: 842, height: 595), for: .mediaBox)
            let bitmap = try XCTUnwrap(image.tiffRepresentation.flatMap(NSBitmapImageRep.init(data:)))
            var heights = Array(repeating: 0, count: bitmap.pixelsWide)
            var minX = Int.max, maxX = -1, minY = Int.max, maxY = -1
            for y in stride(from: 0, to: bitmap.pixelsHigh, by: 2) {
                for x in stride(from: 0, to: bitmap.pixelsWide, by: 2) {
                    guard let color = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB) else { continue }
                    let high = max(color.redComponent, color.greenComponent, color.blueComponent)
                    let low = min(color.redComponent, color.greenComponent, color.blueComponent)
                    guard high - low > 0.12 else { continue }
                    result.count += 1
                    heights[x] += 1
                    minX = min(minX, x)
                    maxX = max(maxX, x)
                    minY = min(minY, y)
                    maxY = max(maxY, y)
                }
            }
            if maxX >= minX {
                if maxX - minX + 1 > result.widest {
                    result.widest = maxX - minX + 1
                    result.heights = stride(from: minX, through: maxX, by: 2).map { heights[$0] }
                }
                result.tallest = max(result.tallest, maxY - minY + 1)
            }
        }
        return result
    }

    func testRegressionResidualHistogramUsesIncludedRowsAndPrintsAfterReopen() throws {
        _ = NSApplication.shared
        // Every error occurs at both x = -1 and x = 1. The weighted fit is y = 10 + 3x.
        let errors: [Double] = [-2, -2, -1, -1, -1, -1, 0, 0, 1, 1, 1, 1, 2, 2]
        let x = errors.indices.map { $0.isMultiple(of: 2) ? -1.0 : 1.0 }
        let y = x.indices.map { 10 + 3 * x[$0] + errors[$0] }
        let w = errors.map { abs($0) == 1 ? 4.0 : 1.0 }
        let columns: [[Cell]] = [
            y.map(Cell.number) + [.missing, .number(500), .number(600), .number(700)],
            x.map(Cell.number) + [.number(1), .missing, .number(1), .number(1)],
            w.map(Cell.number) + [.number(1), .number(1), .missing, .number(0)]
        ]
        let sheet = Worksheet(id: 1, name: "W", rowCount: 18, columns: columns.enumerated().map { i, cells in
            Column(id: "C\(i+1)", name: "C\(i+1)", kind: .numeric, values: cells)
        })
        let book = Workbook(name: "W", sheets: [sheet])
        for verb in ["REGRESS", "GLM", "GLM;\nNODEFAULT;\nTANOVA"] {
            let cmd = "\(verb);\nRESPONSE C1;\nCONTINUOUS C2;\nWEIGHT C3;\nTERMS C2."
            let output = try SessionCommands.execute(cmd, workbook: book, sheetID: 1)
            XCTAssertNil(output.issue, verb)
            let saved = SigmaProject(workbook: output.workbook, runs: output.reports)
            let project = try SigmaProject.decode(saved.encode())
            let run = try XCTUnwrap(project.runs.first)
            let result = try XCTUnwrap(run.regression)
            XCTAssertEqual(result.observations.map(\.row), Array(1...14))
            for (row, error) in zip(result.observations, errors) {
                XCTAssertEqual(row.residual, error, accuracy: 1e-12)
            }
            let bins = result.residualHistogram
            XCTAssertEqual(bins, saved.runs.first?.regression?.residualHistogram)
            XCTAssertEqual(bins.map(\.lower), [-2.5, -1.5, -0.5, 0.5, 1.5])
            XCTAssertEqual(bins.map(\.upper), [-1.5, -0.5, 0.5, 1.5, 2.5])
            XCTAssertEqual(bins.map(\.count), [2, 4, 2, 4, 2])
            let workspace = Workspace()
            workspace.project = project
            let pdf = try WorkspaceView(workspace: workspace).printResultDocument(run, project: project)
            let pages = (0..<pdf.pageCount).compactMap { pdf.page(at: $0) }
            let text = pages.map { ($0.string ?? "").replacingOccurrences(of: "ĸ", with: "к").filter { !$0.isWhitespace } }
            XCTAssertLessThanOrEqual(pdf.pageCount, 2, "\(verb) \(text)")
            let titles = text.filter { $0.contains("Гистограммаостатков") }
            if verb.contains("NODEFAULT") {
                XCTAssertEqual(run.generalLinearTablesOnly, true)
                XCTAssertTrue(titles.isEmpty)
                XCTAssertEqual(try plotInk(in: pdf).count, 0)
                continue
            }
            XCTAssertEqual(titles.count, 1, "\(verb) \(text)")
            XCTAssertTrue(titles.first?.contains("Частота") == true, verb)
            XCTAssertTrue(titles.first?.contains("Остаток") == true, verb)
            let ink = try plotInk(in: pdf)
            XCTAssertGreaterThan(ink.widest, 100, verb)
            XCTAssertGreaterThan(ink.tallest, 50, verb)
            guard !ink.heights.isEmpty else { continue }
            let heights = (0..<5).map { ink.heights[(2 * $0 + 1) * ink.heights.count / 10] }
            XCTAssertGreaterThan(heights[1], 25, verb)
            for (height, frequency) in zip(heights, [2, 4, 2, 4, 2]) {
                XCTAssertEqual(Double(height), Double(heights[1] * frequency) / 4, accuracy: 2, "\(verb) \(heights)")
            }
        }
    }

    func testFittedLineAndMovingAveragePrintResidualsAfterReopen() throws {
        _ = NSApplication.shared
        let sheet = Worksheet(id: 1, name: "W", rowCount: 8, columns: [
            Column(id: "C1", name: "Y", kind: .numeric, values: [4, 6, 8, 8, 7, 7, 8, 9].map(Cell.number)),
            Column(id: "C2", name: "X", kind: .numeric, values: [1, 2, 3, 4, 5, 6, 7, 8].map(Cell.number))
        ])
        for cmd in ["FITLINE C1 C2;\nGHISTOGRAM;\nRTYPE 2.", "MA C1 1;\nNOPLOT;\nGHISTOGRAM.",
                    "MA C1 8;\nNOPLOT;\nGHISTOGRAM."] {
            let output = try SessionCommands.execute(cmd, workbook: Workbook(name: "W", sheets: [sheet]), sheetID: 1)
            XCTAssertNil(output.issue, cmd)
            let project = try SigmaProject.decode(SigmaProject(workbook: output.workbook, runs: output.reports).encode())
            let run = try XCTUnwrap(project.runs.first)
            let workspace = Workspace()
            workspace.project = project
            let pdf = try WorkspaceView(workspace: workspace).printResultDocument(run, project: project)
            let text = (0..<pdf.pageCount).map { (pdf.page(at: $0)?.string ?? "").replacingOccurrences(of: "ĸ", with: "к") }
            if run.movingAverage?.diagnostics?.histogram == [] {
                XCTAssertTrue(text.joined().contains("Нет доступных остатков"), "\(cmd) \(text)")
                continue
            }
            let pages = text.indices.filter { text[$0].contains("Гистограмма остатков") }
            XCTAssertEqual(pages.count, 1, "\(cmd) \(text)")
            guard let index = pages.first else { continue }
            XCTAssertTrue(text[index].contains("Частота") && text[index].contains("Остаток"), "\(cmd) \(text)")
            let chart = PDFDocument()
            chart.insert(try XCTUnwrap(pdf.page(at: index)?.copy() as? PDFPage), at: 0)
            let ink = try plotInk(in: chart)
            XCTAssertGreaterThan(ink.widest, 100, cmd)
            XCTAssertGreaterThan(ink.tallest, 50, cmd)
        }
    }

    func testHistogramPrintDocumentKeepsBarsGroupsAndMissingValuesAfterProjectReopen() throws {
        _ = NSApplication.shared
        let values: [Cell] = [.number(1), .number(2), .missing, .number(3),
                              .number(2), .number(3), .number(4), .missing,
                              .number(5), .number(6)]
        let groups: [Cell] = [.text("A"), .text("A"), .text("A"), .text("A"),
                              .text("B"), .text("B"), .text("B"), .text("B"),
                              .missing, .missing]
        let book = makeWorkbook(name: "Histogram", value: values, group: groups)
        let output = try SessionCommands.execute("HISTOGRAM C1;\nSEPARATE C2.", workbook: book, sheetID: 0)
        XCTAssertNil(output.issue)
        let runs = output.reports
        XCTAssertEqual(runs.map { $0.histogram.reduce(0) { $0 + $1.count } }, [3, 3, 2])
        XCTAssertEqual(runs.map(\.parameters), [["Group = A"], ["Group = B"], ["Group = —"]])
        XCTAssertEqual(runs.flatMap { $0.histogram }.reduce(0) { $0 + $1.count }, 8)

        let omitted = try SessionCommands.execute("HISTOGRAM C1;\nSEPARATE C2;\nNOMISS.", workbook: book, sheetID: 0)
        XCTAssertNil(omitted.issue)
        XCTAssertEqual(omitted.reports.map(\.parameters), [["Group = A"], ["Group = B"]])
        XCTAssertEqual(omitted.reports.map { $0.histogram.reduce(0) { $0 + $1.count } }, [3, 3])

        let workspace = Workspace()
        workspace.project = SigmaProject(workbook: output.workbook)
        let selected = try XCTUnwrap(runs.last)
        GraphBuilderDialog.saveResults(runs, selected: selected, kind: .histogram, workspace: workspace)
        XCTAssertEqual(workspace.selection, .result(selected.id))
        let project = try SigmaProject.decode(try XCTUnwrap(workspace.project).encode())
        let restored = project.runs
        XCTAssertEqual(restored.map(\.id), runs.map(\.id))
        XCTAssertEqual(restored.map(\.histogram), runs.map(\.histogram))
        workspace.project = project
        let view = WorkspaceView(workspace: workspace)
        XCTAssertEqual(restored.map(\.parameters), runs.map(\.parameters))
        for (index, run) in restored.enumerated() {
            let label = try XCTUnwrap(run.parameters.first)
            let pdf = try view.printResultDocument(run, project: project)
            let text = pdfText(pdf)
            XCTAssertTrue(text.contains(label), "D60 group label missing: \(text)")
            XCTAssertTrue(text.contains("Частота"), "D60 chart axis label missing: \(text)")
            let ink = try plotInk(in: pdf)
            XCTAssertGreaterThan(ink.count, 80, "D60 histogram bars missing for group \(index)")
            XCTAssertGreaterThan(ink.widest, 100, "D60 histogram bars do not span the plot")
            XCTAssertGreaterThan(ink.tallest, 20, "D60 histogram bars have no height")
        }
    }

    func testDotPlotPrintDocumentKeepsDotsGroupsAndMissingValuesAfterProjectReopen() throws {
        _ = NSApplication.shared
        let values: [Cell] = [.number(1), .number(2), .missing, .number(3),
                              .number(4), .number(5), .number(6), .missing,
                              .number(7), .number(8)]
        let groups: [Cell] = [.text("A"), .text("A"), .text("A"), .text("A"),
                              .text("B"), .text("B"), .text("B"), .text("B"),
                              .missing, .missing]
        let book = makeWorkbook(name: "Dot Plot", value: values, group: groups)
        let output = try SessionCommands.execute("DOTPLOT C1 * C2.", workbook: book, sheetID: 0)
        XCTAssertNil(output.issue)
        XCTAssertEqual(output.reports.count, 1)
        let project = try SigmaProject.decode(SigmaProject(workbook: output.workbook, runs: output.reports).encode())
        let run = try XCTUnwrap(project.runs.first)
        let table = try XCTUnwrap(run.minitabTables?.first)
        let plot = try XCTUnwrap(DotPlot(table: table))
        XCTAssertEqual(plot.groups.map(\.label), ["A", "B", "*"])
        XCTAssertEqual(plot.groups.map { $0.bins.reduce(0) { $0 + $1.count } }, [3, 3, 2])
        XCTAssertEqual(plot.groups.flatMap { $0.bins }.reduce(0) { $0 + $1.count }, 8)
        let workspace = Workspace()
        workspace.project = project
        let pdf = try WorkspaceView(workspace: workspace).printResultDocument(run, project: project)
        let text = pdfText(pdf)
        XCTAssertTrue(text.contains("Точечная диаграмма"), "D61 title missing: \(text)")
        XCTAssertTrue(text.contains("Group"), "D61 category label missing from plot: \(text)")
        let words = tokens(in: text)
        for label in ["A", "B", "*"] {
            XCTAssertTrue(words.contains(label), "D61 group label \(label) missing from PDF: \(text)")
        }
        let ink = try plotInk(in: pdf)
        XCTAssertGreaterThan(ink.count, 8, "D61 dots missing")
        XCTAssertGreaterThan(ink.widest, 50, "D61 dots do not span the plot")
        XCTAssertGreaterThan(ink.tallest, 12, "D61 dots have no lane height")
    }

    func testProbabilityPlotKeepsSingleStatisticsRowWithChart() throws {
        _ = NSApplication.shared
        let book = makeWorkbook(name: "Worksheet 1", value: (1...24).map { .number(Double($0)) },
                                group: Array(repeating: .missing, count: 24))
        let result = try SessionCommands.execute("PPLOT C1.", workbook: book, sheetID: 0)
        let run = try XCTUnwrap(result.reports.first)
        let project = SigmaProject(workbook: book, runs: [run])
        let workspace = Workspace()
        workspace.project = project
        let pdf = try WorkspaceView(workspace: workspace).printResultDocument(run, project: project)
        XCTAssertEqual(pdf.pageCount, 1)
        let text = try XCTUnwrap(pdf.page(at: 0)?.string).replacingOccurrences(of: "ĸ", with: "к")
        XCTAssertEqual(text.components(separatedBy: run.title).count, 2)
        XCTAssertTrue(text.contains("AD") && tokens(in: text).contains("24"), text)
    }

    func testProbabilityPlotPrintDocumentKeepsGroupsAndMissingValuesAfterProjectReopen() throws {
        _ = NSApplication.shared
        let values: [Cell] = [.number(1), .number(2), .number(3), .missing,
                              .number(4), .number(5), .number(6), .missing,
                              .number(7), .number(8)]
        let groups: [Cell] = [.text("A"), .text("A"), .text("A"), .text("A"),
                              .text("B"), .text("B"), .text("B"), .text("B"),
                              .missing, .missing]
        let book = makeWorkbook(name: "Probability Plot", value: values, group: groups)
        let output = try SessionCommands.execute("PPLOT C1;\nSYMBOL C2;\nFITD C2.", workbook: book, sheetID: 0)
        XCTAssertNil(output.issue)
        XCTAssertEqual(output.reports.count, 1)
        let project = try SigmaProject.decode(SigmaProject(workbook: output.workbook, runs: output.reports).encode())
        let run = try XCTUnwrap(project.runs.first)
        let tables = try XCTUnwrap(run.minitabTables)
        let plot = try XCTUnwrap(GroupedProbabilityPlot(tables: tables))
        XCTAssertEqual(plot.groups.map(\.label), ["A", "B"])
        XCTAssertEqual(plot.groups.map(\.count), [3, 3])
        XCTAssertEqual(plot.groups.map { $0.fit.points.count }, [3, 3])
        let workspace = Workspace()
        workspace.project = project
        let pdf = try WorkspaceView(workspace: workspace).printResultDocument(run, project: project)
        let text = pdfText(pdf)
        XCTAssertTrue(text.replacingOccurrences(of: "ĸ", with: "к").contains("Вероятностный график · Value"), "D63 title missing: \(text)")
        XCTAssertTrue(text.contains("Нормальное"), "D63 distribution caption missing: \(text)")
        XCTAssertTrue(text.contains("Процент"), "D63 chart scale label missing: \(text)")
        let words = tokens(in: text)
        for label in ["A", "B"] {
            XCTAssertTrue(words.contains(label), "D63 group label \(label) missing from PDF: \(text)")
        }
        let ink = try plotInk(in: pdf)
        XCTAssertGreaterThan(ink.count, 12, "D63 probability marks missing")
        XCTAssertGreaterThan(ink.widest, 60, "D63 probability marks do not span the plot")
        XCTAssertGreaterThan(ink.tallest, 15, "D63 probability marks have no height")
    }
}
