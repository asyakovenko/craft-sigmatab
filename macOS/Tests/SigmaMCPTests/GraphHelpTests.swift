import SigmaCore
import XCTest
@testable import CraftSigmaTab

@MainActor
final class GraphHelpTests: XCTestCase {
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
