import XCTest
@testable import SigmaCore

final class GageRunChartTests: XCTestCase {
    private func nativeGageFixture() -> (Worksheet, String, [String], String) {
        let sheet = Worksheet(id: 0, name: "Gage", rowCount: 2, columns: [
            Column(id: "C1", name: "Part", kind: .numeric, values: [.number(1), .number(1)]),
            Column(id: "C2", name: "Operator", kind: .text, values: [.text("A"), .text("B")]),
            Column(id: "C3", name: "Y", kind: .numeric, values: [.number(2), .number(4)])
        ])
        let path = "commands/1/graphs/3/graph"
        let lines = ["rngage;\n", "parts c1;\n", "opers c2;\n", "response c3.\n"]
        let json = """
        {"Graph":{"Graphsheets":[{"Columns":[{"WorksheetVarBody":{
          "Name":"Y","VarData":{"VarDataBody":{"NumericData":[2,4]}}}}]}],
          "FigureList":[{"HelpHome":121050,"Figures":[{
            "Panels":[{"GraphModels":[0],"PanelLabel":{"PanelLabel":"1"},
                       "Frame":{"YReference":[{"ReferenceState":{"ReferencePos":{"Value":3}}}]}}],
            "GraphModels":[{"ClassId":280,
              "Rows":{"ClassId":433,"UseAllRows":false,"RowCt":2,"BlockSize":1,
                      "Blocks":[1,0,0,0,0,0,0,0,3,0,0,0,0,0,0,0]},
              "YCol":{"WorksheetVar":{"WorksheetVarBody":"/\(path)/Graph/Graphsheets/0/Columns/0/WorksheetVarBody"}},
              "XCol":{"WorksheetVar":{"WorksheetVarBody":{"Name":"Operator",
                "Format":{"Key":1,"Value":{"DataToStr":[{"Key":0,"Value":"A"},{"Key":1,"Value":"B"}]}},
                "VarData":{"VarDataBody":{"NumericData":[0,1]}}}}}
            }]
          }]}]}}
        """
        return (sheet, path, lines, json)
    }

