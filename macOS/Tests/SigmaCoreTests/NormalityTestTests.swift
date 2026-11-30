import Foundation
import XCTest
@testable import SigmaCore

final class NormalityTestTests: XCTestCase {
    func testPublishedFatContentMethodsAndProjectRoundTrip() throws {
        let values = [15.2, 12.4, 15.4, 16.5, 15.9, 17.1, 16.9, 14.3, 19.1, 18.2,
                      18.5, 16.3, 20, 19.2, 12.3, 12.8, 17.9, 16.3, 18.7, 16.2]
        let sheet = Worksheet(id: 1, name: "FatContent", rowCount: values.count + 1, columns: [
            Column(id: "C1", name: "Percent Fat", kind: .numeric, values: values.map(Cell.number) + [.missing])
        ])
        let workbook = Workbook(name: sheet.name, sheets: [sheet])
        let commands = [
            ("NORMTEST C1;\nSPVALUE C2;\nTITLE \"Fat Content\";\nPTILES 25 50 75;\nDVALUE.", 0.33932249302216, 0.46311974161432, ""),
            ("NORMTEST C1;\nRJTEST.", 0.97978982365431, 0.1, ">"),
            ("NORMTEST C1;\nKSTEST;\nPROBABILITY.", 0.10416824098227, 0.15, ">")
        ]
        for (command, statistic, p, qualifier) in commands {
            let result = try SessionCommands.execute(command, workbook: workbook, sheetID: sheet.id)
            XCTAssertNil(result.issue)
            let report = try XCTUnwrap(result.reports.first)
            let row = try XCTUnwrap(report.minitabTables?.first?.rows.first)
            let normality = try XCTUnwrap(report.minitabTables.flatMap(NormalityTest.read))
            XCTAssertEqual(normality.plot.points.count, 20)
            XCTAssertEqual(row[2], .number(20))
            XCTAssertEqual(try XCTUnwrap(row[3].number), 16.46, accuracy: 1e-12)
            XCTAssertEqual(try XCTUnwrap(row[5].number), statistic, accuracy: 1e-10)
            if qualifier.isEmpty {
                XCTAssertEqual(try XCTUnwrap(row[6].number), p, accuracy: 1e-10)
                XCTAssertEqual(try XCTUnwrap(result.worksheet.columns.last?.values.first?.number), p, accuracy: 1e-10)
                XCTAssertEqual(report.minitabTables?.last?.rows.map { $0.first?.number }, [0.25, 0.5, 0.75])
                XCTAssertEqual(normality.graphTitle, "Fat Content")
                XCTAssertTrue(normality.labelsReferenceValues)
            } else {
                XCTAssertEqual(row[6], .text(qualifier + String(p)))
            }
            let native = SigmaProject(workbook: result.workbook, runs: result.reports)
            let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
            defer { try? FileManager.default.removeItem(at: file) }
            try MinitabProjectWriting.encode(native).write(to: file)
            let reopened = try WorkbookReading.openProject(file)
            XCTAssertEqual(reopened.runs.first?.inputs, ["Percent Fat"])
            XCTAssertEqual(reopened.runs.first?.minitabTables, report.minitabTables)
            XCTAssertEqual(reopened.runs.first?.minitabTables.flatMap(NormalityTest.read), normality)
            XCTAssertEqual(try SigmaProject.decode(native.encode()).runs.first?.minitabTables, report.minitabTables)
        }
    }
}
