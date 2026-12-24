import XCTest
@testable import SigmaCore

final class MixtureGridTests: XCTestCase {
    func testSpecialContourNormalizedTotalUsesEveryObservedAmount() throws {
        let totals = [10.0, 15, 25]
        var data = [[Cell]](repeating: [], count: 5)
        for total in totals {
            for axis in 0..<3 {
                for i in 0..<3 { data[i].append(.number(i == axis ? 1 : 0)) }
                data[3].append(.number(total))
                data[4].append(.number(total + Double(axis)))
            }
        }
        let columns = data.enumerated().map { i, values in
            Column(id: "C\(i+1)", name: "X\(i+1)", kind: .numeric, values: values)
        }
        let sheet = Worksheet(id: 1, name: "Blend", rowCount: 9, columns: columns)
        let book = Workbook(name: "Blend", sheets: [sheet])
        func run(_ options: String) throws -> SessionCommands.Result {
            try SessionCommands.execute("""
                MIXREG C5 = C1 C2 C3 C1*C4 C2*C4 C3*C4;
                  AMOUNT C4;
                  INUNIT 1;
                  DESIGN.
                SPCONT C5;
                  TYPE 3;
                  \(options).
                """, workbook: book, sheetID: sheet.id)
        }
        let result = try run("TOTAL 1")
        XCTAssertNil(result.issue)
        let plots = MixtureGrid.Plot.plots(in: result.reports.last?.minitabTables ?? []).map(\.plot)
        XCTAssertEqual(plots.count, 3)
        for (plot, total) in zip(plots, totals) {
            let first = try XCTUnwrap(plot.points.first)
            XCTAssertEqual(first.z, total + 2, accuracy: 1e-9)
        }
        for invalid in ["TOTAL 10 25", "TOTAL 10 16 25", "AMOUNT C1;\nTOTAL 1", "TOTAL 1;\nAHOLD 15"] {
            let bad = try run(invalid)
            XCTAssertNotNil(bad.issue, invalid)
            XCTAssertEqual(bad.worksheet, sheet)
        }
    }

