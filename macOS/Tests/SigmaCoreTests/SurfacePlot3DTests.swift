import XCTest
@testable import SigmaCore

final class SurfacePlot3DTests: XCTestCase {
    func testNativeSpatialPlotsKeepCameraScalesAndSavedMesh() throws {
        guard let root = ProcessInfo.processInfo.environment["MINITAB_SAMPLES"] else {
            throw XCTSkip("MINITAB_SAMPLES is not set")
        }
        let file = URL(fileURLWithPath: root).appendingPathComponent("releases/20261218_D76_D82_ACCEPTANCE/D76-D78-Graph-1218.MPX")
        let project = try WorkbookReading.openProject(file)
        let graphs = project.runs.flatMap { $0.minitabGraphs ?? [] }
        let plots = graphs.compactMap { ScatterPlot3D.plots(in: $0.tables ?? []).first?.plot }
        XCTAssertEqual(plots.count, 2)
        for plot in plots {
            XCTAssertEqual(plot.settings.axes.map(\.label), ["C1", "C2", "C3"])
            XCTAssertEqual(plot.settings.axes.map(\.minimum), [0.64, 1.82, 6.28])
            XCTAssertEqual(plot.settings.axes.map(\.maximum), [7.36, 5.18, 20.24])
            XCTAssertEqual(plot.settings.axes[2].ticks, [10, 15, 20])
            XCTAssertEqual(plot.settings.position, SIMD3(1.45, -3.3, 1.65))
            XCTAssertEqual(plot.settings.up, SIMD3(-0.15, 0.4, 0.9))
        }
        for (verb, reference) in zip(["PLTX", "SURFACEPLOT"], plots) {
            let book = project.workbook
            let output = try SessionCommands.execute(verb + " C3*C2*C1.", workbook: book, sheetID: book.sheets[0].id)
            XCTAssertNil(output.issue)
            let tables = try XCTUnwrap(output.reports.first?.minitabTables)
            let generated = try XCTUnwrap(ScatterPlot3D.plots(in: tables).first?.plot)
            XCTAssertEqual(generated.settings.axes.map(\.minimum), reference.settings.axes.map(\.minimum))
            XCTAssertEqual(generated.settings.axes.map(\.maximum), reference.settings.axes.map(\.maximum))
            XCTAssertEqual(generated.settings.axes.map(\.ticks), reference.settings.axes.map(\.ticks))
            XCTAssertEqual(generated.settings.position, reference.settings.position)
            XCTAssertEqual(generated.settings.up, reference.settings.up)
        }
        let scatter = try XCTUnwrap(plots.first)
        XCTAssertEqual(scatter.points.count, 12)
        XCTAssertEqual(scatter.points.first?.values, SIMD3(1, 2, 7))
        let surface = try XCTUnwrap(plots.last)
        let contour = try XCTUnwrap(graphs.compactMap { ContourPlot.plots(in: $0.tables ?? []).first?.plot }.first)
        XCTAssertEqual(surface.mesh?.values, contour.mesh)
        XCTAssertEqual(surface.settings.surfaceStyle?.lights[2]?.color, 18)
        XCTAssertEqual(surface.settings.surfaceStyle?.lights[3]?.visible, false)
        XCTAssertEqual(try SigmaProject.decode(project.encode()), project)

        let members = project.runs.compactMap(\.minitabGraphCommand).flatMap { $0.members }
        let data = try XCTUnwrap(members.first { $0.key.hasSuffix("/figures/10/figure.json") }?.value)
        let scatterData = try XCTUnwrap(members.first { $0.key.hasSuffix("/figures/6/figure.json") }?.value)
        let linked = try JSONDecoder().decode(MinitabSpatialDocument.self, from: scatterData)
        let stored = try JSONDecoder().decode(MinitabSpatialDocument.self, from: data)
        var sheet = try XCTUnwrap(project.workbook.sheets.first)
        try sheet.moveColumns(["C3"], before: "C1")
        XCTAssertNotNil(linked.tables(source: sheet))
        let savedMesh = try XCTUnwrap(surface.mesh?.values)
        let z = try XCTUnwrap(sheet.columns.first { $0.id == "C3" })
        try sheet.deleteColumn(id: z.id)
        try sheet.addColumn(name: z.name, kind: z.kind)
        XCTAssertEqual(sheet.columns.last?.id, z.id)
        sheet.columns[sheet.columns.count - 1].values = z.values
        XCTAssertNil(linked.tables(source: sheet))
        let restored = try XCTUnwrap(stored.tables(source: sheet))
        XCTAssertEqual(ScatterPlot3D.plots(in: restored).first?.plot.mesh?.values, savedMesh)

        var doc = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        var figure = try XCTUnwrap(doc["Figure"] as? [String: Any])
        var models = try XCTUnwrap(figure["GraphModels"] as? [[String: Any]])
        var grid = try XCTUnwrap(models[0]["ContourGrid"] as? [String: Any])
        grid["ZValues"] = [1, 2]
        models[0]["ContourGrid"] = grid
        figure["GraphModels"] = models
        doc["Figure"] = figure
        let damaged = try JSONDecoder().decode(MinitabSpatialDocument.self, from: JSONSerialization.data(withJSONObject: doc))
        XCTAssertNil(damaged.tables(source: project.workbook.sheets.first))
    }

