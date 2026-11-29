import XCTest
@testable import SigmaCore

final class PlackettBurmanTests: XCTestCase {
    func testNativeStockProjectsAndScreening() throws {
        guard let folder = ProcessInfo.processInfo.environment["MINITAB_PB_SCREENING"] else {
            throw XCTSkip("MINITAB_PB_SCREENING is not set")
        }
        struct Reference: Decodable {
            let coefficients: [Double]
            let fitted: [Double]
            let errorDF: Int
            let s: Double
        }
        let root = URL(fileURLWithPath: folder, isDirectory: true)
        let reference = try JSONDecoder().decode([String: Reference].self, from: Data(contentsOf: root.appending(path: "reference.json")))
        for (name, key) in [("PlackettBurman.MPX", "training"), ("Assistant_PlackettBurman.MPX", "assistant")] {
            let original = try WorkbookReading.openProject(root.appending(path: name))
            if key == "assistant" {
                XCTAssertTrue(original.runs.contains { $0.offersScreeningModel == true && $0.offersExperimentChecklist == true && $0.offersCollectionForm == true })
                let card = try XCTUnwrap(original.runs.compactMap(\.minitabGraphs).flatMap { $0 }.compactMap(\.reportCard).first)
                XCTAssertEqual(card.headers, ["Check", "Status", "Description"])
                XCTAssertEqual(card.rows.map(\.check), ["Randomization", "Next Steps"])
                XCTAssertEqual(card.rows.map(\.status), [4, 4])
                XCTAssertTrue(card.rows[1].detail.contains("column C14."))
                let summary = try XCTUnwrap(original.runs.compactMap(\.minitabGraphs).flatMap { $0 }.first { $0.title.hasSuffix("Summary Report") })
                let scale = try XCTUnwrap(summary.detectionScale)
                XCTAssertEqual(scale.divisions, [0.4, 0.6, 0.8, 1])
                XCTAssertEqual(scale.effects, ["", "1.69", "2.30", ""])
                XCTAssertTrue(scale.note.contains("1.07"))
                let tables = try XCTUnwrap(summary.tables)
                XCTAssertEqual(tables.count, 3)
                XCTAssertEqual(tables[0].rows.last, [.text("Total runs"), .text("12")])
                XCTAssertEqual(tables[1].headers, ["Factors and Settings"])
                XCTAssertEqual(tables[2].rows.count, 9)
                XCTAssertEqual(tables[2].rows.first, [.text("ExtPr"), .text("30"), .text("50")])
                let instruction = try XCTUnwrap(original.runs.compactMap(\.minitabOutputText).first?.first)
                XCTAssertTrue(instruction.contains("3. Enter the response data in column C14."))
                XCTAssertTrue(instruction.contains("5. Identify the critical few factors"))
            }
            let sheet = try XCTUnwrap(original.workbook.sheets.first)
            let layout = try XCTUnwrap(sheet.factorialLayout)
            XCTAssertEqual(layout.plackettBurmanRuns, 12)
            XCTAssertEqual(layout.factors, (5...13).map { "C\($0)" })
            XCTAssertEqual(layout.center, "C3")
            XCTAssertEqual(layout.levels["C12"], ["Small", "Large"].map(Cell.text))
            XCTAssertFalse(layout.coded)
            let result = try SessionCommands.execute("""
                SCREEN;
                  RESPONSE C14;
                  FITS C15;
                  COEFFICIENTS C16;
                  TRESIDUALS C17;
                  DFITS C18.
                """, workbook: original.workbook, sheetID: sheet.id)
            XCTAssertNil(result.issue)
            let analysis = try XCTUnwrap(result.reports.last)
            XCTAssertEqual(analysis.title, ResponseSurfaceAnalysis.plackettBurmanTitle)
            let fit = try XCTUnwrap(analysis.regression)
            let expected = try XCTUnwrap(reference[key])
            XCTAssertEqual(fit.coefficients.count, expected.coefficients.count)
            for (value, expected) in zip(fit.coefficients.map(\.estimate), expected.coefficients) {
                XCTAssertEqual(value, expected, accuracy: 1e-10)
            }
            for (value, expected) in zip(fit.observations.map(\.fitted), expected.fitted) {
                XCTAssertEqual(value, expected, accuracy: 1e-10)
            }
            XCTAssertEqual(fit.errorDF, expected.errorDF)
            XCTAssertEqual(fit.s, expected.s, accuracy: 1e-10)
            XCTAssertEqual(result.worksheet.columns.first { $0.id == "C17" }?.sampleNumbers.count, 12)
            XCTAssertEqual(result.worksheet.columns.first { $0.id == "C18" }?.sampleNumbers.count, 12)
            let project = SigmaProject(workbook: result.workbook, runs: result.reports)
            let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
            defer { try? FileManager.default.removeItem(at: url) }
            try MinitabProjectWriting.encode(project).write(to: url)
            let exchange = try WorkbookReading.openProject(url)
            let model = try XCTUnwrap(exchange.runs.first { $0.storedFactorialRegression != nil }?.storedFactorialRegression)
            let values = fit.model.predictors.compactMap { predictor in sheet.columns.first { $0.id == predictor.id }?.values.first }
            XCTAssertEqual(try model.predict(values).value, fit.observations[0].fitted, accuracy: 1e-10)
        }
    }

