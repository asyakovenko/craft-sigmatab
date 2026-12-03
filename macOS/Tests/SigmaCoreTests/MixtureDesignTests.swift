import XCTest
@testable import SigmaCore

final class MixtureDesignTests: XCTestCase {
    func testDefineExistingFondueFromCSVAndFitAfterExport() throws {
        guard let directory = ProcessInfo.processInfo.environment["MINITAB_MIXTURE_SAMPLES"] else {
            throw XCTSkip("MINITAB_MIXTURE_SAMPLES is not set")
        }
        let folder = URL(fileURLWithPath: directory)
        let source = try WorkbookReading.read(folder.appendingPathComponent("FondueRecipe-existing-design.csv"))
        let sheet = try XCTUnwrap(source.sheets.first)
        XCTAssertNil(sheet.mixturePlan)
        var options = MixtureDesign.Existing(components: ["C5", "C6", "C7"])
        options.process = ["C8"]
        options.standardOrder = "C1"
        options.runOrder = "C2"
        options.pointType = "C3"
        options.block = "C4"
        options.constraints = [.init(lower: 0, coefficients: [1, -1, 0])]
        let defined = try MixtureDesign.define(in: sheet, options: options)
        let reference = try XCTUnwrap(WorkbookReading.read(folder.appendingPathComponent("FondueRecipe.MWX")).sheets.first)
        XCTAssertEqual(defined.mixturePlan, reference.mixturePlan)
        XCTAssertEqual(defined.columns, sheet.columns)
        XCTAssertEqual(defined.rowCount, 18)

        let reopened = try WorkbookReading.readMinitab(MinitabWorksheetWriting.encode(defined), isProject: false)
        let exported = try XCTUnwrap(reopened.sheets.first)
        XCTAssertEqual(exported.mixturePlan, defined.mixturePlan)
        let result = try SessionCommands.execute("""
            MIXREG C9 = C5 C6 C7 C5*C6 C6*C7 C5*C8 C6*C8 C7*C8;
              PROC C8;
              DESIGN.
            SIMPLEX C5-C7;
              ALLLEVELS;
              PANEL.
            """, workbook: reopened, sheetID: exported.id)
        XCTAssertNil(result.issue)
        let fit = try XCTUnwrap(result.reports.first?.mixtureModel)
        let prediction = try fit.predict(["C5": .number(0.3), "C6": .number(0.3), "C7": .number(0.4), "C8": .number(80)])
        XCTAssertEqual(prediction.value, 84.8915757168, accuracy: 1e-8)
        let plots = MixtureGrid.Plot.plots(in: result.reports.last?.minitabTables ?? [])
        XCTAssertEqual(plots.map { $0.plot.points.count }, [9, 9])
    }

    func testDefineExistingAmountPlanCreatesRoleAndParameterColumns() throws {
        let matrix = [[1.0, 1, 2], [0, 2, 2], [2, 2, 4], [0, 4, 4]]
        let sourceColumns = ["A", "B", "Amount"].enumerated().map { index, name in
            Column(id: "C\(index + 1)", name: name, kind: .numeric, values: matrix.map { .number($0[index]) })
        }
        let source = Worksheet(id: 1, name: "Existing", rowCount: 4, columns: sourceColumns)
        var options = MixtureDesign.Existing(components: ["C1", "C2"])
        options.amount = "C3"
        options.boundsTotal = 4
        options.storeParameters = true
        options.constraints = [.init(coefficients: [1, 1], upper: 4)]
        let defined = try MixtureDesign.define(in: source, options: options)
        let layout = try XCTUnwrap(defined.mixturePlan)
        XCTAssertEqual(layout.total, [4, 2])
        XCTAssertEqual(defined.columns.prefix(3).map(\.values), sourceColumns.map(\.values))
        XCTAssertEqual(defined.columns[3].values, [1, 2, 3, 4].map(Cell.number))
        XCTAssertEqual(defined.columns[5].values, Array(repeating: .number(1), count: 4))
        let parameters = try XCTUnwrap(layout.parameterColumns)
        XCTAssertEqual(defined.columns.first { $0.id == parameters.totals }?.values.prefix(2), [.number(4), .number(2)])
        XCTAssertEqual(defined.columns.first { $0.id == parameters.linear[0] }?.values, [.missing, .number(1), .number(1), .number(4)])
        let book = try WorkbookReading.readMinitab(MinitabWorksheetWriting.encode(defined), isProject: false)
        XCTAssertEqual(book.sheets.first?.mixturePlan, layout)
        let project = SigmaProject(workbook: Workbook(name: "Amounts", sheets: [defined]))
        XCTAssertEqual(try SigmaProject.decode(project.encode()).workbook.sheets.first?.mixturePlan, layout)
        var incomplete = source
        incomplete.columns[0].values.removeLast()
        XCTAssertThrowsError(try MixtureDesign.define(in: incomplete, options: options))
        options.constraints = [.init(lower: 3, coefficients: [1, 0])]
        XCTAssertThrowsError(try MixtureDesign.define(in: source, options: options))
        XCTAssertNil(source.mixturePlan)
    }

