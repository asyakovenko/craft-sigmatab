import Foundation
import XCTest
@testable import SigmaCore

final class AssistantGraphicalAnalysisTests: XCTestCase {
    func testGraphicAssistantCommandsKeepGroupingCountsAndTimeOrder() throws {
        let numerical: [[Double]] = [
            [1, 2, 3, 4, 5, 6, 7, 8], [2, 4, 6, 8, 10, 12, 14, 16], [8, 6, 7, 5, 4, 3, 1, 2],
            [12, 3, 20, 4, 0, 8, 5, 10], [1, 6, 9, 2, 4, 5, 7, 8]
        ]
        func column(_ index: Int, _ values: [Double]) -> Column {
            Column(id: "C\(index)", name: "Numeric \(index)", kind: .numeric, values: values.map(Cell.number))
        }
        let types = Column(id: "C4", name: "Type", kind: .text,
                           values: ["A", "A", "B", "B", "A", "A", "B", "B"].map(Cell.text))
        let lines = Column(id: "C5", name: "Line", kind: .text,
                           values: ["L1", "L1", "L1", "L1", "L2", "L2", "L2", "L2"].map(Cell.text))
        let sheet = Worksheet(id: 1, name: "Example", rowCount: 8, columns: [
            column(1, numerical[0]), column(2, numerical[1]), column(3, numerical[2]), types, lines,
            column(6, numerical[3]), column(7, numerical[4])
        ])
        let workbook = Workbook(name: sheet.name, sheets: [sheet])
        let result = try SessionCommands.execute("""
            XHist C1 C2;
              Normal.
            XBoxplot C1;
              Group C4 C5.
            XIndplot C1 C2.
            XChart C6 C7;
              Names C4;
              Decreasing;
              Percent.
            XPieChart C6;
              Names C4;
              Combine 10.
            XPareto C4;
              Counts C6 C7;
              NoOthers;
              NoCumulative.
            XTSPlot C1 C2;
              Consecutive.
            XPlot C1 C2;
              Group C4 C5.
            XMatrixplot C1 C2 C3;
              Group C4.
            """, workbook: workbook, sheetID: sheet.id)
        XCTAssertNil(result.issue)
        XCTAssertEqual(result.workbook, workbook)
        XCTAssertEqual(result.reports.count, 10)
        let histogram = try XCTUnwrap(result.reports.first?.minitabGraphs?.first?.histograms?.first)
        XCTAssertEqual(histogram.panels.count, 2)
        XCTAssertTrue(histogram.panels.allSatisfy { !$0.fit.isEmpty })
        XCTAssertEqual(histogram.panels[0].bins.map(\.upper), histogram.panels[1].bins.map(\.upper))
        XCTAssertEqual(histogram.panels.map { $0.bins.reduce(0) { $0 + $1.count } }, [8, 8])
        let bar = try XCTUnwrap(result.reports.dropFirst(3).first?.minitabGraphs?.first?.bars)
        XCTAssertEqual(bar.categories, ["B", "A"])
        XCTAssertEqual(try XCTUnwrap(bar.values[0][0]), 39.0 / 62 * 100, accuracy: 1e-12)
        XCTAssertEqual(try XCTUnwrap(bar.values[0][1]), 23.0 / 62 * 100, accuracy: 1e-12)
        let pareto = result.reports.compactMap(\.pareto)
        XCTAssertEqual(pareto.map { $0.panels[0].entries[0].frequency }, [39, 26])
        XCTAssertTrue(pareto.allSatisfy { !$0.showCumulative })
        let time = try XCTUnwrap(result.reports.compactMap(\.timeSeriesPlot).first)
        XCTAssertEqual(time.series[1].values[0..<8], ArraySlice(repeating: Cell.missing, count: 8))
        XCTAssertEqual(result.reports[8].minitabTables?.filter { $0.section == "Assistant · Scatterplot panel" }.count, 2)
        XCTAssertEqual(result.reports[9].minitabTables?.filter { $0.section == "Assistant · Scatterplot panel" }.count, 2)
        let project = SigmaProject(workbook: workbook, runs: result.reports)
        XCTAssertEqual(try SigmaProject.decode(project.encode()), project)
        let file = FileManager.default.temporaryDirectory.appending(path: "\(UUID()).MPX")
        try MinitabProjectWriting.encode(project).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        let restored = try WorkbookReading.openProject(file)
        let archived = try XCTUnwrap(restored.runs.first?.minitabGraphs?.flatMap { $0.histograms ?? [] }.first)
        XCTAssertEqual(archived.panels.map(\.label), histogram.panels.map(\.label))
        XCTAssertEqual(archived.panels.map(\.bins), histogram.panels.map(\.bins))
        XCTAssertEqual(restored.runs.compactMap(\.pareto), pareto)
        XCTAssertEqual(restored.runs.compactMap(\.timeSeriesPlot), [time])
    }
}
