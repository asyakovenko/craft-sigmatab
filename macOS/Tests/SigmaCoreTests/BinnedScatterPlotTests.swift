import XCTest
import CryptoKit
@testable import SigmaCore

final class BinnedScatterPlotTests: XCTestCase {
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
        let book = try DelimitedWorkbook.read(Data("X,Y,Color\n0,0,2\n1,1,4\n1,1,6\n2,4,8".utf8), name: "Bins")
        let result = try SessionCommands.execute("NPLOT C2*C1;\nBINNED;\nMEAN C3;\nGRADIENT;\nSEQUENTIAL 1.",
                                                 workbook: book, sheetID: 0)
        XCTAssertNil(result.issue)
        XCTAssertEqual(result.reports.count, 1)
        XCTAssertEqual(result.reports.first?.minitabSourceColumns, ["C2", "C1", "C3"])
        let plot = try XCTUnwrap(BinnedScatterPlot.plots(in: result.reports.first?.minitabTables ?? []).first?.plot)
        XCTAssertEqual(plot.observations, 4)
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
        XCTAssertTrue(panels.allSatisfy { $0.x.logBase == 10 && $0.y.lower == 1 && $0.y.upper == 30 })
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
