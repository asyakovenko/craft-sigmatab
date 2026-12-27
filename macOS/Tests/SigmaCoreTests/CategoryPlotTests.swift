import Foundation
import XCTest
import ZIPFoundation
@testable import SigmaCore

final class CategoryPlotTests: XCTestCase {
    func testLinkedBoxplotUsesOnlyVerifiedOutliersFromOriginalColumn() throws {
        let values = [-10, 1, 10, 0, 1, 5, 1, 1, 2, 1, -3, 1, 10, 1, -10].map { Cell.number(Double($0)) }
        var sheet = Worksheet(id: 1, name: "Trial", rowCount: values.count, columns: [
            Column(id: "C1", name: "Response", kind: .numeric, values: values),
            Column(id: "C2", name: "Other", kind: .numeric, values: [.number(0)])
        ])
        sheet.minitabIdentity = .init(uri: "/sheets/6/sheet", id: "sheet", columns: [:], columnOrder: ["C1", "C2"])
        let result = try SessionCommands.execute("BOXPLOT C1.", workbook: Workbook(name: "Trial", sheets: [sheet]), sheetID: 1)
        let plot = try XCTUnwrap(result.reports.first?.minitabGraphs?.first?.boxplots?.first)
        let doc = try MinitabCategoryPlotWriting.document(plot, title: "Box", base: "/commands/1", index: 0,
                                                         worksheetID: "", worksheetName: "Trial")
        var figure = try XCTUnwrap(doc.figure["Figure"] as? [String: Any])
        var models = try XCTUnwrap(figure["GraphModels"] as? [[String: Any]])
        var response = try XCTUnwrap(models[0]["NewModifiedYCol"] as? [String: Any])
        let link = "/sheets/6/sheet/Data/Columns/0"
        response["WorksheetVar"] = link
        response["WorksheetVarBody"] = link + "/WorksheetVarBody"
        let graphBytes = try JSONSerialization.data(withJSONObject: doc.graph)
        func group(_ source: Worksheet?) throws -> MinitabProjectGraph.Boxplot.Group? {
            models[0]["NewModifiedYCol"] = response
            figure["GraphModels"] = models
            var root = doc.figure
            root["Figure"] = figure
            let bytes = try JSONSerialization.data(withJSONObject: root)
            let graph = try XCTUnwrap(MinitabProjectOutput.linkedGraph(doc.graphPath, in: "commands/1", source: source) {
                $0.hasSuffix("/graph.json") ? graphBytes : bytes
            })
            return graph.boxplots?.first?.panels.first?.groups.first
        }
        XCTAssertNil(try group(nil))
        sheet.columns.swapAt(0, 1)
        let restored = try XCTUnwrap(group(sheet))
        XCTAssertEqual(restored.summary?.outliers, [-10, 10, 10, -10])
        XCTAssertEqual(restored.summary?.low, -3)
        XCTAssertEqual(restored.summary?.high, 5)
        sheet.columns[1].values[0] = .number(-11)
        XCTAssertNil(try group(sheet))
        sheet.columns[1].values[0] = .number(-10)
        response["WorksheetVarBody"] = "/sheets/7/sheet/Data/Columns/0/WorksheetVarBody"
        XCTAssertNil(try group(sheet))
    }

