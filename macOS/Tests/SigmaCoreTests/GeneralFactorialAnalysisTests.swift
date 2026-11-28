import XCTest
@testable import SigmaCore

final class GeneralFactorialAnalysisTests: XCTestCase {
    func testMultilevelInteractionAndDiagnosticsStorage() throws {
        var book = Workbook(name: "DOE", sheets: [])
        let id = try book.addSheet(name: "Plan")
        let result = try SessionCommands.execute("""
            FDESIGN 3 2;
              REPS 2;
              DESIGN;
              BRIEF 0.
            LET C7 = 10 + 2 * C5 + 3 * C6 + C5 * C6 + (C1 > 6)
            GFACTORIAL;
              RESPONSE C7;
              FACTOR C5 C6;
              TERMS C5 C6 C5*C6;
              CONFIDENCE 90;
              ITYPE 1;
              COEFFICIENTS C8;
              FITS C9;
              RESIDUALS C10;
              MEANS C5 C6*C5;
              TMEANS;
              SMEANS C11;
              XMATRIX M1.
            """, workbook: book, sheetID: id)
        XCTAssertNil(result.issue)
        let analysis = try XCTUnwrap(result.reports.last?.factorialAnalysis)
        XCTAssertEqual(analysis.fit.errorDF, 6)
        XCTAssertEqual(analysis.anova.first { $0.source == "A × B" }?.df, 2)
        XCTAssertEqual(analysis.fit.coefficients.count, 6)
        XCTAssertEqual(analysis.fit.coefficients[0].estimate, 22, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(analysis.anova.first { $0.source == "Ошибка" }).sumSquares, 3, accuracy: 1e-9)
        XCTAssertNil(try analysis.limits(analysis.fit.coefficients[0]).lower)
        let a = try XCTUnwrap(analysis.anova.first { $0.source == "A" })
        let effect = try XCTUnwrap(analysis.effects.first { $0.term == "A" }?.statistic)
        XCTAssertEqual(effect, try StudentT.inverseSurvival(max(XCTUnwrap(a.p) / 2, 1e-11), df: 6), accuracy: 1e-11)
        XCTAssertEqual(result.worksheet.columns.first { $0.id == "C10" }?.values[0].number ?? .nan, -0.5, accuracy: 1e-10)
        XCTAssertEqual(result.worksheet.storedMatrixIDs, [1])
        XCTAssertEqual(try result.worksheet.matrixColumns(1).map { $0.values[0] },
                       [1, 1, 0, 1, 1, 0].map(Cell.number))
        let means = try XCTUnwrap(analysis.means)
        XCTAssertEqual(means.map(\.levels), [[1], [2], [3], [1, 1], [2, 1], [3, 1], [1, 2], [2, 2], [3, 2]]
            .map { $0.map(Cell.number) })
        let expected = [18.5, 22, 25.5, 16.5, 19.5, 22.5, 20.5, 24.5, 28.5]
        XCTAssertEqual(result.worksheet.columns.first { $0.id == "C11" }?.dataRowCount, expected.count)
        for (mean, value) in zip(means, expected) {
            XCTAssertEqual(mean.value, value, accuracy: 1e-9)
            XCTAssertEqual(try XCTUnwrap(mean.standardError), mean.levels.count == 1 ? sqrt(0.125) : 0.5, accuracy: 1e-9)
        }
        let project = SigmaProject(workbook: result.workbook, runs: result.reports)
        XCTAssertEqual(try SigmaProject.decode(project.encode()), project)
    }

