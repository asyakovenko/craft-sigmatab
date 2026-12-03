import XCTest
@testable import SigmaCore

final class ResponseOptimizerTests: XCTestCase {
    func testGLMJointOptimumUsesOneProcedureAndRetainsFittedIntervals() throws {
        let x = [0.0, 0, 5, 5, 10, 10, 0, 0, 5, 5, 10, 10]
        let group = Array(repeating: Cell.text("A"), count: 6) + Array(repeating: Cell.text("B"), count: 6)
        let high = x.indices.map { i in x[i] + (i < 6 ? 0 : 2) + (i.isMultiple(of: 2) ? -0.5 : 0.5) }
        let low = x.indices.map { i in 10 - x[i] - (i < 6 ? 0 : 1) + (i.isMultiple(of: 2) ? -0.5 : 0.5) }
        let columns = [
            Column(id: "C1", name: "X", kind: .numeric, values: x.map(Cell.number)),
            Column(id: "C2", name: "Batch", kind: .text, values: group),
            Column(id: "C3", name: "Yield", kind: .numeric, values: high.map(Cell.number)),
            Column(id: "C4", name: "Quality", kind: .numeric, values: low.map(Cell.number))
        ]
        let sheet = Worksheet(id: 1, name: "GLM optimizer", rowCount: x.count, columns: columns)
        let workbook = Workbook(name: sheet.name, sheets: [sheet])
        let fitted = try SessionCommands.execute("""
            GLM;
              RESPONSE C3;
              CONTINUOUS C1;
              CATEGORICAL C2.
            GLM;
              RESPONSE C4;
              CONTINUOUS C1;
              CATEGORICAL C2.
            REGRESS;
              RESPONSE C4;
              CONTINUOUS C1.
            """, workbook: workbook, sheetID: sheet.id)
        XCTAssertNil(fitted.issue)
        XCTAssertEqual(fitted.reports.count, 3)
        let options = """
            GOAL 3 3;
            MINACCEPT 0 0;
            TARGET 10 10;
            MAXACCEPT 10 10;
            HOLD 2 "A";
            CONFIDENCE 90.
            """
        let rejected = try SessionCommands.execute("MMOPT C3 C4;\n" + options, workbook: workbook,
                                                     sheetID: sheet.id, availableModels: fitted.reports)
        XCTAssertNotNil(rejected.issue)
        let selected = try SessionCommands.execute("MMOPT \"general_linear_model|1\" \"general_linear_model|2\";\n" + options,
                                                     workbook: workbook, sheetID: sheet.id, availableModels: fitted.reports)
        XCTAssertNil(selected.issue)
        let result = try XCTUnwrap(selected.reports.first?.responseOptimization)
        XCTAssertEqual(try XCTUnwrap(result.optimum.settings[0].number), 5, accuracy: 1e-5)
        XCTAssertEqual(result.optimum.settings[1], .text("A"))
        XCTAssertEqual(result.optimum.desirability, 0.5, accuracy: 1e-9)
        let estimate = try XCTUnwrap(result.optimum.responses.first?.estimate)
        XCTAssertNotNil(estimate.lower)
        XCTAssertNotNil(estimate.upper)
        XCTAssertNotNil(estimate.predictionLower)
        XCTAssertNotNil(estimate.predictionUpper)
        let alternate = try result.evaluate([.number(2), .text("A")])
        XCTAssertEqual(alternate.responses[0].value, 2, accuracy: 1e-10)
        XCTAssertEqual(alternate.responses[1].value, 8, accuracy: 1e-10)
        XCTAssertEqual(alternate.desirability, 0.4, accuracy: 1e-10)
        let grid = result.profile(for: 0, at: alternate.settings, measure: .fitted(1))
        XCTAssertEqual(grid.count, 41)
        XCTAssertEqual(try XCTUnwrap(grid[8].1), 8, accuracy: 1e-10)
        let individual = result.profile(for: 0, at: alternate.settings, measure: .individual(1))
        XCTAssertEqual(try XCTUnwrap(individual[8].1), 0.8, accuracy: 1e-10)
        let composite = result.profile(for: 0, at: alternate.settings)
        XCTAssertEqual(try XCTUnwrap(composite[8].1), 0.4, accuracy: 1e-10)
    }