    func testSpecialContourBuildsFourPanelsWithSharedLevels() throws {
        let vertices: [[Double]] = [[1,0,0,0], [0,1,0,0], [0,0,1,0], [0,0,0,1]]
        let data = vertices.map { $0 + $0 } + [[1,2,3,4,1.1,2.1,3.1,4.1]]
        let columns = data.enumerated().map { i, values in
            Column(id: "C\(i+1)", name: "X\(i+1)", kind: .numeric, values: values.map(Cell.number))
        }
        let sheet = Worksheet(id: 1, name: "Blend", rowCount: 8, columns: columns)
        let book = Workbook(name: "Blend", sheets: [sheet])
        func run(_ request: String) throws -> SessionCommands.Result {
            try SessionCommands.execute("MIXREG C5 = C1 C2 C3 C4;\nLINEAR;\nDESIGN.\n" + request,
                                        workbook: book, sheetID: sheet.id)
        }
        let result = try run("SPCONT C5;\nTYPE 1;\nSINGLE C4 C3 C2 C1;\nLABEL;\nNLEVELS 5;\nPANEL.")
        XCTAssertNil(result.issue)
        let plots = MixtureGrid.Plot.plots(in: result.reports.last?.minitabTables ?? []).map(\.plot)
        XCTAssertEqual(plots.map(\.settings.names), [["X4","X3","X2"], ["X4","X3","X1"],
                                                     ["X4","X2","X1"], ["X3","X2","X1"]])
        for plot in plots {
            XCTAssertEqual(plot.samples.count, 3)
            XCTAssertEqual(plot.samples.compactMap { $0.sample?.label }, ["2", "2", "2"])
            for sample in plot.samples {
                let rows = try XCTUnwrap(sample.sample?.rows)
                let first = try XCTUnwrap(rows.first)
                XCTAssertEqual(rows, [first, first + 4])
                XCTAssertTrue(plot.settings.names.contains("X\(first)"))
            }
            let coefficients = try plot.settings.names.map { try XCTUnwrap(Double($0.dropFirst())) + 0.05 }
            guard coefficients.count == 3 else { return XCTFail("Expected three components") }
            XCTAssertEqual(plot.points.count, 496)
            for point in plot.points {
                let z = coefficients[0] * point.x + coefficients[1] * point.y
                    + coefficients[2] * (1 - point.x - point.y)
                XCTAssertEqual(point.z, z, accuracy: 1e-9)
            }
            XCTAssertEqual(plot.settings.levels.count, 5)
            XCTAssertEqual(plot.settings.levels, plots.first?.settings.levels)
            XCTAssertEqual(plot.settings.scale, plots.first?.settings.scale)
        }
        let held = try run("SPCONT C5;\nCHOLD 0.1 0.2 0.3 0.4.")
        XCTAssertNil(held.issue)
        let slices = MixtureGrid.Plot.plots(in: held.reports.last?.minitabTables ?? []).map(\.plot)
        XCTAssertEqual(slices.count, 4)
        let fixed = [0.4, 0.3, 0.2, 0.1]
        for (slice, share) in zip(slices, fixed) {
            XCTAssertTrue(slice.samples.isEmpty)
            let coefficients = try slice.settings.names.map { try XCTUnwrap(Double($0.dropFirst())) }
            guard coefficients.count == 3 else { return XCTFail("Expected three axes") }
            XCTAssertEqual(slice.settings.maxima, Array(repeating: 1 - share, count: 3))
            XCTAssertEqual(slice.points.count, 496)
            for point in slice.points {
                let blend = [point.x, point.y, 1 - point.x - point.y].map { $0 * (1 - share) }
                XCTAssertEqual(blend.reduce(share, +), 1, accuracy: 1e-12)
                let moving = zip(coefficients, blend).reduce(0.0) { $0 + $1.0 * $1.1 }
                XCTAssertEqual(point.z, 0.05 + moving + share * (10 - coefficients.reduce(0, +)), accuracy: 1e-9)
            }
        }
        let ordinary = try run("MIXCONTOUR C5;\nSINGLE C1 C2 C3;\nCHOLD 0.4.")
        XCTAssertNil(ordinary.issue)
        let single = try XCTUnwrap(MixtureGrid.Plot.plots(in: ordinary.reports.last?.minitabTables ?? []).first)
        XCTAssertEqual(single.plot.points.map(\.z), slices.first?.points.map(\.z))
        let separate = try run("SPCONT C5;\nSEPARATE.")
        XCTAssertNil(separate.issue)
        XCTAssertEqual(separate.reports.count, result.reports.count + 3)
        for request in ["SPCONT C5;\nCHOLD 0.4.", "SPCONT C5;\nCHOLD 0 0 0 1.2.",
                        "SPCONT C5 C1.", "SPCONT C5;\nSINGLE C1 C2 C3 C3.",
                        "SPCONT C5;\nSINGLE C1 C2 C3 C5.", "SPCONT C5;\nTYPE 2."] {
            let bad = try run(request)
            XCTAssertNotNil(bad.issue, request)
            XCTAssertEqual(bad.worksheet, sheet)
        }
    }