    func testPredictAcrossBlocksForContinuousAndBinaryMultilevelModels() throws {
        var book = Workbook(name: "DOE", sheets: [])
        let id = try book.addSheet(name: "Blocked plan")
        let fit = try SessionCommands.execute("""
            FDESIGN 3 2;
              REPS 3;
              RBLOCK;
              DESIGN;
              BRIEF 0.
            LET C7 = 5 + 2*C5 + 3*C6 + C5*C6 + 10*C4 + (C4-2)*(C5-2)
            LET C8 = 10 + 2*C5 + 3*C6 + C5*C6 + 4*C4 + (C4-2)*(C5-2)
            LET C9 = 100 + 0*C5
            GFACTORIAL;
              RESPONSE C7;
              FACTOR C5 C6;
              BLOCKS C4;
              TERMS C4 C5 C6 C5*C6.
            BGFACTORIAL;
              RESPONSE C8 C9;
              FACTOR C5 C6;
              BLOCKS C4;
              TERMS C4 C5 C6 C5*C6;
              MEANS C5*C6.
            """, workbook: book, sheetID: id)
        XCTAssertNil(fit.issue)
        let project = SigmaProject(workbook: fit.workbook, runs: fit.reports)
        let saved = try SigmaProject.decode(project.encode())
        let binary = try XCTUnwrap(saved.runs.compactMap(\.binaryFactorialAnalysis).first)
        let expected = try XCTUnwrap(binary.means?.first { $0.levels == [.number(3), .number(2)] })
        let result = try SessionCommands.execute("""
            PREDICT C7;
              KPREDICTORS 3 2.
            PREDICT C8;
              KPREDICTORS 3 2.
            PREDICT C8;
              CPREDICTORS C5 C6;
              CLIMITS C10 C11.
            """, workbook: saved.workbook, sheetID: id, availableModels: saved.runs)
        XCTAssertNil(result.issue)
        let forecasts = try XCTUnwrap(result.reports.count == 3 ? result.reports : nil)
        let linear = try XCTUnwrap(forecasts[0].generalizedPrediction?.rows.first?.estimate)
        XCTAssertEqual(linear.fit, 43, accuracy: 1e-9)
        XCTAssertEqual(linear.standardError, sqrt(0.8 / 3), accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(linear.predictionUpper), 43 + 2.2281388519649385 * sqrt(0.8 * (1 + 1.0 / 3)), accuracy: 1e-8)
        let probability = try XCTUnwrap(forecasts[1].generalizedPrediction?.rows.first?.estimate)
        XCTAssertEqual(probability.fit, expected.value, accuracy: 1e-10)
        XCTAssertEqual(probability.standardError, try XCTUnwrap(expected.standardError), accuracy: 1e-10)
        let batch = try XCTUnwrap(forecasts[2].generalizedPrediction)
        XCTAssertEqual(batch.fittedCount, 18)
        let settings = saved.workbook.sheets[0].columns
        let index = try XCTUnwrap(settings[4].values.indices.first { settings[4].values[$0] == .number(3) && settings[5].values[$0] == .number(2) })
        XCTAssertEqual(try XCTUnwrap(batch.rows[index].estimate?.fit), probability.fit, accuracy: 1e-10)
        XCTAssertEqual(try XCTUnwrap(result.worksheet.columns[9].values[index].number), try XCTUnwrap(probability.lower), accuracy: 1e-10)
        XCTAssertEqual(try XCTUnwrap(result.worksheet.columns[10].values[index].number), try XCTUnwrap(probability.upper), accuracy: 1e-10)
    }

    func testCodedLevelsSaturatedModelAndTwoResponseOutputs() throws {
        var book = Workbook(name: "DOE", sheets: [])
        let id = try book.addSheet(name: "Input")
        let result = try SessionCommands.execute("""
            FDESIGN 3 2;
              DESIGN;
              BRIEF 0.
            LET C7 = C5 * C6 + 2
            LET C8 = 3 * C7
            GFACTORIAL;
              RESPONSE C7 C8;
              FACTOR C5 C6;
              NLEVELS 3 2;
              LEVELS "Medium" "Low" "High" 100 200;
              TERMS C5 C6 C5*C6;
              FITS C9-C10;
              MEANS C5;
              SMEANS C11-C12.
            """, workbook: book, sheetID: id)
        XCTAssertNil(result.issue)
        XCTAssertEqual(result.reports.count, 2)
        for report in result.reports {
            let analysis = try XCTUnwrap(report.factorialAnalysis)
            XCTAssertEqual(analysis.fit.errorDF, 0)
            XCTAssertTrue(analysis.effects.isEmpty)
            XCTAssertEqual(analysis.generalFactors?.first?.levels, ["Medium", "Low", "High"].map(Cell.text))
            XCTAssertEqual(analysis.fit.coefficients[1].term, "A = Medium")
            XCTAssertEqual(analysis.means?.map(\.levels), ["Medium", "Low", "High"].map { [.text($0)] })
            XCTAssertTrue(analysis.means?.allSatisfy { $0.standardError == nil } == true)
        }
        let actual = try XCTUnwrap(result.worksheet.columns.first { $0.id == "C10" }?.values[0].number)
        XCTAssertEqual(actual, 9, accuracy: 1e-10)
    }
}
