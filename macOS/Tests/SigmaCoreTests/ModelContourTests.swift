import XCTest
@testable import SigmaCore

final class ModelContourTests: XCTestCase {
    func testResponseSurfaceModelUsesSameGridInNaturalAndCodedUnits() throws {
        let source = try project("SealStrength_model.MWX", fixture: "MINITAB_RESPONSE_SURFACE_EXPORT_SAMPLES")
        let sheet = try XCTUnwrap(source.workbook.sheets.first)
        var model = try XCTUnwrap(source.runs.first { $0.storedResponseSurface?.response == "Strength" })
        let command = """
        RMCONTOUR "response_surface_model|1";
          SINGLE 1 2;
          HOLD 0 0 125;
          INUNIT 1.
        MSURFACE "response_surface_model|1";
          SINGLE 1 2;
          HOLD 0 0 125;
          INUNIT 0.
        """
        let output = try SessionCommands.execute(command, workbook: source.workbook, sheetID: sheet.id,
                                                 availableModels: [model])
        XCTAssertNil(output.issue, output.issue ?? "")
        XCTAssertEqual(output.workbook, source.workbook)
        let reports = output.reports
        XCTAssertEqual(reports.count, 2)
        let contour = try XCTUnwrap(ContourPlot.plots(in: reports.first?.minitabTables ?? []).first?.plot)
        let surface = try XCTUnwrap(ScatterPlot3D.plots(in: reports.last?.minitabTables ?? []).first?.plot.mesh)
        XCTAssertEqual([contour.xs.first, contour.xs.last, contour.ys.first, contour.ys.last], [150, 200, 0.5, 1])
        XCTAssertEqual([surface.xs.first, surface.xs.last, surface.ys.first, surface.ys.last], [-1, 1, -1, 1])
        XCTAssertEqual(try XCTUnwrap(surface.value(x: 0, y: 0)), 26.19116084131, accuracy: 1e-8)
        XCTAssertEqual(surface.values.count, 41)
        XCTAssertEqual(contour.mesh.count, 41)
        for (actual, expected) in zip(surface.values, contour.mesh) {
            XCTAssertEqual(actual.count, 41)
            XCTAssertEqual(expected.count, 41)
            for (z, reference) in zip(actual, expected) {
                XCTAssertEqual(z, reference, accuracy: 1e-10)
            }
        }

        model.worksheetRevision = UUID()
        let stale = try SessionCommands.execute(command, workbook: source.workbook, sheetID: sheet.id,
                                                availableModels: [model])
        XCTAssertTrue(stale.issue?.contains("актуальную модель") == true)
        XCTAssertTrue(stale.reports.isEmpty)
    }

