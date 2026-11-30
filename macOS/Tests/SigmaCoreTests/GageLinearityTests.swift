import XCTest
@testable import SigmaCore

final class GageLinearityTests: XCTestCase {
    func testPublishedBearingStudyThroughSession() throws {
        let folder = ProcessInfo.processInfo.environment["MINITAB_GAGE_LINEARITY_SAMPLES"]
            ?? NSHomeDirectory() + "/Documents/REA/Minitab-22/20261125-analysis-components/gage-linearity"
        let url = URL(fileURLWithPath: folder).appendingPathComponent("BearingDiameter.MWX")
        guard FileManager.default.fileExists(atPath: url.path) else { throw XCTSkip("Provide BearingDiameter.MWX.") }
        let workbook = try WorkbookReading.read(url)
        let execution = try SessionCommands.execute("""
            LNGAGE;
              PARTS C1;
              REFERENCE C2;
              RESPONSE C3;
              SIGMA 16.5368.
            """, workbook: workbook, sheetID: workbook.sheets[0].id)
        XCTAssertNil(execution.issue)
        XCTAssertEqual(execution.reports.count, 1)
        let result = try XCTUnwrap(execution.reports.first?.gageLinearity)
        XCTAssertEqual(result.partCount, 5)
        XCTAssertEqual(result.overall.count, 60)
        XCTAssertEqual(result.effectiveMethod, .range)
        XCTAssertEqual(result.references.map(\.id), [2, 4, 6, 8, 10])
        XCTAssertEqual(result.overall.estimate, -0.05333333333333335, accuracy: 1e-14)
        XCTAssertEqual(try XCTUnwrap(result.overall.p), 0.040088836968337434, accuracy: 1e-11)
        XCTAssertEqual(try XCTUnwrap(result.references[1].bias.p), 0.29337422224834375, accuracy: 1e-11)
        XCTAssertEqual(try XCTUnwrap(result.references[2].bias.p), 0.68823085327853, accuracy: 1e-11)
        let line = try XCTUnwrap(result.regression)
        XCTAssertEqual(line.slope.estimate, -0.13166666666666668, accuracy: 1e-14)
        XCTAssertEqual(try XCTUnwrap(line.slope.p), 2.037715582285776e-17, accuracy: 1e-23)
        XCTAssertEqual(line.residualDeviation, 0.23953978864653694, accuracy: 1e-14)
        XCTAssertEqual(line.rSquared, 0.7143184159322422, accuracy: 1e-14)
        XCTAssertEqual(try XCTUnwrap(line.linearity), 2.1773453333333337, accuracy: 1e-13)
        XCTAssertEqual(try XCTUnwrap(line.band.first?.lower), 0.3661158900563271, accuracy: 1e-12)
        XCTAssertEqual(try XCTUnwrap(line.band.first?.upper), 0.5805507766103395, accuracy: 1e-12)
        XCTAssertEqual(line.atReferences?.map(\.id), result.references.map(\.id))
        XCTAssertEqual(try XCTUnwrap(line.atReferences?.first?.lower), 0.3661158900563271, accuracy: 1e-12)
        let project = SigmaProject(workbook: execution.workbook, runs: execution.reports)
        XCTAssertEqual(try SigmaProject.decode(project.encode()), project)
        let path = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        try MinitabProjectWriting.encode(project).write(to: path, options: .atomic)
        defer { try? FileManager.default.removeItem(at: path) }
        let reopened = try WorkbookReading.openProject(path)
        let saved = try XCTUnwrap(reopened.runs.first)
        XCTAssertEqual(saved.gageLinearity, result)
        XCTAssertEqual(saved.minitabTables?.first?.rows.first?[1], .number(60))
        XCTAssertEqual(saved.minitabTables?.last?.rows.count, 81)
        let bars = try XCTUnwrap(saved.minitabGraphs?.first?.bars)
        XCTAssertEqual(bars.categories, ["Смещение", "Линейность"])
        XCTAssertEqual(bars.values, [[result.overall.percent, line.linearityPercent]])

        var edited = reopened
        try edited.workbook.sheets[0].editCell(row: 0, columnID: "C3", text: "77")
        let editedPath = path.deletingPathExtension().appendingPathExtension("edited.mpx")
        try MinitabProjectWriting.encode(edited).write(to: editedPath, options: .atomic)
        defer { try? FileManager.default.removeItem(at: editedPath) }
        let historical = try WorkbookReading.openProject(editedPath)
        let old = try XCTUnwrap(historical.runs.first)
        XCTAssertTrue(historical.isOutdated(old))
        XCTAssertEqual(old.gageLinearity, result)
        XCTAssertEqual(old.minitabGraphs?.count, 1)

        let stdev = try SessionCommands.execute("""
            LNGAGE;
              PARTS C1;
              REFERENCE C2;
              RESPONSE C3;
              STDEV.
            """, workbook: workbook, sheetID: workbook.sheets[0].id)
        let alternate = try XCTUnwrap(stdev.reports.first?.gageLinearity)
        XCTAssertEqual(alternate.effectiveMethod, .standardDeviation)
        XCTAssertNil(alternate.overall.percent)
        XCTAssertNil(alternate.regression?.linearityPercent)
        XCTAssertEqual(try XCTUnwrap(alternate.overall.p), 0.08942202272135744, accuracy: 1e-11)
    }

    func testUnequalReplicatesPoolByReferenceAndRejectInconsistentPart() throws {
        let parts = Column(id: "C1", name: "Part", kind: .text, values: ["A", "A", "A", "B", "B", "C", "C", "C"].map(Cell.text))
        var refs = Column(id: "C2", name: "Ref", kind: .numeric, values: [0, 0, 0, 0, 0, 10, 10, 10].map(Cell.number))
        let measured = Column(id: "C3", name: "Value", kind: .numeric, values: [1, 2, 3, 6, 8, 13, 14, 15].map(Cell.number))
        let result = try GageLinearity.fit(parts: parts, reference: refs, response: measured)
        XCTAssertEqual(result.effectiveMethod, .standardDeviation)
        XCTAssertEqual(result.partCount, 3)
        XCTAssertEqual(result.references.map(\.bias.count), [5, 3])
        XCTAssertEqual(result.references[0].bias.estimate, 4, accuracy: 1e-12)
        XCTAssertEqual(result.references[0].bias.degreesOfFreedom, 3)
        XCTAssertEqual(try XCTUnwrap(result.references[0].bias.repeatability), sqrt(4.0 / 3), accuracy: 1e-12)
        XCTAssertEqual(try XCTUnwrap(result.overall.repeatability), sqrt(1.2), accuracy: 1e-12)
        XCTAssertEqual(try XCTUnwrap(result.regression?.slope.estimate), 0, accuracy: 1e-12)
        refs.values[1] = .number(1)
        XCTAssertThrowsError(try GageLinearity.fit(parts: parts, reference: refs, response: measured))
    }
}
