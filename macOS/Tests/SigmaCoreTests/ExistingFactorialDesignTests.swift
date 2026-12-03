import XCTest
@testable import SigmaCore

final class ExistingFactorialDesignTests: XCTestCase {
    func testTwoLevelKeepsSuppliedRolesAndWorksheetValues() throws {
        let sheet = try worksheet([
            numeric("Time", [20, 50, 20, 55, 35, nil]),
            numeric("Temperature", [150, 150, 200, 200, 175, nil]),
            numeric("Strength", [12, 18, 21, 33, 23, 40]),
            numeric("PlanOrder", [4, 2, 1, 3, 5, nil]),
            numeric("Center", [1, 1, 1, 1, 0, nil]),
            numeric("RunOrder", [100, nil, nil, nil, nil, nil])
        ])
        var options = ExistingFactorialDesign.Options(kind: .twoLevel, factors: ["C1", "C2"])
        options.standardOrder = "C4"
        options.pointType = "C5"
        options.levels["C1"] = [.number(20), .number(50)]

        let result = try ExistingFactorialDesign.define(in: sheet, options: options)
        let layout = try XCTUnwrap(result.factorialLayout)
        XCTAssertEqual(result.id, sheet.id)
        XCTAssertEqual(result.rowCount, 6)
        XCTAssertEqual(Array(result.columns.prefix(sheet.columns.count)), sheet.columns)
        XCTAssertEqual(layout.factors, ["C1", "C2"])
        XCTAssertEqual(layout.standardOrder, "C4")
        XCTAssertEqual(layout.center, "C5")
        XCTAssertEqual(layout.levels["C1"], [.number(20), .number(50)])
        XCTAssertEqual(result.columns.dropFirst(6).map(\.name), ["RunOrder_2", "Blocks"])
        XCTAssertEqual(result.columns[6].values, [.number(1), .number(2), .number(3), .number(4), .number(5), .missing])
        XCTAssertEqual(try roundTrip(result).factorialLayout, layout)
        let analysis = try SessionCommands.execute("""
            FFACTORIAL;
              RESPONSE C3;
              FACTOR C1 C2;
              CTPT C5;
              XMATRIX M1.
            """, workbook: Workbook(name: "DOE", sheets: [result]), sheetID: result.id)
        XCTAssertNil(analysis.issue, analysis.issue ?? "")
        let matrix = try analysis.worksheet.matrixColumns(1)
        XCTAssertEqual(try XCTUnwrap(matrix[2].values[3].number), 4.0 / 3.0, accuracy: 1e-12)
    }

    func testGeneralFullKeepsPointTypesAndCategoryOrder() throws {
        var catalyst = Column(id: "", name: "Catalyst", kind: .text,
                              values: ["B", "A", "C", "B", "A", "C"].map(Cell.text))
        catalyst.levelOrder = [.text("C"), .text("B"), .text("A")]
        let sheet = try worksheet([
            catalyst, numeric("Time", [5, 5, 5, 10, 10, 10]), numeric("Points", [1, 1, 2, 1, 1, 0]),
            numeric("Response", [4, 2, 3, 7, 6, 8])
        ])
        var options = ExistingFactorialDesign.Options(kind: .generalFull, factors: ["C1", "C2"])
        options.pointType = "C3"
        let result = try ExistingFactorialDesign.define(in: sheet, options: options)
        let layout = try XCTUnwrap(result.factorialLayout)
        XCTAssertEqual(layout.isGeneralFull, true)
        XCTAssertEqual(layout.levels["C1"], catalyst.levelOrder)
        XCTAssertEqual(layout.center, "C3")
        XCTAssertEqual(try roundTrip(result).factorialLayout, layout)

        var workbook = Workbook(name: "DOE", sheets: [result])
        try workbook.replaceSheet(result)
        let analysis = try SessionCommands.execute("""
            GFACTORIAL;
              RESPONSE C4;
              FACTOR C1 C2.
            """, workbook: workbook, sheetID: result.id)
        XCTAssertNil(analysis.issue, analysis.issue ?? "")
        XCTAssertEqual(analysis.reports.count, 1)
    }