    func testBoxplotKeepsSummaryWhenSavedObservationsDisagree() throws {
        let book = try DelimitedWorkbook.read(Data("X\n1\n2\n3\n4\n".utf8), name: "Box")
        let result = try SessionCommands.execute("BOXPLOT C1.", workbook: book, sheetID: 0)
        XCTAssertNil(result.issue)
        let plot = try XCTUnwrap(result.reports.first?.minitabGraphs?.first?.boxplots?.first)
        let original = try XCTUnwrap(plot.panels.first?.groups.first)
        let document = try MinitabCategoryPlotWriting.document(plot, title: "Box", base: "/commands/1", index: 0,
                                                                worksheetID: "", worksheetName: "Box")
        func decode(_ figure: [String: Any]) throws -> MinitabProjectGraph.Boxplot.Group {
            let bytes = try JSONSerialization.data(withJSONObject: figure)
            let decoded = try JSONDecoder().decode(MinitabCategoryPlotDocument.self, from: bytes)
            return try XCTUnwrap(decoded.boxplot(path: String(document.figurePath.dropFirst()))?.panels.first?.groups.first)
        }
        XCTAssertEqual(try decode(document.figure).observations, original.observations)
        var root = document.figure
        var figure = try XCTUnwrap(root["Figure"] as? [String: Any])
        var models = try XCTUnwrap(figure["GraphModels"] as? [[String: Any]])
        var xAxis = try XCTUnwrap(models[0]["XCol"] as? [String: Any])
        var graphsheet = try XCTUnwrap(xAxis["Graphsheet"] as? [String: Any])
        var columns = try XCTUnwrap(graphsheet["Columns"] as? [[String: Any]])
        var body = try XCTUnwrap(columns[0]["WorksheetVarBody"] as? [String: Any])
        var variable = try XCTUnwrap(body["VarData"] as? [String: Any])
        var data = try XCTUnwrap(variable["VarDataBody"] as? [String: Any])
        var values = try XCTUnwrap(data["NumericData"] as? [Double])
        values[0] = 0.5
        data["NumericData"] = values
        variable["VarDataBody"] = data
        body["VarData"] = variable
        columns[0]["WorksheetVarBody"] = body
        graphsheet["Columns"] = columns
        xAxis["Graphsheet"] = graphsheet
        models[0]["XCol"] = xAxis
        figure["GraphModels"] = models
        root["Figure"] = figure
        let damaged = try decode(root)
        XCTAssertEqual(damaged.summary, original.summary)
        XCTAssertNil(damaged.observations)
    }

