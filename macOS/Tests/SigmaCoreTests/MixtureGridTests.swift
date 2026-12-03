import XCTest
@testable import SigmaCore

final class MixtureGridTests: XCTestCase {
    func testSimplexDesignPlotsFondueAtBothTemperaturesWithoutFitting() throws {
        guard let directory = ProcessInfo.processInfo.environment["MINITAB_MIXTURE_SAMPLES"] else {
            throw XCTSkip("MINITAB_MIXTURE_SAMPLES is not set")
        }
        let book = try WorkbookReading.read(URL(fileURLWithPath: directory).appendingPathComponent("FondueRecipe.MWX"))
        let sheet = try XCTUnwrap(book.sheets.first)
        let result = try SessionCommands.execute("""
            SPSIMP C5-C7;
              TYPE 2;
              SINGLE C5 C6 C7;
              PROCESS C8;
              LABEL C2;
              PANEL.
            """, workbook: book, sheetID: sheet.id)
        XCTAssertNil(result.issue)
        let report = try XCTUnwrap(result.reports.first)
        XCTAssertEqual(result.reports.count, 1)
        XCTAssertEqual(result.workbook, book)
        let tables = try XCTUnwrap(report.minitabTables)
        let data = tables.filter { $0.section == MixtureGrid.dataSection }
        XCTAssertEqual(data.map { $0.rows.count }, [9, 9])
        let plots = MixtureGrid.Plot.plots(in: tables)
        XCTAssertEqual(plots.map { $0.plot.settings.fixed }, [["Temperature = 80"], ["Temperature = 90"]])
        XCTAssertEqual(plots.map { $0.plot.boundary.count }, [4, 4])
        let first = try XCTUnwrap(plots.first?.plot.points.first)
        XCTAssertEqual(first.sample?.rows, [1])
        XCTAssertEqual(first.sample?.label, "16")
        for table in data {
            let types = table.rows.compactMap { $0[2].number }
            XCTAssertEqual(types.filter { $0 == 1 }.count, 4)
            XCTAssertEqual(types.filter { $0 == -1 }.count, 4)
            XCTAssertEqual(types.filter { $0 == 0 }.count, 1)
        }
        let target = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: target) }
        try MinitabProjectWriting.encode(SigmaProject(workbook: book, runs: result.reports)).write(to: target)
        let reopened = try WorkbookReading.openProject(target)
        XCTAssertEqual(reopened.runs.first?.minitabTables, tables)
    }

    func testSimplexMatrixAndAmountPanels() throws {
        let names = ["A", "B", "C", "D"]
        let pure: [[Double]] = [[1, 0, 0, 0], [0, 1, 0, 0], [0, 0, 1, 0], [0, 0, 0, 1]]
        let matrixColumns = names.enumerated().map { index, name in
            Column(id: "C\(index + 1)", name: name, kind: .numeric, values: pure.map { .number($0[index]) })
        }
        let matrix = Worksheet(id: 1, name: "Matrix", rowCount: 4, columns: matrixColumns)
        let matrices = try SessionCommands.execute("""
            SPSIMP C1-C4;
              TYPE 1;
              SINGLE C1 C2 C3 C4.
            """, workbook: Workbook(name: "Matrix", sheets: [matrix]), sheetID: matrix.id)
        XCTAssertNil(matrices.issue)
        XCTAssertEqual(matrices.reports.count, 1)
        let panels = MixtureGrid.Plot.plots(in: matrices.reports.first?.minitabTables ?? [])
        XCTAssertEqual(panels.map { $0.plot.points.count }, [3, 3, 3, 3])

        let compositions: [[Double]] = [[2, 0, 0], [0, 2, 0], [0, 0, 2], [4, 0, 0], [0, 4, 0], [0, 0, 4]]
        var cols = names.prefix(3).enumerated().map { index, name in
            Column(id: "C\(index + 1)", name: name, kind: .numeric, values: compositions.map { .number($0[index]) })
        }
        cols.append(Column(id: "C4", name: "Amount", kind: .numeric, values: compositions.map { .number($0.reduce(0, +)) }))
        let amounts = Worksheet(id: 2, name: "Amounts", rowCount: 6, columns: cols)
        let result = try SessionCommands.execute("""
            SPSIMP C1-C3;
              TYPE 3;
              AMOUNT C4;
              TOTAL 2 4;
              SEPARATE.
            """, workbook: Workbook(name: "Amounts", sheets: [amounts]), sheetID: amounts.id)
        XCTAssertNil(result.issue)
        XCTAssertEqual(result.reports.count, 2)
        let plots = result.reports.flatMap { MixtureGrid.Plot.plots(in: $0.minitabTables ?? []).map(\.plot) }
        XCTAssertEqual(plots.map { $0.settings.maxima }, [[2, 2, 2], [4, 4, 4]])
        XCTAssertEqual(plots.map { $0.points.count }, [3, 3])
    }

    func testFondueContourAndSurfaceMatchPublishedSetup() throws {
        guard let directory = ProcessInfo.processInfo.environment["MINITAB_MIXTURE_SAMPLES"] else {
            throw XCTSkip("MINITAB_MIXTURE_SAMPLES is not set")
        }
        let url = URL(fileURLWithPath: directory).appendingPathComponent("FondueRecipe.MWX")
        let book = try WorkbookReading.read(url)
        let sheet = try XCTUnwrap(book.sheets.first)
        let result = try SessionCommands.execute("""
            MIXREG C9 = C5 C6 C7 C5*C6 C6*C7 C5*C8 C6*C8 C7*C8;
              PROC C8;
              INUNIT 1;
              DESIGN.
            MIXCONTOUR C9;
              SINGLE C5 C6 C7;
              NMESH 1 51;
              NMESH 2 51;
              CMIN 0 0 0;
              ALLLEVELS;
              PANEL;
              LEVELS 35 55 75.
            MIXSURFACE C9;
              SINGLE C5 C6 C7;
              NMESH 1 51;
              NMESH 2 51;
              CMIN 0 0 0;
              FLOW.
            MIXCONTOUR C9;
              SINGLE C5 C6 C7;
              NMESH 1 41;
              NMESH 2 41.
            """, workbook: book, sheetID: sheet.id)
        XCTAssertNil(result.issue)
        XCTAssertEqual(result.reports.count, 4)
        let contour = try XCTUnwrap(result.reports.dropFirst().first?.minitabTables)
        let cool = try XCTUnwrap(contour.filter { $0.section == "MIXGRID · Точки" }.first)
        let hot = try XCTUnwrap(contour.filter { $0.section == "MIXGRID · Точки" }.last)
        for table in [cool, hot] {
            XCTAssertEqual(table.rows.count, 1326)
            XCTAssertEqual(table.rows.filter { $0[3] == .number(1) }.count, 146)
        }
        func value(_ table: MinitabProjectTable) throws -> Double {
            let row = table.rows.first { cells in
                abs((cells[0].number ?? -1) - 0.3) < 1e-10 && abs((cells[1].number ?? -1) - 0.3) < 1e-10
            }
            return try XCTUnwrap(row?[2].number)
        }
        XCTAssertEqual(try value(cool), 84.89157571679797, accuracy: 1e-8)
        XCTAssertEqual(try value(hot), 93.89157571679795, accuracy: 1e-8)
        XCTAssertEqual(contour.filter { $0.section == "MIXGRID · Граница" }.first?.rows.count, 4)
        let surface = try XCTUnwrap(result.reports[2].minitabTables?.first { $0.section == "MIXGRID · Точки" })
        XCTAssertEqual(surface.rows, cool.rows)
        XCTAssertEqual(result.workbook, book)
        let contourPlots = MixtureGrid.Plot.plots(in: contour)
        XCTAssertEqual(contourPlots.count, 2)
        XCTAssertEqual(contourPlots.first?.plot.triangles.count, 2500)
        XCTAssertEqual(contourPlots.first?.plot.settings.levels, [35, 55, 75])

        let cropped = try XCTUnwrap(MixtureGrid.Plot.plots(in: result.reports[3].minitabTables ?? []).first?.plot)
        XCTAssertEqual(cropped.settings.minima, [0.2, 0, 0.4])
        for (observed, expected) in zip(cropped.settings.maxima, [0.6, 0.4, 0.8]) {
            XCTAssertEqual(observed, expected, accuracy: 1e-12)
        }
        let anchor = try XCTUnwrap(cropped.points.first { abs($0.x - 0.25) < 1e-10 && abs($0.y - 0.75) < 1e-10 })
        XCTAssertTrue(anchor.inside)
        XCTAssertEqual(anchor.z, 84.89157571679797, accuracy: 1e-8)

        let destination = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: destination) }
        let project = SigmaProject(workbook: book, runs: result.reports)
        try MinitabProjectWriting.encode(project).write(to: destination)
        let reopened = try WorkbookReading.openProject(destination)
        let plots = reopened.runs.flatMap { MixtureGrid.Plot.plots(in: $0.minitabTables ?? []).map(\.plot) }
        XCTAssertEqual(plots.count, 4)
        XCTAssertEqual(plots.map { $0.settings.kind }, [.contour, .contour, .surface, .contour])
        XCTAssertEqual(plots[2].triangles.count, 2500)
        XCTAssertEqual(plots[3].settings.minima, cropped.settings.minima)
    }

    func testFondueOverlayUsesThreeResponseLimitsAndPreservesLayersInMPX() throws {
        guard let directory = ProcessInfo.processInfo.environment["MINITAB_MIXTURE_SAMPLES"] else {
            throw XCTSkip("MINITAB_MIXTURE_SAMPLES is not set")
        }
        let book = try WorkbookReading.read(URL(fileURLWithPath: directory).appendingPathComponent("FondueRecipe.MWX"))
        let sheet = try XCTUnwrap(book.sheets.first)
        let fits = (9...11).map { id in
            "MIXREG C\(id) = C5 C6 C7 C5*C6 C6*C7 C5*C8 C6*C8 C7*C8;\n  PROC C8;\n  INUNIT 1;\n  DESIGN."
        }.joined(separator: "\n")
        let result = try SessionCommands.execute(fits + "\n" + """
            MIXOVER;
              RESPONSE C9-C11;
              SINGLE C5 C6 C7;
              LEVELS 80 100 1.5 3 0 1.5;
              NMESH 1 41;
              NMESH 2 41.
            """, workbook: book, sheetID: sheet.id)
        XCTAssertNil(result.issue)
        let last = try XCTUnwrap(result.reports.last)
        let layers = MixtureGrid.Plot.plots(in: last.minitabTables ?? []).map(\.plot)
        XCTAssertEqual(layers.map { $0.settings.response }, ["Flavor", "Quantity", "Burned"])
        XCTAssertEqual(layers.map { $0.settings.levels }, [[80, 100], [1.5, 3], [0, 1.5]])
        let predictions = try layers.map { layer -> Double in
            let anchor = try XCTUnwrap(layer.points.first { abs($0.x - 0.25) < 1e-10 && abs($0.y - 0.75) < 1e-10 })
            XCTAssertTrue(anchor.inside)
            return anchor.z
        }
        for (value, expected) in zip(predictions, [84.8915757168, 2.250310958, 0.9]) {
            XCTAssertEqual(value, expected, accuracy: 1e-7)
        }
        XCTAssertEqual(result.workbook, book)
        let destination = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: destination) }
        try MinitabProjectWriting.encode(SigmaProject(workbook: book, runs: result.reports)).write(to: destination)
        let reopened = try WorkbookReading.openProject(destination)
        let restored = MixtureGrid.Plot.plots(in: reopened.runs.last?.minitabTables ?? []).map(\.plot)
        XCTAssertEqual(restored.map { $0.settings.levels }, layers.map { $0.settings.levels })
    }

    func testRectangularProcessPairUsesFixedMixture() throws {
        var a: [Cell] = [], b: [Cell] = [], c: [Cell] = [], x: [Cell] = [], y: [Cell] = [], z: [Cell] = []
        for composition in [[1.0, 0, 0], [0, 1, 0], [0, 0, 1]] {
            for hot in [-1.0, 1.0] {
                for fast in [-1.0, 1.0] {
                    a.append(.number(composition[0]))
                    b.append(.number(composition[1]))
                    c.append(.number(composition[2]))
                    x.append(.number(85 + 5 * hot))
                    y.append(.number(15 + 5 * fast))
                    let value = (10 + 3 * hot) * composition[0] + (20 - 2 * fast) * composition[1] + 30 * composition[2]
                    z.append(.number(value))
                }
            }
        }
        let columns = zip(["A", "B", "C", "Температура", "Скорость", "Отклик"], [a, b, c, x, y, z]).enumerated().map {
            Column(id: "C\($0.offset + 1)", name: $0.element.0, kind: .numeric, values: $0.element.1)
        }
        let sheet = Worksheet(id: 1, name: "Process", rowCount: z.count, columns: columns)
        let book = Workbook(name: "Process", sheets: [sheet])
        let result = try SessionCommands.execute("""
            MIXREG C6 = C1 C2 C3 C1*C4 C2*C5;
              PROC C4 C5;
              DESIGN.
            MIXSURFACE C6;
              ALLPAIRS;
              NMESH 1 4;
              NMESH 2 5.
            """, workbook: book, sheetID: sheet.id)
        XCTAssertNil(result.issue)
        let plot = try XCTUnwrap(MixtureGrid.Plot.plots(in: result.reports.last?.minitabTables ?? []).first?.plot)
        XCTAssertFalse(plot.settings.ternary)
        XCTAssertEqual(plot.settings.minima, [80, 10])
        XCTAssertEqual(plot.settings.maxima, [90, 20])
        XCTAssertEqual(plot.points.count, 20)
        XCTAssertEqual(plot.triangles.count, 24)
        XCTAssertEqual(try XCTUnwrap(plot.points.first?.z), 19.6666666666667, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(plot.points.last?.z), 20.3333333333333, accuracy: 1e-9)
    }
}