    func testSplitPlotCreatesWholePlotGroupsAndRejectsChangingHardFactor() throws {
        let sheet = try worksheet([
            numeric("Additive", [2, 5, 2, 5, 2, 5, 2, 5]),
            numeric("Temperature", [350, 350, 550, 550, 350, 350, 550, 550]),
            numeric("Strength", [29, 42, 37, 49, 32, 41, 38, 52]),
            numeric("ImproperGroups", [1, 1, 1, 2, 2, 3, 4, 4])
        ])
        var options = ExistingFactorialDesign.Options(kind: .splitPlot, factors: ["C1", "C2"])
        options.hardToChange = ["C2"]
        options.wholePlotSize = 2
        let result = try ExistingFactorialDesign.define(in: sheet, options: options)
        let layout = try XCTUnwrap(result.factorialLayout)
        let split = try XCTUnwrap(layout.splitPlot)
        XCTAssertEqual(split.hardToChange, ["C2"])
        XCTAssertEqual(result.columns.first { $0.id == split.wholePlots }?.values,
                       [1, 1, 2, 2, 3, 3, 4, 4].map { .number(Double($0)) })
        XCTAssertEqual(try roundTrip(result).factorialLayout, layout)
        XCTAssertEqual(Array(result.columns.prefix(sheet.columns.count)), sheet.columns)

        options.wholePlotSize = nil
        options.wholePlots = "C4"
        XCTAssertThrowsError(try ExistingFactorialDesign.define(in: sheet, options: options)) { failure in
            XCTAssertTrue(failure.localizedDescription.contains("Temperature"), failure.localizedDescription)
        }
    }

    func testSessionCommandsKeepBookAtomicAndRoundTripNaturalLabels() throws {
        let sheet = try worksheet([
            numeric("A", [-1, 1, -1, 1]), numeric("B", [-1, -1, 1, 1]),
            numeric("Blocks", [1, 1, 2, 2]), numeric("Whole plots", [1, 1, 2, 2]), numeric("Y", [4, 7, 8, 10])
        ])
        let workbook = Workbook(name: "DOE", sheets: [sheet])
        let two = try SessionCommands.execute("""
            CFFD C1-C2;
              LEVELS 20 50, "Before" "After";
              INUNIT 0;
              BLOCKS C3.
            """, workbook: workbook, sheetID: sheet.id)
        XCTAssertNil(two.issue, two.issue ?? "")
        let layout = try XCTUnwrap(two.worksheet.factorialLayout)
        XCTAssertTrue(layout.coded)
        XCTAssertEqual(two.workbook.sheets.first?.factorialLayout, layout)
        XCTAssertEqual(layout.levels["C2"], [.text("Before"), .text("After")])
        XCTAssertEqual(try roundTrip(two.worksheet).factorialLayout, layout)
        XCTAssertEqual(Array(two.worksheet.columns.prefix(sheet.columns.count)), sheet.columns)
        let fitted = try SessionCommands.execute("""
            FFACTORIAL;
              RESPONSE C5;
              FACTOR C1 C2.
            """, workbook: two.workbook, sheetID: sheet.id)
        XCTAssertNil(fitted.issue, fitted.issue ?? "")
        XCTAssertEqual(fitted.reports.first?.factorialAnalysis?.factors.last?.low, .text("Before"))

        let split = try SessionCommands.execute("""
            CSPD C1 C2;
              HTC C2;
              WP C4.
            """, workbook: workbook, sheetID: sheet.id)
        XCTAssertNil(split.issue, split.issue ?? "")
        XCTAssertEqual(split.worksheet.factorialLayout?.splitPlot?.wholePlots, "C4")
        let invalid = try SessionCommands.execute("""
            CGFD C1 C2;
              BLOCKS C1.
            """, workbook: workbook, sheetID: sheet.id)
        XCTAssertEqual(invalid.workbook, workbook)
        XCTAssertTrue(invalid.issue?.contains("разные столбцы") == true, invalid.issue ?? "")
    }

    func testCustomSurfaceRebuildsSealStrengthAndFitsOriginalModel() throws {
        guard let folder = ProcessInfo.processInfo.environment["MINITAB_RESPONSE_SURFACE_SAMPLES"] else {
            throw XCTSkip("MINITAB_RESPONSE_SURFACE_SAMPLES is not set")
        }
        let source = URL(fileURLWithPath: folder).appendingPathComponent("SealStrength.MWX")
        let original = try XCTUnwrap(WorkbookReading.openProject(source).workbook.sheets.first)
        let reference = try XCTUnwrap(original.responseSurfacePlan)
        var sheet = original
        sheet.responseSurfacePlan = nil
        let workbook = Workbook(name: "Seal Strength", sheets: [sheet])
        let levels = reference.columns.factors.flatMap { reference.columns.levels[$0] ?? [] }
            .compactMap(\.number).map { String($0) }.joined(separator: " ")
        let command = """
        CRSD C5-C8;
          LEVELS \(levels);
          INUNIT 1;
          DESIGN 1;
          PTTYPE C3;
          SORDER C1;
          RORDER C2;
          BLOCKS C4.
        RSREG;
          RESPONSE C9;
          FACTOR C5-C8.
        """
        let execution = try SessionCommands.execute(command, workbook: workbook, sheetID: sheet.id)
        XCTAssertNil(execution.issue, execution.issue ?? "")
        let defined = execution.worksheet
        XCTAssertEqual(defined.columns, sheet.columns)
        XCTAssertEqual(defined.responseSurfacePlan, reference)
        XCTAssertNotEqual(defined.dataRevision, sheet.dataRevision)
        XCTAssertEqual(try roundTrip(defined).responseSurfacePlan, reference)
        XCTAssertEqual(try SigmaProject.decode(SigmaProject(workbook: execution.workbook, runs: execution.reports).encode())
            .workbook.sheets.first?.responseSurfacePlan, reference)
        let fit = try XCTUnwrap(execution.reports.last?.regression)
        XCTAssertEqual(fit.errorDF, 16)
        XCTAssertEqual(fit.s, 4.40228, accuracy: 0.00001)
        XCTAssertEqual(fit.rSquared, 0.7858, accuracy: 0.0001)
    }

