import XCTest
@testable import SigmaCore

final class ContourPlotTests: XCTestCase {
    func testNativeContourKeepsSavedMeshAndOmitsClosingLevel() throws {
        func decode(_ z: [Double]) throws -> [MinitabProjectTable]? {
            let json = #"""
            {"Figure":{"ClassId":214,"FigureState":{"NumContourLevels":{"Value":4}},
              "ContourLevelsC":[1,3,4,7,7],"Panels":[{"GraphModels":[0]}],
              "DataRepList":[{"GraphType":13,"DataReps":[{"Key":2,"Value":{"Show":true}}]}],
              "AxisLabelStates":[
                {"AxisLabel":{"LabelText":{"WorksheetVar":{"WorksheetVarBody":{"VarData":{"VarDataBody":{"TextData":["X"]}}}}}}},
                {"AxisLabel":{"LabelText":{"WorksheetVar":{"WorksheetVarBody":{"VarData":{"VarDataBody":{"TextData":["Y"]}}}}}}}],
              "Legends":[{"Show":true,"LegendSection":[{"SectionHeader":{"SectionHeader":["Z"]}}]}],
              "GraphModels":[{"ClassId":215,"ShowData":true,"ContourGrid":{
                "IsOnRegularGrid":false,"XMeshSize":3,"YMeshSize":2,"XMesh":[1,2,4],"YMesh":[2,5],
                "ZValues":\#(z),"XData":[1,2,4],"YData":[2,5,2],"ZData":[4,2,1]}}]}}
            """#
            return try JSONDecoder().decode(MinitabContourDocument.self, from: Data(json.utf8)).tables()
        }
        let tables = try XCTUnwrap(decode([4, 3, 1, 6, 2, 5]))
        let plot = try XCTUnwrap(ContourPlot.plots(in: tables).first?.plot)
        XCTAssertEqual(plot.response, "Z")
        XCTAssertEqual(plot.settings.x.label, "X")
        XCTAssertEqual(plot.settings.y.label, "Y")
        XCTAssertEqual(plot.levels, [1, 3, 4, 7])
        XCTAssertEqual(plot.mesh, [[4, 3, 1], [6, 2, 5]])
        XCTAssertFalse(plot.isRegular)
        XCTAssertEqual(plot.samples.map(\.z), [4, 2, 1])
        XCTAssertNil(try decode([4, 3, 1, 6, 2]))
        XCTAssertNil(try decode([4, 3, 1, 6, 2, WorkbookReading.minitabMissingNumber]))
    }

    func testInvalidAutomaticLevelCountsAreRejectedWithoutTrap() throws {
        let mesh = FittedGraphMesh(xs: [0, 1], ys: [0, 1], values: [[0, 1], [2, 3]], isRegular: true)
        let column = Column(id: "C1", name: "X", kind: .numeric, values: [])
        var settings = ContourPlot.Settings()
        settings.levelCount = 2
        let valid = try ContourPlot.fitted(response: "Z", x: column, y: column, mesh: mesh,
                                           probability: false, settings: settings)
        XCTAssertEqual(valid.levels.count, 2)
        for values in [[], [[0, 1]], [[0, 1], [2]], [[0, 1], [2, Double.nan]]] {
            let malformed = FittedGraphMesh(xs: mesh.xs, ys: mesh.ys, values: values, isRegular: true)
            XCTAssertThrowsError(try ContourPlot.fitted(response: "Z", x: column, y: column, mesh: malformed,
                                                        probability: false, settings: settings))
        }
        for count in [Int.min, -1, 0, 1, 12, Int.max] {
            settings.levelCount = count
            XCTAssertThrowsError(try ContourPlot.fitted(response: "Z", x: column, y: column, mesh: mesh,
                                                        probability: false, settings: settings),
                                 "levelCount=\(count)") { error in
                XCTAssertTrue(error is SigmaError)
            }
        }
    }

    func testFlatMeshStaysOnContourBoundaryWithoutFlatteningCubicExtrema() {
        let flat = FittedGraphMesh(xs: [0, 1], ys: [0, 1], values: [[7, 7], [7, 7]], isRegular: true)
        for column in 0...96 {
            XCTAssertEqual(flat.value(x: Double(column) / 96, y: 0.5), 7)
        }
        let ridge = FittedGraphMesh(xs: [0, 1, 2, 3], ys: [0, 1],
                                    values: [[0, 7, 7, 0], [0, 7, 7, 0]], isRegular: true)
        XCTAssertEqual(ridge.value(x: 1.5, y: 0.5), 7.875)
    }

    func testUnevenAxisSpacingPreservesPlaneBetweenSurfaceNodes() throws {
        let mesh = FittedGraphMesh(xs: [1, 2, 4, 7], ys: [2, 3, 5],
                                   values: [[7, 8, 10, 13], [9, 10, 12, 15], [13, 14, 16, 19]],
                                   isRegular: true)
        let dense = try mesh.resampled(x: 13, y: 7, cancellation: {})
        for (row, y) in dense.ys.enumerated() {
            for (column, x) in dense.xs.enumerated() {
                XCTAssertEqual(dense.values[row][column], x + 2 * y + 2, accuracy: 1e-12)
            }
        }
    }

    func testResamplingValidatesLimitsBeforeAllocationAndPreservesLinearMesh() throws {
        let mesh = FittedGraphMesh(xs: [0, 2], ys: [0, 4], values: [[0, 4], [2, 6]], isRegular: true)
        let horizontal = try mesh.resampled(x: 3, y: nil, cancellation: {})
        XCTAssertEqual(horizontal.xs, [0, 1, 2])
        XCTAssertEqual(horizontal.ys, [0, 4])
        XCTAssertEqual(horizontal.values, [[0, 2, 4], [2, 4, 6]])
        let both = try mesh.resampled(x: 2, y: 3, cancellation: {})
        XCTAssertEqual(both.xs, [0, 2])
        XCTAssertEqual(both.ys, [0, 2, 4])
        XCTAssertEqual(both.values, [[0, 4], [1, 5], [2, 6]])
        for count in [-1, 0, 1, WorkbookReading.maxCells + 1, Int.max] {
            XCTAssertThrowsError(try mesh.resampled(x: count, y: nil, cancellation: {}), "x=\(count)")
        }
        XCTAssertThrowsError(try mesh.resampled(x: nil, y: -1, cancellation: {}))
        XCTAssertThrowsError(try mesh.resampled(x: 1_000, y: 1_001, cancellation: {}))
    }

    func testAutomaticContourLevelsMatchMinitab() throws {
        let cases: [(Double, Double, [Double])] = [
            (7, 19, [8, 10, 12, 14, 16, 18]),
            (-4, 8, [-4, -2, 0, 2, 4, 6, 8]),
            (0.0022, 0.0038, [0.0024, 0.0027, 0.003, 0.0033, 0.0036]),
            (449, 451, [449, 449.5, 450, 450.5, 451]),
            (-8.239855401666858e-10, -3.886097202469088e-11, [-7.5e-10, -6e-10, -4.5e-10, -3e-10, -1.5e-10]),
            (167.32334554699605, 167.32434554699606, [167.3234, 167.3236, 167.3238, 167.324, 167.3242]),
            (2.5, 2.5, [2, 2.2, 2.4, 2.6, 2.8, 3])
        ]
        for (low, high, expected) in cases {
            let csv = "X,Y,Z\n0,0,\(low)\n1,0,\(low)\n0,1,\(high)\n1,1,\(high)"
            let book = try DelimitedWorkbook.read(Data(csv.utf8), name: "Surface")
            let output = try SessionCommands.execute("CONTOURPLOT C3*C2*C1.", workbook: book, sheetID: book.sheets[0].id)
            XCTAssertNil(output.issue)
            let run = try XCTUnwrap(output.reports.first)
            let graph = try XCTUnwrap(ContourPlot.plots(in: run.minitabTables ?? []).first?.plot)
            let levels = try XCTUnwrap(graph.settings.levels)
            XCTAssertEqual(levels.count, expected.count, "\(low)...\(high)")
            for (calculated, reference) in zip(levels, expected) {
                XCTAssertEqual(calculated, reference, accuracy: max(abs(low), abs(high)) * 1e-12, "\(low)...\(high)")
            }
        }
    }

    func testRegularMeshRetainsObservationsAndRoundTrips() throws {
        let book = try DelimitedWorkbook.read(Data("X,Y,Quality\n0,0,0\n2,0,4\n0,2,6\n2,2,10".utf8), name: "Surface")
        let sheet = book.sheets[0]
        let command = "CONTOURPLOT 'Quality'*C2*C1;\nAPOLYNOMIAL;\nLEVELS 2 4 6 8;\nAREA;\nSYMBOL."
        let output = try SessionCommands.execute(command, workbook: book, sheetID: sheet.id)
        XCTAssertNil(output.issue)
        XCTAssertEqual(output.workbook, book)
        let report = try XCTUnwrap(output.reports.first)
        let graph = try XCTUnwrap(ContourPlot.plots(in: report.minitabTables ?? []).first?.plot)
        XCTAssertEqual(graph.levels, [2, 4, 6, 8])
        XCTAssertEqual(report.minitabSourceColumns, ["C3", "C2", "C1"])
        let tables = try XCTUnwrap(report.minitabTables)
        XCTAssertEqual(tables[1].rows, [[.missing, .number(0), .number(2)],
                                        [.number(0), .number(0), .number(4)],
                                        [.number(2), .number(6), .number(10)]])

        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: url) }
        try MinitabProjectWriting.encode(SigmaProject(workbook: book, runs: [report])).write(to: url)
        let reopened = try WorkbookReading.openProject(url)
        XCTAssertEqual(reopened.runs.first?.minitabTables, tables)
        XCTAssertEqual(reopened.runs.first?.minitabSourceColumns, report.minitabSourceColumns)
        XCTAssertEqual(reopened.workbook.sheets.first?.columns.map(\.values), sheet.columns.map(\.values))
    }

    func testDistanceWeightsAndMultipleResponses() throws {
        let book = try DelimitedWorkbook.read(Data("X,Y,Z,Q\n0,0,0,5\n2,0,2,7\n0,2,4,9".utf8), name: "Surface")
        let command = """
        CONT (C3-C4)*C2*C1;
          DISTANCE;
          NOSTANDARDIZE;
          POWER 2;
          NMESH 1 3;
          NMESH 2 3;
          NLEVELS 3.
        """
        let output = try SessionCommands.execute(command, workbook: book, sheetID: book.sheets[0].id)
        XCTAssertNil(output.issue)
        XCTAssertEqual(output.reports.count, 2)
        let mesh = try XCTUnwrap(output.reports.first?.minitabTables?[1])
        XCTAssertEqual(mesh.rows[0].map(\.number), [nil, 0, 1, 2])
        XCTAssertEqual(mesh.rows[2][2].number, 2)
        XCTAssertEqual(mesh.rows[3][1].number, 4)
        XCTAssertEqual(output.reports.last?.minitabTables?[1].rows[2][2].number, 7)
    }

    func testRectangularGridKeepsUnevenlySpacedCoordinates() throws {
        let data = "X,Y,Z\n0,0,2\n1,0,7\n4,0,3\n0,3,4\n1,3,9\n4,3,5"
        let book = try DelimitedWorkbook.read(Data(data.utf8), name: "Surface")
        let output = try SessionCommands.execute("""
        CONTOURPLOT C3*C2*C1.
        SURFACEPLOT C3*C2*C1.
        """, workbook: book, sheetID: book.sheets[0].id)
        XCTAssertNil(output.issue)

        let contours = output.reports.flatMap { ContourPlot.plots(in: $0.minitabTables ?? []) }
        let surfaces = output.reports.flatMap { ScatterPlot3D.plots(in: $0.minitabTables ?? []) }
        let contour = try XCTUnwrap(contours.first?.plot.fitted)
        let surface = try XCTUnwrap(surfaces.first?.plot.mesh)
        for mesh in [contour, surface] {
            XCTAssertTrue(mesh.isRegular)
            XCTAssertEqual(mesh.xs, [0, 1, 4])
            XCTAssertEqual(mesh.ys, [0, 3])
            XCTAssertEqual(mesh.values, [[2, 7, 3], [4, 9, 5]])
        }
    }

    func testRectangularGridUsesOriginalAxesUpTo101Levels() throws {
        for levels in [101, 102] {
            var samples: [ContourPlot.Sample] = []
            for x in 0..<levels {
                samples.append(.init(row: 2 * x + 1, x: Double(x), y: 0, z: Double(x)))
                samples.append(.init(row: 2 * x + 2, x: Double(x), y: 1, z: Double(x + 1)))
            }
            let mesh = try ContourPlot.fit(samples: samples, settings: .init(), cancellation: {})
            XCTAssertEqual(mesh.isRegular, levels == 101)
            XCTAssertEqual(mesh.xs.count, levels == 101 ? 101 : 15)
            XCTAssertEqual(mesh.ys.count, levels == 101 ? 2 : 15)
        }
    }

    func testDistanceMeshUsesMinitabAxisRanges() throws {
        let book = try DelimitedWorkbook.read(Data("X,Y,Z\n10,0,0\n20,2,3\n100,0.5,8\n110,0,20".utf8), name: "Surface")
        let sheet = book.sheets[0]
        let output = try SessionCommands.execute("""
        CONTOURPLOT C3*C2*C1;
          NMESH 1 3;
          NMESH 2 3.
        SURFACEPLOT C3*C2*C1;
          NMESH 1 3;
          NMESH 2 3.
        """, workbook: book, sheetID: sheet.id)
        XCTAssertNil(output.issue)
        let contours = output.reports.flatMap { ContourPlot.plots(in: $0.minitabTables ?? []) }
        let surfaces = output.reports.flatMap { ScatterPlot3D.plots(in: $0.minitabTables ?? []) }
        let contour = try XCTUnwrap(contours.first?.plot)
        let surface = try XCTUnwrap(surfaces.first?.plot.mesh)
        XCTAssertEqual(contour.xs, [10, 60, 110])
        XCTAssertEqual(contour.ys, [0, 1, 2])
        XCTAssertEqual(surface.values, contour.mesh)

        // Values returned by the Minitab 22.6 Distance routine for the same mesh.
        let expected: [Double] = [
            0, 8.875206683491427, 20,
            3.748615725359911, 7.616302386204131, 9.88790312912121,
            3.0894366887311016, 4.962340509246247, 8.407730665816526,
        ]
        for (actual, reference) in zip(contour.mesh.flatMap { $0 }, expected) {
            XCTAssertEqual(actual, reference, accuracy: 1e-12)
        }
    }

    func testAkimaRejectsInvalidInputsAndOversizedGridBeforeAllocation() {
        let basePoints: [SIMD2<Double>] = [SIMD2<Double>(0, 0), SIMD2<Double>(1, 0), SIMD2<Double>(0, 1)]
        let baseValues = [0.0, 1.0, 2.0]
        func reject(points: [SIMD2<Double>]? = nil, z: [Double]? = nil,
                    xs: [Double]? = nil, ys: [Double]? = nil, outside: Double? = nil) {
            XCTAssertThrowsError(try AkimaMesh.interpolate(points: points ?? basePoints, z: z ?? baseValues,
                                                           xs: xs ?? [0, 1], ys: ys ?? [0, 1],
                                                           outside: outside ?? 0, cancellation: {}))
        }
        reject(points: [])
        reject(z: [0, 1])
        reject(points: [SIMD2<Double>(0, 0), SIMD2<Double>(Double.nan, 0), SIMD2<Double>(0, 1)])
        reject(z: [0.0, .nan, 2.0])
        reject(z: [0, 1, WorkbookReading.minitabMissingNumber])
        reject(xs: [])
        reject(xs: [1, 0])
        reject(outside: Double.nan)
        reject(outside: WorkbookReading.minitabMissingNumber)
        let oversized = (0...1_000).map { Double($0) }
        reject(xs: oversized, ys: oversized)
    }

    func testAkimaMatchesMinitabOnAnIrregularMesh() throws {
        let data = "X,Y,Z\n0,0,0\n0,3,4\n1,2,6\n2,1,8\n3,3,2\n4,0,1"
        let book = try DelimitedWorkbook.read(Data(data.utf8), name: "Akima")
        let output = try SessionCommands.execute("""
        CONTOURPLOT C3*C2*C1;
          APOLYNOMIAL;
          NMESH 1 5;
          NMESH 2 4.
        SURFACEPLOT C3*C2*C1;
          APOLYNOMIAL;
          NMESH 1 5;
          NMESH 2 4;
          BOUNDARY -2.
        """, workbook: book, sheetID: book.sheets[0].id)
        XCTAssertNil(output.issue)
        let contours = output.reports.flatMap { ContourPlot.plots(in: $0.minitabTables ?? []) }
        let surfaces = output.reports.flatMap { ScatterPlot3D.plots(in: $0.minitabTables ?? []) }
        let contour = try XCTUnwrap(contours.first?.plot.fitted)
        let surface = try XCTUnwrap(surfaces.first?.plot.mesh)
        XCTAssertEqual(contour.xs, [0, 1, 2, 3, 4])
        XCTAssertEqual(contour.ys, [0, 1, 2, 3])
        let plot = try XCTUnwrap(contours.first?.plot)
        // Minitab 22.6 ContourConnectData, D76-Irregular-1219.MPX.
        for (x, y, level) in [(0.581245, 0.040330, 2.0), (0.938734, 0.294336, 4.0),
                              (1.920733, 0.331010, 6.0), (2.256195, 0.926843, 8.0)] {
            XCTAssertEqual(try XCTUnwrap(plot.value(x: x, y: y)), level, accuracy: 0.004)
        }
        XCTAssertGreaterThan(try XCTUnwrap(plot.value(x: 2.12, y: 0.95)), 8)
        XCTAssertLessThan(try XCTUnwrap(plot.value(x: 2, y: 1.12)), 8)
        XCTAssertNil(plot.value(x: -0.1, y: 0))
        for (r, y) in contour.ys.enumerated() {
            for (c, x) in contour.xs.enumerated() {
                XCTAssertEqual(plot.value(x: x, y: y), contour.values[r][c])
            }
        }
        // Unassigned nodes of the DLL's interpolation are filled by the caller.
        let expected: [Double?] = [0, 2.8220944684103904, 3.9607224115951993, 3.363690734426943, 1,
                                   2.198695396208299, 6.068627455166621, 8, 6.067653506461509, nil,
                                   3.7493349345980067, 6, 6.450980138356557, 4.215132678946193, nil,
                                   4, 4.491986423539707, 3.6356741042734884, 2, nil]
        for (index, value) in expected.enumerated() {
            XCTAssertEqual(contour.values[index / 5][index % 5], value ?? 0, accuracy: 1e-8)
            XCTAssertEqual(surface.values[index / 5][index % 5], value ?? -2, accuracy: 1e-8)
        }
    }

    func testMissingRowsAreSkippedAndSavedLevelsSurviveProjectReopen() throws {
        let book = try DelimitedWorkbook.read(Data("X,Y,Z\n0,0,1\n1,0,\n0,1,3\n1,1,5\n2,1,7\n".utf8), name: "Contour")
        let sheet = book.sheets[0]
        let command = "CONTOURPLOT C3*C2*C1;\nLEVELS 2 4 6;\nNMESH 1 4;\nNMESH 2 3;\nAREA;\nCONNECT;\nNOLEGEND."
        let output = try SessionCommands.execute(command, workbook: book, sheetID: sheet.id)
        XCTAssertNil(output.issue)
        let report = try XCTUnwrap(output.reports.first)
        let plot = try XCTUnwrap(ContourPlot.plots(in: try XCTUnwrap(report.minitabTables)).first?.plot)
        XCTAssertEqual(plot.samples.map(\.row), [1, 3, 4, 5])
        XCTAssertEqual(plot.levels, [2, 4, 6])
        XCTAssertEqual(plot.settings.xMesh, 4)
        XCTAssertEqual(plot.settings.yMesh, 3)
        XCTAssertTrue(plot.settings.showsArea)
        XCTAssertTrue(plot.settings.showsLines)
        XCTAssertFalse(plot.settings.showsLegend)

        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: url) }
        try MinitabProjectWriting.encode(SigmaProject(workbook: book, runs: [report])).write(to: url)
        let reopened = try WorkbookReading.openProject(url)
        let reopenedReport = try XCTUnwrap(reopened.runs.first)
        let restored = try XCTUnwrap(ContourPlot.plots(in: try XCTUnwrap(reopenedReport.minitabTables)).first?.plot)
        XCTAssertEqual(restored.samples.map(\.row), [1, 3, 4, 5])
        XCTAssertEqual(restored.levels, [2, 4, 6])
        XCTAssertEqual(restored.mesh, plot.mesh)
        XCTAssertEqual(restored.settings.xMesh, 4)
        XCTAssertEqual(restored.settings.yMesh, 3)
        XCTAssertTrue(restored.settings.showsLines)
        XCTAssertFalse(restored.settings.showsLegend)
    }
}