    func testArchivedGageRecoversOnlyFromOriginalSourceAndCompleteCommand() throws {
        let (sheet, path, lines, json) = nativeGageFixture()
        var original = sheet
        let ids = ["C1", "C2", "C3"]
        original.minitabIdentity = .init(uri: "/sheets/0/sheet", id: "s", columns: ["C1": "p", "C2": "o", "C3": "y"], columnOrder: ids)
        let metadata: [String: Any] = [
            "InputWorksheet": "s", "DependentColumns": ["p", "o", "y"],
            "OutputGroups": [["Uri": "/commands/1/groups/2/group"]],
            "CommandLines": lines.map { ["Original": $0] }
        ]
        let group = #"{"Outputs":[{"Data":{"ClassId":444},"GraphDoc":"/commands/1/graphs/3/graph"}]}"#
        var run = AnalysisRun(title: "Gage", worksheet: sheet.name, worksheetID: sheet.id,
                              worksheetRevision: sheet.dataRevision, inputs: [], parameters: [], metrics: [])
        run.minitabSourceColumns = ids
        run.minitabCommandLines = lines
        run.minitabGraphs = [.init(title: "")]
        func command(_ content: String) throws -> MinitabGraphCommand {
            .init(prefix: "commands/1", metadata: try JSONSerialization.data(withJSONObject: metadata),
                  members: ["commands/1/command.json": Data(#"{"Cmnds":[]}"#.utf8),
                            "commands/1/groups/2/group.json": Data(content.utf8), path + ".json": Data(json.utf8)],
                  previewVersion: 65)
        }
        run.minitabGraphCommand = try command(group)
        let archived = SigmaProject(workbook: Workbook(name: "Book", sheets: [original]), runs: [run])
        let updated = try SigmaProject.decode(archived.encode())
        let chart = try XCTUnwrap(updated.runs[0].gageRunChart)
        XCTAssertEqual(chart.center, 3)
        XCTAssertEqual(chart.count, 2)
        XCTAssertTrue(try SigmaProject.decode(updated.encode()) == updated)
        var saved = updated
        saved.runs[0].minitabGraphCommand?.previewVersion = 65
        saved.workbook.sheets[0].dataRevision = UUID()
        XCTAssertEqual(try SigmaProject.decode(saved.encode()).runs[0].gageRunChart, chart)
        var stale = archived
        stale.workbook.sheets[0].dataRevision = UUID()
        XCTAssertNil(try SigmaProject.decode(stale.encode()).runs[0].gageRunChart)
        var replaced = archived
        replaced.workbook.sheets[0].minitabIdentity?.columns["C3"] = "replacement"
        XCTAssertNil(try SigmaProject.decode(replaced.encode()).runs[0].gageRunChart)
        var incomplete = archived
        incomplete.runs[0].minitabGraphCommand = try command(group.replacingOccurrences(of: "[{", with: "[{}, {"))
        XCTAssertNil(try SigmaProject.decode(incomplete.encode()).runs[0].gageRunChart)
    }

    func testNativeGageRequiresAgreementOfSavedPointsRowsAndWorksheet() throws {
        let (sheet, path, lines, json) = nativeGageFixture()
        func restore(_ raw: String, _ commands: [String], source: Worksheet = sheet,
                     columns: [String] = ["C1", "C3", "C2"]) -> GageRunChart.Result? {
            MinitabCategoryPlotDocument.Gage.restore(Data(raw.utf8), path: path, lines: commands,
                                                    source: source, columns: columns)
        }
        let chart = try XCTUnwrap(restore(json, lines))
        XCTAssertEqual(chart.center, 3)
        let mu = ["rngage;", "parts c1;", "opers c2;", "response c3;", "mu -1."]
        let centered = json.replacingOccurrences(of: "\"Value\":3", with: "\"Value\":-1")
        XCTAssertEqual(restore(centered, mu)?.options.historicalMean, -1)
        XCTAssertNil(restore(json, mu))
        for bad in ["mu -2.", "mu '-1'.", "mu K1.", "mu -1;", "mu -1 0.", "title -1."] {
            XCTAssertNil(restore(centered, Array(mu.dropLast()) + [bad]), bad)
        }
        var explicit = sheet
        explicit.columns[1].values = [.text("A"), .text("A")]
        explicit.columns.append(Column(id: "C4", name: "Trial", kind: .numeric, values: [.number(20), .number(10)]))
        let deps = ["C4", "C1", "C3", "C2"]
        let ranked = centered.replacingOccurrences(of: "\"B\"", with: "\"A\"")
            .replacingOccurrences(of: "[0,1]", with: "[1,0]")
        let both = Array(mu.dropLast()) + ["trials c4;", "mu -1."]
        let ordered = try XCTUnwrap(restore(ranked, both, source: explicit, columns: deps))
        XCTAssertEqual(ordered.panels[0].series[0].points.map(\.id), [2, 1])
        XCTAssertEqual(ordered.panels[0].series[0].points.map(\.trial), [10, 20])
        XCTAssertEqual(ordered.center, -1)
        XCTAssertNil(restore(ranked, both, source: explicit))
        XCTAssertNil(restore(ranked, both, source: explicit, columns: ["C1", "C2", "C3", "C5"]))
        explicit.columns[3].values.reverse()
        XCTAssertNil(restore(ranked, both, source: explicit, columns: deps))
        let prefix = json.replacingOccurrences(of: "\"UseAllRows\":false", with: "\"UseAllRows\":true")
            .replacingOccurrences(of: "\"BlockSize\":1", with: "\"BlockSize\":0")
            .replacingOccurrences(of: "[1,0,0,0,0,0,0,0,3,0,0,0,0,0,0,0]", with: "[]")
        XCTAssertEqual(restore(prefix, lines), chart)
        XCTAssertNil(restore(prefix.replacingOccurrences(of: "\"RowCt\":2", with: "\"RowCt\":3"), lines))
        XCTAssertNil(restore(prefix.replacingOccurrences(of: "\"Blocks\":[]", with: "\"Blocks\":[1]"), lines))
        let padded = json.replacingOccurrences(of: "[2,4]", with: "[2,4,1.23456e30]")
            .replacingOccurrences(of: "[0,1]", with: "[0,1,1]")
        XCTAssertEqual(restore(padded, lines), chart)
        XCTAssertNil(restore(padded.replacingOccurrences(of: "1.23456e30", with: "8"), lines))
        XCTAssertEqual(chart.panels[0].series.flatMap { $0.points.map(\.id) }, [1, 2])
        for (old, new) in [("[2,4]", "[4,2]"), ("[0,1]", "[1,0]"), ("\"B\"", "\"A\""),
                           ("\"Value\":3", "\"Value\":4"), ("\"RowCt\":2", "\"RowCt\":1"),
                           ("/graphs/3/", "/graphs/4/"), ("121050", "0")] {
            XCTAssertNil(restore(json.replacingOccurrences(of: old, with: new), lines), old)
        }
        XCTAssertNil(restore(json, lines + ["TRIAL C4."]))
        XCTAssertNil(restore(json, ["rngage;", "parts c2;", "opers c1;", "response c3."]))
    }

    func testGageDataThroughSession() throws {
        let folder = ProcessInfo.processInfo.environment["MINITAB_GAGE_RR_SAMPLES"]
            ?? NSHomeDirectory() + "/Documents/REA/Minitab-22/20261125-analysis-components/crossed-gage-rr"
        let url = URL(fileURLWithPath: folder).appendingPathComponent("GageData.MWX")
        guard FileManager.default.fileExists(atPath: url.path) else { throw XCTSkip("Provide GageData.MWX.") }
        let workbook = try WorkbookReading.read(url)
        let output = try SessionCommands.execute("""
            RNGAGE;
              PARTS C1;
              OPERS C2;
              RESPONSE C3.
            """, workbook: workbook, sheetID: workbook.sheets[0].id)
        XCTAssertNil(output.issue)
        XCTAssertEqual(output.reports.count, 1)
        let result = try XCTUnwrap(output.reports.first?.gageRunChart)
        XCTAssertEqual(result.operators, [.text("A"), .text("B"), .text("C")])
        XCTAssertEqual(result.panels.map(\.id), (1...10).map { .number(Double($0)) })
        XCTAssertEqual(result.count, 90)
        XCTAssertEqual(result.maxTrials, 3)
        XCTAssertEqual(result.center, 0.0014444444444444444, accuracy: 1e-13)
        XCTAssertEqual(result.minimum, -2.16)
        XCTAssertEqual(result.maximum, 2.26)
        XCTAssertEqual(result.panels[0].series[0].points.map(\.value), [0.29, 0.41, 0.64])
        XCTAssertEqual(result.panels[0].series[0].points.map(\.id), [1, 2, 3])
        let project = SigmaProject(workbook: output.workbook, runs: output.reports)
        XCTAssertEqual(try SigmaProject.decode(project.encode()), project)
    }

    func testMixedSignsKeepSmallMeasurementsWithinAndAcrossSeries() throws {
        let operators = Column(id: "C2", name: "Operator", kind: .text, values: Array(repeating: .text("A"), count: 3))
        let measures = Column(id: "C3", name: "Measurement", kind: .numeric, values: [1, 1e16, -1e16].map(Cell.number))
        for ids in [[1.0, 1, 1], [1.0, 2, 3]] {
            let parts = Column(id: "C1", name: "Part", kind: .numeric, values: ids.map(Cell.number))
            let result = try GageRunChart.fit(parts: parts, operators: operators, measurements: measures)
            XCTAssertEqual(result.center, 1.0 / 3, accuracy: 1e-16)
        }
    }

    func testUnequalRepetitionsUseMeanOfPairMeans() throws {
        let parts = Column(id: "C1", name: "Part", kind: .numeric, values: [1, 1, 1, 2, 2, 2, 2].map(Cell.number))
        let operators = Column(id: "C2", name: "Operator", kind: .text, values: ["A", "A", "B", "A", "B", "B", "B"].map(Cell.text))
        var measures = Column(id: "C3", name: "Measurement", kind: .numeric, values: [1, 3, 10, 2, 14, 20, 24].map(Cell.number))
        let result = try GageRunChart.fit(parts: parts, operators: operators, measurements: measures)
        XCTAssertEqual(result.center, 25.0 / 3, accuracy: 1e-12)
        XCTAssertEqual(result.panels.flatMap(\.series).map { $0.points.count }, [2, 1, 1, 3])
        XCTAssertEqual(result.count, 7)
        measures.values[2] = .missing
        XCTAssertThrowsError(try GageRunChart.fit(parts: parts, operators: operators, measurements: measures))
    }

    func testExplicitTrialLabelsAndHistoricalMean() throws {
        let parts = Column(id: "C1", name: "Part", kind: .numeric, values: [1, 1, 1, 1, 2, 2, 2, 2].map(Cell.number))
        let operators = Column(id: "C2", name: "Operator", kind: .text,
                               values: ["B", "A", "B", "A", "B", "A", "B", "A"].map(Cell.text))
        let measures = Column(id: "C3", name: "Measurement", kind: .numeric, values: [12, 4, 10, 2, 20, 7, 18, 5].map(Cell.number))
        var trials = Column(id: "C4", name: "Trial", kind: .numeric, values: [20, 20, 10, 10, 10, 20, 20, 10].map(Cell.number))
        let sheet = Worksheet(id: 1, name: "Study", rowCount: 8, columns: [parts, operators, measures, trials])
        let workbook = Workbook(name: sheet.name, sheets: [sheet])
        let commands = try SessionCommands.execute("""
            RNGAGE;
              PARTS C1;
              OPERS C2;
              RESPONSE C3;
              TRIALS C4;
              MU -1;
              TITLE "Fixture".
            """, workbook: workbook, sheetID: sheet.id)
        XCTAssertNil(commands.issue)
        let chart = try XCTUnwrap(commands.reports.first?.gageRunChart)
        XCTAssertTrue(chart.explicitTrials)
        XCTAssertEqual(chart.center, -1)
        XCTAssertEqual(chart.options.graphTitle, "Fixture")
        XCTAssertEqual(chart.panels[0].series[0].points.map(\.value), [2, 4])
        XCTAssertEqual(chart.panels[0].series[0].points.map(\.trial), [10, 20])
        XCTAssertEqual(chart.panels[0].series[0].points.map(\.id), [4, 2])
        XCTAssertEqual(chart.panels[0].series[1].points.map(\.value), [10, 12])
        let project = SigmaProject(workbook: commands.workbook, runs: commands.reports)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: url) }
        try MinitabProjectWriting.encode(project).write(to: url)
        let restored = try WorkbookReading.openProject(url)
        let report = try XCTUnwrap(restored.runs.first)
        XCTAssertEqual(report.gageRunChart, chart)
        XCTAssertEqual(report.worksheetID, restored.workbook.sheets.first?.id)
        XCTAssertEqual(report.minitabSourceColumns, ["C1", "C2", "C3", "C4"])
        XCTAssertTrue(report.minitabCommandLines?.contains { $0.contains("TRIALS C4") } == true)
        XCTAssertFalse(restored.isOutdated(report))
        XCTAssertTrue(report.minitabTables?.contains(where: GageRunChart.isExportSummary) == true)

        var edited = restored
        try edited.workbook.sheets[0].editCell(row: 0, columnID: "C3", text: "99")
        try MinitabProjectWriting.encode(edited).write(to: url, options: .atomic)
        let historical = try WorkbookReading.openProject(url)
        let oldReport = try XCTUnwrap(historical.runs.first)
        XCTAssertEqual(oldReport.gageRunChart, chart)
        XCTAssertTrue(historical.isOutdated(oldReport))
        trials.values[2] = .number(20)
        XCTAssertThrowsError(try GageRunChart.fit(parts: parts, operators: operators, measurements: measures, trials: trials))
        trials.values = [2, 20, 1, 10, 2, 20, 1, 10].map(Cell.number)
        XCTAssertThrowsError(try GageRunChart.fit(parts: parts, operators: operators, measurements: measures, trials: trials))
    }
}
