import XCTest
@testable import SigmaCore

final class MixtureRegressionTests: XCTestCase {
    func testFondueAnalysisMatchesPublishedCoefficientsAndANOVA() throws {
        guard let directory = ProcessInfo.processInfo.environment["MINITAB_MIXTURE_SAMPLES"] else {
            throw XCTSkip("MINITAB_MIXTURE_SAMPLES is not set")
        }
        let book = try WorkbookReading.read(URL(fileURLWithPath: directory).appendingPathComponent("FondueRecipe.MWX"))
        let sheet = try XCTUnwrap(book.sheets.first)
        let result = try SessionCommands.execute("""
            MIXREG C9 = C5 C6 C7 C5*C6 C6*C7 C5*C8 C6*C8 C7*C8;
              PROC C8;
              INUNIT 1;
              DESIGN;
              GFOURPACK;
              COEFFICIENTS C12;
              FITS C13;
              PREDICT 0.6 0 0.4 80;
              PSFITS C14.
            """, workbook: book, sheetID: sheet.id)
        XCTAssertNil(result.issue)
        let report = try XCTUnwrap(result.reports.first)
        let tables = try XCTUnwrap(report.minitabTables)
        let coefficients = try XCTUnwrap(tables.first { $0.title == "Коэффициенты" })
        XCTAssertEqual(coefficients.rows.count, 8)
        XCTAssertEqual(try XCTUnwrap(coefficients.rows[0][1].number), 104.87421739071121, accuracy: 1e-8)
        XCTAssertEqual(coefficients.rows[0][3], .missing)
        XCTAssertEqual(try XCTUnwrap(coefficients.rows[0][5].number), 15.94310909, accuracy: 1e-7)
        XCTAssertEqual(try XCTUnwrap(coefficients.rows[5][1].number), 4.5, accuracy: 1e-8)
        let summary = try XCTUnwrap(tables.first { $0.title == "Сводка модели" })
        XCTAssertEqual(try XCTUnwrap(summary.rows.first?[0].number), 0.2769600194947248, accuracy: 1e-10)
        XCTAssertEqual(try XCTUnwrap(summary.rows.first?[3].number), 2.653217230569485, accuracy: 1e-9)
        let anova = try XCTUnwrap(tables.first { $0.title == "ANOVA" })
        XCTAssertEqual(anova.rows[0][1], .number(7))
        XCTAssertEqual(try XCTUnwrap(anova.rows[0][2].number), 3924.1773759204593, accuracy: 1e-7)
        XCTAssertEqual(anova.rows[1][1], .number(2))
        XCTAssertEqual(try XCTUnwrap(anova.rows[1][3].number), 741.327, accuracy: 0.003)
        XCTAssertEqual(anova.rows.last?[1], .number(17))
        XCTAssertTrue(tables.contains { $0.section == BalancedANOVA.residualSection })
        let stored = Dictionary(uniqueKeysWithValues: result.worksheet.columns.map { ($0.id, $0) })
        XCTAssertEqual(stored["C12"]?.dataRowCount, 8)
        XCTAssertEqual(stored["C13"]?.dataRowCount, 18)
        XCTAssertEqual(try XCTUnwrap(stored["C14"]?.values.first?.number),
                       try XCTUnwrap(stored["C13"]?.values.first?.number), accuracy: 1e-10)
        let project = SigmaProject(workbook: result.workbook, runs: [report])
        XCTAssertEqual(try SigmaProject.decode(project.encode()), project)
        XCTAssertEqual(report.worksheetRevision, result.worksheet.dataRevision)
    }

    func testBlockedMixtureWithAmountsAndPrediction() throws {
        let fractions = [0.2, 0.5, 0.8, 0.2, 0.5, 0.8]
        let blocks = [1, 1, 1, 2, 2, 2].map(Double.init)
        let values = zip(fractions, blocks).map { fraction, block -> Double in
            let effect: Double = block == 1 ? 5 : -5
            return 30 - 20 * fraction + effect
        }
        let columns = [
            Column(id: "C1", name: "A", kind: .numeric, values: fractions.map { .number($0 * 50) }),
            Column(id: "C2", name: "B", kind: .numeric, values: fractions.map { .number((1 - $0) * 50) }),
            Column(id: "C3", name: "Block", kind: .numeric, values: blocks.map(Cell.number)),
            Column(id: "C4", name: "Strength", kind: .numeric, values: values.map(Cell.number))
        ]
        let sheet = Worksheet(id: 1, name: "Amounts", rowCount: 6, columns: columns)
        let book = Workbook(name: "Amounts", sheets: [sheet])
        let result = try SessionCommands.execute("""
            MIXREG C4 = C1 C2;
              INUNIT 2;
              BLOCKS C3;
              LINEAR;
              DESIGN;
              PREDICT 25 25;
              PBLOCK 2;
              PSFITS C5.
            """, workbook: book, sheetID: sheet.id)
        XCTAssertNil(result.issue)
        let predicted = try XCTUnwrap(result.worksheet.columns.last?.values.first?.number)
        XCTAssertEqual(predicted, 15, accuracy: 1e-9)
        let saved = try XCTUnwrap(result.reports.first?.mixtureModel)
        let settings: [String: Cell] = ["C1": .number(25), "C2": .number(25), "C3": .number(1)]
        XCTAssertEqual(try saved.predict(settings).value, 25, accuracy: 1e-9)
    }
}
