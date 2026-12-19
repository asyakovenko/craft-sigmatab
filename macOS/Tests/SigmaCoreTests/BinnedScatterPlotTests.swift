import XCTest
import CryptoKit
@testable import SigmaCore

final class BinnedScatterPlotTests: XCTestCase {
    func testSmallNativeBinnedScatterUsesTheSavedGrid() throws {
        let cycles = [12.1, 11.6, 12.4, 11.9, 12.7, 11.8, 12.2, 12.1, 11.4, 12.6, 12, 11.7,
                      11.6, 11.7, 11.2, 11.5, 11.9, 11.3, 11.8, 11.4, 11.7, 11, 11.2, 11.6]
        let column = Column(id: "C1", name: "Cycle time", kind: .numeric, values: cycles.map(Cell.number))
        let sample = Column(id: "C2", name: "Sample", kind: .numeric,
                            values: [11, 12.1, 11.6, 12.4, 11.9, 12.7, 11.8, 12.7].map(Cell.number))
        let sheet = Worksheet(id: 0, name: "Cycles", rowCount: cycles.count, columns: [column, sample])
        let workbook = Workbook(name: sheet.name, sheets: [sheet])
        let command = "NPLOT C1 * C1 C2 * C2;\nBINNED"
        let result = try SessionCommands.execute(command + ".", workbook: workbook, sheetID: sheet.id)
        XCTAssertNil(result.issue)
        let plots = result.reports.flatMap { BinnedScatterPlot.plots(in: $0.minitabTables ?? []).map(\.plot) }
        XCTAssertEqual(plots.count, 2)
        let plot = try XCTUnwrap(plots.first)
        let samplePlot = try XCTUnwrap(plots.last)
        XCTAssertEqual([plot.x.lower, plot.y.lower], [11, 11])
        XCTAssertEqual([plot.x.step, plot.y.step], [0.2, 0.2])
        XCTAssertEqual([plot.x.count, plot.y.count], [9, 9])
        XCTAssertEqual(plot.bins.map(\.x), Array(0..<9))
        XCTAssertEqual(plot.bins.map(\.y), Array(0..<9))
        XCTAssertEqual(plot.bins.map(\.count), [1, 3, 3, 6, 4, 3, 1, 1, 2])
        XCTAssertEqual(samplePlot.x.lower, 10.8)
        XCTAssertEqual(samplePlot.x.step, 0.4)
        XCTAssertEqual(samplePlot.x.count, 5)

        let shared = try SessionCommands.execute(command + ";\nGRADIENT;\nDIVERGING;\nSAME 1 2.",
                                                 workbook: workbook, sheetID: sheet.id)
        XCTAssertNil(shared.issue)
        let sharedPlots = shared.reports.flatMap { BinnedScatterPlot.plots(in: $0.minitabTables ?? []).map(\.plot) }
        XCTAssertEqual(sharedPlots.count, 2)
        XCTAssertTrue(sharedPlots.allSatisfy { $0.x.lower == 11 && $0.x.step == 0.2 && $0.x.count == 9 })
        XCTAssertTrue(sharedPlots.allSatisfy { $0.y.lower == 11 && $0.y.step == 0.2 && $0.y.count == 9 })
    }

    func testOversizedCrossProductStopsBeforeBuildingGraphs() throws {
        let book = try DelimitedWorkbook.read(Data("X,Y\n1,2".utf8), name: "Large")
        let ys = Array(repeating: "C2", count: 232).joined(separator: " ")
        let xs = Array(repeating: "C1", count: 232).joined(separator: " ")
        var checks = 0
        let result = try SessionCommands.execute("NPLOT (\(ys))*(\(xs));\nBINNED.", workbook: book, sheetID: 0) {
            checks += 1
            if checks > 54_000 { throw CancellationError() }
        }
        XCTAssertTrue(result.issue?.contains("Значения выходят за числовой диапазон расчёта") == true)
        XCTAssertTrue(result.reports.isEmpty)
        XCTAssertGreaterThan(checks, 52_600)
        XCTAssertLessThan(checks, 54_000)
    }