    func testCustomSurfaceDefaultsAndCategoricalFactorsPreserveData() throws {
        let sheet = try worksheet([
            numeric("Time", [-1, 1, -1, 1, 0, 0]),
            numeric("Temperature", [-1, -1, 1, 1, 0, 0]),
            numeric("Lot", [20, 20, 60, 60, 20, 60]),
            numeric("Strength", [12, 18, 21, 33, 23, 40])
        ])
        let workbook = Workbook(name: "DOE", sheets: [sheet])
        let result = try SessionCommands.execute("""
        CRSD C1 C2;
          CFACTORS C3;
          LEVELS 20 50, 150 200;
          INUNIT 0;
          DESIGN 1.
        """, workbook: workbook, sheetID: sheet.id)
        XCTAssertNil(result.issue, result.issue ?? "")
        let recorded = try XCTUnwrap(result.worksheet.responseSurfacePlan)
        XCTAssertEqual(recorded.columns.levels["C1"], [.number(20), .number(50)])
        XCTAssertEqual(recorded.columns.levels["C3"], [.number(20), .number(60)])
        XCTAssertTrue(recorded.columns.coded)
        XCTAssertEqual(recorded.categorical, ["C3"])
        let reopened = try roundTrip(result.worksheet)
        XCTAssertEqual(reopened.responseSurfacePlan, recorded)
        XCTAssertEqual(reopened.columns.prefix(sheet.columns.count).map(\.values), sheet.columns.map(\.values))
        XCTAssertEqual(Array(result.worksheet.columns.prefix(sheet.columns.count)), sheet.columns)
        XCTAssertEqual(result.worksheet.columns.dropFirst(4).map(\.name), ["StdOrder", "RunOrder", "PtType", "Blocks"])
        XCTAssertEqual(result.worksheet.columns[6].values, Array(repeating: .number(1), count: 6))

        let invalid = try SessionCommands.execute("""
        CRSD C1 C2;
          BLOCKS C2.
        """, workbook: workbook, sheetID: sheet.id)
        XCTAssertNotNil(invalid.issue)
        XCTAssertEqual(invalid.workbook, workbook)
    }

    func testCustomScreeningRebuildsUltrasonicAndFitsPublishedModel() throws {
        guard let folder = ProcessInfo.processInfo.environment["MINITAB_DSD_SAMPLES"] else {
            throw XCTSkip("MINITAB_DSD_SAMPLES is not set")
        }
        let file = URL(fileURLWithPath: folder).appendingPathComponent("ultrasonic_cleaner.MWX")
        var sheet = try XCTUnwrap(WorkbookReading.read(file).sheets.first)
        let reference = try XCTUnwrap(sheet.responseSurfacePlan)
        sheet.responseSurfacePlan = nil
        let workbook = Workbook(name: "Ultrasonic", sheets: [sheet])
        let execution = try SessionCommands.execute("""
        CDSD C5-C11;
          LEVELS 0.1 1 0.1 1 1 10 1 10 0 10 0 10 0 10;
          INUNIT 1;
          PTTYPE C3;
          SORDER C1;
          RORDER C2;
          BLOCKS C4.
        SCREEN;
          RESPONSE C12.
        """, workbook: workbook, sheetID: sheet.id)
        XCTAssertNil(execution.issue, execution.issue ?? "")
        XCTAssertEqual(execution.worksheet.columns, sheet.columns)
        XCTAssertEqual(execution.worksheet.responseSurfacePlan, reference)
        XCTAssertNotEqual(execution.worksheet.dataRevision, sheet.dataRevision)
        XCTAssertEqual(try roundTrip(execution.worksheet).responseSurfacePlan, reference)
        let fit = try XCTUnwrap(execution.reports.last?.regression)
        XCTAssertEqual(fit.errorDF, 9)
        XCTAssertEqual(fit.s, 50.9634, accuracy: 0.00005)
        XCTAssertEqual(fit.rSquared, 0.7256, accuracy: 0.00005)
        XCTAssertEqual(fit.coefficients[1].estimate, 52.4071428571, accuracy: 1e-9)
    }

