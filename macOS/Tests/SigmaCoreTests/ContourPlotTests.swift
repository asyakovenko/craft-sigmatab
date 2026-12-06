import XCTest
@testable import SigmaCore

final class ContourPlotTests: XCTestCase {
    func testRegularMeshRetainsObservationsAndRoundTrips() throws {
        let book = try DelimitedWorkbook.read(Data("X,Y,Quality\n0,0,0\n2,0,4\n0,2,6\n2,2,10".utf8), name: "Surface")
        let sheet = book.sheets[0]
        let command = "CONTOURPLOT 'Quality'*C2*C1;\nAPOLYNOMIAL;\nLEVELS 2 4 6 8;\nAREA;\nSYMBOL."
        let output = try SessionCommands.execute(command, workbook: book, sheetID: sheet.id)
        XCTAssertNil(output.issue)
        XCTAssertEqual(output.workbook, book)
        let report = try XCTUnwrap(output.reports.first)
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
}