    func testBinnedCommandAcceptsPairsAndColorVariable() throws {
        let book = try DelimitedWorkbook.read(
            Data("X,Y,Color\n0,0,2\n1,1,4\n1,1,6\n2,4,8\n1,1,\n100,100,".utf8), name: "Bins"
        )
        let result = try SessionCommands.execute("NPLOT C2*C1;\nBINNED;\nMEAN C3;\nGRADIENT;\nSEQUENTIAL 1.",
                                                 workbook: book, sheetID: 0)
        XCTAssertNil(result.issue)
        XCTAssertEqual(result.reports.count, 1)
        XCTAssertEqual(result.reports.first?.minitabSourceColumns, ["C2", "C1", "C3"])
        let plot = try XCTUnwrap(BinnedScatterPlot.plots(in: result.reports.first?.minitabTables ?? []).first?.plot)
        XCTAssertEqual(plot.observations, 4)
        XCTAssertEqual([plot.x.upper, plot.y.upper], [2, 4])
        XCTAssertEqual(plot.bins.first { $0.count == 2 }?.value, 5)
        XCTAssertEqual(plot.gradient, .ascending)
        XCTAssertEqual(plot.colorRange, 2...8)
    }

    func testGroupedPairsShareRequestedScalesAndSurviveMPX() throws {
        let book = try DelimitedWorkbook.read(
            Data("X,Y,Z,Group,Shift\n1,1,10,A,Day\n10,2,20,A,Night\n100,3,30,B,Night\n100,3,30,,Night".utf8),
            name: "Panels")
        let command = """
        NPLOT (C2 C3)*C1;
          BINNED;
          MULTIPLE C4 C5;
          INDEPENDENT;
          SCALE 1;
          LOGSK 10;
          GRADIENT;
          SAME 1 2 3.
        """
        let result = try SessionCommands.execute(command, workbook: book, sheetID: 0)
        XCTAssertNil(result.issue)
        XCTAssertEqual(result.reports.count, 2)
        let panels = result.reports.flatMap { BinnedScatterPlot.plots(in: $0.minitabTables ?? []).map(\.plot) }
        XCTAssertEqual(panels.count, 10)
        XCTAssertTrue(panels.allSatisfy { $0.x.logBase == 10 && $0.x.step == 0.5 && $0.x.count == 4 })
        XCTAssertTrue(panels.allSatisfy { $0.y.lower == 0 && $0.y.step == 10 && $0.y.count == 3 })
        XCTAssertTrue(panels.allSatisfy { $0.colorRange == 1...2 })
        XCTAssertTrue(panels.contains { $0.panel == "Group = —" })
        let project = SigmaProject(workbook: result.workbook, runs: result.reports)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: url) }
        try MinitabProjectWriting.encode(project).write(to: url)
        let reopened = try WorkbookReading.openProject(url)
        XCTAssertEqual(reopened.runs.map(\.minitabTables), result.reports.map(\.minitabTables))
        XCTAssertEqual(reopened.workbook.sheets.first?.columns.map(\.values), book.sheets.first?.columns.map(\.values))
    }

    func testPublishedDebtAndDiamonds() throws {
        let root = ProcessInfo.processInfo.environment["MINITAB_BINNED_SCATTER_SAMPLES"]
            ?? NSHomeDirectory() + "/Documents/REA/Minitab-22/20261125-analysis-components/binned-scatterplot"
        let cases = [
            ("Debt", "GRADIENT;\nSEQUENTIAL 1.", [82, 100], 108376, 6217,
             "c4d77a1dcf850064e4358d1f900a52de14ef6e8eaed0f7109d4bc4579c6ad734"),
            ("Diamonds", "MEAN C3.", [97, 94], 53940, 1821,
             "d756fbd70fec70f38b9bbd5f0c27c95bf3ab56a999f68b75feec9cee6b5d9d81"),
        ]
        for (name, options, shape, observations, occupied, digest) in cases {
            let url = URL(fileURLWithPath: root).appendingPathComponent(name + ".MWX")
            guard FileManager.default.fileExists(atPath: url.path) else { throw XCTSkip("Missing \(url.lastPathComponent)") }
            let book = try WorkbookReading.read(url)
            let result = try SessionCommands.execute("NPLOT C2*C1;\nBINNED;\n" + options,
                                                     workbook: book, sheetID: book.sheets[0].id)
            XCTAssertNil(result.issue, name)
            let plot = try XCTUnwrap(BinnedScatterPlot.plots(in: result.reports.first?.minitabTables ?? []).first?.plot, name)
            XCTAssertEqual([plot.x.count, plot.y.count], shape, name)
            XCTAssertEqual(plot.observations, observations, name)
            XCTAssertEqual(plot.bins.count, occupied, name)
            let payload = plot.bins.map {
                let total = name == "Debt" ? $0.count : Int((($0.value ?? 0) * Double($0.count)).rounded())
                return "\($0.x),\($0.y),\($0.count),\(total)\n"
            }.joined()
            let hash = SHA256.hash(data: Data(payload.utf8)).map { String(format: "%02x", $0) }.joined()
            XCTAssertEqual(hash, digest, name)
        }
    }
}
