import XCTest
import CryptoKit
@testable import SigmaCore

final class GraphBuilderTests: XCTestCase {
    func testCountHeatmapUsesNativeSyntaxAndPreservesSavedCommands() throws {
        let book = try DelimitedWorkbook.read(Data("Row,Column\nA,X\nA,X\nB,Y".utf8), name: "Counts")
        let sheet = try XCTUnwrap(book.sheets.first)
        var input = GraphBuilder.Input()
        input.columns = [.secondCategory: ["C1"], .category: ["C2"]]
        let command = "HMAP;\nRVARIABLE C1;\nCVARIABLE C2"
        XCTAssertEqual(input.command(for: .heatmap, in: sheet), command + ".")

        let native = try SessionCommands.execute(command + ".", workbook: book, sheetID: sheet.id)
        let previous = try SessionCommands.execute(command + ";\nN.", workbook: book, sheetID: sheet.id)
        XCTAssertNil(native.issue)
        XCTAssertNil(previous.issue)
        let report = try XCTUnwrap(native.reports.first)
        let heatmap = try XCTUnwrap(report.minitabGraphs?.first?.heatmap)
        XCTAssertEqual(heatmap.tiles.map(\.value).sorted(), [1, 2])
        XCTAssertEqual(heatmap, previous.reports.first?.minitabGraphs?.first?.heatmap)
        let saved = try XCTUnwrap(report.minitabCommandLines)
        XCTAssertFalse(saved.contains("N;\n"))
        let repeated = try SessionCommands.execute(saved.joined(), workbook: book, sheetID: sheet.id)
        XCTAssertNil(repeated.issue)
        XCTAssertEqual(heatmap, repeated.reports.first?.minitabGraphs?.first?.heatmap)
    }

    func testGraphHelpExamplesProduceResults() throws {
        let book = try DelimitedWorkbook.read(Data("X,Y,Z,Group\n1,1,5,A\n2,1,6,B\n3,2,7,A\n4,2,8,B\n".utf8), name: "Graph help")
        let examples = [
            "PLOT C2*C1;\n  SYMBOL C4;\n  TYPE 2 3;\n  COLOR 25 74;\n  REGRESS C4.",
            "PLOT C2*C1;\n  SYMBOL C4;\n  TYPE 2 3;\n  COLOR 25 74;\n  SIZE 1 2;\n  REGRESS C4.",
            "MARGPLOT C2 * C1;\n  OPTION 1;\n  SYMBOL;\n  TYPE 2;\n  COLOR 25;\n  SIZE 1.5.",
            "PLTX C3*C2*C1;\n  SYMBOL C4;\n  TYPE 2 3;\n  COLOR 25 74;\n  SIZE 1.5.",
            "SURFACEPLOT C3*C2*C1;\n  SFIT;\n  SYMBOL;\n  TYPE 2;\n  COLOR 25."
        ]
        for command in examples {
            let result = try SessionCommands.execute(command, workbook: book, sheetID: 0)
            XCTAssertNil(result.issue, command)
            XCTAssertFalse(result.reports.isEmpty, command)
        }
    }

