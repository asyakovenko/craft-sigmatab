import Foundation
import XCTest
@testable import SigmaCore

final class AssistantDOEPlanTests: XCTestCase {
    func testAssistantDesignCommandsStoreFactorsResponseAndGoal() throws {
        let blank = Worksheet(id: 1, name: "DOE", rowCount: 0, columns: [])
        let workbook = Workbook(name: "DOE", sheets: [blank])
        let original = """
            XPBDes 9;
            FNames "ExtPr" "ExtTemp" "ExtTime" "SepPr" "SepTemp" "SepVol" "Salt" "Size" "Type";
            Levels 30 50 50 70 45 75 5 15 25 40 600 800 0 1 "Small" "Large" "Ridged" "Flat";
            Rname "Fat Removed".
            """
        let screening = try SessionCommands.execute(original, workbook: workbook, sheetID: 1)
        XCTAssertNil(screening.issue)
        XCTAssertEqual(try XCTUnwrap(screening.reports.first).worksheetRevision, screening.worksheet.dataRevision)
        XCTAssertEqual(screening.worksheet.rowCount, 12)
        XCTAssertEqual(screening.worksheet.factorialLayout?.plackettBurmanRuns, 12)
        XCTAssertEqual(screening.worksheet.columns.last?.name, "Fat Removed")
        XCTAssertTrue(screening.worksheet.columns.last?.values.allSatisfy { $0 == .missing } == true)
        let detection = try XCTUnwrap(screening.reports.first?.minitabTables?.first { $0.title == "Обнаруживаемый эффект" })
        XCTAssertEqual(try XCTUnwrap(detection.rows[1][1].number), 2.29728, accuracy: 0.00002)

        let folded = try SessionCommands.execute("""
            XPBDes 6;
              FNames "A" "B" "C" "D" "E" "F";
              Levels -1 1 -1 1 -1 1 -1 1 -1 1 -1 1;
              Rname "Y";
              Fold.
            """, workbook: workbook, sheetID: 1)
        XCTAssertNil(folded.issue)
        XCTAssertEqual(try XCTUnwrap(folded.reports.first).worksheetRevision, folded.worksheet.dataRevision)
        XCTAssertEqual(folded.worksheet.rowCount, 24)
        let points = folded.worksheet.columns.dropFirst(4).prefix(6)
        let rows = Set((0..<24).map { r in points.map { $0.values[r] } })
        XCTAssertEqual(rows.count, 24)
        XCTAssertTrue(rows.allSatisfy { row in rows.contains(row.map { .number(-($0.number ?? 0)) }) })

        let modeling = try SessionCommands.execute("""
            XFFDes 2;
              FNames "Temperature" "Tool";
              Levels 40 80 "A" "B";
              Rname "Quality";
              Goal 2;
              Target 42;
              Reps 4.
            """, workbook: workbook, sheetID: 1)
        XCTAssertNil(modeling.issue)
        XCTAssertEqual(try XCTUnwrap(modeling.reports.first).worksheetRevision, modeling.worksheet.dataRevision)
        XCTAssertEqual(modeling.worksheet.rowCount, 24)
        XCTAssertEqual(modeling.worksheet.columns[2].values.count { $0 == .number(0) }, 8)
        XCTAssertEqual(Set(modeling.worksheet.columns[3].values), [.number(1), .number(2)])
        let objective = try XCTUnwrap(modeling.reports.first?.minitabTables?.first { $0.title == "Параметры эксперимента" })
        XCTAssertTrue(objective.rows.contains { $0.contains(.number(42)) })
        let project = SigmaProject(workbook: modeling.workbook, runs: modeling.reports)
        XCTAssertEqual(try SigmaProject.decode(project.encode()), project)
        let url = FileManager.default.temporaryDirectory.appending(path: "\(UUID()).mpx")
        try MinitabProjectWriting.encode(project).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        let restored = try WorkbookReading.openProject(url)
        XCTAssertEqual(restored.workbook.sheets.first?.factorialLayout, modeling.worksheet.factorialLayout)
        XCTAssertTrue(restored.runs.compactMap(\.minitabTables).flatMap { $0 }.contains(objective))
    }
}
