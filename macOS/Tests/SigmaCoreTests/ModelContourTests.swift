import XCTest
@testable import SigmaCore

final class ModelContourTests: XCTestCase {
    func testProbabilityAndCountMeshesSurviveMPX() throws {
        let examples = [
            ("MINITAB_LOGISTIC_SAMPLES", "CreditSurvey.MWX",
             "RMCONTOUR 'American Express';\nSINGLE 2 1;\nLEVELS 0.8 0.2.\n",
             ["Annual Income", "Cash"], 0.000447488648407),
            ("MINITAB_POISSON_SAMPLES", "ResinDefects.MWX",
             "RMCONTOUR \"poisson_regression|1\";\nCHOLD \"large\";\nNLEVELS 3.\n",
             ["Hours Since Cleanse", "Temperature"], 69.4252296278)
        ]
        for (key, file, command, axes, expected) in examples {
            let source = try project(file, fixture: key)
            let execution = try execute(command, source: source)
            XCTAssertNil(execution.issue)
            let run = try XCTUnwrap(execution.reports.first)
            let contour = try XCTUnwrap(ContourPlot.plots(in: run.minitabTables ?? []).first?.plot)
            XCTAssertEqual([contour.settings.x.label, contour.settings.y.label], axes)
            XCTAssertEqual(contour.mesh[0][0], expected, accuracy: 1e-7)
            XCTAssertEqual(contour.levels.count, file == "CreditSurvey.MWX" ? 2 : 3)
            XCTAssertTrue(contour.samples.isEmpty)
            if file == "CreditSurvey.MWX" { XCTAssertEqual(contour.levels, [0.2, 0.8]) }
            else { XCTAssertEqual(contour.settings.footnote, "Size of Screw = large") }

            let published = file == "CreditSurvey.MWX"
            let sourceCommand = published ? "RMCONTOUR 'American Express'." : "RMCONTOUR 'Discoloration Defects';\nCHOLD \"large\"."
            let auto = try execute(sourceCommand, source: source)
            XCTAssertNil(auto.issue)
            let autoPlot = try XCTUnwrap(ContourPlot.plots(in: auto.reports.first?.minitabTables ?? []).first?.plot)
            XCTAssertEqual(autoPlot.levels, published ? [0.1, 0.3, 0.5, 0.7, 0.9] : [55, 60, 65, 70, 75, 80])

            let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
            defer { try? FileManager.default.removeItem(at: url) }
            let withReport = SigmaProject(workbook: execution.workbook, runs: source.runs + [run])
            try MinitabProjectWriting.encode(withReport).write(to: url)
            let reopened = try WorkbookReading.openProject(url)
            XCTAssertEqual(reopened.runs.count, withReport.runs.count)
            let saved = try XCTUnwrap(reopened.runs.first { $0.title == run.title })
            let restored = try XCTUnwrap(ContourPlot.plots(in: saved.minitabTables ?? []).first?.plot)
            XCTAssertEqual(restored.mesh, contour.mesh)
            XCTAssertEqual(restored.levels, contour.levels)
            XCTAssertEqual(restored.settings.footnote, contour.settings.footnote)
        }
    }

    func testAllPairsPanelsAndSeparateReports() throws {
        let source = try project("ThermalEnergyTest.MWX", fixture: "MINITAB_REGRESSION_SAMPLES")
        let command = "RMCONTOUR Insolation;\nALLPAIRS;\nHOLD 31 35 17;\n"
        let grouped = try execute(command + "PANEL.", source: source)
        XCTAssertNil(grouped.issue)
        XCTAssertEqual(grouped.reports.count, 1)
        let graphs = ContourPlot.plots(in: grouped.reports[0].minitabTables ?? []).map(\.plot)
        XCTAssertEqual(graphs.compactMap { $0.settings.footnote }, ["North = 17", "South = 35", "East = 31"])
        XCTAssertTrue(graphs.allSatisfy { $0.settings.modelPanel == true })

        let separate = try execute(command + "SEPARATE.", source: source)
        XCTAssertNil(separate.issue)
        XCTAssertEqual(Set(separate.reports.map(\.title)).count, 3)
        for invalid in ["SINGLE 1 1.", "ALLPAIRS;\nSINGLE 1 2.", "NLEVELS 12.", "LEVELS 0.2 0.2."] {
            XCTAssertNotNil(try execute("RMCONTOUR Insolation;\nHOLD 31 35 17;\n" + invalid, source: source).issue)
        }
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