    func testSpatialCommandsUseNativeCameraUnlessExplicitlyOverridden() throws {
        let book = try DelimitedWorkbook.read(Data("X,Y,Z\n0,0,1\n1,0,2\n0,1,3\n1,1,4".utf8), name: "Camera")
        for verb in ["PLTX", "SURFACEPLOT"] {
            for custom in [false, true] {
                let suffix = custom ? ";\nVPOSITION 2 -5 2;\nVUP 0 0 1." : "."
                let result = try SessionCommands.execute(verb + " C3*C2*C1" + suffix,
                                                         workbook: book, sheetID: book.sheets[0].id)
                XCTAssertNil(result.issue)
                let tables = try XCTUnwrap(result.reports.first?.minitabTables)
                let settings = try XCTUnwrap(ScatterPlot3D.plots(in: tables).first?.plot.settings)
                XCTAssertEqual(settings.position, custom ? SIMD3(2, -5, 2) : SIMD3(1.45, -3.3, 1.65))
                XCTAssertEqual(settings.up, custom ? SIMD3(0, 0, 1) : SIMD3(-0.15, 0.4, 0.9))
            }
        }
    }

    func testSurfaceLightingDefaultsAndExplicitOverride() throws {
        let book = try DelimitedWorkbook.read(Data("X,Y,Z\n0,0,1\n1,0,2\n0,1,3\n1,1,4".utf8), name: "Lights")
        func style(_ suffix: String) throws -> ScatterPlot3D.SurfaceStyle {
            let result = try SessionCommands.execute("SURFACEPLOT C3*C2*C1" + suffix, workbook: book, sheetID: book.sheets[0].id)
            XCTAssertNil(result.issue)
            let tables = try XCTUnwrap(result.reports.first?.minitabTables)
            return try XCTUnwrap(ScatterPlot3D.plots(in: tables).first?.plot.settings.surfaceStyle)
        }
        let defaults = try style(".")
        XCTAssertEqual(defaults.brightness, 50)
        XCTAssertEqual(defaults.lights.count, 3)
        XCTAssertEqual(defaults.lights[1]?.position, SIMD3(0, 1, 1))
        XCTAssertEqual(defaults.lights[2]?.position, SIMD3(0, 0, -1))
        XCTAssertEqual(defaults.lights[2]?.color, 18)
        XCTAssertEqual(defaults.lights[3]?.position, SIMD3(1, -1, 0))
        XCTAssertEqual(defaults.lights.filter { $0.value.visible }.keys.sorted(), [1, 2])
        let custom = try style(";\n LBRIGHT 75;\n LIGHT 2 1 0 1.")
        XCTAssertEqual(custom.brightness, 75)
        XCTAssertEqual(custom.lights.count, 1)
        XCTAssertEqual(custom.lights[2]?.position, SIMD3(1, 0, 1))
    }