    func testCustomScreeningPreservesCodedTextAndDefaultRoles() throws {
        let sheet = try worksheet([
            numeric("Catalyst code", [-1, 1, -1, 1, -1, 1]),
            numeric("Time code", [-1, -1, 0, 0, 1, 1]),
            numeric("Strength", [7, 11, 9, 13, 11, 15]),
            numeric("Wrong point type", [0, 1, -1, 2, 1, 2]),
            numeric("Events", [25, 50, 35, 60, 45, 70]),
            numeric("Trials", Array(repeating: 100, count: 6))
        ])
        let workbook = Workbook(name: "DOE", sheets: [sheet])
        let command = """
        CDSD C1 C2;
          LEVELS "Zinc" "Aluminum", 20 50;
          INUNIT 0.
        """
        let analysis = """
        SCREEN;
          RESPONSE C3.
        BSCREEN;
          RESPONSE C5 C6.
        """
        let outcome = try SessionCommands.execute(command + "\n" + analysis, workbook: workbook, sheetID: sheet.id)
        XCTAssertNil(outcome.issue, outcome.issue ?? "")
        let layout = try XCTUnwrap(outcome.worksheet.responseSurfacePlan)
        XCTAssertEqual(layout.kind, .definitiveScreening)
        XCTAssertEqual(layout.columns.factors, ["C1", "C2"])
        XCTAssertTrue(layout.columns.coded)
        XCTAssertEqual(layout.categorical, ["C1"])
        XCTAssertEqual(layout.columns.levels["C1"], [.text("Zinc"), .text("Aluminum")])
        XCTAssertEqual(Array(outcome.worksheet.columns.prefix(6)), sheet.columns)
        XCTAssertEqual(outcome.worksheet.columns.dropFirst(6).map(\.name), ["StdOrder", "RunOrder", "PtType", "Blocks"])
        XCTAssertEqual(outcome.worksheet.columns[8].values, Array(repeating: .number(1), count: 6))
        XCTAssertEqual(try roundTrip(outcome.worksheet).responseSurfacePlan, layout)
        let model = try XCTUnwrap(outcome.reports.first?.regression?.model)
        XCTAssertEqual(model.predictors[0].levels, [.text("Aluminum"), .text("Zinc")])
        XCTAssertEqual(try model.predict([.text("Aluminum"), .number(50)]).value, 15, accuracy: 1e-9)
        let binary = try XCTUnwrap(outcome.reports.last?.binaryFactorialAnalysis?.predictionModel)
        XCTAssertEqual(binary.predictors[0].levels, [.text("Aluminum"), .text("Zinc")])
        let high = try binary.predict([.text("Aluminum"), .number(50)]).probability
        let low = try binary.predict([.text("Zinc"), .number(50)]).probability
        XCTAssertGreaterThan(high, low)
        let invalid = try SessionCommands.execute("CDSD C1 C2;\nPTTYPE C4.", workbook: workbook, sheetID: sheet.id)
        XCTAssertTrue(invalid.issue?.contains("PtType") == true, invalid.issue ?? "")
        XCTAssertEqual(invalid.workbook, workbook)
    }

    private func numeric(_ name: String, _ values: [Double?]) -> Column {
        Column(id: "", name: name, kind: .numeric, values: values.map { $0.map(Cell.number) ?? .missing })
    }

    private func worksheet(_ columns: [Column]) throws -> Worksheet {
        var workbook = Workbook(name: "DOE", sheets: [])
        let assigned = columns.enumerated().map { index, column in
            var column = column
            column.id = "C\(index + 1)"
            return column
        }
        let id = try workbook.addSheet(name: "Measurements", columns: assigned)
        return try XCTUnwrap(workbook.sheets.first { $0.id == id })
    }

    private func roundTrip(_ sheet: Worksheet) throws -> Worksheet {
        let project = SigmaProject(workbook: Workbook(name: "DOE", sheets: [sheet]), runs: [])
        let data = try MinitabProjectWriting.encode(project)
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: file) }
        try data.write(to: file)
        let reopened = try WorkbookReading.openProject(file)
        return try XCTUnwrap(reopened.workbook.sheets.first)
    }
}