    func testAcceptanceQuickDesignAndProjectRoundTrip() throws {
        var book = Workbook(name: "Acceptance", sheets: [])
        let id = try book.addSheet(name: "Ingredients", columns: [
            Column(id: "C1", name: "Sample", kind: .numeric, values: [.number(1)])
        ])
        let factors = ["Neroli", "Rose", "Tangerine"].map {
            QuickDesigns.Factor($0, levels: [.number(0), .number(1)], continuous: true)
        }
        let result = try QuickDesigns.create(.mixture, factors: factors, response: "Acceptance",
                                             in: book, sourceID: id, randomize: false)
        XCTAssertEqual(result.workbook.sheets.first, book.sheets.first)
        let sheet = try XCTUnwrap(result.workbook.sheets.last)
        XCTAssertEqual(sheet.rowCount, 15)
        XCTAssertEqual(sheet.columns.last?.name, "Acceptance")
        XCTAssertEqual(sheet.columns.last?.values, Array(repeating: .missing, count: 15))
        XCTAssertEqual(sheet.columns[4...6].map(\.name), factors.map(\.name))
        let settings = (0..<sheet.rowCount).map { row in sheet.columns[4...6].compactMap { $0.values[row].number } }
        XCTAssertEqual(Set(settings).count, 15)
        for setting in settings { XCTAssertEqual(setting.reduce(0, +), 1, accuracy: 1e-10) }
        let project = SigmaProject(workbook: result.workbook, runs: [result.report])
        XCTAssertEqual(try SigmaProject.decode(project.encode()), project)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: url) }
        try MinitabProjectWriting.encode(project).write(to: url)
        let reopened = try XCTUnwrap(WorkbookReading.openProject(url).workbook.sheets.last)
        XCTAssertEqual(reopened.mixturePlan, sheet.mixturePlan)
        XCTAssertEqual(reopened.columns.map(\.values), sheet.columns.map(\.values))
    }

    func testCommandsRespectUnitsConstraintsAndStorage() throws {
        var book = Workbook(name: "Mixtures", sheets: [])
        let id = try book.addSheet(name: "Mixture")
        let centroid = try SessionCommands.execute("""
            SCDESIGN 2;
              TOTAL 50;
              LOWER 20 0;
              PSEUDO;
              AXIAL;
              DESIGN;
              BRIEF 3.
            """, workbook: book, sheetID: id)
        XCTAssertNil(centroid.issue)
        XCTAssertEqual(centroid.worksheet.rowCount, 5)
        XCTAssertEqual(centroid.worksheet.columns[2].values, [1, 1, 0, -1, -1].map(Cell.number))
        let pseudo = centroid.worksheet.columns[4].values.compactMap(\.number)
        XCTAssertEqual(pseudo.count, 5)
        for (observed, expected) in zip(pseudo, [1.0, 0, 0.5, 0.75, 0.25]) {
            XCTAssertEqual(observed, expected, accuracy: 1e-10)
        }
        let lattice = try SessionCommands.execute("""
            SLDESIGN 3 2;
              TOTAL 3 5;
              LOWER 1 0 0;
              PROPORTIONS;
              CENTER;
              DESIGN.
            """, workbook: book, sheetID: id)
        XCTAssertNil(lattice.issue)
        XCTAssertEqual(lattice.worksheet.rowCount, 14)
        XCTAssertEqual(lattice.worksheet.mixturePlan?.amount, "C8")
        let stores = try SessionCommands.execute("""
            EVDESIGN 3;
              UPPER 0.6 0.4 1;
              LINEAR * 1 2 0 0.9;
              SLOWER C10;
              SLINEAR C11;
              BRIEF 0.
            """, workbook: book, sheetID: id)
        XCTAssertNil(stores.issue)
        XCTAssertEqual(stores.worksheet.columns.first { $0.id == "C11" }?.values.prefix(5),
                       [.missing, .number(1), .number(2), .number(0), .number(0.9)])
        XCTAssertTrue(stores.reports.isEmpty)
        let invalid = try SessionCommands.execute("""
            EVDESIGN 3;
              UPPER 0.15 0.2 0.3;
              DESIGN.
            """, workbook: book, sheetID: id)
        XCTAssertNotNil(invalid.issue)
        XCTAssertEqual(invalid.workbook, book)
    }

    func testOriginalFondueExtremeVerticesAndProcessVariable() throws {
        guard let directory = ProcessInfo.processInfo.environment["MINITAB_MIXTURE_SAMPLES"] else {
            throw XCTSkip("MINITAB_MIXTURE_SAMPLES is not set")
        }
        let url = URL(fileURLWithPath: directory).appendingPathComponent("FondueRecipe.MWX")
        let expected = try XCTUnwrap(WorkbookReading.read(url).sheets.first)
        let layout = try XCTUnwrap(expected.mixturePlan)
        XCTAssertEqual(layout.kind, .extremeVertices)
        XCTAssertEqual(layout.processLevels, [[.number(80), .number(90)]])
        XCTAssertEqual(layout.constraints, [.init(lower: 0, coefficients: [1, -1, 0])])
        XCTAssertEqual(layout.lower, [0.2, 0, 0.4])
        XCTAssertEqual(layout.upper, [0.6, 0.3, 0.6])
        XCTAssertEqual(layout.total, [1])
        var book = Workbook(name: "Fondue", sheets: [])
        let id = try book.addSheet(name: "Recipe")
        let result = try SessionCommands.execute("""
            EVDESIGN 3;
              LOWER 0.2 0 0.4;
              UPPER 0.6 0.3 0.6;
              LINEAR 0 1 -1 0 *;
              CENTER;
              AXIAL;
              PROC 1;
              LEVELS 80 90;
              DESIGN;
              NAMES "Emmenthaler" "Gruyere" "Broth";
              PNAMES "Temperature";
              BRIEF 3.
            """, workbook: book, sheetID: id)
        XCTAssertNil(result.issue)
        XCTAssertEqual(result.worksheet.mixturePlan, layout)
        XCTAssertEqual(result.worksheet.rowCount, expected.rowCount)
        XCTAssertEqual(expected.rowCount, 18)
        func rows(_ sheet: Worksheet) -> Set<[Int]> {
            let indices = [2, 4, 5, 6, 7]
            return Set((0..<sheet.rowCount).map { row in
                indices.compactMap { sheet.columns[$0].values[row].number.map { Int(($0 * 1_000_000).rounded()) } }
            })
        }
        XCTAssertEqual(rows(result.worksheet), rows(expected))
        let exported = try MinitabWorksheetWriting.encode(expected)
        let imported = try XCTUnwrap(WorkbookReading.readMinitab(exported, isProject: false).sheets.first)
        XCTAssertEqual(imported.mixturePlan, layout)
        XCTAssertEqual(imported.columns.map(\.values), expected.columns.map(\.values))
    }
}