    func testWireframeReportRetainsMeshAndProject() throws {
        let book = try DelimitedWorkbook.read(Data("Time,Temp,Quality\n24,350,1\n26,350,3\n24,375,4\n26,375,6".utf8), name: "Dinner")
        let sheet = book.sheets[0]
        let command = """
        SURFACEPLOT C3*C2*C1;
          WIREFRAME;
          SFIT;
            ECOLOR 64;
          SYMBOL;
          GSAVE "Wireframe.png";
            PNGC.
        """
        let result = try SessionCommands.execute(command, workbook: book, sheetID: sheet.id)
        XCTAssertNil(result.issue)
        XCTAssertEqual(result.workbook, book)
        XCTAssertEqual(result.graphExports.map(\.path), ["Wireframe.png"])
        let report = try XCTUnwrap(result.reports.first)
        XCTAssertEqual(report.minitabSourceColumns, ["C3", "C2", "C1"])
        let tables = try XCTUnwrap(report.minitabTables)
        let fitted = try XCTUnwrap(tables.first { $0.section == "SURFACEPLOT · Сетка" })
        XCTAssertEqual(fitted.rows, [
            [.missing, .number(24), .number(26)],
            [.number(350), .number(1), .number(3)],
            [.number(375), .number(4), .number(6)]
        ])

        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: url) }
        try MinitabProjectWriting.encode(SigmaProject(workbook: book, runs: [report])).write(to: url)
        let reopened = try WorkbookReading.openProject(url)
        let plot = try XCTUnwrap(ScatterPlot3D.plots(in: reopened.runs.first?.minitabTables ?? []).first?.plot)
        XCTAssertEqual(plot.settings.surfaceStyle?.edgeColor, 64)
        XCTAssertEqual(plot.settings.surfaceStyle?.wireframe, true)
        XCTAssertEqual(plot.settings.symbols, true)
        XCTAssertEqual(reopened.runs.first?.minitabTables, tables)
        XCTAssertEqual(reopened.runs.first?.minitabSourceColumns, report.minitabSourceColumns)
        XCTAssertEqual(reopened.workbook.sheets[0].columns.map(\.values), sheet.columns.map(\.values))
    }

    func testMissingRowsAndSurfaceOptionsSurviveProjectReopen() throws {
        let book = try DelimitedWorkbook.read(Data("X,Y,Z\n24,350,1\n26,350,3\n24,375,4\n26,,\n28,375,6\n".utf8), name: "Surface")
        let sheet = book.sheets[0]
        let command = """
        SURFACEPLOT C3*C2*C1;
          NMESH 1 4;
          NMESH 2 3;
          POWER 3;
          NOSTANDARDIZE;
          LBRIGHT 75;
          VBOX 2;
          SFIT;
          SYMBOL;
            TYPE 2;
            COLOR 64;
            SIZE 2;
          PROJECT;
            DIRECTION 2;
            BASE 0.
        """
        let output = try SessionCommands.execute(command, workbook: book, sheetID: sheet.id)
        XCTAssertNil(output.issue)
        let report = try XCTUnwrap(output.reports.first)
        let plot = try XCTUnwrap(ScatterPlot3D.plots(in: try XCTUnwrap(report.minitabTables)).first?.plot)
        XCTAssertEqual(plot.points.map(\.row), [1, 2, 3, 5])
        XCTAssertTrue(plot.points.allSatisfy { $0.base == 0 })
        XCTAssertEqual(plot.mesh?.xs.count, 4)
        XCTAssertEqual(plot.mesh?.ys.count, 3)
        XCTAssertEqual(plot.settings.box, 2)
        XCTAssertEqual(plot.settings.direction, 2)
        XCTAssertEqual(plot.settings.symbol, 2)
        XCTAssertEqual(plot.settings.color, 64)
        XCTAssertEqual(plot.settings.symbolSize, 2)
        XCTAssertTrue(plot.settings.projects)
        XCTAssertEqual(plot.settings.surfaceStyle?.brightness, 75)
        XCTAssertEqual(plot.settings.surfaceStyle?.wireframe, false)

        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: url) }
        try MinitabProjectWriting.encode(SigmaProject(workbook: book, runs: [report])).write(to: url)
        let reopened = try WorkbookReading.openProject(url)
        let restored = try XCTUnwrap(reopened.runs.first?.minitabTables.flatMap { ScatterPlot3D.plots(in: $0).first?.plot })
        XCTAssertEqual(restored.points.map(\.row), [1, 2, 3, 5])
        XCTAssertEqual(restored.mesh?.values, plot.mesh?.values)
        XCTAssertEqual(restored.settings.box, 2)
        XCTAssertEqual(restored.settings.direction, 2)
        XCTAssertEqual(restored.settings.symbol, 2)
        XCTAssertEqual(restored.settings.color, 64)
        XCTAssertEqual(restored.settings.symbolSize, 2)
        XCTAssertTrue(restored.settings.projects)
        XCTAssertEqual(restored.settings.surfaceStyle?.brightness, 75)
        XCTAssertEqual(restored.settings.surfaceStyle?.wireframe, false)
    }
}
