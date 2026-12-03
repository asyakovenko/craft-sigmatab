import XCTest
@testable import SigmaCore

final class OverlaidContourTests: XCTestCase {
    func testGLMOverlaidContourLimitsAndModelScope() throws {
        let x = [0.0, 1, 2, 0, 1, 2, 0, 1, 2, 0, 1, 2]
        let y = [0.0, 0, 0, 1, 1, 1, 0, 0, 0, 1, 1, 1]
        let z = [1.0, 0, 1, 0, 1, 0, 0, 1, 0, 1, 0, 1]
        let group = Array(repeating: Cell.text("B"), count: 6) + Array(repeating: Cell.text("A"), count: 6)
        let columns = [
            Column(id: "C1", name: "X", kind: .numeric, values: x.map(Cell.number)),
            Column(id: "C2", name: "Y", kind: .numeric, values: y.map(Cell.number)),
            Column(id: "C3", name: "Z", kind: .numeric, values: z.map(Cell.number)),
            Column(id: "C4", name: "Group", kind: .text, values: group)
        ] + (0..<26).map { index in
            let values = x.indices.map { row -> Cell in
                let offset = group[row] == .text("B") ? 5.0 : 0.0
                return .number(Double(index) + x[row] + 2 * y[row] + 3 * z[row] + offset)
            }
            return Column(id: "C\(index + 5)", name: "Y\(index + 1)", kind: .numeric, values: values)
        }
        let sheet = Worksheet(id: 1, name: "Model plots", rowCount: x.count, columns: columns)
        let workbook = Workbook(name: sheet.name, sheets: [sheet])
        let commands = (5...30).map { "GLM;\nRESPONSE C\($0);\nCONTINUOUS C1 C2 C3;\nCATEGORICAL C4." }
        let models = try SessionCommands.execute(commands.joined(separator: "\n"), workbook: workbook, sheetID: sheet.id)
        XCTAssertNil(models.issue)
        XCTAssertEqual(models.reports.count, 26)
        func plot(_ response: String, _ limits: String, models: [AnalysisRun]) throws -> SessionCommands.Result {
            try SessionCommands.execute("""
                MOVERCONT \(response);
                SINGLE 1 2;
                HOLD 0 0 0.5;
                CHOLD "A";
                LEVELS \(limits).
                """, workbook: workbook, sheetID: sheet.id, availableModels: models)
        }
        let two = try plot("C5 C6", "2 4 3 5", models: models.reports)
        XCTAssertNil(two.issue)
        let result = try XCTUnwrap(OverlaidContour(tables: two.reports.first?.minitabTables ?? []))
        XCTAssertEqual(result.fixed, ["Z = " + Cell.number(0.5).text, "Group = A"])
        let accepted = result.layers.allSatisfy { layer in
            layer.mesh.value(x: 1, y: 0.5).map(layer.limits.contains) == true
        }
        XCTAssertTrue(accepted)
        XCTAssertFalse(result.layers.allSatisfy { $0.limits.contains($0.mesh.values[0][0]) })
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: url) }
        try MinitabProjectWriting.encode(.init(workbook: workbook, runs: two.reports)).write(to: url)
        let copy = try WorkbookReading.openProject(url)
        let restored = try XCTUnwrap(OverlaidContour(tables: copy.runs.first?.minitabTables ?? []))
        XCTAssertEqual(restored.fixed, result.fixed)
        XCTAssertEqual(restored.layers.map { $0.mesh.values }, result.layers.map { $0.mesh.values })

        let lastSupported = try plot("C5-C29", Array(repeating: "0 100", count: 25).joined(separator: " "), models: models.reports)
        XCTAssertNil(lastSupported.issue)
        XCTAssertEqual(OverlaidContour(tables: lastSupported.reports.first?.minitabTables ?? [])?.layers.count, 25)
        let excessive = try plot("C5-C30", Array(repeating: "0 100", count: 26).joined(separator: " "), models: models.reports)
        XCTAssertNotNil(excessive.issue)
        let unrelated = try SessionCommands.execute("REGRESS;\nRESPONSE C6;\nCONTINUOUS C1 C2 C3;\nCATEGORICAL C4.",
                                                    workbook: workbook, sheetID: sheet.id)
        XCTAssertNil(unrelated.issue)
        let mixed = try plot("C5 C6", "2 4 3 5", models: models.reports + unrelated.reports)
        XCTAssertNotNil(mixed.issue)
    }

    func testThermalFeasibleRegionAndMPX() throws {
        guard let dir = ProcessInfo.processInfo.environment["MINITAB_REGRESSION_SAMPLES"] else { throw XCTSkip("MINITAB_REGRESSION_SAMPLES") }
        let project = try WorkbookReading.openProject(URL(fileURLWithPath:dir).appendingPathComponent("ThermalEnergyTest.MWX"))
        let sheet = project.workbook.sheets[0]
        let command = """
        MOVERCONT Insolation 'Heat Flux';
        SINGLE 3 2;
        HOLD 31 35 17;
        LEVELS 725 775 175 225.
        """
        let result = try SessionCommands.execute(command,workbook:project.workbook,sheetID:sheet.id,availableModels:project.runs)
        XCTAssertNil(result.issue)
        let run = try XCTUnwrap(result.reports.first)
        let plot = try XCTUnwrap(OverlaidContour(tables:run.minitabTables ?? []))
        XCTAssertEqual([plot.x,plot.y],["North","South"])
        XCTAssertEqual(plot.layers.map(\.response),["Insolation","Heat Flux"])
        XCTAssertEqual(plot.fixed,["East = 31"])
        for (i,expected) in [741.345621,214.774213].enumerated() {
            let value = try XCTUnwrap(plot.layers[i].mesh.value(x:18,y:36.5))
            XCTAssertEqual(value,expected,accuracy:1e-6)
            XCTAssertTrue(plot.layers[i].limits.contains(value))
        }
        for (x,y,index,bound) in [(19.05,34.4681026908,0,775.0),(19.05,35.4033004580,0,725.0),
                                  (17.7246833323,37.1734531117,0,725.0),(17.5654496008,36.4509350906,0,775.0),
                                  (17.7246833323,37.1734531117,1,225.0),(17.5654496008,36.4509350906,1,225.0)] {
            XCTAssertEqual(try XCTUnwrap(plot.layers[index].mesh.value(x:x,y:y)),bound,accuracy:1e-6)
        }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString+".mpx")
        defer { try? FileManager.default.removeItem(at:url) }
        try MinitabProjectWriting.encode(.init(workbook:project.workbook,runs:project.runs+[run])).write(to:url)
        let reopened = try WorkbookReading.openProject(url)
        let copy = try XCTUnwrap(reopened.runs.first { $0.title == run.title })
        XCTAssertEqual(copy.inputs,run.inputs)
        let restored = try XCTUnwrap(OverlaidContour(tables:copy.minitabTables ?? []))
        XCTAssertEqual(restored.layers.map { $0.mesh.values },plot.layers.map { $0.mesh.values })
    }
    func testCreditAndResinSurfaces() throws {
        let examples = [
            ("MINITAB_LOGISTIC_SAMPLES","CreditSurvey.MWX","MOVERCONT MasterCard 'American Express'; LEVELS 0 0.2 0.8 1.",[0.105822878,0.000447489]),
            ("MINITAB_POISSON_SAMPLES","ResinDefects.MWX","MOVERCONT 'Discoloration Defects'; CHOLD \"large\"; LEVELS 60 80.",[69.425229628])]
        for (env,file,command,reference) in examples {
            guard let dir = ProcessInfo.processInfo.environment[env] else { throw XCTSkip(env) }
            let project = try WorkbookReading.openProject(URL(fileURLWithPath:dir).appendingPathComponent(file))
            let run = try SessionCommands.execute(command.replacingOccurrences(of:"; ",with:";\n"),workbook:project.workbook,sheetID:project.workbook.sheets[0].id,availableModels:project.runs)
            XCTAssertNil(run.issue)
            let plot = try XCTUnwrap(OverlaidContour(tables:run.reports.first?.minitabTables ?? []))
            XCTAssertEqual(plot.layers.count,reference.count)
            for (layer,expected) in zip(plot.layers,reference) {
                XCTAssertEqual(layer.mesh.values[0][0],expected,accuracy:1e-5)
            }
        }
    }
}
