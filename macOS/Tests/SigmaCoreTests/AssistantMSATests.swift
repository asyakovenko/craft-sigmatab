import Foundation
import XCTest
@testable import SigmaCore

final class AssistantMSATests: XCTestCase {
    func testAttributeAssistantCountsEachTrialAndRequiresBinaryReference() throws {
        // Published worked example, with the two categories encoded as 0 and 1.
        let sampleIDs = [3, 1, 2, 3, 1, 2, 1, 2, 3, 1, 2, 3]
        let expertIDs = [1, 1, 1, 2, 2, 2, 1, 1, 1, 2, 2, 2]
        let trialIDs = [1, 1, 1, 1, 1, 1, 2, 2, 2, 2, 2, 2]
        let classifications = [0, 1, 1, 1, 1, 1, 1, 0, 0, 0, 0, 1]
        func column(_ id: String, _ name: String, _ values: [Int]) -> Column {
            Column(id: id, name: name, kind: .numeric, values: values.map { .number(Double($0)) })
        }
        let columns = [
            column("C1", "Образец", sampleIDs), column("C2", "Эксперт", expertIDs),
            column("C3", "Повтор", trialIDs), column("C4", "Оценка", classifications),
            column("C5", "Эталон", sampleIDs.map { $0 == 1 ? 1 : 0 })
        ]
        let sheet = Worksheet(id: 1, name: "Эталон MSA", rowCount: 12, columns: columns)
        let run = try AssistantMSA.attribute(samples: columns[0], appraisers: columns[1], trials: columns[2],
                                             ratings: columns[3], standard: columns[4], good: .number(1), in: sheet)
        XCTAssertEqual(try XCTUnwrap(run.metrics.first { $0.name == "Точность, %" }).value, 100 * 7 / 12.0, accuracy: 1e-12)
        let trials = try XCTUnwrap(run.minitabTables?.first { $0.title == "Точность по испытаниям" })
        XCTAssertEqual(trials.rows.map { $0[1] }, [.number(3), .number(4)])
        let experts = try XCTUnwrap(run.minitabTables?.first { $0.title == "Точность по экспертам" })
        XCTAssertEqual(experts.rows.map { $0[1] }, [.number(5), .number(2)])
        let errors = try XCTUnwrap(run.minitabTables?.first { $0.title == "Ошибки классификации" })
        XCTAssertEqual(errors.rows.map { $0[1] }, [.number(5), .number(1), .number(4), .number(3)])
        let project = SigmaProject(workbook: Workbook(name: "MSA", sheets: [sheet]), runs: [run])
        XCTAssertEqual(try SigmaProject.decode(project.encode()).runs, [run])

        var invalid = columns[3]
        invalid.values[0] = .number(2)
        XCTAssertThrowsError(try AssistantMSA.attribute(samples: columns[0], appraisers: columns[1],
            trials: columns[2], ratings: invalid, standard: columns[4], good: .number(1), in: sheet))
    }

    func testCrossedAssistantMatchesPublishedGageStudy() throws {
        let folder = ProcessInfo.processInfo.environment["MINITAB_GAGE_RR_SAMPLES"]
            ?? NSHomeDirectory() + "/Documents/REA/Minitab-22/20261125-analysis-components/crossed-gage-rr"
        let fixture = URL(fileURLWithPath: folder).appendingPathComponent("GageData.MWX")
        guard FileManager.default.fileExists(atPath: fixture.path) else { throw XCTSkip("Provide GageData.MWX.") }
        let sheet = try XCTUnwrap(WorkbookReading.read(fixture).sheets.first)
        let run = try AssistantMSA.crossed(parts: sheet.columns[0], operators: sheet.columns[1],
                                           measurements: sheet.columns[2], tolerance: 8, historicalSigma: 2, in: sheet)
        let gage = try XCTUnwrap(run.gageRR)
        let total = try XCTUnwrap(gage.components.first { $0.source == .gage })
        XCTAssertEqual(try XCTUnwrap(total.tolerancePercent), 22.68, accuracy: 0.005)
        XCTAssertEqual(try XCTUnwrap(total.processPercent), 100 * total.sigma / 2, accuracy: 1e-12)
        XCTAssertEqual(run.minitabTables?.first?.rows[2][1], .number(60))
        let project = SigmaProject(workbook: Workbook(name: "MSA", sheets: [sheet]), runs: [run])
        XCTAssertEqual(try SigmaProject.decode(project.encode()), project)
    }

    func testAssistantWorksheetUsesExplicitTrialNumbersWhenRandomized() throws {
        var options = GageWorksheet.Options()
        options.study = .attribute
        options.partCount = 2
        options.operatorCount = 2
        options.replicateCount = 3
        options.standards = [.number(0), .number(1)]
        options.order = .all
        options.base = 23
        let plan = try GageWorksheet.make(options)
        let columns = try plan.worksheetColumns(includeTrialNumber: true)
        let trial = try XCTUnwrap(columns.first { $0.name == "Испытание" })
        XCTAssertEqual(trial.values.map(\.number), plan.standardOrder.map { Double(($0 - 1) / 4 + 1) })
        XCTAssertNil(try plan.worksheetColumns().first { $0.name == "Испытание" })
    }
}
