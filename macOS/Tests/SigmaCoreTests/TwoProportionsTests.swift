import Foundation
import XCTest
@testable import SigmaCore

final class TwoProportionsTests: XCTestCase {
    func testPublishedSummaryAndMPXTransfer() throws {
        let sheet = Worksheet(id: 1, name: "Summer jobs", rowCount: 0, columns: [])
        let workbook = Workbook(name: "Summer jobs", sheets: [sheet])
        let command = "PTWO 802 725 712 573;\nSPVALUE C1;\nSFISHER C2;\nSCONF C3 C4."
        let output = try SessionCommands.execute(command, workbook: workbook, sheetID: sheet.id)
        XCTAssertNil(output.issue)
        let report = try XCTUnwrap(output.reports.first)
        let columns = output.worksheet.columns
        XCTAssertEqual(columns.compactMap { $0.values.first?.number }.count, 4)
        XCTAssertEqual(try XCTUnwrap(columns[0].values.first?.number), 4.47849304215e-8, accuracy: 1e-18)
        XCTAssertEqual(try XCTUnwrap(columns[1].values.first?.number), 4.02942159947e-8, accuracy: 1e-18)
        XCTAssertEqual(try XCTUnwrap(columns[2].values.first?.number), 0.063670566882, accuracy: 1e-12)
        XCTAssertEqual(try XCTUnwrap(columns[3].values.first?.number), 0.134758921195, accuracy: 1e-12)
        XCTAssertEqual(report.minitabTables?.count, 3)
        var project = SigmaProject(workbook: output.workbook, runs: output.reports)
        project.sessionHistory = output.history
        XCTAssertEqual(try SigmaProject.decode(project.encode()).runs.first?.minitabTables, report.minitabTables)
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".MPX")
        defer { try? FileManager.default.removeItem(at: file) }
        try MinitabProjectWriting.encode(project).write(to: file)
        let saved = try WorkbookReading.openProject(file)
        XCTAssertEqual(saved.runs.first?.title, report.title)
        XCTAssertEqual(saved.runs.first?.minitabTables, report.minitabTables)
        XCTAssertEqual(saved.runs.first?.inputs, report.inputs)
        XCTAssertEqual(saved.runs.first?.parameters, report.parameters)
        XCTAssertTrue(project.isOutdated(report))
        XCTAssertTrue(saved.isOutdated(try XCTUnwrap(saved.runs.first)))
        try MinitabProjectWriting.encode(saved).write(to: file)
        let twice = try WorkbookReading.openProject(file)
        XCTAssertEqual(twice.runs.first?.title, report.title)
        XCTAssertEqual(twice.runs.first?.parameters, report.parameters)
        XCTAssertTrue(twice.isOutdated(try XCTUnwrap(twice.runs.first)))
        XCTAssertEqual(saved.workbook.minitabHistory, output.history.map(\.text))
    }

    func testPTWOOnOriginalStackedAndUnstackedLegacySheets() throws {
        guard let folder = ProcessInfo.processInfo.environment["MINITAB_LEGACY_SAMPLES"] else {
            throw XCTSkip("MINITAB_LEGACY_SAMPLES is not set")
        }
        let source = URL(fileURLWithPath: folder).appendingPathComponent("2 PROPORTION TEST.MPJ")
        let input = try WorkbookReading.read(source)
        for (index, command) in ["PTWO C1 C2.", "PTWO C1 C2;\nSTACKED."].enumerated() {
            let run = try SessionCommands.execute(command, workbook: input, sheetID: input.sheets[index].id)
            XCTAssertNil(run.issue)
            let tables = try XCTUnwrap(run.reports.first?.minitabTables)
            XCTAssertEqual(tables[0].rows, [
                [.text("Area A"), .text("Satisfied"), .number(72), .number(80), .number(0.9)],
                [.text("Area B"), .text("Satisfied"), .number(79), .number(100), .number(0.79)]
            ])
            XCTAssertEqual(try XCTUnwrap(tables[2].rows[0][2].number), 0.037090217635866, accuracy: 1e-14)
            XCTAssertEqual(try XCTUnwrap(tables[2].rows[1][2].number), 0.065241266770117, accuracy: 1e-14)
        }
    }

    func testExactTailTiesAndOneSidedOptions() throws {
        let sample = TwoProportions.Input.summary(.init(label: "A", trials: 5, events: 2),
                                                   .init(label: "B", trials: 5, events: 3))
        let twoSided = try TwoProportions.test(sample)
        XCTAssertEqual(try XCTUnwrap(twoSided.fisherP), 0.6031746031746032, accuracy: 1e-14)
        var options = TwoProportions.Options()
        options.alternative = .less
        options.confidence = 0.9
        let oneSided = try TwoProportions.test(sample, options: options)
        XCTAssertEqual(try XCTUnwrap(oneSided.fisherP), 0.5, accuracy: 1e-14)
        XCTAssertNil(oneSided.lower)
        XCTAssertNotNil(oneSided.upper)
        options.pooled = true
        let pooled = try TwoProportions.test(sample, options: options)
        XCTAssertNotEqual(pooled.z, oneSided.z)
        XCTAssertEqual(pooled.upper, oneSided.upper)
        XCTAssertEqual(pooled.fisherP, oneSided.fisherP)
        options.difference = 0.1
        XCTAssertThrowsError(try TwoProportions.test(sample, options: options))
        options.pooled = false
        XCTAssertNil(try TwoProportions.test(sample, options: options).fisherP)
    }
}