    func testScreeningCurvatureWithTextLevelsAndAutomaticSelection() throws {
        var workbook = Workbook(name: "DOE", sheets: [])
        let source = try workbook.addSheet(name: "Test")
        let result = try SessionCommands.execute("""
            PBDESIGN 3 12;
              CENTER 2;
              LEVELS -1 1 "Cold" "Hot" -1 1;
              DESIGN;
              BRIEF 0.
            LET C8 = 20 + 2 * C5 - 3 * C7 + 7 * (1 - C3) + 0.15 * C2
            SCREEN;
              RESPONSE C8;
              TERMS C5 C6 C7 C3.
            SCREEN;
              RESPONSE C8;
              TERMS C5 C6 C7 C3;
              FINFORMATION;
              FORCE C3.
            """, workbook: workbook, sheetID: source)
        XCTAssertNil(result.issue)
        let fit = try XCTUnwrap(result.reports.first?.regression)
        XCTAssertEqual(fit.anova.filter { $0.source == "Кривизна" }.map(\.df), [1])
        let curvature = try XCTUnwrap(fit.coefficients.first { $0.term == "Кривизна" })
        XCTAssertEqual(curvature.estimate, 8.2, accuracy: 1e-10)
        let selected = try XCTUnwrap(result.reports.last?.regression)
        XCTAssertNotNil(selected.selection)
        XCTAssertTrue(selected.model.predictors.contains { $0.id == "C3" })
        let project = SigmaProject(workbook: result.workbook, runs: result.reports)
        XCTAssertEqual(try SigmaProject.decode(project.encode()), project)
        let saturated = try SessionCommands.execute("""
            PBDESIGN 7 8;
              DESIGN;
              BRIEF 0.
            LET C12 = 10 + C5 - C6 + 0.2 * C2
            SCREEN;
              RESPONSE C12;
              GPARETO.
            """, workbook: workbook, sheetID: source)
        XCTAssertNil(saturated.issue)
        XCTAssertEqual(saturated.reports.first?.regression?.errorDF, 0)
        XCTAssertNil(saturated.reports.first?.regression?.screeningEffects)
    }

    func testCatalogMatricesAreOrthogonalAtMaximumFactorCounts() throws {
        for runs in PlackettBurman.runChoices(factors: 2) {
            let names = DefinitiveScreeningDesign.factorNames.prefix(runs - 1)
            var options = TwoLevelFactorial.Options(factors: names.map { .init($0) }, runs: runs)
            options.plackettBurman = true
            let plan = try TwoLevelFactorial.make(options)
            XCTAssertEqual(plan.rowCount, runs)
            let signs = plan.columns.dropFirst(4).map { $0.values.compactMap(\.number) }
            XCTAssertEqual(signs.count, runs - 1)
            for first in signs.indices {
                let column = signs[first]
                XCTAssertEqual(column.reduce(0, +), 0, "\(runs) runs, factor \(first + 1)")
                for second in signs.indices.dropFirst(first + 1) {
                    XCTAssertEqual(zip(column, signs[second]).reduce(0) { $0 + $1.0 * $1.1 }, 0,
                                   "\(runs) runs, factors \(first + 1) and \(second + 1)")
                }
            }
        }
    }