    func testScatterSymbolSettingsReachPlotBeforeRegression() throws {
        let book = try DelimitedWorkbook.read(Data("X,Y,Group,Colors\n1,3,B,25\n2,4,A,74\n3,6,B,25\n4,8,A,74\n".utf8), name: "Styles")
        let sheet = try XCTUnwrap(book.sheets.first)
        var original = GraphBuilder.Input()
        original.columns = [.x: ["C1"], .response: ["C2"], .group: ["C3"]]
        original.fittedLine = true
        var saved = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(original)) as? [String: Any])
        saved["symbolTypes"] = "2 3"
        saved["symbolColors"] = "C4"
        saved["symbolSizes"] = "1 2"
        let input = try JSONDecoder().decode(GraphBuilder.Input.self, from: JSONSerialization.data(withJSONObject: saved))
        let command = try XCTUnwrap(input.command(for: .scatter, in: sheet))
        XCTAssertTrue(command.contains("SYMBOL C3;\nTYPE 2 3;\nCOLOR C4;\nSIZE 1.0 2.0;\nREGRESS C3"), command)
        let result = try SessionCommands.execute(command, workbook: book, sheetID: sheet.id)
        XCTAssertNil(result.issue)
        let plot = try XCTUnwrap(result.reports.first?.minitabTables.flatMap(MarginalPlot.init(tables:)))
        XCTAssertEqual(plot.pointSymbols?.map(\.type), [3, 2, 3, 2])
        XCTAssertEqual(plot.pointSymbols?.map(\.color), [74, 25, 74, 25])
        XCTAssertFalse(plot.regressionLines.isEmpty)
        XCTAssertEqual(try JSONDecoder().decode(GraphBuilder.Input.self, from: JSONEncoder().encode(input)), input)
        for unsafe in ["2; DELETE C1", "C999", "C3", "1.5"] {
            XCTAssertThrowsError(try GraphBuilder.symbolCommands(types: unsafe, colors: nil, sizes: nil, sheet: sheet), unsafe)
        }
        XCTAssertEqual(try GraphBuilder.symbolCommands(types: " 2 3 ", colors: "c4", sizes: "1,5 2", sheet: sheet),
                       ["TYPE 2 3", "COLOR C4", "SIZE 1.5 2.0"])
        XCTAssertEqual(try GraphBuilder.scatterDisplayCommands(groups: [], fittedLine: false, types: "2 3", colors: nil, sizes: nil, sheet: sheet), ["SYMBOL", "TYPE 2 3"])
        XCTAssertEqual(try GraphBuilder.scatterDisplayCommands(groups: [], fittedLine: false, types: nil, colors: nil, sizes: nil, sheet: sheet), [])
        XCTAssertThrowsError(try GraphBuilder.scatterDisplayCommands(groups: ["C999"], fittedLine: false, types: nil, colors: nil, sizes: nil, sheet: sheet))
        for unsafe in ["1; DELETE C1", "nan", "inf", "C3", "C999"] {
            XCTAssertThrowsError(try GraphBuilder.symbolCommands(types: nil, colors: nil, sizes: unsafe, sheet: sheet), unsafe)
        }
        var invalid = input
        invalid.symbolTypes = "2; DELETE C1"
        XCTAssertNil(invalid.command(for: .scatter, in: sheet))
        let old = try JSONDecoder().decode(GraphBuilder.Input.self, from: JSONEncoder().encode(original))
        XCTAssertNil(old.symbolTypes)
        XCTAssertNil(old.symbolColors)
        XCTAssertNil(old.symbolSizes)
    }

    func testDateMeasurementsReachCategoryAndLineCommands() throws {
        let sheet = Worksheet(id: 0, name: "Dates", rowCount: 4, columns: [
            Column(id: "C1", name: "Date", kind: .dateSerial, values: [.number(46000), .number(46001), .number(46002), .number(46003)]),
            Column(id: "C2", name: "Group", kind: .text, values: [.text("A"), .text("B"), .text("A"), .text("B")]),
            Column(id: "C3", name: "Category", kind: .text, values: [.text("X"), .text("Y"), .text("X"), .text("Y")])
        ])
        let book = Workbook(name: sheet.name, sheets: [sheet])

        let candidates = GraphBuilder.candidates(columns: sheet.columns)
        for kind in [GraphBuilder.Kind.box, .interval, .individual, .line] {
            var input = try XCTUnwrap(candidates[kind], kind.rawValue)
            XCTAssertEqual(input.columns[.measurements], ["C1"])
            input.statistic = .median
            input.confidence = 90
            let command = try XCTUnwrap(input.command(for: kind, in: sheet))
            if kind == .line { XCTAssertEqual(command, "LPLOT MEDIAN(C1) * C2;\nGROUP C3.") }
            if kind == .interval { XCTAssertTrue(command.contains("CIBAR 90")) }
            let output = try SessionCommands.execute(command, workbook: book, sheetID: sheet.id)
            XCTAssertNil(output.issue, command)
            XCTAssertEqual(output.reports.count, 1)
            var changed = sheet
            changed.columns[0].kind = .text
            XCTAssertNil(input.command(for: kind, in: changed))
        }
        XCTAssertNil(candidates[.histogram])
        let mixed = GraphBuilder.candidates(columns: sheet.columns + [
            Column(id: "C4", name: "Value", kind: .numeric, values: [.number(10)])
        ])
        XCTAssertEqual(mixed[.box]?.columns[.measurements], ["C4"])
        var interval = try XCTUnwrap(candidates[.interval])
        for value in [0, 1, 99.99, 100, Double.nan] {
            interval.confidence = value
            XCTAssertEqual(interval.command(for: .interval, in: sheet) != nil, value == 1 || value == 99.99)
        }
    }

    func testGalleryCandidatesExecuteAgainstTheSameWorksheet() throws {
        let data = """
        Quality,Time,Temp,Operator,Shift
        1,24,350,A,Day
        2,25,360,B,Night
        3,26,350,A,Night
        4,27,380,B,Day
        6,28,365,A,Day
        8,29,375,B,Night
        3,30,380,A,Day
        7,31,385,B,Night
        """
        let book = try DelimitedWorkbook.read(Data(data.utf8), name: "Graph data")
        let sheet = book.sheets[0]
        let candidates = GraphBuilder.candidates(columns: sheet.columns)
        XCTAssertEqual(Set(candidates.keys), Set(GraphBuilder.Kind.allCases))
        for kind in GraphBuilder.Kind.allCases {
            let input = try XCTUnwrap(candidates[kind])
            let command = try XCTUnwrap(input.command(for: kind, in: sheet))
            let output = try SessionCommands.execute(command, workbook: book, sheetID: sheet.id)
            XCTAssertNil(output.issue, command)
            XCTAssertFalse(output.reports.isEmpty, command)
            XCTAssertEqual(output.workbook, book, command)
            XCTAssertEqual(output.history.count, 1, command)
        }
        XCTAssertNil(GraphBuilder.candidates(columns: [sheet.columns[3]])[.scatter])
        var input = try XCTUnwrap(candidates[.scatter])
        input.fittedLine = true
        let fittedCommand = try XCTUnwrap(input.command(for: .scatter, in: sheet))
        let fitted = try SessionCommands.execute(fittedCommand, workbook: book, sheetID: sheet.id)
        let tables = try XCTUnwrap(fitted.reports.first?.minitabTables)
        let plot = try XCTUnwrap(MarginalPlot(tables: tables))
        XCTAssertTrue(plot.showsSymbols)
        XCTAssertFalse(plot.regressionLines.isEmpty)
        input.columns[.x] = ["C5"]
        XCTAssertNil(input.command(for: .scatter, in: sheet))
    }

    func testBinnedGraphBuilderUsesOptionalColorMean() throws {
        let book = try DelimitedWorkbook.read(Data("X,Y,Color,Group\n0,0,2,A\n1,1,4,A\n1,1,6,B\n2,4,8,B".utf8), name: "Bins")
        let sheet = book.sheets[0]
        var input = GraphBuilder.Input()
        input.columns = [.response: ["C2"], .x: ["C1"], .summary: ["C3"]]
        let restored = try JSONDecoder().decode(GraphBuilder.Input.self, from: JSONEncoder().encode(input))
        let command = try XCTUnwrap(restored.command(for: .binned, in: sheet))
        XCTAssertTrue(command.contains("MEAN C3"))
        let output = try SessionCommands.execute(command, workbook: book, sheetID: sheet.id)
        XCTAssertNil(output.issue)
        let plot = try XCTUnwrap(BinnedScatterPlot.plots(in: output.reports.first?.minitabTables ?? []).first?.plot)
        XCTAssertEqual(plot.bins.first { $0.count == 2 }?.value, 5)
        input.columns[.summary] = ["C1"]
        let sameAxis = try XCTUnwrap(input.command(for: .binned, in: sheet))
        XCTAssertTrue(sameAxis.contains("MEAN C1"))
        XCTAssertNil(try SessionCommands.execute(sameAxis, workbook: book, sheetID: sheet.id).issue)
        input.columns[.summary] = ["C4"]
        XCTAssertNil(input.command(for: .binned, in: sheet))
        input.columns[.summary] = []
        let frequency = try XCTUnwrap(input.command(for: .binned, in: sheet))
        XCTAssertFalse(frequency.contains("MEAN"))
    }

    func testBinnedGraphBuilderRestoresScaleAndGradientOptions() throws {
        let book = try DelimitedWorkbook.read(Data("X,Y,Color\n1,1,2\n10,10,4\n100,100,6".utf8), name: "Log bins")
        let sheet = book.sheets[0]
        var input = GraphBuilder.Input()
        input.columns = [.response: ["C2"], .x: ["C1"], .summary: ["C3"]]
        let decoder = JSONDecoder()
        let legacy = try JSONEncoder().encode(input)
        let old = try decoder.decode(GraphBuilder.Input.self, from: legacy)
        XCTAssertFalse(try XCTUnwrap(old.command(for: .binned, in: sheet)).contains("LOGSK"))
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: legacy) as? [String: Any])
        json["binnedOptions"] = ["logX": true, "logY": true, "gradient": 1, "center": ""]
        input = try decoder.decode(GraphBuilder.Input.self, from: JSONSerialization.data(withJSONObject: json))
        let restored = try decoder.decode(GraphBuilder.Input.self, from: JSONEncoder().encode(input))
        let command = try XCTUnwrap(restored.command(for: .binned, in: sheet))
        XCTAssertTrue(command.contains("SCALE 1;\nLOGSK 10"))
        XCTAssertTrue(command.contains("SCALE 2;\nLOGSK 10"))
        XCTAssertTrue(command.contains("SEQUENTIAL 1"))
        let output = try SessionCommands.execute(command, workbook: book, sheetID: sheet.id)
        XCTAssertNil(output.issue)
        let plot = try XCTUnwrap(BinnedScatterPlot.plots(in: output.reports.first?.minitabTables ?? []).first?.plot)
        XCTAssertEqual(plot.x.logBase, 10)
        XCTAssertEqual(plot.y.logBase, 10)
        XCTAssertEqual(plot.gradient, .ascending)
        let negative = try DelimitedWorkbook.read(Data("X,Y,Color\n-1,1,2\n10,10,4\n100,100,6".utf8), name: "Invalid log")
        let rejected = try SessionCommands.execute(command, workbook: negative, sheetID: negative.sheets[0].id)
        XCTAssertNotNil(rejected.issue)
        XCTAssertTrue(rejected.reports.isEmpty)
        json["binnedOptions"] = ["logX": false, "logY": false, "gradient": 0, "center": "3,5"]
        let centered = try decoder.decode(GraphBuilder.Input.self, from: JSONSerialization.data(withJSONObject: json))
        XCTAssertTrue(try XCTUnwrap(centered.command(for: .binned, in: sheet)).contains("DIVERGING 3.5"))
        json["binnedOptions"] = ["logX": false, "logY": false, "gradient": 0, "center": "не число"]
        let invalid = try decoder.decode(GraphBuilder.Input.self, from: JSONSerialization.data(withJSONObject: json))
        XCTAssertNil(invalid.command(for: .binned, in: sheet))
    }

    func testBinnedGraphBuilderGroupsAndSharedScales() throws {
        let data = "X,Y,Z,Group,Shift\n1,1,10,A,Day\n10,2,20,A,Night\n100,3,30,B,Night\n100,3,30,,Night"
        let book = try DelimitedWorkbook.read(Data(data.utf8), name: "Grouped")
        let sheet = book.sheets[0]
        var input = GraphBuilder.Input()
        input.columns = [.response: ["C2", "C3"], .x: ["C1"], .group: ["C4", "C5"]]
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(input)) as? [String: Any])
        let decoder = JSONDecoder()
        json["binnedOptions"] = ["logX": false, "logY": false, "gradient": 0, "center": ""]
        let previous = try decoder.decode(GraphBuilder.Input.self, from: JSONSerialization.data(withJSONObject: json))
        let defaultCommand = try XCTUnwrap(previous.command(for: .binned, in: sheet))
        XCTAssertTrue(defaultCommand.contains("MULTIPLE C4 C5"))
        XCTAssertFalse(defaultCommand.contains("INDEPENDENT"))
        XCTAssertFalse(defaultCommand.contains("SAME"))
        let combined = try SessionCommands.execute(defaultCommand, workbook: book, sheetID: sheet.id)
        XCTAssertNil(combined.issue)
        XCTAssertEqual(combined.reports.count, 2)
        XCTAssertEqual(combined.reports.flatMap { BinnedScatterPlot.plots(in: $0.minitabTables ?? []) }.count, 8)
        json["binnedOptions"] = ["logX": false, "logY": false, "gradient": 0, "center": "",
                                  "independent": true, "sameX": true, "sameY": true, "sameGradient": true]
        let saved = try decoder.decode(GraphBuilder.Input.self, from: JSONSerialization.data(withJSONObject: json))
        let restored = try decoder.decode(GraphBuilder.Input.self, from: JSONEncoder().encode(saved))
        let command = try XCTUnwrap(restored.command(for: .binned, in: sheet))
        XCTAssertTrue(command.contains("MULTIPLE C4 C5;\nINDEPENDENT"))
        XCTAssertTrue(command.contains("SAME 1 2 3"))
        let result = try SessionCommands.execute(command, workbook: book, sheetID: sheet.id)
        XCTAssertNil(result.issue)
        XCTAssertEqual(result.reports.count, 2)
        let panels = result.reports.flatMap { BinnedScatterPlot.plots(in: $0.minitabTables ?? []).map(\.plot) }
        XCTAssertEqual(panels.count, 10)
        XCTAssertTrue(panels.allSatisfy { $0.y.lower == 0 && $0.y.step == 10 && $0.y.count == 3 })
        XCTAssertTrue(panels.allSatisfy { $0.colorRange == 1...2 })
    }

    func testBinnedGraphBuilderPairsAndAllCombinations() throws {
        let data = "X1,Y1,Y2,X2\n1,2,3,4\n2,3,4,5\n3,4,5,6"
        let book = try DelimitedWorkbook.read(Data(data.utf8), name: "Pairs")
        let sheet = book.sheets[0]
        var input = GraphBuilder.Input()
        input.columns = [.response: ["C2", "C3"], .x: ["C1", "C4"]]
        let paired = try XCTUnwrap(input.command(for: .binned, in: sheet))
        let pairResult = try SessionCommands.execute(paired, workbook: book, sheetID: sheet.id)
        XCTAssertNil(pairResult.issue)
        XCTAssertEqual(pairResult.reports.map(\.minitabSourceColumns), [["C2", "C1"], ["C3", "C4"]])
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(input)) as? [String: Any])
        json["binnedOptions"] = ["logX": false, "logY": false, "gradient": 0, "center": "", "allPairs": true]
        let all = try JSONDecoder().decode(GraphBuilder.Input.self, from: JSONSerialization.data(withJSONObject: json))
        let allCommand = try XCTUnwrap(all.command(for: .binned, in: sheet))
        let allResult = try SessionCommands.execute(allCommand, workbook: book, sheetID: sheet.id)
        XCTAssertNil(allResult.issue)
        XCTAssertEqual(allResult.reports.map(\.minitabSourceColumns), [
            ["C2", "C1"], ["C2", "C4"], ["C3", "C1"], ["C3", "C4"]
        ])
        input.columns[.x] = ["C1"]
        let legacy = try XCTUnwrap(input.command(for: .binned, in: sheet))
        XCTAssertEqual(try SessionCommands.execute(legacy, workbook: book, sheetID: sheet.id).reports.count, 2)
        input.columns[.response] = ["C2"]
        input.columns[.x] = ["C1", "C4"]
        XCTAssertNil(input.command(for: .binned, in: sheet))
        input.columns[.response] = ["C1"]
        input.columns[.x] = ["C1"]
        let sameColumn = try XCTUnwrap(input.command(for: .binned, in: sheet))
        XCTAssertNil(try SessionCommands.execute(sameColumn, workbook: book, sheetID: sheet.id).issue)
        input.columns[.response] = ["C2", "C2"]
        XCTAssertNotNil(input.command(for: .binned, in: sheet))
        let dates = Worksheet(id: 0, name: "Dates", rowCount: 3, columns: [
            Column(id: "C1", name: "Date", kind: .dateSerial, values: [.number(1), .number(2), .number(3)]),
            Column(id: "C2", name: "Y", kind: .numeric, values: [.number(1), .number(2), .number(3)])
        ])
        input.columns = [.response: ["C2"], .x: ["C1"]]
        XCTAssertNil(input.command(for: .binned, in: dates))
    }

    func testBinnedGraphBuilderAcceptsMoreThanEightAxisVariables() throws {
        let header = (["X"] + (1...9).map { "Y\($0)" }).joined(separator: ",")
        let rows = (1...3).map { row in (0...9).map { String(row + $0) }.joined(separator: ",") }
        let book = try DelimitedWorkbook.read(Data(([header] + rows).joined(separator: "\n").utf8), name: "Many pairs")
        let sheet = try XCTUnwrap(book.sheets.first)
        var input = GraphBuilder.Input()
        input.columns = [.response: (2...10).map { "C\($0)" }, .x: ["C1"]]
        let command = try XCTUnwrap(input.command(for: .binned, in: sheet))
        let paired = try SessionCommands.execute(command, workbook: book, sheetID: sheet.id)
        XCTAssertNil(paired.issue)
        XCTAssertEqual(paired.reports.count, 9)
        XCTAssertEqual(paired.reports.map(\.minitabSourceColumns), (2...10).map { ["C\($0)", "C1"] })
        var options = GraphBuilder.BinnedOptions()
        options.allPairs = true
        input.binnedOptions = options
        input.columns[.x] = (1...9).map { "C\($0)" }
        let allCommand = try XCTUnwrap(input.command(for: .binned, in: sheet))
        let all = try SessionCommands.execute(allCommand, workbook: book, sheetID: sheet.id)
        XCTAssertNil(all.issue)
        XCTAssertEqual(all.reports.count, 81)
        XCTAssertEqual(all.reports.last?.minitabSourceColumns, ["C10", "C9"])
    }

    func testBinnedGraphBuilderKeepsRepeatedAxesInPairOrder() throws {
        let data = "X1,X2,Y1,Y2,Group\n1,4,7,10,A\n2,5,8,11,B\n3,6,9,12,A"
        let book = try DelimitedWorkbook.read(Data(data.utf8), name: "Repeated pairs")
        let sheet = book.sheets[0]
        var input = GraphBuilder.Input()
        input.columns = [.response: ["C3", "C4", "C3"], .x: ["C1", "C2", "C1"], .group: ["C5"]]
        let restored = try JSONDecoder().decode(GraphBuilder.Input.self, from: JSONEncoder().encode(input))
        let command = try XCTUnwrap(restored.command(for: .binned, in: sheet))
        let output = try SessionCommands.execute(command, workbook: book, sheetID: sheet.id)
        XCTAssertNil(output.issue)
        XCTAssertEqual(output.reports.map(\.minitabSourceColumns), [
            ["C3", "C1", "C5"], ["C4", "C2", "C5"], ["C3", "C1", "C5"]
        ])
        XCTAssertEqual(output.reports.map { BinnedScatterPlot.plots(in: $0.minitabTables ?? []).count }, [2, 2, 2])
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: url) }
        try MinitabProjectWriting.encode(SigmaProject(workbook: book, runs: output.reports)).write(to: url)
        XCTAssertEqual(try WorkbookReading.openProject(url).runs.map(\.minitabTables), output.reports.map(\.minitabTables))

        input.columns[.group] = ["C5", "C5"]
        XCTAssertNil(input.command(for: .binned, in: sheet))
        input.columns = [.response: ["C3", "C3"], .x: ["C1"]]
        XCTAssertNil(input.command(for: .scatter, in: sheet))
    }

    func testBinnedGraphBuilderReproducesDiamondsMean() throws {
        let root = ProcessInfo.processInfo.environment["MINITAB_BINNED_SCATTER_SAMPLES"]
            ?? NSHomeDirectory() + "/Documents/REA/Minitab-22/20261125-analysis-components/binned-scatterplot"
        let url = URL(fileURLWithPath: root).appendingPathComponent("Diamonds.MWX")
        guard FileManager.default.fileExists(atPath: url.path) else { throw XCTSkip("Missing Diamonds.MWX") }
        let book = try WorkbookReading.read(url)
        let sheet = try XCTUnwrap(book.sheets.first)
        var input = GraphBuilder.Input()
        input.columns = [.response: ["C2"], .x: ["C1"], .summary: ["C3"]]
        let command = try XCTUnwrap(input.command(for: .binned, in: sheet))
        let output = try SessionCommands.execute(command, workbook: book, sheetID: sheet.id)
        XCTAssertNil(output.issue)
        let plot = try XCTUnwrap(BinnedScatterPlot.plots(in: output.reports.first?.minitabTables ?? []).first?.plot)
        XCTAssertEqual([plot.x.count, plot.y.count], [97, 94])
        XCTAssertEqual(plot.observations, 53940)
        XCTAssertEqual(plot.bins.count, 1821)
        let payload = plot.bins.map { bin in
            let total = Int(((bin.value ?? 0) * Double(bin.count)).rounded())
            return "\(bin.x),\(bin.y),\(bin.count),\(total)\n"
        }.joined()
        let hash = SHA256.hash(data: Data(payload.utf8)).map { String(format: "%02x", $0) }.joined()
        XCTAssertEqual(hash, "d756fbd70fec70f38b9bbd5f0c27c95bf3ab56a999f68b75feec9cee6b5d9d81")
    }

    func testTableSummariesAreIndependentAndPreserveSavedSelections() throws {
        let data = "Group,Shift,Yield,Defects\nA,Day,1,6\nA,Day,2,7\nA,Day,4,8\nA,Day,*,*"
        let book = try DelimitedWorkbook.read(Data(data.utf8), name: "Table")
        let sheet = book.sheets[0]
        var input = GraphBuilder.Input()
        input.columns = [.secondCategory: ["C1"], .category: ["C2"], .summary: ["C3", "C4"]]
        input.tableStatistics = [.median]
        let decoder = JSONDecoder(), encoder = JSONEncoder()
        let legacy = try decoder.decode(GraphBuilder.Input.self, from: encoder.encode(input))
        XCTAssertNil(legacy.tableSummaries)
        XCTAssertEqual(legacy.tableSummary(for: "C3").statistics, [.median])
        XCTAssertEqual(legacy.tableSummary(for: "C4").statistics, [.median])

        var yield = GraphBuilder.TableSummary(statistics: [.percentile, .between])
        var defects = GraphBuilder.TableSummary(statistics: [.sum, .equal])
        yield.first = "1"
        yield.second = "2,0"
        defects.equalValues = "6 8"
        input.tableSummaries = ["C3": yield, "C4": defects]
        XCTAssertNil(input.command(for: .tabulated, in: sheet))
        yield.percentile = "25"
        input.tableSummaries?["C3"] = yield
        let saved = try decoder.decode(GraphBuilder.Input.self, from: encoder.encode(input))
        let command = try XCTUnwrap(saved.command(for: .tabulated, in: sheet))
        XCTAssertEqual(command.components(separatedBy: ";\n"), [
            "TABLE C1 C2", "ITABLE", "LAYOUT 1 1", "DMISSING C1 C2", "SUMS C4",
            "PERCENTILE 25.0 C3", "PBETWEEN 1.0 2.0 C3", "PEQUAL 6.0 8.0 C4", "COUNTS."
        ])
        let result = try SessionCommands.execute(command, workbook: book, sheetID: sheet.id)
        XCTAssertNil(result.issue)
        let tables = try XCTUnwrap(result.reports.first?.minitabTables)
        XCTAssertEqual(tables.count, 5)
        for (table, expected) in zip(tables, [21, 1, 200 / 3.0, 200 / 3.0, 4]) {
            XCTAssertEqual(try XCTUnwrap(table.rows.first?[1].number), expected, accuracy: 1e-12)
        }
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".MPX")
        defer { try? FileManager.default.removeItem(at: file) }
        try MinitabProjectWriting.encode(SigmaProject(workbook: result.workbook, runs: result.reports)).write(to: file)
        let restored = try XCTUnwrap(WorkbookReading.openProject(file).runs.first)
        XCTAssertEqual(restored.worksheetID, sheet.id)
        XCTAssertEqual(restored.minitabTables, tables)
    }
}