    func testSimprocUsesAllEightCombinationsWithoutRunningMacros() throws {
        let rows = (0..<8).map { i in "0.2,0.3,0.5,\(i / 4),\(i / 2 % 2),\(i % 2 == 0 ? "A" : "B")" }
        let book = try DelimitedWorkbook.read(Data((["A,B,C,Heat,Speed,Line"] + rows).joined(separator: "\n").utf8), name: "Mix")
        let source = """
            %SIMPROC C1-C3;
              SINGLE C3 C2 C1;
              PROCESS C4-C6;
              TOTAL 1;
              LOWER 0 0 0;
              UPPER 1 1 1;
              LN1 0 1 0 0 0.6;
              PROPORTION;
              TITLE "Blend".
            """
        let result = try SessionCommands.execute(source, workbook: book, sheetID: 0)
        XCTAssertNil(result.issue)
        XCTAssertEqual(result.workbook, book)
        XCTAssertEqual(result.reports.count, 1)
        let saved = try SigmaProject.decode(SigmaProject(workbook: book, runs: result.reports).encode())
        let panels = MixtureGrid.Plot.plots(in: try XCTUnwrap(saved.runs.first?.minitabTables))
        XCTAssertEqual(panels.count, 8)
        for (i, panel) in panels.enumerated() {
            XCTAssertEqual(panel.plot.settings.fixed, ["Heat = \(i / 4)", "Speed = \(i / 2 % 2)", i % 2 == 0 ? "Line = A" : "Line = B"])
            XCTAssertEqual(panel.plot.settings.names, ["C", "B", "A"])
            XCTAssertEqual(panel.plot.boundary.count, 4)
            XCTAssertTrue(panel.plot.boundary.allSatisfy { $0.x + $0.y >= 0.4 - 1e-9 })
            let point = try XCTUnwrap(panel.plot.points.first)
            XCTAssertEqual(point.sample?.rows, [i + 1])
            XCTAssertEqual(point.x, 0.5, accuracy: 1e-9)
            XCTAssertEqual(point.y, 0.3, accuracy: 1e-9)
        }
        for option in ["PROCESS C4 C5", "PROCESS C4 C4 C6", "PROCESS C1 C5 C6", "PROCESS C4-C6;\nLN11 0 1 0 0 1",
                       "PROCESS C4-C6;\nUPPER 0.5 0.25 0.25", "PROCESS C4-C6;\nTOTAL 2", "TYPE 2"] {
            let rejected = try SessionCommands.execute("%SIMPROC C1-C3;\n" + option + ".", workbook: book, sheetID: 0)
            XCTAssertNotNil(rejected.issue, option)
            XCTAssertTrue(rejected.reports.isEmpty)
            XCTAssertEqual(rejected.workbook, book)
        }
        let other = try SessionCommands.execute("%SIMPROC_OTHER C1.", workbook: book, sheetID: 0)
        XCTAssertTrue(other.issue?.contains("Макросы Minitab") == true)
    }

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
            SPCONT C9;
              SINGLE C5 C6 C7;
              TYPE 2;
              PROCESS C8;
              NMESH 1 51;
              NMESH 2 51;
              CMIN 0 0 0;
              LEVELS 35 55 75.
            """, workbook: book, sheetID: sheet.id)
        XCTAssertNil(result.issue)
        XCTAssertEqual(result.reports.count, 5)
        let contour = try XCTUnwrap(result.reports.dropFirst().first?.minitabTables)
        let cool = try XCTUnwrap(contour.filter { $0.section == "MIXGRID · Точки" }.first)
        let hot = try XCTUnwrap(contour.filter { $0.section == "MIXGRID · Точки" }.last)
        let special = try XCTUnwrap(result.reports.last?.minitabTables)
        XCTAssertEqual(special.filter { $0.section == "MIXGRID · Точки" }.map(\.rows), [cool.rows, hot.rows])
        XCTAssertEqual(MixtureGrid.Plot.plots(in: special).count, 2)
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
        XCTAssertEqual(plots.count, 6)
        XCTAssertEqual(plots.map { $0.settings.kind }, [.contour, .contour, .surface, .contour, .contour, .contour])
        for (actual, expected) in zip(plots.suffix(2), contourPlots) {
            XCTAssertEqual(actual.settings.fixed, expected.plot.settings.fixed)
            XCTAssertEqual(actual.points.map(\.z), expected.plot.points.map(\.z))
        }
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