    func testBinaryJointOptimumAndInteractiveMPXReport() throws {
        let source = try project("CreditSurvey.MWX", fixture: "MINITAB_LOGISTIC_SAMPLES")
        let command = """
        MMOPT MasterCard 'American Express';
        GOAL 1 3;
        MINACCEPT 0 0;
        TARGET 0 1;
        MAXACCEPT 1 1.
        """
        let execution = try execute(command, source: source)
        XCTAssertNil(execution.issue)
        let report = try XCTUnwrap(execution.reports.first)
        let optimization = try XCTUnwrap(report.responseOptimization)
        XCTAssertEqual(try XCTUnwrap(optimization.optimum.settings[0].number), 61.75498677, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(optimization.optimum.settings[1].number), 0, accuracy: 0.001)
        XCTAssertEqual(optimization.optimum.responses.map(\.name), ["MasterCard", "American Express"])
        XCTAssertEqual(optimization.optimum.responses[0].value, 0.12595684, accuracy: 1e-6)
        XCTAssertEqual(optimization.optimum.responses[1].value, 0.99162548, accuracy: 1e-6)
        XCTAssertEqual(optimization.optimum.desirability, 0.930979845, accuracy: 1e-7)
        let published = try optimization.evaluate([.number(62.1124), .number(0)])
        XCTAssertEqual(published.responses[0].value, 0.126577, accuracy: 1e-6)
        XCTAssertEqual(published.responses[1].value, 0.992297, accuracy: 1e-6)
        XCTAssertEqual(published.desirability, 0.930964, accuracy: 1e-6)
        XCTAssertEqual(try XCTUnwrap(published.responses[0].estimate?.standardError), 0.172, accuracy: 0.001)
        XCTAssertLessThan(try optimization.evaluate([.number(0), .number(0)]).desirability, optimization.optimum.desirability)

        let project = SigmaProject(workbook: execution.workbook, runs: source.runs + [report])
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: url) }
        try MinitabProjectWriting.encode(project).write(to: url)
        let reopened = try WorkbookReading.openProject(url)
        XCTAssertEqual(reopened.runs.count, project.runs.count)
        let restored = try XCTUnwrap(reopened.runs.last?.responseOptimization)
        XCTAssertEqual(restored, optimization)
        XCTAssertEqual(try restored.evaluate([.number(75), .number(10_000)], includeIntervals: false),
                       try optimization.evaluate([.number(75), .number(10_000)], includeIntervals: false))
    }

    func testPoissonConstrainedPredictionAndDesirabilityStorage() throws {
        let source = try project("ResinDefects.MWX", fixture: "MINITAB_POISSON_SAMPLES")
        let command = """
        MMOPT 'Discoloration Defects';
        GOAL 1;
        MINACCEPT 0;
        TARGET 0;
        MAXACCEPT 100;
        HOLD 1 6;
        HOLD 2 115;
        HOLD 3 "large";
        START 6 115 "large";
        CONFIDENCE 95;
        DSTORE C6;
        DLEVELS 6 115 "large";
        NODEFAULT;
        TSOLUTION;
        TSTART;
        TPREDICTION.
        """
        let execution = try execute(command, source: source)
        XCTAssertNil(execution.issue)
        let report = try XCTUnwrap(execution.reports.first)
        let optimization = try XCTUnwrap(report.responseOptimization)
        XCTAssertFalse(optimization.showsPlot)
        XCTAssertEqual(report.minitabTables?.compactMap(\.title), ["Решение", "Прогноз", "Начальная точка"])
        XCTAssertEqual(optimization.optimum.settings, [.number(6), .number(115), .text("large")])
        let response = try XCTUnwrap(optimization.optimum.responses.first)
        XCTAssertEqual(response.value, 72.1682, accuracy: 0.0001)
        let estimate = try XCTUnwrap(response.estimate)
        XCTAssertEqual(try XCTUnwrap(estimate.lower), 67.5477, accuracy: 0.0001)
        XCTAssertEqual(try XCTUnwrap(estimate.upper), 77.1047, accuracy: 0.0001)
        let stored = try XCTUnwrap(execution.worksheet.columns.first { $0.id == "C6" }?.values.first?.number)
        XCTAssertEqual(stored, 1 - response.value / 100, accuracy: 1e-12)
    }

    private func project(_ file: String, fixture: String) throws -> SigmaProject {
        guard let folder = ProcessInfo.processInfo.environment[fixture] else { throw XCTSkip(fixture) }
        return try WorkbookReading.openProject(URL(fileURLWithPath: folder).appendingPathComponent(file))
    }

    private func execute(_ command: String, source: SigmaProject) throws -> SessionCommands.Result {
        try SessionCommands.execute(command, workbook: source.workbook, sheetID: source.workbook.sheets[0].id,
                                    availableModels: source.runs)
    }
}
