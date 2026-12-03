import XCTest
@testable import SigmaCore

final class OverlaidContourTests: XCTestCase {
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
