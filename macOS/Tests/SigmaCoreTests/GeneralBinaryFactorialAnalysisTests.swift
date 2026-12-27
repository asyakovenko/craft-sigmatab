import XCTest
@testable import SigmaCore

final class GeneralBinaryFactorialAnalysisTests: XCTestCase {
    func testGeneralBinaryCommandGroupsMultilevelEffectsAndSavesDiagnostics() throws {
        var book = Workbook(name: "DOE", sheets: [])
        let id = try book.addSheet(name: "Input")
        let design = try SessionCommands.execute("""
            FDESIGN 3 2;
              REPS 2;
              DESIGN;
              BRIEF 0.
            LET C7 = 5 + 2 * C5 + 3 * C6 + C5 * C6 + (C1 > 6)
            LET C8 = 40 + 0 * C1
            """, workbook: book, sheetID: id)
        XCTAssertNil(design.issue)
        let run = try SessionCommands.execute("""
            BGFACTORIAL;
              RESPONSE C7 C8;
              FACTOR C5 C6;
              NLEVELS 3 2;
              LEVELS "Medium" "Low" "High" 100 200;
              TERMS C5 C6 C5*C6;
              PEARSON;
              FITS C9;
              SRESIDUALS C10;
              XMATRIX M1;
              XPWXINVERSE M2.
            """, workbook: design.workbook, sheetID: design.worksheet.id)
        XCTAssertNil(run.issue)
        let result = try XCTUnwrap(run.reports.first?.binaryFactorialAnalysis)
        let statistics = try XCTUnwrap(result.fit.factorial)
        XCTAssertEqual(result.fit.coefficients.count, 6)
        XCTAssertEqual(result.fit.coefficients[1].term, "A = Medium")
        XCTAssertEqual(result.generalFactors?.first?.levels, ["Medium", "Low", "High"].map(Cell.text))
        XCTAssertEqual(result.fit.observations[0].probability, 11.5 / 40, accuracy: 1e-9)
        XCTAssertEqual(result.fit.observations[5].probability, 23.5 / 40, accuracy: 1e-9)
        XCTAssertEqual(statistics.hosmerTable.count, 6)
        let interaction = try XCTUnwrap(statistics.deviance.first { $0.name == "A × B" })
        XCTAssertEqual(interaction.df, 2)
        let effect = try XCTUnwrap(result.effects.first { $0.term == interaction.name }?.statistic)
        XCTAssertEqual(effect, -Statistics.normalQuantile(max(try XCTUnwrap(interaction.p) / 2, 1e-11)), accuracy: 1e-9)
        XCTAssertEqual(run.worksheet.storedMatrixIDs, [1, 2])
        XCTAssertEqual(try run.worksheet.matrixColumns(1).map { $0.values[0] }, [1, 1, 0, 1, 1, 0].map(Cell.number))
        XCTAssertEqual(run.worksheet.columns.first { $0.id == "C10" }?.values, result.values(for: .standardized))
        XCTAssertTrue(result.odds.isEmpty)
        let project = SigmaProject(workbook: run.workbook, runs: run.reports)
        XCTAssertEqual(try SigmaProject.decode(project.encode()), project)
        let file = try MinitabProjectWriting.fileContents(project)
        XCTAssertNil(file.compatibilityWarning)
        let path = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: path) }
        try file.data.write(to: path)
        let restored = try XCTUnwrap(WorkbookReading.openProject(path).runs.first)
        XCTAssertEqual(restored.inputs, run.reports.first?.inputs)
        let saved = try XCTUnwrap(restored.binaryFactorialAnalysis)
        XCTAssertEqual(saved, result)
        let tables = saved.exportTables
        let coding = try XCTUnwrap(tables.first { $0.title == "Кодирование факторов" })
        XCTAssertEqual(coding.rows.first, [.text("A"), .text("Medium · Low · High")])
        let hosmer = try XCTUnwrap(tables.first { $0.title == "Группы Хосмера — Лемешоу" })
        XCTAssertEqual(hosmer.rows.count, 6)
        XCTAssertEqual(hosmer.rows.compactMap { $0[2].number }.reduce(0, +), result.fit.trials, accuracy: 1e-8)
        XCTAssertEqual(hosmer.rows.compactMap { $0[3].number }.reduce(0, +), result.fit.events, accuracy: 1e-8)
        let inference = try XCTUnwrap(tables.first { $0.title == "Проверка коэффициентов" })
        XCTAssertEqual(inference.rows[1][2], .number(result.fit.coefficients[1].p))

        let additive = try SessionCommands.execute("""
            BGFACTORIAL;
              RESPONSE C7 C8;
              FACTOR C5 C6;
              NLEVELS 3 2;
              LEVELS "Medium" "Low" "High" 100 200;
              TERMS C5 C6;
              TODDS;
              ITYPE -1.
            """, workbook: design.workbook, sheetID: design.worksheet.id)
        XCTAssertNil(additive.issue)
        let main = try XCTUnwrap(additive.reports.first?.binaryFactorialAnalysis)
        let odds = main.odds.filter { $0.name == "A" }
        XCTAssertEqual(odds.map(\.unit), ["Low / Medium", "High / Medium", "High / Low"])
        let a = main.fit.coefficients[1].estimate, b = main.fit.coefficients[2].estimate
        for (row, logRatio) in zip(odds, [b - a, -2 * a - b, -a - 2 * b]) {
            XCTAssertEqual(try XCTUnwrap(row.ratio), exp(logRatio), accuracy: 1e-10)
            XCTAssertLessThan(try XCTUnwrap(row.lower), exp(logRatio))
            XCTAssertNil(row.upper)
        }
    }
}
