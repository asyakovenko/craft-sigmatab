import XCTest
import CryptoKit
@testable import SigmaCore

final class BinnedScatterPlotTests: XCTestCase {
    func testNativeFrequencyPanelUsesStoredMidpointsAndRejectsInvalidBins() throws {
        let json = #"""
        {"Outputs":[{"Data":{"ClassId":1384,"Type":"binned_scatterplot","Title":"Panel",
        "Legend":{"Title":"N"},"ZAxis":null,"XAxis":{"Title":"X","Type":0},"YAxis":{"Title":"Y","Type":0},
        "ColorAxis":{"GradientType":0,"Range":{"Min":1,"Max":4}},
        "Series":{"ClassId":1386,"XBins":{"Start":11,"Interval":0.2,"Count":9},
        "YBins":{"Start":-2,"Interval":1,"Count":3},
        "BinStatistics":[{"XMid":11.1,"YMid":0.5,"Statistic":1},{"XMid":11.3,"YMid":-1.5,"Statistic":4}]}}}]}
        """#
        func read(_ source: String, budget: inout Int) throws -> [BinnedScatterPlot] {
            let output = try MinitabProjectOutput.decode(Data(source.utf8))
            let result = output.results(budget: &budget) { _ in nil }
            return BinnedScatterPlot.plots(in: result.tables).map(\.plot)
        }
        var budget = 23
        let plot = try XCTUnwrap(read(json, budget: &budget).first)
        XCTAssertEqual(budget, 0)
        XCTAssertEqual(plot.panel, "Panel")
        XCTAssertEqual(plot.x.label, "X")
        XCTAssertEqual(plot.y.label, "Y")
        XCTAssertEqual(plot.bins.map(\.x), [0, 1])
        XCTAssertEqual(plot.bins.map(\.y), [2, 0])
        XCTAssertEqual(plot.bins.map(\.count), [1, 4])
        XCTAssertEqual(plot.colorRange, 1...4)
        for (title, subtitle, expected) in [
            ("", "C1 = 1", "C1 = 1"), ("", "Group A", "Group A"),
            ("Panel", "Group A", "Panel · Group A"), ("Panel", "", "Panel"), ("", "", nil)
        ] {
            let source = json.replacingOccurrences(of: #""Title":"Panel""#,
                with: #""Title":"\#(title)","Subtitle":"\#(subtitle)""#)
            var available = 23
            let panel = try XCTUnwrap(read(source, budget: &available).first)
            XCTAssertEqual(panel.panel, expected)
            XCTAssertEqual(panel.bins.map(\.count), plot.bins.map(\.count))
            XCTAssertEqual(available, 0)
        }
        let mean = json.replacingOccurrences(of: #""N""#, with: #""Mean""#)
            .replacingOccurrences(of: #""Statistic":4"#, with: #""Statistic":3.5"#)
            .replacingOccurrences(of: #""Series":"#, with: #""ExtraInfo":{"frequenciesByBin":[2,5]},"Series":"#)
        budget = 23
        let average = try XCTUnwrap(read(mean, budget: &budget).first)
        XCTAssertEqual(average.colorLabel, "Mean")
        XCTAssertEqual(average.bins.map(\.count), [2, 5])
        XCTAssertEqual(average.bins.map(\.value), [1, 3.5])
        XCTAssertEqual(average.observations, 7)
        for bad in ["[2]", "[2,5,1]", "[2,0]", "[1.5,2]", "null"] {
            budget = 23
            XCTAssertTrue(try read(mean.replacingOccurrences(of: "[2,5]", with: bad), budget: &budget).isEmpty)
            XCTAssertEqual(budget, 23)
        }
        let log = json.replacingOccurrences(of: #""Series":"#,
            with: #""ExtraInfo":{"xAxisTransform":"log","xAxisLogBase":10},"Series":"#)
        budget = 23
        let transformed = try XCTUnwrap(read(log, budget: &budget).first)
        XCTAssertEqual(transformed.x.logBase, 10)
        XCTAssertNil(transformed.y.logBase)
        XCTAssertEqual(transformed.x.value(at: 0), 1e11, accuracy: 0.001)
        budget = 23
        XCTAssertTrue(try read(log.replacingOccurrences(of: "10}", with: "1}"), budget: &budget).isEmpty)
        budget = 22
        XCTAssertTrue(try read(json, budget: &budget).isEmpty)
        XCTAssertEqual(budget, 22)
        for (key, value) in [("11.3", "11.2"), ("11.3", "13.1"), ("-1.5", "0.5"),
                             (#""Statistic":4"#, #""Statistic":1.5"#), (#""N""#, #""Mean""#), ("null", "{}")] {
            var invalid = json.replacingOccurrences(of: key, with: value)
            if key == "-1.5" { invalid = invalid.replacingOccurrences(of: "11.3", with: "11.1") }
            budget = 23
            XCTAssertTrue(try read(invalid, budget: &budget).isEmpty, key)
            XCTAssertEqual(budget, 23)
        }
    }

    func testNativeBinnedPanelsKeepLogScalesAndMeanFrequencies() throws {
        guard let root = ProcessInfo.processInfo.environment["MINITAB_SAMPLES"] else {
            throw XCTSkip("Set MINITAB_SAMPLES to verify the D55 reference project")
        }
        let file = URL(fileURLWithPath: root).appendingPathComponent(
            "releases/20261218_D54_D58_ACCEPTANCE/D54-D58-Graph-1218.MPX")
        let project = try WorkbookReading.openProject(file)
        let panels = project.runs.flatMap { BinnedScatterPlot.plots(in: $0.minitabTables ?? []).map(\.plot) }
        XCTAssertEqual(panels.count, 14)
        let groups = ["C8 = 1", "C8 = 2", "C8 = *", "C9 = 1", "C9 = 2"]
        XCTAssertEqual(panels.compactMap(\.panel), groups + groups + ["C2 = 1", "C2 = 2"])
        XCTAssertEqual(panels.compactMap { $0.x.logBase }, Array(repeating: 10.0, count: 10))
        XCTAssertTrue(panels.allSatisfy { $0.y.logBase == nil })
        let means = panels.filter { $0.colorLabel == "Mean" }
        XCTAssertEqual(means.map { $0.bins.map(\.count) }, [[1, 2, 2, 3, 1, 1, 2], [1, 2, 2, 4, 2]])
        XCTAssertEqual(means.map { $0.bins.compactMap(\.value) },
                       [[9, 7, 5, 20.0 / 3, 7, 3, 7.5], [22, 20.5, 18, 11, 18]])

        var legacy = project
        for i in legacy.runs.indices where legacy.runs[i].minitabCommandLines?.first?.hasPrefix("NPLOT ") == true {
            let tables = try XCTUnwrap(legacy.runs[i].minitabTables)
            legacy.runs[i].minitabGraphCommand?.previewVersion = 62
            let plots = BinnedScatterPlot.plots(in: tables)
            if plots.first?.plot.colorLabel == "Mean" {
                legacy.runs[i].minitabGraphs = plots.map { _ in MinitabProjectGraph(title: "") }
                legacy.runs[i].minitabTables = nil
            } else {
                for (index, _) in plots {
                    let axes = tables[index]
                    var rows = axes.rows
                    rows[0][4] = .missing
                    legacy.runs[i].minitabTables?[index] = .init(section: axes.section, title: axes.title,
                                                                headers: axes.headers, rows: rows)
                }
            }
        }
        let restored = try SigmaProject.decode(legacy.encode())
        XCTAssertTrue(restored == project)
        XCTAssertTrue(try SigmaProject.decode(restored.encode()) == restored)
        let first = try XCTUnwrap(legacy.runs.firstIndex { $0.minitabCommandLines?.first?.hasPrefix("NPLOT ") == true })
        var recent = project
        recent.runs[first].minitabGraphCommand?.previewVersion = 64
        recent.runs[first].minitabTables = recent.runs[first].minitabTables?.map {
            .init(section: $0.section, title: nil, headers: $0.headers, rows: $0.rows)
        }
        XCTAssertTrue(try SigmaProject.decode(recent.encode()) == project)
        let axes = try XCTUnwrap(recent.runs[first].minitabTables?.first)
        recent.runs[first].minitabTables?[0] = .init(section: axes.section, title: "Keep", headers: axes.headers, rows: axes.rows)
        XCTAssertEqual(try SigmaProject.decode(recent.encode()).runs[first].minitabTables, recent.runs[first].minitabTables)
        let extra = MinitabProjectTable(section: nil, title: "Keep", headers: ["X"], rows: [[.number(42)]])
        legacy.runs[first].minitabTables?.append(extra)
        let mixed = try SigmaProject.decode(legacy.encode())
        XCTAssertEqual(mixed.runs[first].minitabTables, legacy.runs[first].minitabTables)
    }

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
