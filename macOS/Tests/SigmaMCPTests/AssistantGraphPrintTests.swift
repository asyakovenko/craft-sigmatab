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
            var minX = Int.max, maxX = -1, minY = Int.max, maxY = -1
            for y in stride(from: 0, to: bitmap.pixelsHigh, by: 2) {
                for x in stride(from: 0, to: bitmap.pixelsWide, by: 2) {
                    guard let color = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB) else { continue }
                    let high = max(color.redComponent, color.greenComponent, color.blueComponent)
                    let low = min(color.redComponent, color.greenComponent, color.blueComponent)
                    guard high - low > 0.12 else { continue }
                    result.count += 1
                    minX = min(minX, x)
                    maxX = max(maxX, x)
                    minY = min(minY, y)
                    maxY = max(maxY, y)
                }
            }
            if maxX >= minX {
                result.widest = max(result.widest, maxX - minX + 1)
                result.tallest = max(result.tallest, maxY - minY + 1)
            }
        }
        return result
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