    func testBoxplotMPXRestoresWeightedObservationsWithUnsortedOutliers() throws {
        var values = Array(repeating: 10.0, count: 70)
        values[2] = 100
        values[65] = -80
        let sheet = Worksheet(id: 1, name: "Box", rowCount: values.count, columns: [
            Column(id: "C1", name: "X", kind: .numeric, values: values.map(Cell.number)),
            Column(id: "C2", name: "Weight", kind: .numeric,
                   values: values.indices.map { .number($0 == 2 ? 2 : 1) })
        ])
        let workbook = Workbook(name: sheet.name, sheets: [sheet])
        let result = try SessionCommands.execute("BOXPLOT C1;\nFREQUENCY C2.", workbook: workbook, sheetID: sheet.id)
        XCTAssertNil(result.issue)
        let run = try XCTUnwrap(result.reports.first)
        let original = try XCTUnwrap(result.reports.first?.minitabGraphs?.first?.boxplots?.first?.panels.first?.groups.first)
        let graph = try XCTUnwrap(run.minitabGraphs?.first)
        func alteredGraph(changeObservation: Bool) throws -> MinitabProjectGraph {
            var root = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(graph)) as? [String: Any])
            var plots = try XCTUnwrap(root["boxplots"] as? [[String: Any]])
            var panels = try XCTUnwrap(plots[0]["panels"] as? [[String: Any]])
            var groups = try XCTUnwrap(panels[0]["groups"] as? [[String: Any]])
            var summary = try XCTUnwrap(groups[0]["summary"] as? [String: Any])
            summary["outliers"] = try XCTUnwrap(summary["outliers"] as? [Double]).reversed().map { $0 }
            groups[0]["summary"] = summary
            if changeObservation {
                var observations = try XCTUnwrap(groups[0]["observations"] as? [Double])
                observations[0] = 9
                groups[0]["observations"] = observations
            }
            panels[0]["groups"] = groups
            plots[0]["panels"] = panels
            root["boxplots"] = plots
            return try JSONDecoder().decode(MinitabProjectGraph.self, from: JSONSerialization.data(withJSONObject: root))
        }
        let same = MinitabReportArchive.Outputs(all: ["same"], objects: [.init(id: "same", content: .graph(try alteredGraph(changeObservation: false)))], run: run)
        XCTAssertEqual(same.selected[.graph(0)], "same")
        let different = MinitabReportArchive.Outputs(all: ["different"], objects: [.init(id: "different", content: .graph(try alteredGraph(changeObservation: true)))], run: run)
        XCTAssertNil(different.selected[.graph(0)])
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { if FileManager.default.fileExists(atPath: file.path) { try? FileManager.default.removeItem(at: file) } }
        var project = SigmaProject(workbook: result.workbook, runs: result.reports)
        project.reports = [.init(title: "Box", items: [.init(.output(runID: run.id, selection: .graph(0), caption: ""))])]
        try MinitabProjectWriting.encode(project).write(to: file)
        let restored = try WorkbookReading.openProject(file)
        XCTAssertEqual(restored.reports, project.reports)
        let group = try XCTUnwrap(restored.runs.first?.minitabGraphs?.first?.boxplots?.first?.panels.first?.groups.first)
        XCTAssertEqual(group.observations, original.observations)
        XCTAssertEqual(group.observations?.count, 71)
        XCTAssertEqual(group.summary?.outliers, original.summary?.outliers)
        XCTAssertEqual(group.summary?.outliers.sorted(), [-80, 100, 100])
        try MinitabProjectWriting.encode(restored).write(to: file)
        let twice = try WorkbookReading.openProject(file)
        XCTAssertEqual(twice.reports, project.reports)
        XCTAssertEqual(twice.runs.first?.minitabGraphs?.first?.boxplots?.first?.panels.first?.groups.first?.observations,
                       original.observations)
    }

    func testNativeIndividualPlotUsesLinkedWorksheetAndGroupMasks() throws {
        guard let root = ProcessInfo.processInfo.environment["MINITAB_SAMPLES"] else {
            throw XCTSkip("MINITAB_SAMPLES is not set")
        }
        let file = URL(fileURLWithPath: root)
            .appendingPathComponent("releases/20261218_D65_D68_ACCEPTANCE/D65-D68-Graph-1218.MPX")
        let project = try WorkbookReading.openProject(file)
        let run = try XCTUnwrap(project.runs.first { $0.minitabGraphs?.first?.title.hasPrefix("Individual Value") == true })
        let plot = try XCTUnwrap(run.minitabGraphs?.first?.individualValuePlots?.first)
        let groups = try XCTUnwrap(plot.panels.first?.groups)
        XCTAssertEqual(groups.map(\.sourceRows), [Array(1...12), Array(13...24)])
        var sheet = try XCTUnwrap(project.workbook.sheets.first)
        XCTAssertEqual(groups.flatMap(\.values), sheet.columns[0].values.compactMap(\.number))
        let figure = try XCTUnwrap(run.minitabGraphCommand?.members.first { $0.key.hasSuffix("/figure.json") })
        let document = try JSONDecoder().decode(MinitabCategoryPlotDocument.self, from: figure.value)
        let path = String(figure.key.dropLast(5))
        XCTAssertNil(document.individualValuePlot(path: path))
        sheet.columns.swapAt(0, 1)
        XCTAssertEqual(document.individualValuePlot(path: path, source: sheet)?.panels.first?.groups, groups)
        sheet.columns[1].values[23] = .number(100)
        XCTAssertNil(document.individualValuePlot(path: path, source: sheet))
        XCTAssertEqual(try SigmaProject.decode(project.encode()), project)
    }

    func testIndividualPlotSnapshotUsesOriginalColumnAfterReorder() throws {
        let book = try DelimitedWorkbook.read(Data("Y,Other\n5,50\n7,70\n9,90\n".utf8), name: "Points")
        var sheet = book.sheets[0]
        let result = try SessionCommands.execute("INDPLOT C1.", workbook: book, sheetID: sheet.id)
        XCTAssertNil(result.issue)
        let plot = try XCTUnwrap(result.reports.first?.minitabGraphs?.first?.individualValuePlots?.first)
        let document = try MinitabCategoryPlotWriting.document(plot, title: "Individual", base: "/commands/1",
                                                               index: 0, worksheetID: "", worksheetName: "Points")
        var root = document.figure
        var figure = try XCTUnwrap(root["Figure"] as? [String: Any])
        var models = try XCTUnwrap(figure["GraphModels"] as? [[String: Any]])
        var response = try XCTUnwrap(models.first?["NewModifiedYCol"] as? [String: Any])
        // Keep the embedded observations but point the source link at the original sheet.
        response["WorksheetVar"] = "/sheets/6/sheet/Data/Columns/0"
        models[0]["NewModifiedYCol"] = response
        figure["GraphModels"] = models
        root["Figure"] = figure
        let linked = try JSONDecoder().decode(MinitabCategoryPlotDocument.self,
                                              from: JSONSerialization.data(withJSONObject: root))
        let path = String(document.figurePath.dropFirst())
        XCTAssertNotNil(linked.individualValuePlot(path: path))
        sheet.minitabIdentity = .init(uri: "/sheets/6/sheet", id: "sheet", columns: [:], columnOrder: ["C1", "C2"])
        try sheet.moveColumns(["C2"], before: "C1")
        let parsed = try XCTUnwrap(linked.individualValuePlot(path: path, source: sheet))
        XCTAssertEqual(parsed.panels.first?.groups.first?.values, [5, 7, 9])
        XCTAssertEqual(parsed.panels.first?.groups.first?.sourceRows, [1, 2, 3])

        sheet.columns[1].values[0] = .number(99)
        let historical = try XCTUnwrap(linked.individualValuePlot(path: path, source: sheet))
        XCTAssertEqual(historical.panels.first?.groups.first?.values, [5, 7, 9])
        XCTAssertNil(historical.panels.first?.groups.first?.sourceRows)
    }

    func testIndividualPlotSelectsOriginalBrushedRowsAndRecordsReplay() throws {
        let book = try DelimitedWorkbook.read(Data("Yield,Shift,Weight\n5,A,2\n*,B,1\n5,A,1\n8,B,1\n9,B,0".utf8), name: "Points")
        let sheet = book.sheets[0]
        let command = "INDPLOT C1 * C2;\nFREQUENCY C3;\nINCLUDE;\nBRUSHED."
        let selection = SessionCommands.BrushedSelection(revision: sheet.dataRevision, rows: IndexSet([1, 2, 4, 5]))
        let result = try SessionCommands.execute(command, workbook: book, sheetID: sheet.id, brushedSelections: [sheet.id: selection])
        XCTAssertNil(result.issue)
        let plot = try XCTUnwrap(result.reports.first?.minitabGraphs?.first?.individualValuePlots?.first)
        let groups = try XCTUnwrap(plot.panels.first?.groups)
        XCTAssertEqual(groups.map(\.values), [[5, 5], [8]])
        XCTAssertEqual(groups.map(\.sourceRows), [[1, 1], [4]])
        let history = try XCTUnwrap(result.history.first?.text)
        XCTAssertTrue(history.contains("ROWS 1:2 4:5"))
        XCTAssertFalse(history.contains("BRUSHED"))

        let replay = try SessionCommands.execute(history, workbook: book, sheetID: sheet.id)
        XCTAssertEqual(replay.reports.first?.minitabGraphs?.first?.individualValuePlots?.first, plot)
        let project = SigmaProject(workbook: result.workbook, runs: result.reports)
        XCTAssertEqual(try SigmaProject.decode(project.encode()).runs, project.runs)
        let path = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: path) }
        try MinitabProjectWriting.encode(project).write(to: path)
        let reopened = try WorkbookReading.openProject(path)
        let recovered = try XCTUnwrap(reopened.runs.first?.minitabGraphs?.first?.individualValuePlots?.first)
        XCTAssertEqual(recovered.panels.first?.groups.map(\.sourceRows), [[1, 1], [4]])
        XCTAssertEqual(recovered.panels.first?.groups.map(\.values), groups.map(\.values))
    }

    func testDamagedIndividualPlotRowSnapshotCannotBeSilentlyExported() throws {
        let book = try DelimitedWorkbook.read(Data("Yield,Shift\n5,A\n6,A\n8,B\n9,B\n".utf8), name: "Points")
        let sheet = book.sheets[0]
        let selected = SessionCommands.BrushedSelection(revision: sheet.dataRevision, rows: IndexSet([1, 3]))
        let result = try SessionCommands.execute("INDPLOT C1 * C2;\nINCLUDE;\nBRUSHED.", workbook: book,
                                                 sheetID: sheet.id, brushedSelections: [sheet.id: selected])
        XCTAssertNil(result.issue)
        let original = try MinitabProjectWriting.encode(SigmaProject(workbook: result.workbook, runs: result.reports))
        let archive = try Archive(data: original, accessMode: .read)
        var changed = false
        let members = try archive.filter { $0.type == .file }.map { entry -> (String, Data) in
            var data = Data()
            _ = try archive.extract(entry) { data.append($0) }
            if entry.path.hasSuffix("/group.json"),
               var group = try JSONSerialization.jsonObject(with: data) as? [String: Any],
               var extra = group["ExtraInformation"] as? [String: Any],
               extra["CraftSigmaTab.IndividualPlotRows.v1"] != nil {
                extra["CraftSigmaTab.IndividualPlotRows.v1"] = "{"
                group["ExtraInformation"] = extra
                data = try JSONSerialization.data(withJSONObject: group)
                changed = true
            }
            return (entry.path, data)
        }
        XCTAssertTrue(changed)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: url) }
        try MinitabWorksheetWriting.archive([], preserving: members).write(to: url, options: .withoutOverwriting)
        let imported = try WorkbookReading.openProject(url)
        XCTAssertFalse(imported.workbook.mpxExportLosses?.isEmpty ?? true)
        XCTAssertThrowsError(try MinitabProjectWriting.encode(imported))
    }

    func testImportedIndividualPlotAfterSourceEditPreservesHistoricalResult() throws {
        let book = try DelimitedWorkbook.read(Data("Yield,Shift\n5,A\n6,A\n8,B\n9,B\n".utf8), name: "Points")
        let result = try SessionCommands.execute("INDPLOT C1 * C2.", workbook: book, sheetID: book.sheets[0].id)
        XCTAssertNil(result.issue)
        let initial = SigmaProject(workbook: result.workbook, runs: result.reports)
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: file) }
        try MinitabProjectWriting.encode(initial).write(to: file)
        var imported = try WorkbookReading.openProject(file)
        let run = try XCTUnwrap(imported.runs.first)
        XCTAssertNotNil(run.minitabGraphCommand)
        let graph = try XCTUnwrap(run.minitabGraphs?.first?.individualValuePlots?.first)
        let sheetID = try XCTUnwrap(run.worksheetID)
        let sheetIndex = try XCTUnwrap(imported.workbook.sheets.firstIndex { $0.id == sheetID })
        try imported.workbook.sheets[sheetIndex].editCell(row: 0, columnID: "C1", text: "99")
        XCTAssertTrue(imported.isOutdated(run))
        let saved = try SigmaProject.decode(imported.encode())
        XCTAssertTrue(saved.isOutdated(try XCTUnwrap(saved.runs.first)))
        XCTAssertEqual(saved.runs.first?.minitabGraphs?.first?.individualValuePlots?.first, graph)
        for export in [{ try MinitabProjectWriting.validateExport(saved) },
                       { _ = try MinitabProjectWriting.encode(saved) }] {
            XCTAssertThrowsError(try export()) { error in
                XCTAssertTrue(error.localizedDescription.contains("формате Craft SigmaTab"))
            }
        }
        XCTAssertEqual(saved.workbook.sheets[sheetIndex].columns.first?.values.first?.number, 99)
        XCTAssertEqual(saved.runs.first?.minitabGraphs?.first?.individualValuePlots?.first, graph)
    }

    func testFrequencyColumnsMatchExpandedObservations() throws {
        let columns = [[4, 10, 20, 100], [1, 2, 3, 4], [2, 0, 3, 0], [0, 1, 1, 2]]
        let sheet = Worksheet(id: 1, name: "Frequency", rowCount: 4, columns: columns.enumerated().map { index, values in
            Column(id: "C" + String(index + 1), name: "V" + String(index + 1), kind: .numeric,
                   values: values.map { .number(Double($0)) })
        })
        let workbook = Workbook(name: sheet.name, sheets: [sheet])
        func execute(_ command: String) throws -> [MinitabProjectGraph] {
            let result = try SessionCommands.execute(command, workbook: workbook, sheetID: sheet.id)
            XCTAssertNil(result.issue)
            return try XCTUnwrap(result.reports.first?.minitabGraphs)
        }
        let points = try execute("INDPLOT C1 C2;\nFREQUENCY C3 C4.")
        XCTAssertEqual(points.compactMap { $0.individualValuePlots?.first?.panels.first?.groups.first?.values },
                       [[4, 4, 20, 20, 20], [2, 3, 4, 4]])
        let boxes = try execute("BOXPLOT C1 C2;\nFREQUENCY C3.")
        XCTAssertEqual(boxes.compactMap { $0.boxplots?.first?.panels.first?.groups.first?.count }, [5, 5])
        XCTAssertEqual(boxes.compactMap { $0.boxplots?.first?.panels.first?.groups.first?.summary?.median }, [20, 3])
    }

    func testStandalonePlotsAndNativePanels() throws {
        let sheet = Worksheet(id: 1, name: "Production", rowCount: 12, columns: [
            Column(id: "C1", name: "Volume", kind: .numeric, values: [0, 10, 10, 10, 10, 10, 2, 3, 4, 5, 6, 7].map(Cell.number)),
            Column(id: "C2", name: "Measure", kind: .numeric, values: (11...22).map { .number(Double($0)) }),
            Column(id: "C3", name: "Shift", kind: .text, values: (0..<12).map { .text($0 < 6 ? "A" : "B") })
        ])
        let workbook = Workbook(name: sheet.name, sheets: [sheet])
        func reopen(_ command: String) throws -> [MinitabProjectGraph] {
            let result = try SessionCommands.execute(command, workbook: workbook, sheetID: sheet.id)
            XCTAssertNil(result.issue)
            let first = try XCTUnwrap(result.reports.first)
            let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
            defer { try? FileManager.default.removeItem(at: file) }
            let project = SigmaProject(workbook: result.workbook, runs: result.reports)
            try MinitabProjectWriting.encode(project).write(to: file)
            let imported = try WorkbookReading.openProject(file)
            XCTAssertEqual(imported.runs.first?.minitabTables, first.minitabTables)
            XCTAssertNotNil(imported.runs.first?.minitabGraphCommand)
            return try XCTUnwrap(imported.runs.first?.minitabGraphs)
        }

        let boxes = try reopen("BOXPLOT C1 * C3;\nMEAN;\nCMEAN.")
        let box = try XCTUnwrap(boxes.first?.boxplots?.first)
        XCTAssertEqual(box.panels.first?.groups.map(\.label), ["A", "B"])
        XCTAssertEqual(box.panels.first?.groups.first?.summary?.lowerQuartile, 7.5)
        XCTAssertEqual(box.panels.first?.groups.first?.summary?.low, 10)
        XCTAssertEqual(box.panels.first?.groups.first?.summary?.outliers, [0])
        XCTAssertEqual(box.showsMeanSymbols, true)
        XCTAssertEqual(box.connectsMeans, true)

        let fixed = try reopen("INDPLOT C1;\nNOJITTER.")
        let fixedPlot = try XCTUnwrap(fixed.first?.individualValuePlots?.first)
        XCTAssertEqual(fixedPlot.jitter, .init(x: 0, y: 0))
        let offset = try reopen("INDPLOT C1;\nJITTER 0.025 0.01.")
        let offsetPlot = try XCTUnwrap(offset.first?.individualValuePlots?.first)
        XCTAssertEqual(offsetPlot.jitter, .init(x: 0.025, y: 0.01))
        XCTAssertEqual(offsetPlot.panels, fixedPlot.panels)
        for verb in ["BOXPLOT", "INDPLOT"] {
            let command = verb + " (C1 C2);\nPANEL;\nPANEL C3;\nVLAST;\nRC 2 2;\nMARGIN 0.05."
            let graph = try XCTUnwrap(reopen(command).first)
            let labels = graph.boxplots?.first?.panels.map(\.label) ?? graph.individualValuePlots?.first?.panels.map(\.label)
            XCTAssertEqual(labels, ["Volume · A", "Measure · A", "Volume · B", "Measure · B"])
            let layout = try XCTUnwrap(graph.boxplots?.first?.panelLayout ?? graph.individualValuePlots?.first?.panelLayout)
            XCTAssertEqual(layout, .init(rows: 2, columns: 2, margin: 0.05, variablesFirst: false))
            let issue = try SessionCommands.execute(command.replacingOccurrences(of: "RC 2 2", with: "RC 1 2"),
                                                    workbook: workbook, sheetID: sheet.id).issue
            XCTAssertTrue(issue?.contains("не вмещает") == true)
        }
        let observations = try reopen("INDPLOT (C1 C2);\nPANEL;\nPANEL C3;\nSAME 2.")
        let plot = try XCTUnwrap(observations.first?.individualValuePlots?.first)
        XCTAssertEqual(plot.panels.map(\.label), ["Volume · A", "Volume · B", "Measure · A", "Measure · B"])
        XCTAssertEqual(plot.panels.map { $0.groups.first?.values.count }, [6, 6, 6, 6])
        XCTAssertEqual(plot.panels.first?.groups.first?.values, [0, 10, 10, 10, 10, 10])
        XCTAssertEqual(plot.valueRange, 0...22)
    }
}