    func testScreeningContourMatchesBothReferenceGridsAndRestoresPanels() throws {
        let source = try project("ultrasonic_cleaner_model.MWX", fixture: "MINITAB_DSD_SAMPLES")
        let directory = try XCTUnwrap(ProcessInfo.processInfo.environment["MINITAB_DSD_SAMPLES"])
        let file = URL(fileURLWithPath: directory).appending(path: "rmcontour-screening-reference.tsv")
        let reference = try String(contentsOf: file, encoding: .utf8).split(whereSeparator: \.isNewline).dropFirst()
        let commands = """
        RMCONTOUR C12;
          SINGLE 2 4.
        RMCONTOUR "definitive_screening_model|1";
          SINGLE 5 1;
          HOLD 0 10 5.5 10 0;
          LEVELS 625 650 675 700.
        RMCONTOUR C12;
          SINGLE 2 4;
          INUNIT 0.
        RMCONTOUR C12;
          ALLPAIRS;
          PANEL.
        RMCONTOUR C12;
          ALLPAIRS;
          SEPARATE.
        """
        let outcome = try execute(commands, source: source)
        XCTAssertNil(outcome.issue, outcome.issue ?? "")
        XCTAssertEqual(outcome.reports.count, 14)
        let panels = outcome.reports.map { ContourPlot.plots(in: $0.minitabTables ?? []).map(\.plot) }
        var maxError = 0.0
        for (index, axes) in [["Burst","Center"],["Sweep","Train"]].enumerated() {
            let plot = try XCTUnwrap(panels.dropFirst(index).first?.first)
            XCTAssertEqual([plot.settings.x.label, plot.settings.y.label], axes)
            XCTAssertEqual(plot.xs.count, 41)
            XCTAssertEqual(plot.ys.count, 41)
            let rows = reference.map { $0.split(separator: "\t", omittingEmptySubsequences: false) }
                .filter { $0[0] == axes[0] && $0[1] == axes[1] }
            XCTAssertEqual(rows.count, 1681)
            for (i, row) in rows.enumerated() {
                let (yi, xi) = (i / 41, i % 41)
                XCTAssertEqual(plot.xs[xi], try XCTUnwrap(Double(row[2])), accuracy: 1e-12)
                XCTAssertEqual(plot.ys[yi], try XCTUnwrap(Double(row[3])), accuracy: 1e-12)
                maxError = max(maxError, abs(plot.mesh[yi][xi] - (try XCTUnwrap(Double(row[5])))))
            }
        }
        XCTAssertLessThan(maxError, 1e-9)
        let coded = try XCTUnwrap(panels[2].first)
        XCTAssertEqual([coded.xs.first, coded.xs.last, coded.ys.first, coded.ys.last], [-1, 1, -1, 1])
        XCTAssertTrue(zip(coded.mesh.joined(), panels[0][0].mesh.joined()).allSatisfy { abs($0 - $1) < 1e-9 })
        XCTAssertEqual(panels[3].count, 10)
        XCTAssertTrue(panels[3].allSatisfy { $0.settings.modelPanel == true })
        XCTAssertEqual(panels.dropFirst(4).compactMap { $0.first?.mesh }, panels[3].map(\.mesh))
        XCTAssertEqual(panels[1][0].levels, [625,650,675,700])

        let exported = SigmaProject(workbook: outcome.workbook, runs: source.runs + Array(outcome.reports.prefix(4)))
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: url) }
        try MinitabProjectWriting.encode(exported).write(to: url)
        let restored = try WorkbookReading.openProject(url)
        let recovered = ContourPlot.plots(in: restored.runs.last?.minitabTables ?? []).map(\.plot)
        XCTAssertEqual(recovered.map(\.mesh), panels[3].map(\.mesh))
        let replayed = try execute("RMCONTOUR C12;\n SINGLE 2 4.", source: restored)
        XCTAssertNil(replayed.issue, replayed.issue ?? "")
        let replayedPlot = try XCTUnwrap(ContourPlot.plots(in: replayed.reports.first?.minitabTables ?? []).first?.plot)
        let referencePlot = panels[0][0]
        XCTAssertTrue(replayedPlot.mesh == referencePlot.mesh)
        XCTAssertEqual(replayedPlot.levels, referencePlot.levels)
        XCTAssertEqual(replayedPlot.settings.footnote, referencePlot.settings.footnote)
    }

    func testScreeningSurfaceMatchesReferenceAndRestoresView() throws {
        let source = try project("ultrasonic_cleaner_model.MWX", fixture: "MINITAB_DSD_SAMPLES")
        let directory = try XCTUnwrap(ProcessInfo.processInfo.environment["MINITAB_DSD_SAMPLES"])
        let file = URL(fileURLWithPath: directory).appending(path: "rmcontour-screening-reference.tsv")
        let reference = try String(contentsOf: file, encoding: .utf8).split(whereSeparator: \.isNewline).dropFirst()
        let requested = """
        MSURFACE "definitive_screening_model|1";
          SINGLE 5 1;
          HOLD 0 10 5.5 10 0;
          LEVELS 620 760;
          WIREFRAME;
          ESIZE 1.5;
          VPOSITION 2 -5 2;
          TITLE "Sweep and Train";
          GSAVE "screening-surface.png".
        """
        let outcome = try execute("""
        \(requested)
        MSURFACE C12;
          SINGLE 2 4;
          INUNIT 0.
        MSURFACE C12;
          ALLPAIRS;
          PANEL.
        MSURFACE C12;
          ALLPAIRS;
          SEPARATE.
        """, source: source)
        XCTAssertNil(outcome.issue, outcome.issue ?? "")
        XCTAssertEqual(outcome.reports.count, 13)
        XCTAssertEqual(outcome.graphExports.first?.path, "screening-surface.png")
        let groups = outcome.reports.map { ScatterPlot3D.plots(in: $0.minitabTables ?? []).map(\.plot) }
        let surface = try XCTUnwrap(groups.first?.first)
        XCTAssertEqual(surface.heading, "Sweep and Train")
        XCTAssertEqual(surface.settings.footnote, "Burst = 10, Quiet = \(Cell.number(5.5).text), Center = 10")
        XCTAssertEqual(surface.settings.axes.map(\.label), ["Sweep", "Train", "Power"])
        XCTAssertEqual(surface.settings.axes[2].minimum, 620)
        XCTAssertEqual(surface.settings.axes[2].maximum, 760)
        XCTAssertEqual(surface.settings.surfaceStyle?.wireframe, true)
        XCTAssertEqual(surface.settings.surfaceStyle?.edgeWidth, 1.5)
        XCTAssertEqual(surface.settings.position, SIMD3(2, -5, 2))
        let mesh = try XCTUnwrap(surface.mesh)
        let expected = reference.filter { $0.hasPrefix("Sweep\tTrain\t") }.compactMap { $0.split(separator: "\t").last.flatMap(Double.init) }
        XCTAssertEqual(expected.count, 1681)
        XCTAssertEqual(mesh.values.joined().count, expected.count)
        let maximumError = zip(mesh.values.joined(), expected).map { abs($0 - $1) }.max()
        XCTAssertLessThan(try XCTUnwrap(maximumError), 1e-9)
        let coded = try XCTUnwrap(groups.dropFirst().first?.first?.mesh)
        XCTAssertEqual([coded.xs.first, coded.xs.last, coded.ys.first, coded.ys.last], [-1, 1, -1, 1])
        let panel = try XCTUnwrap(groups.dropFirst(2).first)
        XCTAssertEqual(panel.count, 10)
        XCTAssertTrue(panel.allSatisfy { $0.settings.modelPanel == true })
        let separate = groups.dropFirst(3).compactMap { $0.first?.mesh?.values }
        XCTAssertTrue(panel.compactMap { $0.mesh?.values } == separate)

        let selectedRuns = Array(outcome.reports.prefix(3))
        let project = SigmaProject(workbook: outcome.workbook, runs: source.runs + selectedRuns)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: url) }
        try MinitabProjectWriting.encode(project).write(to: url)
        let restored = try WorkbookReading.openProject(url)
        let saved = try XCTUnwrap(restored.runs.first { $0.title == selectedRuns.first?.title })
        let savedSurface = try XCTUnwrap(ScatterPlot3D.plots(in: saved.minitabTables ?? []).first?.plot)
        XCTAssertTrue(savedSurface.mesh?.values == mesh.values)
        XCTAssertEqual(savedSurface.settings.position, surface.settings.position)
        XCTAssertEqual(savedSurface.settings.surfaceStyle?.wireframe, true)
        let replay = try execute(requested, source: restored)
        XCTAssertNil(replay.issue, replay.issue ?? "")
        let replayed = try XCTUnwrap(ScatterPlot3D.plots(in: replay.reports.first?.minitabTables ?? []).first?.plot)
        XCTAssertTrue(replayed.mesh?.values == mesh.values)
    }

    func testBinaryScreeningGraphsUsePredictedEventProbabilities() throws {
        let fixture = "MINITAB_BINARY_DSD_SAMPLES"
        let source = try project("PretzelColor.MWX", fixture: fixture)
        let folder = try XCTUnwrap(ProcessInfo.processInfo.environment[fixture])
        let script = URL(fileURLWithPath: folder).appending(path: "Pretzel-Color.mtb")
        let fit = try execute(String(contentsOf: script, encoding: .utf8), source: source)
        XCTAssertNil(fit.issue, fit.issue ?? "")
        let project = SigmaProject(workbook: fit.workbook, runs: fit.reports)
        let outcome = try execute("""
        RMCONTOUR "definitive_screening_model|1".
        RMCONTOUR C16;
          INUNIT 0.
        MSURFACE C16;
          INUNIT 0.
        """, source: project)
        XCTAssertNil(outcome.issue, outcome.issue ?? "")
        let plot = try XCTUnwrap(ContourPlot.plots(in: outcome.reports.first?.minitabTables ?? []).first?.plot)
        let coded = try XCTUnwrap(ContourPlot.plots(in: outcome.reports.dropFirst().first?.minitabTables ?? []).first?.plot)
        let surface = try XCTUnwrap(ScatterPlot3D.plots(in: outcome.reports.last?.minitabTables ?? []).first?.plot)
        let model = try XCTUnwrap(fit.reports.compactMap { $0.binaryFactorialAnalysis?.predictionModel }.first)
        let x = try XCTUnwrap(plot.xs.first)
        let y = try XCTUnwrap(plot.ys.first)
        XCTAssertEqual([plot.settings.x.label, plot.settings.y.label], ["Bake Time", "Bake Temperature 2"])
        XCTAssertEqual(plot.mesh[0][0], try model.predict([.number(x), .number(y)]).probability, accuracy: 1e-9)
        XCTAssertEqual([coded.xs.first, coded.xs.last, coded.ys.first, coded.ys.last], [-1, 1, -1, 1])
        XCTAssertTrue(zip(coded.mesh.joined(), plot.mesh.joined()).allSatisfy { abs($0 - $1) < 1e-9 })
        XCTAssertTrue(surface.mesh?.values == coded.mesh)
        XCTAssertEqual(surface.settings.axes[2].minimum, 0)
        XCTAssertEqual(surface.settings.axes[2].maximum, 1)
    }

    func testFactorialContourAndSurfaceUseFactorAxesAndHeldCovariate() throws {
        let source = try project("InsulationProperties_model.MWX", fixture: "MINITAB_STORED_FACTORIAL_SAMPLES")
        let result = try execute("""
        RMCONTOUR C12;
          SINGLE 1 2;
          HOLD 0 0 35 21.4875;
          CHOLD "Formula1";
          SYMBOL;
          CONNECT;
          GSAVE "strength.png".
        MSURFACE C12;
          SINGLE 1 2;
          INUNIT 0;
          HOLD 0 0 35 21.4875;
          CHOLD "Formula1".
        """, source: source)
        XCTAssertNil(result.issue)
        XCTAssertEqual(result.workbook, source.workbook)
        XCTAssertEqual(result.reports.count, 2)
        XCTAssertEqual(result.graphExports.first?.path, "strength.png")
        let contour = try XCTUnwrap(ContourPlot.plots(in: result.reports.first?.minitabTables ?? []).first?.plot)
        let surface = try XCTUnwrap(ScatterPlot3D.plots(in: result.reports.last?.minitabTables ?? []).first?.plot)
        let mesh = try XCTUnwrap(surface.mesh)
        XCTAssertEqual([contour.settings.x.label, contour.settings.y.label], ["InjPress", "InjTemp"])
        XCTAssertEqual([contour.xs.first, contour.xs.last, contour.ys.first, contour.ys.last], [75, 150, 85, 100])
        XCTAssertEqual([mesh.xs.first, mesh.xs.last, mesh.ys.first, mesh.ys.last], [-1, 1, -1, 1])
        for (actual, expected) in zip(mesh.values.flatMap { $0 }, contour.mesh.flatMap { $0 }) {
            XCTAssertEqual(actual, expected, accuracy: 1e-10)
        }
        XCTAssertEqual(contour.mesh[0][0], 20.683268792675474, accuracy: 1e-9)
        XCTAssertEqual(contour.mesh[20][20], 26.97546728430994, accuracy: 1e-9)
        XCTAssertEqual(contour.mesh[40][40], 32.430188376295355, accuracy: 1e-9)
        XCTAssertEqual(contour.settings.footnote, "Material = Formula1, CoolTemp = 35, MeasTemp = " + Cell.number(21.4875).text)
        XCTAssertTrue(contour.settings.showsLines)
        XCTAssertEqual(contour.samples.count, 4)
        let panels = try execute("RMCONTOUR C12;\nALLPAIRS;\nPANEL.", source: source)
        XCTAssertNil(panels.issue)
        XCTAssertEqual(ContourPlot.plots(in: panels.reports.first?.minitabTables ?? []).count, 3)
        let invalid = try execute("RMCONTOUR C12;\nSINGLE 1 4.", source: source)
        XCTAssertNotNil(invalid.issue)
        let competing = try execute("""
        REGRESS;
          RESPONSE C12;
          CONTINUOUS C6 C7.
        RMCONTOUR C12;
          NOSYMBOL.
        """, source: source)
        XCTAssertNil(competing.issue)
        let selected = try XCTUnwrap(ContourPlot.plots(in: competing.reports.last?.minitabTables ?? []).first?.plot)
        XCTAssertEqual(selected.mesh[20][20], 26.97546728430994, accuracy: 1e-9)
        XCTAssertTrue(selected.samples.isEmpty)

        let saved = SigmaProject(workbook: result.workbook, runs: source.runs + result.reports)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: url) }
        try MinitabProjectWriting.encode(saved).write(to: url)
        let reopened = try WorkbookReading.openProject(url)
        XCTAssertEqual(reopened.runs.suffix(2).map(\.minitabTables), result.reports.map(\.minitabTables))
    }

    func testBinaryFactorialSurfacePredictsEventProbability() throws {
        let source = try project("FoodSpoilage.MWX", fixture: "MINITAB_BINARY_FACTORIAL_SAMPLES")
        let result = try execute("""
        BFFACTORIAL;
          RESPONSE C9 C10;
          FACTOR C5-C8;
          TERMS C5 C6 C7 C8 C5*C6 C5*C7 C5*C8 C6*C7 C6*C8 C7*C8.
        MSURFACE C9;
          SINGLE 2 3.
        """, source: source)
        XCTAssertNil(result.issue)
        XCTAssertEqual(result.reports.count, 2)
        let surface = try XCTUnwrap(ScatterPlot3D.plots(in: result.reports.last?.minitabTables ?? []).first?.plot)
        let mesh = try XCTUnwrap(surface.mesh)
        XCTAssertEqual([mesh.xs.first, mesh.xs.last, mesh.ys.first, mesh.ys.last], [5, 50, 10, 20])
        let model = try XCTUnwrap(result.reports.first?.binaryFactorialAnalysis?.predictionModel)
        for (i, j) in [(0, 0), (40, 0), (0, 40), (40, 40)] {
            let actual = mesh.values[j][i]
            let expected = try model.predict([.text("Formula1"), .number(15), .number(mesh.xs[i]), .number(mesh.ys[j])]).probability
            XCTAssertEqual(actual, expected, accuracy: 0.000005)
        }
    }

    func testGLMModelPlotsUseTrainingMeanDefaultsAndTheSameFittedGrid() throws {
        var data = [[Cell]](repeating: [], count: 5)
        for group in ["B", "A"] {
            for x in [-1.0, 2] {
                for y in [2.0, 5] {
                    for z in [8.0, 12] {
                        let response = 40 + 3*x - 2*y + 4*z + x*y + (group == "B" ? 10 : 0)
                        for offset in [-1.0, 1] {
                            let row: [Cell] = [.number(x), .number(y), .number(z), .text(group), .number(response + offset)]
                            for index in data.indices { data[index].append(row[index]) }
                        }
                    }
                }
            }
        }
        let excluded: [Cell] = [.number(2), .number(5), .number(99), .text("B"), .missing]
        for index in data.indices { data[index].append(excluded[index]) }
        let names = ["X", "Y", "Z", "Group", "Strength"]
        let columns = data.indices.map { index in
            Column(id: "C\(index + 1)", name: names[index], kind: index == 3 ? .text : .numeric,
                   values: data[index])
        }
        let sheet = Worksheet(id: 1, name: "Model plots", rowCount: data[0].count, columns: columns)
        let result = try SessionCommands.execute("""
            GLM;
              RESPONSE C5;
              CONTINUOUS C1 C2 C3;
              CATEGORICAL C4;
              TERMS C1 C2 C3 C4 C1*C2.
            REGRESS;
              RESPONSE C5;
              CONTINUOUS C1.
            """, workbook: Workbook(name: sheet.name, sheets: [sheet]), sheetID: sheet.id)
        XCTAssertNil(result.issue)
        XCTAssertEqual(result.reports.count, 2)
        let fit = try XCTUnwrap(result.reports.compactMap { FactorialEffectsPlot.RegressionFamily.generalLinear.model(in: $0) }.first)
        let held = OverlaidContour.defaultHoldingValues(for: fit, in: sheet)
        XCTAssertEqual(held["C3"], .number(10))
        XCTAssertEqual(held["C4"], .text("A"))
        let source = SigmaProject(workbook: result.workbook, runs: result.reports)
        let commands = """
            RMCONTOUR "general_linear_model|1";
              SINGLE 1 2;
              HOLD 0 0 10;
              CHOLD "A";
              LEVELS 70 85 100.
            MSURFACE "general_linear_model|1";
              SINGLE 1 2;
              HOLD 0 0 10;
              CHOLD "A".
            RMCONTOUR "general_linear_model|1";
              SINGLE 1 2;
              HOLD 0 0 8;
              CHOLD "B".
            """
        let plots = try execute(commands, source: source)
        XCTAssertNil(plots.issue)
        XCTAssertEqual(plots.reports.count, 3)
        let contour = try XCTUnwrap(ContourPlot.plots(in: plots.reports[0].minitabTables ?? []).first?.plot)
        let surface = try XCTUnwrap(ScatterPlot3D.plots(in: plots.reports[1].minitabTables ?? []).first?.plot)
        let override = try XCTUnwrap(ContourPlot.plots(in: plots.reports[2].minitabTables ?? []).first?.plot)
        XCTAssertEqual(surface.mesh?.values, contour.mesh)
        XCTAssertEqual(contour.mesh[0][0], 71, accuracy: 1e-9)
        XCTAssertEqual(override.mesh[40][40], 88, accuracy: 1e-9)
        XCTAssertEqual(contour.settings.footnote, "Z = 10, Group = A")
        XCTAssertEqual(override.settings.footnote, "Z = 8, Group = B")
    }

    func testProbabilityAndCountMeshesSurviveMPX() throws {
        let examples = [
            ("MINITAB_LOGISTIC_SAMPLES", "CreditSurvey.MWX",
             "RMCONTOUR 'American Express';\nSINGLE 2 1;\nLEVELS 0.8 0.2.\n",
             ["Annual Income", "Cash"], 0.000447488648407),
            ("MINITAB_POISSON_SAMPLES", "ResinDefects.MWX",
             "RMCONTOUR \"poisson_regression|1\";\nCHOLD \"large\";\nNLEVELS 3.\n",
             ["Hours Since Cleanse", "Temperature"], 69.4252296278)
        ]
        for (key, file, command, axes, expected) in examples {
            let source = try project(file, fixture: key)
            let execution = try execute(command, source: source)
            XCTAssertNil(execution.issue)
            let run = try XCTUnwrap(execution.reports.first)
            let contour = try XCTUnwrap(ContourPlot.plots(in: run.minitabTables ?? []).first?.plot)
            XCTAssertEqual([contour.settings.x.label, contour.settings.y.label], axes)
            XCTAssertEqual(contour.mesh[0][0], expected, accuracy: 1e-7)
            XCTAssertEqual(contour.levels.count, file == "CreditSurvey.MWX" ? 2 : 3)
            XCTAssertTrue(contour.samples.isEmpty)
            if file == "CreditSurvey.MWX" { XCTAssertEqual(contour.levels, [0.2, 0.8]) }
            else { XCTAssertEqual(contour.settings.footnote, "Size of Screw = large") }

            let published = file == "CreditSurvey.MWX"
            let sourceCommand = published ? "RMCONTOUR 'American Express'." : "RMCONTOUR 'Discoloration Defects';\nCHOLD \"large\"."
            let auto = try execute(sourceCommand, source: source)
            XCTAssertNil(auto.issue)
            let autoPlot = try XCTUnwrap(ContourPlot.plots(in: auto.reports.first?.minitabTables ?? []).first?.plot)
            XCTAssertEqual(autoPlot.levels, published ? [0.1, 0.3, 0.5, 0.7, 0.9] : [55, 60, 65, 70, 75, 80])

            let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
            defer { try? FileManager.default.removeItem(at: url) }
            let withReport = SigmaProject(workbook: execution.workbook, runs: source.runs + [run])
            try MinitabProjectWriting.encode(withReport).write(to: url)
            let reopened = try WorkbookReading.openProject(url)
            XCTAssertEqual(reopened.runs.count, withReport.runs.count)
            let saved = try XCTUnwrap(reopened.runs.first { $0.title == run.title })
            let restored = try XCTUnwrap(ContourPlot.plots(in: saved.minitabTables ?? []).first?.plot)
            XCTAssertEqual(restored.mesh, contour.mesh)
            XCTAssertEqual(restored.levels, contour.levels)
            XCTAssertEqual(restored.settings.footnote, contour.settings.footnote)
        }
    }

    func testAllPairsPanelsAndSeparateReports() throws {
        let source = try project("ThermalEnergyTest.MWX", fixture: "MINITAB_REGRESSION_SAMPLES")
        let command = "RMCONTOUR Insolation;\nALLPAIRS;\nHOLD 31 35 17;\n"
        let grouped = try execute(command + "PANEL.", source: source)
        XCTAssertNil(grouped.issue)
        XCTAssertEqual(grouped.reports.count, 1)
        let graphs = ContourPlot.plots(in: grouped.reports[0].minitabTables ?? []).map(\.plot)
        XCTAssertEqual(graphs.compactMap { $0.settings.footnote }, ["North = 17", "South = 35", "East = 31"])
        XCTAssertTrue(graphs.allSatisfy { $0.settings.modelPanel == true })

        let separate = try execute(command + "SEPARATE.", source: source)
        XCTAssertNil(separate.issue)
        XCTAssertEqual(Set(separate.reports.map(\.title)).count, 3)
        for invalid in ["SINGLE 1 1.", "ALLPAIRS;\nSINGLE 1 2.", "NLEVELS 12.", "LEVELS 0.2 0.2."] {
            XCTAssertNotNil(try execute("RMCONTOUR Insolation;\nHOLD 31 35 17;\n" + invalid, source: source).issue)
        }
    }

    func testModelSurfaceUsesContourPredictionsWithIndependentDisplaySettings() throws {
        let examples = [
            ("MINITAB_LOGISTIC_SAMPLES", "CreditSurvey.MWX", "'American Express'", "", [0.0, 1.0]),
            ("MINITAB_POISSON_SAMPLES", "ResinDefects.MWX", "'Discoloration Defects'", "CHOLD \"large\";\n", [45.0, 90.0])
        ]
        for (key, file, response, hold, range) in examples {
            let source = try project(file, fixture: key)
            let contourResult = try execute("RMCONTOUR " + response + ";\nSINGLE 2 1;\n" + hold + "NLEVELS 3.", source: source)
            let contour = try XCTUnwrap(ContourPlot.plots(in: contourResult.reports.first?.minitabTables ?? []).first?.plot)
            let command = """
            MSURFACE \(response);
            SINGLE 2 1;
            \(hold)LEVELS \(range[0]) \(range[1]);
            WIREFRAME;
            SFIT;
            ESIZE 1.5;
            VPOSITION 1.5 -3.5 1;
            GSAVE "surface.png".
            """
            let result = try execute(command, source: source)
            XCTAssertNil(result.issue)
            let report = try XCTUnwrap(result.reports.first)
            let graph = try XCTUnwrap(ScatterPlot3D.plots(in: report.minitabTables ?? []).first?.plot)
            XCTAssertEqual(graph.mesh?.values, contour.mesh)
            XCTAssertEqual(graph.mesh?.xs, contour.xs)
            XCTAssertEqual(graph.mesh?.ys, contour.ys)
            XCTAssertEqual(graph.settings.footnote, contour.settings.footnote)
            XCTAssertEqual(graph.settings.axes[2].minimum, range[0])
            XCTAssertEqual(graph.settings.axes[2].maximum, range[1])
            XCTAssertEqual(graph.settings.surfaceStyle?.wireframe, true)
            XCTAssertEqual(graph.settings.surfaceStyle?.edgeWidth, 1.5)
            XCTAssertTrue(graph.points.isEmpty)
            XCTAssertEqual(result.graphExports.first?.path, "surface.png")
            let saved = SigmaProject(workbook: result.workbook, runs: source.runs + [report])
            let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
            defer { try? FileManager.default.removeItem(at: url) }
            try MinitabProjectWriting.encode(saved).write(to: url)
            let reopened = try WorkbookReading.openProject(url)
            XCTAssertEqual(reopened.runs.count, saved.runs.count)
            let restored = try XCTUnwrap(reopened.runs.first { $0.title == report.title })
            let restoredGraph = try XCTUnwrap(ScatterPlot3D.plots(in: restored.minitabTables ?? []).first?.plot)
            XCTAssertEqual(restoredGraph.mesh?.values, graph.mesh?.values)
            XCTAssertEqual(restoredGraph.settings.surfaceStyle?.wireframe, true)
        }
        let thermal = try project("ThermalEnergyTest.MWX", fixture: "MINITAB_REGRESSION_SAMPLES")
        let panels = try execute("MSURFACE Insolation;\nALLPAIRS;\nPANEL;\nHOLD 31 35 17.", source: thermal)
        XCTAssertNil(panels.issue)
        XCTAssertEqual(panels.reports.count, 1)
        let graphs = ScatterPlot3D.plots(in: panels.reports.first?.minitabTables ?? []).map(\.plot)
        XCTAssertEqual(graphs.compactMap { $0.settings.footnote }, ["North = 17", "South = 35", "East = 31"])
        XCTAssertTrue(graphs.allSatisfy { $0.settings.modelPanel == true })
    }

    private func project(_ file: String, fixture: String) throws -> SigmaProject {
        guard let folder = ProcessInfo.processInfo.environment[fixture] else { throw XCTSkip(fixture) }
        return try WorkbookReading.openProject(URL(fileURLWithPath: folder).appendingPathComponent(file))
    }

    private func execute(_ command: String, source: SigmaProject) throws -> SessionCommands.Result {
        try SessionCommands.execute(command, workbook: source.workbook, sheetID: source.workbook.sheets[0].id,
                                    availableModels: source.runs)
    }
}