    func testPublishedNineFactorPlanAndRoundTrip() throws {
        var workbook = Workbook(name: "DOE", sheets: [])
        let source = try workbook.addSheet(name: "Test")
        let result = try SessionCommands.execute("""
            PBDESIGN 9 12;
              CENTER 3;
              DESIGN;
              BRIEF 3.
            """, workbook: workbook, sheetID: source)
        XCTAssertNil(result.issue)
        let sheet = result.worksheet
        XCTAssertEqual(sheet.factorialLayout?.plackettBurmanRuns, 12)
        XCTAssertEqual(sheet.columns.suffix(9).map(\.name), ["A", "B", "C", "D", "E", "F", "G", "H", "J"])
        let reference = [
            "+++-++-+-", "+-+---+++", "--+++-++-", "+-++-+---", "-+---+++-",
            "000000000", "000000000", "000000000", "---------", "---+++-++",
            "-+++-++-+", "++-++-+--", "-++-+---+", "+---+++-+", "++-+---++"
        ]
        let signs = (0..<sheet.rowCount).map { row in
            sheet.columns.dropFirst(4).map { column in
                switch column.values[row] {
                case .number(1): "+"
                case .number(-1): "-"
                default: "0"
                }
            }.joined()
        }
        XCTAssertEqual(signs.sorted(), reference.sorted())
        let project = SigmaProject(workbook: result.workbook, runs: result.reports)
        XCTAssertEqual(try SigmaProject.decode(project.encode()), project)
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        for (name, bytes) in [
            ("plan.MWX", try MinitabWorksheetWriting.encode(sheet)),
            ("plan.MPX", try MinitabProjectWriting.encode(project))
        ] {
            let url = folder.appendingPathComponent(name)
            try bytes.write(to: url)
            let restored = try XCTUnwrap(WorkbookReading.openProject(url).workbook.sheets.first)
            XCTAssertEqual(restored.factorialLayout, sheet.factorialLayout)
            XCTAssertEqual(restored.columns.map(\.values), sheet.columns.map(\.values))
        }
    }

    func testReplicateBlockingAndMixedCenters() throws {
        var workbook = Workbook(name: "DOE", sheets: [])
        let source = try workbook.addSheet(name: "Test")
        let input = """
            PBDESIGN 3;
              CENTER 3;
              RBLOCK;
              REPS 2;
              LEVELS 0 10 "Low" "High" .2 .3;
              DESIGN;
              BRIEF 0.
            """
        let result = try SessionCommands.execute(input, workbook: workbook, sheetID: source)
        XCTAssertNil(result.issue)
        XCTAssertTrue(result.reports.isEmpty)
        let sheet = result.worksheet
        XCTAssertEqual(sheet.factorialLayout?.plackettBurmanRuns, 8)
        guard sheet.columns.count == 7 else { return XCTFail("Expected a stored design") }
        let rows = sheet.columns[2].values.indices.filter { sheet.columns[2].values[$0] == .number(0) }
        XCTAssertEqual(rows.map { sheet.columns[3].values[$0].number }, [1, 1, 1, 1, 2, 2])
        XCTAssertEqual(rows.map { sheet.columns[4].values[$0].number }, Array(repeating: 5, count: 6))
        XCTAssertEqual(rows.map { sheet.columns[5].values[$0].text }, ["Low", "High", "Low", "High", "Low", "High"])
        XCTAssertEqual(rows.map { sheet.columns[6].values[$0].number }, Array(repeating: 0.25, count: 6))
        let random = input.replacingOccurrences(of: "  BRIEF 0.", with: "  RANDOMIZE 9;\n  BRIEF 0.")
        let shuffled = try SessionCommands.execute(random, workbook: workbook, sheetID: source)
        XCTAssertNil(shuffled.issue)
        let first = shuffled.worksheet.columns[3].values.first
        XCTAssertEqual(first, .number(2))
        XCTAssertEqual(shuffled.worksheet.columns[0].values.compactMap(\.number).sorted(), Array(1...22).map(Double.init))
        let rejected = try SessionCommands.execute("PBDESIGN 10 8", workbook: workbook, sheetID: source)
        XCTAssertNotNil(rejected.issue)
        XCTAssertEqual(rejected.workbook, workbook)
    }
}
